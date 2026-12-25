-- Small stand-ins for the parts of BeamNG these mods talk to. They check the mods' decisions, not the game's physics.
local S = {files = {}, logs = {}, messages = {}, events = {}, vehicles = {}, seats = {}, loaded = {}, spheres = 0, rays = 0, teleports = {}}
local ROOT = arg[0]:gsub('[^/\\]*$', '') .. '../../'
S.root = ROOT

local V = {}
V.__index = V
local function vec(x, y, z) return setmetatable({x = x, y = y, z = z}, V) end
function vec3(x, y, z) if type(x) == 'table' then return vec(x.x, x.y, x.z) end return vec(x or 0, y or 0, z or 0) end
V.__add = function(a, b) return vec(a.x+b.x, a.y+b.y, a.z+b.z) end
V.__sub = function(a, b) return vec(a.x-b.x, a.y-b.y, a.z-b.z) end
V.__mul = function(a, b) if type(a) == 'number' then a, b = b, a end return vec(a.x*b, a.y*b, a.z*b) end
V.__div = function(a, b) return vec(a.x/b, a.y/b, a.z/b) end
V.__unm = function(a) return vec(-a.x, -a.y, -a.z) end
function V:dot(b) return self.x*b.x+self.y*b.y+self.z*b.z end
function V:cross(b) return vec(self.y*b.z-self.z*b.y, self.z*b.x-self.x*b.z, self.x*b.y-self.y*b.x) end
function V:length() return math.sqrt(self:dot(self)) end
function V:normalized() return self/self:length() end
function V:normalize() local l = self:length() self.x, self.y, self.z = self.x/l, self.y/l, self.z/l end
function V:set(x, y, z) self.x, self.y, self.z = x, y, z end

