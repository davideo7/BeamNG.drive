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
- Advanced controls include straight, wandering and stationary movement, spin, duration, prop destruction and warning audio. **Storm Chaser** hides the explicit touchdown countdown and announcement. Listen for the storm and watch for scud, flying wood and blowing dust.
- **Graphics** in the mod panel controls particle and debris budgets. Start with High for solo play. Balanced and Low reduce emitters independently of the wind simulation. Rain-wrapped storms add precipitation and thicker fog on maps with a rain object.

## Destruction and audio

Wind applies forces to the soft-body vehicle nodes at different points across the vehicle. It also affects existing loose objects that are vehicles in BeamNG’s simulation. The **Breakable props** button in Advanced places a shed and two fences in front of you on East Coast USA. Strong wind breaks those props into animated boards. Ordinary static map trees and buildings stay intact. Simulated flying wood is cosmetic and has a per-quality cap. Detached vehicle parts can receive wind if their sampled nodes are still part of the original soft-body vehicle. Individual detached clusters are not tracked as separate debris.

The default warning is a shared siren. **Fixed warning source** attenuates it from the touchdown point using the closest local player, so both players hear one warning mix. The tornado roar is an independent track whose volume follows the nearest player and funnel.

## Source and packaging

`mod/` mirrors the ZIP root. Run `python tools/package_mod.py` from this folder to rebuild the ZIP. `tools/generate_assets.py` regenerates the original particle art, sound and wood models using Python with NumPy, Pillow and SoundFile. The package includes the generated assets and runs without Python or other mods.

