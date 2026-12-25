local M = {}
local cfg = require('ge/extensions/tornadoPursuit/config')
local art = '/art/tornadoPursuit/'
local tau = math.pi * 2
local serial = 0
local previous, weatherTimer, loadedLevel
local lastIntensity, lastWrap, lastAltitude
local waterSurfaces
local renderQuality = {high={21,3,32,10,1/36}, balanced={16,2,23,7,1/26}, low={12,1,13,4,1/18}}
local sizes = {Funnel={14,23,38,60,90,135,190,265}, Scud={60,95,145,215,320}, Dust={11,21,35,53,82,118}}

sizes.Spray = sizes.Dust

local function surfaceUnder(pos)
  if not waterSurfaces then
    waterSurfaces = {}
    for _, class in ipairs({'WaterPlane','WaterBlock'}) do
      for _, name in ipairs(scenetree.findClassObjects(class) or {}) do
        local water = scenetree.findObject(name)
        if water then
          local box = class == 'WaterBlock' and water:getWorldBox()
          waterSurfaces[#waterSurfaces+1] = {z=water:getPosition().z,
            min=box and vec3(box.minExtents), max=box and vec3(box.maxExtents)}
        end
      end
    end
  end
  local surface
  for _, w in ipairs(waterSurfaces) do
    if w.z > pos.z+.2 and (not w.min or
        (pos.x >= w.min.x and pos.x <= w.max.x and pos.y >= w.min.y and pos.y <= w.max.y)) then
      surface = math.max(surface or w.z, w.z)
    end
  end
  return surface
end

local function cloudHeight(radius)
  return cfg.clamp(235 + radius * 2.10, 280, 560)
end

