# BeamHost: host your own BeamNG.drive (BeamMP) server from this PC.
# A small local web app: this script is the server (127.0.0.1 only), ui\index.html is the window. ASCII only.
param([switch]$NoWindow, [string]$Data = '', [switch]$Updated, [switch]$StartServer)   # the last two: after an update, the old window is still open

$ErrorActionPreference = 'Stop'
$AppName = 'VedsNG Manager'   # folders, firewall rules and the plugin keep the first name, BeamHost: renaming them would undo a finished setup
$AppVersion = '1.2.0'   # a push to GitHub with a new number here becomes a release, and every copy of the app updates to it
$AppDir = $PSScriptRoot
$DataDir = if ($Data) { $Data } else { Join-Path (Split-Path -Parent $AppDir) 'data' }
. "$AppDir\core.ps1"
. "$AppDir\server.ps1"
. "$AppDir\mods.ps1"
. "$AppDir\people.ps1"
. "$AppDir\extra.ps1"
. "$AppDir\update.ps1"

function Find-Launcher {
  $p = Join-Path $env:APPDATA 'BeamMP-Launcher\BeamMP-Launcher.exe'
  if (Test-Path -LiteralPath $p) { return $p }
  # installed somewhere else: its own shortcut knows where
  foreach ($d in 'Desktop', 'Programs', 'CommonPrograms', 'CommonDesktopDirectory') {
    $dir = [Environment]::GetFolderPath($d); if (-not $dir) { continue }
    foreach ($l in (Get-ChildItem -LiteralPath $dir -Filter 'BeamMP*.lnk' -Recurse -ErrorAction SilentlyContinue)) {
      $t = (New-Object -ComObject WScript.Shell).CreateShortcut($l.FullName).TargetPath
      if ($t -like '*BeamMP-Launcher.exe' -and (Test-Path -LiteralPath $t)) { return $t }
    }
  }
  return ''
}
$script:Launcher = Find-Launcher; $script:LauncherAt = Get-Date

function Api-State([int]$after) {
  $s = $script:Srv
  if (-not $script:Launcher -and ((Get-Date) - $script:LauncherAt).TotalSeconds -gt 20) { $script:Launcher = Find-Launcher; $script:LauncherAt = Get-Date }
  $set = @{}; foreach ($k in $Settings.Keys) { if ($k -notin 'key', 'hooks') { $set[$k] = $Settings[$k] } }   # the key and the webhooks never leave this script
  $hooks = @{}; foreach ($k in $HookNames) { $hooks[$k] = [bool](G $Settings['hooks'] $k) }
  return @{
    ok = $true; version = $AppVersion; state = $s.state; error = $s.error; warn = $s.warn; players = $s.players; check = $s.check
    up = $(if ($s.since) { [int]((Get-Date) - $s.since).TotalSeconds } else { 0 })
    restart = ($s.state -in @('starting', 'running') -and $s.ran -ne (Get-ConfigText))
    settings = $set; keySet = (Test-Key $Settings['key']); hooks = $hooks; hookError = $script:HookError
    ready = $script:Live.ready; extras = $Comm['world'].on
    program = @{ have = (Test-Path -LiteralPath $SrvExe); version = $Settings['serverVersion']; latest = $script:Latest.tag }
    firewall = (Test-Firewall); router = @{ state = $script:Router.state; error = $script:Router.error; external = $script:Router.external }
    lan = $script:Lan; game = [bool]$GameDir; launcher = [bool]$script:Launcher; mods = (Get-ModTotals); update = $script:Upd.version
    jobs = @($script:Jobs | ForEach-Object { @{ id = $_.id; title = $_.title; state = $_.state; detail = $_.detail; progress = $_.progress } })
    seq = $script:LogSeq; log = @($script:SrvLog | Where-Object { $_.n -gt $after })
  }
}

function Open-Url([string]$u) { Start-Process $u }

