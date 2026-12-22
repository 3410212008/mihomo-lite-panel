# Build the no-console launcher (Windows PowerShell 5.1 / .NET Framework csc.exe).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-launcher.ps1
# Output: <repo root>\MihomoLitePanel.exe
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root 'launcher\MihomoLitePanelLauncher.cs'
$icon = Join-Path $root 'assets\app.ico'
$output = Join-Path $root 'MihomoLitePanel.exe'
if (!(Test-Path -LiteralPath $source)) { throw '找不到 launcher\MihomoLitePanelLauncher.cs' }
if (!(Test-Path -LiteralPath $icon)) { throw '找不到 assets\app.ico（先运行 tools\generate-art.ps1）' }
$cscCandidates = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
)
$csc = $cscCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (!$csc) { throw '找不到 .NET Framework 4.x 的 csc.exe。' }
$args = @('/nologo', '/target:winexe', '/optimize+', ('/win32icon:"' + $icon + '"'), ('/out:"' + $output + '"'), '/r:System.Windows.Forms.dll', ('"' + $source + '"'))
& $csc @args
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $output)) { throw '启动器编译失败。' }
Write-Output ('built: ' + $output)
