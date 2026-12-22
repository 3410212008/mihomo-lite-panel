param(
    [switch]$ApplyOnly,
    [switch]$DumpStatus,
    [string]$DataDir = '',
    [int]$TestHoldMutexMs = 0
)

# Mihomo Lite Panel (轻羽代理控制台) - main entry (WPF UI, tray, workers, CLI helpers).
# Requires Windows PowerShell 5.1.

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MihomoLitePanel.Core.ps1')
Initialize-Paths $DataDir
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing

if ($DumpStatus) {
    try {
        $script:Settings = Read-Settings
        if ($null -eq $script:Settings) { Write-Output '尚未配置'; exit 3 }
        $snap = Get-StatusSnapshot
        $snap.Badge; $snap.Core; $snap.System
        if ($snap.Group) { '出口组  ' + $snap.Group }
        if ($snap.Problem) { $snap.Problem }
        exit 0
    } catch {
        Write-Output ('错误：' + $_.Exception.Message)
        exit 1
    }
}

# Run local discovery and network requests off the WPF thread. Only the dispatcher
# reads or writes controls. Workers publish status via a synchronized hashtable.
function Start-PanelWorker($kind) {
    $runner = [PowerShell]::Create()
    $source = [Threading.CancellationTokenSource]::new()
    $data = [hashtable]::Synchronized(@{})
    if ($kind -eq 'exit') {
        $scriptFile = 'panel-test-exit.ps1'
        $data.Stage = '正在查询出口位置和运营商…'
        $source.CancelAfter(24000)
    } else {
        $scriptFile = 'panel-apps.ps1'
        $data.Stage = '正在读取运行中的应用…'
    }
    [void]$runner.AddCommand((Join-Path $PSScriptRoot $scriptFile)).AddArgument($data).AddArgument($source.Token).AddArgument((Get-ProxyEndpoint))
    $task = @{ Run = $runner; Token = $source; Data = $data; Kind = $kind; Handle = $runner.BeginInvoke(); Previewed = $false }
    $script:workers.Add($task)
    $script:workTimer.Start()
    return $task
}

function Update-PanelWorkers {
    foreach ($work in $script:workers.ToArray()) {
        $done = $work.Handle.IsCompleted
        $d = $work.Data
        if ($done) {
            try { $null = $work.Run.EndInvoke($work.Handle) } catch { $d.Failed = $true }
            $work.Run.Dispose()
            $work.Token.Dispose()
            [void]$script:workers.Remove($work)
        }
        if ($work.Kind -eq 'exit') {
            if ($work -eq $script:exitTask -and $script:dialog -eq 'test') {
                Update-TestResult $d $done
                if ($done) { $script:exitTask = $null }
            }
        } else {
            if ($done) {
                $script:scanTask = $null
                $ui.ReloadApps.IsEnabled = $true
            }
            if (($done -and $null -ne $d.Apps) -or (!$done -and !$work.Previewed -and $d.Preview)) {
                $work.Previewed = $true
                if ($done) { $script:catalog = $d.Apps } else { $script:catalog = $d.Preview }
                foreach ($rec in $script:catalog) { if ($rec.Icon) { $script:icons[$rec.Exe] = $rec.Icon } }
                if ($script:dialog -eq 'add') { Update-Candidates }
            }
            if ($script:dialog -eq 'add') { Update-CandidateCount }
        }
    }
    if (!$script:workers.Count) { $script:workTimer.Stop() }
}

function Start-Catalog {
    if ($script:scanTask) { return }
    $script:lastScan = [DateTime]::UtcNow
    $ui.ReloadApps.IsEnabled = $false
    $script:scanTask = Start-PanelWorker 'apps'
    if ($script:dialog -eq 'add') { Update-CandidateCount }
}

function Update-CandidateCount {
    $picked = $script:chosen.Count
    $shown = $ui.Candidates.Items.Count
    $progress = if ($script:scanTask) { '    ·    ' + $script:scanTask.Data.Stage } else { '' }
    $ui.CandidateCount.Text = "显示 $shown 个    ·    已选 $picked 个$progress"
    $ui.Ok.Content = if ($picked) { "添加 ($picked)" } else { '添加' }
    $ui.NoCandidates.Visibility = if ($shown) { 'Collapsed' } else { 'Visible' }
    $ui.NoCandidates.Text = if ($script:scanTask) { '正在查找应用…' }
        elseif (!$script:catalog.Count) { '未能读取应用，试试刷新或浏览文件。' }
        else { '没有匹配的应用，可在下方手动添加。' }
}

