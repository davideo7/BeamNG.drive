-- Vehicle Size: makes the vehicle you drive bigger or smaller (0.5x to 5x).
--
-- How it works
--   A BeamNG vehicle is built from its JBeam data every time it spawns. This extension hooks the game's
--   onJbeamLoadingPhase1 (see lua/common/jbeam/loader.lua) and, for vehicles whose config carries a size, scales the
--   data before the wheels are generated:
--     * every node position, the wheel and tyre dimensions, the body meshes (flexbodies) and the positions of props,
--       lights and cameras grow by the size factor s;
--     * the vehicle keeps its stock weight, so springs are divided by s and dampers by sqrt(s): each part sags and
--       moves the same, relative to its size, as on the stock vehicle, and the physics stays stable;
--     * tyre pressure is divided by s^2, so the bigger tyres carry the same weight the same way;
--     * the wheel-axle gear ratios and brake torques are multiplied by s, so the bigger wheels get the same pulling
--       and braking force (and the same top speed for the same engine RPM);
--     * drag and lift coefficients are divided by s^2, so the bigger surfaces do not slow the vehicle down.
--   The net result: the vehicle looks s times bigger and drives like the stock one.
--
--   The size is stored in the vehicle's config (field "vehicleSizeScale"), so it survives part changes and Ctrl+R,
--   and the game's build cache keeps sized and stock builds apart. Applying a new size respawns (rebuilds and
--   repairs) the vehicle in place, then sets it down safely with spawn.safeTeleport.
--
-- Controls
--   * The "Vehicle Size" UI app's slider sets Player 1's vehicle (single player).
--   * On a controller, hold D-pad Down to open the Mod Menu (sharedModMenu.lua), pick "Size", and use Left / Right.
--
-- Console API (GE Lua):
--   vehicleSize.setSize(2)                 -- Player 1's vehicle
--   vehicleSize.setPlayerSize(1, 0.5)      -- Player 2's vehicle (players are numbered from 0)
--   vehicleSize.getPlayerSize(1)

local M = {}

local logTag = "vehicleSize"
local CONFIG_KEY = "vehicleSizeScale"
local MIN_SIZE = 0.5
local MAX_SIZE = 5
local STEPS = {0.5, 0.6, 0.75, 0.9, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 3.5, 4, 4.5, 5}
local PRESETS = {0.5, 1, 2, 3, 5}
local MENU_APPLY_DELAY = 0.9   -- s after the last Left / Right press before the vehicle is rebuilt
local PLACE_DELAY = 0.15       -- s after the rebuilt vehicle spawns before it is set down on the ground
local REBUILD_TIMEOUT = 15     -- s, give up waiting for a rebuild after this

local DEFAULT_BEAM_SPRING = 4300000 -- jbeam/loader.lua defaults, used when a vehicle does not set its own
local DEFAULT_BEAM_DAMP = 580
local DEFAULT_TRI_DRAG = 100
local DEFAULT_TRI_LIFT = 100
local DEFAULT_WHEEL_DRAG = 100
local DEFAULT_WHEEL_SKIN_DRAG = 10

local pending = {}       -- [player] = {vid, value, timer}: menu changes waiting to be applied
local rebuilding = {}    -- [vid] = {player, value, age, placeTimer}

----------------------------------------------------------------------------------------------------------------------
-- scaling the JBeam data
----------------------------------------------------------------------------------------------------------------------

local function scaledVec(v, s)
  return vec3((tonumber(v.x) or 0) * s, (tonumber(v.y) or 0) * s, (tonumber(v.z) or 0) * s)
end

local function scaledXYZTable(v, s)
  return {x = (tonumber(v.x) or 0) * s, y = (tonumber(v.y) or 0) * s, z = (tonumber(v.z) or 0) * s}
end

local function endsWith(s, suffix)
  return #s >= #suffix and s:sub(-#suffix) == suffix
end

