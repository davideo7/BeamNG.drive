-- Run from the Tornado Pursuit folder with LuaJIT: luajit tests/chase.lua
package.path = 'mod/lua/?.lua;' .. package.path
local config = require('ge/extensions/tornadoPursuit/config')
local chase = require('ge/extensions/tornadoPursuit/chase')

local components = {}
function vec3(x,y,z) return setmetatable({x=x,y=y,z=z},components) end
components.__add = function(a,b) return vec3(a.x+b.x,a.y+b.y,a.z+b.z) end
components.__mul = function(a,b) return vec3(a.x*b,a.y*b,a.z*b) end
components.__div = function(a,b) return a*(1/b) end
core_terrain = {getTerrainHeight=function() return 12 end}

local function vehicle(id, x, y)
  return {getID=function() return id end, getPosition=function() return vec3(x,y,12) end,
    getVelocity=function() return vec3(0,0,0) end}
end

local vehicles = {[0]=vehicle(31,-20,0),[1]=vehicle(51,20,0)}
function getPlayerVehicle(slot) return vehicles[slot] end
render_splitScreen = {getCurrentConfiguration=function() return true end, getPlayers=function() return {0,1} end}

math.randomseed(4702)
local s = config.sanitize({preset='Random',placement='distance',miles=1,heading=90,wrap=true,
  timing='range',earliest=60,latest=300,motion='chase'})
local a,b = config.roll(s),config.roll(s)
assert(a.diameter ~= b.diameter or a.wind ~= b.wind or a.travel ~= b.travel)
assert(a.heading==s.heading and a.placement==s.placement and a.miles==s.miles and a.wrap==s.wrap)
assert(config.delay(s)>=60 and config.delay(s)<=300)
assert(config.delay(config.sanitize())==0)
local settings = config.sanitize()
config.selectPreset(settings,'EF5')
settings.travel = 8
assert(settings.wind==99 and settings.travel==8)

local active = {}
active[1] = chase.create(1,settings,chase.players(),active,0,1609.344,1)
active[2] = chase.create(2,settings,chase.players(),active,math.pi,1609.344,1)
assert(active[1].target ~= active[2].target)
assert(active[1].pos.x==1609.344 and active[2].pos.x==-1609.344)
local target = active[1].target
local x = active[1].pos.x
chase.advance(active[1],.1,chase.players(),active)
assert(active[1].pos.x==x and active[1].targetVehicle==vehicles[target]:getID())
vehicles[target] = vehicle(118,400,200)
chase.advance(active[1],.1,chase.players(),active)
assert(active[1].target==target and active[1].targetVehicle==118)
vehicles[target] = nil
chase.advance(active[1],.3,chase.players(),active)
assert(active[1].target==target and active[1].targetVehicle==nil)
vehicles[target] = vehicle(118,400,200)
for _ = 1, 30 do chase.advance(active[1],.1,chase.players(),active) end
assert(active[1].pos.x<x and active[1].age>active[1].delay and active[1].pos.z==12)

print('Preset, distance, timing and independent seat tracking checks passed.')
