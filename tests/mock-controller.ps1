param(
    [int]$Port,
    [string]$Secret = '',
    [string]$LogFile,
    [string]$StateFile,
    [string]$FlagsDir
)
# Minimal fake mihomo external-controller used by tests/run-tests.ps1 (localhost only).
$ErrorActionPreference = 'Stop'
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()

function Read-State {
    if (Test-Path -LiteralPath $StateFile) {
        return ([IO.File]::ReadAllText($StateFile) | ConvertFrom-Json)
    }
    return [pscustomobject]@{ mode = 'rule'; reloads = @(); patches = @() }
}
function Write-State($s) {
    [IO.File]::WriteAllText($StateFile, ($s | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
}
function Reply($ctx, [int]$code, $obj) {
    $ctx.Response.StatusCode = $code
    if ($code -ne 204 -and $null -ne $obj) {
        $bytes = [Text.Encoding]::UTF8.GetBytes(($obj | ConvertTo-Json -Compress))
        $ctx.Response.ContentType = 'application/json'
        $ctx.Response.ContentLength64 = $bytes.Length
        $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    }
    $ctx.Response.Close()
    try { [IO.File]::AppendAllText($LogFile, ("{0} {1} -> {2}`n" -f $ctx.Request.HttpMethod, $ctx.Request.RawUrl, $code)) } catch {}
}
function Has-Flag([string]$name) { return (Test-Path -LiteralPath (Join-Path $FlagsDir $name)) }

Write-State (Read-State)
while ($listener.IsListening) {
    $ctx = $null
    try { $ctx = $listener.GetContext() } catch { break }
    try {
        if (Has-Flag 'stop') { Reply $ctx 503 @{ message = 'stopping' }; break }
        if ($Secret) {
            $auth = $ctx.Request.Headers['Authorization']
            if ($auth -ne ('Bearer ' + $Secret)) { Reply $ctx 401 @{ message = 'unauthorized' }; continue }
        }
        $method = $ctx.Request.HttpMethod
        $path = $ctx.Request.Url.AbsolutePath
        $body = ''
        if ($ctx.Request.HasEntityBody) {
            $sr = New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)
            try { $body = $sr.ReadToEnd() } finally { $sr.Dispose() }
        }
        if ($path -eq '/version' -and $method -eq 'GET') {
            if (Has-Flag 'fail-version') { Reply $ctx 500 @{ message = 'boom' } }
            else { Reply $ctx 200 @{ meta = $true; version = 'v1.19.33-mock' } }
        } elseif ($path -eq '/configs' -and $method -eq 'GET') {
            if (Has-Flag 'fail-configs') { Reply $ctx 500 @{ message = 'boom' } }
            else {
                $s = Read-State
                Reply $ctx 200 @{ mode = $s.mode; 'mixed-port' = 7890; 'find-process-mode' = 'strict' }
            }
        } elseif ($path -eq '/configs' -and $method -eq 'PATCH') {
            if (Has-Flag 'fail-patch') { Reply $ctx 500 @{ message = 'boom' } }
            else {
                $j = $body | ConvertFrom-Json
                $s = Read-State
                $s.mode = [string]$j.mode
                $s.patches = @($s.patches) + [string]$j.mode
                Write-State $s
                Reply $ctx 204 $null
            }
        } elseif ($path -eq '/configs' -and $method -eq 'PUT') {
            if (Has-Flag 'fail-put') { Reply $ctx 500 @{ message = 'boom' } }
            else {
                $j = $body | ConvertFrom-Json
                if (!$j.path -or ![IO.File]::Exists([string]$j.path)) { Reply $ctx 400 @{ message = 'path not found' } }
                else {
                    $s = Read-State
                    $s.reloads = @($s.reloads) + [string]$j.path
                    Write-State $s
                    Reply $ctx 204 $null
                }
            }
        } elseif ($path -like '/proxies/*' -and $method -eq 'GET') {
            if (Has-Flag 'fail-proxies') { Reply $ctx 500 @{ message = 'boom' } }
            else { Reply $ctx 200 @{ name = 'PROXY'; now = 'example-socks' } }
        } else {
            Reply $ctx 404 @{ message = 'not found' }
        }
    } catch {
        try { if ($ctx) { $ctx.Response.StatusCode = 500; $ctx.Response.Close() } } catch {}
    }
}
try { $listener.Stop() } catch {}
