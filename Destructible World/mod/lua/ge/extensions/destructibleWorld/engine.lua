-- Guarded access to the game. A missing or renamed function disables a feature, not the mod.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local settings, warnOnce, logTag = DW.settings, DW.warnOnce, DW.logTag
local V, P, len, norm, quatFromBasis = DW.V, DW.P, DW.len, DW.norm, DW.quatFromBasis

local function readField(obj, name) return obj:getField(name, 0) end
local function readMember(obj, name) return obj[name] end
local function getFieldStr(obj, name)
  local ok, v = pcall(readField, obj, name)
  if ok and v ~= nil and v ~= '' then return tostring(v) end
  ok, v = pcall(readMember, obj, name)
  if ok and v ~= nil and type(v) ~= 'function' and type(v) ~= 'userdata' then return tostring(v) end
  return ''
end

local function readBox(obj, method)
  local b = obj[method](obj)
  return P(b.minExtents), P(b.maxExtents)
end
local function callBox(obj, method)
  local ok, mn, mx = pcall(readBox, obj, method)
  if ok and mn and mx then return mn, mx end
  return nil
end

local function readID(obj) return obj:getID() end
local function readId(obj) return obj:getId() end
local function getObjId(obj)
  local ok, id = pcall(readID, obj)
  if ok and id then return id end
  ok, id = pcall(readId, obj)
  if ok and id then return id end
  return tostring(obj)
end

local function readPosition(obj) return P(obj:getPosition()) end
local function getPos(obj)
  local ok, p = pcall(readPosition, obj)
  if ok and p then return p end
  return nil
end

local function readScale(obj) return P(obj:getScale()) end
local function getScaleVec(obj)
  local ok, s = pcall(readScale, obj)
  if ok and s then return s end
  local str = getFieldStr(obj, 'scale')
  local x, y, z = str:match('([%-%d%.eE]+)%s+([%-%d%.eE]+)%s+([%-%d%.eE]+)')
  if x then return V(tonumber(x), tonumber(y), tonumber(z)) end
  return V(1, 1, 1)
end

local function validBasis(X, Y, Z)
  return X and Y and Z and len(X) > 0.5 and len(Y) > 0.5 and len(Z) > 0.5
end

local function readAxes(obj)
  local m = obj:getTransform()
  return P(m:getColumn(0)), P(m:getColumn(1)), P(m:getColumn(2))
end
local function getAxes(obj)
  local ok, X, Y, Z = pcall(readAxes, obj)
  if ok and validBasis(X, Y, Z) then return norm(X), norm(Y), norm(Z) end
  ok, X, Y, Z = pcall(function()
    local q = obj:getRotation()
    return P(q * vec3(1, 0, 0)), P(q * vec3(0, 1, 0)), P(q * vec3(0, 0, 1))
  end)
  if ok and validBasis(X, Y, Z) then return norm(X), norm(Y), norm(Z) end
  warnOnce('axes', 'Could not read object orientation; leaning/debris animation disabled for some objects')
  return nil
end

local poseMode -- cached working method
local function poseFromDir(obj, pos, Y, Z)
  local q = quatFromDir(vec3(Y.x, Y.y, Y.z), vec3(Z.x, Z.y, Z.z))
  obj:setPosRot(pos.x, pos.y, pos.z, q.x, q.y, q.z, q.w)
end
local function poseFromQuat(obj, pos, qx, qy, qz, qw) obj:setPosRot(pos.x, pos.y, pos.z, qx, qy, qz, qw) end
local function setPose(obj, pos, X, Y, Z)
  if poseMode ~= 'own' then
    if pcall(poseFromDir, obj, pos, Y, Z) then poseMode = 'quatFromDir'; return true end
  end
  if pcall(poseFromQuat, obj, pos, quatFromBasis(X, Y, Z)) then poseMode = 'own'; return true end
  warnOnce('pose', 'setPosRot unavailable; debris will not animate')
  return false
end

local function setHidden(obj, hidden)
  if not pcall(function() obj:setHidden(hidden) end) then
    pcall(function() obj.hidden = hidden end)
  end
end

local function setPosition(obj, p)
  return pcall(function() obj:setPosition(vec3(p.x, p.y, p.z)) end)
end

local function deleteObj(obj)
  pcall(function() obj:delete() end)
end

local function readSurface(p) return be:getSurfaceHeightBelow(vec3(p.x, p.y, p.z + 2)) end
local function surfaceHeight(p, fallback)
  local ok, h = pcall(readSurface, p)
  if ok and type(h) == 'number' and h > -1e6 and h <= p.z + 2.5 then return h end
  return fallback
end

local function reloadCollision()
  local clock = os.clockhp or os.clock
  local started = clock()
  local ok = pcall(function() be:reloadStaticCollision(false) end)
  if not ok then ok = pcall(function() be:reloadCollision() end) end
  DW.reloadCost = clock()-started
  if ok then DW.windBatchScale = DW.reloadCost >= .08 and 2 or 1 end
  if not ok then warnOnce('reload', 'Could not reload static collision; broken objects may stay solid') end
end

local function notify(msg)
  if not settings.notifyCollapses then return end
  pcall(function() ui_message(msg, 4, logTag) end)
end

local function readEditor() return editor and editor.isEditorActive and editor.isEditorActive() end
local function editorActive()
  local ok, a = pcall(readEditor)
  return ok and a
end

DW.getFieldStr, DW.callBox, DW.getObjId, DW.getPos, DW.getScaleVec, DW.validBasis, DW.getAxes =
  getFieldStr, callBox, getObjId, getPos, getScaleVec, validBasis, getAxes
DW.readAxes = readAxes
DW.setPose, DW.setHidden, DW.setPosition, DW.deleteObj, DW.surfaceHeight, DW.reloadCollision =
  setPose, setHidden, setPosition, deleteObj, surfaceHeight, reloadCollision
DW.notify, DW.editorActive = notify, editorActive
end
