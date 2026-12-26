-- BeamHost's server plugin. BeamHost copies this file and state.json here on every start: changes made here are lost.
-- It talks to BeamHost by printing lines that begin with ##BH and a secret word, and listens through BH(json).
-- Players can trigger any event by name, so timer events that arrive with arguments are ignored.
local DIR = "Resources/Server/BeamHost/"
local S = { token = "", rules = {}, roles = {}, people = {}, bans = {}, events = {}, planned = {}, kinds = {}, maps = {}, world = {} }
local P = {}        -- players here now, by server id
local vote = nil    -- the vote running now
local order = 0     -- joining order, for the queue
local said, saidAt = 0, 0
local reminded = {} -- calendar entries already announced
local counting = nil
local worldAt = 0
local clock = MP.CreateTimer()

local function now() return clock:GetCurrent() end
local function R(a, b) local t = S.rules[a]; if b then t = t and t[b] end; return t or {} end
local function lower(s) return string.lower(tostring(s or "")) end

-- JsonEncode fails on broken UTF-8, and a player can send that in chat
local function clean(s)
  s = tostring(s or "")
  if not utf8.len(s) then s = s:gsub("[\128-\255]", "?") end
  return (s:gsub("%c", " "))
end
local function emit(t)
  local ok, j = pcall(Util.JsonEncode, t)
  if ok then printRaw("##BH " .. S.token .. " " .. j) end
end

local function plain(s) return (s:gsub("%^[%xlmnopr]", "")) end
local function tell(pid, text, icon)
  MP.SendChatMessage(pid, text, false)
  if R("screen").messages then MP.SendNotification(pid, plain(text), icon or "info", "beamhost") end
end

local function count() local n = 0; for _ in pairs(P) do n = n + 1 end; return n end
local function person(name) return S.people[lower(name)] or {} end
local function role(p) return S.roles[person(p.name).role or ""] or {} end
local function fill(text, name) return (text:gsub("{player}", function() return name end):gsub("{players}", tostring(count()))) end
local function span(seconds)
  local function say(n, one) n = math.floor(n + 0.5); return n .. " " .. one .. (n == 1 and "" or "s") end
  if seconds < 90 then return say(seconds, "second") end
  if seconds < 5400 then return say(seconds / 60, "minute") end
  if seconds < 129600 then return say(seconds / 3600, "hour") end
  return say(seconds / 86400, "day")
end
local function lapTime(s) return string.format("%d:%06.3f", math.floor(s / 60), s % 60) end

