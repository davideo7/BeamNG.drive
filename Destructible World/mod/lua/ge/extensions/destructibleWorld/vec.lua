-- Small vector and geometry helpers on plain tables, independent of engine types.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local abs, min, max, sqrt, sin, cos = math.abs, math.min, math.max, math.sqrt, math.sin, math.cos
local INF = math.huge

local function V(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
-- pcall gets fixed functions throughout the mod: a new closure on every call is garbage
-- the game has to collect, and LuaJIT cannot compile the code around it.
local function xyz(p) return p.x, p.y, p.z end
local function P(p)
  if p == nil then return nil end
  if type(p) == 'number' then return V(p, p, p) end
  local ok, x, y, z = pcall(xyz, p)
  if ok and type(x) == 'number' then return V(x, y, z) end
  return nil
end
local function set(t, x, y, z) t.x, t.y, t.z = x, y, z; return t end
local function add(a, b) return V(a.x + b.x, a.y + b.y, a.z + b.z) end
local function sub(a, b) return V(a.x - b.x, a.y - b.y, a.z - b.z) end
local function mul(a, s) return V(a.x * s, a.y * s, a.z * s) end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function cross(a, b) return V(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) end
local function len(a) return sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end
local function norm(a)
  local l = len(a)
  if l < 1e-9 then return V(0, 0, 0), 0 end
  return V(a.x / l, a.y / l, a.z / l), l
end
local function flat(a) return V(a.x, a.y, 0) end
local function clamp(x, lo, hi) if x < lo then return lo elseif x > hi then return hi end return x end
local UP = V(0, 0, 1)

-- Rodrigues rotation of v around unit axis k by angle a
local function rotate(v, k, a)
  if a == 0 then return V(v.x, v.y, v.z) end
  local c, s = cos(a), sin(a)
  local kxv = cross(k, v)
  local kdv = dot(k, v) * (1 - c)
  return V(v.x * c + kxv.x * s + k.x * kdv,
           v.y * c + kxv.y * s + k.y * kdv,
           v.z * c + kxv.z * s + k.z * kdv)
end

-- quaternion (x,y,z,w) from orthonormal basis columns X,Y,Z (standard convention)
local function quatFromBasis(X, Y, Z)
  local m00, m11, m22 = X.x, Y.y, Z.z
  local tr = m00 + m11 + m22
  local qx, qy, qz, qw
  if tr > 0 then
    local s = sqrt(tr + 1) * 2
    qw = 0.25 * s; qx = (Y.z - Z.y) / s; qy = (Z.x - X.z) / s; qz = (X.y - Y.x) / s
  elseif m00 > m11 and m00 > m22 then
    local s = sqrt(1 + m00 - m11 - m22) * 2
    qw = (Y.z - Z.y) / s; qx = 0.25 * s; qy = (Y.x + X.y) / s; qz = (Z.x + X.z) / s
  elseif m11 > m22 then
    local s = sqrt(1 + m11 - m00 - m22) * 2
    qw = (Z.x - X.z) / s; qx = (Y.x + X.y) / s; qy = 0.25 * s; qz = (Z.y + Y.z) / s
  else
    local s = sqrt(1 + m22 - m00 - m11) * 2
    qw = (X.y - Y.x) / s; qx = (Z.x + X.z) / s; qy = (Z.y + Y.z) / s; qz = 0.25 * s
  end
  return qx, qy, qz, qw
end

-------------------------------------------------------------------------------
-- Horizontal oriented-box sweep with an optional vertical overlap interval.
-------------------------------------------------------------------------------
-- vehicle: center vc, unit axes vp (forward) vq (right), half extents ve, vf, velocity vel
-- object:  center oc, unit axes oa, ob, half extents oha, ohb
-- returns tEnter, tExit, contactAxis (unit, along motion), closingSpeed  or nil
local sweptOBB
do
local axes = {}
function sweptOBB(vc, vp, vq, ve, vf, vel, oc, oa, ob, oha, ohb, T, zmin, zmax, bottom, top)
  axes[1], axes[2], axes[3], axes[4] = oa, ob, vp, vq
  local tEnter, tExit = -INF, INF
  local nAxis, nS
  for i = 1, 4 do
    local L = axes[i]
    local rO = oha * abs(oa.x * L.x + oa.y * L.y) + ohb * abs(ob.x * L.x + ob.y * L.y)
    local rV = ve * abs(vp.x * L.x + vp.y * L.y) + vf * abs(vq.x * L.x + vq.y * L.y)
    local R = rO + rV
    local d = (vc.x - oc.x) * L.x + (vc.y - oc.y) * L.y
    local s = vel.x * L.x + vel.y * L.y
    local t0, t1
    if abs(s) < 1e-6 then
      if abs(d) > R then return nil end
      t0, t1 = -INF, INF
    else
      t0 = (-R - d) / s
      t1 = (R - d) / s
      if t0 > t1 then t0, t1 = t1, t0 end
    end
    if t0 > tEnter then tEnter = t0; nAxis = L; nS = s end
    if t1 < tExit then tExit = t1 end
    if tEnter > tExit then return nil end
  end
  if zmin then
    local vz = vel.z
    if abs(vz) < 1e-6 then
      if zmax < bottom or zmin > top then return nil end
    else
      local a, b = (bottom-zmax)/vz, (top-zmin)/vz
      if a > b then a,b = b,a end
      if a > tEnter then tEnter, nAxis, nS = a, UP, vz end
      tExit = min(tExit,b)
      if tEnter > tExit then return nil end
    end
  end
  if tExit < 0 or tEnter > T then return nil end
  local dir, closing
  if nAxis and tEnter >= 0 then
    local sg = nS >= 0 and 1 or -1
    dir = V(nAxis.x * sg, nAxis.y * sg, (nAxis.z or 0) * sg)
    closing = abs(nS)
  else
    -- already overlapping: use direction from vehicle toward object
    dir = V(oc.x - vc.x, oc.y - vc.y, 0)
    local l = len(dir)
    if l < 1e-9 then dir.x, dir.y = 0, 0 else dir.x, dir.y = dir.x / l, dir.y / l end
    closing = max(0, vel.x * dir.x + vel.y * dir.y)
  end
  return tEnter, tExit, dir, closing
end
end

DW.V, DW.P, DW.add, DW.sub, DW.mul, DW.dot, DW.cross, DW.len, DW.norm, DW.flat, DW.clamp, DW.UP, DW.rotate, DW.quatFromBasis =
  V, P, add, sub, mul, dot, cross, len, norm, flat, clamp, UP, rotate, quatFromBasis
DW.sweptOBB, DW.set = sweptOBB, set
end
