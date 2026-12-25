-- Speed Multiplier, both sides, with a simple car on a straight road: luajit Tools/tests/speed.lua
local S = dofile((arg[0]:gsub('[^/\\]*$', ''))..'stubs.lua')
local check, near = S.check, S.near
local FILE = 'settings/speedMultiplier.json'

------------------------------------------------------------------ game side
S.files[FILE] = {multiplier = 3, players = {['0'] = 3, ['1'] = 2}} -- written by version 1
local a, b = S.vehicle(1), S.vehicle(2)
S.seats[0], S.seats[1] = 1, 2
local ge = S.load('speedMultiplier', 'Speed Multiplier/mod/lua/ge/extensions/speedMultiplier.lua')
near(ge.getPlayerMultiplier(0), 3, 'old settings'); near(ge.getPlayerMultiplier(1), 2, 'old settings')
check(ge.getOptions(0).brakes and ge.getOptions(0).mode == 'always')
check(#a.commands == 1 and a.commands[1]:find('multiplier = 3.00, active = true'), a.commands[1])
S.run(5); check(#a.commands == 1, 'nothing is sent while nothing changes')
S.seats[0] = nil; S.run(.5); check(a.commands[2]:find('configure%(nil%)'), 'an empty car goes back to stock')
S.seats[0] = 1; S.run(.5); check(#a.commands == 3)
ge.setOption('mode', 'hold', 0); check(a.commands[4]:find('active = false'))
ge.onBoostButton(0, 1); check(a.commands[5]:find('active = true')); ge.onBoostButton(0, 0); check(a.commands[6]:find('active = false'))
check(ge.setOption('brakes', false, 0) and ge.getOptions(0).brakes == false and not ge.setOption('brakes', 'yes', 0))
check(not ge.setOption('nonsense', 1, 0) and ge.setOption('topSpeed', 9999, 0) and ge.getOptions(0).topSpeed == 1000)
ge.toggle(0); near(ge.getMultiplier(), 1, 'off'); ge.toggle(0); near(ge.getMultiplier(), 3, 'on again')
ge.setMultiplier(0/0); near(ge.getMultiplier(), 1, 'not a number')
ge.setMultiplier(7); S.run(2); near(S.files[FILE].players['0'].multiplier, 7, 'saved')
check(S.files[FILE].players['0'].mode == 'hold' and S.files[FILE].players['0'].brakes == false and #b.commands == 1)
ge.onExtensionLoaded(); near(ge.getMultiplier(), 7, 'read back'); check(ge.getOptions(0).brakes == false)

------------------------------------------------------------------ vehicle side
local car
local function newCar(power, mass, top)
  car = {v = 0, vz = 0, power = power*735.499, mass = mass, x = 0, extra = vec3(0, 0, 0), top = top/3.6}
  car.drag = car.power/car.top^3
  obj = {calcBeamStats = function() return {total_weight = mass} end, getDirectionVector = function() return vec3(0, -1, 0) end,
    getDirectionVectorUp = function() return vec3(0, 0, 1) end, getVelocity = function() return vec3(0, -car.v, 0) end,
    queueGameEngineLua = function() end, getId = function() return 1 end}
  powertrain = {getDevicesByCategory = function() return {{torqueData = {maxPower = power}}} end}
  wheels = {wheels = {}, wheelPower = 0}
  for i = 1, 4 do wheels.wheels[i] = {isPropulsed = i > 2, contactMaterialID1 = 1} end
  electrics = {values = {throttle = 0, brake = 0, gearIndex = 1, engineRunning = 1}}
  thrusters = {applyAccel = function(a) car.extra = a end}
  return dofile(S.root..'Speed Multiplier/mod/lua/vehicle/extensions/auto/speedMultiplierVE.lua')
end
local dt = 1/60
local function drive(ve, seconds)
  for _ = 1, seconds/dt do
    local v = electrics.values
    car.extra = vec3(0, 0, 0)
    local own = v.throttle*car.power*(car.v < car.top*1.05 and 1 or 0)
    wheels.wheelPower = own
    ve.updateGFX(dt)
    local accel = math.min(own/car.mass/math.max(car.v, 1), 6)-car.drag*car.v^2/car.mass-(v.brake or 0)*8
    car.accel = accel-car.extra.y
    car.v = math.max(0, car.v+car.accel*dt)
  end
end
local function topSpeed(power, mass, top, options)
  local ve = newCar(power, mass, top)
  ve.configure(options); electrics.values.throttle = 1; drive(ve, 240)
  return car.v*3.6, ve
end
near(topSpeed(204, 1500, 250, nil), 250, 'stock stays stock', .02)
check(car.extra.y == 0 and car.extra.z == 0)
near(topSpeed(204, 1500, 250, {multiplier = 2}), 515, '2x sedan', .05)
near(topSpeed(300, 14000, 110, {multiplier = 3}), 318, '3x bus', .07)
check(topSpeed(600, 1400, 340, {multiplier = 10}) <= 1001, 'safety limit')
near(topSpeed(204, 1500, 250, {multiplier = 3, topSpeed = 400}), 400, 'own limit', .03)
near(topSpeed(204, 1500, 250, {multiplier = 5, active = false}), 250, 'boost button up', .02)

-- pulls away without a kick
local ve = newCar(204, 1500, 250); ve.configure({multiplier = 10}); electrics.values.throttle = 1
local last, jump = 0, 0
for _ = 1, 120 do drive(ve, dt); local push = -car.extra.y; jump = math.max(jump, push-last); last = push end
check(jump <= 25*dt+1e-6 and last > 5, 'push rises by '..jump)

-- brakes: shorter stop, no push backwards at the end, off when switched off
local function stop(options)
  local car_ve = newCar(204, 1500, 250); car_ve.configure(options); car.v = 60; electrics.values.brake = 1
  local distance, lowest = 0, 0
  for _ = 1, 1200 do drive(car_ve, dt); distance = distance+car.v*dt; lowest = math.min(lowest, -car.extra.y); if car.v < .01 then break end end
  return distance, lowest
end
local assisted, plain = stop({multiplier = 3}), stop({multiplier = 3, brakes = false})
check(assisted < plain*.6, 'braking distance '..assisted..' / '..plain)
electrics.values.brake = 1; car.v = 0; drive(ve, .5); check(car.v == 0)

-- grip: presses down at speed only, never in the air
local function down(v, contact, options)
  local x = newCar(204, 1500, 250); x.configure(options or {multiplier = 3}); car.v = v
  for _, w in pairs(wheels.wheels) do w.contactMaterialID1 = contact and 1 or -1 end
  drive(x, dt); return -car.extra.z
end
check(down(20, true) == 0 and down(60, true) > .3 and down(200, true) <= .7*9.81+1e-6 and down(120, false) == 0)
check(down(120, true, {multiplier = 3, grip = false}) == 0 and down(120, true, {multiplier = 1}) == 0)
S.done('Speed Multiplier')
