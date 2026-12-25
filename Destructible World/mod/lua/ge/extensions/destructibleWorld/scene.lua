-- Index of the breakable objects of the level: TSStatic objects and forest items.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local abs, min, max, sqrt, floor = math.abs, math.min, math.max, math.sqrt, math.floor
local INF = math.huge
local KEEP = 15 -- s that forest records nobody uses are kept
local CELL = 16 -- spatial grid cell size (m)
local HUGE = 400 -- m, larger objects are kept in a list instead of thousands of cells
local WOOD = 8 -- the same for the forest, which is read cell by cell
local FLIMSY_ENERGY = 20000 -- J, above this even a 'sign' is a gantry that causes a real crash
local settings, warnOnce = DW.settings, DW.warnOnce
local V, P, add, mul, len, norm, flat, clamp, categoriesById, lightShellName, materialFor, computeEnergy, classify =
  DW.V, DW.P, DW.add, DW.mul, DW.len, DW.norm, DW.flat, DW.clamp, DW.categoriesById, DW.lightShellName, DW.materialFor, DW.computeEnergy, DW.classify
local getFieldStr, callBox, getObjId, getPos, getScaleVec, validBasis, getAxes, readAxes =
  DW.getFieldStr, DW.callBox, DW.getObjId, DW.getPos, DW.getScaleVec, DW.validBasis, DW.getAxes, DW.readAxes

local queryStamp = 0

local function hasWorldChanges()
  return #DW.brokenList > 0 or #DW.damagedList > 0 or #DW.debrisList > 0 or #DW.repairList > 0
end

