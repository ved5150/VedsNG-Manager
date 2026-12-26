# BeamHost: players, bans, roles, rules, events and stats. ASCII only.
# The rules run inside the server, in plugin\main.lua. This file keeps them, writes them to state.json for the plugin, and reads what it reports.
$AppHome = $PSScriptRoot
$CommFile = Join-Path $DataDir 'community.json'
$PlugDir = Join-Path $SrvDir 'Resources\Server\BeamHost'
$Comm = Load-JsonFile $CommFile

# ------------------------------------------------------------------ what can be set, and to what
# b = yes or no, i = whole number (least:most:normal), n = number, s = one line of text (longest:normal), t = many lines, l = list of texts (longest), e = one of (a|b:normal)
$Vote = @{ on = 'b:0'; percent = 'i:1:100:60'; min = 'i:2:50:3'; seconds = 'i:15:600:60' }
$RuleDef = @{
  chat = @{
    welcome = @{ on = 'b:0'; text = 's:300:Welcome {player}! Players here now: {players}.' }
    joinLeave = @{ on = 'b:0'; join = 's:200:{player} joined.'; leave = 's:200:{player} left.' }
    announce = @{ on = 'b:0'; every = 'i:1:240:15'; lines = 'l:200' }
    commands = @{ on = 'b:1'; prefix = 's:3:/' }
  }
  votes = @{ kick = $Vote + @{ ban = 'i:0:10080:10' }; map = $Vote + @{ only = 'l:200' } }
  vehicles = @{ on = 'b:0'; max = 'i:0:50:0'; blocked = 'l:60'; trailers = 'b:0'; props = 'b:0' }
  joining = @{
    guests = 'e:play|watch|block:play'; whitelist = 'b:0'
    queue = @{ on = 'b:0'; slots = 'i:1:100:8' }
    reserved = @{ on = 'b:0'; open = 'i:1:100:6'; text = 's:200:The last places are kept for members.' }
    afk = @{ on = 'b:0'; minutes = 'i:1:240:15'; onlyFull = 'b:1' }
  }
  screen = @{ messages = 'b:1'; rules = @{ on = 'b:0'; title = 's:60:Rules'; text = 't:2000:'; must = 'b:1' } }
}
$RoleDef = @{ name = 's:30:Role'; color = 's:7:#ffcf1f'; tag = 'b:1'; limit = 'i:0:50:0'; kick = 'b:0'; mute = 'b:0'; ban = 'b:0'; skipQueue = 'b:0'; skipWhitelist = 'b:0'; ignoreVehicles = 'b:0'; trailersProps = 'b:0'; world = 'b:0' }
$WorldDef = @{ on = 'b:0'; hour = 'n:-1:24:-1'; play = 'b:0'; dayMinutes = 'i:1:1440:30'; weather = 'e:|clear|cloudy|foggy|rain|storm:'; gravity = 'n:-30:0:-9.81'; hideNames = 'b:0' }
$EventDef = @{ name = 's:60:'; kind = 'e:pin|trial|route|station|zone:pin'; radius = 'i:3:100:10'; loop = 'b:0'; laps = 'i:1:50:1'; mustStop = 'b:0'; zone = 'e:closed|speed:closed'; limit = 'i:5:300:50'; grace = 'i:0:120:10'; removeAfter = 'i:0:20:0'; gives = 'e:both|fuel|repair:both' }

function Clean($def, $v) {
  if ($def -is [hashtable]) { $o = @{}; foreach ($k in $def.Keys) { $o[$k] = Clean $def[$k] (G $v $k) }; return $o }
  $t = $def.Substring(0, 1)
  if ($t -in 's', 't') {
    $p = $def -split ':', 3; if ($null -eq $v) { return $p[2] }
    $s = [regex]::Replace(([string]$v).Replace("`r", ''), $(if ($t -eq 't') { '[\x00-\x09\x0b-\x1f\x7f]+' } else { '[\x00-\x1f\x7f]+' }), ' ').Trim()
    return $s.Substring(0, [Math]::Min($s.Length, [int]$p[1]))
  }
  $p = $def -split ':'
  if ($t -eq 'b') { if ($null -eq $v) { return $p[1] -eq '1' }; return [bool]$v }
  if ($t -eq 'e') { if ($null -ne $v -and [string]$v -in ($p[1] -split '\|')) { return [string]$v }; return $p[2] }
  if ($t -eq 'l') {
    $l = @($(if ($v -is [string]) { $v -split "`n" } else { $v }) | ForEach-Object { Clean "s:$($p[1]):" $_ } | Where-Object { $_ } | Select-Object -Unique -First 200)
    return , $l
  }
  $n = 0.0
  if ($null -eq $v -or -not [double]::TryParse([string]::Format($Inv, '{0}', $v), 'Float', $Inv, [ref]$n) -or [double]::IsNaN($n)) { $n = [double]::Parse($p[3], $Inv) }
  $n = [Math]::Max([double]::Parse($p[1], $Inv), [Math]::Min([double]::Parse($p[2], $Inv), $n))
  if ($t -eq 'i') { return [int]$n } else { return $n }
}