function Handle-Api([string]$method, [string]$path, $q, $body, [string]$upload) {
  if ($path -eq '/api/state') { $a = 0; [void][int]::TryParse([string](G $q 'after'), [ref]$a); return Api-State $a }
  if ($path -eq '/api/browse') { return Api-Browse $q }
  if ($path -eq '/api/library') { return @{ ok = $true; items = (Get-Library) } }
  if ($path -eq '/api/found') { return @{ ok = $true; items = (Get-Found) } }
  if ($path -eq '/api/maps') { return @{ ok = $true; items = @(Get-Maps | ForEach-Object { $_ } | ForEach-Object { @{ id = $_.id; map = $_.map; title = $_.title; from = $_.from; pic = [bool]$_.pic } }) } }
  if ($method -ne 'POST') { return Handle-More $method $path $q $body $upload }
  switch ($path) {
    '/api/update' { Install-Update; return @{ ok = $true } }
    '/api/start' { Start-Srv; return @{ ok = $true } }
    '/api/stop' { Stop-Srv; return @{ ok = $true } }
    '/api/restart' { Stop-Srv $true; return @{ ok = $true } }
    '/api/say' { $t = ([string](G $body 'text')).Trim(); if ($t) { Send-Srv "say $t" }; return @{ ok = $true } }
    '/api/kick' { $n = Clean 's:60:' (G $body 'name'); $why = Clean 's:200:' (G $body 'reason'); Kick-Player ([int](G $body 'id')) $why; if ($n) { Add-History $n 'kick' $why 0 'host'; $script:CommDirty = $true }; return @{ ok = $true } }
    '/api/check' { Send-Srv 'nettest'; $script:Srv.check = @{ ok = $false; text = ''; busy = $true }; return @{ ok = $true } }
    '/api/settings' { Update-Settings $body; $script:FwCache.time = [datetime]::MinValue; return @{ ok = $true } }
    '/api/key' {
      $k = ([string](G $body 'key')).Trim()
      if (-not (Test-Key $k)) { throw 'That does not look like a BeamMP key. It is 36 characters with dashes, like 1a2b3c4d-....' }
      $Settings['key'] = $k; Save-Settings; $script:Srv.warn = ''; return @{ ok = $true }
    }
    '/api/getserver' { Get-ServerProgram; return @{ ok = $true } }
    '/api/firewall' { Set-Firewall; return @{ ok = $true } }
    '/api/add' { Add-FromSite ([string](G $body 'path')); return @{ ok = $true } }
    '/api/import' { return @{ ok = $true; file = (Import-Found ([string](G $body 'file'))) } }
    '/api/upload' {
      try { return @{ ok = $true; file = (Import-Zip $upload ([string](G $q 'name')) $null) } } finally { Remove-Item -LiteralPath $upload -Force -ErrorAction SilentlyContinue }
    }
    '/api/toggle' { Set-ModOn ([string](G $body 'file')) ([bool](G $body 'on')); return @{ ok = $true } }
    '/api/remove' { Remove-Mod ([string](G $body 'file')); return @{ ok = $true } }
    '/api/game' { return Start-Game }
    '/api/play' {
      if (-not $script:Launcher) { throw 'BeamMP is not installed yet.' }
      Start-Process -FilePath $script:Launcher -WorkingDirectory (Split-Path -Parent $script:Launcher); return @{ ok = $true }
    }
    '/api/open' {
      $w = [string](G $body 'what'); $t = [string](G $body 'text')
      switch ($w) {
        'key' { Open-Url 'https://accounts.beammp.com/' }
        'beammp' { Open-Url 'https://beammp.com/' }
        'site' { Open-Url "$Site/resources/" }
        'search' { Open-Url "$Site/search/search?type=resource_update&keywords=$([Uri]::EscapeDataString($t))" }
        'mod' { if ($t -notmatch '^[^/\\?#"\s]{1,200}\.\d+$') { throw 'No such mod.' }; Open-Url "$Site/resources/$t/" }
        'mods' { Start-Process explorer.exe "`"$ModsOn`"" }
        'webhook' { Open-Url 'https://support.discord.com/hc/en-us/articles/228383668-Intro-to-Webhooks' }
        'data' { Start-Process explorer.exe "`"$DataDir`"" }
        default { throw 'Not found.' }
      }
      return @{ ok = $true }
    }
    '/api/quit' { $script:Quit = $true; return @{ ok = $true } }
  }
  return Handle-More $method $path $q $body $upload
}

# ------------------------------------------------------------------ the tiny web server (FREEDOM's)
$Token = [guid]::NewGuid().ToString('N')
$Csp = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data: $Site; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

function Send-Response($stream, [int]$code, [string]$ctype, [byte[]]$bytes, [string]$cache = 'no-store') {
  $hb = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $code X`r`nContent-Type: $ctype`r`nContent-Length: $($bytes.Length)`r`nCache-Control: $cache`r`nX-Content-Type-Options: nosniff`r`nReferrer-Policy: no-referrer`r`nContent-Security-Policy: $Csp`r`nConnection: close`r`n`r`n")
  $stream.Write($hb, 0, $hb.Length)
  if ($bytes.Length) { $stream.Write($bytes, 0, $bytes.Length) }
  $stream.Flush()
}
function Send-Json($stream, [int]$code, $obj) { Send-Response $stream $code 'application/json; charset=utf-8' ($Utf8.GetBytes((ToJson $obj))) }

function Handle-Client($client) {
  $client.ReceiveTimeout = 10000; $client.SendTimeout = 10000
  $stream = $client.GetStream()
  $buf = New-Object byte[] 1048576
  $head = New-Object IO.MemoryStream
  $hdrEnd = -1
  while ($hdrEnd -lt 0) {
    $n = $stream.Read($buf, 0, 65536)
    if ($n -le 0) { return }
    $head.Write($buf, 0, $n)
    $hdrEnd = [Text.Encoding]::ASCII.GetString($head.GetBuffer(), 0, [int]$head.Length).IndexOf("`r`n`r`n")
    if ($hdrEnd -lt 0 -and $head.Length -gt 65536) { return }
  }
  $all = $head.ToArray()
  $rest = $all.Length - ($hdrEnd + 4)
  $lines = [Text.Encoding]::ASCII.GetString($all, 0, $hdrEnd) -split "`r`n"
  $first = $lines[0] -split ' '
  if ($first.Length -lt 2) { return }
  $method = $first[0]; $target = $first[1]
  $hdrs = @{}
  foreach ($l in $lines) { $i = $l.IndexOf(':'); if ($i -gt 0) { $hdrs[$l.Substring(0, $i).Trim().ToLowerInvariant()] = $l.Substring($i + 1).Trim() } }
  # only this PC, only our own page
  if ([string]$hdrs['host'] -notin @("127.0.0.1:$Port", "localhost:$Port")) { Send-Response $stream 403 'text/plain' (New-Object byte[] 0); return }
  $path, $qs = $target -split '\?', 2
  $q = @{}
  foreach ($kv in ([string]$qs -split '&')) { if ($kv) { $p = $kv -split '=', 2; $q[[Uri]::UnescapeDataString($p[0])] = [Uri]::UnescapeDataString(([string]$p[1]).Replace('+', ' ')) } }

  if ($method -eq 'GET' -and $path -eq '/') {
    $html = [IO.File]::ReadAllText((Join-Path $AppDir 'ui\index.html')).Replace('__TOKEN__', $Token)
    Send-Response $stream 200 'text/html; charset=utf-8' ($Utf8.GetBytes($html)); return
  }
  if ($method -eq 'GET' -and $path -eq '/map') {
    $pic = Get-MapPic ([string](G $q 'id'))
    if ($pic) { Send-Response $stream 200 $(if ($pic[0] -eq 0x89) { 'image/png' } else { 'image/jpeg' }) $pic 'max-age=3600' } else { Send-Response $stream 404 'text/plain' (New-Object byte[] 0) }
    return
  }
  if ($method -eq 'GET' -and $path -eq '/mapimg') {
    $n = -1; [void][int]::TryParse([string](G $q 'n'), [ref]$n); $pic = Get-MapLayer $n
    if ($pic) { Send-Response $stream 200 $(if ($pic[0] -eq 0x89) { 'image/png' } else { 'image/jpeg' }) $pic } else { Send-Response $stream 404 'text/plain' (New-Object byte[] 0) }
    return
  }
  if ($path -eq '/api/ping') { Send-Json $stream 200 @{ ok = $true; app = 'BeamHost' }; return }
  if (-not $path.StartsWith('/api/')) { Send-Response $stream 404 'text/plain' (New-Object byte[] 0); return }
  if ([string]$hdrs['x-token'] -cne $Token) { Send-Json $stream 403 @{ ok = $false; error = 'This window is out of date. Close it and open VedsNG Manager again.' }; return }
  $script:LastSeen = Get-Date

  $len = 0L; [void][long]::TryParse([string]$hdrs['content-length'], [ref]$len)
  $body = $null; $upload = ''
  if ($path -in '/api/upload', '/api/pluginupload') {
    $upload = Join-Path $WorkDir ([guid]::NewGuid().ToString('N') + '.zip')
    $fs = [IO.File]::Create($upload); $left = $len - $rest
    try {
      if ($rest -gt 0) { $fs.Write($all, $hdrEnd + 4, $rest) }
      $client.ReceiveTimeout = 60000
      while ($left -gt 0) { $n = $stream.Read($buf, 0, [int][Math]::Min($buf.Length, $left)); if ($n -le 0) { break }; $fs.Write($buf, 0, $n); $left -= $n }
    } finally { $fs.Close(); if ($left -gt 0) { Remove-Item -LiteralPath $upload -Force } }
    if ($left -gt 0) { return }
  } elseif ($len -gt 0) {
    if ($len -gt 1MB) { Send-Json $stream 400 @{ ok = $false; error = 'Too big.' }; return }
    $bs = New-Object IO.MemoryStream
    if ($rest -gt 0) { $bs.Write($all, $hdrEnd + 4, $rest) }
    while ($bs.Length -lt $len) { $n = $stream.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $bs.Write($buf, 0, $n) }
    $body = FromJson ($Utf8.GetString($bs.ToArray()))
  }
  try { $res = Handle-Api $method $path $q $body $upload }
  catch { Log "$path : $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; $res = @{ ok = $false; error = $_.Exception.Message } }
  Send-Json $stream 200 $res
}

function Open-Window {
  if ($NoWindow) { return }
  $url = "http://127.0.0.1:$Port/"
  $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($edge) { Start-Process -FilePath $edge -ArgumentList "--app=$url", "--user-data-dir=`"$(Join-Path $DataDir 'window')`"", '--window-size=1280,860', '--no-first-run', '--no-default-browser-check', '--disable-features=Translate' }
  else { Start-Process $url }
}

# ------------------------------------------------------------------ start
$PortFile = Join-Path $DataDir 'port.txt'
$Port = 0
if (Test-Path -LiteralPath $PortFile) {
  [void][int]::TryParse([IO.File]::ReadAllText($PortFile).Trim(), [ref]$Port)
  $on = $false; try { $on = (G (FromJson (Invoke-Http "http://127.0.0.1:$Port/api/ping" 2000)) 'app') -eq 'BeamHost' } catch {}
  if ($on) { Write-Host 'VedsNG Manager is already running: opening its window.'; Open-Window; Start-Sleep 2; exit 0 }
}
$listener = $null
foreach ($p in 47871..47890) { try { $l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $p); $l.Start(); $listener = $l; $Port = $p; break } catch {} }
if (-not $listener) { throw 'Every port from 47871 to 47890 is taken. Restart the PC and try again.' }
[IO.File]::WriteAllText($PortFile, [string]$Port)
Get-ChildItem -LiteralPath $WorkDir -File | Remove-Item -Force -ErrorAction SilentlyContinue   # half-finished downloads from last time

try { $Host.UI.RawUI.WindowTitle = $AppName } catch {}
Write-Host ''
Write-Host "  $AppName $AppVersion is running. Its window opens by itself." -ForegroundColor Yellow
Write-Host '  You can minimize this window. Closing it also stops your server.'
Write-Host ''
Log "--- $AppName $AppVersion started on port $Port. Game: $GameDir"

$script:LastSeen = Get-Date; $script:Quit = $false; $script:Lan = Get-LanIp
$tick = [datetime]::MinValue; $lanAt = Get-Date; $looked = $false
if (-not $Updated) { Open-Window }
if ($StartServer) { try { Start-Srv } catch { Log "start after update: $($_.Exception.Message)" } }
try {
  while (-not $script:Quit) {
    try {
      if ($listener.Pending()) {
        $c = $listener.AcceptTcpClient()
        try { Handle-Client $c } catch { Log "request: $($_.Exception.Message)" } finally { $c.Close() }
      } else { Start-Sleep -Milliseconds 25 }
      if (((Get-Date) - $tick).TotalMilliseconds -lt 300) { continue }
      $tick = Get-Date
      Step-Srv; Step-Router; Step-Transfers; Step-People; Step-Hooks; Step-Steam; if (-not $NoWindow) { Step-Update }
      if (((Get-Date) - $lanAt).TotalSeconds -gt 60) { $lanAt = Get-Date; $script:Lan = Get-LanIp }
      if (-not $looked -and -not $NoWindow) { $looked = $true; try { Read-LatestServer } catch { Log "server update check: $($_.Exception.Message)" } }
      # no window for a while and nothing going on: close
      if (((Get-Date) - $script:LastSeen).TotalMinutes -gt 5 -and -not (Test-SrvUp) -and -not $script:Transfers.Count -and -not $script:Router.run) { $script:Quit = $true }
    } catch { Log "loop: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; Start-Sleep -Milliseconds 200 }
  }
} finally {
  $listener.Stop(); Stop-Answerer
  # stop the server properly and close the router port
  if (Test-SrvUp) { Write-Host '  Stopping your server...'; Stop-Srv }
  $script:Srv.again = $false
  $until = (Get-Date).AddSeconds(25)
  while (($script:Srv.proc -or $script:Router.run) -and (Get-Date) -lt $until) { Step-Srv; Step-Router; Start-Sleep -Milliseconds 100 }
  Step-People; Save-Comm
  Log 'stopped'
}