-- springs, dampers and their companions on any beam-like row (beams, hydros, wheels, options)
local function scaleStiffness(t, k)
  for key, val in pairs(t) do
    if type(key) == "string" and type(val) == "number" then
      local lk = key:lower()
      if lk ~= "brakespring" and (endsWith(lk, "spring") or endsWith(lk, "springexpansion")) then
        t[key] = val * k.spring
      elseif endsWith(lk, "damp") or endsWith(lk, "damprebound") or endsWith(lk, "dampfast")
          or endsWith(lk, "dampreboundfast") or endsWith(lk, "dampexpansion") then
        t[key] = val * k.damp
      elseif endsWith(lk, "dampvelocitysplit") then
        t[key] = val * k.velocity
      elseif endsWith(lk, "dampcutoffhz") then
        t[key] = val * k.frequency
      elseif lk == "precompressionrange" then
        t[key] = val * k.length
      end
    end
  end
end

-- part transforms (nodeOffset / nodeMove / nodeRotate pivots) that meshs.lua applies to flexbodies and props later
local function scaleNodeTransforms(row, s)
  for key, val in pairs(row) do
    if type(key) == "string" and type(val) == "table" and key:sub(1, 4) == "node" then
      if key:sub(1, 10) == "nodeOffset" or key:sub(1, 8) == "nodeMove" then
        if type(val.x) == "number" and type(val.y) == "number" and type(val.z) == "number" then
          local copy = {}
          for k2, v2 in pairs(val) do copy[k2] = v2 end
          copy.x, copy.y, copy.z = val.x * s, val.y * s, val.z * s
          row[key] = copy
        end
      elseif key:sub(1, 10) == "nodeRotate" then
        if val.px or val.py or val.pz then
          local copy = {}
          for k2, v2 in pairs(val) do copy[k2] = v2 end
          if type(val.px) == "number" then copy.px = val.px * s end
          if type(val.py) == "number" then copy.py = val.py * s end
          if type(val.pz) == "number" then copy.pz = val.pz * s end
          row[key] = copy
        end
      end
    end
  end
end

local WHEEL_SECTIONS = {"wheels", "monoHubWheels", "hubWheelsTSV", "hubWheelsTSI", "hubWheels", "pressureWheels", "rotators"}
local WHEEL_LENGTHS = {"radius", "hubRadius", "tireWidth", "hubWidth", "wheelOffset", "hubcapOffset", "hubcapWidth", "hubcapRadius"}

local function scaleWheel(wheel, s, k)
  for _, key in ipairs(WHEEL_LENGTHS) do
    if type(wheel[key]) == "number" then wheel[key] = wheel[key] * s end
  end
  scaleStiffness(wheel, k)
  if type(wheel.pressurePSI) == "number" then wheel.pressurePSI = wheel.pressurePSI * k.pressure end
  if type(wheel.brakeTorque) == "number" then wheel.brakeTorque = wheel.brakeTorque * s end
  if type(wheel.parkingTorque) == "number" then wheel.parkingTorque = wheel.parkingTorque * s end
  wheel.dragCoef = (tonumber(wheel.dragCoef) or DEFAULT_WHEEL_DRAG) * k.aero
  wheel.skinDragCoef = (tonumber(wheel.skinDragCoef) or DEFAULT_WHEEL_SKIN_DRAG) * k.aero
end

local function scaleCameraEntry(cam, s)
  if type(cam.distance) == "number" then cam.distance = cam.distance * s end
  if type(cam.distanceMin) == "number" then cam.distanceMin = cam.distanceMin * s end
  if type(cam.offset) == "table" or type(cam.offset) == "cdata" then cam.offset = scaledXYZTable(cam.offset, s) end
  if type(cam.pos) == "table" or type(cam.pos) == "cdata" then cam.pos = scaledVec(cam.pos, s) end
  for _, axis in ipairs({"x", "y", "z"}) do
    if type(cam[axis]) == "number" then cam[axis] = cam[axis] * s end
  end
end

