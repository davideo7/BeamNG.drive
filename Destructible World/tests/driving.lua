-- Run from the Destructible World folder with luajit tests/driving.lua.
local S = dofile('tests/sim.lua')
S.load()
local failures = 0
local function check(ok, msg) print((ok and '  pass  ' or '  FAIL  ')..msg); if not ok then failures = failures+1 end end
local function scene(name) print(name); S.reset() end
local function hit(kind, kmh, heading, gap, seconds, fps, x)
  local v = S.vehicle(kind)
  S.aim(v, kmh, gap or 12, heading, x)
  S.run(seconds or 2, fps)
  return v
end

for _, fps in ipairs({ 25, 60, 144 }) do
  for _, kmh in ipairs({ 40, 60, 100, 160 }) do
    for _, x in ipairs({ -.6, 0, .07 }) do
      scene(string.format('car through picket fence: %d km/h, %d fps, offset %.2f', kmh, fps, x))
      local f = S.static('wood_picket_fence.dae', 0, 0, 0, 0, 0, 0, S.picket(3)); S.start()
      local v = hit(S.car, kmh, 90, 12, 3, fps, x)
      check(S.broken(f) and S.speed(v) > v.v0*.85, string.format('breaks, keeps speed (%.1f -> %.1f m/s, %.0f ms contact)', v.v0, S.speed(v), v.contact*1000))
    end
  end
end

scene('car into 9 m utility pole at 60 km/h')
local o = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9); S.start()
local v = hit(S.car, 60)
check(S.broken(o) and v.contact > .005 and S.speed(v) > 2 and S.speed(v) < v.v0*.9, string.format('real crash then snap (%.1f -> %.1f)', v.v0, S.speed(v)))

scene('car into 9 m utility pole at 20 km/h')
o = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9); S.start()
v = hit(S.car, 20, 90, 6, 3)
check(not S.broken(o) and S.speed(v) < .5, 'pole holds')

for _, heading in ipairs({ 0, 90, 180 }) do
  for _, kmh in ipairs({ 50, 80 }) do
    scene(string.format('street light with 3 m arm, heading %d, %d km/h', heading, kmh))
    o = S.static('street_light_a.dae', 0, 0, 0, 0, 0, 0, S.streetlight(7, 3)); S.start()
    v = hit(S.car, kmh, heading)
    check(S.broken(o) and S.speed(v) > 1, string.format('post breaks (%.1f -> %.1f)', v.v0, S.speed(v)))
  end
end

scene('traffic signal with 8 m mast arm, driving in under the arm')
o = S.static('traffic_light_mast.dae', 0, 0, 0, 0, 0, 0, S.streetlight(6.5, 8)); S.start()
v = hit(S.pickup, 80, 180)
check(S.broken(o), 'post breaks')

scene('driving underneath a mast arm')
o = S.static('traffic_light_mast.dae', 0, 0, 0, 0, 0, 0, S.streetlight(6.5, 8)); S.start()
v = hit(S.car, 60, 90, 12, 2, 60, 4)
check(not S.broken(o) and v.contact == 0, 'arm stays')

scene('car into 8 m pine at 60 km/h')
o = S.tree('pine_small.dae', 0, 0, 8); S.start()
v = hit(S.car, 60)
check(S.broken(o) and v.contact > .003 and S.speed(v) > 3, string.format('trunk snaps (%.1f -> %.1f)', v.v0, S.speed(v)))

scene('car into 25 m oak at 60 km/h')
o = S.tree('oak_large.dae', 0, 0, 25); S.start()
v = hit(S.car, 60)
check(not S.broken(o) and S.speed(v) < .5, 'big tree holds')

scene('glancing guardrail run at 100 km/h, 12 degrees')
local rails = {}
for i = -5, 5 do rails[#rails+1] = S.static('guardrail_4m.dae', i*4, 0, 4, .3, .8) end
S.start()
v = hit(S.car, 100, 12, 6)
local any = false
for _, r in ipairs(rails) do any = any or S.broken(r) end
check(not any and S.speed(v) > v.v0*.85, 'redirects, nothing breaks')

scene('pickup head-on into guardrail at 90 km/h')
o = S.static('guardrail_4m.dae', 0, 0, 4, .3, .8); S.start()
v = hit(S.pickup, 90)
check(S.broken(o), 'segment yields')

scene('house')
o = S.static('house_01.dae', 0, 0, 10, 10, 6); S.start()
v = hit(S.car, 80); check(not S.broken(o), 'survives a car')
S.vehicles = {}
v = hit(S.semi, 80, 90, 20, 3); check(S.broken(o), 'loaded semi demolishes it')

scene('tank into house at 40 km/h')
o = S.static('house_01.dae', 0, 0, 10, 10, 6); S.start()
v = hit(S.tank, 40, 90, 12, 3); check(S.broken(o), 'demolished')

scene('boulder')
o = S.static('boulder_small.dae', 0, 0, 2, 2, 1.5); S.start()
v = hit(S.car, 100); check(not S.broken(o), 'stops a car')
S.vehicles = {}
v = hit(S.tank, 50); check(S.broken(o), 'tank smashes it')

scene('tank rams a large unnamed building')
o = S.static('unnamed_block.dae', 0, 0, 20, 11, 8.5); S.start()
v = S.vehicle(S.tank)
local rams = 0
while rams < 15 and not S.broken(o) do rams = rams+1; S.aim(v, 60, 10); S.run(2) end
check(S.broken(o), 'levelled after '..rams..' rams')

scene('repeated weak hits wear a lamp post down')
o = S.static('lamp_post.dae', 0, 0, .25, .25, 6); S.start()
v = S.vehicle(S.car)
rams = 0
while rams < 15 and not S.broken(o) do rams = rams+1; S.aim(v, 18, 5); S.run(3) end
check(S.broken(o) and rams > 1, 'broke on hit '..rams)

scene('gas station canopy')
o = S.static('gas_station_canopy.dae', 0, 0, 0, 0, 0, 0, { { -5, 0, 0, .5, .5, 5 }, { 5, 0, 0, .5, .5, 5 }, { 0, 0, 5, 14, 9, .8 } }); S.start()
v = hit(S.car, 60); check(not S.broken(o) and v.contact == 0, 'driving through leaves it alone')

scene('repair')
o = S.static('wood_picket_fence.dae', 0, 0, 0, 0, 0, 0, S.picket(3))
local t = S.tree('pine_small.dae', 0, 14, 8); S.start()
v = hit(S.semi, 90, 90, 12, 4)
check(S.broken(o) and S.broken(t), 'fence and tree broken')
S.mod.resetWorld()
check(not o.hidden and o.fields.collisionType == 'Collision Mesh' and o.pos.z == 0 and not t.removed, 'both restored')
local left = 0
for _, c in ipairs(S.created) do if not c.deleted then left = left+1 end end
check(left == 0, 'no debris left behind')

print(failures == 0 and '\nAll driving scenarios passed.' or '\n'..failures..' failed')
os.exit(failures == 0 and 0 or 1)
