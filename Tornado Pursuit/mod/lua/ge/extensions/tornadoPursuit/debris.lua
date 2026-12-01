local M = {}
local chase = require('ge/extensions/tornadoPursuit/chase')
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

function M.update(storms, players, dt, density, quality)
  local cap = math.floor(density * (quality == 'high' and 28 or quality == 'balanced' and 18 or 9))
  nextScatter, nextGust, nextCheck = nextScatter-dt, nextGust-dt, nextCheck-dt
  for _, s in ipairs(storms) do
    if s.age >= s.delay then
      local radius = s.settings.diameter * .5
      if cap > 0 and nextScatter <= 0 then
        local p = s.pos + vec3((math.random()-.5)*radius*4, (math.random()-.5)*radius*4, 1.5)
        p.z = chase.ground(p.x,p.y,p.z)+1.4
        fragment('branch', p, vec3(0,0,4), 0.44+math.random()*.75, cap)
      end
      if cap > 0 and nextGust <= 0 and s.settings.wind > 42 then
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
      if s.settings.destruction and nextCheck <= 0 then
        for i = #props, 1, -1 do
          local prop = props[i]
          local d = prop.pos - s.pos
          local dist = math.sqrt(d.x*d.x+d.y*d.y)
          local wind = s.settings.wind * math.max(0,1-dist/(radius*3))
          if wind > (prop.model == 'shed' and 54 or 35) then
            remove(prop)
            table.remove(props,i)
            for _ = 1, (prop.model == 'shed' and 8 or 3) do
              fragment('board', prop.pos+vec3(math.random()-.5,math.random()-.5,1+math.random()),
                vec3((math.random()-.5)*16,(math.random()-.5)*16,5+math.random()*7), .65+math.random()*.6, cap)
            end
          end
        end
      end
    end
  end
  if nextScatter <= 0 then nextScatter = .25 + (1-density)*1.2 end
  if nextCheck <= 0 then nextCheck = .18 end
  for i = #objects, 1, -1 do
    local item = objects[i]
    item.life = item.life-dt
    if item.life <= 0 or i > cap then
      remove(item)
      table.remove(objects,i)
    else
      local force = vec3(0,0,-11)
      for _, s in ipairs(storms) do
        if s.age >= s.delay then
          local offset = item.pos - s.pos
          local r = math.sqrt(offset.x*offset.x+offset.y*offset.y)
          local strength = s.settings.wind * math.max(0,1-r/(s.settings.diameter*2.2))
          if strength > 0 and r > 0.1 and offset.z < 95 then
            local tangent = vec3(-offset.y*s.spin,offset.x*s.spin,0) / r
            local inward = vec3(-offset.x,-offset.y,0) / r
            force = force + (tangent*.59+inward*.15+vec3(0,0,.37))*strength
          end
        end
      end
      item.velocity = item.velocity * math.max(0, 1-dt*.37) + force*dt
      item.pos = item.pos + item.velocity*dt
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
