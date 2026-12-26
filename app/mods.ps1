# BeamHost: the mods on the server, BeamNG's mod site, and maps. ASCII only.
# A mod is on when its zip is in the server's Resources\Client folder: BeamMP sends everything there to players.
$ModsOff = Join-Path $DataDir 'mods-off'
$ModsFile = Join-Path $DataDir 'mods.json'
$WorkDir = Join-Path $DataDir 'work'
New-Dir $ModsOff; New-Dir $WorkDir
$ModInfo = Load-JsonFile $ModsFile   # file name -> id, title, version, thumb, path, added
$Site = 'https://www.beamng.com'
$ExtrasZip = 'BeamHostExtras.zip'   # BeamHost's own small mod (people.ps1): not listed with the others

function Safe-ZipName([string]$name) {
  $n = [IO.Path]::GetFileNameWithoutExtension(($name -replace '[\\/:*?"<>|]', '_'))
  $n = [regex]::Replace($n, '[^A-Za-z0-9_.-]+', '_').Trim('_', '.')
  if (-not $n) { $n = 'mod' }
  return $n.Substring(0, [Math]::Min($n.Length, 100)) + '.zip'
}

# ------------------------------------------------------------------ looking inside zips (nothing is ever unpacked)
$script:ZipCache = @{}
function Read-ModZip([string]$path) {
  $f = Get-Item -LiteralPath $path
  $ck = "$($f.FullName)|$($f.Length)|$($f.LastWriteTimeUtc.Ticks)"
  if ($script:ZipCache.ContainsKey($ck)) { return $script:ZipCache[$ck] }
  $r = @{ ok = $false; sure = $false; error = ''; maps = @(); kind = 'Other' }
  $z = $null
  try {
    try { $z = [IO.Compression.ZipFile]::OpenRead($path) } catch { throw 'This file is not a working zip. The download may be a web page or cut off.' }
    $maps = @{}; $known = $false; $car = $false; $deep = $false
    foreach ($e in $z.Entries) {
      $n = $e.FullName.Replace('\', '/')
      if ($n -match '^(vehicles|levels|lua|ui|scripts|art|gameplay|mod_info|settings|campaigns|flowEditor|replays|protected|assets|core|trackEditor)/') { $known = $true }
      if ($n -match '^(vehicles/[^/]+/|levels/[^/]+/|mod_info/|lua/(ge|vehicle|common)/|ui/modules/)') { $r.sure = $true }   # other programs' zips can have a "ui" or "lua" folder too
      if ($n -match '^vehicles/[^/]+/') { $car = $true }
      if ($n -match '^levels/([^/]+)/info\.json$') { $maps[$matches[1]] = $true }
      if ($n -match '^[^/]+/(vehicles|levels|lua|ui|mod_info)/' -or $n -match '^[^/]+\.zip$') { $deep = $true }
    }
    if (-not $known) {
      if ($deep) { throw 'The mod is packed inside another folder or zip. Unpack this file and add the zip that is inside it.' }
      throw 'This zip is not a BeamNG mod.'
    }
    $r.ok = $true; $r.maps = @($maps.Keys)
    $r.kind = if ($maps.Count) { 'Map' } elseif ($car) { 'Vehicle' } else { 'Other' }
  } catch { $r.error = $_.Exception.Message } finally { if ($z) { $z.Dispose() } }
  $script:ZipCache[$ck] = $r
  return $r
}

# ------------------------------------------------------------------ the library
function Get-Library {
  $l = New-Object System.Collections.ArrayList
  foreach ($d in @(@{ p = $ModsOn; on = $true }, @{ p = $ModsOff; on = $false })) {
    foreach ($f in (Get-ChildItem -LiteralPath $d.p -Filter '*.zip' -File | Where-Object { $_.Name -ne $ExtrasZip } | Sort-Object Name)) {
      $i = G $ModInfo $f.Name; $z = Read-ModZip $f.FullName
      $title = [string](G $i 'title'); if (-not $title) { $title = $f.BaseName }
      [void]$l.Add(@{ file = $f.Name; on = $d.on; size = $f.Length; title = $title; version = [string](G $i 'version'); thumb = [string](G $i 'thumb'); id = [string](G $i 'id'); path = [string](G $i 'path'); kind = $z.kind; maps = $z.maps; error = $z.error })
    }
  }
  return ,$l
}

function Get-ModTotals {
  $on = @(Get-ChildItem -LiteralPath $ModsOn -Filter '*.zip' -File | Where-Object { $_.Name -ne $ExtrasZip })
  return @{ on = $on.Count; all = $on.Count + @(Get-ChildItem -LiteralPath $ModsOff -Filter '*.zip' -File).Count; bytes = [double]($on | Measure-Object Length -Sum).Sum }
}

function Find-Mod([string]$file) {
  if ($file -ne [IO.Path]::GetFileName($file)) { throw 'No such mod.' }
  foreach ($d in $ModsOn, $ModsOff) { $p = Join-Path $d $file; if ($file -like '*.zip' -and (Test-Path -LiteralPath $p -PathType Leaf)) { return $p } }
  throw 'That mod is no longer there.'
}

function Test-MapFree([string]$path) {
  foreach ($m in (Read-ModZip $path).maps) { if ($Settings['map'] -eq "/levels/$m/info.json" -and $path.StartsWith($ModsOn)) { throw 'Your server is set to the map in this mod. Pick another map first.' } }
}

function Update-RunningMods { if ($script:Srv.state -eq 'running') { try { Send-Srv 'reloadmods' } catch {} } }

function Move-Mod([string]$from, [string]$to) {
  try { Move-Item -LiteralPath $from -Destination $to -Force } catch { Log $_.Exception.Message; throw 'That mod is in use, probably because a player is downloading it. Try again in a moment.' }
}

function Set-ModOn([string]$file, [bool]$on) {
  $p = Find-Mod $file
  $dest = Join-Path $(if ($on) { $ModsOn } else { $ModsOff }) $file
  if ($p -eq $dest) { return }
  if (-not $on) { Test-MapFree $p }
  Move-Mod $p $dest
  Update-RunningMods
}

# every mod at once. The mod with the current map stays on: the server cannot start without it.
function Set-AllMods([bool]$on) {
  $n = 0; $kept = New-Object System.Collections.ArrayList
  foreach ($f in @(Get-ChildItem -LiteralPath $(if ($on) { $ModsOff } else { $ModsOn }) -Filter '*.zip' -File | Where-Object { $_.Name -ne $ExtrasZip })) {
    try { if (-not $on) { Test-MapFree $f.FullName }; Move-Mod $f.FullName (Join-Path $(if ($on) { $ModsOn } else { $ModsOff }) $f.Name); $n++ }
    catch { [void]$kept.Add(@{ file = $f.Name; why = $_.Exception.Message }) }
  }
  if ($n) { Update-RunningMods }
  return @{ ok = $true; n = $n; kept = $kept }
}

function Remove-Mod([string]$file) {
  $p = Find-Mod $file
  Test-MapFree $p
  try { Remove-ToBin $p } catch { throw 'That mod is in use, probably because a player is downloading it. Try again in a moment.' }
  [void]$ModInfo.Remove($file); Save-JsonFile $ModsFile $ModInfo
  Update-RunningMods
}

# copies a checked zip onto the server. The same mod in an older version goes to the Recycle Bin.
function Import-Zip([string]$src, [string]$name, $info) {
  $z = Read-ModZip $src
  if (-not $z.ok) { throw $z.error }
  $file = Safe-ZipName $name
  $id = [string](G $info 'id')
  $old = @()
  if ($id) { $old = @($ModInfo.Keys | Where-Object { [string](G $ModInfo[$_] 'id') -eq $id -and $_ -ne $file }) }
  $there = G $ModInfo $file
  if ($id -and $there -and [string](G $there 'id') -and [string](G $there 'id') -ne $id) { $file = Safe-ZipName ([IO.Path]::GetFileNameWithoutExtension($file) + "_$id") }   # another mod uses this file name
  $tmp = Join-Path $WorkDir ([guid]::NewGuid().ToString('N') + '.new')
  [IO.File]::Copy($src, $tmp, $true)
  try {
    foreach ($o in @($old) + $file) { foreach ($d in $ModsOn, $ModsOff) { $op = Join-Path $d $o; if (Test-Path -LiteralPath $op) { try { Remove-ToBin $op } catch { throw 'The version already on your server is in use. Stop the server and try again.' } } }; [void]$ModInfo.Remove($o) }
    Move-Item -LiteralPath $tmp -Destination (Join-Path $ModsOn $file)
  } finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } }
  $e = NewDict; if ($info) { foreach ($k in $info.Keys) { $e[$k] = $info[$k] } }
  $e['added'] = (Get-Date).ToString('o'); $ModInfo[$file] = $e
  Save-JsonFile $ModsFile $ModInfo
  Update-RunningMods
  return $file
}