function Update-Candidates {
    $term = $ui.SearchApp.Text.Trim()
    $ui.SearchHint.Visibility = if ($term) { 'Collapsed' } else { 'Visible' }
    $existing = @{}
    foreach ($a in $script:PanelState.apps) { foreach ($exe in $a.exes) { $existing[$exe] = $true } }
    $rows = [Collections.Generic.List[object]]::new()
    foreach ($entry in $script:catalog) {
        if ($existing[$entry.Exe] -or ($script:onlyRunning -and !$entry.Running)) { continue }
        if ($term -and ($entry.Name + ' ' + $entry.Exe).IndexOf($term, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        $entry.Chosen = $script:chosen.ContainsKey($entry.Exe)
        $rows.Add($entry)
    }
    $ui.Candidates.ItemsSource = $rows
    $ui.RunningOnly.Background = if ($script:onlyRunning) { '#387494' } else { '#253B56' }
    $ui.RunningOnly.Content = if ($script:onlyRunning) { '✓ 运行中' } else { '仅运行中' }
    Update-CandidateCount
}

function Add-PickedApps($next) {
    foreach ($record in $script:chosen.Values) {
        Assert-ExeName $record.Exe
        $next.apps += [pscustomobject]@{ name = $record.Name; exes = @($record.Exe); proxy = $true }
    }
    $raw = $ui.Exe.Text.Trim().Trim('"')
    if ($raw) {
        $n = [IO.Path]::GetFileName($raw)
        if (!$n) { throw '请填写进程名称。' }
        if ($n -notmatch '\.exe$') { $n += '.exe' }
        Assert-ExeName $n
        if (!$script:chosen.ContainsKey($n)) {
            $existing = @{}; foreach ($a in $script:PanelState.apps) { foreach ($e in $a.exes) { $existing[$e] = $true } }
            if ($existing.ContainsKey($n)) { throw "进程 $n 已在列表中。" }
            $next.apps += [pscustomobject]@{ name = $n; exes = @($n); proxy = $true }
        }
    } elseif (!$script:chosen.Count) { throw '请勾选应用，或在下方填写进程名。' }
    Assert-State $next
}

function Stop-ExitTest {
    if ($script:exitTask) { $script:exitTask.Token.Cancel(); $script:exitTask = $null }
}

function Start-ExitTest {
    Stop-ExitTest
    Show-DialogPanel test '出口测试' '正在连接本地代理…'
    $script:exitTask = Start-PanelWorker 'exit'
    Update-TestResult $script:exitTask.Data $false
}

function Update-TestResult($d, $done) {
    $empty = if ($done) { '暂不可用' } else { '检测中…' }
    $ui.IPValue.Text = if ($d.Address) { $d.Address } elseif ($done) { '未获取到出口 IP' } else { '正在查询…' }
    $ui.GeoValue.Text = if ($d.Area) { $d.Area } elseif ($done) { '归属地未知' } else { '正在定位国家与地区…' }
    $ui.ISPValue.Text = if ($d.Network) { $d.Network } elseif ($done) { '运营商未知' } else { '正在查询运营商…' }
    $ui.GeoValue.ToolTip = $ui.GeoValue.Text
    $ui.ISPValue.ToolTip = $ui.ISPValue.Text
    $ui.LatencyValue.Text = if ($d.Latency) { $d.Latency } else { $empty }
    $ui.SpeedValue.Text = if ($d.Speed) { $d.Speed } else { $empty }
    $ui.RateValue.Text = if ($d.Rate) { $d.Rate } else { '2 MB 下载样本' }
    $ui.Ok.IsEnabled = $done
    $ui.Cancel.Content = if ($done) { '关闭' } else { '取消' }
    $ui.Message.Text = if (!$done) { $d.Stage }
        elseif (!$d.Address -and !$d.Speed -and !$d.Latency) { '测试未成功，请检查本地代理和网络连接。' }
        elseif (!$d.Area -or !$d.Network -or !$d.Speed -or !$d.Address -or !$d.Latency) { '部分结果不可用，已保留获取到的数据。' }
        else { '测试完成    ·    ' + (Get-Date -Format 'HH:mm:ss') }
    $ui.TestNote.Text = "经本地代理 $(Get-ProxyEndpoint) 测试。IP 归属地来自 IPWHOIS，仅供参考。延迟和下载速度为访问 Cloudflare 的短时实测值，会消耗约 2 MB 流量。"
}

function Initialize-Extras {
    $script:catalog = @()
    $script:workers = [Collections.Generic.List[object]]::new()
    $script:workTimer = [Windows.Threading.DispatcherTimer]::new()
    $script:workTimer.Interval = [timespan]::FromMilliseconds(180)
    $script:workTimer.Add_Tick({ Update-PanelWorkers })
    $ui.Exe.Add_TextChanged({ $ui.ExeHint.Visibility = if ($ui.Exe.Text) { 'Collapsed' } else { 'Visible' } })
    $ui.SearchApp.Add_TextChanged({ if ($script:dialog -eq 'add') { Update-Candidates; $ui.AppScroll.ScrollToTop() } })
    $ui.RunningOnly.Add_Click({ $script:onlyRunning = !$script:onlyRunning; Update-Candidates; $ui.AppScroll.ScrollToTop() })
    $ui.ReloadApps.Add_Click({ Start-Catalog })
    $ui.Candidates.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
            param($sender, $e)
            $box = $e.OriginalSource
            if ($box.Tag -ne 'SelectApp') { return }
            $item = $box.DataContext
            $item.Chosen = [bool]$box.IsChecked
            if ($item.Chosen) { $script:chosen[$item.Exe] = $item } else { $script:chosen.Remove($item.Exe) }
            Update-CandidateCount
        })
    $window.Add_ContentRendered({ if (!$script:catalog.Count) { Start-Catalog } })
    $window.Add_SizeChanged({ $ui.PickerBody.Height = [Math]::Max(185, [Math]::Min(310, $window.ActualHeight - 333)) })
    $window.Add_Closed({
            $script:workTimer.Stop()
            foreach ($task in $script:workers.ToArray()) {
                $task.Token.Cancel()
                [void]$task.Run.BeginStop($null, $null)
            }
        })
}

