local M = {}

function M.sample(p, fields)
  local vx, vy, vz, influence = 0, 0, 0, 0
  for _, f in ipairs(fields) do
    local dx, dy, dz = p.x-f.x, p.y-f.y, math.abs(p.z-f.z)
    local distanceSquared = dx*dx + dy*dy
    if distanceSquared < f.limitSquared and dz < 230 then
      local distance = math.sqrt(distanceSquared)
      local r = distance / f.radius
      local envelope = 1-r/5.5
      local heightFade = 1-dz/230
      local profile = math.min(r/0.8, 1/math.max(1, r^0.8))
      local divisor = math.max(distance, f.radius*0.15)
      local gust = f.gust + (dx*f.gustX + dy*f.gustY)/divisor
      local swirl = f.wind*profile*envelope^0.65*gust*heightFade
      local intake = f.wind*envelope^1.65*0.34*heightFade
      -- Ground-relative winds are stronger where the circulation and forward motion line up.
      local drift = envelope*heightFade*.37
      vx = vx + (-dy*f.spin*swirl - dx*intake)/divisor + f.vx*drift
      vy = vy + ( dx*f.spin*swirl - dy*intake)/divisor + f.vy*drift
      -- A moving gust crosses the inner core even where the mean swirl cancels.
      local core = math.max(0,1-r/.80)
      local coreWeight = core*core*(3-2*core)*heightFade
      vx = vx + (f.coreX or 0)*coreWeight
      vy = vy + (f.coreY or 0)*coreWeight
      vz = vz + f.wind*math.exp(-((r-0.44)/0.82)^2)*0.49*heightFade
      influence = math.max(influence, envelope)
    end
  end
  return vec3(vx, vy, vz), influence
end

return M
