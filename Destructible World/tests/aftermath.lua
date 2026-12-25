-- What happens after something breaks: falling pieces, cleanup, repair, settings,
-- sounds and particles. Run from the Destructible World folder with
-- luajit tests/aftermath.lua.
local S = dofile('tests/sim.lua')
local failures = 0
local function check(ok, msg)
  print((ok and '  pass  ' or '  FAIL  ')..msg)
  if not ok then failures = failures+1 end
end

-------------------------------------------------------------------- engine additions
local json, files = {}, {}
function jsonReadFile(path)
  if json[path] or not path:find('^/art/') then return json[path] end
  local f = assert(io.open('mod'..path)); local text = f:read('*a'); f:close()
  return loadstring('return '..text:gsub('%[', '{'):gsub('%]', '}'):gsub('("[%w_]+")%s*:', '[%1]='))()
end
function jsonWriteFile(path, data) files[path] = data; files.writes = (files.writes or 0)+1 return true end
local materialLoads = 0
function loadJsonMaterialsFile() materialLoads = materialLoads+1 end

-- Ground with an optional slope, in degrees along +x and +y.
local gradX, gradY = 0, 0
local function groundAt(x, y) return S.ground+gradX*x+gradY*y end
function be:getSurfaceHeightBelow(p)
  local z = groundAt(p.x, p.y)
  return z <= p.z and z or -1e20
end
core_terrain = { getTerrainHeight = function(p) return groundAt(p.x, p.y) end }
local function slope(x, y) gradX, gradY = math.tan(math.rad(x or 0)), math.tan(math.rad(y or 0)) end

-- Copies get the box of the object they show, art pieces a box of their own.
local art = setmetatable({}, { __index = function(t, name)
  local f = io.open('mod/art/destructibleWorld/'..name..'.dae')
  if not f then t[name] = false return false end
  local text = f:read('*a'); f:close()
  local box, i = { 1e9, 1e9, 1e9, -1e9, -1e9, -1e9 }, 0
  for v in text:match('<float_array id="posA?"[^>]*>([^<]+)<'):gmatch('%S+') do
    v = tonumber(v)
    box[i%3+1], box[i%3+4], i = math.min(box[i%3+1], v), math.max(box[i%3+4], v), i+1
  end
  t[name] = box
  return box
end })
local createPlain, named = createObject, {}
function createObject(class)
  local o = createPlain(class)
  local set = o.setField
  function o:setField(name, i, value)
    set(self, name, i, value)
    if name ~= 'shapeName' then return end
    local box = art[value:match('([^/]+)%.dae$') or '']
    if box then self.lo, self.hi = S.vec(box[1], box[2], box[3]), S.vec(box[4], box[5], box[6]) end
    for _, src in ipairs(S.statics) do if src.fields.shapeName == value then self.lo, self.hi = src.lo, src.hi end end
    for _, t in ipairs(S.items) do
      if t:getData().fields.shapeFile == value then
        local b = t:getWorldBox()
        self.lo, self.hi = b.minExtents-t.pos, b.maxExtents-t.pos
      end
    end
  end
  function o:registerObject(name) self.registered = true; self.object = name; if name and name ~= '' then named[name] = self end end
  function o:getId() return self.id end
  function o:setEmitterDataBlock(d) self.emitterData = d end
  local delete = o.delete
  function o:delete() delete(self); if self.object then named[self.object] = nil end end
  return o
end
function scenetree.findObject(name) return named[name] end

