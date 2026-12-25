-- Offline stand-in for the parts of BeamNG that Destructible World talks to.
-- Colliders come from a snapshot that only refreshes on reloadStaticCollision,
-- a mesh can have several separate collision parts, and vehicles crash into
-- those parts at 2000 Hz with a constant 25 g crush along the contact normal.
-- It checks the mod's decisions. It does not reproduce soft-body damage.
local S = { statics = {}, items = {}, itemBuckets = {}, colliderBuckets = {}, created = {}, vehicles = {}, colliders = {}, reloads = 0, logs = {}, messages = {}, ground = 0 }

local V = {}
V.__index = V
local function vec(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V) end
function vec3(x, y, z) if type(x) == 'table' then return vec(x.x, x.y, x.z) end return vec(x, y, z) end
V.__add = function(a, b) return vec(a.x+b.x, a.y+b.y, a.z+b.z) end
V.__sub = function(a, b) return vec(a.x-b.x, a.y-b.y, a.z-b.z) end
V.__mul = function(a, b) if type(a) == 'number' then a, b = b, a end return vec(a.x*b, a.y*b, a.z*b) end
V.__unm = function(a) return vec(-a.x, -a.y, -a.z) end
function V:dot(b) return self.x*b.x+self.y*b.y+self.z*b.z end
function V:length() return math.sqrt(self:dot(self)) end
S.vec = vec

