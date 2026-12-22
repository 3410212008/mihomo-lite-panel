# Mihomo Lite Panel - shared core logic (no UI). Dot-sourced by MihomoLitePanel.ps1.
# Requires Windows PowerShell 5.1 (tested) and mihomo >= 1.18 with external-controller.

$ErrorActionPreference = 'Stop'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false, $true)
$RegPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$BeginMark = '# >>> APP-PROXY-BEGIN >>>'
$EndMark = '# <<< APP-PROXY-END <<<'
$script:AppRoot = Split-Path -Parent $PSScriptRoot
$script:DefaultDataDir = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'MihomoLitePanel'

function Initialize-Paths([string]$DataDir) {
    if ([string]::IsNullOrWhiteSpace($DataDir)) { $DataDir = [Environment]::GetEnvironmentVariable('MIHOMO_LITE_PANEL_HOME') }
    if ([string]::IsNullOrWhiteSpace($DataDir)) { $DataDir = $script:DefaultDataDir }
    $script:DataDir = [IO.Path]::GetFullPath($DataDir)
    $script:SettingsPath = Join-Path $script:DataDir 'settings.json'
    $script:StatePath = Join-Path $script:DataDir 'state.json'
    $script:ThemePath = Join-Path $script:DataDir 'theme.json'
    $script:CoreHome = Join-Path $script:DataDir 'core'
    $script:ActiveConf = Join-Path $script:CoreHome 'config.active.yaml'
    $script:PidFile = Join-Path $script:CoreHome 'core.pid'
    $script:LogDir = Join-Path $script:DataDir 'logs'
}

function Ensure-DataDirs {
    foreach ($d in $script:DataDir, $script:CoreHome, $script:LogDir) {
        if (!(Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Force -Path $d) }
    }
}

function New-DefaultSettings {
    return [pscustomobject]@{
        corePath          = ''
        profilePath       = ''
        controller        = '127.0.0.1:9099'
        secret            = ''
        mixedPort         = 7890
        proxyGroup        = 'PROXY'
        manageSystemProxy = $true
    }
}

function Assert-Settings($s) {
    if ($null -eq $s -or $s -is [array]) { throw '配置格式错误。' }
    if ($s.corePath -isnot [string] -or !$s.corePath.Trim()) { throw '请填写 mihomo 核心程序路径。' }
    if ($s.profilePath -isnot [string] -or !$s.profilePath.Trim()) { throw '请填写基础配置文件路径。' }
    if ($s.controller -isnot [string] -or !$s.controller.Trim()) { throw '请填写控制器地址，例如 127.0.0.1:9099。' }
    $raw = $s.controller.Trim()
    if ($raw -notmatch '^https?://') { $raw = 'http://' + $raw }
    $uri = $null
    if (![Uri]::TryCreate($raw, [UriKind]::Absolute, [ref]$uri) -or $uri.Port -lt 1 -or $uri.Port -gt 65535) {
        throw '控制器地址格式错误，应为 127.0.0.1:9099 或 http://127.0.0.1:9099。'
    }
    if ($s.secret -isnot [string]) { throw 'Secret 格式错误。' }
    if ($s.mixedPort -isnot [int] -and $s.mixedPort -isnot [long]) { throw '本地代理端口必须是整数。' }
    if ([int]$s.mixedPort -lt 1 -or [int]$s.mixedPort -gt 65535) { throw '本地代理端口必须在 1-65535 之间。' }
    if ($s.proxyGroup -isnot [string] -or !$s.proxyGroup.Trim() -or $s.proxyGroup.Length -gt 64 -or $s.proxyGroup -match '[,;#\r\n]') {
        throw '代理组名称格式错误。请填写配置文件中已存在的代理组或节点名。'
    }
    if ($s.manageSystemProxy -isnot [bool]) { throw '系统代理托管选项格式错误。' }
}

function Read-Settings {
    if (!(Test-Path -LiteralPath $script:SettingsPath)) { return $null }
    try {
        $s = [IO.File]::ReadAllText($script:SettingsPath, $Utf8NoBom) | ConvertFrom-Json
        Assert-Settings $s
        return $s
    } catch {
        throw 'settings.json 无法读取或格式错误，原文件已保留。请在设置中重新填写。'
    }
}

function Write-JsonFile($Path, $Data) {
    Write-Atomic $Path $Utf8NoBom.GetBytes(($Data | ConvertTo-Json -Depth 8))
}