local function scaleCameras(cameras, s)
  if type(cameras) ~= "table" then return end
  for _, cam in pairs(cameras) do
    if type(cam) == "table" then
      if cam.distance ~= nil or cam.offset ~= nil or cam.pos ~= nil or type(cam.x) == "number" then
        scaleCameraEntry(cam, s)
      else
        for _, entry in pairs(cam) do
          if type(entry) == "table" then scaleCameraEntry(entry, s) end
        end
      end
    end
  end
end

local function scaleProp(prop, s)
  scaleNodeTransforms(prop, s)
  local isSpotlight = prop.mesh == "SPOTLIGHT"
  if type(prop.baseTranslation) == "table" then
    -- metres for normal props; spotlights use fractions of the node distances on x / y
    local t = scaledXYZTable(prop.baseTranslation, s)
    if isSpotlight then t.x, t.y = tonumber(prop.baseTranslation.x) or 0, tonumber(prop.baseTranslation.y) or 0 end
    prop.baseTranslation = t
  end
  for _, key in ipairs({"baseTranslationGlobal", "baseTranslationGlobalElastic", "baseTranslationGlobalRigid", "translationGlobal", "translationOffset"}) do
    if type(prop[key]) == "table" then prop[key] = scaledXYZTable(prop[key], s) end
  end
  if type(prop.translation) == "table" then
    -- x / y are fractions of the node distances (they grow with the nodes) unless translationUseMeters is set
    local t = {x = tonumber(prop.translation.x) or 0, y = tonumber(prop.translation.y) or 0, z = (tonumber(prop.translation.z) or 0) * s}
    if prop.translationUseMeters then t.x, t.y = t.x * s, t.y * s end
    prop.translation = t
  end
end

local function scaleVehicle(vehicle, s)
  local k = {
    length = s,
    spring = 1 / s,
    damp = 1 / math.sqrt(s),
    velocity = math.sqrt(s),
    frequency = 1 / math.sqrt(s),
    pressure = 1 / (s * s),
    aero = 1 / (s * s),
  }

  -- global defaults: scale what the vehicle sets, and fill the loader's defaults so unset beams scale too
  vehicle.options = vehicle.options or {}
  scaleStiffness(vehicle.options, k)
  if vehicle.options.beamSpring == nil then vehicle.options.beamSpring = DEFAULT_BEAM_SPRING * k.spring end
  if vehicle.options.beamDamp == nil then vehicle.options.beamDamp = DEFAULT_BEAM_DAMP * k.damp end

  for _, node in pairs(vehicle.nodes or {}) do
    if type(node) == "table" then
      if node.pos then node.pos = scaledVec(node.pos, s) end
      if type(node.couplerRadius) == "number" then node.couplerRadius = node.couplerRadius * s end
    end
  end

  for _, section in ipairs({"beams", "hydros"}) do
    for _, beam in pairs(vehicle[section] or {}) do
      if type(beam) == "table" then scaleStiffness(beam, k) end
    end
  end

  for _, slidenode in pairs(vehicle.slidenodes or {}) do
    if type(slidenode) == "table" then
      scaleStiffness(slidenode, k)
      if type(slidenode.tolerance) == "number" then slidenode.tolerance = slidenode.tolerance * s end
    end
  end

  -- torsion bars resist twisting: the twisting moment grows with the lever arm (s), so keep the angle the same
  for _, bar in pairs(vehicle.torsionbars or {}) do
    if type(bar) == "table" then
      if type(bar.spring) == "number" then bar.spring = bar.spring * s end
      if type(bar.damp) == "number" then bar.damp = bar.damp * s * math.sqrt(s) end
      if type(bar.deform) == "number" then bar.deform = bar.deform * s end
      if type(bar.strength) == "number" then bar.strength = bar.strength * s end
    end
  end

  for _, section in ipairs(WHEEL_SECTIONS) do
    for _, wheel in pairs(vehicle[section] or {}) do
      if type(wheel) == "table" then scaleWheel(wheel, s, k) end
    end
  end

  for _, tri in pairs(vehicle.triangles or {}) do
    if type(tri) == "table" then
      tri.dragCoef = (tonumber(tri.dragCoef) or DEFAULT_TRI_DRAG) * k.aero
      tri.liftCoef = (tonumber(tri.liftCoef) or DEFAULT_TRI_LIFT) * k.aero
    end
  end

  for _, flexbody in pairs(vehicle.flexbodies or {}) do
    if type(flexbody) == "table" then
      scaleNodeTransforms(flexbody, s)
      if type(flexbody.pos) == "table" then flexbody.pos = scaledXYZTable(flexbody.pos, s) end
      local scale = type(flexbody.scale) == "table" and flexbody.scale or {x = 1, y = 1, z = 1}
      flexbody.scale = {x = (tonumber(scale.x) or 1) * s, y = (tonumber(scale.y) or 1) * s, z = (tonumber(scale.z) or 1) * s}
    end
  end

  for _, prop in pairs(vehicle.props or {}) do
    if type(prop) == "table" then scaleProp(prop, s) end
  end

  scaleCameras(vehicle.cameras, s)
  scaleCameras(vehicle.cameraData, s)

  -- one extra reduction per driven wheel: bigger wheels, same pulling force and same speed per engine RPM
  for _, row in pairs(vehicle.powertrain or {}) do
    if type(row) == "table" and row.type == "shaft" and type(row.name) == "string" then
      local section = vehicle[row.name]
      if type(section) ~= "table" then section = nil end
      if row.connectedWheel or (section and section.connectedWheel) then
        local ratio = (section and tonumber(section.gearRatio)) or tonumber(row.gearRatio) or 1
        row.gearRatio = ratio * s
        if section and section.gearRatio ~= nil then section.gearRatio = ratio * s end
      end
    end
  end
