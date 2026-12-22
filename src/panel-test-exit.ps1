# Invoked only on demand, in a worker runspace. No config or credentials are read.
param($JobData, [Threading.CancellationToken]$Cancel, [string]$ProxyAddress)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http
$handler = [Net.Http.HttpClientHandler]::new()
$handler.Proxy = [Net.WebProxy]::new("http://$ProxyAddress",$false)
$handler.UseProxy = $true
$handler.AllowAutoRedirect = $false
$handler.UseCookies = $false
$http = [Net.Http.HttpClient]::new($handler)
$http.Timeout = [TimeSpan]::FromSeconds(10)
$http.MaxResponseContentBufferSize = 2200000
$http.DefaultRequestHeaders.Add('Cache-Control','no-cache')
$cf = 'https://speed.cloudflare.com/__down?bytes='
function Read-Geo($pending) {
    $response = $pending.GetAwaiter().GetResult()
    try {
        $null = $response.EnsureSuccessStatusCode()
        $data = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
        if (!$data.success -or !$data.ip) { throw 'No location' }
        $JobData.Address = [Net.IPAddress]::Parse($data.ip).ToString()
        $area = @($data.country,$data.region,$data.city) | Where-Object { $_ } | Select-Object -Unique
        if ($area) { $JobData.Area = $area -join ' · ' }
        $isp = if ($data.connection.isp) { $data.connection.isp } else { $data.connection.org }
        if ($data.connection.asn) { $isp = ("$isp  AS" + $data.connection.asn).Trim() }
        if ($isp) { $JobData.Network = $isp }
    } finally { $response.Dispose() }
}
function Measure-Sample([int]$Size) {
    $Cancel.ThrowIfCancellationRequested()
    $url = $cf + $Size + '&r=' + [guid]::NewGuid().ToString('N')
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $response = $http.GetAsync($url,$Cancel).GetAwaiter().GetResult()
    $watch.Stop()
    try {
        $null = $response.EnsureSuccessStatusCode()
        $actual = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult().Length
        if ($Size -ne $actual) { throw 'Unexpected length' }
        return [Math]::Max(0.001,$watch.Elapsed.TotalMilliseconds)
    } finally { $response.Dispose() }
}
try {
    $geo = $http.GetAsync('https://ipwho.is/?lang=zh-CN',$Cancel)
    $warm = $http.GetAsync(($cf+'1&r='+[guid]::NewGuid().ToString('N')),$Cancel)
    try { Read-Geo $geo }
    catch {
        $Cancel.ThrowIfCancellationRequested()
        try {
            $ip = $http.GetAsync('https://api.ipify.org',$Cancel).GetAwaiter().GetResult()
            try {
                $null=$ip.EnsureSuccessStatusCode()
                $JobData.Address = [Net.IPAddress]::Parse($ip.Content.ReadAsStringAsync().Result.Trim()).ToString()
            } finally { $ip.Dispose() }
        } catch {}
    }
    $Cancel.ThrowIfCancellationRequested()
    $JobData.Stage = '正在测量 HTTPS 延迟…'
    try {
        $r = $warm.GetAwaiter().GetResult()
        try { $null = $r.EnsureSuccessStatusCode() } finally { $r.Dispose() }
        $times = @(1..3 | ForEach-Object { Measure-Sample 1 } | Sort-Object)
        $JobData.Latency = '{0:N0} ms' -f $times[1]
        $JobData.Stage = '正在测试下载速度…'
        $length = 2000000
        $elapsed = Measure-Sample $length
        $mb = $length / ($elapsed * 1000.0)
        $JobData.Speed = '{0:N2} Mbps' -f ($mb * 8)
        $JobData.Rate = '{0:N2} MB/s' -f $mb
    } catch { $Cancel.ThrowIfCancellationRequested() }
} finally { $http.Dispose() }