function Write-Atomic([string]$Path, [byte[]]$Bytes) {
    $dir = Split-Path -Parent $Path
    if ($dir -and !(Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Force -Path $dir) }
    $temp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllBytes($temp, $Bytes)
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp, $Path, [NullString]::Value) }
        else { [IO.File]::Move($temp, $Path) }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function New-DefaultState {
    $apps = @(
        [pscustomobject]@{ name = 'Microsoft Edge';   exes = @('msedge.exe');           proxy = $true },
        [pscustomobject]@{ name = 'Google Chrome';    exes = @('chrome.exe');           proxy = $true },
        [pscustomobject]@{ name = 'Mozilla Firefox';  exes = @('firefox.exe');          proxy = $true },
        [pscustomobject]@{ name = 'Windows 终端';     exes = @('WindowsTerminal.exe');  proxy = $true },
        [pscustomobject]@{ name = 'Visual Studio Code'; exes = @('Code.exe');           proxy = $true },
        [pscustomobject]@{ name = 'Steam';            exes = @('steam.exe');            proxy = $true },
        [pscustomobject]@{ name = 'Telegram';         exes = @('Telegram.exe');         proxy = $true },
        [pscustomobject]@{ name = 'Discord';          exes = @('Discord.exe');          proxy = $true },
        [pscustomobject]@{ name = '微信';             exes = @('WeChat.exe', 'Weixin.exe'); proxy = $true },
        [pscustomobject]@{ name = 'QQ';               exes = @('QQ.exe');               proxy = $true }
    )
    return [pscustomobject]@{ master = $true; apps = $apps }
}

function Assert-ExeName($Name) {
    if ($Name -isnot [string] -or $Name -notmatch '^.+\.exe$' -or
        $Name.Length -gt 255 -or $Name.Trim() -cne $Name -or
        $Name -match '[\p{Cc},#\\/:*?"<>|\u0085\u2028\u2029]') {
        throw '请输入有效的进程文件名，例如 foo.exe。不能包含逗号、井号、斜杠或换行。'
    }
}

function Assert-State($s) {
    if ($null -eq $s -or $s -is [array] -or $s.master -isnot [bool] -or $s.apps -isnot [array]) {
        throw '总开关或应用列表格式错误。'
    }
    $seen = @{}
    foreach ($app in $s.apps) {
        if ($null -eq $app -or $app.proxy -isnot [bool] -or $app.exes -isnot [array] -or !$app.exes.Count -or
            $app.name -isnot [string] -or !$app.name.Trim()) { throw '应用条目格式错误。' }
        foreach ($n in $app.exes) {
            Assert-ExeName $n
            if ($seen.ContainsKey($n)) { throw "进程 $n 已在列表中。" }
            $seen[$n] = $true
        }
    }
    if ($null -ne $s.previousServer -and $s.previousServer -isnot [string]) { throw '旧系统代理地址格式错误。' }
}

function Read-State {
    if (!(Test-Path -LiteralPath $script:StatePath)) { return New-DefaultState }
    try {
        $s = [IO.File]::ReadAllText($script:StatePath, $Utf8NoBom) | ConvertFrom-Json
        Assert-State $s
        return $s
    } catch {
        throw 'state.json 无法读取或格式错误，原文件已保留。请修复或删除后重试。'
    }
}

function Copy-State($s) { return ($s | ConvertTo-Json -Depth 8 | ConvertFrom-Json) }

function Get-ApiBase {
    $raw = $script:Settings.controller.Trim().TrimEnd('/')
    if ($raw -notmatch '^https?://') { $raw = 'http://' + $raw }
    return $raw
}

function Get-ProxyEndpoint { return ('127.0.0.1:' + [int]$script:Settings.mixedPort) }

