-- Settings window (ImGui) and the entries of the radial menu.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local M = DW.api
local settings, warnOnce, cleanSetting, saveSettings = DW.settings, DW.warnOnce, DW.cleanSetting, DW.saveSettings
local getObjId, categoryLabel, fileName, speedText, money = DW.getObjId, DW.categoryLabel, DW.fileName, DW.speedText, DW.money

local saveIn -- seconds until changed settings are written; nil when there is nothing to write

-- Written shortly after the last change, so quitting with the window open loses nothing.
local function storeSettings(dt)
  if not saveIn then return end
  saveIn = saveIn-dt
  if saveIn <= 0 then saveIn = nil; saveSettings() end
end

-------------------------------------------------------------------------------
-- Widgets. One that is missing or fails is left out and the rest of the window
-- still works, so an update of the game cannot lock the player out of the settings.
-------------------------------------------------------------------------------
local im
local widgets = {} -- [name] = function, or false when it cannot be used

local function usable(name)
  local widget = widgets[name]
  if widget == nil then
    local ok, found = pcall(function() return im[name] end)
    widget = ok and found or false
    widgets[name] = widget
  end
  return widget
end

local function call(name, ...)
  local widget = usable(name)
  if not widget then return end
  local ok, result = pcall(widget, ...)
  if ok then return result end
  widgets[name] = false
  warnOnce('imgui'..name, 'Settings window: %s failed: %s', name, tostring(result))
end

-- The game passes these texts on as format strings, so a file name must not contain one.
local function text(s) call('Text', (s:gsub('%%', ''))) end
local function wrapped(s)
  if usable('TextWrapped') then call('TextWrapped', (s:gsub('%%', ''))) else text(s) end
end

local function hint(s)
  if not s or not (usable('IsItemHovered') and usable('BeginTooltip') and usable('EndTooltip')) then return end
  if not call('IsItemHovered') then return end
  local opened = call('BeginTooltip')
  -- Older versions return nothing here.
  if opened == false or not usable('BeginTooltip') then return end
  local width = usable('PushTextWrapPos') and usable('PopTextWrapPos') and call('GetFontSize')
  if width then call('PushTextWrapPos', width*24) end
  local wrapping = width and usable('PushTextWrapPos')
  text(s)
  if wrapping then call('PopTextWrapPos') end
  call('EndTooltip')
end

local pointers = {}
local function pointer(kind, key)
  local p = pointers[key]
  if not p then p = call(kind, settings[key]); pointers[key] = p end
  if p then p[0] = settings[key] end
  return p
end

local function checkbox(label, key, help)
  local p = pointer('BoolPtr', key)
  if p and call('Checkbox', label, p) then M.setSetting(key, p[0]) end
  hint(help)
end

local function store(key, value)
  value = cleanSetting(key, value)
  if value ~= nil then settings[key] = value; saveIn = .6 end
end

local function slider(label, key, lo, hi, format, help)
  local p = pointer('FloatPtr', key)
  if p and call('SliderFloat', label, p, lo, hi, format) then store(key, p[0]) end
  hint(help)
end

local function integer(label, key, lo, hi, help)
  local p = pointer('IntPtr', key)
  if p and call('SliderInt', label, p, lo, hi) then store(key, p[0]) end
  hint(help)
end

local function button(label, help)
  local pressed = call('Button', label)
  hint(help)
  return pressed
end

-- options: list of { id, label, hint }. Returns the id of a newly chosen one.
local function combo(label, current, options, help)
  local chosen
  if usable('EndCombo') and call('BeginCombo', label, current) then
    for _, option in ipairs(options) do
      if call('Selectable1', option.label, option.label == current) then chosen = option.id end
      hint(option.hint)
    end
    call('EndCombo')
  else
    hint(help)
  end
  return chosen
end

