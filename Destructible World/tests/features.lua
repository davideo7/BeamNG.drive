-- Presets, strength per material, repair options, statistics, the object inspector and
-- the settings window. Run from the Destructible World folder with luajit tests/features.lua.
local S = dofile('tests/sim.lua')
local failures = 0
local function check(ok, msg)
  print((ok and '  pass  ' or '  FAIL  ')..msg)
  if not ok then failures = failures+1 end
end

local json, files = {}, {}
function jsonReadFile(path) return json[path] end
function jsonWriteFile(path, data)
  local copy = {}
  for k, v in pairs(data) do copy[k] = v end
  files[path], files.writes = copy, (files.writes or 0)+1
  return true
end
local SETTINGS = 'settings/destructibleWorld.json'
local editorOpen = false
editor = { isEditorActive = function() return editorOpen end }

local mod = S.load(arg[1])
local state = mod._test.state
local defaults = {}
for k, v in pairs(mod.getSettings()) do defaults[k] = v end

local function run(name, body)
  print(name)
  editorOpen = false
  S.reset()
  for k, v in pairs(defaults) do mod.setSetting(k, v) end
  mod.resetStatistics()
  files.writes = 0
  local ok, err = pcall(body)
  if not ok then check(false, 'runs without an error: '..tostring(err)) end
  -- Sounds and particles are covered by aftermath.lua and do not exist here.
  for _, line in ipairs(S.logs) do if line:find('^[WE] ') and not line:find('Ignored unusable') and not line:find('^W Sound') and not line:find('^W Particle') then check(false, line) end end
end
local function solid(o)
  for _, c in ipairs(S.colliders) do if c.src == o or c.src.tree == o then return true end end
  return false
end
local function whole(o)
  if o.pos and o.getKey then return not o.removed and solid(o) end
  return not o.hidden and o.pos.z == 0 and o.Z.z > .99999 and solid(o)
end
local function pieces()
  local n = 0
  for _, o in ipairs(S.created) do if o.fields.class == 'TSStatic' and not o.deleted then n = n+1 end end
  return n
end
local function drive(v, kmh, x, y, seconds, gap)
  S.aim(v, kmh, gap or 8, 90, x, y or 0)
  S.run(seconds or 1.5)
end
local function park(v, x, y) v.pos, v.vel, v.parked = S.vec(x, y, 0), S.vec(), true end
local function fence(x, y) return S.static('wood_picket_fence.dae', x, y or 0, 0, 0, 0, 0, S.picket(3)) end
local function wind(speed, seconds, x)
  for _ = 1, math.floor(seconds/.35) do
    mod.applyWind({ { x = x or 0, y = 0, z = 0, radius = 60 } }, function() return { x = 0, y = speed, z = 0 } end, .35)
    S.run(.35)
  end
  mod.clearWind()
end

-------------------------------------------------------------------- presets
run('presets', function()
  check(mod.getPreset() == 'realistic', 'the defaults are the realistic preset')
  local pole, tree, wall = nil, nil, nil
  local function street()
    S.reset()
    pole = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9)
    tree = S.tree('oak_medium.dae', 30, 0, 13)
    wall = S.static('garden_wall_panel.dae', 60, 0, 4, .3, 2.2)
    S.start()
    local v = S.vehicle(S.car)
    local speeds = {}
    for _, x in ipairs({ 0, 30, 60 }) do drive(v, 45, x); speeds[#speeds+1] = S.speed(v) end
    return (S.broken(pole) and 1 or 0)+(S.broken(tree) and 1 or 0)+(S.broken(wall) and 1 or 0), speeds
  end
  local normal = street()
  check(mod.applyPreset('easy') and mod.getPreset() == 'easy', 'easy preset')
  check(files[SETTINGS].toughness == mod.getSettings().toughness and files[SETTINGS].toughness < 1, 'is saved')
  local easy, speeds = street()
  check(easy == 3 and normal < 3, string.format('a car at 45 km/h breaks %d of 3 instead of %d', easy, normal))
  check(math.min(speeds[1], speeds[2], speeds[3]) > 5, string.format('and keeps moving (%.1f, %.1f, %.1f of 12.5 m/s)', speeds[1], speeds[2], speeds[3]))
  mod.applyPreset('tough')
  check(mod.getPreset() == 'tough' and street() == 0, 'nothing gives way in the tough world')
  mod.setSetting('toughness', 1.7)
  check(mod.getPreset() == 'custom', 'a changed value makes it custom')
  mod.setSetting('breakTrees', false)
  check(mod.applyPreset('realistic') and mod.getPreset() == 'realistic' and not mod.getSettings().breakTrees, 'a preset does not decide what may break')
  for k, v in pairs(defaults) do
    if type(v) == 'number' and mod.getSettings()[k] ~= v then check(false, k..' differs from the default') end
  end
  check(not mod.applyPreset('nonsense') and mod.getPreset() == 'realistic', 'an unknown preset changes nothing')
end)

