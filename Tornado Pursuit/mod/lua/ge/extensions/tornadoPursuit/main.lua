local M = {}
M.dependencies = {'ui_imgui', 'core_terrain', 'core_quickAccess'}
local cfg = require('ge/extensions/tornadoPursuit/config')
local chase = require('ge/extensions/tornadoPursuit/chase')
local visuals = require('ge/extensions/tornadoPursuit/visuals')
local debris = require('ge/extensions/tornadoPursuit/debris')
local audio = require('ge/extensions/tornadoPursuit/audio')
local ui = require('ge/extensions/tornadoPursuit/menu')
local field = require('common/tornadoPursuitWindField')
local WORLD_WIND_INTERVAL = .35
local path = '/settings/tornado_pursuit_davideo7.json'
local bootPath = '/scripts/tornadoPursuitDavideo7/modScript.lua'
local available = true
local settings, storms, held, windVehicles = cfg.sanitize(), {}, {}, {}
local nextId, windTimer, hudTimer, saveTimer = 0, 0, 0, nil
local cap = 4
local worldElapsed = 0

local function notify(text, seconds)
  ui_message(text, seconds or 4, 'tornadoPursuit')
end

local function store()
  jsonWriteFile(path, settings, true)
  saveTimer = nil
end

function M.edit(key, value)
  settings[key] = value
  settings = cfg.sanitize(settings)
  saveTimer = .55
end

function M.selectPreset(name)
  cfg.selectPreset(settings, name)
  settings = cfg.sanitize(settings)
  saveTimer = .55
end

local function setWind(vehicle, fields)
  local id = vehicle:getID()
  if not fields then
    if windVehicles[id] then vehicle:queueLuaCommand('if tornadoPursuitWind then tornadoPursuitWind.setField(nil) end') end
    return
  end
  local packet = serialize(fields)
  vehicle:queueLuaCommand('if not tornadoPursuitWind then extensions.load("tornadoPursuitWind") end; if tornadoPursuitWind then tornadoPursuitWind.setField('..packet..') end')
end

local function clearWind()
  for id in pairs(windVehicles) do
    local vehicle = getObjectByID(id)
    if vehicle then setWind(vehicle) end
  end
  windVehicles, windTimer = {}, 0
end

local function stormField(storm, gustSeed)
  local c, s = storm.pos, storm.settings
  local gust = .91 + .12*math.sin(storm.age*2.4+storm.phase) + .10*math.sin(storm.age*5.3+gustSeed*.3)
  return {x=c.x, y=c.y, z=c.z, radius=s.diameter*.5, wind=s.wind, spin=storm.spin, gust=gust}
end

function M.getDestructibleWorld()
  local world = rawget(_G, 'destructibleWorld')
  if world and type(world.applyWind) == 'function' and world.isAvailable() then return world end
end