-------------------------------------------------------------------------------
-- Pages
-------------------------------------------------------------------------------
local function drawGeneral()
  local preset = DW.currentPreset()
  local chosen = combo('Preset', preset and preset.label or 'Custom', DW.presets,
    'A starting point for everything on this page and the Strength page. It shows Custom once you change something.')
  if chosen then M.applyPreset(chosen) end
  slider('Toughness', 'toughness', 0.1, 5, '%.2fx', 'How much force every object takes. 2x: twice as strong. Ctrl+click a slider to type a value.')
  slider('Heavy vehicle advantage', 'vehicleScaling', 0, 2, '%.2f',
    'How much harder trucks and tanks hit than their weight alone explains. 0: weight and speed only.')
  checkbox('Traffic and other vehicles break things too', 'affectAllVehicles', 'Off: only the vehicle you drive, with its trailer.')
  call('Separator')
  slider('Break sound volume (0 = off)', 'soundVolume', 0, 1, '%.2f')
  checkbox('Dust and splinter effects', 'particleEffects')
  slider('Amount of small pieces', 'debrisDetail', 0, 1, '%.2f', 'Splinters, chips and dust when something breaks. Lower it if breaking things costs you frames.')
  slider('Debris lifetime (s, 0 = forever)', 'debrisLifetime', 0, 600, '%.0f', 'How long broken pieces stay before they sink away.')
end

local function drawStrength()
  wrapped('Untick what should never break. The sliders count at once, also for objects that are already damaged.')
  for _, group in ipairs(DW.groups) do
    checkbox('##'..group.on, group.on, group.label..' can break')
    call('SameLine')
    local off = not settings[group.on] and usable('EndDisabled') and usable('BeginDisabled')
    if off then call('BeginDisabled'); off = usable('BeginDisabled') end
    slider(group.label, group.strength, 0.1, 5, '%.2fx', 'Strength of this kind of object, on top of Toughness.')
    if off then call('EndDisabled') end
  end
  if not settings.affectStatics or not settings.affectForest or not settings.affectStructures then
    wrapped('Some objects are also switched off under Objects on the Advanced page.')
  end
  if next(settings.categoryOverrides) then wrapped('The categoryOverrides in your settings file count as well.') end
end

local function drawRepair()
  slider('Nearby means within (m)', 'repairRadius', 5, 200, '%.0f', 'For the Repair nearby button and its key.')
  checkbox('Repair everything when I reset my vehicle', 'repairOnReset')
  checkbox('Repair by itself after a while', 'autoRepair', 'Broken objects come back once nobody is around to see it.')
  if settings.autoRepair then
    slider('Time after the crash (s)', 'autoRepairDelay', 5, 600, '%.0f')
    slider('Keep away from vehicles (m)', 'autoRepairDistance', 10, 300, '%.0f', 'Objects closer than this to any vehicle or to the camera wait.')
  end
  wrapped('A repaired object with a vehicle standing in it turns solid once the vehicle has left. '
    ..'Keys for these actions can be set under Options, Controls, Bindings, Gameplay.')
end

local function drawStatistics()
  local s = DW.session
  text(string.format('Broken so far: %d (%d by you)', s.total, s.byPlayer))
  for _, group in ipairs(DW.groups) do
    if s.groups[group.id] then text(string.format('    %s: %d', group.label, s.groups[group.id])) end
  end
  text('Estimated damage: '..money(s.cost))
  if s.hardest then
    text(string.format('Hardest hit: %s at %s', categoryLabel(s.hardest.id), speedText(s.hardest.speed)))
    text(string.format('Most objects in one crash: %d', s.biggest))
  end
  if button('Start counting again') then M.resetStatistics() end
  hint('Repairs do not change these numbers.')
end

local inspectModes = { { id = 'vehicle', label = 'In front of my vehicle' }, { id = 'camera', label = 'Middle of the camera view' } }
local inspectMode, inspected, inspectIn = inspectModes[1], nil, 0

