-- How an object comes apart: scaled copies of its own mesh that fall separately, and
-- loose boards, bricks, shards and branches from the mod's art folder.
-- DW: state and functions shared by the parts of this mod.
return function(DW)
local abs, min, max, sqrt, sin, cos, floor, ceil, random, pi = math.abs, math.min, math.max, math.sqrt, math.sin, math.cos, math.floor, math.ceil, math.random, math.pi
local settings, effects, construction = DW.settings, DW.effects, DW.construction
local V, add, sub, mul, dot, cross, len, norm, flat, clamp, UP = DW.V, DW.add, DW.sub, DW.mul, DW.dot, DW.cross, DW.len, DW.norm, DW.flat, DW.clamp, DW.UP
local getScaleVec = DW.getScaleVec
local ART = '/art/destructibleWorld/'
local SPAWNS_PER_FRAME = 12   -- creating an object costs far more than moving one
local MAX_QUEUED = 140
local NEAR, FAR = 80, 160     -- m to the closest player: full detail, no loose pieces at all

local function between(a, b) return a+(b-a)*random() end
local function sign() return random() < .5 and -1 or 1 end

-- half: half length, width and thickness at scale 1. life: seconds before a piece sinks away.
local loose = {
  plank    = { shapes = { 'plankPine', 'plankGrey', 'plankDark' }, half = { .5, .06, .013 }, life = 28, drag = .7 },
  white    = { shapes = { 'plankWhite' }, half = { .5, .06, .013 }, life = 28, drag = .7 },
  red      = { shapes = { 'plankRed' }, half = { .5, .06, .013 }, life = 28, drag = .7 },
  splinter = { shapes = { 'splinterA', 'splinterB', 'splinterC' }, half = { .19, .02, .008 }, life = 6, drag = .85 },
  concrete = { shapes = { 'concreteA', 'concreteB', 'concreteC' }, half = { .20, .15, .10 }, life = 24 },
  rebar    = { shapes = { 'rebarA', 'rebarB' }, half = { .25, .17, .095 }, life = 32 },
  slab     = { shapes = { 'slabA', 'slabB' }, half = { .42, .30, .043 }, life = 32 },
  brick    = { shapes = { 'brickA', 'brickB', 'brickC' }, half = { .105, .05, .032 }, life = 24 },
  clump    = { shapes = { 'clumpA', 'clumpB' }, half = { .30, .12, .053 }, life = 32 },
  sheet    = { shapes = { 'sheetA' }, half = { .5, .31, .06 }, life = 30, drag = .8 },
  painted  = { shapes = { 'sheetB', 'sheetC' }, half = { .42, .25, .055 }, life = 30, drag = .8 },
  rail     = { shapes = { 'rail' }, half = { .55, .155, .10 }, life = 32 },
  glass    = { shapes = { 'glassA', 'glassB', 'glassC', 'glassD' }, half = { .08, .045, .003 }, life = 12 },
  leafy    = { shapes = { 'branchLeafy', 'branchTwig' }, half = { .5, .3, .06 }, life = 25, drag = .9 },
  fir      = { shapes = { 'branchFir' }, half = { .5, .3, .09 }, life = 25, drag = .9 },
}
local heaps = { 'rubbleHeap', 'brickHeap', 'lumberHeap' }

-------------------------------------------------------------------- one break
local function word(name, list)
  for _, w in ipairs(list) do if name:find(w, 1, true) then return true end end
  return false
end

-- Everything the pieces of one break have in common. rec.brokenAt tells it from a later break.
local function open(rec, dir, speed)
  local lo, hi = rec.wmin, rec.wmax
  local distance = effects.distance(V((lo.x+hi.x)*.5, (lo.y+hi.y)*.5, lo.z)) or 0
  local energy = .5*(rec.impactVehicle and DW.vehMass[rec.impactVehicle] or 1500)*speed*speed
  local ratio = energy/max(1, DW.strength(rec))
  local detail = settings.debrisDetail or 1
  if distance > FAR then detail = 0 elseif distance > NEAR then detail = detail*.5 end
  local point = rec.impactPoint or rec.windPoint or V((lo.x+hi.x)*.5, (lo.y+hi.y)*.5, lo.z+min(1, (hi.z-lo.z)*.5))
  local site = {
    rec = rec, at = rec.brokenAt, dir = dir, side = V(-dir.y, dir.x, 0), speed = speed, ratio = ratio, distance = distance,
    detail = detail*(rec.breakSource == 'wind' and .45 or 1), power = clamp(.65+.3*math.log(max(1, ratio)), .65, 1.6),
    name = rec.shape:lower():match('([^/\\]+)$') or '', material = effects.materialOf(rec), z = lo.z, h = hi.z-lo.z,
    point = V(clamp(point.x, lo.x, hi.x), clamp(point.y, lo.y, hi.y), clamp(point.z, lo.z+.04, hi.z)),
  }
  rec.site, rec.sheds = site, nil
  return site
