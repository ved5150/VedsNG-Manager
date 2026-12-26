# BeamHost: Discord messages, plugins, checks, logs and the picture for the live map. ASCII only.

# ------------------------------------------------------------------ Discord webhooks
# The addresses are secrets, like the key: whoever has one can post in that channel. They never go to the window or into a log.
$HookNames = 'chat', 'players', 'cars', 'mod'
$HookRx = '^https://((ptb|canary)\.)?discord(app)?\.com/api/webhooks/\d+/[\w-]+$'
if ((G $Settings 'hooks') -isnot [System.Collections.IDictionary]) { $Settings['hooks'] = @{} }
$script:HookLines = @{}; $script:HookRun = $null; $script:HookAt = Get-Date; $script:HookError = ''

$PostHook = {
  param($url, $text)
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  Add-Type -AssemblyName System.Web.Extensions
  # no pings: a player could type @everyone in chat
  $json = '{"username":"VedsNG Manager","allowed_mentions":{"parse":[]},"content":' + (New-Object System.Web.Script.Serialization.JavaScriptSerializer).Serialize([string]$text) + '}'
  $b = [Text.Encoding]::UTF8.GetBytes($json)
  $q = [Net.HttpWebRequest]::Create($url); $q.Method = 'POST'; $q.ContentType = 'application/json'; $q.UserAgent = 'BeamHost'; $q.Timeout = 8000; $q.ContentLength = $b.Length
  try { $s = $q.GetRequestStream(); $s.Write($b, 0, $b.Length); $s.Close(); $q.GetResponse().Close(); return 'ok' }
  catch { $r = $_.Exception.GetBaseException(); if ($r -is [Net.WebException] -and $r.Response) { return [string][int]$r.Response.StatusCode }; return 'no answer' }
}
function Say-HookResult([string]$r) {
  if ($r -eq 'ok') { return '' }
  if ($r -in '401', '403', '404') { return 'Discord says this webhook no longer exists. Make a new one in the channel''s settings and paste it here.' }
  if ($r -eq '429') { return 'Discord asked for a pause. VedsNG Manager tries again by itself.' }
  return "Discord did not take the message ($r)."
}

function Set-Hooks($b) {
  foreach ($k in $HookNames) {
    $v = G $b $k; if ($null -eq $v) { continue }
    $v = ([string]$v).Trim()
    if ($v -and $v -notmatch $HookRx) { throw 'That is not a Discord webhook address. It starts with https://discord.com/api/webhooks/' }
    $Settings['hooks'][$k] = $v
  }
  $script:HookError = ''; Save-Settings
}
function Test-Hook([string]$which) {
  $u = G $Settings['hooks'] $which; if (-not $u) { throw 'Save a webhook address first.' }
  $m = Say-HookResult (& $PostHook $u 'VedsNG Manager test: this channel works.'); if ($m) { throw $m }
}

function Send-Hook([string]$which, [string]$text) {
  if (-not (G $Settings['hooks'] $which)) { return }
  if (-not $script:HookLines[$which]) { $script:HookLines[$which] = New-Object System.Collections.ArrayList }
  $l = $script:HookLines[$which]; [void]$l.Add($text.Substring(0, [Math]::Min($text.Length, 600)))
  if ($l.Count -gt 200) { $l.RemoveAt(0) }
}

# one message every 2.5 seconds with everything that waited: Discord limits how often a webhook may post
function Step-Hooks {
  if ($script:HookRun) {
    $r = $script:HookRun
    if (-not $r.handle.IsCompleted) { return }
    $script:HookRun = $null; $said = 'no answer'; try { $said = [string]($r.ps.EndInvoke($r.handle) | Select-Object -Last 1) } catch {}; $r.ps.Dispose()
    $script:HookError = Say-HookResult $said
    if ($said -eq '429') { $script:HookLines[$r.which].InsertRange(0, $r.lines); $script:HookAt = (Get-Date).AddSeconds(15) } elseif ($said -ne 'ok') { Log "discord $($r.which): $said" }
  }
  if ((Get-Date) -lt $script:HookAt) { return }
  foreach ($k in $HookNames) {
    $l = $script:HookLines[$k]; if (-not $l -or -not $l.Count) { continue }
    $url = G $Settings['hooks'] $k; if (-not $url) { $l.Clear(); continue }
    $n = 0; $len = 0; while ($n -lt $l.Count -and $len + $l[$n].Length + 1 -lt 1900) { $len += $l[$n].Length + 1; $n++ }
    $take = @($l.GetRange(0, $n)); $l.RemoveRange(0, $n)
    $ps = [powershell]::Create(); [void]$ps.AddScript($PostHook).AddArgument($url).AddArgument($take -join "`n")
    $script:HookRun = @{ ps = $ps; handle = $ps.BeginInvoke(); which = $k; lines = $take }
    $script:HookAt = (Get-Date).AddSeconds(2.5); return
  }
}