local function drawInspector()
  local chosen = combo('Look at', inspectMode.label, inspectModes, 'Use the camera view with the free camera to point at anything.')
  for _, mode in ipairs(inspectModes) do if mode.id == chosen then inspectMode, inspectIn = mode, 0 end end
  -- A few times a second is plenty to read, and costs next to nothing.
  inspectIn = inspectIn-1
  if inspectIn <= 0 or inspected and inspected.rec and inspected.rec.broken then
    inspected, inspectIn = M.inspect(inspectMode.id), 12
  end
  local info = inspected
  if not info then
    text('Nothing to see here.')
  else
    DW.outline(info.rec)
    text(info.name)
    text('Taken for: '..info.kind)
    if info.strength then text(info.strength) end
    wrapped(info.verdict)
    if info.advice then wrapped(info.advice) end
    if info.breakable then
      if not info.protected and info.strength then
        if button('Demolish', 'Breaks it at once, however strong it is. There is a key for this under Options, Controls, Bindings, Gameplay.') then
          M.demolish(inspectMode.id); inspectIn = 0
        end
        call('SameLine')
      end
      if info.protected then
        if button('Let this kind break again') then M.setProtected(info.shape, false); inspectIn = 0 end
      elseif button('Never break this kind', 'Every object with this shape file stays whole, on all levels. Good for things the mod mistakes for something weak.') then
        M.setProtected(info.shape, true); inspectIn = 0
      end
    end
  end
  local last = DW.lastBroken
  if last then
    call('Separator')
    text('Last broken: '..fileName(last.shape)..' ('..categoryLabel(last.id)..')')
    if not M.isProtected(last.shape) then
      if button('Never break that kind again', 'Protects it from now on. Use Undo last crash or Repair world to bring it back.') then
        M.setProtected(last.shape, true); inspectIn = 0
      end
    else
      text('That kind is protected now.')
    end
  end
  if next(settings.protectedShapes) then
    local count = 0
    for _ in pairs(settings.protectedShapes) do count = count+1 end
    call('Separator')
    text(string.format('Protected kinds of objects: %d', count))
    if button('Remove all protection') then M.setSetting('protectedShapes', {}); inspectIn = 0 end
  end
end

local function drawAdvanced()
  text('Objects')
  checkbox('Static objects (signs, fences, poles, buildings)', 'affectStatics', 'Changing this repairs the world and scans it again.')
  checkbox('Walls & buildings', 'affectStructures', 'Changing this repairs the world and scans it again. The Strength page can switch them off without that.')
  checkbox('Forest trees & bushes', 'affectForest', 'Everything placed with the forest tool, which is most trees on the official maps.')
  call('Separator')
  checkbox('Damage accumulates from weak hits', 'damageAccumulation', 'Several weak hits together can break something.')
  slider('Ignore hits slower than (m/s)', 'minImpactSpeed', 0, 10, '%.1f')
  integer('Most pieces at once', 'maxDebris', 0, 600, 'Small and distant pieces go first when there are more.')
  checkbox('On-screen messages', 'notifyCollapses', 'Collapsed buildings, big crashes and unfinished repairs.')
  checkbox('Debug draw', 'debugDraw', 'Outlines the objects around vehicles with their category and remaining strength.')
  call('Separator')
  text(string.format('Breakable static objects: %d', DW.staticCount))
  text(string.format('Forest: %s', DW.forestData and (DW.forestMode or 'ready') or 'none found'))
  local report = DW.levelReport
  if button('Check this level', 'Counts what can break on this level, and lists everything that cannot, with the reason, in '..DW.REPORT_PATH..' in your user folder.') then
    report = M.checkLevel()
  end
  if report then
    text(string.format('Objects that break: %d of %d', report.breakable, report.objects))
    if report.attached > 0 then text(string.format('    %d more fall with what carries them', report.attached)) end
    text(string.format('Forest items that break: %d of %d', report.forestBreakable, report.forest))
    for reason, n in pairs(report.reasons) do text(string.format('    Not breakable, %s: %d', reason, n)) end
    if report.scenery[1] then wrapped('Not made of objects, so it stays: '..table.concat(report.scenery, ', ')..'.') end
  end
  if button('Re-scan level', 'Repairs everything and looks for breakable objects again.') then M.reindex() end
  call('SameLine')
  if button('Reset settings', 'Back to the defaults. Protected objects stay protected.') then M.resetSettings() end
