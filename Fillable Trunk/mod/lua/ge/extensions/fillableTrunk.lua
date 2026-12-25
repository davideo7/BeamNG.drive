-- Fillable Trunk: game-engine side.
--
-- Pick a material and a fill level for the vehicle you are driving. The vehicle side
-- (lua/vehicle/extensions/auto/fillableTrunkVE.lua) adds the weight to the cargo area, sloshes loose loads, sets off
-- gunpowder in a hard crash and reports spills. This file keeps each vehicle's cargo, adds the Trunk row to the Mod
-- Menu (sharedModMenu.lua), serves the "Fillable Trunk" UI app, and draws spills and open loads.
--
-- Spills are a visual effect: a few hundred light-weight balls (beads, bouncy balls, ducks, water drops...) with
-- their own simple bounce physics, drawn with debugDrawer. They do not push the cars around. A ball that has come to
-- rest is only drawn, and balls far from the camera are not drawn, so big messes stay cheap.
--
-- In vehicles whose cargo area BeamNG marks itself (pickup beds, vans, box trucks), the load is also drawn inside.
--
-- Console API (GE Lua). Players are numbered from 0; without a player it is Player 1:
--   fillableTrunk.setMaterial("orbeez")    fillableTrunk.setFill(0.75)    fillableTrunk.dump()    fillableTrunk.refill()
--   fillableTrunk.setPlayerCargo(1, "sand", 0.5)
--   fillableTrunk.setOption("showLoad", true)    "refillOnReset", "secured"

local M = {}

local logTag = "fillableTrunk"
local FILL_STEP = 0.1
local SETTINGS_FILE = "settings/fillableTrunk.json"
local MAX_PARTICLES = 700
local GROUND_RAYS = 40          -- most ground look-ups per frame; the other balls take their turn in the next one
local DRAW_DISTANCE = 120       -- m from the camera, for spills
local LOAD_DISTANCE = 70        -- m from the camera, for loads in open cargo areas
local LOAD_BALLS = 90           -- balls drawn for one full load
local REST_SPEED = 0.05         -- m/s, slower than this on the ground is at rest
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
  {id = "goldBars", name = "Gold bars", density = 10000, share = 0.4,
   spill = {count = 30, radius = {0.03, 0.035}, colors = {{1, 0.78, 0.2}, {0.95, 0.7, 0.15}}, bounce = 0.05, friction = 0.4, life = 60}},
  {id = "watermelons", name = "Watermelons", density = 600, share = 0.6, slosh = {k = 5, c = 1.2, max = 0.6},
   spill = {count = 16, radius = {0.1, 0.14}, colors = {{0.13, 0.42, 0.16}, {0.2, 0.52, 0.2}}, bounce = 0.2, friction = 0.985, life = 45}},
  {id = "tennisBalls", name = "Tennis balls", density = 230, share = 0.7, slosh = {k = 4, c = 0.8, max = 0.75},
   spill = {count = 80, radius = {0.033, 0.034}, colors = {{0.82, 0.95, 0.2}}, bounce = 0.7, friction = 0.98, life = 40, drag = 0.15}},
  {id = "coal", name = "Coal", density = 830, share = 0.5,
   spill = {count = 90, radius = {0.02, 0.045}, colors = {{0.07, 0.07, 0.08}, {0.13, 0.13, 0.14}}, bounce = 0.1, friction = 0.5, life = 40}},
}
local DUCK_BEAK = {1, 0.5, 0.1}
local materialIndex = {}
for i, m in ipairs(MATERIALS) do materialIndex[m.id] = i end

local cargo = {}          -- [vid] = {material = index, fill = 0..1, lastFill, mass = kg, ok, volume, nodes, source, reason, bed}
local options = {showLoad = true, refillOnReset = true, secured = false}
local particles, particleCount = {}, 0
local spare = {}          -- used-up balls, to be used again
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
  for i, m in ipairs(MATERIALS) do
    local c1 = m.spill.colors[1]
    list[i] = {id = m.id, name = m.name, color = string.format("rgb(%d,%d,%d)", c1[1] * 255, c1[2] * 255, c1[3] * 255)}
  end
  guihooks.trigger("FillableTrunkState", {
    materials = list,
    material = c and MATERIALS[c.material].id or MATERIALS[1].id,
    fill = c and c.fill or 0,
    mass = c and c.mass or 0,
    volume = c and c.volume or 0,
    source = c and c.source or "",
    hasVehicle = vid ~= nil,
    reason = cannotLoad(vid),
    open = c ~= nil and c.open == true,
    canRefill = c ~= nil and (c.lastFill or 0) > c.fill,
    options = options,
  })
