-- Break sounds and short particle puffs. Nothing here may stop an object from
-- breaking: every engine call is guarded and a failure only switches the
-- effect off until the next level.
local M = {}

local ART = '/art/destructibleWorld/'
local MAX_SOURCES, MAX_PUFFS, MAX_WAITING = 6, 16, 24
local PUFF_RANGE = 180
local min, max, sqrt = math.min, math.max, math.sqrt

-- range: distance (m) at which a sound has faded out
local sounds = {
  wood = { 'wood_1', 'wood_2', length = .9, range = 150, level = .8 },
  timber = { 'timber_1', 'timber_2', length = 1.9, range = 320, level = 1 },
  metal = { 'metal_1', 'metal_2', length = 1.1, range = 190, level = .75 },
  glass = { 'glass_1', 'glass_2', length = 1.3, range = 150, level = .75 },
  masonry = { 'masonry_1', 'masonry_2', length = 1.1, range = 220, level = .9 },
  foliage = { 'foliage_1', length = 1, range = 90, level = .7 },
  thump = { 'thump_1', length = .6, range = 100, level = .7 },
  thud = { 'thud_1', length = 1.3, range = 260, level = 1 },
  collapse = { 'collapse_1', length = 3.5, range = 450, level = 1 },
}

local clock, simClock = 0, 0      -- real time for sound, simulation time for particles
local sources, lastPlayed, unplayable = {}, {}, {}
local puffs, waiting = {}, {}       -- emitting now, and due later in the same break
local particlesReady              -- nil: not tried on this level, false: unavailable
local serial = 0

local function report(what, err)
  if log then log('W', 'destructibleWorld', what..' unavailable: '..tostring(err)) end
end

