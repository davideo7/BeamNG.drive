-- Lightning around active storms: a short bolt, a flash of light, and thunder that arrives with the speed of sound.
-- One light and one sound source are made once and used again. A flash is a single pulse that fades out, never a
-- strobe, and two of them are at least MIN_GAP seconds apart.
local M = {}
local chase = require('ge/extensions/tornadoPursuit/chase')
local MIN_GAP, MAX_GAP = 7, 20
local FLASH, BOLT = .38, .22          -- s, how long the light and the bolt last
local PEAK = 2.2e9                    -- lumens: about 2000 lux on the ground 300 m away
local SEGMENTS = 14
local SOUND = '/art/tornadoPursuit/thunder.ogg'
local untilNext, flash, thunder = 4, nil, {}
local light, source, failed = nil, nil, {}

-- An engine call that does not work here is left out from then on; the rest goes on.
local function try(what, fn)
  if failed[what] then return end
  local ok, result = pcall(fn)
  if ok then return result end
  failed[what] = true
  log('W', 'tornadoPursuit', 'Lightning without '..what..': '..tostring(result))
end

local function lightObject()
  if light and scenetree.findObjectById(light.id) then return light.object end
  light = try('light', function()
    local object = createObject('PointLight')
    object:setField('canSave', 0, '0')
    object:setField('radius', 0, '1100')
    object:setField('color', 0, '0.78 0.86 1 1')
    object:setField('castShadows', 0, '0')
    object:setField('intensityUnit', 0, 'lm')
    object:setField('intensity', 0, '0')
    object:setField('isEnabled', 0, '0')
    object:registerObject('tpStormLightning')
    if scenetree.MissionGroup then scenetree.MissionGroup:addObject(object) end
    return {object=object, id=object:getId()}
  end)
  return light and light.object
end

local function setLight(level)
  if level > 0 and not lightObject() or not light then return end
  try('light', function()
    local object = scenetree.findObjectById(light.id)
    if not object then return end
    object:setField('intensity', 0, string.format('%.0f', PEAK*level))
    object:setField('isEnabled', 0, level > 0 and '1' or '0')
    if object.postApply then object:postApply() end
  end)
end

local function strike(storm, players, volume)
  local radius = storm.settings.diameter*.5
  local bearing, distance = math.random()*math.pi*2, radius+120+math.random()*450
  local x, y = storm.pos.x+math.cos(bearing)*distance, storm.pos.y+math.sin(bearing)*distance
  local ground = chase.ground(x, y, storm.pos.z)
  local top = storm.pos.z+math.min(560, math.max(280, 235+radius*2.1))
  local points = {}
  for i = 0, SEGMENTS do
    local u = i/SEGMENTS
    -- widest wander in the middle, and the end where it was aimed
    local reach = 34*math.sin(math.pi*math.min(1, u*1.05+.03))
    points[i+1] = vec3(x+(math.random()-.5)*reach, y+(math.random()-.5)*reach, top+(ground-top)*u)
  end
  local fork = {}
  local from = points[math.random(4, 8)]
  local dx, dy = (math.random()-.5)*60, (math.random()-.5)*60
  fork[1] = from
  for i = 1, 4 do
    fork[i+1] = vec3(from.x+dx*i*.5+(math.random()-.5)*12, from.y+dy*i*.5+(math.random()-.5)*12, from.z-i*16)
  end
  flash = {age=0, bolts={points, fork}}
  if lightObject() then
    try('light', function() light.object:setPosition(vec3(x, y, ground+(top-ground)*.45)) end)
  end
  local nearest = math.huge
  for _, player in ipairs(players) do
    local px, py = player.pos.x-x, player.pos.y-y
    nearest = math.min(nearest, math.sqrt(px*px+py*py))
  end
  if nearest < 2500 and volume > .01 then
    thunder[#thunder+1] = {wait=nearest/343, volume=volume*math.max(.12, 1-nearest/2500)}
  end
end

local function play(volume)
  try('thunder', function()
    if not source then
      local id = Engine.Audio.createSource('AudioGui', SOUND)
      source = id and id ~= 0 and id or nil
    end
    local object = source and scenetree.findObjectById(source)
    if not object then source = nil return end
    object:setVolume(volume)
    object:stop(0)
    object:play(0)
  end)
end

local function drawBolt(points, width, color)
  for i = 1, #points-1 do
    if not failed['a thick bolt'] then
      try('a thick bolt', function() debugDrawer:drawCylinder(points[i], points[i+1], width, color) end)
    else
      try('a bolt', function() debugDrawer:drawLine(points[i], points[i+1], color) end)
    end
  end
end

function M.update(storms, players, settings, dt)
  for i = #thunder, 1, -1 do
    local t = thunder[i]
    t.wait = t.wait-dt
    if t.wait <= 0 then play(t.volume); table.remove(thunder, i) end
  end
  if flash then
    flash.age = flash.age+dt
    local left = 1-flash.age/FLASH
    setLight(math.max(0, left)^2)
    if flash.age < BOLT then
      local color = ColorF(.86, .92, 1, 1-flash.age/BOLT*.7)
      drawBolt(flash.bolts[1], 1.1, color)
      drawBolt(flash.bolts[2], .5, color)
    end
    if left <= 0 then flash = nil end
  end
  if not settings.lightning then return end
  untilNext = untilNext-dt
  if untilNext > 0 or #storms == 0 then return end
  untilNext = MIN_GAP+math.random()*(MAX_GAP-MIN_GAP)
  strike(storms[math.random(#storms)], players, settings.roarVolume)
end

function M.clear()
  if light and scenetree.findObjectById(light.id) then light.object:delete() end
  if source then pcall(function() Engine.Audio.deleteSource(source) end) end
  light, source, flash, thunder, untilNext, failed = nil, nil, nil, {}, 4, {}
end

return M
