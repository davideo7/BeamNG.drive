-- What an object is made of and how much it takes to break it, from its name and size.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local min, max = math.min, math.max
local settings = DW.settings
local clamp = DW.clamp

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

-- Levels repeat the same few hundred names thousands of times. The limit is for objects
-- that each have a name of their own, and for long sessions on many levels.
local function remember(make)
  local known, count = {}, 0
  return function(name)
    local value = known[name]
    if not value then
      value = make(name)
      if count >= 4000 then known, count = {}, 0 end
      known[name], count = value, count+1
    end
    return value
  end
end

-- All categories a text matches, in order. Which of them applies depends on the size.
local matchesOf = remember(function(text)
  -- Camel case is a word boundary, but 'LampPost' must still contain 'lamppost'.
  local name, words = cleanName(text:lower()), cleanName(text:gsub('(%l)(%u)','%1_%2'):lower())
  local matches = {}
  for _, c in ipairs(categoryList) do
    for _, p in ipairs(c.patterns) do
      if nameWords[p] and matchWord(words,p) or not nameWords[p] and name:find(p,1,true) then
        matches[#matches+1] = c
        break
      end
    end
  end
  return matches
end)

-- Extents are optional. They rule out categories the object is too large for.
local function matchText(text, dx, dy, dz)
  local depth = dx and min(dx,dy)
  for _, c in ipairs(matchesOf(text)) do
    if not depth or not (c.maxSize and max(dx,dy,dz) > c.maxSize or c.bulk and depth > c.bulk[1] and dz > c.bulk[2]
        or c.upright and depth > 3 and depth > dz*.8) then return c end
  end
end

local partsOf = remember(function(name)
  local path, given = name:match('^(.-%.%a+)%s+(.*)$')
  path, given = (path or name):gsub('\\','/'):gsub('^/?[Ll]evels/[^/]+/','/'), given or ''
  local folders, file = path:match('^(.*)/([^/]*)$')
  local parts = {file=file or path, folders={}, given=given:find('%S') and given}
  -- Never open up a bridge or tunnel because one of its parts is called a wall.
  local context = ((folders or '')..' '..given):lower()
  for _, word in ipairs(protectedParts) do
    if context:find(word,1,true) then parts.protected = true end
  end
  while folders and folders ~= '' do
    local rest, folder = folders:match('^(.*)/([^/]*)$')
    parts.folders[#parts.folders+1] = folder or folders
    folders = rest
  end
  return parts
end)

local function folderCategory(parts, dx, dy, dz)
  for _, folder in ipairs(parts.folders) do
    local c = matchText(folder,dx,dy,dz)
    if c then return c end
  end
end

-- The file name says most about an object. The name given to it in the editor comes
-- next, then its folders from the inside out. The level's own folder says nothing:
-- 'jungle_rock_island' has no more rocks in it than any other level.
function matchCategory(name, dx, dy, dz)
  local parts = partsOf(name)
  local cat = matchText(parts.file,dx,dy,dz)
  if cat and cat.structure then
    if parts.protected then return categoriesById.excluded end
  elseif cat and cat.id == 'pole' and dz and dz <= 3.2 then
    -- '/fences/post_a' is a fence post, not a lamp post.
    local around = folderCategory(parts,dx,dy,dz)
    if around and around.flimsy then return around end
  end
  return cat or (parts.given and matchText(parts.given,dx,dy,dz)) or folderCategory(parts,dx,dy,dz)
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

DW.categoriesById, DW.lightShellName, DW.matchCategory, DW.construction, DW.materialFor =
  categoriesById, lightShellName, matchCategory, construction, materialFor
DW.computeEnergy, DW.classify = computeEnergy, classify
end