end

local function onJbeamLoadingPhase1(loadingProgress, objID, vehicle, unifyJournal, vehicleConfig, vars)
  local s = type(vehicleConfig) == "table" and tonumber(vehicleConfig[CONFIG_KEY])
  if not s or math.abs(s - 1) < 0.001 or type(vehicle) ~= "table" then return end
  s = math.max(MIN_SIZE, math.min(MAX_SIZE, s))
  local ok, err = pcall(scaleVehicle, vehicle, s)
  if ok then
    log("I", logTag, string.format("Built vehicle %s at %.2fx size", tostring(objID), s))
  else
    log("E", logTag, "Could not resize vehicle " .. tostring(objID) .. ": " .. tostring(err))
  end
end

----------------------------------------------------------------------------------------------------------------------
-- players, vehicles and applying a size
----------------------------------------------------------------------------------------------------------------------

local function sanitize(value)
  value = tonumber(value) or 1
  if value ~= value then value = 1 end -- NaN
  value = math.max(MIN_SIZE, math.min(MAX_SIZE, value))
  return math.floor(value * 100 + 0.5) / 100
end

-- 0.5 -> "0.5", 1.25 -> "1.25", 2 -> "2"
local function formatSize(value)
  local text = string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", "")
  return text
end

local function sanitizePlayer(player)
  player = math.floor(tonumber(player) or 0)
  if player < 0 or player > 31 then return 0 end
  return player
end

local function playerVehicleId(player)
  local ok, vid = pcall(function() return be:getPlayerVehicleID(player) end)
  if ok and vid and vid >= 0 then return vid end
  return nil
end

local function vehicleConfigOf(vid)
  local manager = rawget(_G, "core_vehicle_manager") or (extensions and extensions.core_vehicle_manager)
  local vd = manager and manager.getVehicleData and manager.getVehicleData(vid)
  return vd and vd.config
end

local function vehicleSize(vid)
  local config = vid and vehicleConfigOf(vid)
  return sanitize(config and config[CONFIG_KEY] or 1)
end

