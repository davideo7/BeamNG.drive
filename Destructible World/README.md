# Destructible World — BeamNG.drive mod

Every solid object on a map can break: trees, fences, signs, poles, traffic
lights, guardrails, barriers, props, walls and buildings of any size, and also bridges,
tunnels, rock faces, ramps, stairs, kerbs and road pieces. How hard it is depends on
the material, supports, vehicle mass and direction of impact.

| You hit… | What happens |
|---|---|
| Wooden fence panel | Parts where it was hit. The halves swing aside and boards and splinters fly. |
| Wooden crate or bench | A crate falls apart into its sides and lid, a bench breaks in two |
| Small sign, cone or mailbox | Can tear loose and tumble |
| Stock single-post stop, speed-limit, bend, chevron or bus-stop sign | A direct vehicle hit can bend the post at ground level. A sufficiently fast strike can tear it free. |
| Lamp post, utility pole, small tree | Real crash (front-end damage, speed loss), then it snaps and topples |
| Guardrail at a shallow angle | Holds; you slide along it like normal |
| Guardrail face struck hard across its length | Segment swings around a surviving end with sparks and bent metal |
| Solid concrete wall | Can shed surface chips while the wall continues to stop the vehicle |
| Chain-link fence | The struck section swings aside with little or no loss of speed |
| Brick or concrete wall that gives way | Breaks into slabs. Bricks come loose where it was hit, concrete leaves chunks with bent rebar. |
| Shed or house, hit by a heavy truck | The walls fall one after another, the roof breaks in two and lands on a heap of rubble, bricks or boards |
| Lightweight shed, shack, kiosk or booth struck by a wind-thrown vehicle | A high-energy hit on its collision mesh can collapse it and let the vehicle pass through |
| Separate glass window | Shatters into shards |
| Tall building, bridge or rock face | Nothing a car can do harms it. A loaded semi wears it down in a handful of hard hits, then it collapses into rubble. |

What stood on a broken object, hung from it or was fixed to it comes down as well: signs
on a front, units on a roof, trees on a cliff.

An impact must transfer enough energy to leave permanent damage. Light scrapes
on a steel or concrete object can leave its structural strength intact.

Breaks have their own sounds, which fade with distance, and particles that suit the
material: sparks, splinters, leaves or needles, glass, and dust that hangs around a
collapsed building for a few seconds. Sounds, effects and the amount of small pieces can
be turned down or off in the settings window.

## Trees can snap or uproot

A heavy collision against the trunk of a supported individual tree can snap
it at the contact height. A bark-covered stump stays rooted. The upper trunk
and crown tip, separate, drop and slide until they settle. The original
standing collider disappears. The stump and fallen wood have separate
collision geometry once nearby vehicles clear them. **Repair world** removes
both pieces and restores the standing tree.

On East Coast USA, a tornado lifted a Covet from the road into a naturally
placed 8.95 m Douglas fir. The vehicle struck at 14.4 m/s, broke the trunk
2.80 m above the ground and sent the upper section past horizontal. The
standing mesh measured 25 cm across near the break. Direct
wind damage to scenery was switched off for that take.

This works with Destructible World installed on its own. In a standalone
Freeroam test, a stock D-Series rebounded from a Douglas fir under a light
hit. A harder hit broke the trunk 0.84 m above ground. The crown fell 90°
and its broken end came to rest 1.9 m from the stump. Native collision probes
hit the stump and the fallen trunk separately and passed through the space the
standing trunk had occupied. Repair restored the original collider.

