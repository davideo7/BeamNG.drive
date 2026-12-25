-- Bridges, cliffs, big buildings, what stands on them, and objects nothing is known about.
-- Run from the Destructible World folder with luajit tests/everything.lua.
local S = dofile('tests/sim.lua')
local failures = 0
local function check(ok, msg)
  print((ok and '  pass  ' or '  FAIL  ')..msg)
  if not ok then failures = failures+1 end
end
local files = {}
function jsonWriteFile(path, data) files[path] = data return true end
local looking -- { from, direction } of the camera
core_camera = { getPosition = function() return vec3(looking[1]) end,
  getQuat = function() return setmetatable({}, { __mul = function() return vec3(looking[2]) end }) end }

local mod = S.load(arg[1])
local defaults = {}
for k, v in pairs(mod.getSettings()) do defaults[k] = v end
local function run(name, body)
  print(name)
  S.reset()
  for k, v in pairs(defaults) do mod.setSetting(k, v) end
  local ok, err = pcall(body)
  if not ok then check(false, 'runs without an error: '..tostring(err)) end
  for _, line in ipairs(S.logs) do if line:find('^[WE] ') and not line:find('^W Sound') and not line:find('^W Particle') then check(false, line) end end
end
local function at(o, z) o.pos.z = z return o end
local function damageOf(o)
  for _, r in ipairs(mod._test.state().damaged) do if r.obj == o then return r.damage end end
  return 0
end
local function moved(o) return o.hidden or o.pos.z < -1000 end

