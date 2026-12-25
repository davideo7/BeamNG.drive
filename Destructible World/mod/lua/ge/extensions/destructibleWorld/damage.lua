-- Damage, breaking, wind load and repair.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local abs, min, max, sqrt, rad = math.abs, math.min, math.max, math.sqrt, math.rad
local G = 9.81
local WIND_BATCH_INTERVAL = 1.15
local WIND_BATCH_SIZE = 7
local INF = math.huge
local M = DW.api
local settings, warnOnce, effects = DW.settings, DW.warnOnce, DW.effects
local V, P, add, sub, dot, cross, len, norm, flat, clamp, UP, rotate, sweptOBB, construction, getFieldStr, setPose =
  DW.V, DW.P, DW.add, DW.sub, DW.dot, DW.cross, DW.len, DW.norm, DW.flat, DW.clamp, DW.UP, DW.rotate, DW.sweptOBB, DW.construction, DW.getFieldStr, DW.setPose
local setHidden, setPosition, deleteObj, reloadCollision, notify, editorActive, gridQuery =
  DW.setHidden, DW.setPosition, DW.deleteObj, DW.reloadCollision, DW.notify, DW.editorActive, DW.gridQuery
local ensureFootprint, forestQuery, removeForestItem, restoreForestItem, spawnClone, removeDebris, fractureHeight =
  DW.ensureFootprint, DW.forestQuery, DW.removeForestItem, DW.restoreForestItem, DW.spawnClone, DW.removeDebris, DW.fractureHeight
local measureFractureRadius, startDebris, strength, recordBreak = DW.measureFractureRadius, DW.startDebris, DW.strength, DW.recordBreak

local windCategories = {
  traffic_signal=true, sign=true, billboard=true, cone=true, guardrail=true, fence=true,
  glass=true, vegetation=true, pole=true, tree=true, prop=true, heavy_prop=true, structure=true
}

-------------------------------------------------------------------------------
-- Damage & breaking
-------------------------------------------------------------------------------
local function health(rec)
  return strength(rec) - rec.damage
end

