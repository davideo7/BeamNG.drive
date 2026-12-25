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
-- This file holds the settings, the public functions and the game hooks. The rest is
-- in destructibleWorld/: vec, catalog (materials and strength), engine, scene (index of
-- the level), pieces and debris (what is left of an object), damage (breaking, wind,
-- repair), impacts (vehicles), effects (sound, particles), tuning (presets, strength of
-- each kind of object), stats, inspect and ui.
--
-- Everything that touches engine APIs is wrapped defensively so a missing or
-- renamed API degrades a feature instead of breaking the game.

local M = {}

local logTag = 'destructibleWorld'
local SETTINGS_PATH = 'settings/destructibleWorld.json'
local BOOT_PATH = '/scripts/destructibleWorld/modScript.lua'
local INF = math.huge

local min, max, floor = math.min, math.max, math.floor
local indexAttemptAt = -INF

-------------------------------------------------------------------------------
-- Settings
-------------------------------------------------------------------------------
local defaults = {
  enabled = true,
  affectStatics = true,        -- TSStatic objects (signs, fences, poles, buildings...)
  affectForest = true,         -- forest items (most trees/bushes on official maps)
  affectStructures = true,     -- walls, sheds and buildings of any size
  affectAllVehicles = true,    -- false = player vehicle only
  toughness = 1.0,             -- global multiplier on break energies
  damageAccumulation = true,   -- weak hits wear objects down
  minImpactSpeed = 1.0,        -- m/s closing speed below which nothing happens
  preBreakFraction = 0.12,     -- a heavy vehicle does not feel a sturdy object that absorbs under a quarter of this share of KE
  crashPulse = 0.07,           -- s, length of a "full" crash pulse used to time contact breaks
  lookahead = 0.3,             -- s, impact prediction horizon
  debrisLifetime = 180,        -- s, 0 = debris stays until level reload/repair
  maxDebris = 200,
  vehicleScaling = 1.0,        -- 0 = pure kinetic energy, 1 = heavy/dense vehicles hit harder, 2 = exaggerated
  notifyCollapses = true,
  debugDraw = false,
  soundVolume = 0.7,           -- 0 = silent breaks
  particleEffects = true,      -- dust, splinters and leaves when something breaks
  debrisDetail = 1,            -- share of the small pieces and particles that are created
  -- What may break, and how strong it is compared with the usual (see tuning.lua)
  breakTrees = true, breakFences = true, breakPoles = true, breakBarriers = true, breakWalls = true, breakBuildings = true, breakTerrain = true, breakProps = true,
  treeStrength = 1, fenceStrength = 1, poleStrength = 1, barrierStrength = 1, wallStrength = 1, buildingStrength = 1, terrainStrength = 1, propStrength = 1,
  protectedShapes = {},        -- [shape file] = true: these never break
  repairRadius = 30,           -- m around the player for "repair nearby"
  autoRepair = false,          -- broken objects come back by themselves
  autoRepairDelay = 60,        -- s after the crash
  autoRepairDistance = 40,     -- m, only while every vehicle is at least this far away
  repairOnReset = false,       -- repair everything when the player resets the vehicle
  categoryOverrides = {},      -- e.g. { fence = { energy = 2000 }, tree = { energyScale = 0.5 } }
}
local settings = { categoryOverrides = {}, protectedShapes = {} }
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
local DW
do
  local ranges = { toughness = {.05,100}, minImpactSpeed = {0,50}, preBreakFraction = {0,1}, crashPulse = {0,1}, lookahead = {.05,2},
    debrisLifetime = {0,86400}, maxDebris = {0,2000}, vehicleScaling = {0,5}, soundVolume = {0,1},
    debrisDetail = {0,1}, repairRadius = {5,1000}, autoRepairDelay = {5,3600}, autoRepairDistance = {10,1000} }
  for _, group in ipairs({ 'tree', 'fence', 'pole', 'barrier', 'wall', 'building', 'terrain', 'prop' }) do ranges[group..'Strength'] = {.05,20} end
  local function number(v, lo, hi)
    if type(v) == 'number' and v == v then return max(lo, min(hi, v)) end
  end
  cleanSetting = function(k, v)
    if ranges[k] then
      v = number(v, ranges[k][1], ranges[k][2])
      return k == 'maxDebris' and v and floor(v) or v
    elseif k == 'protectedShapes' then
      if type(v) ~= 'table' then return end
      local clean = {}
      for shape, on in pairs(v) do
        if type(shape) == 'string' and on == true then clean[DW.shapeKey(shape)] = true end
      end
      return clean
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