local function bridge() -- deck at 5 m, 40 m along y, on two pairs of pillars
  local parts = { { 0, 0, 5, 10, 40, 1 }, { -4.8, 0, 6, .3, 40, 1 }, { 4.8, 0, 6, .3, 40, 1 } }
  for _, y in ipairs({ -12, 12 }) do for _, x in ipairs({ -4, 4 }) do parts[#parts+1] = { x, y, 0, 1, 1, 5 } end end
  return S.static('bridges/bridge_concrete_a.dae', 0, 0, 10, 40, 7, 0, parts)
end

run('traffic on and under a bridge', function()
  local b = bridge(); S.start()
  for _, kind in ipairs({ S.car, S.semi, S.tank }) do
    local v = S.vehicle(kind)
    S.aim(v, 110, 40, 90, 0, -20); v.pos.z = 6; S.run(4)
    S.aim(v, 110, 40, 90, 0, -20); S.run(4)
    v.pos = vec3(500, 500, 0); v.vel = vec3(0, 0, 0)
  end
  check(not S.broken(b) and damageOf(b) == 0, 'does not harm it')
  local v = S.vehicle(S.semi)
  S.aim(v, 60, 5, 90, 0, -20); v.pos.z, v.vel.z = 11, -14
  local landed
  S.run(2, 60, function(dt)
    if not landed then
      v.pos.z = v.pos.z+v.vel.z*dt
      if v.pos.z <= 6 then v.pos.z, v.vel.z, v.vel.y, landed = 6, 0, v.vel.y-3, true end
    end
  end)
  check(landed and damageOf(b) == 0 and not S.broken(b), 'nor does landing on it after a jump')
end)

run('ramming a bridge pillar', function()
  local b = bridge(); S.start()
  local car = S.vehicle(S.car)
  for _ = 1, 4 do S.aim(car, 120, 10, 90, 4, -12.5); S.run(1.5) end
  check(not S.broken(b) and damageOf(b) == 0, 'a car leaves it unmoved, however often')
  car.pos = vec3(500, 500, 0); car.vel = vec3(0, 0, 0)
  local tank, hits = S.vehicle(S.semi), 0
  repeat hits = hits+1; S.aim(tank, 100, 10, 90, 4, -12.5); S.run(1.5) until S.broken(b) or hits == 20
  check(S.broken(b) and hits > 1, 'a loaded semi brings it down in '..hits..' hits')
  mod.resetWorld(); S.run(3)
  check(not S.broken(b) and b.pos.z == 0 and b.fields.collisionType == 'Collision Mesh', 'and repair brings it back')
end)

run('a tall building', function()
  local hotel = S.static('buildings/hotel_tall.dae', 0, 0, 30, 30, 40)
  local unit = at(S.static('props/ac_unit_a.dae', 3, 4, 2, 2, 1.5), 40)
  local tank = at(S.static('odd_name_3.dae', -8, 4, 3, 3, 3), 40)
  local sign = at(S.static('signs/shop_sign_a.dae', 0, -15.1, 4, .2, 1), 4)
  local letters = S.static('decals/facade_letters.dae', 0, -15.05, 14, .05, 2); at(letters, 20); letters.fields.collisionType = 'None'
  local lamp = S.static('lamp_post.dae', 0, -17, .3, .3, 7)
  local bench = S.static('park_bench_wood.dae', 17, 0, 2, .6, .9)
  S.start()
  local v, hits = S.vehicle(S.semi), 0
  repeat hits = hits+1; S.aim(v, 110, 10, 0, -15, 4); S.run(1.5) until S.broken(hotel) or hits == 20
  check(S.broken(hotel) and hits > 1, 'comes down after '..hits..' hits by a loaded semi')
  S.run(4)
  check(S.broken(unit) and S.broken(tank), 'and what stood on its roof with it')
  check(S.broken(sign) and S.broken(letters), 'and the signs on its front')
  check(not S.broken(lamp) and not S.broken(bench), 'but not what stands beside it')
  mod.undoLastBreak(); S.run(3)
  mod.undoLastBreak(); S.run(3)
  check(not moved(hotel) and not moved(unit) and not moved(letters) and letters.fields.collisionType == 'None', 'undo restores all of it as it was')
end)

run('decoration without collision', function()
  local wall = S.static('buildings/shop_corner.dae', 0, 0, 8, 8, 4)
  local vents = at(S.static('odd_vents.dae', 0, -4, 2, .3, 1), .5); vents.fields.collisionType = 'None'
  local fence = S.static('wood_fence_thin.dae', 60, 0, 3, .1, 1); fence.fields.collisionType = 'None'
  local marks = S.static('road_marking.dae', 120, 0, 30, 4, .01); marks.fields.collisionType = 'None'
  local dome = S.static('horizon_backdrop.dae', 0, 0, 900, 900, 200); dome.fields.collisionType = 'None'
  S.start()
  local v = S.vehicle(S.pickup)
  S.aim(v, 50, 12, 0, 60, -.5); S.run(2)
  check(S.broken(fence), 'a fence still falls when a car drives through')
  S.aim(v, 50, 12, 0, 0, -6); S.run(2)
  check(not S.broken(vents), 'a vent on a wall does not')
  S.aim(v, 80, 12, 0, 120, 0); S.run(2)
  check(not S.broken(marks) and not S.broken(dome), 'nor do road markings or a backdrop')
  looking = { S.vec(120, -10, 5), S.vec(0, .8944, -.4472) }
  check(mod.demolish() and S.broken(marks) and not S.broken(dome), 'but demolish removes a marking')
  looking = { S.vec(0, -20, 1), S.vec(0, 1, 0) }
  check(mod.demolish() and S.broken(wall), 'and takes the wall rather than the vent on it')
  S.run(2); check(S.broken(vents), 'which goes with it')
  looking = { S.vec(0, -600, 50), S.vec(0, 1, 0) }
  check(mod.demolish() and S.broken(dome), 'and even a backdrop')
  S.run(2); mod.resetWorld(); S.run(2)
  check(not S.broken(marks) and not S.broken(dome) and marks.fields.collisionType == 'None', 'repair brings them back without collision')
end)

run('a separate collision mesh', function()
  local seen = S.static('objects/catchfence.dae', 0, 0, 6, .3, 3); seen.fields.collisionType = 'None'
  local felt = S.static('objects/catchfence_collision.dae', 0, 0, 6, .2, 3.1)
  S.start()
  S.aim(S.vehicle(S.pickup), 60, 12, 90, 0, 0); S.run(3)
  check(S.broken(seen) and S.broken(felt), 'breaks together with what it belongs to')
end)

run('trees on a cliff', function()
  local cliff = S.static('rocks/cliff_large_a.dae', 0, 0, 30, 24, 12)
  local trees, ground = {}, S.tree('pine_small.dae', 0, 20, 9)
  for i = 1, 40 do
    local t = S.tree('pine_small.dae', -13+(i%8)*3.6, -10+math.floor(i/8)*4, 9)
    t.pos.z = 12
    t.getWorldBox = function() return { minExtents = S.vec(t.pos.x-1.5, t.pos.y-1.5, 12), maxExtents = S.vec(t.pos.x+1.5, t.pos.y+1.5, 21) } end
    trees[i] = t
  end
  S.start()
  looking = { S.vec(0, -60, 3), S.vec(0, 1, 0) }
  S.vehicle(S.car).pos = S.vec(0, -70, 0); S.run(.5)
  check(mod.demolish(), 'demolish breaks what the camera looks at')
  check(S.broken(cliff), 'even a cliff')
  S.run(6)
  local down = 0
  for _, t in ipairs(trees) do if t.removed then down = down+1 end end
  check(down == 40 and not ground.removed, down..' of 40 trees on it fall, one on the ground does not')
  check(S.reloads < 12, 'in a few waves: '..S.reloads..' collision rebuilds')
  mod.resetWorld(); S.run(3)
  down = 0
  for _, t in ipairs(trees) do if t.removed then down = down+1 end end
  check(down == 0 and not moved(cliff), 'and all come back')
end)

run('a rock face placed with the forest tool', function()
  local rock = S.item('rocks/canyon_wall_b.dae', 0, 0, 60, 60, 10, 0, { { 0, 0, 0, 60, 60, 10 } })
  S.start()
  local v, hits = S.vehicle(S.tank), 0
  S.run(.5)
  repeat hits = hits+1; S.aim(v, 110, 10, 90, 20, -30); S.run(1.5) until rock.removed or hits == 14
  check(rock.removed, 'is found 36 m from its centre and breaks after '..hits..' hits')
  v.pos, v.vel = vec3(0, -80, 0), vec3(0, 0, 0)
  mod.resetWorld(); S.run(1.5)
  check(not rock.removed, 'and comes back')
  hits = 0
  repeat hits = hits+1; S.aim(v, 110, 10, 90, 20, -30); S.run(1.5) until rock.removed or hits == 14
  check(rock.removed, 'and breaks again')
end)

run('objects larger than any building', function()
  local mesa = S.static('odd_name_9.dae', 0, 0, 900, 700, 60)
  S.start()
  S.vehicle(S.car).pos = S.vec(0, -420, 0)
  looking = { S.vec(0, -400, 3), S.vec(0, 1, 0) }; S.run(.3)
  check(mod.inspect('camera') and mod.demolish() and S.broken(mesa), 'can be found and demolished')
  S.run(9)
  check(#mod._test.state().debris < 40, 'without flooding the level with pieces')
end)

run('a deck over a river', function()
  local deck = at(S.static('bridges/footbridge_deck.dae', 0, 0, 3, 20, .6), 9)
  S.start(); S.vehicle(S.car).pos = S.vec(0, -40, 0)
  looking = { S.vec(0, -30, 9.3), S.vec(0, 1, 0) }; S.run(.3); mod.demolish()
  local copy
  for _, d in ipairs(mod._test.state().debris) do if d.kind == 'crumble' then copy = d end end
  local lowest = 99
  S.run(5, 60, function() if copy and not copy.dead then lowest = math.min(lowest, copy.pivot.z+copy.disp.z) end end)
  check(S.broken(deck) and copy and lowest < .5, string.format('falls all the way down (%.1f m)', lowest))
end)

run('protected and switched off kinds', function()
  local b = bridge(); S.start()
  S.vehicle(S.car).pos = S.vec(0, -60, 0)
  looking = { S.vec(4, -40, 2), S.vec(0, 1, 0) }; S.run(.3)
  mod.setSetting('breakTerrain', false)
  check(not mod.demolish() and not S.broken(b), 'cannot be demolished when switched off')
  mod.setSetting('breakTerrain', true); mod.setProtected('levels/test/art/shapes/bridges/bridge_concrete_a.dae', true)
  check(not mod.demolish() and not S.broken(b), 'nor when protected')
  mod.setProtected('levels/test/art/shapes/bridges/bridge_concrete_a.dae', false)
  check(mod.demolish() and S.broken(b), 'but otherwise')
end)

run('checking a level', function()
  bridge(); S.static('house_01.dae', 50, 0, 10, 10, 6); S.static('odd_name_5.dae', 80, 0, 10, 10, .05)
  local hidden = S.static('shed_x.dae', 110, 0, 4, 4, 3); hidden.fields.hidden = '1'
  S.static('invisible_wall.dae', 140, 0, 4, 4, 3)
  local paint = S.static('road_marking.dae', 170, 0, 30, 4, .01); paint.fields.collisionType = 'None'
  local trim = S.static('odd_trim.dae', 50, -5, 8, .1, .3); trim.fields.collisionType = 'None'
  S.tree('pine_small.dae', 0, 60, 8); S.item('rocks/rock_a.dae', 0, 90, 2, 2, 2, 0, { { 0, 0, 0, 2, 2, 2 } })
  S.start()
  local r = mod.checkLevel()
  check(r.objects == 7 and r.breakable == 3 and r.attached == 2, 'counts what breaks')
  check(r.reasons.invisible == 2 and next(r.reasons, next(r.reasons)) == nil, 'and why the rest does not')
  check(r.forest == 2 and r.forestBreakable == 2, 'and the forest')
  check(files['settings/destructibleWorld_report.json'] == r, 'and writes it down')
end)

print('assets of the official maps')
do
  -- Real names and sizes that were once taken for something else, and typical ones
  local W, I, U, E, A = '/levels/west_coast_usa/art/shapes/', '/levels/italy/art/shapes/', '/levels/utah/art/shapes/', '/levels/east_coast_usa/art/shapes/', '/art/shapes/'
  for _, n in ipairs({
    { W..'buildings/suspension_bridge_segment_noBarrier.dae', 21, 20, 10.3, 'bridge', 4e6 }, { E..'buildings/eca_bld_bridge_80m.dae', 11, 86, 43.7, 'bridge', 1e8 },
    { U..'ut_roadsigns/ut_narrow_bridge.dae', .9, .1, 3.4, 'sign', 0, 5e4 }, { U..'ut_roadsigns/ut_falling_rocks.dae', .9, .1, 3.3, 'sign', 0, 5e4 },
    { U..'ut_roadsigns/ut_gravel.dae', 8, .1, 2.9, 'sign', 0, 5e4 }, { U..'buildings/ut_runway_shed.dae', 7, 7, 5.7, 'structure', 1e6 },
    { E..'buildings/eca_offroad_dealership_main.dae', 10, 9, 5.6, 'structure', 1e6 }, { I..'buildings/town_bld_12x12_1stF_BigBeveledBricks_a.dae', 13, 13, 6, 'structure', 1e6 },
    { W..'buildings/acunit1.dae', .9, .9, .6, 'generic_small', 0, 5e3 }, { E..'buildings/eca_fv_lobstertrap_a.dae', .9, .6, .3, 'generic_small', 0, 5e3 },
    { I..'rocks/s_cg_pebble_01.dae', .2, .2, .1, nil, 0, 5e3 }, { W..'objects/dragstrip_tree.dae', 27, 19, 3.6, 'traffic_signal', 0, 5e4 },
    { '/levels/jungle_rock_island/art/shapes/buildings/concreteBlockerA.dae', 1, 4, 4, nil, 1e5 }, { W..'objects/s_concrete_noiseblocker.dae', 3, 4, 2.4, nil, 1e5 },
    { A..'garage_and_dealership/Clutter/debris_b_col_big.dae', .3, 1.6, .3, nil, 0, 2e4 }, { '/assets/meshes/architecture/modular/architectural_elements/fences/stone/s_brick_col_001_70x400.dae', .7, .7, 4, 'wall' },
    { A..'common/building_architect_modules/doors/R_HS_A_DR_01_130x215.dae', 1.46, 1.05, 2.33, nil, 0, 1.2e5 }, { I..'roads/italy_road_city_tunnel.dae', 20, 58, 12.5, 'bridge', 1e8 },
    { W..'buildings/ceiling_light_tunnel.dae', .4, .2, .2, nil, 0, 1e4 }, { '/levels/hirochi_raceway/art/shapes/objects/curbramp.dae', 1.2, .9, .1, 'ramp', 0, 1e5 },
    { I..'buildings/italy_bld_castle_main.dae', 55, 82, 94.4, 'structure', 1.2e8 }, { W..'buildings/featherflag_beamng.dae', 1, .2, 7.5, 'prop', 0, 5e3 },
  }) do
    local c, e = mod._test.classify(n[1], n[2], n[3], n[4])
    check(c and (not n[5] or c.id == n[5]) and e >= (n[6] or 0) and e <= (n[7] or 1.2e8), string.format('%s: %s, %.0f kJ', n[1]:match('[^/]+$'), c and c.id or 'refused', (c and e or 0)/1000))
  end
end

run('what a mission brings along', function()
  local house = S.static('house_01.dae', 0, 0, 10, 10, 6); S.start()
  local before = mod._test.state().staticCount
  local gate = S.static('wood_fence_new.dae', 60, 0, 3, .1, 1)
  mod.onAnyMissionChanged('started'); S.run(2)
  be:reloadStaticCollision()
  local v = S.vehicle(S.car); S.aim(v, 50, 12, 90, 60, 0); S.run(2)
  check(mod._test.state().staticCount == before+1 and S.broken(gate), 'breaks as well')
  for i, o in ipairs(S.statics) do if o == house then table.remove(S.statics, i) end end
  mod.onAnyMissionChanged('stopped'); S.run(2)
  check(mod._test.state().staticCount == before, 'and is forgotten when it is taken away')
end)

run('house front made of separate parts', function()
  local core = S.static('buildings/town_core.dae', 0, 0, 12, 12, 9)
  local door = S.static('common/building_architect_modules/doors/R_HS_A_DR_01_130x215.dae', 0, -6.1, 1.4, .3, 2.3)
  local window = S.item('common/building_architect_modules/windows/R_HS_A_WN_01_70x70.dae', 3, -6.1, .8, .2, .8, 0, { { 0, 0, 0, .8, .2, .8 } })
  local other = S.static('common/building_architect_modules/doors/R_HS_A_DR_02_90x220.dae', 30, 0, 1.4, .3, 2.3)
  S.start(); S.vehicle(S.car).pos = S.vec(20, -40, 0)
  looking = { S.vec(-4, -30, 3), S.vec(0, 1, 0) }; S.run(.3)
  check(mod.demolish() and S.broken(core), 'the house')
  S.run(2)
  check(S.broken(door) and window.removed and not S.broken(other), 'takes its doors and windows with it')
end)

print('any name and any size')
do
  local words = { 'bridge', 'tunnel', 'road', 'cliff', 'wall', 'house', 'roof', 'fence', 'rock', 'ramp', 'sign', 'pole', 'tree', 'sky', 'water', 'track', 'xyz', 'eca', 'bld', 'big', 'step',
    'floor', 'glass', 'gate', 'pipe', 'crane', 'ship', 'tank', 'silo', 'dome', '01', 'a' }
  math.randomseed(3)
  local bad, weak = nil, nil
  for _ = 1, 60000 do
    local name = words[math.random(#words)]..'_'..words[math.random(#words)]..'_'..words[math.random(#words)]
    local function size() return 10^(math.random()*4.5-2) end
    local x, y, z = size(), size(), size()
    local cat, energy = mod._test.classify('/levels/x/art/shapes/'..name..'.dae', x, y, z)
    if not cat or not (energy > 0 and energy <= 120e6) then bad = string.format('%s %.2f %.2f %.2f', name, x, y, z) end
    if cat and cat.massive and x*y*z > 500 and energy < 1e6 and cat.id ~= 'ground' then weak = name end
  end
  check(not bad, 'every one can break: '..tostring(bad))
  check(not weak, 'and nothing large and massive is weak: '..tostring(weak))
end

print(failures == 0 and 'All of it breaks.' or failures..' failed')
os.exit(failures == 0 and 0 or 1)