end

-- sends a vehicle's cargo to its vehicle-side extension
local function sendToVehicle(vid)
  local veh = getObjectByID(vid)
  local c = cargo[vid]
  if not veh or not c then return end
  local m = MATERIALS[c.material]
  local slosh = m.slosh and not options.secured and string.format("{k = %g, c = %g, max = %g}", m.slosh.k, m.slosh.c, m.slosh.max) or "nil"
  veh:queueLuaCommand(string.format(
    "local e = rawget(_G, 'fillableTrunkVE') if e then e.setCargo({material = %q, fill = %.4f, density = %g, explosive = %s, spillShare = %g, slosh = %s, secured = %s}) end",
    m.id, c.fill, m.density, tostring(m.explosive == true), m.share, slosh, tostring(options.secured)))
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
    c.lastFill, c.dumped = c.fill, false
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

-- as full as it was before it spilled
local function refillVehicle(vid)
  local c = vid and cargo[vid]
  if not c or (c.lastFill or 0) <= c.fill then return false end
  return setVehicleCargo(vid, nil, c.lastFill)
end

local function refillPlayer(player) return refillVehicle(playerVehicleId(sanitizePlayer(player))) end
local function refill() return refillPlayer(0) end

local function setOption(key, value)
  if options[key] == nil or type(value) ~= "boolean" then return end
  options[key] = value
  pcall(jsonWriteFile, SETTINGS_FILE, options, true)
  if key == "secured" then
    for vid, c in pairs(cargo) do if c.fill > 0 then sendToVehicle(vid) end end
  end
  sendState()
end

local function clearSpills()
  particles, particleCount = {}, 0
end

local function getPlayerCargo(player)
  local vid = playerVehicleId(sanitizePlayer(player))
  local c = vid and cargo[vid]
  return {material = c and MATERIALS[c.material].id or MATERIALS[1].id, fill = c and c.fill or 0, mass = c and c.mass or 0}
end

local function requestState() sendState() end

----------------------------------------------------------------------------------------------------------------------
-- spills (visual)
----------------------------------------------------------------------------------------------------------------------

local function groundBelow(x, y, z)
  local ok, dist = pcall(castRayStatic, vec3(x, y, z + 1.5), rayDown, 50)
  if ok and dist and dist < 50 then return z + 1.5 - dist end
  return z - 1
end

-- ColorF objects are made once per colour
local colorCache = {}
local function colorOf(c, alpha)
  local shade = math.floor(alpha * 20 + 0.5) -- 20 steps of transparency
  local list = colorCache[c]
  if not list then
    list = {}
    colorCache[c] = list
  end
  local color = list[shade]
  if not color then
    color = ColorF(c[1], c[2], c[3], shade / 20)
    list[shade] = color
  end
  return color
end

local nextOldest = 0 -- where the next ball goes once the limit is reached
local function newParticle()
  if particleCount >= MAX_PARTICLES then
    nextOldest = nextOldest % particleCount + 1
    return particles[nextOldest]
  end
  local p = table.remove(spare) or {pos = vec3(0, 0, 0), vel = vec3(0, 0, 0)}
  particleCount = particleCount + 1
  particles[particleCount] = p
  return p
end

