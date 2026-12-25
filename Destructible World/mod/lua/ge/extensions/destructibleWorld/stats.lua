-- Keeps count of what was broken, by whom and in which crash.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local min, max, floor = math.min, math.max, math.floor
local M = DW.api
local getObjId, ensureFootprint, notify, groupOf = DW.getObjId, DW.ensureFootprint, DW.notify, DW.groupOf

local CRASH_GAP, CRASH_LENGTH = 3, 10 -- s: a longer pause or a longer drive is another crash
local REPORT_AFTER, REPORT_INTERVAL = 1.5, 20
local BIG_COUNT, BIG_COST = 5, 50000

local function newSession()
  return { total = 0, byPlayer = 0, cost = 0, groups = {}, hardest = nil, biggest = 0 }
end
DW.session = newSession()
DW.openCrashes = {} -- [vehicle id or 'wind'] = crash that can still go on

-- Rough repair bills in dollars. per: 'length', 'height', 'area' (of a wall) or 'volume'
local prices = {
  traffic_signal = { 12000 }, sign = { 350 }, billboard = { 9000 }, cone = { 40 },
  guardrail = { 200, 110, 'length' }, concrete_barrier = { 100, 160, 'length' }, barrier = { 600 }, hydrant = { 3500 },
  fence = { 40, 45, 'length' }, glass = { 60, 280, 'area' }, vegetation = { 60 }, pole = { 600, 380, 'height' },
  tree = { 100, 110, 'height' }, heavy_prop = { 2400 }, prop = { 160 }, rock = { 0 }, wall = { 200, 190, 'area' },
  structure = { 500, 190, 'volume' }, large_structure = { 20000, 260, 'volume' },
  generic_small = { 90 }, generic_medium = { 450 }, generic_tall = { 1200 },
  generic_structure = { 500, 170, 'volume' }, generic_large = { 5000, 220, 'volume' },
  bridge = { 20000, 300, 'volume' }, ramp = { 1000, 90, 'volume' }, ground = { 500, 250, 'length' }, cliff = { 0 },
}
local function estimateCost(rec)
  local price = prices[rec.cat.id] or prices.generic_medium
  if not price[2] then return price[1] end
  local fp, height = ensureFootprint(rec), rec.wmax.z-rec.wmin.z
  local length, width = 2*max(fp.ha, fp.hb), 2*min(fp.ha, fp.hb)
  local size = price[3] == 'height' and height or price[3] == 'length' and length
    or price[3] == 'area' and length*height or length*width*height
  return min(price[1]+price[2]*size, 2e7)
end

-- A hitched trailer breaks things for the vehicle in front of it.
local function isPlayer(id)
  if not id then return false end
  local slots = { 0 }
  pcall(function()
    if core_multiseat and core_multiseat.isMultiseatActive() then slots = core_multiseat.getJoinedPlayers() end
  end)
  for _, slot in ipairs(slots) do
    local ok, vehicle = pcall(function() return be:getPlayerVehicle(slot) end)
    if ok and vehicle then
      local own = getObjId(vehicle)
      if own == id or DW.coupled[own] and DW.coupled[own][id] then return true end
    end
  end
  return false
end

-- $1,234,500, rounded so that it does not look more exact than it is
local function money(amount)
  local step = amount >= 100000 and 1000 or amount >= 1000 and 100 or 10
  local text = string.format('%.0f', floor(amount/step+.5)*step)
  local grouped = text:reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', '')
  return '$'..grouped
end

local nextReport = 0
local function report(crash)
  if crash.reported then return end
  crash.reported = true
  if not crash.player or crash.count < BIG_COUNT and crash.cost < BIG_COST or DW.simTime < nextReport then return end
  nextReport = DW.simTime+REPORT_INTERVAL
  notify(string.format('Big crash: %d %s broken, about %s of damage', crash.count, crash.count == 1 and 'object' or 'objects', money(crash.cost)))
end

-- Every broken object belongs to a crash, so that one crash can be undone as a whole.
local function recordBreak(rec, vehicleId, speed)
  local by, now = vehicleId or 'wind', DW.simTime
  local crash = DW.openCrashes[by]
  if not crash or now-crash.lastAt > CRASH_GAP or now-crash.startedAt > CRASH_LENGTH then
    if crash then report(crash) end
    crash = { by = by, player = isPlayer(vehicleId), startedAt = now, count = 0, cost = 0 }
    DW.openCrashes[by] = crash
  end
  local cost = estimateCost(rec)
  crash.lastAt, crash.count, crash.cost = now, crash.count+1, crash.cost+cost
  rec.crash = crash
  local s, group = DW.session, groupOf(rec.cat.id).id
  s.total, s.cost = s.total+1, s.cost+cost
  s.groups[group] = (s.groups[group] or 0)+1
  DW.lastBroken = { shape = rec.shape, id = rec.cat.id }
  if not crash.player then return end
  s.byPlayer, s.biggest = s.byPlayer+1, max(s.biggest, crash.count)
  local state = DW.vehStates[vehicleId]
  local energy = .5*(state and state.mass or 1500)*speed*speed
  if not s.hardest or energy > s.hardest.energy then
    s.hardest = { energy = energy, speed = speed, shape = rec.shape, id = rec.cat.id }
  end
end

-- Called every frame. The summary waits until the crash is over.
local function reportCrashes()
  for by, crash in pairs(DW.openCrashes) do
    local quiet = DW.simTime-crash.lastAt
    if quiet > REPORT_AFTER then report(crash) end
    if quiet > CRASH_GAP then DW.openCrashes[by] = nil end
  end
end

-- A reset or replaced vehicle starts afresh.
local function endCrash(id)
  local crash = DW.openCrashes[id]
  if crash then report(crash); DW.openCrashes[id] = nil end
end

-- broken objects in total, by the player and by group, cost in dollars, hardest hit (speed in m/s)
function M.getStatistics() return DW.session end
function M.resetStatistics() DW.session = newSession() end

DW.recordBreak, DW.reportCrashes, DW.endCrash, DW.isPlayer, DW.money = recordBreak, reportCrashes, endCrash, isPlayer, money
end
