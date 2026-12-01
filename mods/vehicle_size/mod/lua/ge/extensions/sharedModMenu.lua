-- Shared Mod Menu: one per-player controller menu that several mods add rows to.
--
-- Every mod that uses it ships an identical copy of this file (and its action and inputmap files), so it works with
-- any one of those mods installed, or all of them.
--
-- Controls (each player with their own controller; the menu is drawn only in that player's part of the screen):
--   Hold D-pad Down     open the menu (a tap keeps D-pad Down's normal job)
--   D-pad Up / Down     choose a row
--   D-pad Left / Right  change the row's value (hold to repeat); Right also runs action rows such as Teleport
--   A / Cross           run the row's action (for example, the next preset)
--   B / Circle, or hold D-pad Down    close
-- While a player's menu is open, that player's D-pad and A / B only drive the menu. Other players are not affected.
--
-- Adding rows from another GE extension:
--   function M.onSharedModMenuItems(items, player)
--     table.insert(items, {
--       id = "myMod", order = 30, label = "My setting", value = "2.0x",
--       fraction = 0.5,                      -- optional, draws a bar under the selected row
--       hint = "Left / Right: change",       -- optional, shown under the rows while selected
--       repeatable = true,                   -- optional, Left / Right repeat while held
--       onLeft = function(player) end, onRight = function(player) end,
--       onSelect = function(player) end,     -- optional, A button; defaults to onRight
--       closeAfterSelect = false,            -- optional
--     })
--   end

local M = {}
M.dependencies = {"ui_imgui"}
M.version = 1

local HOLD_TIME = 0.5         -- s, hold D-pad Down this long to open (or, while open, to close)
local HOLD_HINT_DELAY = 0.12  -- s, the "keep holding" bar only shows after this, so taps do not flash it
local AUTO_CLOSE = 10         -- s without input before a menu closes itself
local REPEAT_DELAY = 0.4      -- s before a held Left / Right starts repeating
local REPEAT_RATE = 0.12      -- s between repeats
local MESSAGE_TIME = 2.5      -- s a short message (like "Teleported") stays up

local MASK_OWNER = "sharedModMenu"
local TRIGGER_MAP = "SharedModMenuTrigger" -- always active, lets presses through to the normal controls
local NAV_MAP = "SharedModMenuNav"         -- active only for players whose menu is open, swallows their buttons

local menus = {}   -- [player] = state
local toasts = {}  -- [player] = {text, time}: shown even when the menu is closed
local triggerMapReady = false
local navMapPushed = false

local layoutsOk, splitScreenLayouts = pcall(require, "ge/extensions/render/splitScreenLayouts")
if not layoutsOk then splitScreenLayouts = nil end

----------------------------------------------------------------------------------------------------------------------
-- players and items
----------------------------------------------------------------------------------------------------------------------

local function sanitizePlayer(player)
  player = math.floor(tonumber(player) or 0)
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

local function collectItems(player)
  local items = {}
  extensions.hook("onSharedModMenuItems", items, player)
  table.sort(items, function(a, b)
    local oa, ob = tonumber(a.order) or 50, tonumber(b.order) or 50
    if oa ~= ob then return oa < ob end
    return tostring(a.id) < tostring(b.id)
  end)
  return items
end

local function showMessage(player, text)
  toasts[sanitizePlayer(player)] = {text = tostring(text), time = MESSAGE_TIME}
end

----------------------------------------------------------------------------------------------------------------------
-- teleport rows (built in)
----------------------------------------------------------------------------------------------------------------------

local function halfLength(veh)
  local ok, he = pcall(function() return veh:getSpawnWorldOOBB():getHalfExtents() end)
  if ok and he and he.x then return math.max(he.x, he.y) end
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
        value = ">",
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

local function menuState(player)
  local m = menus[player]
  if not m then
    m = {open = false, held = false, heldTime = 0, ignoreUntilRelease = false, idle = 0, selectedId = nil,
         selectedIndex = 1, repeatDir = nil, repeatTimer = 0, downHeld = false, downHeldTime = 0}
    menus[player] = m
  end
  return m
end

local function openMenu(player)
  player = sanitizePlayer(player)
  local m = menuState(player)
  m.open, m.held, m.heldTime, m.idle, m.repeatDir = true, false, 0, 0, nil
  m.downHeld, m.downHeldTime = false, 0
  m.selectedId, m.selectedIndex = nil, 1
  updateNavMap()
end

local function closeMenu(player)
  player = sanitizePlayer(player)
  local m = menus[player]
  if not m or not m.open then return end
  m.open, m.repeatDir, m.downHeld = false, nil, false
  updateNavMap()
end

local function closeAllMenus()
  for _, m in pairs(menus) do
    m.open, m.held, m.repeatDir, m.downHeld = false, false, nil, false
  end
  updateNavMap()
end

local function isOpen(player)
  local m = menus[sanitizePlayer(player)]
  return m ~= nil and m.open
end

-- finds the selected item, keeping the selection on the same row id when rows come and go
local function selectedItem(player, m, items)
  if #items == 0 then return nil end
  if m.selectedId then
    for i, item in ipairs(items) do
      if item.id == m.selectedId then
        m.selectedIndex = i
        return item, i
      end
    end
  end
  m.selectedIndex = math.max(1, math.min(#items, m.selectedIndex or 1))
  m.selectedId = items[m.selectedIndex].id
  return items[m.selectedIndex], m.selectedIndex
end

local function moveSelection(player, m, delta)
  local items = collectItems(player)
  if #items == 0 then return end
  local _, index = selectedItem(player, m, items)
  index = ((index - 1 + delta) % #items) + 1
  m.selectedIndex, m.selectedId = index, items[index].id
end

local function runItem(player, m, action)
  local items = collectItems(player)
  local item = selectedItem(player, m, items)
  if not item then return end
  local fn = item[action]
  if action == "onSelect" and not fn then fn = item.onRight end
  if type(fn) ~= "function" then return end
  local ok, result = pcall(fn, player)
  if not ok then
    log("E", "sharedModMenu", "Menu row '" .. tostring(item.id) .. "' failed: " .. tostring(result))
    return
  end
  if item.closeAfterSelect and (action == "onSelect" or action == "onRight") and result ~= false then
    closeMenu(player)
  end
  return item
end

-- bound to D-pad Down in the trigger map (VALUE is 1 on press, 0 on release)
local function onOpenButton(player, value)
  player = sanitizePlayer(player)
  local m = menuState(player)
  if (tonumber(value) or 0) >= 0.5 then
    if m.open or m.ignoreUntilRelease then return end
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
    if pressed then closeMenu(player) end
  end
end

----------------------------------------------------------------------------------------------------------------------
-- drawing (Dear ImGui, the same overlay the game uses for its split-screen player markers)
----------------------------------------------------------------------------------------------------------------------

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
          return math.floor((index - 1) * w / n), 0, math.floor(w / n), h
        end
        local okLayout, layout = pcall(splitScreenLayouts.getLayout, #players, layoutId, w, h)
        local f = okLayout and layout and layout[index]
        if f then
          local x, y = math.floor(f[1] * w), math.floor(f[2] * h)
          return x, y, math.max(2, math.floor((f[1] + f[3]) * w) - x), math.max(2, math.floor((f[2] + f[4]) * h) - y)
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

local function drawMenus()
  local im = rawget(_G, "ui_imgui")
  if not im then return end
  local gamestate = rawget(_G, "core_gamestate")
  if gamestate and gamestate.loading and gamestate.loading() then return end

  local anyVisible = next(toasts) ~= nil
  for _, m in pairs(menus) do
    if m.open or (m.held and m.heldTime >= HOLD_HINT_DELAY) then anyVisible = true end
  end
  if not anyVisible then return end

  local w, h, canvas = canvasSize()
  -- with imgui multi-viewports on, window positions are in screen space (see render/playerCompassMarkers.lua)
  local originX, originY = 0, 0
  local okFlags, configFlags = pcall(im.getIOConfigFlags)
  if okFlags and configFlags and im.ConfigFlags_ViewportsEnable
     and bit.band(configFlags, im.ConfigFlags_ViewportsEnable) ~= 0 and canvas and canvas.clientToScreenXY then
    local sx, sy = canvas:clientToScreenXY(Point2I(0, 0))
    originX, originY = sx or 0, sy or 0
  end
  local okViewport, mainViewportId = pcall(im.getMainViewPortId)

  local flags = bit.bor(im.WindowFlags_NoTitleBar, im.WindowFlags_NoResize, im.WindowFlags_NoMove,
    im.WindowFlags_NoScrollbar, im.WindowFlags_NoScrollWithMouse, im.WindowFlags_NoInputs,
    im.WindowFlags_NoSavedSettings, im.WindowFlags_NoFocusOnAppearing, im.WindowFlags_NoNav,
    im.WindowFlags_NoDocking, im.WindowFlags_AlwaysAutoResize)

  local orange = im.ImVec4(1.0, 0.54, 0.12, 1.0)
  local white = im.ImVec4(0.95, 0.96, 0.97, 1.0)
  local muted = im.ImVec4(0.67, 0.70, 0.75, 1.0)

  local players = {}
  for p in pairs(menus) do players[p] = true end
  for p in pairs(toasts) do players[p] = true end

  for player in pairs(players) do
    local m = menus[player]
    local toast = toasts[player]
    local open = m and m.open
    local showHint = m and (not m.open) and m.held and m.heldTime >= HOLD_HINT_DELAY
    if open or showHint or toast then
      local vx, vy, vw, vh = playerViewRect(player, w, h)
      local scale = math.max(1, math.min(2, math.min(vw / 640, vh / 360)))
      local width = 340 * scale

      im.SetNextWindowPos(im.ImVec2(originX + vx + vw * 0.5, originY + vy + vh * 0.66), im.Cond_Always, im.ImVec2(0.5, 0.5))
      if okViewport and mainViewportId and im.SetNextWindowViewport then im.SetNextWindowViewport(mainViewportId) end
      im.PushStyleVar1(im.StyleVar_WindowRounding, 10 * scale)
      im.PushStyleVar1(im.StyleVar_WindowBorderSize, 2)
      im.PushStyleVar2(im.StyleVar_WindowPadding, im.ImVec2(16 * scale, 12 * scale))
      im.PushStyleColor2(im.Col_WindowBg, im.ImVec4(0.07, 0.08, 0.10, 0.92))
      im.PushStyleColor2(im.Col_Border, orange)
      im.PushStyleColor2(im.Col_PlotHistogram, orange)
      im.PushStyleColor2(im.Col_FrameBg, im.ImVec4(0.23, 0.25, 0.30, 1.0))

      if im.Begin("Mod Menu##player" .. player, nil, flags) then
        im.SetWindowFontScale(scale)
        im.TextColored(muted, "MOD MENU - PLAYER " .. (player + 1))
        im.Dummy(im.ImVec2(width, 2 * scale))
        if showHint then
          im.ProgressBar(math.min(1, m.heldTime / HOLD_TIME), im.ImVec2(width, 6 * scale), "")
          im.TextColored(muted, "Keep holding to open")
        elseif open then
          local items = collectItems(player)
          local selected = selectedItem(player, m, items)
          if #items == 0 then
            im.TextColored(muted, "No mod settings available")
          end
          local valueColumn = width * 0.68
          for _, item in ipairs(items) do
            local isSelected = item == selected
            local color = isSelected and orange or white
            im.TextColored(color, (isSelected and "> " or "  ") .. safeText(item.label))
            if item.value ~= nil then
              im.SameLine(valueColumn)
              im.TextColored(color, safeText(item.value))
            end
            if isSelected and item.fraction then
              local f = math.max(0, math.min(1, tonumber(item.fraction) or 0))
              im.ProgressBar(f, im.ImVec2(width, 5 * scale), "")
            end
          end
          im.Dummy(im.ImVec2(width, 4 * scale))
          if selected and selected.hint then
            im.TextColored(muted, safeText(selected.hint))
          end
          im.TextColored(muted, "Up/Down: choose    B or hold Down: close")
        end
        if toast then
          im.TextColored(orange, safeText(toast.text))
        end
      end
      im.End()
      im.PopStyleColor(4)
      im.PopStyleVar(3)
    end
  end
end

----------------------------------------------------------------------------------------------------------------------
-- hooks
----------------------------------------------------------------------------------------------------------------------

local function onUpdate(dtReal)
  dtReal = dtReal or 0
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

  drawMenus()
end

local function onExtensionUnloaded()
  closeAllMenus()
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
M.showMessage = showMessage
M.teleportToPlayer = teleportToPlayer
M.activePlayers = activePlayers
M.playerVehicleId = playerVehicleId
M.onSharedModMenuItems = onSharedModMenuItems
M.onUpdate = onUpdate
M.onExtensionUnloaded = onExtensionUnloaded
M.onInputBindingsChanged = onInputBindingsChanged

return M
