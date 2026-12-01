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

local midpointSettings = config.sanitize({motion='midpoint', travel=20})
assert(midpointSettings.motion=='midpoint' and config.sanitize().motion=='chase')
vehicles[0], vehicles[1] = vehicle(31,-40,10), vehicle(51,20,30)
local middle = chase.create(3,midpointSettings,chase.players(),active,0,100,1)
assert(middle.target==nil and middle.pos.x==90 and middle.targetPosition.x==-10 and middle.targetPosition.y==20)
chase.advance(middle,.2,chase.players(),active)
assert(middle.pos.x==90 and middle.vx==0)
vehicles[1] = vehicle(81,80,70)
chase.advance(middle,1,chase.players(),active)
assert(middle.targetPosition.x==20 and middle.targetPosition.y==40 and middle.pos.x<90)
vehicles[0] = nil
chase.advance(middle,.1,chase.players(),active)
assert(middle.targetPosition.x==80 and middle.targetPosition.y==70)
vehicles[1] = nil
local x, y = middle.pos.x, middle.pos.y
chase.advance(middle,.1,chase.players(),active)
assert(middle.targetPosition==nil and middle.pos.x==x and middle.pos.y==y)

local field = require('common/tornadoPursuitWindField')
local stormWind = {x=0,y=0,z=0,radius=50,limitSquared=275^2,wind=68,spin=1,
  gust=.92,gustX=0,gustY=0,vx=0,vy=0}
local still = field.sample(vec3(0,-40,0),{stormWind})
assert(still.x>0 and still.y>0 and still.z>0)
stormWind.vx=20
local advancing = field.sample(vec3(0,-40,0),{stormWind})
assert(advancing.x>still.x and advancing.y==still.y)
stormWind.vx, stormWind.coreX, stormWind.coreY = 0, 33, -19
local center = field.sample(vec3(0,0,0),{stormWind})
assert(center.x==33 and center.y==-19 and center.z>0)
local rim = field.sample(vec3(0,-40,0),{stormWind})
assert(rim.x==still.x and rim.y==still.y)
local outside, influence = field.sample(vec3(276,0,0),{stormWind})
assert(influence==0 and outside.x==0 and outside.y==0 and outside.z==0)

vehicles[0] = vehicle(31,0,0)
local timed = config.sanitize({motion='stationary', duration=40})
local fading = chase.create(4,timed,chase.players(),{},0,100,5)
chase.advance(fading,35,chase.players(),{})
assert(fading.rope==0)
chase.advance(fading,5,chase.players(),{})
assert(math.abs(fading.rope-.5)<1e-8)
chase.advance(fading,5,chase.players(),{})
assert(fading.rope==1)
local unlimited = chase.create(5,config.sanitize({duration=0,motion='stationary'}),chase.players(),{},0,100,0)
chase.advance(unlimited,1800,chase.players(),{})
assert(unlimited.rope==0)
print('Preset, distance, timing, chase, midpoint, shared wind and dissipation checks passed.')