local function spawnSpill(material, origin, back, vehVel, amount)
  local look = material.spill
  local random = math.random
  local count = math.max(1, math.floor(look.count * math.min(1, amount * 1.6) + 0.5))
  local ground = groundBelow(origin.x, origin.y, origin.z)
  local spread = look.spread or 1
  local side = vec3(back.y, -back.x, 0)
  if side:length() < 1e-6 then side = vec3(1, 0, 0) else side:normalize() end
  for i = 1, count do
    local p = newParticle()
    local r = look.radius[1] + random() * (look.radius[2] - look.radius[1])
    local speed = PARTICLE_SPEED * (0.4 + random() * 0.8)
    local across, offset = (random() - 0.5) * 2.4 * spread, (random() - 0.5) * 0.8
    local pos, vel = p.pos, p.vel
    vel.x = vehVel.x + back.x * speed + side.x * across
    vel.y = vehVel.y + back.y * speed + side.y * across
    vel.z = vehVel.z + back.z * speed + 0.6 + random() * 1.6
    pos.x, pos.y, pos.z = origin.x + side.x * offset, origin.y + side.y * offset, origin.z + (random() - 0.5) * 0.2
    p.r, p.r0, p.color, p.alpha = r, r, look.colors[random(#look.colors)], look.alpha or 1
    p.bounce, p.friction, p.drag = look.bounce or 0.3, look.friction or 0.8, look.drag or 0
    p.life, p.age = (look.life or 20) * (0.8 + random() * 0.4), -i * 0.004 -- pour out over a moment
    p.ground, p.groundX, p.groundY = ground, pos.x, pos.y
    p.melt, p.duck, p.resting = look.melt, look.duck, false
  end
end

-- moves one ball. Returns true if it used a ray to look up the ground.
local function moveParticle(p, dt, mayLook)
  local vel, pos = p.vel, p.pos
  local looked = false
  vel.z = vel.z - 9.81 * dt
  if p.drag > 0 then
    local k = math.exp(-p.drag * dt)
    vel.x, vel.y, vel.z = vel.x * k, vel.y * k, vel.z * k
  end
  pos.x, pos.y, pos.z = pos.x + vel.x * dt, pos.y + vel.y * dt, pos.z + vel.z * dt
  -- look up the ground again once a ball has rolled a couple of metres
  local dx, dy = pos.x - p.groundX, pos.y - p.groundY
  if mayLook and dx * dx + dy * dy > 4 then
    p.ground, p.groundX, p.groundY = groundBelow(pos.x, pos.y, pos.z), pos.x, pos.y
    looked = true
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
    if vel.z == 0 and vel.x * vel.x + vel.y * vel.y < REST_SPEED * REST_SPEED then p.resting = true end
  end
  return looked
end

local head = nil -- reused for the parts of a duck
local function drawParticle(drawer, p)
  local remaining = p.life - p.age
  local fade = remaining < 1 and remaining or 1
  local pos, size = p.pos, p.r * (0.5 + 0.5 * fade)
  drawer:drawSphere(pos, size, colorOf(p.color, p.alpha * fade))
  if p.duck then
    head = head or vec3(0, 0, 0)
    head.x, head.y, head.z = pos.x, pos.y, pos.z + p.r * 1.1
    drawer:drawSphere(head, p.r * 0.6, colorOf(p.color, p.alpha * fade))
    head.x, head.z = pos.x + p.r * 0.55, pos.z + p.r
    drawer:drawSphere(head, p.r * 0.25, colorOf(DUCK_BEAK, fade))
  end
end

local function cameraPosition()
  local ok, p = pcall(function() return core_camera.getPosition() end)
  return ok and p or nil
end

-- In split-screen every player has a camera, so nothing is left out there.
local function drawnFrom()
  local splitScreen = rawget(_G, "render_splitScreen")
  if splitScreen and splitScreen.getCurrentConfiguration then
    local ok, enabled = pcall(splitScreen.getCurrentConfiguration)
    if ok and enabled then return nil end
  end
  return cameraPosition()
end

local function updateParticles(dt, eye)
  if particleCount == 0 then return end
  local drawer = rawget(_G, "debugDrawer")
  local rays, i = 0, 1
  while i <= particleCount do
    local p = particles[i]
    p.age = p.age + dt
    if p.age >= p.life then
      -- the last ball takes the free place
      particles[i], particles[particleCount] = particles[particleCount], nil
      particleCount = particleCount - 1
      spare[#spare + 1] = p
    else
      if p.age >= 0 then
        if dt > 0 and not p.resting and moveParticle(p, dt, rays < GROUND_RAYS) then rays = rays + 1 end
        if p.melt then
          p.r = p.r0 * math.max(0.2, 1 - p.age / p.life)
          if p.resting then p.pos.z = p.ground + p.r end
        end
        if drawer then
          local near = true
          if eye then
            local dx, dy, dz = p.pos.x - eye.x, p.pos.y - eye.y, p.pos.z - eye.z
            near = dx * dx + dy * dy + dz * dz < DRAW_DISTANCE * DRAW_DISTANCE
          end
          if near then drawParticle(drawer, p) end
        end
      end
      i = i + 1
    end
  end
end

----------------------------------------------------------------------------------------------------------------------
-- the load inside open cargo areas (visual)
----------------------------------------------------------------------------------------------------------------------

-- Places balls in layers in the cargo area, more of them the fuller it is, with a heap in the middle.
-- Positions are relative to the vehicle: f forward, l left, u up, in metres.
local function buildLoad(c)
  local bed, look = c.bed, MATERIALS[c.material].spill
  local height = math.max(0.08, bed.height * c.fill)
  local area = bed.halfF * bed.halfL * 4
  -- the balls drawn are bigger than the real thing, so that few of them cover the floor
  local r = math.max(look.radius[2], math.min(0.2, 0.72 * math.sqrt(area / LOAD_BALLS)))
  local columns = math.max(1, math.floor(bed.halfF * 2 / (r * 1.7)))
  local rows = math.max(1, math.floor(bed.halfL * 2 / (r * 1.7)))
  local list = {}
  for i = 1, columns do
    for j = 1, rows do
      if #list < LOAD_BALLS * 2 then
        local f, l = (i - 0.5) / columns * 2 - 1, (j - 0.5) / rows * 2 - 1
        -- the same ball always looks the same: no flicker when the load is built again
        local n = (i * 7 + j * 13) % 11 / 11
        local heap = 1 - 0.35 * (f * f + l * l)
        list[#list + 1] = {
          f = bed.f + f * math.max(0, bed.halfF - r) + (n - 0.5) * r * 0.5,
          l = bed.l + l * math.max(0, bed.halfL - r) + ((i * 5 + j * 3) % 7 / 7 - 0.5) * r * 0.5,
          u = bed.u + math.max(r * 0.3, height * heap - r) + (n - 0.5) * r * 0.6,
          r = r * (0.9 + 0.2 * n),
          color = look.colors[(i * 3 + j * 5) % #look.colors + 1],
        }
      end
    end
  end
  c.balls, c.ballsFill, c.ballsMaterial, c.ballsBed = list, c.fill, c.material, bed
  c.ballsAlpha = look.alpha or 1
end

local loadPos = nil
local function drawLoads(eye)
  if not options.showLoad then return end
  local drawer = rawget(_G, "debugDrawer")
  if not drawer then return end
  for vid, c in pairs(cargo) do
    if c.bed and c.fill > 0.02 and c.ok then
      local veh = getObjectByID(vid)
      if veh then
        local origin = veh:getPosition()
        local dx, dy, dz = 0, 0, 0
        if eye then dx, dy, dz = origin.x - eye.x, origin.y - eye.y, origin.z - eye.z end
        if dx * dx + dy * dy + dz * dz < LOAD_DISTANCE * LOAD_DISTANCE then
          if c.ballsFill ~= c.fill or c.ballsMaterial ~= c.material or c.ballsBed ~= c.bed then buildLoad(c) end
          local fwd, up = vec3(veh:getDirectionVector()), vec3(veh:getDirectionVectorUp())
          local left = up:cross(fwd)
          loadPos = loadPos or vec3(0, 0, 0)
          for _, b in ipairs(c.balls) do
            loadPos.x = origin.x + fwd.x * b.f + left.x * b.l + up.x * b.u
            loadPos.y = origin.y + fwd.y * b.f + left.y * b.l + up.y * b.u
            loadPos.z = origin.z + fwd.z * b.f + left.z * b.l + up.z * b.u
            drawer:drawSphere(loadPos, b.r, colorOf(b.color, c.ballsAlpha))
          end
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
  if not c then return end
  c.ok, c.bed, c.open = nil, nil, false -- other parts may be fitted: the vehicle side looks again
  if c.fill > 0 then sendToVehicle(vid) end
end

-- the cargo area of a vehicle that has a marked one, relative to its reference node
local function onCargoArea(vid, f, l, u, halfF, halfL, height)
  cargoOf(vid).bed = {f = f, l = l, u = u, halfF = halfF, halfL = halfL, height = height}
end

local function onTrunkClosed(vid)
  local c = cargo[vid]
  if not c then return end
  c.open = false
  if vid == playerVehicleId(0) then sendState() end
end

local function onVehicleResetted(vid)
  local c = cargo[vid]
  if not c then return end
  c.open = false
  if options.refillOnReset and not c.dumped then refillVehicle(vid) end -- what was dumped on purpose stays out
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
  if reason == "open" then
    c.open = true
    notifyVehiclePlayers(vid, "Trunk open: " .. material.name .. " everywhere!")
  elseif reason == "dump" then
    c.dumped = true
    notifyVehiclePlayers(vid, "Dumped the " .. material.name:lower())
  end -- what trickles out of an open trunk while driving needs no message each time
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

-- runs fn(vehicleId, cargo) for the player's current vehicle, if it can carry cargo
local function forVehicle(p, fn)
  local v = playerVehicleId(p)
  if cannotLoad(v) then return false end
  return fn(v, cargoOf(v))
end

local function stepFill(p, direction)
  forVehicle(p, function(v, c) setVehicleCargo(v, nil, c.fill + direction * FILL_STEP) end)
end

local materialOptions = {}
for i, m in ipairs(MATERIALS) do materialOptions[i] = {m.id, m.name} end

local function fillText(c)
  local fill = c and c.fill or 0
  if fill <= 0 then return "Empty" end
  return math.floor(fill * 100 + 0.5) .. "%" .. (c.mass > 0.5 and " " .. formatMass(c.mass) or "")
end

local function menuPage(player)
  local vid = playerVehicleId(player)
  local c = vid and cargo[vid]
  local material, fill = MATERIALS[c and c.material or 1], c and c.fill or 0
  local function option(key, label, hint)
    return {id = key, label = label, toggle = options[key], onSet = function(_, on) setOption(key, on) end, hint = hint}
  end
  local rows = {
    {id = "material", label = "Load", options = materialOptions, current = material.id,
     onSet = function(p, id) forVehicle(p, function(v) setVehicleCargo(v, id, nil) end) end, hint = "What is in the trunk"},
    {id = "fill", label = "How full", number = fill * 100, min = 0, max = 100, step = FILL_STEP * 100, format = "%.0f%%",
     value = "< " .. fillText(c) .. " >", onSet = function(p, value) forVehicle(p, function(v) setVehicleCargo(v, nil, value / 100) end) end,
     onSelect = function(p) forVehicle(p, function(v, cc) setVehicleCargo(v, nil, cc.fill < 1 and 1 or 0) end) end,
     hint = material.explosive and "Careful: gunpowder goes boom in a hard crash" or "A: full / empty"},
  }
  if fill > 0 then
    rows[#rows + 1] = {id = "dump", label = "Dump the trunk", onSelect = dumpPlayer, closeAfterSelect = true, hint = "Tip it all out behind you"}
  end
  if c and (c.lastFill or 0) > fill then
    rows[#rows + 1] = {id = "refill", label = "Fill it up again", onSelect = refillPlayer, hint = "As full as before the spill"}
  end
  rows[#rows + 1] = option("secured", "Strap the load down", "It does not slide or fall out")
  rows[#rows + 1] = option("refillOnReset", "Refill on vehicle reset", "A reset brings the load back")
  rows[#rows + 1] = option("showLoad", "Show the load", "In pickup beds and vans")
  if particleCount > 0 then
    rows[#rows + 1] = {id = "clean", label = "Clean up spills", onSelect = clearSpills}
  end
  return rows
end

local function onSharedModMenuItems(items, player)
  local vid = playerVehicleId(player)
  local c = vid and cargo[vid]
  local fill = c and c.fill or 0
  table.insert(items, {
    id = "fillableTrunk", order = 30, label = "Trunk", title = "Fillable Trunk",
    value = "< " .. fillText(c) .. " >",
    fraction = fill,
    hint = fill > 0 and MATERIALS[c.material].name or "Left/Right: how full",
    disabled = cannotLoad(vid),
    repeatable = true,
    onLeft = function(p) stepFill(p, -1) end,
    onRight = function(p) stepFill(p, 1) end,
    page = menuPage,
  })
end

-- bound to key actions
local function onKey(player, what)
  if what == "dump" then dumpPlayer(player) elseif what == "refill" then refillPlayer(player) end
end

----------------------------------------------------------------------------------------------------------------------
-- hooks
----------------------------------------------------------------------------------------------------------------------

local function onUpdate(dtReal, dtSim)
  if particleCount == 0 and next(cargo) == nil then return end
  local eye = drawnFrom()
  updateParticles(dtSim or dtReal or 0, eye)
  drawLoads(eye)
end

local function onVehicleSwitched(oldId, newId, player)
  if player == nil or player == 0 then sendState() end
end

local function onVehicleDestroyed(vid)
  cargo[vid] = nil
end

local function onClientEndMission()
  clearSpills()
  table.clear(cargo)
end

local function onExtensionLoaded()
  local ok, saved = pcall(jsonReadFile, SETTINGS_FILE)
  for key in pairs(options) do
    if ok and type(saved) == "table" and type(saved[key]) == "boolean" then options[key] = saved[key] end
  end
  log("I", logTag, "Fillable Trunk loaded")
end

M.MATERIALS = MATERIALS
M.setMaterial = setMaterial
M.setFill = setFill
M.dump = dump
M.setPlayerCargo = setPlayerCargo
M.getPlayerCargo = getPlayerCargo
M.dumpPlayer = dumpPlayer
M.refill = refill
M.refillPlayer = refillPlayer
M.setOption = setOption
M.getOptions = function() return options end
M.clearSpills = clearSpills
M.onKey = onKey
M.requestState = requestState
M.onCargoArea = onCargoArea
M.onTrunkClosed = onTrunkClosed
M.onVehicleResetted = onVehicleResetted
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
M.getParticleCount = function() return particleCount end

return M
