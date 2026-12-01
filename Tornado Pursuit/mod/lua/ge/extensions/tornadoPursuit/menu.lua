local M = {}
local cfg = require('ge/extensions/tornadoPursuit/config')
local im = ui_imgui
local shown, screen = nil, 'spawn'
local root = '/root/tornadoPursuit/mods/'
local submenu = root .. 'tornado/'

function M.open(which)
  screen = which
  shown = im.BoolPtr(true)
end

function M.close() shown = nil end

function M.toggle(which)
  if shown and shown[0] then M.close() else M.open(which) end
end

local function combo(mod, s, key, label, options)
  local current = s[key]
  local selected = current
  for _, option in ipairs(options) do if option[1] == current then selected = option[2] break end end
  if im.BeginCombo(label, selected) then
    for _, option in ipairs(options) do
      if im.Selectable1(option[2], option[1] == current) then mod.edit(key, option[1]) end
    end
    im.EndCombo()
  end
end

local function slider(mod, s, key, label, lower, upper, format)
  local ptr = im.FloatPtr(s[key])
  if im.SliderFloat(label, ptr, lower, upper, format) then mod.edit(key, ptr[0]) end
end

local function integer(mod, s, key, label, lower, upper)
  local ptr = im.IntPtr(math.floor(s[key]))
  if im.SliderInt(label, ptr, lower, upper) then mod.edit(key, ptr[0]) end
end

local function toggle(mod, s, key, label)
  local ptr = im.BoolPtr(s[key])
  if im.Checkbox(label, ptr) then mod.edit(key, ptr[0]) end
end

local function graphics(mod, s)
  combo(mod,s,'quality','Storm quality',{{'high','High'},{'balanced','Balanced'},{'low','Low'}})
  slider(mod,s,'debris','Flying debris',0,1,'%.2f')
  im.Separator()
  im.TextWrapped('Lower storm quality reduces particle emitters and flying debris for split-screen.')
end

local function spawnForm(mod,s,storms)
  if im.BeginCombo('Strength preset', s.preset) then
    for _, name in ipairs(cfg.presets) do
      if im.Selectable1(name, name == s.preset) then mod.selectPreset(name) end
    end
    im.EndCombo()
  end
  integer(mod,s,'count','Tornadoes to spawn',1,4)
  if s.count > 1 and s.preset == 'Random' then toggle(mod,s,'same','Same Stats') end
  combo(mod,s,'mode','Play mode',{{'escape','Escape Driver'},{'chaser','Storm Chaser'}})
  combo(mod,s,'motion','Movement',cfg.movements)
  combo(mod,s,'placement','Spawn location',{{'beside','Beside players'},{'distance','At a distance'}})
  if s.placement == 'distance' then slider(mod,s,'miles','Distance from player midpoint',.04,3,'%.2f mi') end
  combo(mod,s,'timing','Touchdown',{{'instant','Instant'},{'fixed','Fixed countdown'},{'range','Random countdown'}})
  if s.timing == 'fixed' then integer(mod,s,'countdown','Countdown (seconds)',1,600) end
  if s.timing == 'range' then
    integer(mod,s,'earliest','Earliest (seconds)',1,600)
    integer(mod,s,'latest','Latest (seconds)',s.earliest,900)
  end
  if s.motion == 'straight' then integer(mod,s,'heading','Heading (degrees clockwise from north)',0,359) end
  toggle(mod,s,'wrap','Rain-wrapped storm')
  if im.CollapsingHeader1('Advanced controls') then
    if s.preset == 'Random' then
      im.TextWrapped('Random rolls funnel diameter, wind and travel speed at spawn.')
    else
      slider(mod,s,'diameter','Funnel diameter',20,320,'%.0f m')
      slider(mod,s,'wind','Peak wind',20,115,'%.0f m/s')
      slider(mod,s,'travel','Ground travel speed',0,60,'%.0f m/s')
    end

    combo(mod,s,'spin','Spin direction',{{'ccw','Counterclockwise'},{'cw','Clockwise'}})
    integer(mod,s,'duration','Duration (seconds, 0 = unlimited)',0,1200)
    toggle(mod,s,'destruction','Tornado destruction')
    local world = mod.getDestructibleWorld()
    if world then
      local enabled = world.getSettings().enabled
      im.Text(enabled and 'Destructible World enabled' or 'Destructible World disabled')
      if im.Button('Repair map objects') then world.resetWorld() end
    end
    combo(mod,s,'siren','Warning siren',{{'shared','Shared'},{'positional','Fixed warning source'},{'off','Off'}})
    slider(mod,s,'sirenVolume','Warning volume',0,1,'%.2f')
    slider(mod,s,'roarVolume','Vortex roar volume',0,1,'%.2f')
    if im.Button('Place breakable props in East Coast USA') then mod.demo() end
  end
  im.Separator()
  if im.Button('Spawn') and mod.spawn() > 0 then M.close() end
  im.SameLine()
  if im.Button('Despawn all') then mod.despawn() end
  im.SameLine()
  im.Text(string.format('%d / 4 active or forming', #storms))
end

function M.draw(mod, settings, storms)
  if not shown or not shown[0] then return end
  im.SetNextWindowSize(im.ImVec2(540, 0), im.Cond_FirstUseEver)
  if im.Begin('Tornado Pursuit', shown, im.WindowFlags_AlwaysAutoResize) then
    if im.Button('Spawn controls') then screen = 'spawn' end
    im.SameLine()
    if im.Button('Graphics') then screen = 'graphics' end
    im.Separator()
    im.PushItemWidth(220)
    if screen == 'graphics' then graphics(mod,settings) else spawnForm(mod,settings,storms) end
    im.PopItemWidth()
  end
  im.End()
end

function M.registerRadial(mod, settings, available)
  local function add(level, title, id, action, icon)
    local item = {level=level,title=title,uniqueID='tornadoPursuit:'..id,icon=icon or 'settings',enabled=available}
    if type(action) == 'string' then item['goto'] = action else item.onSelect = action end
    core_quickAccess.addEntry(item)
  end
  add(root,'Tornado','root',submenu,'weather')
  add('/root/playerVehicle/','Tornado','quickAccess',submenu,'weather')
  add(submenu,'Spawn saved setup','spawn',function() mod.spawn(); return {'hide'} end,'play')
  add(submenu,'Strength preset','presets',submenu..'preset/')
  add(submenu,'Movement','movement',submenu..'movement/')
  for _, movement in ipairs(cfg.movements) do
    local key, label = movement[1], movement[2]
    add(submenu..'movement/',label,'movement'..key,function()
      mod.edit('motion',key)
      return {'goto',submenu}
    end)
  end
  add(submenu,'One tornado','one',function() mod.edit('count',1); return {'reload'} end)
  add(submenu,'Two tornadoes','two',function() mod.edit('count',2); return {'reload'} end)
  add(submenu,'Toggle rain wrap','wrap',function() mod.edit('wrap',not settings().wrap); return {'reload'} end)
  add(submenu,'Spawn settings','settings',function() M.open('spawn'); return {'hide'} end)
  add(submenu,'Graphics','graphics',function() M.open('graphics'); return {'hide'} end)
  add(submenu,'Despawn all','despawn',function() mod.despawn(); return {'hide'} end,'trash')
  for _, name in ipairs(cfg.presets) do
    add(submenu..'preset/',name,'preset'..name,function()
      mod.selectPreset(name)
      return {'goto',submenu}
    end)
  end
end

return M