local function addDamage(rec, amount)
  if rec.damage == 0 then
    DW.damagedList[#DW.damagedList + 1] = rec
    DW.stats.damaged = DW.stats.damaged + 1
  end
  rec.damage, rec.damagedAt = rec.damage + amount, DW.simTime
end

local function applyLean(rec, dir)
  if rec.kind ~= 'static' or not rec.cat.lean then return end
  local fp = ensureFootprint(rec)
  if not (rec.pos0 and rec.X0) then return end
  local frac = clamp(rec.damage / max(strength(rec), 1), 0, 1)
  local ang = rad(rec.cat.lean) * frac * 0.8
  local axis = norm(cross(UP, dir))
  if len(axis) < 0.5 then return end
  local pivot = V(fp.c.x, fp.c.y, rec.wmin.z)
  -- The box of a pole with an arm is centred away from the post.
  if rec.cat.scale == 'pole' then pivot.x, pivot.y = rec.pos0.x, rec.pos0.y end
  local pos = add(pivot, rotate(sub(rec.pos0, pivot), axis, ang))
  if setPose(rec.obj, pos, rotate(rec.X0, axis, ang), rotate(rec.Y0, axis, ang), rotate(rec.Z0, axis, ang)) then
    rec.leaning = true
  end
end

local function breakObject(rec, dir, speed, push, vehicleId, hitPoint, treeMode)
  if rec.broken or strength(rec) == INF then return end
  rec.dropped = treeMode == 'drop'
  if rec.dropped then treeMode = 'uproot' end
  local fp=ensureFootprint(rec)
  if rec.cat.trunk then
    rec.treeFailure,rec.impactPoint=treeMode or 'snap',hitPoint
    if rec.pos0 and fp.c then
      local height=rec.wmax.z-rec.wmin.z
      local root=V(fp.c.x,fp.c.y,clamp(rec.pos0.z,rec.wmin.z,rec.wmin.z+.22*height))
      local cut=fractureHeight(rec,root,rec.wmax.z-root.z)
      if cut then rec.fractureRadius=measureFractureRadius(rec,root,height,cut) end
    end
  end
  if rec.kind == 'static' then
    rec.savedCollision = getFieldStr(rec.obj, 'collisionType')
    pcall(function() rec.obj:setField('collisionType', 0, 'None') end)
    pcall(function() rec.obj:postApply() end)
    setHidden(rec.obj, true)
    if rec.pos0 then setPosition(rec.obj, V(rec.pos0.x, rec.pos0.y, rec.pos0.z - 2000)) end
  else
    if not removeForestItem(rec) then
      warnOnce('forestRemove', 'Could not remove forest item; trees will not break')
      rec.unbreakable = true
      return
    end
  end
  rec.broken, rec.brokenAt, rec.repairing = true, DW.simTime, nil
  rec.breakSource, rec.impactVehicle, rec.breakSpeed = vehicleId and 'vehicle' or 'wind', vehicleId, speed
  rec.impactPoint = hitPoint
  DW.brokenList[#DW.brokenList + 1] = rec
  DW.stats.broken = DW.stats.broken + 1
  if rec.collidable ~= false then DW.collisionDirty = true end
  DW.lostSupport(rec, dir, vehicleId)
  -- The object is already gone from the world, so a debris failure must not undo the break.
  local before = #DW.debrisList
  local ok, err = pcall(startDebris, rec, dir, speed, push)
  if not ok then warnOnce('startDebris', 'Could not create debris: %s', tostring(err)) end
  -- Repairing just this object has to take its own pieces away again.
  for i = before+1, #DW.debrisList do DW.debrisList[i].owner = rec end
  ok, err = pcall(recordBreak, rec, vehicleId, speed)
  if not ok then warnOnce('statistics', 'Could not count a broken object: %s', tostring(err)) end
  effects.broke(rec, hitPoint, speed, settings)
  if (rec.cat.structure or rec.cat.id == 'bridge') and rec.energy > 300000 and not rec.dropped then
    notify('Structure collapsed!')
  end
  return true
end

local function loadTree(rec, wind, speed2, elapsed, canBreak)
  if not rec.treeWindResistance then
    local name = rec.shape:lower()
    local conifer = name:find('fir',1,true) or name:find('pine',1,true) or name:find('spruce',1,true)
      or name:find('cedar',1,true) or name:find('cypress',1,true) or name:find('redwood',1,true) or name:find('hemlock',1,true)
    -- NWS EF tree indicators put the expected uprooting gust at 87 mph (softwood) or 91 mph (hardwood).
    local reference = (conifer and 87 or 91)*.44704
    rec.treeSnapRatio = ((conifer and 104 or 110)*.44704/reference)^2
    local h = max(.5,rec.wmax.z-rec.wmin.z)
    local crownRatio = min(rec.wmax.x-rec.wmin.x,rec.wmax.y-rec.wmin.y)/h
    local exposure = clamp(1.08-.16*crownRatio,.89,1.08)
    local defaultEnergy = clamp(15000*(h/5)^2.5,2500,5e6)
    rec.treeWindResistance = (reference*exposure)^2/defaultEnergy
  end
  local load = speed2 / max(1,rec.treeWindResistance*health(rec))
  local gap = DW.simTime-(rec.treeWindAt or -INF)
  local previous = rec.windEpisode == DW.windEpisode and (rec.treeWindDose or 0) or 0
  local dose = max(0,previous-2*max(0,gap-elapsed))
  -- About three seconds at the reference gust. Well above it a shorter gust can uproot the tree.
  if load >= 1 then dose = min(3,dose+elapsed*load*load) else dose = max(0,dose-elapsed*2) end
  rec.windEpisode, rec.treeWindAt, rec.treeWindDose = DW.windEpisode, DW.simTime, dose
  if dose >= 3 and canBreak and speed2 > 0 then
    local speed = sqrt(speed2)
    return breakObject(rec,V(wind.x/speed,wind.y/speed,0),speed,.9,nil,nil,load >= rec.treeSnapRatio and 'snap' or 'uproot')
  end
  return false
end

local function loadScenery(rec, fields, sampleWind, elapsed, canBreak)
  if rec.windPass == DW.windPass or rec.broken or rec.unbreakable or not windCategories[rec.cat.id] then return false end
  -- At the limit of the strength scale, which says how hard to hit it, not what wind it stands.
  if rec.cat.structure and rec.energy >= DW.MOST_ENERGY then return false end
  rec.windPass = DW.windPass
  local full = strength(rec)
  if full == INF then return false end
  local h = rec.wmax.z-rec.wmin.z
  if not rec.windPoint then
    rec.windPoint = V((rec.wmin.x+rec.wmax.x)*.5, (rec.wmin.y+rec.wmax.y)*.5, rec.wmin.z+h*(rec.cat.trunk and .65 or .5))
  end
  local wind = sampleWind(rec.windPoint, fields)
  local speed2 = wind.x*wind.x + wind.y*wind.y
  if rec.cat.trunk then return loadTree(rec,wind,speed2,elapsed,canBreak) end
  if speed2 < 23*23 then return false end
  local speed = sqrt(speed2)
  local ux, uy = wind.x/speed, wind.y/speed
  local fp = ensureFootprint(rec)
  local width = 2*(fp.ha*abs(ux*fp.a.y-uy*fp.a.x) + fp.hb*abs(ux*fp.b.y-uy*fp.b.x))
  -- Air passes through wire mesh and the open space above and below a steel rail.
  local solid = rec.material == construction.wire and .23 or (rec.material == construction.rail and .32 or .82)
  local area = width*h*solid
  local work = .613*speed2*area*clamp(h*.17, .25, 2.4)
  if work >= health(rec) then
    return canBreak and breakObject(rec, V(ux,uy,0), speed, .9)
  end
  if settings.damageAccumulation and work >= full*.24 then
    addDamage(rec, work*.21*elapsed)
    if rec.kind == 'static' and rec.cat.lean and rec.damage-(rec.lastWindLean or 0) >= full*.13 then
      applyLean(rec,V(ux,uy,0))
      rec.lastWindLean = rec.damage
    end
  end
  return false
end

function M.clearWind()
  DW.windEpisode = DW.windEpisode+1
  DW.debrisWindUntil = 0
  for _, d in ipairs(DW.debrisList) do d.wind = nil end
end

function M.applyWind(fields, sampleWind, elapsed)
  if not DW.available or not DW.indexed or not settings.enabled or elapsed <= 0 or editorActive() then return 0 end
  local areas, broken = {}, 0
  DW.windPass = DW.windPass+1
  local canBreak = DW.simTime >= DW.nextWindBreakAt
  local budget = WIND_BATCH_SIZE*DW.windBatchScale
  for _, field in ipairs(fields) do
    local range = field.radius * 1.7
    local x, y = field.x, field.y
    -- Revisit trees directly under the core while the wider forest query rotates
    -- through its bounded sample. Each tree still receives at most one dose per pass.
    local core = min(10,field.radius*.18)
    local close = gridQuery(x-core, y-core, x+core, y+core, {})
    forestQuery(x,y,field.z,core,close,36)
    local candidates = {}
    for _, rec in ipairs(close) do
      if rec.cat.trunk then candidates[#candidates+1] = rec end
    end
    gridQuery(x-range, y-range, x+range, y+range, candidates)
    forestQuery(x, y, field.z, range, candidates, 200)
    if #candidates > 0 then areas[#areas+1] = {records=candidates, nextIndex=1} end
  end
  -- Give each path one successful break per turn, even when it has many ineligible meshes.
  while #areas > 0 and broken < budget do
    for i=#areas,1,-1 do
      local area = areas[i]
      while area.nextIndex <= #area.records do
        local rec = area.records[area.nextIndex]
        area.nextIndex = area.nextIndex+1
        if loadScenery(rec,fields,sampleWind,elapsed,canBreak) then
          broken = broken+1
          break
        end
      end
      if area.nextIndex > #area.records then table.remove(areas,i) end
      if broken == budget then break end
    end
  end
  if broken > 0 then
    DW.stats.windBroken = DW.stats.windBroken+broken
    DW.nextWindBreakAt = DW.simTime+WIND_BATCH_INTERVAL*max(1,broken/WIND_BATCH_SIZE)
  end
  DW.debrisWindUntil = DW.simTime+max(.5,elapsed*1.5)
  for _, d in ipairs(DW.debrisList) do
    if d.windDrag and not d.dead then
      local wind = sampleWind(add(d.pivot,d.disp), fields)
      d.wind = V(wind.x,wind.y,wind.z)
      if d.settled and not d.leaving and d.wind.z*d.windDrag > G*1.05 then
        d.settled, d.settledAt, d.rest = false, nil, nil
      end
    end
  end
  return broken
end

local finishRepairs
do
  -- Level oriented boxes of all vehicles, with a little clearance
  local function vehicleBoxes()
    local boxes = {}
    if type(getAllVehicles) ~= 'function' then return boxes end
    for _, vehicle in ipairs(getAllVehicles()) do
      pcall(function()
        local box = vehicle:getSpawnWorldOOBB()
        local half = box:getHalfExtents()
        local fwd = norm(flat(vehicle:getDirectionVector()))
        if len(fwd) < .5 then fwd = V(0, 1, 0) end
        local right = V(fwd.y, -fwd.x, 0)
        local e, f, up = .3, .3, .1
        for i, extent in ipairs({ half.x, half.y, half.z }) do
          local axis = box:getAxis(i-1)
          e, f, up = e+abs(dot(axis, fwd))*extent, f+abs(dot(axis, right))*extent, up+abs(axis.z)*extent
        end
        boxes[#boxes+1] = { c = P(box:getCenter()), p = fwd, q = right, e = e, f = f, up = up }
      end)
    end
    return boxes
  end

  local function occupied(rec, boxes)
    local fp = rec.fp
    if not (fp and fp.c) then return false end
    for _, b in ipairs(boxes) do
      if sweptOBB(b.c, b.p, b.q, b.e, b.f, V(), fp.c, fp.a, fp.b, fp.ha, fp.hb, 0,
        b.c.z-b.up, b.c.z+b.up, rec.wmin.z, rec.wmax.z) then return true end
    end
    return false
  end

  -- Put one object back. solid=false shows it but leaves its collision off.
  -- Returns false when the engine refuses to restore a forest item.
  local function restoreRecord(rec, solid)
    local obj = rec.obj
    if rec.kind == 'static' then
      if rec.broken then
        if solid then
          pcall(function() obj:setField('collisionType', 0, rec.savedCollision ~= '' and rec.savedCollision or 'Collision Mesh') end)
          pcall(function() obj:postApply() end)
        end
        if not (rec.pos0 and rec.X0) and rec.pos0 then setPosition(obj, rec.pos0) end
        setHidden(obj, false)
      end
      if rec.pos0 and rec.X0 and (solid or rec.broken) then setPose(obj, rec.pos0, rec.X0, rec.Y0, rec.Z0) end
    elseif not solid then
      -- A forest item cannot be shown without its collision, so a copy stands in.
      if not rec.standIn then rec.standIn = spawnClone(rec.shape, rec.pos, rec.X, rec.Y, rec.Z, rec.scale) end
    else
      if rec.standIn then deleteObj(rec.standIn); rec.standIn = nil end
      DW.forestCache[rec.key], DW.forestAll = nil, nil
      if not restoreForestItem(rec) then return false end
    end
    if solid then
      if rec.unlisted then
        -- The level was scanned while this object had no collision.
        rec.unlisted = nil
        if settings.affectStatics then DW.addStatic(obj) end
      end
      rec.broken, rec.leaning, rec.repairing = false, false, nil
    end
    return true
  end

  -- Puts the objects back that are broken or lean. One that a vehicle stands in goes
  -- on the waiting list. Returns whether the collision has to be rebuilt.
  local function restoreAll(queue, boxes, waiting)
    local needsCollisionReload, held, forestFailed = false, 0, 0
    for _, rec in ipairs(queue) do
      if rec.collidable ~= false and occupied(rec, boxes) then
        restoreRecord(rec, false)
        rec.repairing = true
        held = held+1
        waiting[#waiting+1] = rec
      else
        if rec.collidable ~= false then needsCollisionReload = true end
        if not restoreRecord(rec, true) then forestFailed = forestFailed + 1 end
      end
      rec.breakSource, rec.impactVehicle, rec.breakSpeed, rec.impactPoint = nil, nil, nil, nil
      rec.treeFailure, rec.crash = nil, nil
    end
    -- Vehicles remember what is around them for a moment. Repaired objects are news.
    DW.forgetNearby()
    if forestFailed > 0 then
      notify(string.format('%d trees could not be restored; reload the level to restore them.', forestFailed))
    elseif held > 0 then
      notify(held == 1 and 'One repaired object turns solid once the vehicle has moved away.'
        or string.format('%d repaired objects turn solid once the vehicles have moved away.', held))
    end
    return needsCollisionReload
  end

  -- Repair everything that was broken or damaged this session. An object that a
  -- vehicle stands in reappears at once and turns solid when the vehicle has left,
  -- because a soft body with a collider inside it explodes. immediate skips that
  -- wait: nothing may stay unrepaired when the editor opens or the mod unloads.
  function M.resetWorld(immediate)
    immediate = immediate == true or editorActive()
    DW.windEpisode = DW.windEpisode+1
    for _, d in ipairs(DW.debrisList) do removeDebris(d) end
    DW.debrisList = {}
    pcall(DW.breakup.clear)
    DW.clearSupport()
    effects.clear()
    local queue, waiting = {}, {}
    for _, list in ipairs({ DW.brokenList, DW.damagedList, DW.repairList }) do
      for _, rec in ipairs(list) do
        -- A damaged object that broke later is on two lists.
        if rec.broken or rec.leaning then
          if not rec.queued then rec.queued = true; queue[#queue+1] = rec end
        end
        rec.damage, rec.lastWindLean = 0, nil
      end
    end
    for _, rec in ipairs(queue) do rec.queued = nil end
    local needsCollisionReload = restoreAll(queue, immediate and {} or vehicleBoxes(), waiting)
    DW.brokenList, DW.damagedList, DW.repairList = {}, {}, waiting
    DW.pairsState, DW.pending = {}, {}
    DW.stats.broken, DW.stats.damaged, DW.stats.windBroken = 0, 0, 0
    DW.forestAll, DW.repairAllAt = nil, nil
    DW.debrisWindUntil = 0
    DW.nextWindBreakAt = DW.simTime
    if needsCollisionReload or DW.collisionDirty then reloadCollision() end
    DW.collisionDirty = false
  end

  -- Repair only the records that are keys of chosen, together with their pieces. The
  -- collision rebuild at the end of the frame covers all of them. Returns how many.
  local function repairSome(chosen)
    local queue, count = {}, 0
    for rec in pairs(chosen) do
      count = count+1
      if rec.broken or rec.leaning then queue[#queue+1] = rec end
      if rec.breakSource == 'wind' then DW.stats.windBroken = max(0, DW.stats.windBroken-1) end
      rec.damage, rec.lastWindLean, rec.treeWindDose = 0, nil, nil
    end
    if count == 0 then return 0 end
    local function keep(list)
      local kept = {}
      for _, rec in ipairs(list) do if not chosen[rec] then kept[#kept+1] = rec end end
      return kept
    end
    DW.brokenList, DW.damagedList = keep(DW.brokenList), keep(DW.damagedList)
    local debris = {}
    for _, d in ipairs(DW.debrisList) do
      if d.owner and chosen[d.owner] then removeDebris(d) elseif not d.dead then debris[#debris+1] = d end
    end
    DW.debrisList = debris
    DW.stats.broken, DW.stats.damaged = #DW.brokenList, #DW.damagedList
    if restoreAll(queue, vehicleBoxes(), DW.repairList) then DW.collisionDirty = true end
    return count
  end

  local function say(text) pcall(function() ui_message(text, 3, DW.logTag) end) end
  local function objects(n) return n == 1 and '1 object' or n..' objects' end

  -- Distance over the ground from a point to the box of an object
  local function distanceTo(rec, p)
    local dx, dy = max(rec.wmin.x-p.x, 0, p.x-rec.wmax.x), max(rec.wmin.y-p.y, 0, p.y-rec.wmax.y)
    return sqrt(dx*dx+dy*dy)
  end

  local function playerPosition()
    local ok, p = pcall(function() return P(be:getPlayerVehicle(0):getPosition()) end)
    if ok and p then return p end
    ok, p = pcall(function() return P(core_camera.getPosition()) end)
    return ok and p or nil
  end

  -- Repair what is broken or damaged within radius metres of the player. Returns how many.
  function M.repairNearby(radius)
    if editorActive() then M.resetWorld(true) return 0 end
    radius = type(radius) == 'number' and radius or settings.repairRadius
    local p, chosen = playerPosition(), {}
    if not p then return 0 end
    for _, list in ipairs({ DW.brokenList, DW.damagedList }) do
      for _, rec in ipairs(list) do if distanceTo(rec, p) <= radius then chosen[rec] = true end end
    end
    local waiting = #DW.repairList
    local count = repairSome(chosen)
    if #DW.repairList > waiting then return count end -- that has a message of its own
    say(count > 0 and 'Repaired '..objects(count)..' nearby' or string.format('Nothing to repair within %.0f m', radius))
    return count
  end

  -- Undo the player's last crash, or without one the last thing that broke. Pressing it
  -- again goes back one more crash. Returns how many objects came back.
  function M.undoLastBreak()
    if editorActive() then M.resetWorld(true) return 0 end
    local last
    for i = #DW.brokenList, 1, -1 do
      local crash = DW.brokenList[i].crash
      if crash and crash.player then last = crash break end
      last = last or crash
    end
    local chosen = {}
    for _, rec in ipairs(DW.brokenList) do if last and rec.crash == last then chosen[rec] = true end end
    local waiting = #DW.repairList
    local count = repairSome(chosen)
    -- What breaks next is a crash of its own, even right away.
    if last and DW.openCrashes[last.by] == last then DW.openCrashes[last.by] = nil end
    if #DW.repairList > waiting then return count end
    say(count > 0 and 'Last crash undone: '..objects(count)..' restored' or 'Nothing to undo')
    return count
  end

  local nextAutoRepair = 0
  local AUTO_BATCH = 40
  local function autoRepair()
    if DW.simTime < nextAutoRepair or #DW.brokenList+#DW.damagedList == 0 then return end
    nextAutoRepair = DW.simTime+1
    -- The storm would only take it down again.
    if DW.simTime < DW.debrisWindUntil then return end
    local due, any = {}, false
    local before = DW.simTime-settings.autoRepairDelay
    for _, rec in ipairs(DW.damagedList) do
      if not rec.broken and (rec.damagedAt or 0) <= before then due[rec], any = true, true end
    end
    -- One crash comes back as a whole.
    for _, rec in ipairs(DW.brokenList) do
      if (rec.crash and rec.crash.lastAt or rec.brokenAt) <= before then due[rec], any = true, true end
    end
    if not any then return end
    local points = {}
    if type(getAllVehicles) == 'function' then
      for _, vehicle in ipairs(getAllVehicles()) do pcall(function() points[#points+1] = P(vehicle:getPosition()) end) end
    end
    pcall(function() points[#points+1] = P(core_camera.getPosition()) end)
    local distance = settings.autoRepairDistance
    -- Neither the object nor a piece of it may appear or vanish right beside somebody.
    for _, d in ipairs(DW.debrisList) do
      if d.owner and due[d.owner] and not d.dead then
        for _, p in ipairs(points) do
          local dx, dy = d.pivot.x+d.disp.x-p.x, d.pivot.y+d.disp.y-p.y
          if dx*dx+dy*dy < min(distance, 25)^2 then due[d.owner] = nil break end
        end
      end
    end
    local chosen, count = {}, 0
    for rec in pairs(due) do
      local clear = count < AUTO_BATCH
      for _, p in ipairs(points) do clear = clear and distanceTo(rec, p) >= distance end
      if clear then chosen[rec], count = true, count+1 end
    end
    if count == 0 then return end
    repairSome(chosen)
    -- Leave longer gaps on maps where rebuilding the collision stutters.
    nextAutoRepair = DW.simTime+clamp(DW.reloadCost*120, 3, 30)
  end

  -- Resetting can move the vehicle and the game repeats it while the key is held, so wait
  -- until it has settled.
  function DW.vehicleWasReset(id)
    DW.endCrash(id)
    if settings.repairOnReset and DW.isPlayer(id) then DW.repairAllAt = DW.simTime+.3 end
  end

  finishRepairs = function()
    if DW.repairAllAt and DW.simTime >= DW.repairAllAt then
      DW.repairAllAt = nil
      if DW.hasWorldChanges() then M.resetWorld() end
    end
    if settings.autoRepair then autoRepair() end
    if #DW.repairList == 0 or DW.simTime < (DW.repairList.nextCheck or 0) then return end
    local boxes, waiting = vehicleBoxes(), { nextCheck = DW.simTime+.25 }
    for _, rec in ipairs(DW.repairList) do
      -- repairing is cleared when a leaning object breaks before its repair is done.
      if rec.repairing then
        if occupied(rec, boxes) then
          waiting[#waiting+1] = rec
        else
          if not restoreRecord(rec, true) then notify('A tree could not be restored; reload the level to restore it.') end
          DW.collisionDirty = true
        end
      end
    end
    DW.repairList = waiting
  end
end

DW.health, DW.addDamage, DW.applyLean, DW.breakObject, DW.finishRepairs =
  health, addDamage, applyLean, breakObject, finishRepairs
end
