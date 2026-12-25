-- Tells the player what an object is taken for and what it would take to break it.
-- Runs only while its page of the settings window is open.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local min, max, sqrt = math.min, math.max, math.sqrt
local INF = math.huge
local RANGE, VIEW_RANGE = 30, 250
local M = DW.api
local settings = DW.settings
local V, P, dot, len, norm, flat, clamp, getObjId, getFieldStr, gridQuery, forestQuery, ensureFootprint, health, strength =
  DW.V, DW.P, DW.dot, DW.len, DW.norm, DW.flat, DW.clamp, DW.getObjId, DW.getFieldStr, DW.gridQuery, DW.forestQuery, DW.ensureFootprint, DW.health, DW.strength

local labels = {
  traffic_signal = 'Traffic light', sign = 'Sign', billboard = 'Billboard', cone = 'Cone or barrel', guardrail = 'Guardrail',
  concrete_barrier = 'Concrete barrier', barrier = 'Barrier or bollard', hydrant = 'Hydrant', fence = 'Fence', glass = 'Window',
  vegetation = 'Bush or plant', pole = 'Pole or lamp post', tree = 'Tree', heavy_prop = 'Heavy object', prop = 'Small object',
  rock = 'Boulder', large_structure = 'Very large building', wall = 'Wall', structure = 'Building',
  bridge = 'Bridge, tunnel or dock', cliff = 'Rock face', ramp = 'Ramp or stairs', ground = 'Road or ground piece',
  generic_small = 'Small object (judged by size)', generic_medium = 'Object (judged by size)', generic_tall = 'Post or column (judged by size)',
  generic_structure = 'Building (judged by size)', generic_large = 'Large building (judged by size)',
}
local function categoryLabel(id) return labels[id] or id end
local function fileName(shape) return ((shape or ''):match('([^/\\]+)$') or '') end
local function speedText(speed) return string.format('%.0f km/h (%.0f mph)', speed*3.6, speed*2.23694) end

local function playerVehicle()
  local ok, vehicle = pcall(function() return be:getPlayerVehicle(0) end)
  return ok and vehicle or nil
end

-- The least speed (m/s) at which this vehicle breaks the object in a direct hit. These are
-- the conditions of impacts.lua, where a light shed gives way to a hole of the car's size.
local function breakSpeed(rec, vs)
  local left = max(0, health(rec))
  local mass = vs.mass*vs.factor
  local speed = sqrt(2*left/mass)
  if rec.shellBaseEnergy then
    local d = vs.dims
    local patch = 32000+18000*min(4, min(d.L, d.W)*d.H)
    speed = min(speed, sqrt(3*patch*left/rec.shellBaseEnergy/mass))
  end
  return max(speed, settings.minImpactSpeed)
end

-- Returns a verdict in words, and the speed that is needed when there is one.
local function judge(rec, vs)
  if rec.broken then return 'Already broken.' end
  if DW.isProtected(rec) then return 'Protected: it never breaks.' end
  local group = DW.groupOf(rec.cat.id)
  if not settings[group.on] then return group.label..' are switched off, so it never breaks.' end
  if rec.unbreakable then return 'The game does not let this one be removed.' end
  if not vs then return 'Get into a vehicle to compare.' end
  local need, speed = breakSpeed(rec, vs), len(vs.vel)
  if speed < 1 then return 'You are standing still.', need end
  if speed >= need then return 'It would break at your current speed.', need end
  local yield = strength(rec)*(rec.material and rec.material.yield or .035)
  if settings.damageAccumulation and speed >= settings.minImpactSpeed and .5*vs.mass*vs.factor*speed*speed > yield then
    return rec.cat.lean and 'It would bend but hold at your current speed.' or 'It would be damaged but hold at your current speed.', need
  end
  return 'It would hold at your current speed.', need
end

