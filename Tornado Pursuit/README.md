# Tornado Pursuit

An installable PC mod for solo Freeroam and local split-screen in BeamNG.drive. Spawn a tornado that chases an active player, or hunt for it by watching the sky and listening for the roar.

## Install and play

1. [Download `tornado_pursuit_davideo7.zip`](./tornado_pursuit_davideo7.zip).
2. Use **Launcher → Manage User Folder → Open in Explorer** and put the ZIP in `mods`. Keep it zipped.
3. Enter **Freeroam**. Start with **East Coast USA**. Set up local split-screen in BeamNG before spawning if you want one tornado per player.
4. Press **Shift+Alt+T** for the settings, or open the [Mod Menu](../README.md#the-mod-menu): **Alt+Shift+M**, or hold **D-pad Down** on a controller, and choose **Tornado**. The stock Vehicle radial also has a **Tornado** entry. Keys can be changed in **Options → Controls**.
5. Click a strength at the top for one tornado at once, or set everything up and press **Spawn**. **Shift+Alt+Y** clears all tornadoes. The last setup is saved in `settings/tornado_pursuit_davideo7.json` in your BeamNG user folder.

## Storm controls

- **Random** rolls size, wind and ground speed. **Same Stats** shares those rolls across a single batch. EF0–EF5 load editable starting values. Ground speed is independent of wind strength.
- Select beside the players or enter a distance in miles. Distance is horizontal and measured from the active vehicles’ midpoint when you press Spawn. Choose Instant, a fixed countdown, or a random countdown range.
- **Player Chase** assigns the least-targeted active player, breaking ties at random. A pair in two-player split-screen targets both players. Add another tornado with the same settings without clearing the first. Up to four can be active or forming.
- **Player Midpoint** steers the storm toward the live center of the active players' vehicles. In solo it follows your vehicle. Find it under **Movement** in the spawn panel or controller radial.
- Movement also offers straight, wandering and stationary travel. Advanced controls include spin, duration, prop destruction and warning audio. **Storm Chaser** hides the explicit touchdown countdown and announcement. Listen for the storm and watch for scud, flying wood and blowing dust.
- **Graphics** in the mod panel controls particle and debris budgets. Start with High for solo play. Balanced and Low reduce emitters independently of the wind simulation. Rain-wrapped storms add precipitation and thicker fog on maps with a rain object.

## On screen, records and seasons

- **Storm info:** how far away the nearest tornado is and in which direction, seen from your car, and the wind at your car, in the units the game uses. In Storm Chaser mode only the wind is shown. Switch it off under **Graphics, sound and display**.
- **Escape time:** in Escape Driver mode, a clock counts while a tornado that follows the players is within 1200 m of you. It ends when the funnel reaches your car, or when the storm dies out and you got away. Your longest time is kept in `settings/tornado_pursuit_records.json`.
- **Storm season:** a new storm with your settings forms 40 to 140 seconds after the last one ends. It lasts until you switch it off or leave the level. In a season, storms without a time limit last four minutes.
- **Lightning:** bolts around the storm every 7 to 20 seconds, with thunder that arrives with the speed of sound. **These are bright flashes. If you are sensitive to them, switch Lightning off** in the same place or in the Mod Menu.

## How the storm behaves

The funnel shares one moving wind field across vehicles, debris and supported map
objects. Forward travel strengthens winds on the advancing side. The wall cloud
follows the top of the funnel. A sloping, feathered cloud layer extends past the
scud particles. The storm scales sunlight from the level's original lighting.
The High preset uses 105 emitters per mature, fully visible tornado and keeps its
particle emission rates and debris budget.

Surface dust or water spray starts turning as a delayed funnel approaches
touchdown. Visible rotation responds to the selected wind speed and diameter.
A tornado with a time limit narrows, bends and lifts near the end of its life.
Its wind field contracts and weakens while loose debris can still be airborne.
A duration of zero keeps the storm in its mature stage until you clear it.
The visual stages follow the [National Weather Service spotter guide](https://www.weather.gov/spotterguide/tor_life).

## Destruction and audio

Wind applies forces to the soft-body vehicle nodes at different points across the vehicle. It also affects existing loose objects that are vehicles in BeamNG’s simulation. The **Breakable props** button in Advanced places a shed and two fences in front of you on East Coast USA. Strong wind breaks those props into animated boards. With both updated ZIPs installed, **Tornado destruction** also damages eligible
trees, fences, signs, poles and small structures through Destructible World.
Destructible World's own enable switch, toughness and category settings apply.
Wind can continue to carry a broken map sign or short fence segment. Large trees
pivot where they break. A strong updraft can pick a settled lightweight piece up
again. Falling trees and heavy barriers use the original map meshes. Once they
settle nearby and vehicles clear their footprint, Destructible World can make
them solid again. Flying scraps and small fragments are cosmetic.
Despawn clears the storm while its map damage persists until **Repair map
objects** or a level reload. Simulated flying wood is cosmetic and has a per-quality cap. Detached vehicle parts can receive wind if their sampled nodes are still part of the original soft-body vehicle. Individual detached clusters are not tracked as separate debris.

The default warning is a shared siren. **Fixed warning source** attenuates it from the touchdown point using the closest local player, so both players hear one warning mix. The tornado roar is an independent track whose volume follows the nearest player and funnel.

### Wind-thrown vehicles and trees

A strong updraft and crosswind can get under a vehicle, roll it and carry it
off the ground. The force changes with the vehicle's attitude, exposed area,
mass and velocity relative to the air. After the wind lets go, the vehicle
keeps its momentum and BeamNG simulates its flight.

With Destructible World enabled, a thrown vehicle can knock down a collidable
tree or break through a lightweight shed, shack, booth or kiosk. A hard impact
on the actual wall or roof can collapse a supported single-piece building.
The whole mesh gives way. Larger buildings and masonry retain their own
structural resistance. **Tornado destruction** controls wind acting directly on
scenery. Destructible World's vehicle collisions still work when that switch is off.

With both ZIPs installed, a fallen trunk can become a solid obstacle once it
settles clear of nearby vehicles. In a controlled second drive, the Covet rode
up on the downed fir and lost more speed than on the cleared route. Supported
wood panels splinter, wire and steel sections pivot about an end, and separate
windows scatter glass. [Destructible World material tests](../Destructible%20World/README.md#material-tests)

Trees also respond to the gust at their crown, including under the middle of
a stationary tornado. Reference uprooting gusts are 87 mph for softwoods and
91 mph for hardwoods. Stronger gusts can snap an individual trunk and leave
a standing stump and a separately fallen crown. The reference snapping gusts
are 104 and 110 mph respectively. Gust duration, crown proportions, existing damage and
your toughness setting affect which trees fall. The model approximates the
published estimates without simulating individual roots or soil.
[National Weather Service tree damage indicators](https://www.weather.gov/oun/efscale)

## Validation

**In BeamNG.drive 0.40.6.0 build 312033 on East Coast USA**

- Loaded the ZIP using an isolated user folder. Checked the cloud buildup, ground contact and dust, rain and fog changes, and restoration of the original weather on despawn.
- Used a keyboard and a BeamNG virtual controller to create two local seats. Temporary markers acquired different targets and the second marker followed its seat through a switch from the T-Series to a Covet and a vehicle reset. The mounted mod assigned one tornado to each seat in a two-storm batch and when adding a second tornado.
- Ran a scripted stationary-vortex near miss with a Covet and a T-Series. Both were inside the wind field and moved without a scripted launch. The field response changes with the vehicle and terrain.
- Placed the custom shed and fences. All three stayed in place with destruction disabled and broke into flying boards under strong wind with destruction enabled.
- With Destructible World installed, verified direct wind damage to a stock bus stop sign and forest items. Tornado despawn preserved the map damage, and **Repair map objects** restored it. Also verified two independently targeted tornadoes with both mods active in a two-seat virtual-controller session.

**Player Midpoint and visuals update**

- In a two-seat split-screen session, watched the storm steer to the live
  midpoint and follow it after moving one player. Player Chase still assigned
  two storms to different seats.
- Verified direct wind damage and collision removal on a stock wooden fence.
  Verified that Repair restored it. Also verified Douglas fir forest assets
  and bushes in the storm path and observed spray on the East Coast USA ocean.
- In a short comparison with two High storms, each kept 105 active emitters.
  Steady-weather Lua timing dropped from about 3.1 ms to 1.0 ms over eight
  seconds. Frame rate averaged about 230 FPS before the update and 221 after
  in those runs. Overall FPS depends on the scene, machine and player views.

**Wind, cloud base and destruction update**

- Compared the previous and updated ZIP pairs on East Coast USA in BeamNG.drive
  0.40.6.0. Both ran two stationary 112 m tornadoes at 88 m/s, with destruction
  on, High effects, debris density 0.65, and 105 emitters per storm. Each result
  is the median of three 12-second samples on an RTX 5080 Laptop GPU.
- With one viewport and the same fixed camera, FPS rose from 161 to 190. The
  99th-percentile frame time fell from 24.3 to 10.2 ms. Wind broke 56 map
  objects before and 70 after. Tornado fragment updates took 160 ms before and
  88 ms after per sample. Visual updates including the new cloud layer took
  67 ms before and 109 ms after. Destructible World's update, including
  collision rebuilds, fell from 1,642 ms to 964 ms per sample.
- With two local vehicle cameras, median FPS rose from 56 to 70 and the
  95th-percentile frame time fell from 20.5 to 12.2 ms. Wind broke 49 map
  objects before and 56 after. Collision rebuilds still caused visible pauses.
  The 99th-percentile frame time was 225 ms before and 213 ms after.
- Saw surface spray during formation, full ground contact at maturity, and a
  narrower funnel lifting while spray persisted. The timed storm cleared its
  cloud mesh and emitters and restored the level's sunlight. In the final
  sign test, wind carried a stock bus-stop sign 27 m and lifted it 6.4 m.
  Clearing the storm stopped its wind acceleration. Repair restored the sign.
- Checked independent Player Chase and Player Midpoint with two local seats.
  Checked both destruction switches, all three demo props, and a vehicle
  breaking a test sign with stock geometry while no tornado was present.

**Airborne impacts in BeamNG.drive 0.40.6.0 build 312033**

On Grid, Small, Pure, placed stock East Coast USA meshes with their original
collision. A stationary 120 m tornado with wind set to 115 m/s lifted a stock
Ibishu Covet from rest. Direct wind damage was switched off, and the tornado
was cleared while the car was still airborne. Destructible World recorded the
vehicle ID responsible for both impacts.

| Test | Observed in Freeroam |
|---|---|
| Covet into a 13.4 m Douglas fir | The car struck the trunk while airborne. The tree fell 86° and lost collision. Repair restored the trunk. |
| Covet into the off-road dealership shed | The car struck a solid wall of the 7.4 m deep shed. Its rear cleared the far wall and traveled another 44.7 m. Repair restored the wall. |
| Covet passing above the shed | The building stayed upright and its wall still blocked a collision probe. |
| Tornado centered over the fir, vehicle about 440 m away | The fir survived six seconds at the 25 m/s storm setting. At a 60 m/s setting it toppled after 4.6 seconds, with a 43.0 m/s (96 mph) horizontal gust measured at its crown. Repair restored collision. |

On East Coast USA, also centered the tornado over two naturally placed forest
trees. Both survived the weak storm. Direct wind then toppled a 22.3 m Douglas
fir at a local gust of 54.8 m/s and a 13.4 m oak at 58.2 m/s. Each tree left
the forest collision data, and Repair returned it to its original position.

Repeated the two-High-storm benchmark above with the airborne-impact ZIPs.
The median was **191 FPS solo** and **91 FPS with two local views** across three
12-second runs each, compared with 161 and 56 before the performance work.
Each storm retained 105 emitters. Wind broke 70 map objects per run in both
modes. Solo samples ranged from 147 to 194 FPS and split-screen samples ranged
from 73 to 91. Full-map collision rebuilds still caused hitches, with a median
99th-percentile frame time of 10.4 ms solo and 190.8 ms in split-screen.

**Filmed Freeroam runs on East Coast USA**

- With direct wind damage to scenery disabled, the tornado lifted a Covet into
  a naturally placed Douglas fir beside the forest road. Destructible World
  attributed the 14.4 m/s impact to the moving car. The trunk measured 25 cm
  across near the break. The 2.80 m stump stayed rooted and the upper section
  fell 92° onto the forest floor.
- In Player Chase, one moving tornado kept its target on a yellow Sunburst.
  It lifted three other stock vehicles along the route, a Covet, a Pessima
  and a Pigeon. The Sunburst opened its lead from 97 m to 284 m and was
  travelling at 129 km/h at the end of the take.

**Matched performance test with the tree-fracture release**

The same PC rendered East Coast USA at 2560 × 1494 with two fully visible High
storms. Each used 105 emitters. Both builds used the same camera positions and
debris setting. The figures are medians of three 12-second runs per mode.
The earlier airborne-impact figures above were captured at 1280 × 720.

| Local views | Before the performance changes | Tree-fracture release | 99th-percentile frame time, before → after |
|---|---:|---:|---:|
| One | 93.6 FPS | 97.3 FPS | 172.5 → 30.0 ms |
| Two | 47.7 FPS | 66.6 FPS | 214.5 → 175.6 ms |

The earlier build broke a median of 63 map objects in solo and 49 in split-screen.
The latest run broke 70 in each mode. BeamNG's map-wide collision rebuild can
still cause a visible pause when many objects break.

**Code checks**

- Parsed the Lua, JSON and Collada files and checked the ZIP CRCs. `luajit tests/chase.lua` checks distance, countdowns, independent stat rolls, chase targets through vehicle changes and the wind inside the vortex core.

**Still to verify**

- Storm info, escape times, storm seasons, lightning, thunder and the Mod Menu page. They were tested offline with `luajit Tools/tests/tornado.lua`, not in the game.
- Physical XInput controller behavior with two people driving, split-screen frame rate on other PCs, and audio balance on shared speakers.
- Individual detached-part tracking and Storm Chaser versus Escape Driver are outside this release. Tornado condensation and scud are layered particles, so the exact look depends on the level’s sky and rain setup.

## Source and packaging

`mod/` mirrors the ZIP root. Run `python3 Tools/build.py` from the repository's main folder to rebuild the ZIP. `tools/generate_assets.py` regenerates the original particle art, sound and wood models using Python with NumPy, Pillow and SoundFile. The package includes the generated assets and runs without Python or other mods.
