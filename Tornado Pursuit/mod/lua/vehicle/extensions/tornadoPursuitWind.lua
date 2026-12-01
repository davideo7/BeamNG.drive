local M = {}
local samples, width, length, height, mass
local windFields, timeLeft = nil, 0
local EPS = 0.0001

local function measureVehicle()
  local lo, hi = vec3(math.huge, math.huge, math.huge), vec3(-math.huge, -math.huge, -math.huge)
  local nodes = {}
  mass = 0
  for _, node in pairs(v.data.nodes) do
    if node.cid and node.pos then
      local p = node.pos
      lo.x, lo.y, lo.z = math.min(lo.x,p.x), math.min(lo.y,p.y), math.min(lo.z,p.z)
      hi.x, hi.y, hi.z = math.max(hi.x,p.x), math.max(hi.y,p.y), math.max(hi.z,p.z)
      nodes[#nodes + 1] = node
      mass = mass + obj:getNodeMass(node.cid)
    end
  end
  samples = {}
  if #nodes == 0 or mass < EPS then return end
  width, length, height = math.max(0.3, hi.x-lo.x), math.max(0.5,hi.y-lo.y), math.max(0.25,hi.z-lo.z)
  for _, x in ipairs({0.22, 0.78}) do
    for _, y in ipairs({0.20, 0.80}) do
      for _, z in ipairs({0.32, 0.76}) do
        local best, score = nil, math.huge
        for _, node in ipairs(nodes) do
          local p = node.pos
          local dx = (p.x - lo.x) / width - x
          local dy = (p.y - lo.y) / length - y
          local dz = (p.z - lo.z) / height - z
          local error = dx*dx + dy*dy + dz*dz*1.4
          if error < score then best, score = node.cid, error end
        end
        samples[#samples + 1] = {id = best, exposed = z > 0.5 and 0.155 or 0.095}
      end
    end
  end
end

local function windAt(p)
  local vx, vy, vz, influence = 0, 0, 0, 0
  for _, f in ipairs(windFields) do
    local dx, dy = p.x-f.x, p.y-f.y
    local distance = math.sqrt(dx*dx + dy*dy)
    local r = distance / f.radius
    local envelope = math.max(0, 1-r/5.5)
    local heightFade = math.max(0, 1-math.abs(p.z-f.z)/230)
    local profile = math.min(r / 0.8, 1 / math.max(1, r^0.8))
    local swirl = f.wind * profile * envelope^0.65 * f.gust * heightFade
    local divisor = math.max(distance, f.radius * 0.15)
    local intake = f.wind * envelope^1.65 * 0.34 * heightFade
    vx = vx + (-dy * f.spin * swirl - dx * intake) / divisor
    vy = vy + ( dx * f.spin * swirl - dy * intake) / divisor
    vz = vz + f.wind * math.exp(-((r-0.44)/0.82)^2) * 0.49 * heightFade
    influence = math.max(influence, envelope)
  end
  return vec3(vx, vy, vz), influence
end

function M.setField(fields)
  windFields = fields
  timeLeft = fields and 0.30 or 0
end

function M.updateGFX(dt)
  if not windFields or dt <= 0 then return end
  timeLeft = timeLeft - dt
  if timeLeft <= 0 then windFields = nil return end
  if not samples then measureVehicle() end
  if #samples == 0 then return end

  local origin = obj:getPosition()
  local forward, up = obj:getDirectionVector(), obj:getDirectionVectorUp()
  local right = forward:cross(up)
  local maxForce = mass * 23
  for _, sample in ipairs(samples) do
    local wind, influence = windAt(origin + obj:getNodePosition(sample.id))
    if influence > 0 then
      local relative = wind - obj:getNodeVelocityVector(sample.id)
      local speed = relative:length()
      local area = (math.abs(relative:dot(forward))*width*height*0.74
        + math.abs(relative:dot(right))*length*height*0.92
        + math.abs(relative:dot(up))*length*width*0.42) / math.max(speed, EPS)
      local force = math.min(maxForce, 0.62 * area * speed * speed) * sample.exposed * math.min(1, influence * 3)
      if speed > EPS then obj:applyForceVectorTime(sample.id, relative * (force/speed), math.min(dt, 0.05)) end
    end
  end
end

function M.onReset()
  windFields, samples, timeLeft = nil, nil, 0
end

return M
