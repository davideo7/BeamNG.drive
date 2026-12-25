-- Measures what broken pieces cost offline: while objects break, while the pieces fall, and
-- once they lie still. Run from the Destructible World folder with luajit tests/perf_debris.lua.
local S = dofile('tests/sim.lua')
function jsonReadFile(path)
  if not path:find('^/art/') then return end
  local f = assert(io.open('mod'..path)); local text = f:read('*a'); f:close()
  return loadstring('return '..text:gsub('%[', '{'):gsub('%]', '}'):gsub('("[%w_]+")%s*:', '[%1]='))()
end
S.load()
local mod = S.mod
local shapes = { { 'wood_picket_fence.dae', 3, .1, 1.1 }, { 'crate_wood.dae', 1, 1, 1 }, { 'brick_wall.dae', 4, .3, 2.2 }, { 'concrete_wall_panel.dae', 4, .3, 2.5 },
  { 'house_01.dae', 10, 9, 6 }, { 'garden_shed.dae', 3.2, 2.7, 2.6 }, { 'sign_yield.dae', .8, .1, 2.6 }, { 'window_standalone.dae', 1.4, .1, 1.2 } }

local function tally()
  local alive, moving, solid = 0, 0, 0
  for _, d in ipairs(mod._test.state().debris) do
    if not d.dead then alive = alive+1; if not d.settled then moving = moving+1 end; if d.solid then solid = solid+1 end end
  end
  return alive, moving, solid
end
local function measure(name, frames, before)
  collectgarbage(); collectgarbage('stop')
  local worst, total, mem, made, most, spawned = 0, 0, collectgarbage('count'), #S.created, 0, 0
  S.rays = 0
  for f = 1, frames do
    if before then before(f) end
    local n, t = #S.created, os.clock()
    mod.onUpdate(1/60, 1/60, 1/60)
    local ms = (os.clock()-t)*1000
    total, worst, spawned = total+ms, math.max(worst, ms), math.max(spawned, #S.created-n)
    most = math.max(most, (tally()))
  end
  local alive, moving, solid = tally()
  print(string.format('%-26s mean %.3f ms  worst %.2f ms  garbage %6.1f kB/frame  rays/frame %.1f  objects made %d, at most %d a frame  pieces %d (most %d), %d moving, %d solid',
    name, total/frames, worst, (collectgarbage('count')-mem)/frames, S.rays/frames, #S.created-made, spawned, alive, most, moving, solid))
  collectgarbage('restart')
end

local function scenario(name, copies, gap)
  print(name)
  S.reset(); math.randomseed(3)
  local all = {}
  for i = 0, copies*#shapes-1 do
    local s = shapes[i%#shapes+1]
    all[i+1] = S.static(s[1], (i%8)*16, math.floor(i/8)*16, s[2], s[3], s[4], i*37)
  end
  S.start()
  local v = S.vehicle(S.car); v.pos = S.vec(56, -12, 0); v.parked = true
  mod.setSetting('debrisLifetime', 300)
  measure('nothing broken', 300)
  local n = 0
  measure('breaking', 60*copies, function(f)
    while n < #all and n*gap < f do n = n+1; mod._test.breakStatic(all[n], S.vec(0, 1, 0), 16, nil, 1) end
  end)
  measure('falling', 180)
  measure('lying still', 600)
end
scenario('one of each, 7 a second', 1, 8)
scenario('32 objects within a second', 4, 1.8)
