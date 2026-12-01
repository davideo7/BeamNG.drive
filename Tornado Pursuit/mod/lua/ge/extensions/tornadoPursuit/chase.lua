local M = {}
local config = require('ge/extensions/tornadoPursuit/config')

local pi = math.pi
local tau = 2 * pi
local function angleBetween(a, b)
  return math.atan2(b.y - a.y, b.x - a.x)
end

local function midpoint(players)
  if #players == 0 then return nil end
  if #players == 1 then return players[1].pos end
  local x, y, z = 0, 0, 0
  for _, player in ipairs(players) do
    x, y, z = x+player.pos.x, y+player.pos.y, z+player.pos.z
  end
  return vec3(x/#players, y/#players, z/#players)
end

function M.players()
  local slots = {0}
  if render_splitScreen and render_splitScreen.getCurrentConfiguration() then
    slots = render_splitScreen.getPlayers()
  elseif core_multiseat and core_multiseat.isMultiseatActive() then
    slots = core_multiseat.getJoinedPlayers()
  end
  local players = {}
  for _, slot in ipairs(slots) do
    local vehicle = getPlayerVehicle(slot)
    if vehicle then players[#players + 1] = {slot = slot, vehicle = vehicle, pos = vehicle:getPosition()} end
  end
  return players
end

function M.target(players, active)
  local choices, count = {}, math.huge
  for _, player in ipairs(players) do
    local assigned = 0
    for _, storm in ipairs(active) do
      if storm.settings.motion == 'chase' and storm.target == player.slot then assigned = assigned + 1 end
    end
    if assigned < count then choices, count = {}, assigned end
    if assigned == count then choices[#choices + 1] = player.slot end
  end
  if #choices > 0 then return choices[math.random(#choices)] end
end

function M.ground(x, y, z)
  local terrain = core_terrain.getTerrainHeight(vec3(x, y, z))
  if terrain then return terrain end
  local top = vec3(x, y, z + 350)
  local hit = castRayStatic(top, vec3(0, 0, -1), 800)
  return hit < 800 and top.z - hit or z
end

function M.create(id, settings, players, active, bearing, distance, delay)
  local center = midpoint(players)
  local x, y = center.x + math.cos(bearing) * distance, center.y + math.sin(bearing) * distance
  local xyz = vec3(x, y, M.ground(x, y, center.z))
  local target = settings.motion == 'chase' and M.target(players, active) or nil
  local direction = settings.motion == 'straight' and (90 - settings.heading) * pi / 180 or math.random() * tau
  for _, player in ipairs(players) do
    if player.slot == target then direction = angleBetween(xyz, player.pos) end
  end
  if settings.motion == 'midpoint' then direction = angleBetween(xyz, center) end
  return {id = id, settings = settings, pos = xyz, heading = direction, target = target,
    age = 0, delay = delay, wander = direction, nextTurn = 0, groundTimer = 0,
    vx = 0, vy = 0, speed = 0, rope = 0, targetPosition = settings.motion == 'midpoint' and center or nil,
    phase = math.random() * tau, spin = settings.spin == 'cw' and -1 or 1}
end

function M.advance(storm, dt, players, active)
  storm.age = storm.age + dt
  local settings = storm.settings
  if settings.duration > 0 then
    local remaining = storm.delay + settings.duration - storm.age
    storm.rope = config.smooth(1 - remaining / math.min(22, settings.duration * .25))
  end
  local desired = storm.heading
  local destination
  if settings.motion == 'chase' then
    local target
    for _, player in ipairs(players) do
      if player.slot == storm.target then target = player break end
    end
    if target then
      storm.missingTarget = 0
      local velocity = target.vehicle:getVelocity()
      destination = target.pos
      desired = angleBetween(storm.pos, destination + velocity * 0.65)
      storm.targetVehicle = target.vehicle:getID()
    else
      storm.targetVehicle = nil
      storm.missingTarget = (storm.missingTarget or 0) + dt
      if storm.target == nil or storm.missingTarget > 5 then storm.target = M.target(players, active) end
    end
  elseif settings.motion == 'midpoint' then
    destination = midpoint(players)
    storm.targetPosition = destination
    if destination then desired = angleBetween(storm.pos, destination) end
  elseif settings.motion == 'wander' then
    if storm.age >= storm.nextTurn then
      storm.nextTurn = storm.age + 6 + math.random() * 12
      storm.wander = storm.wander + (math.random() - 0.5) * 2.4
    end
    desired = storm.wander
  end
  if storm.age < storm.delay or settings.motion == 'stationary' or (settings.motion == 'midpoint' and not destination) then
    storm.speed, storm.vx, storm.vy = 0, 0, 0
    return
  end
  local turn = (desired - storm.heading + pi) % tau - pi
  local maxTurn = 0.63 * dt
  storm.heading = storm.heading + math.max(-maxTurn, math.min(maxTurn, turn))
  local speed = settings.travel
  if destination then
    local dx, dy = destination.x - storm.pos.x, destination.y - storm.pos.y
    local distance = math.sqrt(dx * dx + dy * dy)
    speed = math.min(speed, distance * 1.2)
    -- Slow the advance while turning back toward a target that passed the funnel.
    speed = speed * (0.2 + 0.8 * math.max(0, math.cos(turn)))
  end
  storm.speed = math.min(speed, storm.speed + 12 * dt)
  storm.vx, storm.vy = math.cos(storm.heading) * storm.speed, math.sin(storm.heading) * storm.speed
  storm.pos.x = storm.pos.x + storm.vx * dt
  storm.pos.y = storm.pos.y + storm.vy * dt
  storm.groundTimer = storm.groundTimer - dt
  if storm.groundTimer <= 0 then
    storm.groundTimer = 0.18
    storm.groundZ = M.ground(storm.pos.x, storm.pos.y, storm.pos.z)
  end
  storm.pos.z = storm.pos.z + (storm.groundZ - storm.pos.z) * math.min(dt * 8, 1)
end

return M
