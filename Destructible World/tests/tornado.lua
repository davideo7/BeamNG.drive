-- Drives a Tornado Pursuit storm through a street, using that mod's own wind field.
-- Run from the Destructible World folder with luajit tests/tornado.lua [other version].
local S = dofile('tests/sim.lua')
local mod = S.load(arg and arg[1])
local field = dofile('../Tornado Pursuit/mod/lua/common/tornadoPursuitWindField.lua')
local failures = 0
local function check(ok, msg) print((ok and '  pass  ' or '  FAIL  ')..msg); if not ok then failures = failures+1 end end

local function street()
  S.reset()
  local kinds = { tree = {}, fence = {}, shed = {}, wall = {} }
  for i = -8, 8 do
    kinds.tree[#kinds.tree+1] = S.tree('oak_medium.dae', i*12, 14, 14)
    kinds.fence[#kinds.fence+1] = S.static('wood_picket_fence.dae', i*12, 8, 0, 0, 0, 0, S.picket(3))
    kinds.shed[#kinds.shed+1] = S.static('garden_shed.dae', i*12, -14, 4, 3, 2.6)
    kinds.wall[#kinds.wall+1] = S.static('concrete_wall.dae', i*12, -26, 6, .3, 2.5)
  end
  S.start()
  return kinds
end

local function storm(wind)
  local kinds = street()
  local v = S.vehicle(S.car)
  S.aim(v, 50, 90, 0, 0, 0)
  local x, since = -160, 0
  S.run(32, 30, function(dt)
    x, since = x+10*dt, since+dt
    if since < .35 then return end
    mod.applyWind({ { x = x, y = 0, z = 0, radius = 45, wind = wind, spin = 1, limitSquared = (45*5.5)^2, vx = 10, vy = 0,
      gust = 1, gustX = 0, gustY = 0, coreX = wind*.7, coreY = 0 } }, field.sample, since)
    since = 0
  end)
  mod.clearWind()
  local down = {}
  for kind, list in pairs(kinds) do
    down[kind] = 0
    for _, o in ipairs(list) do if S.broken(o) then down[kind] = down[kind]+1 end end
  end
  return down, kinds
end

assert(mod.isAvailable() and mod.getSettings().enabled)
mod.getSettings().soundVolume, mod.getSettings().particleEffects = 0, false -- aftermath.lua covers these
local weak, strong
for _, wind in ipairs({ 30, 55, 90 }) do
  local down, kinds = storm(wind)
  print(string.format('%d m/s: %d trees, %d fences, %d sheds, %d concrete walls of 17 each', wind, down.tree, down.fence, down.shed, down.wall))
  weak, strong = weak or down, down
  mod.resetWorld()
  local whole = true
  for kind, list in pairs(kinds) do for _, o in ipairs(list) do
    whole = whole and not S.broken(o) and (kind == 'tree' and not o.removed or kind ~= 'tree' and not o.hidden)
  end end
  check(whole, 'repair restores the street')
end
check(weak.tree == 0 and weak.wall == 0, 'a weak storm leaves trees and walls standing')
check(strong.tree > 8 and strong.fence > 8, 'a violent storm fells trees and fences')
check(strong.wall == 0, 'solid concrete walls stand')
for _, line in ipairs(S.logs) do if line:sub(1, 1) ~= 'I' then check(false, line) end end
print(failures == 0 and '\nTornado scenarios passed.' or '\n'..failures..' failed')
os.exit(failures == 0 and 0 or 1)