# ---------------- UI helpers ----------------
function Read-Picture($Path, [int]$width = 1700) {
    if (!$Path -or ![IO.File]::Exists($Path)) { throw '图片不存在，请重新选择。' }
    $fs = [IO.File]::OpenRead($Path)
    try {
        $bmp = [Windows.Media.Imaging.BitmapImage]::new()
        $bmp.BeginInit()
        $bmp.CacheOption = 'OnLoad'
        $probe = [Windows.Media.Imaging.BitmapDecoder]::Create($fs, 'DelayCreation', 'None')
        $size = $probe.Frames[0]
        if ($size.PixelHeight -gt $size.PixelWidth) { $bmp.DecodePixelHeight = [Math]::Min([int]$size.PixelHeight, $width) }
        else { $bmp.DecodePixelWidth = [Math]::Min([int]$size.PixelWidth, $width) }
        $fs.Position = 0
        $bmp.StreamSource = $fs
        $bmp.EndInit()
        $bmp.Freeze()
        return $bmp
    } finally { $fs.Dispose() }
}

function Fit-Cover {
    $area = $ui.Frame
    if (!$script:picture -or $area.ActualHeight -lt 1 -or $area.ActualWidth -lt 1) { return }
    $w = $script:picture.PixelWidth
    $h = $script:picture.PixelHeight
    $ratio = $area.ActualWidth / $area.ActualHeight
    $cw = [Math]::Max(1, [Math]::Min([int]$w, [int]($h * $ratio)))
    $ch = [Math]::Max(1, [Math]::Min([int]$h, [int]($w / $ratio)))
    $x = [Math]::Max(0, [Math]::Min([int]($w - $cw), [int]($w * $script:focusX - $cw / 2)))
    $y = [int](($h - $ch) * 0.4)
    $crop = [Windows.Media.Imaging.CroppedBitmap]::new($script:picture, [Windows.Int32Rect]::new($x, $y, $cw, $ch))
    $crop.Freeze()
    $ui.Cover.Source = $crop
}

function Set-Cover($name, $path = '', [switch]$Save) {
    if ($name -eq 'custom') { $file = $path } else { $file = $script:presets[$name] }
    $image = Read-Picture $file
    if ($Save) { Write-Theme $name $path }
    $script:picture = $image
    $script:focusX = if ($name -eq 'night') { 0.36 } else { 0.5 }
    Fit-Cover
}