-- exact name first, then the only name that starts with the text
local function find(text)
  text = lower(text)
  local hit, n = nil, 0
  for pid, p in pairs(P) do
    if lower(p.name) == text then return pid, p end
    if text ~= "" and lower(p.name):sub(1, #text) == text then hit, n = pid, n + 1 end
  end
  if n == 1 then return hit, P[hit] end
  return nil, nil, n > 1 and "More than one player starts with that. Type more of the name." or "Nobody here has that name."
end

local function vehicleOf(data)
  local i = tostring(data):find("{", 1, true)
  local t = i and Util.JsonDecode(data:sub(i))
  return type(t) == "table" and t or {}
end

-- time, weather, gravity and name tags, for BeamHost's small client mod
local function worldJson()
  local w, h, tags = S.world, S.world.hour, {}
  if h and w.play then h = (h + (now() - worldAt) * 24 / (w.dayMinutes * 60)) % 24 end
  for _, p in pairs(P) do local r = role(p); if r.name and r.tag then tags[p.name] = r.name end end
  return Util.JsonEncode({ time = h and ((h - 12) / 24) % 1 or nil, play = h ~= nil and w.play or false, dayLength = (w.dayMinutes or 30) * 60, weather = w.weather, gravity = w.gravity, hideNames = w.hideNames or false, tags = tags })
end
local function sendWorld(pid) if S.world.on and next(P) then MP.TriggerClientEvent(pid or -1, "BH_world", worldJson()) end end

local function loadState()
  local f = io.open(DIR .. "state.json", "rb"); if not f then return end
  local t = Util.JsonDecode(f:read("a")); f:close()
  if type(t) ~= "table" then return end
  local old = Util.JsonEncode({ S.world })
  for k, v in pairs(t) do S[k] = v end
  if Util.JsonEncode({ S.world }) ~= old then worldAt = now() end
  for _, p in pairs(P) do p.runs, p.zones = {}, {}; if not R("joining", "queue").on then p.wait = nil end end
  sendWorld()
end

-- ---------------------------------------------------------------- joining
local function banned(name, ids)
  ids = ids or {}
  for _, b in ipairs(S.bans) do
    if b["until"] == 0 or b["until"] > os.time() then
      local hit = b.name == lower(name) or ((b.id or "") ~= "" and ids.beammp and tostring(b.id) == tostring(ids.beammp))
      for _, ip in ipairs(b.ips or {}) do if ip == ids.ip then hit = true end end
      if hit then return b end
    end
  end
end

function BH_auth(name, _, guest, ids)
  local b = banned(name, ids)
  if b then
    emit({ e = "refused", name = clean(name), why = "banned" })
    return "You are banned" .. (b["until"] == 0 and "" or " for " .. span(b["until"] - os.time())) .. "." .. ((b.reason or "") ~= "" and " Reason: " .. b.reason or "")
  end
  local j, r = R("joining"), S.roles[person(name).role or ""] or {}
  if guest and (j.guests == "block" or j.whitelist) then return "Guests can't join this server. Log in with a BeamMP account." end
  if j.whitelist and not person(name).white and not r.skipWhitelist then
    emit({ e = "refused", name = clean(name), why = "not on the whitelist" })
    return "This server is for invited players only."
  end
  local v = R("joining", "reserved")
  if v.on and not r.skipQueue and MP.GetPlayerCount() >= v.open then return v.text ~= "" and v.text or "The last places are kept for members." end
end

local function who(pid)
  if not P[pid] then
    local name = MP.GetPlayerName(pid); if not name or name == "" then return end
    order = order + 1
    P[pid] = { name = name, guest = MP.IsPlayerGuest(pid), n = order, active = now(), cars = {}, at = {}, mark = {}, runs = {}, zones = {}, told = {} }
  end
  return P[pid]
end

local function driving() local n = 0; for _, p in pairs(P) do if not p.wait and not p.watch then n = n + 1 end end; return n end

function BH_join(pid)
  local p = who(pid); if not p then return end
  local ids = MP.GetPlayerIdentifiers(pid) or {}
  emit({ e = "join", pid = pid, name = clean(p.name), guest = p.guest, ip = ids.ip, id = ids.beammp })
  local q, s = R("joining", "queue"), R("screen", "rules")
  p.watch = p.guest and R("joining").guests == "watch" or nil
  p.ask = s.on and s.must and (s.text or "") ~= "" or nil
  if q.on and not p.watch and not role(p).skipQueue and driving() > q.slots then p.wait = true end
  p.greet = now() + 3   -- the server drops messages to a player who is still loading in
  if R("chat", "joinLeave").on then
    for other in pairs(P) do if other ~= pid then MP.SendChatMessage(other, fill(R("chat", "joinLeave").join, p.name), false) end end
  end
end

local function greet(pid, p)
  p.greet = nil
  local s = R("screen", "rules")
  if s.on and (s.text or "") ~= "" then
    local body = s.text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub("\n", "<br>")
    MP.ConfirmationDialog(pid, s.title ~= "" and s.title or "Rules", body, { { label = "I agree", key = "BH_agree", default = true }, { label = "Leave", key = "BH_leave", isCancel = true } }, "BeamHostRules", false, true, false)
  end
  if R("chat", "welcome").on then tell(pid, fill(R("chat", "welcome").text, p.name)) end
  if p.watch then tell(pid, "Guests can only watch here. Log in with a BeamMP account to drive.") end
  if p.wait then tell(pid, "The road is full. You can watch now, and you get a place when somebody leaves.") end
  sendWorld()
end

function BH_agree(pid) if P[pid] and P[pid].ask then P[pid].ask = nil; tell(pid, "Thank you. You can drive now.") end end
function BH_leave(pid) if P[pid] and R("screen", "rules").on then MP.DropPlayer(pid, "You did not agree to the rules.") end end
-- to everyone: only now do the others' games know this player, whose role tag they show
function BH_hello(pid) local p = P[pid]; if p and now() - (p.hello or -9) > 5 then p.hello = now(); sendWorld() end end

function BH_gone(pid)
  local p = P[pid]; if not p then return end
  P[pid] = nil
  emit({ e = "leave", pid = pid, name = clean(p.name) })
  if R("chat", "joinLeave").on then MP.SendChatMessage(-1, fill(R("chat", "joinLeave").leave, p.name), false) end
  if vote then vote.yes[pid] = nil; if vote.pid == pid then vote = nil; MP.SendChatMessage(-1, "The vote is over: the player left.", false) end end
end

-- ---------------------------------------------------------------- moderation, from chat commands, votes and zones
local function act(what, pid, by, reason, minutes)
  local p = P[pid]
  reason, minutes = reason or "", minutes or 0
  local ends = minutes == 0 and 0 or os.time() + minutes * 60
  emit({ e = "mod", what = what, name = clean(p.name), by = clean(by), reason = clean(reason), minutes = minutes })
  if what == "ban" then table.insert(S.bans, { name = lower(p.name), id = (MP.GetPlayerIdentifiers(pid) or {}).beammp, ips = {}, ["until"] = ends, reason = reason }) end
  if what == "kick" or what == "ban" then MP.DropPlayer(pid, reason ~= "" and reason or (what == "ban" and "You are banned." or "You were kicked.")) end
  if what == "mute" then
    local q = person(p.name); q.mute = ends; S.people[lower(p.name)] = q
    tell(pid, "You are muted" .. (minutes == 0 and "" or " for " .. span(minutes * 60)) .. ". Nobody sees what you write.")
  elseif what == "unmute" then person(p.name).mute = nil; tell(pid, "You can write again.") end
end

local function prefix() local p = R("chat", "commands").prefix; return p and p ~= "" and p or "/" end

local function startVote(kind, pid, target, label)
  local v = R("votes", kind)
  if vote then return tell(pid, "A vote is already running. Type " .. prefix() .. "yes to agree with it.") end
  local need = math.max(v.min or 2, math.ceil(count() * (v.percent or 60) / 100))
  vote = { kind = kind, yes = { [pid] = true }, need = need, ends = now() + (v.seconds or 60), label = label, pid = kind == "kick" and target or nil, map = kind == "map" and target or nil }
  tell(-1, P[pid].name .. " wants to " .. label .. ". Type " .. prefix() .. "yes to agree (1 of " .. need .. ").")
end

local function checkVote()
  if not vote then return end
  local n = 0; for _ in pairs(vote.yes) do n = n + 1 end
  if n >= vote.need then
    local v = vote; vote = nil
    tell(-1, "The vote passed: " .. v.label .. ".")
    if v.kind == "kick" and P[v.pid] then
      local m = R("votes", "kick").ban or 0
      act(m > 0 and "ban" or "kick", v.pid, "vote", "Voted out by the players", m)
    elseif v.kind == "map" then emit({ e = "votemap", map = v.map }) end
  elseif now() > vote.ends then tell(-1, "The vote did not pass: " .. vote.label .. "."); vote = nil end
end

-- ---------------------------------------------------------------- chat
local commands = {}
commands.help = function(pid, p)
  local r, l = role(p), { "help", "pm <player> <message>" }
  if #S.planned > 0 then l[#l + 1] = "events" end
  if R("votes", "kick").on then l[#l + 1] = "votekick <player>" end
  if R("votes", "map").on then l[#l + 1] = "votemap [map]" end
  if r.kick then l[#l + 1] = "kick <player> [reason]" end
  if r.mute then l[#l + 1] = "mute <player> [minutes]"; l[#l + 1] = "unmute <player>" end
  if r.ban then l[#l + 1] = "ban <player> [hours] [reason]" end
  if r.world and S.world.on then l[#l + 1] = "time <hh:mm>"; l[#l + 1] = "weather <clear, cloudy, foggy, rain, storm>" end
  for _, c in ipairs(l) do MP.SendChatMessage(pid, prefix() .. c, false) end
end
commands.pm = function(pid, p, a)
  local to, msg = a:match("^(%S+)%s+(.+)$")
  if not to then return tell(pid, "Write the player's name, then the message.") end
  local m = person(p.name).mute
  if m and (m == 0 or m > os.time()) then return tell(pid, "You are muted.") end
  local id, q, err = find(to); if not id then return tell(pid, err) end
  MP.SendChatMessage(id, p.name .. " (only to you): " .. msg, false); MP.SendChatMessage(pid, "To " .. q.name .. ": " .. msg, false)
end
commands.events = function(pid)
  if #S.planned == 0 then return tell(pid, "Nothing is planned.") end
  for i, e in ipairs(S.planned) do if i <= 3 then MP.SendChatMessage(pid, e.label, false) end end
end
commands.yes = function(pid) if not vote then return tell(pid, "No vote is running.") end; vote.yes[pid] = true; checkVote() end
commands.votekick = function(pid, _, a)
  if not R("votes", "kick").on then return false end
  local id, q, err = find(a); if not id then return tell(pid, err) end
  if role(q).kick then return tell(pid, q.name .. " is staff and can't be voted out.") end
  startVote("kick", pid, id, "kick " .. q.name)
end
commands.votemap = function(pid, _, a)
  if not R("votes", "map").on then return false end
  local names = {}
  for _, m in ipairs(S.maps) do
    if a ~= "" and lower(m.title):find(lower(a), 1, true) then return startVote("map", pid, m.map, "change the map to " .. m.title) end
    names[#names + 1] = m.title
  end
  tell(pid, (a == "" and "Maps: " or "No such map. Maps: ") .. table.concat(names, ", "))
end
local function staff(what, need)
  return function(pid, p, a)
    if not role(p)[need] then return tell(pid, "You can't use that command.") end
    local name, rest = a:match("^(%S+)%s*(.*)$")
    local id, q, err = find(name or ""); if not id then return tell(pid, err) end
    if what ~= "unmute" and role(q).kick and not (role(p).ban and not role(q).ban) then return tell(pid, q.name .. " is staff too.") end
    local n, reason = nil, rest
    if what ~= "kick" then n, reason = rest:match("^(%d*)%s*(.*)$") end
    n = math.min(tonumber(n) or 0, 100000)
    act(what, id, p.name, reason, math.floor(what == "ban" and n * 60 or n))
    tell(pid, "Done: " .. what .. " " .. q.name .. ".")
  end
end
commands.kick, commands.ban = staff("kick", "kick"), staff("ban", "ban")
commands.mute, commands.unmute = staff("mute", "mute"), staff("unmute", "mute")
commands.time = function(pid, p, a)
  if not S.world.on then return false end
  if not role(p).world then return tell(pid, "You can't use that command.") end
  local h, m = a:match("^(%d%d?):?(%d?%d?)$"); h, m = tonumber(h), tonumber(m) or 0
  if not h or h > 23 or m > 59 then return tell(pid, "Write the time like 18:30.") end
  emit({ e = "world", hour = h + m / 60, by = clean(p.name) })
end
commands.weather = function(pid, p, a)
  if not S.world.on then return false end
  if not role(p).world then return tell(pid, "You can't use that command.") end
  if not ({ clear = 1, cloudy = 1, foggy = 1, rain = 1, storm = 1 })[lower(a)] then return tell(pid, "Choose clear, cloudy, foggy, rain or storm.") end
  emit({ e = "world", weather = lower(a), by = clean(p.name) })
end

function BH_chat(pid, name, msg)
  local p = who(pid); if not p then return end
  p.active = now()
  local pre = prefix()
  if R("chat", "commands").on and msg:sub(1, #pre) == pre then
    local c, a = msg:sub(#pre + 1):match("^(%S+)%s*(.-)%s*$")
    if c and commands[lower(c)] and commands[lower(c)](pid, p, a) ~= false then return 1 end
  end
  local m = person(name).mute
  if m and (m == 0 or m > os.time()) then tell(pid, "You are muted: nobody sees this."); return 1 end
  emit({ e = "chat", name = clean(name), text = clean(msg) })
end

-- ---------------------------------------------------------------- vehicles
local function refuse(p, car, data)
  if p.ask then return "Agree to the rules first." end
  if p.watch then return "Guests can only watch here." end
  if p.wait then return "The road is full. You get a place when somebody leaves." end
  if car.jbm == "unicycle" then return end   -- walking around
  local v, r = R("vehicles"), role(p)
  if not v.on or r.ignoreVehicles then return end
  local kind = S.kinds[car.jbm or ""]
  if kind == "Trailer" and v.trailers and not r.trailersProps then return "Trailers are not allowed here." end
  if kind == "Prop" and v.props and not r.trailersProps then return "Props are not allowed here." end
  for _, b in ipairs(v.blocked or {}) do
    if lower(car.jbm) == lower(b) then return "This vehicle is not allowed here." end
    if lower(data):find('"' .. lower(b) .. '"', 1, true) then return "A part on this vehicle is not allowed here: " .. b end
  end
end

function BH_spawn(pid, vid, data)
  local p = who(pid); if not p then return end
  local car = vehicleOf(data)
  local why = refuse(p, car, data)
  if not why and car.jbm ~= "unicycle" and R("vehicles").on and not role(p).ignoreVehicles then
    local max, n = (role(p).limit or 0) > 0 and role(p).limit or R("vehicles").max or 0, 0
    for _, c in pairs(p.cars) do if c ~= "unicycle" then n = n + 1 end end
    if max > 0 and n >= max then why = "You can have " .. max .. (max == 1 and " vehicle" or " vehicles") .. " here. Remove one first." end
  end
  if why then tell(pid, why, "block"); emit({ e = "car", name = clean(p.name), model = clean(car.jbm), why = why }); return 1 end
end
function BH_spawned(ok, pid, vid, data)
  local p = who(pid); if not p or not ok then return end
  local model = clean(vehicleOf(data).jbm); p.cars[vid] = model; p.active = now()
  if model ~= "unicycle" then emit({ e = "car", name = clean(p.name), model = model }) end
end
function BH_edit(pid, _, data)
  local p = who(pid); if not p then return end
  local why = refuse(p, vehicleOf(data), data)
  if why then tell(pid, why, "block"); return 1 end
end
function BH_deleted(pid, vid) local p = P[pid]; if p then p.cars[vid], p.at[vid], p.mark[vid] = nil, nil, nil; p.runs, p.zones = {}, {} end end

-- ---------------------------------------------------------------- where the cars are
local function sample()
  for pid, p in pairs(P) do
    for vid in pairs(p.cars) do
      local raw = MP.GetPositionRaw(pid, vid)
      if raw and raw.pos then
        local v = raw.vel or { 0, 0, 0 }
        local a = { x = raw.pos[1], y = raw.pos[2], v = math.sqrt(v[1] ^ 2 + v[2] ^ 2 + v[3] ^ 2), ping = raw.ping }
        p.at[vid] = a
        local m = p.mark[vid]
        if not m or (a.x - m.x) ^ 2 + (a.y - m.y) ^ 2 > 9 then p.mark[vid] = a; p.active = now() end
      end
    end
  end
end

-- time trials and routes: be at the first point, leave it, reach the others in order
local function trial(pid, p, vid, a, ev, t)
  local key, pts = ev.id .. ":" .. vid, ev.points
  local r = p.runs[key]
  local function near(i) return (a.x - pts[i][1]) ^ 2 + (a.y - pts[i][2]) ^ 2 <= ev.radius ^ 2 end
  local function at(i) return near(i) and (not ev.mustStop or a.v < 1) end
  if at(1) and (not r or (r.t0 and t - r.t0 > 3 and not (ev.loop and r.next == 1))) then
    p.runs[key] = { armed = true }
    if t - (p.told[ev.id] or -99) > 30 then p.told[ev.id] = t; tell(pid, ev.name .. ": the clock starts when you leave.", "timer") end
    return
  end
  if not r then return end
  if r.armed then
    if not near(1) then p.runs[key] = { t0 = t, next = 2, lap = 1, splits = {}, last = a } end
    return
  end
  if (a.x - r.last.x) ^ 2 + (a.y - r.last.y) ^ 2 > 150 ^ 2 then p.runs[key] = nil; tell(pid, ev.name .. ": stopped, because the car was moved.", "timer_off"); return end
  r.last = a
  if not at(r.next) then return end
  local s = t - r.t0
  r.splits[#r.splits + 1] = math.floor(s * 1000)
  local lapDone = ev.loop and r.next == 1 or not ev.loop and r.next == #pts
  if lapDone and r.lap >= (ev.loop and ev.laps or 1) then
    p.runs[key] = nil
    local best = not ev.best or s * 1000 < ev.best
    if best then ev.best = s * 1000 end
    tell(-1, p.name .. ": " .. lapTime(s) .. " on " .. ev.name .. (best and ". New record!" or "."), "flag")
    emit({ e = "lap", ev = ev.id, name = clean(p.name), model = p.cars[vid], ms = math.floor(s * 1000), splits = r.splits })
    return
  end
  if lapDone then r.lap = r.lap + 1 end
  tell(pid, ev.name .. ": " .. lapTime(s), "timer")
  r.next = r.next == #pts and 1 or r.next + 1
end

local function inside(x, y, pts)
  local c, j = false, #pts
  for i = 1, #pts do
    local a, b = pts[i], pts[j]
    if (a[2] > y) ~= (b[2] > y) and x < (b[1] - a[1]) * (y - a[2]) / (b[2] - a[2]) + a[1] then c = not c end
    j = i
  end
  return c
end

local function zone(pid, p, vid, a, ev, t)
  local key = ev.id .. ":" .. vid
  if role(p).kick or role(p).ignoreVehicles or not inside(a.x, a.y, ev.points) then p.zones[key] = nil; return end
  local z = p.zones[key] or { since = t, warned = -99, n = 0 }; p.zones[key] = z
  local out = false
  if ev.zone == "speed" then
    if a.v * 3.6 > ev.limit and t - z.warned > 5 then
      z.warned, z.n = t, z.n + 1; tell(pid, "Slow down: " .. ev.limit .. " km/h in " .. ev.name .. ".", "speed")
      out = ev.removeAfter > 0 and z.n > ev.removeAfter
    end
  else
    if z.n == 0 then z.n = 1; tell(pid, ev.name .. " is closed. Leave within " .. ev.grace .. " seconds.", "warning") end
    out = t - z.since > ev.grace
  end
  if out then
    p.zones[key] = nil; MP.RemoveVehicle(pid, vid)
    tell(pid, "Your vehicle was removed: " .. ev.name .. ".", "block")
    emit({ e = "mod", what = "removed", name = clean(p.name), by = "zone " .. clean(ev.name), reason = "", minutes = 0 })
  end
end

-- a station needs BeamHost's client mod: only the player's own game can fill or repair the car
local function station(pid, p, vid, a, ev, t)
  local key, c = ev.id .. ":" .. vid, ev.points[1]
  if (a.x - c[1]) ^ 2 + (a.y - c[2]) ^ 2 > ev.radius ^ 2 or a.v > 1 then p.zones[key] = nil; return end
  local z = p.zones[key] or { since = t }; p.zones[key] = z
  if not z.done and t - z.since > 3 then
    z.done = true
    MP.TriggerClientEvent(pid, "BH_do", Util.JsonEncode({ what = "service", car = pid .. "-" .. vid, fuel = ev.gives ~= "repair", repair = ev.gives ~= "fuel" }))
    tell(pid, ev.name .. ": done.", "build")
  end
end

function BH_fast(...)
  if select("#", ...) > 0 or #S.events == 0 or next(P) == nil then return end
  sample()
  local t = now()
  for pid, p in pairs(P) do
    for vid, a in pairs(p.at) do
      if p.cars[vid] ~= "unicycle" then
        for _, ev in ipairs(S.events) do
          if ev.kind == "zone" then zone(pid, p, vid, a, ev, t)
          elseif ev.kind == "station" then if S.world.on then station(pid, p, vid, a, ev, t) end
          else trial(pid, p, vid, a, ev, t) end
        end
      end
    end
  end
end

function BH_pos(...)
  if select("#", ...) > 0 or next(P) == nil then return end
  if #S.events == 0 then sample() end
  local l, t = {}, now()
  for pid, p in pairs(P) do
    local cars, ping = {}, -1
    for vid, a in pairs(p.at) do
      cars[#cars + 1] = { vid = vid, m = p.cars[vid], x = math.floor(a.x * 10) / 10, y = math.floor(a.y * 10) / 10, v = math.floor(a.v * 36) / 10 }
      if a.ping then ping = math.floor(a.ping * (a.ping < 10 and 1000 or 1)) end
    end
    l[#l + 1] = { pid = pid, name = clean(p.name), idle = math.floor(t - p.active), wait = p.wait or p.watch or false, ping = ping, cars = cars }
  end
  -- a file, not a printed line: twice a second would fill the server's log
  local f = io.open("BeamHost-live.json", "wb"); if f then f:write(Util.JsonEncode({ p = l })); f:close() end
end

function BH_slow(...)
  if select("#", ...) > 0 then return end
  checkVote()
  local t, n = now(), count()
  for pid, p in pairs(P) do if p.greet and t >= p.greet then greet(pid, p) end end
  local q, k, an = R("joining", "queue"), R("joining", "afk"), R("chat", "announce")
  if q.on then
    while driving() < q.slots do
      local first
      for pid, p in pairs(P) do if p.wait and (not first or p.n < P[first].n) then first = pid end end
      if not first then break end
      P[first].wait = nil; tell(first, "It's your turn: you can drive now.")
    end
  end
  if k.on and (not k.onlyFull or n >= (S.maxPlayers or 8)) then
    for pid, p in pairs(P) do
      if not p.idle and not role(p).kick and not p.wait and t - p.active > k.minutes * 60 then p.idle = true; act("kick", pid, "idle", "You were away for " .. span(k.minutes * 60) .. ".") end
    end
  end
  if an.on and n > 0 and #(an.lines or {}) > 0 and t - saidAt > an.every * 60 then
    saidAt = t; said = said % #an.lines + 1; MP.SendChatMessage(-1, an.lines[said], false)
  end
  for _, e in ipairs(S.planned) do
    local left = e.at - os.time()
    if n > 0 and left > 0 and left < 900 and not reminded[e.id] then reminded[e.id] = true; tell(-1, "In " .. span(left) .. ": " .. e.title, "event") end
  end
end
function BH_world(...) if select("#", ...) == 0 and S.world.play then sendWorld() end end

-- ---------------------------------------------------------------- what BeamHost asks for
function BH(j)
  local c = Util.JsonDecode(j); if type(c) ~= "table" then return end
  if c.name and not (P[c.pid] and P[c.pid].name == c.name) then return end   -- that player left, and somebody else may have the number now
  if c.c == "reload" then loadState()
  elseif c.c == "tell" then tell(c.pid, c.text, c.warn and "warning" or "info")
  elseif c.c == "drop" then MP.DropPlayer(c.pid, c.text)
  elseif c.c == "remove" then for vid in pairs(P[c.pid].cars) do MP.RemoveVehicle(c.pid, vid) end
  elseif c.c == "do" then if S.world.on then MP.TriggerClientEvent(c.pid, "BH_do", Util.JsonEncode(c.data)) end
  elseif c.c == "count" then
    if not counting then MP.CreateEventTimer("BH_count", 1000) end
    counting = c.n
  end
end
function BH_count(...)
  if select("#", ...) > 0 or not counting then return end
  tell(-1, counting > 0 and tostring(counting) or "GO!", "timer")
  counting = counting - 1
  if counting < 0 then counting = nil; MP.CancelEventTimer("BH_count") end
end

function onInit()
  loadState()
  for event, f in pairs({ onPlayerAuth = "BH_auth", onPlayerJoin = "BH_join", onPlayerDisconnect = "BH_gone", onChatMessage = "BH_chat", onVehicleSpawn = "BH_spawn", postVehicleSpawn = "BH_spawned", onVehicleEdited = "BH_edit", onVehicleDeleted = "BH_deleted" }) do MP.RegisterEvent(event, f) end
  for _, f in ipairs({ "BH_agree", "BH_leave", "BH_hello", "BH_fast", "BH_pos", "BH_slow", "BH_world", "BH_count" }) do MP.RegisterEvent(f, f) end
  MP.CreateEventTimer("BH_fast", 100); MP.CreateEventTimer("BH_pos", 500); MP.CreateEventTimer("BH_slow", 1000); MP.CreateEventTimer("BH_world", 60000)
  emit({ e = "hello" })
end