end

-- The object was repaired, or broke a second time, while pieces were still waiting.
local function over(site)
  local rec = site.rec
  return rec.brokenAt ~= site.at or not site.standing and (not rec.broken or rec.repairing)
end

local function amount(site, count) return floor(count*site.detail*site.power+random()) end

-------------------------------------------------------------------- queue
local queue, queued, level = {}, 0, nil
local spawnedAt, spawned = -1, 0

local function create(site, spec)
  local kind = loose[spec.kind]
  local s = spec.scale
  local shape = kind.shapes[random(#kind.shapes)]
  local X = spec.along
  if not X then
    local a = random()*2*pi
    X = V(cos(a), sin(a), 0)
  end
  local Y = cross(UP, X)
  -- Mirrored and turned copies of the same few meshes do not look alike.
  local x, y = X, Y
  if random() < .5 then x, y = mul(X, -1), mul(Y, -1) end
  local obj = DW.spawnClone(ART..shape..'.dae', spec.p, x, y, UP, s)
  if not obj then return end
  local theta = spec.theta or random()*2*pi
  DW.debrisList[#DW.debrisList+1] = { obj = obj, kind = 'fling', fragment = spec.kind, owner = site.rec, site = site, light = true,
    pivot = spec.p, offset = V(), disp = V(), axis = Y, X0 = x, Y0 = y, Z0 = UP, vel = spec.vel, theta = theta, yaw = 0,
    omega = spec.omega or between(2.5, 8)*sign(), yawRate = spec.yawRate or between(-2.5, 2.5),
    reach = kind.half[1]*s.x, halfH = kind.half[3]*s.z, age = 0, expire = spec.life or kind.life*between(.85, 1.2),
    bornAt = DW.simTime, h = .5, zmin0 = site.z, groundZ = site.ground or site.z, unplaced = true, nextGroundProbe = .2,
    windDrag = kind.drag }
end

local function flush()
  if queued == 0 then return end
  if level ~= DW.grid then queue, queued = {}, 0 return end -- another level, or this one was scanned again
  if spawnedAt ~= DW.simTime then spawnedAt, spawned = DW.simTime, 0 end
  local kept, before = 0, spawned
  for i = 1, queued do
    local spec = queue[i]
    if spec.at > DW.simTime or spawned >= SPAWNS_PER_FRAME then
      kept = kept+1
      queue[kept] = spec
    elseif not over(spec.site) then
      spawned = spawned+1
      pcall(create, spec.site, spec) -- one that fails must not come up again in the next frame
    end
  end
  for i = kept+1, queued do queue[i] = nil end
  queued = kept
  if spawned > before then DW.trimDebris() end
end

-- spec: kind, p, scale, vel, and optionally along, theta, omega, yawRate, life, delay
local function throw(site, spec)
  if level ~= DW.grid then queue, queued, level = {}, 0, DW.grid end
  if queued >= MAX_QUEUED then return end
  spec.site, spec.at = site, DW.simTime+(spec.delay or 0)
  queued = queued+1
  queue[queued] = spec
end

-------------------------------------------------------------------- scattering
-- A velocity away from the hit. Pieces leave ahead of the car and to its sides, so
-- that they do not start inside it.
local function kick(site, share)
  local v = clamp(site.speed*share, .8, 15)
  local ahead, aside = v*between(.45, 1.15), v*between(.12, .62)*sign()
  return V(site.dir.x*ahead+site.side.x*aside, site.dir.y*ahead+site.side.y*aside, min(5, v*between(.12, .5)+between(.2, 1)))
end

local function even(s) return V(s, s, s) end

-- count pieces from around the point of impact
local function spray(site, kind, count, share, low, high, spread, extra)
  local rec, lo, hi = site.rec, site.rec.wmin, site.rec.wmax
  for _ = 1, amount(site, count) do
    local across = between(-1, 1)*(spread or .35)
    local p = V(clamp(site.point.x+site.side.x*across, lo.x, hi.x)+site.dir.x*.25, clamp(site.point.y+site.side.y*across, lo.y, hi.y)+site.dir.y*.25,
      clamp(site.point.z+between(-.4, .5)*(spread or .35), lo.z+.08, max(lo.z+.08, hi.z)))
    local spec = { kind = kind, p = p, scale = even(between(low, high)), vel = kick(site, share) }
    if extra then for k, v in pairs(extra) do spec[k] = v end end
    throw(site, spec)
  end
end

-- A point of the object's box; u, v and w run from 0 to 1.
local function inside(rec, u, v, w)
  local fp = rec.fp
  local a, b = (u*2-1)*fp.ha, (v*2-1)*fp.hb
  return V(fp.c.x+fp.a.x*a+fp.b.x*b, fp.c.y+fp.a.y*a+fp.b.y*b, rec.wmin.z+w*(rec.wmax.z-rec.wmin.z))
end

-------------------------------------------------------------------- copies of the object
-- A copy of the whole mesh squeezed into part of its box. Fences, walls and crates repeat
-- themselves, so a small copy looks like a piece of the large one.
local function part(rec, u0, u1, v0, v1, w0, w1)
  local fp, Z = rec.fp, rec.wmax.z-rec.wmin.z
  local piece = setmetatable({}, { __index = rec })
  local c = inside(rec, (u0+u1)*.5, (v0+v1)*.5, 0)
  local ha, hb = fp.ha*(u1-u0), fp.hb*(v1-v0)
  piece.fp = { c = V(c.x, c.y, 0), a = fp.a, b = fp.b, ha = ha, hb = hb, maxDim = 2*max(ha, hb) }
  local rx, ry = abs(fp.a.x)*ha+abs(fp.b.x)*hb, abs(fp.a.y)*ha+abs(fp.b.y)*hb
  piece.wmin, piece.wmax = V(c.x-rx, c.y-ry, rec.wmin.z+w0*Z), V(c.x+rx, c.y+ry, rec.wmin.z+w1*Z)
  -- Keep the mesh's own origin in the same place relative to its box.
  local low = inside(rec, 0, 0, 0)
  local from = sub(rec.pos0, low)
  local a, b = dot(from, fp.a)*(u1-u0), dot(from, fp.b)*(v1-v0)
  local corner = inside(rec, u0, v0, w0)
  piece.pos0 = V(corner.x+fp.a.x*a+fp.b.x*b, corner.y+fp.a.y*a+fp.b.y*b, corner.z+from.z*(w1-w0))
  local s = rec.kind == 'static' and getScaleVec(rec.obj) or rec.scale
  piece.partScale = V(s.x*(u1-u0), s.y*(v1-v0), s.z*(w1-w0))
  piece.whole = rec.whole or rec
  return piece
end

-- Copies can only be cut from an upright object whose box follows its own axes.
local function divisible(rec)
  local fp = rec.fp
  return rec.pos0 and rec.X0 and rec.Z0.z > .995 and dot(rec.X0, fp.a) > .99 and dot(rec.Y0, fp.b) > .99 and fp.ha > .01 and fp.hb > .01
end

-- Where along the object it was struck, 0-1, and which of its axes is the long one.
local function struck(site)
  local fp = site.rec.fp
  local axis, reach, long = fp.a, fp.ha, true
  if fp.hb > fp.ha then axis, reach, long = fp.b, fp.hb, false end
  return clamp(.5+dot(sub(site.point, fp.c), axis)/(2*reach), 0, 1), long, axis, 2*reach
end

local function span(rec, long, a, b, w0, w1)
  if long then return part(rec, a, b, 0, 1, w0 or 0, w1 or 1) end
  return part(rec, 0, 1, a, b, w0 or 0, w1 or 1)
end

-- Two halves that part where the object was hit. The broken ends swing away from the car.
local function halves(site)
  local rec = site.rec
  local at, long, axis = struck(site)
  at = clamp(at+between(-.06, .06), .34, .66)
  local turn = dot(cross(UP, axis), site.dir) >= 0 and 1 or -1
  local a, b = span(rec, long, 0, at-.012), span(rec, long, at+.012, 1)
  a.yawSpin, b.yawSpin = turn*between(.10, .42), -turn*between(.10, .42)
  a.pushScale, b.pushScale = between(.7, 1.05), between(.95, 1.35)
  return { a, b }
end

local crateNames = { 'crate', 'wood_box', 'woodbox', 'wooden_box', 'woodenbox' }
local rigidNames = { 'log', 'firewood', 'woodpile', 'wood_pile', 'ladder', 'plank', 'pole' }

-- The four sides and the lid of a crate, each a flattened copy of it.
local function sides(site)
  local rec = site.rec
  local fp = rec.fp
  local t = clamp(.022/max(.1, min(fp.ha, fp.hb)), .02, .09)
  local list = { part(rec, 0, t, 0, 1, 0, 1), part(rec, 1-t, 1, 0, 1, 0, 1), part(rec, t, 1-t, 0, t, 0, 1), part(rec, t, 1-t, 1-t, 1, 0, 1),
    part(rec, 0, 1, 0, 1, 1-t, 1) }
  local out = { mul(fp.a, -1), fp.a, mul(fp.b, -1), fp.b, V() }
  for i, piece in ipairs(list) do
    piece.behavior, piece.fling, piece.lift = 'fling', between(.25, .5), between(.5, 2)+(i == 5 and 1.5 or 0)
    piece.kickX, piece.kickY = out[i].x*between(1, 2.4), out[i].y*between(1, 2.4)
  end
  return list
end

-- A thin wall breaks into slabs. Bricks where it was hit hard come down loose instead.
local function slabs(site)
  local rec = site.rec
  local at, long, axis, length = struck(site)
  local brick = rec.material == construction.masonry
  local columns = clamp(floor(length/(brick and 2.4 or 1.5)+.5), brick and 2 or 1, 5)
  local rows = (site.h > 1.5 and not brick) and 2 or 1
  local hole = brick and clamp(.45+.5*site.power, .6, 2.4)/length or 0
  local turn = dot(cross(UP, axis), site.dir) >= 0 and 1 or -1
  local list, edge = {}, 0
  for i = 1, columns do
    local stop = i == columns and 1 or (i+between(-.16, .16))/columns
    local a, b = edge, stop
    edge = stop
    -- Leave out what the bricks replace
    if a < at+hole and b > at-hole then
      if at-hole-a > b-at-hole then b = at-hole else a = at+hole end
    end
    if (b-a)*length > .35 then
      local off = (a+b)*.5-at
      local level = rows == 2 and between(.4, .6) or 1
      local lower = span(rec, long, a, b, 0, level)
      lower.yawSpin, lower.pushScale = (off > 0 and -1 or 1)*turn*between(.03, .26), between(.65, 1.3)*max(.45, 1-abs(off))
      lower.behavior = 'topple'
      list[#list+1] = lower
      if rows == 2 then
        local upper = span(rec, long, a, b, level, 1)
        upper.behavior, upper.fling, upper.lift = 'fling', between(.10, .24), between(0, .6)
        upper.slowTurn = true
        list[#list+1] = upper
      end
    end
  end
  site.hole = hole > 0 and { at = at, half = hole, long = long, length = length } or nil
  return list
end

-- A boulder splits into smaller ones.
local function lumps(site)
  local rec, list = site.rec, {}
  local u, v = between(.4, .6), between(.4, .6)
  for i, box in ipairs({ { 0, u, 0, v }, { u, 1, 0, v*.9 }, { 0, u*.9, v, 1 }, { u, 1, v, 1 } }) do
    local piece = part(rec, box[1], box[2], box[3], box[4], 0, between(.45, .8))
    local out = norm(flat(sub(piece.fp.c, rec.fp.c)))
    piece.behavior, piece.fling, piece.lift, piece.slowTurn = 'fling', between(.08, .2), between(0, .8), true
    piece.kickX, piece.kickY = out.x*between(.5, 1.6), out.y*between(.5, 1.6)
    list[i] = piece
  end
  return list
end

-- The copies a broken object is replaced by, or nil when it stays in one piece.
local function parts(site)
  local rec = site.rec
  if site.detail < .2 or not divisible(rec) then return end
  local id, fp, speed = rec.cat.id, rec.fp, site.speed
  local vehicle = rec.breakSource == 'vehicle'
  local length, thin = 2*max(fp.ha, fp.hb), 2*min(fp.ha, fp.hb)
  if id == 'fence' then
    if rec.material ~= construction.wire and site.material == 'wood' and vehicle and speed > 6 and length > 1.4 and thin < .8 then return halves(site) end
  elseif id == 'prop' and site.material == 'wood' and speed > (vehicle and 5 or 30) and not word(site.name, rigidNames) then
    if word(site.name, crateNames) and thin > .3 and site.h > .3 then return sides(site) end
    if vehicle and length > .9 then return halves(site) end
  elseif id == 'wall' then
    if thin < .9 and site.h > .5 and length > .8 and length < 24 then return slabs(site) end
  elseif id == 'rock' or id == 'cliff' then
    if length < (id == 'rock' and 5 or 14) then return lumps(site) end
  end
end

-------------------------------------------------------------------- collapsing buildings
local boardNames = { 'shed', 'shack', 'barn', 'cabin', 'hut', 'wood', 'timber', 'stall', 'gazebo', 'outhouse', 'log' }
local tinNames = { 'metal', 'tin', 'steel', 'container', 'carport', 'hangar', 'silo', 'garage', 'portapotty', 'booth', 'kiosk', 'canopy', 'shelter' }
local brickNames = { 'brick', 'masonry', 'chimney' }

local function contentsOf(site)
  local name = site.name
  if site.rec.cat.id == 'cliff' then return 'rubbleHeap', { 'concrete' } end
  if site.rec.cat.massive and not word(name, { 'wood' }) then return 'rubbleHeap', { 'slab', 'concrete', 'concrete', 'rebar' } end
  if word(name, boardNames) then return 'lumberHeap', { 'plank', 'plank', name:find('red', 1, true) and 'red' or 'plank', 'sheet' } end
  if site.rec.material == construction.masonry or word(name, brickNames) then return 'brickHeap', { 'clump', 'brick', 'clump', 'slab', 'brick' } end
  if word(name, tinNames) then return 'lumberHeap', { 'sheet', 'painted', 'plank', 'sheet' } end
  return 'rubbleHeap', { 'slab', 'concrete', 'plank', 'slab', 'rebar', 'clump' }
end

-- Heaps are modelled at two sizes. Several of them side by side cover a large footprint, so
-- that the bricks and boards in them keep roughly their real size.
local function pile(site, stem, height, seconds, delay)
  local rec = site.rec
  local fp = rec.fp
  local ha, hb = fp.ha*1.08+.25, fp.hb*1.08+.25
  local small = max(ha, hb) < 3 or min(ha, hb) < 1.6
  local model, tall, reach = small and 1.5 or 4.5, small and .5 or 1, small and 2.1 or 7
  local na, nb = ceil(ha/reach-.01), ceil(hb/reach-.01)
  local most = max(ha, hb) > 21 and 12 or 6
  while na*nb > most do if na > nb then na = na-1 else nb = nb-1 end end
  local ea, eb = ha/na, hb/nb
  -- Neighbours overlap a little, which hides the gap between their ragged edges.
  local sa, sb = ea*(na > 1 and 1.15 or 1)/model, eb*(nb > 1 and 1.15 or 1)/model
  for i = 1, na do
    for j = 1, nb do
      local a, b = -ha+(2*i-1)*ea, -hb+(2*j-1)*eb
      local base = V(fp.c.x+fp.a.x*a+fp.b.x*b, fp.c.y+fp.a.y*a+fp.b.y*b, rec.wmin.z)
      local X = mul(fp.a, sign())
      local Y = cross(UP, X)
      local tallness = height/tall*(na*nb > 1 and between(.8, 1.1) or 1)
      local obj = DW.spawnClone(ART..stem..(small and 'Small' or '')..'.dae', add(base, V(0, 0, -height*1.3)), X, Y, UP, V(sa, sb, tallness))
      if obj then
        DW.debrisList[#DW.debrisList+1] = { obj = obj, kind = 'rise', owner = rec.whole or rec, pivot = base, offset = V(), disp = V(0, 0, -height*1.3),
          X0 = X, Y0 = Y, Z0 = UP, axis = V(1, 0, 0), theta = 0, yaw = 0, age = 0, h = height*1.25, zmin0 = rec.wmin.z, riseTime = seconds, delay = delay,
          halfWidth = max(.5, min(ea, eb)), unplaced = true, bornAt = DW.simTime }
      end
    end
  end
end

-- The roof ends up in two broken halves on top of the heap. They come up out of the ground
-- behind the walls while the building goes down.
local function roof(site, height, seconds, delay)
  local rec = site.rec
  local fp = rec.fp
  local long = fp.ha >= fp.hb
  local thick = clamp(.32/site.h, .04, .16)
  for i = 0, 1 do
    local a, b = i*.5+.03+between(0, .03), i*.5+.47-between(0, .03)
    local piece = long and part(rec, a, b, .07, .93, 0, thick) or part(rec, .07, .93, a, b, 0, thick)
    local c = piece.fp.c
    local pivot = V(c.x+between(-.3, .3), c.y+between(-.3, .3), rec.wmin.z)
    local lift = height*between(.55, .8)
    local obj = DW.spawnClone(rec.shape, add(piece.pos0, V(0, 0, -site.h)), rec.X0, rec.Y0, rec.Z0, piece.partScale)
    if obj then
      -- Tilted outwards, down the side of the heap
      local lean = V((long and fp.a.x or fp.b.x)*(i*2-1)+between(-.5, .5), (long and fp.a.y or fp.b.y)*(i*2-1)+between(-.5, .5), 0)
      DW.debrisList[#DW.debrisList+1] = { obj = obj, kind = 'rise', owner = rec, pivot = pivot, offset = add(sub(piece.pos0, V(c.x, c.y, rec.wmin.z)), V(0, 0, lift)),
        disp = V(0, 0, -height*2.2), X0 = rec.X0, Y0 = rec.Y0, Z0 = rec.Z0, axis = norm(cross(UP, lean)), theta = between(.06, .17), yaw = between(-.12, .12),
        age = 0, h = height*2+.4, zmin0 = rec.wmin.z, riseTime = seconds, delay = delay, halfWidth = max(.5, min(piece.fp.ha, piece.fp.hb)),
        unplaced = true, bornAt = DW.simTime }
    end
  end
end

-- Seconds a building of height h takes to come down: slower than free fall, as the walls resist.
local function collapseTime(h) return clamp(sqrt(h*.45), .7, 5) end

-- What is left standing in the middle, and the outer walls that fall one after another.
-- Returns the copies, or nil when the building just goes down in one piece.
local function shell(site)
  local rec = site.rec
  local fp, h = rec.fp, site.h
  if site.detail < .2 or rec.cat.massive or not divisible(rec) or min(fp.ha, fp.hb) < .6 or h < 1.6 or h > 14 or fp.maxDim > 32 then return end
  local ta, tb = clamp(.07/fp.ha, .012, .06), clamp(.07/fp.hb, .012, .06)
  local core = part(rec, 0, 1, 0, 1, 0, 1)
  core.behavior = 'crumble'
  local list, seconds = { core }, collapseTime(h)
  -- The walls stand hidden inside the building, below the eaves, so that nothing changes
  -- shape at the moment it breaks. They tip out of it as it goes down.
  local ga, gb = .1/fp.ha+.03, .1/fp.hb+.03
  local top = h > 3 and .58 or .72
  local walls = { { part(rec, ga, ga+ta, gb, 1-gb, 0, top), mul(fp.a, -1) }, { part(rec, 1-ga-ta, 1-ga, gb, 1-gb, 0, top), fp.a },
    { part(rec, ga+ta, 1-ga-ta, gb, gb+tb, 0, top), mul(fp.b, -1) }, { part(rec, ga+ta, 1-ga-ta, 1-gb-tb, 1-gb, 0, top), fp.b } }
  for _, w in ipairs(walls) do
    local wall, out = w[1], w[2]
    local facing = dot(out, site.dir)
    wall.behavior = 'topple'
    -- The side that was hit goes in with the vehicle. A tall wall folds over the heap
    -- instead of reaching far into the street.
    local inward = facing < -.5 or (h > 5 and facing < .5) or (h > 8)
    wall.fallTo = inward and mul(out, -1) or out
    wall.delay = facing < -.5 and 0 or seconds*between(.05, .34)+(facing > .5 and .12 or 0)
    wall.pushScale = between(.5, .9)
    wall.yawSpin = between(-.16, .16)
    wall.sag = inward and 0 or min(.2*h, .8)
    wall.lieAt = inward and clamp(.16*h, .15, 1.1)*.35 or 0
    list[#list+1] = wall
  end
  return list
end

-- Heap, roof and loose pieces of a building that comes down.
local function collapse(site, whole)
  local rec = site.rec
  local fp, h = rec.fp, site.h
  local seconds = collapseTime(h)
  local stem, contents = contentsOf(site)
  local height = clamp(h*.16, .15, clamp(fp.maxDim*.05, 1.1, 3))
  if site.detail > 0 and rec.breakSource == 'wind' then site.detail = max(site.detail, .6*(settings.debrisDetail or 1)) end
  pile(site, stem, height, seconds*.85, seconds*.22)
  if not whole then roof(site, height, seconds*.55, seconds*.5) end
  local longest = max(fp.ha, fp.hb)
  for i = 1, amount(site, min(5+1.2*longest, 14)) do
    -- Shed from the walls on the way down, later ones from lower down.
    local kind = contents[(i-1)%#contents+1]
    local when = seconds*.8*random()
    local along, face = between(.08, .92), random(4)
    local p = inside(rec, face == 1 and 0 or face == 2 and 1 or along, face == 3 and 0 or face == 4 and 1 or along, clamp((1-(when/seconds)^2)*between(.45, .95), .08, .95))
    local away = norm(flat(sub(p, V(fp.c.x, fp.c.y, p.z))))
    local out = between(1, 3.6)
    local scale = even(between(.8, 1.35)*clamp(h*.3, .8, 1.5))
    if kind == 'plank' or kind == 'red' then scale = V(min(h*.5, between(1.1, 2.4)), between(.9, 1.4), between(1, 1.6)) end
    if kind == 'brick' then scale = even(1) end
    if kind == 'clump' then scale = even(between(.9, 1.4)) end
    throw(site, { kind = kind, p = p, scale = scale, delay = when, vel = V(away.x*out+site.dir.x*1.2, away.y*out+site.dir.y*1.2, between(-.5, 2)) })
  end
end

-------------------------------------------------------------------- loose pieces by material
local conifers = { 'fir', 'pine', 'spruce', 'cedar', 'cypress', 'redwood', 'hemlock', 'juniper', 'larch', 'conifer', 'sequoia' }
local bare = { 'palm', 'cactus', 'dead', 'stump', 'bamboo', 'log' }

local function foliage(site)
  if word(site.name, bare) then return end
  return word(site.name, conifers) and 'fir' or 'leafy'
end

local function boards(site)
  if site.name:find('white', 1, true) or site.name:find('picket', 1, true) and site.name:find('paint', 1, true) then return 'white' end
  return site.name:find('red', 1, true) and 'red' or 'plank'
end

-- Pickets and boards knocked out of the panel around the impact. They start upright where
-- they stood and fall over the way they were hit.
local function pickets(site)
  local rec, h = site.rec, min(site.h, 2.4)
  local at, long, _, length = struck(site)
  local n = amount(site, min(4+length*.8, 8))
  local kind = boards(site)
  local reach = min(.5, (.35+.05*site.speed)/length)
  for i = 1, n do
    local u = clamp(at+((i-.5)/n*2-1)*reach+between(-.03, .03), .02, .98)
    local tall = h*between(.55, .95)
    local p = long and inside(rec, u, .5, 0) or inside(rec, .5, u, 0)
    p.x, p.y, p.z = p.x+site.dir.x*.12, p.y+site.dir.y*.12, rec.wmin.z+tall*.5+.03
    local near = 1-.55*abs(u-at)/max(reach, .01)
    throw(site, { kind = kind, p = p, scale = V(tall, between(.8, 1.25), between(.7, 1)), along = site.dir, theta = -pi/2,
      omega = between(1.5, 6)*near, yawRate = between(-2.5, 2.5), vel = mul(kick(site, .62), near) })
  end
end

local function bricks(site)
  local hole, rec = site.hole, site.rec
  if hole then
    -- The struck part of the wall: loose bricks at the height they were laid
    for _ = 1, amount(site, clamp(12*hole.half*hole.length, 13, 18)) do
      local u, w = clamp(hole.at+between(-1, 1)*hole.half, .02, .98), between(.08, .95)
      local p = hole.long and inside(rec, u, .5, w) or inside(rec, .5, u, w)
      throw(site, { kind = random() < .5 and 'clump' or 'brick', p = add(p, mul(site.dir, .12)), scale = even(between(.95, 1.25)),
        vel = add(mul(kick(site, .30), between(.4, 1)), V(0, 0, -.4)), omega = between(1, 5)*sign() })
    end
    local width = 2*hole.half*hole.length
    -- The heap covers the gap and lies a little behind it.
    local lo, hi = clamp(hole.at-hole.half, 0, 1), clamp(hole.at+hole.half, 0, 1)
    local middle = span(rec, hole.long, lo, hi)
    local fp = middle.fp
    if hole.long then fp.hb = max(fp.hb, min(.9, site.h*.35)) else fp.ha = max(fp.ha, min(.9, site.h*.35)) end
    fp.c = add(fp.c, mul(site.dir, min(.5, site.h*.2)))
    pile({ rec = middle }, 'brickHeap', clamp(site.h*.17*min(1, width), .12, .5), .55, .12)
  else
    spray(site, 'brick', 4, .3, .9, 1.15, .4)
  end
end

local function scatter(site)
  if site.detail <= 0 then return end
  local rec, material, id = site.rec, site.material, site.rec.cat.id
  local vehicle, speed = rec.breakSource == 'vehicle', site.speed
  if rec.material == construction.glass then
    -- The whole pane lets go at once.
    local fp = rec.fp
    for _ = 1, amount(site, clamp(7*2*max(fp.ha, fp.hb)*site.h, 7, 16)) do
      local p = inside(rec, between(.05, .95), between(.05, .95), between(.08, .95))
      throw(site, { kind = 'glass', p = add(p, mul(site.dir, .1)), scale = V(between(.7, 1.9), between(.8, 1.9), 1), vel = mul(kick(site, .34), between(.25, 1)),
        omega = between(2, 9)*sign() })
    end
  elseif rec.cat.trunk or id == 'vegetation' then
    local kind = foliage(site)
    local lo, hi, h = rec.wmin, rec.wmax, site.h
    if rec.cat.trunk and vehicle then
      spray(site, 'splinter', 5, .5, 1.2, 2.6, .2)
      if h > 5 then spray(site, 'plank', 1, .3, .5, .9, .15) end
    end
    if kind then
      for _ = 1, amount(site, rec.cat.trunk and clamp(h*.45, 2, 5) or 3) do
        local w = rec.cat.trunk and between(.35, .75) or between(.3, .8)
        local p = V((lo.x+hi.x)*.5+(hi.x-lo.x)*between(-.3, .3), (lo.y+hi.y)*.5+(hi.y-lo.y)*between(-.3, .3), lo.z+h*w)
        local s = rec.cat.trunk and clamp(h*.12, .7, 1.7)*between(.75, 1.25) or clamp(h*.5, .35, .9)*between(.8, 1.2)
        throw(site, { kind = kind, p = p, scale = even(s), vel = mul(kick(site, rec.cat.trunk and .12 or .35), between(.5, 1)), omega = between(.6, 2.6)*sign() })
      end
      rec.sheds = rec.cat.trunk and kind or nil
    end
  elseif material == 'wood' then
    if id == 'fence' then
      if speed > 5 or not vehicle then pickets(site) end
      spray(site, 'splinter', 4, .6, .8, 1.5)
    elseif rec.cat.scale == 'pole' or id == 'generic_tall' then
      spray(site, 'splinter', 7, .5, 1.3, 3, .2)
      spray(site, 'plank', 1.5, .35, .4, .8, .15)
    else
      local size = clamp(max(site.h, rec.fp.maxDim), .5, 2)
      local kind = boards(site)
      for _ = 1, amount(site, 4) do
        throw(site, { kind = kind, p = add(inside(rec, random(), random(), between(.2, .9)), mul(site.dir, .2)),
          scale = V(size*between(.45, .9), between(.7, 1.2), between(.7, 1.1)), vel = kick(site, .55) })
      end
      spray(site, 'splinter', 4, .6, .7, 1.4)
    end
  elseif material == 'metal' then
    if id == 'guardrail' then
      if vehicle then
        spray(site, 'rail', 1.4, .35, .6, 1, .5)
        spray(site, 'sheet', .8, .4, .25, .4, .3)
      end
    elseif id == 'billboard' or id == 'heavy_prop' then
      spray(site, 'painted', 3, .4, .7, 1.4, .8)
      if id == 'billboard' then rec.sheds = 'painted' end
    elseif rec.material ~= construction.wire and speed > 9 then
      spray(site, 'painted', id == 'sign' and .9 or 1.3, .5, .3, .6, .25)
      if site.h > 3.5 and (word(site.name, { 'lamp', 'light', 'signal' })) then rec.sheds = 'glass' end
    end
  elseif material == 'masonry' then
    if id == 'wall' then
      if rec.material == construction.masonry then bricks(site)
      else
        spray(site, 'rebar', 1.8, .22, .8, 1.3, .8)
        spray(site, 'concrete', 6, .28, .45, 1.2, .9)
        spray(site, 'slab', 1.2, .2, .5, .9, .8)
      end
    elseif id == 'hydrant' then spray(site, 'concrete', 2, .3, .25, .4, .2)
    else
      spray(site, 'concrete', 5, .28, .3, .85, .5)
      if id ~= 'rock' and speed > 15 then spray(site, 'rebar', .8, .22, .5, .8, .4) end
    end
  end
end

-- Chips off a solid object that holds
local function chip(rec, point, dir, speed, count)
  local kind = rec.material and rec.material.fragment
  if not kind or not rec.fp then return end
  local site = open(rec, dir, speed)
  site.power, site.standing = 1, true
  if point then site.point = point end
  kind = kind == 'masonryChip' and (rec.material == construction.masonry and 'brick' or 'concrete') or kind == 'glassShard' and 'glass' or 'splinter'
  spray(site, kind, count, .16, kind == 'concrete' and .18 or .5, kind == 'concrete' and .42 or .8, .3, { life = 9 })
end

-- A long piece hit the ground: branches, panels or lamp glass come off along it.
local function landed(d, p, length)
  local rec = d.owner
  local site, kind = rec and rec.site, rec and rec.sheds
  if not (site and kind) or d.hasShed or over(site) then return end
  d.hasShed = true
  local way = d.fallDir or site.dir
  for _ = 1, amount(site, kind == 'glass' and 5 or 3) do
    local at = kind == 'glass' and between(.32, .42) or between(-.25, .4)
    throw(site, { kind = kind, p = V(p.x+way.x*length*at+between(-.6, .6), p.y+way.y*length*at+between(-.6, .6), p.z+between(.3, 1.1)),
      scale = even(kind == 'glass' and between(.7, 1.3) or kind == 'painted' and between(.8, 1.5) or clamp(length*.11, .6, 1.5)*between(.7, 1.2)),
      vel = V(way.x*between(.5, 2.5)+between(-1.6, 1.6), way.y*between(.5, 2.5)+between(-1.6, 1.6), between(.8, 2.6)) })
  end
end

-------------------------------------------------------------------- first use
-- The game converts a shape and its textures when it first meets them. Do that one shape
-- at a time after the level has loaded, out of sight, instead of all at once in a crash.
local warm = {}
local warmShapes = {}
for _, kind in pairs(loose) do for _, shape in ipairs(kind.shapes) do warmShapes[#warmShapes+1] = shape end end
for _, stem in ipairs(heaps) do warmShapes[#warmShapes+1] = stem; warmShapes[#warmShapes+1] = stem..'Small' end
table.sort(warmShapes)

local function warmUp()
  if warm.obj then DW.deleteObj(warm.obj); warm.obj = nil end
  if warm.level ~= DW.grid then warm.level, warm.next, warm.at = DW.grid, 1, DW.simTime+2 end
  if warm.next > #warmShapes or DW.simTime < warm.at then return end
  local shape = warmShapes[warm.next]
  warm.next, warm.at = warm.next+1, DW.simTime+.1
  if (settings.debrisDetail or 1) <= 0 then return end
  DW.loadDebrisMaterials()
  warm.obj = DW.spawnClone(ART..shape..'.dae', V(0, 0, -3000), V(1, 0, 0), V(0, 1, 0), UP, V(1, 1, 1))
end

-- Leaves nothing behind when the editor opens or the level ends.
local function clear()
  if warm.obj then DW.deleteObj(warm.obj); warm.obj = nil end
  queue, queued = {}, 0
end

local function update()
  warmUp()
  flush()
end

DW.breakup = { open = open, parts = parts, shell = shell, collapse = collapse, collapseTime = collapseTime, scatter = scatter, chip = chip,
  landed = landed, flush = flush, update = update, clear = clear, queued = function() return queued end }
end
