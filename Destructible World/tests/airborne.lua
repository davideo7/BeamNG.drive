-- Run from the Destructible World folder with luajit tests/airborne.lua.
local world = dofile('mod/lua/ge/extensions/destructibleWorld.lua')._test
local function v(x,y,z) return {x=x,y=y,z=z} end
local x, y = v(1,0,0), v(0,1,0)
local function sweep(cx, velocity, bottom, top)
  return world.sweptOBB(v(cx,0,0),x,y,1,1,velocity,v(0,0,0),x,y,3,2,.5,bottom,top,0,4)
end

local enter, leave, normal, speed = sweep(0,v(0,0,-12),7,9)
assert(enter==.25 and leave>.5 and normal.z==-1 and speed==12)
assert(sweep(-8,v(16,0,0),5,7)==nil) -- flies above the roof
assert(sweep(-8,v(48,0,-8),8,9)==nil) -- lands after clearing the building
enter, leave, normal, speed = sweep(-8,v(16,0,0),1,3)
assert(enter==.25 and normal.x==1 and speed==16)
assert(world.classify('eca_offroad_dealership_shed.dae',14,7,5).id=='structure')
assert(world.classify('offroad_roadbed.dae',15,4,1)==nil)
assert(world.classify('offroad_shed_foundation.dae',14,7,1)==nil)
print('Airborne roof and wall trajectories and off-road asset classification passed.')
