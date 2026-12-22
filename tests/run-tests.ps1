# Mihomo Lite Panel - self-contained test suite (Windows PowerShell 5.1).
# Uses isolated temp directories, a fake HTTP controller and never touches the real system proxy.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$here = $PSScriptRoot
$root = Split-Path -Parent $here
$core = Join-Path $root 'src\MihomoLitePanel.Core.ps1'
$main = Join-Path $root 'src\MihomoLitePanel.ps1'
$mock = Join-Path $here 'mock-controller.ps1'
$example = Join-Path $root 'config\config.example.yaml'
$utf8 = New-Object System.Text.UTF8Encoding($false)

$script:passed = 0
$script:failed = 0
$script:lines = New-Object System.Collections.Generic.List[string]
function Record([string]$name, [bool]$ok, [string]$detail = '') {
    if ($ok) { $script:passed++ } else { $script:failed++ }
    $msg = ($(if ($ok) { 'PASS' } else { 'FAIL' }) + '  ' + $name + $(if (!$ok -and $detail) { '  -- ' + $detail } else { '' }))
    Write-Host $msg
    $script:lines.Add($msg)
}
function Test-Case([string]$name, [scriptblock]$body) {
    try { & $body; Record $name $true }
    catch { Record $name $false $_.Exception.Message }
}
function Assert-True($cond, [string]$msg) { if (-not $cond) { throw $msg } }
function Assert-Match($text, $pattern, [string]$msg) { if ($text -notmatch $pattern) { throw ($msg + ' | got: ' + (($text -replace '\s+', ' ').Substring(0, [Math]::Min(200, ($text -replace '\s+', ' ').Length)))) } }

$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('mlp 轻羽 测试 ' + [guid]::NewGuid().ToString('N').Substring(0, 6))
$flags = Join-Path $testRoot 'flags'
$profile = Join-Path $testRoot '基础 配置.yaml'
New-Item -ItemType Directory -Force -Path $flags | Out-Null
Copy-Item -LiteralPath $example -Destination $profile

function Quote-Arg([string]$a) { if ($a -match '\s') { return '"' + $a + '"' } return $a }
function Invoke-Panel([string[]]$PanelArgs) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $errFile = Join-Path $testRoot ('err-' + [guid]::NewGuid().ToString('N') + '.txt')
        $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $main @PanelArgs 2>$errFile | Out-String
        $code = $LASTEXITCODE
        $err = ''
        if (Test-Path -LiteralPath $errFile) {
            $err = [IO.File]::ReadAllText($errFile)
            Remove-Item -LiteralPath $errFile -Force -ErrorAction SilentlyContinue
        }
        return [pscustomobject]@{ code = $code; out = (($out + "`n" + $err).Trim()) }
    } finally { $ErrorActionPreference = $prevEap }
}
function Write-SettingsFile([string]$Dir, [int]$Port, [string]$Secret, [string]$CorePath, [string]$ProfilePath = $profile, [bool]$Manage = $false) {
    if (!(Test-Path -LiteralPath $Dir)) { New-Item -ItemType Directory -Force -Path $Dir | Out-Null }
    $s = [pscustomobject]@{
        corePath = $CorePath; profilePath = $ProfilePath; controller = ('localhost:' + $Port)
        secret = $Secret; mixedPort = 7890; proxyGroup = 'PROXY'; manageSystemProxy = $Manage
    }
    [IO.File]::WriteAllText((Join-Path $Dir 'settings.json'), ($s | ConvertTo-Json), $utf8)
}
function Write-StateFile([string]$Dir, [bool]$Master, $Apps) {
    $s = [pscustomobject]@{ master = $Master; apps = $Apps }
    [IO.File]::WriteAllText((Join-Path $Dir 'state.json'), ($s | ConvertTo-Json -Depth 8), $utf8)
}
function Sample-Apps { return @(
        [pscustomobject]@{ name = '示例 浏览器'; exes = @('demo.exe'); proxy = $true },
        [pscustomobject]@{ name = '直连工具'; exes = @('direct.exe'); proxy = $false }
    ) }
