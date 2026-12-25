-- What each player sees about the storm (distance, direction, wind at their car), and how long they last.
-- The time counts while a storm that is after the players is within RANGE of the car. It ends when the car gets
-- into the funnel, or when the storm dies out, which counts as an escape.
local M = {}
local field = require('common/tornadoPursuitWindField')
local path = '/settings/tornado_pursuit_records.json'
local RANGE = 1200          -- m
local INTERVAL = .2         -- s between updates of the text
local runs, best, timer = {}, 0, 0
local views = {}            -- [slot] = lines to draw

local function clock(seconds)
  return string.format('%d:%02d', math.floor(seconds/60), math.floor(seconds%60))
end
M.clock = clock

function M.load()
  local data = jsonReadFile(path)
  best = type(data) == 'table' and type(data.best) == 'number' and data.best or 0
end

local function finish(run, slot, notify, text)
  local record = run.time > best+.5
  if record then
    best = run.time
    jsonWriteFile(path, {best=best}, true)
  end
  if run.time >= 5 then
    notify(string.format('%s after %s%s', text, clock(run.time), record and ' | New record!' or ' | Best: '..clock(best)), 6)
  end
end

local directions = {'ahead', 'ahead left', 'to your left', 'behind left', 'behind you', 'behind right', 'to your right', 'ahead right'}
function M.direction(player, storm)
  local forward = player.vehicle:getDirectionVector()
  local dx, dy = storm.pos.x-player.pos.x, storm.pos.y-player.pos.y
  local angle = math.atan2(forward.x*dy-forward.y*dx, forward.x*dx+forward.y*dy)
  return directions[math.floor(angle/(math.pi/4)+.5)%8+1]
end

function M.distanceText(meters, imperial)
  if imperial then
    local feet = meters*3.28084
    return feet < 1000 and string.format('%d ft', math.floor(feet/50+.5)*50) or string.format('%.1f mi', meters/1609.344)
  end
  return meters < 1000 and string.format('%d m', math.floor(meters/10+.5)*10) or string.format('%.1f km', meters/1000)
end

function M.speedText(metersPerSecond, imperial)
  if imperial then return string.format('%d mph', math.floor(metersPerSecond*2.23694+.5)) end
  return string.format('%d km/h', math.floor(metersPerSecond*3.6+.5))
end

local function hunts(storm) return storm.settings.motion == 'chase' or storm.settings.motion == 'midpoint' end

function M.update(storms, players, fields, dt, imperial, notify)
  timer = timer+dt
  if timer < INTERVAL then return end
  local elapsed = timer
  timer = 0
  views = {}
  for _, player in ipairs(players) do
    local slot = player.slot
    local nearest, distance, hunted, caught = nil, math.huge, false, false
    for _, storm in ipairs(storms) do
      local dx, dy = storm.pos.x-player.pos.x, storm.pos.y-player.pos.y
      local d = math.sqrt(dx*dx+dy*dy)
      if d < distance then nearest, distance = storm, d end
      if storm.age >= storm.delay and storm.settings.mode == 'escape' and hunts(storm) then
        if d < RANGE then hunted = true end
        if d < storm.settings.diameter*.5*(1-.64*storm.rope) then caught = true end
      end
    end
    local run = runs[slot]
    if caught then
      if run and not run.over then finish(run, slot, notify, 'Caught') end
      runs[slot] = {time=0, over=true}
    elseif hunted then
      -- a new run starts once the car is clear of the funnel
      if not run or run.over then run = {time=0}; runs[slot] = run end
      run.time = run.time+elapsed
    end
    run = runs[slot]
    if nearest then
      local lines = {}
      if nearest.settings.mode == 'escape' then
        local wait = nearest.delay-nearest.age
        if wait > 0 then
          lines[1] = {'Touchdown in '..clock(math.ceil(wait)), 'orange'}
        else
          local danger = distance < nearest.settings.diameter*1.5
          lines[1] = {'Tornado '..M.distanceText(distance, imperial)..', '..M.direction(player, nearest), danger and 'red' or 'orange'}
        end
      end
      local wind = field.sample(player.pos, fields)
      local speed = math.sqrt(wind.x*wind.x+wind.y*wind.y)
      if speed > 3 then lines[#lines+1] = {'Wind '..M.speedText(speed, imperial), speed > 45 and 'red' or 'white'} end
      if run and not run.over and run.time >= 1 then
        lines[#lines+1] = {'Escaping '..clock(run.time)..(best > 0 and '   Best '..clock(best) or ''), run.time > best and best > 0 and 'green' or 'muted'}
      end
      if lines[1] then views[slot] = lines end
    end
  end
end

function M.draw()
  local menu = rawget(_G, 'sharedModMenu')
  if not (menu and menu.drawLines) then return end
  for slot, lines in pairs(views) do
    if not menu.isOpen(slot) then menu.drawLines('Tornado', slot, .5, 0, lines) end
  end
end

-- The storms died out on their own: whoever was still running made it.
function M.survived(notify)
  for slot, run in pairs(runs) do
    if not run.over then finish(run, slot, notify, 'You escaped') end
  end
  M.clear()
end

function M.clear() runs, views, timer = {}, {}, 0 end
function M.best() return best end
function M.resetBest() best = 0; jsonWriteFile(path, {best=0}, true) end

return M