# ------------------------------------------------------------------ plugins by other people
$PlugFile = Join-Path $DataDir 'plugins.json'
$PlugInfo = Load-JsonFile $PlugFile      # folder -> name, version, source, client zips
$PlugRoot = Join-Path $SrvDir 'Resources\Server'
$Catalog = @(
  @{ id = 'beamjoy'; name = 'BeamJoy Revived'; repo = 'foodcache3/BeamJoy-Revived'; file = '^BeamJoy-Revived.*\.zip$'; by = 'foodcache3, first made by TontonSamael'; licence = 'GPL 3.0'; about = 'Races, hunts, deliveries, derbies and its own staff menu in the game. Turn off VedsNG Manager''s own rules that do the same.' }
  @{ id = 'nickel'; name = 'Nickel'; repo = 'boubouleuh/Nickel-BeamMP-Plugin'; file = '^Nickel-BeamMP-Plugin\.zip$'; by = 'boubouleuh'; licence = 'MIT'; about = 'Staff commands, ranks, bans and whitelists by chat command. It puts some program files of its own next to the server.'; folder = 'Nickel-BeamMP-Plugin' }
  @{ id = 'earth'; name = 'BeamNG.Earth'; repo = 'TecnaGamer/BeamNG.Earth'; file = '^BeamNG\.Earth-BeamMP-Server-.*\.zip$'; by = 'TecnaGamer'; licence = 'MIT'; about = 'Drive on the real Earth. Every player needs the BeamNG.Earth app in the same version. After installing, pick its map under Maps. The live map, trials and zones do not work on it.' }
  @{ id = 'signals'; name = 'Traffic signal sync'; repo = 'StanleyDudek/trafficSignalSync'; file = '^trafficSignalSync\.zip$'; by = 'StanleyDudek'; licence = ''; about = 'Everyone sees the same traffic lights.' }
  @{ id = 'cnr'; name = 'Cops and Robbers'; repo = 'ashmaker000/BeamMP-CnR'; file = '^BeamMP-CnR\.zip$'; by = 'ashmaker000'; licence = ''; about = 'Police chase game mode.' }
  @{ id = 'prophunt'; name = 'Prop Hunt'; repo = 'ashmaker000/BeamMP-PropHunt'; file = '^BeamMP-PropHunt\.zip$'; by = 'ashmaker000'; licence = 'MIT'; about = 'Hide as an object while the others look for you.' }
  @{ id = 'outbreak'; name = 'Outbreak'; repo = 'Olrosse/BeamMP-Outbreak'; file = '^BeamMP-Outbreak.*\.zip$'; by = 'Olrosse'; licence = ''; about = 'Infection game mode: touch others to infect them.' }
  @{ id = 'sumo'; name = 'Sumo'; repo = 'SaltySnail/Sumo-BeamMP'; file = '^BeamMP-Sumo\.zip$'; by = 'SaltySnail'; licence = 'GPL 3.0'; about = 'Push each other out of the ring. 142 MB.' }
  @{ id = 'flood'; name = 'Flood'; repo = 'vulcan-dev/BeamMP-FloodMod'; file = '^BeamMP-FloodMod.*\.zip$'; by = 'vulcan-dev'; licence = ''; about = 'The water rises. Get to high ground.' }
  @{ id = 'pinball'; name = 'PinBall Physics'; repo = 'Olrosse/BeamNG-PinBall-Physics'; file = '^BeamNG-PinBall-Physics\.zip$'; by = 'Olrosse'; licence = 'MIT'; about = 'Cars bounce off each other like pinballs.' }
  @{ id = 'events'; name = 'EventTools'; repo = 'rendoXX/EventTools'; file = '^EventTools.*\.zip$'; by = 'rendoXX'; licence = 'MIT'; about = 'Tools for people who run events.' }
  @{ id = 'freeroam'; name = 'freeRoamMP'; repo = 'StanleyDudek/freeRoamMP'; file = '^freeRoamMP.*\.zip$'; by = 'StanleyDudek'; licence = ''; about = 'The free roam activities of the game, together.' }
  @{ id = 'career'; name = 'CareerMP'; repo = 'StanleyDudek/CareerMP'; file = '^CareerMP.*\.zip$'; by = 'StanleyDudek'; licence = ''; about = 'The game''s career mode, together.' }
  @{ id = 'camera'; name = 'Shoutcast Camera'; page = 'https://github.com/OfficialLambdax/BeamMP-ShoutcastCamera'; by = 'OfficialLambdax'; licence = 'MIT'; about = 'A camera for streaming races.' }
  @{ id = 'countdown'; name = 'Race Countdown Timer'; page = 'https://forum.beammp.com/t/race-countdown-timer/581470'; by = 'BeamMP forum'; licence = ''; about = 'A race countdown by chat command.' }
  @{ id = 'race'; name = 'RaceMP'; page = 'https://forum.beammp.com/t/racemp-a-racing-mod-for-beammp/615326'; by = 'BeamMP forum'; licence = ''; about = 'Races with laps and checkpoints.' }
  @{ id = 'flag'; name = 'Capture the Flag'; page = 'https://forum.beammp.com/t/capture-the-flag-a-recreation-of-dirt-3-transporter/740868'; by = 'BeamMP forum'; licence = ''; about = 'Two teams, one flag.' }
  @{ id = 'hunt'; name = 'CarHunt'; page = 'https://forum.beammp.com/t/beammp-carhunt/1816366'; by = 'BeamMP forum'; licence = ''; about = 'Hunters against one runner.' }
  @{ id = 'voice'; name = 'BeamVoice'; page = 'https://beamvoice.net/'; by = 'beamvoice.net'; licence = ''; about = 'Voice chat by distance.' }
)

