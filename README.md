# Reaper Sim

A drone-operations simulator built in **Godot 4.7**. You are the ground crew of an MQ-9-class drone: fly it on autopilot, and do the real work through the camera. All missions are fictional.

## Gameplay

[![Mission 2, HVT TRACK](gameplay/v1_preview.gif)](gameplay/v1.mp4)

*Click the preview for the full video.*

| | |
|---|---|
| ![Infrared view](gameplay/p3.PNG) | ![Tracking a person](gameplay/p4.PNG) |
| Infrared view during TROOPS IN CONTACT | Tracking a person at full zoom, with the 9-line strike request |
| ![Strike on the road](gameplay/p5.PNG) | ![Loading screen](gameplay/p2.PNG) |
| Strike seen on the daylight camera | Loading screen |
| ![Free flight menu](gameplay/p1.PNG) | |
| Free flight setup | |

## Run it

1. Install Godot **4.7.x standard** (not .NET): https://godotengine.org/download
2. Godot → *Import* → select `project.godot` → *Edit*, then press **F5**.

You spawn at 15,000 ft, 126 kt, heading north, on autopilot HOLD. Press **3** to orbit, **C** to cycle cameras, **F1** for help.

### Controls

| | |
|---|---|
| **1 / 2 / 3 / 4** | Manual / Hold / Orbit here / Demo route |
| **Up / Down** | Autopilot altitude ±500 ft |
| **Left / Right** | Autopilot course ±10° |
| **PgUp / PgDn** (or **+ / −**) | Autopilot airspeed ±5 kt |
| **W/S, A/D, Q/E** | Manual pitch, roll, rudder |
| **Shift / Ctrl** | Manual throttle |
| **C** | Camera: chase → sensor preview → tower |
| **Right-drag, wheel** | Look around, zoom (FOV zoom in sensor view) |
| **T, P, R** | Time ×1–×16, pause, reset |
| **F3** | Telemetry graphs |
| **`** | Console (type `help`) |

Useful console commands: `orbit 3000 L` · `orbitat 1500 2500 2800` (orbit the main town) · `alt 18000` · `spd 110` · `wind 300 25 2` · `wind layered 250 8 30` · `isa 15` · `tp 8000 100` · `fuel 100`.

## Project layout

```
sim/         Engine-light core. No nodes, no rendering, testable headless.
  atmosphere.gd       ISA atmosphere to 20 km, with ISA deviation
  aircraft_params.gd  MQ-9-class data (Resource — editable in the inspector)
  flight_model.gd     6-DOF rigid body, stall model, turboprop, fuel burn
  autopilot.gd        HOLD / ORBIT / WAYPOINT + protections
  wind_model.gd       Layered, veering wind + turbulence + rotational gusts
  pid.gd