With Tornado Pursuit, sustained wind can uproot the whole tree or snap its
trunk higher up. The reference gusts for snapping are 104 mph for softwood
and 110 mph for hardwood. The reference gusts for uprooting are 87 and 91 mph.
The local wind, crown proportions, remaining strength and time under load
determine the outcome. [NWS softwood indicators](https://www.weather.gov/images/oun/efscale/Tree-Softwood.jpg)
and [NWS hardwood indicators](https://www.weather.gov/images/oun/efscale/Tree-Hardwood.jpg)

The fallen crown keeps the stock tree's foliage and levels of detail. The
mod shortens its upper mesh and adds original fractured wood at the exposed
ends. It measures the native stem across two axes before removing the tree.
When a map provides no usable cross-section, tree height supplies a bounded
width estimate. Distant clusters represented by one mesh use whole-asset toppling.
Trees and their pieces respect the debris cap and lifetime. A stump and its crown are
removed together, and solid pieces can stay up to a minute longer so that clearing
them does not cause a stutter while you drive.

## Bigger vehicles hit harder

The starting impact energy is `½·m·v²`, using the speed into the surface.
A 40 t vehicle carries about 27 times the energy of a 1.5 t car at the same
speed. An adjustable **impact power** multiplier uses the vehicle's mass and
density to estimate how much energy reaches the object. A hitched trailer counts
towards both. Trucks and tanks push small trees, rails and low walls aside without
the crash a car would have.

| Vehicle | Mass | Impact power |
|---|---|---|
| Normal car | 1.5 t | 1.0x |
| Loaded semi | 40 t | ~3.2x |
| Tank-like vehicle | 60 t | 4.5x (max) |

Impact power affects breakage and permanent damage. For large structures, these are the
speeds at which one direct hit is enough. Slower hits add up as long as they pass
about an eighth of that energy.

| Object | Strength | Loaded semi (36 t) | Car (1.5 t) |
|---|---|---|---|
| House, 10 x 10 x 6 m | 15 MJ | 59 km/h | 506 km/h |
| Bridge, 40 x 10 x 7 m | 70 MJ | 128 km/h | out of reach |
| Tall building or large cliff | 120 MJ (the most there is) | 168 km/h | out of reach |

With the **Easy to break** preset they are 8 times weaker and heavy vehicles hit harder.
**Demolish** breaks anything at once, whatever you drive: use its button on the Inspect
page, its key or the radial menu. Driving over a bridge, or landing on a roof or a
bridge after a jump, does not damage it. Hitting its side or a pillar does.

### What cannot break

* The terrain itself, painted roads, mesh roads, rivers and water. The game does not build
  them from objects, so there is nothing to take away.
* Objects named as an invisible wall or a boundary, and objects the map hides.
* A city block or mountain that the map's author made as one mesh breaks as one.

Recognition was checked against the file names of 5,723 models that come with the game and
its official maps, and none is left out. A visible object and its separate collision mesh break
together. Flat markings and backdrops without collision cannot be hit, but they fall with what
carries them, and **Demolish** removes them. Objects that a mission or scenario adds are picked up when it starts.

To see it for a map, open the settings window and press **Check this level** on the
Advanced page. It counts what breaks and writes everything that does not, with the reason,
to `settings/destructibleWorld_report.json` in your user folder.

You can tune this with the **Heavy vehicle advantage** slider (`vehicleScaling`):
0 means pure kinetic energy, 1 is the default, and 2 is exaggerated. The settings
window shows your current vehicle's mass and impact power.

Works with the Steam version (and any other install) of BeamNG.drive.

## Install

1. Zip contents: the archive must contain `lua/`, `scripts/`, `art/` and `settings/` at its root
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
comes down wall by wall and leaves a heap without collision. Wind does not bring down the largest buildings. They, masonry and separate wall meshes use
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

### Material tests

In an East Coast USA driving test, a D-Series crossed two rows of stock wooden
fencing and knocked down four panels. A Sunburst struck three staged stock
road signs in succession. The stop sign, 40 mph sign and left-bend sign each
pivoted 86° at its post. Certain stock sign meshes provide only visual levels
of detail. For those supported single-post assets the mod also checks the post
axis against the moving car body, including its height and orientation.

In BeamNG.drive 0.40.6.0 build 312033, we placed stock map assets on Grid,
Small, Pure with native collision and drove a stock D-Series into them. The
test set the pickup's starting velocity once for each run. BeamNG simulated
the collision. Destructible World checked the surface, the speed into it,
and the speed lost during contact. Repair restored each fixture.

| Object | Observed |
|---|---|
| East Coast wooden fence | Held under a slow bumper tap. A harder strike tipped the panel and released three wood splinters. |
| East Coast steel guardrail | A shallow strike along a continuous run redirected the pickup and all segments stayed in place. A direct strike swung one segment around its end. |
| West Coast chain-link fence | The struck section swung around an end post and tipped closer to the ground. |
| Italy standalone window | The window released and five glass shards scattered. |
| Italy concrete wall | Stopped the pickup on three consecutive strikes. Surface chips came off. The wall kept its collision and structural strength. |
| East Coast freestanding concrete barrier | Held under the tested pickup impact. |
| West Coast hotel | The car rebounded from the solid facade. The 47.6 m tall single-mesh building remained standing. (Buildings of this size could not break in that version. A car still cannot break one.) |
| East Coast Douglas fir | A tornado-thrown Covet snapped the trunk. A second approach at 8.0 m/s struck the fallen wood and rebounded at 1.5 m/s. On the cleared route the same car stayed above 7.6 m/s and crossed the impact site. |

The guardrail face is intended to redirect a shallow strike. The game uses the
actual vehicle collision while the rail holds, and can move an overloaded
segment about an end post. The real system also depends on the posts, anchors
and soil. [Federal Highway Administration guardrail guide](https://highways.dot.gov/safety/rwd/reduce-crash-severity/guardrail-101)

## Controls / settings

Change keys in **Options → Controls → Bindings → Gameplay**:

* **Destructible World: settings window** (Alt+Shift+U)
* **Destructible World: repair world** (Alt+Shift+J). Restores everything broken. An
  object with a vehicle standing in it reappears at once and turns solid when the
  vehicle has left.
* **Destructible World: repair nearby** (no default key). Restores what is broken
  around you.
* **Destructible World: undo last crash** (no default key). Restores everything you
  broke in your last crash. Press it again to go further back.
* **Destructible World: demolish what I look at** (no default key). Breaks the object in
  the middle of the view, however strong it is.
* **Destructible World: enable / disable** (no default key)

The most used settings and actions are also in the [Mod Menu](../README.md#the-mod-menu):
**Alt+Shift+M**, or hold **D-pad Down** on a controller. The actions are in the radial menu
as well, under **Vehicle**, **Breakable world**.

The settings window has six pages:

| Page | What it is for |
|---|---|
| General | A preset (**Realistic**, **Easy to break** or **Tough world**), overall toughness, sounds, effects and the amount of debris |
| Strength | A tick box and a strength slider each for trees, fences and signs, poles, guardrails, walls, buildings, bridges with roads and cliffs, and props. They multiply with Toughness and act at once, without repairing anything. |
| Repair | How far *nearby* reaches, automatic repair after a while, and repair when you reset your vehicle. Both are off by default. Automatic repair waits until no vehicle or camera is close. |
| Statistics | What was broken, by kind and by you, your hardest hit and an estimate of the damage |
| Inspect | What the object in front of you is taken for and the speed at which your vehicle would break it. **Demolish** breaks it at once. **Never break this kind** protects every object with the same shape file, on all levels. |
| Advanced | Which objects are included at all, damage from weak hits, limits, messages and debug draw. **Check this level** lists what cannot break. |

Or from the Lua console (`~`, GE Lua):

```lua
extensions.destructibleWorld.toggleWindow()
extensions.destructibleWorld.resetWorld()
extensions.destructibleWorld.repairNearby(50)  -- metres
extensions.destructibleWorld.undoLastBreak()
extensions.destructibleWorld.demolish()        -- middle of the view; demolish('vehicle') for what is in front of you
extensions.destructibleWorld.checkLevel()      -- lists what cannot break
extensions.destructibleWorld.applyPreset('easy')  -- or 'realistic', 'tough'
extensions.destructibleWorld.setSetting('treeStrength', 2)  -- also fence, pole, barrier, wall, building, terrain, prop
extensions.destructibleWorld.setSetting('toughness', 2.0)   -- everything twice as strong
extensions.destructibleWorld.setSetting('vehicleScaling', 0) -- pure physics, no heavy-vehicle bonus
extensions.destructibleWorld.setSetting('soundVolume', 0.4)   -- quieter breaks, 0 = silent
extensions.destructibleWorld.setSetting('particleEffects', false)
extensions.destructibleWorld.setSetting('debugDraw', true)  -- show footprints + remaining strength
```

Settings are saved to `settings/destructibleWorld.json` in the user folder.
Finer tuning per category goes in `categoryOverrides`, for example:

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
generic_structure, generic_large, bridge, cliff, ramp, ground`.

## How it works

BeamNG bakes level objects such as TSStatic meshes and forest trees into
static collision. Destructible World releases an object's collision when it
breaks. BeamNG's soft-body physics handles the vehicle's motion and damage.

1. On level load each TSStatic is classified from its mesh name and size and
   gets a break energy in joules. Trees scale with height, poles with height
   squared, guardrails with length, and walls, buildings, bridges and cliffs with volume.
   A name that says nothing is judged by size, so no object is left out for its name.
   Forest trees are read a few at a
   time around each vehicle, before it gets to them.
2. Every frame each moving vehicle is swept forward against nearby objects
   (oriented-box test). This predicts the impact time, the contact face and
   the closing speed across that face. Glancing blows carry little energy,
   and long objects only take load across their length.
3. Kinetic energy `½·m·v²` (vehicle mass read from its JBeam nodes) times the
   vehicle's impact power is compared with the object's remaining strength:
   * **Lightweight objects**, chain-link included, release when a short ray from the
     front of the moving vehicle reaches the object's native collision surface.
     Fence panels about to be hit together share one collision rebuild.
   * **Heavy vehicles** release minor sturdy objects the same way when breaking
     them takes only a tiny share of the vehicle's energy.
   * **Lightweight outbuildings** can release on a confirmed hit to a wall or
     roof. The car loses speed into the surface as the shell collapses.
   * **Other sturdy objects** are released partway through the actual crash, after
     `(strength / energy) × crash pulse` seconds. The car crumples and slows
     about as much as the object would have resisted. Rays from the car body
     confirm which object it is pressing against, so driving under a mast arm or
     canopy, or crashing into something else nearby, leaves the object alone. When
     waiting for the next frame cost the car more speed than the object could
     take, the excess is handed back, up to 6 m/s.
   * **Partial damage** depends on the energy lost into the surface beyond the
     material's threshold for permanent damage. A reset or teleport clears the
     vehicle's pending impacts.
4. The original object is replaced by a falling, sliding or collapsing copy of itself,
   or by several copies cut to the size of its parts, and by loose boards, bricks,
   shards or branches. Heavy settled debris can block vehicles again. Repair restores
   the original object.
5. Once the collision is rebuilt, rays look for the ground below everything that touched
   the broken object. What has nothing left under it falls, in waves of up to 25.

## Known limitations

* Losing a bridge or a road piece leaves a real gap. Under some maps there is no terrain, and
  a vehicle that drives into the gap falls out of the world. Repair or recover then.
* A roof modelled apart from its walls keeps floating when the walls are gone. **Demolish** takes it down.
* **Collision reload hitch.** Removing an object's collision requires BeamNG
  to rebuild static collision (`be:reloadStaticCollision`). On huge maps this
  can cause a short stutter at the moment something breaks. Tornado-caused
  breaks are grouped, and settled debris turns solid in a rebuild that
  happens anyway where possible. When a rebuild takes at least 80 ms, sustained storms can
  process up to 14 breaks in a batch with proportionally more time between full
  batches. Vehicle collisions keep their normal timing.
* Stock meshes cannot really be cut. The parts of a wall, fence, crate or house are
  smaller or flattened copies of the whole object, so its texture is squeezed on them.
  A long rail or chain-link panel stays whole and pivots about a surviving end.
* Loose pieces count towards the debris cap and sink away after 5 to 40 seconds. There
  are fewer of them more than 80 m away and none beyond 160 m.
* Classification is name-based. It reads whole words, first in the file name, then in
  the object's name and folders, and ignores the name of the level. Oddly named modded-map assets fall back to
  size-based rules. Open the Inspect page to see what an object was taken for, and
  press **Never break this kind** if it should stay whole.
* The breaking speed on the Inspect page is an estimate for a direct hit, and the
  damage costs are rough guesses.
* Impact power is estimated from mass and density, because Lua can't read
  how stiff a vehicle's frame is. A light but extremely stiff modded vehicle
  only gets the bonus its weight earns. A trailer hitched before the mod loads counts
  only after it is hitched again.
* A vehicle standing still against a fence cannot push it over. It needs to be moving.
* When a fallen trunk, yielded rail or wire panel, shifted concrete barrier,
  or slab of a masonry wall has settled near a vehicle, its original collision
  geometry can become solid again. The mod waits until all vehicles are clear
  and batches the rebuilds. Flying pieces and small fragments remain cosmetic.
* Tree restoration via *Repair world* depends on engine forest APIs. If trees
  don't come back, reload the level.
* The world editor is respected: opening it automatically repairs everything,
  so broken objects can never be saved into a level.

## Development

Run the tests with LuaJIT from this folder. They use a stand-in for the game
(`tests/sim.lua`) that checks the mod's decisions. It does not reproduce soft-body
damage, sound or graphics, so changes still need a drive in BeamNG.

```bash
for t in menu airborne driving impacts aftermath tornado features everything soak; do luajit tests/$t.lua || break; done
```

`soak.lua` drives, breaks and repairs at random and takes about half a minute.
`luajit tests/perf.lua` and `luajit tests/perf_debris.lua` measure time, garbage and rays
per frame, without the game's own cost.

`python3 Tools/build.py` in the repository's main folder rebuilds `DestructibleWorld.zip`, and
`tools/generate_effects.py`, `tools/generate_debris.py` and `tools/generate_tree_art.py`
rebuild the original art and sounds.

The in-game results above were recorded with earlier versions. The contact checks,
sounds, particles, debris, settings pages and repair options added afterwards have only
been tested offline.
