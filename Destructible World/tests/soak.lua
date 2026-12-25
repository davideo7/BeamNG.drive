-- Run from the Destructible World folder with luajit tests/soak.lua [seeds] [seconds].
-- Random driving, storms, repairs, settings and editor visits on one busy map. Whatever
-- happened, a repair has to bring back every object and take every piece away.
local S = dofile('tests/sim.lua')
local seeds, seconds = tonumber(arg[1]) or 6, tonumber(arg[2]) or 90
local failures = 0
local function fail(seed, t, msg) failures = failures+1; print(string.format('  FAIL  seed %d at %.1f s: %s', seed, t, msg)) end
local shapes = {
  { 'wood_picket_fence.dae', 3, .1, 1.1 }, { 'chainlink_fence.dae', 3, .1, 2 }, { 'stop_sign.dae', .7, .1, 2.4 }, { 'utility_pole_wood.dae', .35, .35, 9 },
  { 'guardrail_4m.dae', 4, .3, .8 }, { 'brick_wall.dae', 5, .3, 2.2 }, { 'concrete_wall.dae', 4, .3, 2 }, { 'garden_shed.dae', 4, 3, 2.6 }, { 'house_01.dae', 10, 9, 6 },
  { 'wooden_crate.dae', 1, 1, 1 }, { 'window_large.dae', 1.6, .08, 1.4 }, { 'boulder.dae', 2, 1.8, 1.3 }, { 'billboard_a.dae', 6, .4, 7 }, { 'traffic_cone.dae', .4, .4, .7 },
  { 'street_light_a.dae', .3, .3, 7 }, { 'jersey_barrier.dae', 3, .6, .9 }, { 'metal_barn.dae', 14, 9, 6 }, { 'fire_hydrant.dae', .4, .4, .9 }, { 'park_bench_wood.dae', 1.8, .6, .9 },
  { 'bridge_small.dae', 6, 14, 4 }, { 'cliff_b.dae', 12, 9, 7 }, { 'ramp_a.dae', 3, 6, 1.5 }, { 'speed_bump_a.dae', 4, .5, .1 }, { 'sidewalk_a.dae', 10, 2, .2 },
  { 'odd_name_1.dae', 16, 13, 12 }, { 'hotel_tall.dae', 20, 20, 30 },
}
local kinds = { 'car', 'pickup', 'semi', 'tank' }
local toggles = { 'autoRepair', 'repairOnReset', 'breakTrees', 'breakWalls', 'breakBuildings', 'breakTerrain', 'damageAccumulation', 'affectAllVehicles' }
local broken, pieces, undone = 0, 0, 0