-- What a ray meets first: a record, or the shape file of an object the mod leaves alone.
local function lookAlong(from, to, records, terrain)
  local ok, hit = pcall(Engine.castRay, from, to, terrain, false)
  if not (ok and hit and hit.obj) then return end
  local id, p = getObjId(hit.obj), P(hit.pt)
  if DW.forestObj and id == getObjId(DW.forestObj) then
    local best, nearest = nil, INF
    for _, rec in ipairs(records(p)) do
      if rec.kind == 'forest' then
        local d = (rec.pos.x-p.x)^2+(rec.pos.y-p.y)^2
        if d < nearest then best, nearest = rec, d end
      end
    end
    return best, nil, p
  end
  for _, rec in ipairs(records(p)) do if rec.kind == 'static' and rec.id == id then return rec, nil, p end end
  for _, d in ipairs(DW.debrisList) do if d.obj and getObjId(d.obj) == id then return end end
  local shape = getFieldStr(hit.obj, 'shapeName')
  if shape ~= '' then return nil, shape, p end
end

local function recordsAround(p, reach)
  return forestQuery(p.x, p.y, p.z, reach, gridQuery(p.x-reach, p.y-reach, p.x+reach, p.y+reach, {}))
end

-- Closest breakable object, where straight ahead counts as closer than beside or behind.
local function nearVehicle(vehicle)
  local pos, dir = P(vehicle:getPosition()), norm(flat(P(vehicle:getDirectionVector())))
  local records = recordsAround(pos, RANGE)
  local best, least = nil, INF
  local function score(p)
    local away, distance = norm(V(p.x-pos.x, p.y-pos.y, 0))
    return distance*(2-dot(away, dir))
  end
  for _, rec in ipairs(records) do
    local s = score(rec.cat.trunk and rec.pos or V(clamp(pos.x, rec.wmin.x, rec.wmax.x), clamp(pos.y, rec.wmin.y, rec.wmax.y), 0))
    if s < least then best, least = rec, s end
  end
  local z = pos.z+.7
  local rec, shape, p = lookAlong(vec3(pos.x, pos.y, z), vec3(pos.x+dir.x*RANGE, pos.y+dir.y*RANGE, z), function() return records end, false)
  if rec then return rec end
  if shape and score(p) < least then return nil, shape end
  return best
end

-- Rays pass through objects without collision, so those are found by their outline.
-- Returns the nearest one that the view line enters, and how far away.
local function outlineInView(from, dir, range)
  local best, nearest = nil, range
  for _, rec in pairs(DW.known) do
    if rec and rec.collidable == false and not rec.broken then
      local x, y = rec.mx-from.x, rec.my-from.y
      local along = clamp(x*dir.x+y*dir.y+((rec.wmin.z+rec.wmax.z)*.5-from.z)*dir.z, 0, range)
      if (x-dir.x*along)^2+(y-dir.y*along)^2 <= (rec.reach+1)^2 then
        local fp = ensureFootprint(rec)
        local rel = V(from.x-fp.c.x, from.y-fp.c.y, 0)
        local enter, leave = -INF, INF
        for i = 1, 3 do
          local p, s, lo, hi
          if i == 3 then p, s, lo, hi = from.z, dir.z, rec.wmin.z-.05, rec.wmax.z+.05
          else
            local axis, half = i == 1 and fp.a or fp.b, (i == 1 and fp.ha or fp.hb)+.05
            p, s, lo, hi = dot(rel, axis), dir.x*axis.x+dir.y*axis.y, -half, half
          end
          if math.abs(s) < 1e-6 then
            if p < lo or p > hi then enter = INF end
          else
            local t0, t1 = (lo-p)/s, (hi-p)/s
            enter, leave = max(enter, min(t0, t1)), min(leave, max(t0, t1))
          end
        end
        -- Not one that the camera is inside of
        if enter > 0 and enter <= leave and enter < nearest then best, nearest = rec, enter end
      end
    end
  end
  return best, nearest
end

local function inView()
  local ok, from, dir = pcall(function() return P(core_camera.getPosition()), P(core_camera.getQuat()*vec3(0, 1, 0)) end)
  if not (ok and from and dir) then return end
  local start, stop = vec3(from.x, from.y, from.z), vec3(from.x+dir.x*VIEW_RANGE, from.y+dir.y*VIEW_RANGE, from.z+dir.z*VIEW_RANGE)
  local rec, shape = lookAlong(start, stop, function(p) return recordsAround(p, 3) end, true)
  local reach = VIEW_RANGE
  local ok2, hit = pcall(Engine.castRay, start, stop, true, false)
  if ok2 and hit and hit.pt then reach = len(V(hit.pt.x-from.x, hit.pt.y-from.y, hit.pt.z-from.z)) end
  -- What is fixed to a solid object belongs to it, what stands in front of it does not.
  local other, distance = outlineInView(from, dir, reach+.3)
  if other and (not rec or distance < reach-1) then return other end
  return rec, shape
