# LocalRobloxRelay - lets Roblox Studio plugins read public *.roblox.com web APIs.
# Unofficial; not affiliated with or endorsed by Roblox Corporation. License: CC0 1.0.
#
# Studio's HttpService refuses roblox.com URLs; localhost is allowed. This relay
# listens on 127.0.0.1 only and forwards GET requests to *.roblox.com:
#
#   http://127.0.0.1:22600/catalog.roblox.com/v2/search/items/details?...
#   http://127.0.0.1:22600/health   -> {"name":"local-roblox-relay",...}
#
# Read-only and anonymous: GET only, roblox.com hosts only, no cookies are ever
# sent, so it can only see what a logged-out browser sees.
#
# Run:  powershell -ExecutionPolicy Bypass -File relay.ps1        (port 22600-22609)
#       powershell -ExecutionPolicy Bypass -File relay.ps1 -Port 23000
param([int]$Port = 0)

$ErrorActionPreference = 'Stop'
$NAME = 'local-roblox-relay'
$VERSION = 1
$PORT_BASE = 22600
$PORT_COUNT = 10
$CACHE_SECONDS = 30
$HOST_PATTERN = '^[a-z0-9-]+(\.[a-z0-9-]+)*\.roblox\.com$'

Add-Type -AssemblyName System.Net.Http
$handler = New-Object System.Net.Http.HttpClientHandler
$handler.UseCookies = $false
$handler.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
$client = New-Object System.Net.Http.HttpClient($handler)
$client.Timeout = [TimeSpan]::FromSeconds(15)
$client.DefaultRequestHeaders.UserAgent.ParseAdd('LocalRobloxRelay/1')
$cache = @{}

function Start-RelayListener {
	$candidates = if ($Port -gt 0) { @($Port) } else { $PORT_BASE..($PORT_BASE + $PORT_COUNT - 1) }
	foreach ($p in $candidates) {
		try {
			$l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $p)
			$l.Start()
			return @($l, $p)
		} catch {
			Write-Host "port $p is busy, trying the next one"
		}
	}
	throw "no free port in $($candidates -join ', ')"
}

function Send-Response($stream, [int]$code, [string]$reason, [string]$contentType, [byte[]]$body) {
	$head = "HTTP/1.1 $code $reason`r`nContent-Type: $contentType`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n"
	$headBytes = [System.Text.Encoding]::ASCII.GetBytes($head)
	$stream.Write($headBytes, 0, $headBytes.Length)
	if ($body.Length -gt 0) { $stream.Write($body, 0, $body.Length) }
	$stream.Flush()
}

function Send-Json($stream, [int]$code, [string]$reason, $obj) {
	$json = $obj | ConvertTo-Json -Compress
	Send-Response $stream $code $reason 'application/json; charset=utf-8' ([System.Text.Encoding]::UTF8.GetBytes($json))
}

$listener, $boundPort = Start-RelayListener
Write-Host "LocalRobloxRelay v$VERSION listening on http://127.0.0.1:$boundPort  (Ctrl+C to stop)"

try {
	while ($true) {
		$tcp = $listener.AcceptTcpClient()
		try {
			$tcp.ReceiveTimeout = 5000
			$stream = $tcp.GetStream()
			$reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::ASCII, $false, 4096, $true)
			$requestLine = $reader.ReadLine()
			while ($true) { $h = $reader.ReadLine(); if ($null -eq $h -or $h -eq '') { break } }
			if (-not $requestLine) { continue }
			$parts = $requestLine.Split(' ')
			$method, $target = $parts[0], $parts[1]

			if ($target -eq '/health') {
				Send-Json $stream 200 'OK' @{ name = $NAME; version = $VERSION; port = $boundPort }
				continue
			}
			if ($method -ne 'GET') {
				Send-Json $stream 405 'Method Not Allowed' @{ error = 'only GET is relayed' }
				continue
			}
			$rest = $target.TrimStart('/')
			$hostName = ($rest -split '[/?]', 2)[0].ToLowerInvariant()
			if ($hostName -notmatch $HOST_PATTERN) {
				Send-Json $stream 403 'Forbidden' @{ error = 'only *.roblox.com is relayed' }
				continue
			}
			$url = 'https://' + $rest
			$now = [DateTime]::UtcNow
			$hit = $cache[$url]
			if ($hit -and ($now - $hit.At).TotalSeconds -lt $CACHE_SECONDS) {
				Send-Response $stream 200 'OK' $hit.Type $hit.Body
				Write-Host "cache $url"
				continue
			}
			try {
				$resp = $client.GetAsync($url).GetAwaiter().GetResult()
				$body = $resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
				$type = if ($resp.Content.Headers.ContentType) { $resp.Content.Headers.ContentType.ToString() } else { 'application/octet-stream' }
				$code = [int]$resp.StatusCode
				if ($code -eq 200) {
					$cache[$url] = @{ At = $now; Type = $type; Body = $body }
					if ($cache.Count -gt 500) { $cache.Clear() }
				}
				Send-Response $stream $code $resp.ReasonPhrase $type $body
				Write-Host "$code $url"
			} catch {
				Send-Json $stream 502 'Bad Gateway' @{ error = $_.Exception.Message }
				Write-Host "502 $url  $($_.Exception.Message)"
			}
		} catch {
			Write-Host "request error: $($_.Exception.Message)"
		} finally {
			$tcp.Close()
		}
	}
} finally {
	$listener.Stop()
}
