local M = {}
local chase = require('ge/extensions/tornadoPursuit/chase')
local field = require('common/tornadoPursuitWindField')
local art = '/art/tornadoPursuit/'
local objects, props = {}, {}
local serial, nextScatter, nextGust, nextCheck = 0, 0, 0, 0
local materialLoaded = false

local function remove(object)
  if scenetree.findObjectById(object.id) then object.shape:delete() end
end

local function spawn(model, p, scale)
  if not materialLoaded then loadJsonMaterialsFile(art..'materials.json'); materialLoaded = true end
  local shape = createObject('TSStatic')
  shape:setField('shapeName', 0, art .. model .. '.dae')
  shape:setField('collisionType', 0, 'None')
  shape:setField('decalType', 0, 'None')
  shape:setField('canSave', 0, '0')
  serial = serial + 1
  shape:setPosition(p)
  shape:setScale(vec3(scale,scale,scale))
  shape:registerObject('tpStormWood'..serial)
  if scenetree.MissionGroup then scenetree.MissionGroup:addObject(shape) end
  return {shape=shape, id=shape:getId(), pos=p, model=model}
end

local function fragment(model, p, velocity, scale, cap)
  if #objects >= cap then return end
  local debris = spawn(model, p, scale)
  debris.velocity, debris.life, debris.angle = velocity, 4 + math.random()*7, math.random()*6.28
  debris.turn = 4 + math.random()*7
  debris.zGround = chase.ground(p.x,p.y,p.z)
  debris.groundTimer = 0
  debris.windTimer = 0
  objects[#objects+1] = debris
end

function M.addDemo(player)
  if not player or not getMissionFilename():lower():find('/east_coast_usa/', 1, true) then return false end
  if #props > 0 then return true end
  local forward = player.vehicle:getDirectionVector()
  local right = vec3(forward.y, -forward.x, 0)
  for i, model in ipairs({'fence','shed','fence'}) do
    local p = player.pos + forward * (15 + i*4) + right * (i-2)*5
    p.z = chase.ground(p.x,p.y,p.z)
    props[#props+1] = spawn(model, p, 1)
  end
  return true
end

function M.clear()
  for _, object in ipairs(objects) do remove(object) end
  for _, prop in ipairs(props) do remove(prop) end
  objects, props = {}, {}
  nextScatter, nextGust, nextCheck = 0, 0, 0
end

function M.endLevel() materialLoaded = false end

function M.update(storms, players, dt, density, quality, fields)
  local cap = math.floor(density * (quality == 'high' and 28 or quality == 'balanced' and 18 or 9))
  nextScatter, nextGust, nextCheck = nextScatter-dt, nextGust-dt, nextCheck-dt
  for _, s in ipairs(storms) do
    if s.age >= s.delay then
      local radius = s.settings.diameter * .5
      if #objects < cap and nextScatter <= 0 then
        local p = s.pos + vec3((math.random()-.5)*radius*4, (math.random()-.5)*radius*4, 1.5)
        p.z = chase.ground(p.x,p.y,p.z)+1.4
        fragment('branch', p, vec3(0,0,4), 0.44+math.random()*.75, cap)
      end
      if #objects < cap and nextGust <= 0 and s.settings.wind*(1-.64*s.rope) > 42 then
        for _, player in ipairs(players) do
          local offset = player.pos-s.pos
          local distance = math.sqrt(offset.x^2+offset.y^2)
          if distance > radius*.85 and distance < radius*4.5 then
            local forward = player.vehicle:getDirectionVector()
            local crosswind = vec3(-offset.y*s.spin,offset.x*s.spin,0):normalized()
            local p = player.pos + forward*(9+math.random()*5) - crosswind*(10+math.random()*8) + vec3(0,0,2+math.random()*4)
            fragment('branch', p, crosswind*(22+math.random()*14)+vec3(0,0,1.8), .76, cap)
            nextGust = 4 + math.random()*10
            break
          end
        end
      end
    end
  end
  if nextScatter <= 0 then nextScatter = .25 + (1-density)*1.2 end
  if nextCheck <= 0 then
    nextCheck = .18
    if #props > 0 then
      local destructive = {}
      for _, f in ipairs(fields) do
        if f.destruction then destructive[#destructive+1] = f end
      end
      for i = #props, 1, -1 do
        local prop = props[i]
        local wind = field.sample(prop.pos, destructive)
        if wind:length() > (prop.model == 'shed' and 54 or 35) then
          remove(prop)
          table.remove(props,i)
          for _ = 1, (prop.model == 'shed' and 8 or 3) do
            fragment('board', prop.pos+vec3(math.random()-.5,math.random()-.5,1+math.random()),
              wind*.18+vec3((math.random()-.5)*7,(math.random()-.5)*7,2+math.random()*4), .65+math.random()*.6, cap)
          end
        end
      end
    end
  end
  for i = #objects, 1, -1 do
    local item = objects[i]
    item.life = item.life-dt
    if item.life <= 0 or i > cap then
      remove(item)
      table.remove(objects,i)
    else
      local pos, vel = item.pos, item.velocity
      item.windTimer = item.windTimer-dt
      if item.windTimer <= 0 then
        item.wind, item.influence = field.sample(pos, fields)
        -- The game engine publishes vortex packets at 20 Hz. Sample fast fragments sooner.
        item.windTimer = math.min(.05, 1.5/math.max(1, vel:length()))
      end
      local wind = item.wind
      local dragStep = dt*(.35+.85*item.influence)
      vel.x = vel.x+(wind.x-vel.x)*dragStep
      vel.y = vel.y+(wind.y-vel.y)*dragStep
      vel.z = vel.z+(wind.z-vel.z)*dragStep-9.81*dt
      pos.x, pos.y, pos.z = pos.x+vel.x*dt, pos.y+vel.y*dt, pos.z+vel.z*dt
      item.groundTimer = item.groundTimer-dt
      if item.groundTimer <= 0 then
        item.groundTimer = .24
        item.zGround = chase.ground(item.pos.x,item.pos.y,item.pos.z)
      end
      if item.pos.z < item.zGround+.12 then
        item.pos.z = item.zGround+.12
        item.velocity.z = math.abs(item.velocity.z)*.32
        item.velocity.x, item.velocity.y = item.velocity.x*.84, item.velocity.y*.84
      end
      item.angle = item.angle+item.turn*dt
      local q = quatFromEuler(item.angle*.68,item.angle*.33,item.angle)
      item.shape:setPosRot(item.pos.x,item.pos.y,item.pos.z,q.x,q.y,q.z,q.w)
    end
  end
end

function M.counts() return #objects, #props end

return M