function Get-Icons {
    $icons = @{}
    $want = @{}
    foreach ($a in $script:PanelState.apps) {
        foreach ($n in $a.exes) {
            $ln = ([string]$n).ToLowerInvariant()
            $want[$ln] = $true
        }
    }
    $links = @(Get-ChildItem -LiteralPath ([Environment]::GetFolderPath('DesktopDirectory')) -Filter '*.lnk' -ErrorAction SilentlyContinue)
    foreach ($dir in 'Programs', 'CommonPrograms') {
        $links += @(Get-ChildItem -LiteralPath ([Environment]::GetFolderPath($dir)) -Filter '*.lnk' -Recurse -ErrorAction SilentlyContinue)
    }
    $shell = New-Object -ComObject WScript.Shell
    foreach ($lnk in $links) {
        try {
            $file = $shell.CreateShortcut($lnk.FullName).TargetPath
            if ($file -notmatch '^[A-Za-z]:\\.+\.exe$' -or ![IO.File]::Exists($file)) { continue }
            $key = [IO.Path]::GetFileName($file)
            if (!$want.ContainsKey($key.ToLowerInvariant())) { continue }
            $icon = [Drawing.Icon]::ExtractAssociatedIcon($file)
            try {
                $source = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($icon.Handle, [Windows.Int32Rect]::Empty, [Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
                $source.Freeze()
                $icons[$key] = $source
            } finally { $icon.Dispose() }
        } catch {}
    }
    return $icons
}

function Show-Apps {
    $list = [Collections.Generic.List[object]]::new()
    $count = 0
    foreach ($a in $script:PanelState.apps) {
        $key = $a.exes[0]
        $icon = $icons[$key]
        $tile = if ($icon) { 'Transparent' } elseif ($key -eq 'WindowsTerminal.exe') { '#34415B' } else { '#3465A8' }
        $letter = if ($icon) { '' } elseif ($key -eq 'WindowsTerminal.exe') { '>_' } else { $a.name.Substring(0, 1) }
        if ($a.proxy) { $count++; $route = '代理'; $tint = '#92DEFF' } else { $route = '直连'; $tint = '#B4BED1' }
        $list.Add([pscustomobject]@{
                Index = $list.Count; Name = $a.name; Exes = ($a.exes -join ', '); Enabled = $a.proxy
                Route = $route; Tint = $tint; Tile = $tile; Letter = $letter; Icon = $icon
            })
    }
    $ui.Apps.ItemsSource = $list
    $ui.Summary.Text = "$($list.Count) 个应用   ·   $count 个代理   ·   $($list.Count - $count) 个直连"
}

function Update-Status {
    $snap = Get-StatusSnapshot
    if ($script:tray) {
        $script:tray.Text = '轻羽代理控制台 · ' + $snap.Badge
        $script:trayOn.Checked = $snap.Active
        $script:trayOff.Checked = $snap.Direct
    }
    $ui.Badge.Text = $snap.Badge
    $ui.Core.Text = $snap.Core
    $ui.Sys.Text = $snap.System
    if ($snap.Group -and $snap.Group.Length -le 12) { $ui.Sys.Text += "   ·   $($snap.Group)" }
    $ui.Badge.ToolTip = if ($snap.Problem) { $snap.Problem } elseif ($snap.Group) { "代理组  ·  $($snap.Group)" } else { $null }
    $ui.Dot.Fill = if ($snap.Active) { '#6BF0CF' } elseif ($snap.Direct) { '#ABBCDE' } else { '#FFC27E' }
    foreach ($key in 'On', 'Off') {
        $selected = ($key -eq 'On' -and $snap.Active) -or ($key -eq 'Off' -and $snap.Direct)
        $ui[$key].Background = if ($selected) { '#92DFFF' } else { 'Transparent' }
        $ui[$key].Foreground = if ($selected) { '#0A2039' } else { '#C4D5ED' }
    }
    $ui.Hint.Text = if ($snap.Direct) { '全部直连中。开启代理后，右侧应用设置生效。' }
        elseif ($snap.Problem) { '控制器异常，悬停在左侧状态文字上可查看详情。' }
        else { '勾选=走代理，取消=直连；未列出的进程按你的配置规则处理。' }
}

function Hide-Dialog {
    Stop-ExitTest
    $ui.Shade.Visibility = 'Collapsed'
    if ($ui.Shade.Parent.Children.Count -gt 1) {
        $ui.Shade.Parent.Children[0].IsEnabled = $true
        $ui.Shade.Parent.Children[1].IsEnabled = $true
    }
    $script:dialog = ''
}

function Show-DialogPanel($kind, $title, $info) {
    if ($kind -ne 'test') { Stop-ExitTest }
    $script:dialog = $kind
    $ui.DialogTitle.Text = $title
    $ui.Message.Text = $info
    $ui.InputRow.Visibility = if ($kind -eq 'add') { 'Visible' } else { 'Collapsed' }
    $ui.Picker.Visibility = $ui.InputRow.Visibility
    $ui.Metrics.Visibility = if ($kind -eq 'test') { 'Visible' } else { 'Collapsed' }
    $ui.DialogCard.Width = switch ($kind) { 'add' { 584 } 'test' { 500 } default { 420 } }
    $ui.Pictures.Visibility = if ($kind -eq 'art') { 'Visible' } else { 'Collapsed' }
    $ui.Cancel.Visibility = if ($kind -eq 'info') { 'Collapsed' } else { 'Visible' }
    $ui.Cancel.Content = '取消'
    $ui.Ok.IsEnabled = $true
    $ui.Ok.Visibility = if ($kind -eq 'art') { 'Collapsed' } else { 'Visible' }
    $ui.Ok.Content = switch ($kind) { 'delete' { '删除' } 'add' { '添加' } 'test' { '重新测试' } default { '确定' } }
    $ui.Shade.Visibility = 'Visible'
    if ($ui.Shade.Parent.Children.Count -gt 1) {
        $ui.Shade.Parent.Children[0].IsEnabled = $false
        $ui.Shade.Parent.Children[1].IsEnabled = $false
    }
    if ($kind -eq 'add') {
        $script:chosen = @{}
        $script:onlyRunning = $false
        $ui.Exe.Clear(); $ui.SearchApp.Clear()
        if (!$script:catalog.Count -or ([DateTime]::UtcNow - $script:lastScan).TotalSeconds -gt 60) { Start-Catalog }
        Update-Candidates
        $ui.AppScroll.ScrollToTop()
        [void]$ui.SearchApp.Focus()
    } elseif ($kind -eq 'test') { [void]$ui.Cancel.Focus() }
    elseif ($kind -eq 'art') { [void]$ui.Choose.Focus() }
    else { [void]$ui.Ok.Focus() }
}

function Submit-Change($next, [switch]$AppsOnly) {
    $window.Cursor = 'Wait'
    try {
        Apply-State $next -AppsOnly:$AppsOnly
        $script:PanelState = $next
    } catch {
        $failure = $_.Exception.Message
        if (!$window.IsVisible -or $window.WindowState -eq 'Minimized') { Show-PanelWindow }
        Show-DialogPanel info '更改未完成' $failure
    } finally {
        $window.Cursor = $null
        Show-Apps
        Update-Status
    }
}

function Confirm-Dialog {
    $kind = $script:dialog
    if ($kind -eq 'test') { Start-ExitTest; return }
    if ($kind -notin 'add', 'delete') { Hide-Dialog; return }
    $next = Copy-State $script:PanelState
    if ($kind -eq 'add') {
        try { Add-PickedApps $next }
        catch { $ui.Message.Text = $_.Exception.Message; return }
    } else {
        $entries = [Collections.ArrayList]::new([object[]]$next.apps)
        $entries.RemoveAt($script:removeAt)
        $next.apps = $entries.ToArray()
    }
    Hide-Dialog
    Submit-Change $next -AppsOnly
    if ($kind -eq 'add') { $ui.Scroll.ScrollToEnd() }
}

function Choose-Cover($name, $path = '') {
    try { Set-Cover $name $path -Save; Hide-Dialog }
    catch { $ui.Message.Text = '无法读取或保存图片，请选择其他 JPG、PNG 或 BMP 文件。' }
}

function Show-PanelWindow {
    if (!$window.IsVisible) { $window.Show() }
    if ($window.WindowState -eq 'Minimized') { $window.WindowState = 'Normal' }
    [void]$window.Activate()
    Update-Status
}

function Set-PanelMaster([bool]$Enabled) {
    if ($script:dialog -eq 'test') { Hide-Dialog }
    $next = Copy-State $script:PanelState
    $next.master = $Enabled
    Submit-Change $next
}

function Remove-PanelTray {
    if ($script:tray) {
        $script:tray.Visible = $false
        $script:tray.Dispose()
        $script:tray = $null
    }
    if ($script:trayMenu) { $script:trayMenu.Dispose(); $script:trayMenu = $null }
    if ($script:trayImage) { $script:trayImage.Dispose(); $script:trayImage = $null }
}

function Initialize-PanelTray {
    Add-Type -AssemblyName System.Windows.Forms
    $script:tray = [Windows.Forms.NotifyIcon]::new()
    $script:trayMenu = [Windows.Forms.ContextMenu]::new()
    try {
        $launcher = Join-Path $script:AppRoot 'MihomoLitePanel.exe'
        if (Test-Path -LiteralPath $launcher) { $script:trayImage = [Drawing.Icon]::ExtractAssociatedIcon($launcher) }
    } catch { $script:trayImage = $null }
    if (!$script:trayImage) { $script:trayImage = [Drawing.SystemIcons]::Application.Clone() }
    $script:tray.Icon = $script:trayImage
    $script:trayShow = $script:trayMenu.MenuItems.Add('打开轻羽代理控制台')
    $script:trayShow.DefaultItem = $true
    [void]$script:trayMenu.MenuItems.Add('-')
    $script:trayOn = $script:trayMenu.MenuItems.Add('开启代理')
    $script:trayOff = $script:trayMenu.MenuItems.Add('全部直连')
    [void]$script:trayMenu.MenuItems.Add('-')
    $script:trayExit = $script:trayMenu.MenuItems.Add('退出控制台')
    $script:trayMenu.Add_Popup({ Update-Status })
    $script:trayShow.Add_Click({ Show-PanelWindow })
    $script:trayOn.Add_Click({ Set-PanelMaster $true })
    $script:trayOff.Add_Click({ Set-PanelMaster $false })
    $script:trayExit.Add_Click({ $window.Close() })
    $script:tray.ContextMenu = $script:trayMenu
    $script:tray.Add_MouseClick({
            param($sender, $eventArgs)
            if ($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left) { Show-PanelWindow }
        })
    Update-Status
    $script:tray.Visible = $true
    $ui.CloseBtn.ToolTip = '收起到系统托盘，右键托盘图标可退出'
}

# ---------- first-run / settings wizard ----------
function Show-SettingsWizard($current) {
    $xaml = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'wizard.xaml'))
    $win = [Windows.Markup.XamlReader]::Parse($xaml)
    $w = @{}
    foreach ($m in [regex]::Matches($xaml, 'x:Name="(\w+)"')) { $w[$m.Groups[1].Value] = $win.FindName($m.Groups[1].Value) }
    $base = if ($current) { $current } else { New-DefaultSettings }
    $w.CorePath.Text = [string]$base.corePath
    $w.ProfilePath.Text = [string]$base.profilePath
    $w.Controller.Text = [string]$base.controller
    $w.SecretBox.Password = [string]$base.secret
    $w.MixedPort.Text = [string]$base.mixedPort
    $w.ProxyGroup.Text = [string]$base.proxyGroup
    $w.ManageProxy.IsChecked = [bool]$base.manageSystemProxy
    $result = @{ value = $null }
    $w.TitleBar.Add_MouseLeftButtonDown({ if ($_.ButtonState -eq 'Pressed') { $win.DragMove() } })
    $w.CloseBtn.Add_Click({ $win.Close() })
    $w.Cancel.Add_Click({ $win.Close() })
    $w.BrowseCore.Add_Click({
            $fd = [Microsoft.Win32.OpenFileDialog]::new()
            $fd.Title = '选择 mihomo 核心程序'
            $fd.Filter = 'mihomo 核心|mihomo.exe;verge-mihomo.exe;*.exe|所有程序|*.exe'
            if ($fd.ShowDialog($win)) { $w.CorePath.Text = $fd.FileName }
        })
    $w.BrowseProfile.Add_Click({
            $fd = [Microsoft.Win32.OpenFileDialog]::new()
            $fd.Title = '选择基础配置文件'
            $fd.Filter = 'YAML 配置|*.yaml;*.yml|所有文件|*.*'
            if ($fd.ShowDialog($win)) { $w.ProfilePath.Text = $fd.FileName }
        })
    $w.Save.Add_Click({
            try {
                $port = 0
                if (![int]::TryParse($w.MixedPort.Text.Trim(), [ref]$port)) { throw '本地代理端口必须是整数。' }
                $s = [pscustomobject]@{
                    corePath = $w.CorePath.Text.Trim().Trim('"'); profilePath = $w.ProfilePath.Text.Trim().Trim('"')
                    controller = $w.Controller.Text.Trim(); secret = [string]$w.SecretBox.Password
                    mixedPort = $port; proxyGroup = $w.ProxyGroup.Text.Trim(); manageSystemProxy = [bool]$w.ManageProxy.IsChecked
                }
                Assert-Settings $s
                if (![IO.File]::Exists($s.corePath)) { throw '找不到 mihomo 核心程序。' }
                if (![IO.File]::Exists($s.profilePath)) { throw '找不到基础配置文件。' }
                [void](Rebuild-ActiveConfig $s (New-DefaultState))
                Ensure-DataDirs
                Write-JsonFile $script:SettingsPath $s
                $result.value = $s
                $win.Close()
            } catch { $w.Message.Text = $_.Exception.Message }
        })
    [void]$win.ShowDialog()
    return $result.value
}

