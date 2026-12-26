# BeamHost self-check: powershell -ExecutionPolicy Bypass -File tests\run.ps1
# Uses a throwaway data folder. No internet, firewall, router or server needed.
# With the server program there (data\server, or -Server <path>) it also runs the server plugin inside it, on this PC only.
param([string]$Server = '')
$ErrorActionPreference = 'Stop'
$AppName = 'BeamHost'; $AppVersion = '1.2.0'
$DataDir = Join-Path $env:TEMP ('beamhost-test-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
$app = Join-Path (Split-Path -Parent $PSScriptRoot) 'app'
. "$app\core.ps1"; . "$app\server.ps1"; . "$app\mods.ps1"; . "$app\people.ps1"; . "$app\extra.ps1"; . "$app\update.ps1"

$script:bad = 0; $script:n = 0
function Is($got, $want, [string]$what) { $script:n++; if ([string]$got -cne [string]$want) { $script:bad++; Write-Host "FAIL $what`n  got:  $got`n  want: $want" -ForegroundColor Red } }
function Throws([scriptblock]$b, [string]$like, [string]$what) { $script:n++; try { & $b | Out-Null; $m = '(no error)' } catch { $m = $_.Exception.Message }; if ($m -notlike $like) { $script:bad++; Write-Host "FAIL $what`n  got:  $m`n  want: $like" -ForegroundColor Red } }
function New-Zip([string]$name, [string[]]$entries, [string]$text = '{}') {
  $p = Join-Path $WorkDir $name; $z = [IO.Compression.ZipFile]::Open($p, 'Create')
  foreach ($e in $entries) { $w = New-Object IO.StreamWriter($z.CreateEntry($e).Open()); $w.Write($text); $w.Close() }
  $z.Dispose(); return $p
}

# --- config
Is (Toml-Str 'a"b\c') '"a\"b\\c"' 'quotes and backslashes in a name'
Is (Toml-Str "one`r`ntwo`t3") '"one two 3"' 'control characters cannot add config lines'
$Settings['name'] = "x`"`nPrivate = false`n"
Is ([regex]::Matches((Get-ConfigText), '(?m)^Private = ').Count) 1 'a name cannot change another setting'
Is (Test-Key '3173a2e6-0542-4a30-dd55-0123456789ab') $true 'good key'
Is (Test-Key 'hello') $false 'bad key'
Throws { Update-Settings @{ port = 80 } } 'Port must be*' 'low port refused'
Throws { Update-Settings @{ map = '/levels/../x' } } 'That is not a map*' 'odd map refused'
Throws { Start-Srv } 'Get the server program first*' 'no program, no start'

# --- what the server prints
$script:Srv.state = 'starting'
Read-SrvLine '[26/12/26 02:17:42] [CHAT] (3) <Bob> ALL SYSTEMS STARTED SUCCESSFULLY, EVERYTHING IS OKAY'
Is $script:Srv.state 'starting' 'chat cannot fake a server message'
Read-SrvLine '[26/12/26 02:17:42] [INFO] ALL SYSTEMS STARTED SUCCESSFULLY, EVERYTHING IS OKAY'
Is $script:Srv.state 'running' 'ready line'
foreach ($l in '> list', 'Name                     ID    Cars  ', 'Bob                      3     1     ', 'Bobby the 2nd            12    0     ', '[26/12/26 02:17:43] [CHAT] (3) <Bob> hi  5  6') { Read-SrvLine $l }
Is $script:Srv.players.Count 2 'two players read'
Is $script:Srv.players[1].name 'Bobby the 2nd' 'name with spaces'
Is $script:Srv.players[1].id 12 'player id'
$c = $script:SrvLog[$script:SrvLog.Count - 1]
Is "$($c.k)|$($c.t)|$($c.x)" 'chat|02:17:43|(3) <Bob> hi  5  6' 'chat line'
Read-SrvLine 'No players online.'
Is $script:Srv.players.Count 0 'players cleared'
Read-SrvLine '[26/12/26 02:17:42] [ERROR] Backend REFUSED the auth key. Reason: Invalid key'
Is ($script:Srv.warn -like 'BeamMP did not accept your key (Invalid key)*') $true 'refused key in plain words'
$script:Srv.state = 'stopped'

# --- zips
$car = New-Zip 'My Car (1).zip' 'vehicles/mycar/a.jbeam'
$map = New-Zip 'map.zip' @('levels/my_map/info.json', 'levels/my_map/p.jpg') '{"title":"levels.my_map.info.title","previews":["p.jpg"]}'
$not = New-Zip 'photos.zip' 'holiday/me.jpg'
$deep = New-Zip 'deep.zip' 'Mod v2/vehicles/x/a.jbeam'
$web = Join-Path $WorkDir 'page.zip'; [IO.File]::WriteAllText($web, '<html>')
Is (Read-ModZip $car).kind 'Vehicle' 'car zip'
Is (Read-ModZip $map).maps[0] 'my_map' 'map zip'
Throws { Import-Zip $not 'photos.zip' $null } '*not a BeamNG mod*' 'other zip refused'
Throws { Import-Zip $deep 'deep.zip' $null } '*inside another folder*' 'badly packed zip refused'
Throws { Import-Zip $web 'page.zip' $null } '*not a working zip*' 'web page refused'
Is (Import-Zip $car 'My Car (1).zip' @{ id = '7'; title = 'My Car' }) 'My_Car_1.zip' 'file name made safe'
Is (Import-Zip $map 'map.zip' $null) 'map.zip' 'map added'
Is (Get-Library).Count 2 'both in the library'
Is (Get-Library)[1].title 'My Car' 'title kept'
Set-ModOn 'My_Car_1.zip' $false
Is (Test-Path (Join-Path $ModsOff 'My_Car_1.zip')) $true 'switched off'
Is (Import-Zip $car 'mycar_v2.zip' @{ id = '7'; title = 'My Car' }) 'mycar_v2.zip' 'newer version'
Is (Get-Library).Count 2 'the old version is gone'
Update-Settings @{ map = '/levels/my_map/info.json' }
Throws { Set-ModOn 'map.zip' $false } '*Pick another map first*' 'current map cannot be switched off'
Throws { Remove-Mod 'map.zip' } '*Pick another map first*' 'current map cannot be removed'
Throws { Remove-Mod '..\..\settings.json' } 'No such mod*' 'only mods can be removed'
$m = @(Get-Maps | ForEach-Object { $_ } | Where-Object { $_.from -eq 'mod' })
Is $m[0].title 'My Map' 'map name'
Is (Get-MapPic 'my_map').Length 57 'map picture'

# --- the mod site's list
$html = @'
<li class="resourceListItem visible " id="resource-13061"><a href="resources/gavril-vertex-na2.13061/" class="resourceIcon"><img src="data/resource_icons/13/13061.jpg?1661216959" alt="" /></a>
<h3 class="title"><a
 href="resources/gavril-vertex-na2.13061/">Gavril &amp; Vertex</a> <span class="version">3.71 Rework</span></h3>
<a href="resources/authors/inn.318168/">Inn0cent</a><div class="tagLine"> Completely <b>reworked</b>. </div>
<span class="ratings" title="4.94"></span><span class="Hint">486 ratings</span><dl><dt>Downloads:</dt> <dd>3,002,345</dd></dl></li>
<div class="PageNav" data-page="1" data-last="27"></div>
'@
$r = Read-ModList $html; $i = $r.items[0]
Is "$($r.items.Count)|$($r.pages)" '1|27' 'one mod, 27 pages'
Is "$($i.id)|$($i.path)|$($i.name)|$($i.version)|$($i.author)" '13061|gavril-vertex-na2.13061|Gavril & Vertex|3.71 Rework|Inn0cent' 'mod details'
Is "$($i.thumb)|$($i.about)|$($i.rating)|$($i.votes)|$($i.downloads)" 'data/resource_icons/13/13061.jpg?1661216959|Completely reworked.|4.94|486|3002345' 'mod numbers'
Throws { Add-FromSite '../../x' } 'No such mod*' 'odd mod address refused'

Is ((ToJson @{ a = @(1, $true, $null, 'x"') }) -replace '\s', '') '{"a":[1,true,null,"x\""]}' 'json'
Is (Test-PrivateIp '100.72.1.1') $true 'shared address spotted'
Is (Test-PrivateIp '73.1.2.3') $false 'public address'

# --- rules, players, bans
$r = Clean $RuleDef (FromJson '{"chat":{"announce":{"on":true,"every":9999,"lines":"one\n\n two "},"welcome":{"on":true}},"joining":{"guests":"nonsense"},"votes":{"kick":{"percent":"x"}}}')
Is "$($r.chat.announce.every)|$($r.chat.announce.lines -join ',')|$($r.joining.guests)|$($r.votes.kick.percent)" '240|one,two|play|60' 'rules are kept inside their limits'
Is $r.chat.welcome.text 'Welcome {player}! Players here now: {players}.' 'normal text with a colon'
Is (ToJson (Clean 'l:9' 'a')) '["a"]' 'a list of one stays a list'
Is ((Clean $WorldDef (FromJson '{"hour":18.5,"gravity":-3.7}')).hour) 18.5 'half hours'
$script:BhToken = 'tok'; $script:Srv.state = 'running'
Read-SrvLine '##BH wrong {"e":"join","pid":1,"name":"Eve","ip":"8.8.4.4","id":"9"}'
Is (Find-Online 'Eve') -1 'a line without the secret word is ignored'
Read-SrvLine '##BH tok {"e":"join","pid":1,"name":"Bob","guest":false,"ip":"8.8.4.4","id":"77"}'
Read-SrvLine '##BH tok {"e":"join","pid":2,"name":"guest55","guest":true,"ip":"192.168.1.9"}'
Is "$($Comm['people'].Keys -join ',')|$(@(L $Comm['people']['bob'] 'ips') -join ',')" 'bob|8.8.4.4' 'players are remembered, guests are not'
Read-SrvLine '##BH tok {"e":"mod","what":"ban","name":"Bob","by":"Ann","reason":"spam","minutes":60}'
Is "$($Comm['bans'].Count)|$($Comm['bans'][0].beammp)|$($Comm['bans'][0].ips -join ',')|$($Comm['bans'][0].until -gt (Get-Epoch) + 3500)" '1|77|8.8.4.4|True' 'a ban from the game'
Add-Ban 'guest55' '' 0 'host'
Is "$($Comm['bans'][1].ips.Count)|$($Comm['bans'][1].until)" '0|0' 'an address at home is never banned'
Set-Player @{ what = 'white'; name = "Ann`nCat"; on = $true }
Set-Player @{ what = 'role'; name = 'Ann'; role = 'admin' }
Throws { Set-Player @{ what = 'role'; name = 'Ann'; role = 'boss' } } 'No such role*' 'unknown role refused'
Throws { Set-Player @{ what = 'kick'; name = 'Zed' } } 'Zed is not on the server*' 'only players who are here can be kicked'
$s = FromJson (ToJson (Get-PluginState))
Is "$((G (G $s 'bans')[0] 'name'))|$(G (G (G $s 'people') 'ann') 'role')|$(G (G (G $s 'people') 'cat') 'white')" 'bob|admin|True' 'what the server gets'
Set-Role @{ id = 'admin'; delete = $true }
Is (G $Comm['people']['ann'] 'role') '' 'a deleted role is taken from its players'

# --- events
Set-Event (FromJson '{"name":"Lap","kind":"trial","points":[[1,2],[3,4.56]],"radius":500,"loop":true}')
$ev = $Comm['events'][0]
Is "$(ToJson $ev.points)|$($ev.radius)|$($ev.map)" '[[1,2],[3,4.6]]|100|/levels/my_map/info.json' 'a time trial'
foreach ($x in @(90000, 'Bob'), @(80000, 'Ann'), @(95000, 'Bob')) { Read-SrvLine "##BH tok {`"e`":`"lap`",`"ev`":`"$($ev.id)`",`"name`":`"$($x[1])`",`"ms`":$($x[0]),`"model`":`"covet`",`"splits`":[1,2]}" }
Is (($ev['records'] | ForEach-Object { "$($_.name) $($_.ms)" }) -join ',') 'Ann 80000,Bob 90000' 'each player''s best time, fastest first'
Is (G (G (FromJson (ToJson (Get-PluginState))) 'events')[0] 'best') 80000 'the record goes to the server'
Set-Event @{ id = $ev.id; name = 'Lap 2'; kind = 'trial'; points = @(@(1, 2), @(3, 4.6)); radius = 20; loop = $true; laps = 1 }
Is "$($Comm['events'][0].name) $($Comm['events'][0].records.Count)" 'Lap 2 2' 'a new name keeps the times'
Set-Event @{ id = $ev.id; name = 'Lap 2'; kind = 'trial'; points = @(@(1, 2), @(9, 9)); radius = 20; loop = $true; laps = 1 }
Is (ToJson $Comm['events'][0].records) '[]' 'a new course starts fresh, with an empty list'
$Comm['rules'].votes.map.on = $true; $Comm['rules'].votes.map.only = @('/levels/my_map/info.json')
Is ((ToJson (Get-PluginState).maps) -match '^\[\{.*my_map.*\}\]$') $true 'one allowed map is still a list'
$Comm['rules'].votes.map.on = $false; Is (ToJson (Get-PluginState).maps) '[]' 'no map votes, no maps'
Throws { Set-Event @{ name = 'x'; kind = 'zone'; points = @(@(1, 2), @(3, 4)) } } 'Click at least 3 points*' 'a zone needs three points'
Set-Event @{ name = 'here'; kind = 'station'; points = @(, @(5, 6)) }
Is (ToJson $Comm['events'][1].points) '[[5,6]]' 'one point stays a list'
Throws { Set-Planned @{ title = 'x'; at = 5 } } '*still to come*' 'no events in the past'
[IO.File]::WriteAllText($LiveFile, '{"p":[{"pid":1,"name":"Bob","cars":{}}]}'); Is (G (Get-Live).p[0] 'name') 'Bob' 'live positions'
[IO.File]::WriteAllText($LiveFile, '{"p":[{"pi'); Is (G (Get-Live).p[0] 'name') 'Bob' 'a half written file keeps the last positions'
[IO.File]::SetLastWriteTimeUtc($LiveFile, [datetime]::UtcNow.AddSeconds(-9)); Is (Get-Live).p.Count 0 'old positions are dropped'
$script:Srv.state = 'stopped'; Step-People
Is $script:Online.Count 0 'nobody is online after a stop'
Save-Comm; $again = Load-JsonFile $CommFile
Is "$(@(L $again 'events').Count)|$(@(L $again 'bans').Count)" '2|2' 'saved and read back'

Update-Settings @{ ownMap = 'C:\x\levels\my_isle\' }; Is "$($Settings['map'])" '/levels/my_isle/info.json' 'a map typed by hand is put right'; Test-MapThere
Throws { Update-Settings @{ ownMap = '../x y' } } 'Type the map*' 'nonsense is not a map'

# --- all mods at once, Steam friends
$one = Import-Zip (New-Zip 'one.zip' @('vehicles/one/a.jbeam')) 'one.zip' $null; $two = Import-Zip (New-Zip 'two.zip' @('levels/two_isle/info.json')) 'two.zip' $null
$was = $Settings['map']; $Settings['map'] = '/levels/two_isle/info.json'; [void](Set-AllMods $true); $r = Set-AllMods $false
Is "$($r.kept.Count) $($r.kept[0].file) $((Get-ModTotals).on)" "1 $two 1" 'all off keeps the map in use'
Is "$((Set-AllMods $true).n -ge 1) $(@(Get-ChildItem $ModsOff -Filter *.zip).Count)" 'True 0' 'all on'
$Settings['map'] = $was; Remove-Item (Join-Path $ModsOn $one), (Join-Path $ModsOn $two)
$srvWas = $script:Srv.state; $rtWas = $script:Router; $nameWas = $Settings['name']
$script:Srv.state = 'running'; $script:Router = @{ state = 'open'; external = '1.2.3.4' }; $Settings['port'] = 30814; $Settings['name'] = "^4Da^l Boys`nx"
Is (Get-SteamAnswer) '' 'the address is not given out by default'
$Settings['steamShare'] = $true; Is (Get-SteamAnswer) "1.2.3.4:30814`nDa Boysx`n0/$($Settings['maxPlayers'])`n$(([string]$Settings['map']).Split('/')[2])" 'the address for Steam friends'
$f = Read-FriendServer ("BHS!1`n" + (Get-SteamAnswer)); Is "$($f.address) $($f.name) $($f.players)" '1.2.3.4:30814 Da Boysx 0' 'a friend reads that answer back'
$script:Srv.state = 'stopped'; Is (Get-SteamAnswer) '' 'no address when stopped'
$script:Srv.state = $srvWas; $script:Router = $rtWas; $Settings['name'] = $nameWas; $Settings['steamShare'] = $false
foreach ($wrong in '', "BHS!1`n999.1.1.1:30814`nx`n0/8`nitaly", "BHS!1`n1.2.3.4:99999`nx`n0/8`nitaly", "BHS!1`nevil.example:30814`nx`n0/8`nitaly", "BHS!1`n1.2.3.4:30814`nx`n0/8`n../x") { Is ($null -eq (Read-FriendServer $wrong)) $true 'a bad answer is no server' }
$r = Read-SteamResult (FromJson '{"ok":true,"friends":[{"id":"76561190000000001","name":"Bob","said":""}]}')
Is "$(@($r.friends).Count) $($r.friends[0].id) $($null -eq $r.friends[0].server)" '1 76561190000000001 True' 'a friend without a server'
Is @((Read-SteamResult (FromJson '{"ok":true,"friends":[]}')).friends).Count 0 'no friends playing'

# --- playing without a server
$solo = Import-Zip (New-Zip 'solo.zip' @('vehicles/solo/a.jbeam')) 'solo.zip' $null; $user = Join-Path $DataDir 'user'
New-Dir (Join-Path $user 'mods'); [IO.File]::WriteAllText((Join-Path $user 'mods\own.zip'), 'x')
Is (Sync-GameMods $user) (Get-ModTotals).on 'the game gets the mods that are on'
Is @(Get-ChildItem (Join-Path $user 'mods\vedsng') -Recurse -Filter $solo).Count 1 'the mod is in the game'
Set-ModOn $solo $false; [void](Sync-GameMods $user)
Is @(Get-ChildItem (Join-Path $user 'mods') -Recurse -Filter $solo).Count 0 'a mod that is off leaves the game'
Is "$(Test-Path (Join-Path $ModsOff $solo)) $(Test-Path (Join-Path $user 'mods\own.zip'))" 'True True' 'the mod itself and the own mods of the player stay'
Remove-Item (Join-Path $ModsOff $solo)

# --- updates
function New-Release([string]$tag, [string]$sha = ('a' * 64), [string]$from = $ReleaseUrl) { $v = $tag.TrimStart('v'); return FromJson "{`"tag_name`":`"$tag`",`"assets`":[{`"name`":`"VedsNG-Manager-$v.zip`",`"browser_download_url`":`"$from$tag/VedsNG-Manager-$v.zip`",`"digest`":`"sha256:$sha`"}]}" }
Is (Read-Release (New-Release 'v1.10.0')).version '1.10.0' 'a newer version'
foreach ($t in 'v1.2.0', 'v1.1.9', 'v2', 'nightly') { Is ($null -eq (Read-Release (New-Release $t))) $true "no update to $t" }
Is ($null -eq (Read-Release (New-Release 'v9.0.0' ('a' * 64) 'https://example.com/'))) $true 'only from its own releases'
Is ($null -eq (Read-Release (New-Release 'v9.0.0' ''))) $true 'no checksum, no update'
function New-Update([string]$v, [string]$extra) {
  $p = Join-Path $WorkDir 'upd.zip'; Remove-Item $p -ErrorAction SilentlyContinue; $z = [IO.Compression.ZipFile]::Open($p, 'Create')
  foreach ($e in @('VedsNG Manager.cmd', 'app/beamhost.ps1', 'app/apply-update.ps1', 'app/ui/index.html') + @($extra | Where-Object { $_ })) { $w = New-Object IO.StreamWriter($z.CreateEntry("VedsNG Manager/$e").Open()); $w.Write($(if ($e -like '*beamhost.ps1') { "`$AppVersion = '$v'" } else { 'x' })); $w.Close() }
  $z.Dispose(); return @{ file = $p; version = '1.3.0'; sha = (Get-FileHash $p).Hash }
}
$u = New-Update '1.3.0'; $top = Expand-Update $u.file $u; Is (Test-Path (Join-Path $top 'app\ui\index.html')) $true 'a good update unpacks'
$u.sha = 'b' * 64; Throws { Expand-Update $u.file $u } '*not the file GitHub published*' 'a changed file is refused'
$u = New-Update '1.4.0'; Throws { Expand-Update $u.file $u } '*another version*' 'a mislabelled update is refused'
$u = New-Update '1.3.0' 'data/settings.json'; Throws { Expand-Update $u.file $u } '*data folder*' 'an update never brings data'

# --- secrets and Discord
Throws { Set-Hooks @{ chat = 'https://evil.example/api/webhooks/1/a' } } 'That is not a Discord webhook*' 'only Discord addresses'
Set-Hooks @{ mod = 'https://discord.com/api/webhooks/123/abc-DEF_1' }; $Settings['key'] = '3173a2e6-0542-4a30-dd55-0123456789ab'
Is (Hide-Secrets "x https://discord.com/api/webhooks/123/abc-DEF_1 $($Settings['key'])") 'x (hidden) (hidden)' 'secrets are hidden in reports'
Is ((ToJson (Get-LogLines @{ which = 'config' })) -match '3173a2e6') $false 'no key in the settings view'
Is ((Get-Report) -match '3173a2e6|webhooks/123') $false 'no secrets in the report'
$l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $l.Start()
$Settings['hooks'] = @{ chat = "http://127.0.0.1:$($l.LocalEndpoint.Port)/x" }
Send-Hook 'chat' '**Bob**: @everyone "hi"'; Send-Hook 'chat' 'two'; Send-Hook 'players' 'nobody listens'
$script:HookAt = Get-Date; Step-Hooks
$c = $l.AcceptTcpClient(); $st = $c.GetStream(); $b = New-Object byte[] 4096; $got = ''; while ($got -notmatch '"content":".*"}') { $got += $Utf8.GetString($b, 0, $st.Read($b, 0, 4096)) }
$ok = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 404 No`r`nContent-Length: 0`r`nConnection: close`r`n`r`n"); $st.Write($ok, 0, $ok.Length); $c.Close(); $l.Stop()
Is ($got -match '"allowed_mentions":\{"parse":\[\]\}' -and $got -match '\*\*Bob\*\*: @everyone \\"hi\\"\\ntwo') $true 'both lines in one message, without pings'
$until = (Get-Date).AddSeconds(8); while ($script:HookRun -and (Get-Date) -lt $until) { Step-Hooks; Start-Sleep -Milliseconds 50 }
Is ($script:HookError -like 'Discord says this webhook no longer exists*') $true 'a removed webhook in plain words'
$Settings['hooks'] = @{}

# --- plugins
$a = New-Zip 'plug-a.zip' @('Resources/Server/Foo/main.lua', 'Resources/Server/Foo/data/set.json', 'README.md') 'print(1) os.execute("x")'
$x = Read-PluginZip $a 'a'
Is "$($x.folders -join ',')|$(($x.files | ForEach-Object { $_.to }) -join ',')|$($x.warn -join ',')" 'Foo|Foo/main.lua,Foo/data/set.json|can start other programs on this PC' 'a plugin with folders'
$x = Read-PluginZip (New-Zip 'plug-b.zip' @('main.lua', 'lib/a.lua') 'print(1)') 'bee'
Is (($x.files | ForEach-Object { $_.to }) -join ',') 'bee/main.lua,bee/lib/a.lua' 'a plugin without a folder'
Throws { Read-PluginZip (New-Zip 'plug-c.zip' @('Server/Foo/main.lua', 'Server/Foo/../../../x.lua') 'x') 'c' } '*unsafe file names*' 'a zip cannot write elsewhere'
Throws { Read-PluginZip (New-Zip 'plug-d.zip' @('Server/BeamHost/main.lua') 'x') 'd' } '*same folder name*' 'BeamHost''s own plugin is safe'
Throws { Read-PluginZip $car 'car' } '*not a server plugin*' 'a car is not a plugin'
Import-Plugin $a 'a' @{ name = 'Foo'; version = '1'; source = 'file' }
$set = Join-Path $PlugRoot 'Foo\data\set.json'; [IO.File]::WriteAllText($set, 'mine'); Import-Plugin $a 'a' @{ name = 'Foo'; version = '2'; source = 'file' }
Is "$([IO.File]::ReadAllText($set))|$((Get-Plugins).items[0].version)" 'mine|2' 'an update keeps the plugin''s settings'
[void](Import-Zip (New-Zip 'car2.zip' @('vehicles/mycar/a.jbeam', 'vehicles/other/b.jbeam')) 'car2.zip' $null); [void](Import-Zip (New-Zip 'car3.zip' 'vehicles/other/b.jbeam') 'car3.zip' $null); [void](Import-Zip $car 'copy.zip' $null)
Is ((Get-Clashes | Sort-Object { $_.a + $_.b } | ForEach-Object { "$($_.a)+$($_.b)=$($_.files)$(if ($_.twice) { ' twice' })" }) -join ',') 'car2.zip+car3.zip=1,car2.zip+copy.zip=1,car2.zip+mycar_v2.zip=1,copy.zip+mycar_v2.zip=1 twice' 'mods that share files'

# --- the server plugin, in the real server
if (-not $Server) { $Server = Join-Path (Split-Path -Parent $PSScriptRoot) 'data\server\BeamMP-Server.exe' }
if (Test-Path -LiteralPath $Server) {
  Copy-Item -LiteralPath $Server -Destination $SrvExe
  [IO.Directory]::Delete((Join-Path $PlugRoot 'Foo'), $true); New-Dir (Join-Path $SrvDir 'Resources\Server\Test\lib'); New-Dir $PlugDir
  Copy-Item "$app\plugin\main.lua" (Join-Path $SrvDir 'Resources\Server\Test\lib\main.lua'); Copy-Item "$app\plugin\client.lua" (Join-Path $SrvDir 'Resources\Server\Test\lib\client.lua'); Copy-Item "$PSScriptRoot\plugin.lua" (Join-Path $SrvDir 'Resources\Server\Test\main.lua')
  $Settings['key'] = '00000000-0000-0000-0000-000000000000'; $Settings['port'] = 30899; $Settings['private'] = $true
  [IO.File]::WriteAllText((Join-Path $SrvDir 'ServerConfig.toml'), (Get-ConfigText).Replace('IP = "::"', 'IP = "127.0.0.1"'), $Utf8)
  $p = New-Object BeamProc($SrvExe, $SrvDir); $until = (Get-Date).AddSeconds(30); $said = ''; $l = ''
  while ((Get-Date) -lt $until -and $said -notmatch 'PLUGINTEST DONE') { while ($p.Lines.TryDequeue([ref]$l)) { if ($l -match 'PLUGINTEST|LUA ERROR|lua error') { $said += "$l`n" } }; Start-Sleep -Milliseconds 50 }
  Start-Sleep 1; $p.Send('exit'); if (-not $p.P.WaitForExit(15000)) { $p.P.Kill(); $p.P.WaitForExit() }
  Write-Host $said.Trim(); $script:n++; if ($said -notmatch 'DONE \d+ passed, 0 failed') { $script:bad++; Write-Host 'FAIL server plugin' -ForegroundColor Red }
} else { Write-Host 'The server program is not here, so the plugin was not checked.' }

[IO.Directory]::Delete($DataDir, $true)
Write-Host "$($script:n) checks, $($script:bad) failed"
exit $script:bad
