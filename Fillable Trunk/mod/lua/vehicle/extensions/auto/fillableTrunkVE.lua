-- Fillable Trunk: vehicle side.
--
-- Files in lua/vehicle/extensions/auto/ load into every vehicle. This one stays idle until the game-engine side
-- (lua/ge/extensions/fillableTrunk.lua) gives the vehicle some cargo.
--
-- What it does
--   * Finds the cargo area: the nodes BeamNG tags for career deliveries (v.data.cargoStorage + node.cargoGroup) when
--     the vehicle has them, otherwise the lower part of the rear 30% of the vehicle (wheels and fuel tanks left out).
--   * Adds the cargo's weight to those nodes with obj:setNodeMass, the same call the fuel tanks use. The weight
--     ramps in over about half a second, so the car settles instead of jolting.
--   * Loose loads (water, bowling balls, beads...) slosh: the weight slides toward the side the car is pushed to,
--     with a spring and damper per material, so braking, cornering and slopes move the load around.
--   * Gunpowder: a hard crash (a speed change of more than about 30 km/h within a tenth of a second) sets off one
--     cartoon boom: a burst of flame and smoke, a bang, a small hop, and the trunk is empty.
--   * When a trunk / tailgate latch at the back opens (a coupler between two nodes of this vehicle detaches), part of
--     the load spills out. While it stays open, more trickles out whenever the car accelerates, climbs or bounces.
--     The spill itself is drawn by the game-engine side.

local M = {}

local min, max, abs, sqrt, random = math.min, math.max, math.abs, math.sqrt, math.random

local MASS_RATE_MIN = 300          -- kg/s, slowest the cargo weight changes
local MAX_CARGO_FACTOR = 2.5       -- cargo is capped at this many times the empty vehicle's weight
local CRASH_WINDOW = 0.12          -- s
local CRASH_DELTA_V = 8.5          -- m/s within CRASH_WINDOW counts as a hard crash
local BOOM_COOLDOWN = 2            -- s
local TRICKLE_INTERVAL = 0.6       -- s between small spills from an open trunk
local TRICKLE_SHARE = 0.06         -- of a full load, each time
local TRICKLE_PUSH = 2             -- m/s^2 toward the open back that gets the load moving
local STATUS_INTERVAL = 0.25       -- s between status reports to the game-engine side
local GRAVITY = 9.81
local BOOM_SOUND = "event:>Vehicle>Failures>engine_explode"

local cargo = {active = false, material = nil, fill = 0, density = 0, explosive = false, spillShare = 0.5, slosh = nil, secured = false}
local openLatches = {}             -- ["a:b"] = true for latches at the back that are open
local trickleTimer = 0
local weights = {}                 -- reused by applyMasses
local trunk = nil                  -- cargo area, built on first use
local currentMass, targetMass = 0, 0
local appliedExtra = {}            -- [cid] = kg added on top of the node's own weight
local sloshState = {f = 0, l = 0, vf = 0, l_v = 0}
local velocityHistory = {}         -- {t, x, y, z}
local clock = 0
local boomCooldown = 0
local statusTimer = 0
local lastStatusMass = -1
local emptyVehicleMass = nil

----------------------------------------------------------------------------------------------------------------------
-- talking to the game-engine side
----------------------------------------------------------------------------------------------------------------------

local function toGE(fmt, ...)
  obj:queueGameEngineLua("local e = rawget(_G, 'fillableTrunk') if e then e." .. string.format(fmt, ...) .. " end")
end

