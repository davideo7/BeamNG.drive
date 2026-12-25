-- Measures the mod's own cost offline. Run from the Destructible World folder with
--   luajit tests/perf.lua          (add -joff before the file for the interpreter)
-- 'mean' and 'worst' leave out the rebuild of the simulator's collision, which has
-- nothing to do with the game's. 'mod' garbage leaves out what the simulator allocates
-- inside its own functions, and 'calls' counts how often the mod calls into the engine.
local S = dofile('tests/sim.lua'); S.load()
local clock = os.clock
local DT = 1/60

-------------------------------------------------------------------- what the engine side costs
local calls, engineKb, inside, rebuild = 0, 0, false, 0
local function kb() return collectgarbage('count') end
local function done(kb0, ...) inside = false; engineKb = engineKb+kb()-kb0; return ... end
local counting = false
local function counted(fn)
  return function(...)
    if not counting or inside then return fn(...) end
    calls, inside = calls+1, true
    return done(kb(), fn(...))
  end
end
local function count(t, ...)
  for _, name in ipairs({ ... }) do t[name] = counted(t[name]) end
end
do
  local object, vehicle = getmetatable(createObject('TSStatic')), getmetatable(S.vehicle(S.car))
  count(object, 'getID', 'getField', 'setField', 'getName', 'postApply', 'setHidden', 'getPosition', 'setPosition', 'getScale', 'setPosRot',
    'getTransform', 'getObjBox', 'getWorldBox', 'registerObject', 'delete')
  count(vehicle, 'getID', 'getVelocity', 'getPosition', 'getDirectionVector', 'getInitialLength', 'getInitialWidth', 'getInitialHeight',
    'getSpawnWorldOOBB', 'queueLuaCommand')
  local tree, item = S.tree, S.item
  local function watched(make) return function(...)
    local t = make(...)
    -- the simulator works these out anew each time, the game just reads them
    local box, transform = t:getWorldBox(), t:getTransform()
    function t:getWorldBox() return box end
    function t:getTransform() return transform end
    count(t, 'getKey', 'getPosition', 'getScale', 'getData', 'getWorldBox', 'getTransform')
    return t
  end end
  S.tree, S.item = watched(tree), watched(item)
  count(core_forest.getForestObject():getData(), 'getItemsCircle', 'removeItem', 'addItem')
  count(Engine, 'castRay')
  count(be, 'getSurfaceHeightBelow')
  local reload = be.reloadStaticCollision
  be.reloadStaticCollision = counted(function(...)
    local t = clock(); reload(...); rebuild = rebuild+clock()-t
  end)
end

-- before(frame) runs outside the measurement, also(frame) inside it
local function measure(name, frames, before, also)
  local worst, total, cost, rays, garbage, modGarbage, n = 0, 0, 0, 0, 0, 0, 0
  collectgarbage(); collectgarbage('stop')
  for f = 1, frames do
    if before then before(f) end
    S.rays, calls, engineKb, rebuild = 0, 0, 0, 0
    -- Counting costs time, so only every fifth frame is counted and the others are timed.
    counting = f%5 == 0
    local m, t = kb(), clock()
    if also then also(f) end
    S.mod.onUpdate(DT, DT, DT)
    local d = (clock()-t-rebuild)*1000
    m = kb()-m
    rays = rays+S.rays
    if counting then
      n, cost, garbage, modGarbage = n+1, cost+calls, garbage+m, modGarbage+m-engineKb
    else
      total, worst = total+d, math.max(worst, d)
    end
    counting = false
    if f%200 == 0 then collectgarbage('restart'); collectgarbage(); collectgarbage('stop') end
  end
  collectgarbage('restart')
  print(string.format('%-36s mean %.3f  worst %6.2f ms   garbage %6.1f kB (mod %6.1f)   calls %6.1f   rays %5.1f',
    name, total/(frames-n), worst, garbage/n, modGarbage/n, cost/n, rays/frames))
end

-------------------------------------------------------------------- level load and open country
local function world(n)
  S.reset(); math.randomseed(3)
  for i = 1, n do
    local x, y = math.random(-600, 600), math.random(-600, 600)
    if i%4 == 0 then S.static('house_01.dae', x, y, 10, 10, 6)
    elseif i%4 == 1 then S.static('wood_picket_fence.dae', x, y, 3, .1, 1.1)
    elseif i%4 == 2 then S.static('utility_pole_wood.dae', x, y, .3, .3, 9)
    else S.static('road_sign_a.dae', x, y, .6, .1, 2.4) end
  end
  collectgarbage(); collectgarbage('stop')
  local t = clock(); S.mod.reindex(); t = clock()-t
  local boxes = clock()
  for _, o in ipairs(S.statics) do o:getWorldBox(); o:getObjBox() end
  boxes = clock()-boxes
  collectgarbage('restart')
  print(string.format('index %d statics: %.0f ms, about %.0f ms of it in the simulator', n, t*1000, boxes*1000))
  S.start()