# Build the active config text: base profile (never modified) + generated APP-PROXY block.
function Rebuild-ActiveConfig($settings, $state) {
    Assert-State $state
    $text = [IO.File]::ReadAllText($settings.profilePath, $Utf8NoBom)
    if ($text -match 'APP-PROXY-(BEGIN|END)') {
        throw '基础配置文件里已经包含 APP-PROXY 标记块，已停止写入。请换用不含标记的原始配置。'
    }
    $builtin = 'GLOBAL', 'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'COMPATIBLE'
    $group = $settings.proxyGroup.Trim()
    if ($builtin -notcontains $group) {
        $gpattern = '(?m)^[ \t]*-[ \t]*name:[ \t]*["'']?' + [regex]::Escape($group) + '["'']?[ \t]*\r?$'
        if ($text -notmatch $gpattern) {
            throw "基础配置中找不到代理组或节点「$group」。请确认它已在 proxy-groups 或 proxies 中定义，或在设置里改成正确的名称。"
        }
    }
    $rulesMatch = [regex]::Match($text, '(?m)^rules:[ \t]*\r?$')
    if (!$rulesMatch.Success) { throw '基础配置中找不到 rules: 段，无法注入应用规则。' }
    $tail = $text.Substring($rulesMatch.Index + $rulesMatch.Length)
    $m = [regex]::Match($tail, '(?m)^([ \t]*)-\s*MATCH,[^\r\n]*$')
    if (!$m.Success) { throw '基础配置的 rules 段里找不到 MATCH 规则，无法注入应用规则。' }
    $indent = $m.Groups[1].Value
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = @(
        $indent + $BeginMark,
        $indent + '# Generated by Mihomo Lite Panel. Do not edit this block by hand.',
        $indent + '# Checked = proxy group, unchecked = DIRECT.'
    )
    foreach ($app in $state.apps) {
        $target = if ($app.proxy) { $group } else { 'DIRECT' }
        foreach ($n in $app.exes) { $lines += ($indent + '- PROCESS-NAME,' + $n + ',' + $target) }
    }
    $lines += ($indent + $EndMark)
    $insertAt = $rulesMatch.Index + $rulesMatch.Length + $m.Index
    $block = ($lines -join $nl) + $nl
    return $text.Substring(0, $insertAt) + $block + $text.Substring($insertAt)
}

# ---------- controller HTTP (never uses environment/system proxy) ----------
function Invoke-Controller($Method, $Route, $Body = $null, [int]$Timeout = 3000) {
    $req = [Net.HttpWebRequest]::Create((Get-ApiBase) + $Route)
    $req.Proxy = $null
    $req.AllowAutoRedirect = $false
    $req.Method = $Method
    $req.Timeout = $req.ReadWriteTimeout = $Timeout
    if ($script:Settings.secret) { $req.Headers.Add('Authorization', 'Bearer ' + $script:Settings.secret) }
    $res = $null
    try {
        if ($null -ne $Body) {
            $bytes = $Utf8NoBom.GetBytes(($Body | ConvertTo-Json -Compress))
            $req.ContentType = 'application/json'
            $req.ContentLength = $bytes.Length
            $stream = $req.GetRequestStream()
            try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
        }
        $res = $req.GetResponse()
        $code = [int]$res.StatusCode
        if ($Method -eq 'GET' -and $code -eq 200) {
            $reader = [IO.StreamReader]::new($res.GetResponseStream(), $Utf8NoBom)
            try { return ($reader.ReadToEnd() | ConvertFrom-Json) }
            catch { throw '控制器返回的数据格式异常。' }
            finally { $reader.Dispose() }
        }
        if ($Method -eq 'GET' -or $code -ne 204) { throw "控制器 $Route 返回 HTTP $code。" }
    } catch [Net.WebException] {
        $err = $_.Exception
        if ($null -ne $err.Response) {
            $httpCode = [int]$err.Response.StatusCode
            $err.Response.Dispose()
            if ($httpCode -eq 401 -or $httpCode -eq 403) { throw "控制器认证失败（HTTP $httpCode），请检查 Secret。" }
            throw "控制器 $Route 返回 HTTP $httpCode。"
        }
        if ($Route -eq '/version' -and $err.Status -eq 'ConnectFailure' -and
            $err.GetBaseException().SocketErrorCode -eq 'ConnectionRefused') { return $null }
        throw "控制器 $Route 请求失败 ($($err.Status))。"
    } finally { if ($res) { $res.Dispose() } }
}

function Test-LocalPortListening([int]$Port) {
    $ports = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    return ($Port -in $ports.Port)
}

function Get-Version {
    $uri = [Uri](Get-ApiBase)
    $isLocal = $uri.Host -in '127.0.0.1', 'localhost', '::1'
    if ($isLocal -and !(Test-LocalPortListening $uri.Port)) { return $null }
    $v = Invoke-Controller GET '/version'
    if ($null -eq $v) { return $null }
    if (!$v.version -or !$v.meta) { throw '控制器未返回有效的 mihomo 版本信息。' }
    return [string]$v.version
}