# ------------------------------------------------------------------ BeamNG's mod site
$Cats = [ordered]@{ all = ''; vehicles = 'vehicles.2'; land = 'land.3'; maps = 'terrains-levels-maps.9'; skins = 'skins.12'; automation = 'automation.16'; parts = 'mods-of-mods.7'; sounds = 'sounds.13'; plates = 'license-plates.15'; tracks = 'track-builder.17' }
$Orders = @{ updated = 'last_update'; newest = 'resource_date'; rating = 'rating_weighted'; downloads = 'download_count' }
$script:PageCache = @{}

function Read-Site([string]$path) {
  $hit = $script:PageCache[$path]
  if ($hit -and ((Get-Date) - $hit.time).TotalMinutes -lt 15) { return $hit.html }
  try { $html = Invoke-Http "$Site/$path" }
  catch { Log "mod site $path : $($_.Exception.Message)"; throw "BeamNG's mod site did not answer. Check your internet connection and try again." }
  # the site sometimes asks for a person: that is for the user's own browser, never for this app
  if ($html -match '<title>\s*CrowdSec|captcha-container') { throw "BeamNG's mod site wants to check that you are a person. Press Open the site, download the mod there, and it shows up here under Found in your Downloads." }
  if ($script:PageCache.Count -gt 60) { $script:PageCache = @{} }
  $script:PageCache[$path] = @{ time = Get-Date; html = $html }
  return $html
}

