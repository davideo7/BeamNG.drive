-- Vehicle Size: luajit Tools/tests/size.lua
local S = dofile((arg[0]:gsub('[^/\\]*$', ''))..'stubs.lua')
local check, near = S.check, S.near
local ge = S.load('vehicleSize', 'Vehicle Size/mod/lua/ge/extensions/vehicleSize.lua')

local function truck()
  return {
    options = {},
    nodes = {{pos = vec3(1, 2, 3), nodeWeight = 10, couplerRadius = .1, couplerStartRadius = .2, couplerStrength = 40000}, {pos = vec3(0, 0, 1), nodeWeight = 5, couplerStrength = math.huge}},
    beams = {{beamSpring = 1000000, beamDamp = 100, beamDeform = 20000, beamStrength = 50000, beamLimitSpring = 7}, {beamStrength = 3.4e38, surface = .02, pressurePSI = 80}},
    pressureWheels = {{radius = .3, tireWidth = .2, pressurePSI = 30, brakeTorque = 2000, nodeWeight = .5, hubNodeWeight = .6, loadSensitivitySlope = .0002, wheelSideBeamSpring = 10000, wheelTreadBeamDeform = 900}},
    torsionbars = {{spring = 100, damp = 10, deform = 50, strength = 90}},
    triangles = {{}}, flexbodies = {{pos = {x = 0, y = 1, z = 2}}}, props = {{baseTranslation = {x = 1, y = 0, z = 0}}},
    powertrain = {{type = 'shaft', name = 'wheelaxle', connectedWheel = 'RR', gearRatio = 1}},
  }
end
local function frequency(t) return math.sqrt(t.beams[1].beamSpring/t.nodes[1].nodeWeight) end
local stock = truck()
for _, s in ipairs({.5, 1.5, 3, 5}) do
  local light, heavy = truck(), truck()
  ge.scaleVehicle(light, s); ge.scaleVehicle(heavy, s, s)
  near(light.nodes[1].pos.z, 3*s, 'position'); near(light.nodes[1].nodeWeight, 10, 'stock weight'); near(light.beams[1].beamDeform, 20000, 'stock strength')
  near(light.nodes[1].couplerStartRadius, .2*s, 'coupler reach')
  near(heavy.nodes[1].nodeWeight, 10*s, 'weight'); near(heavy.options.nodeWeight, 25*s, 'default weight'); near(heavy.options.beamDeform, 220000*s, 'default strength')
  -- same sag relative to its size, same frequencies, same damping ratio: as stable as the light one
  near(frequency(heavy), frequency(light), 'frequency'); near(heavy.beams[1].beamDamp/heavy.nodes[1].nodeWeight, light.beams[1].beamDamp/10, 'damping')
  near(heavy.beams[1].beamDeform/heavy.nodes[1].nodeWeight, stock.beams[1].beamDeform/10, 'strength per weight')
  near(heavy.pressureWheels[1].pressurePSI*s*s/s, 30, 'tyre carries the weight'); near(heavy.pressureWheels[1].loadSensitivitySlope*s, .0002, 'same grip')
  near(heavy.pressureWheels[1].brakeTorque, 2000*s*s, 'brakes'); near(heavy.pressureWheels[1].wheelTreadBeamDeform, 900*s, 'wheel strength')
  near(heavy.pressureWheels[1].hubNodeWeight, .6*s, 'wheel weight'); near(heavy.beams[2].surface, .02*s, 'air spring')
  check(heavy.beams[2].beamStrength == 3.4e38 and heavy.nodes[2].couplerStrength == math.huge, 'unbreakable stays unbreakable')
  near(heavy.torsionbars[1].spring, 100*s*s, 'torsion bar'); near(heavy.powertrain[1].gearRatio, s, 'gearing')
end
-- the hook only touches vehicles with a size
local t = truck(); ge.onJbeamLoadingPhase1(0, 1, t, nil, {}); near(t.nodes[1].pos.z, 3, 'stock untouched')
t = truck(); ge.onJbeamLoadingPhase1(0, 1, t, nil, {vehicleSizeScale = 2, vehicleSizeWeight = 'heavy'}); near(t.nodes[1].nodeWeight, 20, 'heavy by config')

-- playing
local mine = S.vehicle(1, {paint = 'red'}); S.vehicle(2); S.vehicle(3).model = 'unicycle'
S.seats[0] = 1
ge.setSize(2); S.run(1)
check(mine.config.vehicleSizeScale == 2 and mine.config.paint == 'red' and mine.respawns == 1 and S.teleports[1] == 1)
ge.stepSize(0, 1); ge.stepSize(0, 1); S.run(.5); check(mine.respawns == 1); S.run(1)
check(mine.config.vehicleSizeScale == 3 and mine.respawns == 2, 'several presses, one rebuild')
ge.setWeight('heavy', 0); S.run(2); check(mine.config.vehicleSizeWeight == 'heavy' and mine.respawns == 3)
ge.setSize(1); S.run(1); check(mine.config.vehicleSizeScale == nil and mine.config.vehicleSizeWeight == nil and mine.respawns == 4)
ge.setSize(1); S.run(1); check(mine.respawns == 4, 'nothing to do')

-- keep: the next vehicle of the player, and only that one
ge.setSize(2.5); S.run(1); ge.setKeep(true, 0)
local newer, other = S.vehicle(5), S.vehicle(6)
S.seats[0] = 5
extensions.hook('onVehicleSpawned', 5); extensions.hook('onVehicleSpawned', 6); S.run(2)
check(newer.config.vehicleSizeScale == 2.5 and newer.respawns == 1 and other.respawns == nil)
S.run(3); check(newer.respawns == 1, 'no loop')
ge.setSize(1); S.run(1); newer:respawn(newer.config); S.run(2); check(newer.config.vehicleSizeScale == nil, 'normal size stays normal')
ge.setKeep(false, 0)

-- everyone, one after the other
ge.setSize(1.5); S.run(1)
check(ge.resizeAll(0) == 3) -- not the walking character, not the one that has the size
S.run(1/60); local started = 0
for _, id in ipairs({1, 2, 6}) do if S.vehicles[id].config.vehicleSizeScale == 1.5 then started = started+1 end end
check(started == 1, 'one at a time'); S.run(3)
for _, id in ipairs({1, 2, 5, 6}) do check(S.vehicles[id].config.vehicleSizeScale == 1.5, 'vehicle '..id) end
check(S.vehicles[3].respawns == nil and S.vehicles[2].autoEnterVehicle == 'false')
ge.onExtensionLoaded(); check(S.events.VehicleSizeState.waiting == 0)
S.done('Vehicle Size')
