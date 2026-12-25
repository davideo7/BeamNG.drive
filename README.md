# BeamNG.drive mods

Five mods for BeamNG.drive on PC. Each works on its own, and all of them work together.

| Mod | What it does | Download |
|---|---|---|
| [Destructible World](Destructible%20World/README.md) | Trees, fences, signs, poles, walls and buildings break. Bigger vehicles break more. | [`DestructibleWorld.zip`](Destructible%20World/DestructibleWorld.zip) |
| [Tornado Pursuit](Tornado%20Pursuit/README.md) | Tornadoes that chase you, throw cars and wreck the map | [`tornado_pursuit_davideo7.zip`](Tornado%20Pursuit/tornado_pursuit_davideo7.zip) |
| [Speed Multiplier](Speed%20Multiplier/README.md) | Makes your vehicle up to 10 times as fast | [`speed_multiplier.zip`](Speed%20Multiplier/speed_multiplier.zip) |
| [Vehicle Size](Vehicle%20Size/README.md) | Makes vehicles half to five times their size | [`vehicle_size.zip`](Vehicle%20Size/vehicle_size.zip) |
| [Fillable Trunk](Fillable%20Trunk/README.md) | Loads your trunk with sand, water, gold bars, rubber ducks and more | [`fillable_trunk.zip`](Fillable%20Trunk/fillable_trunk.zip) |

## Install

1. In the BeamNG.drive **Launcher**, choose **Manage User Folder → Open user folder**.
2. Copy the ZIPs you want into the `mods` folder there. **Do not unzip them.**
3. Start the game.

When you update, replace **all** of these ZIPs together. They share one menu, and an old copy of it can hide the new settings.

## The Mod Menu

One menu has the settings of every mod here that you have installed.

| | Open | Use |
|---|---|---|
| **Keyboard and mouse** | **Alt+Shift+M** | A window with a tab for each mod |
| **Controller** | Hold **D-pad Down** for half a second | **Up / Down** choose, **Left / Right** change, **A** (Cross) opens a mod's page or runs a row, **B** (Circle) goes back |

- In split-screen, every player has their own controller menu in their own part of the screen, plus **Teleport** rows to jump to the other players.
- While your controller menu is open, your D-pad and A / B only drive the menu. It closes after 12 seconds without input, or when you hold D-pad Down again.
- A quick tap of D-pad Down still does its normal job.
- All keys and buttons can be changed under **Options → Controls → Bindings → Gameplay**.

Other default keys:

| Key | Does |
|---|---|
| **G** (hold) | Speed Multiplier: boost, when Boost is set to "While boost is held" |
| **Alt+Shift+G** | Speed Multiplier on / off |
| **Alt+Shift+T** / **Alt+Shift+Y** | Tornado settings / clear all storms |
| **Alt+Shift+U** / **Alt+Shift+J** | Destructible World settings / repair the world |

## Works well together

- **Vehicle Size + Destructible World:** set Weight to "Grows with size" and a giant goes through walls.
- **Vehicle Size + Speed Multiplier:** heavy giants are slow on their own engine. The multiplier fixes that.
- **Tornado Pursuit + Destructible World:** storms tear up trees, fences and small buildings.

## Development

The Mod Menu's only source is `Tools/shared`. `python3 Tools/build.py` copies it into every mod and rebuilds and checks all ZIPs. `python3 Tools/build.py --check` only checks.

```bash
for t in menu speed size trunk tornado; do luajit Tools/tests/$t.lua || break; done
```

These tests use small stand-ins for the game. They check what the mods decide, not how it looks, sounds or feels in BeamNG.
