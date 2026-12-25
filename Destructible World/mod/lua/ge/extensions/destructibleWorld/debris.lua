-- Motion of broken pieces: falling, tumbling, sliding and coming to rest.
-- A pose is a tip about a horizontal hinge, a yaw about the vertical, then the
-- lean of the ground the piece ends up on. Pieces have no collision while they
-- move, so the ground is probed below them.
local M = {}

local abs, min, max, sqrt, sin, cos, floor, ceil, atan =
  math.abs, math.min, math.max, math.sqrt, math.sin, math.cos, math.floor, math.ceil, math.atan
local G = 9.81
local STEP = 1/60        -- longest integration step (s); a hitch is split into several
local STEEP = 1          -- a rise or drop beyond 45 degrees is an obstacle or a cliff
local MAX_SLOPE = .6
local HALF_PI = math.pi*.5

local function clamp(x, lo, hi) return max(lo, min(hi, x)) end
local function smooth(x) x = clamp(x, 0, 1) return x*x*(3-2*x) end
local function dead(d) d.settled, d.settledAt = true, d.age end

-------------------------------------------------------------------- pose
local function tip(v, axis, c, s, cy, sy, out)
  local axial = (axis.x*v.x+axis.y*v.y)*(1-c)
  local x = v.x*c + axis.y*v.z*s + axis.x*axial
  local y = v.y*c - axis.x*v.z*s + axis.y*axial
  out.x, out.y, out.z = x*cy-y*sy, x*sy+y*cy, v.z*c+(axis.x*v.y-axis.y*v.x)*s
end

local pos, X, Y, Z = {}, {}, {}, {}
-- Returns shared tables: position and the three local axes.
function M.pose(d)
  local c, s, cy, sy = cos(d.theta), sin(d.theta), cos(d.yaw), sin(d.yaw)
  tip(d.offset, d.axis, c, s, cy, sy, pos)
  tip(d.X0, d.axis, c, s, cy, sy, X)
  tip(d.Y0, d.axis, c, s, cy, sy, Y)
  tip(d.Z0, d.axis, c, s, cy, sy, Z)
  if d.slope and d.slope ~= 0 then
    c, s = cos(d.slope), sin(d.slope)
    local lean = d.slopeAxis
    tip(pos, lean, c, s, 1, 0, pos)
    tip(X, lean, c, s, 1, 0, X)
    tip(Y, lean, c, s, 1, 0, Y)
    tip(Z, lean, c, s, 1, 0, Z)
  end
  pos.x = pos.x+d.pivot.x+d.disp.x
  pos.y = pos.y+d.pivot.y+d.disp.y
  pos.z = pos.z+d.pivot.z+d.disp.z-(d.sunk or 0)
  return pos, X, Y, Z
end

-------------------------------------------------------------------- ground
-- Height lookup around c. The terrain ignores parked props and neighbouring
-- trees, so prefer it wherever the piece actually stands on it.
local function heightsAround(c, reach, world)
  if core_terrain and core_terrain.getTerrainHeight then
    local function terrain(x, y)
      local ok, z = pcall(core_terrain.getTerrainHeight, vec3(x, y, c.z))
      return ok and type(z) == 'number' and z or nil
    end
    local here = terrain(c.x, c.y)
    if here and abs(here-c.z) < .6 then return terrain end
  end
  return function(x, y) return world.surface({ x = x, y = y, z = c.z+max(.6, reach*.7)-2 }, nil) end
end

local function gradient(z0, z1, run)
  if not (z0 and z1) then return 0 end
  local g = (z1-z0)/run
  return abs(g) > STEEP and 0 or clamp(g, -MAX_SLOPE, MAX_SLOPE)
end

local function leanOn(d, gx, gy)
  local g = sqrt(gx*gx+gy*gy)
  d.gradX, d.gradY = gx, gy
  d.slopeMax = atan(g)
  if g > .001 then d.slopeAxis = { x = gy/g, y = -gx/g, z = 0 } else d.slopeMax, d.slope = 0, 0 end
end

-- Ground under a piece that falls from c along dir and covers length x 2*half.
local function leanAlong(d, c, dir, length, half, world)
  local h = heightsAround(c, length, world)
  local mx, my = c.x+dir.x*length*.5, c.y+dir.y*length*.5
  half = max(half, .4)
  local along = max(gradient(c.z, h(mx, my), length*.5), gradient(c.z, h(c.x+dir.x*length, c.y+dir.y*length), length))
  local across = gradient(h(mx+dir.y*half, my-dir.x*half), h(mx-dir.y*half, my+dir.x*half), 2*half)
  leanOn(d, dir.x*along-dir.y*across, dir.y*along+dir.x*across)