function Read-ModList([string]$html) {
  $items = New-Object System.Collections.ArrayList
  foreach ($b in ($html -split '<li class="resourceListItem' | Select-Object -Skip 1)) {
    $m = [regex]::Match($b, '<h3 class="title">[\s\S]*?href="resources/([^"/]+\.(\d+))/"[^>]*>([^<]+)</a>')
    if (-not $m.Success) { continue }
    $num = { param($rx) ([regex]::Match($b, $rx).Groups[1].Value -replace '[^\d.]', '') }
    [void]$items.Add(@{
        path = $m.Groups[1].Value; id = $m.Groups[2].Value; name = Html-Text $m.Groups[3].Value
        version = Html-Text ([regex]::Match($b, 'class="version">([^<]*)<').Groups[1].Value)
        author = Html-Text ([regex]::Match($b, 'href="resources/authors/[^"]*">([^<]*)<').Groups[1].Value)
        thumb = [regex]::Match($b, '<img src="(data/resource_icons/[^"]+)"').Groups[1].Value
        about = Html-Text ([regex]::Match($b, 'class="tagLine">([\s\S]*?)</div>').Groups[1].Value)
        rating = & $num 'class="ratings" title="([\d.]+)"'
        votes = & $num 'class="Hint">([\d,]+) rating'
        downloads = & $num '<dt>Downloads:</dt>\s*<dd>([\d,]+)'
      })
  }
  $pages = 1; $pm = [regex]::Match($html, 'data-last="(\d+)"'); if ($pm.Success) { $pages = [int]$pm.Groups[1].Value }
  return @{ items = $items; pages = $pages }
}

function Api-Browse($q) {
  $cat = [string](G $q 'cat'); if (-not $Cats.Contains($cat)) { $cat = 'all' }
  $order = [string](G $q 'order'); if (-not $Orders.ContainsKey($order)) { $order = 'downloads' }
  $page = 1; [void][int]::TryParse([string](G $q 'page'), [ref]$page); $page = [Math]::Max(1, $page)
  $dir = 'resources/'; if ($Cats[$cat]) { $dir += "categories/$($Cats[$cat])/" }
  $r = Read-ModList (Read-Site "$dir`?order=$($Orders[$order])&page=$page")
  if (-not $r.items.Count) { throw "BeamNG's mod site answered, but no mods could be read from the page. Its layout may have changed. Open the site to download mods there." }
  return @{ ok = $true; items = $r.items; page = $page; pages = $r.pages }
}

