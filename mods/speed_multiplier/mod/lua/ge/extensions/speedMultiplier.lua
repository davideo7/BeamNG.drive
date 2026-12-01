-- Speed Multiplier: game-engine side.
--
-- Every local player (single player or split-screen) has their own multiplier. Each player's value is handed to the
-- vehicle that player is driving; vehicles nobody drives go back to stock (1x).
--
-- Controls
--   * The "Speed Multiplier" UI app's slider sets Player 1's value (single player).
--   * On a controller, hold D-pad Down to open your Mod Menu (lua/ge/extensions/sharedModMenu.lua) and pick
--     the "Speed" row: Left / Right change it by 0.5x, A jumps to the next preset.
--
-- Console API (GE Lua):
--   speedMultiplier.setMultiplier(2.5)            -- Player 1
--   speedMultiplier.setPlayerMultiplier(1, 3)     -- Player 2 (players are numbered from 0)
--   speedMultiplier.getPlayerMultiplier(1)

local M = {}

local logTag = "speedMultiplier"
local SETTINGS_FILE = "settings/speedMultiplier.json"
local MIN_MULTIPLIER = 1
local MAX_MULTIPLIER = 10
local STEP = 0.5
local PRESETS = {1, 2, 3, 5, 10}
local SAVE_DELAY = 1          -- s, so dragging the slider does not write the file on every step
local SYNC_INTERVAL = 0.25    -- s, how often vehicle assignments are checked

local multipliers = {}        -- [player] = value
local sentToVehicle = {}      -- [vehicleId] = value last sent
local saveTimer = nil
local syncTimer = 0

----------------------------------------------------------------------------------------------------------------------
-- values
----------------------------------------------------------------------------------------------------------------------

local function sanitize(value)
  value = tonumber(value) or 1
  if value ~= value then value = 1 end -- NaN
  value = math.max(MIN_MULTIPLIER, math.min(MAX_MULTIPLIER, value))
  return math.floor(value * 100 + 0.5) / 100
end

local function sanitizePlayer(player)
  player = math.floor(tonumber(player) or 0)
  if player < 0 or player > 31 then return 0 end
  return player
end

local function getPlayerMultiplier(player)
  return multipliers[sanitizePlayer(player)] or 1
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

----------------------------------------------------------------------------------------------------------------------
-- vehicles
----------------------------------------------------------------------------------------------------------------------

local function sendToVehicle(vehId, value)
  local veh = getObjectByID(vehId)
  if not veh then return false end
  veh:queueLuaCommand(string.format(
    "local e = rawget(_G, 'speedMultiplierVE') if e then e.setMultiplier(%.4f) end", value))
  return true
end

-- give every player's vehicle that player's value (the lowest-numbered player wins if two share a vehicle)
-- and put vehicles that no longer belong to a boosted player back to stock
local function syncVehicles()
  local desired = {}
  for _, p in ipairs(activePlayers()) do
    local vid = playerVehicleId(p)
    if vid and desired[vid] == nil then
      desired[vid] = multipliers[p] or 1
    end
  end
  for vid, value in pairs(sentToVehicle) do
    if desired[vid] == nil then
      if value ~= 1 then sendToVehicle(vid, 1) end
      sentToVehicle[vid] = nil
    end
  end
  for vid, value in pairs(desired) do
    if (sentToVehicle[vid] or 1) ~= value then
      if sendToVehicle(vid, value) then sentToVehicle[vid] = value end
    end
  end
end

local function sendState()
  guihooks.trigger("SpeedMultiplierState", {
    multiplier = multipliers[0] or 1,
    min = MIN_MULTIPLIER,
    max = MAX_MULTIPLIER,
    hasVehicle = playerVehicleId(0) ~= nil,
  })
end

----------------------------------------------------------------------------------------------------------------------
-- settings
----------------------------------------------------------------------------------------------------------------------

local function save()
  saveTimer = nil
  local players = {}
  for p, value in pairs(multipliers) do players[tostring(p)] = value end
  if not jsonWriteFile(SETTINGS_FILE, {multiplier = multipliers[0] or 1, players = players}, true) then
    log("W", logTag, "Could not save " .. SETTINGS_FILE)
  end
end

local function load()
  table.clear(multipliers)
  local data = jsonReadFile(SETTINGS_FILE)
  if type(data) ~= "table" then return end
  if type(data.players) == "table" then
    for key, value in pairs(data.players) do
      local p = tonumber(key)
      if p then multipliers[sanitizePlayer(p)] = sanitize(value) end
    end
  end
  if multipliers[0] == nil and data.multiplier ~= nil then
    multipliers[0] = sanitize(data.multiplier)
  end
end

local function setPlayerMultiplier(player, value)
  player = sanitizePlayer(player)
  multipliers[player] = sanitize(value)
  saveTimer = SAVE_DELAY
  syncVehicles()
  if player == 0 then sendState() end
  return multipliers[player]
end

local function setMultiplier(value)
  return setPlayerMultiplier(0, value)
end

local function getMultiplier()
  return getPlayerMultiplier(0)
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
    if preset > value + 0.01 then
      setPlayerMultiplier(player, preset)
      return
    end
  end
  setPlayerMultiplier(player, PRESETS[1])
end

----------------------------------------------------------------------------------------------------------------------
-- Mod Menu row
----------------------------------------------------------------------------------------------------------------------

local function onSharedModMenuItems(items, player)
  local value = getPlayerMultiplier(player)
  table.insert(items, {
    id = "speedMultiplier",
    order = 10,
    label = "Speed",
    value = value <= 1 and "< Off >" or string.format("< %.1fx >", value),
    fraction = (value - MIN_MULTIPLIER) / (MAX_MULTIPLIER - MIN_MULTIPLIER),
    hint = "Left/Right: 0.5x steps    A: next preset",
    repeatable = true,
    onLeft = function(p) stepMultiplier(p, -1) end,
    onRight = function(p) stepMultiplier(p, 1) end,
    onSelect = function(p) nextPreset(p) end,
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
  for vid, value in pairs(sentToVehicle) do
    if value ~= 1 then sendToVehicle(vid, 1) end
  end
  table.clear(sentToVehicle)
end

M.setMultiplier = setMultiplier
M.getMultiplier = getMultiplier
M.setPlayerMultiplier = setPlayerMultiplier
M.getPlayerMultiplier = getPlayerMultiplier
M.stepMultiplier = stepMultiplier
M.nextPreset = nextPreset
M.requestState = requestState
M.onSharedModMenuItems = onSharedModMenuItems
M.onVehicleReady = onVehicleReady
M.onVehicleSwitched = onVehicleSwitched
M.onVehicleDestroyed = onVehicleDestroyed
M.onUpdate = onUpdate
M.onExtensionLoaded = onExtensionLoaded
M.onExtensionUnloaded = onExtensionUnloaded

return M