end

local function leanAround(d, c, half, world)
  local h = heightsAround(c, half, world)
  leanOn(d, gradient(h(c.x-half, c.y), h(c.x+half, c.y), 2*half), gradient(h(c.x, c.y-half), h(c.x, c.y+half), 2*half))
end

-- Runs once the broken object has left the collision scene. Many map objects
-- reach below ground, so their box is no guide to where the ground is.
local function place(d, world)
  d.unplaced = nil
  if d.light then
    -- Small pieces of one object share a single look at the ground.
    local site = d.site
    if not site.ground then
      local g = world.surface({ x = d.pivot.x, y = d.pivot.y, z = site.z+clamp(.4*site.h, .3, 4)-2 }, nil)
      site.ground = g and g > site.z and g or site.z
    end
    d.groundZ = site.ground
    return
  end
  local foot = d.root or d.pivot
  local lift = clamp(.4*d.h, .3, 4)
  local g = world.surface({ x = foot.x, y = foot.y, z = d.zmin0+lift-2 }, nil)
  -- Nothing right below it, as under a bridge: it comes down that much further.
  if g and g < d.zmin0-.5 and g > d.zmin0-150 then
    if d.kind == 'crumble' then
      d.sinkDepth = d.sinkDepth+d.zmin0-g
      d.sinkDur = max(d.sinkDur, 1.2*sqrt(2*d.sinkDepth/G))
    elseif d.kind == 'rise' then
      d.pivot = { x = d.pivot.x, y = d.pivot.y, z = d.pivot.z+g-d.zmin0 }
      d.zmin0 = g
    end
  end
  if not g or g < d.zmin0 or g > d.zmin0+lift+.01 then g = d.zmin0 end
  if d.kind == 'shove' or d.kind == 'fling' then
    d.groundZ, d.ground0, d.embed = g, g, g-d.zmin0
    return
  end
  if d.kind == 'snapped' then
    d.floor = max(d.floor, g+d.radius*.75)
  elseif d.kind ~= 'crumble' then
    local dz = g-d.pivot.z
    if dz > 0 then
      d.pivot = { x = d.pivot.x, y = d.pivot.y, z = g }
      d.offset = d.kind == 'rise' and d.offset or { x = d.offset.x, y = d.offset.y, z = d.offset.z-dz }
    end
  end
  local c = { x = foot.x, y = foot.y, z = max(g, foot.z) }
  if d.fallDir then leanAlong(d, c, d.fallDir, d.reachOut or d.h, d.halfWidth or .5, world)
  elseif d.kind == 'rise' then
    leanAround(d, c, d.halfWidth, world)
    d.slope = d.slopeMax
  end
end

-- Speed left after running into a wall or a parked prop within `travel` metres.
local function obstructed(d, travel, world)
  local v = d.vel
  local speed = sqrt(v.x*v.x+v.y*v.y)
  if speed < .5 or not world.clear or not (Engine and Engine.castRay) then return false end
  local from = vec3(d.pivot.x+d.disp.x, d.pivot.y+d.disp.y, d.pivot.z+d.disp.z)
  local ok, hit = pcall(Engine.castRay, from, from+vec3(v.x/speed*travel, v.y/speed*travel, 0), false, false)
  if not ok or not hit or not hit.norm or abs(hit.norm.z) > .5 then return false end
  local into = v.x*hit.norm.x+v.y*hit.norm.y
  if into >= 0 then return false end
  v.x, v.y = (v.x-1.25*into*hit.norm.x)*.7, (v.y-1.25*into*hit.norm.y)*.7
  return true
end

-------------------------------------------------------------------- kinds
local move = {}

function move.snapped(d, dt, world)
  d.omega = min(6, d.omega+1.5*G/d.h*sin(max(.06, d.theta))*dt)
  d.theta = min(d.thetaMax, d.theta+d.omega*dt)
  d.slope = (d.slopeMax or 0)*smooth(d.theta/d.thetaMax)
  if d.theta <= .23 then return end
  d.vel.z = d.vel.z-G*dt
  d.disp.x = d.disp.x+d.slideDir.x*d.slideSpeed*dt
  d.disp.y = d.disp.y+d.slideDir.y*d.slideSpeed*dt
  local low = d.floor-d.pivot.z+(d.gradX or 0)*d.disp.x+(d.gradY or 0)*d.disp.y
  d.disp.z = max(low, d.disp.z+d.vel.z*dt)
  local grounded = d.disp.z <= low+.001
  if grounded then d.vel.z = 0 end
  d.slideSpeed = max(0, d.slideSpeed-(grounded and 4.8 or .35)*dt)
  if d.theta >= d.thetaMax then
    if not d.landed then d.landed = true; world.landed(d, d.omega*d.h) end
    if grounded and d.slideSpeed == 0 then dead(d) end
  end