function Initialize-Panel {
    $script:PanelState = Read-State
    try { $script:icons = Get-Icons } catch { $script:icons = @{} }
    $script:presets = @{
        night = Join-Path $script:AppRoot 'assets\cover-night.png'
        stars = Join-Path $script:AppRoot 'assets\cover-stars.png'
    }
    $xaml = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'panel.xaml'))
    $script:window = [Windows.Markup.XamlReader]::Parse($xaml)
    $script:ui = @{}
    foreach ($m in [regex]::Matches($xaml, 'x:Name="(\w+)"')) {
        $name = $m.Groups[1].Value
        $script:ui[$name] = $window.FindName($name)
    }
    $window.Height = [Math]::Min(724.0, [Windows.SystemParameters]::WorkArea.Height - 12)
    $window.Width = [Math]::Min(984.0, [Windows.SystemParameters]::WorkArea.Width - 12)
    try {
        $iconPath = Join-Path $script:AppRoot 'assets\app.ico'
        if (Test-Path -LiteralPath $iconPath) {
            $window.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]$iconPath)
        }
    } catch {}
    Initialize-Extras
    $ui.Frame.Add_SizeChanged({ Fit-Cover })
    try {
        $theme = Read-Theme
        Set-Cover $theme.preset $theme.path
    } catch { try { Set-Cover night } catch {} }
    $ui.Top.Add_MouseLeftButtonDown({ if ($_.ButtonState -eq 'Pressed') { $window.DragMove() } })
    $ui.HeroTop.Add_MouseLeftButtonDown({ if ($_.ButtonState -eq 'Pressed') { $window.DragMove() } })
    $ui.Mini.Add_Click({ $window.WindowState = 'Minimized' })
    $ui.CloseBtn.Add_Click({
            if ($script:tray -and $script:tray.Visible) { $window.Hide() } else { $window.Close() }
        })
    $ui.On.Add_Click({ Set-PanelMaster $true })
    $ui.Off.Add_Click({ Set-PanelMaster $false })
    $ui.SettingsBtn.Add_Click({
            $s = Show-SettingsWizard $script:Settings
            if ($null -ne $s) { $script:Settings = $s; Update-Status }
        })
    $ui.Refresh.Add_Click({
            try { $script:PanelState = Read-State; Show-Apps; Update-Status }
            catch { Show-DialogPanel info '刷新失败' $_.Exception.Message }
        })
    $ui.Test.Add_Click({ Start-ExitTest })
    $ui.Apps.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
            param($sender, $e)
            $button = $e.OriginalSource
            $row = $button.DataContext
            if ($null -eq $row) { return }
            if ($button.Tag -eq 'Delete') {
                $script:removeAt = $row.Index
                Show-DialogPanel delete '删除应用规则' "删除「$($row.Name)」后，该进程将按配置文件的默认规则处理。"
            } elseif ($button.Tag -eq 'Toggle') {
                $next = Copy-State $script:PanelState
                $next.apps[$row.Index].proxy = !$row.Enabled
                Submit-Change $next -AppsOnly
            }
        })
    $ui.Add.Add_Click({ Show-DialogPanel add '添加应用' '可多选，已添加的进程已隐藏。新应用默认走代理。' })
    $ui.Browse.Add_Click({
            $fd = [Microsoft.Win32.OpenFileDialog]::new()
            $fd.Filter = '程序文件|*.exe'
            if ($fd.ShowDialog($window)) { $ui.Exe.Text = $fd.FileName }
        })
    $ui.Art.Add_Click({
            $map = @{ night = 'ImgSnow'; stars = 'ImgStar' }
            foreach ($key in 'night', 'stars') {
                $img = $ui[$map[$key]]
                if (!$img.Source) { try { $img.Source = Read-Picture $presets[$key] 360 } catch {} }
            }
            Show-DialogPanel art '更换封面' '选择预设，或使用本地图片。自选图片请保留在原位置。'
        })
    $ui.Snow.Add_Click({ Choose-Cover night })
    $ui.Star.Add_Click({ Choose-Cover stars })
    $ui.Choose.Add_Click({
            $fd = [Microsoft.Win32.OpenFileDialog]::new()
            $fd.Filter = '图片|*.jpg;*.jpeg;*.png;*.bmp'
            if ($fd.ShowDialog($window)) { Choose-Cover custom $fd.FileName }
        })
    $ui.Ok.Add_Click({ Confirm-Dialog })
    $ui.Cancel.Add_Click({ Hide-Dialog })
    $window.Add_PreviewKeyDown({
            if ($script:dialog -and $_.Key -eq 'Escape') { Hide-Dialog; $_.Handled = $true }
            elseif ($script:dialog -eq 'add' -and $_.Key -eq 'Return' -and $ui.Exe.IsKeyboardFocused) {
                Confirm-Dialog; $_.Handled = $true
            }
        })
    Show-Apps
    Update-Status
}

