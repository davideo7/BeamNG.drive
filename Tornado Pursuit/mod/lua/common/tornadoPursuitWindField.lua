local M = {}

function M.sample(p, fields)
  local vx, vy, vz, influence = 0, 0, 0, 0
  for _, f in ipairs(fields) do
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

return M