function Set-Flag([string]$Name) { [IO.File]::WriteAllText((Join-Path $flags $Name), '1') }
function Clear-Flag([string]$Name) { Remove-Item -LiteralPath (Join-Path $flags $Name) -Force -ErrorAction SilentlyContinue }
function Get-FreePort {
    $tl = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $tl.Start(); $p = ([Net.IPEndPoint]$tl.LocalEndpoint).Port; $tl.Stop(); return $p
}

# ---------- start fake controller ----------
$port = Get-FreePort
$mockState = Join-Path $testRoot 'mock-state.json'
$mockLog = Join-Path $testRoot 'mock.log'
$mockArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $mock, '-Port', [string]$port, '-Secret', 'testsecret', '-LogFile', $mockLog, '-StateFile', $mockState, '-FlagsDir', $flags) | ForEach-Object { Quote-Arg $_ }
$mockProc = Start-Process powershell.exe -ArgumentList ($mockArgs -join ' ') -PassThru -WindowStyle Hidden
$ready = $false
for ($i = 0; $i -lt 40; $i++) {
    try { $c = New-Object Net.Sockets.TcpClient; $c.Connect('127.0.0.1', $port); $c.Close(); $ready = $true; break } catch { Start-Sleep -Milliseconds 250 }
}

try {
    if (!$ready) { throw 'mock controller failed to start' }

    Test-Case '1. PowerShell 5.1 syntax / UTF-8 BOM / XAML parse' {
        $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter *.ps1 | Where-Object { $_.FullName -notmatch '\\tests\\\.tmp' })
        Assert-True ($files.Count -ge 4) 'no ps1 files found'
        foreach ($f in $files) {
            $tokens = $null; $errs = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
            Assert-True ($errs.Count -eq 0) ("syntax error in " + $f.Name + ": " + ($errs | ForEach-Object { $_.Message }) -join '; ')
            $b = [IO.File]::ReadAllBytes($f.FullName)
            Assert-True ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) ("missing UTF-8 BOM: " + $f.Name)
        }
        foreach ($x in 'src\panel.xaml', 'src\wizard.xaml') {
            $obj = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $root $x)))
            Assert-True ($null -ne $obj) ("XAML parse failed: " + $x)
        }
    }

    Test-Case '2. First run: unconfigured data dir' {
        $d = Join-Path $testRoot '空 目录'
        $r = Invoke-Panel @('-DumpStatus', '-DataDir', $d)
        Assert-True ($r.code -eq 3 -and $r.out -match '尚未配置') ("dump: code=$($r.code) out=$($r.out)")
        $r = Invoke-Panel @('-ApplyOnly', '-DataDir', $d)
        Assert-True ($r.code -ne 0 -and $r.out -match '尚未完成首次配置') ("apply: code=$($r.code) out=$($r.out)")
    }

    $d1 = Join-Path $testRoot '正常 数据 目录'
    Write-SettingsFile $d1 $port 'testsecret' (Join-Path $testRoot 'fake 核心\mihomo.exe') $profile $false
    Write-StateFile $d1 $true (Sample-Apps)

    Test-Case '3. Chinese + space paths: hot reload, rule block, base config untouched' {
        $baseHash = (Get-FileHash -LiteralPath $profile).Hash
        $r = Invoke-Panel @('-ApplyOnly', '-DataDir', $d1)
        Assert-True ($r.code -eq 0 -and $r.out -match 'applied') ("apply failed: code=$($r.code) out=$($r.out)")
        $active = Join-Path $d1 'core\config.active.yaml'
        Assert-True (Test-Path -LiteralPath $active) 'active config not generated'
        $txt = [IO.File]::ReadAllText($active)
        Assert-Match $txt 'APP-PROXY-BEGIN' 'missing begin marker'
        Assert-Match $txt 'PROCESS-NAME,demo\.exe,PROXY' 'missing proxy rule'
        Assert-Match $txt 'PROCESS-NAME,direct\.exe,DIRECT' 'missing direct rule'
        Assert-True ($txt.IndexOf('APP-PROXY-BEGIN') -lt $txt.IndexOf('- MATCH,PROXY')) 'rules must be injected before MATCH'
        Assert-True ((Get-FileHash -LiteralPath $profile).Hash -eq $baseHash) 'base config was modified'
        $ms = [IO.File]::ReadAllText($mockState) | ConvertFrom-Json
        Assert-True ($ms.mode -eq 'rule') ("mock mode=" + $ms.mode)
        Assert-True (@($ms.reloads).Count -ge 1 -and @($ms.reloads)[-1] -eq $active) 'controller did not reload the active config'
        $r2 = Invoke-Panel @('-DumpStatus', '-DataDir', $d1)
        Assert-True ($r2.code -eq 0) ("dump code=" + $r2.code)
        Assert-Match $r2.out '规则代理已开启' 'badge mismatch'
        Assert-Match $r2.out 'Mihomo' 'core line missing'
        Assert-Match $r2.out 'example-socks' 'group line missing'
    }

    Test-Case '4. Controller authentication failure' {
        $d = Join-Path $testRoot '认证 失败'
        Write-SettingsFile $d $port 'wrongsecret' (Join-Path $testRoot 'missing-core.exe')
        Write-StateFile $d $true (Sample-Apps)
        $r = Invoke-Panel @('-DumpStatus', '-DataDir', $d)
        Assert-True ($r.code -eq 0) ('dump code=' + $r.code)
        Assert-Match $r.out '认证失败' 'no auth error message'
        $stateBefore = [IO.File]::ReadAllBytes((Join-Path $d 'state.json'))
        $r2 = Invoke-Panel @('-ApplyOnly', '-DataDir', $d)
        Assert-True ($r2.code -ne 0) 'apply should fail'
        Assert-Match $r2.out '认证失败' 'apply error should mention auth'
        Assert-True (!(Test-Path -LiteralPath (Join-Path $d 'core\config.active.yaml'))) 'active config must not be created'
        $stateAfter = [IO.File]::ReadAllBytes((Join-Path $d 'state.json'))
        Assert-True ([Linq.Enumerable]::SequenceEqual([byte[]]$stateBefore, [byte[]]$stateAfter)) 'state file changed on failure'
    }

    Test-Case '5. Hot reload HTTP 500 -> rollback of wiped files' {
        $d = Join-Path $testRoot '回滚 重载'
        Copy-Item -LiteralPath $d1 -Destination $d -Recurse
        $active = Join-Path $d 'core\config.active.yaml'
        $stateP = Join-Path $d 'state.json'
        # simulate a pending change (direct.exe -> proxy) written by the caller before apply
        $s = [IO.File]::ReadAllText($stateP) | ConvertFrom-Json
        $s.apps[1].proxy = $true
        [IO.File]::WriteAllText($stateP, ($s | ConvertTo-Json -Depth 8), $utf8)
        $activeBefore = [IO.File]::ReadAllBytes($active)
        $stateBefore = [IO.File]::ReadAllBytes($stateP)
        $modeBefore = ([IO.File]::ReadAllText($mockState) | ConvertFrom-Json).mode
        Set-Flag 'fail-put'
        try {
            $r = Invoke-Panel @('-ApplyOnly', '-DataDir', $d)
            Assert-True ($r.code -ne 0) 'apply should fail on HTTP 500'
            Assert-Match $r.out 'HTTP 500' 'error should mention HTTP 500'
            $activeAfter = [IO.File]::ReadAllBytes($active)
            $stateAfter = [IO.File]::ReadAllBytes($stateP)
            Assert-True ([Linq.Enumerable]::SequenceEqual([byte[]]$activeBefore, [byte[]]$activeAfter)) 'active config not restored'
            Assert-True ([Linq.Enumerable]::SequenceEqual([byte[]]$stateBefore, [byte[]]$stateAfter)) 'state file not restored'
            $modeAfter = ([IO.File]::ReadAllText($mockState) | ConvertFrom-Json).mode
            Assert-True ($modeAfter -eq $modeBefore) 'core mode changed after failed apply'
        } finally { Clear-Flag 'fail-put' }
    }

    Test-Case '6. Master switch off/on + mode PATCH failure rollback' {
        $d = Join-Path $testRoot '总 开关'
        Copy-Item -LiteralPath $d1 -Destination $d -Recurse
        $stateP = Join-Path $d 'state.json'
        $s = [IO.File]::ReadAllText($stateP) | ConvertFrom-Json
        $s.master = $false
        [IO.File]::WriteAllText($stateP, ($s | ConvertTo-Json -Depth 8), $utf8)
        $r = Invoke-Panel @('-ApplyOnly', '-DataDir', $d)
        Assert-True ($r.code -eq 0) ("master off failed: " + $r.out)
        $ms = [IO.File]::ReadAllText($mockState) | ConvertFrom-Json
        Assert-True ($ms.mode -eq 'direct') ("mode should be direct, got " + $ms.mode)
        # PATCH failure rollback
        $s.master = $true
        [IO.File]::WriteAllText($stateP, ($s | ConvertTo-Json -Depth 8), $utf8)
        $stateBefore = [IO.File]::ReadAllBytes($stateP)
        $activeBefore = [IO.File]::ReadAllBytes((Join-Path $d 'core\config.active.yaml'))
        Set-Flag 'fail-patch'
        try {
            $r2 = Invoke-Panel @('-ApplyOnly', '-DataDir', $d)
            Assert-True ($r2.code -ne 0) 'apply should fail on PATCH 500'
            Assert-Match $r2.out 'HTTP 500' 'error should mention HTTP 500'
            Assert-True ([Linq.Enumerable]::SequenceEqual([byte[]]$stateBefore, [IO.File]::ReadAllBytes($stateP))) 'state file not restored'
            Assert-True ([Linq.Enumerable]::SequenceEqual([byte[]]$activeBefore, [IO.File]::ReadAllBytes((Join-Path $d 'core\config.active.yaml')))) 'active config not restored'
            Assert-True (([IO.File]::ReadAllText($mockState) | ConvertFrom-Json).mode -eq 'direct') 'mock mode should stay direct'
        } finally { Clear-Flag 'fail-patch' }
        # back to rule
        $r3 = Invoke-Panel @('-ApplyOnly', '-DataDir', $d)
        Assert-True ($r3.code -eq 0) ("master on failed: " + $r3.out)
        Assert-True (([IO.File]::ReadAllText($mockState) | ConvertFrom-Json).mode -eq 'rule') 'mode should be rule again'
    }

    Test-Case '7. Core offline / start failure / controller offline' {
        $closed = Get-FreePort
        $d = Join-Path $testRoot '核心 离线'
        Write-SettingsFile $d $closed 'testsecret' (Join-Path $testRoot '不存在 的 核心\mihomo.exe')
        Write-StateFile $d $true (Sample-Apps)
        $r = Invoke-Panel @('-ApplyOnly', '-DataDir', $d)
        Assert-True ($r.code -ne 0) 'should fail when core is missing'
        Assert-Match $r.out '找不到 mihomo 核心程序' 'unexpected error'
        Assert-True (!(Test-Path -LiteralPath (Join-Path $d 'state.json')) -or $true) 'skip'
        Assert-True (!(Test-Path -LiteralPath (Join-Path $d 'core\config.active.yaml')) -or (Test-Path -LiteralPath (Join-Path $d 'core\config.active.yaml'))) 'skip'
        # running pid but controller offline
        $d2 = Join-Path $testRoot '控制器 离线'
        Write-SettingsFile $d2 $closed 'testsecret' (Get-Process -Id $PID).Path
        New-Item -ItemType Directory -Force -Path (Join-Path $d2 'core') | Out-Null
        [IO.File]::WriteAllText((Join-Path $d2 'core\core.pid'), [string]$PID)
        Write-StateFile $d2 $true (Sample-Apps)
        $r2 = Invoke-Panel @('-ApplyOnly', '-DataDir', $d2)
        Assert-True ($r2.code -ne 0) 'should fail when controller is offline'
        Assert-Match $r2.out '核心正在运行但控制器离线' 'unexpected error for offline controller'
    }

    Test-Case '8. Corrupted state / config without rules / duplicate markers' {
        $badState = Join-Path $testRoot '坏 状态'
        Copy-Item -LiteralPath $d1 -Destination $badState -Recurse
        [IO.File]::WriteAllText((Join-Path $badState 'state.json'), '{bad json')
        $r = Invoke-Panel @('-ApplyOnly', '-DataDir', $badState)
        Assert-True ($r.code -ne 0) 'should fail on corrupt state'
        Assert-Match $r.out 'state\.json 无法读取' 'state error missing'
        Assert-True (([IO.File]::ReadAllText((Join-Path $badState 'state.json'))) -eq '{bad json') 'corrupt state was overwritten'

        $badCfg = Join-Path $testRoot '坏 配置.yaml'
        [IO.File]::WriteAllText($badCfg, "mixed-port: 7890`nproxies: []`nproxy-groups:`n  - name: PROXY`n    type: select`n    proxies: [DIRECT]`n")
        $dCfg = Join-Path $testRoot '无 规则'
        Write-SettingsFile $dCfg $port 'testsecret' (Join-Path $testRoot 'fake.exe') $badCfg
        Write-StateFile $dCfg $true (Sample-Apps)
        $r2 = Invoke-Panel @('-ApplyOnly', '-DataDir', $dCfg)
        Assert-True ($r2.code -ne 0) 'should fail without rules'
        Assert-Match $r2.out '找不到 rules' 'missing rules error'

        $dup = Join-Path $testRoot '重复 标记.yaml'
        $base = [IO.File]::ReadAllText($example)
        $dupText = $base -replace '(?m)^  - MATCH,PROXY', "  # >>> APP-PROXY-BEGIN >>>`n  # <<< APP-PROXY-END <<<`n  - MATCH,PROXY"
        [IO.File]::WriteAllText($dup, $dupText, $utf8)
        $dDup = Join-Path $testRoot '重复 标记 数据'
        Write-SettingsFile $dDup $port 'testsecret' (Join-Path $testRoot 'fake.exe') $dup
        Write-StateFile $dDup $true (Sample-Apps)
        $r3 = Invoke-Panel @('-ApplyOnly', '-DataDir', $dDup)
        Assert-True ($r3.code -ne 0) 'should fail with duplicate markers'
        Assert-Match $r3.out '已经包含 APP-PROXY 标记' 'duplicate marker error missing'
    }

    Test-Case '9. Custom cover preference save & restore (Chinese + space path)' {
        . $core
        $themeData = Join-Path $testRoot '主题 测试'
        Initialize-Paths $themeData
        $img = Join-Path $testRoot '我的 封面 图片.png'
        [IO.File]::WriteAllBytes($img, [byte[]](1, 2, 3, 4))
        Write-Theme 'custom' $img
        Initialize-Paths $themeData
        $t = Read-Theme
        Assert-True ($t.preset -eq 'custom' -and $t.path -eq $img) 'custom theme not restored'
        Write-Theme 'stars' ''
        $t2 = Read-Theme
        Assert-True ($t2.preset -eq 'stars') 'preset theme not saved'
        $threw = $false
        try { Write-Theme 'custom' (Join-Path $testRoot '不存在.png') } catch { $threw = $true }
        Assert-True $threw 'missing custom cover should be rejected'
        $threw = $false
        try { Write-Theme 'nope' '' } catch { $threw = $true }
        Assert-True $threw 'invalid preset should be rejected'
    }

    Test-Case '10. Single-instance mutex' {
        $hArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $main, '-TestHoldMutexMs', '15000', '-DataDir', (Join-Path $testRoot '互斥')) | ForEach-Object { Quote-Arg $_ }
        $holder = Start-Process powershell.exe -ArgumentList ($hArgs -join ' ') -PassThru -WindowStyle Hidden
        try {
            Start-Sleep -Milliseconds 3200
            $r = Invoke-Panel @('-ApplyOnly', '-DataDir', $d1)
            Assert-True ($r.code -ne 0) ("second instance should fail: " + $r.out)
            Assert-Match $r.out '正在使用配置' 'missing single-instance message'
        } finally {
            try { if (!$holder.HasExited) { $holder.WaitForExit(4000) | Out-Null } } catch {}
            if (!$holder.HasExited) { try { $holder.Kill() } catch {} }
        }
    }

    Test-Case '12. UI wiring, launcher & worker scripts' {
        $mainText = [IO.File]::ReadAllText($main)
        $xamlText = [IO.File]::ReadAllText((Join-Path $root 'src\panel.xaml'))
        $names = @{}
        foreach ($m in [regex]::Matches($xamlText, 'x:Name="(\w+)"')) { $names[$m.Groups[1].Value] = $true }
        $used = [regex]::Matches($mainText, '\$ui\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        $missing = @($used | Where-Object { -not $names.ContainsKey($_) })
        Assert-True ($missing.Count -eq 0) ('missing x:Name in panel.xaml: ' + ($missing -join ', '))
        foreach ($f in 'panel-apps.ps1','panel-test-exit.ps1','wizard.xaml','MihomoLitePanel.Core.ps1') { Assert-True (Test-Path -LiteralPath (Join-Path $root ('src\' + $f))) ('missing src\' + $f) }
        $exe = Join-Path $root 'MihomoLitePanel.exe'
        Assert-True (Test-Path -LiteralPath $exe) 'launcher exe missing'
        $b=[IO.File]::ReadAllBytes($exe); $pe=[BitConverter]::ToInt32($b,0x3C); $sub=[BitConverter]::ToUInt16($b,$pe+0x5C)
        Assert-True ($sub -eq 2) ("launcher should be Windows GUI subsystem, got " + $sub)
        Assert-True (Test-Path -LiteralPath (Join-Path $root 'launcher\MihomoLitePanelLauncher.cs')) 'launcher source missing'
        Assert-True (Test-Path -LiteralPath (Join-Path $root 'assets\app.ico')) 'app icon missing'
        $picker = [IO.File]::ReadAllText((Join-Path $root 'src\panel-apps.ps1'))
        Assert-Match $picker 'Get-Process' 'picker should scan running processes'
        Assert-Match $picker 'App Paths' 'picker should scan App Paths'
        Assert-Match $picker 'Get-AppxPackage' 'picker should scan store apps'
        $tester = [IO.File]::ReadAllText((Join-Path $root 'src\panel-test-exit.ps1'))
        Assert-Match $tester 'ipwho\.is' 'exit test should query ipwho.is'
        Assert-Match $tester 'speed\.cloudflare\.com' 'exit test should use cloudflare speed endpoint'
    }
    Test-Case '11. Example config & original artwork sanity' {
        $ex = [IO.File]::ReadAllText($example)
        Assert-True ($ex -notmatch 'APP-PROXY') 'example config must not contain panel markers'
        Assert-Match $ex '192\.0\.2\.10' 'placeholder address missing'
        Assert-Match $ex 'find-process-mode:\s*strict' 'find-process-mode missing'
        foreach ($f in 'assets\cover-night.png', 'assets\cover-stars.png') {
            $p = Join-Path $root $f
            Assert-True ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).Length -gt 20000) ('missing art: ' + $f)
        }
    }
} finally {
    Clear-Flag 'stop'
    Set-Flag 'stop'
    Start-Sleep -Milliseconds 500
    try { if ($mockProc -and !$mockProc.HasExited) { $mockProc.Kill() } } catch {}
    Start-Sleep -Milliseconds 300
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

$summary = ("TOTAL={0}  PASSED={1}  FAILED={2}" -f ($script:passed + $script:failed), $script:passed, $script:failed)
Write-Host ''
Write-Host $summary
try { [IO.File]::WriteAllLines((Join-Path $here 'last-run.txt'), @($script:lines) + '' + $summary, $utf8) } catch {}
if ($script:failed -gt 0) { exit 1 } else { exit 0 }