if (-not (G $Comm 'roles')) {
  $Comm['roles'] = @{
    vip = Clean $RoleDef @{ name = 'VIP'; color = '#ffcf1f'; skipQueue = $true; skipWhitelist = $true }
    mod = Clean $RoleDef @{ name = 'Moderator'; color = '#55d38f'; kick = $true; mute = $true; skipQueue = $true; skipWhitelist = $true; world = $true }
    admin = Clean $RoleDef @{ name = 'Admin'; color = '#ff6b5e'; kick = $true; mute = $true; ban = $true; skipQueue = $true; skipWhitelist = $true; ignoreVehicles = $true; trailersProps = $true; world = $true }
  }
}
if (-not (G $Comm 'rules') -and -not $Settings['guests']) { $Comm['rules'] = @{ joining = @{ guests = 'block' } } }
$Comm['rules'] = Clean $RuleDef (G $Comm 'rules')
$Comm['world'] = Clean $WorldDef (G $Comm 'world')
foreach ($k in 'people', 'cars') { if ((G $Comm $k) -isnot [System.Collections.IDictionary]) { $Comm[$k] = @{} } }
foreach ($k in 'bans', 'events', 'planned') { $l = New-Object System.Collections.ArrayList; foreach ($x in (G $Comm $k)) { if ($x) { [void]$l.Add($x) } }; $Comm[$k] = $l }

$script:CommDirty = $false; $script:CommSaved = Get-Date
$script:Stale = $true          # state.json is older than what is set here
$script:BhToken = ''
$script:Online = @{}           # server id -> name, guest, ip, id, seen
$script:Live = @{ ready = $false; at = 0; p = @() }
$LiveFile = Join-Path $SrvDir 'BeamHost-live.json'   # where every car is, written by the plugin twice a second

