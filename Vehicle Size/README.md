# Vehicle Size for BeamNG.drive

Makes the vehicle you drive bigger or smaller, from **0.5× (half size)** up to **5× (five times bigger)**. Use the slider app in single player, or the controller **Mod Menu** in single player and local split-screen, where every player resizes their own vehicle.

![Vehicle Size app](mod/ui/modules/apps/VehicleSize/app.png)

Built against BeamNG.drive 0.40.5 (the current Steam version as of November 2026).

## Install (Steam version)

BeamNG.drive does not use the Steam Workshop. Mods go in the game's user folder, and the Steam copy uses the same folder.

1. Start BeamNG.drive from Steam. In the **Launcher**, choose **Manage User Folder → Open user folder**.
   (The default on Windows is `%LOCALAPPDATA%\BeamNG\BeamNG.drive\current`.)
2. Copy `vehicle_size.zip` into the `mods` folder there. **Do not unzip it.**
3. Start the game.

It works on its own or together with Speed Multiplier and Fillable Trunk. All three carry the same copy of the Mod Menu.

## Slider app (single player)

1. Load any map.
2. Press **Esc**, open **UI Apps**, click **Add app**, search for **Vehicle Size**, and place it.
3. Drag the slider and **let go**, or click a preset (**0.5×, 1×, 2×, 3×, 5×**).

The vehicle is rebuilt at the new size when you release the slider. Rebuilding also **repairs** it, just like changing a part in the parts menu.

## Controller menu: the Mod Menu (split-screen and single player)

| Button | What it does |
| --- | --- |
| **Hold D-pad Down** (½ second) | Open your Mod Menu (drawn only in your part of the screen) |
| **D-pad Up / Down** | Pick a row: choose **Size** |
| **D-pad Left / Right** | Smaller / bigger: 0.5, 0.6, 0.75, 0.9, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 3.5, 4, 4.5, 5 |
| **A** (Xbox) / **Cross** (PlayStation) | Next preset: 0.5× → 1× → 2× → 3× → 5× |
| **Right** or **A** on "Teleport to Player N" | Jump to just behind that player's vehicle |
| **B** / **Circle**, or **hold D-pad Down** | Close the menu |

- Your vehicle is rebuilt about a second after your last Left/Right press, so going from 1× to 3× rebuilds it once, not eight times.
- Each player resizes their own vehicle, and stays seated in it while it rebuilds.
- While your menu is open, your D-pad and A/B only control the menu. Other players aren't affected.
- A quick **tap** of D-pad Down still does its normal job.
- To change the buttons, go to **Options → Controls → Bindings → Gameplay** and look for the **Mod Menu** actions.

## How it works

A BeamNG vehicle is built from its JBeam data every time it spawns. The mod hooks the game's loader (`onJbeamLoadingPhase1`) and scales that data before the wheels are generated:

| What | Change at size *s* | Why |
| --- | --- | --- |
| Node positions, wheel and tyre sizes, body meshes, prop and light positions, camera distances | × *s* | the vehicle looks *s* times bigger |
| Weight | unchanged | so it handles like the stock vehicle |
| Springs | ÷ *s* | every part sags and flexes the same, relative to its size |
| Dampers | ÷ √*s* | same damping feel |
| Tyre pressure | ÷ *s*² | bigger tyres carry the same weight the same way |
| Wheel-axle gear ratio, brake torque | × *s* | same pulling and braking force with bigger wheels, same speed per engine RPM |
| Drag and lift coefficients | ÷ *s*² | bigger surfaces don't slow it down |

The result is a vehicle that looks *s* times bigger or smaller and **drives like the stock one**: similar acceleration, top speed, braking and handling.

The size is saved in the vehicle's config, so it **survives part changes and Ctrl+R**. After rebuilding, the vehicle is set down safely on the ground and moved clear of anything it would overlap.

## Limits

- **Small moving parts keep their normal size.** BeamNG can scale body meshes but not "props": the steering wheel, gauge needles, wipers and some lights. They stay in the right place, but look tiny at 5× and oversized at 0.5×.
- **The driver** (the character in the seat) keeps their normal size.
- **The walking character** can't be resized.
- **Weight doesn't change.** A 5× car is huge but weighs the same as the stock car, so it won't flatten traffic the way a real giant would.
- **Very big tyres are bumpier at speed.** They keep the stock number of tread nodes spread over a larger tyre.
- **New vehicles spawn at normal size.** The size belongs to the vehicle you resized.

## Files

```
vehicle_size.zip
├── scripts/vehicle_size/modScript.lua                         loads the extensions at startup
├── lua/ge/extensions/vehicleSize.lua                          scales vehicles as they load, Size menu row
├── lua/ge/extensions/sharedModMenu.lua                        the controller Mod Menu and Teleport (shared by all three mods)
├── lua/ge/extensions/core/input/actions/sharedModMenu.json    the seven Mod Menu actions
├── settings/inputmaps/xideviceSharedModMenu.json              default Xbox bindings
├── settings/inputmaps/sce_pad_standardSharedModMenu.json      default PlayStation bindings
└── ui/modules/apps/VehicleSize/                               the slider app (app.json, app.js, app.png)
```

## Console

Open the Lua console with the **~** key, switch it to **GE** (game engine), and enter, for example:

```lua
vehicleSize.setSize(2)                -- Player 1's vehicle
vehicleSize.setPlayerSize(1, 0.5)     -- Player 2's vehicle (players count from 0 here)
vehicleSize.getPlayerSize(1)
```

## Uninstall

Delete `vehicle_size.zip` from the `mods` folder, or turn it off in the in-game **Mods** manager. Resized vehicles go back to normal the next time they're spawned.
