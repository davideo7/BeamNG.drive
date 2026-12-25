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
local FLIMSY_ENERGY = 20000 -- J, above this even a 'sign' is a gantry that causes a real crash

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
  preBreakFraction = 0.12,     -- a heavy vehicle does not feel a sturdy object that absorbs under a quarter of this share of KE
  crashPulse = 0.07,           -- s, length of a "full" crash pulse used to time contact breaks
  lookahead = 0.3,             -- s, impact prediction horizon
  debrisLifetime = 180,        -- s, 0 = debris stays until level reload/repair
  maxDebris = 200,
  maxObjectSize = 80,          -- m, objects with a larger footprint are ignored (terrain pieces, huge meshes)
  vehicleScaling = 1.0,        -- 0 = pure kinetic energy, 1 = heavy/dense vehicles hit harder, 2 = exaggerated
  notifyCollapses = true,
  debugDraw = false,
  soundVolume = 0.7,           -- 0 = silent breaks
  particleEffects = true,      -- dust, splinters and leaves when something breaks
  categoryOverrides = {},      -- e.g. { fence = { energy = 2000 }, tree = { energyScale = 0.5 } }
}
local settings = { categoryOverrides = {} }
for k, v in pairs(defaults) do if type(v) ~= 'table' then settings[k] = v end end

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

-- Returns a usable value for a setting, or nil when the input makes no sense.
-- A single NaN or string in here would otherwise reach every impact calculation.
local cleanSetting
do
  local ranges = { toughness = {.05,100}, minImpactSpeed = {0,50}, preBreakFraction = {0,1}, crashPulse = {0,1}, lookahead = {.05,2},
    debrisLifetime = {0,86400}, maxDebris = {0,2000}, maxObjectSize = {1,1000}, vehicleScaling = {0,5}, soundVolume = {0,1} }
  local function number(v, lo, hi)
    if type(v) == 'number' and v == v then return max(lo, min(hi, v)) end
  end
  cleanSetting = function(k, v)
    if ranges[k] then
      v = number(v, ranges[k][1], ranges[k][2])
      return k == 'maxDebris' and v and floor(v) or v
    elseif k ~= 'categoryOverrides' then
      if type(v) == type(defaults[k]) then return v end
    elseif type(v) == 'table' then
      local clean = {}
      for id, o in pairs(v) do
        if type(id) == 'string' and type(o) == 'table' then
          clean[id] = { energy = number(o.energy,1,1e12), energyScale = number(o.energyScale,.001,1e6), disabled = o.disabled == true or nil }
        end
      end
      return clean
    end
  end
end

local function loadSettings()
  if type(jsonReadFile) ~= 'function' then return end
  local ok, data = pcall(jsonReadFile, SETTINGS_PATH)
  if ok and type(data) == 'table' then
    for k in pairs(defaults) do
      local v = cleanSetting(k, data[k])
      if v ~= nil then settings[k] = v elseif data[k] ~= nil then logf('W', 'Ignored unusable setting %s', k) end
    end
  end
end

local function saveSettings()
  if type(jsonWriteFile) ~= 'function' then return end
  pcall(jsonWriteFile, SETTINGS_PATH, settings, true)
end