function Get-CoreConfig {
    $cfg = Invoke-Controller GET '/configs'
    if ($cfg.mode -notin 'rule', 'global', 'direct') { throw '控制器返回的模式无效。' }
    return $cfg
}

function Set-Mode($Mode) {
    Invoke-Controller PATCH '/configs' @{ mode = $Mode } 6000
    if ((Get-CoreConfig).mode -ne $Mode) { throw "核心未切换到 $Mode 模式。" }
}

function Reload-Config {
    Invoke-Controller PUT '/configs?force=true' @{ path = $script:ActiveConf } 15000
}

function Test-PanelProcess {
    if (!(Test-Path -LiteralPath $script:PidFile)) { return $false }
    $number = 0
    if (![int]::TryParse([IO.File]::ReadAllText($script:PidFile).Trim(), [ref]$number)) { return $false }
    $p = Get-Process -Id $number -ErrorAction SilentlyContinue
    if (!$p) { return $false }
    try {
        $expected = [IO.Path]::GetFullPath($script:Settings.corePath)
        return ([string]::Equals($p.Path, $expected, [StringComparison]::OrdinalIgnoreCase))
    } catch { return $false }
}

function Ensure-Core($tx) {
    if (Test-PanelProcess) { throw '核心进程仍在运行，但控制器没有响应。请查看日志或手动结束该进程。' }
    $exe = $script:Settings.corePath
    if (![IO.File]::Exists($exe)) { throw "找不到 mihomo 核心程序：$exe" }
    Ensure-DataDirs
    $logOut = Join-Path $script:LogDir 'core.out.log'
    $arguments = '-f "{0}" -d "{1}"' -f $script:ActiveConf, $script:CoreHome
    $envSave = @{}
    try {
        foreach ($key in 'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY') {
            $envSave[$key] = [Environment]::GetEnvironmentVariable($key)
            [Environment]::SetEnvironmentVariable($key, $null)
        }
        $tx.started = Start-Process -FilePath $exe -ArgumentList $arguments -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput $logOut -RedirectStandardError ($logOut + '.err')
    } finally {
        foreach ($k in $envSave.Keys) { [Environment]::SetEnvironmentVariable($k, $envSave[$k]) }
    }
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 300
        if ($tx.started.HasExited) { throw '核心启动失败，请查看 logs\core.out.log.err。' }
        if (Get-Version) { [void](Get-CoreConfig); return }
    }
    throw '等待核心启动超时。请查看 logs\core.out.log.err。'
}

# ---------- Windows system proxy (HKCU) ----------
function Get-SystemProxy {
    $reg = Get-ItemProperty -LiteralPath $RegPath
    return [pscustomobject]@{ enabled = ($reg.ProxyEnable -eq 1); server = $reg.ProxyServer }
}

function Write-SystemProxy($enabled, $server) {
    if (!('NetRefresh.WinInet' -as [type])) {
        Add-Type -Namespace NetRefresh -Name WinInet -MemberDefinition '[DllImport("wininet.dll", SetLastError=true)] public static extern bool InternetSetOption(IntPtr h, int o, IntPtr b, int l);'
    }
    if (!$enabled) { Set-ItemProperty -LiteralPath $RegPath -Name ProxyEnable -Value 0 -Type DWord }
    if ($null -ne $server) {
        Set-ItemProperty -LiteralPath $RegPath -Name ProxyServer -Value $server -Type String
    } elseif ($null -ne (Get-SystemProxy).server) {
        Remove-ItemProperty -LiteralPath $RegPath -Name ProxyServer
    }
    if ($enabled) { Set-ItemProperty -LiteralPath $RegPath -Name ProxyEnable -Value 1 -Type DWord }
    foreach ($opt in 39, 37) {
        if (![NetRefresh.WinInet]::InternetSetOption([IntPtr]::Zero, $opt, [IntPtr]::Zero, 0)) { throw 'Windows 代理设置刷新失败。' }
    }
    $actual = Get-SystemProxy
    if ($actual.enabled -ne $enabled -or $actual.server -ne $server) { throw '系统代理设置未生效。' }
}

