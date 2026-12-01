# Destructible World — BeamNG.drive mod

Makes the static world breakable: trees, bushes, fences, signs, poles, lamp
posts, traffic lights, guardrails, concrete barriers, props, walls and small
buildings. Objects break only when the impact energy would realistically break
them:

| You hit… | What happens |
|---|---|
| Wooden fence, bush, small sign, cone, mailbox | Snaps/flies away *before* contact; the car barely notices |
| Lamp post, utility pole, small tree | Real crash (front-end damage, speed loss), then it snaps and topples |
| Guardrail at a shallow angle | Holds; you slide along it like normal |
| Guardrail head-on at speed | Segment tears off |
| Big tree, house, concrete wall at normal speeds | Stops you dead, as in reality (but takes damage) |
| Small shed or wall, hit by a heavy truck | Collapses |
| Lightweight shed, shack, kiosk or booth struck by a wind-thrown vehicle | A high-energy hit on its collision mesh can collapse it and let the vehicle pass through |
| House, boulder, big building, hit by a loaded semi or a tank | Demolished, or badly damaged and finished off with a few more rams |

Hits too weak to break something still damage it. Damage accumulates, poles,
signs and fences lean further with each hit, and enough hits will break them.

## Bigger vehicles hit harder

The impact energy is the vehicle's real kinetic energy, `½·m·v²`, so mass
matters on its own: a 40 t truck carries 27× the energy of a car at the same
speed. On top of that, each vehicle gets an **impact power** multiplier. Heavy,
dense machines (trucks, buses, tanks, construction equipment) crumple far less
than a car, so more of their energy goes into whatever they hit:

| Vehicle | Mass | Impact power |
|---|---|---|
| Normal car | 1.5 t | 1.0x |
| Loaded semi | 40 t | ~3.2x |
| Tank-like vehicle | 60 t | 4.5x (max) |

Impact power multiplies both the chance to break an object and the damage that
weak hits leave behind. Heavier vehicles also throw debris harder. Results with
these defaults:

* A car can't knock down a house. A loaded semi at 80 km/h goes straight
  through it, and so does a 60 t tank at 40 km/h.
* A car at 100 km/h bounces off a boulder. A tank at 50 km/h smashes it.
* A tank levels a large 20×15×10 m building after about 6 rams.
* Only truly huge things (stadiums, skyscrapers) are effectively indestructible.
  Roads, bridges, terrain, cliffs and ramps are never touched, since you drive
  on them.

You can tune this with the **Heavy vehicle advantage** slider (`vehicleScaling`):
0 means pure kinetic energy, 1 is the default, and 2 is exaggerated. The settings
window shows your current vehicle's mass and impact power.

Works with the Steam version (and any other install) of BeamNG.drive.

## Install

1. Zip contents: the archive must contain `lua/` and `scripts/` at its root
   (the provided `DestructibleWorld.zip` already does).
2. Put `DestructibleWorld.zip` in your BeamNG **user folder's** `mods` folder.
   It is **not** in the Steam install directory. To find it:
   BeamNG launcher → **Manage User Folder** → **Open in Explorer** → `mods`.
   (Typically `%LocalAppData%\BeamNG\BeamNG.drive\current\mods` on recent versions,
   or `Documents\BeamNG.drive\mods` on older ones.)
3. Start the game, check it's enabled under **Mods → Mod Manager**, load any map.

## Tornado Pursuit compatibility

Install the current ZIPs from both mod folders and enable **Destructible World**
and **Tornado destruction** in the Tornado Pursuit advanced panel. After touchdown,
strong wind can break eligible trees and scenery based on local wind speed,
exposed area and the object's remaining strength. Destructible World's toughness
and category settings apply to this damage alongside vehicle impacts.

Signs, short fence sections and other lightweight pieces keep sampling the wind
after they break. Updrafts can loft them, and they fall under gravity after the
storm passes. Large trees and poles topple around their base. Sustained gusts can
leave damageable static signs, fences and poles leaning before they give way.
Multiple tornadoes take turns loading nearby scenery, including when their wind
fields overlap.

Despawn clears the tornado and its own debris. Use **Repair map objects** in
Tornado Pursuit or **Repair world** in Destructible World to restore damaged map
objects. Changing category settings that rebuild the object index repairs
existing damage first.

Tested together on East Coast USA in BeamNG.drive 0.40.6. Wind broke a stock bus
stop sign and forest items, and both repair and re-indexing restored scenery.
Wind damage stayed off when either mod's relevant toggle was off.

In a later test with two High tornadoes, both storm paths broke scenery during
the same run. A stock bus-stop sign remained in the wind after breaking, rose
6.4 m and traveled 27 m before the storm was cleared. Repair restored its
collision. In a separate driving test, a pickup broke a sign with the same
stock mesh while no storm was active.

### Thrown vehicles and direct tree blowdown

Vehicle impacts work in three dimensions, including while a car rolls or drops
onto a roof. For a small shed, shack, booth or kiosk, the mod checks the actual
collision surface and the speed into that surface. Breaking through consumes
some of the car's momentum. A supported stock building with a single mesh
collapses as a unit. Large buildings, masonry and separate wall meshes use
their normal impact resistance.

