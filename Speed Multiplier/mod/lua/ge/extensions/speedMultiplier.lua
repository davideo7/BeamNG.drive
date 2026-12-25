-- Speed Multiplier: game-engine side.
--
-- Every local player (single player or split-screen) has their own settings. They are handed to the vehicle that
-- player is driving; vehicles nobody drives go back to stock (1x).
--
-- Controls
--   * The "Speed Multiplier" UI app sets Player 1's values.
--   * The Mod Menu (sharedModMenu.lua): hold D-pad Down on a controller, or press Alt+Shift+M.
--   * Key actions under Options > Controls > Bindings > Gameplay: hold to boost, on / off, faster, slower.
--
-- Console API (GE Lua). Players are numbered from 0; without a player it is Player 1:
--   speedMultiplier.setMultiplier(2.5)            speedMultiplier.setPlayerMultiplier(1, 3)
--   speedMultiplier.setOption("topSpeed", 400, 0) -- km/h, 0 = none
--   speedMultiplier.setOption("mode", "hold", 0)  -- or "always"
--   speedMultiplier.setOption("brakes", true, 0)  speedMultiplier.setOption("grip", true, 0)

local M = {}

local logTag = "speedMultiplier"
local SETTINGS_FILE = "settings/speedMultiplier.json"
local MIN_MULTIPLIER, MAX_MULTIPLIER, STEP = 1, 10, 0.5
local MAX_TOP_SPEED = 1000    -- km/h, the vehicle side never pushes beyond this
local PRESETS = {1, 2, 3, 5, 10}
local SAVE_DELAY = 1          -- s, so dragging a slider does not write the file on every step
local SYNC_INTERVAL = 0.25    -- s, how often vehicle assignments are checked

local DEFAULTS = {
  multiplier = 1,
  last = 2,          -- what "on" goes back to
  mode = "always",   -- "always", or "hold": only while the boost button is held
  topSpeed = 0,      -- km/h, 0 = no limit of its own
  brakes = true,     -- stronger brakes to match the speed
  grip = true,       -- presses the car onto the road at high speed
}
local MODES = {{"always", "Always"}, {"hold", "While boost is held"}}