function Set-SysProxy($s, $old, $tx) {
    if (!$script:Settings.manageSystemProxy) { return }
    $endpoint = Get-ProxyEndpoint
    if ($old.enabled -and $old.server -ne $endpoint) { throw '其他系统代理正在使用，请先关闭它，或把本面板设置改为不托管系统代理。' }
    if ($s.master) {
        if ($old.server -ne $endpoint) {
            $s | Add-Member -NotePropertyName previousServer -NotePropertyValue $old.server -Force
        }
        if (!$old.enabled -or $old.server -ne $endpoint) {
            $tx.reg = $true
            Write-SystemProxy $true $endpoint
        }
    } else {
        if ($old.server -eq $endpoint) {
            $server = if ($s.PSObject.Properties['previousServer']) { $s.previousServer } else { $null }
            if ($old.enabled -or $server -ne $old.server) {
                $tx.reg = $true
                Write-SystemProxy $false $server
            }
        }
        $s.PSObject.Properties.Remove('previousServer')
    }
}

# ---------- status ----------
function Get-StatusSnapshot {
    $reg = Get-SystemProxy
    $ver = $mode = $group = $problem = ''
    try {
        $ver = Get-Version
        if ($ver) {
            $mode = (Get-CoreConfig).mode
            $gname = $script:Settings.proxyGroup.Trim()
            $resp = Invoke-Controller GET ('/proxies/' + [Uri]::EscapeDataString($gname))
            if ($null -eq $resp) { throw "找不到代理组「$gname」。" }
            $group = [string]$resp.now
            if (!$group) { $group = $gname }
        } elseif (Test-PanelProcess) { throw '控制器离线，核心进程仍在运行。' }
    } catch { $problem = $_.Exception.Message }
    $endpoint = Get-ProxyEndpoint
    if ($script:Settings.manageSystemProxy) {
        $ours = ($reg.enabled -and $reg.server -eq $endpoint)
        $sys = if (!$reg.enabled) { '系统代理已关闭' } elseif ($ours) { "系统代理  $endpoint" } else { '其他系统代理正在使用' }
    } else {
        $ours = $true
        $sys = "系统代理未托管（请手动指向 $endpoint）"
    }
    $active = $ours -and $mode -eq 'rule' -and !$problem -and $group -ne 'DIRECT'
    $badge = if ($problem) { '控制器异常' }
        elseif ($script:Settings.manageSystemProxy -and $reg.enabled -and !$ours) { '其他代理已开启' }
        elseif (!$ver -and $script:Settings.manageSystemProxy) { '核心未启动' }
        elseif ($active) { '规则代理已开启' }
        elseif ($mode -eq 'global') { '核心为全局模式' }
        elseif ($mode -eq 'rule' -and $ours) { '出口组为直连' }
        elseif ($mode -eq 'rule') { '系统代理已关闭' }
        elseif ($ours -and $mode -eq 'direct') { '核心直连中' }
        else { '全部直连' }
    $core = if ($ver) { "Mihomo  $ver  ·  $mode" } elseif ($problem) { '控制器不可用' } else { '核心已停止' }
    [pscustomobject]@{
        Badge = $badge; Core = $core; System = $sys; Group = $group; Problem = $problem
        Active = $active
        Direct = (!$problem -and !$ver -and !$script:Settings.manageSystemProxy) -or ($script:Settings.manageSystemProxy -and !$reg.enabled -and !$problem -and (!$ver -or $mode -eq 'direct'))
        Master = ($ours -and $mode -eq 'rule')
    }
}

# ---------- transactional apply ----------
function Save-TransactionFile($tx, $path, [byte[]]$bytes) {
    $old = $null
    if ([IO.File]::Exists($path)) {
        $old = [IO.File]::ReadAllBytes($path)
        if ([Linq.Enumerable]::SequenceEqual([byte[]]$old, $bytes)) { return }
    }
    Write-Atomic $path $bytes
    $tx.files.Add(@{ path = $path; old = $old })
}