end

function move.hinge(d)
  local p = min(1, d.age/d.foldTime)
  local fold = 1-(1-p)^2
  d.yaw, d.theta = d.yawTarget*fold, d.thetaMax*fold
  if p == 1 then dead(d) end
end

function move.topple(d, dt, world)
  d.omega = d.omega+1.5*G/d.h*sin(max(d.theta, .02))*dt
  d.theta = d.theta+d.omega*dt
  if d.theta >= d.thetaMax then
    d.theta = d.thetaMax
    if not d.landed then d.landed = true; world.landed(d, d.omega*d.h) end
    -- Two rebounds at most: a short piece regains speed faster than it loses it.
    d.bounces = (d.bounces or 0)+1
    if d.omega > .8 and d.bounces < 3 then d.omega = -d.omega*.2 else d.omega = 0; dead(d) end
  elseif d.theta < 0 then
    d.theta, d.omega = 0, abs(d.omega)*.3
  end
  local fallen = smooth(d.theta/d.thetaMax)
  d.slope = (d.slopeMax or 0)*fallen
  if d.yawSpin then d.yaw = d.yawSpin*fallen end
  if d.sag then d.disp.z = d.lieAt*fallen-d.sag*4*fallen*(1-fallen) end
  if d.sink then d.disp.z = -d.sink*clamp(d.theta/d.thetaMax, 0, 1) end
end
move.flatten = move.topple

-- Height of the centre above the ground for a tumbling box.
local function support(d)
  return (d.reach*abs(sin(d.theta))+d.halfH*abs(cos(d.theta)))/cos(d.slope or 0)
end

-- The box may only come to rest on a face it can balance on.
local function restingAngle(d)
  local tall, wide = d.halfH > d.reach*1.15, d.reach > d.halfH*1.15
  local turn = (tall or wide) and math.pi or HALF_PI
  local first = tall and HALF_PI or 0
  return first+turn*floor((d.theta-first)/turn+.5+(d.omega < 0 and -.2 or .2)*(tall and 1 or 0))
end

function move.fling(d, dt, world)
  local v, p = d.vel, d.disp
  if d.wind and world.windy then
    local drag = min(1, dt*(d.windDrag or 0))
    v.x, v.y, v.z = v.x+(d.wind.x-v.x)*drag, v.y+(d.wind.y-v.y)*drag, v.z+(d.wind.z-v.z)*drag
  end
  v.z = v.z-G*dt
  p.x, p.y, p.z = p.x+v.x*dt, p.y+v.y*dt, p.z+v.z*dt
  d.yaw = d.yaw+d.yawRate*dt
  local slopeGoal = 0
  if d.rest then
    slopeGoal = d.slopeMax or 0
    local gap = d.rest-d.theta
    if gap ~= 0 then
      local way = gap > 0 and 1 or -1
      d.omega = clamp(d.omega+way*G/max(d.halfH, d.reach, .15)*dt, -9, 9)
      if d.omega*way > 0 and abs(d.omega*dt) >= abs(gap) then d.theta, d.omega = d.rest, 0
      else d.theta = d.theta+d.omega*dt end
    end
  else
    d.theta = d.theta+d.omega*dt
  end
  d.slope = (d.slope or 0)+clamp(slopeGoal-(d.slope or 0), -1.5*dt, 1.5*dt)
  if not d.slopeAxis then d.slope = 0 end

  local centre = d.pivot.z+p.z
  local low = support(d)
  if world.clear and (d.age >= d.nextGroundProbe or (centre-low <= d.groundZ and v.z < -1)) then
    local speed = sqrt(v.x*v.x+v.y*v.y+v.z*v.z)
    local wait = d.light and .25 or min(.12, 1/max(1, speed))
    d.nextGroundProbe = d.age+wait
    if not d.light and obstructed(d, speed*wait+min(low, .5), world) then d.omega = -d.omega*.5 end
    local g = world.surface({ x = d.pivot.x+p.x, y = d.pivot.y+p.y, z = centre }, d.groundZ)
    if g > centre+max(1, low) then
      -- A face too steep to land on: drop in front of it.
      v.x, v.y = -v.x*.25, -v.y*.25
    else
      d.groundZ = g
    end
  end

  -- A post pulls out of its hole over a few frames instead of jumping on top of it.
  local ground = d.groundZ-(d.embed or 0)*max(0, 1-d.age/.35)
  if centre-low > ground+.002 then return end
  p.z = ground+low-d.pivot.z
  if v.z < 0 then
    local fall = -v.z
    if fall > 1.2 then
      if not d.landed then d.landed = true; world.landed(d, fall) end
      v.x, v.y, v.z = v.x*.55, v.y*.55, fall*.2
      d.omega, d.yawRate = d.omega*.45, d.yawRate*.45
      return
    end
    v.z = 0
  end
  if not d.rest then
    d.rest = restingAngle(d)
    -- The lean of a brick cannot be seen, and it takes four more looks at the ground.
    if not d.light or d.reach > .3 then leanAround(d, { x = d.pivot.x+p.x, y = d.pivot.y+p.y, z = d.groundZ }, d.span or max(d.halfH, d.reach, .2), world) end
  end
  local speed = sqrt(v.x*v.x+v.y*v.y)
  local keep = speed > 0 and max(0, speed-6*dt)/speed or 0
  v.x, v.y, d.yawRate = v.x*keep, v.y*keep, d.yawRate*max(0, 1-5*dt)
  if speed < .1 and d.theta == d.rest and abs(d.slope-(d.slopeMax or 0)) < .002 then dead(d) end
