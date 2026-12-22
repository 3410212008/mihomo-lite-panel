# Local application discovery. Returned entries contain no command-line arguments.
param($JobData,[Threading.CancellationToken]$Cancel,[string]$Unused)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing,PresentationCore,WindowsBase
$found = @{}
$skip = '^(unins\d*|uninstall.*|update|updater|setup|msiexec|rundll32|explorer|conhost|wscript|cscript|mshta|dllhost|mihomolitepanellauncher|proxyPanelLauncher|applicationframehost|shellexperiencehost|startmenuexperiencehost|runtimebroker|searchhost|textinputhost|systemsettings|lockapp|backgroundtaskhost|ctfmon|sihost|taskhostw|svchost|dwm|winlogon|fontdrvhost|csrss|wininit|smss|sgrmbroker|audiodg|securityhealthsystray)\.exe$'
function Add-Candidate([string]$File,[string]$Title,[int]$Rank,[bool]$Open=$false) {
    if (!$File -or $File -notmatch '^[a-z]:\\.*\.exe$' -or $Title -match '(卸载|移除安装|解除安装|uninstall|unins\d+|^remove )') { return }
    $key = [IO.Path]::GetFileName($File)
    if ($key -match $skip -or $key -match '[\p{Cc},#\u2028\u2029]' -or $key -eq '.exe') { return }
    $prior = $found[$key]
    if ($prior -and $prior.Rank -ge $Rank) {
        if ($Open) { $prior.Running=$true }
        return
    }
    if (![IO.File]::Exists($File)) { return }
    if (!$Title) {
        try { $Title = [Diagnostics.FileVersionInfo]::GetVersionInfo($File).FileDescription } catch {}
    }
    if ([string]::IsNullOrWhiteSpace($Title)) { $Title = [IO.Path]::GetFileNameWithoutExtension($key) }
    $found[$key] = [pscustomobject]@{
        Name=$Title.Trim(); Exe=$key; Path=$File; Rank=$Rank
        Running=($Open -or $prior.Running); Chosen=$false; Icon=$null
    }
}

$session = [Diagnostics.Process]::GetCurrentProcess().SessionId
foreach ($p in Get-Process) {
    $Cancel.ThrowIfCancellationRequested()
    try {
        if ($p.SessionId -ne $session) { continue }
        $path = $p.Path
        if (!$path -or ($path.StartsWith($env:windir,[StringComparison]::OrdinalIgnoreCase) -and $p.MainWindowHandle -eq 0)) { continue }
        Add-Candidate $path '' 2 $true
    } catch {}
}
$JobData.Stage = '正在读取开始菜单…'
$shell = New-Object -ComObject WScript.Shell
foreach ($folder in 'Programs','CommonPrograms','DesktopDirectory','CommonDesktopDirectory') {
    $dir = [Environment]::GetFolderPath($folder)
    if (!$dir -or $dir -notmatch '^[a-z]:\\') { continue }
    foreach ($lnk in Get-ChildItem -LiteralPath $dir -Filter '*.lnk' -Recurse:($folder -like '*Programs') -File -ErrorAction SilentlyContinue) {
        $Cancel.ThrowIfCancellationRequested()
        try {
            $path = $shell.CreateShortcut($lnk.FullName).TargetPath
            Add-Candidate $path $lnk.BaseName 3
        } catch {}
    }
}
foreach ($base in 'HKCU:\Software','HKLM:\Software','HKLM:\Software\WOW6432Node') {
    $location = Join-Path $base 'Microsoft\Windows\CurrentVersion\App Paths'
    foreach ($key in Get-ChildItem -LiteralPath $location -ErrorAction SilentlyContinue) {
        $Cancel.ThrowIfCancellationRequested()
        try { Add-Candidate ([string]$key.GetValue('')).Trim('"') '' 1 } catch {}
    }
}
$JobData.Stage = '正在查找商店应用…'
try {
    $packages = @{}
    foreach ($pkg in Get-AppxPackage -PackageTypeFilter Main -ErrorAction SilentlyContinue) {
        $packages[$pkg.PackageFamilyName]=$pkg
    }
    $manifests = @{}
    foreach ($app in Get-StartApps -ErrorAction SilentlyContinue) {
        $Cancel.ThrowIfCancellationRequested()
        if ($app.AppID -notmatch '^([^!]+)!(.+)$') { continue }
        $family=$Matches[1]; $id=$Matches[2]; $pkg=$packages[$family]
        if (!$pkg.InstallLocation -or $pkg.InstallLocation -like "$env:windir\*") { continue }
        try {
            if (!$manifests.ContainsKey($family)) {
                $manifest=Get-AppxPackageManifest -Package $pkg.PackageFullName
                $manifests[$family]=$manifest.Package.Applications.Application
            }
            foreach ($entry in $manifests[$family]) {
                if ($entry.Id -eq $id -and $entry.Executable) {
                    Add-Candidate (Join-Path $pkg.InstallLocation $entry.Executable) $app.Name 4
                }
            }
        } catch {}
    }
} catch {}
$JobData.Preview = @($found.Values | Sort-Object @{Expression='Running';Descending=$true}, Name, Exe)
$JobData.Stage = '正在加载应用图标…'
foreach ($item in $found.Values) {
    $Cancel.ThrowIfCancellationRequested()
    try {
        $ico = [Drawing.Icon]::ExtractAssociatedIcon($item.Path)
        try {
            $bmp = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($ico.Handle,[Windows.Int32Rect]::Empty,[Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
            $bmp.Freeze()
            $item.Icon=$bmp
        } finally { $ico.Dispose() }
    } catch {}
}
$JobData.Apps = @($found.Values | Sort-Object @{Expression='Running';Descending=$true}, Name, Exe)

