-- Creates the pieces of a broken object and manages their lifetime and collision.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local abs, min, max, sqrt, sin, cos, floor, rad, random = math.abs, math.min, math.max, math.sqrt, math.sin, math.cos, math.floor, math.rad, math.random
local WIND_BATCH_SIZE = 7
local INF = math.huge
local settings, warnOnce, motion, effects = DW.settings, DW.warnOnce, DW.motion, DW.effects
local V, add, sub, mul, dot, cross, len, norm, flat, clamp, UP, construction, callBox, getObjId, getScaleVec =
  DW.V, DW.add, DW.sub, DW.mul, DW.dot, DW.cross, DW.len, DW.norm, DW.flat, DW.clamp, DW.UP, DW.construction, DW.callBox, DW.getObjId, DW.getScaleVec
local setPose, deleteObj, surfaceHeight, trunkRadius, ensureFootprint =
  DW.setPose, DW.deleteObj, DW.surfaceHeight, DW.trunkRadius, DW.ensureFootprint
local breakup

local function spawnClone(shape, pos, X, Y, Z, scale)
  if not shape or shape == '' or type(createObject) ~= 'function' then return nil end
  local o
  local ok = pcall(function()
    o = createObject('TSStatic')
    o:setField('shapeName', 0, shape)
    o:setField('collisionType', 0, 'None')
    o:setField('decalType', 0, 'None')
    pcall(function() o.canSave = false end)
    pcall(function() o.scale = vec3(scale.x, scale.y, scale.z) end)
    setPose(o, pos, X, Y, Z)
    o:registerObject('')
  end)
  if not ok or not o then
    if o then deleteObj(o) end
    warnOnce('clone', 'Could not spawn debris objects')
    return nil
  end
  pcall(function() scenetree.MissionCleanup:addObject(o) end)
  local id = getObjId(o)
  if id then DW.known[id] = false end
  return o
end

local function removeDebris(d)
  if d.solid then DW.collisionDirty = true end
  if d.endCap then deleteObj(d.endCap); d.endCap=nil end
  if d.obj then deleteObj(d.obj) end
  d.obj = nil
  d.dead = true
end

-- Runs for every moving piece in every frame. The two vectors are used again and again,
-- and an error is caught once per piece by updateDebris.
local forward, up, direct
local function applyDebrisPose(d)
  local p, X, Y, Z = motion.pose(d)
  if not p then return end
  if direct == nil then
    direct = pcall(function()
      forward, up = vec3(0, 1, 0), vec3(0, 0, 1)
      forward.x, up.x = Y.x, Z.x
      local q = quatFromDir(forward, up)
      assert(q.x and q.y and q.z and q.w)
    end)
  end
  if direct then
    forward.x, forward.y, forward.z = Y.x, Y.y, Y.z
    up.x, up.y, up.z = Z.x, Z.y, Z.z
    local q = quatFromDir(forward, up)
    d.obj:setPosRot(p.x, p.y, p.z, q.x, q.y, q.z, q.w)
    if d.endCap then d.endCap:setPosRot(p.x, p.y, p.z, q.x, q.y, q.z, q.w) end
  else
    setPose(d.obj, p, X, Y, Z)
    if d.endCap then setPose(d.endCap, p, X, Y, Z) end
  end
end

-- Take a piece away. Near the player it sinks into the ground instead of blinking out.
local function retireDebris(d, now)
  if d.solid then
    -- Freeing its collision costs a rebuild. Share one, or wait until nobody is driving.
    if not (now or DW.collisionDirty or effects.playersParked() or d.age > (d.settledAt or 0)+settings.debrisLifetime+60) then return end
    pcall(function() d.obj:setField('collisionType', 0, 'None'); d.obj:postApply() end)
    d.solid, DW.collisionDirty = false, true
  end
  d.solidType = nil
  if (effects.distance(add(d.pivot, d.disp)) or INF) > 120 then return removeDebris(d) end
  local lo, hi = callBox(d.obj, 'getWorldBox')
  d.leaving, d.sunk = lo and hi.z-lo.z+.1 or 1, 0
end