local function pushWorldWind(dt)
  local world = M.getDestructibleWorld()
  if not world or not world.getSettings().enabled then
    worldElapsed = 0
    return
  end
  worldElapsed = worldElapsed + dt
  if worldElapsed < WORLD_WIND_INTERVAL then return end
  local fields = {}
  for _, storm in ipairs(storms) do
    if storm.settings.destruction and storm.age >= storm.delay then
      fields[#fields+1] = stormField(storm, storm.id)
    end
  end
  if #fields > 0 then world.applyWind(fields, field.sample, worldElapsed) end
  worldElapsed = 0
end

local function pushWind()
  local nextVehicles = {}
  for _, vehicle in ipairs(getAllVehicles()) do
    local p, id = vehicle:getPosition(), vehicle:getID()
    local packet = {}
    for _, storm in ipairs(storms) do
      if storm.age >= storm.delay then
        local c, s = storm.pos, storm.settings
        local r = s.diameter * .5
        local dx, dy = p.x-c.x, p.y-c.y
        if dx*dx+dy*dy < (r*5.5+10)^2 and math.abs(p.z-c.z) < 230 then
          packet[#packet+1] = stormField(storm, id)
        end
      end
    end
    if #packet > 0 then nextVehicles[id] = true; setWind(vehicle, packet) else setWind(vehicle) end
  end
  windVehicles = nextVehicles
end

function M.spawn(overrides)
  if not available then return 0 end
  local players = chase.players()
  if #players == 0 or not scenetree.MissionGroup then notify('Enter Freeroam and take control of a vehicle first.'); return 0 end
  local form = cfg.sanitize(settings)
  for key, value in pairs(overrides or {}) do form[key] = value end
  form = cfg.sanitize(form)
  local count = math.min(form.count, cap - #storms)
  if count <= 0 then notify('Four tornadoes are already active or forming.'); return 0 end
  local baseBearing = math.random()*math.pi*2
  local sharedStats = (form.same or form.preset ~= 'Random') and cfg.roll(form) or nil
  local batchDelay = cfg.delay(form)
  for index = 1, count do
    local physical = sharedStats or cfg.roll(form)
    local bearing = baseBearing+(index-1)*math.pi*2/count
    local distance = form.placement == 'distance' and form.miles*1609.344 or math.max(42,physical.diameter*.59)
    nextId = nextId+1
    local storm = chase.create(nextId, physical, players, storms, bearing, distance, batchDelay)
    storm.sirenPoint = vec3(storm.pos)
    storms[#storms+1] = storm
  end
  store()
  hudTimer, windTimer = 0, 0
  if form.mode == 'chaser' then
    notify('Storm Chaser | Watch the clouds and listen for the roar.')
  elseif batchDelay > 0 then
    notify(string.format('Tornado warning | Touchdown in %d seconds', math.ceil(batchDelay)))
  else
    notify(count == 1 and 'Tornado on the ground' or string.format('%d tornadoes on the ground', count))
  end
  return count
end

function M.despawn(quiet)
  for _, storm in ipairs(storms) do visuals.remove(storm) end
  storms = {}
  worldElapsed = 0
  visuals.weather(storms, 0)
  debris.clear()
  audio.clear()
  clearWind()
  if not quiet then notify('Tornado Pursuit | All storms cleared') end
end

function M.demo()
  if debris.addDemo(chase.players()[1]) then
    notify('Three breakable props placed ahead. Bring a strong tornado through them.')
  else
    notify('The breakable prop demo is available on East Coast USA.')
  end
end

function M.openPanel(which) if available then ui.open(which or 'spawn') end end
function M.togglePanel() if available then ui.toggle('spawn') end end

function M.hold(player, value)
  if not available then return end
  if value > 0 then held[player] = 0 else held[player] = nil end
end

local function onUpdate(dtReal, dtSim)
  for player, time in pairs(held) do
    held[player] = time + dtReal
    if time < .5 and held[player] >= .5 and #chase.players() > 0 then
      core_quickAccess.setEnabled(true, '/root/tornadoPursuit/mods/', true)
    end
  end
  if saveTimer then
    saveTimer = saveTimer - dtReal
    if saveTimer <= 0 then store() end
  end
  ui.draw(M, settings, storms)
  if #storms == 0 then return end
  local dt = math.min(dtSim or dtReal, .1)
  local players = chase.players()
  local landed, expired = 0, 0
  for i = #storms, 1, -1 do
    local storm = storms[i]
    local pending = storm.age < storm.delay
    chase.advance(storm, dt, players, storms)
    local duration = storm.settings.duration
    if duration > 0 and storm.age >= storm.delay+duration then
      visuals.remove(storm)
      table.remove(storms, i)
      expired = expired+1
    else
      if pending and storm.age >= storm.delay and storm.settings.mode == 'escape' then landed = landed+1 end
      visuals.render(storm, dt, settings.quality, players)
    end
  end
  if landed > 0 then notify(landed == 1 and 'Tornado on the ground' or 'Multiple tornadoes on the ground') end
  if #storms == 0 and expired > 0 then M.despawn(true); return end
  visuals.weather(storms, dt)
  audio.update(storms, players, settings, dtReal)
  debris.update(storms, players, dt, settings.debris, settings.quality)
  windTimer = windTimer - dt
  if windTimer <= 0 then windTimer = .05; pushWind() end
  pushWorldWind(dt)
  hudTimer = hudTimer - dt
  if hudTimer <= 0 then
    hudTimer = 1
    for _, storm in ipairs(storms) do
      local wait = math.ceil(storm.delay-storm.age)
      if storm.settings.mode == 'escape' and wait > 0 and wait <= 10 then
        notify(string.format('Tornado touchdown in %d', wait), 1.1)
        break
      end
    end
  end
end

-- Used by smoke tests and in the GE Lua console when diagnosing local player assignments.
function M.getStatus()
  local entries = {}
  for _, storm in ipairs(storms) do
    entries[#entries+1] = {id=storm.id, player=storm.target, vehicle=storm.targetVehicle,
      x=storm.pos.x, y=storm.pos.y, z=storm.pos.z, age=storm.age, delay=storm.delay,
      diameter=storm.settings.diameter, wind=storm.settings.wind, travel=storm.settings.travel,
      emitters=tableSize(storm.emitters or {}), wrap=storm.settings.wrap}
  end
  local fragments, props = debris.counts()
  return {storms=entries, fragments=fragments, props=props, windVehicles=tableSize(windVehicles), settings=cfg.sanitize(settings)}
end

function M.onRegisterQuickAccessMenus() ui.registerRadial(M, function() return settings end, available) end
function M.onExtensionLoaded()
  settings = cfg.sanitize(jsonReadFile(path))
  M.onRegisterQuickAccessMenus()
end
function M.onClientEndMission()
  M.despawn(true)
  visuals.endLevel()
  debris.endLevel()
  ui.close()
  held = {}
end
function M.onModDeactivated()
  if available and not FS:fileExists(bootPath) then
    M.onClientEndMission()
    available = false
    M.onRegisterQuickAccessMenus()
  end
end
function M.onModActivated()
  if not available and FS:fileExists(bootPath) then
    available = true
    M.onRegisterQuickAccessMenus()
  end
end
function M.onExtensionUnloaded()
  if saveTimer then store() end
  M.onClientEndMission()
end
M.onUpdate = onUpdate

return M
