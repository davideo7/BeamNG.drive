# Tornado Pursuit

An installable PC mod for solo Freeroam and local split-screen in BeamNG.drive. Spawn a tornado that chases an active player, or hunt for it by watching the sky and listening for the roar.

## Install and play

1. [Download `tornado_pursuit_davideo7.zip`](./tornado_pursuit_davideo7.zip).
2. Use **Launcher → Manage User Folder → Open in Explorer** and put the ZIP in `mods`. Keep it zipped.
3. Enter **Freeroam**. Start with **East Coast USA**. Set up local split-screen in BeamNG before spawning if you want one tornado per player.
4. Hold **D-pad Down** on an XInput controller and choose **Tornado**, or press **Shift+Alt+T** for settings. Both actions can be rebound in **Options → Controls**. The stock Vehicle radial also has a **Tornado** entry.
5. Choose a preset and press **Spawn**. **Shift+Alt+Y** clears all tornadoes. The last setup is saved in `settings/tornado_pursuit_davideo7.json` in your BeamNG user folder.

## Storm controls

- **Random** rolls size, wind and ground speed. **Same Stats** shares those rolls across a single batch. EF0–EF5 load editable starting values. Ground speed is independent of wind strength.
- Select beside the players or enter a distance in miles. Distance is horizontal and measured from the active vehicles’ midpoint when you press Spawn. Choose Instant, a fixed countdown, or a random countdown range.
- **Player Chase** assigns the least-targeted active player, breaking ties at random. A pair in two-player split-screen targets both players. Add another tornado with the same settings without clearing the first. Up to four can be active or forming.
- **Player Midpoint** steers the storm toward the live center of the active players' vehicles. In solo it follows your vehicle. Find it under **Movement** in the spawn panel or controller radial.
- Movement also offers straight, wandering and stationary travel. Advanced controls include spin, duration, prop destruction and warning audio. **Storm Chaser** hides the explicit touchdown countdown and announcement. Listen for the storm and watch for scud, flying wood and blowing dust.
- **Graphics** in the mod panel controls particle and debris budgets. Start with High for solo play. Balanced and Low reduce emitters independently of the wind simulation. Rain-wrapped storms add precipitation and thicker fog on maps with a rain object.

The funnel shares one moving wind field across vehicles, debris and supported map
objects. Forward travel strengthens winds on the advancing side. The wall cloud
follows the top of the funnel, and supported standing water surfaces use spray at
the base. The High preset keeps its full particle and debris budgets.

## Destruction and audio

Wind applies forces to the soft-body vehicle nodes at different points across the vehicle. It also affects existing loose objects that are vehicles in BeamNG’s simulation. The **Breakable props** button in Advanced places a shed and two fences in front of you on East Coast USA. Strong wind breaks those props into animated boards. With both updated ZIPs installed, **Tornado destruction** also damages eligible
trees, fences, signs, poles and small structures through Destructible World.
Destructible World's own enable switch, toughness and category settings apply.
Despawn clears the storm while its map damage persists until **Repair map
objects** or a level reload. Simulated flying wood is cosmetic and has a per-quality cap. Detached vehicle parts can receive wind if their sampled nodes are still part of the original soft-body vehicle. Individual detached clusters are not tracked as separate debris.

The default warning is a shared siren. **Fixed warning source** attenuates it from the touchdown point using the closest local player, so both players hear one warning mix. The tornado roar is an independent track whose volume follows the nearest player and funnel.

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

**Code checks**

- Parsed the Lua, JSON and Collada files and checked the ZIP CRCs. `luajit tests/chase.lua` checks the distance and countdown calculations, independent stat rolls, and the chase target through a change of vehicle.

**Still to verify**

- Physical XInput controller behavior with two people driving, split-screen frame rate on other PCs, and audio balance on shared speakers.
- Individual detached-part tracking and Storm Chaser versus Escape Driver are outside this release. Tornado condensation and scud are layered particles, so the exact look depends on the level’s sky and rain setup.

## Source and packaging

`mod/` mirrors the ZIP root. Run `python tools/package_mod.py` from this folder to rebuild the ZIP. `tools/generate_assets.py` regenerates the original particle art, sound and wood models using Python with NumPy, Pillow and SoundFile. The package includes the generated assets and runs without Python or other mods.
