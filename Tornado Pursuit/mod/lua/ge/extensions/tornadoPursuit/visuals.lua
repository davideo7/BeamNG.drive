local M = {}
local cfg = require('ge/extensions/tornadoPursuit/config')
local art = '/art/tornadoPursuit/'
local tau = math.pi * 2
local serial = 0
local previous, weatherTimer, loadedLevel
local renderQuality = {high={21,3,32,10,1/36}, balanced={16,2,23,7,1/26}, low={12,1,13,4,1/18}}
local sizes = {Funnel={14,23,38,60,90,135,190,265}, Scud={60,95,145,215,320}, Dust={11,21,35,53,82,118}}

local function registerDefinitions()
  local data = jsonReadFile(art .. 'storm.datablocks.json')
  if not data then return false end
  local function add(name, fields)
    if scenetree.findObject(name) then return end
    local obj = createObject(fields.class)
    for field, value in pairs(fields) do
      if field ~= 'class' and field ~= 'name' then
        if type(value) == 'table' then
          for i, item in ipairs(value) do
            obj:setField(field, i-1, type(item) == 'table' and table.concat(item,' ') or tostring(item))
          end
        else
          obj:setField(field, 0, type(value) == 'boolean' and (value and '1' or '0') or tostring(value))
        end
      end
    end
    obj:registerObject(name)
  end
  add('tpEmitterNode', data.tpEmitterNode)
  for name, fields in pairs(data) do if fields.class == 'ParticleData' then add(name, fields) end end
  for name, fields in pairs(data) do if fields.class == 'ParticleEmitterData' then add(name, fields) end end
  return scenetree.findObject('tpFunnelEmitter2') ~= nil and scenetree.findObject('tpEmitterNode') ~= nil
end