function Add-FromSite([string]$path) {
  if ($path -notmatch '^[^/\\?#"\s]{1,200}\.(\d+)$') { throw 'No such mod.' }
  $id = $matches[1]
  $html = Read-Site "resources/$path/"
  $dl = [regex]::Match($html, 'href="(resources/[^"]*\.' + $id + '/download\?version=\d+)"').Groups[1].Value
  if (-not $dl) { throw 'BeamNG has no direct download for this mod. Open its page to see why.' }
  $h1 = [regex]::Match($html, '<h1[^>]*>\s*([^<]+?)\s*(?:<span class="muted">([^<]*)</span>)?\s*</h1>')
  $title = Html-Text $h1.Groups[1].Value; if (-not $title) { $title = $path }
  $info = @{ id = $id; title = $title; version = (Html-Text $h1.Groups[2].Value); path = $path; thumb = [regex]::Match($html, "data/resource_icons/\d+/$id\.jpg(\?\d+)?").Value }
  $busy = @($script:Transfers | Where-Object { $_.job['id2'] -eq $id }).Count
  if ($busy) { throw "$title is already downloading." }
  $job = New-Job $title; $job['id2'] = $id
  Start-Transfer "$Site/$dl" (Join-Path $WorkDir "$id.part") $job {
    param($file, $name)
    if ($name -notlike '*.zip') { $name = "$($info.title).zip" }
    [void](Import-Zip $file $name $info)
    return 'On your server'
  }.GetNewClosure()
}

# ------------------------------------------------------------------ zips the user downloaded with a browser
function Get-DownloadsDir {
  try { $d = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path; if ($d) { return $d } } catch {}
  return (Join-Path $env:USERPROFILE 'Downloads')
}

function Get-Found {
  $l = New-Object System.Collections.ArrayList
  $have = @{}; foreach ($d in $ModsOn, $ModsOff) { foreach ($f in (Get-ChildItem -LiteralPath $d -Filter '*.zip' -File)) { $have["$($f.Name)|$($f.Length)"] = $true } }
  foreach ($f in @(Get-ChildItem -LiteralPath (Get-DownloadsDir) -Filter '*.zip' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-14) } | Sort-Object LastWriteTime -Descending | Select-Object -First 40)) {
    if ($have["$(Safe-ZipName $f.Name)|$($f.Length)"]) { continue }
    $z = Read-ModZip $f.FullName
    if ($z.ok -and $z.sure) { [void]$l.Add(@{ file = $f.Name; size = $f.Length; kind = $z.kind }) }
  }
  return ,$l
}

function Import-Found([string]$file) {
  $p = Join-Path (Get-DownloadsDir) ([IO.Path]::GetFileName($file))
  if ($p -notlike '*.zip' -or -not (Test-Path -LiteralPath $p -PathType Leaf)) { throw 'That file is no longer in your Downloads folder.' }
  return Import-Zip $p $file $null
}