end

local pages = { { 'General', drawGeneral }, { 'Strength', drawStrength }, { 'Repair', drawRepair },
  { 'Statistics', drawStatistics }, { 'Inspect', drawInspector }, { 'Advanced', drawAdvanced } }

local function drawPage(page)
  local ok, err = pcall(page[2])
  if not ok then warnOnce('page'..page[1], 'Settings window, page %s: %s', page[1], tostring(err)) end
end

local function drawStatus()
  checkbox('Enabled', 'enabled', 'Off: nothing breaks. What is broken stays broken until you repair it.')
  if button('Undo last crash', 'Brings back everything you broke in your last crash. Press again to go further back.') then M.undoLastBreak() end
  call('SameLine')
  if button('Repair nearby', 'Restores what is broken around you. The distance is on the Repair page.') then M.repairNearby() end
  call('SameLine')
  if button('Repair world', 'Restores every broken or damaged object.') then M.resetWorld() end
  text(string.format('Broken: %d   Damaged: %d   Pieces: %d', DW.stats.broken, DW.stats.damaged, #DW.debrisList))
  if #DW.repairList > 0 then text(string.format('Repaired, waiting for a vehicle to move away: %d', #DW.repairList)) end
  local ok, vehicle = pcall(function() return be:getPlayerVehicle(0) end)
  local vs = ok and vehicle and DW.vehStates[getObjId(vehicle)]
  if vs then text(string.format('Your vehicle: %.0f kg, impact power %.2fx', vs.mass, vs.factor)) end
end

local function drawBody()
  drawStatus()
  local width = usable('PushItemWidth') and usable('PopItemWidth')
  if width then call('PushItemWidth', 200); width = usable('PushItemWidth') end
  local tabs = usable('BeginTabItem') and usable('EndTabItem') and usable('EndTabBar') and usable('BeginTabBar')
  if tabs then
    local open = call('BeginTabBar', 'destructibleWorldPages')
    tabs = usable('BeginTabBar')
    if open then
      for _, page in ipairs(pages) do
        if call('BeginTabItem', page[1]) then
          drawPage(page)
          call('EndTabItem')
        end
      end
      call('EndTabBar')
    end
  end
  if not tabs then
    for _, page in ipairs(pages) do
      local open = call('CollapsingHeader1', page[1])
      -- Without headers either, show everything below each other.
      if open or not usable('CollapsingHeader1') then drawPage(page) end
    end
  end
  if width then call('PopItemWidth') end
end

local windowOpen
local function drawWindow()
  if not DW.showWindow then return end
  im = ui_imgui
  if not im then return end
  local ok, err = pcall(function()
    windowOpen = windowOpen or im.BoolPtr(true)
    windowOpen[0] = true
    local opened
    local flags = usable('WindowFlags_AlwaysAutoResize')
    if flags then opened = im.Begin('Destructible World', windowOpen, flags) else opened = im.Begin('Destructible World', windowOpen) end
    -- End must follow Begin even if a widget fails, or ImGui breaks for every other window.
    local okBody, failure = pcall(function() if opened then drawBody() end end)
    im.End()
    if not okBody then error(failure, 0) end
  end)
  if not ok then warnOnce('imgui', 'Settings window error: %s', tostring(err)); DW.showWindow = false end
  if windowOpen and not windowOpen[0] then DW.showWindow = false end
  if not DW.showWindow then inspected = nil; DW.outline(nil) end
end

function M.toggleWindow()
  DW.showWindow = not DW.showWindow
  -- Give a widget that failed another chance.
  widgets, inspected, inspectIn = {}, nil, 0
end

-------------------------------------------------------------------------------
-- Radial menu, for players with a controller
-------------------------------------------------------------------------------
function M.onRegisterQuickAccessMenus()
  if not (core_quickAccess and core_quickAccess.addEntry) then return end
  local ok, err = pcall(function()
    local menu = '/root/destructibleWorld/'
    local function add(level, title, id, icon, action)
      local item = { level = level, title = title, uniqueID = 'destructibleWorld:'..id, icon = icon, enabled = DW.available }
      if type(action) == 'string' then item['goto'] = action else item.onSelect = function() action() return { 'hide' } end end
      core_quickAccess.addEntry(item)
    end
    add('/root/playerVehicle/', 'Breakable world', 'menu', 'settings', menu)
    add(menu, 'Demolish what I look at', 'demolish', 'play', M.demolish)
    add(menu, 'Undo last crash', 'undo', 'play', M.undoLastBreak)
    add(menu, 'Repair nearby', 'nearby', 'play', M.repairNearby)
    add(menu, 'Repair world', 'repair', 'play', M.resetWorld)
    add(menu, 'Settings window', 'window', 'settings', M.toggleWindow)
  end)
  if not ok then warnOnce('radial', 'Could not add to the radial menu: %s', tostring(err)) end
end

-------------------------------------------------------------------------------
-- Page in the shared Mod Menu (sharedModMenu.lua)
-------------------------------------------------------------------------------
local function menuPage()
  local preset = DW.currentPreset()
  local presets = {}
  for i, p in ipairs(DW.presets) do presets[i] = { p.id, p.label } end
  if not preset then presets[#presets+1] = { 'custom', 'Custom' } end
  local function toggle(key, label, help)
    return { id = key, label = label, toggle = settings[key], hint = help, onSet = function(_, on) M.setSetting(key, on) end }
  end
  return {
    toggle('enabled', 'Things can break'),
    { id = 'preset', label = 'How tough', options = presets, current = preset and preset.id or 'custom',
      hint = preset and preset.hint, onSet = function(_, id) M.applyPreset(id) end },
    { id = 'demolish', label = 'Demolish what I look at', hint = 'Breaks it, however strong it is', onSelect = function() M.demolish() end },
    { id = 'undo', label = 'Undo last crash', hint = 'Press again to go further back', onSelect = function() M.undoLastBreak() end },
    { id = 'nearby', label = 'Repair nearby', hint = string.format('Within %.0f m of you', settings.repairRadius), onSelect = function() M.repairNearby() end },
    { id = 'repair', label = 'Repair world', onSelect = function() M.resetWorld() end },
    toggle('autoRepair', 'Repair by itself', 'After a while, once nobody is near'),
    toggle('repairOnReset', 'Repair on vehicle reset'),
    toggle('affectAllVehicles', 'Traffic breaks things too'),
    { id = 'debris', label = 'Small pieces', number = settings.debrisDetail*100, min = 0, max = 100, step = 10, format = '%.0f%%',
      hint = 'Fewer if breaking things costs you frames', onSet = function(_, value) store('debrisDetail', value/100) end },
    { id = 'volume', label = 'Break sounds', number = settings.soundVolume*100, min = 0, max = 100, step = 10, format = '%.0f%%',
      onSet = function(_, value) store('soundVolume', value/100) end },
    { id = 'window', label = 'All settings', hint = 'Opens the window, for a mouse', closeAfterSelect = true,
      onSelect = function() if not DW.showWindow then M.toggleWindow() end end },
  }
end

function M.onSharedModMenuItems(items)
  if not DW.available then return end
  items[#items+1] = { id = 'destructibleWorld', order = 40, label = 'Breakable world', title = 'Destructible World',
    value = settings.enabled and string.format('%d broken >', DW.stats.broken) or 'Off >',
    hint = 'Demolish, undo, repair and settings', page = menuPage }
end

DW.storeSettings, DW.drawWindow = storeSettings, drawWindow
end
