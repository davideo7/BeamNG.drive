-- Fillable Trunk, both sides: luajit Tools/tests/trunk.lua
local S = dofile((arg[0]:gsub('[^/\\]*$', ''))..'stubs.lua')
local check, near = S.check, S.near
local car = S.vehicle(1)
S.seats[0] = 1
local ge = S.load('fillableTrunk', 'Fillable Trunk/mod/lua/ge/extensions/fillableTrunk.lua')

-- the vehicle side in its own world, wired to the game side
local nodes, mass, velocity = {}, {}, vec3(0, 0, 0)
local env = setmetatable({}, {__index = _G}); env._G = env
local id = 0
local function node(x, y, z, group) nodes[id] = {cid = id, pos = vec3(x, y, z), nodeWeight = 10, cargoGroup = group}; mass[id] = 10; id = id+1 end
for y = -2, 2 do for _, x in ipairs({-.8, .8}) do for _, z in ipairs({.4, .9}) do node(x, y, z, y >= 1 and 'bed' or nil) end end end
env.v = {data = {nodes = nodes, refNodes = {[0] = {ref = 8, back = 12, left = 10, up = 9}}, cargoStorage = {{groupId = 'bed', cargoTypes = {'parcel'}}}}}
env.wheels = {wheels = {}}
env.sounds, env.electrics = nil, {values = {}}
env.thrusters = {applyAccel = function() end}
local function toGE(code) assert(loadstring(code))() end
env.obj = {queueGameEngineLua = function(_, code) toGE(code) end, getId = function() return 1 end, getNodeMass = function(_, c) return mass[c] end,
  setNodeMass = function(_, c, m) mass[c] = m end, calcBeamStats = function() return {total_weight = 1500} end,
  getPosition = function() return vec3(0, 0, 0) end, getNodePosition = function(_, c) return nodes[c].pos end,
  getDirectionVector = function() return vec3(0, -1, 0) end, getDirectionVectorUp = function() return vec3(0, 0, 1) end,
  getVelocity = function() return vec3(velocity) end, addParticleByNodesRelative = function() end}
local ve = setfenv(assert(loadfile(S.root..'Fillable Trunk/mod/lua/vehicle/extensions/auto/fillableTrunkVE.lua')), env)()
env.fillableTrunkVE = ve
function car:queueLuaCommand(code) setfenv(assert(loadstring(code)), env)() end
local function run(seconds, accel)
  for _ = 1, seconds*60 do velocity = velocity+(accel or vec3(0, 0, 0))/60; ve.updateGFX(1/60); S.run(1/60) end
end
local function total() local sum = 0 for _, m in pairs(mass) do sum = sum+m end return sum end
local function cargo() return ge.getPlayerCargo(0) end
local empty = total()

ge.setMaterial('sand'); ge.setFill(.5); run(4)
check(cargo().mass > 50); near(total()-empty, cargo().mass, 'weight in the car', .02)
check(S.spheres > 0, 'the load is drawn in the bed')
S.spheres = 0; ge.setOption('showLoad', false); run(.1); check(S.spheres == 0); ge.setOption('showLoad', true)
check(S.files['settings/fillableTrunk.json'].showLoad == true)
ge.setFill(0); run(4); near(total(), empty, 'empty again')

-- every material can be carried and dumped, and dumping empties the trunk
for _, m in ipairs(ge.MATERIALS) do
  ge.setMaterial(m.id); ge.setFill(1); run(1); check(cargo().material == m.id and cargo().mass > 0, m.id)
  check(ge.dump() and cargo().fill == 0 and ge.getParticleCount() > 0, m.id)
  run(.2)
end
check(ge.getParticleCount() <= 700)
-- balls come to rest and then need no more rays; all are gone in the end
ge.clearSpills(); ge.setMaterial('rocks'); ge.setFill(1); ge.dump(); run(8); S.rays = 0; run(2)
check(S.rays == 0 and ge.getParticleCount() == 45, 'resting balls cost no rays: '..S.rays)
run(50); check(ge.getParticleCount() == 0)

-- tailgate: opens once for its two latches, then trickles while accelerating, and stops when shut
ge.setMaterial('tennisBalls'); ge.setFill(1); run(1)
S.messages = {}
ve.onCouplerDetached(16, 1, 18); local after = cargo().fill
near(after, .3, 'opens'); ve.onCouplerDetached(17, 1, 19); near(cargo().fill, after, 'one gate, one spill')
check(S.events.FillableTrunkState.open == true)
run(2); near(cargo().fill, after, 'stays put while cruising')
run(2, vec3(0, -4, 0)); check(cargo().fill < after-.1, 'trickles out: '..cargo().fill)
ve.onCouplerAttached(16, 1, 18); ve.onCouplerAttached(17, 1, 19); check(S.events.FillableTrunkState.open == false)
local shut = cargo().fill; run(2, vec3(0, -4, 0)); near(cargo().fill, shut, 'shut')
ve.onCouplerDetached(0, 1, 2); near(cargo().fill, shut, 'the bonnet is not the trunk')
ve.onCouplerDetached(16, 7, 18); near(cargo().fill, shut, 'a trailer coming off is not the trunk')
check(ge.refill() and cargo().fill == 1 and not ge.refill())

-- strapped down: nothing falls out
ge.setOption('secured', true); ve.onCouplerDetached(16, 1, 18); run(2, vec3(0, -4, 0)); near(cargo().fill, 1, 'strapped')
ge.setOption('secured', false)

-- reset brings spilled loads back, but not what was dumped on purpose
ve.onReset(); extensions.hook('onVehicleResetted', 1); velocity = vec3(0, 0, 0); run(1)
ve.onCouplerDetached(16, 1, 18); check(cargo().fill < 1); ve.onReset(); extensions.hook('onVehicleResetted', 1); near(cargo().fill, 1, 'refilled')
ge.dump(); extensions.hook('onVehicleResetted', 1); check(cargo().fill == 0); ge.refill(); check(cargo().fill == 1)
ge.setFill(0)

-- gunpowder goes off in a crash, not over a bump
ge.setMaterial('gunpowder'); ge.setFill(1); velocity = vec3(0, -20, 0); run(3); velocity.z = 2; run(.5); check(cargo().fill == 1)
velocity = vec3(0, -20, 0); run(1); velocity = vec3(0, 0, 0); run(.2); check(cargo().fill == 0, 'boom')

-- cost of a full mess
ge.clearSpills()
for _ = 1, 3 do ge.setMaterial('orbeez'); ge.setFill(1); ge.dump() end
collectgarbage(); collectgarbage('stop')
local memory, start = collectgarbage('count'), os.clock()
for _ = 1, 300 do ge.onUpdate(1/60, 1/60) end
print(string.format('  %d balls: %.3f ms and %.1f kB per frame', ge.getParticleCount(), (os.clock()-start)/300*1000, (collectgarbage('count')-memory)/300))
collectgarbage('restart')
extensions.hook('onClientEndMission'); check(ge.getParticleCount() == 0)
S.done('Fillable Trunk')