# ------------------------------------------------------------------ maps
function Find-GameDir {
  $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
  if (-not $steam) { return '' }
  $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
  $libs = @($steam); if (Test-Path -LiteralPath $vdf) { $libs += [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"') | ForEach-Object { $_.Groups[1].Value.Replace('\\', '\') } }
  foreach ($l in $libs) { $g = Join-Path $l 'steamapps\common\BeamNG.drive'; if (Test-Path -LiteralPath (Join-Path $g 'content\levels')) { return $g } }
  return ''
}
$GameDir = Find-GameDir

# where the game keeps the player's own files. '' until the game has run once.
function Find-UserDir {
  $l = @((Get-ItemProperty 'HKCU:\Software\BeamNG\BeamNG.drive' -ErrorAction SilentlyContinue).userpath_override)
  foreach ($ini in (Join-Path $env:LOCALAPPDATA 'BeamNG\BeamNG.drive.ini'), "$GameDir\startup.ini") { if (Test-Path -LiteralPath $ini) { $l += [regex]::Match([IO.File]::ReadAllText($ini), '(?im)^[ \t]*User(?:Folder|Path)[ \t]*=[ \t]*([^\r\n]*?)[ \t]*$').Groups[1].Value } }
  foreach ($p in @($l) + (Join-Path $env:LOCALAPPDATA 'BeamNG\BeamNG.drive')) {
    if (-not $p -or -not [IO.Path]::IsPathRooted($p)) { continue }
    foreach ($d in (Join-Path $p 'current'), $p) { if (Test-Path -LiteralPath (Join-Path $d 'settings') -PathType Container) { return $d } }
  }
  return ''
}

# gives the game the mods that are on, for playing without a server. Hard links: they take no extra space.
# A new folder every time: joining a server makes BeamMP turn other mods off, and the game remembers that by path.
function Sync-GameMods([string]$user) {
  $dir = Join-Path $user 'mods\vedsng'   # only ever holds what this function puts there
  if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
  $mods = @(Get-ChildItem -LiteralPath $ModsOn -Filter '*.zip' -File | Where-Object { $_.Name -ne $ExtrasZip })
  if (-not $mods.Count) { return 0 }
  $to = Join-Path $dir (Get-Date).ToString('yyMMddHHmmss'); [void][IO.Directory]::CreateDirectory($to)
  foreach ($f in $mods) {
    $p = Join-Path $to $f.Name
    try { [void](New-Item -ItemType HardLink -Path $p -Target $f.FullName -ErrorAction Stop) } catch { [IO.File]::Copy($f.FullName, $p, $true) }   # another drive. shortcut: the window waits while it copies, use a transfer job if that gets slow
  }
  return $mods.Count
}

function Start-Game {
  if (-not $GameDir) { throw 'BeamNG.drive was not found on this PC.' }
  if (Get-Process -Name BeamNG.drive* -ErrorAction SilentlyContinue) { throw 'BeamNG is already open. To get mods you just added, close it and press Start game again.' }
  $user = Find-UserDir; $n = 0
  if ($user) { try { $n = Sync-GameMods $user } catch { Log $_.Exception.Message; throw 'Your mods could not be put in the game. Close BeamNG if it is still closing, and try again.' } }
  Start-Process 'steam://rungameid/284160'
  return @{ ok = $true; n = $n; first = (-not $user -and (Get-ModTotals).on -gt 0) }
}

function Pretty-Name([string]$n) {
  return (@($n -split '[_\s]+' | Where-Object { $_ } | ForEach-Object { if ($_ -match '^(usa|v\d+)$') { $_.ToUpperInvariant() } else { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) } }) -join ' ')
}

$script:MapCache = @{}   # zip path + date -> the maps in it
function Read-Maps([IO.FileInfo]$f, [string]$from) {
  $ck = "$($f.FullName)|$($f.LastWriteTimeUtc.Ticks)"
  if ($script:MapCache.ContainsKey($ck)) { return $script:MapCache[$ck] }
  $l = @(); $z = $null
  try {
    $z = [IO.Compression.ZipFile]::OpenRead($f.FullName)
    foreach ($e in $z.Entries) {
      if ($e.FullName -notmatch '^levels/([^/]+)/info\.json$') { continue }
      $id = $matches[1]
      $sr = New-Object IO.StreamReader($e.Open()); $t = $sr.ReadToEnd(); $sr.Close()
      if ($from -eq 'game' -and $t -match '"isAuxiliary"\s*:\s*true') { continue }   # test rooms, not for driving
      $title = [regex]::Match($t, '"title"\s*:\s*"([^"]*)"').Groups[1].Value
      if (-not $title -or $title -match '^levels\.') { $title = Pretty-Name $id }
      $pic = [regex]::Match($t, '"previews"\s*:\s*\[\s*"([^"]*)"').Groups[1].Value
      $l += @{ id = $id; map = "/levels/$id/info.json"; title = $title; from = $from; pic = $(if ($pic) { "levels/$id/$pic" } else { '' }); zip = $f.FullName }
    }
  } catch { Log "maps in $($f.Name): $($_.Exception.Message)" } finally { if ($z) { $z.Dispose() } }
  $script:MapCache[$ck] = $l
  return $l
}

function Get-Maps {
  $l = New-Object System.Collections.ArrayList
  foreach ($f in (Get-ChildItem -LiteralPath $ModsOn -Filter '*.zip' -File)) { foreach ($m in @(Read-Maps $f 'mod')) { if ($m) { [void]$l.Add($m) } } }
  if ($GameDir) { foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $GameDir 'content\levels') -Filter '*.zip' -File)) { foreach ($m in @(Read-Maps $f 'game')) { if ($m) { [void]$l.Add($m) } } } }
  return ,$l
}

function Test-MapThere {
  if (-not $GameDir -or $Settings['map'] -eq $Settings['ownMap']) { return }   # cannot know the game's maps on this PC, or typed by hand
  foreach ($m in (Get-Maps)) { if ($m.map -eq $Settings['map']) { return } }
  throw 'The map your server is set to is no longer there. Pick another one under Maps.'
}

# picture bytes for a map we listed ourselves, or $null
function Get-MapPic([string]$id) {
  foreach ($m in (Get-Maps)) {
    if ($m.id -ne $id -or -not $m.pic) { continue }
    $z = [IO.Compression.ZipFile]::OpenRead($m.zip)
    try {
      $e = $z.GetEntry($m.pic); if (-not $e -or $e.Length -gt 20MB) { return $null }
      $ms = New-Object IO.MemoryStream; $s = $e.Open(); $s.CopyTo($ms); $s.Close()
      return ,$ms.ToArray()
    } finally { $z.Dispose() }
  }
  return $null
}