table.clear = table.clear or function(t) for k in pairs(t) do t[k] = nil end end
bit = bit or require('bit')
function log(level, tag, text) S.logs[#S.logs+1] = level..' '..tostring(text) end
function ui_message(text) S.messages[#S.messages+1] = text end
function deepcopy(t) if type(t) ~= 'table' then return t end local r = {} for k, v in pairs(t) do r[k] = deepcopy(v) end return r end
function serialize(t) return t end
function jsonReadFile(p) return deepcopy(S.files[p]) end
function jsonWriteFile(p, data) S.files[p] = deepcopy(data) return true end
function quatFromDir(d, u) return {d = d, u = u} end
function tableSize(t) local n = 0 for _ in pairs(t) do n = n+1 end return n end
function ColorF(r, g, b, a) return {r, g, b, a} end
guihooks = {trigger = function(name, data) S.events[name] = data end}
debugDrawer = {drawSphere = function() S.spheres = S.spheres+1 end}
function castRayStatic(from) S.rays = S.rays+1 return from.z end -- flat ground at z = 0
spawn = {safeTeleport = function(veh, pos) S.teleports[#S.teleports+1] = veh.id veh.pos = vec3(pos) end}

function S.vehicle(id, config)
  local veh = {id = id, pos = vec3(id*10, 0, 1), dir = vec3(0, -1, 0), commands = {}, config = config or {}, model = 'covet'}
  function veh:getID() return id end
  function veh:getId() return id end
  function veh:getPosition() return vec3(self.pos) end
  function veh:getVelocity() return vec3(0, 0, 0) end
  function veh:getDirectionVector() return vec3(self.dir) end
  function veh:getDirectionVectorUp() return vec3(0, 0, 1) end
  function veh:getJBeamFilename() return self.model end
  function veh:queueLuaCommand(c) self.commands[#self.commands+1] = c end
  function veh:respawn(newConfig)
    self.config = newConfig
    self.respawns = (self.respawns or 0)+1
    extensions.hook('onVehicleSpawned', id)
  end
  S.vehicles[id] = veh
  return veh
end
function getObjectByID(id) return S.vehicles[id] end
function getAllVehicles()
  local list = {}
  for _, v in pairs(S.vehicles) do list[#list+1] = v end
  table.sort(list, function(a, b) return a.id < b.id end)
  return list
end
be = {getPlayerVehicleID = function(_, player) return S.seats[player] or -1 end}
core_vehicle_manager = {getVehicleData = function(id) return S.vehicles[id] and {config = S.vehicles[id].config} end}
core_multiseat = {getPlayers = function(list) for p in pairs(S.seats) do list[#list+1] = p end end}

extensions = {hook = function(name, ...)
  for _, ext in ipairs(S.loaded) do if ext[name] then ext[name](...) end end
end}
function S.load(name, path)
  local ext = dofile(ROOT..path)
  _G[name], extensions[name] = ext, ext
  S.loaded[#S.loaded+1] = ext
  if ext.onExtensionLoaded then ext.onExtensionLoaded() end
  return ext
end
function S.run(seconds, dt)
  dt = dt or 1/60
  for _ = 1, math.floor(seconds/dt+.5) do extensions.hook('onUpdate', dt, dt, dt) end
end

-- Action maps and an ImGui that records what is drawn. S.click = label: that widget reports a click once.
local maps = {}
S.maps = maps
scenetree = {findObject = function(name)
  if name:find('ActionMap$') then
    maps[name] = maps[name] or {depth = 0, push = function(m) m.depth = m.depth+1 end, pop = function(m) m.depth = math.max(0, m.depth-1) end}
    return maps[name]
  end
end, findObjectById = function() end}
function pushActionMap(name) S.nav = name return true end
function popActionMap() S.nav = nil end
S.stack = 0
S.drawn = {}
local im = {}
S.im = im
local function clicked(label)
  S.drawn[#S.drawn+1] = label
  if S.click and label:find(S.click, 1, true) == 1 then S.click = nil return true end
  return false
end
for _, n in ipairs({'WindowFlags_NoTitleBar','WindowFlags_NoResize','WindowFlags_NoMove','WindowFlags_NoScrollbar','WindowFlags_NoScrollWithMouse',
  'WindowFlags_NoInputs','WindowFlags_NoSavedSettings','WindowFlags_NoFocusOnAppearing','WindowFlags_NoNav','WindowFlags_NoDocking',
  'WindowFlags_AlwaysAutoResize','Cond_Always','Cond_FirstUseEver','StyleVar_WindowRounding','StyleVar_WindowBorderSize','StyleVar_WindowPadding',
  'Col_WindowBg','Col_Border','Col_PlotHistogram','Col_FrameBg'}) do im[n] = 1 end
function im.ImVec2(x, y) return {x, y} end
function im.ImVec4(...) return {...} end
for _, n in ipairs({'SetNextWindowPos','SetNextWindowSize','SetWindowFontScale','SameLine','Dummy','ProgressBar','Separator','SetTooltip'}) do im[n] = function() end end
function im.PushStyleVar1() S.stack = S.stack+1 end
im.PushStyleVar2, im.PushStyleColor2 = im.PushStyleVar1, im.PushStyleVar1
function im.PopStyleVar(n) S.stack = S.stack-n end
im.PopStyleColor = im.PopStyleVar
function im.PushItemWidth() S.stack = S.stack+1 end
function im.PopItemWidth() S.stack = S.stack-1 end
function im.Begin(name) S.stack = S.stack+100 S.drawn[#S.drawn+1] = '['..name..']' return true end
function im.End() S.stack = S.stack-100 end
function im.TextColored(_, text) S.drawn[#S.drawn+1] = text end
function im.Text(text) S.drawn[#S.drawn+1] = text end
im.TextWrapped = im.Text
function im.IsItemHovered() return false end
local function ptr(v) return {[0] = v} end
im.BoolPtr, im.FloatPtr, im.IntPtr = ptr, ptr, ptr
im.Button = clicked
function im.Checkbox(label, p) if clicked(label) then p[0] = not p[0] return true end return false end
function im.SliderFloat(label, p) if clicked(label) then p[0] = S.slide return true end return false end
im.SliderInt = im.SliderFloat
function im.BeginCombo(label) S.drawn[#S.drawn+1] = label return S.openCombo ~= nil and label:find(S.openCombo, 1, true) == 1 end
function im.EndCombo() end
function im.Selectable1(label) return clicked(label) end
function im.CollapsingHeader1(label) S.drawn[#S.drawn+1] = label return true end
function im.BeginTabBar() return true end
function im.EndTabBar() end
function im.BeginTabItem(label) S.drawn[#S.drawn+1] = label return true end
function im.EndTabItem() end
ui_imgui = im

function S.frame() S.drawn = {} S.run(1/60) return table.concat(S.drawn, '\n') end
function S.noErrors()
  for _, line in ipairs(S.logs) do assert(line:sub(1, 1) ~= 'E' and line:sub(1, 1) ~= 'W', line) end
  assert(S.stack == 0, 'unbalanced ImGui calls')
end
S.checks = 0
function S.check(ok, text)
  S.checks = S.checks+1
  if not ok then error('Check failed: '..tostring(text)..'\n'..table.concat(S.logs, '\n'), 2) end
end
function S.near(a, b, text, tolerance) S.check(math.abs(a-b) <= (tolerance or 1e-6)*math.max(1, math.abs(b)), (text or '')..': '..tostring(a)..' instead of '..tostring(b)) end
function S.done(name) S.noErrors() print(string.format('%s: %d checks passed', name, S.checks)) end
return S
