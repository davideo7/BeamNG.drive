-- Fillable Trunk: game-engine side.
--
-- Pick a material and a fill level for the vehicle you are driving. The vehicle side
-- (lua/vehicle/extensions/auto/fillableTrunkVE.lua) adds the weight to the cargo area, sloshes loose loads, sets off
-- gunpowder in a hard crash and reports spills. This file keeps each vehicle's cargo, adds the Trunk / Fill / Dump
-- rows to the controller Mod Menu (sharedModMenu.lua), serves the "Fillable Trunk" UI app, and draws spills.
--
-- Spills are a visual effect: a few hundred light-weight balls (beads, bouncy balls, ducks, water drops...) with
-- their own simple bounce physics, drawn with debugDrawer. They do not push the cars around.
--
-- Console API (GE Lua):
--   fillableTrunk.setMaterial("orbeez")    fillableTrunk.setFill(0.75)    fillableTrunk.dump()      -- Player 1
--   fillableTrunk.setPlayerCargo(1, "sand", 0.5)                                                     -- Player 2

local M = {}

local logTag = "fillableTrunk"
local FILL_STEP = 0.1
local MAX_PARTICLES = 700
local PARTICLE_SPEED = 3.5      -- m/s, how fast a spill pours out
local RAINBOW = {{1, 0.25, 0.3}, {1, 0.6, 0.1}, {1, 0.9, 0.15}, {0.3, 0.85, 0.35}, {0.2, 0.6, 1}, {0.65, 0.35, 1}, {1, 0.4, 0.8}}

-- density: kg/m3 of a loosely filled load. slosh: spring k, damper c, max share of the cargo area the load can move.
-- spill: how the spilled part looks. share: part of the load that falls out when the trunk opens.
local MATERIALS = {
  {id = "sand", name = "Sand", density = 1600, share = 0.5,
   spill = {count = 140, radius = {0.015, 0.025}, colors = {{0.86, 0.76, 0.52}, {0.8, 0.7, 0.45}}, bounce = 0.05, friction = 0.4, life = 25}},
  {id = "water", name = "Water", density = 1000, share = 0.8, slosh = {k = 10, c = 1.2, max = 0.75},
   spill = {count = 160, radius = {0.015, 0.03}, colors = {{0.25, 0.55, 1}, {0.45, 0.75, 1}}, alpha = 0.65, bounce = 0.1, friction = 0.6, life = 2.5, spread = 1.6}},
  {id = "bowlingBalls", name = "Bowling balls", density = 800, share = 0.6, slosh = {k = 3, c = 0.6, max = 0.85},
   spill = {count = 8, radius = {0.108, 0.108}, colors = {{0.05, 0.05, 0.08}, {0.55, 0.05, 0.1}, {0.1, 0.2, 0.7}, {0.35, 0.1, 0.5}}, bounce = 0.25, friction = 0.995, life = 45}},
  {id = "rocks", name = "Rocks", density = 1500, share = 0.5,
   spill = {count = 45, radius = {0.04, 0.09}, colors = {{0.45, 0.45, 0.45}, {0.55, 0.52, 0.48}, {0.35, 0.35, 0.37}}, bounce = 0.15, friction = 0.55, life = 45}},
  {id = "wetConcrete", name = "Wet concrete", density = 2400, share = 0.35, slosh = {k = 30, c = 8, max = 0.25},
   spill = {count = 80, radius = {0.05, 0.08}, colors = {{0.62, 0.62, 0.6}, {0.55, 0.55, 0.53}}, bounce = 0, friction = 0.15, life = 60, spread = 0.6}},
  {id = "gunpowder", name = "Gunpowder", density = 950, share = 0.5, explosive = true,
   spill = {count = 110, radius = {0.012, 0.018}, colors = {{0.12, 0.12, 0.12}, {0.2, 0.2, 0.2}}, bounce = 0.05, friction = 0.4, life = 25}},
  {id = "packingPeanuts", name = "Packing peanuts", density = 10, share = 0.7,
   spill = {count = 160, radius = {0.022, 0.03}, colors = {{0.97, 0.96, 0.9}, {0.9, 0.95, 0.85}}, bounce = 0.3, friction = 0.7, life = 30, drag = 1.6}},
  {id = "rubberDucks", name = "Rubber ducks", density = 60, share = 0.7,
   spill = {count = 45, radius = {0.05, 0.06}, colors = {{1, 0.85, 0.1}}, bounce = 0.5, friction = 0.8, life = 45, drag = 0.4, duck = true}},
  {id = "iceCubes", name = "Ice cubes", density = 550, share = 0.6, slosh = {k = 6, c = 1, max = 0.6},
   spill = {count = 90, radius = {0.022, 0.03}, colors = {{0.8, 0.93, 1}, {0.7, 0.88, 1}}, alpha = 0.8, bounce = 0.25, friction = 0.97, life = 20, melt = true}},
  {id = "orbeez", name = "Orbeez", density = 640, share = 0.7, slosh = {k = 5, c = 0.8, max = 0.7},
   spill = {count = 280, radius = {0.01, 0.013}, colors = RAINBOW, bounce = 0.65, friction = 0.985, life = 35}},
  {id = "bouncyBalls", name = "Bouncy balls", density = 600, share = 0.7, slosh = {k = 4, c = 0.6, max = 0.8},
   spill = {count = 70, radius = {0.025, 0.035}, colors = RAINBOW, bounce = 0.85, friction = 0.99, life = 35}},
}
local materialIndex = {}
for i, m in ipairs(MATERIALS) do materialIndex[m.id] = i end

