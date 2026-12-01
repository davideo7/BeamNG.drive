# Fillable Trunk for BeamNG.drive

Fill your vehicle's trunk, bed or cargo area with **sand, water, bowling balls, rocks, wet concrete, gunpowder, packing peanuts, rubber ducks, ice cubes, Orbeez or bouncy balls**. The load really weighs something: a trunk full of wet concrete squats the car and changes how it brakes, turns and climbs.

![Fillable Trunk app](mod/ui/modules/apps/FillableTrunk/app.png)

Built against BeamNG.drive 0.40.5 (the current Steam version as of November 2026).

## Install (Steam version)

1. Start BeamNG.drive from Steam. In the **Launcher**, choose **Manage User Folder → Open user folder**.
2. Copy `fillable_trunk.zip` into the `mods` folder there. **Do not unzip it.**
3. Start the game.

It works on its own or together with Speed Multiplier and Vehicle Size. All three carry the same copy of the controller Mod Menu.

## Use it

**Slider app (single player):** press **Esc → UI Apps → Add app**, add **Fillable Trunk**, pick a load, and slide the fill. The weight shows top right. **Dump** tips the load out behind the car.

**Controller Mod Menu (single player and split-screen):** hold **D-pad Down**, then:

| Row | Left / Right | A / Cross |
| --- | --- | --- |
| **Trunk** | pick the load | |
| **Fill** | 10% steps (hold to keep going) | full / empty |
| **Dump the trunk** (when loaded) | Right: tip it out | tip it out |

The load belongs to the **vehicle**. Each player loads the car they're driving. It stays in that car when you switch, and comes back after a reset (R), Ctrl+R or a resize from Vehicle Size.

## The loads

| Load | Weight of a full ~0.5 m³ trunk | What it does |
| --- | --- | --- |
| Sand | ~800 kg | heavy, stays put |
| Water | ~500 kg | **sloshes**: surges forward when you brake and back when you accelerate, and slides to the outside of a corner |
| Bowling balls | ~400 kg | **rolls** around freely |
| Rocks | ~750 kg | heavy, stays put |
| Wet concrete | ~1.2 t | very heavy; shifts slowly and only a little |
| Gunpowder | ~475 kg | **goes boom in a hard crash** (see below) |
| Packing peanuts | ~5 kg | weighs nothing, spills everywhere |
| Rubber ducks | ~30 kg | light, bouncy spill |
| Ice cubes | ~275 kg | slides around; spilled cubes melt away |
| Orbeez | ~320 kg | rolls; spills as hundreds of colourful beads |
| Bouncy balls | ~300 kg | rolls; spills as balls that keep bouncing |

The exact weight depends on the vehicle's cargo area. A load is never more than 2.5 times the empty vehicle's weight.

## Gunpowder

Gunpowder is the arcade option. In a **hard crash**, a speed change of more than about 30 km/h in a tenth of a second, the trunk goes off with **one cartoon boom**:
- a burst of flame and smoke from the cargo area
- a bang
- a little hop

The gunpowder is used up. Hard braking or bumps don't set it off, and it doesn't set your car on fire.

## Spills

When the trunk or tailgate **pops open** (you open it, or a crash breaks the latch), part of the load pours out behind the car. Dumping from the menu or app does the same.
- **Orbeez** spill as hundreds of little rainbow beads, and **bouncy balls** keep bouncing.
- **Rubber ducks** tumble out, **ice cubes** slide and melt, **water** splashes, **sand and concrete** pile up, and **packing peanuts** float down.
- A spill takes part of the load with it (about half for sand and rocks, most of the water), so the car gets lighter.

## How it works

- **Where the weight goes:** BeamNG tags the trunk or bed nodes on vehicles that support career deliveries, and the mod uses those. On other vehicles it uses the floor and lower walls of the back 30% of the vehicle. It always leaves out the wheels, fuel tanks and the trunk lid.
- **The weight itself** is added to those nodes with the same call BeamNG's fuel tanks use, and eases in over about half a second.
- **Sloshing and rolling:** for loose loads, the weight is a mass on a spring inside the cargo area, pushed by braking, acceleration, corners and slopes. Each load has its own springiness: water surges, bowling balls roll far, and concrete barely moves.
- **Trunk opening:** the mod detects a latch at the back of the car letting go. Trailer hitches don't count.
- **Spills are visual.** They're simple bouncing balls drawn on screen, and other cars drive straight through them.

## Not in this version

These are the harder versions mentioned in the idea:
- **Every bead or ball as its own physics object** that cars can hit and push around. That would need hundreds of soft-body objects and would slow the game a lot.
- **True fluid simulation** for water and concrete. This version moves the weight around like a liquid would, but doesn't model the liquid itself.

## Files

```
fillable_trunk.zip
├── scripts/fillable_trunk/modScript.lua                       loads the extensions at startup
├── lua/ge/extensions/fillableTrunk.lua                        loads, menu rows, app, spill visuals
├── lua/vehicle/extensions/auto/fillableTrunkVE.lua            cargo area, weight, sloshing, gunpowder, latch spills
├── lua/ge/extensions/sharedModMenu.lua                        the controller Mod Menu and Teleport (shared by all three mods)
├── lua/ge/extensions/core/input/actions/sharedModMenu.json    the Mod Menu actions
├── settings/inputmaps/xideviceSharedModMenu.json              default Xbox bindings
├── settings/inputmaps/sce_pad_standardSharedModMenu.json      default PlayStation bindings
└── ui/modules/apps/FillableTrunk/                             the slider app
```

## Console

Open the Lua console with **~**, switch it to **GE**, and enter, for example:

```lua
fillableTrunk.setMaterial("orbeez")
fillableTrunk.setFill(0.8)
fillableTrunk.dump()
fillableTrunk.setPlayerCargo(1, "wetConcrete", 1)   -- Player 2's vehicle (players count from 0 here)
```

Load names: `sand`, `water`, `bowlingBalls`, `rocks`, `wetConcrete`, `gunpowder`, `packingPeanuts`, `rubberDucks`, `iceCubes`, `orbeez`, `bouncyBalls`.