-- Everything the parts share. They add their functions to it in this order.
DW = {
  api = M, logTag = logTag, settings = settings, defaults = defaults,
  logf = logf, warnOnce = warnOnce, cleanSetting = cleanSetting, saveSettings = saveSettings,
  available = true, -- false while the mod is switched off in the mod manager
  indexed = false,
  simTime = 0,
  grid = {}, -- grid[cx][cy] = { rec, ... }
  decorGrid = {}, -- the same for what only falls together with something else
  known = {}, -- [object id] = record, or false when it cannot break
  staticCount = 0,
  brokenList = {}, -- records broken this session (for repair)
  damagedList = {}, -- records with any accumulated damage
  debrisList = {},
  repairList = {}, -- repaired records whose place is still taken by a vehicle
  pairsState = {}, -- per vehicle/object pair
  pending = {}, -- pending contact evaluations
  vehMass = {},
  vehDims = {},
  massRequested = {},
  vehStates = {},
  motionSamples = {},
  skipImpactsUntil = {},
  coupled = {}, -- coupled[id][otherId] = true for vehicles hitched together
  collisionDirty = false,
  forestCache = {},
  forestDataCache = {},
  stats = { broken = 0, damaged = 0, windBroken = 0 },
  nextWindBreakAt = 0,
  windPass = 0,
  debrisWindUntil = 0,
  windEpisode = 0,
  showWindow = false,
  windBatchScale = 1, reloadCost = 0,
  justReset = {}, -- [vehicle id] = time of a reset or recovery
}
do
  local path = 'ge/extensions/destructibleWorld/'
  -- Motion of the pieces, and sounds and particles. Without them objects still break.
  local function optional(name)
    local ok, module = pcall(require, path..name)
    if ok and type(module) == 'table' then return module end
    logf('E', 'Could not load %s: %s', name, tostring(module))
    return setmetatable({}, { __index = function() return function() end end })
  end
  DW.motion, DW.effects = optional('debris'), optional('effects')
  for _, name in ipairs({ 'vec', 'catalog', 'tuning', 'engine', 'scene', 'pieces', 'stats', 'damage', 'support', 'impacts', 'inspect', 'report', 'ui' }) do require(path..name)(DW) end
end
local effects = DW.effects
local rotate, quatFromBasis, sweptOBB, matchCategory, materialFor, computeEnergy, classify, getPos, deleteObj =
  DW.rotate, DW.quatFromBasis, DW.sweptOBB, DW.matchCategory, DW.materialFor, DW.computeEnergy, DW.classify, DW.getPos, DW.deleteObj
local reloadCollision, editorActive, gridQuery, indexStatics, findForest, removeDebris, fractureHeight =
  DW.reloadCollision, DW.editorActive, DW.gridQuery, DW.indexStatics, DW.findForest, DW.removeDebris, DW.fractureHeight
local updateDebris, settleCollisions, freeResetVehicles, breakObject, finishRepairs, impactFactor, forgetVehicleContacts =
  DW.updateDebris, DW.settleCollisions, DW.freeResetVehicles, DW.breakObject, DW.finishRepairs, DW.impactFactor, DW.forgetVehicleContacts
local streetPostContact, processVehicles, processPending, cleanupPairs, storeSettings, drawWindow =
  DW.streetPostContact, DW.processVehicles, DW.processPending, DW.cleanupPairs, DW.storeSettings, DW.drawWindow
local reportCrashes, vehicleWasReset, endCrash = DW.reportCrashes, DW.vehicleWasReset, DW.endCrash

-------------------------------------------------------------------------------
-- Indexing / lifecycle
-------------------------------------------------------------------------------
local function levelLoaded()
  local ok, mg = pcall(function() return scenetree.MissionGroup end)
  return ok and mg ~= nil
end

-- A repair made while the game was paused leaves nothing broken but a collision rebuild to do.
local function hasWorldChanges()
  return DW.collisionDirty or DW.hasWorldChanges()
end

