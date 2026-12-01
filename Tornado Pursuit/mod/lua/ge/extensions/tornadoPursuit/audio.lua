local M = {}
local sources, timer = {}, 0
local base = '/art/tornadoPursuit/'

local function setVolume(name, volume, dt)
  local source = sources[name]
  if volume <= .007 then
    if source and source.id then Engine.Audio.deleteSource(source.id) end
    sources[name] = nil
    return
  end
  if not source then
    local id = Engine.Audio.createSource('AudioGui', base..name..'.ogg')
    source = {id = id and id ~= 0 and id or nil, remaining = 0}
    sources[name] = source
  end
  if not source.id then return end
  local object = scenetree.findObjectById(source.id)
  if not object then sources[name] = nil return end
  object:setVolume(volume)
  source.remaining = source.remaining - dt
  if source.remaining <= 0 then
    object:stop(0)
    object:play(0)
    source.remaining = 7
  end
end

local function proximity(players, point, range)
  local nearest = range
  for _, player in ipairs(players) do nearest = math.min(nearest, (player.pos-point):length()) end
  return (1-nearest/range)^1.7
end

function M.update(storms, players, settings, dt)
  timer = timer + dt
  if timer < .17 or #storms == 0 then return end
  local warning, roar = 0, 0
  for _, s in ipairs(storms) do
    if s.settings.siren == 'shared' then warning = 1 end
    if s.settings.siren == 'positional' then warning = math.max(warning, proximity(players, s.sirenPoint, 1600)) end
    local formation = s.delay == 0 and 1 or math.max(0, math.min(1, 1-(s.delay-s.age)/16))
    formation = formation * (1-.72*s.rope)
    roar = math.max(roar, formation * proximity(players, s.pos, 620+s.settings.diameter*1.5) * (0.5+s.settings.wind/200))
  end
  setVolume('warning', warning*settings.sirenVolume, timer)
  setVolume('vortex', roar*settings.roarVolume, timer)
  timer = 0
end

function M.clear()
  for _, sound in pairs(sources) do if sound.id then Engine.Audio.deleteSource(sound.id) end end
  sources, timer = {}, 0
end

return M