# Mark just the WPF panel HWND. PowerShell's MainWindowHandle can be a hidden
# console, and a message box or file chooser can share the panel's caption.
function Initialize-PanelActivation {
    if ('PanelActivation' -as [type]) { return }
    Add-Type -AssemblyName PresentationCore, WindowsBase
    Add-Type -ReferencedAssemblies @([Windows.Interop.HwndSource].Assembly.Location, [Windows.Threading.Dispatcher].Assembly.Location) -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class PanelActivation {
    const string Key = "MihomoLitePanel.Wpf.1";
    delegate bool EnumCallback(IntPtr hwnd, IntPtr arg);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumCallback callback, IntPtr arg);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern bool SetProp(IntPtr hwnd, string name, IntPtr value);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr GetProp(IntPtr hwnd, string name);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hwnd, int cmd);
    [DllImport("user32.dll")] static extern IntPtr GetLastActivePopup(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool FlashWindow(IntPtr hwnd, bool invert);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);

    // WPF Hide() needs a matching Show() on the window's own dispatcher.
    const int Wake = 0x8000 + 473;
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hwnd, int msg, IntPtr wp, IntPtr lp);
    static Action showPanel;
    static readonly System.Windows.Interop.HwndSourceHook hook = OnMessage;
    static IntPtr OnMessage(IntPtr hwnd, int msg, IntPtr wp, IntPtr lp, ref bool handled) {
        if (msg == Wake) {
            handled = true;
            showPanel();
        }
        return IntPtr.Zero;
    }
    public static bool Register(IntPtr hwnd, Action show) {
        showPanel = show;
        System.Windows.Interop.HwndSource.FromHwnd(hwnd).AddHook(hook);
        return SetProp(hwnd, Key, hwnd);
    }
    public static bool Restore() {
        IntPtr panel = IntPtr.Zero;
        EnumWindows(delegate(IntPtr hwnd, IntPtr unused) {
            if (GetProp(hwnd, Key) != hwnd) return true;
            panel = hwnd;
            return false;
        }, IntPtr.Zero);
        if (panel == IntPtr.Zero) return false;
        if (IsIconic(panel) || !IsWindowVisible(panel)) {
            if (!IsWindowVisible(panel)) PostMessage(panel, Wake, IntPtr.Zero, IntPtr.Zero);
            else ShowWindowAsync(panel, 9); // SW_RESTORE
            for (int i=0; i<25 && (IsIconic(panel) || !IsWindowVisible(panel)); i++) Thread.Sleep(20);
        }
        if (GetProp(panel, Key) != panel) return false;
        if (!IsIconic(panel) && MonitorFromWindow(panel, 0) == IntPtr.Zero)
            SetWindowPos(panel, IntPtr.Zero, 48, 48, 0, 0, 0x4015); // off-screen after monitor removal
        IntPtr target = GetLastActivePopup(panel);
        if (!IsWindowVisible(target)) target = panel;
        if (!SetForegroundWindow(target) && GetForegroundWindow() != target) FlashWindow(target, true);
        return true;
    }
}
"@
}

