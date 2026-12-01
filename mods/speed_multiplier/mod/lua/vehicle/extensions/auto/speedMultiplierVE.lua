-- Speed Multiplier: vehicle side.
--
-- Files in lua/vehicle/extensions/auto/ are loaded into every vehicle. This one does nothing until the game-engine side
-- (lua/ge/extensions/speedMultiplier.lua) gives the vehicle a multiplier above 1, which it only does for the vehicle
-- the player is driving. AI traffic, parked cars and trailers stay stock.
--
-- How the boost works:
--   While you hold the throttle in a drive or reverse gear with the driven wheels on the ground, the whole vehicle is
--   pushed along its heading with thrusters.applyAccel (the game's own uniform-acceleration call), so the push does
--   not bend the body, does not depend on tyre grip and is not cut off by the rev limiter.
--
--   How hard it pushes is worked out from the vehicle's own engine power and mass, so a bus stays slower than a
--   supercar at the same setting. Aerodynamic drag grows with the square of speed, so going m times as fast takes
--   about m^3 times the power. The push tops the power at the wheels up to m^3 times the engine's rated power:
--       powerTerm = (m^3 * ratedPower * throttle - powerAtTheWheelsNow) / (mass * speed)
--       launchCap = (m - 1) * throttle * launch acceleration of the stock vehicle (at most 10 m/s^2 per 1x above 1x)
--       push      = groundContact * min(powerTerm, launchCap)
--   Measuring the power at the wheels means the push takes over when the engine hits the rev limiter in top gear,
--   so the gearing does not cap the top speed. The launch cap keeps standing starts drivable. This gives roughly
--   m times the stock top speed at moderate settings; at high settings the cap and the 1000 km/h safety limit do.

local M = {}

local min, max = math.min, math.max

local MAX_MULTIPLIER = 10
local PS_TO_WATT = 735.499            -- getTorqueData() reports power in PS (metric horsepower)
local GRAVITY = 9.81
local LAUNCH_ACCEL_MAX = 10           -- m/s^2, most extra launch push per 1x above stock
local LAUNCH_REF_SPEED = 15           -- m/s, speed used to judge how hard the stock vehicle can launch
local MIN_SPEED = 1                   -- m/s, keeps the power term finite at a standstill
local SPEED_LIMIT = 1000 / 3.6        -- m/s, no extra push above 1000 km/h (the physics gets unstable)
local SPEED_FADE = 10                 -- m/s, the push fades out over this range below the limit
local FALLBACK_POWER_TO_WEIGHT = 75   -- W/kg, used if the engine's power cannot be read
local STATUS_INTERVAL = 0.25          -- s between status updates to the UI app

local multiplier = 1
local vehicleDataRead = false
local hasEngine = false
local vehicleMass = 0                 -- kg, 0 if unknown
local powerToWeight = FALLBACK_POWER_TO_WEIGHT -- W/kg, rated engine power / mass
local launchAccel = LAUNCH_ACCEL_MAX
local groundCoef = 0
local statusTimer = 0
local lastSentState = nil

local function readVehicleData()
  vehicleDataRead = true

  local mass = 0
  local ok, stats = pcall(function() return obj:calcBeamStats() end)
  if ok and type(stats) == "table" then
    mass = tonumber(stats.total_weight) or 0
  end
  if mass <= 0 and v and v.data and v.data.nodes then
    for _, node in pairs(v.data.nodes) do
      mass = mass + (obj:getNodeMass(node.cid) or 0)
    end
  end

  local engines = {}
  if powertrain and powertrain.getDevicesByCategory then
    engines = powertrain.getDevicesByCategory("engine") or {}
  end
  hasEngine = #engines > 0

  local powerW = 0
  for _, engine in ipairs(engines) do
    local data = engine.torqueData
    if type(data) ~= "table" and engine.getTorqueData then
      local okData, result = pcall(engine.getTorqueData, engine)
      if okData then data = result end
    end
    if type(data) == "table" and tonumber(data.maxPower) then
      powerW = powerW + tonumber(data.maxPower) * PS_TO_WATT
    end
  end

  vehicleMass = mass
  if mass > 0 and powerW > 0 then
    powerToWeight = powerW / mass
  else
    powerToWeight = FALLBACK_POWER_TO_WEIGHT
  end
  launchAccel = min(LAUNCH_ACCEL_MAX, powerToWeight / LAUNCH_REF_SPEED)
end

-- share of the driven (powered) wheels that are touching something, 0..1
local function drivenWheelContact()
  if not wheels or not wheels.wheels then return 0 end
  local total, touching = 0, 0
  for _, wd in pairs(wheels.wheels) do
    if wd.isPropulsed and not wd.isBroken then
      total = total + 1
      if (wd.contactMaterialID1 or -1) >= 0 then
        touching = touching + 1
      end
    end
  end
  if total == 0 then return 0 end
  return touching / total
end

local function sendStatus(state, accel, speed)
  guihooks.trigger("SpeedMultiplierStatus", {
    state = state,
    multiplier = multiplier,
    accelG = (accel or 0) / GRAVITY,
    speed = speed or 0,
  })
end

local function isEngineOff(values)
  local running = values.engineRunning
  return running == 0 or running == false
end

local function updateGFX(dt)
  if multiplier <= 1 or dt <= 0 then return end
  if not vehicleDataRead then readVehicleData() end

  local values = electrics.values
  local throttle = min(max(values.throttle or 0, 0), 1)
  local gearIndex = values.gearIndex or 0

  -- smooth the ground contact so bumps do not make the push flicker
  local contactTarget = drivenWheelContact()
  groundCoef = groundCoef + (contactTarget - groundCoef) * min(1, dt * 12)

  local state, accel, speed = "boosting", 0, 0
  if not hasEngine then
    state = "noEngine"
  elseif isEngineOff(values) then
    state = "engineOff"
  elseif gearIndex == 0 then
    state = "neutral"
  elseif (values.brake or 0) > 0.1 or (values.parkingbrake or 0) > 0.5 then
    state = "braking"
  elseif throttle <= 0.01 then
    state = "noThrottle"
  elseif contactTarget <= 0 then
    state = "airborne"
  else
    local dir = vec3(obj:getDirectionVector())
    if gearIndex < 0 then dir = -dir end
    speed = vec3(obj:getVelocity()):dot(dir)

    if speed >= SPEED_LIMIT then
      state = "speedLimit"
    else
      local m = multiplier
      -- power the wheels deliver right now, per kg (drops to ~0 at the rev limiter)
      local ownPowerToWeight = throttle * powerToWeight
      local wheelPower = wheels and tonumber(wheels.wheelPower)
      if wheelPower and vehicleMass > 0 then
        ownPowerToWeight = max(0, wheelPower) / vehicleMass
      end
      local powerAccel = max(0, m * m * m * throttle * powerToWeight - ownPowerToWeight) / max(speed, MIN_SPEED)
      local capAccel = (m - 1) * throttle * launchAccel
      accel = groundCoef * min(powerAccel, capAccel)
      accel = accel * min(1, (SPEED_LIMIT - speed) / SPEED_FADE)
      if accel > 0 then
        thrusters.applyAccel(dir * accel, dt)
      end
    end
  end

  statusTimer = statusTimer - dt
  if statusTimer <= 0 or state ~= lastSentState then
    statusTimer = STATUS_INTERVAL
    lastSentState = state
    sendStatus(state, accel, speed)
  end
end

local function setMultiplier(value)
  value = tonumber(value) or 1
  if value ~= value then value = 1 end -- NaN
  value = min(max(value, 1), MAX_MULTIPLIER)
  local wasActive = multiplier > 1
  multiplier = value
  if multiplier > 1 and not vehicleDataRead then readVehicleData() end
  if wasActive and multiplier <= 1 then
    lastSentState = nil
    sendStatus("off", 0, 0)
  end
end

local function getMultiplier()
  return multiplier
end

local function onExtensionLoaded()
  -- ask the game-engine side whether this is the player's vehicle and what the multiplier is
  obj:queueGameEngineLua(string.format(
    "local e = rawget(_G, 'speedMultiplier') if e and e.onVehicleReady then e.onVehicleReady(%d) end", obj:getId()))
end

local function onReset()
  vehicleDataRead = false
  groundCoef = 0
end

M.onExtensionLoaded = onExtensionLoaded
M.onReset = onReset
M.updateGFX = updateGFX
M.setMultiplier = setMultiplier
M.getMultiplier = getMultiplier

return M