-- Over the cap, give up small fragments first, then distant and loose pieces.
-- Pieces of one tree or building go together.
local function trimDebris()
  local alive = 0
  for _, d in ipairs(DW.debrisList) do if not d.dead and not d.leaving then alive = alive + 1 end end
  if alive <= settings.maxDebris then return end
  local list, score = {}, {}
  for i, d in ipairs(DW.debrisList) do
    if not d.dead and not d.leaving then
      list[#list+1] = d
      score[d] = (d.expire and 4e6 or 0)+(d.solid and 0 or 2e6)+(d.settled and 1e6 or 0)
        +min(effects.distance(add(d.pivot, d.disp)) or 0, 9e5)-i*.001-(d.bornAt == DW.simTime and 1e8 or 0)
    end
  end
  table.sort(list, function(a, b) return score[a] > score[b] end)
  for _, victim in ipairs(list) do
    if alive <= settings.maxDebris then return end
    for _, d in ipairs(victim.group or { victim }) do
      if not d.dead and not d.leaving then retireDebris(d, true); alive = alive - 1 end
    end
  end
end

local function loadDebrisMaterials()
  if not DW.fragmentsLoaded then
    if type(loadJsonMaterialsFile) == 'function' then pcall(loadJsonMaterialsFile,'/art/destructibleWorld/main.materials.json') end
    DW.fragmentsLoaded = true
  end
end

local function fractureHeight(rec, base, height)
  if rec.treeFailure ~= 'snap' or height < 2.5 or rec.collidable == false then return end
  local file = rec.shape:lower():match('([^/\\]+)$') or ''
  if file:find('group',1,true) or file:find('blocker',1,true) or file:find('stump',1,true)
    or file:find('wall',1,true) or file:find('treeline',1,true) then return end
  local cut = height*(.13+.035*sin(base.x*.09+base.y*.11))
  if rec.impactPoint then
    cut = rec.impactPoint.z-base.z
    if cut < .35 then return end
  end
  return clamp(cut,.42,min(4.2,height*.32))
end

local function measureFractureRadius(rec, root, height, cut)
  -- A forest datablock's brush radius can include lower branches. Measure the
  -- standing collision mesh across the stem before removing the original tree.
  local estimate = min(rec.trunkR or INF,trunkRadius(height))
  local id = rec.kind == 'static' and rec.id or (DW.forestObj and getObjId(DW.forestObj))
  if not (id and Engine and Engine.castRay) then return estimate end
  local origin = vec3(root.x,root.y,root.z+cut*.86)
  local reach = clamp(estimate*3.5,.65,2.5)
  local radius
  for _,axis in ipairs({vec3(1,0,0),vec3(0,1,0)}) do
    local a,b = origin-axis*reach,origin+axis*reach
    local left,right = Engine.castRay(a,b,false,false),Engine.castRay(b,a,false,false)
    if left and right and left.pt and right.pt and getObjId(left.obj)==id and getObjId(right.obj)==id then
      local low,high = (left.pt-origin):dot(axis),(right.pt-origin):dot(axis)
      local half = (high-low)*.5
      if low<.035 and high>-.035 and half>.06 and half<.05+height*.045 then
        radius = min(radius or INF,half)
      end
    end
  end
  return radius or estimate
end

-- Lets a broken object, or one part of it, go.
-- rec: broken record, or a part of one that brings its own box, scale and way to fall
local function dropPiece(rec, dir, speed, push)
  local fp = ensureFootprint(rec)
  local P0, X0, Y0, Z0 = rec.pos0, rec.X0, rec.Y0, rec.Z0
  if not (P0 and X0) then return end
  local cat = rec.cat
  local h = max(rec.whole and .02 or .3, rec.wmax.z - rec.wmin.z)
  local base = V(fp.c.x, fp.c.y, rec.wmin.z)
  local scale = rec.partScale or rec.kind == 'static' and getScaleVec(rec.obj) or rec.scale
  local upperOrigin,stump,cut,radius = P0,nil,nil,nil
  if cat.trunk then
    local root = V(base.x,base.y,clamp(P0.z,rec.wmin.z,rec.wmin.z+.22*h))
    cut = fractureHeight(rec,root,rec.wmax.z-root.z)
    if cut then
      loadDebrisMaterials()
      radius = clamp(rec.fractureRadius or trunkRadius(h),.075,1.2)
      local trunk = spawnClone('/art/destructibleWorld/fracturedStump.dae',root,X0,Y0,Z0,V(radius,radius,cut))
      if trunk then
        stump = {obj=trunk,kind='stump',treePart='stump',sourceKey=rec.key,settled=true,settledAt=0,
          age=0,owner=rec,solidType='Visible Mesh',pivot=root,cutHeight=cut,bornAt=DW.simTime,
          offset=V(),disp=V(),theta=0,yaw=0,axis=V(1,0,0),X0=X0,Y0=Y0,Z0=Z0}
        local fraction = cut/(rec.wmax.z-root.z)
        -- Preserve the native crown and its LODs. Shorten its trunk by the section
        -- left standing, keeping the pre-impact crown height and width at separation.
        upperOrigin = add(root,add(mul(sub(P0,root),1-fraction),mul(Z0,cut)))
        scale = V(scale.x,scale.y,scale.z*(1-fraction))
        base = add(root,mul(Z0,cut))
      end
    end
    rec.treeFailure = stump and 'snap' or 'uproot'
  end
  -- A low bush is run flat where it stands. Wind and taller plants tip over.
  local trampled = cat.behavior == 'flatten' and rec.breakSource == 'vehicle' and h <= 1.3*fp.maxDim
  if trampled then
    local foot = P0.z <= rec.wmin.z+.4*h and P0.z or rec.wmin.z
    upperOrigin = V(P0.x,P0.y,foot+(P0.z-foot)*.28)
    scale = V(scale.x*1.12,scale.y*1.12,scale.z*.28)
  end
  local obj = spawnClone(rec.shape, upperOrigin, X0, Y0, Z0, scale)
  if not obj then if stump then removeDebris(stump) end;return end
  local behavior = rec.behavior or rec.material and rec.material.behavior or cat.behavior or 'topple'
  local bendPost = rec.streetPost and rec.breakSource == 'vehicle' and speed < 29
  if bendPost then behavior = 'topple' end
  if rec.railTerminal then behavior='shove' end
  if trampled then behavior = 'trampled' end
  if cat.id == 'wall' and not rec.whole and (rec.material == construction.concrete or rec.material == construction.masonry) then behavior = 'topple' end
  -- A short timber panel can tear free in the wind. Vehicle strikes tip it at its posts.
  if rec.material == construction.timber and rec.breakSource == 'wind' and fp.maxDim <= 5 then behavior = 'fling' end
  if behavior == 'fling' and fp.maxDim > 5 and not rec.whole then behavior = 'topple' end
  -- What lost its support falls to wherever the ground is now.
  if rec.dropped then behavior = max(h, fp.maxDim) <= 14 and 'fling' or 'crumble' end
  -- A long, thin footprint can only fall across its long side. A pole pivots on its
  -- post, and a pole with a long arm rolls so that the arm ends up on the ground.
  local long, short = fp.a, fp.b
  if fp.hb > fp.ha then long, short = short, long end
  local longH, shortH = max(fp.ha, fp.hb), min(fp.ha, fp.hb)
  local isPole = cat.scale == 'pole' and P0.z <= rec.wmin.z+.3*h
    and abs(dot(sub(P0,fp.c),fp.a)) <= fp.ha+.1 and abs(dot(sub(P0,fp.c),fp.b)) <= fp.hb+.1
  local fallDir = dir
  if not cat.trunk and not bendPost and longH > 2.5*shortH and (not isPole or longH > .15*h) and behavior ~= 'hinge' then
    fallDir = mul(short, dot(short,dir) < 0 and -1 or 1)
  elseif behavior == 'fling' then
    local a, b = dot(fp.a,dir), dot(fp.b,dir)
    fallDir = abs(a) > abs(b) and mul(fp.a, a < 0 and -1 or 1) or mul(fp.b, b < 0 and -1 or 1)
  end
  if rec.fallTo then fallDir = rec.fallTo end
  local axis = norm(cross(UP, fallDir))
  local function reachAlong(v) return abs(dot(v,fp.a))*fp.ha+abs(dot(v,fp.b))*fp.hb end
  -- Something wider than it is tall slides. Tipping it over would stand it on edge.
  if behavior == 'topple' and not (cat.trunk or isPole or bendPost or rec.fallTo) and 2*reachAlong(fallDir) > h then behavior = 'shove' end
  local d = {
    obj = obj, kind = behavior, P0 = P0, X0 = X0, Y0 = Y0, Z0 = Z0, axis = axis,
    theta = 0, omega = 0, disp = V(0, 0, 0), vel = V(0, 0, 0), yaw = 0, yawRate = 0,
    age = 0, h = h, zmin0 = rec.wmin.z, groundZ = rec.wmin.z, settled = false,
    bornAt = DW.simTime, unplaced = true, material = effects.materialOf(rec), owner = rec.whole or rec, delay = rec.delay,
    yawSpin = rec.yawSpin,
  }
  if rec.collidable ~= false and (cat.trunk or cat.id == 'concrete_barrier' or behavior == 'hinge'
     or (cat.id == 'wall' and behavior ~= 'crumble' and (not rec.whole or rec.material ~= construction.building))) then
    d.solidType = (rec.savedCollision and rec.savedCollision ~= '') and rec.savedCollision or 'Collision Mesh'
  end
  if stump then
    d.kind,d.treePart,d.sourceKey,d.pivot = 'snapped','crown',rec.key,base
    d.cutHeight, d.radius = cut,radius
    d.h = max(1,h-cut)
    d.omega = clamp(speed*.46*push/d.h,.4,2.8)
    d.slideDir = len(dir)>.1 and dir or V(0,1,0)
    d.slideSpeed = clamp(speed*(rec.breakSource=='wind' and .065 or .12),1.8,5)
    d.floor = stump.pivot.z+radius*.75
    d.thetaMax = math.pi*.5
    d.root, d.fallDir, d.halfWidth = stump.pivot, dir, min(2, d.h*.12)
    d.endCap = spawnClone('/art/destructibleWorld/fracturedButt.dae',upperOrigin,X0,Y0,Z0,V(radius,radius,radius))
    DW.debrisList[#DW.debrisList+1] = stump
    d.group = {stump, d}
    stump.group = d.group
  elseif behavior == 'hinge' then
    local along, reach = fp.a, fp.ha
    if fp.hb > fp.ha then along, reach = fp.b, fp.hb end
    local hit = rec.impactPoint or base
    local endSign = dot(sub(hit,base),along) >= 0 and -1 or 1
    d.pivot = add(base,mul(along,endSign*reach))
    local swing = endSign*(along.y*dir.x-along.x*dir.y)
    d.yawTarget = (swing >= 0 and 1 or -1)*rad(rec.material.spanAngle)*clamp(speed/24,.35,1)
    d.thetaMax = rad(rec.material == construction.rail and 18 or 30)
    d.foldTime = clamp(.9-speed*.014,.22,.8)
  elseif behavior == 'topple' or behavior == 'flatten' then
    -- pivot on the ground at the far edge of the footprint
    d.pivot = add(base, mul(fallDir, reachAlong(fallDir)))
    d.thetaMax = rad(behavior == 'flatten' and 80 or ((cat.trunk or bendPost) and 86 or 89.5))
    if bendPost then
      d.pivot = V(P0.x,P0.y,rec.wmin.z)
    elseif isPole then
      d.pivot = add(V(P0.x,P0.y,rec.wmin.z), mul(fallDir,min(reachAlong(fallDir),.05+.02*h)))
      -- A lamp head or a short arm on the falling side touches down first.
      local overhang = dot(sub(base,d.pivot),fallDir)+reachAlong(fallDir)
      if overhang > .3 then d.thetaMax = min(d.thetaMax, math.atan2(h,overhang)) end
    end
    d.fallDir, d.halfWidth = fallDir, min(4, reachAlong(V(-fallDir.y,fallDir.x,0)))
    d.omega = clamp(speed * 0.5 * push / h, 0.25, behavior == 'flatten' and 6 or 3)*(rec.pushScale or 1)
    if rec.fallTo then
      -- A wall of a collapsing building starts slowly, gives way at its foot and may land on the heap.
      d.omega, d.sag, d.lieAt = clamp(.9/sqrt(h), .25, .7)*rec.pushScale, rec.sag, rec.lieAt
      d.thetaMax = rad(rec.lieAt > 0 and 82 or 88.5)
    end
    if behavior == 'flatten' then d.sink = min(0.4, h * 0.3) end
  elseif behavior == 'fling' then
    d.pivot = add(base, V(0, 0, h * 0.5))
    d.halfH, d.reach, d.span = h*.5, reachAlong(fallDir), max(h*.5, longH)
    local f = min((rec.fling or cat.fling or 0.5) * push, 1.1) * clamp(speed, 0, 40)
    d.vel = V(dir.x * f + (random() - 0.5) * 0.6 + (rec.kickX or 0), dir.y * f + (random() - 0.5) * 0.6 + (rec.kickY or 0),
      (rec.lift or 1 + random() * 1.5) + f * 0.12)
    d.omega = clamp(f / max(h, 0.5), 1, 9) * (random() < 0.5 and 1 or -1)
    d.yawRate = (random() - 0.5) * 3
    if rec.slowTurn then d.omega, d.yawRate = clamp(abs(d.omega), .6, 1.8), d.yawRate*.4 end
    d.windDrag = clamp((cat.fling or .5)*1.5/max(1,h*.38), .18, 1.15)
    d.nextGroundProbe = 0
  elseif behavior == 'shove' then
    d.reach = reachAlong(dir)
    d.pivot = add(base, V(0, 0, h * 0.5))
    local f = min((cat.shove or 0.3) * push, 0.9) * clamp(speed, 0, 40)
    d.vel = V(dir.x * f, dir.y * f, 0)
    d.yawRate = (random() - 0.5) * f * 0.6
  elseif behavior == 'crumble' then
    d.pivot = base
    d.sinkDur = breakup.collapseTime(h)
    d.leanMax = rad(4 + random() * 6)
    d.sinkDepth = h*1.02+sin(d.leanMax)*longH -- the raised side has to disappear too
    d.deleteWhenDone = true
  else
    d.pivot = base
  end
  d.offset = sub(upperOrigin, d.pivot)
  applyDebrisPose(d)
  DW.debrisList[#DW.debrisList + 1] = d
end

-- How an object comes apart is decoration: when that fails it still falls in one piece.
local function attempt(name, ...)
  local ok, result = pcall(breakup[name], ...)
  if ok then return result end
  DW.warnOnce('breakup', 'Could not break an object into pieces (%s): %s', name, tostring(result))
end

-- dir: unit horizontal push direction, speed: impact speed (m/s)
local function startDebris(rec, dir, speed, push)
  push = push or 1
  if len(flat(dir)) < .5 then
    -- Crushed from straight above: fall any way.
    local a = random()*math.pi*2
    dir = V(cos(a),sin(a),0)
  end
  local site = attempt('open', rec, dir, speed)
  ensureFootprint(rec)
  if not (rec.pos0 and rec.X0) then return end
  if site and site.detail > 0 then loadDebrisMaterials() end
  if rec.material ~= construction.glass then
    local crumbles = rec.cat.behavior == 'crumble' and rec.cat.id ~= 'rock'
    local parts = site and not rec.dropped and attempt('parts', site)
    if site and not parts and crumbles and not (rec.dropped and max(site.h, rec.fp.maxDim) <= 14) then
      loadDebrisMaterials()
      parts = attempt('shell', site)
      attempt('collapse', site, not parts)
    end
    if parts then
      for _, piece in ipairs(parts) do dropPiece(piece, dir, speed, push) end
    else
      dropPiece(rec, dir, speed, push)
    end
  end
  if site then attempt('scatter', site) end
  attempt('flush')
  trimDebris()
end

-- Chips off an object that keeps standing
local function spawnFragments(rec, point, dir, speed, count)
  if not (rec.material and rec.material.fragment) then return end
  ensureFootprint(rec)
  loadDebrisMaterials()
  attempt('chip', rec, point, dir, speed, count)
end

local updateDebris
do
  local world = { surface = surfaceHeight }
  function world.landed(d, speed)
    if not d.material then return end
    local length = d.halfH and 2*max(d.halfH, d.reach) or d.h
    local p = add(d.pivot, d.disp)
    if d.fallDir then p = add(p, mul(d.fallDir, length*.6)) end
    effects.landed(d.material, p, length, speed, settings)
    attempt('landed', d, add(d.pivot, d.disp), length)
  end

  local function expired(d)
    return d.settled and settings.debrisLifetime > 0 and d.age > (d.settledAt or 0)+settings.debrisLifetime
  end

  local function advance(d, dt)
    if motion.advance(d, dt, world) then applyDebrisPose(d) end
    if d.leaving then
      d.sunk = d.sunk+d.leaving/clamp(d.leaving*.5, .5, 2.5)*dt
      if d.sunk >= d.leaving then removeDebris(d) else applyDebrisPose(d) end
    elseif d.expire then
      if d.age >= d.expire then retireDebris(d) end
    elseif d.deleteWhenDone then
      if d.settled then removeDebris(d) end
    elseif expired(d) then
      for _, other in ipairs(d.group or {}) do
        if not other.dead and not other.leaving and not expired(other) then return end
      end
      retireDebris(d)
    end
  end

  updateDebris = function(dt)
    attempt('update')
    world.clear = not DW.collisionDirty
    world.windy = settings.enabled and DW.simTime < DW.debrisWindUntil
    local n, alive = #DW.debrisList, 0
    local check = floor(DW.simTime*2) ~= floor((DW.simTime-dt)*2)
    for i = 1, n do
      local d = DW.debrisList[i]
      -- Most pieces lie still. Look twice a second whether their time is up, at all of them
      -- in the same frame so that the solid ones share a collision rebuild.
      if d.settled and not (check or d.dead or d.leaving or d.deleteWhenDone) then
        d.age = d.age+dt
      elseif not d.dead then
        local ok, err = pcall(advance, d, dt)
        if not ok then
          warnOnce('debris', 'Debris error: %s', tostring(err))
          removeDebris(d)
        end
      end
      if not d.dead then
        alive = alive+1
        if alive ~= i then DW.debrisList[alive] = d end
      end
    end
    for i=alive+1,n do DW.debrisList[i] = nil end
  end
end

local settleCollisions, freeResetVehicles
do
  local nextSolidCheck, lastSolidBatch = 0, -INF

  -- A car can be recovered onto a trunk that fell behind it. Let go of the trunk
  -- and it turns solid again once the car has left.
  freeResetVehicles = function()
    if not next(DW.justReset) or type(getAllVehicles) ~= 'function' then return end
    for _, vehicle in ipairs(getAllVehicles()) do
      if DW.justReset[getObjId(vehicle)] then pcall(function()
        local box = vehicle:getSpawnWorldOOBB()
        local p, reach = box:getCenter(), box:getHalfExtents():length()*.7
        for _, d in ipairs(DW.debrisList) do
          local lo, hi = d.solidMin, d.solidMax
          if d.solid and lo and max(lo.x-p.x,p.x-hi.x,lo.y-p.y,p.y-hi.y,lo.z-p.z,p.z-hi.z) < reach then
            d.obj:setField('collisionType',0,'None')
            d.obj:postApply()
            d.solid, DW.collisionDirty = false, true
          end
        end
      end) end
    end
    for id, at in pairs(DW.justReset) do if DW.simTime-at > .15 then DW.justReset[id] = nil end end
  end

  settleCollisions = function()
    if #DW.debrisList == 0 or type(getAllVehicles) ~= 'function' then return end
    -- Join a rebuild that is about to happen. Otherwise leave longer gaps where rebuilding is slow.
    if DW.simTime < nextSolidCheck and not DW.collisionDirty then return end
    -- Share storm collision rebuilds. Allow an independent batch when the storm
    -- has gone several seconds without changing static collision.
    if DW.simTime < DW.debrisWindUntil and not DW.collisionDirty and DW.simTime-lastSolidBatch < 7 then return end
    nextSolidCheck = DW.simTime+clamp(DW.reloadCost*60,1,8)
    local positions, promoted = nil, 0
    for _,d in ipairs(DW.debrisList) do
      if d.solidType and not d.solid and d.settled and d.obj then
        if not positions then
          positions = {}
          for _,vehicle in ipairs(getAllVehicles()) do
            pcall(function()
              local box = vehicle:getSpawnWorldOOBB()
              positions[#positions+1] = {p=box:getCenter(), radius=box:getHalfExtents():length()+1}
            end)
          end
        end
        if not d.solidMin then d.solidMin,d.solidMax=callBox(d.obj,'getWorldBox') end
        local lo,hi = d.solidMin,d.solidMax
        local nearby, clear = false, true
        if lo then
          for _,v in ipairs(positions) do
            local p = v.p
            local dx,dy,dz = max(lo.x-p.x,0,p.x-hi.x),max(lo.y-p.y,0,p.y-hi.y),max(lo.z-p.z,0,p.z-hi.z)
            local distance = dx*dx+dy*dy+dz*dz
            if distance <= v.radius*v.radius then clear=false; break end
            if distance < 160*160 then nearby=true end
          end
        end
        if clear and nearby then
          local ok = pcall(function()
            d.obj:setField('collisionType',0,d.solidType)
            d.obj:postApply()
          end)
          if ok then
            d.solid, DW.collisionDirty = true, true
            promoted = promoted+1
          else
            d.solidType = nil
          end
          if promoted >= WIND_BATCH_SIZE*2 then break end
        end
      end
    end
    if promoted > 0 then lastSolidBatch=DW.simTime end
  end
end

DW.trimDebris, DW.loadDebrisMaterials = trimDebris, loadDebrisMaterials
DW.spawnClone, DW.removeDebris, DW.spawnFragments, DW.fractureHeight, DW.measureFractureRadius =
  spawnClone, removeDebris, spawnFragments, fractureHeight, measureFractureRadius
DW.startDebris, DW.updateDebris, DW.settleCollisions, DW.freeResetVehicles =
  startDebris, updateDebris, settleCollisions, freeResetVehicles
require('ge/extensions/destructibleWorld/breakup')(DW)
breakup = DW.breakup
end
