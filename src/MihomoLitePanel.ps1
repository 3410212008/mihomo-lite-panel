param(
    [switch]$ApplyOnly,
    [switch]$DumpStatus,
    [string]$DataDir = '',
    [int]$TestHoldMutexMs = 0
)

# Mihomo Lite Panel (轻羽代理控制台) - main entry (WPF UI + CLI helpers).
# Requires Windows PowerShell 5.1.

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MihomoLitePanel.Core.ps1')
Initialize-Paths $DataDir

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing

$mutex = [Threading.Mutex]::new($false, 'Local\MihomoLitePanel')
$locked = $false
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { throw '轻羽代理控制台已在运行，请使用已打开的窗口。' }

    # Test helper: hold the single-instance mutex for a while, then exit.
    if ($TestHoldMutexMs -gt 0) { Start-Sleep -Milliseconds $TestHoldMutexMs; exit 0 }

    if ($ApplyOnly) {
        $script:Settings = Read-Settings
        if ($null -eq $script:Settings) { throw '尚未完成首次配置，请先打开面板并填写设置。' }
        Apply-State (Read-State)
        Write-Output 'applied'
        exit 0
    }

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

    # ---------------- UI ----------------
    $ErrorActionPreference = 'Stop'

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

    function Get-CoverPath($name, $path = '') {
        if ($name -eq 'custom') { return $path }
        $presets = @{
            night = Join-Path $script:AppRoot 'assets\cover-night.png'
            stars = Join-Path $script:AppRoot 'assets\cover-stars.png'
        }
        return $presets[$name]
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
        $file = Get-CoverPath $name $path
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
        $ui.Shade.Visibility = 'Collapsed'
        if ($ui.Shade.Parent.Children.Count -gt 1) {
            $ui.Shade.Parent.Children[0].IsEnabled = $true
            $ui.Shade.Parent.Children[1].IsEnabled = $true
        }
        $script:dialog = ''
    }

    function Show-DialogPanel($kind, $title, $info) {
        $script:dialog = $kind
        $ui.DialogTitle.Text = $title
        $ui.Message.Text = $info
        $ui.InputRow.Visibility = if ($kind -eq 'add') { 'Visible' } else { 'Collapsed' }
        $ui.Pictures.Visibility = if ($kind -eq 'art') { 'Visible' } else { 'Collapsed' }
        $ui.Cancel.Visibility = if ($kind -eq 'info') { 'Collapsed' } else { 'Visible' }
        $ui.Ok.Visibility = if ($kind -eq 'art') { 'Collapsed' } else { 'Visible' }
        $ui.Ok.Content = switch ($kind) { 'delete' { '删除' } 'add' { '添加' } default { '确定' } }
        $ui.Shade.Visibility = 'Visible'
        if ($ui.Shade.Parent.Children.Count -gt 1) {
            $ui.Shade.Parent.Children[0].IsEnabled = $false
            $ui.Shade.Parent.Children[1].IsEnabled = $false
        }
        if ($kind -eq 'add') { $ui.Exe.Clear(); [void]$ui.Exe.Focus() }
        elseif ($kind -eq 'art') { [void]$ui.Choose.Focus() }
        else { [void]$ui.Ok.Focus() }
    }

    function Submit-Change($next, [switch]$AppsOnly) {
        $window.Cursor = 'Wait'
        try {
            Apply-State $next -AppsOnly:$AppsOnly
            $script:PanelState = $next
        } catch {
            Show-DialogPanel info '更改未完成' $_.Exception.Message
        } finally {
            $window.Cursor = $null
            Show-Apps
            Update-Status
        }
    }

    function Confirm-Dialog {
        $kind = $script:dialog
        if ($kind -notin 'add', 'delete') { Hide-Dialog; return }
        $next = Copy-State $script:PanelState
        if ($kind -eq 'add') {
            try {
                $n = [IO.Path]::GetFileName($ui.Exe.Text.Trim().Trim('"'))
                if (!$n) { throw '请填写进程名称。' }
                if ($n -notmatch '\.exe$') { $n += '.exe' }
                Assert-ExeName $n
                $next.apps += [pscustomobject]@{ name = $n; exes = @($n); proxy = $true }
                Assert-State $next
            } catch { $ui.Message.Text = $_.Exception.Message; return }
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
                    corePath          = $w.CorePath.Text.Trim().Trim('"')
                    profilePath       = $w.ProfilePath.Text.Trim().Trim('"')
                    controller        = $w.Controller.Text.Trim()
                    secret            = [string]$w.SecretBox.Password
                    mixedPort         = $port
                    proxyGroup        = $w.ProxyGroup.Text.Trim()
                    manageSystemProxy = [bool]$w.ManageProxy.IsChecked
                }
                Assert-Settings $s
                if (![IO.File]::Exists($s.corePath)) { throw '找不到 mihomo 核心程序。' }
                if (![IO.File]::Exists($s.profilePath)) { throw '找不到基础配置文件。' }
                # dry-run: make sure the profile can be parsed and the group exists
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
        $xaml = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'panel.xaml'))
        $script:window = [Windows.Markup.XamlReader]::Parse($xaml)
        $script:ui = @{}
        foreach ($m in [regex]::Matches($xaml, 'x:Name="(\w+)"')) {
            $script:ui[$m.Groups[1].Value] = $window.FindName($m.Groups[1].Value)
        }
        $window.Height = [Math]::Min(724.0, [Windows.SystemParameters]::WorkArea.Height - 12)
        $window.Width = [Math]::Min(984.0, [Windows.SystemParameters]::WorkArea.Width - 12)
        $ui.Frame.Add_SizeChanged({ Fit-Cover })
        try {
            $theme = Read-Theme
            Set-Cover $theme.preset $theme.path
        } catch { try { Set-Cover night } catch {} }
        $ui.Top.Add_MouseLeftButtonDown({ if ($_.ButtonState -eq 'Pressed') { $window.DragMove() } })
        $ui.HeroTop.Add_MouseLeftButtonDown({ if ($_.ButtonState -eq 'Pressed') { $window.DragMove() } })
        $ui.Mini.Add_Click({ $window.WindowState = 'Minimized' })
        $ui.CloseBtn.Add_Click({ $window.Close() })
        $ui.SettingsBtn.Add_Click({
            $s = Show-SettingsWizard $script:Settings
            if ($null -ne $s) { $script:Settings = $s; Update-Status }
        })
        $ui.On.Add_Click({ $next = Copy-State $script:PanelState; $next.master = $true; Submit-Change $next })
        $ui.Off.Add_Click({ $next = Copy-State $script:PanelState; $next.master = $false; Submit-Change $next })
        $ui.Refresh.Add_Click({
            try { $script:PanelState = Read-State; Show-Apps; Update-Status }
            catch { Show-DialogPanel info '刷新失败' $_.Exception.Message }
        })
        $ui.Test.Add_Click({
            $window.Cursor = 'Wait'
            try {
                $addr = Test-Exit
                Show-DialogPanel info '出口测试' "通过本地代理访问时的出口 IP 为 $addr。"
            } catch { Show-DialogPanel info '出口测试失败' '无法经本地代理访问 api.ipify.org，请检查核心和网络连接。' }
            finally { $window.Cursor = $null }
        })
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
        $ui.Add.Add_Click({ Show-DialogPanel add '添加应用' '输入进程名或选择程序文件，例如 foo.exe。默认走代理。' })
        $ui.Browse.Add_Click({
            $fd = [Microsoft.Win32.OpenFileDialog]::new()
            $fd.Filter = '程序文件|*.exe'
            if ($fd.ShowDialog($window)) { $ui.Exe.Text = $fd.FileName }
        })
        $ui.Art.Add_Click({
            $presets = @{ night = @{ key = 'ImgSnow'; label = '夜空' }; stars = @{ key = 'ImgStar'; label = '星辰' } }
            foreach ($name in 'night', 'stars') {
                $img = $ui[$presets[$name].key]
                if (!$img.Source) { try { $img.Source = Read-Picture (Get-CoverPath $name) 360 } catch {} }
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

    $script:Settings = Read-Settings
    if ($null -eq $script:Settings) {
        $script:Settings = Show-SettingsWizard $null
        if ($null -eq $script:Settings) { exit 0 }
    }
    Initialize-Panel
    [void]$window.ShowDialog()
} catch {
    if ($ApplyOnly -or $DumpStatus) {
        [Console]::Error.WriteLine($_.Exception.Message)
        exit 1
    }
    Add-Type -AssemblyName PresentationFramework -ErrorAction SilentlyContinue
    [void][Windows.MessageBox]::Show($_.Exception.Message, '轻羽代理控制台')
    exit 1
} finally {
    if ($locked) { try { $mutex.ReleaseMutex() } catch {} }
    $mutex.Dispose()
}
