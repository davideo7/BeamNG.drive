-- Run from the Destructible World folder with luajit tests/impacts.lua.
-- Pass another destructibleWorld.lua to compare: luajit tests/impacts.lua old.lua
local S = dofile('tests/sim.lua')
local mod = S.load(arg and arg[1])
local failures, checks = 0, 0
local function check(ok, msg)
  checks = checks+1
  if not ok then failures = failures+1 end
  print((ok and '  pass  ' or '  FAIL  ')..msg)
end
local function scene(name) print(name); S.reset(); S.ground = 0 end
local function hit(kind, kmh, heading, gap, seconds, fps, x, y, each)
  local v = S.vehicle(kind)
  S.aim(v, kmh, gap or 12, heading, x, y)
  S.run(seconds or 2, fps, each and function(dt) each(v, dt) end)
  return v
end
local function brake(g) return function(v, dt)
  local s = S.speed(v)
  v.vel = s > g*9.81*dt and v.vel*(1-g*9.81*dt/s) or S.vec()
end end
local function untouched(o)
  if S.broken(o) then return false end
  for _, r in ipairs(mod._test.state().damaged or {}) do if (r.obj == o or r.item == o) and r.damage > 0 then return false end end
  return true
end
local function summary(v) return string.format('(%.1f -> %.1f m/s, %.0f ms contact)', v.v0, S.speed(v), v.contact*1000) end
local RATES = { 20, 30, 60, 144 }

-------------------------------------------------------------------- objects with open space in their box
local canopy = { { -5, 0, 0, .5, .5, 5 }, { 5, 0, 0, .5, .5, 5 }, { 0, 0, 5, 14, 9, .8 } }
local garage = { { -4, 0, 0, .2, 8, 3 }, { 4, 0, 0, .2, 8, 3 }, { 0, 4, 0, 8, .2, 3 }, { 0, 0, 3, 8.2, 8.2, .2 } }

for _, fps in ipairs(RATES) do
  scene('street light struck along its arm, '..fps..' fps')
  local o = S.static('street_light_a.dae', 0, 0, 0, 0, 0, 0, S.streetlight(7, 3)); S.start()
  local v = hit(S.car, 60, 180, 12, 2, fps)
  check(S.broken(o) and v.contact > 0, 'post breaks '..summary(v))
  scene('signal mast struck slowly along its arm, '..fps..' fps')
  o = S.static('traffic_light_mast.dae', 0, 0, 0, 0, 0, 0, S.streetlight(6.5, 8)); S.start()
  v = hit(S.car, 15, 180, 12, 5, fps)
  check(not S.broken(o) and S.speed(v) < .5, 'post holds')
  for _, name in ipairs({ 'hard braking', 'landing from a jump' }) do
    scene(name..' under a mast arm and a canopy, '..fps..' fps')
    local each = name == 'hard braking' and brake(1.3) or function(car)
      car.air = (car.air or 9)-1/fps*9.81
      if car.pos.z > 0 or not car.fell then
        car.vel.z = car.fell and car.air or 0
        if car.pos.y > -3 or car.fell then car.fell = true end
        if not car.fell then car.pos.z, car.air = 2, 0 end
        if car.fell and car.pos.z <= .05 and car.air < 0 then car.vel = S.vec(0, car.vel.y*.93, 0); car.air = 0; car.pos.z = 0; car.landed = true end
      end
    end
    o = S.static('traffic_light_mast.dae', 0, 0, 0, 0, 0, 0, S.streetlight(6.5, 8))
    local c = S.static('gas_station_canopy.dae', 0, 0, 0, 0, 0, 0, canopy); S.start()
    c.pos = S.vec(3, 0, 0); S.start()
    v = hit(S.car, 60, 90, 8, 2, fps, 3, 0, each)
    check(untouched(o) and untouched(c) and v.contact == 0, 'nothing is damaged')
  end
  scene('concrete block under a canopy, '..fps..' fps')
  o = S.static('gas_station_canopy.dae', 0, 0, 0, 0, 0, 0, canopy)
  S.static('jersey_barrier.dae', 0, 0, 3, .6, .9); S.start()
  v = hit(S.pickup, 90, 90, 12, 2, fps)
  check(untouched(o) and v.contact > 0, 'canopy is not blamed for the block')
  scene('canopy post struck by a tank, '..fps..' fps')
  o = S.static('gas_station_canopy.dae', 0, 0, 0, 0, 0, 0, canopy); S.start()
  v = hit(S.tank, 60, 90, 12, 2, fps, 5)
  check(S.broken(o), 'canopy comes down')