local function clearWorld(levelEnded)
  for _, d in ipairs(DW.debrisList) do removeDebris(d) end
  pcall(DW.breakup.clear)
  if levelEnded then
    for _, rec in ipairs(DW.repairList) do if rec.standIn then deleteObj(rec.standIn) end end
    DW.repairList = {}
  end
  -- Materials and particle definitions go with the level and must be loaded again.
  DW.fragmentsLoaded = false
  effects.clear(true)
  DW.clearSupport()
  DW.decorGrid, DW.known, DW.levelReport = {}, {}, nil
  DW.grid, DW.debrisList, DW.brokenList, DW.damagedList = {}, {}, {}, {}
  DW.pairsState, DW.pending, DW.forestCache, DW.forestDataCache = {}, {}, {}, {}
  DW.motionSamples, DW.skipImpactsUntil, DW.vehStates = {}, {}, {}
  DW.forestAll, DW.forestObj, DW.forestData, DW.forestMode = nil, nil, nil, nil
  DW.staticCount = 0
  DW.stats.broken, DW.stats.damaged, DW.stats.windBroken = 0, 0, 0
  DW.windPass, DW.nextWindBreakAt, DW.collisionDirty = 0, DW.simTime, false
  DW.windBatchScale, DW.debrisWindUntil = 1, 0
  DW.openCrashes, DW.lastBroken, DW.repairAllAt = {}, nil, nil
  DW.indexed = false
end

function M.reindex()
  if levelLoaded() and hasWorldChanges() then M.resetWorld() end
  clearWorld(not levelLoaded())
  for _, rec in ipairs(DW.repairList) do rec.unlisted = rec.kind == 'static' and rec.broken end
  if not DW.available or not levelLoaded() then return end
  local t0 = os.clock()
  indexStatics()
  findForest()
  DW.indexed = true
  logf('I', 'Indexed %d breakable static objects (%s forest) in %.2fs',
    DW.staticCount, DW.forestData and 'with' or 'no', os.clock() - t0)
end

-------------------------------------------------------------------------------
-- Settings API
-------------------------------------------------------------------------------
function M.setEnabled(v)
  settings.enabled = v and true or false
  -- Contacts seen before a pause must not be judged against speeds seen after it.
  DW.pairsState, DW.pending = {}, {}
  saveSettings()
end

function M.toggleEnabled()
  M.setEnabled(not settings.enabled)
  pcall(function() ui_message('Destructible World ' .. (settings.enabled and 'enabled' or 'disabled'), 3, logTag) end)
end

-- These decide what is in the index of the level.
local scanSettings = { affectStatics = true, affectStructures = true, categoryOverrides = true }

function M.isAvailable() return DW.available end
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
  if scanSettings[k] then M.reindex() end
end

-- Back to the defaults. Protected objects are a list the player made, so they stay.
function M.resetSettings()
  local rescan = false
  for k, v in pairs(defaults) do
    if k ~= 'protectedShapes' then
      local isTable = type(v) == 'table'
      if scanSettings[k] and (isTable and next(settings[k]) ~= nil or not isTable and settings[k] ~= v) then rescan = true end
      settings[k] = isTable and {} or v
    end
  end
  M.setEnabled(settings.enabled)
  if rescan then M.reindex() end
end

-------------------------------------------------------------------------------
-- Hooks
-------------------------------------------------------------------------------
local function onUpdate(dtReal, dtSim, dtRaw)
  if not DW.available then return end
  drawWindow()
  storeSettings(dtReal or 0)
  effects.update(dtReal or 0, dtSim or 0)
  if editorActive() then
    if hasWorldChanges() then M.resetWorld(true) end
    -- Trees can be moved in the editor, so look at the forest afresh afterwards.
    if next(DW.forestCache) then DW.forestCache, DW.forestAll = {}, nil end
    return
  end
  if not DW.indexed then
    if (os.clock() - indexAttemptAt) > 2 and levelLoaded() then
      indexAttemptAt = os.clock()
      M.reindex()
    end
    if not DW.indexed then return end
  end
  local dt = dtSim or dtReal or 0
  if dt <= 0 then return end
  DW.simTime = DW.simTime + dt
  updateDebris(dt)
  finishRepairs()
  reportCrashes()
  freeResetVehicles()
  if settings.enabled then
    processVehicles(dt)
    processPending(dt)
    cleanupPairs()
    settleCollisions()
  end
  if DW.collisionDirty then
    reloadCollision()
    DW.collisionDirty = false
  end
  DW.settleSupport()
  DW.surveyForest()
  if DW.updateAt and DW.simTime >= DW.updateAt then DW.updateAt = nil; DW.updateStatics() end