end
local function roll(limit) return function()
  for _, v in ipairs(S.vehicles) do
    v.pos = v.pos+v.vel*DT
    if v.pos.x > limit then v.pos.x = -limit end
    if v.pos.y > limit then v.pos.y = -limit end
  end
end end
local function vehicles(n, place, speed, trucks)
  for i = 1, n do
    local v = S.vehicle(trucks and i%4 == 0 and S.semi or S.car)
    local heading, x, y = place(i)
    S.aim(v, 0, 0, heading, x, y)
    v.vel, v.parked = v.dir*speed, speed == 0
  end
end

world(8000)
measure('no vehicles', 600)
vehicles(20, function(i) return 0, i*20-200, 3 end, 0)
measure('20 parked', 600)
for _, v in ipairs(S.vehicles) do v.parked = false; v.vel = v.dir*20 end
measure('20 moving through everything', 600, roll(550))
local d = S.mod._test.state(); print('  broken', #d.broken, 'debris', #d.debris)
for _, v in ipairs(S.vehicles) do v.vel = v.vel*0; S.mod.onVehicleResetted(v.id) end
measure('settled debris, vehicles stopped', 600)
local gust = { x = 20, y = 5, z = 5 } -- too weak to break anything, so that every pass is alike
measure('storm, wind load every 21 frames', 1200, nil, function(f)
  if f%21 == 0 then S.mod.applyWind({ { x = 0, y = 0, z = 0, radius = 60 } }, function() return gust end, .35) end
end)

-------------------------------------------------------------------- situations
S.reset(); math.randomseed(3)
for i = 1, 24000 do
  local x, y = math.random()*200-100, math.random()*1200-600
  if math.abs(x) > 3.5 then
    if i%3 == 0 then S.tree('pine_small.dae', x, y, 9) else S.item('bush_a.dae', x, y, 1.4, 1.4, 1.2) end
  end
end
S.start()
vehicles(1, function() return 90, 0, -550 end, 25)
measure('dense forest, 1 car on a track', 1200, roll(550))
vehicles(9, function(i) return 90, 0, -500+i*100 end, 25)
measure('dense forest, 10 cars on a track', 1200, roll(550))

local function street()
  S.reset(); math.randomseed(3)
  for y = -600, 600, 12 do
    for side = -1, 1, 2 do
      S.static('street_light_a.dae', side*4.6, y, 0, 0, 0, side > 0 and 180 or 0, S.streetlight(7, 3))
      S.static('sign_yield.dae', side*4.4, y+3, .7, .06, 2.4)
      S.static('wood_picket_fence.dae', side*5.2, y+7, 0, 0, 0, 90, S.picket(6))
      S.static('house_01.dae', side*14, y, 10, 10, 6)
      S.item('hedge_a.dae', side*7, y+5, 5, 1.2, 1.4, 45)
    end
  end
  S.start()
end
street()
vehicles(20, function(i) return 90, i%2 == 0 and 2 or -2, -590+i*55 end, 14, true)
measure('20 cars on a street with objects', 1200, roll(590))
vehicles(40, function(i) return 90, i%2 == 0 and 3.6 or -3.6, -590+i*28 end, 0)
for i = 1, 20 do S.vehicles[i].parked = true; S.vehicles[i].vel = S.vec(); S.mod.onVehicleResetted(S.vehicles[i].id) end
measure('60 parked along a street', 600)

S.reset()
for i = 0, 300 do S.static('wood_picket_fence.dae', 0, i*4-580, 0, 0, 0, 0, S.picket(3)) end
S.start()
vehicles(1, function() return 90, 0, -590 end, 20)
measure('mowing down a row of fences', 900, function() roll(1e9)() end)
d = S.mod._test.state(); print('  broken', #d.broken, 'debris', #d.debris)

S.reset()
for i = -10, 10 do S.static('concrete_wall.dae', 0, i*8, 8, .3, 3, 90) end
for i = -20, 20 do S.static('wood_picket_fence.dae', 1.2, i*4, 0, 0, 0, 90, S.picket(3)) end
S.start()
vehicles(1, function() return 90, -1.2, -70 end, 8)
-- rubs along the wall: the speed jitters like that of a body scraping over a surface
measure('scraping along a wall', 900, function(f)
  local v = S.vehicles[1]
  v.vel = S.vec(f%2 == 0 and .5 or -.5, 8+(f%3-1)*.4, 0)
  v.pos = S.vec(-1.2, -70+(f*8*DT)%140, 0)
end)
measure('leaning on a wall, wheels spinning', 900, function(f)
  local v = S.vehicles[1]
  v.vel, v.pos = S.vec(f%2 == 0 and .6 or -.6, .2, 0), S.vec(-1.15, 0, 0)
end)