end

scene('spawned inside a garage')
local o = S.static('garage_01.dae', 0, 0, 0, 0, 0, 0, garage); S.start()
local v = S.vehicle(S.car); S.aim(v, 0, 0, 270, 0, -2.5); S.run(.5)
v.vel = v.dir*6; S.run(2)
check(untouched(o) and v.contact == 0, 'driving out leaves it standing')
v = S.vehicle(S.semi); S.aim(v, 90, 10, 90, 0, 3.9); S.run(2)
check(S.broken(o), 'a semi through the back wall levels it')

scene('other car stops us beside a lamp post')
o = S.static('lamp_post.dae', 0, 0, .25, .25, 6); S.start()
v = hit(S.car, 60, 90, 6, 1, 60, 0, 0, function(car) if car.pos.y > -2.7 then car.vel = S.vec() end end)
check(untouched(o) and v.contact == 0, 'post is not blamed')

-------------------------------------------------------------------- several objects in reach
for _, fps in ipairs({ 25, 60, 144 }) do
  scene('fence and tree right behind a concrete wall, '..fps..' fps')
  S.static('concrete_wall.dae', 0, 0, 8, .3, 3)
  local fence = S.static('wood_picket_fence.dae', 0, .5, 0, 0, 0, 0, S.picket(3))
  local wire = S.static('chainlink_fence.dae', 0, .6, 3, .06, 2)
  local tree = S.tree('pine_small.dae', 0, .8, 6)
  local pole = S.static('lamp_post.dae', .4, .7, .2, .2, 5); S.start()
  v = hit(S.car, 80, 90, 12, 2, fps)
  check(S.speed(v) < 1 and untouched(fence) and untouched(wire) and untouched(tree) and untouched(pole), 'only the wall is hit')
  scene('small tree right behind a lamp post, '..fps..' fps')
  pole, tree = S.static('lamp_post.dae', 0, 0, .2, .2, 5), S.tree('oak_young.dae', 0, 1.2, 6); S.start()
  v = hit(S.pickup, 90, 90, 12, 2, fps)
  check(S.broken(pole) and S.broken(tree) and S.speed(v) > 2, 'both break in turn '..summary(v))
end

-------------------------------------------------------------------- flimsy objects must never stop a car
local wireParts = { { -1.5, 0, 0, .06, .06, 2 }, { 1.5, 0, 0, .06, .06, 2 }, { 0, 0, 0, 3, .02, 1.9 } }
local rails2 = { { -1.5, 0, 0, .1, .1, 1.2 }, { 1.5, 0, 0, .1, .1, 1.2 }, { 0, 0, .52, 3, .04, .07 }, { 0, 0, 1.02, 3, .04, .07 } }
local flimsy = {
  { 'chain-link fence', 'chainlink_fence.dae', wireParts, S.car },
  { 'two-rail fence', 'horse_fence.dae', rails2, S.car },
  { 'low fence under a semi', 'garden_fence_low.dae', { { 0, 0, .3, 3, .04, .08 }, { -1.5, 0, 0, .06, .06, .5 }, { 1.5, 0, 0, .06, .06, .5 } }, S.semi },
  { 'thin sign post off centre', 'sign_yield.dae', { { .5, 0, 0, .06, .06, 2.4 }, { .5, 0, 1.8, .7, .03, .6 } }, S.car },
}
for _, f in ipairs(flimsy) do
  for _, fps in ipairs(RATES) do
    for _, kmh in ipairs({ 30, 90, 220 }) do
      scene(string.format('%s: %d km/h, %d fps', f[1], kmh, fps))
      o = S.static(f[2], 0, 0, 0, 0, 0, 0, f[3]); S.start()
      v = hit(f[4], kmh, 90, 20, 3, fps)
      check(S.broken(o) and v.contact < .001, 'gives way '..summary(v))
    end
  end
