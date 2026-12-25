-- Tornado Pursuit with a stand-in scene: storms, lightning, display, records, season, menu.
-- luajit Tools/tests/tornado.lua
local S = dofile((arg[0]:gsub('[^/\\]*$', ''))..'stubs.lua')
local check, near = S.check, S.near
package.path = S.root..'Tornado Pursuit/mod/lua/?.lua;'..package.path

local objects, byName, nextId, flashes, bolts, sounds, sources = {}, {}, 0, {}, 0, {}, 0
local Object = {}
Object.__index = Object
function Object:setField(f, i, v) self.f[f] = v if self.class == 'PointLight' and f == 'intensity' then flashes[#flashes+1] = tonumber(v) end end
function Object:getField(f) return self.f[f] or '' end
function Object:setPosition(p) self.p = vec3(p) end
function Object:setPosRot(x, y, z) self.p = vec3(x, y, z) end
function Object:setScale() end
function Object:setEmitterDataBlock() end
function Object:postApply() end
function Object:registerObject(name) self.name = name byName[name] = self end
function Object:getId() return self.id end
function Object:delete() objects[self.id] = nil byName[self.name] = nil end
function createObject(class) nextId = nextId+1 local o = setmetatable({class = class, id = nextId, f = {}}, Object) objects[nextId] = o return o end
local mapFind = scenetree.findObject
scenetree.findObject = function(name) return byName[name] or mapFind(name) end
scenetree.findObjectById = function(id) return objects[id] end
scenetree.findClassObjects = function() return {} end
scenetree.MissionGroup = {addObject = function(_, o) if o.class ~= 'ParticleEmitterNodeData' then check(o.f.canSave == '0', o.class..' would be saved into the level') end end}
Engine = {Audio = {createSource = function(_, file) sources = sources+1
    local id = 'sound'..sources; objects[id] = {setVolume = function(_, v) check(v >= 0 and v <= 1) end, stop = function() end, play = function() sounds[file] = (sounds[file] or 0)+1 end}
    return id end,
  deleteSource = function(id) objects[id] = nil end}}
debugDrawer.drawCylinder = function() bolts = bolts+1 end
debugDrawer.drawLine = debugDrawer.drawCylinder
core_terrain = {getTerrainHeight = function() return 0 end}
core_quickAccess = {addEntry = function() end, setEnabled = function() S.radial = true end}
function loadJsonMaterialsFile() end
function getMissionFilename() return '/levels/gridmap/' end
function quatFromEuler() return {x = 0, y = 0, z = 0, w = 1} end
function getPlayerVehicle(slot) return S.vehicles[S.seats[slot]] end
core_multiseat.isMultiseatActive = function() return false end
function serialize() return '{}' end
FS = {fileExists = function() return true end}
S.files['/art/tornadoPursuit/storm.datablocks.json'] = {tpEmitterNode = {class = 'ParticleEmitterNodeData'}, tpFunnelEmitter2 = {class = 'ParticleEmitterData'}}
for _, k in ipairs({'Funnel', 'Scud', 'Dust'}) do for i = 1, 8 do S.files['/art/tornadoPursuit/storm.datablocks.json']['tp'..k..'Emitter'..i] = {class = 'ParticleEmitterData'} end end
local car = S.vehicle(1); S.seats[0] = 1
settings = {getValue = function() return S.game end}
math.randomseed(11)

local menu = S.load('sharedModMenu', 'Tools/shared/lua/ge/extensions/sharedModMenu.lua')
local mod = S.load('tornadoPursuit_main', 'Tornado Pursuit/mod/lua/ge/extensions/tornadoPursuit/main.lua')

-- the D-pad button belongs to the Mod Menu, and to this mod only without it
mod.hold(0, 1); S.run(1); check(not S.radial, 'two menus at once'); mod.hold(0, 0)
sharedModMenu = nil; mod.hold(0, 1); S.run(1); check(S.radial); mod.hold(0, 0); sharedModMenu = menu

-- quick spawn: strength from the button, one storm, High keeps its 105 emitters
mod.edit('count', 3); mod.edit('duration', 0); mod.edit('placement', 'distance'); mod.edit('miles', .25); check(mod.quick('EF4') == 1 and mod.getStatus().storms[1].travel == 23); mod.despawn()
mod.edit('travel', 0); check(mod.spawn({count = 1}) == 1) -- one that stays where it is
local status = mod.getStatus()
check(#status.storms == 1 and status.storms[1].wind == 82 and mod.getSettings().count == 3)
S.run(2); near(mod.getStatus().storms[1].emitters, 105, 'High emitters')

-- display: distance and direction; the car faces -y
local text = S.frame()
check(text:find('Tornado 400 m, ') and text:find('Wind %d+ km/h'), text)
S.game = 'imperial'; S.run(.5); check(S.frame():find(' mi, ') and S.frame():find('mph'), S.frame()); S.game = nil
mod.edit('hud', false); check(not S.frame():find('%[Tornado')); mod.edit('hud', true)
local escape = require('ge/extensions/tornadoPursuit/escape')
local function where(x, y) return escape.direction({pos = vec3(0, 0, 0), vehicle = car}, {pos = vec3(x, y, 0)}) end
check(where(0, -9) == 'ahead' and where(0, 9) == 'behind you' and where(9, 0) == 'to your left' and where(-9, 0) == 'to your right' and where(9, -9) == 'ahead left', where(9, 0))

-- lightning: fades instead of strobing, well apart, with thunder, and stops when switched off
flashes, bolts = {}, 0
S.run(60)
local pulses, before = 0, 0
for _, v in ipairs(flashes) do if v > before then pulses = pulses+1 end before = v end
check(pulses >= 3 and pulses <= 9 and before == 0 and bolts > 0, 'flashes in a minute: '..pulses)
check((sounds['/art/tornadoPursuit/thunder.ogg'] or 0) >= 2)
mod.edit('lightning', false); S.run(1); flashes = {}; S.run(40); check(#flashes == 0); mod.edit('lightning', true)

-- escape time: counts, ends in the funnel, becomes the record, starts again outside
S.messages = {}
local storm = mod.getStatus().storms[1]
local outside = vec3(car.pos)
car.pos = vec3(storm.x, storm.y, 0); S.run(.5)
check(table.concat(S.messages):find('Caught after 1:%d%d | New record') and escape.best() > 60, table.concat(S.messages, ' / '))
check(S.files['/settings/tornado_pursuit_records.json'].best == escape.best())
car.pos = outside; S.run(10); S.messages = {}
car.pos = vec3(storm.x, storm.y, 0); S.run(.5); check(table.concat(S.messages):find('Best: 1:'), table.concat(S.messages))
car.pos = outside

-- clearing removes everything it made
mod.despawn(); S.run(1)
for _, o in pairs(objects) do check(type(o.name) ~= 'string' or not o.name:find('^tpStorm'), 'left over: '..tostring(o.name)) end
check(#mod.getStatus().storms == 0 and not S.frame():find('%[Tornado'))

-- season: storm after storm, each with an end, over with the level
mod.setSeason(true); S.run(1); check(#mod.getStatus().storms == 3)
S.messages = {}
S.run(242, 1/20); check(#mod.getStatus().storms == 0 and table.concat(S.messages):find('You escaped after'), table.concat(S.messages, ' / '))
S.run(141, 1/20); check(#mod.getStatus().storms > 0, 'the next one')
extensions.hook('onClientEndMission'); check(not mod.isSeason()); S.run(200, 1/10); check(#mod.getStatus().storms == 0)

-- menu page and window
local function rows() local items = {} mod.onSharedModMenuItems(items, 0) return items[1].page(0) end
local function row(id) for _, r in ipairs(rows()) do if r.id == id then return r end end end
row('preset').onSet(0, 'EF1'); check(mod.getSettings().wind == 43)
row('count').onSet(0, 4); check(row('spawn').onSelect() == true and #mod.getStatus().storms == 4 and row('spawn').disabled)
row('clear').onSelect(); check(#mod.getStatus().storms == 0 and not row('clear'))
row('window').onSelect(); text = S.frame(); check(text:find('EF5') and text:find('Storm season'), text)
S.click = 'EF2'; S.frame(); check(#mod.getStatus().storms == 1 and mod.getStatus().storms[1].wind == 55); mod.despawn()
mod.openPanel('graphics'); text = S.frame(); check(text:find('Lightning') and text:find('Longest escape'), text)
S.click = 'Forget it'; S.frame(); check(escape.best() == 0)
local json = S.files['/settings/tornado_pursuit_davideo7.json']; check(json.hud == true and json.season == nil)
S.done('Tornado Pursuit')