-------------------------------------------------------------------- listener
local function playerVehicles()
  local list = {}
  pcall(function()
    local slots = { 0 }
    if core_multiseat and core_multiseat.isMultiseatActive() then slots = core_multiseat.getJoinedPlayers() end
    for _, slot in ipairs(slots) do
      local vehicle = be:getPlayerVehicle(slot)
      if vehicle then list[#list+1] = vehicle end
    end
  end)
  return list
end

-- Distance from a point to the closest player vehicle, or math.huge without one.
local listeners, listenersAt = {}, nil
function M.distance(p)
  if listenersAt ~= clock then
    listeners, listenersAt = {}, clock
    for _, vehicle in ipairs(playerVehicles()) do
      pcall(function()
        local v = vehicle:getPosition()
        listeners[#listeners+1] = { v.x, v.y, v.z }
      end)
    end
  end
  local nearest = math.huge
  for _, v in ipairs(listeners) do nearest = min(nearest, sqrt((v[1]-p.x)^2+(v[2]-p.y)^2+(v[3]-p.z)^2)) end
  return nearest
end

function M.playersParked()
  for _, vehicle in ipairs(playerVehicles()) do
    local ok, speed = pcall(function() return vehicle:getVelocity():length() end)
    if ok and speed > 2 then return false end
  end
  return true
end

-------------------------------------------------------------------- sound
local function deleteSource(source)
  pcall(function() Engine.Audio.deleteSource(source.id) end)
end

-- Reuse an idle source of the same sound, else make room by giving up the
-- idle or quietest one. A quiet break never cuts off a louder one.
local function acquire(file, volume)
  local victim
  for i, s in ipairs(sources) do
    local busy = s.ends > clock and s.volume or -1
    if busy < 0 and s.file == file then return s end
    if not victim or busy < victim.busy then victim = { index = i, busy = busy } end
  end
  if #sources >= MAX_SOURCES then
    if victim.busy >= volume then return end
    deleteSource(sources[victim.index])
    table.remove(sources, victim.index)
  end
  local ok, id = pcall(function() return Engine.Audio.createSource('AudioGui', ART..file..'.ogg') end)
  if not ok or not id or id == 0 then
    unplayable[file] = true
    report('Sound '..file, ok and 'no source' or id)
    return
  end
  local s = { id = id, file = file, ends = 0, volume = 0 }
  sources[#sources+1] = s
  return s
end

local function play(name, point, loudness, settings)
  local sound = sounds[name]
  local master = settings.soundVolume or 0
  if master <= 0 or clock-(lastPlayed[name] or -1) < .09 then return end
  local volume = min(1, loudness)*sound.level*master*max(0, 1-M.distance(point)/sound.range)^1.7
  if volume < .012 then return end
  local file = sound[#sound > 1 and math.random(#sound) or 1]
  if unplayable[file] then return end
  local source = acquire(file, volume)
  if not source then return end
  local object = scenetree.findObjectById(source.id)
  if not object then source.ends, source.volume = 0, 0 return end
  object:setVolume(volume)
  object:stop(0)
  object:play(0)
  source.ends, source.volume = clock+sound.length+.1, volume
  lastPlayed[name] = clock
end

-------------------------------------------------------------------- particles
local function registerParticles()
  local data = jsonReadFile(ART..'effects.datablocks.json')
  if type(data) ~= 'table' then return false end
  local function add(name, fields)
    if scenetree.findObject(name) then return end
    local obj = createObject(fields.class)
    for field, value in pairs(fields) do
      if field ~= 'class' and field ~= 'name' then
        if type(value) == 'table' then
          for i, item in ipairs(value) do
            obj:setField(field, i-1, type(item) == 'table' and table.concat(item, ' ') or tostring(item))
          end
        else
          obj:setField(field, 0, type(value) == 'boolean' and (value and '1' or '0') or tostring(value))
        end
      end
    end
    obj:registerObject(name)
  end
  -- An emitter looks its particle up by name, so the particles come first.
  for _, class in ipairs({ 'ParticleEmitterNodeData', 'ParticleData', 'ParticleEmitterData' }) do
    for name, fields in pairs(data) do if fields.class == class then add(name, fields) end end
  end
  return scenetree.findObject('dwEmitterNode') ~= nil and scenetree.findObject('dwDustEmitter') ~= nil
end

local function removePuff(puff)
  pcall(function()
    if scenetree.findObjectById(puff.id) then puff.object:delete() end
  end)
end

-- Emit for `duration` seconds. Particles in flight outlive the emitter node.
local function puff(kind, x, y, z, duration, settings)
  duration = duration*(settings.debrisDetail or 1)
  if settings.particleEffects == false or particlesReady == false or duration <= 0 or #puffs >= MAX_PUFFS then return end
  if particlesReady == nil then
    local ok, ready = pcall(registerParticles)
    particlesReady = ok and ready == true
    if not particlesReady then report('Particle effects', ok and 'definitions missing' or ready) return end
  end
  local definition = scenetree.findObject('dw'..kind..'Emitter')
  if not definition then return end
  local object = createObject('ParticleEmitterNode')
  object:setField('dataBlock', 0, 'dwEmitterNode')
  object:setField('emitter', 0, 'dw'..kind..'Emitter')
  object:setPosition(vec3(x, y, z))
  pcall(function() object.canSave = false end)
  serial = serial+1
  object:registerObject('dwBreakEmitter'..serial)
  puffs[#puffs+1] = { object = object, id = object:getId(), ends = simClock+duration }
  object:setEmitterDataBlock(definition)
  pcall(function() scenetree.MissionCleanup:addObject(object) end)
end

-- The same, `delay` seconds from now and only while rec stays broken.
local function puffLater(delay, rec, kind, x, y, z, duration, settings)
  if #waiting >= MAX_WAITING then return end
  waiting[#waiting+1] = { at = simClock+delay, rec = rec, brokenAt = rec.brokenAt, kind = kind, x = x, y = y, z = z, duration = duration, settings = settings }
end

-------------------------------------------------------------------- events
local function has(name, words)
  for _, word in ipairs(words) do if name:find(word, 1, true) then return true end end
  return false
end

local byCategory = {
  glass = 'glass', vegetation = 'foliage', guardrail = 'metal', traffic_signal = 'metal', sign = 'metal', hydrant = 'metal',
  billboard = 'metal', heavy_prop = 'metal', concrete_barrier = 'masonry', wall = 'masonry', rock = 'masonry',
  structure = 'collapse', large_structure = 'collapse', generic_structure = 'collapse', generic_large = 'collapse',
  bridge = 'collapse', cliff = 'collapse', ramp = 'collapse', ground = 'masonry',
}
local wooden = { 'wood', 'timber', 'picket', 'crate', 'pallet', 'bench', 'plank', 'table', 'chair', 'stool', 'log', 'utility', 'telegraph', 'powerline', 'power_line' }
local steel = { 'iron', 'chain', 'wire', 'trash', 'bin', 'drum', 'cart', 'bike', 'bicycle', 'lamp', 'light', 'meter', 'railing', 'handrail', 'gate', 'mast', 'flagpole', 'ladder' }
local soft = { 'plastic', 'water_barrier', 'cone', 'tire', 'tyre', 'hay', 'bale', 'bag', 'sack', 'mattress', 'sofa', 'couch', 'cardboard' }

-- What the object sounds like, from its category and then its file name.
function M.materialOf(rec)
  local id = rec.cat.id
  if rec.cat.trunk then
    return rec.wmax.z-rec.wmin.z < 3 and 'foliage' or 'timber'
  end
  local name = (rec.shape or ''):lower():match('([^/\\]+)$') or ''
  if byCategory[id] and not (byCategory[id] == 'metal' and has(name, { 'wood', 'timber' })) then return byCategory[id] end
  if has(name, { 'metal', 'steel' }) then return 'metal' end
  if has(name, soft) then return 'thump' end
  if has(name, wooden) then return 'wood' end
  if has(name, steel) then return 'metal' end
  if id == 'fence' then return 'wood' end
  if id == 'pole' or id == 'generic_tall' then return 'metal' end
  if id == 'barrier' then return 'masonry' end
  return 'thump'
end

local function extents(rec)
  local lo, hi = rec.wmin, rec.wmax
  return hi.x-lo.x, hi.y-lo.y, hi.z-lo.z
end

local conifers = { 'fir', 'pine', 'spruce', 'cedar', 'cypress', 'redwood', 'hemlock', 'juniper', 'larch' }

-- Dust and grit take the colour of what was broken.
local function masonryKinds(rec)
  local name = (rec.shape or ''):lower():match('([^/\\]+)$') or ''
  if has(name, { 'brick', 'masonry', 'chimney' }) then return 'BrickDust', 'BrickGrit' end
  return 'StoneDust', 'Grit'
end

local function particlesFor(material, rec, p, speed, settings)
  if M.distance(p) > PUFF_RANGE then return end
  local lo, hi = rec.wmin, rec.wmax
  local dx, dy, dz = extents(rec)
  local cx, cy = (lo.x+hi.x)*.5, (lo.y+hi.y)*.5
  if material == 'collapse' or rec.cat.structure and rec.cat.behavior == 'crumble' and rec.cat.id ~= 'wall' then
    -- Dust bursts from the walls as they give way, billows when the roof comes down and
    -- then lies around the heap for a while.
    local dust, grit = masonryKinds(rec)
    local nodes = dx*dy > 600 and 7 or dx*dy > 60 and 4 or 2
    local seconds = max(.7, min(5, sqrt(dz*.45)))
    puff(grit, p.x, p.y, p.z, .22, settings)
    puff(dust, p.x, p.y, p.z, .5, settings)
    for i = 1, nodes do
      local a = i*2.39996
      local x, y = math.cos(a), math.sin(a)
      puff('Cloud', cx+x*dx*.36, cy+y*dy*.36, lo.z+min(2.5, dz*.45), .45+.12*i, settings)
      puffLater(seconds*(.55+.1*i), rec, 'Cloud', cx-x*dx*.40, cy-y*dy*.40, lo.z+min(.8, dz*.2), .7, settings)
      puffLater(seconds*.8+.1*i, rec, 'Haze', cx+y*dx*.42, cy-x*dy*.42, lo.z+.7, nodes > 2 and 1.3 or .8, settings)
    end
  elseif material == 'timber' then
    puff('Splinter', p.x, p.y, p.z, .22, settings)
    puff('WoodDust', p.x, p.y, p.z, .16, settings)
    local name = (rec.shape or ''):lower()
    if not has(name, { 'palm', 'dead', 'stump' }) then
      puff(has(name, conifers) and 'Needle' or 'Leaf', cx, cy, lo.z+dz*.62, .55, settings)
    end
  elseif material == 'wood' then
    puff('Splinter', p.x, p.y, p.z, .13, settings)
    puff('WoodDust', p.x, p.y, max(lo.z+.2, p.z-.2), .12, settings)
    puff('Dust', p.x, p.y, lo.z+.15, .07, settings)
  elseif material == 'glass' then
    puff('Glint', p.x, p.y, p.z, .16, settings)
  elseif material == 'masonry' then
    local dust, grit = masonryKinds(rec)
    puff(grit, p.x, p.y, p.z, .2, settings)
    puff(dust, p.x, p.y, max(lo.z+.3, p.z), .24, settings)
    if rec.cat.id == 'wall' and max(dx, dy) > 1.5 then
      -- The slabs reach the ground about a second later.
      puffLater(.55, rec, dust, cx, cy, lo.z+.3, .4, settings)
      puffLater(1.0, rec, 'Haze', cx, cy, lo.z+.4, .5, settings)
    end
  elseif material == 'foliage' then
    puff('Leaf', cx, cy, lo.z+dz*.5, .2, settings)
  elseif material == 'metal' then
    if (speed or 0) > 6 then puff('Spark', p.x, p.y, p.z, .05+min(.12, speed*.004), settings) end
    puff('Dust', p.x, p.y, lo.z+.15, .08, settings)
  else
    puff('Dust', p.x, p.y, lo.z+.15, .1, settings)
  end
end

local function guarded(what, ...)
  local ok, err = pcall(...)
  if not ok and not unplayable[what] then
    unplayable[what] = true
    report(what, err)
  end
end

-- An object just gave way. point: where it was struck (optional).
function M.broke(rec, point, speed, settings)
  local lo, hi = rec.wmin, rec.wmax
  local x, y, z = (lo.x+hi.x)*.5, (lo.y+hi.y)*.5, lo.z+min(1.2, (hi.z-lo.z)*.5)
  if point then
    x, y, z = max(lo.x, min(hi.x, point.x)), max(lo.y, min(hi.y, point.y)), max(lo.z, min(hi.z, point.z))
  end
  local p = { x = x, y = y, z = z }
  local material = M.materialOf(rec)
  local dx, dy, dz = extents(rec)
  local size = min(1, .45+.11*max(dx, dy, dz))
  guarded('Break sound', play, material, p, size*(.55+min(.45, (speed or 10)/45)), settings)
  guarded('Break particles', particlesFor, material, rec, p, speed, settings)
end

-- A piece hit the ground. length: size of the piece (m), speed: at its far end (m/s).
function M.landed(material, p, length, speed, settings)
  if length > 3.2 then
    guarded('Landing sound', play, material == 'metal' and 'metal' or 'thud', p, min(1, .22+length*.05)*min(1, .4+speed/14), settings)
    if M.distance(p) < PUFF_RANGE then
      if material == 'metal' then
        guarded('Landing sparks', puff, 'Spark', p.x, p.y, p.z+.1, .06, settings)
        guarded('Landing dust', puff, 'Dust', p.x, p.y, p.z+.1, .12, settings)
      else
        guarded('Landing dust', puff, length > 7 and 'Cloud' or 'Dust', p.x, p.y, p.z+.2, .22, settings)
      end
    end
  elseif speed > 3 and sounds[material] then
    guarded('Landing sound', play, material == 'collapse' and 'masonry' or material, p, .10+min(.25, speed*.02), settings)
  end
end

function M.update(dtReal, dtSim)
  clock, simClock = clock+dtReal, simClock+dtSim
  for i = #sources, 1, -1 do
    -- Keep an idle source for a while so a run of fences does not reload its sound.
    if clock > sources[i].ends+15 then
      deleteSource(sources[i])
      table.remove(sources, i)
    end
  end
  for i = #waiting, 1, -1 do
    local w = waiting[i]
    if simClock >= w.at then
      table.remove(waiting, i)
      if w.rec.broken and w.rec.brokenAt == w.brokenAt then guarded('Break particles', puff, w.kind, w.x, w.y, w.z, w.duration, w.settings) end
    end
  end
  for i = #puffs, 1, -1 do
    if simClock >= puffs[i].ends then
      removePuff(puffs[i])
      table.remove(puffs, i)
    end
  end
end

-- reload: look for the particle definitions and sound files again next time.
function M.clear(reload)
  for _, source in ipairs(sources) do deleteSource(source) end
  for _, p in ipairs(puffs) do removePuff(p) end
  sources, puffs, waiting, lastPlayed = {}, {}, {}, {}
  if reload then particlesReady, unplayable = nil, {} end
end

function M.counts() return #sources, #puffs end

return M