local function gridInsert(rec, minx, miny, maxx, maxy, g)
  g = g or DW.grid
  if max(maxx-minx, maxy-miny) > HUGE then
    g.huge = g.huge or {}
    g.huge[#g.huge+1] = rec
    return
  end
  for cx = floor(minx / CELL), floor(maxx / CELL) do
    local col = g[cx]
    if not col then col = {}; g[cx] = col end
    for cy = floor(miny / CELL), floor(maxy / CELL) do
      local cell = col[cy]
      if not cell then cell = {}; col[cy] = cell end
      cell[#cell + 1] = rec
    end
  end
end

-- With x, y and r only the objects that reach into that circle
local function gridQuery(minx, miny, maxx, maxy, out, g, x, y, r)
  g = g or DW.grid
  local size = g.size or CELL
  queryStamp = queryStamp + 1
  for cx = floor(minx / size), floor(maxx / size) do
    local col = g[cx]
    if col then
      for cy = floor(miny / size), floor(maxy / size) do
        local cell = col[cy]
        if cell then
          for i = 1, #cell do
            local rec = cell[i]
            if rec.qstamp ~= queryStamp and not rec.broken then
              rec.qstamp = queryStamp
              if not r or (rec.mx-x)^2+(rec.my-y)^2 <= (r+rec.reach)^2 then out[#out + 1] = rec end
            end
          end
        end
      end
    end
  end
  for _, rec in ipairs(g.huge or {}) do
    if not rec.broken and rec.wmin.x <= maxx and rec.wmax.x >= minx and rec.wmin.y <= maxy and rec.wmax.y >= miny then out[#out+1] = rec end
  end
  return out
end

-------------------------------------------------------------------------------
-- Static objects (TSStatic)
-------------------------------------------------------------------------------
local function getStaticObjects()
  if type(getObjectsByClass) == 'function' then
    local ok, list = pcall(getObjectsByClass, 'TSStatic')
    if ok and type(list) == 'table' and #list > 0 then return list end
  end
  local out = {}
  local ok, names = pcall(function() return scenetree.findClassObjects('TSStatic') end)
  if ok and type(names) == 'table' then
    for _, n in ipairs(names) do
      local o
      pcall(function() o = scenetree.findObject(n) end)
      if not o and tonumber(n) then pcall(function() o = scenetree.findObjectById(tonumber(n)) end) end
      if o then out[#out + 1] = o end
    end
  end
  return out
end

local function readName(obj) return obj:getName() end

-- What the file name alone says about an object. A level repeats few files many times.
local shapeInfo = {}
local function infoFor(shape)
  local info = shapeInfo[shape]
  if info then return info end
  local path = shape:lower()
  local file = path:match('([^/\\]+)$') or ''
  local function has(text) return file:find(text,1,true) ~= nil end
  info = {
    file = file,
    -- These stock single-post signs have a rendered steel stem at their local
    -- origin. Some levels use Collision Mesh even though the DAE only has LODs.
    streetPost = file == 's_sign_busstop.dae'
      or path:find('/signs_usa/',1,true) and (file == 'sign_stop.dae'
        or file:match('^sign_speedlimit_%d+%.dae$') or file:match('^sign_bend_%a+%.dae$')
        or file:match('^sign_chevron_%a+%.dae$')) and true or false,
    -- Windows, doors and pillars from the game's kits for house fronts
    fixture = path:find('/building_architect_modules/',1,true) ~= nil or path:find('/architecture/modular/',1,true) ~= nil,
    lightShell = lightShellName(file) and not (has('concrete') or has('masonry') or has('brick')),
    railTerminal = has('end'),
  }
  shapeInfo[shape] = info
  return info
end

-- Returns nil and the reason for an object that cannot break.
local function makeStaticRecord(obj)
  local shape = getFieldStr(obj, 'shapeName')
  if shape == '' then return nil, 'no shape' end
  -- Rubble of this mod, and the storm of Tornado Pursuit
  if shape:lower():find('art/destructibleworld/',1,true) or shape:lower():find('art/tornadopursuit/',1,true) then return nil, 'part of a mod' end
  local solid = getFieldStr(obj, 'collisionType'):lower() ~= 'none'
  local hidden = getFieldStr(obj, 'hidden')
  if hidden == '1' or hidden == 'true' then return nil, 'invisible' end
  local wmin, wmax = callBox(obj, 'getWorldBox')
  if not wmin then return nil, 'no size' end
  local dx, dy, dz = wmax.x - wmin.x, wmax.y - wmin.y, wmax.z - wmin.z
  -- How far it extends over the ground. A pole that lies on its side is long that way.
  local reach = sqrt(dx*dx+dy*dy)*.5+.1
  -- Turning a fence or wall on the map must not inflate its material volume.
  local lo,hi = callBox(obj,'getObjBox')
  if lo then
    local scale = getScaleVec(obj)
    local sx,sy,sz = abs((hi.x-lo.x)*scale.x),abs((hi.y-lo.y)*scale.y),abs((hi.z-lo.z)*scale.z)
    if sx > .001 and sy > .001 and sz > .001 then dx,dy,dz=sx,sy,sz end
    reach = min(reach,sqrt(dx*dx+dy*dy+dz*dz)*.5+.1)
  end
  local name = shape
  local ok, n = pcall(readName, obj)
  if ok and n then name = name .. ' ' .. tostring(n) end
  name = name .. ' ' .. getFieldStr(obj, 'internalName')
  local cat, energy, guessed = classify(name, dx, dy, dz)
  if not cat then return nil, energy end
  local id = getObjId(obj)
  local info = infoFor(shape)
  local material = materialFor(cat,info.file)
  local override = settings.categoryOverrides and settings.categoryOverrides[cat.id]
  -- An explicit per-category energy is already the requested final base strength.
  if material and material.stiffness and not (type(override)=='table' and type(override.energy)=='number') then
    energy = min(energy*material.stiffness, DW.MOST_ENERGY)
  end
  local flimsy = cat.flimsy and energy <= FLIMSY_ENERGY
  local lightShell = cat.id == 'structure' and max(dx,dy) <= 24 and dz <= 8 and info.lightShell
  return {
    kind = 'static', obj = obj, id = id, key = 's' .. tostring(id), cat = cat, energy = energy,
    shellBaseEnergy = lightShell and max(cat.min, cat.perM3*dx*dy*dz) or nil, material = material,
    streetPost = cat.id == 'sign' and info.streetPost or nil,
    railTerminal = cat.id == 'guardrail' and info.railTerminal,
    -- Something you can drive through only breaks by itself if it is clear what and where
    -- it is. The rest, such as decoration on a building, comes down with what carries it.
    fixture = info.fixture,
    collidable = solid, decor = not solid and (guessed or cat.id == 'glass' or max(dx,dy) > 60 or not (flimsy or cat.trunk or max(dx,dy) < 1.5)) or nil,
    -- Vehicles drive on it, or land on it after a jump.
    floor = cat.massive or cat.structure and min(dx,dy) > 12 or nil,
    shape = shape, wmin = wmin, wmax = wmax, damage = 0, name = name, flimsy = flimsy,
    mx = (wmin.x+wmax.x)*.5, my = (wmin.y+wmax.y)*.5, reach = reach,
  }
end

-- oriented footprint, computed lazily
local function trunkRadius(h)
  return clamp(0.015 * h + 0.05, 0.08, 0.6)
end

local function ensureFootprint(rec)
  if rec.fp then return rec.fp end
  local fp = { zmin = rec.wmin.z, zmax = rec.wmax.z }
  local pos = rec.kind == 'static' and getPos(rec.obj) or rec.pos
  local X, Y, Z
  if rec.kind == 'static' then X, Y, Z = getAxes(rec.obj) else X, Y, Z = rec.X, rec.Y, rec.Z end
  rec.pos0, rec.X0, rec.Y0, rec.Z0 = pos, X, Y, Z
  local h = rec.wmax.z - rec.wmin.z
  if rec.cat.trunk and pos then
    local r = rec.trunkR or trunkRadius(h)
    fp.c = V(pos.x, pos.y, 0); fp.a = V(1, 0, 0); fp.b = V(0, 1, 0); fp.ha = r; fp.hb = r
  else
    local omin, omax
    if rec.kind == 'static' then omin, omax = callBox(rec.obj, 'getObjBox') end
    local fa, fb = X and norm(flat(X)), Y and norm(flat(Y))
    if omin and pos and X and len(fa) > 0.5 and len(fb) > 0.5 then
      local s = getScaleVec(rec.obj)
      local cx, cy, cz = (omin.x + omax.x) * 0.5 * s.x, (omin.y + omax.y) * 0.5 * s.y, (omin.z + omax.z) * 0.5 * s.z
      local c = add(add(add(pos, mul(X, cx)), mul(Y, cy)), mul(Z, cz))
      fp.c = V(c.x, c.y, 0); fp.a = fa; fp.b = fb
      fp.ha = abs(omax.x - omin.x) * 0.5 * abs(s.x)
      fp.hb = abs(omax.y - omin.y) * 0.5 * abs(s.y)
    else
      fp.c = V((rec.wmin.x + rec.wmax.x) * 0.5, (rec.wmin.y + rec.wmax.y) * 0.5, 0)
      fp.a = V(1, 0, 0); fp.b = V(0, 1, 0)
      fp.ha = (rec.wmax.x - rec.wmin.x) * 0.5; fp.hb = (rec.wmax.y - rec.wmin.y) * 0.5
    end
  end
  fp.maxDim = 2 * max(fp.ha, fp.hb)
  -- Vehicles collide with the trunk, so there is nothing to check under the crown.
  if rec.cat.trunk and pos then rec.mx, rec.my, rec.reach = pos.x, pos.y, fp.ha*1.5+.1 end
  rec.fp = fp
  return fp
end

-- Makes an object breakable. Returns its record, or nil and the reason why it is not.
local function addStatic(obj)
  local ok, rec, why = pcall(makeStaticRecord, obj)
  if not ok then rec, why = nil, 'unreadable' end
  local id = getObjId(obj)
  if id then DW.known[id] = rec or false end
  if not rec then return nil, why end
  gridInsert(rec, rec.wmin.x, rec.wmin.y, rec.wmax.x, rec.wmax.y, rec.decor and DW.decorGrid or nil)
  DW.staticCount = DW.staticCount + 1
  return rec
end

local function indexStatics()
  DW.grid, DW.decorGrid, DW.known = {}, {}, {}
  DW.staticCount = 0
  shapeInfo = {}
  if not settings.affectStatics then return end
  for _, obj in ipairs(getStaticObjects()) do addStatic(obj) end
end

-- Missions bring objects of their own while the level is running, and take them away again.
local function updateStatics()
  if not DW.indexed or not settings.affectStatics then return end
  local objs, present = getStaticObjects(), {}
  if #objs == 0 then return end
  for _, obj in ipairs(objs) do
    local id = getObjId(obj)
    if id then
      present[id] = true
      if DW.known[id] == nil then addStatic(obj) end -- false: rubble of this mod, or cannot break
    end
  end
  for id, rec in pairs(DW.known) do
    if not present[id] then
      DW.known[id] = nil
      -- Nothing looks at a broken record any more.
      if rec and not rec.broken then rec.broken = true; DW.staticCount = DW.staticCount-1 end
    end
  end
end

-------------------------------------------------------------------------------
-- Forest items (trees, bushes placed with the forest tool)
-------------------------------------------------------------------------------
local function findForest()
  DW.forestObj, DW.forestData, DW.forestMode = nil, nil, nil
  DW.forestCache, DW.forestAll = {}, nil
  local ok, f = pcall(function() return core_forest and core_forest.getForestObject and core_forest.getForestObject() end)
  if not (ok and f) then
    pcall(function()
      local names = scenetree.findClassObjects('Forest')
      for _, n in ipairs(names or {}) do
        f = scenetree.findObject(n) or (tonumber(n) and scenetree.findObjectById(tonumber(n)))
        if f then break end
      end
    end)
  end
  if not f then return end
  DW.forestObj = f
  local okd, d = pcall(function() return f:getData() end)
  if okd and d then DW.forestData = d end
end

local function readDataID(data) return data:getID() end
local function itemDataInfo(data)
  if not data then return nil end
  local okId, idk = pcall(readDataID, data)
  local cacheKey = okId and idk or tostring(data)
  local info = DW.forestDataCache[cacheKey]
  if info then return info end
  local shape = getFieldStr(data, 'shapeFile')
  if shape == '' then shape = getFieldStr(data, 'shapeName') end
  local name = shape
  local ok, n = pcall(readName, data)
  if ok and n then name = name .. ' ' .. tostring(n) end
  local radius = tonumber(getFieldStr(data, 'radius'))
  local collision = getFieldStr(data, 'collidable'):lower()
  info = { shape = shape, name = name, radius = radius, collidable = collision ~= '0' and collision ~= 'false' }
  DW.forestDataCache[cacheKey] = info
  return info
end

local function touchesCell(lo, hi, cx, cy)
  local x, y = cx*WOOD, cy*WOOD
  return hi.x >= x and lo.x <= x+WOOD and hi.y >= y and lo.y <= y+WOOD
end

local makeForestRecord, forgetForestCells
local recordsMade = 0 -- how many forest records were built so far
do
local function readKey(item) return item:getKey() end
local function readData(item) return item:getData() end
local function readItemScale(item) return item:getScale() end
-- Records of trees left far behind are rebuilt when a vehicle comes back to them.
local forestCount, forestLimit = 0, 2000
local function forgetForestRecords()
  forestCount = 0
  for key,rec in pairs(DW.forestCache) do
    if rec.damage == 0 and not rec.broken and not rec.unbreakable and not rec.big and DW.simTime-rec.used > KEEP then DW.forestCache[key] = nil
    else forestCount = forestCount+1 end
  end
  forestLimit = max(2000,forestCount*2)
  forgetForestCells()
end

-- With cx and cy: nil for an item that does not touch this grid cell, without reading all of it
function makeForestRecord(item, cx, cy)
  local okk, k = pcall(readKey, item)
  local key = okk and k and ('f'..tostring(k))
  local rec = key and DW.forestCache[key]
  if rec then rec.item, rec.used = item, DW.simTime; return rec end
  local pos = P(item:getPosition())
  if not pos then return nil end
  if not key then
    key = string.format('f%.2f_%.2f_%.2f', pos.x, pos.y, pos.z)
    rec = DW.forestCache[key]
    if rec then rec.item, rec.used = item, DW.simTime; return rec end
  end
  local wmin, wmax
  if cx and (floor(pos.x/WOOD) ~= cx or floor(pos.y/WOOD) ~= cy) then
    wmin, wmax = callBox(item, 'getWorldBox')
    if not (wmin and touchesCell(wmin,wmax,cx,cy)) then return nil end
  end
  recordsMade = recordsMade+1
  local okd, data = pcall(readData, item)
  local info = itemDataInfo(okd and data or nil) or { shape = '', name = 'tree' }
  local oks, scale = pcall(readItemScale, item)
  local sv = P(oks and scale or 1) or V(1, 1, 1)
  if not wmin then wmin, wmax = callBox(item, 'getWorldBox') end
  if not wmin then
    local h = 8 * sv.z
    wmin, wmax = V(pos.x - 2, pos.y - 2, pos.z), V(pos.x + 2, pos.y + 2, pos.z + h)
  end
  local dx, dy, dz = wmax.x - wmin.x, wmax.y - wmin.y, wmax.z - wmin.z
  local name = info.name
  if forestCount >= forestLimit then forgetForestRecords() end
  forestCount = forestCount+1
  -- forest items are almost always vegetation; treat unknown tall ones as trees
  local cat, energy, guessed = classify(name, dx, dy, dz)
  if cat and guessed then
    if dz > 2.5 then cat = categoriesById.tree else cat = categoriesById.vegetation end
    local override = settings.categoryOverrides and settings.categoryOverrides[cat.id]
    if type(override) == 'table' and override.disabled then cat = nil else energy = computeEnergy(cat, dx, dy, dz) end
  end
  if not cat then DW.forestCache[key] = { ignored = true, key = key, used = DW.simTime, damage = 0 }; return DW.forestCache[key] end
  local X, Y, Z
  local oka, a, b, c = pcall(readAxes, item)
  if oka and validBasis(a, b, c) then X, Y, Z = norm(a), norm(b), norm(c) else X, Y, Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1) end
  rec = {
    kind = 'forest', fixture = infoFor(info.shape).fixture, item = item, key = key, cat = cat, energy = energy, shape = info.shape,
    data = okd and data or nil, pos = pos, X = X, Y = Y, Z = Z, scale = sv,
    wmin = wmin, wmax = wmax, damage = 0, name = name, collidable = info.collidable, used = DW.simTime,
    flimsy = cat.flimsy and energy <= FLIMSY_ENERGY, floor = cat.massive or cat.structure and min(dx,dy) > 12 or nil,
    mx = (wmin.x+wmax.x)*.5, my = (wmin.y+wmax.y)*.5, reach = sqrt(dx*dx+dy*dy)*.5+.1,
  }
  if cat.trunk and info.radius and info.radius > 0.05 and info.radius < 2 then
    -- The datablock's radius is a planting radius, a metre by default. A trunk that
    -- wide would report the hit long before the car reaches the wood.
    rec.trunkR = clamp(info.radius * sv.x, 0.08, 2.5*trunkRadius(dz))
  end
  DW.forestCache[key] = rec
  return rec
end
end

local function itemsInCircle(x, y, z, r) return DW.forestData:getItemsCircle(vec3(x, y, z), r) end

local surveyForest, bigItems
local function forestQuery(cx, cy, cz, r, out, limit)
  if not DW.forestData or not settings.affectForest then return out end
  if bigItems() then gridQuery(cx-r,cy-r,cx+r,cy+r,out,bigItems(),cx,cy,r) end
  local items
  if DW.forestMode == nil or DW.forestMode == 'circle' then
    local ok, res = pcall(itemsInCircle, cx, cy, cz, r)
    if ok and type(res) == 'table' then DW.forestMode = 'circle'; items = res
    elseif DW.forestMode == nil then DW.forestMode = 'all' end
  end
  if DW.forestMode == 'all' then
    if not DW.forestAll then
      DW.forestAll = {}
      local ok, all = pcall(function() return DW.forestData:getItems() end)
      if ok and type(all) == 'table' then
        for _, it in ipairs(all) do
          local okr, rec = pcall(makeForestRecord, it)
          if okr and rec and not rec.ignored then
            if rec.cat.trunk then gridInsert(rec, rec.pos.x - 1, rec.pos.y - 1, rec.pos.x + 1, rec.pos.y + 1, DW.forestAll)
            else gridInsert(rec, rec.wmin.x, rec.wmin.y, rec.wmax.x, rec.wmax.y, DW.forestAll) end
          end
        end
      else
        warnOnce('forest', 'Forest item queries unavailable; trees from the forest tool will not break')
        DW.forestMode = 'none'
      end
    end
    if DW.forestMode == 'all' then
      if not limit then return gridQuery(cx-r, cy-r, cx+r, cy+r, out, DW.forestAll) end
      local records = gridQuery(cx-r, cy-r, cx+r, cy+r, {}, DW.forestAll)
      for i=1,min(#records,limit) do
        out[#out+1] = records[((DW.windPass-1)*limit+i-1) % #records+1]
      end
    end
    return out
  end
  if items then
    local count = limit and min(#items, limit) or #items
    local offset = limit and (DW.windPass-1)*limit or 0
    for i = 1, count do
      local item = items[(offset + i - 1) % #items + 1]
      local ok, rec = pcall(makeForestRecord, item)
      if ok and rec and not rec.ignored and not rec.broken and not rec.big then out[#out + 1] = rec end
    end
  end
  return out
end

-- Asking the forest for its items and reading each of them is by far the slowest thing
-- a vehicle needs while it drives. So the answers are kept per grid cell, shared by all
-- vehicles, and cells further ahead are read a little at a time before they are needed.
local forestNearby, readForestAhead
-- The forest finds its items by their position. A rock face reaches far beyond that, so
-- large items are looked for once, in the background, and kept in a grid of their own.
do
local PER_FRAME, BIG = 150, 6 -- BIG: m from the position to the farthest corner
local surveys = setmetatable({}, { __mode = 'k' }) -- [DW.forestCache] = survey, so both go together
local function boxReach(item)
  local p, lo, hi = P(item:getPosition()), callBox(item, 'getWorldBox')
  if not (p and lo) then return 0, 1 end
  return max(p.x-lo.x, hi.x-p.x, p.y-lo.y, hi.y-p.y), P(item:getScale()).x
end

function surveyForest()
  if not DW.forestData or not settings.affectForest or DW.forestMode == 'all' or DW.forestMode == 'none' then return end
  local survey = surveys[DW.forestCache]
  if not survey then
    local ok, items = pcall(function() return DW.forestData:getItems() end)
    survey = { items = ok and type(items) == 'table' and items or {}, done = 0, grid = {}, sizes = {} }
    surveys[DW.forestCache] = survey
  end
  local items, sizes = survey.items, survey.sizes
  if not items then return end
  for i = survey.done+1, min(#items, survey.done+PER_FRAME) do
    pcall(function()
      local item = items[i]
      local info = itemDataInfo(item:getData())
      -- Items of one kind differ in scale and direction only.
      if info and sizes[info] == nil then
        local reach, scale = boxReach(item)
        local rec = makeForestRecord(item)
        -- Only the trunk of a tree matters, and that is where its position is.
        local wide = reach > 0 and rec and not rec.ignored and not rec.cat.trunk
        sizes[info] = wide and reach*1.5/max(.01, scale) or 0
      end
      if info and sizes[info] > 0 and sizes[info]*P(item:getScale()).x > BIG and boxReach(item) > BIG then
        local rec = makeForestRecord(item)
        if rec and not rec.ignored and not rec.cat.trunk and not rec.big then
          rec.big = true
          gridInsert(rec, rec.wmin.x, rec.wmin.y, rec.wmax.x, rec.wmax.y, survey.grid)
        end
      end
    end)
  end
  survey.done = min(#items, survey.done+PER_FRAME)
  if survey.done == #items then survey.items = nil end
end

function bigItems()
  local survey = surveys[DW.forestCache]
  return survey and survey.grid
end
end

do
local FRESH, USABLE = 4, 60 -- s after which a cell is read again in passing, and not used any more
local cellsOf = setmetatable({}, { __mode = 'k' }) -- [DW.forestCache] = grid, so both go together
local flat = setmetatable({}, { __mode = 'k' }) -- [DW.forestCache] = answer of ignoresHeight

-- Does the forest ignore height in a query? Otherwise a cell read from the bottom of a
-- slope would miss the trees further up. nil while there is no tree around to try it with.
local function ignoresHeight(x, y, z, r)
  local known = flat[DW.forestCache]
  if known ~= nil then return known end
  local ok, items = pcall(itemsInCircle, x, y, z, r)
  if not ok or type(items) ~= 'table' then return false end
  if #items == 0 then return nil end
  local p = getPos(items[1])
  if p then ok, items = pcall(itemsInCircle, p.x, p.y, p.z+500, .5) end
  known = p ~= nil and ok and type(items) == 'table' and #items > 0
  flat[DW.forestCache] = known
  return known
end

-- Reads a cell, or part of it when work runs out. Returns the work left. A new record
-- takes about as long as looking up five known ones.
local function readCell(grid, cx, cy, z, work)
  local jobs = grid.jobs
  local id = cx*1048576+cy
  local job = jobs[id]
  if not job or DW.simTime-job.cell.at > FRESH then
    local ok, items = pcall(itemsInCircle, (cx+.5)*WOOD, (cy+.5)*WOOD, z, WOOD*.7072)
    job = { items = ok and type(items) == 'table' and items or {}, done = 0, cell = { at = DW.simTime } }
    jobs[id] = job
    work = work-5
  end
  local items, cell = job.items, job.cell
  while job.done < #items and work > 0 do
    job.done = job.done+1
    local before = recordsMade
    local ok, rec = pcall(makeForestRecord, items[job.done], cx, cy)
    if ok and rec and not rec.ignored and not rec.big and (touchesCell(rec.wmin,rec.wmax,cx,cy)
      or floor(rec.pos.x/WOOD) == cx and floor(rec.pos.y/WOOD) == cy) then cell[#cell+1] = rec end
    work = work-(recordsMade > before and 5 or rec and 1 or 3)
  end
  if job.done >= #items then
    if not grid[cx] then grid[cx] = {} end
    grid[cx][cy], jobs[id] = cell, nil
    -- Open country fills up with empty cells without ever adding a record.
    grid.count = grid.count+1
    if grid.count > grid.limit then forgetForestCells() end
  end
  return work
end

local function distanceToCell(x, y, cx, cy)
  local dx, dy = max(0,cx*WOOD-x,x-cx*WOOD-WOOD), max(0,cy*WOOD-y,y-cy*WOOD-WOOD)
  return sqrt(dx*dx+dy*dy)
end

local function cellAge(grid, cx, cy)
  local cell = grid[cx] and grid[cx][cy]
  return cell and DW.simTime-cell.at or INF
end

-- Adds the forest records around a point to out. The cells within `near` are read now if
-- they have to be. Returns false if some within `wide` are still missing. ahead receives
-- the cells to read next, most urgent last: those around the way to x2,y2 that are
-- missing or out of date.
-- Without out, it only finds out what to read.
function forestNearby(x, y, z, near, wide, x2, y2, out, ahead)
  if not DW.forestData or not settings.affectForest then return true end
  if out and bigItems() then gridQuery(x-wide,y-wide,x+wide,y+wide,out,bigItems(),x,y,wide) end
  local known = (DW.forestMode == nil or DW.forestMode == 'circle') and ignoresHeight(x,y,z,wide)
  if not known then
    if known == false and out then forestQuery(x,y,z,wide,out) end
    return true
  end
  DW.forestMode = 'circle'
  local grid = cellsOf[DW.forestCache]
  if not grid then grid = { jobs = {}, size = WOOD, count = 0, limit = 4000 }; cellsOf[DW.forestCache] = grid end
  local missing = {}
  for cx = floor((min(x,x2)-wide)/WOOD), floor((max(x,x2)+wide)/WOOD) do
    for cy = floor((min(y,y2)-wide)/WOOD), floor((max(y,y2)+wide)/WOOD) do
      local age = cellAge(grid,cx,cy)
      if age > FRESH then
        local gap = distanceToCell(x,y,cx,cy)
        if age > USABLE and gap <= near then readCell(grid,cx,cy,z,INF)
        elseif gap <= wide or distanceToCell(x2,y2,cx,cy) <= wide then
          if age > USABLE and gap <= wide then
            -- farthest first, because the list is worked through from its end
            local i = #missing+1
            while i > 1 and missing[i-1].gap < gap do missing[i] = missing[i-1]; i = i-1 end
            missing[i] = { cx = cx, cy = cy, gap = gap }
          else ahead[#ahead+1] = cx; ahead[#ahead+1] = cy end
        end
      end
    end
  end
  local complete = #missing == 0
  for i = 1, #missing do ahead[#ahead+1] = missing[i].cx; ahead[#ahead+1] = missing[i].cy end
  if out then
    local r = complete and wide or near
    gridQuery(x-r,y-r,x+r,y+r,out,grid,x,y,r)
  end
  return complete
end

-- Works through the cells forestNearby asked for. Returns the work left.
function readForestAhead(ahead, z, work)
  local grid = cellsOf[DW.forestCache]
  while grid and ahead[1] and work > 0 do
    local n = #ahead
    local cx, cy = ahead[n-1], ahead[n]
    if cellAge(grid,cx,cy) > FRESH then work = readCell(grid,cx,cy,z,work) end
    if cellAge(grid,cx,cy) <= FRESH then ahead[n], ahead[n-1] = nil, nil end
  end
  return work
end

-- With a record, forgets the cells it is in. Without one, all cells that may hold records
-- forgetForestRecords has just dropped, or the same tree could be there twice.
function forgetForestCells(rec)
  local grid = cellsOf[DW.forestCache]
  if not grid then return end
  grid.jobs = {}
  if rec then
    for cx = floor(min(rec.wmin.x,rec.pos.x)/WOOD), floor(max(rec.wmax.x,rec.pos.x)/WOOD) do
      for cy = floor(min(rec.wmin.y,rec.pos.y)/WOOD), floor(max(rec.wmax.y,rec.pos.y)/WOOD) do
        if grid[cx] then grid[cx][cy] = nil end
      end
    end
    return
  end
  grid.count = 0
  for cx, col in pairs(grid) do
    if type(cx) == 'number' then
      for cy, cell in pairs(col) do
        if DW.simTime-cell.at > KEEP then col[cy] = nil else grid.count = grid.count+1 end
      end
      if not next(col) then grid[cx] = nil end
    end
  end
  grid.limit = max(4000,grid.count*2)
end
end

local function removeForestItem(rec)
  local ok = pcall(function() DW.forestData:removeItem(rec.item) end)
  if not ok and editor and editor.removeForestItem then
    ok = pcall(editor.removeForestItem, DW.forestData, rec.item)
  end
  return ok
end

local function restoreForestItem(rec)
  forgetForestCells(rec)
  if not rec.data then return false end
  local ok, added = pcall(function() return DW.forestData:addItem(rec.item) end)
  if ok and added ~= false then
    if rec.big then DW.forestCache[rec.key] = rec end
    return true
  end
  local created
  ok, created = pcall(function()
    return DW.forestData:createNewItem(rec.data, rec.item:getTransform(), rec.scale.x)
  end)
  if not (ok and created) then return false end
  if rec.big then
    -- It stays in the grid of large items, now under the key of the new one.
    pcall(function() rec.item, rec.key = created, 'f'..tostring(created:getKey()) end)
    DW.forestCache[rec.key] = rec
  end
  return true
end

DW.hasWorldChanges, DW.gridInsert, DW.gridQuery, DW.makeStaticRecord, DW.trunkRadius, DW.ensureFootprint =
  hasWorldChanges, gridInsert, gridQuery, makeStaticRecord, trunkRadius, ensureFootprint
DW.indexStatics, DW.findForest, DW.forestQuery, DW.removeForestItem, DW.restoreForestItem =
  indexStatics, findForest, forestQuery, removeForestItem, restoreForestItem
DW.forestNearby, DW.readForestAhead = forestNearby, readForestAhead
DW.surveyForest, DW.updateStatics = surveyForest, updateStatics
DW.addStatic, DW.getStaticObjects, DW.makeForestRecord = addStatic, getStaticObjects, makeForestRecord
end
