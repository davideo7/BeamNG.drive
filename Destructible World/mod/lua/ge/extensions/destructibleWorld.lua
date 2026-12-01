-- Destructible World for BeamNG.drive
-- Makes static level objects (trees, fences, signs, poles, guardrails, walls,
-- small buildings, props...) breakable when a vehicle hits them hard enough.
--
-- How it works (short version):
--   * At level load every TSStatic is classified from its shape/name and size
--     and given a "break energy" (joules). Forest items (trees/bushes) are
--     looked up around each vehicle on demand.
--   * Every frame each moving vehicle is swept forward in time against nearby
--     objects (oriented-box separating-axis test) to predict impacts, the
--     contact normal and the closing speed along that normal.
--   * Flimsy objects (fences, bushes, small signs, cones...) are released just
--     BEFORE contact when the vehicle carries enough energy, so the vehicle
--     passes through with little or no damage.
--   * Sturdy objects (poles, trees, walls, sheds...) are released DURING the
--     real crash, after a delay proportional to how much of the vehicle's
--     energy they would absorb. BeamNG's own soft-body physics produces the
--     vehicle damage and speed loss, which is why it looks and feels right.
--   * Permanent damage depends on transferred energy and material response.
--     Rails hinge, timber splinters, glass scatters and masonry can chip.
--   * Heavy debris can regain collision once it settles clear of vehicles.
--
-- Everything that touches engine APIs is wrapped defensively so a missing or
-- renamed API degrades a feature instead of breaking the game.

local M = {}

local logTag = 'destructibleWorld'
local SETTINGS_PATH = 'settings/destructibleWorld.json'
local BOOT_PATH = '/scripts/destructibleWorld/modScript.lua'
local available = true
local G = 9.81
local CELL = 16 -- spatial grid cell size (m)
local WIND_BATCH_INTERVAL = 1.15
local WIND_BATCH_SIZE = 7
local INF = math.huge

local abs, min, max, sqrt, sin, cos, floor, rad, random =
  math.abs, math.min, math.max, math.sqrt, math.sin, math.cos, math.floor, math.rad, math.random

-------------------------------------------------------------------------------
-- Settings
-------------------------------------------------------------------------------
local defaults = {
  enabled = true,
  affectStatics = true,        -- TSStatic objects (signs, fences, poles, buildings...)
  affectForest = true,         -- forest items (most trees/bushes on official maps)
  affectStructures = true,     -- walls, sheds, small buildings (large ones are effectively unbreakable anyway)
  affectAllVehicles = true,    -- false = player vehicle only
  toughness = 1.0,             -- global multiplier on break energies
  damageAccumulation = true,   -- weak hits wear objects down
  minImpactSpeed = 1.0,        -- m/s closing speed below which nothing happens
  preBreakFraction = 0.12,     -- non-flimsy objects absorbing less than this share of KE break pre-contact
  crashPulse = 0.07,           -- s, length of a "full" crash pulse used to time contact breaks
  lookahead = 0.3,             -- s, impact prediction horizon
  debrisLifetime = 180,        -- s, 0 = debris stays until level reload/repair
  maxDebris = 200,
  maxObjectSize = 80,          -- m, objects with a larger footprint are ignored (terrain pieces, huge meshes)
  vehicleScaling = 1.0,        -- 0 = pure kinetic energy, 1 = heavy/dense vehicles hit harder, 2 = exaggerated
  notifyCollapses = true,
  debugDraw = false,
  categoryOverrides = {},      -- e.g. { fence = { energy = 2000 }, tree = { energyScale = 0.5 } }
}
local settings = {}

local function copyDefaults()
  local s = {}
  for k, v in pairs(defaults) do
    if type(v) == 'table' then
      local t = {}
      for k2, v2 in pairs(v) do t[k2] = v2 end
      s[k] = t
    else
      s[k] = v
    end
  end
  return s
end
settings = copyDefaults()

local function logf(level, fmt, ...)
  local msg = select('#', ...) > 0 and string.format(fmt, ...) or fmt
  if log then log(level, logTag, msg) else print('[' .. logTag .. '] ' .. msg) end
end

local warnedOnce = {}
local function warnOnce(key, fmt, ...)
  if warnedOnce[key] then return end
  warnedOnce[key] = true
  logf('W', fmt, ...)
end

local function loadSettings()
  if type(jsonReadFile) ~= 'function' then return end
  local ok, data = pcall(jsonReadFile, SETTINGS_PATH)
  if ok and type(data) == 'table' then
    for k, v in pairs(data) do
      if defaults[k] ~= nil and type(v) == type(defaults[k]) then settings[k] = v end
    end
  end
end

local function saveSettings()
  if type(jsonWriteFile) ~= 'function' then return end
  pcall(jsonWriteFile, SETTINGS_PATH, settings, true)
end

