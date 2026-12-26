-- BeamHost's small client mod. BeamMP hands it to players while Extras is on in BeamHost.
-- Time of day, weather, gravity, role tags over cars, and what the host does for one player's car.
local M = {}
local world, fog, tagged = nil, nil, {}
-- fog is added to the map's own
local skies = {
  clear = { clouds = 0.1, fog = 0, rain = 0 }, cloudy = { clouds = 0.8, fog = 0, rain = 0 }, foggy = { clouds = 0.6, fog = 0.015, rain = 0 },
  rain = { clouds = 0.9, fog = 0.002, rain = 2000 }, storm = { clouds = 1, fog = 0.006, rain = 8000 }
}

local function setRain(drops)
  local o = scenetree.findObject("BeamHostRain")
  if drops == 0 then if o then o:delete() end return end
  if not o then
    if not scenetree.findObject("rain_medium") then return end
    o = createObject("Precipitation")
    o:setField("dataBlock", 0, "rain_medium")
    o:registerObject("BeamHostRain")
  end
  o.numDrops = drops
end

local function apply()
  local env = core_environment
  if not world or not env then return end
  if world.time then env.setTimeOfDay({ time = world.time, play = world.play, dayLength = world.dayLength }) end
  if world.gravity then env.setGravity(world.gravity) end
  local sky = skies[world.weather or ""]
  if sky then
    fog = fog or env.getFogDensity() or 0
    env.setCloudCover(sky.clouds); env.setFogDensity(fog + sky.fog); setRain(sky.rain)
  end
  if MPVehicleGE then
    MPVehicleGE.hideNicknames(world.hideNames == true)
    for name in pairs(tagged) do if not world.tags[name] then MPVehicleGE.setPlayerNickPrefix(name, "BeamHost", "") end end
    tagged = {}
    for name, tag in pairs(world.tags or {}) do MPVehicleGE.setPlayerNickPrefix(name, "BeamHost", "[" .. tag .. "] "); tagged[name] = true end
  end
end

local function onWorld(data)
  local w = jsonDecode(data)
  if type(w) ~= "table" then return end
  w.tags = w.tags or {}
  world = w; apply()
end

local onCar = {
  freeze = function(v) v:queueLuaCommand("controller.setFreeze(1)") end,
  unfreeze = function(v) v:queueLuaCommand("controller.setFreeze(0)") end,
  engine = function(v) v:queueLuaCommand("electrics.setIgnitionLevel(0)") end,
  road = function(v) spawn.teleportToLastRoad(v) end,
  repair = function(v) v:queueLuaCommand("recovery.recoverInPlace()") end,
  fuel = function(v) v:queueLuaCommand("for _, s in pairs(energyStorage.getStorages()) do s:setRemainingRatio(1) end") end
}
local function onDo(data)
  local d = jsonDecode(data)
  if type(d) ~= "table" then return end
  if d.what == "gps" or d.what == "move" then
    local to = vec3(d.x, d.y, core_terrain and core_terrain.getTerrainHeight(vec3(d.x, d.y, 0)) or 0)
    local v = be:getPlayerVehicle(0)
    if d.what == "move" then if v then spawn.safeTeleport(v, to) end elseif core_groundMarkers then core_groundMarkers.setPath(to) end
    return
  end
  if not MPVehicleGE then return end
  for gameId, mine in pairs(MPVehicleGE.getOwnMap()) do
    local v = mine and be:getObjectByID(tonumber(gameId))
    if v and (not d.car or tonumber(gameId) == tonumber(MPVehicleGE.getGameVehicleID(d.car))) then
      if d.what == "service" then
        if d["repair"] then onCar["repair"](v) end
        if d.fuel then onCar.fuel(v) end
      elseif onCar[d.what] then onCar[d.what](v) end
    end
  end
end

M.onExtensionLoaded = function()
  if not AddEventHandler then return end   -- not in multiplayer
  AddEventHandler("BH_world", onWorld, "BeamHost")
  AddEventHandler("BH_do", onDo, "BeamHost")
end
-- a new map has its own sky: take its fog as the base again, then ask what the server wants
M.onClientPostStartMission = function() fog = nil; apply(); if TriggerServerEvent then TriggerServerEvent("BH_hello", "") end end
-- the next server, or playing alone, starts clean
M.onBeamMPServerLeave = function() world = nil; setRain(0); if MPVehicleGE then MPVehicleGE.hideNicknames(false) end end

return M
