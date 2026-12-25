-- How strong each kind of object is for this player: presets, material groups, protection.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local abs, max = math.abs, math.max
local INF = math.huge
local M = DW.api
local settings, defaults, cleanSetting, saveSettings = DW.settings, DW.defaults, DW.cleanSetting, DW.saveSettings

-- The groups a player sees. on, strength: names of the settings.
local groups = {
  { id = 'trees', label = 'Trees & bushes', on = 'breakTrees', strength = 'treeStrength', categories = { 'tree', 'vegetation' } },
  { id = 'fences', label = 'Fences & signs', on = 'breakFences', strength = 'fenceStrength', categories = { 'fence', 'sign', 'billboard' } },
  { id = 'poles', label = 'Poles & lights', on = 'breakPoles', strength = 'poleStrength', categories = { 'pole', 'traffic_signal', 'generic_tall' } },
  { id = 'barriers', label = 'Guardrails & barriers', on = 'breakBarriers', strength = 'barrierStrength', categories = { 'guardrail', 'concrete_barrier', 'barrier' } },
  { id = 'walls', label = 'Walls & windows', on = 'breakWalls', strength = 'wallStrength', categories = { 'wall', 'glass' } },
  { id = 'buildings', label = 'Buildings', on = 'breakBuildings', strength = 'buildingStrength',
    categories = { 'structure', 'large_structure', 'generic_structure', 'generic_large' } },
  { id = 'terrain', label = 'Bridges, roads & cliffs', on = 'breakTerrain', strength = 'terrainStrength', categories = { 'bridge', 'cliff', 'ramp', 'ground' } },
  { id = 'props', label = 'Props & rocks', on = 'breakProps', strength = 'propStrength',
    categories = { 'cone', 'hydrant', 'heavy_prop', 'prop', 'rock', 'generic_small', 'generic_medium' } },
}
local groupOf = {}
for _, group in ipairs(groups) do
  for _, id in ipairs(group.categories) do groupOf[id] = group end
end
local props = groupOf.prop

-- The same file can be written with other slashes or capitals on another level.
local function shapeKey(shape)
  return (shape:lower():gsub('\\', '/'):gsub('^/+', ''))
end

local function isProtected(rec)
  local list = settings.protectedShapes
  if next(list) == nil then return false end
  local key = rec.shapeKey
  if not key then key = shapeKey(rec.shape or ''); rec.shapeKey = key end
  return list[key] == true
end

-- Energy (J) that breaks an intact object. A record keeps its own base energy and the
-- player's choices are applied here, so they count at once without scanning the level again.
-- Something that must not break is infinitely strong, which every check already handles.
local function strength(rec)
  local group = groupOf[rec.cat.id] or props
  if not settings[group.on] or isProtected(rec) then return INF end
  return rec.energy*settings.toughness*settings[group.strength]
end

-------------------------------------------------------------------------------
-- Presets
-------------------------------------------------------------------------------
-- A preset sets every one of these. What may break at all is left to the player.
local presetKeys = { 'toughness', 'vehicleScaling', 'damageAccumulation', 'minImpactSpeed', 'preBreakFraction', 'crashPulse' }
for _, group in ipairs(groups) do presetKeys[#presetKeys+1] = group.strength end
local presets = {
  { id = 'realistic', label = 'Realistic', hint = 'Objects take about as much force as the real thing.', values = {} },
  { id = 'easy', label = 'Easy to break', hint = 'Arcade style: an ordinary car flattens most things and keeps its speed.',
    values = { toughness = .25, vehicleScaling = 1.5, minImpactSpeed = .6, preBreakFraction = .5, crashPulse = .04, buildingStrength = .5, terrainStrength = .5 } },
  { id = 'tough', label = 'Tough world', hint = 'Only fast or heavy vehicles do real damage.',
    values = { toughness = 2.5, vehicleScaling = .8, minImpactSpeed = 1.5, preBreakFraction = .06, buildingStrength = 1.5, terrainStrength = 1.5 } },
}
local function presetValue(preset, key)
  local value = preset.values[key]
  if value == nil then return defaults[key] end
  return value
end

local function currentPreset()
  for _, preset in ipairs(presets) do
    local same = true
    for _, key in ipairs(presetKeys) do
      local want, have = presetValue(preset, key), settings[key]
      if type(want) == 'number' then same = abs(want-have) < 1e-4*max(1, abs(want)) else same = want == have end
      if not same then break end
    end
    if same then return preset end
  end
end

function M.applyPreset(id)
  for _, preset in ipairs(presets) do
    if preset.id == id then
      for _, key in ipairs(presetKeys) do settings[key] = cleanSetting(key, presetValue(preset, key)) end
      saveSettings()
      return true
    end
  end
  return false
end

-- 'realistic', 'easy', 'tough' or 'custom'
function M.getPreset()
  local preset = currentPreset()
  return preset and preset.id or 'custom'
end

-------------------------------------------------------------------------------
-- Protection of one kind of object, by its shape file
-------------------------------------------------------------------------------
function M.setProtected(shape, on)
  if type(shape) ~= 'string' or shape == '' then return end
  settings.protectedShapes[shapeKey(shape)] = on ~= false and true or nil
  saveSettings()
end

function M.isProtected(shape)
  return type(shape) == 'string' and settings.protectedShapes[shapeKey(shape)] == true
end

DW.groups, DW.groupOf, DW.presets, DW.currentPreset = groups, function(id) return groupOf[id] or props end, presets, currentPreset
DW.strength, DW.isProtected, DW.shapeKey = strength, isProtected, shapeKey
end
