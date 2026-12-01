local M = {}

local pi = math.pi
local tau = 2 * pi
local function angleBetween(a, b)
  return math.atan2(b.y - a.y, b.x - a.x)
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
  local center = vec3(0, 0, 0)
  for _, player in ipairs(players) do center = center + player.pos end
  center = center / #players
  local x, y = center.x + math.cos(bearing) * distance, center.y + math.sin(bearing) * distance
  local xyz = vec3(x, y, M.ground(x, y, center.z))
  local target = settings.motion == 'chase' and M.target(players, active) or nil
  local direction = settings.motion == 'straight' and (90 - settings.heading) * pi / 180 or math.random() * tau
  for _, player in ipairs(players) do
    if player.slot == target then direction = angleBetween(xyz, player.pos) end
  end
  return {id = id, settings = settings, pos = xyz, heading = direction, target = target,
    age = 0, delay = delay, wander = direction, nextTurn = 0, groundTimer = 0,
    phase = math.random() * tau, spin = settings.spin == 'cw' and -1 or 1}
end

function M.advance(storm, dt, players, active)
  storm.age = storm.age + dt
  local settings = storm.settings
  local desired = storm.heading
  local target
  if settings.motion == 'chase' then
    for _, player in ipairs(players) do
      if player.slot == storm.target then target = player break end
    end
    if target then
      storm.missingTarget = 0
      local velocity = target.vehicle:getVelocity()
      desired = angleBetween(storm.pos, target.pos + velocity * 0.65)
      storm.targetVehicle = target.vehicle:getID()
    else
      storm.targetVehicle = nil
      storm.missingTarget = (storm.missingTarget or 0) + dt
      if storm.target == nil or storm.missingTarget > 5 then storm.target = M.target(players, active) end
    end
  elseif settings.motion == 'wander' then
    if storm.age >= storm.nextTurn then
      storm.nextTurn = storm.age + 6 + math.random() * 12
      storm.wander = storm.wander + (math.random() - 0.5) * 2.4
    end
    desired = storm.wander
  end
  if storm.age < storm.delay or settings.motion == 'stationary' then return end
  local turn = (desired - storm.heading + pi) % tau - pi
  local maxTurn = 0.63 * dt
  storm.heading = storm.heading + math.max(-maxTurn, math.min(maxTurn, turn))
  local speed = settings.travel
  if target then
    local dx, dy = target.pos.x - storm.pos.x, target.pos.y - storm.pos.y
    speed = math.min(speed, math.sqrt(dx * dx + dy * dy) * 1.2)
  end
  storm.pos.x = storm.pos.x + math.cos(storm.heading) * speed * dt
  storm.pos.y = storm.pos.y + math.sin(storm.heading) * speed * dt
  storm.groundTimer = storm.groundTimer - dt
  if storm.groundTimer <= 0 then
    storm.groundTimer = 0.18
    storm.groundZ = M.ground(storm.pos.x, storm.pos.y, storm.pos.z)
  end
  storm.pos.z = storm.pos.z + (storm.groundZ - storm.pos.z) * math.min(dt * 8, 1)
end

return M
