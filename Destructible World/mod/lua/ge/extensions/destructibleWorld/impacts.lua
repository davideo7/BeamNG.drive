-- Finds out which objects vehicles hit, and how hard.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local abs, min, max, sqrt, random = math.abs, math.min, math.max, math.sqrt, math.random
local INF = math.huge
local PAIR_MEMORY = 1 -- s until a vehicle that has left an object's box is new to it again
local FOREST_WORK = 150 -- known forest items looked at per frame, for all vehicles together
local FOREST_WORK_EACH = 25 -- and at least for each of them
local M = DW.api
local settings, warnOnce, set = DW.settings, DW.warnOnce, DW.set
local V, P, add, sub, mul, dot, len, norm, flat, clamp, sweptOBB, getObjId, getPos, gridQuery, trunkRadius, ensureFootprint =
  DW.V, DW.P, DW.add, DW.sub, DW.mul, DW.dot, DW.len, DW.norm, DW.flat, DW.clamp, DW.sweptOBB, DW.getObjId, DW.getPos, DW.gridQuery, DW.trunkRadius, DW.ensureFootprint
local forestNearby, readForestAhead, spawnFragments, health, addDamage, applyLean, breakObject =
  DW.forestNearby, DW.readForestAhead, DW.spawnFragments, DW.health, DW.addDamage, DW.applyLean, DW.breakObject

-------------------------------------------------------------------------------
-- Vehicles
-------------------------------------------------------------------------------
local massCmd = [[
local m = 0
for _, n in pairs((v and v.data and v.data.nodes) or {}) do m = m + (n.nodeWeight or 0) end
local id = objectId or (obj.getId and obj:getId()) or -1
obj:queueGameEngineLua('if extensions.destructibleWorld then extensions.destructibleWorld.setVehicleMass(' .. tostring(id) .. ',' .. tostring(m) .. ') end')
]]

function M.setVehicleMass(id, m)
  if type(m) == 'number' and m > 1 then DW.vehMass[id] = m end
end

local getVehicles, getVehDims, impactFactor, forgetVehicleContacts, locateVehicle, getVehState
do
local function sendMassRequest(veh) veh:queueLuaCommand(massCmd) end
local function requestMass(veh, id)
  -- A request sent while the vehicle is still loading can get lost, so repeat it.
  local due = DW.massRequested[id]
  if due and (DW.vehMass[id] or DW.simTime < due) then return end
  DW.massRequested[id] = DW.simTime+2
  pcall(sendMassRequest, veh)
end

