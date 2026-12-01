local M = {}
local field = require('common/tornadoPursuitWindField')
local samples, width, length, height, mass
local frontArea, sideArea, planArea
local windFields, timeLeft = nil, 0
local windRevision = 0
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
  frontArea, sideArea, planArea = width*height*.74, length*height*.92, length*width*.42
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

function M.setField(fields)
  windRevision = windRevision+1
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
  local horizontalArea = math.abs(up.z)*width*length + math.abs(right.z)*length*height + math.abs(forward.z)*width*height
  local maxForce = mass * 23
  for _, sample in ipairs(samples) do
    local pos = origin + obj:getNodePosition(sample.id)
    if sample.revision ~= windRevision or pos:squaredDistance(sample.pos) > 1 then
      sample.wind, sample.influence = field.sample(pos, windFields)
      sample.pos, sample.revision = pos, windRevision
    end
    if sample.influence > 0 then
      local relative = sample.wind - obj:getNodeVelocityVector(sample.id)
      local speed = relative:length()
      if speed > EPS then
        local projected = math.abs(relative:dot(forward))*frontArea + math.abs(relative:dot(right))*sideArea
          + math.abs(relative:dot(up))*planArea
        local exposed = sample.exposed*math.min(1,sample.influence*3)
        local drag = math.min(maxForce/speed, .62*projected)
        local force = relative*drag
        -- Crossflow reaching the underside can loft the car. Rising with the updraft unloads it.
        local updraft = math.min(sample.wind.z,relative.z)
        if updraft > 12 then
          local side = relative:dot(right)
          local axial = relative:dot(forward)
          local wind2 = sample.wind.x^2+sample.wind.y^2
          local pressure = .613*math.min(.48*side*side+.17*axial*axial,.48*wind2)
          force.z = force.z + pressure*horizontalArea*math.min(1,(updraft-12)/24)
          local limit = mass*32
          local squared = force:squaredLength()
          if squared > limit*limit then force = force*(limit/math.sqrt(squared)) end
        end
        obj:applyForceVectorTime(sample.id, force*exposed, math.min(dt,.05))
      end
    end
  end
end

function M.onReset()
  windFields, samples, timeLeft = nil, nil, 0
end

return M