Direct tornado wind loads a tree at crown height. The model uses expected
uprooting gusts of 87 mph for softwoods and 91 mph for hardwoods, adjusted for
crown proportions and the tree's remaining strength. Near the reference gust
it takes sustained exposure. Stronger gusts can topple a tree sooner, and
interrupted gusts let the load decay. Real trees also vary with soil and
root condition. [NWS softwood estimates](https://www.weather.gov/images/oun/efscale/Tree-Softwood.jpg)
and [NWS hardwood estimates](https://www.weather.gov/images/oun/efscale/Tree-Hardwood.jpg)

Tested in BeamNG.drive 0.40.6.0 build 312033, using collidable East Coast USA
meshes on Grid, Small, Pure. Tornado Pursuit lifted a stock Covet from rest.
After the storm was cleared, the airborne car knocked a Douglas fir down 86°
in one run and broke through the off-road dealership shed in another. The rear
of the car traveled 44.7 m beyond the shed's far side. An overflight left the
shed intact. Repair restored both original colliders. With the car about 440 m
away, a separate direct tornado pass toppled the fir at a measured local gust
of 43.0 m/s after 4.6 seconds. It had survived the weaker storm.

On East Coast USA itself, a 22.3 m Douglas fir and a 13.4 m oak from the
original forest both stayed standing in the weak storm. Direct wind in the
stronger storm toppled them at local crown gusts of 54.8 and 58.2 m/s
respectively. The game removed their native forest items and Repair restored
both species at their original coordinates.

## Controls / settings

Bind keys in **Options → Controls → Bindings → Gameplay**:

* **Destructible World: settings window**. Toggles, toughness, debris lifetime, repair button.
* **Destructible World: enable / disable**
* **Destructible World: repair world**. Restores everything broken.

Or from the Lua console (`~`, GE Lua):

```lua
extensions.destructibleWorld.toggleWindow()
extensions.destructibleWorld.resetWorld()
extensions.destructibleWorld.setSetting('toughness', 2.0)   -- everything twice as strong
extensions.destructibleWorld.setSetting('vehicleScaling', 0) -- pure physics, no heavy-vehicle bonus
extensions.destructibleWorld.setSetting('debugDraw', true)  -- show footprints + remaining strength
```

Settings are saved to `settings/destructibleWorld.json` in the user folder.
Per-category tuning goes in `categoryOverrides`, for example:

```json
"categoryOverrides": {
  "tree":      { "energyScale": 0.5 },
  "fence":     { "energy": 1500 },
  "structure": { "disabled": true }
}
```

Category ids: `traffic_signal, sign, billboard, cone, guardrail, concrete_barrier,
barrier, hydrant, fence, glass, vegetation, pole, tree, heavy_prop, prop, rock,
large_structure, wall, structure, generic_small, generic_medium, generic_tall,
generic_structure, generic_large`.

## How it works

BeamNG bakes level objects such as TSStatic meshes and forest trees into
static collision. Destructible World releases an object's collision when it
breaks. BeamNG's soft-body physics handles the vehicle's motion and damage.

1. On level load each TSStatic is classified from its mesh name and size and
   gets a break energy in joules. Trees scale with height, poles with height
   squared, guardrails with length, and walls and buildings with volume.
   Roads, bridges, terrain pieces, cliffs and large rock faces, ramps and
   invisible collision meshes are never touched.
2. Every frame each moving vehicle is swept forward against nearby objects
   (oriented-box test). This predicts the impact time, the contact face and
   the closing speed across that face. Glancing blows carry little energy,
   and long objects only take load across their length.
3. Kinetic energy `½·m·v²` (vehicle mass read from its JBeam nodes) times the
   vehicle's impact power is compared with the object's remaining strength:
   * **Flimsy objects** are released one frame before contact, so the car
     passes through almost untouched.
   * **Lightweight outbuildings** can release on a confirmed hit to a wall or
     roof. The car loses speed into the surface as the shell collapses.
   * **Other sturdy objects** are released partway through the actual crash, after
     `(strength / energy) × crash pulse` seconds. The car crumples and slows
     about as much as the object would have resisted.
   * **Not enough energy**: the car crashes normally and the energy it loses
     is subtracted from the object's strength.
4. A broken object loses its collision and turns into debris, a collision-less
   copy that topples, flies, slides or collapses into the ground, then
   disappears after `debrisLifetime` seconds.

## Known limitations

* **Collision reload hitch.** Removing an object's collision requires BeamNG
  to rebuild static collision (`be:reloadStaticCollision`). On huge maps this
  can cause a short stutter at the moment something breaks. Tornado-caused
  breaks are grouped. When a rebuild takes at least 80 ms, sustained storms can
  process up to 14 breaks in a batch with proportionally more time between full
  batches. Vehicle collisions keep their normal timing.
* Meshes can't be deformed, so "damage" on objects is shown as leaning, and
  breaking is shown as toppling, flying or collapsing.
* Classification is name-based. Oddly named modded-map assets fall back to
  size-based rules. Use debug draw to see what each object was classified as.
* Impact power is estimated from mass and density, because Lua can't read
  how stiff a vehicle's frame is. A light but extremely stiff modded vehicle
  only gets the bonus its weight earns.
* Debris has no collision (cars drive through fallen trees).
* Tree restoration via *Repair world* depends on engine forest APIs. If trees
  don't come back, reload the level.
* The world editor is respected: opening it automatically repairs everything,
  so broken objects can never be saved into a level.
