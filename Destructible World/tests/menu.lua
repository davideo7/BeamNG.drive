-- The page in the shared Mod Menu. Run from the Destructible World folder with luajit tests/menu.lua.
local S = dofile('tests/sim.lua')
function jsonReadFile() end
function jsonWriteFile() return true end
local mod = S.load(arg[1])
S.reset()
local function rows()
  local items = {}
  mod.onSharedModMenuItems(items, 0)
  assert(#items == 1 and items[1].label and items[1].value)
  local byId = {}
  for _, row in ipairs(items[1].page(0)) do assert(row.id and row.label and not byId[row.id]); byId[row.id] = row end
  return byId
end
for id, row in pairs(rows()) do
  if row.toggle ~= nil then
    local was = row.toggle
    assert(type(was) == 'boolean', id)
    row.onSet(0, not was); assert(rows()[id].toggle == not was, id)
    rows()[id].onSet(0, was); assert(rows()[id].toggle == was, id)
  end
end
rows().preset.onSet(0, 'tough'); assert(mod.getPreset() == 'tough' and rows().preset.current == 'tough')
rows().debris.onSet(0, 50); assert(math.abs(mod.getSettings().debrisDetail-.5) < 1e-9 and rows().debris.number == 50)
mod.setSetting('toughness', 1.234); assert(rows().preset.current == 'custom')
for _, id in ipairs({ 'demolish', 'undo', 'nearby', 'repair' }) do rows()[id].onSelect(0) end
print('Mod Menu page checks passed.')
