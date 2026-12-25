-- What stood on, hung from or was fixed to a broken object comes down after it.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local abs, min, max = math.abs, math.min, math.max
local INF = math.huge
local WAVE, WAVE_INTERVAL = 25, .3 -- every wave costs one rebuild of the level's collision
local CHECKS = 60                  -- objects looked at in one frame
local DROP = .8                    -- m of air below an object that count as no support
local V, dot, sub, clamp = DW.V, DW.dot, DW.sub, DW.clamp
local gridQuery, forestQuery, ensureFootprint, getObjId, strength = DW.gridQuery, DW.forestQuery, DW.ensureFootprint, DW.getObjId, DW.strength

local lost, falling, nextWave = {}, {}, 0

local function stillBroken(job) return job.rec.broken and job.rec.brokenAt == job.at end

-- Called for every broken object. by: vehicle that is to blame, nil for wind
local function lostSupport(rec, dir, by)
  local fp = rec.fp
  if not (fp and fp.c) or rec.cat.trunk or rec.cat.id == 'vegetation' or max(fp.ha, fp.hb) < .5 then return end
  lost[#lost+1] = { rec = rec, at = rec.brokenAt, dir = dir, by = by }
end

local function rayHitsOther(rec, x, y, top, bottom)
  local ok, hit = pcall(Engine.castRay, vec3(x, y, top), vec3(x, y, bottom), true, false)
  if not (ok and hit) then return false end
  local id = hit.obj and getObjId(hit.obj)
  -- All trees report the same forest object, so another tree cannot be told from this one.
  return not id or id ~= rec.id and not (DW.forestObj and id == getObjId(DW.forestObj))
end

-- Is there nothing left within reach below this object, nor right beside its foot?
local function unsupported(rec, x, y, bottom)
  if not (Engine and Engine.castRay) then return false end
  if core_terrain and core_terrain.getTerrainHeight then
    local ok, ground = pcall(core_terrain.getTerrainHeight, vec3(x, y, bottom))
    if ok and type(ground) == 'number' and ground > bottom-DROP then return false end
  end
  if rayHitsOther(rec, x, y, bottom-.03, bottom-DROP) then return false end
  -- A foot sunk into a floor starts below its surface. Look beside it as well.
  local fp = ensureFootprint(rec)
  for i = 0, 3 do
    local axis, half = i < 2 and fp.a or fp.b, (i < 2 and fp.ha or fp.hb)+.2
    if i%2 == 1 then half = -half end
    if rayHitsOther(rec, x+axis.x*half, y+axis.y*half, bottom+.6, bottom-DROP) then return false end
  end
  return true
end

-- A mesh to look at and one to crash into, at the same place
local function sameBox(a, b)
  local gap = 0
  for _, k in ipairs({ 'x', 'y', 'z' }) do gap = max(gap, abs(a.wmin[k]-b.wmin[k]), abs(a.wmax[k]-b.wmax[k])) end
  return gap < max(.4, .08*max(a.wmax.x-a.wmin.x, a.wmax.y-a.wmin.y, a.wmax.z-a.wmin.z))
end

-- Everything that may have been held by the broken object of this job
local function dependents(job)
  local rec, list = job.rec, {}
  local fp, lo, hi = rec.fp, rec.wmin, rec.wmax
  gridQuery(lo.x-.5, lo.y-.5, hi.x+.5, hi.y+.5, list)
  gridQuery(lo.x-.5, lo.y-.5, hi.x+.5, hi.y+.5, list, DW.decorGrid)
  if fp.maxDim > 2 then
    forestQuery((lo.x+hi.x)*.5, (lo.y+hi.y)*.5, lo.z, min(80, .5*math.sqrt((hi.x-lo.x)^2+(hi.y-lo.y)^2)), list, 400)
  end
  local found = {}
  for _, other in ipairs(list) do
    local p = other.cat.trunk and ensureFootprint(other).c or V(other.mx, other.my, 0)
    local off = V(p.x-fp.c.x, p.y-fp.c.y, 0)
    local bottom = other.cat.trunk and other.pos0 and max(other.pos0.z, other.wmin.z) or other.wmin.z
    if not other.broken and not other.falling and strength(other) < INF
      and abs(dot(off, fp.a)) <= fp.ha+.4 and abs(dot(off, fp.b)) <= fp.hb+.4 then
      local twin = other.collidable ~= rec.collidable and sameBox(other, rec)
      if other.decor or twin or other.fixture and not rec.fixture and fp.maxDim > 4 then
        if other.wmin.z > lo.z-.5 and other.wmax.z < hi.z+3 then found[#found+1] = { rec = other } end
      elseif bottom > lo.z+.5 and bottom < hi.z+.6 and (other.cat.trunk or ensureFootprint(other).maxDim <= 1.5*fp.maxDim+1) then
        found[#found+1] = { rec = other, x = p.x, y = p.y, bottom = bottom }
      end
    end
  end
  return found
end

-- Runs at the end of a frame, when the collision of what broke is gone.
local function settleSupport()
  local checks = CHECKS
  while lost[1] and checks > 0 do
    local job = lost[1]
    if stillBroken(job) then
      job.list = job.list or dependents(job)
      while job.list[1] and checks > 0 do
        local entry = table.remove(job.list)
        checks = checks-1
        if not entry.rec.broken and not entry.rec.falling and (not entry.bottom or unsupported(entry.rec, entry.x, entry.y, entry.bottom)) then
          entry.rec.falling = true
          falling[#falling+1] = { rec = entry.rec, job = job }
        end
      end
    else
      job.list = {}
    end
    if not job.list[1] then table.remove(lost, 1) end
  end
  if not falling[1] or DW.simTime < nextWave then return end
  nextWave = DW.simTime+WAVE_INTERVAL
  local rest = {}
  for i, entry in ipairs(falling) do
    if i > WAVE then rest[#rest+1] = entry
    else
      entry.rec.falling = nil
      if stillBroken(entry.job) then DW.breakObject(entry.rec, entry.job.dir, 1.5, .6, entry.job.by, nil, 'drop') end
    end
  end
  falling = rest
end

local function clearSupport()
  for _, entry in ipairs(falling) do entry.rec.falling = nil end
  lost, falling, nextWave = {}, {}, 0
end

DW.lostSupport, DW.settleSupport, DW.clearSupport = lostSupport, settleSupport, clearSupport
end