function Get-Plugins {
  $l = @(Get-ChildItem -LiteralPath $PlugRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'BeamHost' } | ForEach-Object {
      $i = G $PlugInfo $_.Name; $n = [string](G $i 'name'); if (-not $n) { $n = $_.Name }
      @{ folder = $_.Name; name = $n; version = [string](G $i 'version'); source = [string](G $i 'source') }
    })
  return @{ ok = $true; items = $l; catalog = @($Catalog | ForEach-Object { $c = $_; @{ id = $c.id; name = $c.name; by = $c.by; licence = $c.licence; about = $c.about; page = $(if ($c.page) { $c.page } else { "https://github.com/$($c.repo)" }); easy = [bool]$c.repo; have = [bool]@($l | Where-Object { $_.source -eq $c.id }).Count } }) }
}

# where every file of a plugin zip belongs: server folder -> files, and the mods for players
function Read-PluginZip([string]$path, [string]$name) {
  $r = @{ files = @(); client = @(); folders = @(); warn = @() }; $z = $null
  try { $z = [IO.Compression.ZipFile]::OpenRead($path) } catch { throw 'This file is not a working zip.' }
  try {
    $all = @($z.Entries | Where-Object { $_.FullName -notmatch '[\\/]$' }); $size = 0
    $names = @($all | ForEach-Object { $_.FullName.Replace('\', '/') })
    $split = [bool]@($names | Where-Object { $_ -match '(^|/)Server/[^/]+/' }).Count
    $flat = [bool]@($names | Where-Object { $_ -match '^[^/]+\.lua$' }).Count      # the plugin's own files, without a folder
    $lua = ''
    foreach ($e in $all) {
      $n = $e.FullName.Replace('\', '/'); $size += $e.Length; $to = ''
      if ($n -match '(^|/)(\.\.?|[^/]*[:*?"<>|\x00-\x1f][^/]*)(/|$)' -or $n.StartsWith('/')) { throw 'This zip has unsafe file names, so it was not used.' }
      if ($n -match '^(?:[^/]+/){0,2}?Client/([^/]+\.zip)$') { $r.client += $n; continue }
      if ($split) { if ($n -match '^(?:[^/]+/){0,2}?Server/([^/]+/.+)$') { $to = $matches[1] } }
      elseif ($flat) { $to = "$name/$n" }
      elseif ($n -match '^[^/]+/.+') { $to = $n }
      if (-not $to) { continue }
      $r.files += @{ from = $e.FullName; to = $to }; $r.folders += $to.Split('/')[0]
      if ($to -match '\.(exe|dll|bat|cmd|ps1|vbs|js|scr)$') { $r.warn += "has a program file: $($to.Split('/')[-1])" }
      if ($to -match '\.lua$' -and $e.Length -lt 5MB) { $sr = New-Object IO.StreamReader($e.Open()); $lua += $sr.ReadToEnd() + "`n"; $sr.Close() }
    }
  } finally { $z.Dispose() }
  $r.folders = @($r.folders | Select-Object -Unique)
  if ($size -gt 2GB) { throw 'This zip is too big for a plugin.' }
  if (-not $lua) { throw 'This zip is not a server plugin. Mods for players go under Mods.' }
  if ($r.folders -contains 'BeamHost') { throw 'This plugin uses the same folder name as VedsNG Manager''s own.' }
  if ($lua -match '\bos\s*\.\s*execute|\bio\s*\.\s*popen') { $r.warn += 'can start other programs on this PC' }
  if ($lua -match '\bpackage\s*\.\s*loadlib') { $r.warn += 'can load program files' }
  if ($lua -match 'Http\s*\.\s*CreateConnection|socket\.http|https?://') { $r.warn += 'mentions or uses the internet' }
  if ($lua -match '\\\d{2,3}\\\d{2,3}\\\d{2,3}\\\d{2,3}\\\d{2,3}\\\d{2,3}') { $r.warn += 'has hidden (scrambled) text' }
  $r.warn = @($r.warn | Select-Object -Unique)
  return $r
}

function Import-Plugin([string]$path, [string]$name, $info) {
  if (Test-SrvUp) { throw 'Stop the server first.' }
  $r = Read-PluginZip $path $name
  $base = [IO.Path]::GetFullPath($PlugRoot) + '\'; New-Dir $PlugRoot
  $mods = @(); $z = [IO.Compression.ZipFile]::OpenRead($path)
  try {
    foreach ($n in $r.client) {
      $tmp = Join-Path $WorkDir ([guid]::NewGuid().ToString('N') + '.zip')
      try { [IO.Compression.ZipFileExtensions]::ExtractToFile(($z.Entries | Where-Object { $_.FullName.Replace('\', '/') -eq $n } | Select-Object -First 1), $tmp); $mods += Import-Zip $tmp ($n.Split('/')[-1]) @{ title = "$($info.name), for players" } } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
    foreach ($f in $r.files) {
      $to = [IO.Path]::GetFullPath((Join-Path $PlugRoot $f.to)); if (-not $to.StartsWith($base)) { throw 'This zip has unsafe file names, so it was not used.' }
      if ((Test-Path -LiteralPath $to) -and $to -notmatch '\.(lua|dll|md)$') { continue }   # an update keeps the plugin's settings and saved data
      New-Dir (Split-Path -Parent $to); [IO.Compression.ZipFileExtensions]::ExtractToFile($z.GetEntry($f.from), $to, $true)
    }
  } finally { $z.Dispose() }
  foreach ($d in $r.folders) { $PlugInfo[$d] = @{ name = $info.name; version = $info.version; source = $info.source; mods = $mods } }
  Save-JsonFile $PlugFile $PlugInfo
}

function Add-Plugin([string]$id) {
  $c = $Catalog | Where-Object { $_.id -eq $id -and $_.repo } | Select-Object -First 1; if (-not $c) { throw 'Not found.' }
  if (Test-SrvUp) { throw 'Stop the server first.' }
  if (@($script:Transfers | Where-Object { $_.job['id2'] -eq "plugin $id" }).Count) { throw "$($c.name) is already downloading." }
  # the newest full release; projects that only make test releases get their newest one
  $rel = FromJson (Invoke-Http "https://api.github.com/repos/$($c.repo)/releases?per_page=20"); $hit = $null
  foreach ($r in (@($rel | Where-Object { -not (G $_ 'prerelease') }) + @($rel | Where-Object { G $_ 'prerelease' }))) { foreach ($a in (G $r 'assets')) { if (-not $hit -and [string](G $a 'name') -match $c.file) { $hit = @{ url = [string](G $a 'browser_download_url'); sha = ([string](G $a 'digest')) -replace '^sha256:', ''; tag = [string](G $r 'tag_name') } } } }
  if (-not $hit -or -not $hit.url.StartsWith("https://github.com/$($c.repo)/")) { throw "$($c.name) has no download right now. Open its page." }
  $job = New-Job $c.name; $job['id2'] = "plugin $id"
  Start-Transfer $hit.url (Join-Path $WorkDir "plugin-$id.part") $job {
    param($file, $name)
    if ($hit.sha -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $hit.sha) { throw 'The download does not match the published file, so it was thrown away. Try again.' }
    Import-Plugin $file $(if ($c.folder) { $c.folder } else { $c.id }) @{ name = $c.name; version = $hit.tag; source = $c.id }
    return 'Installed. It runs from the next server start.'
  }.GetNewClosure()
}

$script:PlugWait = $null
function Check-PluginFile([string]$path, [string]$name) {
  $n = [regex]::Replace([IO.Path]::GetFileNameWithoutExtension($name), '[^A-Za-z0-9_.-]+', '_').Trim('_', '.'); if (-not $n) { $n = 'plugin' }
  $r = Read-PluginZip $path $n
  $keep = Join-Path $WorkDir 'plugin-upload.zip'; Copy-Item -LiteralPath $path -Destination $keep -Force
  $script:PlugWait = @{ file = $keep; name = $n }
  return @{ ok = $true; name = $n; folders = $r.folders; warn = $r.warn; client = $r.client.Count }
}
function Add-WaitingPlugin {
  if (-not $script:PlugWait) { throw 'Add the file again.' }
  Import-Plugin $script:PlugWait.file $script:PlugWait.name @{ name = $script:PlugWait.name; version = ''; source = 'file' }
  Remove-Item -LiteralPath $script:PlugWait.file -Force; $script:PlugWait = $null
}
function Remove-Plugin([string]$folder) {
  if (Test-SrvUp) { throw 'Stop the server first.' }
  if ($folder -ne [IO.Path]::GetFileName($folder) -or $folder -in '', '.', '..', 'BeamHost') { throw 'No such plugin.' }
  $p = Join-Path $PlugRoot $folder; if (-not (Test-Path -LiteralPath $p -PathType Container)) { throw 'No such plugin.' }
  $mods = @(L (G $PlugInfo $folder) 'mods' | Where-Object { $_ })
  foreach ($m in $mods) { try { $f = Find-Mod $m } catch { continue }; Test-MapFree $f }
  [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'OnlyErrorDialogs', 'SendToRecycleBin')
  foreach ($m in $mods) { try { Remove-Mod $m } catch { Log "plugin mod $m : $($_.Exception.Message)" } }
  [void]$PlugInfo.Remove($folder); Save-JsonFile $PlugFile $PlugInfo
}

# ------------------------------------------------------------------ mods that share files: the game uses only one version of each
$script:NameCache = @{}
function Get-ZipFiles([IO.FileInfo]$f) {
  $ck = "$($f.FullName)|$($f.LastWriteTimeUtc.Ticks)"
  if (-not $script:NameCache.ContainsKey($ck)) {
    $h = @{}; $z = [IO.Compression.ZipFile]::OpenRead($f.FullName)
    try { foreach ($e in $z.Entries) { $n = $e.FullName; if ($e.Length -and $n.Contains('/') -and $n -notmatch '^mod_info/|modScript\.lua$') { $h[$n.ToLowerInvariant()] = $e.Length } } } finally { $z.Dispose() }
    $script:NameCache[$ck] = $h
  }
  return $script:NameCache[$ck]
}
function Get-Clashes {
  $owner = @{}; $all = @{}; $pairs = @{}
  foreach ($f in (Get-ChildItem -LiteralPath $ModsOn -Filter '*.zip' -File | Where-Object { $_.Name -ne $ExtrasZip })) {
    try { $h = Get-ZipFiles $f } catch { continue }
    $all[$f.Name] = $h
    foreach ($n in $h.Keys) {
      if (-not $owner.ContainsKey($n)) { $owner[$n] = @($f.Name); continue }
      foreach ($o in $owner[$n]) { $k = "$o|$($f.Name)"; if (-not $pairs[$k]) { $pairs[$k] = @{ n = 0; same = 0 } }; $pairs[$k].n++; if ($all[$o][$n] -eq $h[$n]) { $pairs[$k].same++ } }
      $owner[$n] += $f.Name
    }
  }
  return @(foreach ($k in $pairs.Keys) { $a, $b = $k -split '\|'; $p = $pairs[$k]; @{ a = $a; b = $b; files = $p.n; twice = ($p.same -eq $all[$a].Count -and $p.same -eq $all[$b].Count) } })
}

# ------------------------------------------------------------------ checks, logs and the report
function Get-Checks {
  $l = New-Object System.Collections.ArrayList
  $add = { param($ok, $name, $text) [void]$l.Add(@{ ok = $ok; name = $name; text = $text }) }
  & $add (Test-Path -LiteralPath $SrvExe) 'Server program' $(if (Test-Path -LiteralPath $SrvExe) { "BeamMP server $($Settings['serverVersion'])" } else { 'Not there yet. Get it on the Server tab.' })
  $k = Test-Key $Settings['key']; & $add $k 'BeamMP key' $(if ($k) { 'Saved.' } else { 'Missing. Add it in Settings.' })
  $f = Test-Firewall; & $add $f 'Windows Firewall' $(if ($f) { 'Lets friends in.' } else { 'Blocks friends. Press Allow in Settings.' })
  $r = $script:Router
  & $add $(if ($r.state -eq 'open') { $true } elseif ($r.state -eq 'failed') { $false } else { $null }) 'Router' $(if ($r.state -eq 'open') { "Port $($Settings['port']) is open." } elseif ($r.error) { $r.error } elseif ($Settings['router']) { 'Checked when the server starts.' } else { 'You turned this off in Settings.' })
  $m = ''; try { Test-MapThere } catch { $m = $_.Exception.Message }; & $add (-not $m) 'Map' $(if ($m) { $m } else { $Settings['map'] })
  if (-not (Test-SrvUp)) { $who = Get-PortUser ([int]$Settings['port']); & $add (-not $who) 'Port' $(if ($who) { "Port $($Settings['port']) is used by $who." } else { "Port $($Settings['port']) is free." }) }
  else { & $add $script:Live.ready 'Rules in the server' $(if ($script:Live.ready) { 'Running.' } else { 'VedsNG Manager''s plugin has not answered. The log may say why.' }) }
  $bad = @(Get-Library | ForEach-Object { $_ } | Where-Object { $_.on -and $_.error }); & $add (-not $bad.Count) 'Mods' $(if ($bad.Count) { 'Broken: ' + (($bad | ForEach-Object { $_.title }) -join ', ') } else { "$((Get-ModTotals).on) on, all readable." })
  $c = @(Get-Clashes); $t = @($c | Where-Object { $_.twice })
  & $add $(if ($t.Count) { $false } elseif ($c.Count) { $null } else { $true }) 'Shared files' $(if ($c.Count) { ($c | Sort-Object { -$_.files } | Select-Object -First 12 | ForEach-Object { if ($_.twice) { "$($_.a) and $($_.b) are the same mod twice" } else { "$($_.a) and $($_.b) share $($_.files) files" } }) -join '; ' } else { 'No two mods use the same files.' })
  $d = [Math]::Round((New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($DataDir))).AvailableFreeSpace / 1GB, 1); & $add ($d -gt 5) 'Disk space' "$d GB free."
  return , $l
}

# never the key or a webhook, whatever wrote them there
function Hide-Secrets([string]$t) {
  foreach ($s in @($Settings['key']) + @($Settings['hooks'].Values)) { if ($s) { $t = $t.Replace([string]$s, '(hidden)') } }
  return $t
}
function Read-Tail([string]$path, [int]$max = 1500000) {
  if (-not (Test-Path -LiteralPath $path)) { return '' }
  $fs = New-Object IO.FileStream($path, 'Open', 'Read', 'ReadWrite, Delete')   # the server has it open
  try { if ($fs.Length -gt $max) { [void]$fs.Seek(-$max, 'End') }; $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8); return $sr.ReadToEnd() } finally { $fs.Close() }
}
$LogFiles = [ordered]@{ server = (Join-Path $SrvDir 'Server.log'); before = (Join-Path $SrvDir 'Server.old.log'); app = $LogFile }
function Get-LogLines($q) {
  $w = [string](G $q 'which')
  if ($w -eq 'config') { $t = Get-ConfigText } elseif ($LogFiles.Contains($w)) { $t = Read-Tail $LogFiles[$w] } else { throw 'Not found.' }
  $f = [string](G $q 'q'); $bad = (G $q 'bad') -eq '1'
  # not BeamHost's own talk with the server
  $l = @((Hide-Secrets $t) -split "`r?`n" | Where-Object { $_ -and $_ -notmatch '^(##BH |> |lua( @\S+)?> |Attached to Lua|Detached from Lua|No players online)' -and (-not $bad -or $_ -match '\[(WARN|ERROR|LUA ERROR|LUA WARN|FATAL)\]|error|failed|could not') -and (-not $f -or $_.IndexOf($f, [StringComparison]::OrdinalIgnoreCase) -ge 0) } | Select-Object -Last 1500)
  return @{ ok = $true; lines = $l }
}
function Get-Report {
  $l = @("$AppName $AppVersion, $((Get-Date).ToString('yyyy-MM-dd HH:mm'))", "Windows $([Environment]::OSVersion.Version), server $($script:Srv.state)", '')
  foreach ($c in (Get-Checks)) { $l += "$(if ($c.ok) { 'ok  ' } elseif ($null -eq $c.ok) { '-   ' } else { 'BAD ' })$($c.name): $($c.text)" }
  return Hide-Secrets ($l -join "`r`n")
}
function Save-Report {
  $p = Join-Path (Get-DownloadsDir) "VedsNG-Manager-report-$((Get-Date).ToString('yyyy-MM-dd-HHmmss')).zip"
  $z = [IO.Compression.ZipFile]::Open($p, 'Create')
  try {
    $files = [ordered]@{ 'report.txt' = (Get-Report); 'ServerConfig.toml' = (Get-ConfigText) }; foreach ($k in $LogFiles.Keys) { $files["$k.log"] = Read-Tail $LogFiles[$k] 20000000 }
    foreach ($k in $files.Keys) { $w = New-Object IO.StreamWriter($z.CreateEntry($k).Open(), $Utf8); $w.Write((Hide-Secrets $files[$k])); $w.Close() }
  } finally { $z.Dispose() }
  return $p
}

# ------------------------------------------------------------------ the live map's picture, from the game's or the mod's own files
$script:View = @{ map = ''; layers = @(); zip = '' }
function Get-MapView {
  $map = Get-LiveMap
  if ($script:View.map -eq $map) { return $script:View }
  $v = @{ map = $map; layers = @(); zip = '' }; $m = @(Get-Maps | ForEach-Object { $_ } | Where-Object { $_.map -eq $map }) | Select-Object -First 1
  if ($m) {
    $z = [IO.Compression.ZipFile]::OpenRead($m.zip)
    try {
      $v.zip = $m.zip; $dir = "levels/$($m.id)/"
      $read = { param($e) $sr = New-Object IO.StreamReader($e.Open()); $sr.ReadToEnd(); $sr.Close() }
      $find = { param($p) $p = $p.TrimStart('/'); $z.Entries | Where-Object { $_.FullName -eq $p } | Select-Object -First 1 }   # the files do not agree on capitals
      $num = '(-?[\d.]+(?:[eE][-+]?\d+)?)'
      $t = & $read (& $find "${dir}info.json"); $i = $t.IndexOf('"minimap"')
      if ($i -ge 0) {
        foreach ($x in [regex]::Matches($t.Substring($i), "`"file`"\s*:\s*`"([^`"]+)`"\s*,\s*`"size`"\s*:\s*\[\s*$num\s*,\s*$num\s*\]\s*,\s*`"offset`"\s*:\s*\[\s*$num\s*,\s*$num\s*\]")) {
          $n = $x.Groups; $e = & $find $(if ($n[1].Value -match '^/?levels/') { $n[1].Value } else { $dir + $n[1].Value })
          if ($e) { $v.layers += @{ file = $e.FullName; x = [double]::Parse($n[4].Value, $Inv); y = [double]::Parse($n[5].Value, $Inv); w = [double]::Parse($n[2].Value, $Inv); h = [double]::Parse($n[3].Value, $Inv) } }
        }
      }
      if (-not $v.layers.Count) {
        foreach ($e in @($z.Entries | Where-Object { $_.FullName -like "$dir*items.level.json" })) {
          $b = [regex]::Match((& $read $e), '(?m)^.*"class"\s*:\s*"TerrainBlock".*$').Value; if (-not $b) { continue }
          $pos = [regex]::Match($b, "`"position`"\s*:\s*\[\s*$num\s*,\s*$num"); $sq = [regex]::Match($b, "`"squareSize`"\s*:\s*$num"); $ter = & $find ([regex]::Match($b, '"terrainFile"\s*:\s*"([^"]+)"').Groups[1].Value)
          if (-not $pos.Success -or -not $ter) { continue }
          $img = [regex]::Match($b, '"minimapImage"\s*:\s*"([^"]+)"').Groups[1].Value; $pic = if ($img) { & $find $img }
          if (-not $pic) { $pic = $z.Entries | Where-Object { $_.FullName -match "^$([regex]::Escape($dir))[^/]*minimap[^/]*\.(png|jpg)$" } | Select-Object -First 1 }
          $s = $ter.Open(); $h = New-Object byte[] 5; [void]$s.Read($h, 0, 5); $s.Close()   # version, then the number of squares along a side
          $side = [BitConverter]::ToUInt32($h, 1) * $(if ($sq.Success) { [double]::Parse($sq.Groups[1].Value, $Inv) } else { 1.0 })
          if ($pic) { $v.layers += @{ file = $pic.FullName; x = [double]::Parse($pos.Groups[1].Value, $Inv); y = [double]::Parse($pos.Groups[2].Value, $Inv) + $side; w = $side; h = $side } }
          break
        }
      }
    } catch { Log "map picture: $($_.Exception.Message)" } finally { $z.Dispose() }
  }
  $script:View = $v; return $v
}
function Get-MapLayer([int]$n) {
  $v = Get-MapView; if ($n -lt 0 -or $n -ge $v.layers.Count) { return $null }
  $z = [IO.Compression.ZipFile]::OpenRead($v.zip)
  try { $ms = New-Object IO.MemoryStream; $s = $z.GetEntry($v.layers[$n].file).Open(); $s.CopyTo($ms); $s.Close(); return , $ms.ToArray() } finally { $z.Dispose() }
}

# ------------------------------------------------------------------ Steam friends (steam.ps1 does the talking, as in FREEDOM)
$SteamDir = Join-Path $DataDir 'steam'
$AddrFile = Join-Path $SteamDir 'address.txt'
$script:SteamJob = @{ proc = $null; out = ''; result = $null }
$script:Answerer = $null; $script:SteamNext = [datetime]::MinValue; $script:AnswerRetry = [datetime]::MinValue

function Start-SteamHelper([string]$mode, [string]$more) {
  if (-not $GameDir) { throw 'BeamNG.drive was not found on this PC.' }
  New-Dir $SteamDir
  $a = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $AppDir 'steam.ps1')`" -Mode $mode -GameDir `"$($GameDir.TrimEnd('\'))`" $more"
  return (Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $a -WindowStyle Hidden -PassThru)
}

function Start-SteamJob {
  $j = $script:SteamJob
  if ($j.proc -and -not $j.proc.HasExited) { return }   # already looking: the window waits for that answer
  $out = Join-Path $SteamDir ([guid]::NewGuid().ToString('N') + '.json')
  $script:SteamJob = @{ out = $out; result = $null; proc = (Start-SteamHelper 'list' "-Out `"$out`"") }
}

# what a friend's app said about their server, or $null when it is not a proper answer
function Read-FriendServer([string]$said) {
  $ip = $null
  if ($said -cnotmatch '^BHS!1\n((\d{1,3}(?:\.\d{1,3}){3}):(\d{4,5}))\n([^\n]{0,250})\n(\d{1,3})/(\d{1,3})\n(\w[\w.-]{0,80})$') { return $null }
  $r = @{ address = $matches[1]; name = $matches[4]; players = [int]$matches[5]; max = [int]$matches[6]; map = "/levels/$($matches[7])/info.json" }
  if (-not [Net.IPAddress]::TryParse($matches[2], [ref]$ip) -or [int]$matches[3] -gt 65535) { return $null }
  return $r
}

function Read-SteamResult($r) {
  if (-not [bool](G $r 'ok')) { return @{ error = [string](G $r 'error') } }
  return @{ friends = @(L $r 'friends' | ForEach-Object { @{ id = [string](G $_ 'id'); name = [string](G $_ 'name'); server = (Read-FriendServer ([string](G $_ 'said'))) } }) }
}

function Get-SteamJob {
  $j = $script:SteamJob
  if ($j.proc -and -not $j.result) {
    $ended = $j.proc.HasExited   # read first: the answer is written before the helper ends
    if (Test-Path -LiteralPath $j.out) { $j.result = Read-SteamResult (FromJson ([IO.File]::ReadAllText($j.out))); Remove-Item -LiteralPath $j.out -Force -ErrorAction SilentlyContinue }
    elseif ($ended) { $j.result = @{ error = 'Steam did not answer. Is it running?' } }
  }
  return @{ ok = $true; busy = [bool]($j.proc -and -not $j.result); result = $j.result }
}

function Get-SteamAnswer {
  if (-not $Settings['steamShare'] -or $script:Srv.state -ne 'running' -or $script:Router.state -ne 'open' -or -not $script:Router.external) { return '' }
  return "$($script:Router.external):$($Settings['port'])`n" + ([regex]::Replace([string]$Settings['name'], '\^[0-9a-z]|[\x00-\x1f]', '')).Trim() + "`n$(@($script:Srv.players).Count)/$($Settings['maxPlayers'])`n" + ([string]$Settings['map']).Split('/')[2]
}
function Stop-Answerer { if ($script:Answerer) { try { if (-not $script:Answerer.HasExited) { $script:Answerer.Kill() } } catch {}; $script:Answerer = $null } }

# lets Steam friends ask for the address. Only while the game runs: Steam shows whoever talks to it as playing.
function Step-Steam {
  if ((Get-Date) -lt $script:SteamNext) { return }
  $script:SteamNext = (Get-Date).AddSeconds(2)
  $a = Get-SteamAnswer
  if (-not $a -or -not (Get-Process -Name BeamNG.drive* -ErrorAction SilentlyContinue)) { Stop-Answerer; return }
  New-Dir $SteamDir; [IO.File]::WriteAllText($AddrFile, $a, $Utf8)
  if ((-not $script:Answerer -or $script:Answerer.HasExited) -and (Get-Date) -ge $script:AnswerRetry) {
    $script:AnswerRetry = (Get-Date).AddSeconds(60)
    $script:Answerer = Start-SteamHelper 'answer' "-AddrFile `"$AddrFile`" -ParentPid $PID"
  }
}

# ------------------------------------------------------------------ what the window can ask for, on top of beamhost.ps1
function Handle-More([string]$method, [string]$path, $q, $body, [string]$upload) {
  switch ("$method $path") {
    'GET /api/community' { return Get-Community }
    'GET /api/kinds' { return @{ ok = $true; items = (Get-Kinds) } }
    'GET /api/plugins' { return Get-Plugins }
    'GET /api/live' { return Get-Live }
    'GET /api/steam' { return Get-SteamJob }
    'POST /api/steam' { Start-SteamJob; return @{ ok = $true } }
    'POST /api/toggleall' { return Set-AllMods ([bool](G $body 'on')) }
    'GET /api/clashes' { return @{ ok = $true; items = @(Get-Clashes) } }
    'GET /api/checks' { return @{ ok = $true; items = (Get-Checks) } }
    'GET /api/report' { return @{ ok = $true; text = (Get-Report) } }
    'GET /api/log' { return Get-LogLines $q }
    'GET /api/mapview' { $v = Get-MapView; return @{ ok = $true; map = $v.map; layers = @($v.layers | ForEach-Object { @{ x = $_.x; y = $_.y; w = $_.w; h = $_.h } }) } }
    'POST /api/rules' { Set-Rules (G $body 'rules'); return @{ ok = $true } }
    'POST /api/role' { Set-Role $body; return @{ ok = $true } }
    'POST /api/player' { Set-Player $body; return @{ ok = $true } }
    'POST /api/world' { Set-World $body; return @{ ok = $true } }
    'POST /api/event' { Set-Event $body; return @{ ok = $true } }
    'POST /api/planned' { Set-Planned $body; return @{ ok = $true } }
    'POST /api/hooks' { Set-Hooks $body; return @{ ok = $true } }
    'POST /api/hooktest' { Test-Hook ([string](G $body 'which')); return @{ ok = $true } }
    'POST /api/count' { Send-Plugin @{ c = 'count'; n = (Clean 'i:1:30:5' (G $body 'n')) }; return @{ ok = $true } }
    'POST /api/gps' {
      if (-not $Comm['world'].on) { throw 'Turn on Extras first: only that small mod can set a route in a player''s game.' }
      Send-Plugin @{ c = 'do'; pid = -1; data = @{ what = 'gps'; x = [double](G $body 'x'); y = [double](G $body 'y') } }; return @{ ok = $true }
    }
    'POST /api/plugin' { Add-Plugin ([string](G $body 'id')); return @{ ok = $true } }
    'POST /api/pluginupload' { try { return Check-PluginFile $upload ([string](G $q 'name')) } finally { Remove-Item -LiteralPath $upload -Force -ErrorAction SilentlyContinue } }
    'POST /api/plugininstall' { Add-WaitingPlugin; return @{ ok = $true } }
    'POST /api/plugindel' { Remove-Plugin ([string](G $body 'folder')); return @{ ok = $true } }
    'POST /api/pluginpage' { $c = $Catalog | Where-Object { $_.id -eq [string](G $body 'id') } | Select-Object -First 1; if (-not $c) { throw 'Not found.' }; Open-Url $(if ($c.page) { $c.page } else { "https://github.com/$($c.repo)" }); return @{ ok = $true } }
    'POST /api/removeall' {
      if (Test-SrvUp) { throw 'Stop the server first.' }
      $n = 0; foreach ($m in @(Get-Library | ForEach-Object { $_ })) { try { Remove-Mod $m.file; $n++ } catch { Log "remove all, $($m.file): $($_.Exception.Message)" } }
      return @{ ok = $true; n = $n }
    }
    'POST /api/savereport' { $p = Save-Report; Start-Process explorer.exe "/select,`"$p`""; return @{ ok = $true } }
  }
  throw 'Not found.'
}