end

function move.shove(d, dt, world)
  local v, p = d.vel, d.disp
  local speed = sqrt(v.x*v.x+v.y*v.y)
  local keep = speed > 0 and max(0, speed-5*dt)/speed or 0
  v.x, v.y = v.x*keep, v.y*keep
  p.x, p.y = p.x+v.x*dt, p.y+v.y*dt
  d.yaw = d.yaw+d.yawRate*dt
  d.yawRate = d.yawRate*max(0, 1-3*dt)
  if d.ground0 and d.age >= (d.nextGroundProbe or 0) then
    d.nextGroundProbe = d.age+min(.1, .6/max(.1, speed))
    local here = d.ground0+p.z
    if obstructed(d, speed*.1+(d.reach or .5), world) then d.yawRate = -d.yawRate end
    local g = world.surface({ x = d.pivot.x+p.x, y = d.pivot.y+p.y, z = here-.8 }, d.groundZ)
    if g > here+1 then v.x, v.y = 0, 0 else d.groundZ = g end
  end
  -- Follow the ground up, fall off edges, and keep whatever part was below ground there.
  local goal = d.ground0 and d.groundZ-d.ground0 or 0
  if goal < p.z then
    v.z = v.z-G*dt
    p.z = max(goal, p.z+v.z*dt)
  else
    p.z = min(goal, p.z+(speed+1)*dt)
  end
  if p.z == goal then v.z = 0 end
  if speed*keep <= .01 and p.z == goal then dead(d) end
end

-- The walls give way with a jolt, then the building drops into its own footprint.
function move.crumble(d)
  local p = clamp((d.age-.1)/d.sinkDur, 0, 1)
  local shake = .05*(1-p)*min(1, d.age*12)
  d.disp.x, d.disp.y = shake*sin(d.age*41), shake*cos(d.age*37)
  d.disp.z = -d.sinkDepth*p*p
  d.theta = d.leanMax*smooth(p*1.4)
  if p >= 1 then dead(d) end
end

function move.rise(d)
  local p = smooth(d.age/d.riseTime)
  d.disp.z = -d.h*1.05*(1-p)
  if d.age >= d.riseTime then d.disp.z = 0; dead(d) end
end

-- world: surface(p, fallback) height of the ground below p, clear = the broken
-- objects have left the collision scene, windy, landed(d, speed)
function M.advance(d, dt, world)
  if d.settled then d.age = d.age+dt return false end
  if d.unplaced and world.clear then place(d, world) end
  if d.delay then
    d.age = d.age+dt
    if d.age < d.delay then return false end
    d.delay, d.age = nil, 0
  end
  local steps = clamp(ceil(dt/STEP-.001), 1, 90)
  local h = dt/steps
  local step = move[d.kind] or dead
  for i = 1, steps do
    d.age = d.age+h
    step(d, h, world)
    if d.settled then
      d.age = d.age+h*(steps-i)
      break
    end
  end
  return true
end

return M