local cargo = {}          -- [vid] = {material = index, fill = 0..1, mass = kg, ok, volume, nodes, source, reason}
local particles = {}
local rayDown = vec3(0, 0, -1)

----------------------------------------------------------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------------------------------------------------------

local function sanitizePlayer(player)
  player = math.floor(tonumber(player) or 0)
  if player < 0 or player > 31 then return 0 end
  return player
end

local function playerVehicleId(player)
  local ok, vid = pcall(function() return be:getPlayerVehicleID(player) end)
  if ok and vid and vid >= 0 then return vid end
  return nil
end

local function activePlayers()
  local list = {}
  local multiseat = rawget(_G, "core_multiseat")
  if multiseat and multiseat.getPlayers then pcall(multiseat.getPlayers, list) end
  local seen = {}
  for _, p in ipairs(list) do seen[p] = true end
  if not seen[0] then table.insert(list, 0) end
  return list
end

local function cargoOf(vid)
  local c = cargo[vid]
  if not c then
    c = {material = 1, fill = 0, mass = 0}
    cargo[vid] = c
  end
  return c
end

local function cannotLoad(vid)
  if not vid then return "No vehicle" end
  local veh = getObjectByID(vid)
  if not veh then return "No vehicle" end
  local ok, model = pcall(function() return veh:getJBeamFilename() end)
  if ok and model == "unicycle" then return "The walking character has no trunk" end
  local c = cargo[vid]
  if c and c.ok == false and c.reason and c.reason ~= "" then return c.reason end
  return nil
end

local function notifyVehiclePlayers(vid, text)
  local menu = rawget(_G, "sharedModMenu")
  if not (menu and menu.showMessage) then return end
  for _, p in ipairs(activePlayers()) do
    if playerVehicleId(p) == vid then menu.showMessage(p, text) end
  end
end

local function sendState()
  local vid = playerVehicleId(0)
  local c = vid and cargo[vid]
  local list = {}
  for i, m in ipairs(MATERIALS) do list[i] = {id = m.id, name = m.name} end
  guihooks.trigger("FillableTrunkState", {
    materials = list,
    material = c and MATERIALS[c.material].id or MATERIALS[1].id,
    fill = c and c.fill or 0,
    mass = c and c.mass or 0,
    volume = c and c.volume or 0,
    source = c and c.source or "",
    hasVehicle = vid ~= nil,
    reason = cannotLoad(vid),
  })
end