run('every category belongs to a group', function()
  local seen, count = {}, 0
  for _, c in ipairs({ 'traffic_light', 'stop_sign', 'billboard', 'cone', 'guardrail', 'jersey', 'bollard', 'hydrant', 'fence', 'window', 'bush', 'lamp', 'tree',
    'dumpster', 'crate', 'boulder', 'stadium', 'brick_wall', 'shed', 'bridge', 'cliff', 'ramp', 'road' }) do
    local cat = mod._test.matchCategory(c..'.dae')
    if cat then seen[cat.id] = true; count = count+1 end
  end
  local x = 0
  for id in pairs(seen) do x = x+1 end
  check(count == 23 and x == 23, 'all named categories tested')
  -- Switching every group off has to leave nothing breakable.
  local objects = { S.static('traffic_light.dae', 0, 0, .3, .3, 5), S.static('stop_sign.dae', 9, 0, .8, .1, 2.5), S.static('cone.dae', 18, 0, .4, .4, .7),
    S.static('guardrail.dae', 27, 0, 4, .3, .8), S.static('fence.dae', 36, 0, 3, .1, 1), S.static('window.dae', 45, 0, 1.4, .1, 1.2), S.static('bush.dae', 54, 0, 1, 1, 1),
    S.static('unnamed_a.dae', 63, 0, 1, 1, 1), S.static('unnamed_b.dae', 72, 0, .5, .5, 6), S.static('unnamed_c.dae', 85, 0, 5, 5, 4), S.static('garden_shed.dae', 100, 0, 4, 3, 2.6) }
  S.start()
  for _, g in ipairs({ 'Trees', 'Fences', 'Poles', 'Barriers', 'Walls', 'Buildings', 'Props' }) do mod.setSetting('break'..g, false) end
  local v = S.vehicle(S.tank)
  for _, o in ipairs(objects) do drive(v, 80, o.pos.x, 0, 1) end
  check(#state().broken == 0 and #state().damaged == 0, 'a tank breaks and damages nothing')
  check(S.reloads == 0, 'without a rebuild')
  for _, g in ipairs({ 'Trees', 'Fences', 'Poles', 'Barriers', 'Walls', 'Buildings', 'Props' }) do mod.setSetting('break'..g, true) end
  for _, o in ipairs(objects) do drive(v, 80, o.pos.x, 0, 1) end
  check(#state().broken == #objects, string.format('and %d of %d when they are back on', #state().broken, #objects))
end)

-------------------------------------------------------------------- strength per group
run('strength sliders act on the existing index', function()
  local pole, sign = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9), S.static('sign_yield.dae', 40, 0, .8, .1, 2.6)
  local other = fence(80); S.start()
  local v = S.vehicle(S.car)
  drive(v, 60, 80)
  check(S.broken(other), 'something is broken before')
  mod.setSetting('poleStrength', 8)
  check(S.broken(other) and S.reloads == 1, 'moving a slider repairs nothing')
  drive(v, 60, 0)
  check(not S.broken(pole) and S.speed(v) < 1, 'a stronger pole stops the car')
  drive(v, 60, 40)
  check(S.broken(sign), 'signs are as weak as before')
  mod.setSetting('poleStrength', .3)
  drive(v, 40, 0)
  check(S.broken(pole), 'a weaker pole falls at 40 km/h')
  mod.setSetting('poleStrength', 0/0)
  check(mod.getSettings().poleStrength == .3, 'NaN is ignored')
  mod.setSetting('poleStrength', -4)
  check(mod.getSettings().poleStrength > 0, 'and never zero or less')
end)
run('strength sliders multiply with categoryOverrides and toughness', function()
  mod.setSetting('categoryOverrides', { pole = { energy = 100000 } })
  local pole = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9); S.start()
  local v = S.vehicle(S.car); park(v, 0, -10)
  mod.setSetting('toughness', 2); mod.setSetting('poleStrength', .5)
  S.run(.1)
  check(mod.inspect().strength:find('100%.0 kJ'), mod.inspect().strength)
  mod.setSetting('poleStrength', 1)
  check(mod.inspect().strength:find('200%.0 kJ'), mod.inspect().strength)
  mod.setSetting('categoryOverrides', { pole = { disabled = true } })
  check(mod.inspect().breakable == false, 'a disabled category stays out of the index')
end)
run('slider moves with damaged objects', function()
  local pole = S.static('lamp_post.dae', 0, 0, .25, .25, 6); S.start()
  local v = S.vehicle(S.car)
  drive(v, 18, 0, 0, 2, 5)
  check(#state().damaged == 1 and pole.Z.z < .99999, 'the pole is worn and leans')
  mod.setSetting('poleStrength', 20)
  for _ = 1, 4 do drive(v, 18, 0, 0, 2, 5) end
  check(not S.broken(pole), 'it withstands more once poles are stronger')
  mod.setSetting('poleStrength', .05)
  S.run(1)
  check(not S.broken(pole), 'and does not fall over by itself when they are weaker than its damage')
  drive(v, 18, 0, 0, 2, 5)
  check(S.broken(pole), 'the next touch brings it down')
  mod.setSetting('breakPoles', false)
  mod.resetWorld()
  check(whole(pole), 'and repair works while poles are switched off')
end)

-------------------------------------------------------------------- repair
run('repair nearby', function()
  local near, tree, far = fence(0), S.tree('pine_small.dae', 12, 0, 8), fence(80); S.start()
  local v = S.vehicle(S.semi)
  drive(v, 90, 0); drive(v, 90, 12); drive(v, 90, 80, 0, 3)
  check(S.broken(near) and S.broken(tree) and S.broken(far), 'three objects broken')
  park(v, 0, -25)
  local before, reloads = pieces(), S.reloads
  check(mod.repairNearby() == 2, 'two are within 30 m')
  S.run(.05)
  check(whole(near) and whole(tree) and not whole(far), 'they are back and the third is not')
  check(S.reloads == reloads+1, 'with one collision rebuild')
  check(pieces() < before and pieces() == #state().debris and pieces() > 0, 'their pieces are gone, those of the third stay')
  for _, o in ipairs(S.created) do if not o.deleted and o.fields.shapeName:find('Stump') then check(false, 'a stump was left behind') end end
  check(mod._test.stats.broken == 1, 'one object is still counted as broken')
  check(mod.repairNearby() == 0, 'nothing more to do here')
  check(mod.repairNearby(200) == 1, 'a wider circle finds the rest')
  S.run(.05)
  check(whole(far) and pieces() == 0, 'all restored')
  v.parked = false
  drive(v, 90, 0); drive(v, 90, 12)
  check(S.broken(near) and S.broken(tree), 'repaired objects break again')
end)
run('repair nearby straightens worn objects', function()
  local pole = S.static('lamp_post.dae', 0, 0, .25, .25, 6); S.start()
  local v = S.vehicle(S.car)
  drive(v, 18, 0, 0, 2, 5)
  check(pole.Z.z < .99999, 'it leans')
  park(v, 0, -10)
  mod.repairNearby(); S.run(.1)
  check(whole(pole) and #state().damaged == 0 and mod._test.stats.damaged == 0, 'straight and strong again')
end)
run('undo the last crash', function()
  local row = {}
  for i = 1, 3 do row[i] = fence(0, i*4) end
  local early = fence(60); S.start()
  local v, other = S.vehicle(S.pickup), nil
  drive(v, 80, 60, 0, 4)
  drive(v, 90, 0, 4, 2)
  S.vehicles[2] = nil
  other = S.vehicle(S.car); S.aim(other, 0, 0, 90, -60)
  check(S.broken(early) and S.broken(row[1]) and S.broken(row[2]) and S.broken(row[3]), 'two crashes, one of three fences')
  v.vel = S.vec(); park(v, 0, -30)
  local reloads = S.reloads
  check(mod.undoLastBreak() == 3, 'undo takes back all three')
  S.run(.05)
  check(whole(row[1]) and whole(row[2]) and whole(row[3]) and S.broken(early), 'and leaves the earlier crash alone')
  check(S.reloads == reloads+1 and pieces() == #state().debris, 'one rebuild, their pieces are gone')
  check(mod.undoLastBreak() == 1, 'a second undo goes back further')
  S.run(.05)
  check(whole(early) and pieces() == 0 and #state().broken == 0, 'everything is back')
  check(mod.undoLastBreak() == 0 and S.messages[#S.messages] == 'Nothing to undo', 'then there is nothing left')
end)
run('undo prefers what the player broke', function()
  local mine, theirs = fence(0), fence(60); S.start()
  local v, ai = S.vehicle(S.car), S.vehicle(S.car)
  S.aim(ai, 0, 0, 90, 200)
  drive(v, 60, 0); park(v, 0, 40)
  drive(ai, 60, 60)
  check(S.broken(mine) and S.broken(theirs), 'traffic broke something after the player did')
  mod.undoLastBreak(); S.run(.05)
  check(whole(mine) and S.broken(theirs), 'the crash of the player is undone first')
  mod.undoLastBreak(); S.run(.05)
  check(whole(theirs), 'then the other one')
end)
run('a long drive is more than one crash', function()
  local list = {}
  for i = 1, 60 do list[i] = fence(0, i*5) end
  S.start()
  local v = S.vehicle(S.tank)
  drive(v, 72, 0, 5, 15.5)
  local broken = #state().broken
  local undone = mod.undoLastBreak()
  check(broken > 50 and undone > 5 and undone < broken-20, string.format('undo restores %d of %d fences', undone, broken))
end)
run('undo with the car still in the gap, then a pending repair', function()
  local wall, tree = S.static('garden_wall_panel.dae', 0, 0, 4, .3, 2.2), S.tree('pine_small.dae', 30, 0, 8); S.start()
  local v = S.vehicle(S.semi)
  drive(v, 90, 30, 0, 4); drive(v, 90, 0)
  local car = S.vehicle(S.car); S.vehicles = { car }; park(car, 0, 0)
  S.run(.1)
  check(mod.undoLastBreak() == 1, 'the wall is undone')
  S.run(1)
  check(not wall.hidden and not solid(wall), 'it shows but is not solid inside the car')
  check(#state().broken == 1 and S.broken(tree), 'the tree is the only broken object left')
  check(mod.undoLastBreak() == 1, 'undo during the pending repair takes the tree')
  S.run(1)
  check(whole(tree) and not solid(wall), 'the wall still waits')
  mod.repairNearby()
  S.run(.5)
  check(not solid(wall), 'repair nearby does not force it either')
  park(car, 0, -40)
  S.run(1)
  check(whole(wall) and pieces() == 0, 'it turns solid when the car has left')
end)
run('a paused game', function()
  local f, v = fence(0), S.vehicle(S.car); S.start()
  drive(v, 60, 0); park(v, 0, 20)
  mod.undoLastBreak()
  mod.onUpdate(.016, 0, .016)
  check(not f.hidden, 'undo works while the game is paused')
  mod.reindex()
  check(whole(f), 'and a re-scan does not lose the collision')
  drive(v, 0, 0, -30); v.parked = false
  drive(v, 60, 0); park(v, 0, 20)
  mod.undoLastBreak()
  editorOpen = true
  mod.onUpdate(.016, 0, .016)
  check(whole(f), 'nor does opening the editor')
end)
run('the editor restores everything whatever is pending', function()
  local wall, tree, pole = S.static('garden_wall_panel.dae', 0, 0, 4, .3, 2.2), S.tree('pine_small.dae', 30, 0, 8), S.static('lamp_post.dae', 60, 0, .25, .25, 6)
  mod.setSetting('autoRepair', true); mod.setSetting('autoRepairDelay', 5); mod.setSetting('repairOnReset', true)
  S.start()
  local v = S.vehicle(S.semi)
  for _, x in ipairs({ 0, 30, 60 }) do S.aim(v, 90, 8, 90, x); mod.getSettings().repairOnReset = false; S.run(1) end
  mod.getSettings().repairOnReset = true
  local car = S.vehicle(S.car); S.vehicles = { car }; park(car, 0, 0)
  mod.undoLastBreak(); mod.repairNearby(20)
  mod.onVehicleResetted(car.id)
  editorOpen = true
  S.run(.05)
  check(whole(wall) and whole(tree) and whole(pole) and pieces() == 0, 'at once, even with a car in the way')
  mod.repairNearby(); mod.undoLastBreak()
  S.run(1)
  check(whole(wall) and #state().broken == 0, 'and the commands are harmless there')
end)

-------------------------------------------------------------------- automatic repair
run('automatic repair', function()
  local f, tree = fence(0), S.tree('pine_small.dae', 0, 8, 8); S.start()
  local v = S.vehicle(S.semi)
  drive(v, 90, 0, 0, 2); park(v, 0, 300)
  S.run(200, 20)
  check(S.broken(f) and S.broken(tree), 'is off by default')
  mod.setSetting('autoRepair', true); mod.setSetting('autoRepairDelay', 20)
  mod.resetWorld(); v.parked = false
  drive(v, 90, 0, 0, 2); park(v, 0, 300)
  local reloads
  S.run(12, 20)
  check(S.broken(f) and S.broken(tree), 'waits for its time')
  reloads = S.reloads
  S.run(14, 20)
  check(whole(f) and whole(tree) and pieces() == 0, 'then both are back without pieces')
  check(S.reloads == reloads+1, 'in one rebuild')
end)
run('automatic repair with a car parked in the spot', function()
  mod.setSetting('autoRepair', true); mod.setSetting('autoRepairDelay', 5); mod.setSetting('autoRepairDistance', 10)
  local wall, far = S.static('garden_wall_panel.dae', 0, 0, 4, .3, 2.2), fence(100); S.start()
  local v = S.vehicle(S.semi)
  drive(v, 90, 0); drive(v, 90, 100)
  local car = S.vehicle(S.car); park(v, 0, 300); park(car, 0, 0)
  S.run(60, 20)
  check(whole(far) and S.broken(wall) and wall.hidden, 'only the free place is repaired')
  park(car, 0, 5.5)
  S.run(20, 20)
  check(S.broken(wall), 'a car close by still keeps it back')
  park(car, 0, 60)
  S.run(20, 20)
  check(whole(wall), 'it returns after the car has gone')
end)
run('automatic repair straightens and waits for storms', function()
  mod.setSetting('autoRepair', true); mod.setSetting('autoRepairDelay', 5)
  local pole, sign = S.static('lamp_post.dae', 0, 0, .25, .25, 6), S.static('sign_yield.dae', 6, 0, .8, .1, 2.6); S.start()
  local v = S.vehicle(S.car)
  drive(v, 18, 0, 0, 2, 5); park(v, 0, 300)
  mod.getSettings().breakPoles = false
  wind(95, 15)
  check(S.broken(sign), 'the storm keeps the sign down')
  mod.getSettings().breakPoles = true
  S.run(20, 20)
  check(whole(sign) and whole(pole) and #state().damaged == 0, 'both are fine after it has passed')
end)
run('repair on vehicle reset', function()
  local f = fence(0); S.start()
  local v, ai = S.vehicle(S.car), S.vehicle(S.car)
  S.aim(ai, 0, 0, 90, 200)
  drive(v, 60, 0)
  mod.onVehicleResetted(v.id); S.run(1)
  check(S.broken(f), 'is off by default')
  mod.setSetting('repairOnReset', true)
  mod.onVehicleResetted(ai.id); S.run(1)
  check(S.broken(f), 'traffic does not trigger it')
  local reloads = S.reloads
  S.run(1, 60, function() mod.onVehicleResetted(v.id) end)
  check(S.reloads == reloads and S.broken(f), 'holding the key does not repair over and over')
  S.run(.5)
  check(whole(f) and S.reloads == reloads+1, 'one repair afterwards')
end)
run('level change', function()
  mod.setSetting('autoRepair', true); mod.setSetting('autoRepairDelay', 5); mod.setSetting('repairOnReset', true)
  local f = fence(0); S.start()
  local v = S.vehicle(S.car)
  drive(v, 60, 0)
  mod.setProtected('/levels/test/art/shapes/statue.dae')
  local total = mod.getStatistics().total
  check(total == 1, 'one object counted')
  mod.onVehicleResetted(v.id)
  mod.onClientEndMission()
  S.statics, S.vehicles = {}, {}
  mod.onClientPostStartMission()
  local reloads = S.reloads
  S.run(30, 20)
  check(#state().broken == 0 and S.reloads == reloads and mod.undoLastBreak() == 0, 'nothing of the old level is repaired later')
  check(mod.getStatistics().total == total and mod.isProtected('levels/test/art/shapes/statue.dae'), 'statistics and protection go on')
end)

-------------------------------------------------------------------- statistics
run('statistics', function()
  local f, tree, pole = fence(0), S.tree('pine_small.dae', 30, 0, 8), S.static('street_light_a.dae', 60, 0, .3, .3, 7); S.start()
  local v, ai = S.vehicle(S.pickup), S.vehicle(S.car)
  S.aim(ai, 0, 0, 90, 300)
  drive(v, 60, 0); drive(v, 100, 30); drive(v, 80, 60)
  local s = mod.getStatistics()
  check(s.total == 3 and s.byPlayer == 3 and s.groups.fences == 1 and s.groups.trees == 1 and s.groups.poles == 1, 'three objects in their groups')
  check(s.hardest.id == 'tree' and math.abs(s.hardest.speed*3.6-100) < 12, string.format('hardest hit: %s at %.0f km/h', s.hardest.id, s.hardest.speed*3.6))
  check(s.cost > 1000 and s.cost < 10000, string.format('damage estimate of %.0f', s.cost))
  mod.resetWorld()
  check(mod.getStatistics().total == 3, 'repair does not change the numbers')
  drive(ai, 60, 0)
  s = mod.getStatistics()
  check(s.total == 4 and s.byPlayer == 3, 'traffic counts separately')
  mod.resetStatistics()
  s = mod.getStatistics()
  check(s.total == 0 and s.cost == 0 and not s.hardest, 'reset')
  S.reset(); fence(0); S.start()
  wind(95, 4)
  s = mod.getStatistics()
  check(s.total == 1 and s.byPlayer == 0 and not s.hardest, 'wind breaks things without a hardest hit')
end)
run('message for a big crash', function()
  local function count()
    local n = 0
    for _, m in ipairs(S.messages) do if m:find('Big crash') then n = n+1 end end
    return n
  end
  local list = {}
  for i = 1, 24 do list[i] = fence(math.floor((i-1)/6)*30, (i-1)%6*4) end
  S.start()
  local v = S.vehicle(S.tank)
  drive(v, 60, 0, 0, 2)
  check(#state().broken == 6 and count() == 0, 'not while things still break')
  v.vel = S.vec(); S.run(2)
  check(count() == 1, S.messages[#S.messages])
  drive(v, 60, 30, 0, 2); v.vel = S.vec(); S.run(4)
  check(count() == 1, 'not again within 20 seconds')
  S.run(20)
  mod.setSetting('notifyCollapses', false)
  drive(v, 60, 60, 0, 2); v.vel = S.vec(); S.run(24)
  check(count() == 1, 'nor with messages switched off')
  mod.setSetting('notifyCollapses', true)
  drive(v, 60, 90, 0, 2); v.vel = S.vec(); S.run(4)
  check(count() == 2, 'but for a later one')
end)

-------------------------------------------------------------------- protection
run('protected objects', function()
  local a, b = S.static('odd_name_17.dae', 0, 0, 1, 1, 1), S.static('odd_name_17.dae', 30, 0, 1, 1, 1)
  local other = S.static('odd_name_18.dae', 60, 0, 1, 1, 1); S.start()
  local v = S.vehicle(S.pickup)
  drive(v, 90, 0)
  check(S.broken(a), 'broke before')
  mod.setProtected('\\Levels\\Test\\art\\shapes\\ODD_name_17.dae')
  check(files[SETTINGS].protectedShapes['levels/test/art/shapes/odd_name_17.dae'] == true, 'saved for its shape file')
  check(S.broken(a), 'a broken one stays broken')
  drive(v, 90, 30); drive(v, 90, 60)
  check(not S.broken(b) and #state().damaged == 0 and S.broken(other), 'others of its kind now hold')
  mod.undoLastBreak(); mod.undoLastBreak(); S.run(.05)
  check(whole(a), 'undo still brings the broken one back')
  drive(v, 90, 0)
  check(not S.broken(a), 'and then it holds as well')
  wind(80, 6)
  check(not S.broken(a) and not S.broken(b), 'tornado wind leaves protected objects alone')
  mod.setProtected('levels/test/art/shapes/odd_name_17.dae', false)
  drive(v, 90, 30)
  check(S.broken(b) and not mod.isProtected('/levels/test/art/shapes/odd_name_17.dae'), 'until the protection is removed')
end)
run('protecting trees, a shed and a worn pole', function()
  local tree, shed, pole = S.tree('pine_small.dae', 0, 0, 8), S.static('garden_shed.dae', 30, 0, 4, 3, 2.6), S.static('lamp_post.dae', 60, 0, .25, .25, 6)
  local bush = S.item('bush_small.dae', 90, 0, 1, 1, 1); S.start()
  local v = S.vehicle(S.car)
  drive(v, 18, 60, 0, 2, 5)
  check(#state().damaged == 1, 'the pole is worn')
  local lean = pole.Z.z
  for _, shape in ipairs({ 'art/shapes/trees/pine_small.dae', 'levels/test/art/shapes/garden_shed.dae', 'levels/test/art/shapes/lamp_post.dae', 'art/shapes/bush_small.dae' }) do mod.setProtected(shape) end
  v = S.vehicle(S.semi); S.vehicles = { v }
  for _, x in ipairs({ 0, 30, 60, 90 }) do drive(v, 70, x) end
  wind(90, 8, 45)
  check(#state().broken == 0 and pole.Z.z == lean, 'neither a truck nor a storm breaks or bends them')
  v.pos = S.vec(60, -30, 0); v.vel = S.vec()
  mod.repairNearby(); S.run(.1)
  check(whole(pole), 'the worn pole can be repaired')
end)

-------------------------------------------------------------------- old and damaged settings files
run('settings files', function()
  json[SETTINGS] = { toughness = 2, categoryOverrides = { tree = { energyScale = .5 } }, affectForest = false, debrisLifetime = 60 }
  mod.onExtensionLoaded()
  local s = mod.getSettings()
  check(s.toughness == 2 and s.categoryOverrides.tree.energyScale == .5 and s.affectForest == false and s.debrisLifetime == 60, 'a file of an older version is read')
  check(s.treeStrength == 1 and s.breakTrees and s.debrisDetail == 1 and next(s.protectedShapes) == nil and not s.autoRepair, 'new settings get their defaults')
  json[SETTINGS] = { debrisDetail = 7, treeStrength = 'x', breakPoles = 'no', repairRadius = -3, autoRepairDelay = 0/0,
    protectedShapes = { '/a.dae', ['/B/c.dae'] = true, ['d.dae'] = false, [3] = true } }
  mod.onExtensionLoaded()
  local count = 0
  for _ in pairs(s.protectedShapes) do count = count+1 end
  check(s.debrisDetail == 1 and s.treeStrength == 1 and s.breakPoles == true and s.repairRadius == 5 and s.autoRepairDelay == 60, 'nonsense is limited or ignored')
  check(count == 1 and mod.isProtected('b/c.dae'), 'only usable shapes are protected')
  json[SETTINGS] = nil
end)

-------------------------------------------------------------------- inspector
function ColorF(...) return { ... } end
local lines = 0
debugDrawer = { drawLine = function() lines = lines+1 end, drawTextAdvanced = function() end }
run('inspector in front of the vehicle', function()
  local pole, sign = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9), S.static('sign_yield.dae', 3, -14, .8, .1, 2.6); S.start()
  local v = S.vehicle(S.car); S.aim(v, 0, 8); S.run(.3)
  local info = mod.inspect()
  check(info and info.category == 'pole' and info.kind == 'Pole or lamp post' and info.rec.obj == pole, 'finds the pole ahead, not the nearer sign')
  check(info.verdict:find('standing still') and info.needed > 8 and info.needed < 25, string.format('needs %.1f m/s', info.needed))
  local need = info.needed
  local function verdict(speed)
    S.aim(v, speed*3.6, 12); mod.onUpdate(.25, .25, .25)
    return mod.inspect().verdict
  end
  check(verdict(need*1.1):find('would break'), 'would break')
  check(verdict(need*.6):find('would bend'), 'would bend')
  check(verdict(1.3):find('would hold'), 'would hold')
  mod.setSetting('breakPoles', false)
  check(mod.inspect().verdict:find('switched off'), 'switched off')
  mod.setSetting('breakPoles', true)
  mod.setProtected(info.shape)
  check(mod.inspect().protected and mod.inspect().verdict:find('Protected'), 'protected')
end)
run('inspector agrees with what happens', function()
  local shapes = { { 'utility_pole_wood.dae', .35, .35, 9 }, { 'concrete_barrier.dae', 3, .6, .9 }, { 'garden_wall_panel.dae', 4, .3, 2.2 }, { 'dumpster_a.dae', 2, 1.2, 1.4 },
    { 'guardrail_4m.dae', 4, .3, .8 }, { 'garden_shed.dae', 3, 2.5, 2.6 }, { 'street_light_a.dae', .3, .3, 7 } }
  for _, s in ipairs(shapes) do
    S.reset()
    local o = S.static(s[1], 0, 0, s[2], s[3], s[4]); S.start()
    local v = S.vehicle(S.pickup); S.aim(v, 0, 8); S.run(.3)
    local need = mod.inspect().needed
    local function test(speed) mod.resetWorld(); S.run(1.2); S.aim(v, speed*3.6, 8); S.run(3); return S.broken(o) ~= nil end
    check(not test(need*.8) and test(need*1.25), string.format('%s breaks at about %.0f km/h', s[1], need*3.6))
  end
end)
run('inspector on very strong and invisible things', function()
  S.static('bridge_long.dae', 0, 0, 14, 10, 7); S.static('invisible_wall.dae', 200, 0, 12, 1, 3)
  local building = S.static('hotel_tall.dae', 100, 0, 30, 30, 40); S.start()
  local v = S.vehicle(S.car); S.aim(v, 0, 5); S.run(.3)
  local info = mod.inspect()
  check(info and info.breakable and info.category == 'bridge' and info.advice:find('Several hard hits'), 'a bridge is more than one hit')
  S.aim(v, 0, 5, 90, 200); S.run(.3)
  info = mod.inspect()
  check(info and not info.breakable and info.name == 'invisible_wall.dae', 'an invisible wall never breaks')
  S.aim(v, 0, 5, 90, 100); S.run(.3)
  check(mod.inspect().category == 'structure' and mod.inspect().advice:find('Several hard hits'), 'nor is a tall building one')
  S.aim(v, 0, 5, 90, 1000); S.run(.3)
  check(mod.inspect() == nil, 'nothing in an empty field')
  check(mod.inspect('camera') == nil, 'and no camera is no problem')
end)
run('inspector through the camera', function()
  local tree, house = S.tree('pine_small.dae', 0, 60, 8), S.static('house_01.dae', 40, 60, 10, 10, 6); S.start()
  S.tree('oak_medium.dae', 1.5, 61, 9); S.start()
  local dir = S.vec(0, 1, 0)
  core_camera = { getPosition = function() return S.vec(0, 0, 2) end, getQuat = function() return setmetatable({}, { __mul = function() return dir end }) end }
  local info = mod.inspect('camera')
  check(info and info.category == 'tree' and info.rec.item == tree, 'finds the tree in the middle of the view')
  local a = math.atan2(40, 60); dir = S.vec(math.sin(a), math.cos(a), 0)
  info = mod.inspect('camera')
  check(info and info.category == 'structure' and info.verdict:find('Get into a vehicle'), 'and a house without a vehicle')
  core_camera = nil
end)

-------------------------------------------------------------------- window
local stack, shown, press, set, failing, opened, tab = {}, {}, {}, {}, nil, {}, 'General'
local closers = { End = 'Begin', EndTabBar = 'BeginTabBar', EndTabItem = 'BeginTabItem', EndCombo = 'BeginCombo', EndTooltip = 'BeginTooltip',
  EndDisabled = 'BeginDisabled', PopItemWidth = 'PushItemWidth', PopTextWrapPos = 'PushTextWrapPos' }
local widgets = {}
local function widget(name, body)
  widgets[name] = function(...)
    if failing == name then error('broken widget') end
    return body(...)
  end
end
local function opener(name, result) widget(name, function(...) local r = result(...); if r ~= false then stack[#stack+1] = name end; return r end) end
for close, open in pairs(closers) do
  widget(close, function() assert(stack[#stack] == open, close..' without '..open); stack[#stack] = nil end)
end
local collapsed, tooltip = false, false
widget('Begin', function(title, ptr, flags) stack[#stack+1] = 'Begin'; if press.close then ptr[0] = false end; return not collapsed end)
opener('BeginTabBar', function() return true end)
opener('BeginTabItem', function(label) return label == tab end)
opener('BeginCombo', function(label, preview) shown[#shown+1] = label..': '..preview; return opened[label] == true end)
opener('BeginTooltip', function() end)
opener('BeginDisabled', function() end)
opener('PushItemWidth', function() end)
opener('PushTextWrapPos', function() end)
widget('IsItemHovered', function() return tooltip end)
widget('GetFontSize', function() return 16 end)
widget('Separator', function() end); widget('SameLine', function() end)
for _, name in ipairs({ 'Text', 'TextWrapped' }) do widget(name, function(s) assert(type(s) == 'string' and not s:find('%%')); shown[#shown+1] = s end) end
for _, name in ipairs({ 'BoolPtr', 'FloatPtr', 'IntPtr' }) do widget(name, function(v) return { [0] = v } end) end
local function input(kind) return function(label, p) shown[#shown+1] = label; if set[label] ~= nil then assert(type(p[0]) == kind); p[0] = set[label]; set[label] = nil return true end end end
widget('Checkbox', input('boolean')); widget('SliderFloat', input('number')); widget('SliderInt', input('number'))
widget('Button', function(label) shown[#shown+1] = label; if press[label] then press[label] = nil return true end end)
widget('Selectable1', function(label, selected) if press[label] then press[label] = nil return true end end)
widget('CollapsingHeader1', function() return true end)
widgets.WindowFlags_AlwaysAutoResize = 64

local function frame(seconds)
  shown = {}
  S.run(seconds or .02)
  assert(#stack == 0, 'unbalanced: '..table.concat(stack, ' '))
end
local function sees(pattern) for _, s in ipairs(shown) do if s:find(pattern) then return true end end return false end
local function openWindow() ui_imgui = widgets; mod.toggleWindow(); tab = 'General' end
local function closeWindow() mod.toggleWindow(); ui_imgui = nil end

run('window: every page works', function()
  local pole = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9); fence(30); S.start()
  local v = S.vehicle(S.car)
  drive(v, 60, 30); S.aim(v, 0, 8); S.run(.3)
  openWindow()
  frame(); check(sees('Preset: Realistic') and sees('^Broken: 1') and sees('Your vehicle: 1500 kg'), 'general page')
  opened.Preset, press['Tough world'] = true, true
  frame(); frame()
  check(mod.getPreset() == 'tough' and sees('Preset: Tough world'), 'choosing a preset')
  opened.Preset = nil
  set['Amount of small pieces'] = .5
  frame()
  check(mod.getSettings().debrisDetail == .5 and files[SETTINGS].debrisDetail ~= .5, 'debris detail counts at once')
  frame(1); check(files[SETTINGS].debrisDetail == .5, 'and is saved a moment later')
  tab = 'Strength'; set['##breakTrees'], set['Poles & lights'] = false, 2.5
  frame(); check(mod.getSettings().breakTrees == false and mod.getSettings().poleStrength == 2.5, 'strength page')
  tooltip = true; frame(); tooltip = false
  tab = 'Repair'; set['Repair by itself after a while'] = true
  frame(); frame(); check(mod.getSettings().autoRepair and sees('Time after the crash'), 'repair page')
  tab = 'Statistics'
  frame(); check(sees('^Broken so far: 1 %(1 by you%)') and sees('Fences & signs: 1') and sees('^Estimated damage: %$%d') and sees('^Hardest hit: Fence at %d+ km/h'), 'statistics page')
  press['Start counting again'] = true
  frame(); frame(); check(sees('^Broken so far: 0'), 'counting again')
  tab = 'Inspect'
  lines = 0
  frame(); check(sees('utility_pole_wood') and sees('Taken for: Pole or lamp post') and lines > 0, 'inspect page with an outline')
  check(sees('^Last broken: wood_picket_fence%.dae %(Fence%)'), 'and the last broken object')
  press['Never break this kind'] = true
  frame(); frame(.05); check(mod.isProtected(pole.fields.shapeName) and sees('Let this kind break again') and sees('Protected kinds of objects: 1'), 'protect button')
  press['Let this kind break again'] = true
  frame(); frame(.05); check(not mod.isProtected(pole.fields.shapeName) and sees('Never break this kind'), 'and back')
  press['Never break that kind again'] = true
  frame(); check(mod.isProtected('levels/test/art/shapes/wood_picket_fence.dae'), 'protecting what broke last')
  opened['Look at'], press['Middle of the camera view'] = true, true
  frame(); frame(); check(sees('Nothing to see here'), 'camera without a camera')
  press['In front of my vehicle'] = true; frame(); opened['Look at'] = nil
  tab = 'Advanced'; set['Most pieces at once'] = 77
  frame(); check(mod.getSettings().maxDebris == 77 and sees('Breakable static objects: 2'), 'advanced page')
  local broken = #state().broken
  press['Reset settings'] = true
  frame(); check(mod.getPreset() == 'realistic' and mod.getSettings().breakTrees and mod.isProtected('levels/test/art/shapes/wood_picket_fence.dae'), 'reset keeps the protected objects')
  check(#state().broken == broken, 'and repairs nothing when it does not have to')
  mod.setSetting('affectStructures', false)
  press['Reset settings'] = true
  frame(); check(mod.getSettings().affectStructures and #state().broken == 0, 'but scans again when needed')
  press['Remove all protection'] = true; tab = 'Inspect'
  frame(); check(next(mod.getSettings().protectedShapes) == nil, 'all protection removed')
  closeWindow()
end)
run('window: the buttons at the top', function()
  local a, b, c = fence(0), fence(30), fence(200); S.start()
  local v = S.vehicle(S.car)
  drive(v, 60, 200, 0, 4); drive(v, 60, 30, 0, 4); drive(v, 60, 0); park(v, 0, 20)
  openWindow()
  press['Undo last crash'] = true; frame()
  check(whole(a) and S.broken(b), 'undo last crash')
  press['Repair nearby'] = true; mod.setSetting('repairRadius', 50); frame()
  check(whole(b) and S.broken(c), 'repair nearby')
  press['Repair world'] = true; frame()
  check(whole(c), 'repair world')
  press.close = true; frame(); press.close = nil
  shown = {}; S.run(.1)
  check(#shown == 0, 'closed with its own button')
  ui_imgui = nil
end)
run('window: one widget after another is missing or fails', function()
  fence(0); S.start()
  local v = S.vehicle(S.car); S.aim(v, 0, 8); S.run(.3)
  mod.setSetting('breakTrees', false)
  local names = {}
  for name in pairs(widgets) do if name ~= 'Begin' and name ~= 'End' then names[#names+1] = name end end
  local bad, closed = 0, 0
  for _, name in ipairs(names) do
    for _, how in ipairs(closers[name] and { 'missing' } or { 'missing', 'failing' }) do
      local saved = widgets[name]
      if how == 'missing' then widgets[name] = nil elseif type(saved) == 'function' then failing = name end
      openWindow()
      for _, hover in ipairs({ false, true }) do
        tooltip = hover
        for _, page in ipairs({ 'General', 'Strength', 'Repair', 'Statistics', 'Inspect', 'Advanced' }) do
          tab, stack, shown = page, {}, {}
          opened.Preset = true
          S.run(.05)
          if #stack > 0 then bad = bad+1; print('        '..how..' '..name..' leaves '..table.concat(stack, ' ')) end
          if #shown == 0 then closed = closed+1; print('        '..how..' '..name..' empties '..page) end
        end
      end
      widgets[name], failing, tooltip, opened.Preset = saved, nil, false, nil
      closeWindow()
    end
  end
  check(bad == 0, 'begin and end stay balanced')
  check(closed == 0, 'and the window stays usable')
  S.logs = {}
end)
run('window: collapsed or closed it costs nothing', function()
  for i = 1, 40 do fence(i*4) end
  S.start()
  local v = S.vehicle(S.car); S.aim(v, 0, 8); S.run(.3)
  openWindow(); collapsed = true
  frame(); check(#shown == 0, 'collapsed')
  collapsed = false
  tab = 'Inspect'; frame()
  closeWindow()
  lines = 0
  local rays, queries = S.rays, S.forestQueries
  for _ = 1, 600 do mod.onUpdate(1/60, 0, 1/60) end
  check(lines == 0 and S.rays == rays and S.forestQueries == queries, 'no rays, queries or outlines')
  collectgarbage(); collectgarbage('stop')
  local before = collectgarbage('count')
  for _ = 1, 1000 do mod.onUpdate(1/60, 0, 1/60) end
  local used = collectgarbage('count')-before
  collectgarbage('restart')
  check(used < 400, string.format('%.0f bytes per frame', used*1.024))
end)
run('radial menu', function()
  local entries = {}
  core_quickAccess = { addEntry = function(e) entries[e.uniqueID] = e end }
  mod.onRegisterQuickAccessMenus()
  local f = fence(0); S.start()
  local v = S.vehicle(S.car); drive(v, 60, 0); park(v, 0, 20)
  check(entries['destructibleWorld:menu']['goto'] == entries['destructibleWorld:undo'].level, 'has its own page')
  local result = entries['destructibleWorld:undo'].onSelect(); S.run(.05)
  check(whole(f) and result[1] == 'hide', 'undo from the controller')
  core_quickAccess = nil
end)

print(failures == 0 and '\nAll feature scenarios passed.' or '\n'..failures..' failed')
os.exit(failures == 0 and 0 or 1)