local players = {}            -- [player] = settings
local held = {}               -- [player] = true while the boost button is down
local units = "auto"          -- "auto" (the game's own setting), "kmh" or "mph"
local sentToVehicle = {}      -- [vehicleId] = command last sent
local saveTimer = nil
local syncTimer = 0

----------------------------------------------------------------------------------------------------------------------
-- values
----------------------------------------------------------------------------------------------------------------------

local function number(value, lo, hi, fallback)
  value = tonumber(value)
  if not value or value ~= value then return fallback end
  return math.max(lo, math.min(hi, value))
end

local function sanitize(value)
  return math.floor(number(value, MIN_MULTIPLIER, MAX_MULTIPLIER, 1) * 100 + 0.5) / 100
end

-- a usable value for one option, or nil
local function cleanOption(key, value)
  if key == "multiplier" or key == "last" then return sanitize(value) end
  if key == "mode" then return (value == "hold" or value == "always") and value or nil end
  if key == "topSpeed" then
    value = number(value, 0, MAX_TOP_SPEED, nil)
    return value and math.floor(value + 0.5)
  end
  if (key == "brakes" or key == "grip") and type(value) == "boolean" then return value end
end

local function sanitizePlayer(player)
  player = math.floor(tonumber(player) or 0)
  if player < 0 or player > 31 then return 0 end
  return player
end

local function settingsOf(player)
  player = sanitizePlayer(player)
  local s = players[player]
  if not s then
    s = {}
    for k, v in pairs(DEFAULTS) do s[k] = v end
    players[player] = s
  end
  return s
end

local function getPlayerMultiplier(player)
  return settingsOf(player).multiplier
end

local function activePlayers()
  local list = {}
  local multiseat = rawget(_G, "core_multiseat")
  if multiseat and multiseat.getPlayers then
    pcall(multiseat.getPlayers, list)
  end
  local seen = {}
  for _, p in ipairs(list) do seen[p] = true end
  if not seen[0] then table.insert(list, 0) end
  table.sort(list)
  return list
end

local function playerVehicleId(player)
  local ok, vid = pcall(function() return be:getPlayerVehicleID(player) end)
  if ok and vid and vid >= 0 then return vid end
  return nil
end

local function useMph()
  if units ~= "auto" then return units == "mph" end
  local ok, value = pcall(function() return settings.getValue("uiUnitLength") end)
  return ok and value == "imperial"
end

----------------------------------------------------------------------------------------------------------------------
-- vehicles
----------------------------------------------------------------------------------------------------------------------

local function commandFor(player)
  local s = settingsOf(player)
  if s.multiplier <= 1 then return nil end
  return string.format("{multiplier = %.2f, active = %s, topSpeed = %d, brakes = %s, grip = %s}",
    s.multiplier, tostring(s.mode ~= "hold" or held[sanitizePlayer(player)] == true), s.topSpeed, tostring(s.brakes), tostring(s.grip))
end

local function sendToVehicle(vehId, command)
  local veh = getObjectByID(vehId)
  if not veh then return false end
  veh:queueLuaCommand("local e = rawget(_G, 'speedMultiplierVE') if e then e.configure(" .. (command or "nil") .. ") end")
  return true
end

-- give every player's vehicle that player's settings (the lowest-numbered player wins if two share a vehicle)
-- and put vehicles that no longer belong to a boosted player back to stock
local desired = {}
local function syncVehicles()
  table.clear(desired)
  for _, p in ipairs(activePlayers()) do
    local vid = playerVehicleId(p)
    if vid and desired[vid] == nil then desired[vid] = commandFor(p) or false end
  end
  for vid in pairs(sentToVehicle) do
    if not desired[vid] then
      sendToVehicle(vid, nil)
      sentToVehicle[vid] = nil
    end
  end
  for vid, command in pairs(desired) do
    if command and sentToVehicle[vid] ~= command and sendToVehicle(vid, command) then sentToVehicle[vid] = command end
  end
end

local function sendState()
  local s = settingsOf(0)
  guihooks.trigger("SpeedMultiplierState", {
    multiplier = s.multiplier, min = MIN_MULTIPLIER, max = MAX_MULTIPLIER,
    mode = s.mode, topSpeed = s.topSpeed, maxTopSpeed = MAX_TOP_SPEED, brakes = s.brakes, grip = s.grip,
    mph = useMph(), hasVehicle = playerVehicleId(0) ~= nil,
  })
end

----------------------------------------------------------------------------------------------------------------------
-- settings
----------------------------------------------------------------------------------------------------------------------

local function save()
  saveTimer = nil
  local list = {}
  for p, s in pairs(players) do list[tostring(p)] = s end
  if not jsonWriteFile(SETTINGS_FILE, {version = 2, units = units, players = list}, true) then
    log("W", logTag, "Could not save " .. SETTINGS_FILE)
  end
end

-- Version 1 stored a number per player.
local function load()
  table.clear(players)
  local data = jsonReadFile(SETTINGS_FILE)
  if type(data) ~= "table" then return end
  if data.units == "kmh" or data.units == "mph" then units = data.units end
  for key, value in pairs(type(data.players) == "table" and data.players or {}) do
    local p = tonumber(key)
    if p then
      local s = settingsOf(p)
      if type(value) ~= "table" then value = {multiplier = value, last = value} end
      for k in pairs(DEFAULTS) do
        local clean = cleanOption(k, value[k])
        if value[k] ~= nil and clean ~= nil then s[k] = clean end
      end
    end
  end
  if data.version == nil and data.multiplier ~= nil and not (data.players and data.players["0"]) then
    settingsOf(0).multiplier = sanitize(data.multiplier)
  end
  for _, s in pairs(players) do if s.last <= 1 then s.last = DEFAULTS.last end end
end

local function changed(player)
  saveTimer = SAVE_DELAY
  syncVehicles()
  if player == 0 then sendState() end
end

local function setOption(key, value, player)
  player = sanitizePlayer(player)
  local clean = cleanOption(key, value)
  if clean == nil or DEFAULTS[key] == nil then return false end
  local s = settingsOf(player)
  s[key] = clean
  if key == "multiplier" and clean > 1 then s.last = clean end
  changed(player)
  return true
end

local function setPlayerMultiplier(player, value)
  setOption("multiplier", sanitize(value), player)
  return getPlayerMultiplier(player)
end

local function setMultiplier(value) return setPlayerMultiplier(0, value) end
local function getMultiplier() return getPlayerMultiplier(0) end

local function setUnits(value)
  if value ~= "auto" and value ~= "kmh" and value ~= "mph" then return end
  units = value
  changed(0)
end

local function requestState()
  syncVehicles()
  sendState()
end

local function stepMultiplier(player, direction)
  local value = getPlayerMultiplier(player)
  -- snap to the 0.5 grid first, so 2.3 goes to 2.5 or 2.0 rather than 2.8 or 1.8
  local snapped = direction > 0 and math.floor(value / STEP + 1e-6) * STEP or math.ceil(value / STEP - 1e-6) * STEP
  setPlayerMultiplier(player, snapped + direction * STEP)
end

local function nextPreset(player)
  local value = getPlayerMultiplier(player)
  for _, preset in ipairs(PRESETS) do
    if preset > value + 0.01 then return setPlayerMultiplier(player, preset) end
  end
  return setPlayerMultiplier(player, PRESETS[1])
end

local function toggle(player)
  local s = settingsOf(player)
  return setPlayerMultiplier(player, s.multiplier > 1 and 1 or s.last)
end

----------------------------------------------------------------------------------------------------------------------
-- keys and buttons
----------------------------------------------------------------------------------------------------------------------

local function announce(player)
  local value = getPlayerMultiplier(player)
  local text = value > 1 and string.format("Speed: %.1fx", value) or "Speed: stock"
  local menu = rawget(_G, "sharedModMenu")
  if menu and menu.showMessage then menu.showMessage(sanitizePlayer(player), text)
  else pcall(function() ui_message(text, 2, logTag) end) end
end

-- bound to the "hold to boost" action (VALUE is 1 on press, 0 on release)
local function onBoostButton(player, value)
  player = sanitizePlayer(player)
  held[player] = (tonumber(value) or 0) >= 0.5 or nil
  if settingsOf(player).mode == "hold" then syncVehicles() end
end

local function onKey(player, what)
  if what == "toggle" then toggle(player)
  elseif what == "faster" then stepMultiplier(player, 1)
  elseif what == "slower" then stepMultiplier(player, -1) end
  announce(player)
end

----------------------------------------------------------------------------------------------------------------------
-- Mod Menu
----------------------------------------------------------------------------------------------------------------------

local function setter(key)
  return function(player, value) setOption(key, value, player) end
end

local function topSpeedText(kmh)
  if kmh <= 0 then return "No limit" end
  return useMph() and string.format("%d mph", math.floor(kmh * 0.621371 + 0.5)) or string.format("%d km/h", kmh)
end

local function menuPage(player)
  local s = settingsOf(player)
  return {
    {id = "value", label = "Speed", number = s.multiplier, min = MIN_MULTIPLIER, max = MAX_MULTIPLIER, step = STEP, format = "%.1fx",
     onSet = setter("multiplier"), onSelect = nextPreset, hint = "1x is stock. A: next preset"},
    {id = "mode", label = "Boost", options = MODES, current = s.mode, onSet = setter("mode"),
     hint = "While held: hold G, or the button you bind to 'hold to boost'"},
    {id = "topSpeed", label = "Speed limit", number = s.topSpeed, min = 0, max = MAX_TOP_SPEED, step = 50, format = "%.0f km/h",
     value = "< " .. topSpeedText(s.topSpeed) .. " >", onSet = setter("topSpeed"), hint = "The boost stops here. 0: no limit"},
    {id = "brakes", label = "Stronger brakes", toggle = s.brakes, onSet = setter("brakes"), hint = "Brakes grow with the speed multiplier"},
    {id = "grip", label = "High-speed grip", toggle = s.grip, onSet = setter("grip"), hint = "Presses the car onto the road when it is fast"},
  }
end

local function onSharedModMenuItems(items, player)
  local value = getPlayerMultiplier(player)
  table.insert(items, {
    id = "speedMultiplier",
    order = 10,
    label = "Speed",
    title = "Speed Multiplier",
    value = value <= 1 and "< Off >" or string.format("< %.1fx >", value),
    fraction = (value - MIN_MULTIPLIER) / (MAX_MULTIPLIER - MIN_MULTIPLIER),
    hint = "Left/Right: 0.5x steps",
    repeatable = true,
    onLeft = function(p) stepMultiplier(p, -1) end,
    onRight = function(p) stepMultiplier(p, 1) end,
    page = menuPage,
  })
end

----------------------------------------------------------------------------------------------------------------------
-- hooks
----------------------------------------------------------------------------------------------------------------------

local function onUpdate(dtReal)
  dtReal = dtReal or 0
  if saveTimer then
    saveTimer = saveTimer - dtReal
    if saveTimer <= 0 then save() end
  end
  syncTimer = syncTimer - dtReal
  if syncTimer <= 0 then
    syncTimer = SYNC_INTERVAL
    syncVehicles()
  end
end

-- called by the vehicle side whenever its Lua (re)loads: spawn, part change, resize, Ctrl+R
local function onVehicleReady(vehId)
  sentToVehicle[vehId] = nil
  syncVehicles()
  if vehId == playerVehicleId(0) then sendState() end
end

local function onVehicleSwitched(oldId, newId, player)
  syncVehicles()
  if player == nil or player == 0 then sendState() end
end

local function onVehicleDestroyed(vehId)
  sentToVehicle[vehId] = nil
  if vehId == playerVehicleId(0) then sendState() end
end

local function onExtensionLoaded()
  load()
  syncVehicles()
  log("I", logTag, string.format("Speed Multiplier loaded (Player 1: %.2fx)", getPlayerMultiplier(0)))
end

local function onExtensionUnloaded()
  if saveTimer then save() end
  for vid in pairs(sentToVehicle) do sendToVehicle(vid, nil) end
  table.clear(sentToVehicle)
end

M.setMultiplier = setMultiplier
M.getMultiplier = getMultiplier
M.setPlayerMultiplier = setPlayerMultiplier
M.getPlayerMultiplier = getPlayerMultiplier
M.setOption = setOption
M.getOptions = settingsOf
M.setUnits = setUnits
M.stepMultiplier = stepMultiplier
M.nextPreset = nextPreset
M.toggle = toggle
M.onBoostButton = onBoostButton
M.onKey = onKey
M.requestState = requestState
M.onSharedModMenuItems = onSharedModMenuItems
M.onVehicleReady = onVehicleReady
M.onVehicleSwitched = onVehicleSwitched
M.onVehicleDestroyed = onVehicleDestroyed
M.onUpdate = onUpdate
M.onExtensionLoaded = onExtensionLoaded
M.onExtensionUnloaded = onExtensionUnloaded

return M