-- Motion of the pieces, and sounds and particles. Without them objects still break.
local motion, effects
do
  local function part(name)
    local ok, module = pcall(require, 'ge/extensions/destructibleWorld/'..name)
    if ok and type(module) == 'table' then return module end
    logf('E', 'Could not load %s: %s', name, tostring(module))
    return setmetatable({}, { __index = function() return function() end end })
  end
  motion, effects = part('debris'), part('effects')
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
-- bulk:   {depth, height}: a larger object is not one of these, whatever its name says
-- Order matters: first match wins. 'excluded' entries are never touched.
local categoryList = {
  { id = 'traffic_signal', patterns = { 'traffic_light', 'trafficlight', 'traffic_signal', 'trafficsignal', 'stoplight', 'signal' },
    energy = 45000, scale = 'pole', behavior = 'topple', lean = 12 },
  { id = 'sign', bulk = { 3, 2.5 }, patterns = { 'sign', 'signpost', 'signboard', 'signpole', 'signage', 'mailbox', 'letterbox', 'postbox', 'milepost', 'mile_marker', 'marker', 'reflector', 'delineator' },
    energy = 6000, scale = 'height', ref = 2.5, behavior = 'fling', fling = 0.45, flimsy = true, lean = 25 },
  { id = 'billboard', patterns = { 'billboard', 'hoarding', 'advert' },
    energy = 80000, scale = 'height', ref = 6, behavior = 'topple', lean = 6 },
  { id = 'cone', bulk = { 3, 2.5 }, patterns = { 'cone', 'barrel', 'drum', 'barricade', 'sawhorse', 'trafficpost', 'channelizer', 'water_barrier', 'plastic_barrier' },
    energy = 800, behavior = 'fling', fling = 0.7, flimsy = true },
  { id = 'guardrail', patterns = { 'guardrail', 'guard_rail', 'armco', 'crashbarrier', 'crash_barrier', 'wbeam', 'w_beam', 'w-beam', 'metalbarrier', 'metal_barrier', 'railguard', 'roadrail', 'road_rail', 'safety_rail' },
    energy = 90000, scale = 'length', ref = 4, behavior = 'fling', fling = 0.3, lean = 12 },
  { id = 'concrete_barrier', patterns = { 'jersey', 'k_rail', 'krail', 'concrete_barrier', 'concretebarrier', 'barrier_concrete', 'concrete_road_barrier', 'roadblock', 'road_block', 'concrete_block', 'ecoblock' },
    energy = 250000, scale = 'length', ref = 3, behavior = 'shove', shove = 0.25 },
  { id = 'barrier', patterns = { 'barrier', 'bollard' },
    energy = 40000, behavior = 'shove', shove = 0.3, lean = 8 },
  { id = 'hydrant', patterns = { 'hydrant' },
    energy = 35000, behavior = 'fling', fling = 0.25 },
  { id = 'fence', bulk = { 4, 3.5 }, patterns = { 'fence', 'picket', 'railing', 'lattice', 'chainlink', 'chain_link', 'trellis', 'paling', 'gate', 'handrail' },
    energy = 3500, behavior = 'fling', fling = 0.55, flimsy = true, lean = 20 },
  { id = 'glass', bulk = { 1.6, 1.5 }, patterns = { 'glass', 'window', 'windshield' },
    energy = 600, behavior = 'shatter', flimsy = true },
  { id = 'vegetation', bulk = { 8, 5 }, patterns = { 'bush', 'shrub', 'hedge', 'grass', 'fern', 'flower', 'plant', 'weed', 'reed', 'sapling', 'crop', 'corn', 'cornfield', 'ivy', 'vine', 'vineyard', 'foliage', 'undergrowth', 'scrub', 'cactus', 'bamboo', 'tumbleweed' },
    energy = 1500, behavior = 'flatten', flimsy = true, lean = 25 },
  { id = 'pole', upright = true, patterns = { 'pole', 'lamp', 'strtlight', 'strt_light', 'light_post', 'lightpost', 'utility', 'telegraph', 'powerline', 'power_line', 'lamppost', 'post', 'parkingmeter', 'parking_meter', 'flagpole', 'floodlight', 'mast' },
    energy = 50000, scale = 'pole', behavior = 'topple', lean = 15 },
  { id = 'tree', patterns = { 'tree', 'pine', 'oak', 'palm', 'birch', 'spruce', 'fir', 'maple', 'willow', 'cedar', 'cypress', 'eucalyptus', 'trunk', 'aspen', 'elm', 'beech', 'poplar', 'redwood', 'sequoia', 'conifer', 'larch', 'acacia', 'juniper', 'baobab', 'deciduous', 'evergreen', 'stump' },
    scale = 'tree', behavior = 'topple', trunk = true, lean = 6 },
  { id = 'heavy_prop', bulk = { 6, 5 }, patterns = { 'dumpster', 'skip_bin', 'vending', 'statue', 'fountain', 'generator', 'transformer', 'ac_unit', 'aircon', 'hvac', 'planter', 'safe', 'atm' },
    energy = 60000, behavior = 'shove', shove = 0.3 },
  { id = 'prop', bulk = { 4, 0 }, patterns = { 'crate', 'box', 'trash', 'garbage', 'bin', 'wheelie', 'bench', 'chair', 'table', 'picnic', 'pallet', 'tire', 'tyre', 'tirewall', 'tirestack', 'cart', 'umbrella', 'flowerpot', 'plant_pot', 'bucket', 'bottle', 'trashcan', 'bag', 'sack', 'basket', 'stool', 'cooler', 'newspaper', 'bicycle', 'bike', 'scooter', 'wheelbarrow', 'ladder', 'toolbox', 'fridge', 'hay', 'bale', 'plank', 'firewood', 'woodpile', 'wood_pile', 'cardboard', 'sandbag', 'mattress', 'sofa', 'couch' },
    energy = 3000, behavior = 'fling', fling = 0.6, flimsy = true },
  -- loose boulders only; anything bigger falls through to 'excluded' (rock faces, cliffs)
  { id = 'rock', patterns = { 'boulder', 'rock' }, maxSize = 5,
    scale = 'volume', perM3 = 250000, min = 150000, behavior = 'crumble' },
  { id = 'large_structure', patterns = { 'skyscraper', 'arena', 'stadium', 'grandstand', 'tribune' },
    scale = 'volume', perM3 = 40000, min = 5e6, behavior = 'crumble', structure = true },
  { id = 'excluded', excluded = true, patterns = { 'road', 'bridge', 'tunnel', 'terrain', 'rock', 'boulder', 'cliff', 'mountain', 'ground', 'floor', 'ramp', 'curb', 'kerb', 'stair', 'step', 'platform', 'pier', 'dock', 'track', 'water', 'river', 'ocean', 'lake', 'decal', 'sky', 'skybox', 'skydome', 'cloud', 'overpass', 'viaduct', 'dam', 'quay', 'retaining', 'seawall', 'tarmac', 'asphalt', 'pavement', 'sidewalk', 'parkinglot', 'parking_lot', 'runway', 'helipad', 'tile', 'plaza', 'dirt', 'sand', 'sandbank', 'dune', 'gravel', 'mud', 'cave', 'cavern', 'pillar', 'foundation', 'collision', '_col.', '_col_', 'invisible', 'blocker', 'boundary', 'loop', 'jump', 'halfpipe', 'tube', 'speedbump', 'speed_bump', 'bump', 'manhole', 'rumble' } },
  { id = 'wall', patterns = { 'wall', 'brick', 'masonry', 'cinder', 'blockwork' },
    scale = 'volume', perM3 = 60000, min = 40000, behavior = 'crumble', structure = true },
  { id = 'structure', patterns = { 'shed', 'shack', 'hut', 'cabin', 'garage', 'barn', 'house', 'building', 'bldg', 'kiosk', 'booth', 'stall', 'tent', 'gazebo', 'shelter', 'carport', 'outhouse', 'toilet', 'portapotty', 'container', 'silo', 'store', 'shop', 'warehouse', 'factory', 'church', 'hotel', 'apartment', 'office', 'school', 'hangar', 'canopy', 'station', 'tower', 'pavilion', 'cottage', 'farm', 'stable', 'home', 'mall', 'motel', 'diner', 'restaurant', 'roof', 'rooftop', 'market', 'porch', 'trailer_home', 'mobilehome', 'caravan' },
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

local lightShellName, matchCategory
do -- keeps these helpers out of the file's limit of 200 local variables
-- Asset names are matched per word where a plain substring search goes wrong. These
-- patterns must end a word, as in 'stopsign', 'sign_02' or 'Signs': the last part of
-- an English compound says what the thing is ('signal', 'gatehouse', 'boxcar').
local nameWords = {}
for w in ([[sign cone drum gate fern weed reed crop corn ivy vine plant post mast pine oak palm fir elm
  safe atm box crate bin table chair tire tyre cart bag sack basket bike hay bale step ramp pier dock lake bump
  sky dam tile sand mud cave loop tube hut shed tent stall store mall stable roof barn]]):gmatch('%a+') do nameWords[w] = true end
-- Words that end like a pattern without being one
for w in ([[design assign frigate silicone powerplant outpost compost alpine spine cloak soak napalm unsafe cabin
  robin turntable entire sandbox skybox tramp paddock flake snowflake whisky amsterdam rotterdam macadam reptile textile
  concave shut finished unfinished crushed washed smashed brushed polished furnished watershed content patent
  install restore small portable vegetable constable unstable proof waterproof]]):gmatch('%a+') do nameWords[w] = false end
-- Words that contain a pattern without being one, and what they mean instead
local otherWords = { ambush='', clamp='', driver='', drivers='', rocket='', sprocket='', broad='', roadster='', playground='', fairground='',
  campground='', caterpillar='', swallow='', fiberglass='', treehouse='house', glasshouse='house', roadhouse='house', watertower='tower', watertank='tower' }
local protectedParts = {'bridge','tunnel','overpass','viaduct','terrain','invisible','blocker','boundary','collision'}
local function matchWord(name, pattern)
  local function endsWith(word) return nameWords[word] ~= false and word:sub(-#pattern) == pattern end
  if not name:find(pattern,1,true) then return false end
  for word in name:gmatch('%a+') do
    if endsWith(word) or (word:sub(-1) == 's' and endsWith(word:sub(1,-2)))
      or (word:sub(-2) == 'es' and endsWith(word:sub(1,-3))) then return true end
  end
  return false
end

function lightShellName(name)
  return matchWord(name,'shed') or name:find('shack',1,true) or name:find('kiosk',1,true) or name:find('booth',1,true)
end

local function cleanName(t)
  -- 'street' contains 'tree'; some pairs of words mean something else than their parts
  t = t:gsub('street','strt'):gsub('power[_%- ]plant','powerplant'):gsub('treatment[_%- ]plant','powerplant')
    :gsub('tree[_%- ]house','house'):gsub('water[_%- ]tower','tower'):gsub('water[_%- ]tank','tower')
  if lightShellName(t) then t = t:gsub('off[_%- ]?road','offtrail') end
  return (t:gsub('%a+',otherWords))
end

local cleaned = {} -- levels repeat the same few hundred names thousands of times

-- Extents are optional. They rule out categories the object is too large for.
local function matchText(name, dx, dy, dz)
  local text = cleaned[name]
  if not text then
    -- Camel case is a word boundary, but 'LampPost' must still contain 'lamppost'.
    text = {name=cleanName(name:lower()), words=cleanName(name:gsub('(%l)(%u)','%1_%2'):lower())}
    cleaned[name] = text
  end
  local name, words = text.name, text.words
  local depth = dx and min(dx,dy)
  for _, c in ipairs(categoryList) do
    if not depth or not (c.maxSize and max(dx,dy,dz) > c.maxSize or c.bulk and depth > c.bulk[1] and dz > c.bulk[2]
        or c.upright and depth > 3 and depth > dz*.8) then
      for _, p in ipairs(c.patterns) do
        if nameWords[p] then
          if matchWord(words,p) then return c end
        elseif name:find(p,1,true) then return c end
      end
    end
  end
  return nil
end

-- The file name says most about an object. The name given to it in the editor comes
-- next, then its folders from the inside out. The level's own folder says nothing:
-- 'jungle_rock_island' has no more rocks in it than any other level.
function matchCategory(name, dx, dy, dz)
  local path, given = name:match('^(.-%.%a+)%s+(.*)$')
  path, given = (path or name):gsub('\\','/'):gsub('^/?[Ll]evels/[^/]+/','/'), given or ''
  local folders, file = path:match('^(.*)/([^/]*)$')
  file, folders = file or path, folders or ''
  local function folderCategory()
    while folders ~= '' do
      local rest, folder = folders:match('^(.*)/([^/]*)$')
      local c = matchText(folder or folders,dx,dy,dz)
      if c then return c end
      folders = rest or ''
    end
  end
  local cat = matchText(file,dx,dy,dz)
  if cat and cat.structure then
    -- Never open up a bridge or tunnel because one of its parts is called a wall.
    local context = (folders..' '..given):lower()
    for _, word in ipairs(protectedParts) do
      if context:find(word,1,true) then return categoriesById.excluded end
    end
  elseif cat and cat.id == 'pole' and dz and dz <= 3.2 then
    -- '/fences/post_a' is a fence post, not a lamp post.
    local around = folderCategory()
    if around and around.flimsy then return around end
  end
  return cat or (given:find('%S') and matchText(given,dx,dy,dz)) or folderCategory()
end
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
  local cat = matchCategory(name or '', dx, dy, dz)
  if cat and cat.excluded then return nil end
  if not cat then
    local maxH = max(dx, dy)
    local maxD = max(maxH, dz)
    local vol = dx * dy * dz
    if maxD < 1.2 then
      cat = genericSmall
    elseif maxD < 3.5 and vol < 4 then
      cat = (dz > 1.8 * max(maxH, 0.1)) and genericTall or genericMedium
    elseif maxH < 2.5 and dz > 2.3 * maxH and dz < 20 then
      cat = genericTall -- some kind of post or column, not a small house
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
    dir = norm(V(oc.x - vc.x, oc.y - vc.y, 0))
    closing = max(0, vel.x * dir.x + vel.y * dir.y)
  end
  return tEnter, tExit, dir, closing
end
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

local windBatchScale, reloadCost = 1, 0
local function reloadCollision()
  local clock = os.clockhp or os.clock
  local started = clock()
  local ok = pcall(function() be:reloadStaticCollision(false) end)
  if not ok then ok = pcall(function() be:reloadCollision() end) end
  reloadCost = clock()-started
  if ok then windBatchScale = reloadCost >= .08 and 2 or 1 end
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
local repairList = {}     -- repaired records whose place is still taken by a vehicle
local pairsState = {}     -- per vehicle/object pair
local pending = {}        -- pending contact evaluations
local vehMass = {}
local vehDims = {}
local massRequested = {}
local vehStates = {}
local motionSamples, skipImpactsUntil = {}, {}
local coupled = {}        -- coupled[id][otherId] = true for vehicles hitched together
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
  return #brokenList > 0 or #damagedList > 0 or #debrisList > 0 or #repairList > 0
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
    shape = shape, wmin = wmin, wmax = wmax, damage = 0, name = name, flimsy = cat.flimsy and energy <= FLIMSY_ENERGY,
    mx = (wmin.x+wmax.x)*.5, my = (wmin.y+wmax.y)*.5, reach = sqrt(dx*dx+dy*dy)*.5+.1,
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

local makeForestRecord
do
-- Records of trees left far behind are rebuilt when a vehicle comes back to them.
local forestCount, forestLimit = 0, 2000
local function forgetForestRecords()
  forestCount = 0
  for key,rec in pairs(forestCache) do
    if rec.damage == 0 and not rec.broken and not rec.unbreakable and simTime-rec.used > 15 then forestCache[key] = nil
    else forestCount = forestCount+1 end
  end
  forestLimit = max(2000,forestCount*2)
end

function makeForestRecord(item)
  local okk, k = pcall(function() return item:getKey() end)
  local key = okk and k and ('f'..tostring(k))
  local rec = key and forestCache[key]
  if rec then rec.item, rec.used = item, simTime; return rec end
  local pos = P(item:getPosition())
  if not pos then return nil end
  if not key then
    key = string.format('f%.2f_%.2f_%.2f', pos.x, pos.y, pos.z)
    rec = forestCache[key]
    if rec then rec.item, rec.used = item, simTime; return rec end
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
  if forestCount >= forestLimit then forgetForestRecords() end
  forestCount = forestCount+1
  -- forest items are almost always vegetation; treat unknown tall ones as trees
  local cat, energy = classify(name, dx, dy, dz)
  if cat and cat.id:sub(1,8) == 'generic_' then
    if dz > 2.5 then cat = categoriesById.tree else cat = categoriesById.vegetation end
    local override = settings.categoryOverrides and settings.categoryOverrides[cat.id]
    if type(override) == 'table' and override.disabled then cat = nil else energy = computeEnergy(cat, dx, dy, dz) end
  end
  if not cat then forestCache[key] = { ignored = true, key = key, used = simTime, damage = 0 }; return forestCache[key] end
  local X, Y, Z
  local oka, a, b, c = pcall(function()
    local m = item:getTransform()
    return P(m:getColumn(0)), P(m:getColumn(1)), P(m:getColumn(2))
  end)
  if oka and validBasis(a, b, c) then X, Y, Z = norm(a), norm(b), norm(c) else X, Y, Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1) end
  rec = {
    kind = 'forest', item = item, key = key, cat = cat, energy = energy, shape = info.shape,
    data = okd and data or nil, pos = pos, X = X, Y = Y, Z = Z, scale = sv,
    wmin = wmin, wmax = wmax, damage = 0, name = name, collidable = info.collidable, used = simTime,
    flimsy = cat.flimsy and energy <= FLIMSY_ENERGY,
    mx = (wmin.x+wmax.x)*.5, my = (wmin.y+wmax.y)*.5, reach = sqrt(dx*dx+dy*dy)*.5+.1,
  }
  if cat.trunk and info.radius and info.radius > 0.05 and info.radius < 2 then
    -- The datablock's radius is a planting radius, a metre by default. A trunk that
    -- wide would report the hit long before the car reaches the wood.
    rec.trunkR = clamp(info.radius * sv.x, 0.08, 2.5*trunkRadius(dz))
  end
  forestCache[key] = rec
  return rec
end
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

local function applyDebrisPose(d)
  local p, X, Y, Z = motion.pose(d)
  if not p then return end
  setPose(d.obj, p, X, Y, Z)
  if d.endCap then setPose(d.endCap, p, X, Y, Z) end
end

-- Take a piece away. Near the player it sinks into the ground instead of blinking out.
local function retireDebris(d, now)
  if d.solid then
    -- Freeing its collision costs a rebuild. Share one, or wait until nobody is driving.
    if not (now or collisionDirty or effects.playersParked() or d.age > (d.settledAt or 0)+settings.debrisLifetime+60) then return end
    pcall(function() d.obj:setField('collisionType', 0, 'None'); d.obj:postApply() end)
    d.solid, collisionDirty = false, true
  end
  d.solidType = nil
  if (effects.distance(add(d.pivot, d.disp)) or INF) > 120 then return removeDebris(d) end
  local lo, hi = callBox(d.obj, 'getWorldBox')
  d.leaving, d.sunk = lo and hi.z-lo.z+.1 or 1, 0
end

-- Over the cap, give up small fragments first, then distant and loose pieces.
-- Pieces of one tree or building go together.
local function trimDebris()
  local alive = 0
  for _, d in ipairs(debrisList) do if not d.dead and not d.leaving then alive = alive + 1 end end
  while alive > settings.maxDebris do
    local victim, worst
    for i, d in ipairs(debrisList) do
      if not d.dead and not d.leaving then
        local score = (d.expire and 4e6 or 0)+(d.solid and 0 or 2e6)+(d.settled and 1e6 or 0)
          +min(effects.distance(add(d.pivot, d.disp)) or 0, 9e5)-i*.001-(d.bornAt == simTime and 1e8 or 0)
        if not worst or score > worst then victim, worst = d, score end
      end
    end
    for _, d in ipairs(victim.group or { victim }) do
      if not d.dead and not d.leaving then retireDebris(d, true); alive = alive - 1 end
    end
  end
end

local fragmentsLoaded = false
local function loadDebrisMaterials()
  if not fragmentsLoaded then
    if type(loadJsonMaterialsFile) == 'function' then pcall(loadJsonMaterialsFile,'/art/destructibleWorld/main.materials.json') end
    fragmentsLoaded = true
  end
end

local throwFragment
do
  local tick, made
  -- size 1 is a hand-sized chip. Large chunks reuse the same meshes.
  throwFragment = function(rec, name, p, size, vel, expire)
    -- A storm can level a street in one batch. Do not spawn hundreds of objects in a frame.
    if tick ~= simTime then tick, made = simTime, 0 end
    if made >= 30 then return end
    made = made+1
    local a = random()*math.pi*2
    local x,y = V(cos(a),sin(a),0),V(-sin(a),cos(a),0)
    local obj = spawnClone('/art/destructibleWorld/'..name..'.dae',p,x,y,UP,V(size,size,size))
    if not obj then return end
    debrisList[#debrisList+1] = {obj=obj,kind='fling',fragment=name,pivot=p,offset=V(),axis=y,
      X0=x,Y0=y,Z0=UP,disp=V(),vel=vel,theta=0,yaw=0,omega=2+random()*4,yawRate=random()*3-1.5,
      halfH=size*(name=='masonryChip' and .037 or (name=='splinter' and .017 or .005)),reach=size*(name=='splinter' and .19 or .08),
      age=0,expire=expire,bornAt=simTime,h=rec.wmax.z-rec.wmin.z,zmin0=rec.wmin.z,groundZ=rec.wmin.z,unplaced=true,
      nextGroundProbe=.06,windDrag=name=='splinter' and .85 or nil}
  end
end

local function spawnFragments(rec, point, dir, speed, count)
  local name = rec.material and rec.material.fragment
  if not name then return end
  loadDebrisMaterials()
  point = point or rec.windPoint or rec.pos0
  local lo,hi = rec.wmin,rec.wmax
  local eject = clamp(speed*.11,.7,5)
  for _=1,min(count,settings.maxDebris) do
    local p = V(clamp(point.x,lo.x,hi.x)+dir.x*.1,clamp(point.y,lo.y,hi.y)+dir.y*.1,clamp(point.z,lo.z+.04,hi.z))
    local a = random()*math.pi*2
    throwFragment(rec,name,p,.75+random()*.55,
      V((dir.x*.6+cos(a)*.8)*eject,(dir.y*.6+sin(a)*.8)*eject,eject*(.25+random()*.65)),5)
  end
  trimDebris()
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
  if len(flat(dir)) < .5 then
    -- Crushed from straight above: fall any way.
    local a = random()*math.pi*2
    dir = V(cos(a),sin(a),0)
  end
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
          age=0,solidType='Visible Mesh',pivot=root,cutHeight=cut,bornAt=simTime,
          offset=V(),disp=V(),theta=0,yaw=0,axis=V(1,0,0),X0=X0,Y0=Y0,Z0=Z0}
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
  -- A low bush is run flat where it stands. Wind and taller plants tip over.
  local trampled = cat.behavior == 'flatten' and rec.breakSource == 'vehicle' and h <= 1.3*fp.maxDim
  if trampled then
    local foot = P0.z <= rec.wmin.z+.4*h and P0.z or rec.wmin.z
    upperOrigin = V(P0.x,P0.y,foot+(P0.z-foot)*.28)
    scale = V(scale.x*1.12,scale.y*1.12,scale.z*.28)
  end
  local obj = spawnClone(rec.shape, upperOrigin, X0, Y0, Z0, scale)
  if not obj then if stump then removeDebris(stump) end;return end
  local behavior = rec.material and rec.material.behavior or cat.behavior or 'topple'
  local bendPost = rec.streetPost and rec.breakSource == 'vehicle' and speed < 29
  if bendPost then behavior = 'topple' end
  if rec.railTerminal then behavior='shove' end
  if trampled then behavior = 'trampled' end
  if cat.id == 'wall' and (rec.material == construction.concrete or rec.material == construction.masonry) then behavior = 'topple' end
  -- A short timber panel can tear free in the wind. Vehicle strikes tip it at its posts.
  if rec.material == construction.timber and rec.breakSource == 'wind' and fp.maxDim <= 5 then behavior = 'fling' end
  if behavior == 'fling' and fp.maxDim > 5 then behavior = 'topple' end
  -- A long, thin footprint can only fall across its long side. A pole pivots on its
  -- post, and a pole with a long arm rolls so that the arm ends up on the ground.
  local long, short = fp.a, fp.b
  if fp.hb > fp.ha then long, short = short, long end
  local longH, shortH = max(fp.ha, fp.hb), min(fp.ha, fp.hb)
  local isPole = cat.scale == 'pole' and P0.z <= rec.wmin.z+.3*h
    and abs(dot(sub(P0,fp.c),fp.a)) <= fp.ha+.1 and abs(dot(sub(P0,fp.c),fp.b)) <= fp.hb+.1
  local fallDir = dir
  if not cat.trunk and not bendPost and longH > 2.5*shortH and (not isPole or longH > .15*h) and behavior ~= 'hinge' then
    fallDir = mul(short, dot(short,dir) < 0 and -1 or 1)
  elseif behavior == 'fling' then
    local a, b = dot(fp.a,dir), dot(fp.b,dir)
    fallDir = abs(a) > abs(b) and mul(fp.a, a < 0 and -1 or 1) or mul(fp.b, b < 0 and -1 or 1)
  end
  local axis = norm(cross(UP, fallDir))
  local function reachAlong(v) return abs(dot(v,fp.a))*fp.ha+abs(dot(v,fp.b))*fp.hb end
  -- Something wider than it is tall slides. Tipping it over would stand it on edge.
  if behavior == 'topple' and not (cat.trunk or isPole or bendPost) and 2*reachAlong(fallDir) > h then behavior = 'shove' end
  local d = {
    obj = obj, kind = behavior, P0 = P0, X0 = X0, Y0 = Y0, Z0 = Z0, axis = axis,
    theta = 0, omega = 0, disp = V(0, 0, 0), vel = V(0, 0, 0), yaw = 0, yawRate = 0,
    age = 0, h = h, zmin0 = rec.wmin.z, groundZ = rec.wmin.z, settled = false,
    bornAt = simTime, unplaced = true, material = effects.materialOf(rec),
  }
  if rec.collidable ~= false and (cat.trunk or cat.id == 'concrete_barrier' or behavior == 'hinge'
     or (cat.id == 'wall' and behavior ~= 'crumble')) then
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
    d.thetaMax = math.pi*.5
    d.root, d.fallDir, d.halfWidth = stump.pivot, dir, min(2, d.h*.12)
    d.endCap = spawnClone('/art/destructibleWorld/fracturedButt.dae',upperOrigin,X0,Y0,Z0,V(radius,radius,radius))
    debrisList[#debrisList+1] = stump
    d.group = {stump, d}
    stump.group = d.group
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
    d.pivot = add(base, mul(fallDir, reachAlong(fallDir)))
    d.thetaMax = rad(behavior == 'flatten' and 80 or ((cat.trunk or bendPost) and 86 or 89.5))
    if bendPost then
      d.pivot = V(P0.x,P0.y,rec.wmin.z)
    elseif isPole then
      d.pivot = add(V(P0.x,P0.y,rec.wmin.z), mul(fallDir,min(reachAlong(fallDir),.05+.02*h)))
      -- A lamp head or a short arm on the falling side touches down first.
      local overhang = dot(sub(base,d.pivot),fallDir)+reachAlong(fallDir)
      if overhang > .3 then d.thetaMax = min(d.thetaMax, math.atan2(h,overhang)) end
    end
    d.fallDir, d.halfWidth = fallDir, min(4, reachAlong(V(-fallDir.y,fallDir.x,0)))
    d.omega = clamp(speed * 0.5 * push / h, 0.25, behavior == 'flatten' and 6 or 3)
    if behavior == 'flatten' then d.sink = min(0.4, h * 0.3) end
  elseif behavior == 'fling' then
    d.pivot = add(base, V(0, 0, h * 0.5))
    d.halfH, d.reach, d.span = h*.5, reachAlong(fallDir), max(h*.5, longH)
    local f = min((cat.fling or 0.5) * push, 1.1) * clamp(speed, 0, 40)
    d.vel = V(dir.x * f + (random() - 0.5) * 0.6, dir.y * f + (random() - 0.5) * 0.6, 1 + random() * 1.5 + f * 0.12)
    d.omega = clamp(f / max(h, 0.5), 1, 9) * (random() < 0.5 and 1 or -1)
    d.yawRate = (random() - 0.5) * 3
    d.windDrag = clamp((cat.fling or .5)*1.5/max(1,h*.38), .18, 1.15)
    d.nextGroundProbe = 0
  elseif behavior == 'shove' then
    d.reach = reachAlong(dir)
    d.pivot = add(base, V(0, 0, h * 0.5))
    local f = min((cat.shove or 0.3) * push, 0.9) * clamp(speed, 0, 40)
    d.vel = V(dir.x * f, dir.y * f, 0)
    d.yawRate = (random() - 0.5) * f * 0.6
  elseif behavior == 'crumble' then
    d.pivot = base
    d.sinkDur = clamp(sqrt(h*.45), .7, 2.6) -- slower than free fall, as the walls resist
    d.leanMax = rad(4 + random() * 6)
    d.sinkDepth = h*1.02+sin(d.leanMax)*longH -- the raised side has to disappear too
    d.deleteWhenDone = true
  else
    d.pivot = base
  end
  d.offset = sub(upperOrigin, d.pivot)
  applyDebrisPose(d)
  debrisList[#debrisList + 1] = d
  if behavior == 'crumble' then
    -- The heap comes up as the building goes down and stays behind.
    loadDebrisMaterials()
    local name = rec.shape:lower():match('([^/\\]+)$') or ''
    local boards = name:find('shed',1,true) or name:find('shack',1,true) or name:find('barn',1,true)
      or name:find('cabin',1,true) or name:find('hut',1,true) or name:find('wood',1,true)
    local height = clamp(h*.16,.15,1.1)
    local pile = spawnClone('/art/destructibleWorld/'..(boards and 'lumberPile' or 'rubblePile')..'.dae',
      V(base.x,base.y,base.z-height*1.05),fp.a,cross(UP,fp.a),UP,
      V(max(fp.ha*1.12,height*1.4),max(fp.hb*1.12,height*1.4),height))
    if pile then
      debrisList[#debrisList+1] = {obj=pile,kind='rise',pivot=base,offset=V(),disp=V(0,0,-height*1.05),X0=fp.a,Y0=cross(UP,fp.a),Z0=UP,
        axis=V(1,0,0),theta=0,yaw=0,age=0,h=height,zmin0=base.z,riseTime=d.sinkDur+.1,halfWidth=max(.5,longH),
        unplaced=true,bornAt=simTime}
    end
    local seen = (effects.distance(base) or 0) < 250
    for i=1,seen and min(3+floor(longH),9) or 0 do
      local a = i*2.39996
      local out = V(cos(a),sin(a),0)
      local p = add(base,add(mul(fp.a,out.x*fp.ha*.8),add(mul(fp.b,out.y*fp.hb*.8),V(0,0,h*(.25+random()*.5)))))
      local away = norm(flat(sub(p,base)))
      throwFragment(rec,(boards and i%3 > 0) and 'splinter' or 'masonryChip',p,
        clamp(h*.55,1.4,3.5)*(.7+random()*.6),add(mul(away,1.5+random()*2.5),V(dir.x*1.5,dir.y*1.5,.5+random()*2)),20)
    end
  end
  trimDebris()
  if rec.breakSource == 'vehicle' then spawnFragments(rec,rec.impactPoint,dir,speed,3) end
end

local updateDebris
do
  local world = { surface = surfaceHeight }
  function world.landed(d, speed)
    if not d.material then return end
    local length = d.halfH and 2*max(d.halfH, d.reach) or d.h
    local p = add(d.pivot, d.disp)
    if d.fallDir then p = add(p, mul(d.fallDir, length*.6)) end
    effects.landed(d.material, p, length, speed, settings)
  end

  local function expired(d)
    return d.settled and settings.debrisLifetime > 0 and d.age > (d.settledAt or 0)+settings.debrisLifetime
  end

  local function advance(d, dt)
    if motion.advance(d, dt, world) then applyDebrisPose(d) end
    if d.leaving then
      d.sunk = d.sunk+d.leaving/clamp(d.leaving*.5, .5, 2.5)*dt
      if d.sunk >= d.leaving then removeDebris(d) else applyDebrisPose(d) end
    elseif d.expire then
      if d.age >= d.expire then retireDebris(d) end
    elseif d.deleteWhenDone then
      if d.settled then removeDebris(d) end
    elseif expired(d) then
      for _, other in ipairs(d.group or {}) do
        if not other.dead and not other.leaving and not expired(other) then return end
      end
      retireDebris(d)
    end
  end

  updateDebris = function(dt)
    world.clear = not collisionDirty
    world.windy = settings.enabled and simTime < debrisWindUntil
    local n, alive = #debrisList, 0
    for i = 1, n do
      local d = debrisList[i]
      if not d.dead then
        local ok, err = pcall(advance, d, dt)
        if not ok then
          warnOnce('debris', 'Debris error: %s', tostring(err))
          removeDebris(d)
        end
      end
      if not d.dead then
        alive = alive+1
        if alive ~= i then debrisList[alive] = d end
      end
    end
    for i=alive+1,n do debrisList[i] = nil end
  end
end

local settleCollisions, freeResetVehicles
local justReset = {}      -- [vehicle id] = time of a reset or recovery
do
  local nextSolidCheck, lastSolidBatch = 0, -INF

  -- A car can be recovered onto a trunk that fell behind it. Let go of the trunk
  -- and it turns solid again once the car has left.
  freeResetVehicles = function()
    if not next(justReset) or type(getAllVehicles) ~= 'function' then return end
    for _, vehicle in ipairs(getAllVehicles()) do
      if justReset[getObjId(vehicle)] then pcall(function()
        local box = vehicle:getSpawnWorldOOBB()
        local p, reach = box:getCenter(), box:getHalfExtents():length()*.7
        for _, d in ipairs(debrisList) do
          local lo, hi = d.solidMin, d.solidMax
          if d.solid and lo and max(lo.x-p.x,p.x-hi.x,lo.y-p.y,p.y-hi.y,lo.z-p.z,p.z-hi.z) < reach then
            d.obj:setField('collisionType',0,'None')
            d.obj:postApply()
            d.solid, collisionDirty = false, true
          end
        end
      end) end
    end
    for id, at in pairs(justReset) do if simTime-at > .15 then justReset[id] = nil end end
  end

  settleCollisions = function()
    if #debrisList == 0 or type(getAllVehicles) ~= 'function' then return end
    -- Join a rebuild that is about to happen. Otherwise leave longer gaps where rebuilding is slow.
    if simTime < nextSolidCheck and not collisionDirty then return end
    -- Share storm collision rebuilds. Allow an independent batch when the storm
    -- has gone several seconds without changing static collision.
    if simTime < debrisWindUntil and not collisionDirty and simTime-lastSolidBatch < 7 then return end
    nextSolidCheck = simTime+clamp(reloadCost*60,1,8)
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
  -- The box of a pole with an arm is centred away from the post.
  if rec.cat.scale == 'pole' then pivot.x, pivot.y = rec.pos0.x, rec.pos0.y end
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
  rec.broken, rec.brokenAt, rec.repairing = true, simTime, nil
  rec.breakSource, rec.impactVehicle, rec.breakSpeed = vehicleId and 'vehicle' or 'wind', vehicleId, speed
  rec.impactPoint = hitPoint
  brokenList[#brokenList + 1] = rec
  stats.broken = stats.broken + 1
  if rec.collidable ~= false then collisionDirty = true end
  -- The object is already gone from the world, so a debris failure must not undo the break.
  local ok, err = pcall(startDebris, rec, dir, speed, push)
  if not ok then warnOnce('startDebris', 'Could not create debris: %s', tostring(err)) end
  effects.broke(rec, hitPoint, speed, settings)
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
      if d.settled and not d.leaving and d.wind.z*d.windDrag > G*1.05 then
        d.settled, d.settledAt, d.rest = false, nil, nil
      end
    end
  end
  return broken
end

local finishRepairs
do
  -- Level oriented boxes of all vehicles, with a little clearance
  local function vehicleBoxes()
    local boxes = {}
    if type(getAllVehicles) ~= 'function' then return boxes end
    for _, vehicle in ipairs(getAllVehicles()) do
      pcall(function()
        local box = vehicle:getSpawnWorldOOBB()
        local half = box:getHalfExtents()
        local fwd = norm(flat(vehicle:getDirectionVector()))
        if len(fwd) < .5 then fwd = V(0, 1, 0) end
        local right = V(fwd.y, -fwd.x, 0)
        local e, f, up = .3, .3, .1
        for i, extent in ipairs({ half.x, half.y, half.z }) do
          local axis = box:getAxis(i-1)
          e, f, up = e+abs(dot(axis, fwd))*extent, f+abs(dot(axis, right))*extent, up+abs(axis.z)*extent
        end
        boxes[#boxes+1] = { c = P(box:getCenter()), p = fwd, q = right, e = e, f = f, up = up }
      end)
    end
    return boxes
  end

  local function occupied(rec, boxes)
    local fp = rec.fp
    if not (fp and fp.c) then return false end
    for _, b in ipairs(boxes) do
      if sweptOBB(b.c, b.p, b.q, b.e, b.f, V(), fp.c, fp.a, fp.b, fp.ha, fp.hb, 0,
        b.c.z-b.up, b.c.z+b.up, rec.wmin.z, rec.wmax.z) then return true end
    end
    return false
  end

  -- Put one object back. solid=false shows it but leaves its collision off.
  -- Returns false when the engine refuses to restore a forest item.
  local function restoreRecord(rec, solid)
    local obj = rec.obj
    if rec.kind == 'static' then
      if rec.broken then
        if solid then
          pcall(function() obj:setField('collisionType', 0, rec.savedCollision ~= '' and rec.savedCollision or 'Collision Mesh') end)
          pcall(function() obj:postApply() end)
        end
        if not (rec.pos0 and rec.X0) and rec.pos0 then setPosition(obj, rec.pos0) end
        setHidden(obj, false)
      end
      if rec.pos0 and rec.X0 and (solid or rec.broken) then setPose(obj, rec.pos0, rec.X0, rec.Y0, rec.Z0) end
    elseif not solid then
      -- A forest item cannot be shown without its collision, so a copy stands in.
      if not rec.standIn then rec.standIn = spawnClone(rec.shape, rec.pos, rec.X, rec.Y, rec.Z, rec.scale) end
    else
      if rec.standIn then deleteObj(rec.standIn); rec.standIn = nil end
      forestCache[rec.key], forestAll = nil, nil
      if not restoreForestItem(rec) then return false end
    end
    if solid then
      if rec.unlisted then
        -- The level was scanned while this object had no collision.
        rec.unlisted = nil
        local ok, new = pcall(makeStaticRecord, obj)
        if ok and new and settings.affectStatics then
          gridInsert(new, new.wmin.x, new.wmin.y, new.wmax.x, new.wmax.y)
          staticCount = staticCount + 1
        end
      end
      rec.broken, rec.leaning, rec.repairing = false, false, nil
    end
    return true
  end

  -- Repair everything that was broken or damaged this session. An object that a
  -- vehicle stands in reappears at once and turns solid when the vehicle has left,
  -- because a soft body with a collider inside it explodes. immediate skips that
  -- wait: nothing may stay unrepaired when the editor opens or the mod unloads.
  function M.resetWorld(immediate)
    immediate = immediate == true or editorActive()
    windEpisode = windEpisode+1
    local needsCollisionReload = collisionDirty
    for _, d in ipairs(debrisList) do removeDebris(d) end
    debrisList = {}
    effects.clear()
    local boxes = immediate and {} or vehicleBoxes()
    local queue, waiting, forestFailed = {}, {}, 0
    for _, list in ipairs({ brokenList, damagedList, repairList }) do
      for _, rec in ipairs(list) do
        -- A damaged object that broke later is on two lists.
        if rec.broken or rec.leaning then
          if not rec.queued then rec.queued = true; queue[#queue+1] = rec end
        end
        rec.damage, rec.lastWindLean = 0, nil
      end
    end
    for _, rec in ipairs(queue) do
      rec.queued = nil
      if rec.collidable ~= false and occupied(rec, boxes) then
        restoreRecord(rec, false)
        rec.repairing = true
        waiting[#waiting+1] = rec
      else
        if rec.collidable ~= false then needsCollisionReload = true end
        if not restoreRecord(rec, true) then forestFailed = forestFailed + 1 end
      end
      rec.breakSource, rec.impactVehicle, rec.breakSpeed, rec.impactPoint = nil, nil, nil, nil
      rec.treeFailure = nil
    end
    brokenList, damagedList, repairList = {}, {}, waiting
    pairsState, pending = {}, {}
    stats.broken, stats.damaged, stats.windBroken = 0, 0, 0
    forestAll = nil
    debrisWindUntil = 0
    nextWindBreakAt = simTime
    if forestFailed > 0 then
      notify(string.format('%d trees could not be restored; reload the level to restore them.', forestFailed))
    elseif #waiting > 0 then
      notify(#waiting == 1 and 'One repaired object turns solid once the vehicle has moved away.'
        or string.format('%d repaired objects turn solid once the vehicles have moved away.', #waiting))
    end
    if needsCollisionReload then reloadCollision() end
    collisionDirty = false
  end

  finishRepairs = function()
    if #repairList == 0 or simTime < (repairList.nextCheck or 0) then return end
    local boxes, waiting = vehicleBoxes(), { nextCheck = simTime+.25 }
    for _, rec in ipairs(repairList) do
      -- repairing is cleared when a leaning object breaks before its repair is done.
      if rec.repairing then
        if occupied(rec, boxes) then
          waiting[#waiting+1] = rec
        else
          if not restoreRecord(rec, true) then notify('A tree could not be restored; reload the level to restore it.') end
          collisionDirty = true
        end
      end
    end
    repairList = waiting
  end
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

local getVehicles, getVehDims, impactFactor, forgetVehicleContacts, locateVehicle, getVehState
do
local function requestMass(veh, id)
  -- A request sent while the vehicle is still loading can get lost, so repeat it.
  local due = massRequested[id]
  if due and (vehMass[id] or simTime < due) then return end
  massRequested[id] = simTime+2
  pcall(function() veh:queueLuaCommand(massCmd) end)
end

-- Every vehicle hitched to this one, directly or through others
local function getTrain(id)
  local train, seen = {id}, {[id]=true}
  local i = 1
  while train[i] and i <= 12 do
    for other in pairs(coupled[train[i]] or {}) do
      if not seen[other] then seen[other] = true; train[#train+1] = other end
    end
    i = i+1
  end
  return train
end

function getVehicles()
  local list = {}
  if not settings.affectAllVehicles then
    local ok, v = pcall(function() return be:getPlayerVehicle(0) end)
    if ok and v then
      list[1] = v
      local id = getObjId(v)
      if coupled[id] then
        for _, other in ipairs(getTrain(id)) do
          if other ~= id then pcall(function() list[#list+1] = be:getObjectByID(other) end) end
        end
      end
    end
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

function getVehDims(veh, id)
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
function impactFactor(mass, dims)
  local massF = clamp((mass / 1500) ^ 0.3, 0.75, 3)          -- 15 t ~2.0x, 40 t ~2.7x
  local vol = max(dims.L * dims.W * dims.H, 0.5)
  local densF = clamp((mass / vol / 120) ^ 0.25, 0.85, 1.6)  -- car ~1.0, loaded truck ~1.3, tank ~1.6
  local f = min(massF * densF, 4.5)
  return f ^ max(settings.vehicleScaling, 0)
end

function forgetVehicleContacts(id)
  motionSamples[id], vehStates[id] = nil, nil
  for key,st in pairs(pairsState) do
    if st.vid == id then pairsState[key],pending[key] = nil,nil end
  end
end

local function vehicleMass(id, dims)
  -- Until the vehicle answers, assume the density of a car.
  return vehMass[id] or clamp(dims.L*dims.W*dims.H*120,20,30000)
end

-- A trailer pushes on through the hitch, so the whole train counts. Positions are
-- compared because a reset or a teleport can part vehicles without a detach event.
local function impactMass(id, dims)
  local mass = vehicleMass(id,dims)
  if not coupled[id] then return mass,dims end
  local at, volume = motionSamples[id], dims.L*dims.W*dims.H
  local train, length = getTrain(id), 4
  for _, other in ipairs(train) do length = length+(vehDims[other] and vehDims[other].L or 0) end
  for _, other in ipairs(train) do
    local m, d = motionSamples[other], vehDims[other]
    if other ~= id and m and d and at and (m.x-at.x)^2+(m.y-at.y)^2+(m.z-at.z)^2 < length*length then
      mass, volume = mass+vehicleMass(other,d), volume+d.L*d.W*d.H
    end
  end
  return mass,{L=volume,W=1,H=1}
end

local function continuousMotion(veh, id, vel)
  local p, speed = veh:getPosition(), len(vel)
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
      last = {}
    else
      -- A crash takes speed away faster than brakes, tyres or gravity can. Remember
      -- the velocity from just before it for as long as the deceleration lasts.
      local ax,ay,az = vel.x-last.vx,vel.y-last.vy,vel.z-last.vz
      if ax*ax+ay*ay+az*az > (20*elapsed)^2 then
        if not last.joltAt then last.joltAt, last.joltV = last.at, V(last.vx,last.vy,last.vz) end
        last.joltEnd = simTime+.06
      elseif last.joltAt and simTime > last.joltEnd then
        last.joltAt = nil
      end
    end
  else
    last = {}
    if speed > 70 then skipImpactsUntil[id] = simTime+.15 end
  end
  last.x,last.y,last.z,last.speed,last.at = p.x,p.y,p.z,speed,simTime
  last.vx,last.vy,last.vz = vel.x,vel.y,vel.z
  motionSamples[id] = last
  return simTime >= (skipImpactsUntil[id] or 0)
end

-- Fills in the vehicle's box, which a vehicle at rest does not need
function locateVehicle(vs)
  if vs.c then return true end
  local veh, center, box = vs.veh, nil, nil
  pcall(function() box = veh:getSpawnWorldOOBB(); center = P(box:getCenter()) end)
  if not center then center = getPos(veh) end
  if not center then return false end
  local fwd
  pcall(function() fwd = P(veh:getDirectionVector()) end)
  fwd = fwd and norm(flat(fwd)) or V(0, 1, 0)
  if len(fwd) < 0.5 then fwd = V(0, 1, 0) end
  local right = V(fwd.y, -fwd.x, 0)
  local e, f, halfHeight = vs.dims.L*.5, vs.dims.W*.5, vs.dims.H*.5
  if box then
    local half = box:getHalfExtents()
    local x, y, z = box:getAxis(0), box:getAxis(1), box:getAxis(2)
    e = abs(dot(x,fwd))*half.x + abs(dot(y,fwd))*half.y + abs(dot(z,fwd))*half.z
    f = abs(dot(x,right))*half.x + abs(dot(y,right))*half.y + abs(dot(z,right))*half.z
    halfHeight = abs(x.z)*half.x + abs(y.z)*half.y + abs(z.z)*half.z
    vs.half, vs.axisX, vs.axisY, vs.axisZ = half, x, y, z
  end
  vs.c, vs.p, vs.q, vs.e, vs.f = center, fwd, right, e, f
  vs.zmin, vs.zmax = center.z-halfHeight, center.z+halfHeight
  return true
end

function getVehState(veh)
  local id = getObjId(veh)
  local vel = P(veh:getVelocity())
  if not vel or not continuousMotion(veh,id,vel) then return nil end
  local dims = getVehDims(veh, id)
  requestMass(veh, id)
  local mass, body = impactMass(id, dims)
  local vs = {
    id = id, veh = veh, vel = vel, mass = mass, dims = dims, motion = motionSamples[id],
    factor = impactFactor(mass, body),
    push = clamp((mass / 1500) ^ 0.25, 0.8, 1.6), -- heavier vehicles throw debris harder
  }
  -- A stopped vehicle only matters while it is coming out of a crash.
  if dot(vel,vel) >= (settings.minImpactSpeed*.3)^2 or vs.motion.joltAt then locateVehicle(vs) end
  return vs
end
end

-------------------------------------------------------------------------------
-- Impact logic
-------------------------------------------------------------------------------
local streetPostContact, processVehicles, processPending, cleanupPairs
do
-- Does this ray hit belong to the record? Every tree reports the same forest object.
local function ownsHit(vs, rec, hit, id)
  if rec.kind == 'static' then return id == rec.id end
  if not forestObj or id ~= getObjId(forestObj) then return false end
  if not hit.pt then return true end
  local p, slack = hit.pt, .15
  if rec.cat.trunk then
    local c = ensureFootprint(rec).c
    slack = .6+3*trunkRadius(rec.wmax.z-rec.wmin.z)
    local distance = (p.x-c.x)^2+(p.y-c.y)^2
    if distance > slack*slack then return false end
    -- Trees can stand closer together than that. The nearest trunk was hit.
    for _,other in ipairs(vs.motion.near or {}) do
      if other ~= rec and other.kind == 'forest' and other.cat.trunk and (not other.broken or other.brokenAt == simTime)
        and (p.x-other.pos.x)^2+(p.y-other.pos.y)^2 < distance then return false end
    end
    return true
  end
  return p.x > rec.wmin.x-slack and p.x < rec.wmax.x+slack and p.y > rec.wmin.y-slack and p.y < rec.wmax.y+slack
end

local function castHit(first, last)
  local hit = Engine.castRay(first,last,false,false)
  if hit and hit.obj and hit.norm then return hit,getObjId(hit.obj) end
end

-- Casts rays out of the side of the car body that faces dir, corners included. Rows and
-- columns are staggered so that neither an upright post nor a horizontal rail can slip
-- between them. Stops and returns true as soon as visit(hit, id) does.
-- targets: points to aim at first. low, high: limit the rays to an object's height.
local function probeFace(vs, dir, ahead, targets, low, high, visit)
  local motion = vec3(dir.x,dir.y,dir.z)
  local center = vec3(vs.c.x,vs.c.y,vs.c.z)
  local a,b,c = vs.axisX,vs.axisY,vs.axisZ
  local ex,ey,ez = vs.half.x,vs.half.y,vs.half.z
  if abs(dot(dir,b)) > abs(dot(dir,a)) then a,b,ex,ey=b,a,ey,ex end
  if abs(dot(dir,c)) > abs(dot(dir,a)) then a,c,ex,ez=c,a,ez,ex end
  if abs(b.z) > abs(c.z) then b,c,ey,ez=c,b,ez,ey end
  -- Start well inside: the box keeps its size while the body crumples, so in a crash its
  -- front reaches through the wall that stopped the car and into whatever stands behind.
  local behind = min(1.6,ex)
  -- A signpost is thin. Aim straight at it, clipped to the rotating car's own box.
  for _,aim in ipairs(targets) do
    local offset = vec3(aim.x,aim.y,aim.z)-center
    local side = offset-motion*offset:dot(motion)
    local enter,leave = -INF,INF
    for i=1,3 do
      local axis,extent = i==1 and a or (i==2 and b or c),i==1 and ex or (i==2 and ey or ez)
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
      local hit,id = castHit(tip-motion*behind,tip+motion*ahead)
      if hit and visit(hit,id) then return true end
    end
  end
  local front = center+a*(dot(dir,a)>=0 and ex or -ex)
  local z0,z1 = -ez*.92,ez*.92
  if low and abs(c.z) > .7 then
    local p,q = (low+.02-front.z)/c.z,(high-.02-front.z)/c.z
    if p > q then p,q = q,p end
    z0,z1 = clamp(p,z0,z1),clamp(q,z0,z1)
  end
  local columns = clamp(math.ceil(2*ey/.17),3,16)
  for row=0,3 do
    for i=0,columns-1 do
      local across = ((i+.125+row*.25)/columns*2-1)*ey*1.02
      local up = z0+(z1-z0)*(row+(i*.618034)%1)*.25
      local tip = front+b*across+c*up
      local hit,id = castHit(tip-motion*behind,tip+motion*ahead)
      if hit and visit(hit,id) then return true end
    end
  end
end

local function aimPoints(vs, rec)
  local z = clamp(vs.c.z,min(rec.wmin.z+.1,rec.wmax.z),rec.wmax.z)
  z = clamp(z,vs.zmin,vs.zmax)
  local list = {V(rec.fp.c.x,rec.fp.c.y,z)}
  if rec.pos0 and not rec.cat.trunk then list[2] = V(rec.pos0.x,rec.pos0.y,z) end
  return list
end

-- Is the moving car about to touch, or already touching, this exact object's collision
-- mesh, with at least minClosing into the surface?
local function vehicleFaceHit(vs, rec, dt, minClosing)
  if not (Engine and Engine.castRay and vs.half) then return end
  local dir, speed = norm(vs.vel)
  if speed < minClosing then return end
  local closing,normal,point
  probeFace(vs,dir,min(6,speed*(dt+.025))+.06,aimPoints(vs,rec),rec.wmin.z,rec.wmax.z,function(hit,id)
    local into = -dot(vs.vel,hit.norm)
    if into >= minClosing and ownsHit(vs,rec,hit,id) then
      closing,normal,point,rec.raySeen = into,hit.norm,hit.pt,true
      return true
    end
  end)
  return closing,normal,point
end

-- Can rays find this object at all? Some decorative shapes have no surface to hit.
local function visibleToRays(vs, rec)
  if rec.raySeen == nil then
    rec.raySeen = false
    local fp = rec.fp
    local h = rec.wmax.z-rec.wmin.z
    for _,share in ipairs({.1,.3,.6,.9}) do
      local c = vec3(fp.c.x,fp.c.y,rec.wmin.z+h*share)
      for i,axis in ipairs({fp.a,fp.b}) do
        local reach = vec3(axis.x,axis.y,0)*((i==1 and fp.ha or fp.hb)+1)
        local hit,id = castHit(c-reach,c+reach)
        if hit and ownsHit(vs,rec,hit,id) then rec.raySeen=true;return true end
      end
    end
    local hit,id = castHit(vec3(fp.c.x,fp.c.y,rec.wmax.z+1),vec3(fp.c.x,fp.c.y,rec.wmin.z))
    if hit and ownsHit(vs,rec,hit,id) then rec.raySeen=true end
  end
  return rec.raySeen
end

-- A car that loses speed can have hit anything. Look at what its body actually presses
-- against in the direction of the lost speed. Returns the contact point, false when
-- it is not this object, or nil when there is no way to tell. Then the surface normal
-- and whether it presses against something else as well.
local function findContact(vs, rec, dir)
  if not (Engine and Engine.castRay and locateVehicle(vs) and vs.half) then return nil end
  local function own(hit, id)
    if ownsHit(vs,rec,hit,id) then rec.raySeen = true; return true end
  end
  -- Several objects can ask about the same crash, so share one set of rays per frame.
  local seen = vs.contacts
  if not seen or dot(seen.dir,dir) < .97 then
    seen = {dir=dir}
    vs.contacts = seen
    probeFace(vs,dir,.2,{},nil,nil,function(hit,id) seen[#seen+1] = {hit=hit,id=id} end)
  end
  local point,normal
  local best, others = -INF, 0
  for _,h in ipairs(seen) do
    if own(h.hit,h.id) then
      local facing = -dot(h.hit.norm,dir)
      if facing > best then best,point,normal = facing,P(h.hit.pt) or vs.c,h.hit.norm end
    else others = others+1 end
  end
  if point then return point,normal,others >= 8 end
  if rec.wmax.z-rec.wmin.z < 1 or rec.fp.maxDim < 1 then
    probeFace(vs,dir,.2,aimPoints(vs,rec),rec.wmin.z,rec.wmax.z,function(hit,id)
      if own(hit,id) then point,normal = P(hit.pt) or vs.c,hit.norm; return true end
    end)
  end
  if point then return point,normal end
  if #seen > 8 or visibleToRays(vs,rec) then return false end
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
    vs.motion.joltAt = nil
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
function streetPostContact(vs, rec)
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

-- Long thin objects (guardrails, fences, walls) are usually chained segments: only
-- the velocity across their long axis loads them, unless a free end is struck.
local function segmentAxes(rec)
  local id, fp = rec.cat.id, rec.fp
  if rec.railTerminal or not (rec.cat.structure or id == 'guardrail' or id == 'fence' or id == 'barrier'
    or id == 'concrete_barrier' or id == 'billboard' or id == 'glass' or id:sub(1,7) == 'generic') then return end
  if max(fp.ha,fp.hb) <= 3*min(fp.ha,fp.hb) or max(fp.ha,fp.hb) <= 1 then return end
  if fp.ha < fp.hb then return fp.a,fp.b,fp.hb end
  return fp.b,fp.a,fp.ha
end

-- Is there no further segment beyond this end of a rail or wall?
local function isFreeEnd(rec, along, half, side)
  local x,y = rec.fp.c.x+along.x*side*(half+.5),rec.fp.c.y+along.y*side*(half+.5)
  for _,other in ipairs(gridQuery(x-.5,y-.5,x+.5,y+.5,{})) do
    if other ~= rec and other.cat == rec.cat then
      local fp = ensureFootprint(other)
      local dx,dy = x-fp.c.x,y-fp.c.y
      if abs(dx*fp.a.x+dy*fp.a.y) < fp.ha+.4 and abs(dx*fp.b.x+dy*fp.b.y) < fp.hb+.4 then return false end
    end
  end
  return true
end

-- Every frame that breaks something costs a rebuild of the level's collision. When one
-- is due anyway, let it include the next fence panels the vehicle is about to run down.
local function releaseAhead(vs, dt)
  if not (Engine and Engine.castRay and vs.half) then return end
  local flimsy, hits = {}, {}
  for _,rec in ipairs(vs.motion.near) do
    if rec.kind == 'static' and rec.flimsy and (not rec.broken or rec.brokenAt == simTime) then flimsy[rec.id] = rec end
  end
  local dir, speed = norm(vs.vel)
  local motion, center, ahead = vec3(dir.x,dir.y,dir.z), vec3(vs.c.x,vs.c.y,vs.c.z), min(8,speed*(dt+.085))
  -- Anything sturdy ahead could still stop or turn the vehicle, so give up on the first ray that finds it.
  if probeFace(vs,dir,ahead,{},nil,nil,function(hit,id)
    local rec = flimsy[id]
    local side = hit.pt-center
    if rec and rec.broken then
      -- already released, but its collider stays until the rebuild: look behind it
      local rest = vs.e+ahead-side:dot(motion)-.15
      hit, id = nil, nil
      if rest > 0 then hit,id = castHit(center+side+motion*.15,center+side+motion*(rest+.15)) end
      if not hit then return end
      rec, side = flimsy[id], hit.pt-center
    end
    if not rec then return true end
    side = side-motion*side:dot(motion)
    local seen = hits[rec]
    -- The middle of the body will not miss it even if the driver starts to steer.
    if not rec.broken and abs(dot(side,vs.q)) < vs.f*.75 then
      if seen then seen.count = seen.count+1 else hits[rec] = {count=1,into=-dot(vs.vel,hit.norm),point=P(hit.pt)} end
    end
  end) then return end
  for rec,seen in pairs(hits) do
    if seen.count >= 3 and .5*vs.mass*vs.factor*seen.into^2*.7 >= health(rec) and seen.into >= settings.minImpactSpeed then
      breakObject(rec,norm(flat(vs.vel)),seen.into,vs.push,vs.id,seen.point)
    end
  end
end

-- Which way was the car stopped? Only a drop onto something counts as vertical.
local function lostSpeed(before, now)
  local lost = sub(before,now)
  local dir, size = norm(flat(lost))
  if size < .6*abs(lost.z) then return norm(lost) end
  return dir,size
end

local function startContact(vs, rec, st, key, dt, at, vel, dir, closing, point)
  local ke, hp = .5*vs.mass*vs.factor*closing*closing, health(rec)
  st.contact, st.contactAt = true, at
  st.dir, st.sn0, st.vid, st.rec, st.willBreak, st.mass = dir, closing, vs.id, rec, ke >= hp, vs.mass
  st.factor, st.push, st.travelDir = vs.factor, vs.push, norm(flat(vel))
  if st.willBreak then
    st.evalAt = at+max(hp/ke*settings.crashPulse,dt*.9)
  else
    st.evalAt = at+max(.06,dt*.9)
  end
  st.deadline = max(st.evalAt,simTime)+.10
  st.before, st.impactPoint, st.struck, st.shared, st.peakLost = vel, point, nil, nil, 0
  pending[key] = st
end

-- The car is within the object's box without having touched it: under a mast arm or a
-- canopy, in a garage, or beside a post that carries an arm. The box says nothing about
-- the contact any more, so wait for a sudden loss of speed and look at what caused it.
local function watchContact(vs, rec, st, key, dt)
  local m = vs.motion
  if not m.joltAt or st.joltAt == m.joltAt then return end
  local before = st.clearJolt == m.joltAt and st.clearV or m.joltV
  local dir, size = lostSpeed(before,vs.vel)
  if size < .8 then return end
  local point, normal, shared = findContact(vs,rec,dir)
  if not point then
    -- Whatever slowed the car so far was something else.
    if point == false then st.clearJolt, st.clearV = m.joltAt, vs.vel end
    return
  end
  local closing = dot(before,dir)
  local across, along, half = segmentAxes(rec)
  if across and dir.z == 0 then
    local onEnd = abs(dot(dir,along)) > .8 and abs(dot(normal,along)) > .7
      and isFreeEnd(rec,along,half,dot(before,along) > 0 and -1 or 1)
    if not onEnd then
      local s = dot(before,across)
      dir, closing = mul(across,s >= 0 and 1 or -1), abs(s)
    end
  end
  if closing < settings.minImpactSpeed then return end
  startContact(vs,rec,st,key,dt,st.clearJolt == m.joltAt and simTime-dt or m.joltAt,before,dir,closing,point)
  st.struck, st.shared = true, shared
end

-- Heights of a tree's break come from the car, not from whichever ray hit first.
local function contactPoint(vs, rec, point)
  if not point then return vs.c end
  return V(point.x,point.y,rec.cat.trunk and vs.c.z or point.z)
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
  if not tEnter then return end
  local key = vs.id .. '|' .. rec.key
  local st = pairsState[key]
  if not st then
    st = { vid=vs.id }
    pairsState[key] = st
  end
  st.seen = simTime
  local near = tEnter <= dt+.035
  if not near then return end
  if rec.shellBaseEnergy and tryShellImpact(vs,rec,dt) then return end

  local hp, effectiveMass = max(0,health(rec)), vs.mass*vs.factor
  local _, speed = norm(flat(vs.vel))
  if rec.kind == 'forest' and rec.flimsy and (rec.cat.id == 'vegetation' or rec.collidable == false) then
    -- Leaves have no collision mesh worth probing; the crown itself gives way.
    if tEnter <= dt*1.5+.005 and speed >= settings.minImpactSpeed and .5*effectiveMass*speed*speed >= hp then
      breakObject(rec,norm(flat(vs.vel)),speed,vs.push,vs.id,vs.c)
    end
    return
  end
  -- Flimsy objects give way to a ray that finds their collision mesh, before the car can
  -- crash into it. So does anything a heavy vehicle would not feel. In a car, even a thin
  -- pole at high speed is a crash first.
  local share = rec.flimsy and 1 or settings.preBreakFraction*(rec.cat.structure and .08 or .25)*clamp(vs.mass/8000,.15,1)
  local needed = sqrt(2*hp/max(effectiveMass*share,1))
  -- Wheels roll over something as low as a speed bump.
  local low = rec.wmax.z < vs.zmin+.3 and not rec.flimsy
  if not (low or rec.shellBaseEnergy) and len(vs.vel) >= needed then
    local into, _, hit = vehicleFaceHit(vs,rec,dt,max(settings.minImpactSpeed*(rec.flimsy and .3 or 1),needed))
    if into then
      if breakObject(rec,norm(flat(vs.vel)),into,vs.push,vs.id,contactPoint(vs,rec,P(hit))) and rec.flimsy then vs.released = true end
      return
    end
  end
  if rec.streetPost then
    local pushDir,approach = norm(flat(vs.vel))
    local contact = approach >= max(settings.minImpactSpeed,needed) and streetPostContact(vs,rec)
    if contact then
      if breakObject(rec,pushDir,approach,vs.push,vs.id,contact) then
        local loss = approach-sqrt(max(0,approach^2-2*hp/effectiveMass))
        vs.veh:queueLuaCommand(string.format('thrusters.applyAccel(vec3(%.5f,%.5f,0),.06)',
          -pushDir.x*loss/.06,-pushDir.y*loss/.06))
      end
      return
    end
  end
  if st.contact then return end
  if tEnter < 0 or st.watch then return watchContact(vs,rec,st,key,dt) end
  if st.cooldownUntil and simTime < st.cooldownUntil then return end
  local across, along = segmentAxes(rec)
  if across and dir.z == 0 then
    local s = vs.vel.x*across.x + vs.vel.y*across.y
    -- Mostly along it: a scrape or a hit on its end. The contact will tell which.
    if abs(s) < abs(vs.vel.x*along.x+vs.vel.y*along.y) then return end
    dir, closing = mul(across,s >= 0 and 1 or -1), abs(s)
  end
  if closing < settings.minImpactSpeed then return end
  startContact(vs,rec,st,key,dt,simTime+tEnter,vs.vel,dir,closing,add(vs.c,mul(vs.vel,tEnter)))
end

-- The collider stays rigid until a whole frame has passed, which can cost the car far
-- more speed than breaking the object takes. Hand back the excess of a clean break, but
-- no more than a frame of crushing costs, so that a stopped car is never flung forward.
local function returnExcessLoss(vs, st, speed, hp, dt)
  if st.shared then return end
  local excess = min(min(250*dt,6),sqrt(max(0,st.sn0^2-2*hp/(st.mass*st.factor)))-max(0,speed))
  if excess > .3 then
    vs.veh:queueLuaCommand(string.format('thrusters.applyAccel(vec3(%.5f,%.5f,0),.06)',st.dir.x*excess/.06,st.dir.y*excess/.06))
  end
end

function processPending(dt)
  for key, st in pairs(pending) do
    local vs, rec = vehStates[st.vid], st.rec
    local finished = not vs or rec.broken or simTime >= st.deadline
    if vs and not rec.broken then
      local normalSpeed = dot(vs.vel,st.dir)
      local decel = st.sn0-normalSpeed
      -- Gravity and ordinary braking during the short observation window do
      -- not count as impact confirmation. Observe more than one physics frame.
      if decel >= max(.8,min(1.5,.10*st.sn0),12*max(0,simTime-st.contactAt)) then
        if not st.struck then
          -- Look right away, before the car rebounds
          local point, _, shared = findContact(vs,rec,(lostSpeed(st.before,vs.vel)))
          if point == false then
            -- Something else stopped the car. Its remaining speed can still hit this.
            st.clearJolt, st.clearV = vs.motion.joltAt, vs.vel
            finished = true
          else
            st.struck, st.shared, st.impactPoint = true, shared, point or st.impactPoint
          end
        end
        if st.struck then
          local lost = .5*st.mass*st.factor*(st.sn0^2-max(normalSpeed,0)^2)
          st.peakLost = max(st.peakLost,lost)
          local hp = health(rec)
          -- Partway through the crash, or at once when it has already cost the full strength
          if st.willBreak and (st.peakLost >= hp or simTime >= st.evalAt-dt*.5 and st.peakLost >= max(1,hp*.20)) then
            if locateVehicle(vs) and breakObject(rec,st.travelDir,st.sn0,st.push,st.vid,contactPoint(vs,rec,st.impactPoint)) then
              returnExcessLoss(vs,st,normalSpeed,hp,dt)
            end
            -- What is left of the speed belongs to the next object in the way.
            vs.motion.joltAt = nil
            finished = true
          end
        end
      end
      if finished and not rec.broken and st.peakLost > 0 and settings.damageAccumulation then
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
    if finished then
      pending[key], st.contact = nil, false
      if st.peakLost > 0 then
        -- One crash is one hit, however long it lasts.
        st.cooldownUntil, st.joltAt = simTime+.75, vs and vs.motion.joltAt
      else
        st.watch = true
      end
    end
  end
end

function cleanupPairs()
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

-- Objects around a vehicle. The list covers some extra ground so that it lasts for
-- several frames, because asking the forest costs far more than checking distances.
local function nearbyObjects(vs, x, y, r)
  local m = vs.motion
  local list = m.near
  if not list or simTime > m.nearUntil or m.nearGrid ~= grid or m.nearForest ~= forestCache
    or sqrt((x-m.nearX)^2+(y-m.nearY)^2)+r > m.nearR then
    local reach = r+5+.25*m.speed
    list = gridQuery(x-reach,y-reach,x+reach,y+reach,{})
    forestQuery(x,y,vs.c.z,reach,list)
    m.near, m.nearUntil, m.nearGrid, m.nearForest = list, simTime+.4+.2*random(), grid, forestCache
    m.nearX, m.nearY, m.nearR = x, y, reach
  end
  return list
end

function processVehicles(dt)
  vehStates = {}
  local debugCands = settings.debugDraw and {} or nil
  local T = max(settings.lookahead, dt * 2.5)
  for _, veh in ipairs(getVehicles()) do
    local ok, vs = pcall(getVehState, veh)
    if ok and vs then
      vehStates[vs.id] = vs
      if vs.c then
        local r = vs.e + vs.f + 0.5
        local ex, ey = vs.vel.x*T*.5, vs.vel.y*T*.5
        local x, y = vs.c.x+ex, vs.c.y+ey
        local span = r+sqrt(ex*ex+ey*ey)
        for _, rec in ipairs(nearbyObjects(vs,x,y,span)) do
          local dx, dy, reach = rec.mx-x, rec.my-y, rec.reach+span
          if dx*dx+dy*dy < reach*reach and not rec.broken then
            local okc, err = pcall(handleCandidate, vs, rec, dt)
            if not okc then warnOnce('cand', 'Impact check error: %s', tostring(err)) end
            if debugCands then debugCands[#debugCands+1] = rec end
          end
        end
        if vs.released then pcall(releaseAhead,vs,dt) end
      end
    end
  end
  if debugCands then drawDebug(debugCands) end
end
end

-------------------------------------------------------------------------------
-- Indexing / lifecycle
-------------------------------------------------------------------------------
local function levelLoaded()
  local ok, mg = pcall(function() return scenetree.MissionGroup end)
  return ok and mg ~= nil
end

local function clearWorld(levelEnded)
  for _, d in ipairs(debrisList) do removeDebris(d) end
  if levelEnded then
    for _, rec in ipairs(repairList) do if rec.standIn then deleteObj(rec.standIn) end end
    repairList = {}
  end
  -- Materials and particle definitions go with the level and must be loaded again.
  fragmentsLoaded = false
  effects.clear(true)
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
  clearWorld(not levelLoaded())
  for _, rec in ipairs(repairList) do rec.unlisted = rec.kind == 'static' and rec.broken end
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
local saveIn -- seconds until changed settings are written; nil when there is nothing to write

-- Written shortly after the last change, so quitting with the window open loses nothing.
local function storeSettings(dt)
  if not saveIn then return end
  saveIn = saveIn-dt
  if saveIn <= 0 then saveIn = nil; saveSettings() end
end

local drawWindow
do
  local imPtrs = {}
  local windowOpenPtr
  local function imCheckbox(im, label, key, reindex)
    local p = imPtrs[key]
    if not p then p = im.BoolPtr(settings[key]); imPtrs[key] = p end
    p[0] = settings[key]
    if im.Checkbox(label, p) then
      if key == 'enabled' then M.setEnabled(p[0]) else settings[key] = p[0]; saveIn = .6 end
      if reindex then M.reindex() end
    end
  end

  local function imSlider(im, label, key, lo, hi, fmt)
    local p = imPtrs[key]
    if not p then p = im.FloatPtr(settings[key]); imPtrs[key] = p end
    p[0] = settings[key]
    if im.SliderFloat(label, p, lo, hi, fmt or '%.2f') then
      local v = cleanSetting(key, p[0])
      if v ~= nil then settings[key] = v; saveIn = .6 end
    end
  end

  drawWindow = function()
    if not showWindow then return end
    local im = ui_imgui
    if not im then return end
    local ok, err = pcall(function()
      if not windowOpenPtr then windowOpenPtr = im.BoolPtr(true) end
      windowOpenPtr[0] = true
      local opened = im.Begin('Destructible World', windowOpenPtr)
      -- End must follow Begin even if a widget fails, or ImGui breaks for every other window.
      local okBody, failure = pcall(function()
        if not opened then return end
        imCheckbox(im, 'Enabled', 'enabled')
        imCheckbox(im, 'Static objects (signs, fences, poles, buildings)', 'affectStatics', true)
        imCheckbox(im, 'Forest trees & bushes', 'affectForest')
        imCheckbox(im, 'Walls & buildings', 'affectStructures', true)
        imCheckbox(im, 'AI / all vehicles (off = player only)', 'affectAllVehicles')
        imCheckbox(im, 'Damage accumulates from weak hits', 'damageAccumulation')
        imSlider(im, 'Toughness', 'toughness', 0.1, 5, '%.2fx')
        imSlider(im, 'Heavy vehicle advantage', 'vehicleScaling', 0, 2, '%.2f')
        imSlider(im, 'Debris lifetime (s, 0 = forever)', 'debrisLifetime', 0, 600, '%.0f')
        imSlider(im, 'Break sound volume (0 = off)', 'soundVolume', 0, 1, '%.2f')
        imCheckbox(im, 'Dust and splinter effects', 'particleEffects')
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
        if #repairList > 0 then im.Text(string.format('Repaired, waiting for a vehicle to move away: %d', #repairList)) end
        if im.Button('Repair world') then M.resetWorld() end
        im.SameLine()
        if im.Button('Re-scan level') then M.reindex() end
        im.SameLine()
        if im.Button('Reset settings') then
          for k, v in pairs(defaults) do settings[k] = type(v) == 'table' and {} or v end
          saveIn = .6
          M.reindex()
        end
      end)
      im.End()
      if not okBody then error(failure, 0) end
    end)
    if not ok then warnOnce('imgui', 'Settings window error: %s', tostring(err)); showWindow = false end
    if windowOpenPtr and not windowOpenPtr[0] then showWindow = false end
  end
end

function M.toggleWindow()
  showWindow = not showWindow
end

function M.setEnabled(v)
  settings.enabled = v and true or false
  -- Contacts seen before a pause must not be judged against speeds seen after it.
  pairsState, pending = {}, {}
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
  local value = cleanSetting(k, v)
  if value == nil then
    logf('W', 'Ignored unusable value %s for setting %s', tostring(v), k)
    return
  end
  if k == 'enabled' then return M.setEnabled(value) end
  settings[k] = value
  saveSettings()
  if k == 'affectStatics' or k == 'affectStructures' or k == 'maxObjectSize' or k == 'categoryOverrides' then M.reindex() end
end

-------------------------------------------------------------------------------
-- Hooks
-------------------------------------------------------------------------------
local function onUpdate(dtReal, dtSim, dtRaw)
  if not available then return end
  drawWindow()
  storeSettings(dtReal or 0)
  effects.update(dtReal or 0, dtSim or 0)
  if editorActive() then
    if hasWorldChanges() then M.resetWorld(true) end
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
  finishRepairs()
  freeResetVehicles()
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
  if hasWorldChanges() then pcall(M.resetWorld, true) end
  effects.clear(true)
  saveSettings()
end

local function onClientPostStartMission()
  M.reindex()
end

local function onClientEndMission()
  clearWorld(true)
end

-- Couplers come loose without an event when a vehicle is replaced or removed.
local function uncouple(id)
  for other in pairs(coupled[id] or {}) do
    if coupled[other] then coupled[other][id] = nil end
  end
  coupled[id] = nil
end

local function onVehicleSpawned(id)
  uncouple(id)
  forgetVehicleContacts(id)
  skipImpactsUntil[id] = simTime+.20
  massRequested[id] = nil; vehMass[id] = nil; vehDims[id] = nil
end

local function onVehicleResetted(id)
  forgetVehicleContacts(id)
  justReset[id] = simTime
  skipImpactsUntil[id] = simTime+.20
  massRequested[id] = nil
end

-- The same id twice means a vehicle's own latches (doors, bonnet).
local function onCouplerAttached(id1, id2)
  if id1 == id2 or not (id1 and id2) then return end
  coupled[id1], coupled[id2] = coupled[id1] or {}, coupled[id2] or {}
  coupled[id1][id2], coupled[id2][id1] = true, true
end

local function onCouplerDetached(id1, id2)
  if id1 == id2 or not (id1 and id2) then return end
  if coupled[id1] then coupled[id1][id2] = nil end
  if coupled[id2] then coupled[id2][id1] = nil end
end

local function onVehicleDestroyed(id)
  uncouple(id)
  forgetVehicleContacts(id)
  skipImpactsUntil[id] = nil
  vehMass[id], vehDims[id], massRequested[id] = nil, nil, nil
end

local function onEditorActivated()
  if hasWorldChanges() then M.resetWorld(true) end
end

function M.onModDeactivated()
  if available and not FS:fileExists(BOOT_PATH) then
    if levelLoaded() and hasWorldChanges() then M.resetWorld(true) end
    clearWorld(true)
    storeSettings(INF)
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
M.onCouplerAttached = onCouplerAttached
M.onCouplerDetached = onCouplerDetached

-- internals exposed for offline tests
M._test = {
  classify = classify, matchCategory = matchCategory, computeEnergy = computeEnergy, materialFor = materialFor, fractureHeight = fractureHeight,
  sweptOBB = sweptOBB, streetPostContact = streetPostContact, impactFactor = impactFactor, rotate = rotate, quatFromBasis = quatFromBasis,
  settings = function() return settings end, stats = stats,
  state = function()
    local cached = 0
    for _ in pairs(forestCache) do cached = cached+1 end
    return { debris = debrisList, broken = brokenList, damaged = damagedList, staticCount = staticCount, pending = pending, forestCached = cached }
  end,
}
M._test.breakStatic = function(obj, dir, speed, hitPoint, vehicleId)
  local p = getPos(obj)
  for _, rec in ipairs(gridQuery(p.x-1, p.y-1, p.x+1, p.y+1, {})) do
    if rec.obj == obj then return breakObject(rec, dir, speed, 1, vehicleId, hitPoint) end
  end
end

return M