function log(level, _, msg) S.logs[#S.logs+1] = level..' '..msg end
function ui_message(msg) S.messages[#S.messages+1] = msg end
function quatFromDir(Y, Z)
  local X = vec(Y.y*Z.z-Y.z*Z.y, Y.z*Z.x-Y.x*Z.z, Y.x*Z.y-Y.y*Z.x)
  local x, y, z, w = S.mod._test.quatFromBasis(X, Y, Z)
  return { x = x, y = y, z = z, w = w }
end

local nextId = 100
local function newId() nextId = nextId+1 return nextId end

-- 8 m buckets so that big maps stay fast enough to measure the mod itself
local B = 8
local function bucketPut(t, x0, y0, x1, y1, item)
  for i = math.floor(x0/B), math.floor(x1/B) do
    for j = math.floor(y0/B), math.floor(y1/B) do
      local k = i*65536+j
      local cell = t[k]
      if not cell then cell = {}; t[k] = cell end
      cell[#cell+1] = item
    end
  end
end
local stamp = 0
local function bucketEach(t, x0, y0, x1, y1, fn)
  stamp = stamp+1
  local mine = stamp
  for i = math.floor(x0/B), math.floor(x1/B) do
    for j = math.floor(y0/B), math.floor(y1/B) do
      for _, item in ipairs(t[i*65536+j] or {}) do
        if item.stamp ~= mine then item.stamp = mine; fn(item) end
      end
    end
  end
end

-------------------------------------------------------------------- objects
local O = {}
O.__index = O
function O:getID() return self.id end
function O:getField(n) return self.fields[n] or '' end
function O:setField(n, _, v) self.fields[n] = tostring(v) end
function O:getName() return self.fields.name or '' end
function O:postApply() end
function O:setHidden(h) self.hidden = h end
function O:getPosition() return vec3(self.pos) end
function O:setPosition(p) self.pos = vec3(p) end
function O:getScale() return vec3(self.scale) end
function O:registerObject() self.registered = true end
function O:delete() self.deleted = true end
function O:setPosRot(x, y, z, qx, qy, qz, qw)
  assert(x == x and y == y and z == z and qw == qw, 'NaN pose')
  self.pos = vec(x, y, z)
  self.X = vec(1-2*(qy*qy+qz*qz), 2*(qx*qy+qw*qz), 2*(qx*qz-qw*qy))
  self.Y = vec(2*(qx*qy-qw*qz), 1-2*(qx*qx+qz*qz), 2*(qy*qz+qw*qx))
  self.Z = vec(2*(qx*qz+qw*qy), 2*(qy*qz-qw*qx), 1-2*(qx*qx+qy*qy))
  self.poses = (self.poses or 0)+1
end
function O:getTransform()
  local o = self
  return { getColumn = function(_, i) return vec3(i == 0 and o.X or i == 1 and o.Y or i == 2 and o.Z or o.pos) end }
end
function O:getObjBox() return { minExtents = self.lo, maxExtents = self.hi } end
function O:getWorldBox()
  local lo, hi = vec(1e9, 1e9, 1e9), vec(-1e9, -1e9, -1e9)
  for i = 0, 7 do
    local x = (i%2 == 0 and self.lo.x or self.hi.x)*self.scale.x
    local y = (math.floor(i/2)%2 == 0 and self.lo.y or self.hi.y)*self.scale.y
    local z = (i < 4 and self.lo.z or self.hi.z)*self.scale.z
    local p = self.pos+self.X*x+self.Y*y+self.Z*z
    for _, k in ipairs({ 'x', 'y', 'z' }) do lo[k] = math.min(lo[k], p[k]); hi[k] = math.max(hi[k], p[k]) end
  end
  return { minExtents = lo, maxExtents = hi }
end
local function object(fields)
  return setmetatable({ id = newId(), fields = fields or {}, pos = vec(), scale = vec(1, 1, 1),
    X = vec(1, 0, 0), Y = vec(0, 1, 0), Z = vec(0, 0, 1), lo = vec(-.5, -.5, 0), hi = vec(.5, .5, 1), hidden = false }, O)
end
function createObject(class)
  local o = object({ class = class })
  S.created[#S.created+1] = o
  return o
end

-- parts: optional list of local boxes {x,y,z, dx,dy,dz} (z is the underside).
-- Without it the whole bounding box is solid.
function S.static(shape, x, y, dx, dy, dz, yaw, parts)
  local o = object({ shapeName = '/levels/test/art/shapes/'..shape, collisionType = 'Collision Mesh' })
  local a = math.rad(yaw or 0)
  o.X, o.Y = vec(math.cos(a), math.sin(a), 0), vec(-math.sin(a), math.cos(a), 0)
  o.pos, o.lo, o.hi = vec(x, y, S.ground), vec(-dx/2, -dy/2, 0), vec(dx/2, dy/2, dz)
  if parts then
    o.lo, o.hi = vec(1e9, 1e9, 1e9), vec(-1e9, -1e9, -1e9)
    for _, p in ipairs(parts) do
      o.lo = vec(math.min(o.lo.x, p[1]-p[4]/2), math.min(o.lo.y, p[2]-p[5]/2), math.min(o.lo.z, p[3]))
      o.hi = vec(math.max(o.hi.x, p[1]+p[4]/2), math.max(o.hi.y, p[2]+p[5]/2), math.max(o.hi.z, p[3]+p[6]))
    end
  end
  o.parts = parts or { { 0, 0, 0, dx, dy, dz } }
  S.statics[#S.statics+1] = o
  return o
end
function S.picket(length) -- 9 cm pickets every 18 cm and two thin rails
  local parts = {}
  for i = 0, math.floor(length/.18) do parts[#parts+1] = { -length/2+i*.18, 0, 0, .09, .04, 1.1 } end
  parts[#parts+1] = { 0, .03, .25, length, .03, .08 }
  parts[#parts+1] = { 0, .03, .85, length, .03, .08 }
  return parts
end
function S.streetlight(height, arm) -- post at the origin, arm reaching along +x
  return { { 0, 0, 0, .22, .22, height }, { arm/2, 0, height-.2, arm, .15, .2 } }
end

-------------------------------------------------------------------- forest
local forest = { id = newId() }
function forest:getID() return self.id end
local data = {}
function forest:getData() return data end
S.forestQueries = 0
function data:getItemsCircle(p, r)
  local out = {}
  S.forestQueries = S.forestQueries+1
  bucketEach(S.itemBuckets, p.x-r, p.y-r, p.x+r, p.y+r, function(t)
    if not t.removed and (t.pos.x-p.x)^2+(t.pos.y-p.y)^2 <= r*r then out[#out+1] = t end
  end)
  return out
end
function data:getItems()
  local out = {}
  for _, t in ipairs(S.items) do if not t.removed then out[#out+1] = t end end
  return out
end
function data:removeItem(t) t.removed = true end
function data:addItem(t) t.removed = false return t end
-- All items of one kind share a datablock, as in the game.
local kinds = {}
local function kind(shape, collidable)
  local key = shape..collidable
  kinds[key] = kinds[key] or object({ shapeFile = shape, radius = '1', collidable = collidable })
  return kinds[key]
end
-- Anything placed with the forest tool. parts are local boxes as for S.static, or
-- nil for a visual-only item. The world box of a turned item is axis aligned.
function S.item(shape, x, y, dx, dy, dz, yaw, parts)
  local proto = object()
  local a = math.rad(yaw or 0)
  proto.X, proto.Y = vec(math.cos(a), math.sin(a), 0), vec(-math.sin(a), math.cos(a), 0)
  proto.pos, proto.lo, proto.hi = vec(x, y, S.ground), vec(-dx/2, -dy/2, 0), vec(dx/2, dy/2, dz)
  local db = kind('/art/shapes/'..shape, parts and '1' or '0')
  local t = { id = newId(), pos = vec(x, y, S.ground), h = dz, parts = parts or {}, X = proto.X, Y = proto.Y }
  function t:getKey() return self.id end
  function t:getPosition() return vec3(self.pos) end
  function t:getScale() return 1 end
  function t:getData() return db end
  function t:getWorldBox() return proto:getWorldBox() end
  function t:getTransform() return proto:getTransform() end
  S.items[#S.items+1] = t
  bucketPut(S.itemBuckets, x, y, x, y, t)
  return t
end
function S.tree(shape, x, y, height, trunk, crown)
  local w = crown or height*.35
  local db = kind('/art/shapes/trees/'..shape, '1')
  local t = { id = newId(), pos = vec(x, y, S.ground), h = height, r = trunk or height*.013 }
  t.parts = { { 0, 0, 0, t.r*2, t.r*2, height } }
  function t:getKey() return self.id end
  function t:getPosition() return vec3(self.pos) end
  function t:getScale() return 1 end
  function t:getData() return db end
  function t:getWorldBox() return { minExtents = vec(x-w/2, y-w/2, S.ground), maxExtents = vec(x+w/2, y+w/2, S.ground+height) } end
  function t:getTransform() return object():getTransform() end
  S.items[#S.items+1] = t
  bucketPut(S.itemBuckets, x, y, x, y, t)
  return t
end
core_forest = { getForestObject = function() return forest end }

-------------------------------------------------------------------- collision
local function snapshot()
  S.colliders, S.colliderBuckets = {}, {}
  local function put(owner, kind, o, parts)
    for _, p in ipairs(parts) do
      local c = o.pos+o.X*(p[1]*o.scale.x)+o.Y*(p[2]*o.scale.y)
      local col = { obj = owner, src = o, kind = kind, c = c, a = o.X, b = o.Y,
        ha = p[4]*.5*o.scale.x, hb = p[5]*.5*o.scale.y, zmin = o.pos.z+p[3]*o.scale.z, zmax = o.pos.z+(p[3]+p[6])*o.scale.z }
      local rx, ry = math.abs(col.a.x)*col.ha+math.abs(col.b.x)*col.hb, math.abs(col.a.y)*col.ha+math.abs(col.b.y)*col.hb
      S.colliders[#S.colliders+1] = col
      bucketPut(S.colliderBuckets, c.x-rx, c.y-ry, c.x+rx, c.y+ry, col)
    end
  end
  for _, o in ipairs(S.statics) do
    if o.fields.collisionType ~= 'None' and not o.deleted then put(o, 'static', o, o.parts) end
  end
  for _, t in ipairs(S.items) do
    if not t.removed then
      put(forest, 'forest', { pos = t.pos, X = t.X or vec(1, 0, 0), Y = t.Y or vec(0, 1, 0), scale = vec(1, 1, 1), tree = t }, t.parts)
    end
  end
end

local function dot2(a, b) return a.x*b.x+a.y*b.y end
Engine = { Audio = {} }
S.terrain = { getID = function() return 1 end }
S.rays = 0
function Engine.castRay(from, to, terrain)
  S.rays = S.rays+1
  local best, bestT = nil, 2
  local d = to-from
  bucketEach(S.colliderBuckets, math.min(from.x, to.x), math.min(from.y, to.y), math.max(from.x, to.x), math.max(from.y, to.y), function(c)
    local rel = from-c.c
    local t0, t1, n = -1e9, 1e9, nil
    for i = 1, 3 do
      local p, s, lo, hi, axis
      if i == 1 then p, s, lo, hi, axis = dot2(rel, c.a), dot2(d, c.a), -c.ha, c.ha, c.a
      elseif i == 2 then p, s, lo, hi, axis = dot2(rel, c.b), dot2(d, c.b), -c.hb, c.hb, c.b
      else p, s, lo, hi, axis = from.z, d.z, c.zmin, c.zmax, vec(0, 0, 1) end
      if math.abs(s) < 1e-9 then
        if p < lo or p > hi then t0 = 1e9 end
      else
        local u, v = (lo-p)/s, (hi-p)/s
        local sign = -1
        if u > v then u, v, sign = v, u, 1 end
        if u > t0 then t0, n = u, axis*sign end
        t1 = math.min(t1, v)
      end
    end
    if t0 <= t1 and t0 >= 0 and t0 <= 1 and t0 < bestT then best, bestT = { obj = c.obj, norm = n, pt = from+d*t0, dist = t0*d:length() }, t0 end
  end)
  -- The terrain is flat, and only seen by rays that ask for it.
  if terrain and from.z > S.ground and to.z <= S.ground and (from.z-S.ground)/(from.z-to.z) < bestT then
    local t = (from.z-S.ground)/(from.z-to.z)
    best = { obj = S.terrain, norm = vec(0, 0, 1), pt = from+d*t, dist = t*d:length() }
  end
  return best
end

be = {}
function be:reloadStaticCollision() S.reloads = S.reloads+1; snapshot() end
function be:getSurfaceHeightBelow() return S.ground end
function be:getPlayerVehicle() return S.vehicles[1] end
function be:getObjectByID(id) for _, v in ipairs(S.vehicles) do if v.id == id then return v end end end
scenetree = { MissionGroup = {}, MissionCleanup = { addObject = function() end } }
function getObjectsByClass(c) return c == 'TSStatic' and S.statics or {} end
function getAllVehicles() return S.vehicles end
FS = { fileExists = function() return true end }

-------------------------------------------------------------------- vehicles
local C = {}
C.__index = C
function C:getID() return self.id end
function C:getVelocity() return vec3(self.vel) end
function C:getPosition() return vec3(self.pos) end
function C:getDirectionVector() return vec3(self.dir) end
function C:getInitialLength() return self.L end
function C:getInitialWidth() return self.W end
function C:getInitialHeight() return self.H end
function C:getSpawnWorldOOBB()
  local v = self
  return { getCenter = function() return vec(v.pos.x, v.pos.y, v.pos.z+v.H*.5+.2) end,
    getHalfExtents = function() return vec(v.W*.5, v.L*.5, v.H*.5) end,
    getAxis = function(_, i) return i == 0 and vec(v.dir.y, -v.dir.x, 0) or i == 1 and vec3(v.dir) or vec(0, 0, 1) end }
end
function C:queueLuaCommand(cmd)
  if cmd:find('setVehicleMass', 1, true) and self.deaf and self.deaf > 0 then self.deaf = self.deaf-1 return end
  if cmd:find('setVehicleMass', 1, true) then S.mod.setVehicleMass(self.id, self.mass) return end
  self.commands[#self.commands+1] = cmd
  -- thrusters.applyAccel accelerates every node alike, so apply the speed change at once
  local v = self
  local env = { vec3 = vec3, math = math, obj = { getVelocity = function() return vec3(v.vel) end },
    thrusters = { applyAccel = function(a, t) v.vel = v.vel+a*t end } }
  setfenv(assert(loadstring(cmd)), env)()
end
S.car = { 1500, 4.5, 1.9, 1.4 }
S.pickup = { 2300, 5.4, 2, 1.8 }
S.tractor, S.trailer = { 8500, 6, 2.5, 3.6 }, { 28000, 13, 2.5, 3.9 }
S.semi = { 36000, 16, 2.5, 3.9 }
S.tank = { 60000, 9, 3.5, 2.5 }
function S.vehicle(kind)
  local v = setmetatable({ id = newId(), pos = vec(), vel = vec(), dir = vec(0, 1, 0), commands = {},
    mass = kind[1], L = kind[2], W = kind[3], H = kind[4] }, C)
  S.vehicles[#S.vehicles+1] = v
  if S.mod.onVehicleSpawned then S.mod.onVehicleSpawned(v.id) end
  return v
end
-- Hitch b behind a. The trailer follows rigidly, so a crash slows the whole train.
function S.couple(a, b)
  a.tow = b
  b.towed = true
  if S.mod.onCouplerAttached then S.mod.onCouplerAttached(a.id, b.id, 1, 2) end
end
function S.uncouple(a, b)
  a.tow, b.towed = nil, nil
  if S.mod.onCouplerDetached then S.mod.onCouplerDetached(a.id, b.id, 1, 2) end
end
local function pull(v)
  local b = v.tow
  if b then
    b.dir, b.vel, b.pos = v.dir, v.vel, v.pos-v.dir*((v.L+b.L)*.5+.4)
    pull(b)
  end
end
-- Aim the vehicle at (x,y) from `gap` metres short of it, heading in degrees from +x.
function S.aim(v, kmh, gap, heading, x, y)
  local a = math.rad(heading or 90)
  v.dir = vec(math.cos(a), math.sin(a), 0)
  v.pos = vec((x or 0)-v.dir.x*(gap+v.L/2), (y or 0)-v.dir.y*(gap+v.L/2), S.ground)
  v.vel = v.dir*(kmh/3.6)
  v.contact, v.v0 = 0, kmh/3.6
  pull(v)
  if S.mod.onVehicleResetted then S.mod.onVehicleResetted(v.id) end
end

local function touch(v, c) -- minimum-penetration normal pointing from the object to the car
  if v.pos.z+.2 > c.zmax or v.pos.z+.2+v.H < c.zmin then return end
  local q = vec(v.dir.y, -v.dir.x, 0)
  local rel, least, normal = v.pos-c.c, 1e9, nil
  for _, L in ipairs({ c.a, c.b, v.dir, q }) do
    local reach = c.ha*math.abs(dot2(c.a, L))+c.hb*math.abs(dot2(c.b, L))+v.L*.5*math.abs(dot2(v.dir, L))+v.W*.5*math.abs(dot2(q, L))
    local d = dot2(rel, L)
    if reach-math.abs(d) <= 0 then return end
    if reach-math.abs(d) < least then least, normal = reach-math.abs(d), vec(L.x, L.y, 0)*(d < 0 and -1 or 1) end
  end
  return normal
end

function S.near(v)
  if v.nearSnapshot ~= S.colliders or (v.pos.x-v.nearAt.x)^2+(v.pos.y-v.nearAt.y)^2 > 16 then
    local r, list = v.L+6, {}
    bucketEach(S.colliderBuckets, v.pos.x-r, v.pos.y-r, v.pos.x+r, v.pos.y+r, function(c) list[#list+1] = c end)
    v.near, v.nearAt, v.nearSnapshot = list, vec3(v.pos), S.colliders
  end
  return v.near
end
-- each(dt) runs before the mod's update, like physics that happened in that frame
function S.run(seconds, fps, each)
  local dt = 1/(fps or 60)
  local sub = math.max(1, math.floor(dt*2000+.5))
  local h = dt/sub
  for _ = 1, math.floor(seconds/dt+.5) do
    for _ = 1, sub do
      for _, v in ipairs(S.vehicles) do
        if not v.parked and not v.towed then
          for _, c in ipairs(S.near(v)) do
            if (v.pos.x-c.c.x)^2+(v.pos.y-c.c.y)^2 < (v.L+c.ha+c.hb)^2 then
              local n = touch(v, c)
              local into = n and -dot2(v.vel, n) or 0
              if into > 0 then
                v.contact = (v.contact or 0)+h
                v.vel = v.vel+n*math.min(into, 250*h)
              end
            end
          end
          v.pos = v.pos+v.vel*h
          pull(v)
        end
      end
    end
    if each then each(dt) end
    S.mod.onUpdate(dt, dt, dt)
  end
end
function S.speed(v) return v.vel:length() end

function S.reset()
  S.mod.resetWorld()
  S.statics, S.items, S.created, S.vehicles, S.logs, S.messages = {}, {}, {}, {}, {}, {}
  S.itemBuckets, S.colliderBuckets, S.colliders = {}, {}, {}
  S.reloads, S.rays = 0, 0
end
-- Call after placing objects: loads the "level".
function S.start() S.mod.reindex(); snapshot(); S.reloads = 0 end
function S.broken(o)
  for _, r in ipairs(S.mod._test.state().broken) do if r.obj == o or r.item == o then return r end end
end
function S.load(path)
  math.randomseed(7)
  package.path = 'mod/lua/?.lua;'..package.path -- the game resolves require('ge/extensions/...') from lua/
  S.mod = dofile(path or 'mod/lua/ge/extensions/destructibleWorld.lua')
  return S.mod
end
S.touch = touch
return S