end

-- mode: 'vehicle' (in front of or nearest to the player's vehicle) or 'camera' (centre of
-- the view). Returns nil when there is nothing, else a table with texts and the shape file.
function M.inspect(mode)
  if not DW.indexed then return end
  local vehicle = playerVehicle()
  local rec, shape
  if mode == 'camera' then rec, shape = inView()
  elseif vehicle then rec, shape = nearVehicle(vehicle) end
  if not rec then
    if not shape then return end
    return { shape = shape, name = fileName(shape), kind = 'Not breakable', breakable = false,
      verdict = settings.affectStatics and settings.affectStructures and 'This is an invisible object.'
        or 'Some kinds of objects are switched off on the Advanced page.' }
  end
  local vs = vehicle and DW.vehStates[getObjId(vehicle)]
  local verdict, need = judge(rec, vs)
  local full, left = strength(rec), health(rec)
  local info = { rec = rec, shape = rec.shape, name = fileName(rec.shape), kind = categoryLabel(rec.cat.id), category = rec.cat.id,
    group = DW.groupOf(rec.cat.id).id, breakable = true, protected = DW.isProtected(rec), verdict = verdict, needed = need }
  if full < INF then
    info.strength = string.format('Strength: %.1f kJ', full/1000)
    if rec.damage > 0 then info.strength = info.strength..string.format(', worn down to %.1f kJ', max(0, left)/1000) end
  end
  if need then
    info.advice = need > 140 and (settings.damageAccumulation and 'Too strong for one hit by this vehicle. Several hard hits, a heavier vehicle or Demolish bring it down.'
      or 'Too strong for this vehicle. A heavier one or Demolish brings it down.') or 'Breaks in a direct hit from about '..speedText(need)..'.'
  end
  return info
end

-- Break what M.inspect finds, however strong it is. Protected kinds stay whole.
function M.demolish(mode)
  if not DW.available or DW.editorActive() then return false end
  local info = M.inspect(mode or 'camera')
  if not info or not info.rec then
    DW.notify('Nothing to demolish there.')
    return false
  end
  local rec, vehicle = info.rec, playerVehicle()
  if strength(rec) == INF then
    DW.notify(info.name..' is protected or switched off.')
    return false
  end
  local ok, dir = pcall(function() return norm(flat(P(core_camera.getQuat()*vec3(0, 1, 0)))) end)
  if not ok or len(dir) < .5 then dir = V(0, 1, 0) end
  return DW.breakObject(rec, dir, 8, .6, vehicle and getObjId(vehicle)) == true
end

-- Outline of the object the window is talking about
local outlined, corners
function DW.outline(rec)
  if not rec or rec.broken then outlined = nil return end
  pcall(function()
    if outlined ~= rec then
      local fp = ensureFootprint(rec)
      outlined, corners = rec, {}
      for i = 0, 7 do
        local a = ((i%4 == 0 or i%4 == 3) and 1 or -1)*(fp.ha+.05)
        local b = (i%4 < 2 and 1 or -1)*(fp.hb+.05)
        corners[i+1] = vec3(fp.c.x+fp.a.x*a+fp.b.x*b, fp.c.y+fp.a.y*a+fp.b.y*b, i < 4 and rec.wmin.z+.05 or rec.wmax.z)
      end
      corners.color = ColorF(1, .8, .1, 1)
    end
    for i = 1, 4 do
      debugDrawer:drawLine(corners[i], corners[i%4+1], corners.color)
      debugDrawer:drawLine(corners[i+4], corners[i%4+5], corners.color)
      debugDrawer:drawLine(corners[i], corners[i+4], corners.color)
    end
  end)
end

DW.categoryLabel, DW.fileName, DW.speedText = categoryLabel, fileName, speedText
end