-- sends a vehicle's cargo to its vehicle-side extension
local function sendToVehicle(vid)
  local veh = getObjectByID(vid)
  local c = cargo[vid]
  if not veh or not c then return end
  local m = MATERIALS[c.material]
  local slosh = m.slosh and string.format("{k = %g, c = %g, max = %g}", m.slosh.k, m.slosh.c, m.slosh.max) or "nil"
  veh:queueLuaCommand(string.format(
    "local e = rawget(_G, 'fillableTrunkVE') if e then e.setCargo({material = %q, fill = %.4f, density = %g, explosive = %s, spillShare = %g, slosh = %s}) end",
    m.id, c.fill, m.density, tostring(m.explosive == true), m.share, slosh))
end

local function formatMass(kg)
  if kg >= 995 then return string.format("%.1f t", kg / 1000) end
  return string.format("%d kg", math.floor(kg + 0.5))
end

----------------------------------------------------------------------------------------------------------------------
-- setting cargo
----------------------------------------------------------------------------------------------------------------------

local function setVehicleCargo(vid, material, fill)
  if cannotLoad(vid) then return false end
  local c = cargoOf(vid)
  if material ~= nil then
    local index = tonumber(material) or materialIndex[material]
    if index and MATERIALS[index] then c.material = math.floor(index) end
  end
  if fill ~= nil then
    fill = tonumber(fill) or 0
    if fill ~= fill then fill = 0 end
    c.fill = math.floor(math.max(0, math.min(1, fill)) * 100 + 0.5) / 100
  end
  sendToVehicle(vid)
  if vid == playerVehicleId(0) then sendState() end
  return true
end

local function setPlayerCargo(player, material, fill)
  return setVehicleCargo(playerVehicleId(sanitizePlayer(player)), material, fill)
end

local function setMaterial(material) return setPlayerCargo(0, material, nil) end
local function setFill(fill) return setPlayerCargo(0, nil, fill) end

local function dumpVehicle(vid)
  local veh = vid and getObjectByID(vid)
  local c = vid and cargo[vid]
  if not veh or not c or c.fill <= 0 then return false end
  veh:queueLuaCommand("local e = rawget(_G, 'fillableTrunkVE') if e then e.dump() end")
  return true
end

local function dump() return dumpVehicle(playerVehicleId(0)) end
local function dumpPlayer(player) return dumpVehicle(playerVehicleId(sanitizePlayer(player))) end

local function getPlayerCargo(player)
  local vid = playerVehicleId(sanitizePlayer(player))
  local c = vid and cargo[vid]
  return {material = c and MATERIALS[c.material].id or MATERIALS[1].id, fill = c and c.fill or 0, mass = c and c.mass or 0}
end

local function requestState() sendState() end

----------------------------------------------------------------------------------------------------------------------
-- spills (visual)
----------------------------------------------------------------------------------------------------------------------

local function groundBelow(pos)
  local ok, dist = pcall(castRayStatic, vec3(pos.x, pos.y, pos.z + 1.5), rayDown, 50)
  if ok and dist and dist < 50 then return pos.z + 1.5 - dist end
  return pos.z - 1
end

