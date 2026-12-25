-- Goes through everything on the loaded level and lists what cannot be broken, and why.
-- Runs only when the player asks for it.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local min = math.min
local M = DW.api
local settings = DW.settings
local REPORT_PATH = 'settings/destructibleWorld_report.json'
local MOST_ITEMS = 200000

-- Scenery that the game does not build from separate objects
local others = { { 'TerrainBlock', 'the terrain' }, { 'GroundPlane', 'the ground plane' }, { 'MeshRoad', 'mesh roads' }, { 'DecalRoad', 'painted roads' },
  { 'ProceduralMesh', 'generated meshes' }, { 'River', 'rivers' }, { 'WaterPlane', 'water' }, { 'WaterBlock', 'water blocks' } }

local function count(list, key) list[key] = (list[key] or 0)+1 end

-- What decides about a whole kind of object, or nil when it can break
local function switchedOff(rec)
  if DW.isProtected(rec) then return 'protected by you' end
  if not settings[DW.groupOf(rec.cat.id).on] then return 'switched off' end
end

function M.checkLevel()
  if not DW.indexed then return end
  local result = { level = nil, objects = 0, breakable = 0, attached = 0, forest = 0, forestBreakable = 0, categories = {}, reasons = {}, notBreakable = {}, scenery = {} }
  pcall(function() result.level = getMissionFilename() end)
  local function refuse(shape, reason)
    count(result.reasons, reason)
    count(result.notBreakable, reason..': '..(shape ~= '' and shape or '(no shape file)'))
  end
  for _, obj in ipairs(DW.getStaticObjects()) do
    local id = DW.getObjId(obj)
    local rec, why = id and DW.known[id] or nil, nil
    if not rec then
      local ok, made, reason = pcall(DW.makeStaticRecord, obj)
      rec, why = nil, not ok and 'unreadable' or made and 'not scanned yet' or reason
      if not settings.affectStatics then why = 'switched off' end
    end
    if why ~= 'part of a mod' then
      result.objects = result.objects+1
      why = why or switchedOff(rec) or rec.unbreakable and 'the game refuses' or nil
      if why then refuse(DW.getFieldStr(obj, 'shapeName'), why)
      else
        count(result.categories, rec.cat.id)
        if rec.decor then result.attached = result.attached+1 else result.breakable = result.breakable+1 end
      end
    end
  end
  -- Items of one kind and size are alike, so one of each kind says enough.
  local ok, items = pcall(function() return DW.forestData:getItems() end)
  local kinds = {}
  for i = 1, ok and type(items) == 'table' and min(#items, MOST_ITEMS) or 0 do
    pcall(function()
      local data = items[i]:getData()
      local kind = kinds[data:getID()]
      if not kind then
        local rec = DW.makeForestRecord(items[i])
        kind = { shape = rec.shape or DW.getFieldStr(data, 'shapeFile'), id = rec.cat and rec.cat.id,
          why = not settings.affectForest and 'switched off' or rec.ignored and 'invisible or switched off' or switchedOff(rec) }
        kinds[data:getID()] = kind
      end
      result.forest = result.forest+1
      if kind.why then refuse(kind.shape, kind.why) else
        result.forestBreakable = result.forestBreakable+1
        count(result.categories, kind.id)
      end
    end)
  end
  for _, class in ipairs(others) do
    local found, list = pcall(getObjectsByClass, class[1])
    if found and type(list) == 'table' and #list > 0 then result.scenery[#result.scenery+1] = string.format('%s (%d)', class[2], #list) end
  end
  DW.levelReport = result
  if type(jsonWriteFile) == 'function' then result.saved = pcall(jsonWriteFile, REPORT_PATH, result, true) end
  DW.logf('I', 'Level check: %d of %d objects break, %d more fall with what carries them, %d of %d forest items break',
    result.breakable, result.objects, result.attached, result.forestBreakable, result.forest)
  for line, n in pairs(result.notBreakable) do DW.logf('I', 'Cannot break (%d) %s', n, line) end
  return result
end

DW.REPORT_PATH = REPORT_PATH
end
