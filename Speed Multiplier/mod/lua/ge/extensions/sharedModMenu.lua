-- Shared Mod Menu: one menu for all of these mods.
--
-- Every mod that uses it ships an identical copy of this file (and its action and inputmap files), so it works with
-- any one of those mods installed, or all of them. The original is in Tools/shared; Tools/build.py copies it.
--
-- Two ways to use it:
--   * On a controller, each player has their own menu, drawn only in that player's part of the screen.
--       Hold D-pad Down     open the menu (a tap keeps D-pad Down's normal job)
--       D-pad Up / Down     choose a row
--       D-pad Left / Right  change the row's value (hold to repeat)
--       A / Cross           open the row's page, or run it
--       B / Circle          back; hold D-pad Down to close from anywhere
--     While a player's menu is open, that player's D-pad and A / B only drive the menu.
--   * With keyboard and mouse, Alt+Shift+M opens the same settings in a window (Player 1).
--
-- Adding rows from another GE extension:
--   function M.onSharedModMenuItems(items, player)
--     table.insert(items, {
--       id = "myMod", order = 30, label = "My mod", hint = "shown while selected",
--       -- one of these decides what the row is:
--       toggle = true,                    onSet = function(player, on) end,
--       number = 2, min = 1, max = 10, step = 0.5, format = "%.1fx",   onSet = function(player, value) end,
--       options = {{"a", "First"}, {"b", "Second"}}, current = "a",    onSet = function(player, id) end,
--       onSelect = function(player) end,  -- an action
--       page = function(player) return {...rows...} end,               -- a page of its own
--       -- optional: replace what is worked out from the fields above
--       value = "2.0x", fraction = 0.5, repeatable = true, onLeft = function(player) end, onRight = function(player) end,
--       closeAfterSelect = false, disabled = "why it cannot be used now",
--     })
--   end

local M = {}
M.dependencies = {"ui_imgui"}
M.version = 2

local floor, min, max = math.floor, math.min, math.max

local HOLD_TIME = 0.5         -- s, hold D-pad Down this long to open (or, while open, to close)
local HOLD_HINT_DELAY = 0.12  -- s, the "keep holding" bar only shows after this, so taps do not flash it
local AUTO_CLOSE = 12         -- s without input before a menu closes itself
local REPEAT_DELAY = 0.4      -- s before a held Left / Right starts repeating
local REPEAT_RATE = 0.12      -- s between repeats
local MESSAGE_TIME = 2.5      -- s a short message (like "Teleported") stays up
local REFRESH = 0.15          -- s the rows are kept before the mods are asked again
local MAX_ROWS = 9            -- rows shown at once; longer pages scroll
local SEEN_FILE = "settings/sharedModMenu.json"

local MASK_OWNER = "sharedModMenu"
local TRIGGER_MAP = "SharedModMenuTrigger" -- always active, lets presses through to the normal controls
local NAV_MAP = "SharedModMenuNav"         -- active only for players whose menu is open, swallows their buttons

local menus = {}   -- [player] = state
local toasts = {}  -- [player] = {text, time}: shown even when the menu is closed
local clock = 0
local triggerMapReady = false
local navMapPushed = false
local windowShown = false
local introTimer = nil

local layoutsOk, splitScreenLayouts = pcall(require, "ge/extensions/render/splitScreenLayouts")
if not layoutsOk then splitScreenLayouts = nil end

----------------------------------------------------------------------------------------------------------------------
-- players
----------------------------------------------------------------------------------------------------------------------

local function sanitizePlayer(player)
  player = floor(tonumber(player) or 0)
  if player < 0 or player > 31 then return 0 end
  return player
end

local function activePlayers()
  local list = {}
  local multiseat = rawget(_G, "core_multiseat")
  if multiseat and multiseat.getPlayers then pcall(multiseat.getPlayers, list) end
  local seen = {}
  for _, p in ipairs(list) do seen[p] = true end
  if not seen[0] then table.insert(list, 0) end
  table.sort(list)
  return list
end

local function playerVehicleId(player)
  local ok, vid = pcall(function() return be:getPlayerVehicleID(player) end)
  if ok and vid and vid >= 0 then return vid end
  return nil
end

local function showMessage(player, text)
  toasts[sanitizePlayer(player)] = {text = tostring(text), time = MESSAGE_TIME}
end

----------------------------------------------------------------------------------------------------------------------
-- rows
----------------------------------------------------------------------------------------------------------------------

local function optionIndex(item)
  for i, option in ipairs(item.options) do
    if option[1] == item.current then return i end
  end
  return 1
end

-- The next value of a number row, on the grid of its step: 2.3 goes to 2.5 or 2.0, not to 2.8.
local function stepped(item, direction)
  local step = item.step or 1
  local from = (item.number - item.min) / step
  from = direction > 0 and floor(from + 1e-6) or -floor(-from + 1e-6)
  return max(item.min, min(item.max, item.min + (from + direction) * step))
end

-- Works out the value text and what Left / Right / A do from the kind of row.
local function complete(item)
  local set = item.onSet
  if item.toggle ~= nil then
    local on = item.toggle
    item.value = item.value or (on and "On" or "Off")
    if set then
      item.onLeft = item.onLeft or function(p) return set(p, not on) end
      item.onRight = item.onRight or item.onLeft
      item.onSelect = item.onSelect or item.onLeft
    end
  elseif item.options then
    local index, count = optionIndex(item), #item.options
    item.value = item.value or ("< " .. tostring(item.options[index] and item.options[index][2] or "-") .. " >")
    if set and count > 0 then
      item.onLeft = item.onLeft or function(p) return set(p, item.options[(index - 2) % count + 1][1]) end
      item.onRight = item.onRight or function(p) return set(p, item.options[index % count + 1][1]) end
      item.onSelect = item.onSelect or item.onRight
    end
  elseif item.number then
    item.value = item.value or ("< " .. string.format(item.format or "%g", item.number) .. " >")
    item.fraction = item.fraction or (item.max > item.min and (item.number - item.min) / (item.max - item.min) or 0)
    if item.repeatable == nil then item.repeatable = true end
    if set then
      item.onLeft = item.onLeft or function(p) return set(p, stepped(item, -1)) end
      item.onRight = item.onRight or function(p) return set(p, stepped(item, 1)) end
    end
  end
  if item.value == nil and (item.page or item.onSelect or item.onRight) then item.value = ">" end
  return item
end

local function byOrder(a, b)
  local oa, ob = tonumber(a.order) or 50, tonumber(b.order) or 50
  if oa ~= ob then return oa < ob end
  return tostring(a.id) < tostring(b.id)
end

local function rootItems(player)
  local items = {}
  extensions.hook("onSharedModMenuItems", items, player)
  table.sort(items, byOrder)
  for _, item in ipairs(items) do complete(item) end
  return items
end

-- Rows of a page keep the order they are listed in.
local function pageItems(player, item)
  local ok, items = pcall(item.page, player)
  if not ok or type(items) ~= "table" then
    log("E", "sharedModMenu", "Menu page '" .. tostring(item.id) .. "' failed: " .. tostring(items))
    return {}
  end
  for _, row in ipairs(items) do complete(row) end
  return items
end

local function findItem(items, id)
  for i, item in ipairs(items) do if item.id == id then return item, i end end
end

----------------------------------------------------------------------------------------------------------------------
-- teleport rows (built in)
----------------------------------------------------------------------------------------------------------------------

local function halfLength(veh)
  local ok, he = pcall(function() return veh:getSpawnWorldOOBB():getHalfExtents() end)
  if ok and he and he.x then return max(he.x, he.y) end
  return 2.5
end

-- puts the player's vehicle just behind the target player's vehicle, facing the same way
local function teleportToPlayer(player, target)
  local fromId, toId = playerVehicleId(player), playerVehicleId(target)
  local fromVeh, toVeh = fromId and getObjectByID(fromId), toId and getObjectByID(toId)
  if not fromVeh or not toVeh then
    showMessage(player, "Player " .. (target + 1) .. " has no vehicle")
    return false
  end
  if fromId == toId then return false end
  local dir = vec3(toVeh:getDirectionVector())
  local up = vec3(toVeh:getDirectionVectorUp())
  if dir:length() < 1e-6 then dir = vec3(0, 1, 0) end
  if up:length() < 1e-6 then up = vec3(0, 0, 1) end
  dir:normalize()
  local gap = halfLength(toVeh) + halfLength(fromVeh) + 2
  local pos = vec3(toVeh:getPosition()) - dir * gap
  local spawnApi = rawget(_G, "spawn")
  if not spawnApi or not spawnApi.safeTeleport then return false end
  local ok, err = pcall(spawnApi.safeTeleport, fromVeh, pos, quatFromDir(dir, up), nil, nil, false, true)
  if not ok then
    log("E", "sharedModMenu", "Teleport failed: " .. tostring(err))
    showMessage(player, "Teleport failed")
    return false
  end
  showMessage(player, "Teleported to Player " .. (target + 1))
  return true
end

local function onSharedModMenuItems(items, player)
  local myVehicle = playerVehicleId(player)
  for _, other in ipairs(activePlayers()) do
    local otherVehicle = playerVehicleId(other)
    if other ~= player and otherVehicle and otherVehicle ~= myVehicle then
      local target = other
      table.insert(items, {
        id = "teleport" .. target,
        order = 90 + target * 0.01,
        label = "Teleport to Player " .. (target + 1),
        hint = "Right or A: go there",
        closeAfterSelect = true,
        onRight = function(p) return teleportToPlayer(p, target) end,
      })
    end
  end
end

----------------------------------------------------------------------------------------------------------------------
-- input: action maps
----------------------------------------------------------------------------------------------------------------------

local function findActionMap(name)
  return scenetree.findObject(name .. "ActionMap")
end

-- the trigger map is pushed for everyone and lets presses through, so a tap on D-pad Down keeps its normal job
local function ensureTriggerMap()
  if triggerMapReady then return end
  local am = findActionMap(TRIGGER_MAP)
  if not am then return end -- the input system creates it once it has read our actions; try again next frame
  am.trapHandledEvents = false
  am:pop() -- in case it is still pushed from before a Lua reload
  am:push()
  triggerMapReady = true
end

local function updateNavMap()
  local filter = rawget(_G, "core_input_actionFilter")
  local mask = 0
  for p, m in pairs(menus) do
    if m.open then mask = bit.bor(mask, bit.lshift(1, p)) end
  end
  if mask ~= 0 then
    if filter then filter.setActionMapPlayerMask(MASK_OWNER, NAV_MAP, mask) end
    if not navMapPushed then
      navMapPushed = pushActionMap(NAV_MAP) ~= false
    end
  else
    if navMapPushed then
      popActionMap(NAV_MAP)
      navMapPushed = false
    end
    if filter then filter.clearActionMapPlayerMask(MASK_OWNER, NAV_MAP) end
  end
end

----------------------------------------------------------------------------------------------------------------------
-- menu state
----------------------------------------------------------------------------------------------------------------------

local function menuState(player)
  local m = menus[player]
  if not m then
    -- path: ids of the pages that are open; selected[depth]: id of the chosen row on each of them
    m = {open = false, held = false, heldTime = 0, ignoreUntilRelease = false, idle = 0, path = {}, selected = {},
         index = 1, repeatDir = nil, repeatTimer = 0, downHeld = false, downHeldTime = 0}
    menus[player] = m
  end
  return m
end

local function invalidate(m) m.items = nil end

-- rows of the open page, and the titles of the pages that lead there
local function currentItems(player, m)
  if m.items and clock < m.itemsUntil then return m.items, m.title end
  local items, title = rootItems(player), nil
  for depth = 1, #m.path do
    local parent = findItem(items, m.path[depth])
    if not parent or not parent.page then -- the row went away: stay on the last page that is still there
      for i = #m.path, depth, -1 do m.path[i], m.selected[i + 1] = nil, nil end
      break
    end
    title = parent.title or parent.label
    items = pageItems(player, parent)
  end
  m.items, m.title, m.itemsUntil = items, title, clock + REFRESH
  return items, title
end

-- finds the selected item, keeping the selection on the same row id when rows come and go
local function selectedItem(m, items)
  if #items == 0 then return nil end
  local depth = #m.path + 1
  local item, index = findItem(items, m.selected[depth])
  if not item then
    index = max(1, min(#items, m.index or 1))
    item = items[index]
    m.selected[depth] = item.id
  end
  m.index = index
  return item, index
end

local function moveSelection(player, m, delta)
  local items = currentItems(player, m)
  if #items == 0 then return end
  local _, index = selectedItem(m, items)
  index = (index - 1 + delta) % #items + 1
  m.index, m.selected[#m.path + 1] = index, items[index].id
end

local function openMenu(player)
  local m = menuState(sanitizePlayer(player))
  m.open, m.held, m.heldTime, m.idle, m.repeatDir = true, false, 0, 0, nil
  m.downHeld, m.downHeldTime = false, 0
  m.path = {}
  for i = #m.selected, 2, -1 do m.selected[i] = nil end -- the row chosen last time is still selected
  invalidate(m)
  updateNavMap()
end

local function closeMenu(player)
  local m = menus[sanitizePlayer(player)]
  if not m or not m.open then return end
  m.open, m.repeatDir, m.downHeld = false, nil, false
  invalidate(m)
  updateNavMap()
end

local function closeAllMenus()
  for _, m in pairs(menus) do
    m.open, m.held, m.repeatDir, m.downHeld = false, false, nil, false
    invalidate(m)
  end
  updateNavMap()
end

local function isOpen(player)
  local m = menus[sanitizePlayer(player)]
  return m ~= nil and m.open
end

local function back(player, m)
  local depth = #m.path
  if depth == 0 then return closeMenu(player) end
  m.path[depth], m.selected[depth + 1] = nil, nil
  invalidate(m)
end

local function run(item, action, player)
  if item.disabled then return false end
  local fn = item[action] or action == "onSelect" and item.onRight
  if type(fn) ~= "function" then return false end
  local ok, result = pcall(fn, player)
  if not ok then
    log("E", "sharedModMenu", "Menu row '" .. tostring(item.id) .. "' failed: " .. tostring(result))
    return false
  end
  return true, result
end

local function runItem(player, m, action)
  local item = selectedItem(m, currentItems(player, m))
  if not item then return end
  -- A opens the page of a row that has one. So does Right, unless Right changes a value.
  if item.page and (action == "onSelect" or action == "onRight" and not item.onRight) then
    if item.disabled then return end
    m.path[#m.path + 1] = item.id
    m.index = 1
    invalidate(m)
    return
  end
  -- An action runs with A or Right, never with Left.
  local done, result = run(item, action, player)
  invalidate(m)
  if done and item.closeAfterSelect and action ~= "onLeft" and result ~= false then closeMenu(player) end
  return done and item or nil
end

-- bound to D-pad Down in the trigger map (VALUE is 1 on press, 0 on release)
local function onOpenButton(player, value)
  player = sanitizePlayer(player)
  local m = menuState(player)
  if (tonumber(value) or 0) >= 0.5 then
    if m.open or m.held or m.ignoreUntilRelease then return end
    m.held, m.heldTime = true, 0
  else
    m.held, m.heldTime, m.ignoreUntilRelease = false, 0, false
  end
end

-- bound in the nav map, which is only active for players whose menu is open
local function onNav(player, direction, value)
  player = sanitizePlayer(player)
  local m = menus[player]
  if not m or not m.open then return end
  local pressed = (tonumber(value) or 0) >= 0.5
  m.idle = 0
  if direction == "up" then
    if pressed then moveSelection(player, m, -1) end
  elseif direction == "down" then
    if pressed then
      moveSelection(player, m, 1)
      m.downHeld, m.downHeldTime = true, 0
    else
      m.downHeld = false
    end
  elseif direction == "left" or direction == "right" then
    local dir = direction == "right" and 1 or -1
    if pressed then
      local item = runItem(player, m, dir > 0 and "onRight" or "onLeft")
      if item and item.repeatable and m.open then
        m.repeatDir, m.repeatTimer = dir, REPEAT_DELAY
      end
    elseif m.repeatDir == dir then
      m.repeatDir = nil
    end
  elseif direction == "select" then
    if pressed then runItem(player, m, "onSelect") end
  elseif direction == "back" then
    if pressed then back(player, m) end
  end
end

----------------------------------------------------------------------------------------------------------------------
-- drawing (Dear ImGui, the same overlay the game uses for its split-screen player markers)
----------------------------------------------------------------------------------------------------------------------

local im, style

local function imgui()
  im = im or rawget(_G, "ui_imgui")
  if im and not style then
    style = {
      flags = bit.bor(im.WindowFlags_NoTitleBar, im.WindowFlags_NoResize, im.WindowFlags_NoMove,
        im.WindowFlags_NoScrollbar, im.WindowFlags_NoScrollWithMouse, im.WindowFlags_NoInputs,
        im.WindowFlags_NoSavedSettings, im.WindowFlags_NoFocusOnAppearing, im.WindowFlags_NoNav,
        im.WindowFlags_NoDocking, im.WindowFlags_AlwaysAutoResize),
      orange = im.ImVec4(1.0, 0.54, 0.12, 1.0), white = im.ImVec4(0.95, 0.96, 0.97, 1.0),
      muted = im.ImVec4(0.67, 0.70, 0.75, 1.0), red = im.ImVec4(1.0, 0.36, 0.30, 1.0), green = im.ImVec4(0.45, 0.85, 0.50, 1.0),
      back = im.ImVec4(0.07, 0.08, 0.10, 0.92), bar = im.ImVec4(0.23, 0.25, 0.30, 1.0), edge = im.ImVec4(1.0, 0.54, 0.12, 0.85),
      quiet = im.ImVec4(0.07, 0.08, 0.10, 0.66), noEdge = im.ImVec4(1, 1, 1, 0.10),
    }
  end
  return im
end

local function canvasSize()
  local canvas = scenetree.findObject("Canvas")
  if canvas and canvas.getWindowClientSizeXY then
    local w, h = canvas:getWindowClientSizeXY()
    if w and h and w >= 2 and h >= 2 then return w, h, canvas end
  end
  local ok, vm = pcall(function() return GFXDevice.getVideoMode() end)
  if ok and vm then return vm.width, vm.height, canvas end
  return 1280, 720, canvas
end

-- the part of the window (in pixels) that shows this player's view
local function playerViewRect(player, w, h)
  local splitScreen = rawget(_G, "render_splitScreen")
  if splitScreen and splitScreen.getCurrentConfiguration and splitScreen.getPlayers then
    local ok, enabled, _, layoutId = pcall(splitScreen.getCurrentConfiguration)
    if ok and enabled then
      local players = splitScreen.getPlayers({})
      local index
      for i, p in ipairs(players) do
        if p == player then index = i end
      end
      if index then
        local shared = splitScreen.isSharedView and splitScreen.isSharedView()
        if shared or layoutId == "shared" or not splitScreenLayouts then
          -- everyone shares one view: give each player a column
          local n = #players
          return floor((index - 1) * w / n), 0, floor(w / n), h
        end
        local okLayout, layout = pcall(splitScreenLayouts.getLayout, #players, layoutId, w, h)
        local f = okLayout and layout and layout[index]
        if f then
          local x, y = floor(f[1] * w), floor(f[2] * h)
          return x, y, max(2, floor((f[1] + f[3]) * w) - x), max(2, floor((f[2] + f[4]) * h) - y)
        end
      end
    end
  end
  return 0, 0, w, h
end

-- imgui treats text as a printf format string
local function safeText(s)
  return (tostring(s or ""):gsub("%%", "%%%%"))
end

local screen = {at = -1}

-- window size and where it starts, looked up once per frame
local function screenInfo()
  if screen.at == clock then return screen end
  local w, h, canvas = canvasSize()
  screen.at, screen.w, screen.h, screen.x, screen.y = clock, w, h, 0, 0
  -- with imgui multi-viewports on, window positions are in screen space (see render/playerCompassMarkers.lua)
  local okFlags, configFlags = pcall(im.getIOConfigFlags)
  if okFlags and configFlags and im.ConfigFlags_ViewportsEnable
     and bit.band(configFlags, im.ConfigFlags_ViewportsEnable) ~= 0 and canvas and canvas.clientToScreenXY then
    local sx, sy = canvas:clientToScreenXY(Point2I(0, 0))
    screen.x, screen.y = sx or 0, sy or 0
  end
  local okViewport, id = pcall(im.getMainViewPortId)
  screen.viewport = okViewport and id or nil
  return screen
end

local function loadingScreen()
  local gamestate = rawget(_G, "core_gamestate")
  return gamestate and gamestate.loading and gamestate.loading()
end

-- One panel in a player's part of the screen. ax, ay: which point of that part it is fixed to (0..1).
-- Nothing in it reacts to the mouse. body(scale) draws the contents.
local function panel(name, player, ax, ay, quiet, body)
  local s = screenInfo()
  local vx, vy, vw, vh = playerViewRect(player, s.w, s.h)
  local scale = max(1, min(2, min(vw / 640, vh / 360)))
  local edge = quiet and 12 * scale or 0
  im.SetNextWindowPos(im.ImVec2(s.x + vx + edge + (vw - 2 * edge) * ax, s.y + vy + edge + (vh - 2 * edge) * ay), im.Cond_Always,
    im.ImVec2(quiet and ax or 0.5, quiet and ay or 0.5))
  if s.viewport and im.SetNextWindowViewport then im.SetNextWindowViewport(s.viewport) end
  im.PushStyleVar1(im.StyleVar_WindowRounding, 10 * scale)
  im.PushStyleVar1(im.StyleVar_WindowBorderSize, quiet and 1 or 2)
  im.PushStyleVar2(im.StyleVar_WindowPadding, quiet and im.ImVec2(10 * scale, 8 * scale) or im.ImVec2(16 * scale, 12 * scale))
  im.PushStyleColor2(im.Col_WindowBg, quiet and style.quiet or style.back)
  im.PushStyleColor2(im.Col_Border, quiet and style.noEdge or style.edge)
  im.PushStyleColor2(im.Col_PlotHistogram, style.orange)
  im.PushStyleColor2(im.Col_FrameBg, style.bar)
  local ok, err = true, nil
  if im.Begin(name .. "##player" .. player, nil, style.flags) then
    ok, err = pcall(body, scale)
  end
  -- These must follow whatever happened above, or ImGui breaks for every other window.
  im.End()
  im.PopStyleColor(4)
  im.PopStyleVar(3)
  if not ok then log("E", "sharedModMenu", "Panel " .. name .. ": " .. tostring(err)) end
  return ok
end

-- For other mods: a small read-only panel. lines: { {text, colour}, {bar = 0..1}, ... }
-- colour: "white", "muted", "orange", "red" or "green". Call it every frame it should be visible.
local function drawLines(name, player, ax, ay, lines)
  if not imgui() or loadingScreen() then return end
  return panel(name, sanitizePlayer(player), ax, ay, true, function(scale)
    im.SetWindowFontScale(scale)
    for _, line in ipairs(lines) do
      if line.bar then im.ProgressBar(max(0, min(1, line.bar)), im.ImVec2(180 * scale, 4 * scale), "")
      else im.TextColored(style[line[2]] or style.white, safeText(line[1])) end
    end
  end)
end

local function drawRows(player, m, width, scale)
  local items = currentItems(player, m)
  local selected, index = selectedItem(m, items)
  if not selected then im.TextColored(style.muted, "No mod settings available") return end
  local first = max(1, min(index - floor(MAX_ROWS / 2), #items - MAX_ROWS + 1))
  local last = min(#items, first + MAX_ROWS - 1)
  if first > 1 then im.TextColored(style.muted, "  ...") end
  for i = first, last do
    local item = items[i]
    local color = item.disabled and style.muted or i == index and style.orange or style.white
    im.TextColored(color, (i == index and "> " or "  ") .. safeText(item.label))
    if item.value ~= nil then
      im.SameLine(width * 0.6)
      im.TextColored(color, safeText(item.value))
    end
    if i == index and item.fraction then
      im.ProgressBar(max(0, min(1, tonumber(item.fraction) or 0)), im.ImVec2(width, 5 * scale), "")
    end
  end
  if last < #items then im.TextColored(style.muted, "  ...") end
  im.Dummy(im.ImVec2(width, 4 * scale))
  local hint = selected.disabled or selected.hint
  if hint then im.TextColored(style.muted, safeText(hint)) end
  if #m.path > 0 then im.TextColored(style.muted, "B: back    Hold Down: close")
  elseif selected.page then im.TextColored(style.muted, "A: more    B: close")
  else im.TextColored(style.muted, "Up/Down: choose    B: close") end
end

local function drawMenus()
  local visible = next(toasts) ~= nil
  for _, m in pairs(menus) do
    if m.open or m.held and m.heldTime >= HOLD_HINT_DELAY then visible = true break end
  end
  if not visible or not imgui() or loadingScreen() then return end

  local players = {}
  for p in pairs(menus) do players[p] = true end
  for p in pairs(toasts) do players[p] = true end
  for player in pairs(players) do
    local m, toast = menus[player], toasts[player]
    local open = m and m.open
    local holding = m and not open and m.held and m.heldTime >= HOLD_HINT_DELAY
    if open or holding or toast then
      panel("Mod Menu", player, 0.5, 0.62, false, function(scale)
        local width = 360 * scale
        im.SetWindowFontScale(scale)
        if open then currentItems(player, m) end -- looks up the title
        im.TextColored(style.muted, open and m.title and safeText(m.title):upper() or "MOD MENU - PLAYER " .. (player + 1))
        im.Dummy(im.ImVec2(width, 2 * scale))
        if holding then
          im.ProgressBar(min(1, m.heldTime / HOLD_TIME), im.ImVec2(width, 6 * scale), "")
          im.TextColored(style.muted, "Keep holding to open")
        elseif open then
          drawRows(player, m, width, scale)
        end
        if toast then im.TextColored(style.orange, safeText(toast.text)) end
      end)
    end
  end
end

----------------------------------------------------------------------------------------------------------------------
-- the window for keyboard and mouse
----------------------------------------------------------------------------------------------------------------------

local widgets = {}  -- [name] = function, or false when this version of the game does not have it
local pointers = {} -- [row id] = value that a widget edits in place
local windowOpen
local windowItems = {items = nil, untilTime = 0}

local function usable(name)
  if widgets[name] == nil then
    local ok, found = pcall(function() return im[name] end)
    widgets[name] = ok and found or false
  end
  return widgets[name]
end

-- A widget that fails is left out from then on, and the rest of the window still works.
local function call(name, ...)
  local widget = usable(name)
  if not widget then return end
  local ok, result = pcall(widget, ...)
  if ok then return result end
  widgets[name] = false
  log("W", "sharedModMenu", "Mod Menu window: " .. name .. " failed: " .. tostring(result))
end

local function pointer(kind, id, value)
  local p = pointers[id]
  if not p then
    p = call(kind, value)
    pointers[id] = p
  end
  if p then p[0] = value end
  return p
end

local function tooltip(text)
  if text and usable("IsItemHovered") and usable("SetTooltip") and call("IsItemHovered") then call("SetTooltip", safeText(text)) end
end

local drawWindowRow

local function drawWindowRows(items, prefix)
  for _, item in ipairs(items) do drawWindowRow(item, prefix .. "." .. tostring(item.id)) end
end

function drawWindowRow(item, id)
  local label = safeText(item.label) .. "##" .. id
  local changed, value = false, nil
  if item.disabled then
    call("TextColored", style.muted, safeText(item.label) .. ": " .. safeText(item.disabled))
    return
  elseif item.toggle ~= nil then
    local p = pointer("BoolPtr", id, item.toggle)
    if p and call("Checkbox", label, p) then changed, value = true, p[0] end
  elseif item.options then
    local current = item.options[optionIndex(item)]
    if call("BeginCombo", label, current and safeText(current[2]) or "-") then
      for _, option in ipairs(item.options) do
        if call("Selectable1", safeText(option[2]) .. "##" .. id .. tostring(option[1]), option[1] == item.current) then
          changed, value = true, option[1]
        end
      end
      call("EndCombo")
    end
  elseif item.number then
    local p = pointer("FloatPtr", id, item.number)
    if p and call("SliderFloat", label, p, item.min, item.max, item.format or "%g") then changed, value = true, p[0] end
  elseif item.page then
    if call("CollapsingHeader1", label) then drawWindowRows(pageItems(0, item), id) end
    return
  elseif item.onSelect or item.onRight then
    if call("Button", label) then run(item, "onSelect", 0); windowItems.items = nil end
  else
    call("TextColored", style.muted, safeText(item.label) .. (item.value and "  " .. safeText(item.value) or ""))
  end
  tooltip(item.hint)
  if changed and item.onSet then
    local ok, err = pcall(item.onSet, 0, value)
    if not ok then log("E", "sharedModMenu", "Menu row '" .. id .. "' failed: " .. tostring(err)) end
    windowItems.items = nil
  end
end

-- Each mod is a tab. Its page shows everything its row can do.
local function drawWindowBody()
  if not windowItems.items or clock >= windowItems.untilTime then
    windowItems.items, windowItems.untilTime = rootItems(0), clock + REFRESH
    windowItems.pages = {}
  end
  local items, pages, loose = windowItems.items, windowItems.pages, {}
  local function pageOf(item)
    pages[item.id] = pages[item.id] or pageItems(0, item)
    return pages[item.id]
  end
  for _, item in ipairs(items) do if not item.page then loose[#loose + 1] = item end end
  call("PushItemWidth", 230)
  local function header(item, title)
    if item.disabled then call("TextColored", style.muted, safeText(item.disabled))
    else drawWindowRows(pageOf(item), item.id) end
    return title
  end
  local tabs = usable("BeginTabItem") and usable("EndTabItem") and usable("EndTabBar") and usable("BeginTabBar")
  if tabs then
    if call("BeginTabBar", "sharedModMenuTabs") then
      for _, item in ipairs(items) do
        if item.page and call("BeginTabItem", safeText(item.title or item.label) .. "##tab" .. item.id) then
          header(item)
          call("EndTabItem")
        end
      end
      if loose[1] and call("BeginTabItem", "Players##tabloose") then
        drawWindowRows(loose, "loose")
        call("EndTabItem")
      end
      call("EndTabBar")
    end
  else
    for _, item in ipairs(items) do
      if item.page and call("CollapsingHeader1", safeText(item.title or item.label)) then header(item) end
    end
    drawWindowRows(loose, "loose")
  end
  if #items == 0 then call("TextColored", style.muted, "No mod settings available") end
  call("PopItemWidth")
  call("Separator")
  call("TextColored", style.muted, "Alt+Shift+M or the X closes this. On a controller: hold D-pad Down.")
end

local function drawWindow()
  if not windowShown or not imgui() or loadingScreen() then return end
  windowOpen = windowOpen or im.BoolPtr(true)
  windowOpen[0] = true
  call("SetNextWindowSize", im.ImVec2(480, 0), im.Cond_FirstUseEver)
  if im.Begin("Mod Menu", windowOpen, im.WindowFlags_AlwaysAutoResize) then
    local ok, err = pcall(drawWindowBody)
    if not ok then
      log("E", "sharedModMenu", "Mod Menu window: " .. tostring(err))
      windowShown = false
    end
  end
  im.End()
  if not windowOpen[0] then windowShown = false end
end

local function toggleWindow()
  windowShown = not windowShown
  widgets, windowItems.items = {}, nil -- a widget that failed gets another chance
end

----------------------------------------------------------------------------------------------------------------------
-- hooks
----------------------------------------------------------------------------------------------------------------------

local function onUpdate(dtReal)
  dtReal = dtReal or 0
  clock = clock + dtReal
  ensureTriggerMap()

  for player, m in pairs(menus) do
    if m.held and not m.open then
      m.heldTime = m.heldTime + dtReal
      if m.heldTime >= HOLD_TIME then openMenu(player) end
    end
    if m.open then
      m.idle = m.idle + dtReal
      if m.downHeld then
        m.downHeldTime = m.downHeldTime + dtReal
        if m.downHeldTime >= HOLD_TIME then
          closeMenu(player)
          m.ignoreUntilRelease = true -- the same press must not reopen it
        end
      end
      if m.open and m.idle >= AUTO_CLOSE then
        closeMenu(player)
      elseif m.open and m.repeatDir then
        m.idle = 0
        m.repeatTimer = m.repeatTimer - dtReal
        if m.repeatTimer <= 0 then
          m.repeatTimer = REPEAT_RATE
          runItem(player, m, m.repeatDir > 0 and "onRight" or "onLeft")
        end
      end
    end
  end

  for player, toast in pairs(toasts) do
    toast.time = toast.time - dtReal
    if toast.time <= 0 then toasts[player] = nil end
  end

  if introTimer then
    introTimer = introTimer - dtReal
    if introTimer <= 0 then
      introTimer = nil
      pcall(function() ui_message("Mod Menu: press Alt+Shift+M, or hold D-pad Down on a controller", 10, "sharedModMenu") end)
      pcall(jsonWriteFile, SEEN_FILE, {introShown = true}, true)
    end
  end

  drawMenus()
  drawWindow()
end

-- The first time a level is entered, say how to open the menu.
local function onClientPostStartMission()
  local ok, seen = pcall(jsonReadFile, SEEN_FILE)
  if not (ok and type(seen) == "table" and seen.introShown) then introTimer = 6 end
end

local function onRegisterQuickAccessMenus()
  local quickAccess = rawget(_G, "core_quickAccess")
  if not (quickAccess and quickAccess.addEntry) then return end
  pcall(quickAccess.addEntry, {level = "/root/playerVehicle/", title = "Mod Menu", uniqueID = "sharedModMenu:window", icon = "settings",
    enabled = true, onSelect = function() if not windowShown then toggleWindow() end return {"hide"} end})
end

local function onExtensionLoaded()
  onRegisterQuickAccessMenus()
end

local function onExtensionUnloaded()
  closeAllMenus()
  windowShown = false
  local am = findActionMap(TRIGGER_MAP)
  if am and triggerMapReady then am:pop() end
  triggerMapReady = false
  local filter = rawget(_G, "core_input_actionFilter")
  if filter and filter.clearActionMapPlayerMasks then filter.clearActionMapPlayerMasks(MASK_OWNER) end
end

-- input bindings were reloaded (controller plugged in, bindings edited): make sure our maps are still in place
local function onInputBindingsChanged()
  triggerMapReady = false -- re-pushed on the next update
  if navMapPushed then
    popActionMap(NAV_MAP)
    navMapPushed = false
    updateNavMap()
  end
end

M.onOpenButton = onOpenButton
M.onNav = onNav
M.openMenu = openMenu
M.closeMenu = closeMenu
M.isOpen = isOpen
M.toggleWindow = toggleWindow
M.isWindowOpen = function() return windowShown end
M.showMessage = showMessage
M.drawLines = drawLines
M.teleportToPlayer = teleportToPlayer
M.activePlayers = activePlayers
M.playerVehicleId = playerVehicleId
M.onSharedModMenuItems = onSharedModMenuItems
M.onUpdate = onUpdate
M.onClientPostStartMission = onClientPostStartMission
M.onRegisterQuickAccessMenus = onRegisterQuickAccessMenus
M.onExtensionLoaded = onExtensionLoaded
M.onExtensionUnloaded = onExtensionUnloaded
M.onInputBindingsChanged = onInputBindingsChanged

return M
