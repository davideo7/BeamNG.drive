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
--   The push builds up over a moment, so it does not kick.
--
-- Two helpers keep the extra speed drivable. Each can be switched off:
--   * Stronger brakes: while the brake pedal is down and wheels touch the ground, the vehicle is slowed as a whole by up
--     to 4 m/s^2 per 1x above stock (at most 14), on top of what its own brakes do.
--   * High-speed grip: from 110 km/h up, the vehicle is pressed onto the road, like the downforce of a wing. It grows
--     with the square of the speed to at most 0.7 g, and needs most of the wheels on the ground.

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
local CRUISE_CAP = 6                  -- m/s^2, the launch cap may grow up to this with speed
local PUSH_RISE = 25                  -- m/s^3, how fast the push builds up
local BRAKE_PER_X, BRAKE_MAX = 4, 14  -- m/s^2
local BRAKE_FADE = 8                  -- m/s, the extra braking fades out below this, so the vehicle stops without a jerk
local GRIP_FROM, GRIP_FULL = 30, 110  -- m/s, where the downforce starts and where it reaches its maximum
local GRIP_MAX = 0.7 * GRAVITY        -- m/s^2
local UP = vec3(0, 0, 1)

local multiplier = 1
local active = true                   -- false while "hold to boost" is chosen and the button is up
local topSpeed = SPEED_LIMIT          -- m/s, the player's own limit
local brakeAssist, gripAssist = true, true
local push = 0                        -- m/s^2, what is applied right now
local fastest = 0                     -- m/s, since the boost was switched on or the vehicle was reset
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

-- share of the driven wheels, and of all wheels, that are touching something, 0..1
local function wheelContact()
  if not wheels or not wheels.wheels then return 0, 0 end
  local driven, drivenTouching, all, allTouching = 0, 0, 0, 0
  for _, wd in pairs(wheels.wheels) do
    if not wd.isBroken then
      local touching = (wd.contactMaterialID1 or -1) >= 0 and 1 or 0
      all, allTouching = all + 1, allTouching + touching
      if wd.isPropulsed then driven, drivenTouching = driven + 1, drivenTouching + touching end
    end
  end
  return driven > 0 and drivenTouching / driven or 0, all > 0 and allTouching / all or 0
end

local function sendStatus(state, accel, speed)
  guihooks.trigger("SpeedMultiplierStatus", {
    state = state,
    multiplier = multiplier,
    accelG = (accel or 0) / GRAVITY,
    speed = speed or 0,
    fastest = fastest,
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
  local brake = min(max(values.brake or 0, 0), 1)
  local gearIndex = values.gearIndex or 0
  local velocity = vec3(obj:getVelocity())
  local travel = velocity:length()
  if travel > fastest then fastest = travel end

  -- smooth the ground contact so bumps do not make the push flicker
  local contactTarget, wheelsDown = wheelContact()
  groundCoef = groundCoef + (contactTarget - groundCoef) * min(1, dt * 12)

  local state, target, dir = "boosting", 0, nil
  if not hasEngine then
    state = "noEngine"
  elseif isEngineOff(values) then
    state = "engineOff"
  elseif brake > 0.1 or (values.parkingbrake or 0) > 0.5 then
    state = "braking"
  elseif gearIndex == 0 then
    state = "neutral"
  elseif not active then
    state = "waitButton"
  elseif throttle <= 0.01 then
    state = "noThrottle"
  elseif contactTarget <= 0 then
    state = "airborne"
  else
    dir = vec3(obj:getDirectionVector())
    if gearIndex < 0 then dir = -dir end
    local speed = velocity:dot(dir)
    if speed >= topSpeed then
      state = topSpeed < SPEED_LIMIT and "ownLimit" or "speedLimit"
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
      -- once a heavy vehicle rolls, the launch cap must not hold it below its multiplied top speed
      capAccel = max(capAccel, min(CRUISE_CAP * throttle, capAccel * speed / LAUNCH_REF_SPEED))
      target = groundCoef * min(powerAccel, capAccel)
      target = target * min(1, (topSpeed - speed) / SPEED_FADE)
    end
  end
  -- builds up gently, and stops at once
  push = min(target, push + PUSH_RISE * dt)

  local x, y, z = 0, 0, 0
  if push > 0 then x, y, z = dir.x * push, dir.y * push, dir.z * push end

  if brakeAssist and brake > 0.1 and wheelsDown > 0 and travel > 0.5 then
    local decel = brake * wheelsDown * min(BRAKE_MAX, (multiplier - 1) * BRAKE_PER_X) * min(1, travel / BRAKE_FADE)
    -- along the road only: it must not hold a falling vehicle up
    local k = min(decel, travel / dt) / travel
    x, y = x - velocity.x * k, y - velocity.y * k
  end

  if gripAssist and travel > GRIP_FROM and wheelsDown >= 0.5 then
    local up = vec3(obj:getDirectionVectorUp())
    if up:dot(UP) > 0.3 then
      local share = min(1, (travel - GRIP_FROM) / (GRIP_FULL - GRIP_FROM))
      local down = GRIP_MAX * share * share * wheelsDown
      x, y, z = x - up.x * down, y - up.y * down, z - up.z * down
    end
  end

  if x ~= 0 or y ~= 0 or z ~= 0 then thrusters.applyAccel(vec3(x, y, z), dt) end

  statusTimer = statusTimer - dt
  if statusTimer <= 0 or state ~= lastSentState then
    statusTimer = STATUS_INTERVAL
    lastSentState = state
    sendStatus(state, push, travel)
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
    lastSentState, push, fastest = nil, 0, 0
    sendStatus("off", 0, 0)
  end
end

-- everything at once: {multiplier, active, topSpeed (km/h, 0 = none), brakes, grip}, or nil for stock
local function configure(params)
  params = type(params) == "table" and params or {}
  active = params.active ~= false
  brakeAssist, gripAssist = params.brakes ~= false, params.grip ~= false
  local limit = tonumber(params.topSpeed) or 0
  topSpeed = limit > 0 and min(SPEED_LIMIT, limit / 3.6) or SPEED_LIMIT
  setMultiplier(params.multiplier)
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
  groundCoef, push, fastest = 0, 0, 0
end

M.onExtensionLoaded = onExtensionLoaded
M.onReset = onReset
M.updateGFX = updateGFX
M.setMultiplier = setMultiplier
M.configure = configure
M.getMultiplier = getMultiplier

return M
