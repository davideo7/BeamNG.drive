# Speed Multiplier for BeamNG.drive

Multiplies how fast your vehicle goes, from **1× (stock)** up to **10×**. Works in single player and in **local split-screen**, where every player has their own setting and their own menu.

![Speed Multiplier app](mod/ui/modules/apps/SpeedMultiplier/app.png)

Built against BeamNG.drive 0.40.5 (the current Steam version as of November 2026).

## Install (Steam version)

BeamNG.drive does not use the Steam Workshop. Mods go in the game's user folder, and the Steam copy uses the same folder.

1. Start BeamNG.drive from Steam. In the **Launcher**, choose **Manage User Folder → Open user folder**.
   (The default on Windows is `%LOCALAPPDATA%\BeamNG\BeamNG.drive\current`.)
2. Copy `speed_multiplier.zip` into the `mods` folder there. **Do not unzip it.**
3. Start the game.

If you installed an earlier version, replace the old zip with this one.

## Controller menu: the Mod Menu (split-screen and single player)

Each player opens their own **Mod Menu** with their own controller. It appears only in that player's part of the screen. The menu is shared with the Vehicle Size and Fillable Trunk mods, so it shows rows for each of these mods you have installed, plus **Teleport** rows in split-screen.

| Button | What it does |
| --- | --- |
| **Hold D-pad Down** (½ second) | Open your Mod Menu |
| **D-pad Up / Down** | Pick a row |
| **D-pad Left / Right** | Change the row (Speed: 0.5× steps, hold to keep changing) |
| **A** (Xbox) / **Cross** (PlayStation) | Speed: next preset (Off → 2× → 3× → 5× → 10×) |
| **Right** or **A** on "Teleport to Player N" | Jump to just behind that player's vehicle |
| **B** / **Circle**, or **hold D-pad Down** | Close the menu |

- The menu closes by itself after 10 seconds without input.
- While your menu is open, **your** D-pad and A/B only control the menu, so pressing Right won't also reset your car. Other players' controls aren't affected.
- A quick **tap** of D-pad Down still does whatever D-pad Down normally does in your controls. Holding it does that too, then opens the menu.
- Each player's speed follows **their own car**. Cars nobody is driving stay stock.
- If two players share one car, the lower-numbered player's setting is used.
- Teleporting resets your vehicle (it is set down fresh and repaired), like the game's own map teleport.
- Default bindings are included for **Xbox** and **PlayStation** controllers. For other controllers, or to use different buttons, go to **Options → Controls → Bindings**, open **Gameplay**, and look for the seven **Mod Menu** actions.

## Slider app (single player)

Split-screen hides the UI app menu, so the controller menu above is the way to go there. In single player you can also use the slider:

1. Load any map.
2. Press **Esc**, open **UI Apps**, click **Add app**, search for **Speed Multiplier**, and place it.
3. Drag the slider or click a preset. The slider controls Player 1.

The status line under the slider says what the mod is doing:

| Status | Meaning |
| --- | --- |
| Boosting: +0.68 g | Pushing right now, with the extra acceleration in g |
| Ready: press the throttle | Waiting for throttle input |
| In neutral or park | No push in N or P |
| Braking | No push while the brake or parking brake is on |
| Driven wheels off the ground | No push in the air, so the car does not turn into a rocket |
| Engine is off | Start the engine first |
| At the 1000 km/h safety limit | BeamNG's physics gets unstable beyond this, so the push stops |

All settings are saved in `settings/speedMultiplier.json` in your user folder, so they're still there after a restart.

## How it works

While you hold the throttle in a drive or reverse gear with the driven wheels on the ground, the whole vehicle is pushed along its heading with the game's own `thrusters.applyAccel` call. The push acts evenly on every node, so it:

- does not bend or tear the body,
- is not limited by tyre grip, and
- is not cut off by the rev limiter, so the gearbox does not cap your top speed.

The strength comes from your vehicle's own engine power and mass, so a bus stays slower than a supercar at the same setting. Air resistance grows with the square of speed, so going *m* times as fast needs about *m³* times the power. The mod tops up the power at the wheels to that level, with a cap on launch acceleration so standing starts stay drivable.

Simulated results with three stock vehicle profiles:

| Vehicle | 2× | 3× | 5× |
| --- | --- | --- | --- |
| Sedan, 204 PS / 1500 kg (stock 250 km/h) | 515 km/h (2.1×) | 776 km/h (3.1×) | 974 km/h (safety limit) |
| Supercar, 600 PS / 1400 kg (stock 340 km/h) | 630 km/h (1.9×) | 895 km/h (2.6×) | 979 km/h (safety limit) |
| Bus, 300 PS / 14 t (stock 110 km/h) | 216 km/h (2.0×) | 318 km/h (2.9×) | 459 km/h (4.2×) |

Real results depend on the vehicle, the road and the gradient.

## Which vehicles

- **Works:** stock cars, trucks, vans, buses and off-roaders, electric and hybrid vehicles, and most mod vehicles that use BeamNG's normal engine and gearbox.
- **Not boosted:** trailers, props, the walking character, boats and hovercraft driven by thrusters, and mod vehicles with fully custom controls.

## Files

```
speed_multiplier.zip
├── scripts/speed_multiplier/modScript.lua                     loads the game-side extension at startup
├── lua/ge/extensions/speedMultiplier.lua                      per-player settings, sends values to cars, Speed menu row
├── lua/ge/extensions/sharedModMenu.lua                        the controller Mod Menu and Teleport (shared by all three mods)
├── lua/ge/extensions/core/input/actions/sharedModMenu.json    the seven Mod Menu actions
├── settings/inputmaps/xideviceSharedModMenu.json              default Xbox bindings
├── settings/inputmaps/sce_pad_standardSharedModMenu.json      default PlayStation bindings
├── lua/vehicle/extensions/auto/speedMultiplierVE.lua          applies the push (idle at 1×)
└── ui/modules/apps/SpeedMultiplier/                           the slider app (app.json, app.js, app.png)
```

## Console

Open the Lua console with the **~** key, switch it to **GE** (game engine), and enter, for example:

```lua
speedMultiplier.setMultiplier(3)            -- Player 1
speedMultiplier.setPlayerMultiplier(1, 3)   -- Player 2 (players count from 0 here)
speedMultiplier.getPlayerMultiplier(1)
```

## Uninstall

Delete `speed_multiplier.zip` from the `mods` folder, or turn it off in the in-game **Mods** manager.

## Notes

- This is for **local** split-screen. In BeamMP online multiplayer, other players see your car going faster too, so check the server's rules first.
- It works in career mode as well, which makes the game much easier.
- If nothing happens when you hold D-pad Down, check **Options → Controls** for the **Mod Menu** actions and bind them to your controller.
- Installing Vehicle Size or Fillable Trunk too is fine: all three zips carry the same copy of the Mod Menu.