-- why a vehicle cannot be resized, or nil if it can
local function cannotResize(vid)
  if not vid then return "No vehicle" end
  local veh = getObjectByID(vid)
  if not veh then return "No vehicle" end
  local ok, model = pcall(function() return veh:getJBeamFilename() end)
  if ok and model == "unicycle" then return "Can't resize the walking character" end
  if not vehicleConfigOf(vid) then return "Vehicle data not ready" end
  return nil
end

local function sendState()
  local vid = playerVehicleId(0)
  local p = pending[0]
  guihooks.trigger("VehicleSizeState", {
    size = (p and p.vid == vid) and p.value or vehicleSize(vid),
    min = MIN_SIZE,
    max = MAX_SIZE,
    hasVehicle = vid ~= nil,
    busy = vid ~= nil and rebuilding[vid] ~= nil,
    reason = cannotResize(vid),
  })
end

local function notify(player, text)
  local menu = rawget(_G, "sharedModMenu")
  if menu and menu.showMessage then menu.showMessage(player, text) end
end

-- rebuilds the vehicle at the given size; returns true if a rebuild was started (or nothing needed doing)
local function applySize(vid, value, player)
  value = sanitize(value)
  player = sanitizePlayer(player)
  local reason = cannotResize(vid)
  if reason then
    notify(player, reason)
    return false, reason
  end
  if math.abs(vehicleSize(vid) - value) < 0.001 then return true end

  local veh = getObjectByID(vid)
  local config = deepcopy(vehicleConfigOf(vid))
  if math.abs(value - 1) < 0.001 then
    config[CONFIG_KEY] = nil -- stock: same config (and build cache entry) as an unsized vehicle
  else
    config[CONFIG_KEY] = value
  end

  -- a respawn re-seats player 0 by default: keep the right player in their vehicle (see core/vehicle/partmgmt.lua)
  if be:getPlayerVehicleID(player) == vid then
    veh.autoEnterVehiclePlayer = tostring(player)
  else
    veh.autoEnterVehicle = "false"
  end
  rebuilding[vid] = {player = player, value = value, age = 0, placeTimer = nil}
  veh:respawn(serialize(config))
  log("I", logTag, string.format("Rebuilding vehicle %d at %.2fx for Player %d", vid, value, player + 1))
  sendState()
  return true
end

local function setPlayerSize(player, value)
  player = sanitizePlayer(player)
  pending[player] = nil
  return applySize(playerVehicleId(player), value, player)
end

local function setSize(value)
  return setPlayerSize(0, value)
end

local function getPlayerSize(player)
  player = sanitizePlayer(player)
  local vid = playerVehicleId(player)
  local p = pending[player]
  if p and p.vid == vid then return p.value end
  return vehicleSize(vid)
end

local function getSize()
  return getPlayerSize(0)
end

local function requestState()
  sendState()
end

-- menu changes wait a moment, so stepping 1x -> 3x rebuilds the vehicle once rather than four times
local function queueSize(player, value)
  local vid = playerVehicleId(player)
  if not vid then return end
  pending[player] = {vid = vid, value = sanitize(value), timer = MENU_APPLY_DELAY}
  if player == 0 then sendState() end
end