end

local function onExtensionLoaded()
  loadSettings()
  logf('I', 'Destructible World loaded')
  M.onRegisterQuickAccessMenus()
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

-- The game places a mission's own objects around the time it says so.
local function onObjectsChanged() DW.updateAt = DW.simTime+1.5 end

local function onClientEndMission()
  clearWorld(true)
end

-- Couplers come loose without an event when a vehicle is replaced or removed.
local function uncouple(id)
  for other in pairs(DW.coupled[id] or {}) do
    if DW.coupled[other] then DW.coupled[other][id] = nil end
  end
  DW.coupled[id] = nil
end

local function onVehicleSpawned(id)
  uncouple(id)
  forgetVehicleContacts(id)
  endCrash(id)
  DW.skipImpactsUntil[id] = DW.simTime+.20
  DW.massRequested[id] = nil; DW.vehMass[id] = nil; DW.vehDims[id] = nil
end

local function onVehicleResetted(id)
  forgetVehicleContacts(id)
  DW.justReset[id] = DW.simTime
  vehicleWasReset(id)
  DW.skipImpactsUntil[id] = DW.simTime+.20
  DW.massRequested[id] = nil
end

-- The same id twice means a vehicle's own latches (doors, bonnet).
local function onCouplerAttached(id1, id2)
  if id1 == id2 or not (id1 and id2) then return end
  DW.coupled[id1], DW.coupled[id2] = DW.coupled[id1] or {}, DW.coupled[id2] or {}
  DW.coupled[id1][id2], DW.coupled[id2][id1] = true, true
end

local function onCouplerDetached(id1, id2)
  if id1 == id2 or not (id1 and id2) then return end
  if DW.coupled[id1] then DW.coupled[id1][id2] = nil end
  if DW.coupled[id2] then DW.coupled[id2][id1] = nil end
end

local function onVehicleDestroyed(id)
  uncouple(id)
  forgetVehicleContacts(id)
  DW.skipImpactsUntil[id] = nil
  DW.vehMass[id], DW.vehDims[id], DW.massRequested[id] = nil, nil, nil
end

local function onEditorActivated()
  pcall(DW.breakup.clear)
  if hasWorldChanges() then M.resetWorld(true) end
end

function M.onModDeactivated()
  if DW.available and not FS:fileExists(BOOT_PATH) then
    if levelLoaded() and hasWorldChanges() then M.resetWorld(true) end
    clearWorld(true)
    storeSettings(INF)
    DW.showWindow, DW.available = false, false
    M.onRegisterQuickAccessMenus()
  end
end

function M.onModActivated()
  if not DW.available and FS:fileExists(BOOT_PATH) then
    DW.available = true
    M.onRegisterQuickAccessMenus()
    M.reindex()
  end
end

M.onUpdate = onUpdate
M.onExtensionLoaded = onExtensionLoaded
M.onExtensionUnloaded = onExtensionUnloaded
M.onClientPostStartMission = onClientPostStartMission
M.onClientEndMission = onClientEndMission
M.onAnyMissionChanged = onObjectsChanged
M.onLoadCustomPrefabs = onObjectsChanged
M.onScenarioLoaded = onObjectsChanged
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
  settings = function() return settings end, stats = DW.stats,
  state = function()
    local cached = 0
    for _ in pairs(DW.forestCache) do cached = cached+1 end
    return { debris = DW.debrisList, broken = DW.brokenList, damaged = DW.damagedList, staticCount = DW.staticCount, pending = DW.pending, forestCached = cached }
  end,
}
M._test.breakStatic = function(obj, dir, speed, hitPoint, vehicleId)
  local p = getPos(obj)
  for _, rec in ipairs(gridQuery(p.x-1, p.y-1, p.x+1, p.y+1, {})) do
    if rec.obj == obj then return breakObject(rec, dir, speed, 1, vehicleId, hitPoint) end
  end
end

return M
