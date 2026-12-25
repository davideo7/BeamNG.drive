# Speed Multiplier for BeamNG.drive

Multiplies how fast your vehicle goes, from **1× (stock)** up to **10×**, in single player and in local split-screen, where every player has their own settings.

![Speed Multiplier app](mod/ui/modules/apps/SpeedMultiplier/app.png)

Built against BeamNG.drive 0.40.5 (the current Steam version as of November 2026).

## Install

1. In the BeamNG.drive **Launcher**, choose **Manage User Folder → Open user folder**.
2. Copy `speed_multiplier.zip` into the `mods` folder there. **Do not unzip it.**
3. Start the game.

If you use more of these mods, update all of their ZIPs together. They share one menu.

## Use it

- **App:** press **Esc → UI Apps → Add app** and add **Speed Multiplier**. Drag the slider or click a preset. The button at the top right opens the options.
- **Mod Menu:** press **Alt+Shift+M** for a window with the settings of all installed mods, or hold **D-pad Down** on a controller. [How the Mod Menu works](../README.md#the-mod-menu)
- **Keys:** **Alt+Shift+G** switches the boost on and off. Faster, slower and "hold to boost" can be bound under **Options → Controls → Bindings → Gameplay**.

| Option | What it does |
| --- | --- |
| **Boost** | *Always*, or only *while boost is held* (**G**, or a button you choose) |
| **Stronger brakes** | Brakes grow with the multiplier, so you can stop from the higher speeds |
| **High-speed grip** | From about 110 km/h, presses the car onto the road like a wing, by at most 0.7 g |
| **Speed limit** | The boost stops at this speed. The car's own engine can still go faster downhill |
| **Units** (app) | km/h or mph. It starts with the game's own setting |

While the boost is on, the app shows your speed, the fastest you have been, how hard the boost pushes, and why it is not pushing:

| Status | Meaning |
| --- | --- |
| Boosting: +0.68 g | Pushing right now, with the extra acceleration in g |
| Ready | Waiting for the throttle, or for the boost button |
| In neutral or park, Braking, Engine is off | No push in these cases |
| Driven wheels off the ground | No push in the air, so the car does not turn into a rocket |
| At your speed limit | The limit you set |
| At the 1000 km/h safety limit | BeamNG's physics gets unstable beyond this, so the push stops |

Each player's speed follows their own car. Cars nobody drives stay stock. If two players share a car, the lower-numbered player's setting counts. Everything is saved in `settings/speedMultiplier.json` in your user folder.

## How it works

While you hold the throttle in a drive or reverse gear with the driven wheels on the ground, the whole vehicle is pushed along its heading with the game's own `thrusters.applyAccel` call. The push acts evenly on every node, so it:

- does not bend or tear the body,
- is not limited by tyre grip, and
- is not cut off by the rev limiter, so the gearbox does not cap your top speed.

The strength comes from your vehicle's own engine power and mass, so a bus stays slower than a supercar at the same setting. Air resistance grows with the square of speed, so going *m* times as fast needs about *m³* times the power. The mod tops up the power at the wheels to that level, with a cap on launch acceleration so standing starts stay drivable. The push builds up over a moment instead of kicking in.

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
├── lua/ge/extensions/sharedModMenu.lua                        the Mod Menu (shared by all of these mods)
├── lua/ge/extensions/core/input/actions/                      the keys and buttons that can be bound
├── settings/inputmaps/                                        default bindings
├── lua/vehicle/extensions/auto/speedMultiplierVE.lua          applies the push (idle at 1×)
└── ui/modules/apps/SpeedMultiplier/                           the slider app (app.json, app.js, app.png)
```

## Console

Open the Lua console with the **~** key, switch it to **GE** (game engine), and enter, for example:

```lua
speedMultiplier.setMultiplier(3)            -- Player 1
speedMultiplier.setPlayerMultiplier(1, 3)   -- Player 2 (players count from 0 here)
speedMultiplier.getPlayerMultiplier(1)
speedMultiplier.setOption("topSpeed", 400, 0)   -- also "mode", "brakes", "grip"; the last number is the player
```

## Uninstall

Delete `speed_multiplier.zip` from the `mods` folder, or turn it off in the in-game **Mods** manager.

## Notes

- This is for **local** split-screen. In BeamMP online multiplayer, other players see your car going faster too, so check the server's rules first.
- It works in career mode as well, which makes the game much easier.
- If nothing happens when you hold D-pad Down, bind the **Mod Menu** actions to your controller under **Options → Controls**.