local function registerDefinitions()
  local data = jsonReadFile(art .. 'storm.datablocks.json')
  if not data then return false end
  loadJsonMaterialsFile(art..'cloud.materials.json')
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
            if old then
              local target = goal[index] or old
              -- Modern skies can store solar irradiance in the tens of thousands.
              if field=='atmoSunIrradiance' then target = old*(goal[index] or 1) end
              mixed[index] = old+(target-old)*intensity
            end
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
    lastIntensity, lastWrap, lastAltitude = nil, nil, nil
    return
  end
  if not previous then
    previous = {
      clouds = fields('CloudLayer', {coverage=0.98, altitudeKm=0.50, windSpeed=2.4,
        cirrusDensity=0.54, cirrusCoverage=0.83, baseColor={0.27,0.31,0.36,1}, exposure=0.64}),
      sky = fields('ScatterSky', {shadowSoftness=0.88, flareScale=0, sunScale={0.24,0.28,0.34,1},
        atmoSunIrradiance={0.36,0.42,0.49}, skyBrightness=12}),
      fog = fields('LevelInfo', {fogColor={0.26,0.32,0.39,1}, fogDensity=0.0052, fogAtmosphereHeight=270}),
      rain = fields('Precipitation', {numDrops=1300}),
    }
    weatherTimer = 0
  end
  weatherTimer = weatherTimer - dt
  if weatherTimer > 0 then return end
  weatherTimer = 0.30
  local intensity, wrap, altitude = 0, 0, 0
  for _, s in ipairs(storms) do
    local progress = s.delay <= 0 and 1 or cfg.smooth((s.age + 0.1)/math.min(s.delay, 48))
    local strength = s.delay <= 0 and 1 or (0.18 + 0.82 * progress)
    intensity = math.max(intensity, strength)
    altitude = altitude + s.pos.z + cloudHeight(s.settings.diameter*.5) + 38
    if s.settings.wrap then wrap = math.max(wrap, strength) end
  end
  -- Quantize cloud-base height so gradual elevation changes do not rebuild the weather every frame.
  altitude = cfg.clamp(math.floor(altitude/#storms/75 + .5)*.075, .30, 2.6)
  local lightChanged = intensity ~= lastIntensity
  if lightChanged then blendFields(previous.sky, intensity) end
  if lightChanged or altitude ~= lastAltitude then
    for _, entry in ipairs(previous.clouds) do entry.goal.altitudeKm = altitude end
    blendFields(previous.clouds, intensity)
  end
  if lightChanged or wrap ~= lastWrap then
    for _, entry in ipairs(previous.fog) do entry.goal.fogDensity = .00145 + .00795 * wrap end
    for _, entry in ipairs(previous.rain) do entry.goal.numDrops = 95 + 1205 * wrap end
    blendFields(previous.fog, intensity)
    blendFields(previous.rain, intensity)
  end
  lastIntensity, lastWrap, lastAltitude = intensity, wrap, altitude
end

local function sizeIndex(kind, size)
  local choices = sizes[kind]
  for i, width in ipairs(choices) do if size <= width * 1.17 then return i end end
  return #choices
end

local function makeEmitter(kind, index, p)
  local emitterName = 'tp' .. kind .. 'Emitter' .. index
  local definition = scenetree.findObject(emitterName)
  if not definition then return nil end
  local object = createObject('ParticleEmitterNode')
  object:setField('dataBlock', 0, 'tpEmitterNode')
  object:setField('emitter', 0, emitterName)
  object:setField('canSave', 0, '0')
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
  local deck = storm.fxLayout and storm.fxLayout.deck
  if deck and scenetree.findObjectById(deck.id) then deck.object:delete() end
  storm.emitters, storm.fxClock, storm.fxQuality, storm.fxLayout = nil, nil, nil, nil
end

local function placeCloudDeck(layout, x, y, z, heading)
  local deck = layout.deck
  if not deck then
    local obj = createObject('TSStatic')
    obj:setField('shapeName',0,art..'wallcloud.dae')
    obj:setField('collisionType',0,'None')
    obj:setField('decalType',0,'None')
    obj:setField('canSave',0,'0')
    obj:setScale(vec3(300+layout.radius*2.5, 235+layout.radius*1.7, 130))
    obj:setPosition(vec3(x,y,z))
    serial = serial+1
    obj:registerObject('tpStormWallCloud'..serial)
    if scenetree.MissionGroup then scenetree.MissionGroup:addObject(obj) end
    deck = {object=obj,id=obj:getId()}
    layout.deck = deck
  elseif math.abs(x-deck.x)+math.abs(y-deck.y)+math.abs(z-deck.z)<.8 and math.abs(heading-deck.heading)<.006 then
    return
  end
  local q = quatFromEuler(0,0,heading)
  deck.object:setPosRot(x,y,z,q.x,q.y,q.z,q.w)
  deck.x, deck.y, deck.z, deck.heading = x,y,z,heading
end

local function place(storm, index, kind, size, point, x, y, z)
  local slot = storm.emitters[index]
  if slot then
    if slot.kind ~= kind or slot.size ~= size then
      slot.object:setEmitterDataBlock(scenetree.findObject('tp'..kind..'Emitter'..size))
      slot.kind, slot.size = kind, size
    end
    -- Skip sub-metre movements of the high cloud nodes; particle emission continues at full rate.
    local dx, dy, dz = x-slot.x, y-slot.y, z-slot.z
    local threshold = kind == 'Scud' and .32 or .10
    if dx*dx+dy*dy+dz*dz < threshold*threshold then return end
    point:set(x, y, z)
    slot.object:setPosition(point)
    slot.x, slot.y, slot.z = x, y, z
  else
    point:set(x, y, z)
    local object = makeEmitter(kind, size, point)
    if object then storm.emitters[index] = {object=object, id=object:getId(), kind=kind, size=size, x=x, y=y, z=z} end
  end
end

local function buildLayout(storm, q)
  local radius = storm.settings.diameter*.5
  local cloud = cloudHeight(radius)
  local layout = {radius=radius, cloud=cloud, layers={}, bank={}, dust={}, point=vec3(),
    angularSpeed=cfg.clamp(storm.settings.wind / radius, .4, 3.2)}
  for i = 0, q[1]-1 do
    local u = i/(q[1]-1)
    local width = radius*(.19 + .78*u^1.15 + 1.32*u^8)*(1+.12*math.sin(i*.73+storm.phase))
    local layer = {u=u, height=u*cloud, width=width, tilt=u^1.35*radius,
      phase=storm.phase + u*3.8 + math.sin(i*1.71)*.62, spin=.94-.61*u,
      bend=math.sin(u*math.pi), wobble=math.min(9,radius*.23)*math.min(1,u*8), arms={}}
    for arm = 0, q[2]-1 do
      local edge = arm == q[2]-1 and q[2]>1
      local size = math.max(cloud/q[1]*1.91,width*(edge and .97 or 1.38))
      local ropeSizes = {}
      for step=0,8 do
        ropeSizes[step] = sizeIndex('Funnel', size*(1-step/8*(.72-.42*u^4)))
      end
      layer.arms[#layer.arms+1] = {
        phase=arm*tau/q[2] + .25*math.cos(i*2.3+arm),
        orbit=edge and .68 or .40, sizes=ropeSizes}
    end
    layout.layers[#layout.layers+1] = layer
  end
  local spread = 51 + cfg.clamp(radius*.68, 12, 68)
  for i = 1, q[3] do
    local ring = math.sqrt(i/q[3])
    local orbit = spread*ring
    layout.bank[i] = {x=math.cos(i*2.39996)*orbit, y=math.sin(i*2.39996)*orbit,
      ripple=i*3.4, rise=-5+cfg.smooth(ring)*25, size=sizeIndex('Scud',116+radius*1.9)}
  end
  for i = 1, q[4] do
    layout.dust[i] = {phase=i*2.39996, spin=.68+.26*math.sin(i*1.6),
      size=sizeIndex('Dust',math.max(13,radius*(.50+.31*math.sin(i*2.1)^2)))}
  end
  return layout
end

function M.render(s, dt, quality, players)
  if loadedLevel == nil then
    loadedLevel = registerDefinitions()
    if not loadedLevel then log('E', 'tornadoPursuit', 'Storm particle definitions could not be registered.') end
  end
  if not loadedLevel then return end
  local q = renderQuality[quality]
  if s.fxQuality ~= quality then
    M.remove(s)
    s.fxQuality, s.emitters, s.fxClock = quality, {}, 0
    s.fxLayout = buildLayout(s, q)
  end
  s.fxClock = s.fxClock - dt
  if s.fxClock > 0 then return end
  s.fxClock = q[5]
  local layout = s.fxLayout
  local t, pos, radius, cloud, point = s.age, s.pos, layout.radius, layout.cloud, layout.point
  if not layout.surfaceAt or t >= layout.surfaceAt then
    layout.surfaceAt = t+.35
    layout.waterZ = surfaceUnder(pos)
  end
  local baseZ = layout.waterZ or pos.z
  local lowering = s.delay == 0 and 1 or cfg.smooth((t - math.max(0,s.delay-20))/math.min(20,s.delay))
  local rope = s.rope
  local ropeStep = math.floor(rope*8+.5)
  local bottom = math.max((1-lowering)*(cloud-16), cfg.smooth((rope-.72)/.28)*cloud*.70)
  local curtain = 0
  if s.settings.wrap then
    local nearest = math.huge
    for _, player in ipairs(players) do nearest = math.min(nearest, (player.pos-pos):length()) end
    curtain = cfg.smooth((nearest-235-radius)/(530+radius))
    bottom = math.max(bottom, curtain*cloud*1.15)
  end
  local n = 0
  local hx, hy = math.cos(s.heading), math.sin(s.heading)
  local waveX, waveY = s.phase+t*.14, s.phase+t*.17
  local wave = .75+.25*math.sin(s.phase+t*.19)
  local sway = radius*wave
  local drift = .53 + .014*s.speed
  local spinTime = t*s.spin*layout.angularSpeed
  local cutoff = bottom-cloud/q[1]
  for _, layer in ipairs(layout.layers) do
    if layer.height >= cutoff then
      local u = layer.u
      local centerX = pos.x + math.sin(u*4.9+waveX)*u*sway - hx*layer.tilt*drift
      local centerY = pos.y + math.cos(u*3.9+waveY)*u*sway*.73 - hy*layer.tilt*drift
      if rope > 0 then
        local bend = rope*layer.bend*radius*1.45
        centerX = centerX+bend*math.sin(u*6.2+waveX)
        centerY = centerY+bend*math.cos(u*6.2+waveY)
      end
      local phase = layer.phase + spinTime*layer.spin
      for _, arm in ipairs(layer.arms) do
        n = n+1
        local a = phase+arm.phase
        local orbit = layer.width*(arm.orbit+.19*math.sin(a*1.8+u*9))*(1-.68*rope)
        local wobble = math.sin(a+layer.phase)*layer.wobble
        place(s, n, 'Funnel', arm.sizes[ropeStep], point, centerX+math.cos(a)*orbit, centerY+math.sin(a)*orbit, baseZ+layer.height+wobble+2)
      end
    else
      for _ = 1, q[2] do
        n = n+1
        if s.emitters[n] then
          s.emitters[n].object:delete()
          s.emitters[n] = nil
        end
      end
    end
  end
  -- The low wall cloud is broad across the storm's path and overlaps the widest part of the funnel.
  local bankX = pos.x+math.sin(4.9+waveX)*sway-hx*radius*drift
  local bankY = pos.y+math.cos(3.9+waveY)*sway*.73-hy*radius*drift
  placeCloudDeck(layout,bankX,bankY,baseZ+cloud+16+(1-lowering)*12,s.heading)
  local bankCos, bankSin = math.cos(spinTime*.068), math.sin(spinTime*.068)
  for _, wisp in ipairs(layout.bank) do
    n = n+1
    local along = (wisp.x*bankCos-wisp.y*bankSin)*.67
    local cross = (wisp.y*bankCos+wisp.x*bankSin)*1.48
    local height = cloud+wisp.rise+math.sin(wisp.ripple+t*.28)*8+(1-lowering)*12
    place(s, n, 'Scud', wisp.size, point, bankX+hx*along-hy*cross, bankY+hy*along+hx*cross, baseZ+height)
  end
  -- Dust can mark the circulation just before condensation joins the surface, and after it lifts.
  if (t >= s.delay or lowering > .86) and curtain < .22 then
    local groundFX = layout.waterZ and 'Spray' or 'Dust'
    local groundRadius = radius*(1-.60*rope)*(.35+.65*lowering)
    for i, dust in ipairs(layout.dust) do
      n = n+1
      local a = dust.phase+spinTime*dust.spin
      local loft = .5+.5*math.sin(i*1.8+t*.57)
      local orbit = groundRadius*(1.18-.66*loft)
      local z = 1.4+groundRadius*.50*loft*loft
      place(s, n, groundFX, dust.size, point, pos.x+math.cos(a)*orbit, pos.y+math.sin(a)*orbit, baseZ+z)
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

function M.endLevel() loadedLevel, waterSurfaces = nil, nil end

return M