-------------------------------------------------------------------------------
-- Small vector helpers on plain tables (independent of engine vector types)
-------------------------------------------------------------------------------
local function V(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
local function P(p)
  if p == nil then return nil end
  if type(p) == 'number' then return V(p, p, p) end
  local ok, x, y, z = pcall(function() return p.x, p.y, p.z end)
  if ok and type(x) == 'number' then return V(x, y, z) end
  return nil
end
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
-- Object categories
-------------------------------------------------------------------------------
-- energy: joules needed to break (before size scaling and toughness)
-- scale:  'none' | 'height' | 'length' | 'volume' | 'tree' | 'pole'
-- behavior: debris animation: 'topple' | 'fling' | 'shove' | 'crumble' | 'flatten' | 'shatter'
-- flimsy: may break before contact (vehicle barely notices it)
-- lean:   max visual lean in degrees from accumulated damage
-- Order matters: first match wins. 'excluded' entries are never touched.
local categoryList = {
  { id = 'traffic_signal', patterns = { 'traffic_light', 'trafficlight', 'traffic_signal', 'trafficsignal', 'stoplight', 'signal_pole', 'signalpole' },
    energy = 45000, scale = 'pole', behavior = 'topple', lean = 12 },
  { id = 'sign', patterns = { 'roadsign', 'road_sign', 'streetsign', 'strt_sign', 'signpost', 'sign_post', 'sign', 'mailbox', 'letterbox', 'postbox', 'milepost', 'mile_marker', 'marker', 'reflector', 'delineator' },
    energy = 6000, scale = 'height', ref = 2.5, behavior = 'fling', fling = 0.45, flimsy = true, lean = 25 },
  { id = 'billboard', patterns = { 'billboard', 'hoarding', 'advert' },
    energy = 80000, scale = 'height', ref = 6, behavior = 'topple', lean = 6 },
  { id = 'cone', patterns = { 'cone', 'barrel', 'drum', 'barricade', 'sawhorse', 'trafficpost', 'channelizer', 'water_barrier', 'plastic_barrier' },
    energy = 800, behavior = 'fling', fling = 0.7, flimsy = true },
  { id = 'guardrail', patterns = { 'guardrail', 'guard_rail', 'armco', 'crashbarrier', 'crash_barrier', 'wbeam', 'w_beam', 'w-beam', 'metalbarrier', 'metal_barrier', 'railguard', 'roadrail', 'road_rail', 'safety_rail' },
    energy = 90000, scale = 'length', ref = 4, behavior = 'fling', fling = 0.3, lean = 12 },
  { id = 'concrete_barrier', patterns = { 'jersey', 'k_rail', 'krail', 'concrete_barrier', 'concretebarrier', 'barrier_concrete', 'concrete_road_barrier', 'roadblock', 'road_block', 'concrete_block', 'ecoblock' },
    energy = 250000, scale = 'length', ref = 3, behavior = 'shove', shove = 0.25 },
  { id = 'barrier', patterns = { 'barrier', 'bollard' },
    energy = 40000, behavior = 'shove', shove = 0.3, lean = 8 },
  { id = 'hydrant', patterns = { 'hydrant' },
    energy = 35000, behavior = 'fling', fling = 0.25 },
  { id = 'fence', patterns = { 'fence', 'picket', 'railing', 'lattice', 'chainlink', 'chain_link', 'trellis', 'paling', 'gate', 'handrail' },
    energy = 3500, behavior = 'fling', fling = 0.55, flimsy = true, lean = 20 },
  { id = 'glass', patterns = { 'glass', 'window', 'windshield' },
    energy = 600, behavior = 'shatter', flimsy = true },
  { id = 'vegetation', patterns = { 'bush', 'shrub', 'hedge', 'grass', 'fern', 'flower', 'plant', 'weed', 'reed', 'sapling', 'crop', 'corn', 'ivy', 'vine', 'foliage', 'undergrowth', 'scrub', 'cactus', 'bamboo', 'tumbleweed' },
    energy = 1500, behavior = 'flatten', flimsy = true, lean = 25 },
  { id = 'pole', patterns = { 'pole', 'lamp', 'strtlight', 'strt_light', 'light_post', 'lightpost', 'utility', 'telegraph', 'powerline', 'power_line', 'lamppost', 'post', 'parkingmeter', 'parking_meter', 'flagpole', 'mast' },
    energy = 50000, scale = 'pole', behavior = 'topple', lean = 15 },
  { id = 'tree', patterns = { 'tree', 'pine', 'oak', 'palm', 'birch', 'spruce', 'fir_', '_fir', 'maple', 'willow', 'cedar', 'cypress', 'eucalyptus', 'trunk', 'aspen', '_elm', 'elm_', 'beech', 'poplar', 'redwood', 'sequoia', 'conifer', 'larch', 'acacia', 'juniper', 'baobab', 'deciduous', 'evergreen', 'stump' },
    scale = 'tree', behavior = 'topple', trunk = true, lean = 6 },
  { id = 'heavy_prop', patterns = { 'dumpster', 'skip_bin', 'vending', 'statue', 'fountain', 'generator', 'transformer', 'ac_unit', 'aircon', 'hvac', 'planter', 'safe_', 'atm' },
    energy = 60000, behavior = 'shove', shove = 0.3 },
  { id = 'prop', patterns = { 'crate', 'box', 'trash', 'garbage', 'bin_', '_bin', 'trashbin', 'wheelie', 'bench', 'chair', 'table_', '_table', 'picnic', 'pallet', 'tire', 'tyre', 'cart', 'umbrella', 'flowerpot', 'plant_pot', 'bucket', 'bottle', 'trashcan', 'bag', 'sack', 'basket', 'stool', 'cooler', 'newspaper', 'bicycle', 'bike', 'scooter', 'wheelbarrow', 'ladder', 'toolbox', 'fridge', 'hay', 'bale', 'plank', 'firewood', 'woodpile', 'wood_pile', 'cardboard', 'sandbag', 'mattress', 'sofa', 'couch' },
    energy = 3000, behavior = 'fling', fling = 0.6, flimsy = true },
  -- loose boulders only; anything bigger falls through to 'excluded' (rock faces, cliffs)
  { id = 'rock', patterns = { 'boulder', 'rock' }, maxSize = 5,
    scale = 'volume', perM3 = 250000, min = 150000, behavior = 'crumble' },
  { id = 'large_structure', patterns = { 'skyscraper', 'arena', 'stadium', 'grandstand', 'tribune' },
    scale = 'volume', perM3 = 40000, min = 5e6, behavior = 'crumble', structure = true },
  { id = 'excluded', excluded = true, patterns = { 'road', 'bridge', 'tunnel', 'terrain', 'rock', 'boulder', 'cliff', 'mountain', 'ground', 'floor', 'ramp', 'curb', 'kerb', 'stair', 'step', 'platform', 'pier', 'dock', 'track', 'water', 'river', 'ocean', 'lake', 'decal', 'sky', 'cloud', 'overpass', 'viaduct', 'dam_', 'quay', 'retaining', 'seawall', 'tarmac', 'asphalt', 'pavement', 'sidewalk', 'parkinglot', 'parking_lot', 'runway', 'helipad', 'tile', 'plaza', 'dirt', 'sand', 'gravel', 'mud', 'cave', 'pillar', 'foundation', 'collision', '_col.', '_col_', 'invisible', 'blocker', 'boundary', 'loop', 'jump', 'halfpipe', 'tube' } },
  { id = 'wall', patterns = { 'wall', 'brick', 'masonry', 'cinder', 'blockwork' },
    scale = 'volume', perM3 = 60000, min = 40000, behavior = 'crumble', structure = true },
  { id = 'structure', patterns = { 'shed', 'shack', 'hut', 'cabin', 'garage', 'barn', 'house', 'building', 'bldg', 'kiosk', 'booth', 'stall', 'tent', 'gazebo', 'shelter', 'carport', 'outhouse', 'toilet', 'portapotty', 'container', 'silo', 'store', 'shop', 'warehouse', 'factory', 'church', 'hotel', 'apartment', 'office', 'school', 'hangar', 'canopy', 'station', 'tower', 'pavilion', 'cottage', 'farm', 'stable', 'home', 'mall', 'motel', 'diner', 'restaurant', 'roof', 'porch', 'trailer_home', 'mobilehome', 'caravan' },
    scale = 'volume', perM3 = 25000, min = 120000, behavior = 'crumble', structure = true },
}

-- generic categories used when nothing matches (chosen by size)
local genericSmall = { id = 'generic_small', energy = 3000, behavior = 'fling', fling = 0.5, flimsy = true }
local genericMedium = { id = 'generic_medium', scale = 'volume', perM3 = 20000, min = 5000, maxE = 80000, behavior = 'shove', shove = 0.3 }
local genericTall = { id = 'generic_tall', scale = 'volume', perM3 = 20000, min = 5000, maxE = 80000, behavior = 'topple', lean = 8 }
local genericStructure = { id = 'generic_structure', scale = 'volume', perM3 = 40000, min = 200000, behavior = 'crumble', structure = true }
local genericLarge = { id = 'generic_large', scale = 'volume', perM3 = 45000, min = 2e6, behavior = 'crumble', structure = true }

local categoriesById = {}
for _, c in ipairs(categoryList) do categoriesById[c.id] = c end
for _, c in ipairs({ genericSmall, genericMedium, genericTall, genericStructure, genericLarge }) do categoriesById[c.id] = c end

local function lightShellName(name)
  return name:find('shed',1,true) or name:find('shack',1,true) or name:find('kiosk',1,true) or name:find('booth',1,true)
end

-- Material hints apply only to a matching asset, independent of its parent folder.
-- The threshold is the share of intact strength that a single impact must actually
-- transfer before it leaves permanent damage. Fractions are gameplay approximations.
local construction = {
  timber = {behavior='topple', yield=.04, transfer=.75, fragment='splinter'},
  wire = {behavior='hinge', yield=.07, transfer=.50, spanAngle=53, stiffness=1.65},
  rail = {behavior='hinge', yield=.09, transfer=.50, spanAngle=32},
  masonry = {yield=.12, transfer=.36, stiffness=2.5, fragment='masonryChip'},
  concrete = {yield=.16, transfer=.28, stiffness=6, fragment='masonryChip'},
  barrier = {yield=.14, transfer=.38},
  glass = {yield=0, transfer=.95, fragment='glassShard'},
  building = {yield=.12, transfer=.42},
}

local function materialFor(cat, file)
  local id = cat.id
  if id == 'guardrail' then return construction.rail end
  if id == 'concrete_barrier' then return construction.barrier end
  if id == 'glass' then return construction.glass end
  if id == 'fence' then
    if file:find('chain',1,true) or file:find('wire',1,true) or file:find('mesh',1,true) then return construction.wire end
    if file:find('wood',1,true) or file:find('picket',1,true) or file:find('timber',1,true) then return construction.timber end
  elseif cat.structure then
    if file:find('concrete',1,true) or file:find('reinforced',1,true) then return construction.concrete end
    if file:find('brick',1,true) or file:find('masonry',1,true) or file:find('stone',1,true) or file:find('cinder',1,true) then return construction.masonry end
    return construction.building
  end
end

-- maxD (optional): largest object dimension, used to skip size-limited categories
local function matchCategory(name, maxD)
  -- 'street' contains 'tree'; neutralize it before matching
  name = name:gsub('street', 'strt')
  if lightShellName(name) then name = name:gsub('off[_%- ]?road', 'offtrail') end
  for _, c in ipairs(categoryList) do
    if not (c.maxSize and maxD and maxD > c.maxSize) then
      for _, p in ipairs(c.patterns) do
        if name:find(p, 1, true) then return c end
      end
    end
  end
  return nil
end

-- dx, dy: horizontal extents, dz: height (meters)
local function computeEnergy(cat, dx, dy, dz)
  local maxH = max(dx, dy)
  local e
  if cat.scale == 'tree' then
    e = clamp(15000 * (max(dz, 0.5) / 5) ^ 2.5, 2500, 5e6)
  elseif cat.scale == 'pole' then
    e = cat.energy * clamp((dz / 8) ^ 2, 0.2, 8)
  elseif cat.scale == 'height' then
    e = cat.energy * clamp((dz / (cat.ref or 2)) ^ 2, 0.3, 10)
  elseif cat.scale == 'length' then
    e = cat.energy * clamp(maxH / (cat.ref or 4), 0.5, 4)
  elseif cat.scale == 'volume' then
    e = max(cat.min or 0, (cat.perM3 or 30000) * dx * dy * dz)
    if cat.maxE then e = min(e, cat.maxE) end
  else
    e = cat.energy or 10000
  end
  local o = settings.categoryOverrides and settings.categoryOverrides[cat.id]
  if type(o) == 'table' then
    if type(o.energy) == 'number' then e = o.energy end
    if type(o.energyScale) == 'number' then e = e * o.energyScale end
  end
  return e
end

-- returns category table + base break energy, or nil to ignore the object
local function classify(name, dx, dy, dz)
  name = (name or ''):lower()
  local cat = matchCategory(name, max(dx, dy, dz))
  if cat and cat.excluded then return nil end
  if not cat then
    local maxH = max(dx, dy)
    local maxD = max(maxH, dz)
    local vol = dx * dy * dz
    if maxD < 1.2 then
      cat = genericSmall
    elseif maxD < 3.5 and vol < 4 then
      cat = (dz > 1.8 * max(maxH, 0.1)) and genericTall or genericMedium
    elseif maxH < 12 and dz < 8 then
      cat = genericStructure
    elseif dz >= 2.5 then
      cat = genericLarge -- big buildings: only very heavy machines get through
    else
      return nil
    end
  end
  if cat.structure and not settings.affectStructures then return nil end
  local o = settings.categoryOverrides and settings.categoryOverrides[cat.id]
  if type(o) == 'table' and o.disabled then return nil end
  return cat, computeEnergy(cat, dx, dy, dz)
end

-------------------------------------------------------------------------------
-- Horizontal oriented-box sweep with an optional vertical overlap interval.
-------------------------------------------------------------------------------
-- vehicle: center vc, unit axes vp (forward) vq (right), half extents ve, vf, velocity vel
-- object:  center oc, unit axes oa, ob, half extents oha, ohb
-- returns tEnter, tExit, contactAxis (unit, along motion), closingSpeed  or nil
local function sweptOBB(vc, vp, vq, ve, vf, vel, oc, oa, ob, oha, ohb, T, zmin, zmax, bottom, top)
  local axes = { oa, ob, vp, vq }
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
    dir = norm(V(oc.x - vc.x, oc.y - vc.y, 0))
    closing = max(0, vel.x * dir.x + vel.y * dir.y)
  end
  return tEnter, tExit, dir, closing
end

-------------------------------------------------------------------------------
-- Engine helpers (all defensive)
-------------------------------------------------------------------------------
local function getFieldStr(obj, name)
  local ok, v = pcall(function() return obj:getField(name, 0) end)
  if ok and v ~= nil and v ~= '' then return tostring(v) end
  ok, v = pcall(function() return obj[name] end)
  if ok and v ~= nil and type(v) ~= 'function' and type(v) ~= 'userdata' then return tostring(v) end
  return ''
end

local function callBox(obj, method)
  local ok, mn, mx = pcall(function()
    local b = obj[method](obj)
    return P(b.minExtents), P(b.maxExtents)
  end)
  if ok and mn and mx then return mn, mx end
  return nil
end

local function getObjId(obj)
  local ok, id = pcall(function() return obj:getID() end)
  if ok and id then return id end
  ok, id = pcall(function() return obj:getId() end)
  if ok and id then return id end
  return tostring(obj)
end

local function getPos(obj)
  local ok, p = pcall(function() return P(obj:getPosition()) end)
  if ok and p then return p end
  return nil
end

local function getScaleVec(obj)
  local ok, s = pcall(function() return P(obj:getScale()) end)
  if ok and s then return s end
  local str = getFieldStr(obj, 'scale')
  local x, y, z = str:match('([%-%d%.eE]+)%s+([%-%d%.eE]+)%s+([%-%d%.eE]+)')
  if x then return V(tonumber(x), tonumber(y), tonumber(z)) end
  return V(1, 1, 1)
end

local function validBasis(X, Y, Z)
  return X and Y and Z and len(X) > 0.5 and len(Y) > 0.5 and len(Z) > 0.5
end

local function getAxes(obj)
  local ok, X, Y, Z = pcall(function()
    local m = obj:getTransform()
    return P(m:getColumn(0)), P(m:getColumn(1)), P(m:getColumn(2))
  end)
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
local function setPose(obj, pos, X, Y, Z)
  if poseMode ~= 'own' then
    local ok = pcall(function()
      local q = quatFromDir(vec3(Y.x, Y.y, Y.z), vec3(Z.x, Z.y, Z.z))
      obj:setPosRot(pos.x, pos.y, pos.z, q.x, q.y, q.z, q.w)
    end)
    if ok then poseMode = 'quatFromDir'; return true end
  end
  local qx, qy, qz, qw = quatFromBasis(X, Y, Z)
  local ok = pcall(function() obj:setPosRot(pos.x, pos.y, pos.z, qx, qy, qz, qw) end)
  if ok then poseMode = 'own'; return true end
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

local function surfaceHeight(p, fallback)
  local ok, h = pcall(function() return be:getSurfaceHeightBelow(vec3(p.x, p.y, p.z + 2)) end)
  if ok and type(h) == 'number' and h > -1e6 and h <= p.z + 2.5 then return h end
  return fallback
end

local windBatchScale = 1
local function reloadCollision()
  local clock = os.clockhp or os.clock
  local started = clock()
  local ok = pcall(function() be:reloadStaticCollision(false) end)
  if not ok then ok = pcall(function() be:reloadCollision() end) end
  if ok then windBatchScale = clock()-started >= .08 and 2 or 1 end
  if not ok then warnOnce('reload', 'Could not reload static collision; broken objects may stay solid') end
end

local function notify(msg)
  if not settings.notifyCollapses then return end
  pcall(function() ui_message(msg, 4, logTag) end)
end

local function editorActive()
  local ok, a = pcall(function() return editor and editor.isEditorActive and editor.isEditorActive() end)
  return ok and a
end

-------------------------------------------------------------------------------
-- World state
-------------------------------------------------------------------------------
local indexed = false
local indexAttemptAt = -INF
local simTime = 0
local grid = {}           -- grid[cx][cy] = { rec, ... }
local staticCount = 0
local queryStamp = 0
local brokenList = {}     -- records broken this session (for repair)
local damagedList = {}    -- records with any accumulated damage
local debrisList = {}
local pairsState = {}     -- per vehicle/object pair
local pending = {}        -- pending contact evaluations
local vehMass = {}
local vehDims = {}
local massRequested = {}
local vehStates = {}
local motionSamples, skipImpactsUntil = {}, {}
local collisionDirty = false
local forestObj, forestData, forestMode
local forestCache = {}
local forestDataCache = {}
local forestAll           -- fallback grid for forest items when area queries are unavailable
local stats = { broken = 0, damaged = 0, windBroken = 0 }
local nextWindBreakAt = 0
local windPass, debrisWindUntil = 0, 0
local windEpisode = 0
local windCategories = {
  traffic_signal=true, sign=true, billboard=true, cone=true, guardrail=true, fence=true,
  glass=true, vegetation=true, pole=true, tree=true, prop=true, heavy_prop=true, structure=true
}

local function hasWorldChanges()
  return #brokenList > 0 or #damagedList > 0 or #debrisList > 0
end

local function gridInsert(rec, minx, miny, maxx, maxy, g)
  g = g or grid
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

local function gridQuery(minx, miny, maxx, maxy, out, g)
  g = g or grid
  queryStamp = queryStamp + 1
  for cx = floor(minx / CELL), floor(maxx / CELL) do
    local col = g[cx]
    if col then
      for cy = floor(miny / CELL), floor(maxy / CELL) do
        local cell = col[cy]
        if cell then
          for i = 1, #cell do
            local r = cell[i]
            if r.qstamp ~= queryStamp and not r.broken then
              r.qstamp = queryStamp
              out[#out + 1] = r
            end
          end
        end
      end
    end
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

local function makeStaticRecord(obj)
  local shape = getFieldStr(obj, 'shapeName')
  if shape == '' then return nil end
  local coll = getFieldStr(obj, 'collisionType'):lower()
  if coll == 'none' then return nil end
  local hidden = getFieldStr(obj, 'hidden')
  if hidden == '1' or hidden == 'true' then return nil end
  local wmin, wmax = callBox(obj, 'getWorldBox')
  if not wmin then return nil end
  local dx, dy, dz = wmax.x - wmin.x, wmax.y - wmin.y, wmax.z - wmin.z
  if max(dx, dy) > settings.maxObjectSize or dz < 0.15 then return nil end
  -- Turning a fence or wall on the map must not inflate its material volume.
  local lo,hi = callBox(obj,'getObjBox')
  if lo then
    local scale = getScaleVec(obj)
    local sx,sy,sz = abs((hi.x-lo.x)*scale.x),abs((hi.y-lo.y)*scale.y),abs((hi.z-lo.z)*scale.z)
    if sx > .001 and sy > .001 and sz > .001 then dx,dy,dz=sx,sy,sz end
  end
  local name = shape
  local ok, n = pcall(function() return obj:getName() end)
  if ok and n then name = name .. ' ' .. tostring(n) end
  name = name .. ' ' .. getFieldStr(obj, 'internalName')
  local cat, energy = classify(name, dx, dy, dz)
  if not cat then return nil end
  local id = getObjId(obj)
  local file = shape:lower():match('([^/\\]+)$') or ''
  -- These stock single-post signs have a rendered steel stem at their local
  -- origin. Some levels use Collision Mesh even though the DAE only has LODs.
  local streetPost = cat.id == 'sign' and (file == 's_sign_busstop.dae'
    or (shape:lower():find('/signs_usa/',1,true) and (file == 'sign_stop.dae'
      or file:match('^sign_speedlimit_%d+%.dae$') or file:match('^sign_bend_%a+%.dae$')
      or file:match('^sign_chevron_%a+%.dae$'))))
  local material = materialFor(cat,file)
  local override = settings.categoryOverrides and settings.categoryOverrides[cat.id]
  -- An explicit per-category energy is already the requested final base strength.
  if material and material.stiffness and not (type(override)=='table' and type(override.energy)=='number') then
    energy = energy*material.stiffness
  end
  local lightShell = cat.id == 'structure' and max(dx,dy) <= 24 and dz <= 8
    and lightShellName(file)
    and not (file:find('concrete',1,true) or file:find('masonry',1,true) or file:find('brick',1,true))
  return {
    kind = 'static', obj = obj, id = id, key = 's' .. tostring(id), cat = cat, energy = energy,
    shellBaseEnergy = lightShell and max(cat.min, cat.perM3*dx*dy*dz) or nil, material = material,
    streetPost = streetPost and true or nil,
    railTerminal = cat.id == 'guardrail' and file:find('end',1,true) ~= nil,
    wholeBuilding = cat.id == 'large_structure'
      or (cat.structure and cat.id ~= 'wall' and dz >= 9 and min(dx,dy) >= 12
          and not (file:find('panel',1,true) or file:find('facade',1,true) or file:find('roof',1,true))),
    shape = shape, wmin = wmin, wmax = wmax, damage = 0, name = name,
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
  rec.fp = fp
  return fp
end

local function indexStatics()
  grid = {}
  staticCount = 0
  if not settings.affectStatics then return end
  local objs = getStaticObjects()
  for _, obj in ipairs(objs) do
    local ok, rec = pcall(makeStaticRecord, obj)
    if ok and rec then
      gridInsert(rec, rec.wmin.x, rec.wmin.y, rec.wmax.x, rec.wmax.y)
      staticCount = staticCount + 1
    end
  end
end

-------------------------------------------------------------------------------
-- Forest items (trees, bushes placed with the forest tool)
-------------------------------------------------------------------------------
local function findForest()
  forestObj, forestData, forestMode = nil, nil, nil
  forestCache, forestAll = {}, nil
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
  forestObj = f
  local okd, d = pcall(function() return f:getData() end)
  if okd and d then forestData = d end
end

local function itemDataInfo(data)
  if not data then return nil end
  local okId, idk = pcall(function() return data:getID() end)
  local cacheKey = okId and idk or tostring(data)
  local info = forestDataCache[cacheKey]
  if info then return info end
  local shape = getFieldStr(data, 'shapeFile')
  if shape == '' then shape = getFieldStr(data, 'shapeName') end
  local name = shape
  local ok, n = pcall(function() return data:getName() end)
  if ok and n then name = name .. ' ' .. tostring(n) end
  local radius = tonumber(getFieldStr(data, 'radius'))
  local collision = getFieldStr(data, 'collidable'):lower()
  info = { shape = shape, name = name, radius = radius, collidable = collision ~= '0' and collision ~= 'false' }
  forestDataCache[cacheKey] = info
  return info
end

local function makeForestRecord(item)
  local okk, k = pcall(function() return item:getKey() end)
  local key = okk and k and ('f'..tostring(k))
  local rec = key and forestCache[key]
  if rec then rec.item = item; return rec end
  local pos = P(item:getPosition())
  if not pos then return nil end
  if not key then
    key = string.format('f%.2f_%.2f_%.2f', pos.x, pos.y, pos.z)
    rec = forestCache[key]
    if rec then rec.item = item; return rec end
  end
  local okd, data = pcall(function() return item:getData() end)
  local info = itemDataInfo(okd and data or nil) or { shape = '', name = 'tree' }
  local scale = 1
  pcall(function() scale = item:getScale() end)
  local sv = P(scale) or V(1, 1, 1)
  local wmin, wmax = callBox(item, 'getWorldBox')
  if not wmin then
    local h = 8 * sv.z
    wmin, wmax = V(pos.x - 2, pos.y - 2, pos.z), V(pos.x + 2, pos.y + 2, pos.z + h)
  end
  local dx, dy, dz = wmax.x - wmin.x, wmax.y - wmin.y, wmax.z - wmin.z
  local name = info.name
  -- forest items are almost always vegetation; treat unknown tall ones as trees
  local cat, energy = classify(name, dx, dy, dz)
  if cat and cat.id:sub(1,8) == 'generic_' then
    if dz > 2.5 then cat = categoriesById.tree else cat = categoriesById.vegetation end
    local override = settings.categoryOverrides and settings.categoryOverrides[cat.id]
    if type(override) == 'table' and override.disabled then cat = nil else energy = computeEnergy(cat, dx, dy, dz) end
  end
  if not cat then forestCache[key] = { ignored = true, key = key }; return forestCache[key] end
  local X, Y, Z
  local oka, a, b, c = pcall(function()
    local m = item:getTransform()
    return P(m:getColumn(0)), P(m:getColumn(1)), P(m:getColumn(2))
  end)
  if oka and validBasis(a, b, c) then X, Y, Z = norm(a), norm(b), norm(c) else X, Y, Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1) end
  rec = {
    kind = 'forest', item = item, key = key, cat = cat, energy = energy, shape = info.shape,
    data = okd and data or nil, pos = pos, X = X, Y = Y, Z = Z, scale = sv,
    wmin = wmin, wmax = wmax, damage = 0, name = name, collidable = info.collidable,
  }
  if cat.trunk and info.radius and info.radius > 0.05 and info.radius < 2 then
    rec.trunkR = clamp(info.radius * sv.x, 0.08, 1.0)
  end
  forestCache[key] = rec
  return rec
end

local function forestQuery(cx, cy, cz, r, out, limit)
  if not forestData or not settings.affectForest then return out end
  local items
  if forestMode == nil or forestMode == 'circle' then
    local ok, res = pcall(function() return forestData:getItemsCircle(vec3(cx, cy, cz), r) end)
    if ok and type(res) == 'table' then forestMode = 'circle'; items = res
    elseif forestMode == nil then forestMode = 'all' end
  end
  if forestMode == 'all' then
    if not forestAll then
      forestAll = {}
      local ok, all = pcall(function() return forestData:getItems() end)
      if ok and type(all) == 'table' then
        for _, it in ipairs(all) do
          local okr, rec = pcall(makeForestRecord, it)
          if okr and rec and not rec.ignored then
            gridInsert(rec, rec.pos.x - 1, rec.pos.y - 1, rec.pos.x + 1, rec.pos.y + 1, forestAll)
          end
        end
      else
        warnOnce('forest', 'Forest item queries unavailable; trees from the forest tool will not break')
        forestMode = 'none'
      end
    end
    if forestMode == 'all' then
      if not limit then return gridQuery(cx-r, cy-r, cx+r, cy+r, out, forestAll) end
      local records = gridQuery(cx-r, cy-r, cx+r, cy+r, {}, forestAll)
      for i=1,min(#records,limit) do
        out[#out+1] = records[((windPass-1)*limit+i-1) % #records+1]
      end
    end
    return out
  end
  if items then
    local count = limit and min(#items, limit) or #items
    local offset = limit and (windPass-1)*limit or 0
    for i = 1, count do
      local item = items[(offset + i - 1) % #items + 1]
      local ok, rec = pcall(makeForestRecord, item)
      if ok and rec and not rec.ignored and not rec.broken then out[#out + 1] = rec end
    end
  end
  return out
end

local function removeForestItem(rec)
  local ok = pcall(function() forestData:removeItem(rec.item) end)
  if not ok and editor and editor.removeForestItem then
    ok = pcall(editor.removeForestItem, forestData, rec.item)
  end
  return ok
end

local function restoreForestItem(rec)
  if not rec.data then return false end
  local ok, added = pcall(function() return forestData:addItem(rec.item) end)
  if ok and added ~= false then return true end
  local created
  ok, created = pcall(function()
    return forestData:createNewItem(rec.data, rec.item:getTransform(), rec.scale.x)
  end)
  return ok and created ~= nil and created ~= false
end

-------------------------------------------------------------------------------
-- Debris
-------------------------------------------------------------------------------
local function spawnClone(shape, pos, X, Y, Z, scale)
  if not shape or shape == '' or type(createObject) ~= 'function' then return nil end
  local o
  local ok = pcall(function()
    o = createObject('TSStatic')
    o:setField('shapeName', 0, shape)
    o:setField('collisionType', 0, 'None')
    o:setField('decalType', 0, 'None')
    pcall(function() o.canSave = false end)
    pcall(function() o.scale = vec3(scale.x, scale.y, scale.z) end)
    setPose(o, pos, X, Y, Z)
    o:registerObject('')
  end)
  if not ok or not o then
    if o then deleteObj(o) end
    warnOnce('clone', 'Could not spawn debris objects')
    return nil
  end
  pcall(function() scenetree.MissionCleanup:addObject(o) end)
  return o
end

local function removeDebris(d)
  if d.solid then collisionDirty = true end
  if d.endCap then deleteObj(d.endCap); d.endCap=nil end
  if d.obj then deleteObj(d.obj) end
  d.obj = nil
  d.dead = true
end

local posePos, poseX, poseY, poseZ = V(), V(), V(), V()

-- All debris tips about a horizontal hinge, then yaws about the vertical.
local function rotateDebris(v, axis, c, s, cy, sy, out)
  local axial = (axis.x*v.x+axis.y*v.y)*(1-c)
  local x = v.x*c + axis.y*v.z*s + axis.x*axial
  local y = v.y*c - axis.x*v.z*s + axis.y*axial
  out.x, out.y, out.z = x*cy-y*sy, x*sy+y*cy, v.z*c+(axis.x*v.y-axis.y*v.x)*s
end

local function applyDebrisPose(d)
  local c, s = cos(d.theta), sin(d.theta)
  local cy, sy = cos(d.yaw), sin(d.yaw)
  rotateDebris(d.offset, d.axis, c, s, cy, sy, posePos)
  posePos.x = posePos.x+d.pivot.x+d.disp.x
  posePos.y = posePos.y+d.pivot.y+d.disp.y
  posePos.z = posePos.z+d.pivot.z+d.disp.z
  rotateDebris(d.X0, d.axis, c, s, cy, sy, poseX)
  rotateDebris(d.Y0, d.axis, c, s, cy, sy, poseY)
  rotateDebris(d.Z0, d.axis, c, s, cy, sy, poseZ)
  setPose(d.obj, posePos, poseX, poseY, poseZ)
  if d.endCap then setPose(d.endCap,posePos,poseX,poseY,poseZ) end
end

local function trimDebris()
  local alive = 0
  for _, d in ipairs(debrisList) do if not d.dead then alive = alive + 1 end end
  local i = 1
  while alive > settings.maxDebris and i <= #debrisList do
    local d = debrisList[i]
    if not d.dead then removeDebris(d); alive = alive - 1 end
    i = i + 1
  end
end

local fragmentsLoaded = false
local function loadDebrisMaterials()
  if not fragmentsLoaded then
    if type(loadJsonMaterialsFile) == 'function' then pcall(loadJsonMaterialsFile,'/art/destructibleWorld/main.materials.json') end
    fragmentsLoaded = true
  end
end

local function spawnFragments(rec, point, dir, speed, count)
  local name = rec.material and rec.material.fragment
  if not name or #debrisList >= settings.maxDebris then return end
  loadDebrisMaterials()
  point = point or rec.windPoint or rec.pos0
  local lo,hi = rec.wmin,rec.wmax
  local p = V(clamp(point.x,lo.x,hi.x),clamp(point.y,lo.y,hi.y),clamp(point.z,lo.z+.04,hi.z))
  local eject = clamp(speed*.11,.7,5)
  for i=1,min(count,settings.maxDebris-#debrisList) do
    local a = random()*math.pi*2
    local x,y = V(cos(a),sin(a),0),V(-sin(a),cos(a),0)
    local size = .75+random()*.55
    local obj = spawnClone('/art/destructibleWorld/'..name..'.dae',p,x,y,UP,V(size,size,size))
    if obj then
      local vel = V((dir.x*.6+x.x*.8)*eject,(dir.y*.6+x.y*.8)*eject,eject*(.25+random()*.65))
      debrisList[#debrisList+1] = {obj=obj,kind='fling',fragment=name,pivot=p,offset=V(),axis=y,
        X0=x,Y0=y,Z0=UP,disp=V(),vel=vel,theta=0,yaw=0,omega=2+random()*4,yawRate=random()*3-1.5,
        age=0,expire=5,zmin0=p.z-.025,groundZ=lo.z,nextGroundProbe=0,windDrag=name=='splinter' and .85 or nil}
    end
  end
end

local function fractureHeight(rec, base, height)
  if rec.treeFailure ~= 'snap' or height < 2.5 or rec.collidable == false then return end
  local file = rec.shape:lower():match('([^/\\]+)$') or ''
  if file:find('group',1,true) or file:find('blocker',1,true) or file:find('stump',1,true)
    or file:find('wall',1,true) or file:find('treeline',1,true) then return end
  local cut = height*(.13+.035*sin(base.x*.09+base.y*.11))
  if rec.impactPoint then
    cut = rec.impactPoint.z-base.z
    if cut < .35 then return end
  end
  return clamp(cut,.42,min(4.2,height*.32))
end

local function measureFractureRadius(rec, root, height, cut)
  -- A forest datablock's brush radius can include lower branches. Measure the
  -- standing collision mesh across the stem before removing the original tree.
  local estimate = min(rec.trunkR or INF,trunkRadius(height))
  local id = rec.kind == 'static' and rec.id or (forestObj and getObjId(forestObj))
  if not (id and Engine and Engine.castRay) then return estimate end
  local origin = vec3(root.x,root.y,root.z+cut*.86)
  local reach = clamp(estimate*3.5,.65,2.5)
  local radius
  for _,axis in ipairs({vec3(1,0,0),vec3(0,1,0)}) do
    local a,b = origin-axis*reach,origin+axis*reach
    local left,right = Engine.castRay(a,b,false,false),Engine.castRay(b,a,false,false)
    if left and right and left.pt and right.pt and getObjId(left.obj)==id and getObjId(right.obj)==id then
      local low,high = (left.pt-origin):dot(axis),(right.pt-origin):dot(axis)
      local half = (high-low)*.5
      if low<.035 and high>-.035 and half>.06 and half<.05+height*.045 then
        radius = min(radius or INF,half)
      end
    end
  end
  return radius or estimate
end

-- rec: broken record, dir: unit horizontal push direction, speed: impact speed (m/s)
local function startDebris(rec, dir, speed, push)
  push = push or 1
  local fp = ensureFootprint(rec)
  local P0, X0, Y0, Z0 = rec.pos0, rec.X0, rec.Y0, rec.Z0
  if not (P0 and X0) then return end
  if rec.material == construction.glass then
    spawnFragments(rec,rec.impactPoint,dir,speed,5)
    return
  end
  local cat = rec.cat
  local h = max(0.3, rec.wmax.z - rec.wmin.z)
  local base = V(fp.c.x, fp.c.y, rec.wmin.z)
  local scale = rec.kind == 'static' and getScaleVec(rec.obj) or rec.scale
  local upperOrigin,stump,cut,radius = P0,nil,nil,nil
  if cat.trunk then
    local root = V(base.x,base.y,clamp(P0.z,rec.wmin.z,rec.wmin.z+.22*h))
    cut = fractureHeight(rec,root,rec.wmax.z-root.z)
    if cut then
      loadDebrisMaterials()
      radius = clamp(rec.fractureRadius or trunkRadius(h),.075,1.2)
      local trunk = spawnClone('/art/destructibleWorld/fracturedStump.dae',root,X0,Y0,Z0,V(radius,radius,cut))
      if trunk then
        stump = {obj=trunk,kind='stump',treePart='stump',sourceKey=rec.key,settled=true,settledAt=0,
          age=0,solidType='Visible Mesh',pivot=root,cutHeight=cut}
        local fraction = cut/(rec.wmax.z-root.z)
        -- Preserve the native crown and its LODs. Shorten its trunk by the section
        -- left standing, keeping the pre-impact crown height and width at separation.
        upperOrigin = add(root,add(mul(sub(P0,root),1-fraction),mul(Z0,cut)))
        scale = V(scale.x,scale.y,scale.z*(1-fraction))
        base = add(root,mul(Z0,cut))
      end
    end
    rec.treeFailure = stump and 'snap' or 'uproot'
  end
  local obj = spawnClone(rec.shape, upperOrigin, X0, Y0, Z0, scale)
  if not obj then if stump then removeDebris(stump) end;return end
  local behavior = rec.material and rec.material.behavior or cat.behavior or 'topple'
  local bendPost = rec.streetPost and rec.breakSource == 'vehicle' and speed < 29
  if bendPost then behavior = 'topple' end
  if rec.railTerminal then behavior='shove' end
  if cat.id == 'wall' and (rec.material == construction.concrete or rec.material == construction.masonry) then behavior = 'topple' end
  -- A short timber panel can tear free in the wind. Vehicle strikes tip it at its posts.
  if rec.material == construction.timber and rec.breakSource == 'wind' and fp.maxDim <= 5 then behavior = 'fling' end
  if behavior == 'fling' and fp.maxDim > 5 then behavior = 'topple' end
  local axis = norm(cross(UP, dir))
  if len(axis) < 0.5 then axis = V(1, 0, 0) end
  local d = {
    obj = obj, kind = behavior, P0 = P0, X0 = X0, Y0 = Y0, Z0 = Z0, axis = axis,
    theta = 0, omega = 0, disp = V(0, 0, 0), vel = V(0, 0, 0), yaw = 0, yawRate = 0,
    age = 0, h = h, zmin0 = rec.wmin.z, groundZ = rec.wmin.z, settled = false,
  }
  if rec.collidable ~= false and (cat.trunk or cat.id == 'concrete_barrier' or behavior == 'hinge'
     or (cat.id == 'wall' and behavior == 'topple')) then
    d.solidType = (rec.savedCollision and rec.savedCollision ~= '') and rec.savedCollision or 'Collision Mesh'
  end
  if stump then
    d.kind,d.treePart,d.sourceKey,d.pivot = 'snapped','crown',rec.key,base
    d.cutHeight, d.radius = cut,radius
    d.h = max(1,h-cut)
    d.omega = clamp(speed*.46*push/d.h,.4,2.8)
    d.slideDir = len(dir)>.1 and dir or V(0,1,0)
    d.slideSpeed = clamp(speed*(rec.breakSource=='wind' and .065 or .12),1.8,5)
    d.floor = stump.pivot.z+radius*.75
    local reach = d.h*.7
    local ground = stump.pivot.z
    if core_terrain and core_terrain.getTerrainHeight then
      local ok,z = pcall(core_terrain.getTerrainHeight,vec3(base.x+dir.x*reach,base.y+dir.y*reach,base.z))
      if ok and type(z)=='number' then ground=z end
    end
    d.thetaMax = math.pi*.5-clamp(math.atan2(ground-stump.pivot.z,reach),-.35,.35)
    d.endCap = spawnClone('/art/destructibleWorld/fracturedButt.dae',upperOrigin,X0,Y0,Z0,V(radius,radius,radius))
    debrisList[#debrisList+1] = stump
  elseif behavior == 'hinge' then
    local along, reach = fp.a, fp.ha
    if fp.hb > fp.ha then along, reach = fp.b, fp.hb end
    local hit = rec.impactPoint or base
    local endSign = dot(sub(hit,base),along) >= 0 and -1 or 1
    d.pivot = add(base,mul(along,endSign*reach))
    local swing = endSign*(along.y*dir.x-along.x*dir.y)
    d.yawTarget = (swing >= 0 and 1 or -1)*rad(rec.material.spanAngle)*clamp(speed/24,.35,1)
    d.thetaMax = rad(rec.material == construction.rail and 18 or 30)
    d.foldTime = clamp(.9-speed*.014,.22,.8)
  elseif behavior == 'topple' or behavior == 'flatten' then
    -- pivot on the ground at the far edge of the footprint
    local reach = abs(dir.x * fp.a.x + dir.y * fp.a.y) * fp.ha + abs(dir.x * fp.b.x + dir.y * fp.b.y) * fp.hb
    d.pivot = add(base, mul(dir, reach))
    if bendPost then
      local rootZ = P0.z
      if core_terrain and core_terrain.getTerrainHeight then
        local z = core_terrain.getTerrainHeight(vec3(P0.x,P0.y,P0.z))
        if z then rootZ = clamp(z,rec.wmin.z,rec.wmax.z) end
      end
      d.pivot = V(P0.x,P0.y,rootZ)
    end
    d.thetaMax = rad(behavior == 'flatten' and 80 or 86)
    d.omega = clamp(speed * 0.5 * push / h, 0.25, behavior == 'flatten' and 6 or 3)
    if behavior == 'flatten' then d.sink = min(0.4, h * 0.3) end
  elseif behavior == 'fling' then
    d.pivot = add(base, V(0, 0, h * 0.5))
    local f = min((cat.fling or 0.5) * push, 1.1) * clamp(speed, 0, 40)
    d.vel = V(dir.x * f + (random() - 0.5) * 0.6, dir.y * f + (random() - 0.5) * 0.6, 1 + random() * 1.5 + f * 0.12)
    d.omega = clamp(f / max(h, 0.5), 1, 9) * (random() < 0.5 and 1 or -1)
    d.yawRate = (random() - 0.5) * 3
    d.windDrag = clamp((cat.fling or .5)*1.5/max(1,h*.38), .18, 1.15)
    d.nextGroundProbe = 0
  elseif behavior == 'shove' then
    d.pivot = add(base, V(0, 0, h * 0.5))
    local f = min((cat.shove or 0.3) * push, 0.9) * clamp(speed, 0, 40)
    d.vel = V(dir.x * f, dir.y * f, 0)
    d.yawRate = (random() - 0.5) * f * 0.6
  elseif behavior == 'crumble' or behavior == 'shatter' then
    d.pivot = base
    d.sinkDur = behavior == 'shatter' and 0.25 or clamp(h * 0.35, 1.0, 3.0)
    d.sinkDepth = h * 1.02
    d.tiltMax = behavior == 'shatter' and 0 or rad(4 + random() * 6)
    d.deleteWhenDone = true
  else
    d.pivot = base
  end
  d.offset = sub(upperOrigin, d.pivot)
  applyDebrisPose(d)
  debrisList[#debrisList + 1] = d
  trimDebris()
  if rec.breakSource == 'vehicle' then spawnFragments(rec,rec.impactPoint,dir,speed,3) end
end

local function updateDebris(dt)
  local n = #debrisList
  local alive = 0
  for i = 1, n do
    local d = debrisList[i]
    if not d.dead then
      d.age = d.age + dt
      if not d.settled then
        local k = d.kind
        if k == 'snapped' then
          d.omega = d.omega+1.5*G/d.h*sin(max(.06,d.theta))*dt
          d.theta = min(d.thetaMax,d.theta+d.omega*dt)
          if d.theta > .23 then
            d.vel.z = d.vel.z-G*dt
            d.disp.z = max(d.floor-d.pivot.z,d.disp.z+d.vel.z*dt)
            local grounded = d.pivot.z+d.disp.z <= d.floor+.001
            if grounded then d.vel.z=0 end
            d.disp.x = d.disp.x+d.slideDir.x*d.slideSpeed*dt
            d.disp.y = d.disp.y+d.slideDir.y*d.slideSpeed*dt
            d.slideSpeed = max(0,d.slideSpeed-(grounded and 4.8 or .35)*dt)
            if grounded and d.theta >= d.thetaMax and d.slideSpeed == 0 then d.settled=true;d.settledAt=d.age end
          end
        elseif k == 'hinge' then
          local p = min(1,d.age/d.foldTime)
          local fold = 1-(1-p)^2
          d.yaw, d.theta = d.yawTarget*fold, d.thetaMax*fold
          if p == 1 then d.settled = true; d.settledAt = d.age end
        elseif k == 'topple' or k == 'flatten' then
          local alpha = (1.5 * G / d.h) * sin(max(d.theta, 0.02))
          d.omega = d.omega + alpha * dt
          d.theta = d.theta + d.omega * dt
          if d.sink then d.disp.z = -d.sink * clamp(d.theta / d.thetaMax, 0, 1) end
          if d.theta >= d.thetaMax then
            d.theta = d.thetaMax
            if d.omega > 0.8 then d.omega = -d.omega * 0.2 else d.omega = 0; d.settled = true; d.settledAt = d.age end
          elseif d.theta < 0 then
            d.theta = 0; d.omega = abs(d.omega) * 0.3
          end
        elseif k == 'fling' then
          if d.wind and settings.enabled and simTime < debrisWindUntil then
            local drag = min(1, dt*d.windDrag)
            d.vel.x = d.vel.x + (d.wind.x-d.vel.x)*drag
            d.vel.y = d.vel.y + (d.wind.y-d.vel.y)*drag
            d.vel.z = d.vel.z + (d.wind.z-d.vel.z)*drag
          end
          d.vel.z = d.vel.z - G * dt
          d.disp.x = d.disp.x+d.vel.x*dt
          d.disp.y = d.disp.y+d.vel.y*dt
          d.disp.z = d.disp.z+d.vel.z*dt
          d.theta = d.theta + d.omega * dt
          d.yaw = d.yaw + d.yawRate * dt
          local bottom = d.zmin0 + d.disp.z
          if d.age >= d.nextGroundProbe or (bottom <= d.groundZ and d.vel.z < -1) then
            d.groundZ = surfaceHeight(add(d.pivot,d.disp), d.groundZ)
            d.nextGroundProbe = d.age + min(.12, 1/max(1,len(d.vel)))
          end
          local ground = d.groundZ
          if bottom <= ground and d.vel.z < 0 then
            d.disp.z = ground - d.zmin0
            d.vel.z = -d.vel.z * 0.2
            d.vel.x, d.vel.y = d.vel.x * 0.5, d.vel.y * 0.5
            d.omega, d.yawRate = d.omega * 0.4, d.yawRate * 0.4
            if len(d.vel) < 0.7 then d.settled = true; d.settledAt = d.age end
          end
        elseif k == 'shove' then
          local v, sp = norm(d.vel)
          sp = max(0, sp - 5 * dt)
          d.vel = mul(v, sp)
          d.disp = add(d.disp, mul(d.vel, dt))
          d.yaw = d.yaw + d.yawRate * dt
          d.yawRate = d.yawRate * max(0, 1 - 3 * dt)
          if sp <= 0.01 then d.settled = true; d.settledAt = d.age end
        elseif k == 'crumble' or k == 'shatter' then
          local p = clamp(d.age / d.sinkDur, 0, 1)
          local e = p * p * (3 - 2 * p)
          d.disp.z = -d.sinkDepth * e
          d.theta = (d.tiltMax or 0) * e
          if p >= 1 then d.settled = true; d.settledAt = d.age end
        else
          d.settled = true; d.settledAt = d.age
        end
        if d.obj then applyDebrisPose(d) end
      end
      if d.expire and d.age >= d.expire then
        removeDebris(d)
      elseif d.settled then
        if d.deleteWhenDone and d.age > (d.settledAt or 0) + 0.3 then
          removeDebris(d)
        elseif settings.debrisLifetime > 0 and d.age > (d.settledAt or 0) + settings.debrisLifetime then
          removeDebris(d)
        end
      end
    end
    if not d.dead then
      alive = alive+1
      if alive ~= i then debrisList[alive] = d end
    end
  end
  for i=alive+1,n do debrisList[i] = nil end
end

local nextSolidCheck, lastSolidBatch = 0, -INF
local function settleCollisions()
  if simTime < nextSolidCheck or #debrisList == 0 or type(getAllVehicles) ~= 'function' then return end
  -- Share storm collision rebuilds. Allow an independent batch when the storm
  -- has gone several seconds without changing static collision.
  if simTime < debrisWindUntil and not collisionDirty and simTime-lastSolidBatch < 7 then return end
  nextSolidCheck = simTime+1
  local positions, promoted = nil, 0
  for _,d in ipairs(debrisList) do
    if d.solidType and not d.solid and d.settled and d.obj then
      if not positions then
        positions = {}
        for _,vehicle in ipairs(getAllVehicles()) do
          pcall(function()
            local box = vehicle:getSpawnWorldOOBB()
            positions[#positions+1] = {p=box:getCenter(), radius=box:getHalfExtents():length()+1}
          end)
        end
      end
      if not d.solidMin then d.solidMin,d.solidMax=callBox(d.obj,'getWorldBox') end
      local lo,hi = d.solidMin,d.solidMax
      local nearby, clear = false, true
      if lo then
        for _,v in ipairs(positions) do
          local p = v.p
          local dx,dy,dz = max(lo.x-p.x,0,p.x-hi.x),max(lo.y-p.y,0,p.y-hi.y),max(lo.z-p.z,0,p.z-hi.z)
          local distance = dx*dx+dy*dy+dz*dz
          if distance <= v.radius*v.radius then clear=false; break end
          if distance < 160*160 then nearby=true end
        end
      end
      if clear and nearby then
        local ok = pcall(function()
          d.obj:setField('collisionType',0,d.solidType)
          d.obj:postApply()
        end)
        if ok then
          d.solid, collisionDirty = true, true
          promoted = promoted+1
        else
          d.solidType = nil
        end
        if promoted >= WIND_BATCH_SIZE*2 then break end
      end
    end
  end
  if promoted > 0 then lastSolidBatch=simTime end
end

-------------------------------------------------------------------------------
-- Damage & breaking
-------------------------------------------------------------------------------
local function health(rec)
  return rec.energy * settings.toughness - rec.damage
end

local function addDamage(rec, amount)
  if rec.damage == 0 then
    damagedList[#damagedList + 1] = rec
    stats.damaged = stats.damaged + 1
  end
  rec.damage = rec.damage + amount
end

local function applyLean(rec, dir)
  if rec.kind ~= 'static' or not rec.cat.lean then return end
  local fp = ensureFootprint(rec)
  if not (rec.pos0 and rec.X0) then return end
  local frac = clamp(rec.damage / max(rec.energy * settings.toughness, 1), 0, 1)
  local ang = rad(rec.cat.lean) * frac * 0.8
  local axis = norm(cross(UP, dir))
  if len(axis) < 0.5 then return end
  local pivot = V(fp.c.x, fp.c.y, rec.wmin.z)
  local pos = add(pivot, rotate(sub(rec.pos0, pivot), axis, ang))
  if setPose(rec.obj, pos, rotate(rec.X0, axis, ang), rotate(rec.Y0, axis, ang), rotate(rec.Z0, axis, ang)) then
    rec.leaning = true
  end
end

local function breakObject(rec, dir, speed, push, vehicleId, hitPoint, treeMode)
  if rec.broken then return end
  local fp=ensureFootprint(rec)
  if rec.cat.trunk then
    rec.treeFailure,rec.impactPoint=treeMode or 'snap',hitPoint
    if rec.pos0 and fp.c then
      local height=rec.wmax.z-rec.wmin.z
      local root=V(fp.c.x,fp.c.y,clamp(rec.pos0.z,rec.wmin.z,rec.wmin.z+.22*height))
      local cut=fractureHeight(rec,root,rec.wmax.z-root.z)
      if cut then rec.fractureRadius=measureFractureRadius(rec,root,height,cut) end
    end
  end
  if rec.kind == 'static' then
    rec.savedCollision = getFieldStr(rec.obj, 'collisionType')
    pcall(function() rec.obj:setField('collisionType', 0, 'None') end)
    pcall(function() rec.obj:postApply() end)
    setHidden(rec.obj, true)
    if rec.pos0 then setPosition(rec.obj, V(rec.pos0.x, rec.pos0.y, rec.pos0.z - 2000)) end
  else
    if not removeForestItem(rec) then
      warnOnce('forestRemove', 'Could not remove forest item; trees will not break')
      rec.unbreakable = true
      return
    end
  end
  rec.broken = true
  rec.breakSource, rec.impactVehicle, rec.breakSpeed = vehicleId and 'vehicle' or 'wind', vehicleId, speed
  rec.impactPoint = hitPoint
  brokenList[#brokenList + 1] = rec
  stats.broken = stats.broken + 1
  if rec.collidable ~= false then collisionDirty = true end
  startDebris(rec, dir, speed, push)
  if rec.cat.structure and rec.energy > 300000 then
    notify('Structure collapsed!')
  end
  return true
end

local function loadTree(rec, wind, speed2, elapsed, canBreak)
  if not rec.treeWindResistance then
    local name = rec.shape:lower()
    local conifer = name:find('fir',1,true) or name:find('pine',1,true) or name:find('spruce',1,true)
      or name:find('cedar',1,true) or name:find('cypress',1,true) or name:find('redwood',1,true) or name:find('hemlock',1,true)
    -- NWS EF tree indicators put the expected uprooting gust at 87 mph (softwood) or 91 mph (hardwood).
    local reference = (conifer and 87 or 91)*.44704
    rec.treeSnapRatio = ((conifer and 104 or 110)*.44704/reference)^2
    local h = max(.5,rec.wmax.z-rec.wmin.z)
    local crownRatio = min(rec.wmax.x-rec.wmin.x,rec.wmax.y-rec.wmin.y)/h
    local exposure = clamp(1.08-.16*crownRatio,.89,1.08)
    local defaultEnergy = clamp(15000*(h/5)^2.5,2500,5e6)
    rec.treeWindResistance = (reference*exposure)^2/defaultEnergy
  end
  local load = speed2 / max(1,rec.treeWindResistance*health(rec))
  local gap = simTime-(rec.treeWindAt or -INF)
  local previous = rec.windEpisode == windEpisode and (rec.treeWindDose or 0) or 0
  local dose = max(0,previous-2*max(0,gap-elapsed))
  -- About three seconds at the reference gust. Well above it a shorter gust can uproot the tree.
  if load >= 1 then dose = min(3,dose+elapsed*load*load) else dose = max(0,dose-elapsed*2) end
  rec.windEpisode, rec.treeWindAt, rec.treeWindDose = windEpisode, simTime, dose
  if dose >= 3 and canBreak and speed2 > 0 then
    local speed = sqrt(speed2)
    return breakObject(rec,V(wind.x/speed,wind.y/speed,0),speed,.9,nil,nil,load >= rec.treeSnapRatio and 'snap' or 'uproot')
  end
  return false
end

local function loadScenery(rec, fields, sampleWind, elapsed, canBreak)
  if rec.windPass == windPass or rec.broken or rec.unbreakable or not windCategories[rec.cat.id] then return false end
  rec.windPass = windPass
  local h = rec.wmax.z-rec.wmin.z
  if not rec.windPoint then
    rec.windPoint = V((rec.wmin.x+rec.wmax.x)*.5, (rec.wmin.y+rec.wmax.y)*.5, rec.wmin.z+h*(rec.cat.trunk and .65 or .5))
  end
  local wind = sampleWind(rec.windPoint, fields)
  local speed2 = wind.x*wind.x + wind.y*wind.y
  if rec.cat.trunk then return loadTree(rec,wind,speed2,elapsed,canBreak) end
  if speed2 < 23*23 then return false end
  local speed = sqrt(speed2)
  local ux, uy = wind.x/speed, wind.y/speed
  local fp = ensureFootprint(rec)
  local width = 2*(fp.ha*abs(ux*fp.a.y-uy*fp.a.x) + fp.hb*abs(ux*fp.b.y-uy*fp.b.x))
  -- Air passes through wire mesh and the open space above and below a steel rail.
  local solid = rec.material == construction.wire and .23 or (rec.material == construction.rail and .32 or .82)
  local area = width*h*solid
  local work = .613*speed2*area*clamp(h*.17, .25, 2.4)
  if work >= health(rec) then
    return canBreak and breakObject(rec, V(ux,uy,0), speed, .9)
  end
  local strength = rec.energy*settings.toughness
  if settings.damageAccumulation and work >= strength*.24 then
    addDamage(rec, work*.21*elapsed)
    if rec.kind == 'static' and rec.cat.lean and rec.damage-(rec.lastWindLean or 0) >= strength*.13 then
      applyLean(rec,V(ux,uy,0))
      rec.lastWindLean = rec.damage
    end
  end
  return false
end

function M.clearWind()
  windEpisode = windEpisode+1
  debrisWindUntil = 0
  for _, d in ipairs(debrisList) do d.wind = nil end
end

function M.applyWind(fields, sampleWind, elapsed)
  if not available or not indexed or not settings.enabled or elapsed <= 0 or editorActive() then return 0 end
  local areas, broken = {}, 0
  windPass = windPass+1
  local canBreak = simTime >= nextWindBreakAt
  local budget = WIND_BATCH_SIZE*windBatchScale
  for _, field in ipairs(fields) do
    local range = field.radius * 1.7
    local x, y = field.x, field.y
    -- Revisit trees directly under the core while the wider forest query rotates
    -- through its bounded sample. Each tree still receives at most one dose per pass.
    local core = min(10,field.radius*.18)
    local close = gridQuery(x-core, y-core, x+core, y+core, {})
    forestQuery(x,y,field.z,core,close,36)
    local candidates = {}
    for _, rec in ipairs(close) do
      if rec.cat.trunk then candidates[#candidates+1] = rec end
    end
    gridQuery(x-range, y-range, x+range, y+range, candidates)
    forestQuery(x, y, field.z, range, candidates, 200)
    if #candidates > 0 then areas[#areas+1] = {records=candidates, nextIndex=1} end
  end
  -- Give each path one successful break per turn, even when it has many ineligible meshes.
  while #areas > 0 and broken < budget do
    for i=#areas,1,-1 do
      local area = areas[i]
      while area.nextIndex <= #area.records do
        local rec = area.records[area.nextIndex]
        area.nextIndex = area.nextIndex+1
        if loadScenery(rec,fields,sampleWind,elapsed,canBreak) then
          broken = broken+1
          break
        end
      end
      if area.nextIndex > #area.records then table.remove(areas,i) end
      if broken == budget then break end
    end
  end
  if broken > 0 then
    stats.windBroken = stats.windBroken+broken
    nextWindBreakAt = simTime+WIND_BATCH_INTERVAL*max(1,broken/WIND_BATCH_SIZE)
  end
  debrisWindUntil = simTime+max(.5,elapsed*1.5)
  for _, d in ipairs(debrisList) do
    if d.windDrag and not d.dead then
      local wind = sampleWind(add(d.pivot,d.disp), fields)
      d.wind = V(wind.x,wind.y,wind.z)
      if d.settled and d.wind.z*d.windDrag > G*1.05 then
        d.settled, d.settledAt = false, nil
      end
    end
  end
  return broken
end

-- Repair everything that was broken or damaged this session
function M.resetWorld()
  windEpisode = windEpisode+1
  local needsCollisionReload = collisionDirty
  for _, d in ipairs(debrisList) do removeDebris(d) end
  debrisList = {}
  local forestFailed = 0
  for _, rec in ipairs(brokenList) do
    if rec.collidable ~= false then needsCollisionReload = true end
    if rec.kind == 'static' then
      local obj = rec.obj
      pcall(function() obj:setField('collisionType', 0, rec.savedCollision ~= '' and rec.savedCollision or 'Collision Mesh') end)
      pcall(function() obj:postApply() end)
      if rec.pos0 and rec.X0 then setPose(obj, rec.pos0, rec.X0, rec.Y0, rec.Z0)
      elseif rec.pos0 then setPosition(obj, rec.pos0) end
      setHidden(obj, false)
    else
      if not restoreForestItem(rec) then forestFailed = forestFailed + 1 end
      forestCache[rec.key] = nil
    end
    rec.broken = false
    rec.breakSource, rec.impactVehicle, rec.breakSpeed, rec.impactPoint = nil, nil, nil, nil
    rec.treeFailure = nil
    rec.damage = 0
  end
  for _, rec in ipairs(damagedList) do
    if rec.leaning and rec.pos0 and rec.X0 then
      setPose(rec.obj, rec.pos0, rec.X0, rec.Y0, rec.Z0)
      needsCollisionReload = true
    end
    rec.leaning = false
    rec.lastWindLean = nil
    rec.damage = 0
  end
  brokenList, damagedList = {}, {}
  pairsState, pending = {}, {}
  stats.broken, stats.damaged, stats.windBroken = 0, 0, 0
  forestAll = nil
  debrisWindUntil = 0
  nextWindBreakAt = simTime
  if forestFailed > 0 then
    notify(string.format('%d trees could not be restored; reload the level to restore them.', forestFailed))
  end
  if needsCollisionReload then reloadCollision() end
  collisionDirty = false
end

-------------------------------------------------------------------------------
-- Vehicles
-------------------------------------------------------------------------------
local massCmd = [[
local m = 0
for _, n in pairs((v and v.data and v.data.nodes) or {}) do m = m + (n.nodeWeight or 0) end
local id = objectId or (obj.getId and obj:getId()) or -1
obj:queueGameEngineLua('if extensions.destructibleWorld then extensions.destructibleWorld.setVehicleMass(' .. tostring(id) .. ',' .. tostring(m) .. ') end')
]]

function M.setVehicleMass(id, m)
  if type(m) == 'number' and m > 1 then vehMass[id] = m end
end

local function requestMass(veh, id)
  if massRequested[id] then return end
  massRequested[id] = true
  pcall(function() veh:queueLuaCommand(massCmd) end)
end

local function getVehicles()
  local list = {}
  if not settings.affectAllVehicles then
    local ok, v = pcall(function() return be:getPlayerVehicle(0) end)
    if ok and v then list[1] = v end
    return list
  end
  if type(getAllVehicles) == 'function' then
    local ok, l = pcall(getAllVehicles)
    if ok and type(l) == 'table' then return l end
  end
  pcall(function()
    for i = 0, be:getObjectCount() - 1 do list[#list + 1] = be:getObject(i) end
  end)
  return list
end

local function getVehDims(veh, id)
  local d = vehDims[id]
  if d then return d end
  local L, W, H
  pcall(function() L, W, H = veh:getInitialLength(), veh:getInitialWidth(), veh:getInitialHeight() end)
  if not (type(L) == 'number' and L > 0.3) then
    pcall(function()
      local he = P(veh:getSpawnWorldOOBB():getHalfExtents())
      local t = { he.x, he.y, he.z }
      table.sort(t, function(a, b) return a > b end)
      L, W, H = t[1] * 2, t[2] * 2, t[3] * 2
    end)
  end
  if not (type(L) == 'number' and L > 0.3) then L, W, H = 4.5, 1.9, 1.5 end
  d = { L = L, W = W, H = H or 1.5 }
  vehDims[id] = d
  return d
end

-- How effectively a vehicle delivers its kinetic energy into what it hits.
-- Heavy and dense vehicles (trucks, buses, tanks, construction machines) crumple
-- far less than a car, so more of their energy goes into the object.
local function impactFactor(mass, dims)
  local massF = clamp((mass / 1500) ^ 0.3, 0.75, 3)          -- 15 t ~2.0x, 40 t ~2.7x
  local vol = max(dims.L * dims.W * dims.H, 0.5)
  local densF = clamp((mass / vol / 120) ^ 0.25, 0.85, 1.6)  -- car ~1.0, loaded truck ~1.3, tank ~1.6
  local f = min(massF * densF, 4.5)
  return f ^ max(settings.vehicleScaling, 0)
end

local function forgetVehicleContacts(id)
  motionSamples[id], vehStates[id] = nil, nil
  for key,st in pairs(pairsState) do
    if st.vid == id then pairsState[key],pending[key] = nil,nil end
  end
end

local function continuousMotion(veh, id, speed)
  local p = veh:getPosition()
  local last = motionSamples[id]
  if last then
    local elapsed = simTime-last.at
    local dx,dy,dz = p.x-last.x,p.y-last.y,p.z-last.z
    local reach = 4+1.5*last.speed*elapsed
    -- The engine can report a one-frame velocity of kilometres per second on
    -- a reset or teleport. Never let that discontinuity sweep across a map.
    if dx*dx+dy*dy+dz*dz > reach*reach or speed-last.speed > max(70,600*elapsed) then
      forgetVehicleContacts(id)
      skipImpactsUntil[id] = simTime+.15
    end
  else
    last = {}
    if speed > 70 then skipImpactsUntil[id] = simTime+.15 end
  end
  last.x,last.y,last.z,last.speed,last.at = p.x,p.y,p.z,speed,simTime
  motionSamples[id] = last
  return simTime >= (skipImpactsUntil[id] or 0)
end

local function getVehState(veh)
  local id = getObjId(veh)
  local vel = P(veh:getVelocity())
  if not vel or not continuousMotion(veh,id,len(vel)) then return nil end
  local dims = getVehDims(veh, id)
  requestMass(veh, id)
  local mass = vehMass[id] or 1500
  local factor = impactFactor(mass, dims)
  if dot(vel,vel) < settings.minImpactSpeed^2 then
    -- Pending contacts still need the velocity of a vehicle that just came to a stop.
    return {id=id, vel=vel, mass=mass, factor=factor}
  end
  local center, box
  pcall(function() box = veh:getSpawnWorldOOBB(); center = P(box:getCenter()) end)
  if not center then center = getPos(veh) end
  if not center then return nil end
  local fwd
  pcall(function() fwd = P(veh:getDirectionVector()) end)
  fwd = fwd and norm(flat(fwd)) or V(0, 1, 0)
  if len(fwd) < 0.5 then fwd = V(0, 1, 0) end
  local right = V(fwd.y, -fwd.x, 0)
  local e, f, halfHeight = dims.L*.5, dims.W*.5, dims.H*.5
  local half, x, y, z
  if box then
    half = box:getHalfExtents()
    x, y, z = box:getAxis(0), box:getAxis(1), box:getAxis(2)
    e = abs(dot(x,fwd))*half.x + abs(dot(y,fwd))*half.y + abs(dot(z,fwd))*half.z
    f = abs(dot(x,right))*half.x + abs(dot(y,right))*half.y + abs(dot(z,right))*half.z
    halfHeight = abs(x.z)*half.x + abs(y.z)*half.y + abs(z.z)*half.z
  end
  return {
    id = id, veh = veh, vel = vel, c = center, p = fwd, q = right,
    e = e, f = f, zmin = center.z-halfHeight, zmax = center.z+halfHeight,
    mass = mass, half = half, axisX = x, axisY = y, axisZ = z,
    factor = factor,
    push = clamp((mass / 1500) ^ 0.25, 0.8, 1.6), -- heavier vehicles throw debris harder
  }
end

-------------------------------------------------------------------------------
-- Impact logic
-------------------------------------------------------------------------------
local function hitSurface(vs, rec, first, last, minClosing)
  local hit = Engine.castRay(first,last,false,false)
  if hit and hit.obj and hit.norm and getObjId(hit.obj) == rec.id then
    local closing = -dot(vs.vel,hit.norm)
    if closing >= minClosing then return closing,hit.norm,hit.pt end
  end
end

local function vehicleFaceHit(vs, rec, dt, minClosing)
  if not (Engine and Engine.castRay and vs.half and rec.id) then return end
  local dir, speed = norm(vs.vel)
  if speed < minClosing then return end
  local motion = vec3(dir.x,dir.y,dir.z)
  local center = vec3(vs.c.x,vs.c.y,vs.c.z)
  local a,b,c = vs.axisX,vs.axisY,vs.axisZ
  local ex,ey,ez = vs.half.x,vs.half.y,vs.half.z
  -- Probe the leading face of the rolling car, including its corners. Each short
  -- ray must hit this exact object's collision mesh before the wall can give way.
  if abs(dot(dir,b)) > abs(dot(dir,a)) then a,b,ex,ey=b,a,ey,ex end
  if abs(dot(dir,c)) > abs(dot(dir,a)) then a,c,ex,ez=c,a,ez,ex end
  local front = center+a*(dot(dir,a)>=0 and ex or -ex)
  local across,up = b*(ey*.85), c*(ez*.85)
  local travel = min(2,speed*(dt+.025))+.06
  -- A signpost can fall between corner rays. Aim through its footprint and clip
  -- the ray to the rotating car's own box before checking the actual collision mesh.
  if rec.cat.flimsy then
    local aim = vec3(rec.fp.c.x,rec.fp.c.y,clamp(center.z,rec.wmin.z,rec.wmax.z))
    local offset = aim-center
    local side = offset-motion*offset:dot(motion)
    local enter,leave = -INF,INF
    for i,axis in ipairs({a,b,c}) do
      local extent = i==1 and ex or (i==2 and ey or ez)
      local s,t = side:dot(axis),motion:dot(axis)
      if abs(t) < .00001 then
        if abs(s)>extent then leave=-INF;break end
      else
        local near,far = (-extent-s)/t,(extent-s)/t
        enter,leave=max(enter,min(near,far)),min(leave,max(near,far))
      end
    end
    if leave>enter then
      local tip = center+side+motion*leave
      local closing,n,pt = hitSurface(vs,rec,tip-motion*.65,tip+motion*travel,minClosing)
      if closing then return closing,n,pt end
    end
  end
  for i=0,4 do
    local tip = front
    if i>0 then tip=front+(i%2==0 and across or -across)+(i<=2 and up or -up) end
    local closing,n,pt = hitSurface(vs,rec,tip-motion*.55,tip+motion*travel,minClosing)
    if closing then return closing,n,pt end
  end
end

local function tryShellImpact(vs, rec, dt)
  local width = min(vs.e,vs.f)*2
  local patch = 32000+18000*min(4,width*(vs.zmax-vs.zmin))
  local cost = patch*max(0,health(rec))/rec.shellBaseEnergy
  local effectiveMass = vs.mass*vs.factor
  local closing, normal, point = vehicleFaceHit(vs,rec,dt,max(settings.minImpactSpeed,sqrt(3*cost/effectiveMass)))
  if not closing then return end
  -- A single-piece shed loses its collider. Charge only the wall's energy against
  -- the normal component of momentum, preserving the tangential component.
  if breakObject(rec,norm(flat(vs.vel)),closing,vs.push,vs.id,P(point)) then
    local loss = closing-sqrt(max(0,closing^2-2*cost/effectiveMass))
    vs.veh:queueLuaCommand(string.format(
      'local n=vec3(%.8f,%.8f,%.8f) local loss=math.min(%.5f,math.max(0,-obj:getVelocity():dot(n))) if loss>0 then thrusters.applyAccel(n*(loss/.04),.04) end',
      normal.x,normal.y,normal.z,loss))
    return true
  end
end

-- Clip the measured post axis against the current car body box. This also
-- covers stock decorative LODs which provide no dedicated collision surface.
-- A car passing above the plate or alongside the stem must leave it standing.
local function streetPostContact(vs, rec)
  if not (vs.half and rec.Z0 and rec.Z0.z > .85) then return end
  local center = vs.c
  local origin, axis = rec.pos0, rec.Z0
  local first = (rec.wmin.z-origin.z)/axis.z
  local last = (rec.wmax.z-origin.z)/axis.z
  local delta = sub(origin,center)
  for i,bodyAxis in ipairs({vs.axisX,vs.axisY,vs.axisZ}) do
    local extent = i==1 and vs.half.x or (i==2 and vs.half.y or vs.half.z)
    extent = max(.02,extent-.06)
    local pos, slope = dot(delta,bodyAxis), dot(axis,bodyAxis)
    if abs(slope)<.00001 then
      if abs(pos)>extent then return end
    else
      local a,b = (-extent-pos)/slope,(extent-pos)/slope
      first,last = max(first,min(a,b)),min(last,max(a,b))
      if first>last then return end
    end
  end
  return add(origin,mul(axis,clamp((center.z-origin.z)/axis.z,first,last)))
end

local function handleCandidate(vs, rec, dt)
  if rec.broken or rec.unbreakable or rec.wholeBuilding then return end
  local T = max(settings.lookahead, dt * 2.5)
  local dz = vs.vel.z*T
  if rec.wmax.z < vs.zmin+min(0,dz) or rec.wmin.z > vs.zmax+max(0,dz) then return end
  local fp = ensureFootprint(rec)
  if not fp.c then return end
  local tEnter, _, dir, closing = sweptOBB(vs.c,vs.p,vs.q,vs.e,vs.f,vs.vel,fp.c,fp.a,fp.b,fp.ha,fp.hb,T,
    vs.zmin,vs.zmax,rec.wmin.z,rec.wmax.z)
  local key = tostring(vs.id) .. '|' .. rec.key
  local st = pairsState[key]
  if not tEnter then return end
  if not st then
    st = { seen = simTime, vid=vs.id }
    -- first seen already overlapping: we are inside/under it (gas station canopy, garage...) -> ignore
    if tEnter < 0 then st.ignore = true end
    pairsState[key] = st
  end
  st.seen = simTime
  if rec.shellBaseEnergy and tEnter <= dt+.035 and tryShellImpact(vs,rec,dt) then return end
  if rec.cat.flimsy and rec.material ~= construction.wire and rec.kind == 'static' and tEnter<=dt+.035 then
    local minimum = max(settings.minImpactSpeed,sqrt(2*max(0,health(rec))/(vs.mass*vs.factor)))
    local speed,_,hit=vehicleFaceHit(vs,rec,dt,minimum)
    if speed then breakObject(rec,norm(flat(vs.vel)),speed,vs.push,vs.id,P(hit));return end
    if rec.streetPost then
      local pushDir,approach = norm(flat(vs.vel))
      local contact = approach >= minimum and streetPostContact(vs,rec)
      if contact then
        local absorbed = max(0,health(rec))
        if breakObject(rec,pushDir,approach,vs.push,vs.id,contact) then
          local loss = approach-sqrt(max(0,approach^2-2*absorbed/(vs.mass*vs.factor)))
          vs.veh:queueLuaCommand(string.format('thrusters.applyAccel(vec3(%.5f,%.5f,0),.06)',
            -pushDir.x*loss/.06,-pushDir.y*loss/.06))
        end
        return
      end
    end
  end
  if st.ignore or st.contact then return end
  if st.cooldownUntil and simTime < st.cooldownUntil then return end
  -- long thin objects (guardrails, fences, walls) are usually chained segments:
  -- only the velocity across their long axis loads them, never along it
  local longH, shortH = max(fp.ha, fp.hb), min(fp.ha, fp.hb)
  if dir.z == 0 and not rec.railTerminal and longH > 3 * shortH and longH > 1 then
    local n = (fp.ha < fp.hb) and fp.a or fp.b
    local s = vs.vel.x * n.x + vs.vel.y * n.y
    local sg = s >= 0 and 1 or -1
    dir = V(n.x * sg, n.y * sg, 0)
    closing = abs(s)
  end
  if closing < settings.minImpactSpeed then return end

  local ke = 0.5 * vs.mass * closing * closing * vs.factor
  local hp = health(rec)
  local willBreak = ke >= hp
  if willBreak then
    local frac = hp / ke
    local flexible = rec.material == construction.rail or rec.material == construction.wire
    local pre = not flexible and not rec.cat.trunk and (rec.cat.flimsy
      or (frac <= settings.preBreakFraction and fp.maxDim < 3 and not rec.cat.structure))
    if pre and tEnter <= dt+.035 then
      if rec.kind == 'forest' and tEnter <= dt then
        breakObject(rec,norm(flat(vs.vel)),closing,vs.push,vs.id,vs.c)
        return
      elseif rec.kind == 'static' and not rec.cat.flimsy then
        local speed,_,hit = vehicleFaceHit(vs,rec,dt,max(settings.minImpactSpeed,sqrt(2*max(0,hp)/(vs.mass*vs.factor))))
        if speed then
          breakObject(rec,norm(flat(vs.vel)),speed,vs.push,vs.id,P(hit))
          return
        end
      end
    end
    st.frac = frac
  end
  if tEnter <= dt+.035 then
    st.contact = true
    st.contactAt = simTime + max(tEnter, 0)
    st.dir, st.sn0, st.vid, st.rec, st.willBreak, st.mass = dir, closing, vs.id, rec, willBreak, vs.mass
    st.factor, st.push, st.travelDir = vs.factor, vs.push, norm(flat(vs.vel))
    if willBreak then
      st.evalAt = st.contactAt + max(st.frac * settings.crashPulse, dt * 0.9)
    else
      st.evalAt = st.contactAt + max(0.06, dt * 0.9)
    end
    st.deadline = st.evalAt+.10
    st.impactPoint = add(vs.c,mul(vs.vel,max(tEnter,0)))
    st.peakLost = 0
    pending[key] = st
  end
end

local function processPending(dt)
  for key, st in pairs(pending) do
    if simTime >= st.evalAt - dt * 0.5 then
      local vs, rec = vehStates[st.vid], st.rec
      local finished = not vs or rec.broken or simTime >= st.deadline
      if vs and not rec.broken then
        local normalSpeed = dot(vs.vel,st.dir)
        local decel = st.sn0-normalSpeed
        -- Gravity and ordinary braking during the short observation window do
        -- not count as impact confirmation. Observe more than one physics frame.
        if decel >= max(.8,.10*st.sn0,12*max(0,simTime-st.contactAt)) then
          local lost = .5*st.mass*st.factor*(st.sn0^2-max(normalSpeed,0)^2)
          st.peakLost = max(st.peakLost,lost)
          if st.willBreak and st.peakLost >= max(1,health(rec)*.20) then
            breakObject(rec,st.travelDir,st.sn0,st.push,st.vid,st.impactPoint)
            finished = true
          end
        end
        if finished and not rec.broken then
          if st.peakLost == 0 then
            st.ignore = true
          elseif settings.damageAccumulation then
            local material = rec.material
            if rec.cat.id == 'wall' and material and material.fragment == 'masonryChip' and st.peakLost > 18000 then
              spawnFragments(rec,st.impactPoint,mul(st.travelDir,-1),st.sn0,2)
            end
            local yield = rec.energy*settings.toughness*(material and material.yield or .035)
            local permanent = (st.peakLost-yield)*(material and material.transfer or .8)
            if permanent > 0 then
              addDamage(rec,permanent)
              if health(rec) <= 0 then
                breakObject(rec,st.travelDir,st.sn0,st.push,st.vid,st.impactPoint)
              else
                applyLean(rec,st.dir)
              end
            end
          end
        end
      end
      if finished then
        pending[key], st.contact = nil, false
        st.cooldownUntil = simTime+.75
      end
    end
  end
end

local function cleanupPairs()
  for key, st in pairs(pairsState) do
    if simTime - st.seen > 1.0 and not st.contact then pairsState[key] = nil end
  end
end

local function drawDebug(cands)
  pcall(function()
    for _, rec in ipairs(cands) do
      local fp = rec.fp
      if fp then
        local z = rec.wmin.z + 0.2
        local col = ColorF(1, clamp(1 - rec.damage / max(rec.energy, 1), 0, 1), 0, 1)
        local corners = {}
        for i, s in ipairs({ { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }) do
          local c = add(add(fp.c, mul(fp.a, fp.ha * s[1])), mul(fp.b, fp.hb * s[2]))
          corners[i] = vec3(c.x, c.y, z)
        end
        for i = 1, 4 do debugDrawer:drawLine(corners[i], corners[i % 4 + 1], col) end
        debugDrawer:drawTextAdvanced(vec3(fp.c.x, fp.c.y, rec.wmax.z),
          String(string.format('%s %.0fkJ', rec.cat.id, health(rec) / 1000)), ColorF(1, 1, 1, 1), true, false, ColorI(0, 0, 0, 160))
      end
    end
  end)
end

local function processVehicles(dt)
  vehStates = {}
  local debugCands = settings.debugDraw and {} or nil
  for _, veh in ipairs(getVehicles()) do
    local ok, vs = pcall(getVehState, veh)
    if ok and vs then
      vehStates[vs.id] = vs
      if vs.c then
        local T = max(settings.lookahead, dt * 2.5)
        local r = vs.e + vs.f + 0.5
        local ex, ey = vs.vel.x * T, vs.vel.y * T
        local minx, maxx = vs.c.x - r + min(0, ex), vs.c.x + r + max(0, ex)
        local miny, maxy = vs.c.y - r + min(0, ey), vs.c.y + r + max(0, ey)
        local cands = gridQuery(minx, miny, maxx, maxy, {})
        local fr = sqrt((maxx - minx) ^ 2 + (maxy - miny) ^ 2) * 0.5 + 1
        forestQuery((minx + maxx) * 0.5, (miny + maxy) * 0.5, vs.c.z, fr, cands)
        for _, rec in ipairs(cands) do
          local okc, err = pcall(handleCandidate, vs, rec, dt)
          if not okc then warnOnce('cand', 'Impact check error: %s', tostring(err)) end
        end
        if debugCands then for _, c in ipairs(cands) do debugCands[#debugCands + 1] = c end end
      end
    end
  end
  if debugCands then drawDebug(debugCands) end
end

-------------------------------------------------------------------------------
-- Indexing / lifecycle
-------------------------------------------------------------------------------
local function levelLoaded()
  local ok, mg = pcall(function() return scenetree.MissionGroup end)
  return ok and mg ~= nil
end

local function clearWorld()
  for _, d in ipairs(debrisList) do removeDebris(d) end
  grid, debrisList, brokenList, damagedList = {}, {}, {}, {}
  pairsState, pending, forestCache, forestDataCache = {}, {}, {}, {}
  motionSamples, skipImpactsUntil, vehStates = {}, {}, {}
  forestAll, forestObj, forestData, forestMode = nil, nil, nil, nil
  staticCount = 0
  stats.broken, stats.damaged, stats.windBroken = 0, 0, 0
  windPass, nextWindBreakAt, collisionDirty = 0, simTime, false
  windBatchScale, debrisWindUntil = 1, 0
  indexed = false
end

function M.reindex()
  if levelLoaded() and hasWorldChanges() then M.resetWorld() end
  clearWorld()
  if not available or not levelLoaded() then return end
  local t0 = os.clock()
  indexStatics()
  findForest()
  indexed = true
  logf('I', 'Indexed %d breakable static objects (%s forest) in %.2fs',
    staticCount, forestData and 'with' or 'no', os.clock() - t0)
end

-------------------------------------------------------------------------------
-- Settings window (ImGui)
-------------------------------------------------------------------------------
local showWindow = false
local imPtrs = {}
local windowOpenPtr
local settingsDirty = false

local function imCheckbox(im, label, key, reindex)
  local p = imPtrs[key]
  if not p then p = im.BoolPtr(settings[key]); imPtrs[key] = p end
  p[0] = settings[key]
  if im.Checkbox(label, p) then
    settings[key] = p[0]; settingsDirty = true
    if reindex then M.reindex() end
  end
end

local function imSlider(im, label, key, lo, hi, fmt)
  local p = imPtrs[key]
  if not p then p = im.FloatPtr(settings[key]); imPtrs[key] = p end
  p[0] = settings[key]
  if im.SliderFloat(label, p, lo, hi, fmt or '%.2f') then
    settings[key] = p[0]; settingsDirty = true
  end
end

local function drawWindow()
  if not showWindow then return end
  local im = ui_imgui
  if not im then return end
  local ok, err = pcall(function()
    if not windowOpenPtr then windowOpenPtr = im.BoolPtr(true) end
    windowOpenPtr[0] = true
    if im.Begin('Destructible World', windowOpenPtr) then
      imCheckbox(im, 'Enabled', 'enabled')
      imCheckbox(im, 'Static objects (signs, fences, poles, buildings)', 'affectStatics', true)
      imCheckbox(im, 'Forest trees & bushes', 'affectForest')
      imCheckbox(im, 'Walls & buildings', 'affectStructures', true)
      imCheckbox(im, 'AI / all vehicles (off = player only)', 'affectAllVehicles')
      imCheckbox(im, 'Damage accumulates from weak hits', 'damageAccumulation')
      imSlider(im, 'Toughness', 'toughness', 0.1, 5, '%.2fx')
      imSlider(im, 'Heavy vehicle advantage', 'vehicleScaling', 0, 2, '%.2f')
      imSlider(im, 'Debris lifetime (s, 0 = forever)', 'debrisLifetime', 0, 600, '%.0f')
      imCheckbox(im, 'Collapse notifications', 'notifyCollapses')
      imCheckbox(im, 'Debug draw', 'debugDraw')
      im.Separator()
      im.Text(string.format('Breakable static objects: %d', staticCount))
      pcall(function()
        local pv = be:getPlayerVehicle(0)
        local vs = pv and vehStates[getObjId(pv)]
        if vs then im.Text(string.format('Your vehicle: %.0f kg, impact power %.2fx', vs.mass, vs.factor)) end
      end)
      im.Text(string.format('Forest: %s', forestData and (forestMode or 'ready') or 'none found'))
      im.Text(string.format('Broken: %d   Damaged: %d   Debris: %d', stats.broken, stats.damaged, #debrisList))
      if im.Button('Repair world') then M.resetWorld() end
      im.SameLine()
      if im.Button('Re-scan level') then M.reindex() end
      im.SameLine()
      if im.Button('Reset settings') then settings = copyDefaults(); imPtrs = {}; settingsDirty = true; M.reindex() end
    end
    im.End()
  end)
  if not ok then warnOnce('imgui', 'Settings window error: %s', tostring(err)); showWindow = false end
  if windowOpenPtr and not windowOpenPtr[0] then showWindow = false end
  if settingsDirty and not showWindow then saveSettings(); settingsDirty = false end
end

function M.toggleWindow()
  showWindow = not showWindow
  if not showWindow and settingsDirty then saveSettings(); settingsDirty = false end
end

function M.setEnabled(v)
  settings.enabled = v and true or false
  saveSettings()
end

function M.toggleEnabled()
  M.setEnabled(not settings.enabled)
  pcall(function() ui_message('Destructible World ' .. (settings.enabled and 'enabled' or 'disabled'), 3, logTag) end)
end

function M.isAvailable() return available end
function M.getSettings() return settings end
function M.setSetting(k, v)
  if defaults[k] == nil then return end
  settings[k] = v
  saveSettings()
  if k == 'affectStatics' or k == 'affectStructures' or k == 'maxObjectSize' or k == 'categoryOverrides' then M.reindex() end
  imPtrs[k] = nil
end

-------------------------------------------------------------------------------
-- Hooks
-------------------------------------------------------------------------------
local function onUpdate(dtReal, dtSim, dtRaw)
  if not available then return end
  drawWindow()
  if editorActive() then
    if hasWorldChanges() then M.resetWorld() end
    return
  end
  if not indexed then
    if (os.clock() - indexAttemptAt) > 2 and levelLoaded() then
      indexAttemptAt = os.clock()
      M.reindex()
    end
    if not indexed then return end
  end
  local dt = dtSim or dtReal or 0
  if dt <= 0 then return end
  simTime = simTime + dt
  updateDebris(dt)
  if settings.enabled then
    processVehicles(dt)
    processPending(dt)
    cleanupPairs()
    settleCollisions()
  end
  if collisionDirty then
    reloadCollision()
    collisionDirty = false
  end
end

local function onExtensionLoaded()
  loadSettings()
  logf('I', 'Destructible World loaded')
  if levelLoaded() then M.reindex() end
end

local function onExtensionUnloaded()
  if hasWorldChanges() then pcall(M.resetWorld) end
  saveSettings()
end

local function onClientPostStartMission()
  M.reindex()
end

local function onClientEndMission()
  clearWorld()
end

local function onVehicleSpawned(id)
  forgetVehicleContacts(id)
  skipImpactsUntil[id] = simTime+.20
  massRequested[id] = nil; vehDims[id] = nil
end

local function onVehicleResetted(id)
  forgetVehicleContacts(id)
  skipImpactsUntil[id] = simTime+.20
  massRequested[id] = nil
end

local function onVehicleDestroyed(id)
  forgetVehicleContacts(id)
  skipImpactsUntil[id] = nil
  vehMass[id], vehDims[id], massRequested[id] = nil, nil, nil
end

local function onEditorActivated()
  if hasWorldChanges() then M.resetWorld() end
end

function M.onModDeactivated()
  if available and not FS:fileExists(BOOT_PATH) then
    if levelLoaded() and hasWorldChanges() then M.resetWorld() end
    clearWorld()
    showWindow, available = false, false
  end
end

function M.onModActivated()
  if not available and FS:fileExists(BOOT_PATH) then
    available = true
    M.reindex()
  end
end

M.onUpdate = onUpdate
M.onExtensionLoaded = onExtensionLoaded
M.onExtensionUnloaded = onExtensionUnloaded
M.onClientPostStartMission = onClientPostStartMission
M.onClientEndMission = onClientEndMission
M.onVehicleSpawned = onVehicleSpawned
M.onVehicleResetted = onVehicleResetted
M.onVehicleDestroyed = onVehicleDestroyed
M.onEditorActivated = onEditorActivated

-- internals exposed for offline tests
M._test = {
  classify = classify, matchCategory = matchCategory, computeEnergy = computeEnergy, materialFor = materialFor, fractureHeight = fractureHeight,
  sweptOBB = sweptOBB, streetPostContact = streetPostContact, impactFactor = impactFactor, rotate = rotate, quatFromBasis = quatFromBasis,
  settings = function() return settings end, stats = stats,
  state = function() return { debris = debrisList, broken = brokenList, staticCount = staticCount, pending = pending } end,
}

return M
