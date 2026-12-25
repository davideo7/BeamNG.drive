-- Run from the Destructible World folder with luajit tests/airborne.lua.
package.path = 'mod/lua/?.lua;'..package.path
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
assert(world.classify('offroad_roadbed.dae',15,4,1).id=='ground')
assert(world.classify('offroad_shed_foundation.dae',14,7,1).id=='bridge')
local function material(name,dx,dy,dz)
  return world.materialFor(assert(world.classify(name,dx,dy,dz)),name)
end
assert(material('wood_picket_fence.dae',2,.14,1).fragment=='splinter')
assert(material('chainlink_fence.dae',2,.12,2).behavior=='hinge')
assert(material('eca_guardrail1.dae',2.4,.5,1).spanAngle<material('chainlink_fence.dae',2,.12,2).spanAngle)
assert(material('concrete_wall.dae',7,.3,3).yield>material('brick_wall.dae',7,.3,3).yield)
assert(material('window_standalone.dae',1,.2,2).fragment=='glassShard')
assert(world.classify('concrete_road_barrier_a.dae',3,.75,1.2).id=='concrete_barrier')
local tree = {shape='oak_large.dae',treeFailure='snap',impactPoint=v(0,0,1.3)}
assert(world.fractureHeight(tree,v(0,0,0),14)==1.3)
tree.shape='tree_group_low.dae'
assert(world.fractureHeight(tree,v(0,0,0),14)==nil)
local up = v(0,0,1)
local post = {pos0=v(0,0,0),Z0=up,wmin=v(-.5,-.1,-.4),wmax=v(.5,.1,3.1)}
local car = {c=v(0,0,1),axisX=x,axisY=y,axisZ=up,half=v(.9,2,.65)}
assert(world.streetPostContact(car,post).z==1)
car.c.x=.89
assert(world.streetPostContact(car,post)==nil)
car.c=v(0,0,4)
assert(world.streetPostContact(car,post)==nil)
tree.shape,tree.treeFailure='oak_large.dae','uproot'
assert(world.fractureHeight(tree,v(0,0,0),14)==nil)
print('Airborne roof and wall trajectories and off-road asset classification passed.')