function Apply-State($s, [switch]$AppsOnly) {
    Assert-State $s
    $tx = @{ files = [Collections.Generic.List[object]]::new(); reg = $false; core = $false; started = $null }
    $old = Get-SystemProxy
    $oldMode = $null
    try {
        $yaml = Rebuild-ActiveConfig $script:Settings $s
        $online = [bool](Get-Version)
        if ($online) { $oldMode = (Get-CoreConfig).mode }
        elseif (Test-PanelProcess) { throw '核心正在运行但控制器离线，无法确认当前模式。' }
        if ($AppsOnly) {
            if (!$script:Settings.manageSystemProxy) {
                if ($online -and $oldMode -eq 'rule') { $s.master = $true }
                elseif (!$online -or $oldMode -eq 'direct') { $s.master = $false }
                else { throw '当前核心模式与面板状态不一致，请先选择总开关。' }
            } elseif ($old.enabled -and $old.server -eq (Get-ProxyEndpoint) -and $oldMode -eq 'rule') { $s.master = $true }
            elseif (!$old.enabled -and (!$online -or $oldMode -eq 'direct')) { $s.master = $false }
            else { throw '当前系统代理与核心状态不一致，请先选择总开关。' }
        }
        Ensure-DataDirs
        $bytes = $Utf8NoBom.GetBytes($yaml)
        Save-TransactionFile $tx $script:ActiveConf $bytes
        if ($s.master -and !$online) {
            Ensure-Core $tx
            Save-TransactionFile $tx $script:PidFile ([Text.Encoding]::ASCII.GetBytes([string]$tx.started.Id))
        }
        if ($online -or $s.master) {
            $tx.core = $true
            Reload-Config
            if ($s.master) { Set-Mode 'rule' } else { Set-Mode 'direct' }
        }
        Set-SysProxy $s $old $tx
        Save-TransactionFile $tx $script:StatePath $Utf8NoBom.GetBytes(($s | ConvertTo-Json -Depth 8))
    } catch {
        $reason = $_.Exception.Message
        $failed = @()
        if ($tx.reg) {
            try { Write-SystemProxy $old.enabled $old.server } catch { $failed += '系统代理' }
        }
        if ($tx.started) {
            try {
                if (!$tx.started.HasExited) { $tx.started.Kill(); if (!$tx.started.WaitForExit(4000)) { throw 'timeout' } }
            } catch { $failed += '新启动的核心' }
        }
        for ($i = $tx.files.Count - 1; $i -ge 0; $i--) {
            $item = $tx.files[$i]
            try {
                if ($null -eq $item.old) { [IO.File]::Delete($item.path) }
                else { Write-Atomic $item.path $item.old }
            } catch { $failed += [IO.Path]::GetFileName($item.path) }
        }
        if ($tx.core -and $oldMode) {
            try { Reload-Config } catch { $failed += '核心规则' }
            try { Set-Mode $oldMode } catch { $failed += '核心模式' }
        }
        if ($failed.Count) { $reason += "`n以下项目未能确认恢复，请检查：" + ($failed -join '、') }
        throw $reason
    }
}

# ---------- theme / cover preference ----------
function Read-Theme {
    if (!(Test-Path -LiteralPath $script:ThemePath)) { return [pscustomobject]@{ preset = 'night'; path = '' } }
    try {
        $t = [IO.File]::ReadAllText($script:ThemePath, $Utf8NoBom) | ConvertFrom-Json
        if ($t.preset -notin 'night', 'stars', 'custom') { throw 'bad preset' }
        if ($t.preset -eq 'custom' -and ([string]::IsNullOrWhiteSpace([string]$t.path) -or ![IO.File]::Exists([string]$t.path))) { throw 'missing file' }
        return [pscustomobject]@{ preset = [string]$t.preset; path = [string]$t.path }
    } catch {
        throw 'theme.json 无法读取或格式错误，原文件已保留。'
    }
}

function Write-Theme($preset, $path) {
    if ($preset -notin 'night', 'stars', 'custom') { throw '无效的封面预设。' }
    if ($preset -eq 'custom' -and ([string]::IsNullOrWhiteSpace([string]$path) -or ![IO.File]::Exists([string]$path))) { throw '自定义封面文件不存在。' }
    Ensure-DataDirs
    Write-JsonFile $script:ThemePath @{ preset = $preset; path = [string]$path }
}

# ---------- exit IP test ----------
function Test-Exit {
    $r = [Net.HttpWebRequest]::Create('https://api.ipify.org')
    $r.Proxy = [Net.WebProxy]::new(('http://' + (Get-ProxyEndpoint)), $false)
    $r.Timeout = $r.ReadWriteTimeout = 8000
    $res = $r.GetResponse()
    try {
        $reader = [IO.StreamReader]::new($res.GetResponseStream())
        try { $addr = $reader.ReadToEnd().Trim() } finally { $reader.Dispose() }
        return [Net.IPAddress]::Parse($addr).ToString()
    } finally { $res.Dispose() }
}