-- Audio: a source is an object with a volume that plays for as long as it exists.
local audio, played = {}, {}
local failAudio = false
Engine.Audio.createSource = function(channel, file)
  if failAudio then error('no audio device') end
  assert(channel == 'AudioGui')
  local f = io.open('mod'..file); assert(f, 'missing sound '..file); f:close()
  local s = { id = 9000+#played+math.random(1e6), file = file }
  function s:setVolume(v) assert(v == v and v >= 0 and v <= 1); self.volume = v end
  function s:stop() end
  function s:play() played[#played+1] = { file = self.file:match('([^/]+)_%d%.ogg$'), volume = self.volume } end
  audio[s.id] = s
  return s.id
end
Engine.Audio.deleteSource = function(id) audio[id] = nil end
function scenetree.findObjectById(id)
  if audio[id] then return audio[id] end
  for _, o in ipairs(S.created) do if o.id == id and not o.deleted then return o end end
end
local function count(t) local n = 0 for _ in pairs(t) do n = n+1 end return n end

local breakup -- functions of breakup.lua, to let them fail
local plainRequire = require
function require(name)
  local result = plainRequire(name)
  if not name:find('destructibleWorld/breakup$') then return result end
  return function(DW) result(DW); breakup = DW.breakup end
end
local mod = S.load(arg[1])
require = plainRequire
local settings = mod._test.settings
local defaultValue = {}
for k, v in pairs(settings()) do defaultValue[k] = v end
local editor_ = { isEditorActive = function() return false end }
editor = editor_

local function scene(name)
  print(name)
  slope(0, 0)
  editor_.isEditorActive = function() return false end
  S.reset()
  for k, v in pairs(defaultValue) do mod.setSetting(k, v) end
  played, failAudio = {}, false
end
local function run(name, body)
  scene(name)
  local ok, err = pcall(body)
  if not ok then check(false, 'runs without an error: '..tostring(err)) end
end
local function shapeOf(o) return (o.fields.shapeName or ''):match('([^/]+)$') or '' end
local function alive(pattern)
  local out = {}
  for _, o in ipairs(S.created) do if o.fields.class == 'TSStatic' and not o.deleted and shapeOf(o):find(pattern) then out[#out+1] = o end end
  return out
end
-- Height of the lowest and highest corner above the ground beneath each, and how far the piece stands up.
local function posture(o)
  local lo, hi = 1e9, -1e9
  for i = 0, 7 do
    local p = o.pos+o.X*((i%2 == 0 and o.lo.x or o.hi.x)*o.scale.x)+o.Y*((math.floor(i/2)%2 == 0 and o.lo.y or o.hi.y)*o.scale.y)
      +o.Z*((i < 4 and o.lo.z or o.hi.z)*o.scale.z)
    local h = p.z-groundAt(p.x, p.y)
    lo, hi = math.min(lo, h), math.max(hi, h)
  end
  return lo, hi
end
local function hit(kind, kmh, heading, gap, seconds, fps, x, y)
  local v = S.vehicle(kind)
  S.aim(v, kmh, gap or 8, heading, x, y)
  S.run(seconds or 2, fps)
  return v
end
-- Break one object without anything else in the way.
local function strike(o, x, y, speed)
  mod._test.breakStatic(o, S.vec(x, y, 0), speed or 14, nil, 1)
end

-------------------------------------------------------------------- pieces come to rest
local rates = { 5, 20, 60, 144 }
for _, fps in ipairs(rates) do
  run(string.format('pieces lie on the ground: %d fps', fps), function()
    local pieces = {
      { 'sign_yield.dae', .8, .1, 2.6 }, { 'trash_bin_a.dae', .6, .6, 1.1 }, { 'crate_small.dae', 1, 1, 1 },
      { 'wood_picket_fence.dae', 3, .1, 1.1 }, { 'utility_pole_wood.dae', .35, .35, 9 }, { 'concrete_wall_panel.dae', 4, .3, 2.5 },
      { 'bush_small.dae', .9, .9, .8 }, { 'bush_tiny.dae', .5, .5, .4 } }
    for i, p in ipairs(pieces) do p.o = S.static(p[1], i*30, 0, p[2], p[3], p[4], 20) end
    S.start()
    for _, p in ipairs(pieces) do strike(p.o, 0, 1) end
    S.run(9, fps)
    for _, p in ipairs(pieces) do
      local d = alive('^'..p[1]:gsub('%.', '%%.')..'$')[1]
      if not S.broken(p.o) or not d then check(false, p[1]..' broke and left a piece')
      else
        local lo, hi = posture(d)
        local thin = math.min(p[2], p[3])
        local bush = p[1]:find('bush')
        local flatEnough = bush and hi < .4*p[4] or p[4] < 1.3*thin or hi < math.max(thin, .1)+.12+p[4]*.02
        check(lo > -.05 and lo < .05 and flatEnough, string.format('%s rests from %.2f to %.2f m', p[1], lo, hi))
      end
    end
    local moving = 0
    for _, d in ipairs(mod._test.state().debris) do if not d.settled then moving = moving+1 end end
    check(moving == 0, 'everything has come to rest')
  end)
end

for _, s in ipairs({ { 15, 0 }, { -15, 0 }, { 0, 15 }, { 12, -12 } }) do
  run(string.format('pieces follow a slope of %d and %d degrees', s[1], s[2]), function()
    slope(s[1], s[2])
    local list = { S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9), S.static('sign_yield.dae', 40, 0, .8, .1, 2.6),
      S.static('concrete_wall_panel.dae', 80, 0, 4, .3, 2.5) }
    for _, o in ipairs(list) do o.pos.z = groundAt(o.pos.x, o.pos.y) end
    S.start()
    for _, o in ipairs(list) do strike(o, .8, .6) end
    S.run(8)
    for _, o in ipairs(list) do
      local d = alive(shapeOf(o))[1]
      local lo, hi = posture(d)
      check(lo > -.12 and hi < .75, string.format('%s rests from %.2f to %.2f m above the slope', shapeOf(o), lo, hi))
    end
  end)
end

run('snapped tree on a slope', function()
  slope(0, 14)
  local t = S.tree('pine_small.dae', 0, 0, 9); S.start()
  hit(S.pickup, 80, 90, 10, 8)
  check(S.broken(t), 'trunk snapped')
  local crown, stump = alive('pine_small')[1], alive('fracturedStump')[1]
  check(crown and stump, 'crown and stump')
  -- The trunk of the crown runs along its z axis from the broken end.
  local foot, top = crown.pos+crown.Z*2, crown.pos+crown.Z*8
  local a, b = foot.z-groundAt(foot.x, foot.y), top.z-groundAt(top.x, top.y)
  check(math.abs(a-b) < .35 and a > -.1 and a < 1, string.format('trunk lies along the slope (%.2f and %.2f m above it)', a, b))
end)

run('objects that reach below ground', function()
  local pole = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9, 0, { { 0, 0, -1.5, .35, .35, 10.5 } })
  local wall = S.static('concrete_wall_panel.dae', 40, 0, 0, 0, 0, 0, { { 0, 0, -.8, 4, .3, 3.3 } })
  local sign = S.static('sign_yield.dae', 80, 0, 0, 0, 0, 0, { { 0, 0, -.6, .8, .1, 3.2 } })
  S.start()
  for _, o in ipairs({ pole, wall, sign }) do strike(o, 0, 1) end
  S.run(8)
  for _, o in ipairs({ pole, wall, sign }) do
    local lo, hi = posture(alive(shapeOf(o))[1])
    check(lo > -.12 and hi < .6, string.format('%s ends up on the surface (%.2f to %.2f m)', shapeOf(o), lo, hi))
  end
end)

run('low, deep wall', function()
  local wall = S.static('concrete_wall_low.dae', 0, 0, 3, 1, .6); S.start()
  strike(wall, 0, 1)
  S.run(6)
  local lo, hi = posture(alive('concrete_wall')[1])
  check(hi < .65 and lo > -.05, string.format('slides instead of standing on edge (%.2f to %.2f m)', lo, hi))
end)

run('panel struck along its length', function()
  local wall = S.static('concrete_wall_panel.dae', 0, 0, 4, .3, 2.5); S.start()
  strike(wall, .966, .259)
  S.run(6)
  local lo, hi = posture(alive('concrete_wall')[1])
  check(S.broken(wall) and hi < .5, string.format('falls on its face (%.2f to %.2f m)', lo, hi))
end)

for _, heading in ipairs({ 0, 45, 90, 180, 270 }) do
  run(string.format('poles with arms fall towards %d degrees', heading), function()
    local mast = S.static('traffic_light_mast.dae', 0, 0, 0, 0, 0, 0, S.streetlight(6.5, 8))
    local lamp = S.static('street_light_a.dae', 60, 0, 0, 0, 0, 0, S.streetlight(7, .8))
    S.start()
    local a = math.rad(heading)
    strike(mast, math.cos(a), math.sin(a)); strike(lamp, math.cos(a), math.sin(a))
    S.run(7)
    for _, o in ipairs({ mast, lamp }) do
      local d = alive(shapeOf(o))[1]
      local base = (d.pos-(o == lamp and S.vec(60, 0, 0) or S.vec())):length()
      -- Follow the post and the arm themselves: the box around both is mostly empty.
      local lo, hi = 1e9, 0
      for _, p in ipairs(o.parts) do
        for _, u in ipairs({ -1, 1 }) do for _, w in ipairs({ 0, 1 }) do
          local q = d.pos+d.X*(p[1]+u*p[4]*.5)+d.Y*p[2]+d.Z*(p[3]+w*p[6])
          lo, hi = math.min(lo, q.z), math.max(hi, q.z)
        end end
      end
      check(base < .6 and lo > -.25 and hi < 1.7, string.format('%s from %.2f to %.2f m, foot moved %.2f m', shapeOf(o), lo, hi, base))
    end
  end)
end

run('flung sign beside a building', function()
  local sign = S.static('sign_yield.dae', 0, 0, .8, .1, 2.6)
  S.static('unnamed_block.dae', 0, 8, 20, 6, 9); S.start()
  strike(sign, 0, 1, 28)
  S.run(5)
  local d = alive('sign_yield')[1]
  check(d and d.pos.y < 5.4, string.format('stays outside (y = %.1f, wall at 5)', d and d.pos.y or 0/0))
end)

run('straight down onto a pole', function()
  local o = S.static('utility_pole_wood.dae', 0, 0, .35, .35, 9); S.start()
  strike(o, 0, 0)
  S.run(6)
  local lo, hi = posture(alive('utility_pole')[1])
  check(lo > -.05 and hi < .6, string.format('falls over in some direction (%.2f to %.2f m)', lo, hi))
end)

-------------------------------------------------------------------- level change
run('new level', function()
  local g = S.static('window_standalone.dae', 0, 0, 1.4, .1, 1.2); S.start()
  hit(S.car, 50)
  local before = materialLoads
  check(S.broken(g) and before > 0, 'fragment materials loaded')
  mod.onClientEndMission()
  mod.onClientPostStartMission()
  g.fields.collisionType, g.hidden, g.pos = 'Collision Mesh', false, S.vec(0, 0, 0)
  S.vehicles = {}
  S.start()
  hit(S.car, 50)
  check(S.broken(g) and materialLoads > before, 'and loaded again on the next level')
  local left = 0
  for _, s in pairs(audio) do left = left+1 end
  mod.onClientEndMission()
  check(count(audio) == 0, 'no sound sources survive the level')
  mod.onClientPostStartMission()
end)

-------------------------------------------------------------------- repair
local function solid(o)
  for _, c in ipairs(S.colliders) do if c.src == o or c.src.tree == o then return true end end
  return false
end
run('repair while a car stands where the wall was', function()
  local wall = S.static('garden_wall_panel.dae', 0, 0, 4, .3, 2.2)
  local tree = S.tree('pine_small.dae', 12, 0, 8)
  local far = S.static('wood_picket_fence.dae', 60, 0, 0, 0, 0, 0, S.picket(3))
  S.start()
  hit(S.semi, 90, 90, 12, 1.5)
  hit(S.semi, 90, 90, 12, 1.5, 60, 12)
  hit(S.car, 90, 90, 12, 1.5, 60, 60)
  check(S.broken(wall) and S.broken(tree) and S.broken(far), 'all three broken')
  S.vehicles = {}
  local a, b = S.vehicle(S.car), S.vehicle(S.car)
  S.aim(a, 0, 0, 90); a.pos = S.vec(0, 0, 0); a.parked = true
  S.aim(b, 0, 0, 90, 12); b.pos = S.vec(12, 1.5, 0); b.parked = true
  S.run(.5)
  mod.resetWorld()
  check(not solid(wall) and not solid(tree), 'nothing solid appears inside the cars')
  check(solid(far) and far.pos.z == 0 and not far.hidden, 'the clear fence is back')
  check(not wall.hidden and wall.pos.z == 0 and wall.Z.z > .99, 'the wall is visible again')
  S.run(3)
  check(not solid(wall) and not solid(tree), 'still not solid with the cars in place')
  a.pos = S.vec(0, -30, 0)
  S.run(1)
  check(solid(wall) and wall.fields.collisionType == 'Collision Mesh', 'wall turns solid once clear')
  check(not solid(tree), 'the tree waits for its own car')
  b.pos = S.vec(12, -30, 0)
  S.run(1)
  check(solid(tree) and not tree.removed and #alive('pine_small') == 0, 'tree is back without a leftover copy')
  a.parked = false
  S.vehicles = {}
  hit(S.semi, 90, 90, 12, 1.5)
  check(S.broken(wall), 'the repaired wall can break again')
end)
run('repair cannot be lost by a re-scan', function()
  local wall = S.static('garden_wall_panel.dae', 0, 0, 4, .3, 2.2); S.start()
  hit(S.semi, 90, 90, 12, 1.5)
  S.vehicles = {}
  local a = S.vehicle(S.car); S.aim(a, 0, 0, 90); a.pos = S.vec(0, 0, 0); a.parked = true
  mod.reindex()
  S.run(1)
  check(not solid(wall) and not wall.hidden, 'waits for the car')
  a.pos = S.vec(0, -30, 0)
  S.run(1)
  check(solid(wall), 'then turns solid')
  S.vehicles = {}
  hit(S.semi, 90, 90, 12, 1.5)
  check(S.broken(wall), 'and is known to the mod again')
end)
run('opening the editor restores everything at once', function()
  local wall = S.static('garden_wall_panel.dae', 0, 0, 4, .3, 2.2)
  local tree = S.tree('pine_small.dae', 12, 0, 8); S.start()
  hit(S.semi, 90, 90, 12, 1.5)
  hit(S.semi, 90, 90, 12, 1.5, 60, 12)
  S.vehicles = {}
  for _, x in ipairs({ 0, 12 }) do local a = S.vehicle(S.car); S.aim(a, 0, 0, 90); a.pos = S.vec(x, 0, 0); a.parked = true end
  mod.resetWorld()
  editor_.isEditorActive = function() return true end
  S.run(.1)
  check(solid(wall) and solid(tree) and not wall.hidden and wall.pos.z == 0, 'even with cars in the way')
  check(#alive('.') == 0, 'and no pieces are left to be saved')
end)
run('repair a leaning pole with the car against it', function()
  local o = S.static('lamp_post.dae', 0, 0, .25, .25, 6); S.start()
  local v = S.vehicle(S.car)
  for _ = 1, 12 do
    if o.Z.z < .9995 then break end
    S.aim(v, 18, 5); S.run(2)
  end
  check(o.Z.z < .9995 and not S.broken(o), 'it leans')
  mod.resetWorld()
  local held = o.Z.z < .9995
  v.pos.y = -30
  S.run(1)
  check(held and o.Z.z > .99999, 'it straightens after the car has gone')
end)

-------------------------------------------------------------------- settings
run('unusable settings', function()
  mod.setSetting('toughness', 0/0)
  check(settings().toughness == 1, 'NaN is ignored')
  mod.setSetting('toughness', 'strong')
  check(settings().toughness == 1, 'text is ignored')
  mod.setSetting('toughness', -3)
  check(settings().toughness > 0, 'a negative strength cannot make everything collapse')
  mod.setSetting('debrisLifetime', nil)
  check(settings().debrisLifetime == 180, 'nil is ignored')
  mod.setSetting('categoryOverrides', { fence = { energy = 'x', energyScale = 0/0 }, tree = 5, sign = { energyScale = 2 } })
  local o = settings().categoryOverrides
  check(type(o) == 'table' and o.fence and o.fence.energy == nil and o.fence.energyScale == nil and o.tree == nil and o.sign.energyScale == 2, 'overrides are filtered')
  local f = S.static('wood_picket_fence.dae', 0, 0, 0, 0, 0, 0, S.picket(3)); S.start()
  hit(S.car, 60)
  check(S.broken(f), 'and things still break')
  mod.setSetting('toughness', 2)
  check(settings().toughness == 2, 'good values are accepted')
  mod.setSetting('categoryOverrides', {})
end)
run('damaged settings file', function()
  json['settings/destructibleWorld.json'] = { toughness = 0/0, maxDebris = 1e9, enabled = 'yes', lookahead = -4, vehicleScaling = 1.5, soundVolume = 7,
    categoryOverrides = { pole = { energy = -5 } }, unknown = 3 }
  mod.onExtensionLoaded()
  local s = settings()
  check(s.toughness == 1 and s.enabled == true and s.lookahead > 0 and s.maxDebris < 1e5 and s.unknown == nil, 'falls back to sane values')
  check(s.vehicleScaling == 1.5 and s.soundVolume == 1, 'keeps or limits the rest')
  json['settings/destructibleWorld.json'] = nil
end)

local toggles, slides, buttons, failWidget = {}, {}, {}, false
local depth = 0
local im = { Begin = function() depth = depth+1 return true end, End = function() depth = depth-1 end, Separator = function() end, SameLine = function() end,
  Text = function() end, BoolPtr = function(v) return { [0] = v } end, FloatPtr = function(v) return { [0] = v } end,
  Checkbox = function(label, p) if failWidget then error('widget') end; if toggles[label] ~= nil then p[0] = toggles[label]; toggles[label] = nil return true end end,
  SliderFloat = function(label, p) if slides[label] then p[0] = slides[label]; slides[label] = nil return true end end,
  Button = function(label) if buttons[label] then buttons[label] = nil return true end end }
ui_imgui = im
run('settings window', function()
  S.start()
  mod.toggleWindow()
  slides['Toughness'] = 3
  S.run(.05)
  check(settings().toughness == 3, 'slider works')
  files['settings/destructibleWorld.json'], files.writes = nil, 0
  slides['Toughness'] = 2.5
  S.run(2)
  local saved = files['settings/destructibleWorld.json']
  check(saved and saved.toughness == 2.5 and files.writes == 1, 'saved once while the window is still open')
  buttons['Reset settings'] = true
  S.run(1)
  check(settings().toughness == 1, 'reset')
  toggles['Dust and splinter effects'], slides['Break sound volume (0 = off)'] = false, .25
  S.run(1)
  check(settings().particleEffects == false and settings().soundVolume == .25, 'effects can be turned down')
  failWidget = true
  S.run(.1)
  check(depth == 0, 'a failing widget does not leave the window open')
  failWidget = false
end)
ui_imgui = nil

-------------------------------------------------------------------- cleanup
run('fragments near the player do not blink out', function()
  local f = S.static('wood_picket_fence.dae', 0, 0, 0, 0, 0, 0, S.picket(3)); S.start()
  local v = hit(S.car, 60, 90, 8, .8)
  v.parked = true
  local seen, last = #alive('splinter'), {}
  for _, o in ipairs(alive('splinter')) do last[o] = o end
  local buried = 0
  S.run(8, 60, function() for o in pairs(last) do if o.deleted then
    local _, hi = posture(o); last[o] = nil; if hi < .02 then buried = buried+1 end end end end)
  check(seen > 0 and #alive('splinter') == 0 and buried == seen, string.format('%d of %d sank out of sight first', buried, seen))
end)
run('debris lifetime', function()
  mod.setSetting('debrisLifetime', 10)
  local t = S.tree('pine_small.dae', 0, 0, 8); S.start()
  local v = hit(S.pickup, 80, 90, 10, 4)
  v.pos = S.vec(40, 0, 0); v.vel = S.vec(); v.parked = true
  S.run(4)
  local promoted = 0
  for _, d in ipairs(mod._test.state().debris) do if d.solid then promoted = promoted+1 end end
  check(promoted == 2, 'stump and crown turned solid')
  -- Driving past at speed: no collision rebuild just to clean up.
  v.vel = S.vec(0, 20, 0)
  local reloads, together = S.reloads, true
  S.run(12, 60, function() together = together and (#alive('fracturedStump') > 0) == (#alive('pine_small') > 0) end)
  check(S.reloads == reloads and #alive('pine_small') == 1, 'cleanup waits while the player is driving')
  v.vel = S.vec()
  S.run(5, 60, function() together = together and (#alive('fracturedStump') > 0) == (#alive('pine_small') > 0) end)
  check(#alive('pine_small') == 0 and #alive('fracturedStump') == 0 and S.reloads == reloads+1, 'then takes both away with one rebuild')
end)
run('wind picks debris up again', function()
  local o = S.static('sign_yield.dae', 0, 0, .8, .1, 2.6); S.start()
  strike(o, 0, 1); S.run(6)
  local d = alive('sign_yield')[1]
  local top = 0
  for _ = 1, 8 do
    mod.applyWind({ { x = 0, y = 0, z = 0, radius = 30 } }, function() return { x = 15, y = 5, z = 40 } end, .35)
    S.run(.35, 60, function() top = math.max(top, d.pos.z) end)
  end
  mod.clearWind()
  S.run(8)
  local lo, hi = posture(d)
  check(top > 3 and lo > -.05 and hi < .2, string.format('rose to %.1f m and lies flat again (%.2f to %.2f m)', top, lo, hi))
end)
run('recovering onto a fallen trunk', function()
  local t = S.tree('pine_small.dae', 0, 0, 8); S.start()
  local v = hit(S.pickup, 80, 90, 10, 4)
  v.vel, v.parked = S.vec(), true
  v.pos = S.vec(40, 0, 0)
  S.run(4)
  local crown = alive('pine_small')[1]
  check(crown.fields.collisionType ~= 'None', 'crown is solid')
  v.pos = S.vec(crown.pos.x, crown.pos.y+2, 0)
  mod.onVehicleResetted(v.id)
  S.run(.05)
  check(crown.fields.collisionType == 'None', 'it lets go of the car')
  v.pos = S.vec(40, 0, 0)
  S.run(3)
  check(crown.fields.collisionType ~= 'None', 'and turns solid again afterwards')
end)
run('debris cap', function()
  mod.setSetting('maxDebris', 12)
  local signs = {}
  for i = 1, 30 do signs[i] = S.static('sign_'..i..'x.dae', (i-1)*12, 0, .8, .1, 2.6) end
  S.start()
  local v = S.vehicle(S.car); v.pos = S.vec(0, 6, 0); v.parked = true
  local most = 0
  for _, o in ipairs(signs) do strike(o, 0, 1); S.run(1); most = math.max(most, #mod._test.state().debris) end
  S.run(6)
  check(#mod._test.state().debris <= 12, #mod._test.state().debris..' pieces kept of 30')
  check(#alive('^sign_1x') == 1 and #alive('^sign_2x') == 1 and #alive('^sign_30x') == 1, 'the ones beside the player and the newest are kept')
end)

-------------------------------------------------------------------- collapse
run('house collapse', function()
  local o = S.static('house_01.dae', 0, 0, 10, 10, 6); S.start()
  local v = hit(S.semi, 80, 90, 20, 1.1)
  check(S.broken(o), 'semi demolishes it')
  local puffs = 0
  for _, c in ipairs(S.created) do if c.fields.class == 'ParticleEmitterNode' then puffs = puffs+1 end end
  check(puffs >= 4, puffs..' dust emitters')
  local heard = false
  for _, p in ipairs(played) do heard = heard or p.file == 'collapse' end
  check(heard, 'collapse is heard')
  S.run(6)
  local pile = alive('^rubbleHeap')[1]
  check(pile, 'a heap of rubble replaces the building')
  if pile then
    local lo, hi = posture(pile)
    check(lo > -.35 and lo < .02 and hi > .4 and hi < 1.8, string.format('heap is %.2f m high', hi))
  end
  local n = 0
  for _, c in ipairs(S.created) do if c.fields.class == 'ParticleEmitterNode' and not c.deleted then n = n+1 end end
  check(n == 0, 'dust emitters are gone')
  mod.resetWorld()
  check(#alive('.') == 0 and solid(o), 'repair clears the rubble')
end)

-------------------------------------------------------------------- sounds and particles
run('sounds by material', function()
  local expect = { ['wood_picket_fence.dae'] = 'wood', ['sign_yield.dae'] = 'metal', ['window_standalone.dae'] = 'glass', ['bush_small.dae'] = 'foliage',
    ['garden_wall_panel.dae'] = 'masonry', ['traffic_cone.dae'] = 'thump', ['lamp_post.dae'] = 'metal', ['utility_pole_wood.dae'] = 'wood' }
  for shape, sound in pairs(expect) do
    S.reset(); played = {}
    local o = S.static(shape, 0, 0, 1, .2, 2); S.start()
    mod.setSetting('toughness', .3)
    hit(S.pickup, 70, 90, 8, 1.2)
    check(S.broken(o) and played[1] and played[1].file == sound, string.format('%s: %s', shape, played[1] and played[1].file or 'silent'))
  end
end)
run('sound is limited and fades with distance', function()
  mod.setSetting('toughness', .05)
  local fences = {}
  for i = 1, 40 do fences[i] = S.static('wood_picket_fence.dae', i*3.2, 0, 0, 0, 0, 0, S.picket(3)) end
  S.start()
  local v = S.vehicle(S.car); v.pos = S.vec(0, 5, 0); v.parked = true
  local most = 0
  for _ = 1, 40 do
    mod.applyWind({ { x = 60, y = 0, z = 0, radius = 60 } }, function() return { x = 0, y = 60, z = 0 } end, .35)
    S.run(.35, 60, function() most = math.max(most, count(audio)) end)
  end
  check(#mod._test.state().broken == 40 and most > 0 and most <= 6, 'at most '..most..' sources for 40 fences')
  local n = #played
  S.run(25)
  check(count(audio) == 0, 'sources are deleted afterwards')
  local function volume(distance)
    S.reset(); played = {}
    mod.setSetting('toughness', .3)
    local o = S.static('sign_yield.dae', 0, 0, .8, .1, 2.6); S.start()
    local listener = S.vehicle(S.car); listener.pos = S.vec(distance, 0, 0); listener.parked = true
    local other = S.vehicle(S.car); S.aim(other, 60, 6); S.run(1)
    return played[1] and played[1].volume or 0
  end
  local near, mid, far = volume(8), volume(80), volume(400)
  check(near > mid and mid > 0 and far == 0, string.format('volume %.2f at 8 m, %.2f at 80 m, silent at 400 m', near, mid))
  played = {}
  mod.setSetting('soundVolume', 0); mod.setSetting('particleEffects', false)
  S.reset()
  local o = S.static('sign_yield.dae', 0, 0, .8, .1, 2.6); S.start()
  hit(S.car, 60)
  local nodes = 0
  for _, c in ipairs(S.created) do if c.fields.class == 'ParticleEmitterNode' then nodes = nodes+1 end end
  check(S.broken(o) and #played == 0 and nodes == 0, 'both can be switched off')
end)
run('missing audio and particle support', function()
  failAudio = true
  local old = createObject
  createObject = function(class) if class:find('Particle') then error('no such class') end return old(class) end
  local list = {}
  for i = 0, 3 do list[i+1] = S.static('wood_picket_fence.dae', 0, i*4, 0, 0, 0, 0, S.picket(3)) end
  mod.reindex(); S.start()
  local ok = pcall(hit, S.pickup, 90, 90, 12, 3)
  createObject = old
  check(ok and S.broken(list[1]) and S.broken(list[4]) and #alive('wood_picket') >= 4, 'objects break as before')
end)

-------------------------------------------------------------------- collision rebuilds
run('settled debris shares collision rebuilds', function()
  local real, clock = be.reloadStaticCollision, 0
  os.clockhp = function() return clock end
  function be:reloadStaticCollision(...) clock = clock+.1 return real(self, ...) end -- a big map
  mod.setSetting('toughness', .02)
  local trees = {}
  for i = 1, 8 do trees[i] = S.tree('pine_small.dae', i*9, 0, 7+i%3) end
  S.start()
  local v = S.vehicle(S.pickup)
  for i = 1, 8 do S.aim(v, 90, 12, 90, i*9); S.run(1.1) end
  v.pos = S.vec(40, 60, 0); v.parked = true
  S.run(20)
  local broke, promoted = 0, 0
  for _, t in ipairs(trees) do if S.broken(t) then broke = broke+1 end end
  for _, d in ipairs(mod._test.state().debris) do if d.solid then promoted = promoted+1 end end
  check(broke == 8 and promoted == 16, broke..' trees broken, '..promoted..' pieces turned solid')
  check(S.reloads <= broke+3, string.format('%d rebuilds for %d breaks', S.reloads, broke))
  be.reloadStaticCollision, os.clockhp = real, nil
end)

-------------------------------------------------------------------- how things come apart
-- Loose pieces are only made with a player close by.
local function spectate() local v = S.vehicle(S.car); v.pos = S.vec(15, -14, 0); v.parked = true; S.start() end
local function debris(test)
  local out = {}
  for _, d in ipairs(mod._test.state().debris) do if not d.dead and (not test or test(d)) then out[#out+1] = d end end
  return out
end
local function loose(kind) return debris(function(d) return d.fragment and (not kind or d.fragment == kind) end) end
local function copies(name) return #alive('^'..name) end
local function emitted(kind)
  local n = 0
  for _, o in ipairs(S.created) do if o.fields.class == 'ParticleEmitterNode' and o.fields.emitter == 'dw'..kind..'Emitter' then n = n+1 end end
  return n
end
-- Nothing may hang in the air or lie buried once it has come to rest.
local function lying(name)
  local bad = 0
  for _, d in ipairs(debris(function(d) return d.settled and d.kind ~= 'rise' end)) do
    local lo = posture(d.obj)
    if lo > (d.lieAt or 0)+.15 or lo < -.75 then bad = bad+1; print(string.format('        %s %s %.2f', shapeOf(d.obj), d.kind, lo)) end
  end
  check(bad == 0, name..' ends up on the ground')
end

run('a fence parts where it was hit', function()
  local fences = {}
  for i = -1, 1 do fences[i] = S.static('wood_picket_fence.dae', i*3.05, 0, 0, 0, 0, 0, S.picket(3)) end
  S.start()
  hit(S.car, 60, 90, 8, .7, 60, .4)
  check(S.broken(fences[0]) and copies('wood_picket_fence') == 2, copies('wood_picket_fence')..' panels from one')
  check(#loose('plank') >= 3 and #loose('splinter') >= 2, #loose('plank')..' boards and '..#loose('splinter')..' splinters')
  local inside = 0
  for _, d in ipairs(loose()) do if d.vel.y < 0 then inside = inside+1 end end
  check(inside == 0, 'pieces leave ahead of the car')
  S.run(6)
  lying('the fence')
end)
run('a crate falls apart into its sides', function()
  local o = S.static('crate_wood.dae', 0, 0, 1, 1, 1); S.start()
  hit(S.car, 50, 90, 8, 6)
  check(S.broken(o) and copies('crate_wood') == 5, copies('crate_wood')..' panels')
  lying('the crate')
end)
run('a brick wall becomes bricks', function()
  local o = S.static('brick_wall.dae', 0, 0, 6, .3, 2.2); spectate()
  strike(o, 0, 1, 18); S.run(.4)
  check(copies('brick_wall') >= 2 and #loose('brick')+#loose('clump') >= 8, copies('brick_wall')..' slabs, '..#loose()..' loose pieces')
  S.run(5)
  check(copies('brickHeap') == 1, 'a heap where it was hit')
  lying('the wall')
end)
run('a concrete wall breaks into slabs with bare steel', function()
  local o = S.static('concrete_wall_panel.dae', 0, 0, 6, .3, 2.5); spectate()
  strike(o, 0, 1, 18); S.run(6)
  check(copies('concrete_wall') >= 4 and #loose('rebar') >= 1 and #loose('concrete') >= 3, copies('concrete_wall')..' slabs')
  lying('the wall')
end)
run('a house comes down wall by wall', function()
  local o = S.static('house_01.dae', 0, 0, 10, 9, 6); spectate()
  strike(o, 0, 1, 20)
  local wide = 0
  for _, c in ipairs(alive('house_01')) do
    for i = 0, 7 do
      local p = c.pos+c.X*((i%2 == 0 and c.lo.x or c.hi.x)*c.scale.x)+c.Y*((math.floor(i/2)%2 == 0 and c.lo.y or c.hi.y)*c.scale.y)
      wide = math.max(wide, math.abs(p.x)-5, math.abs(p.y)-4.5)
    end
  end
  check(copies('house_01') >= 5 and wide < .06, 'keeps its outline at first')
  local first, last = nil, 0
  for f = 1, 240 do
    S.run(1/60, 60)
    for _, d in ipairs(debris(function(d) return d.kind == 'topple' end)) do
      if d.theta > .02 and not d.started then d.started = true; first = first or f; last = f end
    end
  end
  check(first and last-first >= 6, 'the walls let go one after another')
  S.run(4)
  check(copies('rubbleHeap') >= 1 and copies('house_01') == 6, 'four walls and two roof halves lie on the heap')
  check(emitted('Haze') >= 2, 'dust lingers')
  lying('the house')
end)
run('heaps suit the building', function()
  for shape, heap in pairs({ ['garden_shed.dae'] = 'lumberHeap', ['brick_house.dae'] = 'brickHeap', ['house_02.dae'] = 'rubbleHeap' }) do
    S.reset()
    local o = S.static(shape, 0, 0, 6, 5, 4); spectate()
    strike(o, 1, 0, 20); S.run(3)
    check(copies(heap) >= 1, shape..': '..heap)
  end
end)
run('trees shed branches', function()
  for shape, kind in pairs({ ['fir_small.dae'] = 'fir', ['oak_small.dae'] = 'leafy' }) do
    S.reset()
    local t = S.tree(shape, 0, 0, 8); S.start()
    hit(S.pickup, 80, 90, 8, 3)
    check(S.broken(t) and #loose(kind) >= 3, shape..': '..#loose(kind)..' branches')
    check(emitted('Needle') == (kind == 'fir' and 1 or 0) and emitted('Leaf') == (kind == 'fir' and 0 or 1), 'needles or leaves')
  end
end)
run('sparks from metal only', function()
  local rail, bin = S.static('guardrail_4m.dae', 0, 0, 4, .3, .8), S.static('wood_picket_fence.dae', 40, 0, 3, .1, 1.1); spectate()
  strike(bin, 0, 1, 20); S.run(.1)
  check(emitted('Spark') == 0, 'wood does not spark')
  strike(rail, 0, 1, 20); S.run(.1)
  check(emitted('Spark') >= 1, 'steel does')
end)

run('objects still break when their pieces cannot be made', function()
  local names, real = { 'open', 'parts', 'shell', 'collapse', 'scatter', 'chip', 'landed', 'flush', 'update' }, {}
  for _, name in ipairs(names) do real[name] = breakup[name]; breakup[name] = function() error('broken '..name) end end
  local house, crate = S.static('house_01.dae', 0, 0, 10, 9, 6), S.static('crate_wood.dae', 20, 0, 1, 1, 1); spectate()
  strike(house, 0, 1, 20); strike(crate, 0, 1, 14); S.run(.3)
  check(S.broken(house) and S.broken(crate) and copies('house_01') == 1 and copies('crate_wood') == 1, 'both fall in one piece')
  S.run(6)
  check(copies('house_01') == 0 and copies('crate_wood') == 1, 'and come to rest')
  for name, f in pairs(real) do breakup[name] = f end
  for i = #S.logs, 1, -1 do if S.logs[i]:find('into pieces', 1, true) then table.remove(S.logs, i) end end
end)

-------------------------------------------------------------------- the queue of loose pieces
run('pieces are made a few at a time', function()
  local all = {}
  for i = 1, 12 do all[i] = S.static('window_standalone.dae', i*4, 0, 2.5, .1, 2) end
  spectate(); S.run(6)
  for _, o in ipairs(all) do strike(o, 0, 1, 15) end
  local most, queued = 0, 0
  for _ = 1, 40 do
    local before = #S.created
    S.run(1/60, 60)
    local made = 0
    for i = before+1, #S.created do if S.created[i].fields.class == 'TSStatic' then made = made+1 end end
    most = math.max(most, made)
  end
  check(most <= 13 and #loose('glass') > 60, string.format('%d shards, at most %d in a frame', #loose('glass'), most))
end)
run('a repaired object gets no more pieces', function()
  local o = S.static('house_01.dae', 0, 0, 10, 9, 6); spectate()
  S.run(8)
  for _ = 1, 3 do
    strike(o, 0, 1, 20); S.run(.1)
    mod.resetWorld()
    S.run(3)
    check(#debris() == 0 and #alive('.') == 0 and solid(o), 'nothing falls after the repair')
  end
  strike(o, 0, 1, 20); S.run(.1)
  mod.reindex(); S.run(3)
  local strays = #loose()
  check(strays == 0 or S.broken(o), 'a scan drops what was waiting')
end)
run('every piece knows what it came from', function()
  for i, s in ipairs({ { 'house_01.dae', 10, 9, 6 }, { 'brick_wall.dae', 5, .3, 2.2 }, { 'crate_wood.dae', 1, 1, 1 }, { 'boulder_small.dae', 1.5, 1.5, 1.2 } }) do
    S.static(s[1], i*30, 0, s[2], s[3], s[4])
  end
  S.tree('fir_small.dae', 0, 0, 8)
  spectate()
  for _, o in ipairs(S.statics) do strike(o, 0, 1, 20) end
  hit(S.pickup, 80, 90, 8, 1)
  S.run(4)
  local lost = 0
  for _, d in ipairs(debris()) do if not (d.owner and d.owner.broken) then lost = lost+1 end end
  check(lost == 0 and #debris() > 40, lost..' of '..#debris()..' without an owner')
end)
run('amount of debris', function()
  local function pieces(detail)
    S.reset()
    settings().debrisDetail = detail
    local o = S.static('house_01.dae', 0, 0, 10, 9, 6); local f = S.static('wood_picket_fence.dae', 30, 0, 3, .1, 1.1); spectate()
    strike(o, 0, 1, 20); strike(f, 0, 1, 14); S.run(3)
    local n = 0
    for _, c in ipairs(S.created) do if c.fields.class == 'ParticleEmitterNode' then n = n+1 end end
    return #loose(), n, #debris()
  end
  local full, half, none, dust, left = pieces(1), pieces(.5), pieces(0)
  check(full > 1.4*half and half > 3, string.format('%d pieces at 1, %d at 0.5', full, half))
  check(none == 0 and dust == 0 and left >= 2, 'at 0 only the object itself falls, without dust')
  settings().debrisDetail = nil
end)
run('a wall that holds sheds chips', function()
  local o = S.static('concrete_wall_panel.dae', 0, 0, 6, .6, 2.5); S.start()
  mod.setSetting('toughness', 40)
  hit(S.pickup, 60, 90, 8, 2)
  check(not S.broken(o) and #loose('concrete') >= 1, #loose('concrete')..' chips')
end)
run('shapes are loaded ahead of the first crash', function()
  S.static('wood_picket_fence.dae', 0, 0, 3, .1, 1.1); spectate(); S.run(8)
  local seen = {}
  for _, o in ipairs(S.created) do if o.fields.class == 'TSStatic' then seen[shapeOf(o)] = o.pos.z end end
  local n, low = 0, true
  for _, z in pairs(seen) do n = n+1; low = low and z < -2000 end
  check(n >= 30 and low, n..' shapes, out of sight')
  check(#alive('.') == 0 and #debris() == 0, 'none is left behind')
end)

-------------------------------------------------------------------- soak
run('ten minutes of chaos', function()
  local shapes = { { 'sign_yield.dae', .8, .1, 2.6 }, { 'house_01.dae', 8, 6, 4 }, { 'garden_shed.dae', 3, 2.5, 2.6 }, { 'garden_wall_panel.dae', 4, .3, 2.2 },
    { 'dumpster_a.dae', 2, 1.2, 1.4 }, { 'guardrail_4m.dae', 4, .3, .8 }, { 'bush_small.dae', .9, .9, .8 }, { 'concrete_barrier.dae', 3, .6, .9 },
    { 'boulder_small.dae', 1.5, 1.5, 1.2 }, { 'street_light_a.dae', .3, .3, 7 }, { 'chainlink_fence.dae', 3, .1, 2 }, { 'window_standalone.dae', 1.4, .1, 1.2 } }
  slope(6, -4)
  mod.setSetting('toughness', .1); mod.setSetting('maxDebris', 60); mod.setSetting('debrisLifetime', 15)
  local all = {}
  for i = 0, 95 do
    local s = shapes[i%#shapes+1]
    local o = S.static(s[1], (i%12)*14, math.floor(i/12)*14, s[2], s[3], s[4], i*37)
    o.pos.z = groundAt(o.pos.x, o.pos.y)
    all[#all+1] = o
  end
  for i = 0, 11 do S.tree('pine_small.dae', i*14+7, 7, 5+i) end
  S.start()
  local v = S.vehicle(S.tank)
  local most = 0
  for i = 1, 60 do
    S.aim(v, 40+math.random(80), 5, math.random(360), math.random(0, 150), math.random(0, 90))
    local fps = rates[i%4+1]
    if i%7 == 0 then
      mod.applyWind({ { x = 70, y = 40, z = 0, radius = 80 } }, function(p) return { x = 60*math.sin(p.y), y = 50, z = 14 } end, .35)
    end
    S.run(2, fps, function() most = math.max(most, #mod._test.state().debris) end)
    if i%20 == 0 then mod.resetWorld() end
  end
  check(most > 20 and most < 110, 'debris stays bounded ('..most..')')
  local bad = 0
  for _, l in ipairs(S.logs) do if l:find('^[WE] ') then bad = bad+1; print('        '..l) end end
  check(bad == 0, 'no errors logged')
  S.vehicles = {}
  mod.resetWorld()
  local wrong = 0
  for _, o in ipairs(all) do if o.hidden or o.Z.z < .99999 or not solid(o) then wrong = wrong+1 end end
  check(wrong == 0 and #alive('.') == 0, 'the world is exactly as before')
end)

print(failures == 0 and '\nAll aftermath scenarios passed.' or '\n'..failures..' failed')
os.exit(failures == 0 and 0 or 1)