entities/aircraft.gd  Node wrapper: fixed 240 Hz substeps, telemetry
world/                Placeholder ground shader + test world (replaced in M2)
render/               Placeholder aircraft model (swap for glTF later)
ui/                   Telemetry graphs, debug console, fonts
tools/                Camera rig, key bindings, screenshot tour
scenes/test_flight.*  The M1 test scene (builds everything in code)
tests/flight_tests.gd Headless acceptance tests
entities/ mission/ data/ — reserved for later milestones
```

**Frames.** World uses Godot axes: X = east, Y = up, −Z = north, origin at the map centre. The aircraft node's −Z is the nose. Aerodynamics are computed in classic flight-dynamics axes (x nose, y right, z down) and converted with `FlightModel.to_aero()/from_aero()`, so textbook equations and signs apply unchanged.

**Units.** SI everywhere inside; feet, knots and fpm only for display.

## What the model does

- **Aerodynamics:** linear lift curve with a smooth stall break into a flat-plate model, plus induced drag. Full set of stability and control derivatives (pitch, roll and yaw damping; dihedral; weathercock stability; adverse yaw), control-surface rate limits, and a nose-down break at the stall.
- **Propulsion:** about 900 shp turboprop. Power lapses with air density, propeller efficiency is applied, static thrust is capped, and the engine has spool lag. Fuel burn is tied to power, and mass decreases as fuel burns.
- **Atmosphere:** ISA with hot/cold day deviation.
- **Wind:**
  - It strengthens and veers with height.
  - Gauss-Markov turbulence with Dryden length scales.
  - **Rotational gusts**, so long wings rock in rough air.
- **Autopilot:**
  - Altitude → vertical speed → pitch → elevator.
  - Course → bank → aileron.
  - Airspeed → throttle.
  - Yaw damper / turn coordinator, always on.
  - **Speed protection** during climbs.
  - **Angle-of-attack protection** that recovers from a stall.
  - Wind-corrected orbits with a bank-limited **minimum radius**.
  - **L1 guidance** for routes, with turn anticipation.

Parameters come from public figures (span, length, weights, engine rating) plus engineering estimates (wing area, inertias, derivatives). They are tuned for believable behaviour, not as authoritative aircraft data.

## Tests

```
godot --headless --path . --import
godot --headless --path . --script res://tests/flight_tests.gd
```

Latest run (all 9 pass):

```
PASS  trim: 5 min hold, calm air         max alt dev 0.00 m, max IAS dev 0.000 m/s, alpha 1.9 deg, thr 61%
PASS  altitude +1000 m                   within 20 m after 257 s, overshoot 0.0 m, final err -0.5 m
PASS  course 000 -> 090                  final err -0.03 deg, max bank 27.6 deg, alt dev 1.7 m
PASS  orbit 2 km, 20 kt crosswind        radius 2400 m, RMS 5.6 m, worst 7.6 m, bank up to 17.6 deg
PASS  waypoint square, 15 kt wind        legs completed 4/4, settled cross-track max 25.7 m
PASS  hold in moderate turbulence        max alt dev 5.0 m, max bank 5.3 deg, max IAS dev 14.0 kt
PASS  stall, then recovery               stall at 91 kt IAS, alpha peak 14.8 deg, height lost 303 m
PASS  cruise fuel flow (FL250)           98 kg/h at 174 kt TAS, endurance on full tanks ~18.4 h
PASS  max climb, speed protected         climb 930 fpm at 4909 ft, IAS 113 kt (min 112), thr 100%
```

Run them after any change to `sim/`. If a number moves, you changed how the aircraft flies.

### Screenshot tour

```
godot --path . -- --capture=/absolute/path/to/folder
```

Flies a short scripted sequence (chase, orbit over the town, sensor preview wide and zoomed, tower, overhead), saves PNGs and quits. Useful for spotting visual regressions.

## Known limitations (by design for M1)

- **Ground:** flat, procedural placeholder. Real terrain arrives in M2.
- **Ground handling:** no take-off or landing; the aircraft starts airborne and the ground is only a crash check.
- **Missing effects:** no Mach effects (irrelevant below M 0.4), no icing, no propeller torque or P-factor.
- **Sensor view:** the camera under the nose is only a preview. The gimballed turret, stabilisation, EO/IR and geolocation come in M3 and M4.
- **Key bindings:** registered in code (`tools/input_setup.gd`); they move to the InputMap with a rebinding screen in M5.

## Git

Commit `.godot/`-free: `.gitignore` is included. Binary assets (textures, models, DEMs) go through Git LFS via `.gitattributes`. Run `git lfs install` once.

## Ground control station (default screen)

The game starts in the GCS: sensor video with MQ-9-style symbology in the centre, flight display and autopilot on the left, tactical map and event log on the right. **F2** switches to the M1 development view (chase/tower cameras, graphs).

| | |
|---|---|
| **Video: drag** | Slew the sensor |
| **Video: wheel, Z / X** | Zoom (WIDE 22°, MEDM 6°, NARO 1.6°, ULTN 0.5°) |
| **Video: double-click** | Stare at that point |
| **L / G** | Laser range / toggle GEO stare and RATE |
| **Map: left click / right click / drag** | Cue sensor / loiter there / pan |
| **Autopilot panel** | Modes, ALT/IAS/CRS/radius steps, LOITER AT SPI |

## M2 progress (terrain and world)

Real terrain is in: a fictionalised 28.7 km map from the Copernicus GLO-30 DEM (Draa valley area, Morocco), rendered with Terrain3D 1.1.0 (`addons/`). The flat M1 world is still available with `godot --path . -- --world=flat`. Terrain checks: `godot --headless --path . --script res://tests/terrain_tests.gd`. Remaining M2 items:

1. Terrain3D heightmap built from the Copernicus 30 m elevation model.
2. A material for the ground textures.
3. Road network.
4. Hand-built town.
5. Vegetation.
6. Time of day.
7. Cloud layer.

`TestWorld.ground_height()` is the single seam: replace it, and the flight model, autopilot and cameras keep working.

## Credits

Third-party models, data and textures and their required attributions are listed in [CREDITS.md](CREDITS.md).
