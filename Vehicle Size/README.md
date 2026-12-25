# Vehicle Size for BeamNG.drive

Makes the vehicle you drive bigger or smaller, from **0.5× (half size)** up to **5× (five times bigger)**, in single player and local split-screen, where every player resizes their own vehicle.

![Vehicle Size app](mod/ui/modules/apps/VehicleSize/app.png)

Built against BeamNG.drive 0.40.5 (the current Steam version as of November 2026).

## Install

1. In the BeamNG.drive **Launcher**, choose **Manage User Folder → Open user folder**.
2. Copy `vehicle_size.zip` into the `mods` folder there. **Do not unzip it.**
3. Start the game.

If you use more of these mods, update all of their ZIPs together. They share one menu.

## Use it

- **App:** press **Esc → UI Apps → Add app** and add **Vehicle Size**. Drag the slider and **let go**, or click a preset. The button at the top right opens the options.
- **Mod Menu:** press **Alt+Shift+M** for a window with the settings of all installed mods, or hold **D-pad Down** on a controller. [How the Mod Menu works](../README.md#the-mod-menu)
- **Keys:** bigger, smaller and normal size can be bound under **Options → Controls → Bindings → Gameplay**.

The vehicle is rebuilt at the new size, which also **repairs** it. In the menu this happens about a second after your last change, so going from 1× to 3× rebuilds it once.

| Option | What it does |
| --- | --- |
| **Weight: like stock** | Drives like the stock vehicle, whatever its size |
| **Weight: grows with size** | A 3× car weighs three times as much, and its body, springs and brakes are that much stronger. It hits harder and accelerates more slowly. A 0.5× car is light and quick. |
| **New vehicles too** | Every vehicle you spawn gets the size and weight you chose last |
| **Resize every vehicle** | Gives all vehicles on the map this size, one after the other. AI drivers may need to be started again. |

## How it works

A BeamNG vehicle is built from its JBeam data every time it spawns. The mod hooks the game's loader (`onJbeamLoadingPhase1`) and scales that data before the wheels are generated:

| What | Change at size *s* | Why |
| --- | --- | --- |
| Node positions, wheel and tyre sizes, body meshes, prop and light positions, camera distances | × *s* | the vehicle looks *s* times bigger |
| Weight | unchanged, or × *s* | so it handles like the stock vehicle, or hits like a giant |
| Springs | ÷ *s* | every part sags and flexes the same, relative to its size |
| Dampers | ÷ √*s* | same damping feel |
| Tyre pressure | ÷ *s*² | bigger tyres carry the same weight the same way |
| Wheel-axle gear ratio, brake torque | × *s* | same pulling and braking force with bigger wheels, same speed per engine RPM |
| Drag and lift coefficients | ÷ *s*² | bigger surfaces don't slow it down |

The result is a vehicle that looks *s* times bigger or smaller and **drives like the stock one**: similar acceleration, top speed, braking and handling.

With the weight set to grow, every force in the structure (springs, dampers, the strength of each part, tyre pressure, brakes) grows by the same factor as the weight. Each part then moves exactly as it did, so the simulation stays as stable. The engine keeps its power.

The size is saved in the vehicle's config, so it **survives part changes and Ctrl+R**. After rebuilding, the vehicle is set down safely on the ground and moved clear of anything it would overlap.

## Limits

- **Small moving parts keep their normal size.** BeamNG can scale body meshes but not "props": the steering wheel, gauge needles, wipers and some lights. They stay in the right place, but look tiny at 5× and oversized at 0.5×.
- **The driver** (the character in the seat) keeps their normal size.
- **The walking character** can't be resized.
- **Very big tyres are bumpier at speed.** They keep the stock number of tread nodes spread over a larger tyre.
- **A real giant would weigh even more.** Weight in nature grows with the cube of the size. The engine and the physics would not cope with that.

## Files

```
vehicle_size.zip
├── scripts/vehicle_size/modScript.lua                         loads the extensions at startup
├── lua/ge/extensions/vehicleSize.lua                          scales vehicles as they load, Size menu row
├── lua/ge/extensions/sharedModMenu.lua                        the Mod Menu (shared by all of these mods)
├── lua/ge/extensions/core/input/actions/                      the keys and buttons that can be bound
├── settings/inputmaps/                                        default bindings
└── ui/modules/apps/VehicleSize/                               the slider app (app.json, app.js, app.png)
```

## Console

Open the Lua console with the **~** key, switch it to **GE** (game engine), and enter, for example:

```lua
vehicleSize.setSize(2)                -- Player 1's vehicle
vehicleSize.setPlayerSize(1, 0.5)     -- Player 2's vehicle (players count from 0 here)
vehicleSize.getPlayerSize(1)
vehicleSize.setWeight("heavy", 0)      -- or "stock"
vehicleSize.setKeep(true, 0)           -- new vehicles too
vehicleSize.resizeAll(0)
```

## Uninstall

Delete `vehicle_size.zip` from the `mods` folder, or turn it off in the in-game **Mods** manager. Resized vehicles go back to normal the next time they're spawned.