local function fields(class, entries)
  local result = {}
  for _, name in ipairs(scenetree.findClassObjects(class) or {}) do
    local object = scenetree.findObject(name)
    if object then
      local saved = {}
      for field in pairs(entries) do
        local value = object:getField(field, 0)
        if value and value ~= '' then saved[field] = value end
      end
      result[#result+1] = {id=object:getId(), saved=saved, goal=entries}
    end
  end
  return result
end

local function restoreFields(group)
  for _, entry in ipairs(group) do
    local object = scenetree.findObjectById(entry.id)
    if object then
      for field, value in pairs(entry.saved) do object:setField(field, 0, value) end
      object:postApply()
    end
  end
end

local function blendFields(group, intensity)
  for _, entry in ipairs(group) do
    local object = scenetree.findObjectById(entry.id)
    if object then
      for field, value in pairs(entry.saved) do
        local goal = entry.goal[field]
        if type(goal) == 'number' and tonumber(value) then
          object:setField(field, 0, tostring(tonumber(value) + (goal-tonumber(value))*intensity))
        elseif type(goal) == 'table' then
          local mixed = {}
          for part in string.gmatch(value, '%S+') do
            local index, old = #mixed + 1, tonumber(part)
            if old then mixed[index] = old + ((goal[index] or old) - old) * intensity end
          end
          if #mixed >= 3 then object:setField(field, 0, table.concat(mixed, ' ')) end
        end
      end
      object:postApply()
    end
  end
end

function M.weather(storms, dt)
  if #storms == 0 then
    if previous then
      for _, group in pairs(previous) do restoreFields(group) end
      previous = nil
    end
    weatherTimer = 0
    return
  end
  if not previous then
    previous = {
      clouds = fields('CloudLayer', {coverage=0.98, altitudeKm=0.54, windSpeed=2.4,
        cirrusDensity=0.54, cirrusCoverage=0.83, baseColor={0.30,0.34,0.39,1}, exposure=0.67}),
      sky = fields('ScatterSky', {shadowSoftness=0.88, flareScale=0, sunScale={0.27,0.31,0.37,1},
        atmoSunIrradiance={0.36,0.42,0.47}, skyBrightness=13}),
      fog = fields('LevelInfo', {fogColor={0.32,0.36,0.43,1}, fogDensity=0.0052, fogAtmosphereHeight=270}),
      rain = fields('Precipitation', {numDrops=1300}),
    }
    weatherTimer = 0
  end
  weatherTimer = weatherTimer - dt
  if weatherTimer > 0 then return end
  weatherTimer = 0.30
  local intensity, wrap = 0, 0
  for _, s in ipairs(storms) do
    local progress = s.delay <= 0 and 1 or cfg.smooth((s.age + 0.1)/math.min(s.delay, 48))
    local strength = s.delay <= 0 and 1 or (0.18 + 0.82 * progress)
    intensity = math.max(intensity, strength)
    if s.settings.wrap then wrap = math.max(wrap, strength) end
  end
  for _, entry in ipairs(previous.fog) do entry.goal.fogDensity = 0.0019 + 0.0075 * wrap end
  for _, entry in ipairs(previous.rain) do entry.goal.numDrops = 95 + 1205 * wrap end
  for _, group in pairs(previous) do blendFields(group, intensity) end
end

local function makeEmitter(kind, size, p)
  local choices = sizes[kind]
  local index = #choices
  for i, width in ipairs(choices) do if size <= width * 1.17 then index = i break end end
  local emitterName = 'tp' .. kind .. 'Emitter' .. index
  local definition = scenetree.findObject(emitterName)
  if not definition then return nil end
  local object = createObject('ParticleEmitterNode')
  object:setField('dataBlock', 0, 'tpEmitterNode')
  object:setField('emitter', 0, emitterName)
  serial = serial + 1
  object:setPosition(p)
  object:registerObject('tpStormEmitter' .. serial)
  object:setEmitterDataBlock(definition)
  if scenetree.MissionGroup then scenetree.MissionGroup:addObject(object) end
  return object
end

function M.remove(storm)
  for _, slot in pairs(storm.emitters or {}) do
    if slot.object and scenetree.findObjectById(slot.id) then slot.object:delete() end
  end
  storm.emitters, storm.fxClock, storm.fxQuality = nil, nil, nil
end

local function place(storm, index, kind, size, x, y, z)
  local slot = storm.emitters[index]
  local position = vec3(x, y, z)
  if not slot then
    local object = makeEmitter(kind, size, position)
    if object then storm.emitters[index] = {object=object, id=object:getId()} end
  else
    slot.object:setPosition(position)
  end
end

function M.render(s, dt, quality, players)
  if loadedLevel == nil then
    loadedLevel = registerDefinitions()
    if not loadedLevel then log('E', 'tornadoPursuit', 'Storm particle definitions could not be registered.') end
  end
  if not loadedLevel then return end
  if s.fxQuality ~= quality then
    M.remove(s)
    s.fxQuality, s.emitters, s.fxClock = quality, {}, 0
  end
  local q = renderQuality[quality]
  s.fxClock = s.fxClock - dt
  if s.fxClock > 0 then return end
  s.fxClock = q[5]
  local t, pos, radius = s.age, s.pos, s.settings.diameter * 0.5
  local cloud = cfg.clamp(235 + radius * 2.10, 280, 560)
  local lowering = s.delay == 0 and 1 or cfg.smooth((t - math.max(0,s.delay-20))/math.min(20,s.delay))
  local bottom = (1-lowering) * (cloud-16)
  if s.settings.wrap then
    local nearest = math.huge
    for _, player in ipairs(players) do nearest = math.min(nearest, (player.pos-pos):length()) end
    local curtain = cfg.smooth((nearest-235-radius)/(530+radius))
    bottom = math.max(bottom, curtain*cloud*1.15)
  end
  local n = 0
  for i = 0, q[1]-1 do
    local u = i/(q[1]-1)
    local level = u*cloud
    for arm = 0, q[2]-1 do
      n = n+1
      if level >= bottom - cloud/q[1] then
        local sway = u * radius * (0.75 + .25*math.sin(s.phase+t*.19))
        local centerX = math.sin(u*4.9+t*.14+s.phase)*sway - math.cos(s.heading)*u^1.4*radius*.86
        local centerY = math.cos(u*3.9+t*.17+s.phase)*sway*.73 - math.sin(s.heading)*u^1.4*radius*.86
        local width = radius * (0.22 + 0.77*u^0.92 + 1.46*u^7) * (1+.13*math.sin(i*1.1+s.phase))
        local a = s.phase + s.spin*t*(.87+0.65*(1-u)) + u*4.6 + arm*tau/q[2] + math.sin(i*2.17)*.52
        local orbit = width * (0.47 + math.sin(a*1.8+u*9)*0.22)
        local wobble = math.sin(a + i*1.97) * math.min(9, radius*.23) * math.min(1,u*8)
        local particleWidth = math.max(cloud/q[1]*2.02, width*(1.20+.17*math.sin(i*3.1+arm*2)))
        place(s, n, 'Funnel', particleWidth, pos.x+centerX+math.cos(a)*orbit,
          pos.y+centerY+math.sin(a)*orbit, pos.z+level+wobble+2)
      elseif s.emitters[n] then
        s.emitters[n].object:delete()
        s.emitters[n] = nil
      end
    end
  end
  for i = 1, q[3] do
    n = n+1
    local a = i*2.39996 + t*0.085*s.spin
    local ring = math.sqrt(i/q[3])
    local spread = 39 + cfg.clamp(radius*.61,12,59)
    local height = cloud+5 + cfg.smooth(ring)*24 + math.sin(i*3.4+t*.37)*7 + (1-lowering)*12
    local bankX, bankY = -math.cos(s.heading)*radius*.74, -math.sin(s.heading)*radius*.74
    place(s, n, 'Scud', 125+radius*1.9, pos.x+bankX+math.cos(a)*spread*ring*1.15,
      pos.y+bankY+math.sin(a)*spread*ring*.78, pos.z+height)
  end
  if t >= s.delay and bottom < cloud*.24 then
    for i = 1, q[4] do
      n = n+1
      local a = i*2.39996 + t*(1.1+.21*i)*s.spin
      local orbit = radius * (0.44+0.8*math.sin(i*1.8+t*.27)^2)
      local z = 1.4+radius*.14*(1+math.sin(t*.9+i))
      place(s, n, 'Dust', math.max(13, radius*(.50+.31*math.sin(i*2.1)^2)), pos.x+math.cos(a)*orbit,
        pos.y+math.sin(a)*orbit, pos.z+z)
    end
  else
    for i = n+1, n+q[4] do
      if s.emitters[i] then
        s.emitters[i].object:delete()
        s.emitters[i] = nil
      end
    end
  end
end

function M.endLevel() loadedLevel = nil end

return M