local function spawnSpill(material, origin, back, vehVel, amount)
  local look = material.spill
  local count = math.max(3, math.floor(look.count * math.min(1, amount * 1.6) + 0.5))
  local ground = groundBelow(origin)
  local spread = look.spread or 1
  local side = vec3(back.y, -back.x, 0)
  if side:length() < 1e-6 then side = vec3(1, 0, 0) else side:normalize() end
  for i = 1, count do
    if #particles >= MAX_PARTICLES then table.remove(particles, 1) end
    local r = look.radius[1] + math.random() * (look.radius[2] - look.radius[1])
    local col = look.colors[math.random(#look.colors)]
    local speed = PARTICLE_SPEED * (0.4 + math.random() * 0.8)
    local vel = vehVel + back * speed + side * ((math.random() - 0.5) * 2.4 * spread) + vec3(0, 0, 0.6 + math.random() * 1.6)
    local pos = origin + side * ((math.random() - 0.5) * 0.8) + vec3(0, 0, (math.random() - 0.5) * 0.2)
    table.insert(particles, {
      pos = pos, vel = vel, r = r, r0 = r, color = col, alpha = look.alpha or 1,
      bounce = look.bounce or 0.3, friction = look.friction or 0.8, drag = look.drag or 0,
      life = (look.life or 20) * (0.8 + math.random() * 0.4), age = -i * 0.004, -- pour out over a moment
      ground = ground, groundX = pos.x, groundY = pos.y, melt = look.melt, duck = look.duck,
    })
  end
end

local function updateParticles(dt)
  if #particles == 0 or dt <= 0 then return end
  local drawer = rawget(_G, "debugDrawer")
  for i = #particles, 1, -1 do
    local p = particles[i]
    p.age = p.age + dt
    if p.age >= p.life then
      table.remove(particles, i)
    elseif p.age >= 0 then
      local vel, pos = p.vel, p.pos
      vel.z = vel.z - 9.81 * dt
      if p.drag > 0 then
        local k = math.exp(-p.drag * dt)
        vel.x, vel.y, vel.z = vel.x * k, vel.y * k, vel.z * k
      end
      pos.x, pos.y, pos.z = pos.x + vel.x * dt, pos.y + vel.y * dt, pos.z + vel.z * dt
      -- look up the ground again once a ball has rolled a couple of metres
      if (pos.x - p.groundX) ^ 2 + (pos.y - p.groundY) ^ 2 > 4 then
        p.ground, p.groundX, p.groundY = groundBelow(pos), pos.x, pos.y
      end
      if pos.z - p.r < p.ground then
        pos.z = p.ground + p.r
        if vel.z < 0 then
          vel.z = -vel.z * p.bounce
          if vel.z < 0.4 then vel.z = 0 end
          vel.x, vel.y = vel.x * p.friction, vel.y * p.friction
        end
        -- rolling / sliding on the ground
        local k = p.friction ^ (dt * 60)
        vel.x, vel.y = vel.x * k, vel.y * k
      end
      local remaining = p.life - p.age
      local fade = remaining < 1 and remaining or 1
      if p.melt then p.r = p.r0 * math.max(0.2, 1 - p.age / p.life) end
      if drawer then
        local c = p.color
        drawer:drawSphere(pos, p.r * (0.5 + 0.5 * fade), ColorF(c[1], c[2], c[3], p.alpha * fade))
        if p.duck then
          local head = vec3(pos.x, pos.y, pos.z + p.r * 1.1)
          drawer:drawSphere(head, p.r * 0.6, ColorF(c[1], c[2], c[3], p.alpha * fade))
          drawer:drawSphere(vec3(head.x + p.r * 0.55, head.y, head.z - p.r * 0.1), p.r * 0.25, ColorF(1, 0.5, 0.1, fade))
        end
      end
    end
  end
end

----------------------------------------------------------------------------------------------------------------------
-- callbacks from the vehicle side
----------------------------------------------------------------------------------------------------------------------

local function onVehicleReady(vid)
  local c = cargo[vid]
  if c and c.fill > 0 then sendToVehicle(vid) end
end

local function onVehicleStatus(vid, mass, volume, nodes, sourceOrReason, ok)
  local c = cargoOf(vid)
  c.ok = ok
  if ok then
    c.mass, c.volume, c.nodes, c.source, c.reason = mass, volume, nodes, sourceOrReason, nil
  else
    c.mass, c.volume, c.nodes, c.source, c.reason = 0, 0, 0, "", sourceOrReason
  end
  if vid == playerVehicleId(0) then sendState() end
end

local function onSpill(vid, ox, oy, oz, bx, by, bz, vx, vy, vz, amount, newFill, reason)
  local c = cargoOf(vid)
  c.fill = math.max(0, tonumber(newFill) or 0)
  local material = MATERIALS[c.material]
  spawnSpill(material, vec3(ox, oy, oz), vec3(bx, by, bz), vec3(vx, vy, vz), tonumber(amount) or 0.3)
  notifyVehiclePlayers(vid, reason == "open" and ("Trunk open: " .. material.name .. " everywhere!") or ("Dumped the " .. material.name:lower()))
  if vid == playerVehicleId(0) then sendState() end
end

local function onBoom(vid)
  local c = cargoOf(vid)
  c.fill = 0
  notifyVehiclePlayers(vid, "BOOM!")
  if vid == playerVehicleId(0) then sendState() end
end

----------------------------------------------------------------------------------------------------------------------
-- Mod Menu rows
----------------------------------------------------------------------------------------------------------------------

local function onSharedModMenuItems(items, player)
  local vid = playerVehicleId(player)
  local reason = cannotLoad(vid)
  local c = vid and cargo[vid]
  local material = MATERIALS[c and c.material or 1]
  local fill = c and c.fill or 0

  -- runs fn(vehicleId, cargo) for the player's current vehicle, if it can carry cargo
  local function forVehicle(p, fn)
    local v = playerVehicleId(p)
    if cannotLoad(v) then return false end
    return fn(v, cargoOf(v))
  end

  table.insert(items, {
    id = "fillableTrunkMaterial", order = 30, label = "Trunk",
    value = "< " .. material.name .. " >",
    hint = reason or "Left/Right: pick what's in the trunk",
    onLeft = function(p) forVehicle(p, function(v, cc) setVehicleCargo(v, (cc.material - 2) % #MATERIALS + 1, nil) end) end,
    onRight = function(p) forVehicle(p, function(v, cc) setVehicleCargo(v, cc.material % #MATERIALS + 1, nil) end) end,
  })
  local massText = (c and c.mass and c.mass > 0.5 and fill > 0) and (" " .. formatMass(c.mass)) or ""
  table.insert(items, {
    id = "fillableTrunkFill", order = 31, label = "Fill",
    value = "< " .. math.floor(fill * 100 + 0.5) .. "%" .. massText .. " >",
    fraction = fill,
    hint = reason or (material.explosive and "Careful: gunpowder goes boom in a hard crash" or "Left/Right: 10% steps    A: full / empty"),
    repeatable = true,
    onLeft = function(p) forVehicle(p, function(v, cc) setVehicleCargo(v, nil, cc.fill - FILL_STEP) end) end,
    onRight = function(p) forVehicle(p, function(v, cc) setVehicleCargo(v, nil, cc.fill + FILL_STEP) end) end,
    onSelect = function(p) forVehicle(p, function(v, cc) setVehicleCargo(v, nil, cc.fill < 1 and 1 or 0) end) end,
  })
  if fill > 0 and not reason then
    table.insert(items, {
      id = "fillableTrunkDump", order = 32, label = "Dump the trunk", value = ">",
      hint = "Right or A: tip it all out behind you",
      closeAfterSelect = true,
      onRight = function(p) return dumpPlayer(p) end,
    })
  end
end

----------------------------------------------------------------------------------------------------------------------
-- hooks
----------------------------------------------------------------------------------------------------------------------

local function onUpdate(dtReal, dtSim)
  updateParticles(dtSim or dtReal or 0)
end

local function onVehicleSwitched(oldId, newId, player)
  if player == nil or player == 0 then sendState() end
end

local function onVehicleDestroyed(vid)
  cargo[vid] = nil
end

local function onClientEndMission()
  table.clear(particles)
end

local function onExtensionLoaded()
  log("I", logTag, "Fillable Trunk loaded")
end

M.MATERIALS = MATERIALS
M.setMaterial = setMaterial
M.setFill = setFill
M.dump = dump
M.setPlayerCargo = setPlayerCargo
M.getPlayerCargo = getPlayerCargo
M.dumpPlayer = dumpPlayer
M.requestState = requestState
M.onVehicleReady = onVehicleReady
M.onVehicleStatus = onVehicleStatus
M.onSpill = onSpill
M.onBoom = onBoom
M.onSharedModMenuItems = onSharedModMenuItems
M.onUpdate = onUpdate
M.onVehicleSwitched = onVehicleSwitched
M.onVehicleDestroyed = onVehicleDestroyed
M.onClientEndMission = onClientEndMission
M.onExtensionLoaded = onExtensionLoaded
M.getParticleCount = function() return #particles end

return M
