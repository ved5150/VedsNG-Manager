-- Runs inside a real BeamMP-Server (tests\run.ps1 puts it there): app\plugin\main.lua against pretend players.
local T, chat, sent, events, dropped, removed, cars, names = 100, {}, {}, {}, {}, {}, {}, {}
local pass, fail = 0, 0
local raw = printRaw
local function ok(what, good) if good then pass = pass + 1 else fail = fail + 1; raw("PLUGINTEST FAILED: " .. what) end end

MP.CreateTimer = function() return { GetCurrent = function() return T end } end
MP.RegisterEvent = function() end
MP.CreateEventTimer = function(n) events["timer " .. n] = true end
MP.CancelEventTimer = function(n) events["timer " .. n] = nil end
MP.SendChatMessage = function(id, m) chat[#chat + 1] = { id = id, m = m } end
MP.SendNotification = function() end
MP.ConfirmationDialog = function(id, title, body) sent.dialog = { id = id, title = title, body = body } end
MP.TriggerClientEvent = function(id, n, d) sent[n] = { id = id, d = Util.JsonDecode(d) } end
MP.DropPlayer = function(id, why) dropped[id] = why or ""; BH_gone(id) end
MP.RemoveVehicle = function(id, v) removed[id .. "-" .. v] = true; BH_deleted(id, v) end
MP.GetPlayerName = function(id) return names[id] or "" end
MP.IsPlayerGuest = function(id) return (names[id] or ""):sub(1, 5) == "guest" end
MP.GetPlayerIdentifiers = function(id) return { ip = "10.0.0." .. id, beammp = tostring(1000 + id) } end
MP.GetPlayerCount = function() local n = 0; for _ in pairs(names) do n = n + 1 end; return n end
MP.GetPositionRaw = function(id, v) return cars[id .. "-" .. v] end
printRaw = function(s)
  local j = s:match("^##BH tok (.*)$")
  if j then local e = Util.JsonDecode(j); events[e.e] = e else raw(s) end
end

local function state(t)
  local s = { token = "tok", maxPlayers = 3, rules = t.rules or {}, roles = { mod = { name = "Mod", tag = true, kick = true, mute = true, world = true }, admin = { name = "Admin", kick = true, mute = true, ban = true, skipQueue = true, skipWhitelist = true, ignoreVehicles = true } },
    people = t.people or {}, bans = t.bans or {}, events = t.events or {}, planned = t.planned or {}, kinds = { tsfb = "Trailer", ball = "Prop", covet = "Car" }, maps = t.maps or {}, world = t.world or {} }
  local f = io.open("Resources/Server/BeamHost/state.json", "wb"); f:write(Util.JsonEncode(s)); f:close()
  BH('{"c":"reload"}')
end
local function reset() for id in pairs(names) do BH_gone(id) end; names, cars, dropped, removed, sent, chat = {}, {}, {}, {}, {}, {} end
local function join(id, name) names[id] = name; BH_join(id); T = T + 4; BH_slow() end
local function heard(id, text) for _, c in ipairs(chat) do if c.id == id and c.m:find(text, 1, true) then return true end end return false end
local function car(model) return "USER:x:1-0:" .. Util.JsonEncode({ jbm = model, vcf = { parts = { engine = "covet_engine_big" } } }) end
local function drive(id, v, x, y, speed) cars[id .. "-" .. v] = { pos = { x, y, 0 }, vel = { speed or 0, 0, 0 }, ping = 0.05 }; T = T + 0.1; BH_fast() end

dofile("Resources/Server/Test/lib/main.lua")

-- chat
state { rules = { chat = { welcome = { on = true, text = "Hi {player}, {players} here" }, joinLeave = { on = true, join = "+{player}", leave = "-{player}" }, commands = { on = true, prefix = "/" }, announce = { on = true, every = 5, lines = { "one", "two" } } } }, people = { ann = { role = "mod" }, max = { role = "admin" } } }
join(1, "Ann"); ok("welcome", heard(1, "Hi Ann, 1 here")); ok("join event has the address", events.join.ip == "10.0.0.1")
join(2, "Bob"); ok("others hear a join", heard(1, "+Bob"))
ok("plain chat goes through", BH_chat(2, "Bob", "hello") ~= 1 and events.chat.text == "hello")
ok("broken UTF-8 does not break it", BH_chat(2, "Bob", "a\255b") ~= 1 and events.chat.text == "a?b")
ok("command is hidden", BH_chat(2, "Bob", "/help") == 1 and heard(2, "/pm <player>") and not heard(2, "/kick"))
ok("unknown command is normal chat", BH_chat(2, "Bob", "/nope") ~= 1)
BH_chat(2, "Bob", "/kick Ann"); ok("no role, no kick", not dropped[1] and heard(2, "can't use"))
BH_chat(1, "Ann", "/mute bo 10 spam"); ok("mute", events.mod.what == "mute" and events.mod.minutes == 10 and events.mod.reason == "spam")
ok("muted is hidden", BH_chat(2, "Bob", "hey") == 1); chat = {}; BH_chat(2, "Bob", "/pm Ann hey"); ok("muted can't whisper", not heard(1, "hey"))
BH_chat(1, "Ann", "/unmute Bob"); ok("unmute", BH_chat(2, "Bob", "hey") ~= 1)
BH_chat(2, "Bob", "/pm Ann psst"); ok("whisper", heard(1, "Bob (only to you): psst"))
BH_chat(1, "Ann", "/ban Bob"); ok("moderator can't ban", not dropped[2])
join(3, "Max"); BH_chat(3, "Max", "/ban Bob 2 crashing people"); ok("ban", dropped[2] == "crashing people" and events.mod.minutes == 120)
ok("banned stays out by name", tostring(BH_auth("BOB", "", false, {})):find("banned for 2 hours", 1, true)); ok("others get in", BH_auth("Zed", "", false, { ip = "1.1.1.1" }) == nil)
ok("banned by account under a new name", BH_auth("Bobby", "", false, { beammp = "1002" }) ~= nil)
BH_chat(1, "Ann", "/kick Max"); ok("moderator can't kick an admin", not dropped[3])
chat = {}; T = T + 301; BH_slow(); T = T + 301; BH_slow(); ok("announcements take turns", heard(-1, "one") and heard(-1, "two"))
reset()

-- joining
state { rules = { joining = { guests = "watch", whitelist = true } }, people = { ann = { white = true }, max = { role = "admin" } }, bans = { { name = "old", ["until"] = 1, ips = {}, reason = "" }, { name = "x", ["until"] = 0, ips = { "9.9.9.9" }, reason = "" } } }
ok("whitelist", BH_auth("Bob", "", false, {}) ~= nil and BH_auth("Ann", "", false, {}) == nil and BH_auth("Max", "", false, {}) == nil)
ok("whitelist keeps guests out", BH_auth("guest1", "", true, {}) ~= nil)
ok("a ban by address", tostring(BH_auth("Ann", "", false, { ip = "9.9.9.9" })):find("banned", 1, true))
ok("an old ban ends", not tostring(BH_auth("old", "", false, {})):find("banned", 1, true))
state { rules = { joining = { guests = "watch", queue = { on = true, slots = 1 }, reserved = { on = true, open = 2, text = "full" }, afk = { on = true, minutes = 5, onlyFull = false } } }, people = { max = { role = "admin" } } }
join(1, "guest7"); ok("guests watch", BH_spawn(1, 0, car("covet")) == 1)
join(2, "Bob"); ok("first drives", BH_spawn(2, 0, car("covet")) ~= 1); BH_spawned(true, 2, 0, car("covet"))
ok("reserved places", BH_auth("Zed", "", false, {}) == "full" and BH_auth("Max", "", false, {}) == nil)
join(3, "Cat"); ok("next one waits", BH_spawn(3, 0, car("covet")) == 1 and heard(3, "road is full"))
names[2] = nil; BH_gone(2); BH_slow(); ok("then gets a turn", heard(3, "your turn") and BH_spawn(3, 0, car("covet")) ~= 1)
T = T + 301; BH_slow(); ok("away players are kicked", dropped[3] ~= nil)
reset()

-- vehicles
state { rules = { vehicles = { on = true, max = 1, trailers = true, props = true, blocked = { "pigeon", "covet_engine_big" } } }, people = { max = { role = "admin" } } }
join(1, "Ann"); ok("trailers", BH_spawn(1, 0, car("tsfb")) == 1); ok("props", BH_spawn(1, 0, car("ball")) == 1); ok("blocked model", BH_spawn(1, 0, car("Pigeon")) == 1); ok("blocked part", BH_spawn(1, 0, car("covet")) == 1 and heard(1, "covet_engine_big"))
ok("walking is fine", BH_spawn(1, 0, car("unicycle")) ~= 1)
state { rules = { vehicles = { on = true, max = 1, blocked = {} } }, people = { max = { role = "admin" } } }
ok("one car", BH_spawn(1, 0, car("covet")) ~= 1); BH_spawned(true, 1, 0, car("covet")); ok("not two", BH_spawn(1, 1, car("covet")) == 1); BH_deleted(1, 0); ok("a new one after removing", BH_spawn(1, 1, car("covet")) ~= 1)
join(2, "Max"); BH_spawned(true, 2, 0, car("tsfb")); ok("admins are free", BH_spawn(2, 1, car("tsfb")) ~= 1)
ok("broken vehicle data is no crash", BH_spawn(1, 5, "junk") ~= 1)
reset()

-- votes
state { rules = { chat = { commands = { on = true, prefix = "!" } }, votes = { kick = { on = true, percent = 60, min = 2, seconds = 30, ban = 10 }, map = { on = true, percent = 60, min = 2, seconds = 30 } } }, people = { max = { role = "admin" } }, maps = { { title = "Italy", map = "/levels/italy/info.json" } } }
join(1, "Ann"); join(2, "Bob"); join(3, "Cat"); join(4, "Max")
BH_chat(1, "Ann", "!votekick Max"); ok("staff can't be voted out", heard(1, "is staff"))
BH_chat(1, "Ann", "!votekick Cat"); BH_chat(1, "Ann", "!yes"); BH_chat(2, "Bob", "!yes"); ok("nobody votes twice", not dropped[3]); BH_chat(4, "Max", "!yes"); ok("vote kick", dropped[3] and events.mod.minutes == 10)
BH_chat(1, "Ann", "!votemap ita"); T = T + 31; BH_slow(); BH_chat(2, "Bob", "!yes"); ok("a vote runs out", heard(-1, "did not pass") and not events.votemap)
BH_chat(1, "Ann", "!votemap ita"); BH_chat(2, "Bob", "!yes"); ok("vote map", events.votemap and events.votemap.map == "/levels/italy/info.json")
reset()

-- trials, zones and stations
local square = { { 100, 100 }, { 200, 100 }, { 200, 200 }, { 100, 200 } }
state { world = { on = true, hour = 18, play = false, dayMinutes = 30, gravity = -9.81 }, events = { { id = "t", kind = "trial", name = "Lap", radius = 10, points = { { 0, 0 }, { 50, 0 }, { 50, 50 } }, loop = true, laps = 1 }, { id = "r", kind = "route", name = "Bus", radius = 10, mustStop = true, points = { { 500, 0 }, { 550, 0 } } }, { id = "z", kind = "zone", zone = "closed", name = "Base", points = square, grace = 5 }, { id = "s", kind = "zone", zone = "speed", name = "Town", points = { { 300, 0 }, { 400, 0 }, { 400, 99 }, { 300, 99 } }, limit = 50, removeAfter = 1 }, { id = "g", kind = "station", name = "Gas", radius = 5, points = { { 900, 900 } }, gives = "fuel" } } }
join(1, "Ann"); ok("world on joining", sent.BH_world and math.abs(sent.BH_world.d.time - 0.25) < 0.001)
BH_spawned(true, 1, 0, car("covet"))
drive(1, 0, 0, 0); T = T + 5; drive(1, 0, 15, 0, 10); T = T + 9; drive(1, 0, 50, 0, 10); T = T + 10; drive(1, 0, 50, 50, 10); T = T + 10; drive(1, 0, 0, 0, 10)
ok("a lap of 29.3 seconds", events.lap and events.lap.ev == "t" and #events.lap.splits == 3 and math.abs(events.lap.ms - 29300) < 5)
events.lap = nil; drive(1, 0, 0, 0); drive(1, 0, 20, 0, 10); T = T + 5; drive(1, 0, 50, 0, 10); drive(1, 0, 900, 0, 10); drive(1, 0, 50, 50, 10); T = T + 5; drive(1, 0, 0, 0, 10); ok("moving the car stops the clock", not events.lap and heard(1, "the car was moved"))
drive(1, 0, 500, 0, 0); drive(1, 0, 520, 0, 10); drive(1, 0, 550, 0, 10); ok("a route needs a stop", not events.lap); drive(1, 0, 550, 0, 0); ok("a route", events.lap and events.lap.ev == "r")
drive(1, 0, 350, 50, 30); ok("one warning first", not removed["1-0"]); T = T + 6; drive(1, 0, 350, 50, 30); ok("too fast twice", removed["1-0"])
BH_spawned(true, 1, 1, car("covet")); drive(1, 1, 150, 150); ok("closed zone waits", not removed["1-1"]); T = T + 6; drive(1, 1, 150, 150); ok("then removes", removed["1-1"])
BH_spawned(true, 1, 2, car("covet")); drive(1, 2, 900, 900); T = T + 4; drive(1, 2, 900, 900); ok("station", sent.BH_do and sent.BH_do.d.fuel == true and sent.BH_do.d["repair"] == false)
local function live() local f = io.open("BeamHost-live.json", "rb"); if not f then return end; local s = f:read("a"); f:close(); os.remove("BeamHost-live.json"); return Util.JsonDecode(s) end
BH_pos(); local l = live(); ok("positions", l and l.p[1].cars[1].x == 900 and l.p[1].ping == 50)
BH_pos(1, "faked by a player"); ok("players can't fire timers", not live())
BH('{"c":"drop","pid":1,"name":"Bob","text":"x"}'); ok("the right player only", not dropped[1]); BH('{"c":"drop","pid":1,"name":"Ann","text":"x"}'); ok("drop", dropped[1] == "x")
reset()

state { bans = { { name = "zed", id = "", ips = {}, ["until"] = 0, reason = "" } } }
ok("a ban by name hits nobody else", not BH_auth("guest1", "", true, { ip = "1.2.3.4", beammp = "" })); ok("but it does hit them", BH_auth("Zed", "", false, { ip = "1.2.3.5", beammp = "5" }))

-- rules window, calendar, countdown
state { rules = { screen = { messages = true, rules = { on = true, title = "Rules", text = "Be <b>nice</b>\nok", must = true } } }, planned = { { id = "e", title = "Race night", label = "Race night", at = os.time() + 600 } } }
join(1, "Ann"); ok("rules window", sent.dialog and sent.dialog.body == "Be &lt;b>nice&lt;/b><br>ok"); ok("no driving before", BH_spawn(1, 0, car("covet")) == 1); BH_agree(1, "BeamHostRules"); ok("driving after", BH_spawn(1, 0, car("covet")) ~= 1)
ok("reminder", heard(-1, "In 10 minutes: Race night"))
BH('{"c":"count","n":2}'); BH_count(); BH_count(); BH_count(); ok("countdown", heard(-1, "2") and heard(-1, "GO!") and not events["timer BH_count"])

-- the mod players get, with stand-ins for the game's own functions
local did, on, rain = {}, {}, nil
local function note(k) return function(...) did[k] = { ... } end end
AddEventHandler = function(n, f) on[n] = f end; TriggerServerEvent = note("hello"); jsonDecode = Util.JsonDecode; vec3 = function(x, y, z) return { x = x, y = y, z = z } end
core_environment = { setTimeOfDay = note("time"), setGravity = note("gravity"), getFogDensity = function() return 0.001 end, setFogDensity = note("fog"), setCloudCover = note("clouds") }
scenetree = { findObject = function(n) if n == "BeamHostRain" then return rain end return n == "rain_medium" end }
createObject = function() return { setField = note("rainfield"), registerObject = function(o) rain = o end, delete = function() rain = nil end } end
MPVehicleGE = { hideNicknames = note("names"), setPlayerNickPrefix = function(n, _, t) did["tag " .. n] = t end, getOwnMap = function() return { [7] = true, [8] = true } end, getGameVehicleID = function(s) return s == "1-0" and 7 or -1 end }
local lua = {}; be = { getObjectByID = function(_, id) return { queueLuaCommand = function(_, c) lua[id] = c end } end, getPlayerVehicle = function() return "mine" end }
spawn = { teleportToLastRoad = note("road"), safeTeleport = note("move") }; core_groundMarkers = { setPath = note("gps") }; core_terrain = { getTerrainHeight = function() return 42 end }
local mod = dofile("Resources/Server/Test/lib/client.lua"); mod.onExtensionLoaded(); mod.onClientPostStartMission(); ok("the mod says hello", did.hello and did.hello[1] == "BH_hello")
on.BH_world('{"time":0.25,"play":true,"dayLength":600,"weather":"rain","gravity":-1.62,"hideNames":true,"tags":{"Ann":"Admin"}}')
ok("time and gravity", did.time[1].time == 0.25 and did.gravity[1] == -1.62 and did.names[1] == true); ok("rain", rain and rain.numDrops == 2000 and math.abs(did.fog[1] - 0.003) < 1e-9); ok("role tag", did["tag Ann"] == "[Admin] ")
on.BH_world('{"weather":"clear","tags":{}}'); ok("rain stops, tag goes, names are back", not rain and did["tag Ann"] == "" and did.names[1] == false and math.abs(did.fog[1] - 0.001) < 1e-9)
on.BH_do('{"what":"service","car":"1-0","fuel":true,"repair":false}'); ok("only that car is filled", lua[7] and lua[7]:find("setRemainingRatio") and not lua[8])
on.BH_do('{"what":"freeze"}'); ok("freeze all their cars", lua[7] == "controller.setFreeze(1)" and lua[8] == lua[7])
on.BH_do('{"what":"gps","x":5,"y":6}'); on.BH_do('{"what":"move","x":7,"y":8}'); ok("gps and move", did.gps[1].x == 5 and did.gps[1].z == 42 and did.move[1] == "mine" and did.move[2].x == 7)
on.BH_world('{"weather":"storm","hideNames":true,"tags":{}}'); mod.onBeamMPServerLeave(); ok("leaving tidies up", not rain and did.names[1] == false)
on.BH_do("nonsense"); on.BH_do('{"what":"formatdisk"}')
raw("PLUGINTEST DONE " .. pass .. " passed, " .. fail .. " failed")