function Save-Comm { Save-JsonFile $CommFile $Comm; $script:CommDirty = $false; $script:CommSaved = Get-Date }
function Set-Changed { Save-Comm; $script:Stale = $true }
function Get-Epoch { return [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function New-Id { return [guid]::NewGuid().ToString('N').Substring(0, 8) }

# ------------------------------------------------------------------ to and from the plugin
$script:Kinds = $null
# model -> type (Car, Trailer, Prop...) and name, from the game's and the mods' own files
function Get-Kinds {
  $files = @(Get-ChildItem -LiteralPath $ModsOn -Filter '*.zip' -File)
  if ($GameDir) { $files += @(Get-ChildItem -LiteralPath (Join-Path $GameDir 'content\vehicles') -Filter '*.zip' -File -ErrorAction SilentlyContinue) }
  $sig = '2|' + ($files | Measure-Object -Property Length -Sum).Sum + '|' + $files.Count
  if ($script:Kinds -and $script:Kinds.sig -eq $sig) { return $script:Kinds.items }
  $cache = Join-Path $DataDir 'kinds.json'; $c = Load-JsonFile $cache
  if ((G $c 'sig') -ne $sig) {
    $items = @{}; $words = @{}   # the game writes labels like vehiclesData.utv.Name and keeps the names apart
    $en = if ($GameDir) { Join-Path $GameDir 'locales\translations\en-US\vehiclesGenerated.translation.json' }
    if ($en -and (Test-Path -LiteralPath $en)) { foreach ($m in [regex]::Matches([IO.File]::ReadAllText($en), '"(vehiclesData\.\w+\.(?:Name|Brand))"\s*:\s*"([^"]*)"')) { $words[$m.Groups[1].Value] = $m.Groups[2].Value } }
    foreach ($f in $files) {
      $z = $null
      try {
        $z = [IO.Compression.ZipFile]::OpenRead($f.FullName)
        $e = $z.GetEntry("vehicles/$($f.BaseName)/info.json")
        foreach ($x in $(if ($e) { $e } else { $z.Entries | Where-Object { $_.FullName -match '^vehicles/[^/]+/info\.json$' } })) {
          $sr = New-Object IO.StreamReader($x.Open()); $t = $sr.ReadToEnd(); $sr.Close()
          $v = { param($k) $s = [regex]::Match($t, "`"$k`"\s*:\s*`"([^`"]*)`"").Groups[1].Value; if ($s -like 'vehiclesData.*') { [string]$words[$s] } else { $s } }
          $items[$x.FullName.Split('/')[1]] = @{ type = (& $v 'Type'); name = ("$(& $v 'Brand') $(& $v 'Name')").Trim() }
        }
      } catch { Log "vehicles in $($f.Name): $($_.Exception.Message)" } finally { if ($z) { $z.Dispose() } }
    }
    $c = @{ sig = $sig; items = $items }; Save-JsonFile $cache $c
  }
  $script:Kinds = @{ sig = $sig; items = (G $c 'items') }
  return $script:Kinds.items
}

function Get-PluginState {
  $now = Get-Epoch; $rules = $Comm['rules']; $w = $Comm['world']; $live = Get-LiveMap
  $ppl = @{}
  foreach ($k in $Comm['people'].Keys) {
    $o = @{}; $x = $Comm['people'][$k]
    if (G $x 'role') { $o.role = G $x 'role' }; if (G $x 'white') { $o.white = $true }; if ($null -ne (G $x 'mute')) { $o.mute = G $x 'mute' }
    if ($o.Count) { $ppl[$k] = $o }
  }
  $kinds = @{}
  if ($rules.vehicles.on -and ($rules.vehicles.trailers -or $rules.vehicles.props)) { $all = Get-Kinds; foreach ($k in $all.Keys) { $kinds[$k] = [string](G $all[$k] 'type') } }
  $only = $rules.votes.map.only
  $world = @{ on = $w.on; play = $w.play; dayMinutes = $w.dayMinutes; gravity = $w.gravity; hideNames = $w.hideNames }
  if ($w.hour -ge 0) { $world.hour = $w.hour }; if ($w.weather) { $world.weather = $w.weather }
  return @{
    token = $script:BhToken; maxPlayers = [int]$Settings['maxPlayers']; rules = $rules; roles = $Comm['roles']; people = $ppl; kinds = $kinds; world = $world
    bans = @($Comm['bans'] | ForEach-Object { @{ name = (G $_ 'name').ToLowerInvariant(); id = (G $_ 'beammp'); ips = @(L $_ 'ips'); until = (G $_ 'until'); reason = (G $_ 'reason') } })
    maps = @(if ($rules.votes.map.on) { Get-Maps | ForEach-Object { $_ } | Where-Object { -not $only.Count -or $_.map -in $only } | ForEach-Object { @{ title = $_.title; map = $_.map } } })
    planned = @($Comm['planned'] | Where-Object { (G $_ 'at') -gt $now } | Sort-Object { G $_ 'at' } | ForEach-Object { @{ id = (G $_ 'id'); at = (G $_ 'at'); title = (G $_ 'title'); label = ([DateTimeOffset]::FromUnixTimeSeconds((G $_ 'at')).LocalDateTime.ToString('ddd d MMM HH:mm', $Inv) + ': ' + (G $_ 'title') + '. ' + (G $_ 'text')).Trim(' .') } })
    events = @($Comm['events'] | Where-Object { (G $_ 'map') -eq $live -and (G $_ 'kind') -ne 'pin' } | ForEach-Object {
        $o = @{ id = (G $_ 'id'); points = (G $_ 'points') }; foreach ($k in $EventDef.Keys) { $o[$k] = G $_ $k }
        $r = @(L $_ 'records'); if ($r.Count -and $r[0]) { $o.best = G $r[0] 'ms' }
        $o
      })
  }
}
# the map the server runs, which may not be the one picked for the next start
$script:RanMap = ''
function Get-LiveMap { if ($script:RanMap -and (Test-SrvUp)) { return $script:RanMap }; return [string]$Settings['map'] }
function Write-PluginState { New-Dir $PlugDir; Save-JsonFile (Join-Path $PlugDir 'state.json') (Get-PluginState); $script:Stale = $false }

# called before every start
function Install-Plugin {
  $script:BhToken = [guid]::NewGuid().ToString('N')
  $script:Live = @{ ready = $false; at = 0; p = @() }; Remove-Item -LiteralPath $LiveFile -Force -ErrorAction SilentlyContinue
  $script:RanMap = [string]$Settings['map']
  New-Dir $PlugDir
  Copy-Item -LiteralPath "$AppHome\plugin\main.lua" -Destination (Join-Path $PlugDir 'main.lua') -Force
  Write-PluginState; Update-Extras
}

# the small mod players get while "Time and weather" is on
function Update-Extras {
  $z = Join-Path $ModsOn $ExtrasZip; $src = @{ 'scripts/beamhost/modScript.lua' = "$AppHome\plugin\modScript.lua"; 'lua/ge/extensions/beamhost.lua' = "$AppHome\plugin\client.lua" }
  $have = Test-Path -LiteralPath $z
  if (-not $Comm['world'].on) { if ($have) { Remove-Item -LiteralPath $z -Force }; return }
  if ($have -and -not @($src.Values | Where-Object { (Get-Item -LiteralPath $_).LastWriteTimeUtc -gt (Get-Item -LiteralPath $z).LastWriteTimeUtc }).Count) { return }
  if ($have) { Remove-Item -LiteralPath $z -Force }
  $a = [IO.Compression.ZipFile]::Open($z, 'Create')
  try { foreach ($k in $src.Keys) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($a, $src[$k], $k) } } finally { $a.Dispose() }
}

# through the server's Lua console. "=" is written as an escape, so no text can close the ]==] early
function Send-Plugin($cmd) {
  if (-not $script:Live.ready) { throw 'The server is not ready for that yet. Try again in a moment.' }
  $j = (ToJson $cmd).Replace('=', '\u003d')
  Send-Srv 'lua BeamHost'; Send-Srv "BH([==[$j]==])"; Send-Srv ':exit'
}

function Read-Plugin([string]$json) {
  $e = FromJson $json; $name = [string](G $e 'name')
  switch ([string](G $e 'e')) {
    'hello' { $script:Live.ready = $true }
    'join' {
      $script:Online[[int](G $e 'pid')] = @{ name = $name; guest = [bool](G $e 'guest'); ip = [string](G $e 'ip'); id = [string](G $e 'id'); seen = Get-Date }
      if (-not (G $e 'guest')) {   # guests get a new number as a name every time: nothing to remember
        $x = Get-Person $name $true; $x['id'] = [string](G $e 'id'); $x['last'] = Get-Epoch
        $ip = [string](G $e 'ip'); $ips = @(L $x 'ips' | Where-Object { $_ -and $_ -ne $ip }); if ($ip) { $ips = @($ip) + $ips }; $x['ips'] = @($ips | Select-Object -First 10)
        $script:CommDirty = $true
      }
      Send-Hook 'players' "**$name** joined"
    }
    'leave' { Add-PlayTime; $script:Online.Remove([int](G $e 'pid')); Send-Hook 'players' "**$name** left" }
    'refused' { Send-Hook 'players' "**$name** could not join: $(G $e 'why')" }
    'chat' { Send-Hook 'chat' "**$name**: $(G $e 'text')" }
    'car' {
      $m = [string](G $e 'model')
      if (G $e 'why') { Send-Hook 'cars' "**$name** could not use $m. $(G $e 'why')" }
      else { $Comm['cars'][$m] = 1 + [int](G $Comm['cars'] $m); $script:CommDirty = $true; Send-Hook 'cars' "**$name** took a $m" }
    }
    'mod' {
      $what = [string](G $e 'what'); $min = [int](G $e 'minutes'); $why = [string](G $e 'reason')
      if ($what -eq 'ban') { Add-Ban $name $why $min ([string](G $e 'by')) }
      if ($what -eq 'mute') { (Get-Person $name $true)['mute'] = $(if ($min) { (Get-Epoch) + 60 * $min } else { 0 }) }
      if ($what -eq 'unmute') { [void](Get-Person $name $true).Remove('mute') }
      Add-History $name $what $why $min ([string](G $e 'by')); Set-Changed
    }
    'lap' { Add-Record $e }
    'votemap' { Switch-Map ([string](G $e 'map')) }
    'world' {
      if ($null -ne (G $e 'hour')) { $Comm['world'].hour = [double](G $e 'hour') }; if (G $e 'weather') { $Comm['world'].weather = [string](G $e 'weather') }
      $Comm['world'] = Clean $WorldDef $Comm['world']; Set-Changed
    }
  }
}

function Add-PlayTime {
  $t = Get-Date
  foreach ($o in $script:Online.Values) {
    if (-not $o.guest) { $x = Get-Person $o.name $true; $x['seconds'] = [int](G $x 'seconds') + [int]($t - $o.seen).TotalSeconds; $x['last'] = Get-Epoch; $script:CommDirty = $true }
    $o.seen = $t
  }
}

function Get-Live {
  $f = New-Object IO.FileInfo $LiveFile
  if (-not (Test-SrvUp) -or -not $f.Exists -or ([datetime]::UtcNow - $f.LastWriteTimeUtc).TotalSeconds -gt 3) { $script:Live.p = @() }   # the plugin stops writing when nobody is on
  elseif ($f.LastWriteTimeUtc.Ticks -ne $script:Live.at) {
    try { $script:Live.p = @(L (FromJson (Read-Tail $LiveFile)) 'p'); $script:Live.at = $f.LastWriteTimeUtc.Ticks } catch { }   # caught it half written: the next one is half a second away
  }
  return @{ ok = $true; ready = $script:Live.ready; p = $script:Live.p; at = $script:Live.at / 10000 }
}

function Step-People {
  if ($script:Srv.state -ne 'running' -and $script:Srv.state -ne 'starting') {
    if ($script:Online.Count) { Add-PlayTime; $script:Online = @{} }
    $script:Live = @{ ready = $false; at = 0; p = @() }
  } elseif ($script:Stale -and $script:Live.ready -and $script:Srv.state -eq 'running') {
    try { Write-PluginState; Send-Plugin @{ c = 'reload' } } catch { Log "rules to the server: $($_.Exception.Message)" }   # tried again next time
  }
  if ($script:Online.Count -and @($script:Online.Values | Where-Object { ((Get-Date) - $_.seen).TotalSeconds -gt 30 }).Count) { Add-PlayTime }
  if ($script:CommDirty -and ((Get-Date) - $script:CommSaved).TotalSeconds -gt 10) { Save-Comm }
}

# ------------------------------------------------------------------ players
function Get-Person([string]$name, [bool]$make = $false) {
  $k = $name.ToLowerInvariant(); $x = G $Comm['people'] $k
  if (-not $x -and $make) { $x = @{ name = $name; first = Get-Epoch; last = 0; seconds = 0; ips = @(); id = ''; history = @() }; $Comm['people'][$k] = $x }
  return $x
}
function Add-History([string]$name, [string]$what, [string]$why, [int]$minutes, [string]$by) {
  $x = Get-Person $name $true
  $x['history'] = @(@{ at = Get-Epoch; what = $what; why = $why; minutes = $minutes; by = $by }) + @(@(L $x 'history') | Where-Object { $_ } | Select-Object -First 49)
  $long = if ($what -in 'ban', 'mute') { if ($minutes) { " for $minutes minutes" } else { ' for good' } } else { '' }
  Send-Hook 'mod' "**$name**: $what$long, by $by$(if ($why) { ". $why" })"
}
function Find-Online([string]$name) { foreach ($k in $script:Online.Keys) { if ($script:Online[$k].name -eq $name) { return $k } }; return -1 }

# an address at home is never banned: that would lock out the host and everyone in the house
function Test-HomeIp([string]$ip) { return (-not $ip) -or (Test-PrivateIp ($ip -replace '^::ffff:', '')) -or $ip -match '^(::ffff:)?127\.|^::1$|^169\.254\.|^f[cd]|^fe80' }

function Add-Ban([string]$name, [string]$why, [int]$minutes, [string]$by) {
  $x = Get-Person $name; $on = Find-Online $name
  $ips = @(L $x 'ips'); $id = [string](G $x 'id')
  if ($on -ge 0) { $ips += $script:Online[$on].ip; if (-not $id) { $id = $script:Online[$on].id } }
  foreach ($b in @($Comm['bans'] | Where-Object { (G $_ 'name') -eq $name })) { $Comm['bans'].Remove($b) }
  [void]$Comm['bans'].Add(@{ id = New-Id; name = $name; beammp = $id; ips = @($ips | Where-Object { -not (Test-HomeIp $_) } | Select-Object -Unique); until = $(if ($minutes) { (Get-Epoch) + 60 * $minutes } else { 0 }); reason = $why; by = $by; at = Get-Epoch })
}

function Set-Player($b) {
  $what = [string](G $b 'what'); $why = Clean 's:200:' (G $b 'reason'); $min = Clean 'i:0:5256000:0' (G $b 'minutes')
  if ($what -eq 'unban') { foreach ($x in @($Comm['bans'] | Where-Object { (G $_ 'id') -eq [string](G $b 'id') })) { $Comm['bans'].Remove($x); Add-History (G $x 'name') 'unban' '' 0 'host' }; Set-Changed; return }
  $names = @(([string](G $b 'name')) -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
  if (-not $names.Count) { throw 'Type a player name.' }
  if (@($names | Where-Object { $_.Length -gt 60 -or $_ -match '[\x00-\x1f]' }).Count) { throw 'That is not a player name.' }
  foreach ($name in $names) {
    $on = Find-Online $name
    if ($what -in 'kick', 'tell', 'warn', 'remove', 'do' -and $on -lt 0) { throw "$name is not on the server right now." }
    switch ($what) {
      'kick' { Kick-Player $on $why; Add-History $name 'kick' $why 0 'host'; $script:CommDirty = $true }
      'ban' { Add-Ban $name $why $min 'host'; Add-History $name 'ban' $why $min 'host'; if ($on -ge 0) { Kick-Player $on $(if ($why) { "You are banned. $why" } else { 'You are banned.' }) } }
      'mute' { (Get-Person $name $true)['mute'] = $(if ($min) { (Get-Epoch) + 60 * $min } else { 0 }); Add-History $name 'mute' $why $min 'host'; if ($on -ge 0) { Send-Plugin @{ c = 'tell'; pid = $on; name = $name; text = 'You are muted. Nobody sees what you write.' } } }
      'unmute' { [void](Get-Person $name $true).Remove('mute'); Add-History $name 'unmute' '' 0 'host'; if ($on -ge 0) { Send-Plugin @{ c = 'tell'; pid = $on; name = $name; text = 'You can write again.' } } }
      'tell' { if (-not $why) { throw 'Type a message.' }; Send-Plugin @{ c = 'tell'; pid = $on; name = $name; text = "Host: $why" } }
      'warn' { if (-not $why) { throw 'Type a message.' }; Send-Plugin @{ c = 'tell'; pid = $on; name = $name; text = "Warning from the host: $why"; warn = $true }; Add-History $name 'warning' $why 0 'host'; $script:CommDirty = $true }
      'role' { $r = [string](G $b 'role'); if ($r -and -not (G $Comm['roles'] $r)) { throw 'No such role.' }; (Get-Person $name $true)['role'] = $r }
      'white' { (Get-Person $name $true)['white'] = [bool](G $b 'on') }
      'remove' { Send-Plugin @{ c = 'remove'; pid = $on; name = $name } }
      'do' {
        if (-not $Comm['world'].on) { throw 'Turn on Extras first: only that small mod can do this in a player''s game.' }
        $d = [string](G $b 'do'); if ($d -notin 'freeze', 'unfreeze', 'road', 'engine', 'repair', 'move') { throw 'Not found.' }
        $data = @{ what = $d }; if ($d -eq 'move') { $data.x = [double](G $b 'x'); $data.y = [double](G $b 'y') }
        Send-Plugin @{ c = 'do'; pid = $on; name = $name; data = $data }
      }
      'forget' { [void]$Comm['people'].Remove($name.ToLowerInvariant()) }
      default { throw 'Not found.' }
    }
  }
  if ($what -in 'ban', 'mute', 'unmute', 'role', 'white', 'forget') { Set-Changed }
}

# ------------------------------------------------------------------ rules, roles, events
function Set-Rules($r) {
  $Comm['rules'] = Clean $RuleDef $r
  if (-not $Comm['rules'].chat.commands.prefix) { $Comm['rules'].chat.commands.prefix = '/' }
  $Settings['guests'] = $Comm['rules'].joining.guests -ne 'block'; Save-Settings
  Set-Changed
}
function Set-Role($b) {
  $id = [string](G $b 'id')
  if (G $b 'delete') {
    [void]$Comm['roles'].Remove($id)
    foreach ($x in $Comm['people'].Values) { if ((G $x 'role') -eq $id) { $x['role'] = '' } }
  } else {
    $r = Clean $RoleDef $b; if (-not $r.name) { throw 'Give the role a name.' }; if ($r.color -notmatch '^#[0-9a-fA-F]{6}$') { $r.color = '#ffcf1f' }
    if (-not $id -or -not (G $Comm['roles'] $id)) { $id = 'r' + (New-Id) }
    $Comm['roles'][$id] = $r
  }
  Set-Changed
}
function Set-World($b) {
  $was = $Comm['world'].on; $Comm['world'] = Clean $WorldDef $b; Set-Changed
  if ($was -ne $Comm['world'].on) { Update-Extras; Update-RunningMods }
}

function Set-Event($b) {
  $id = [string](G $b 'id'); $old = @($Comm['events'] | Where-Object { (G $_ 'id') -eq $id -and $id }) | Select-Object -First 1
  if (G $b 'delete') { if ($old) { $Comm['events'].Remove($old); Set-Changed }; return }
  if (G $b 'clear') { if ($old) { $old['records'] = @(); Set-Changed }; return }
  $e = Clean $EventDef $b; if (-not $e.name) { throw 'Give it a name.' }
  $pts = @(foreach ($p in (G $b 'points')) { if (@($p).Count -ge 2) { , @([Math]::Round([double]$p[0], 1), [Math]::Round([double]$p[1], 1)) } })
  $least = @{ pin = 1; station = 1; trial = 2; route = 2; zone = 3 }[$e.kind]
  if ($pts.Count -lt $least) { throw $(if ($least -eq 1) { 'Click the map to place it.' } else { "Click at least $least points on the map." }) }
  if ($pts.Count -gt 200) { throw 'That is too many points.' }
  $e.points = $pts; $e.map = if ($old) { G $old 'map' } else { Get-LiveMap }
  $e.id = if ($old) { $id } else { New-Id }
  # times on another course do not count
  $e.records = @(if ($old -and (ToJson @((G $old 'points'), (G $old 'laps'), (G $old 'loop'), (G $old 'mustStop'))) -eq (ToJson @($pts, $e.laps, $e.loop, $e.mustStop))) { L $old 'records' })
  if ($old) { $Comm['events'][$Comm['events'].IndexOf($old)] = $e } else { [void]$Comm['events'].Add($e) }
  Set-Changed
}
function Add-Record($e) {
  foreach ($x in $Comm['events']) {
    if ((G $x 'id') -ne (G $e 'ev')) { continue }
    $name = [string](G $e 'name'); $ms = [int](G $e 'ms')
    $l = @(@(L $x 'records') | Where-Object { $_ }); $mine = $l | Where-Object { (G $_ 'name') -eq $name } | Select-Object -First 1
    if ($mine -and (G $mine 'ms') -le $ms) { return }
    $l = @($l | Where-Object { (G $_ 'name') -ne $name }) + @(@{ name = $name; ms = $ms; model = [string](G $e 'model'); splits = @(L $e 'splits'); at = Get-Epoch })
    $x['records'] = @($l | Sort-Object { [int](G $_ 'ms') } | Select-Object -First 50); $script:CommDirty = $true
  }
}
function Set-Planned($b) {
  $id = [string](G $b 'id')
  if (G $b 'delete') { foreach ($x in @($Comm['planned'] | Where-Object { (G $_ 'id') -eq $id })) { $Comm['planned'].Remove($x) }; Set-Changed; return }
  $title = Clean 's:80:' (G $b 'title'); $at = [long](G $b 'at')
  if (-not $title) { throw 'Give the event a name.' }; if ($at -lt (Get-Epoch)) { throw 'Pick a time that is still to come.' }
  [void]$Comm['planned'].Add(@{ id = New-Id; title = $title; text = (Clean 's:300:' (G $b 'text')); at = $at }); Set-Changed
}
function Switch-Map([string]$map) {
  if (-not @(Get-Maps | ForEach-Object { $_ } | Where-Object { $_.map -eq $map }).Count) { return }
  $Settings['map'] = $map; Save-Settings; $script:Stale = $true
  if ($script:Srv.state -eq 'running') { try { Send-Srv 'say The map is changing. Join again in a moment.' } catch {}; Stop-Srv $true }
}

function Get-Community {
  return @{ ok = $true; people = $Comm['people']; bans = $Comm['bans']; roles = $Comm['roles']; rules = $Comm['rules']; world = $Comm['world']; events = $Comm['events']; planned = $Comm['planned']; cars = $Comm['cars']; now = Get-Epoch; online = @($script:Online.Values | ForEach-Object { $_.name }) }
}