# Keep a single writer. A second launch also handles the first window still opening.
$mutex = [Threading.Mutex]::new($false, 'Local\MihomoLitePanel')
$locked = $false
try {
    if (!$ApplyOnly) { Initialize-PanelActivation }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $locked = $mutex.WaitOne(100) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if ($locked) { break }
        if ($ApplyOnly) { throw '轻羽代理控制台正在使用配置，请关闭面板后再运行 -ApplyOnly。' }
        if ([PanelActivation]::Restore()) { exit 0 }
    } while ($timer.Elapsed.TotalSeconds -lt 10)
    if (!$locked) { throw '轻羽代理控制台正在启动或应用配置，暂时找不到窗口。请稍后再试。' }
    if ($TestHoldMutexMs -gt 0) { Start-Sleep -Milliseconds $TestHoldMutexMs; exit 0 }
    if ($ApplyOnly) {
        $script:Settings = Read-Settings
        if ($null -eq $script:Settings) { throw '尚未完成首次配置，请先打开面板并填写设置。' }
        Apply-State (Read-State)
        Write-Output 'applied'
        exit 0
    }
    Add-Type -AssemblyName PresentationFramework
    $app = [Windows.Application]::new()
    $app.ShutdownMode = 'OnMainWindowClose'
    $script:Settings = Read-Settings
    if ($null -eq $script:Settings) {
        $script:Settings = Show-SettingsWizard $null
        if ($null -eq $script:Settings) { exit 0 }
    }
    Initialize-Panel
    Initialize-PanelTray
    $window.Add_SourceInitialized({
            $hwnd = [Windows.Interop.WindowInteropHelper]::new($window).Handle
            [void][PanelActivation]::Register($hwnd, [Action]{ Show-PanelWindow })
        })
    [void]$app.Run($window)
} catch {
    if ($ApplyOnly -or $DumpStatus) { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }
    Add-Type -AssemblyName PresentationFramework -ErrorAction SilentlyContinue
    [void][Windows.MessageBox]::Show($_.Exception.Message, '轻羽代理控制台')
    exit 1
} finally {
    if ($script:tray) { Remove-PanelTray }
    if ($locked) { try { $mutex.ReleaseMutex() } catch {} }
    $mutex.Dispose()
}