-- Every vehicle hitched to this one, directly or through others
local function getTrain(id)
  local train, seen = {id}, {[id]=true}
  local i = 1
  while train[i] and i <= 12 do
    for other in pairs(DW.coupled[train[i]] or {}) do
      if not seen[other] then seen[other] = true; train[#train+1] = other end
    end
    i = i+1
  end
  return train
end

function getVehicles()
  local list = {}
  if not settings.affectAllVehicles then
    local ok, v = pcall(function() return be:getPlayerVehicle(0) end)
    if ok and v then
      list[1] = v
      local id = getObjId(v)
      if DW.coupled[id] then
        for _, other in ipairs(getTrain(id)) do
          if other ~= id then pcall(function() list[#list+1] = be:getObjectByID(other) end) end
        end
      end
    end
    return list
  end
  if type(getAllVehicles) == 'function' then
    local ok, l = pcall(getAllVehicles)
    if ok and type(l) == 'table' then return l end
  end
  pcall(function()
    for i = 0, be:getObjectCount() - 1 do list[#list + 1] = be:getObject(i) end
  end)
  return list
end

function getVehDims(veh, id)
  local d = DW.vehDims[id]
  if d then return d end
  local L, W, H
  pcall(function() L, W, H = veh:getInitialLength(), veh:getInitialWidth(), veh:getInitialHeight() end)
  if not (type(L) == 'number' and L > 0.3) then
    pcall(function()
      local he = P(veh:getSpawnWorldOOBB():getHalfExtents())
      local t = { he.x, he.y, he.z }
      table.sort(t, function(a, b) return a > b end)
      L, W, H = t[1] * 2, t[2] * 2, t[3] * 2
    end)
  end
  if not (type(L) == 'number' and L > 0.3) then L, W, H = 4.5, 1.9, 1.5 end
  d = { L = L, W = W, H = H or 1.5 }
  DW.vehDims[id] = d
  return d
end

-- How effectively a vehicle delivers its kinetic energy into what it hits.
-- Heavy and dense vehicles (trucks, buses, tanks, construction machines) crumple
-- far less than a car, so more of their energy goes into the object.
function impactFactor(mass, dims)
  local massF = clamp((mass / 1500) ^ 0.3, 0.75, 3)          -- 15 t ~2.0x, 40 t ~2.7x
  local vol = max(dims.L * dims.W * dims.H, 0.5)
  local densF = clamp((mass / vol / 120) ^ 0.25, 0.85, 1.6)  -- car ~1.0, loaded truck ~1.3, tank ~1.6
  local f = min(massF * densF, 4.5)
  return f ^ max(settings.vehicleScaling, 0)
end

function forgetVehicleContacts(id)
  DW.motionSamples[id], DW.vehStates[id] = nil, nil
  DW.pairsState[id] = nil
  local kept = {}
  for _,st in ipairs(DW.pending) do if st.vid ~= id then kept[#kept+1] = st end end
  DW.pending = kept
end

local function vehicleMass(id, dims)
  -- Until the vehicle answers, assume the density of a car.
  return DW.vehMass[id] or clamp(dims.L*dims.W*dims.H*120,20,30000)
end

-- A trailer pushes on through the hitch, so the whole train counts. Positions are
-- compared because a reset or a teleport can part vehicles without a detach event.
local function impactMass(id, dims)
  local mass = vehicleMass(id,dims)
  if not DW.coupled[id] then return mass,dims end
  local at, volume = DW.motionSamples[id], dims.L*dims.W*dims.H
  local train, length = getTrain(id), 4
  for _, other in ipairs(train) do length = length+(DW.vehDims[other] and DW.vehDims[other].L or 0) end
  for _, other in ipairs(train) do
    local m, d = DW.motionSamples[other], DW.vehDims[other]
    if other ~= id and m and d and at and (m.x-at.x)^2+(m.y-at.y)^2+(m.z-at.z)^2 < length*length then
      mass, volume = mass+vehicleMass(other,d), volume+d.L*d.W*d.H
    end
  end
  return mass,{L=volume,W=1,H=1}
end

local function continuousMotion(veh, id, vel)
  local p, speed = veh:getPosition(), len(vel)
  local last = DW.motionSamples[id]
  if last then
    local elapsed = DW.simTime-last.at
    local dx,dy,dz = p.x-last.x,p.y-last.y,p.z-last.z
    local reach = 4+1.5*last.speed*elapsed
    -- The engine can report a one-frame velocity of kilometres per second on
    -- a reset or teleport. Never let that discontinuity sweep across a map.
    if dx*dx+dy*dy+dz*dz > reach*reach or speed-last.speed > max(70,600*elapsed) then
      forgetVehicleContacts(id)
      DW.skipImpactsUntil[id] = DW.simTime+.15
      last = {}
    else
      -- A crash takes speed away faster than brakes, tyres or gravity can. Remember
      -- the velocity from just before it for as long as the deceleration lasts.
      local ax,ay,az = vel.x-last.vx,vel.y-last.vy,vel.z-last.vz
      if ax*ax+ay*ay+az*az > (20*elapsed)^2 then
        if not last.joltAt then last.joltAt, last.joltV = last.at, V(last.vx,last.vy,last.vz) end
        last.joltEnd = DW.simTime+.06
      elseif last.joltAt and DW.simTime > last.joltEnd then
        last.joltAt = nil
      end
    end
  else
    last = {}
    if speed > 70 then DW.skipImpactsUntil[id] = DW.simTime+.15 end
  end
  last.x,last.y,last.z,last.speed,last.at = p.x,p.y,p.z,speed,DW.simTime
  last.vx,last.vy,last.vz = vel.x,vel.y,vel.z
  last.placedAt = DW.simTime
  DW.motionSamples[id] = last
  return DW.simTime >= (DW.skipImpactsUntil[id] or 0)
end

local function readBox(veh)
  local box = veh:getSpawnWorldOOBB()
  return box:getCenter(), box:getHalfExtents(), box:getAxis(0), box:getAxis(1), box:getAxis(2)
end
local function readDirection(veh)
  local d = veh:getDirectionVector()
  return d.x, d.y
end

-- Fills in the vehicle's box, which a vehicle only needs with something around it
function locateVehicle(vs)
  if vs.c then return true end
  local veh, place = vs.veh, vs.place
  local ok, center, half, x, y, z = pcall(readBox, veh)
  if not ok or not center then ok, center = false, getPos(veh) end
  if not center then return false end
  local okd, fx, fy = pcall(readDirection, veh)
  local l = okd and sqrt(fx*fx+fy*fy) or 0
  if l < 1e-9 then fx, fy, l = 0, 1, 1 end
  local fwd, right = set(place.p,fx/l,fy/l,0), set(place.q,fy/l,-fx/l,0)
  local e, f, halfHeight = vs.dims.L*.5, vs.dims.W*.5, vs.dims.H*.5
  if ok then
    half = set(place.half,half.x,half.y,half.z)
    x, y, z = set(place.x,x.x,x.y,x.z), set(place.y,y.x,y.y,y.z), set(place.z,z.x,z.y,z.z)
    e = abs(dot(x,fwd))*half.x + abs(dot(y,fwd))*half.y + abs(dot(z,fwd))*half.z
    f = abs(dot(x,right))*half.x + abs(dot(y,right))*half.y + abs(dot(z,right))*half.z
    halfHeight = abs(x.z)*half.x + abs(y.z)*half.y + abs(z.z)*half.z
    vs.half, vs.axisX, vs.axisY, vs.axisZ = half, x, y, z
  end
  center = set(place.c,center.x,center.y,center.z)
  vs.c, vs.p, vs.q, vs.e, vs.f = center, fwd, right, e, f
  vs.zmin, vs.zmax = center.z-halfHeight, center.z+halfHeight
  -- How far the vehicle extends from its position, with some room for tipping over
  local m = vs.motion
  m.size = e+f+1.5+sqrt((center.x-m.x)^2+(center.y-m.y)^2+(center.z-m.z)^2)
  return true
end

-- Mass and impact power only change with the vehicle's answer, a setting or a trailer.
local function weigh(vs)
  local id = vs.id
  local own, scaling = DW.vehMass[id], settings.vehicleScaling
  if vs.weighed and vs.ownMass == own and vs.scaling == scaling and not DW.coupled[id] and not vs.towed then return end
  local mass, body = impactMass(id, vs.dims)
  vs.weighed, vs.ownMass, vs.scaling, vs.towed = true, own, scaling, DW.coupled[id] ~= nil
  vs.mass, vs.factor = mass, impactFactor(mass, body)
  vs.push = clamp((mass / 1500) ^ 0.25, 0.8, 1.6) -- heavier vehicles throw debris harder
end

-- The state of a vehicle is kept from frame to frame. Its vel, c and heading are
-- overwritten, so anything that outlives the frame needs a copy of them.
function getVehState(veh)
  local id = getObjId(veh)
  local v = veh:getVelocity()
  local x, y, z = v.x, v.y, v.z
  if type(x) ~= 'number' then return nil end
  local speed2, m = x*x+y*y+z*z, DW.motionSamples[id]
  local slow = settings.minImpactSpeed*.3
  local vs = m and m.vs
  -- Nothing can come of a vehicle at rest, and most traffic is parked. Only look at its
  -- position now and then, in case it was moved without an event.
  if vs and speed2 < .09 and speed2 < slow*slow and m.speed < .3 and not m.joltAt and DW.simTime-m.placedAt < .25 then
    m.speed, m.at, m.vx, m.vy, m.vz = sqrt(speed2), DW.simTime, x, y, z
    if DW.simTime < (DW.skipImpactsUntil[id] or 0) then return nil, m end
    vs.veh, vs.moving, vs.speed = veh, false, m.speed
    set(vs.vel,x,y,z)
    vs.c, vs.contacts, vs.released, vs.shared = nil, nil, nil, nil
    requestMass(veh, id)
    if vs.ownMass ~= DW.vehMass[id] or vs.scaling ~= settings.vehicleScaling then weigh(vs) end
    return vs
  end
  local vel = vs and set(vs.vel,x,y,z) or V(x,y,z)
  if not continuousMotion(veh,id,vel) then return nil, DW.motionSamples[id] end
  m = DW.motionSamples[id]
  vs = m.vs
  if not vs then
    vs = { id = id, vel = vel, motion = m, heading = V(), dir = V(), dims = getVehDims(veh, id),
      place = { c = V(), p = V(), q = V(), half = V(), x = V(), y = V(), z = V() } }
    m.vs = vs
  end
  requestMass(veh, id)
  vs.veh, vs.c, vs.contacts, vs.released, vs.shared = veh, nil, nil, nil, nil
  weigh(vs)
  local speed, flatSpeed = m.speed, sqrt(x*x+y*y)
  vs.speed, vs.flatSpeed = speed, flatSpeed
  if speed > 1e-9 then set(vs.dir,x/speed,y/speed,z/speed) else set(vs.dir,0,0,0) end
  if flatSpeed > 1e-9 then set(vs.heading,x/flatSpeed,y/flatSpeed,0) else set(vs.heading,0,0,0) end
  -- A stopped vehicle only matters while it is coming out of a crash.
  vs.moving = speed2 >= slow*slow or m.joltAt ~= nil
  return vs
end
end

-------------------------------------------------------------------------------
-- Impact logic
-------------------------------------------------------------------------------
local streetPostContact, processVehicles, processPending, cleanupPairs, forgetNearby
do
-- Does this ray hit belong to the record? Every tree reports the same forest object.
local function ownsHit(vs, rec, hit, id)
  -- Driving over a bridge or landing on a roof is no crash into it. Its sides are walls.
  if rec.floor and hit.norm.z > .6 then return false end
  if rec.kind == 'static' then return id == rec.id end
  if not DW.forestObj or id ~= getObjId(DW.forestObj) then return false end
  if not hit.pt then return true end
  local p, slack = hit.pt, .15
  if rec.cat.trunk then
    local c = ensureFootprint(rec).c
    slack = .6+3*trunkRadius(rec.wmax.z-rec.wmin.z)
    local distance = (p.x-c.x)^2+(p.y-c.y)^2
    if distance > slack*slack then return false end
    -- Trees can stand closer together than that. The nearest trunk was hit.
    for _,other in ipairs(vs.motion.near or {}) do
      if other ~= rec and other.kind == 'forest' and other.cat.trunk and (not other.broken or other.brokenAt == DW.simTime)
        and (p.x-other.pos.x)^2+(p.y-other.pos.y)^2 < distance then return false end
    end
    return true
  end
  return p.x > rec.wmin.x-slack and p.x < rec.wmax.x+slack and p.y > rec.wmin.y-slack and p.y < rec.wmax.y+slack
end

local from, to -- end points of the current ray, reused because rays are cast by the dozen
local function castHit(x0, y0, z0, x1, y1, z1)
  if not from then from, to = vec3(0,0,0), vec3(0,0,0) end
  from.x, from.y, from.z, to.x, to.y, to.z = x0, y0, z0, x1, y1, z1
  local hit = Engine.castRay(from,to,false,false)
  if hit and hit.obj and hit.norm then return hit,getObjId(hit.obj) end
end

-- The space in which a ray can hit the record at all, with some room for a collision mesh
-- that is a little larger than the visible one. Casting a ray costs far more than this check.
local function raySpace(rec)
  local space = rec.raySpace
  if space and space.leaning == rec.leaning then return space end
  local fp, lo, hi, pad = rec.fp, rec.wmin, rec.wmax, .4
  if rec.leaning then pad = pad+.5*(hi.z-lo.z) end
  space = { x = (lo.x+hi.x)*.5, y = (lo.y+hi.y)*.5, ax = 1, ay = 0, leaning = rec.leaning, bottom = lo.z-pad, top = hi.z+pad }
  space.ha, space.hb = (hi.x-lo.x)*.5+pad, (hi.y-lo.y)*.5+pad
  if rec.kind == 'forest' and rec.cat.trunk then
    -- ownsHit ignores everything further away from the trunk.
    space.x, space.y, space.ha = fp.c.x, fp.c.y, .7+3*trunkRadius(hi.z-lo.z)
    space.hb = space.ha
  elseif rec.kind == 'static' and not rec.cat.trunk and rec.Z0 and rec.Z0.z > .995 then
    space.x, space.y, space.ax, space.ay, space.ha, space.hb = fp.c.x, fp.c.y, fp.a.x, fp.a.y, fp.ha+pad, fp.hb+pad
    if abs(fp.a.x*fp.b.y-fp.a.y*fp.b.x) < .995 then return nil end
  end
  rec.raySpace = space
  return space
end

local function clipSlab(pos, slope, lo, hi, first, last)
  if abs(slope) < 1e-9 then
    if pos < lo or pos > hi then return 1, 0 end
    return first, last
  end
  local a, b = (lo-pos)/slope, (hi-pos)/slope
  if a > b then a, b = b, a end
  return max(first,a), min(last,b)
end

-- Does the ray from (x,y,z) along (dx,dy,dz) pass through this space?
local function entersSpace(space, x, y, z, dx, dy, dz)
  local ax, ay = space.ax, space.ay
  local rx, ry = x-space.x, y-space.y
  local first, last = clipSlab(rx*ax+ry*ay,dx*ax+dy*ay,-space.ha,space.ha,0,1)
  if first > last then return false end
  first, last = clipSlab(ry*ax-rx*ay,dy*ax-dx*ay,-space.hb,space.hb,first,last)
  if first > last then return false end
  first, last = clipSlab(z,dz,space.bottom,space.top,first,last)
  return first <= last
end

-- Casts rays out of the side of the car body that faces dir, corners included. Rows and
-- columns are staggered so that neither an upright post nor a horizontal rail can slip
-- between them. Stops and returns true as soon as visit(hit, id, vs, rec, arg) does.
-- rec: look only for this object. Aims at it first, stays within its height and leaves
-- out the rays that cannot reach it.
local aim, reached = {}, {}
local function probeFace(vs, dir, ahead, rec, visit, arg)
  local mx,my,mz = dir.x,dir.y,dir.z
  local cx,cy,cz = vs.c.x,vs.c.y,vs.c.z
  local a,b,c = vs.axisX,vs.axisY,vs.axisZ
  local ex,ey,ez = vs.half.x,vs.half.y,vs.half.z
  if abs(dot(dir,b)) > abs(dot(dir,a)) then a,b,ex,ey=b,a,ey,ex end
  if abs(dot(dir,c)) > abs(dot(dir,a)) then a,c,ex,ez=c,a,ez,ex end
  if abs(b.z) > abs(c.z) then b,c,ey,ez=c,b,ez,ey end
  -- Start well inside: the box keeps its size while the body crumples, so in a crash its
  -- front reaches through the wall that stopped the car and into whatever stands behind.
  local behind = min(1.6,ex)
  local dx,dy,dz = mx*(behind+ahead),my*(behind+ahead),mz*(behind+ahead)
  local space = rec and raySpace(rec)
  local function cast(x, y, z, shared, n)
    x,y,z = x-mx*behind,y-my*behind,z-mz*behind
    if space and not entersSpace(space,x,y,z,dx,dy,dz) then return end
    local hit,id
    if shared and shared[n] ~= nil then hit,id = shared[n],shared[-n]
    else
      hit,id = castHit(x,y,z,x+dx,y+dy,z+dz)
      if shared then shared[n],shared[-n] = hit or false,id end
    end
    return hit and visit(hit,id,vs,rec,arg)
  end
  -- A signpost is thin. Aim straight at it, clipped to the rotating car's own box.
  for target=1,rec and (rec.pos0 and not rec.cat.trunk and 2 or 1) or 0 do
    local at = target == 1 and rec.fp.c or rec.pos0
    local z = clamp(clamp(cz,min(rec.wmin.z+.1,rec.wmax.z),rec.wmax.z),vs.zmin,vs.zmax)
    local ox,oy,oz = at.x-cx,at.y-cy,z-cz
    local along = ox*mx+oy*my+oz*mz
    local side = set(aim,ox-mx*along,oy-my*along,oz-mz*along)
    local enter,leave = -INF,INF
    for i=1,3 do
      local axis,extent = i==1 and a or (i==2 and b or c),i==1 and ex or (i==2 and ey or ez)
      local s,t = dot(side,axis),dot(dir,axis)
      if abs(t) < .00001 then
        if abs(s)>extent then leave=-INF;break end
      else
        local near,far = (-extent-s)/t,(extent-s)/t
        enter,leave=max(enter,min(near,far)),min(leave,max(near,far))
      end
    end
    if leave>enter and cast(cx+side.x+mx*leave,cy+side.y+my*leave,cz+side.z+mz*leave) then return true end
  end
  if dot(dir,a) < 0 then ex = -ex end
  local fx,fy,fz = cx+a.x*ex,cy+a.y*ex,cz+a.z*ex
  local z0,z1 = -ez*.92,ez*.92
  if rec and abs(c.z) > .7 then
    local p,q = (rec.wmin.z+.02-fz)/c.z,(rec.wmax.z-.02-fz)/c.z
    if p > q then p,q = q,p end
    z0,z1 = clamp(p,z0,z1),clamp(q,z0,z1)
  end
  -- Objects taller than the vehicle all get the very same rays, so cast them once a frame.
  local shared
  if rec and dir == vs.dir and z0 == -ez*.92 and z1 == ez*.92 then
    shared = vs.shared or {}
    vs.shared = shared
  end
  local columns = clamp(math.ceil(2*ey/.17),3,16)
  for row=0,3 do
    for i=0,columns-1 do
      local across = ((i+.125+row*.25)/columns*2-1)*ey*1.02
      local up = z0+(z1-z0)*(row+(i*.618034)%1)*.25
      if cast(fx+b.x*across+c.x*up,fy+b.y*across+c.y*up,fz+b.z*across+c.z*up,shared,row*16+i+1) then return true end
    end
  end
end

-- Is the moving car about to touch, or already touching, this exact object's collision
-- mesh, with at least minClosing into the surface?
local function touches(hit, id, vs, rec, minClosing)
  local into = -dot(vs.vel,hit.norm)
  if into >= minClosing and ownsHit(vs,rec,hit,id) then
    reached.into, reached.hit, rec.raySeen = into, hit, true
    return true
  end
end
local function vehicleFaceHit(vs, rec, dt, minClosing)
  if not (Engine and Engine.castRay and vs.half) or vs.speed < minClosing then return end
  if probeFace(vs,vs.dir,min(6,vs.speed*(dt+.025))+.06,rec,touches,minClosing) then
    return reached.into,reached.hit.norm,reached.hit.pt
  end
end

-- Can rays find this object at all? Some decorative shapes have no surface to hit.
local function visibleToRays(vs, rec)
  if rec.raySeen == nil then
    rec.raySeen = false
    local fp = rec.fp
    local h = rec.wmax.z-rec.wmin.z
    for _,share in ipairs({.1,.3,.6,.9}) do
      local x,y,z = fp.c.x,fp.c.y,rec.wmin.z+h*share
      for i,axis in ipairs({fp.a,fp.b}) do
        local reach = (i==1 and fp.ha or fp.hb)+1
        local hit,id = castHit(x-axis.x*reach,y-axis.y*reach,z,x+axis.x*reach,y+axis.y*reach,z)
        if hit and ownsHit(vs,rec,hit,id) then rec.raySeen=true;return true end
      end
    end
    local hit,id = castHit(fp.c.x,fp.c.y,rec.wmax.z+1,fp.c.x,fp.c.y,rec.wmin.z)
    if hit and ownsHit(vs,rec,hit,id) then rec.raySeen=true end
  end
  return rec.raySeen
end

-- A car that loses speed can have hit anything. Look at what its body actually presses
-- against in the direction of the lost speed. Returns the contact point, false when
-- it is not this object, or nil when there is no way to tell. Then the surface normal
-- and whether it presses against something else as well.
local function findContact(vs, rec, dir)
  if not (Engine and Engine.castRay and locateVehicle(vs) and vs.half) then return nil end
  local function own(hit, id)
    if ownsHit(vs,rec,hit,id) then rec.raySeen = true; return true end
  end
  -- Several objects can ask about the same crash, so share one set of rays per frame.
  local seen = vs.contacts
  if not seen or dot(seen.dir,dir) < .97 then
    seen = {dir=dir}
    vs.contacts = seen
    probeFace(vs,dir,.2,nil,function(hit,id) seen[#seen+1] = {hit=hit,id=id} end)
  end
  local point,normal
  local best, others = -INF, 0
  for _,h in ipairs(seen) do
    if own(h.hit,h.id) then
      local facing = -dot(h.hit.norm,dir)
      if facing > best then best,point,normal = facing,P(h.hit.pt) or P(vs.c),h.hit.norm end
    else others = others+1 end
  end
  if point then return point,normal,others >= 8 end
  if rec.wmax.z-rec.wmin.z < 1 or rec.fp.maxDim < 1 then
    probeFace(vs,dir,.2,rec,function(hit,id)
      if own(hit,id) then point,normal = P(hit.pt) or P(vs.c),hit.norm; return true end
    end)
  end
  if point then return point,normal end
  if #seen > 8 or visibleToRays(vs,rec) then return false end
end

local function tryShellImpact(vs, rec, dt)
  local width = min(vs.e,vs.f)*2
  local patch = 32000+18000*min(4,width*(vs.zmax-vs.zmin))
  local cost = patch*max(0,health(rec))/rec.shellBaseEnergy
  local effectiveMass = vs.mass*vs.factor
  local closing, normal, point = vehicleFaceHit(vs,rec,dt,max(settings.minImpactSpeed,sqrt(3*cost/effectiveMass)))
  if not closing then return end
  -- A single-piece shed loses its collider. Charge only the wall's energy against
  -- the normal component of momentum, preserving the tangential component.
  if breakObject(rec,P(vs.heading),closing,vs.push,vs.id,P(point)) then
    vs.motion.joltAt = nil
    local loss = closing-sqrt(max(0,closing^2-2*cost/effectiveMass))
    vs.veh:queueLuaCommand(string.format(
      'local n=vec3(%.8f,%.8f,%.8f) local loss=math.min(%.5f,math.max(0,-obj:getVelocity():dot(n))) if loss>0 then thrusters.applyAccel(n*(loss/.04),.04) end',
      normal.x,normal.y,normal.z,loss))
    return true
  end
end

-- Clip the measured post axis against the current car body box. This also
-- covers stock decorative LODs which provide no dedicated collision surface.
-- A car passing above the plate or alongside the stem must leave it standing.
function streetPostContact(vs, rec)
  if not (vs.half and rec.Z0 and rec.Z0.z > .85) then return end
  local center = vs.c
  local origin, axis = rec.pos0, rec.Z0
  local first = (rec.wmin.z-origin.z)/axis.z
  local last = (rec.wmax.z-origin.z)/axis.z
  local delta = sub(origin,center)
  for i,bodyAxis in ipairs({vs.axisX,vs.axisY,vs.axisZ}) do
    local extent = i==1 and vs.half.x or (i==2 and vs.half.y or vs.half.z)
    extent = max(.02,extent-.06)
    local pos, slope = dot(delta,bodyAxis), dot(axis,bodyAxis)
    if abs(slope)<.00001 then
      if abs(pos)>extent then return end
    else
      local a,b = (-extent-pos)/slope,(extent-pos)/slope
      first,last = max(first,min(a,b)),min(last,max(a,b))
      if first>last then return end
    end
  end
  return add(origin,mul(axis,clamp((center.z-origin.z)/axis.z,first,last)))
end

-- Long thin objects (guardrails, fences, walls) are usually chained segments: only
-- the velocity across their long axis loads them, unless a free end is struck.
local function segmentAxes(rec)
  local id, fp = rec.cat.id, rec.fp
  if rec.railTerminal or not (rec.cat.structure or id == 'guardrail' or id == 'fence' or id == 'barrier'
    or id == 'concrete_barrier' or id == 'billboard' or id == 'glass' or id:sub(1,7) == 'generic') then return end
  if max(fp.ha,fp.hb) <= 3*min(fp.ha,fp.hb) or max(fp.ha,fp.hb) <= 1 then return end
  if fp.ha < fp.hb then return fp.a,fp.b,fp.hb end
  return fp.b,fp.a,fp.ha
end

-- Is there no further segment beyond this end of a rail or wall?
local function isFreeEnd(rec, along, half, side)
  local x,y = rec.fp.c.x+along.x*side*(half+.5),rec.fp.c.y+along.y*side*(half+.5)
  for _,other in ipairs(gridQuery(x-.5,y-.5,x+.5,y+.5,{})) do
    if other ~= rec and other.cat == rec.cat then
      local fp = ensureFootprint(other)
      local dx,dy = x-fp.c.x,y-fp.c.y
      if abs(dx*fp.a.x+dy*fp.a.y) < fp.ha+.4 and abs(dx*fp.b.x+dy*fp.b.y) < fp.hb+.4 then return false end
    end
  end
  return true
end

-- Every frame that breaks something costs a rebuild of the level's collision. When one
-- is due anyway, let it include the next fence panels the vehicle is about to run down.
local function releaseAhead(vs, dt)
  if not (Engine and Engine.castRay and vs.half) then return end
  local flimsy, hits = {}, {}
  for _,rec in ipairs(vs.motion.near) do
    if rec.kind == 'static' and rec.flimsy and (not rec.broken or rec.brokenAt == DW.simTime) then flimsy[rec.id] = rec end
  end
  local dir, center, ahead = vs.dir, vs.c, min(8,vs.speed*(dt+.085))
  -- Anything sturdy ahead could still stop or turn the vehicle, so give up on the first ray that finds it.
  if probeFace(vs,dir,ahead,nil,function(hit,id)
    local rec = flimsy[id]
    local side = sub(hit.pt,center)
    if rec and rec.broken then
      -- already released, but its collider stays until the rebuild: look behind it
      local rest = vs.e+ahead-dot(side,dir)-.15
      if rest <= 0 then return end
      local p, q = add(hit.pt,mul(dir,.15)), add(hit.pt,mul(dir,rest+.15))
      hit, id = castHit(p.x,p.y,p.z,q.x,q.y,q.z)
      if not hit then return end
      rec, side = flimsy[id], sub(hit.pt,center)
    end
    if not rec then return true end
    side = sub(side,mul(dir,dot(side,dir)))
    local seen = hits[rec]
    -- The middle of the body will not miss it even if the driver starts to steer.
    if not rec.broken and abs(dot(side,vs.q)) < vs.f*.75 then
      if seen then seen.count = seen.count+1 else hits[rec] = {count=1,into=-dot(vs.vel,hit.norm),point=P(hit.pt)} end
    end
  end) then return end
  for rec,seen in pairs(hits) do
    if seen.count >= 3 and .5*vs.mass*vs.factor*seen.into^2*.7 >= health(rec) and seen.into >= settings.minImpactSpeed then
      breakObject(rec,P(vs.heading),seen.into,vs.push,vs.id,seen.point)
    end
  end
end

-- Which way was the car stopped? Only a drop onto something counts as vertical.
local function lostSpeed(before, now)
  local lost = sub(before,now)
  local dir, size = norm(flat(lost))
  if size < .6*abs(lost.z) then return norm(lost) end
  return dir,size
end

local function startContact(vs, rec, st, dt, at, vel, dir, closing, point)
  local ke, hp = .5*vs.mass*vs.factor*closing*closing, health(rec)
  st.contact, st.contactAt = true, at
  st.dir, st.sn0, st.vid, st.rec, st.willBreak, st.mass = dir, closing, vs.id, rec, ke >= hp, vs.mass
  st.factor, st.push, st.travelDir = vs.factor, vs.push, norm(flat(vel))
  if st.willBreak then
    st.evalAt = at+max(hp/ke*settings.crashPulse,dt*.9)
  else
    st.evalAt = at+max(.06,dt*.9)
  end
  st.deadline = max(st.evalAt,DW.simTime)+.10
  st.before, st.impactPoint, st.struck, st.shared, st.peakLost = vel, point, nil, nil, 0
  DW.pending[#DW.pending+1] = st
end

-- The car is within the object's box without having touched it: under a mast arm or a
-- canopy, in a garage, or beside a post that carries an arm. The box says nothing about
-- the contact any more, so wait for a sudden loss of speed and look at what caused it.
local function watchContact(vs, rec, st, dt)
  local m = vs.motion
  if not m.joltAt or st.joltAt == m.joltAt then return end
  local before = st.clearJolt == m.joltAt and st.clearV or m.joltV
  local dir, size = lostSpeed(before,vs.vel)
  if size < .8 then return end
  local point, normal, shared = findContact(vs,rec,dir)
  if not point then
    -- Whatever slowed the car so far was something else.
    if point == false then st.clearJolt, st.clearV = m.joltAt, P(vs.vel) end
    return
  end
  local closing = dot(before,dir)
  local across, along, half = segmentAxes(rec)
  if across and dir.z == 0 then
    local onEnd = abs(dot(dir,along)) > .8 and abs(dot(normal,along)) > .7
      and isFreeEnd(rec,along,half,dot(before,along) > 0 and -1 or 1)
    if not onEnd then
      local s = dot(before,across)
      dir, closing = mul(across,s >= 0 and 1 or -1), abs(s)
    end
  end
  if closing < settings.minImpactSpeed then return end
  startContact(vs,rec,st,dt,st.clearJolt == m.joltAt and DW.simTime-dt or m.joltAt,before,dir,closing,point)
  st.struck, st.shared = true, shared
end

-- Heights of a tree's break come from the car, not from whichever ray hit first.
local function contactPoint(vs, rec, point)
  if not point then return P(vs.c) end
  return V(point.x,point.y,rec.cat.trunk and vs.c.z or point.z)
end

local function handleCandidate(vs, rec, dt)
  -- Infinite strength: nothing a vehicle does can matter, so do not spend rays on it.
  if rec.broken or rec.unbreakable or health(rec) == INF then return end
  local T = max(settings.lookahead, dt * 2.5)
  local dz = vs.vel.z*T
  if rec.wmax.z < vs.zmin+min(0,dz) or rec.wmin.z > vs.zmax+max(0,dz) then return end
  local fp = ensureFootprint(rec)
  if not fp.c then return end
  local tEnter, _, dir, closing = sweptOBB(vs.c,vs.p,vs.q,vs.e,vs.f,vs.vel,fp.c,fp.a,fp.b,fp.ha,fp.hb,T,
    vs.zmin,vs.zmax,rec.wmin.z,rec.wmax.z)
  if not tEnter then return end
  local states = DW.pairsState[vs.id]
  if not states then states = {}; DW.pairsState[vs.id] = states end
  local st = states[rec.key]
  if not st or not st.contact and DW.simTime-dt-st.seen > PAIR_MEMORY then
    st = { vid=vs.id }
    states[rec.key] = st
  end
  st.seen = DW.simTime
  local near = tEnter <= dt+.035
  if not near then return end
  if rec.shellBaseEnergy and tryShellImpact(vs,rec,dt) then return end

  local hp, effectiveMass = max(0,health(rec)), vs.mass*vs.factor
  local speed = vs.flatSpeed
  if rec.collidable == false or rec.kind == 'forest' and rec.flimsy and rec.cat.id == 'vegetation' then
    -- Leaves have no collision mesh worth probing; the crown itself gives way. So does
    -- anything else that has none.
    if tEnter <= dt*1.5+.005 and speed >= settings.minImpactSpeed and .5*effectiveMass*speed*speed >= hp then
      breakObject(rec,P(vs.heading),speed,vs.push,vs.id,P(vs.c))
    end
    return
  end
  -- Flimsy objects give way to a ray that finds their collision mesh, before the car can
  -- crash into it. So does anything a heavy vehicle would not feel. In a car, even a thin
  -- pole at high speed is a crash first.
  local share = rec.flimsy and 1 or settings.preBreakFraction*((rec.cat.structure or rec.cat.massive) and .08 or .25)*clamp(vs.mass/8000,.15,1)
  local needed = sqrt(2*hp/max(effectiveMass*share,1))
  -- Wheels roll over something as low as a speed bump.
  local low = rec.wmax.z < vs.zmin+.3 and not rec.flimsy
  if not (low or rec.shellBaseEnergy) and vs.speed >= needed then
    local into, _, hit = vehicleFaceHit(vs,rec,dt,max(settings.minImpactSpeed*(rec.flimsy and .3 or 1),needed))
    if into then
      if breakObject(rec,P(vs.heading),into,vs.push,vs.id,contactPoint(vs,rec,P(hit))) and rec.flimsy then vs.released = true end
      return
    end
  end
  if rec.streetPost then
    local pushDir,approach = P(vs.heading),speed
    local contact = approach >= max(settings.minImpactSpeed,needed) and streetPostContact(vs,rec)
    if contact then
      if breakObject(rec,pushDir,approach,vs.push,vs.id,contact) then
        local loss = approach-sqrt(max(0,approach^2-2*hp/effectiveMass))
        vs.veh:queueLuaCommand(string.format('thrusters.applyAccel(vec3(%.5f,%.5f,0),.06)',
          -pushDir.x*loss/.06,-pushDir.y*loss/.06))
      end
      return
    end
  end
  if st.contact then return end
  if tEnter < 0 or st.watch then return watchContact(vs,rec,st,dt) end
  if st.cooldownUntil and DW.simTime < st.cooldownUntil then return end
  local across, along = segmentAxes(rec)
  if across and dir.z == 0 then
    local s = vs.vel.x*across.x + vs.vel.y*across.y
    -- Mostly along it: a scrape or a hit on its end. The contact will tell which.
    if abs(s) < abs(vs.vel.x*along.x+vs.vel.y*along.y) then return end
    dir, closing = mul(across,s >= 0 and 1 or -1), abs(s)
  end
  if closing < settings.minImpactSpeed then return end
  startContact(vs,rec,st,dt,DW.simTime+tEnter,P(vs.vel),dir,closing,add(vs.c,mul(vs.vel,tEnter)))
end

-- The collider stays rigid until a whole frame has passed, which can cost the car far
-- more speed than breaking the object takes. Hand back the excess of a clean break, but
-- no more than a frame of crushing costs, so that a stopped car is never flung forward.
local function returnExcessLoss(vs, st, speed, hp, dt)
  if st.shared then return end
  local excess = min(min(250*dt,6),sqrt(max(0,st.sn0^2-2*hp/(st.mass*st.factor)))-max(0,speed))
  if excess > .3 then
    vs.veh:queueLuaCommand(string.format('thrusters.applyAccel(vec3(%.5f,%.5f,0),.06)',st.dir.x*excess/.06,st.dir.y*excess/.06))
  end
end

function processPending(dt)
  local pending, open = DW.pending, 0
  for i = 1, #pending do
    local st = pending[i]
    local vs, rec = DW.vehStates[st.vid], st.rec
    local finished = not vs or rec.broken or DW.simTime >= st.deadline
    if vs and not rec.broken then
      local normalSpeed = dot(vs.vel,st.dir)
      local decel = st.sn0-normalSpeed
      -- Gravity and ordinary braking during the short observation window do
      -- not count as impact confirmation. Observe more than one physics frame.
      if decel >= max(.8,min(1.5,.10*st.sn0),12*max(0,DW.simTime-st.contactAt)) then
        if not st.struck then
          -- Look right away, before the car rebounds
          local point, _, shared = findContact(vs,rec,(lostSpeed(st.before,vs.vel)))
          if point == false then
            -- Something else stopped the car. Its remaining speed can still hit this.
            st.clearJolt, st.clearV = vs.motion.joltAt, P(vs.vel)
            finished = true
          else
            st.struck, st.shared, st.impactPoint = true, shared, point or st.impactPoint
          end
        end
        if st.struck then
          local lost = .5*st.mass*st.factor*(st.sn0^2-max(normalSpeed,0)^2)
          st.peakLost = max(st.peakLost,lost)
          local hp = health(rec)
          -- Partway through the crash, or at once when it has already cost the full strength
          if st.willBreak and (st.peakLost >= hp or DW.simTime >= st.evalAt-dt*.5 and st.peakLost >= max(1,hp*.20)) then
            if locateVehicle(vs) and breakObject(rec,st.travelDir,st.sn0,st.push,st.vid,contactPoint(vs,rec,st.impactPoint)) then
              returnExcessLoss(vs,st,normalSpeed,hp,dt)
            end
            -- What is left of the speed belongs to the next object in the way.
            vs.motion.joltAt = nil
            finished = true
          end
        end
      end
      if finished and not rec.broken and st.peakLost > 0 and settings.damageAccumulation then
        local material = rec.material
        if (rec.cat.id == 'wall' or rec.cat.massive) and material and material.fragment == 'masonryChip' and st.peakLost > 18000 then
          spawnFragments(rec,st.impactPoint,mul(st.travelDir,-1),st.sn0,2)
        end
        local yield = DW.strength(rec)*(material and material.yield or .035)
        local permanent = (st.peakLost-yield)*(material and material.transfer or .8)
        if permanent > 0 then
          addDamage(rec,permanent)
          if health(rec) <= 0 then
            breakObject(rec,st.travelDir,st.sn0,st.push,st.vid,st.impactPoint)
          else
            applyLean(rec,st.dir)
          end
        end
      end
    end
    pending[i] = nil
    if not finished then
      open = open+1
      pending[open] = st
    else
      st.contact = false
      if st.peakLost > 0 then
        -- One crash is one hit, however long it lasts.
        st.cooldownUntil, st.joltAt = DW.simTime+.75, vs and vs.motion.joltAt
      else
        st.watch = true
      end
    end
  end
end

local nextCleanup = 0
function cleanupPairs()
  if DW.simTime < nextCleanup then return end
  nextCleanup = DW.simTime+.5
  for id, states in pairs(DW.pairsState) do
    for key, st in pairs(states) do
      if DW.simTime-st.seen > PAIR_MEMORY and not st.contact then states[key] = nil end
    end
    if not next(states) then DW.pairsState[id] = nil end
  end
end

local function drawDebug(cands)
  pcall(function()
    for _, rec in ipairs(cands) do
      local fp = rec.fp
      if fp then
        local z = rec.wmin.z + 0.2
        local col = ColorF(1, clamp(1 - rec.damage / max(rec.energy, 1), 0, 1), 0, 1)
        local corners = {}
        for i, s in ipairs({ { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }) do
          local c = add(add(fp.c, mul(fp.a, fp.ha * s[1])), mul(fp.b, fp.hb * s[2]))
          corners[i] = vec3(c.x, c.y, z)
        end
        for i = 1, 4 do debugDrawer:drawLine(corners[i], corners[i % 4 + 1], col) end
        debugDrawer:drawTextAdvanced(vec3(fp.c.x, fp.c.y, rec.wmax.z),
          String(string.format('%s %.0fkJ', rec.cat.id, health(rec) / 1000)), ColorF(1, 1, 1, 1), true, false, ColorI(0, 0, 0, 160))
      end
    end
  end)
end

-- Objects around a vehicle. The list covers some extra ground so that it lasts for
-- several frames, because putting it together costs far more than checking distances.
local function listUsable(m)
  return m.near and DW.simTime <= m.nearUntil and m.nearGrid == DW.grid and m.nearForest == DW.forestCache
end

-- For when objects have come back: vehicles look around again in the next frame.
function forgetNearby()
  for _, m in pairs(DW.motionSamples) do m.near = nil end
end

local function nearbyObjects(vs, x, y, r)
  local m = vs.motion
  if not listUsable(m) or sqrt((x-m.nearX)^2+(y-m.nearY)^2)+r > m.nearR then
    local reach = r+5+.25*m.speed
    local list, ahead = gridQuery(x-reach,y-reach,x+reach,y+reach,{},nil,x,y,reach), {}
    -- Unknown forest further out can wait a few frames. Until then the list is a short one.
    local near = r+1+.1*m.speed
    if not forestNearby(x,y,vs.c.z,near,reach,x+vs.vel.x*.6,y+vs.vel.y*.6,list,ahead) then reach = near end
    m.near, m.nearUntil, m.nearGrid, m.nearForest = list, DW.simTime+.4+.2*random(), DW.grid, DW.forestCache
    m.nearX, m.nearY, m.nearR, m.ahead = x, y, reach, ahead
  end
  return m.near
end

-- The part of that list to go through every frame, good for the next few metres. If it
-- is empty, it is good until the vehicle gets to the nearest object.
local function closestObjects(vs, list, x, y, r)
  local m = vs.motion
  local close = m.close
  if not close then close = {}; m.close = close end
  if m.closeOf ~= list or sqrt((x-m.closeX)^2+(y-m.closeY)^2)+r > m.closeR then
    local limit = m.nearR-sqrt((x-m.nearX)^2+(y-m.nearY)^2)
    local radius, gap, count = min(limit,r+1.5+.12*m.speed), limit, 0
    for i = 1, #list do
      local rec = list[i]
      local dx, dy, reach = rec.mx-x, rec.my-y, rec.reach+radius
      local d2 = dx*dx+dy*dy
      if d2 < reach*reach then
        count = count+1
        close[count] = rec
      elseif count == 0 then
        gap = min(gap,sqrt(d2)-rec.reach)
      end
    end
    for i = #close, count+1, -1 do close[i] = nil end
    m.closeOf, m.closeX, m.closeY, m.closeR = list, x, y, count == 0 and gap or radius
  end
  return close
end

local function checkSurroundings(vs, dt, T, debugCands)
  local m = vs.motion
  local ex, ey = vs.vel.x*T*.5, vs.vel.y*T*.5
  local travel = sqrt(ex*ex+ey*ey)
  if m.closeOf and not m.close[1] and m.closeOf == m.near and listUsable(m)
    and sqrt((m.x+ex-m.closeX)^2+(m.y+ey-m.closeY)^2)+m.size+travel < m.closeR then return end
  if not locateVehicle(vs) then return end
  local x, y, span = vs.c.x+ex, vs.c.y+ey, vs.e+vs.f+.5+travel
  local close = closestObjects(vs,nearbyObjects(vs,x,y,span),x,y,span)
  for i = 1, #close do
    local rec = close[i]
    local dx, dy, reach = rec.mx-x, rec.my-y, rec.reach+span
    if dx*dx+dy*dy < reach*reach and not rec.broken then
      local okc, err = pcall(handleCandidate, vs, rec, dt)
      if not okc then warnOnce('cand', 'Impact check error: %s', tostring(err)) end
      if debugCands then debugCands[#debugCands+1] = rec end
    end
  end
  if vs.released then pcall(releaseAhead,vs,dt) end
end

-- Reads the forest around a vehicle bit by bit. One that is standing still or was just
-- placed gets its surroundings ready for when it drives off. Returns the work left.
local function readForest(m, moving, work)
  if not moving and DW.simTime >= (m.surveyAt or 0) then
    m.surveyAt, m.ahead = DW.simTime+30, {}
    forestNearby(m.x,m.y,m.z,-1,12,m.x,m.y,nil,m.ahead)
  end
  if not (m.ahead and m.ahead[1]) then return work end
  return readForestAhead(m.ahead,m.z,work)
end

local frame = 0
function processVehicles(dt)
  local states = DW.vehStates
  local debugCands = settings.debugDraw and {} or nil
  local T = max(settings.lookahead, dt * 2.5)
  local pace = clamp(dt*60,.5,3)
  local work = FOREST_WORK*pace
  frame = frame+1
  for _, veh in ipairs(getVehicles()) do
    local ok, vs, m = pcall(getVehState, veh)
    if ok and vs then
      m = vs.motion
      states[vs.id], vs.frame = vs, frame
      if vs.moving then checkSurroundings(vs,dt,T,debugCands) end
    end
    if ok and m then
      local share = max(work,FOREST_WORK_EACH*pace)
      work = work-share+readForest(m,vs and vs.moving,share)
    end
  end
  for id, vs in pairs(states) do if vs.frame ~= frame then states[id] = nil end end
  if debugCands then drawDebug(debugCands) end
end
end

DW.impactFactor, DW.forgetVehicleContacts, DW.streetPostContact, DW.processVehicles =
  impactFactor, forgetVehicleContacts, streetPostContact, processVehicles
DW.processPending, DW.cleanupPairs, DW.forgetNearby = processPending, cleanupPairs, forgetNearby
end
