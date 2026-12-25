-- The shared Mod Menu with the real pages of the small mods: luajit Tools/tests/menu.lua
local S = dofile((arg[0]:gsub('[^/\\]*$', ''))..'stubs.lua')
local check, near = S.check, S.near
S.vehicle(1); S.vehicle(2)
S.seats[0], S.seats[1] = 1, 2
local menu = S.load('sharedModMenu', 'Tools/shared/lua/ge/extensions/sharedModMenu.lua')
local speed = S.load('speedMultiplier', 'Speed Multiplier/mod/lua/ge/extensions/speedMultiplier.lua')
local size = S.load('vehicleSize', 'Vehicle Size/mod/lua/ge/extensions/vehicleSize.lua')
local trunk = S.load('fillableTrunk', 'Fillable Trunk/mod/lua/ge/extensions/fillableTrunk.lua')

local function press(dir, player) menu.onNav(player or 0, dir, 1); menu.onNav(player or 0, dir, 0) end
local function open(player) menu.onOpenButton(player or 0, 1); S.run(.6); menu.onOpenButton(player or 0, 0) end

-- a tap does nothing, a hold opens it for that player only
menu.onOpenButton(0, 1); S.run(.2); menu.onOpenButton(0, 0); S.run(.5)
check(not menu.isOpen(0), 'a tap must not open it')
open()
check(menu.isOpen(0) and not menu.isOpen(1) and S.nav == 'SharedModMenuNav')
check(S.maps.SharedModMenuTriggerActionMap.depth == 1 and S.maps.SharedModMenuTriggerActionMap.trapHandledEvents == false)
local text = S.frame()
check(text:find('> Speed') and text:find('Teleport to Player 2') and text:find('  Trunk'), text)

-- quick change on the first page
press('right'); near(speed.getPlayerMultiplier(0), 1.5, 'speed')
press('left'); press('left'); near(speed.getPlayerMultiplier(0), 1, 'speed never drops below stock')
menu.onNav(0, 'right', 1); S.run(1); menu.onNav(0, 'right', 0)
check(speed.getPlayerMultiplier(0) >= 3, 'holding repeats')
S.run(.5)
local held = speed.getPlayerMultiplier(0)
S.run(1); near(speed.getPlayerMultiplier(0), held, 'stops when let go')

-- a page of its own, back, and the row is still selected
press('select'); text = S.frame()
check(text:find('SPEED MULTIPLIER') and text:find('Stronger brakes') and text:find('B: back'), text)
press('down'); press('right'); check(speed.getOptions(0).mode == 'hold')
press('down'); press('right'); near(speed.getOptions(0).topSpeed, 50, 'speed limit')
press('down'); press('select'); check(speed.getOptions(0).brakes == false)
press('back'); check(menu.isOpen(0) and S.frame():find('> Speed'))
press('back'); check(not menu.isOpen(0) and S.nav == nil)
check(speed.getPlayerMultiplier(1) == 1, 'the other player is not touched')

-- holding down closes, and the same press does not open it again
open(); menu.onNav(0, 'down', 1); S.run(.7); check(not menu.isOpen(0)); S.run(1); check(not menu.isOpen(0)); menu.onNav(0, 'down', 0)
menu.onOpenButton(0, 0)
open(1); check(menu.isOpen(1)); S.run(13); check(not menu.isOpen(1), 'closes by itself')

-- teleport closes the menu
open(); for _ = 1, 10 do if S.frame():find('> Teleport') then break end press('down') end
press('select'); check(S.teleports[1] == 1 and not menu.isOpen(0))

-- long pages scroll
S.loaded[#S.loaded+1] = {onSharedModMenuItems = function(items)
  items[#items+1] = {id = 'long', order = 1, label = 'Long', page = function()
    local rows = {} for i = 1, 30 do rows[i] = {id = i, label = 'Row '..i, onSelect = function() end} end return rows end}
  items[#items+1] = {id = 'broken', order = 2, label = 'Off', disabled = 'Not now', onSelect = function() error('must not run') end}
end}
open(); for _ = 1, 10 do if S.frame():find('> Long') then break end press('down') end
press('select'); press('up'); text = S.frame()
check(text:find('> Row 30') and text:find('Row 22') and not text:find('Row 21\n'), text)
press('back'); press('down'); press('select'); check(menu.isOpen(0) and S.frame():find('Not now'))
press('back')
table.remove(S.loaded)

-- the window: every widget can be used, and nothing is asked for that this ImGui does not have
menu.toggleWindow(); text = S.frame()
check(text:find('%[Mod Menu%]') and text:find('Speed Multiplier##tab') and text:find('Fillable Trunk##tab') and text:find('Players'), text)
S.click, S.slide = 'Speed##', 4.2; S.frame(); near(speed.getPlayerMultiplier(0), 4.2, 'window slider')
S.click = 'High-speed grip'; S.frame(); check(speed.getOptions(0).grip == false)
S.openCombo, S.click = 'Load##', 'Gold bars'; S.frame(); S.openCombo = nil
check(trunk.getPlayerCargo(0).material == 'goldBars')
S.click, S.slide = 'How full##', 60; S.frame(); near(trunk.getPlayerCargo(0).fill, .6, 'fill')
S.click = 'New vehicles too'; S.frame(); check(S.files['settings/vehicleSize.json'].players['0'].keep == true)

-- a widget that fails is left out, the window stays usable
local real = S.im.Checkbox
S.im.Checkbox = function() error('changed') end
menu.toggleWindow(); menu.toggleWindow()
text = S.frame(); check(menu.isWindowOpen() and text:find('How full'))
check(S.logs[#S.logs]:find('Checkbox')); S.logs = {}
S.frame(); check(#S.logs == 0, 'reported once')
S.im.Checkbox = real
menu.toggleWindow(); check(not S.frame():find('%[Mod Menu%]'))

-- panels for other mods
S.loaded[#S.loaded+1] = {onUpdate = function() menu.drawLines('Info', 0, .5, 0, {{'Tornado 50%', 'red'}, {bar = .5}}) end}
check(S.frame():find('Tornado 50%%%%'), 'percent signs are escaped')

-- the first level says how to open it, once
S.messages = {}
extensions.hook('onClientPostStartMission'); S.run(7); check(#S.messages == 1)
extensions.hook('onClientPostStartMission'); S.run(7); check(#S.messages == 1)
menu.onExtensionUnloaded(); check(S.nav == nil and S.maps.SharedModMenuTriggerActionMap.depth == 0)
S.done('Mod Menu')