local function stepSize(player, direction)
  local value = getPlayerSize(player)
  local nextValue = value
  if direction > 0 then
    nextValue = STEPS[#STEPS]
    for _, step in ipairs(STEPS) do
      if step > value + 0.001 then nextValue = step break end
    end
  else
    nextValue = STEPS[1]
    for i = #STEPS, 1, -1 do
      if STEPS[i] < value - 0.001 then nextValue = STEPS[i] break end
    end
  end
  queueSize(player, nextValue)
end

local function nextPreset(player)
  local value = getPlayerSize(player)
  for _, preset in ipairs(PRESETS) do
    if preset > value + 0.001 then
      queueSize(player, preset)
      return
    end
  end
  queueSize(player, PRESETS[1])
end

----------------------------------------------------------------------------------------------------------------------
-- Mod Menu row
----------------------------------------------------------------------------------------------------------------------

local function onSharedModMenuItems(items, player)
  local vid = playerVehicleId(player)
  local reason = cannotResize(vid)
  local value = getPlayerSize(player)
  local hint = "Left/Right: change    A: next preset"
  if reason then
    hint = reason
  elseif vid and rebuilding[vid] then
    hint = "Rebuilding your vehicle..."
  elseif pending[player] and pending[player].vid == vid then
    hint = "Applies when you stop pressing (rebuilds and repairs)"
  end
  table.insert(items, {
    id = "vehicleSize",
    order = 20,
    label = "Size",
    value = "< " .. formatSize(value) .. "x >",
    fraction = (value - MIN_SIZE) / (MAX_SIZE - MIN_SIZE),
    hint = hint,
    repeatable = false,
    onLeft = function(p) if not cannotResize(playerVehicleId(p)) then stepSize(p, -1) end end,
    onRight = function(p) if not cannotResize(playerVehicleId(p)) then stepSize(p, 1) end end,
    onSelect = function(p) if not cannotResize(playerVehicleId(p)) then nextPreset(p) end end,
  })
end

----------------------------------------------------------------------------------------------------------------------
-- hooks
----------------------------------------------------------------------------------------------------------------------

local function placeOnGround(vid)
  local veh = getObjectByID(vid)
  local spawnApi = rawget(_G, "spawn")
  if not veh or not spawnApi or not spawnApi.safeTeleport then return end
  local ok, err = pcall(function()
    spawnApi.safeTeleport(veh, veh:getPosition(), quatFromDir(veh:getDirectionVector(), veh:getDirectionVectorUp()), nil, nil, false, true)
  end)
  if not ok then log("W", logTag, "Could not set vehicle " .. vid .. " down: " .. tostring(err)) end
end

local function onUpdate(dtReal)
  dtReal = dtReal or 0
  for player, p in pairs(pending) do
    p.timer = p.timer - dtReal
    if p.timer <= 0 then
      pending[player] = nil
      if playerVehicleId(player) == p.vid then applySize(p.vid, p.value, player) end
    end
  end
  for vid, r in pairs(rebuilding) do
    r.age = r.age + dtReal
    if r.placeTimer then
      r.placeTimer = r.placeTimer - dtReal
      if r.placeTimer <= 0 then
        rebuilding[vid] = nil
        placeOnGround(vid)
        notify(r.player, "Size: " .. formatSize(r.value) .. "x")
        sendState()
      end
    elseif r.age > REBUILD_TIMEOUT then
      rebuilding[vid] = nil
      sendState()
    end
  end
end

local function onVehicleSpawned(vid)
  local r = rebuilding[vid]
  if r then r.placeTimer = PLACE_DELAY end
  if vid == playerVehicleId(0) then sendState() end
end

local function onVehicleSwitched(oldId, newId, player)
  if player == nil or player == 0 then sendState() end
end

local function onVehicleDestroyed(vid)
  rebuilding[vid] = nil
  for player, p in pairs(pending) do
    if p.vid == vid then pending[player] = nil end
  end
end

local function onExtensionLoaded()
  log("I", logTag, "Vehicle Size loaded")
end

M.formatSize = formatSize
M.setSize = setSize
M.getSize = getSize
M.setPlayerSize = setPlayerSize
M.getPlayerSize = getPlayerSize
M.stepSize = stepSize
M.nextPreset = nextPreset
M.requestState = requestState
M.scaleVehicle = scaleVehicle -- exposed for testing
M.onJbeamLoadingPhase1 = onJbeamLoadingPhase1
M.onSharedModMenuItems = onSharedModMenuItems
M.onUpdate = onUpdate
M.onVehicleSpawned = onVehicleSpawned
M.onVehicleSwitched = onVehicleSwitched
M.onVehicleDestroyed = onVehicleDestroyed
M.onExtensionLoaded = onExtensionLoaded

return M