end
for _, fps in ipairs(RATES) do
  scene('bushes, '..fps..' fps')
  local soft, solid = S.item('bush_a.dae', 0, 0, 1.6, 1.6, 1.4), S.item('shrub_b.dae', 0, 8, 1.4, 1.4, 1.2, 0, { { 0, 0, 0, .5, .5, 1 } })
  local hedge = S.static('hedge_long.dae', 0, 16, 6, 1, 1.5); S.start()
  v = hit(S.car, 60, 90, 12, 3, fps)
  check(S.broken(soft) and S.broken(solid) and S.broken(hedge) and v.contact < .001, 'all flattened without a crash '..summary(v))
end
scene('long run of fence panels at a shallow angle')
local run = {}
for i = -8, 8 do run[#run+1] = S.static('chainlink_fence.dae', i*3, 0, 0, 0, 0, 0, wireParts) end
S.start()
v = hit(S.car, 70, 25, 10, 3)
local down = 0
for _, r in ipairs(run) do if S.broken(r) then down = down+1 end end
check(down >= 1 and down <= 4 and v.contact < .001, down..' panels down, car gets through '..summary(v))
for _, fps in ipairs({ 30, 60, 144 }) do
  scene('fence corner and double fence share collision rebuilds, '..fps..' fps')
  run = {}
  for i = 0, 3 do
    run[#run+1] = S.static('wood_picket_fence.dae', 0, i*1.2, 0, 0, 0, 0, S.picket(3))
  end
  S.start()
  v = hit(S.car, 90, 90, 12, 1, fps)
  down = 0
  for _, r in ipairs(run) do if S.broken(r) then down = down+1 end end
  check(down == 4 and v.contact < .001 and S.reloads <= 2, down..' panels in '..S.reloads..' rebuilds')
  scene('fence behind a lamp post that stops the car, '..fps..' fps')
  local first = S.static('wood_picket_fence.dae', 0, 0, 0, 0, 0, 0, S.picket(3))
  S.static('concrete_wall.dae', 0, .6, 6, .3, 3)
  local second = S.static('wood_picket_fence.dae', 0, 1.6, 0, 0, 0, 0, S.picket(3)); S.start()
  v = hit(S.car, 60, 90, 12, 1, fps)
  check(S.broken(first) and untouched(second), 'only the reachable fence falls')
end
scene('forest-tool fence set at 45 degrees')
o = S.item('wood_fence_a.dae', 0, 0, 6, .1, 1.1, 45, { { 0, 0, 0, 6, .1, 1.1 } }); S.start()
v = hit(S.car, 40, 45, 12, 3, 60, 1.6, -1.6)
check(not S.broken(o) and v.contact == 0, 'driving past it is harmless')
v = hit(S.car, 40, 135, 12, 3)
check(S.broken(o) and v.contact < .001, 'driving through it breaks it '..summary(v))

scene('end of a wire fence struck lengthways')
o = S.static('chainlink_fence.dae', 0, 0, 0, 0, 0, 0, wireParts); S.start()
v = hit(S.car, 60, 0, 12)
check(S.broken(o) and v.contact < .001, 'gives way '..summary(v))

scene('low kerb-like slab under a semi')
o = S.static('some_slab.dae', 0, 0, 4, .5, .18); S.start()
v = hit(S.semi, 60); check(untouched(o), 'is driven over, not smashed')
scene('semi creeping into a fence at 2 km/h')
o = S.static('wood_picket_fence.dae', 0, 0, 0, 0, 0, 0, S.picket(3)); S.start()
v = hit(S.semi, 2, 90, .5, 3); check(S.broken(o), 'pushes through')
scene('car nudging a fence at 3 km/h')
o = S.static('wood_picket_fence.dae', 0, 0, 0, 0, 0, 0, S.picket(3)); S.start()
v = hit(S.car, 3, 90, .5, 3); check(not S.broken(o), 'fence holds')

-------------------------------------------------------------------- crash, then snap
for _, fps in ipairs({ 30, 60, 144 }) do
  for _, kmh in ipairs({ 60, 100, 160 }) do
    scene(string.format('car into a 9 m utility pole, %d km/h, %d fps', kmh, fps))
    o = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9); S.start()
    v = hit(S.car, kmh, 90, 12, 2, fps)
    check(S.broken(o) and v.contact > .003 and S.speed(v) > 1 and S.speed(v) < v.v0*.98, 'crash, snap, carry on '..summary(v))
  end
  scene('car into a 5 m lamp post at 150 km/h, '..fps..' fps')
  o = S.static('lamp_post.dae', 0, 0, .2, .2, 5); S.start()
  v = hit(S.car, 150, 90, 12, 2, fps)
  check(S.broken(o) and v.contact > .003 and S.speed(v) > v.v0*.8, 'still a crash '..summary(v))
  scene('heavy vehicles at 20 km/h, '..fps..' fps')
  for _, h in ipairs({ { 'semi', S.semi }, { 'tank', S.tank } }) do
    for _, n in ipairs({ 'tree', 'guardrail_4m.dae', 'jersey_barrier.dae', 'hydrant.dae' }) do
      S.reset()
      o = n == 'tree' and S.tree('pine_small.dae', 0, 0, 6) or S.static(n, 0, 0, n == 'hydrant.dae' and .4 or 4, .4, .9); S.start()
      v = hit(h[2], 20, 90, 6, 3, fps)
      check(S.broken(o) and S.speed(v) > v.v0*.75, h[1]..' runs over '..n..' '..summary(v))
    end
  end
  for _, kmh in ipairs({ 30, 45 }) do
    scene(string.format('car into a 5 m sapling with the default forest radius, %d km/h, %d fps', kmh, fps))
    o = S.tree('oak_young.dae', 0, 0, 5); S.start()
    v = hit(S.car, kmh, 90, 12, 3, fps, .3)
    check(S.broken(o) and S.speed(v) > .3, 'snaps '..summary(v))
  end
  scene('pickup starting 6 m from a small tree at 90 km/h, '..fps..' fps')
  o = S.tree('pine_small.dae', 0, 0, 8); S.start()
  v = hit(S.pickup, 90, 90, 6, 2, fps)
  check(S.broken(o) and S.speed(v) > 5, 'snaps '..summary(v))
  scene('semi through a row of small trees, '..fps..' fps')
  local row = {}
  for i = 0, 4 do row[#row+1] = S.tree('pine_small.dae', 0, i*7, 6) end
  S.start()
  v = hit(S.semi, 70, 90, 12, 5, fps)
  local all = true
  for _, t in ipairs(row) do all = all and S.broken(t) end
  check(all and S.speed(v) > v.v0*.8, 'mows them down '..summary(v))
  scene('passing 0.6 m beside a trunk, '..fps..' fps')
  o = S.tree('pine_small.dae', 0, 0, 8); S.start()
  v = hit(S.car, 60, 90, 12, 2, fps, 1.7)
  check(untouched(o) and v.contact == 0, 'tree is untouched')
end
scene('overhead sign gantry')
o = S.static('highway_sign_gantry.dae', 0, 0, 0, 0, 0, 0, { { -6, 0, 0, .4, .4, 7 }, { 6, 0, 0, .4, .4, 7 }, { 0, 0, 5.5, 12, .3, 1.5 } }); S.start()
v = hit(S.car, 80); check(untouched(o) and v.contact == 0, 'driving under it is harmless')
v = hit(S.car, 80, 90, 12, 2, 60, 6); check(v.contact > .005, 'its leg is a real crash '..summary(v))

scene('rail end struck lengthways')
o = S.static('guardrail_4m.dae', 0, 0, 4, .3, .8); S.start()
v = hit(S.pickup, 90, 0, 12); check(S.broken(o) and v.contact > .005, 'yields after a crash '..summary(v))
for _, fps in ipairs(RATES) do
  for _, angle in ipairs({ 5, 10, 15 }) do
    scene(string.format('scraping along a rail run at %d degrees, %d fps', angle, fps))
    run = {}
    for i = -10, 10 do run[#run+1] = S.static('guardrail_4m.dae', i*4, 0, 4, .3, .8) end
    S.start()
    v = hit(S.car, 100, angle, 4, 2, fps)
    local any = false
    for _, r in ipairs(run) do any = any or S.broken(r) end
    check(not any and v.contact > 0, 'rail holds')
  end
end

-------------------------------------------------------------------- trailers
local function rig(kmh, coupled, x)
  local t, b = S.vehicle(S.tractor), S.vehicle(S.trailer)
  if coupled then S.couple(t, b) else b.pos = S.vec(500, 0, 0) end
  S.aim(t, kmh, 15, 90, x)
  return t, b
end
scene('tractor with a loaded trailer into a house')
o = S.static('house_01.dae', 0, 0, 10, 10, 6); S.start()
local t = rig(65, false); S.run(3); check(not S.broken(o), 'the tractor alone is stopped')
S.reset(); o = S.static('house_01.dae', 0, 0, 10, 10, 6); S.start()
t = rig(65, true); S.run(3); check(S.broken(o), 'with 28 t behind it the house goes')
S.reset(); o = S.static('house_01.dae', 0, 0, 10, 10, 6); S.start()
local b
t, b = rig(65, true); S.uncouple(t, b); b.pos = S.vec(500, 0, 0); S.run(3); check(not S.broken(o), 'an uncoupled trailer no longer counts')
S.reset(); o = S.static('house_01.dae', 0, 0, 10, 10, 6); S.start()
t, b = rig(65, true); t.tow = nil
mod.onVehicleDestroyed(b.id); table.remove(S.vehicles, 2); S.run(3)
check(not S.broken(o), 'neither does a removed one')
S.reset(); S.start(); t, b = rig(20, true); S.couple(b, t); t.towed, b.tow = nil, nil
if mod.onCouplerAttached then mod.onCouplerAttached(t.id, t.id, 1, 2) end
S.run(.5); check(S.speed(t) > 5 and #S.logs == 0 or not S.logs[1]:find('^W'), 'loops and own latches are harmless')

scene('trailer of the player with other vehicles switched off')
o = S.static('traffic_cone.dae', 1.5, 0, .4, .4, .7); S.start(); mod.setSetting('affectAllVehicles', false)
t, b = S.vehicle(S.pickup), S.vehicle({ 1200, 5, 3.4, 2 }); S.couple(t, b); S.aim(t, 40, 6); S.run(3)
check(S.broken(o), 'the wider trailer still knocks a cone over')
mod.setSetting('affectAllVehicles', true)

scene('late mass answer')
o = S.static('house_01.dae', 0, 0, 10, 10, 6); S.start()
v = S.vehicle(S.semi); v.deaf = 2
S.aim(v, 0, 60); S.run(12); S.aim(v, 80, 20); S.run(3)
check(S.broken(o), 'the mass request is repeated')

-------------------------------------------------------------------- names
print('names')
local L = '/levels/%s/art/shapes/%s'
local function class(path, dx, dy, dz)
  local c = mod._test.classify(path, dx, dy, dz)
  return c and c.id or 'ignored'
end
local names = {
  -- level and folder names say nothing about a well named file
  { L:format('jungle_rock_island', 'buildings/hut_01.dae'), 5, 4, 3, 'structure' },
  { L:format('jungle_rock_island', 'misc/thing.dae'), 6, 5, 4, 'generic_structure' },
  { L:format('driver_training', 'buildings/office_a.dae'), 12, 10, 6, 'structure' },
  { L:format('small_island', 'misc/pipe_a.dae'), 2, .5, .5, 'generic_medium' },
  { L:format('cliff', 'buildings/brick_wall_a.dae'), 6, .3, 3, 'wall' },
  { L:format('automation_test_track', 'buildings/shed_a.dae'), 6, 4, 3, 'structure' },
  { L:format('x', 'rocks/cabin_old.dae'), 6, 4, 3, 'structure' },
  { L:format('x', 'road/wood_fence.dae'), 3, .1, 1, 'fence' },
  { L:format('x', 'trees/bench_a.dae'), 2, .6, .9, 'prop' },
  { L:format('x', 'signs/lamp_post_a.dae'), .3, .3, 6, 'pole' },
  -- words that contain another word
  { L:format('x', 'buildings/building_corner_01.dae'), 10, 8, 6, 'structure' },
  { L:format('x', 'buildings/wall_corner.dae'), 3, 3, 3, 'wall' },
  { L:format('x', 'buildings/design_center.dae'), 20, 11, 8, 'ignored_or_big' },
  { L:format('x', 'buildings/tollgate_building.dae'), 12, 8, 6, 'structure' },
  { L:format('x', 'buildings/post_office.dae'), 20, 14, 8, 'structure' },
  { L:format('x', 'buildings/fire_station_a.dae'), 20, 14, 8, 'structure' },
  { L:format('x', 'buildings/treatment_plant_office.dae'), 20, 14, 8, 'structure' },
  { L:format('x', 'buildings/outpost_shack.dae'), 5, 4, 3, 'structure' },
  { L:format('x', 'buildings/shed_with_windows.dae'), 5, 4, 3, 'structure' },
  { L:format('x', 'buildings/powerplant_warehouse.dae'), 30, 20, 9, 'structure' },
  { L:format('x', 'misc/planter_a.dae'), 1.5, 1.5, 1, 'heavy_prop' },
  { L:format('x', 'misc/pipe_small.dae'), 3, .5, .5, 'generic_medium' },
  { L:format('x', 'misc/master_unit.dae'), 1, 1, .9, 'generic_small' },
  { L:format('x', 'misc/crushed_car.dae'), 4, 1.8, 1, 'generic_structure' },
  { L:format('x', 'signals/railway_signal_a.dae'), .6, .6, 5, 'traffic_signal' },
  { L:format('x', 'roads/highway_a.dae'), 20, 10, .5, 'ignored' },
  { L:format('x', 'roads/junction_b.dae'), 30, 30, 3, 'ignored' },
  { L:format('x', 'bridges/bridge_wall.dae'), 10, 1, 3, 'ignored' },
  { L:format('x', 'tunnels/wall_segment.dae'), 10, 1, 5, 'ignored' },
  { L:format('x', 'rocks/cliff_face_a.dae'), 10, 8, 12, 'ignored' },
  { L:format('x', 'streets/speed_bump_a.dae'), 4, .5, .2, 'ignored' },
  { L:format('x', 'buildings/bumper_repair_shop.dae'), 9, 8, 5, 'structure' },
  { L:format('x', 'buildings/eca_fire_station.dae'), 20, 14, 8, 'structure' },
  { L:format('x', 'objects/unnamed_column.dae'), .3, .3, 5, 'generic_tall' },
  { L:format('x', 'fences/post_a.dae'), .1, .1, 1.2, 'fence' },
  { L:format('x', 'buildings/water_tower.dae'), 8, 8, 20, 'structure' },
  -- stock style names that already worked
  { L:format('east_coast_usa', 'objects/eca_guardrail1.dae'), 2.4, .5, 1, 'guardrail' },
  { L:format('east_coast_usa', 'signs_usa/sign_stop.dae'), .8, .1, 3, 'sign' },
  { L:format('east_coast_usa', 'signs_usa/sign_speedlimit_40.dae'), .8, .1, 3, 'sign' },
  { L:format('east_coast_usa', 'signs_usa/s_sign_busstop.dae'), .8, .1, 3, 'sign' },
  { L:format('east_coast_usa', 'buildings/eca_offroad_dealership_shed.dae'), 14, 7, 5, 'structure' },
  { L:format('east_coast_usa', 'objects/concrete_road_barrier_a.dae'), 3, .75, 1.2, 'concrete_barrier' },
  { L:format('west_coast_usa', 'objects/chainlink_fence_a.dae'), 3, .1, 2, 'fence' },
  { L:format('italy', 'objects/window_standalone.dae'), 1, .2, 2, 'glass' },
  { L:format('italy', 'walls/concrete_wall.dae'), 7, .3, 3, 'wall' },
  { L:format('x', 'streets/street_light_a.dae'), 3, .2, 7, 'pole' },
  { L:format('x', 'streets/StopSign.dae'), .8, .1, 3, 'sign' },
  { L:format('x', 'streets/Mailbox01.dae'), .4, .4, 1.2, 'sign' },
  { L:format('x', 'trees/douglas_fir_a.dae'), 4, 4, 12, 'tree' },
  { L:format('x', 'trees/trees_oak/oak_02.dae'), 6, 6, 9, 'tree' },
  { L:format('x', 'misc/trashcan2.dae'), .6, .6, 1, 'prop' },
  { L:format('x', 'misc/cardboard_boxes.dae'), 1, 1, 1, 'prop' },
}
for _, n in ipairs(names) do
  local id = class(n[1], n[2], n[3], n[4])
  if n[5] == 'ignored_or_big' then check(id == 'generic_large' or id == 'structure', n[1]..' -> '..id)
  else check(id == n[5], n[1]..' -> '..id..(id == n[5] and '' or ', expected '..n[5])) end
end

-------------------------------------------------------------------- upkeep
scene('driving 6 km through forest')
for i = 0, 6000 do S.tree('pine_small.dae', (i%2 == 0 and 6 or -6)+i%7, i, 9) end
S.start()
v = S.vehicle(S.car); S.aim(v, 200, 5); S.run(110, 20)
local cached = mod._test.state().forestCached
check(cached and cached < 3000, 'forest records are let go again ('..tostring(cached)..' kept)')

-- The limits below are counts, not times, and far above what is needed.
do
  local forest = core_forest.getForestObject():getData()
  -- frames(n, each): most and mean per frame of whatever count() returns the total of
  local function perFrame(n, count, each)
    local most, first = 0, count()
    for _ = 1, n do
      local before = count()
      if each then each() end
      mod.onUpdate(1/60, 1/60, 1/60)
      most = math.max(most, count()-before)
    end
    return most, (count()-first)/n
  end
  local function roll() for _, car in ipairs(S.vehicles) do car.pos = car.pos+car.vel*(1/60) end end
  local function rays() return S.rays end
  local function garbage() return collectgarbage('count') end

  scene('parked traffic')
  for i = 1, 60 do S.static('street_light_a.dae', i*4, 3, 0, 0, 0, 0, S.streetlight(7, 3)) end
  S.start()
  for i = 1, 30 do S.aim(S.vehicle(S.car), 0, 0, 90, i*8, 0) end
  S.run(1)
  collectgarbage(); collectgarbage('stop')
  local _, kb = perFrame(200, garbage)
  collectgarbage('restart')
  check(kb/30 < .5, string.format('a resting vehicle leaves %.2f kB of garbage a frame', kb/30))

  scene('traffic among objects it does not touch')
  for y = -40, 200, 10 do
    S.static('street_light_a.dae', 4, y, 0, 0, 0, 0, S.streetlight(7, 3))
    S.static('wood_picket_fence.dae', -1.6, y, 0, 0, 0, 90, S.picket(8))
    S.static('street_light_a.dae', 5, y+5, 0, 0, 0, 180, S.streetlight(7, 3))
  end
  S.start()
  v = S.vehicle(S.car); S.aim(v, 60, 0)
  local w = S.vehicle(S.semi); S.aim(w, 80, 0, 90, 2.3, 20)
  S.run(.3)
  local most, mean = perFrame(150, rays, roll)
  check(#mod._test.state().broken == 0 and most <= 80 and mean < 60, string.format('at most %d rays in a frame, %.1f on average', most, mean))
  S.vehicles = { v }; S.aim(v, 60, 0); S.run(.3)
  most, mean = perFrame(150, rays, roll)
  check(most <= 20 and mean < 5, string.format('a car on its own: at most %d, %.1f on average', most, mean))

  scene('many cars in a dense forest')
  local read = 0
  for i = 1, 6000 do
    local x = (i*.7391)%60-30
    if math.abs(x) > 4 then
      local tree = S.tree('pine_small.dae', x, i*.1, 8)
      local box = tree.getWorldBox
      function tree:getWorldBox() read = read+1; return box(self) end
    end
  end
  S.start()
  for i = 1, 8 do S.aim(S.vehicle(S.car), 0, 0, 90, 0, i*20) end
  S.run(2)
  S.forestQueries = 0
  local speed = 0
  most, mean = perFrame(600, function() return read end, function()
    speed = math.min(30, speed+.2)
    for _, car in ipairs(S.vehicles) do car.vel = car.dir*speed end
    roll()
  end)
  check(most <= 80, string.format('at most %d trees read in a frame, %.1f on average', most, mean))
  check(S.forestQueries < 2400, S.forestQueries..' forest queries in 10 s')

  -- Each kind of forest interface has to find a tree that comes into reach, once.
  local circle = forest.getItemsCircle
  local interfaces = {
    { 'as in the game', circle },
    { 'queries that look at the height', function(self, p, r)
      local out = {}
      for _, t in ipairs(circle(self, p, r)) do if (t.pos.x-p.x)^2+(t.pos.y-p.y)^2+(t.pos.z-p.z)^2 <= r*r then out[#out+1] = t end end
      return out
    end },
    { 'only a list of all items', nil },
  }
  for _, interface in ipairs(interfaces) do
    scene('forest: '..interface[1])
    local here, far = S.tree('pine_small.dae', 0, 0, 7), S.tree('pine_small.dae', 0, 150, 7)
    forest.getItemsCircle, forest.getItems = interface[2], function() return S.items end
    S.start()
    v = hit(S.pickup, 90, 90, 30, 2)
    local first = S.broken(here) ~= nil
    S.vehicles = {}
    mod.resetWorld()
    v = hit(S.pickup, 90, 90, 12, 2)
    check(first and S.broken(here) and not S.broken(far), 'the tree breaks, and again right after a repair')
    v = hit(S.pickup, 90, 90, 12, 2, 60, 0, 150)
    check(S.broken(far) and #mod._test.state().broken == 2, 'so does one further on, and each only once')
  end
  forest.getItemsCircle, forest.getItems = circle, nil

  scene('tree added while driving')
  S.tree('pine_small.dae', 40, 0, 7); S.start()
  v = S.vehicle(S.pickup); S.aim(v, 36, 100); S.run(5)
  o = S.tree('pine_small.dae', 0, 0, 7); mod.onUpdate(0, 0, 0)
  be:reloadStaticCollision(); S.run(8)
  check(S.broken(o), 'is found')
end

-- Its own size says 30 cm by 30 cm by 30 m, but along the ground it is 30 m long.
for _, x in ipairs({ 0, 14 }) do
  scene(string.format('pole lying on its side, %.1f m from its middle', x))
  o = S.static('utility_pole_wood.dae', 0, 0, 30, .3, .8)
  o.getObjBox = function() return { minExtents = S.vec(-.15, -.15, 0), maxExtents = S.vec(.15, .15, 30) } end
  o.getTransform = function()
    return { getColumn = function(_, i) return i == 0 and S.vec(0, 0, -1) or i == 1 and S.vec(0, 1, 0) or i == 2 and S.vec(1, 0, 0) or S.vec(-15, 0, .4) end }
  end
  S.start()
  v = hit(S.tank or S.semi, 90, 90, 12, 2, 60, x)
  check(S.broken(o), 'a heavy vehicle breaks it')
end

print(failures == 0 and '\nAll '..checks..' impact checks passed.' or '\n'..failures..' of '..checks..' failed')
os.exit(failures == 0 and 0 or 1)
