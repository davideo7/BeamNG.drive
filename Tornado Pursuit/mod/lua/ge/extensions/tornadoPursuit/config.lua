local M = {}
M.presets = {'Random', 'EF0', 'EF1', 'EF2', 'EF3', 'EF4', 'EF5'}
M.ratings = {
  EF0 = {34, 34, 12}, EF1 = {50, 43, 15}, EF2 = {75, 55, 18},
  EF3 = {112, 68, 20}, EF4 = {160, 82, 23}, EF5 = {225, 99, 25}
}
local defaults = {preset='EF3', diameter=112, wind=68, travel=20, count=1, same=false,
  motion='chase', heading=0, placement='beside', miles=1, timing='instant', countdown=30,
  earliest=60, latest=300, spin='ccw', duration=180, wrap=false, destruction=true,
  siren='shared', mode='escape', quality='high', debris=0.65, sirenVolume=0.65, roarVolume=0.75,
  hud=true, lightning=true, units='auto'}
local ranges = {diameter={20,320}, wind={20,115}, travel={0,60}, count={1,4}, heading={0,359},
  miles={0.04,3}, countdown={1,600}, earliest={1,600}, latest={1,900}, duration={0,1200},
  debris={0,1}, sirenVolume={0,1}, roarVolume={0,1}}
M.movements = {{'chase','Player Chase'}, {'midpoint','Player Midpoint'},
  {'wander','Changing direction'}, {'straight','Straight line'}, {'stationary','Stationary'}}
local enums = {preset=M.presets, motion={},
  placement={'beside','distance'}, timing={'instant','fixed','range'}, spin={'ccw','cw'},
  siren={'shared','positional','off'}, mode={'escape','chaser'}, quality={'high','balanced','low'},
  units={'auto','metric','imperial'}}
for i, movement in ipairs(M.movements) do enums.motion[i] = movement[1] end

function M.clamp(value, lo, hi) return math.max(lo, math.min(hi, value)) end
function M.smooth(value)
  local x = M.clamp(value, 0, 1)
  return x * x * (3 - 2 * x)
end

function M.sanitize(data)
  local result = {}
  data = type(data) == 'table' and data or {}
  for key, default in pairs(defaults) do
    local value = data[key]
    result[key] = default
    if ranges[key] then
      if type(value) == 'number' and value == value then
        result[key] = M.clamp(value, ranges[key][1], ranges[key][2])
      end
    elseif enums[key] then
      for _, option in ipairs(enums[key]) do
        if option == value then result[key] = value break end
      end
    elseif type(value) == 'boolean' then
      result[key] = value
    end
  end
  result.count = math.floor(result.count)
  result.latest = math.max(result.earliest, result.latest)
  return result
end

function M.selectPreset(data, name)
  data.preset = name
  local values = M.ratings[name]
  if values then data.diameter, data.wind, data.travel = values[1], values[2], values[3] end
end

function M.imperial(data)
  if data.units ~= 'auto' then return data.units == 'imperial' end
  local ok, value = pcall(function() return settings.getValue('uiUnitLength') end)
  return ok and value == 'imperial'
end

function M.roll(data)
  local copy = M.sanitize(data)
  if copy.preset == 'Random' then
    local roll = math.random() ^ 1.4
    copy.diameter = math.floor(26 + (roll * 145 + math.random() * 65))
    copy.wind = math.floor(30 + roll * 62 + math.random() * 8)
    copy.travel = math.floor(7 + math.random() * 29)
  end
  return copy
end

function M.delay(data)
  if data.timing == 'fixed' then return data.countdown end
  if data.timing == 'range' then return data.earliest + (data.latest - data.earliest) * math.random() end
  return 0
end

return M