local function sendStatus()
  lastStatusMass = currentMass
  if trunk and trunk.ok then
    toGE("onVehicleStatus(%d, %.1f, %.3f, %d, %q, true)", obj:getId(), currentMass, trunk.volume, #trunk.nodes, trunk.source)
    if trunk.source == "cargo area" and not trunk.reported then
      trunk.reported = true
      toGE("onCargoArea(%d, %.3f, %.3f, %.3f, %.3f, %.3f, %.3f)", obj:getId(),
        trunk.box.f, trunk.box.l, trunk.box.u, trunk.half.f, trunk.half.l, trunk.height)
    end
  else
    toGE("onVehicleStatus(%d, 0, 0, 0, %q, false)", obj:getId(), trunk and trunk.reason or "")
  end
end

----------------------------------------------------------------------------------------------------------------------
-- finding the cargo area
----------------------------------------------------------------------------------------------------------------------

local function nodePos(cid)
  local node = v.data.nodes[cid]
  return node and node.pos and vec3(node.pos)
end

-- vehicle axes from the reference nodes, in JBeam space
local function vehicleFrame()
  local ref = v.data.refNodes and v.data.refNodes[0]
  local origin, fwd, left, up
  if ref and ref.ref then
    origin = nodePos(ref.ref)
    local back, l, u = ref.back and nodePos(ref.back), ref.left and nodePos(ref.left), ref.up and nodePos(ref.up)
    if origin and back then fwd = (origin - back):normalized() end
    if origin and l then left = (l - origin):normalized() end
    if origin and u then up = (u - origin):normalized() end
  end
  origin = origin or vec3(0, 0, 0)
  fwd = fwd or vec3(0, -1, 0) -- BeamNG vehicles face -Y in JBeam space
  up = up or vec3(0, 0, 1)
  left = left or up:cross(fwd)
  return origin, fwd, left, up
end

local function excludedNodes()
  local excluded = {}
  for _, wd in pairs(wheels and wheels.wheels or {}) do
    for _, key in ipairs({"nodes", "treadNodes"}) do
      for _, cid in pairs(wd[key] or {}) do
        if type(cid) == "number" then excluded[cid] = true end
      end
    end
    if wd.node1 then excluded[wd.node1] = true end
    if wd.node2 then excluded[wd.node2] = true end
  end
  -- fuel, nitrous and pressure tanks set their own node weights every frame
  local ok, storages = pcall(function() return energyStorage and energyStorage.getStorages() end)
  if ok and type(storages) == "table" then
    for _, storage in pairs(storages) do
      if type(storage) == "table" then
        for key, list in pairs(storage) do
          if type(key) == "string" and key:sub(-4) == "odes" and type(list) == "table" then
            for cid in pairs(list) do
              if type(cid) == "number" then excluded[cid] = true end
            end
          end
        end
      end
    end
  end
  return excluded
end

local function cargoStorageNodes(excluded)
  local best, bestCount = nil, 0
  local groups = {}
  for _, container in pairs(v.data.cargoStorage or {}) do
    local passengerOnly = true
    for _, t in ipairs(container.cargoTypes or {}) do
      if t ~= "passenger" then passengerOnly = false end
    end
    if not passengerOnly and container.groupId then
      groups[container.groupId .. (container.partPath or "")] = {}
    end
  end
  for _, node in pairs(v.data.nodes) do
    local list = node.cargoGroup and groups[node.cargoGroup .. (node.partPath or "")]
    if list and not excluded[node.cid] then table.insert(list, node.cid) end
  end
  for _, list in pairs(groups) do
    if #list > bestCount then best, bestCount = list, #list end
  end
  return best
end

local function buildTrunk()
  local excluded = excludedNodes()
  local origin, fwd, left, up = vehicleFrame()
  local localPos = {}
  local fMin, fMax, uMin, uMax, lMin, lMax = math.huge, -math.huge, math.huge, -math.huge, math.huge, -math.huge
  for _, node in pairs(v.data.nodes) do
    if node.pos and not excluded[node.cid] then
      local d = vec3(node.pos) - origin
      local f, l, u = d:dot(fwd), d:dot(left), d:dot(up)
      localPos[node.cid] = {f = f, l = l, u = u}
      fMin, fMax = min(fMin, f), max(fMax, f)
      uMin, uMax = min(uMin, u), max(uMax, u)
      lMin, lMax = min(lMin, l), max(lMax, l)
    end
  end
  local result = {ok = false, nodes = {}, localPos = localPos, fMin = fMin, fMax = fMax, frame = {origin = origin, fwd = fwd, left = left, up = up}}
  if fMin > fMax then
    result.reason = "This vehicle has no body to load"
    return result
  end

  local nodes = cargoStorageNodes(excluded)
  result.source = "cargo area"
  if not nodes or #nodes < 3 then
    -- estimate: the floor and lower walls of the rear 30%, between the wheel centres' height and below the lid
    local axleU, axleCount = 0, 0
    for _, wd in pairs(wheels and wheels.wheels or {}) do
      local a, b = wd.node1 and nodePos(wd.node1), wd.node2 and nodePos(wd.node2)
      if a and b then
        axleU = axleU + ((a + b) * 0.5 - origin):dot(up)
        axleCount = axleCount + 1
      end
    end
    axleU = axleCount > 0 and axleU / axleCount or (uMin + 0.3)
    local function collect(rearShare, heightShare)
      local list = {}
      local fLimit = fMin + rearShare * (fMax - fMin)
      local uLow, uHigh = axleU - 0.15, axleU + heightShare * (uMax - axleU)
      for cid, p in pairs(localPos) do
        if p.f <= fLimit and p.u >= uLow and p.u <= uHigh then
          table.insert(list, cid)
        end
      end
      return list
    end
    nodes = collect(0.3, 0.45)
    if #nodes < 4 then nodes = collect(0.4, 0.6) end
    result.source = "estimated"
  end
  if #nodes < 3 then
    result.reason = "No cargo area found on this vehicle"
    return result
  end

  local cf, cl, cu = 0, 0, 0
  local nfMin, nfMax, nlMin, nlMax, nuMin, nuMax = math.huge, -math.huge, math.huge, -math.huge, math.huge, -math.huge
  for _, cid in ipairs(nodes) do
    local p = localPos[cid]
    cf, cl, cu = cf + p.f, cl + p.l, cu + p.u
    nfMin, nfMax, nlMin, nlMax = min(nfMin, p.f), max(nfMax, p.f), min(nlMin, p.l), max(nlMax, p.l)
    nuMin, nuMax = min(nuMin, p.u), max(nuMax, p.u)
  end
  local n = #nodes
  result.center = {f = cf / n, l = cl / n, u = cu / n}
  result.half = {f = max(0.1, (nfMax - nfMin) * 0.5), l = max(0.1, (nlMax - nlMin) * 0.5)}
  local spread = 0
  for _, cid in ipairs(nodes) do
    local p = localPos[cid]
    spread = spread + (p.f - result.center.f) ^ 2 + (p.l - result.center.l) ^ 2
  end
  result.spread = max(0.01, spread / n)
  local height = min(1.5, max(0.3, (nuMax - nuMin) + 0.15))
  result.height = height
  result.box = {f = (nfMin + nfMax) * 0.5, l = (nlMin + nlMax) * 0.5, u = nuMin} -- middle of its floor
  -- the node box includes bumpers and walls: about 60% of it is usable space
  result.volume = min(20, max(0.05, (nfMax - nfMin) * (nlMax - nlMin) * height * 0.6))
  -- the back edge of the cargo area, where a spill comes out
  table.sort(nodes, function(a, b) return localPos[a].f < localPos[b].f end)
  result.rearNodes = {}
  for i = 1, min(4, n) do result.rearNodes[i] = nodes[i] end
  result.nodes = nodes
  result.base = {}
  for _, cid in ipairs(nodes) do
    result.base[cid] = tonumber(v.data.nodes[cid].nodeWeight) or obj:getNodeMass(cid)
  end
  result.ok = true
  return result
end

local function ensureTrunk()
  if not trunk then trunk = buildTrunk() end
  if emptyVehicleMass == nil then
    local ok, stats = pcall(function() return obj:calcBeamStats() end)
    emptyVehicleMass = ok and type(stats) == "table" and tonumber(stats.total_weight) or 1500
  end
  return trunk.ok
end

----------------------------------------------------------------------------------------------------------------------
-- weight
----------------------------------------------------------------------------------------------------------------------

local function wantedMass()
  if not cargo.active or not trunk or not trunk.ok then return 0 end
  return min(cargo.density * trunk.volume * cargo.fill, MAX_CARGO_FACTOR * emptyVehicleMass)
end

-- spreads currentMass over the cargo nodes, shifted by the slosh offset
local function applyMasses()
  if not trunk or not trunk.ok then return end
  local nodes, lp, c = trunk.nodes, trunk.localPos, trunk.center
  local of, ol = sloshState.f, sloshState.l
  local total = 0
  for i, cid in ipairs(nodes) do
    local p = lp[cid]
    local w = max(0.05, 1 + ((p.f - c.f) * of + (p.l - c.l) * ol) / trunk.spread)
    weights[i] = w
    total = total + w
  end
  for i, cid in ipairs(nodes) do
    local extra = currentMass * weights[i] / total
    if abs((appliedExtra[cid] or 0) - extra) > 0.02 then
      obj:setNodeMass(cid, trunk.base[cid] + extra)
      appliedExtra[cid] = extra
    end
  end
end

local function clearMasses()
  if trunk and trunk.ok then
    for cid in pairs(appliedExtra) do
      obj:setNodeMass(cid, trunk.base[cid])
    end
  end
  table.clear(appliedExtra)
end

-- slosh: the load is a mass on a spring and damper inside the cargo area, pushed by braking, cornering and slopes
local function updateSlosh(dt, accel)
  local s = cargo.slosh
  if not s then
    sloshState.f, sloshState.l, sloshState.vf, sloshState.l_v = 0, 0, 0, 0
    return false
  end
  local fwdW, upW = vec3(obj:getDirectionVector()), vec3(obj:getDirectionVectorUp())
  local leftW = upW:cross(fwdW)
  local felt = vec3(0, 0, -GRAVITY) - accel -- what the load feels: gravity minus the car's own acceleration
  local pushF, pushL = felt:dot(fwdW), felt:dot(leftW)
  local k, c = s.k or 8, s.c or 1
  sloshState.vf = sloshState.vf + (pushF - k * sloshState.f - c * sloshState.vf) * dt
  sloshState.l_v = sloshState.l_v + (pushL - k * sloshState.l - c * sloshState.l_v) * dt
  sloshState.f = sloshState.f + sloshState.vf * dt
  sloshState.l = sloshState.l + sloshState.l_v * dt
  local limF, limL = trunk.half.f * (s.max or 0.7), trunk.half.l * (s.max or 0.7)
  if abs(sloshState.f) > limF then sloshState.f = limF * (sloshState.f > 0 and 1 or -1) sloshState.vf = 0 end
  if abs(sloshState.l) > limL then sloshState.l = limL * (sloshState.l > 0 and 1 or -1) sloshState.l_v = 0 end
  return true
end

----------------------------------------------------------------------------------------------------------------------
-- spills and the gunpowder boom
----------------------------------------------------------------------------------------------------------------------

local function worldNodePos(cid)
  return obj:getPosition() + obj:getNodePosition(cid)
end

-- spilled: how much falls out, as a share of a full load. Without it, "dump" empties the trunk and the material
-- decides the rest.
local function spill(reason, spilled)
  if not cargo.active or cargo.fill <= 0 or not trunk or not trunk.ok then return end
  spilled = min(cargo.fill, spilled or cargo.fill * (reason == "dump" and 1 or cargo.spillShare or 0.5))
  local origin = vec3(0, 0, 0)
  for _, cid in ipairs(trunk.rearNodes) do origin = origin + worldNodePos(cid) end
  origin = origin / #trunk.rearNodes
  local up = vec3(obj:getDirectionVectorUp())
  origin = origin + up * 0.25
  local back = -vec3(obj:getDirectionVector())
  local vel = vec3(obj:getVelocity())
  cargo.fill = cargo.fill - spilled
  targetMass = wantedMass()
  if cargo.fill <= 0.001 then cargo.fill = 0 end
  toGE("onSpill(%d, %.3f, %.3f, %.3f, %.3f, %.3f, %.3f, %.3f, %.3f, %.3f, %.4f, %.4f, %q)", obj:getId(),
    origin.x, origin.y, origin.z, back.x, back.y, back.z, vel.x, vel.y, vel.z, spilled, cargo.fill, reason or "")
end

local function boom(intensity)
  local nodes = trunk.nodes
  for i = 1, min(5, #nodes) do
    local a, b = nodes[random(#nodes)], nodes[random(#nodes)]
    if a == b then b = nodes[(i % #nodes) + 1] end
    -- the engine's big afterfire burst and heavy smoke, from the cargo area
    for p = 61, 65 do obj:addParticleByNodesRelative(a, b, -(4 + random() * 12), p, 0, 1) end
    obj:addParticleByNodesRelative(a, b, -3, 43, 0, 1)
    obj:addParticleByNodesRelative(b, a, -2, 42, 0, 1)
  end
  if sounds and sounds.playSoundOnceFollowNode then
    sounds.playSoundOnceFollowNode(BOOM_SOUND, trunk.rearNodes[1], 1)
  end
  -- a cartoon hop rather than real blast damage
  if thrusters and thrusters.applyAccel then
    thrusters.applyAccel(vec3(obj:getDirectionVectorUp()) * (10 + 25 * intensity), 0.1)
  end
  cargo.fill = 0
  targetMass = 0
  boomCooldown = BOOM_COOLDOWN
  toGE("onBoom(%d)", obj:getId())
end

-- speed change over the last CRASH_WINDOW seconds
local function crashDeltaV(vel)
  table.insert(velocityHistory, {t = clock, x = vel.x, y = vel.y, z = vel.z})
  while #velocityHistory > 2 and clock - velocityHistory[2].t >= CRASH_WINDOW do
    table.remove(velocityHistory, 1)
  end
  local old = velocityHistory[1]
  if clock - old.t < CRASH_WINDOW * 0.5 then return 0 end
  return sqrt((vel.x - old.x) ^ 2 + (vel.y - old.y) ^ 2 + (vel.z - old.z) ^ 2)
end

----------------------------------------------------------------------------------------------------------------------
-- public interface
----------------------------------------------------------------------------------------------------------------------

-- params: {material, fill (0..1), density (kg/m3), explosive, spillShare, slosh = {k, c, max} or nil}
local function setCargo(params)
  params = type(params) == "table" and params or {}
  local fill = min(1, max(0, tonumber(params.fill) or 0))
  cargo.material = params.material
  cargo.fill = fill
  cargo.density = max(0, tonumber(params.density) or 0)
  cargo.explosive = params.explosive == true
  cargo.spillShare = tonumber(params.spillShare) or 0.5
  cargo.slosh = type(params.slosh) == "table" and params.slosh or nil
  cargo.secured = params.secured == true
  cargo.active = fill > 0 and cargo.density > 0
  if cargo.active or currentMass > 0 then ensureTrunk() end
  targetMass = wantedMass()
  sendStatus()
end

local function dump()
  spill("dump")
end

local function getStatus()
  return {mass = currentMass, fill = cargo.fill, volume = trunk and trunk.volume or 0, ok = trunk and trunk.ok or false}
end

local function updateGFX(dt)
  if dt <= 0 then return end
  if not cargo.active and currentMass <= 0 and next(appliedExtra) == nil then return end
  clock = clock + dt
  if boomCooldown > 0 then boomCooldown = boomCooldown - dt end

  local vel = vec3(obj:getVelocity())
  local prev = velocityHistory[#velocityHistory]
  local accel = prev and vec3((vel.x - prev.x) / dt, (vel.y - prev.y) / dt, (vel.z - prev.z) / dt) or vec3(0, 0, 0)
  local dv = crashDeltaV(vel)

  if cargo.explosive and cargo.fill > 0.02 and boomCooldown <= 0 and dv > CRASH_DELTA_V and trunk and trunk.ok then
    boom(min(1, cargo.fill))
  end

  if next(openLatches) and cargo.fill > 0 and not cargo.secured and trunk and trunk.ok then
    trickleTimer = trickleTimer - dt
    if trickleTimer <= 0 then
      -- pushed out of the back by accelerating or climbing, or shaken out by a bump
      local fwd = vec3(obj:getDirectionVector())
      local push = accel:dot(fwd) + GRAVITY * fwd.z
      if push > TRICKLE_PUSH or abs(accel.z) > GRAVITY then
        trickleTimer = TRICKLE_INTERVAL
        spill("trickle", TRICKLE_SHARE)
      end
    end
  end

  -- ease the weight toward the target
  local diff = targetMass - currentMass
  local step = max(MASS_RATE_MIN, abs(diff) * 3) * dt
  local changed = false
  if abs(diff) > 1e-3 then
    currentMass = abs(diff) <= step and targetMass or currentMass + step * (diff > 0 and 1 or -1)
    changed = true
  end
  local sloshing = currentMass > 0 and trunk and trunk.ok and updateSlosh(dt, accel)
  if changed or sloshing then applyMasses() end
  if currentMass <= 0 and not cargo.active then
    clearMasses()
    cargo.fill = 0
  end

  statusTimer = statusTimer - dt
  if statusTimer <= 0 and abs(currentMass - lastStatusMass) > 0.5 then
    statusTimer = STATUS_INTERVAL
    sendStatus()
  end
end

-- the latch between these two nodes, if it is one at the back of this vehicle
local function rearLatch(nodeId, obj2id, obj2nodeId)
  if obj2id ~= obj:getId() or not ensureTrunk() then return nil end
  local lp = trunk.localPos
  local limit = trunk.fMin + 0.35 * (trunk.fMax - trunk.fMin)
  local a, b = lp[nodeId], lp[obj2nodeId]
  if (a and a.f <= limit) or (b and b.f <= limit) then return min(nodeId, obj2nodeId) .. ":" .. max(nodeId, obj2nodeId) end
end

-- a latch at the back opened: the trunk / tailgate just popped open
local function onCouplerDetached(nodeId, obj2id, obj2nodeId, breakForce)
  if not cargo.active or cargo.fill <= 0 then return end
  local latch = rearLatch(nodeId, obj2id, obj2nodeId)
  if not latch or openLatches[latch] then return end
  local first = next(openLatches) == nil
  openLatches[latch] = true
  -- a tailgate has two latches; it opens once
  if first and not cargo.secured then
    trickleTimer = TRICKLE_INTERVAL
    spill("open")
  end
end

local function onCouplerAttached(nodeId, obj2id, obj2nodeId)
  if next(openLatches) == nil then return end
  local latch = rearLatch(nodeId, obj2id, obj2nodeId)
  if not latch or not openLatches[latch] then return end
  openLatches[latch] = nil
  if next(openLatches) == nil then toGE("onTrunkClosed(%d)", obj:getId()) end
end

local function onReset()
  -- the physics reset puts every node back to its own weight: start the load again from empty
  table.clear(appliedExtra)
  currentMass = 0
  sloshState.f, sloshState.l, sloshState.vf, sloshState.l_v = 0, 0, 0, 0
  table.clear(velocityHistory)
  table.clear(openLatches)
  boomCooldown = BOOM_COOLDOWN
  targetMass = wantedMass()
end

local function onExtensionLoaded()
  obj:queueGameEngineLua(string.format(
    "local e = rawget(_G, 'fillableTrunk') if e and e.onVehicleReady then e.onVehicleReady(%d) end", obj:getId()))
end

M.setCargo = setCargo
M.dump = dump
M.getStatus = getStatus
M.updateGFX = updateGFX
M.onCouplerDetached = onCouplerDetached
M.onCouplerAttached = onCouplerAttached
M.onReset = onReset
M.onExtensionLoaded = onExtensionLoaded

return M