for seed = 1, seeds do
  S.load()
  S.reset()
  math.randomseed(seed*7919)
  local random, mod = math.random, S.mod
  mod.setSetting('soundVolume', 0) -- there is no sound engine here, and aftermath.lua covers particles
  mod.setSetting('particleEffects', false)
  local home, trees = {}, {}
  for _ = 1, 160 do
    local s = shapes[random(#shapes)]
    local o = S.static(s[1], random(-120, 120), random(-120, 120), s[2], s[3], s[4], random(0, 359))
    if random() < .15 then o.pos.z = random(1, 12) end -- on top of something, or in the air
    if random() < .08 then o.fields.collisionType = 'None' end
    home[#home+1] = { o = o, x = o.pos.x, y = o.pos.y, z = o.pos.z, X = o.X, collision = o.fields.collisionType }
  end
  for _ = 1, 120 do trees[#trees+1] = S.tree(random() < .5 and 'pine_a.dae' or 'oak_a.dae', random(-120, 120), random(-120, 120), 4+random()*14) end
  S.start()
  for i = 1, 5 do S.vehicle(S[kinds[i%4+1]] or S.car) end

  local function check(t, when)
    -- Vehicles may stand in a repaired object. Take them away, then all of it has to be solid.
    local away = {}
    for i, v in ipairs(S.vehicles) do away[i] = v end
    for i = #S.vehicles, 1, -1 do S.vehicles[i] = nil end
    for _ = 1, 40 do mod.onUpdate(.05, .05, .05) end
    mod.resetWorld()
    local st = mod._test.state()
    if #st.broken+#st.damaged+#st.debris > 0 then fail(seed, t, when..': something is still broken') end
    for _, h in ipairs(home) do
      local o = h.o
      if o.hidden and o.hidden ~= 'false' or math.abs(o.pos.x-h.x)+math.abs(o.pos.y-h.y)+math.abs(o.pos.z-h.z) > .01 or o.X:dot(h.X) < .9999
        or o.fields.collisionType ~= h.collision then fail(seed, t, when..': '..o.fields.shapeName..' did not come back') break end
    end
    for _, tree in ipairs(trees) do if tree.removed then fail(seed, t, when..': a tree did not come back') break end end
    mod.onEditorActivated()
    for _, o in ipairs(S.created) do if not o.deleted then fail(seed, t, when..': left behind '..(o.fields.shapeName or o.fields.class)) break end end
    for i, v in ipairs(away) do S.vehicles[i] = v end
  end

  local t, nextAim, nextDeed, storm = 0, 0, 3, nil
  while t < seconds and failures < 10 do
    if t >= nextAim then
      nextAim = t+1.5+random()*2
      for _, v in ipairs(S.vehicles) do
        if random() < .7 then S.aim(v, random(10, 160), random(5, 25), random(0, 359), random(-110, 110), random(-110, 110)) end
      end
    end
    if t >= nextDeed then
      nextDeed = t+1+random()*5
      local deed = random(10)
      if deed == 1 then undone = undone+(mod.undoLastBreak() or 0)
      elseif deed == 2 then mod.repairNearby(random(5, 80))
      elseif deed == 3 then mod.resetWorld()
      elseif deed == 4 then mod.applyPreset(({ 'realistic', 'easy', 'tough' })[random(3)])
      elseif deed == 5 then local key = toggles[random(#toggles)]; mod.setSetting(key, not mod.getSettings()[key])
      elseif deed == 6 then mod.setSetting('debrisDetail', random()); mod.setSetting('maxDebris', random(0, 200)); mod.setSetting('autoRepairDelay', 5)
      elseif deed == 10 then for _ = 1, 3 do mod.demolish('vehicle') end
      elseif deed == 7 then storm = { until_ = t+6, at = t, x = random(-80, 80), y = random(-80, 80), z = 0, radius = 40 }
      elseif deed == 8 then mod.setProtected('/levels/test/art/shapes/'..shapes[random(#shapes)][1], random() < .5)
      else check(t, 'on the way') end
    end
    if storm and t >= storm.at then
      mod.applyWind({ storm }, function(p) return S.vec(55+(p.x or 0)*0, 20, 8) end, .35)
      storm.at = t+.35
      if t > storm.until_ then storm = nil; mod.clearWind() end
    end
    local before = #mod._test.state().broken
    local fps = ({ 25, 60, 144 })[seed%3+1]
    S.run(.1, fps)
    t = t+.1
    broken = broken+math.max(0, #mod._test.state().broken-before)
    pieces = math.max(pieces, #mod._test.state().debris)
  end
  for _, key in ipairs(toggles) do mod.setSetting(key, key ~= 'autoRepair' and key ~= 'repairOnReset') end
  check(t, 'at the end')
  for _, line in ipairs(S.logs) do if line:sub(1, 1) == 'W' or line:sub(1, 1) == 'E' then fail(seed, t, 'logged: '..line) end end
end
print(string.format('%d objects broken, up to %d pieces at once, %d undone', broken, pieces, undone))
if broken < .3*seeds*seconds then failures = failures+1; print('  FAIL  hardly anything broke') end
print(failures == 0 and '\nAll seeds passed.' or '\n'..failures..' failures')
os.exit(failures == 0 and 0 or 1)
