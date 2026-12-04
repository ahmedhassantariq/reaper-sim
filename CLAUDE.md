# CLAUDE.md — Reaper Sim

Handoff and working guide for Claude Code. Read this fully before changing anything.

## What this project is

A realistic drone-operations simulator / game. The player is the **ground control station crew** of a drone like the MQ-9 Reaper. They fly it mostly through the **autopilot** and do the real work through the **gimballed camera (sensor turret)**.

- **Mission types (later phases):** surveillance, strike, defense, recon.
- **Phase 1 priority:** graphics and flight physics.
- **The core design insight:** *the camera is the game.* Realism in the sensor view (EO/IR look, noise, zoom, link latency, geolocation) matters more than how the aircraft looks from outside.

## Decisions already made (don't relitigate without the user)

- **Engine:** Godot **4.7.x stable**, Forward+ renderer. Pinned for all of phase 1. Chosen over Unreal for iteration speed and setup cost. The game is mostly viewed through a grainy sensor feed, so Unreal's photoreal lighting adds little.
- **Language:** GDScript. Move a hot path to C++ (GDExtension) only if profiling demands it.
- **Units:** SI everywhere internally. Feet, knots and fpm only for display.
- **World frame:** Godot axes. X = east, Y = up, −Z = north. Origin = map centre.
- **Map:** a fictional region built from real elevation data (Copernicus GLO-30 DEM). Play area 40×40 km (was 20×20 km; enlarged at the user's request 2026-11-20, phase B), map 49.152 km square. No globe streaming in phase 1 (the Cesium/3D Tiles for Godot plugin is too immature).
- **Precision:** stay with standard single-precision floats. Test jitter early: aircraft at the map edge, max zoom, target at the far edge. If it jitters, add a floating origin before considering a double-precision engine build.
- **Aircraft physics:** a custom fixed-step integrator, **not** Godot's RigidBody. Jolt is for collisions, debris and ground vehicles only.
- **Map panel:** 2D (pre-rendered terrain image plus vector overlays), not a second 3D camera.
- **Visual language:** one style only. In-mission UI follows the authentic monochrome sensor-HUD look (green-on-grey symbology, coordinates, heading tape, range readouts). Decorative styles are for menus and briefings only.
- **Weapons:** plausible gameplay abstractions, never engineering-accurate ballistics or guidance. Brought into phase 1 at the user's request (2026-11-20): stores, release, strike effects (see "Weapons release and strike effects").

## Phase 1 goal

**Vertical slice, done means:**
- A player launches an MQ-9-class drone over a 40×40 km area (20×20 km until phase B) and flies it via the autopilot.
- They find a vehicle with the EO/IR camera and keep tracking it through a town until the mission ends.
- It runs at 60 fps at 1080p on a mid-range GPU. **Raised by the user (2026-11-20): 120 fps, consistently, in the crew screen at 1080p on the dev PC** (GTX 1080, i7-4790, 180 Hz monitor): mean and 95th-percentile frame time under 8.3 ms, measured with `--tour=baseperf` / `--tour=strikeperf`. The other views (dev, chase, tower) are not held to it.

**Out of scope for phase 1:** other drones, multiplayer, campaign, globe streaming, take-off and landing.

## Milestones

| # | Milestone | Status | Done when |
|---|---|---|---|
| M0 | Setup: repo, structure, telemetry tools | **DONE** | Scene runs with live graphs |
| M1 | Flight core: ISA, 6-DOF, autopilot, wind/turbulence | **DONE** | 9/9 tests pass (see below) |
| M2 | Terrain and world | **IN PROGRESS** (all content done: terrain, textures, river/oasis, roads, town, vegetation, sky; perf + precision pass left) | Flyover at 15–25k ft holds 60 fps; the town reads as real at max zoom |
| M3 | Camera turret | **PARTLY DONE** (turret, geo-stare, slew limits, FOV steps, LRF, geolocation, video tracker 2026-11-20; no stabilisation jitter yet) | Locked point stays fixed on the ground through a full orbit |
| M4 | Thermal and image pipeline | **PARTLY DONE** (heat model, IR WHT/BLK with AGC + noise + NUC, LLTV, fusion, colour DTV, designator, nose camera, datalink delay + compression 2026-11-21; no hot entities until M6) | A screenshot sits convincingly beside a real targeting-pod still |
| M5 | Control-station UI | **PREVIEW** (GCS screen built ahead of M3/M4 at the user's request; menus, settings and key rebinding done 2026-11-20) | Full mission flyable without debug UI |
| M6 | Ground life | **IN PROGRESS** (traffic, daily routines, prayer times, drivers, vehicle IR done 2026-11-20 as missions step 1; no vehicle/person tracker, no fields or night lights) | A vehicle can be followed across town convincingly |
| M7 | Mission slice | **IN PROGRESS** (mission framework, tracker, ID, CDE, clearance; missions 1 PATTERN OF LIFE, 2 HVT TRACK, 3 CONVOY OVERWATCH, 4 TROOPS IN CONTACT (CAS, 9-line) and 5 DAMAGE ASSESSMENT (BDA) playable, 2026-11-21: the five-mission set is complete) | Surveillance mission playable start to finish |
| M8 | Polish and performance | | Performance target met, no known blockers |

What each milestone contains:
- **M2:** Terrain3D heightmap from the DEM, blended ground textures, roads, one hand-built town, vegetation, time of day, haze and cloud layer.
- **M3:** gimbal with turn-rate limits and stabilisation, slew control, FOV steps, laser rangefinder, crosshair-to-coordinates (terrain raycast), point lock.
- **M4:** white-hot/black-hot thermal modes, per-material and per-entity heat model plus sun loading, noise, gain control, blur, compression artifacts, datalink delay (line-of-sight vs satellite).
- **M5:** one visual language, HUD symbology, map panel, status panel, InputMap with rebinding.
- **M6:** traffic on the road network, pedestrians, daily routines, heat signatures.
- **M7:** find, identify and track a vehicle, keep tracking it through occlusion; scoring and debrief.
- **M8:** profiling, level-of-detail tuning.

**If time gets tight, cut from M6, never from M3/M4.**

## Project layout

```
project.godot            Godot 4.7, physics 60 Hz (was 120; strike perf pass) on its own thread, physics interpolation ON, MSAA 2x
sim/                     ENGINE-LIGHT CORE: RefCounted/Resource only. No Nodes, no rendering.
  atmosphere.gd          ISA to 20 km + ISA deviation. Call update(alt), read fields.
  aircraft_params.gd     MQ-9-class data as an @export Resource (edit in inspector)
  flight_model.gd        6-DOF rigid body, stall model, turboprop, fuel burn, ground crash check
  autopilot.gd           MANUAL/HOLD/ORBIT/WAYPOINT, speed + AoA protection, L1 route guidance
  wind_model.gd          layered/veering wind, Gauss-Markov turbulence, rotational gusts
  pid.gd                 PID with anti-windup, measured-rate D, bumpless preload
  stores.gd              7 external stations, store catalogue, presets; mass, drag, lateral CG, inertia, ER pod fuel (carriage only)
  thermal_model.gd       IR heat model: air temp cycle + per-class soaked heat, night cooling, evaporation -> shader lookup table
  auto_gain.gd           sensor AGC: percentile window + smoothing (IR), tested headless
  datalink.gd            DataLink: OFF/LOS/SATCOM delay + jitter, uplink command queue, encoder quality from image motion, dropouts (tested)
  solar.gd               solar position (shared by SkyController and the heat model)
entities/aircraft.gd     Node3D wrapper: 240 Hz substeps inside _physics_process, telemetry()
entities/sensor_turret.gd  MTS-class gimballed sensor: GEO stare / RATE, slew + gimbal limits, FOV steps, LRF, footprint
entities/sensor_tracker.gd  video tracker: tag (V), follow, person -> car hand-over, coast, lose; identification hold (PID)
sim/identification.gd    Johnson criteria + TTPF: detect / recognise / identify probabilities from FOV, slant, detector lines (tested)
entities/weapons_system.gd  master arm, station select, release check, rounds in flight, impacts -> StrikeEffects, BDA
sim/weapons.gd           weapon flight (gameplay abstraction): boost, drag, PN / pursuit steering, laser / GPS aim, release zone fly-out
world/people.gd          PeopleManager: 380 residents (town 260, villages 40 each) on daily routines + 140 drivers; blast reaction.
                         Drawn as one MultiMesh per (settlement, model) from vertex animation textures; indoors = no slot
world/traffic.gd         TrafficManager: 140 vehicles on the road graph (IDM car-following, junction reservation, parking,
                         through traffic at map exits), simulation LOD around the sensor's look point; parked/leaving signals
world/vehicle_kit.gd     procedural sedan / pickup / box truck / minibus meshes (vertex alpha = engine + tyre heat mask)
sim/routine.gd           prayer times from the solar position (local solar hours; tested)
tools/world/build_road_graph.py   roads.json -> data/world/road_graph.json (junctions found by intersection, T-joins)
world/strike_effects.gd  impacts: fireball flipbook, plume, dirt, scorch + heat, house fracture (Jolt rigid bodies), ground patch
render/explosion.gdshader, smoke_puff.gdshader, scorch.gdshader, shockwave.gdshader   effect shaders, each with an IR branch
render/muzzle_flash.gdshader  mission fighters' muzzle flashes (HDR star billboard: bright in DTV, white-hot in IR)
                         (explosion_legacy.gdshader: the old single-angle flipbook, fallback only)
sim/blast.gd             air blast: overpressure vs distance, shock front radius over time (tested)
assets/sfx/ + tools/sfx/synth_explosion.py   synthesized explosion sounds (near / far)
assets/models/people/    person_<variant>.glb (6 adults, game_engine rig, walk/idle/down) + people.json
assets/models/house/fractured/  <shape>.glb chunks + fractured.json (volumes, convex hulls)
assets/fx/               explosion_<el20|el45|el70>_<vis|ir|flow>.png flipbooks (Mantaflow bake) + explosion.json, smoke_puff.png
tools/models/make_people.py + people_anim.py   MPFB people (run inside Blender)
tools/models/bake_people_vat.gd   people animations -> assets/models/people/vat/ (run with a GPU, not --headless)
tools/models/people_poses.gd      poses authored in Godot for the bake (dig: kneeling, working at the ground)
tools/models/vat_preview.gd       renders the baked clips side by side with the crowd material (check after any bake)
tools/models/fracture_houses.py   Voronoi fracture of the house models (blender -b)
tools/fx/bake_explosion.py + pack_flipbook.py   Mantaflow fireball/smoke bake -> flipbooks
world/geo_ref.gd         world metres <-> lat/lon (display), same projection as the DEM build
world/terrain_world.gd   M2 world: Terrain3D from data/terrain/, sky, sun, haze, skirt. ground_height(x,z) is THE terrain seam (m MSL)
world/test_world.gd      M1 flat world, still selectable with `-- --world=flat` (same sun/ground_height interface)
world/ground.gdshader    Procedural farmland/roads/runway shader (M1 flat world only)
addons/terrain_3d/       Terrain3D 1.1.0 (GDExtension, supports Godot 4.5-4.8). Unmodified vendor copy.
data/terrain/            terrain.r16 + terrain.json (16 m heightmap), control.bin.z (4 m material map), colormap.png, preview.png. Built output: don't hand-edit.
data/world/              river.json, town_site.json (trace_river.py; river extended by extend_world.py); villages.json (extend_world.py);
                         roads.json (build_roads.py + extend_world.py + town and village streets);
                         town.json (build_town.py: ~3,600 oriented boxes; "villages": 3 x ~500 boxes from build_villages.py)
                         vegetation.bin/.json (scatter_vegetation.py: ~600k palms/acacias/bushes/boulders)
data/textures/           7 ground materials packed for Terrain3D (+ materials.json: slot, tone, tile size, normal depth). Built by pack.py.
tools/dem/               glo30.py (GLO-30 reader, numpy only), build_heightmap.py (crop/project/resample/edge-blend/materials/colour map)
tools/world/             trace_river.py: drainage routing -> river course, bed profile, town site
                         extend_world.py: 49 km map: river extension, village sites, roads onward; build_villages.py: village layouts
                         build_roads.py: least-cost highway/piste routing; build_town.py: town layout (compounds, mosque, market, streets)
world/road_network.gd    draped road ribbons from roads.json (one mesh per class)
world/town_builder.gd    town meshes from town.json (merged per material, roof parapets added)
world/mesh_kit.gd        box/quad helpers with correct winding, triplanar material
assets/models/drone/     drone.glb + drone.json (sensor ball, prop hub, wing tips in body axes). tools/models/convert_drone.py
assets/models/house/     houses.glb (6 shapes x desert/concrete skins) + houses.json. tools/models/prepare_house.py. CC-BY-4.0
CREDITS.md               third-party assets and required attributions (CC-BY houses, Copernicus DEM, ambientCG, Terrain3D)
world/vegetation_builder.gd  procedural low-poly palm/acacia/bush/boulder; MultiMesh per 1 km tile per type
world/sky_controller.gd  mission UTC clock + solar position (day/lat/lon) -> sun, ambient, fog, sky colours
world/sky.gdshader       gradient sky, sun glow/disc, high cirrus (no TIME: radiance only re-rendered on change)
tools/textures/          pack.py: ambientCG sets -> Terrain3D albedo+height / normal+roughness, tone-matched
render/aircraft_visual.gd  The user's CAD model (MQ-1 Predator STEP -> assets/models/drone/drone.glb), scaled to the
                         20.1 m sim span, origin = estimated CG; adds prop, nav lights, strobe from drone.json
tools/camera_rig.gd      CHASE / SENSOR preview / TOWER; adjusts sun shadow cascades per view
render/ir.gdshaderinc    IR camera test (cull mask without layer 20) + class lookup: included by every world shader
render/world_lit.gdshaderinc + world_material.gd   the world's materials (triplanar/flat/solid/textured) with the IR branch
render/thermal_controller.gd  heat model -> global shader params (ir_lut, ir_sun_k) + the IR camera's Environment
tools/input_setup.gd     Key bindings registered in code (moves to InputMap in M5)
app/app.gd               App autoload: settings (user://settings.cfg), applying them (window, vsync, frame cap,
                         audio, key bindings), the screen flow (menu -> loading -> flight -> back), launch config
ui/menu/                 Menus (part 1 of the menu work): main_menu.gd (start screen), free_flight_screen.gd,
                         settings_screen.gd (DISPLAY/AUDIO/CONTROLS/SIMULATION, key rebinding), pause_menu.gd (Esc,
                         + key reference F1), loading_screen.gd (the user's MQ-9 photo, assets/ui/loading_mq9.jpg, title on a band low across it), menu_theme.gd (Theme built from the GCS palette),
                         missions_screen.gd (mission select + briefing), debrief_screen.gd (end of mission, over the paused flight)
scenes/main_menu.tscn    The main scene. Command-line tours/worlds/loadouts (or --direct) skip it and start the flight
tools/menu_tour.gd       Menu screenshot tour (--menushots=dir)
tests/ui_tests.gd        Headless menu checks (settings round trip, rebinding, screens build)
tools/capture_tour.gd    Scripted screenshot tour (--capture=dir)
ui/                      telemetry_graphs.gd, debug_console.gd, ui_fonts.gd (M1 dev view)
ui/gcs/                  Ground control station (default in-mission screen; F2 = dev view):
                           gcs_screen.gd (layout, top bar, cautions, clock), gcs_style.gd (THE palette/fonts/frames),
                           gcs_panel.gd (base: frame + immediate-mode buttons, 15 Hz redraw, one panel per frame), sensor_video.gd +
                           eo_video.gdshader (all channels' image processing; sensor_video.gd = viewports, AGC, ref-3 symbology, datalink delay ring),
                           datalink_encode.gdshader (block compression look per downlinked frame), flight_panel.gd, autopilot_panel.gd,
                           sensor_panel.gd, tactical_map.gd, event_log.gd, stores_panel.gd (SMS page, tab beside AUTOPILOT),
                           comms_panel.gd (mission COMMS: objectives, radio, reply buttons, SKIP; tab beside the event LOG)
tools/map/render_map.py  pre-renders data/map/tactical_map.png from the terrain + materials
docs/drone_photos.zip    the user's UI references (ref 3 = sensor video; refs 2/4 = panel style; ref 1 = map overlays)
scenes/test_flight.*     Test scene; builds everything in code; console command interpreter
tests/flight_tests.gd    Headless acceptance tests (extends SceneTree)
tests/terrain_tests.gd   Headless terrain-seam checks (height vs DEM file, axes, edge, spawn clearance)
tests/sensor_tests.gd    Headless heat-model and AGC checks
tests/weapons_tests.gd   Headless weapons checks (accuracy, zone vs fly-out, laser lost, release mass, interlocks)
tests/traffic_tests.gd   Headless traffic checks (speeds, no collisions, no gridlock, parking, LOD stepping)
tests/life_tests.gd      Headless ground-life checks (prayer times, 24 h outdoor rhythm, mosque attendance, drivers)
mission/                 Missions (missions step 2): mission_director.gd (MissionDirector: places actors, events, objectives,
                         radio, ROE, skip, result) + one JSON file per mission (m01_pattern_of_life.json, m02_hvt_track.json, m03_convoy_overwatch.json, m04_troops_in_contact.json, m05_bda.json; format in the director's header)
tests/mission_tests.gd   Headless mission checks (every file valid; mission 1 with a good and a lazy stand-in operator; radio voice coverage)
mission/radio_voice.gd   RadioVoice: speaks the mission radio (squelch, hiss, the line) on the "Radio" bus (App.radio_bus)
tools/sfx/radio_lines.py  every radio line -> data/radio/manifest.json (+ ElevenLabs generation with ELEVENLABS_API_KEY)
data/radio/              voices.json (voice per callsign), manifest.json (line -> spoken text -> assets/sfx/radio/<id>.mp3)
tools/sfx/synth_radio.py + radio_bus_check.gd + radio_stage_check.gd   squelch / hiss sounds; in-game radio recording and per-stage levels
```

**Architecture rule:** `sim/` must never depend on Nodes or rendering. That keeps it headless-testable and lets JSBSim be swapped in later (via GDExtension) behind the same interface.

## Frames and conventions

- **Three frames:**
  - **World:** X east, Y up, −Z north.
  - **Body (Godot node):** X right wing, Y up, −Z nose.
  - **Aero (textbook flight dynamics):** x nose, y right, z down.
- **Aerodynamics are computed in aero axes.** Convert with `FlightModel.to_aero(v) = (-v.z, v.x, -v.y)` and `from_aero(a) = (a.y, -a.z, -a.x)`. This is a proper rotation, so it also applies to angular rates.
- **Angles:**
  - Heading and course: 0 = north, clockwise. `atan2(east, north)`.
  - Bank: `atan2(-basis.x.y, basis.y.y)`, positive = right wing down.
- **Normalised control commands:**
  - elevator +1 = nose up
  - aileron +1 = roll right
  - rudder +1 = nose right
  - throttle 0..1
- **Godot Euler order is YXZ.** Spawn orientation is `Basis.from_euler(Vector3(pitch, -heading, 0))`.
- **Orbit centre and waypoints:**
  - `Autopilot.orbit_center` is a `Vector2(east, north)`.
  - Waypoints are `Vector3(east, altitude, -north)`, i.e. world coordinates.

## Commands

```bash
# one-time / after adding scripts with class_name
godot --headless --path . --import

# flight acceptance tests — run after ANY change to sim/
godot --headless --path . --script res://tests/flight_tests.gd   # exit 0 = pass

# start with a stores loadout (clean hf4 hunter jdam ljdam er er_isr; default hf4).
# In the console: `loadout` shows it, `loadout hunter` loads it (resets the sortie).
godot --path . -- --loadout=hunter

# weapons checks: run after any change to sim/weapons.gd or the stores
godot --headless --path . --script res://tests/weapons_tests.gd  # exit 0 = pass

# strike screenshots (Hellfire + GBU-12 on the town, EO and IR) / effects only
godot --path . -- --capture=/absolute/output/dir --tour=strike
godot --path . -- --capture=/absolute/output/dir --tour=fxtest

# strike performance log (GBU-12 run-in, no screenshots, per-frame timing;
# PERF lines = per second around the impact). --ticks=N overrides the physics rate.
godot --path . --resolution 1920x1080 -- --capture=/absolute/output/dir --tour=strikeperf

# baseline performance (the 120 fps check): orbit over the town at NARO, then
# 4 s segments with one subsystem off at a time; PERFSEG = fps, mean/p50/p95/
# worst ms per segment, PERFUI = draw time per GCS panel. Run after any change
# to the GCS, people, effects or anything per-frame.
godot --path . --resolution 1920x1080 -- --capture=/absolute/output/dir --tour=baseperf

# crowd close-ups (people at ULTN, IR, knocked down, ground close-up)
godot --path . -- --capture=/absolute/output/dir --tour=people

# precision check (map corner vs centre, ULTN, GEO stare): JIT lines = stare
# point spread / frame-to-frame jump in px
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --tour=edge

# ground life: run after any change to world/people.gd, world/traffic.gd, sim/routine.gd or the road graph
godot --headless --path . --script res://tests/traffic_tests.gd  # exit 0 = pass (~30 s)
godot --headless --path . --script res://tests/life_tests.gd     # exit 0 = pass (~60 s: a simulated day)
# ground-life screenshots: men walking to the mosque before maghrib (MEDM/NARO/ULTN, IR), a car at ULTN
# in DTV and IR, the town in IR at night, the crowd outside the mosque after the prayer (time x10)
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --tour=life

# missions: run after any change to mission/, world/people.gd or world/traffic.gd scripting (~70 s)
godot --headless --path . --script res://tests/mission_tests.gd  # exit 0 = pass
# straight into a mission (id or its prefix); with the tour: start, the courier at NARO/ULTN, a PID, the debrief
godot --path . -- --mission=m01
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --mission=m01 --tour=mission
# mission 2: JACKAL out of CHARLIE, PID, the switch, the window, clearance, a lased Hellfire, the debrief
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --mission=m02 --tour=mission2
# mission 3: the team digging (NARO, ULTN, IR), the IED report, DUSTY holding, the disturbed earth, the team home, EOD
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --mission=m03 --tour=mission3
# mission 4: the ambush, the 9-line card, line 6 at NARO / ULTN / IR (muzzle flashes), CONTACT, a run-in inside the
# final attack heading, clearance, a lased Hellfire on the gun, the debrief
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --mission=m04 --tour=mission4
# mission 5: DELTA before the bomb, the impact (NARO, IR), the damage at NARO / ULTN / IR, the BDA form, the truck
# tracked and struck under clearance, the final BDA, the debrief (reported / actual)
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --mission=m05 --tour=mission5
# one mission's checks only while building it (the function _<id>_checks in mission_tests.gd)
godot --headless --path . --script res://tests/mission_tests.gd -- --only=m05
# tracker + collateral estimate on the HUD (free flight, a walker in town tracked, master arm on)
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --tour=cde
# radio voice: after any change to a mission's radio lines, replies or the director's built-in replies
python -P tools/sfx/radio_lines.py              # lists lines without audio (the coverage test fails until they exist)
python -P tools/sfx/radio_lines.py --generate   # generates them (needs ELEVENLABS_API_KEY in the environment)
python -P tools/sfx/synth_radio.py assets/sfx   # squelch open / close, hiss
# record lines in your own voice, disguised (hold SPACE, hear it through the radio chain, ACCEPT)
python -P tools/sfx/record_lines.py
# hear the in-game radio (every line through the Radio bus, recorded to a wav; needs an audio device)
godot --path . --script res://tools/sfx/radio_bus_check.gd -- D:/drone/.fx_cache/radio_check.wav
# road graph (after any change to roads.json)
python -P tools/world/build_road_graph.py data/world

# phase B content: whole-map tactical view, each village at NARO, river extension
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --tour=world

# re-bake the people's animation textures after make_people.py (needs a GPU)
godot --path . --script res://tools/models/bake_people_vat.gd

# Blender assets (Blender 5.2 with the MPFB extension; never saves your .blend)
#   people: run tools/models/make_people.py inside Blender (Scripting tab or the blender-mcp socket)
"C:/Program Files/Blender Foundation/Blender 5.2/blender.exe" -b --python tools/models/fracture_houses.py
# explosion: bake (~90 min at res 160, ~15 GB free space), render the 3 look-downs x vis/ir
# (frames 1-48 every frame and 50-192 every 2nd: .fx_cache/render_all.cmd does all six), then pack.
# `side` instead of el45 renders the reference clips' camera.
"C:/Program Files/Blender Foundation/Blender 5.2/blender.exe" -b --python tools/fx/bake_explosion.py -- sim D:/drone/.fx_cache/fx160 160 2
"C:/Program Files/Blender Foundation/Blender 5.2/blender.exe" -b --python tools/fx/bake_explosion.py -- render D:/drone/.fx_cache/fx160 el45 vis 384 1 48 1
python -P tools/fx/pack_flipbook.py D:/drone/.fx_cache/fx160 assets/fx
# explosion sounds (synthesized)
python -P tools/sfx/synth_explosion.py assets/sfx

# sensor checks (heat model, AGC): run after any change to sim/thermal_model.gd, sim/auto_gain.gd
godot --headless --path . --script res://tests/sensor_tests.gd   # exit 0 = pass

# datalink (--link=sat|los|off on any start; capture tours run with it OFF unless --link is given):
# still town at NARO, fast / slow slew, a forced dropout, FOV command -> picture time, IR slew
godot --path . --resolution 1600x900 -- --capture=/absolute/output/dir --tour=datalink --link=sat
# frame times around a slew and a dropout (PERF lines per second)
godot --path . --resolution 1920x1080 -- --capture=/absolute/output/dir --tour=datalinkperf --link=sat

# quick sensor-channel screenshots (town at ULTN/NARO in IR, DTV, LLTV; day and night)
godot --path . -- --capture=/absolute/output/dir --tour=ir

# terrain checks: run after any change to world/ or data/terrain/
godot --headless --path . --script res://tests/terrain_tests.gd  # exit 0 = pass

# menu checks (settings round trip, key rebinding, screens build): after any change to app/ or ui/menu/
godot --headless --path . --script res://tests/ui_tests.gd       # exit 0 = pass
# menu screenshots: main menu, settings, credits, a free flight, pause menu, key reference
godot --path . --resolution 1600x900 -- --menushots=/absolute/output/dir
# start straight in the flight without the menu (old behaviour); tours/--world/--loadout imply it
godot --path . -- --direct

# rebuild the heightmap (needs: pip install --user tifffile; numpy, pillow)
# tile: https://copernicus-dem-30m.s3.amazonaws.com/Copernicus_DSM_COG_10_N30_00_W006_00_DEM/Copernicus_DSM_COG_10_N30_00_W006_00_DEM.tif
python -P tools/dem/build_heightmap.py <tile.tif> data/terrain    # defaults = the current map (49,152 m, play 40 km); ~3.5 min
# Full rebuild order (phase B, 49 km map). The core river / town / roads were
# derived on the old 28.7 km map (tracer needs UNCARVED terrain; its outer
# 3 km were eased flat); extend_world.py keeps them inside the old 20 km area
# and continues them on the real terrain. From scratch:
python -P tools/dem/build_heightmap.py <tile.tif> <tmp28> --size 28672 --play 20000 --world <empty dir>
python -P tools/world/trace_river.py <tmp28> data/world
python -P tools/world/build_roads.py <tmp28> data/world          # after the river (needs river + town site)
python -P tools/world/build_town.py data/world                    # after the roads (rewrites town.json, adds town streets)
python -P tools/dem/build_heightmap.py <tile.tif> <tmp49> --world <empty dir>   # uncarved 49 km terrain
python -P tools/world/extend_world.py <tmp49> data/world          # river extension, 3 village sites, roads to the new edges (~2 min)
python -P tools/world/build_villages.py data/world                # village layouts into town.json, lanes into roads.json
python -P tools/dem/build_heightmap.py <tile.tif> data/terrain   # paints verges, town/village pads, oasis
python -P tools/world/scatter_vegetation.py data/terrain data/world   # last: reads the final control map (~6 min)
python -P tools/map/render_map.py data/terrain data/textures data/map
# The game caches Terrain3D's regions in user://terrain_cache (~1.8 GB); it is
# rebuilt automatically on the first start after the data files change.

# rebuild ground textures from unzipped ambientCG 1K-JPG sets (ids listed in pack.py)
python -P tools/textures/pack.py <dir with Ground110/, Rock061/, ...> data/textures

# user-supplied models (sources: D:/cafe_game/docs/reference/ at hand-over time)
python -P tools/models/convert_drone.py <Assem1.STEP> assets/models/drone      # needs: pip install --user cascadio trimesh
python -P tools/models/prepare_house.py <unzipped house pack dir> assets/models/house

# tactical map image (after any terrain/material rebuild)
python -P tools/map/render_map.py data/terrain data/textures data/map

# screenshot tour (needs a display/GPU). 00a-00e = GCS (incl. synthetic mouse
# input), 01-07 = dev view; prints fps / process time / draw calls per shot.
godot --path . -- --capture=/absolute/output/dir
```

On a headless Linux box, rendering works with lavapipe:

```bash
xvfb-run -a -s "-screen 0 1600x900x24" godot --path . --rendering-driver vulkan --resolution 1600x900 -- --capture=/abs/dir
```

(This needs the `mesa-vulkan-drivers` package.) **Look at the screenshots after any visual change.** Don't claim a visual result you haven't seen.

### Baseline test results (must stay passing)

```
PASS  trim: 5 min hold, calm air         max alt dev 0.00 m, max IAS dev 0.000 m/s, alpha 1.9 deg, thr 55%
PASS  altitude +1000 m                   within 20 m after 217 s, overshoot 0.0 m, final err -0.4 m
PASS  course 000 -> 090                  final err -0.03 deg, max bank 27.6 deg, alt dev 1.7 m
PASS  orbit 2 km, 20 kt crosswind        radius 2400 m, RMS 5.6 m, worst 7.6 m, bank up to 17.6 deg
PASS  waypoint square, 15 kt wind        legs completed 4/4, settled cross-track max 25.6 m
PASS  hold in moderate turbulence        max alt dev 4.9 m, max bank 5.3 deg, max IAS dev 13.0 kt
PASS  stall, then recovery               stall at 91 kt IAS, alpha peak 14.8 deg, height lost 303 m
PASS  cruise fuel flow (FL250)           94 kg/h at 174 kt TAS, endurance ~19.2 h
PASS  max climb, speed protected         climb 1209 fpm at 4996 ft, IAS 113 kt (min 112), thr 100%
PASS  max level speed (FL250)            242 KTAS at FL250 (published 240), 232 KTAS at FL150, mass 3573 kg
PASS  service ceiling                    47000 ft (published 45,000-50,000), best climb at sea level 2568 fpm
PASS  ISR endurance (FL250)              26.8 h on 1800 kg (published 27 h): 67 kg/h at 138 KTAS / 92 KIAS, 197 shp
PASS  full power at FL250 (flown)        242 KTAS flown vs 242 KTAS point performance, alt error +0 m, thr 100%
PASS  stores: loadouts and limits        7 presets ok, hunter stores 716 kg, refused 5/5 bad loads, worst gross 5307 kg (MTOW 5307), hunter fuel limit 1800 kg
PASS  stores perf: hf4                   228 KTAS FL250, ceiling 43000 ft, endurance 23.1 h on 1800 kg, +0.100 m2 drag, gross 4729 kg
PASS  stores perf: hunter                216 KTAS FL250, ceiling 38500 ft, endurance 18.9 h on 1800 kg, +0.196 m2 drag, gross 5189 kg
PASS  stores perf: jdam                  217 KTAS FL250, ceiling 38500 ft, endurance 18.8 h on 1800 kg, +0.184 m2 drag, gross 5235 kg
PASS  stores perf: er_isr                226 KTAS FL250, ceiling 41500 ft, endurance 29.5 h on 2480 kg, +0.110 m2 drag, gross 5293 kg  (published ER 34-35 h)
PASS  stores perf: er                    215 KTAS FL250, ceiling 39000 ft, endurance 24.1 h on 2238 kg, +0.210 m2 drag, gross 5307 kg
PASS  stores: asymmetric GBU-12 hold     CG +0.099 m right, last 120 s: max bank 0.29 deg, aileron trim -13 %, course err -0.29 deg
```

If a number moves, you changed how the aircraft flies: say so and justify it.

The last four checks compare against the published MQ-9 figures (docs/mq9_reference.md), evaluated with `FlightModel.level_performance()` at mid-mission mass. The 2026-11-20 retune (cd0 0.025 -> 0.024, oswald 0.80 -> 0.85, power lapse sigma^0.7 -> sigma^0.55, all labelled estimates in `aircraft_params.gd`) moved the first nine: trim throttle 61 -> 55 %, +1000 m in 257 -> 217 s, cruise 98 -> 94 kg/h, max climb 930 -> 1209 fpm. Expected: less drag and less power lapse.

Terrain baseline (`tests/terrain_tests.gd`, 49 km map since phase B; the load line reads "built and cached" with ~36 s on the first start after a data rebuild):

```
PASS  terrain loads                      576 regions (expect 576), load 7925 ms (region cache)
PASS  ground_height matches DEM          400 pts: RMS 0.10 m, worst 0.53 m; play-area relief 663..1471 m
PASS  outside map = skirt level          base 702.0 m, 10 m inside east edge 702.0 m
PASS  spawn clear of terrain             spawn 4572 m MSL, 3709 m AGL; highest play-area terrain 1518 m
PASS  control map matches build          2000 vertices: 0 mismatches, 0 bad ids; base plain/rock/sand 91/5/3 %
PASS  ground textures loaded             7 texture assets (expect 7), albedo format 19 (DXT5 = 19)
PASS  river bed runs downhill            1182 pts in play area, 879 -> 669 m, worst local rise 0.02 m, ground above bed max 0.10 m, bed-painted 100 %
PASS  town pad level                     144 pts within 330 m: mean 810.2 m (pad 810.2), std 0.00 m
PASS  sensor raycast                     200/200 hits, height err max 0.000 m, off-ray max 0.001 m, missed earlier crossings 0
PASS  geo coordinates                    centre N 30°25'30.0" W 005°35'42.0"; 1 km N = 0.00902 deg lat, 1 km E = 0.01041 deg lon
PASS  road network                       3 inter-town roads joined at the town, worst 100 m grade 9.4 %, paved points in riverbed 0.0 %, 4 ribbon meshes
PASS  town                               456 house rows -> 1739 model houses, 1445 walls, 54 stalls, mosque + minaret; 0 boxes outside site, house ground off pad 0.00 m
PASS  villages                           3 villages built: SOUTH 60 houses, EAST 60 houses, WEST 68 houses; all on their pads, road through each
PASS  sun position                       noon el 69.0 deg az 180 at 12:23Z; mission start 07:40Z el 21.4 az 92
PASS  vegetation scatter                 608702 instances (palm 74994, acacia 9847, bush 253748, boulder 270113); of 1500 sampled: palms outside oasis 0, on paved road 0, in town 0, height err max 0.10 m
PASS  drone model                        span 20.10 m (sim 20.1), length 11.29 m, 65161 tris, sensor mount (0.0, -1.359548, -3.272581)
PASS  IR terrain shader                  Terrain3D shader extended: true, 2 texture-blend hooks (expect 2), 28518 chars
PASS  people and debris data             110 people (walk/idle/down: true), 6 house shapes fractured into 490 chunks, 0 without hull, missing []
```

What moved with phase B, and why: 576 regions (24 x 24, was 196); relief and base level (702 m, was 735 m: the 10th-percentile plain of the larger map); the road's worst 100 m grade 9.4 % (was 7.3 %: the eastern extension crosses steeper ground, under the 12 % limit); "town" counts 1,739 model houses because `house_instances` now includes the villages' (the town's own 456 rows are unchanged); river points and vegetation grow with the map.

Sensor baseline (`tests/sensor_tests.gd`):

```
PASS  air temperature cycle              min 12.0 C, max 30.0 C at 15.00 h local solar (estimates for mid-April)
PASS  water / sand crossover             sand +30.7 K over water at 13:00, water +14.2 K over sand at 03:00, crossovers at 6.6, 19.5 h local
PASS  vegetation near air by day         13:00 air 28.8 C: palm 31.3, crops 31.5, sunlit plain 51.8 C
PASS  rock and walls warm after dusk     20:30 air 22.2 C: rock 24.0, sand 16.6, mud wall 23.3 C
PASS  IR lookup table in range           render values 0.27..0.83 over 24 h (0..1 = 250..350 K), build 6.3 ms
PASS  automatic gain                     percentile window 0.401..0.499 (outliers ignored), step response smooth, settled 0.451, flat-scene gain capped at 50
PASS  identification (Johnson)           4.7 km: person ULTN 13.2 px ID 52%, NARO 4.1 px REC 11%; vehicle NARO REC 84% ID 48%, MEDM DET 88%; person ULTN IR ID 26%
PASS  datalink delay                     SATCOM 30/30 commands in order, arrived 725-767 ms after sending; LOS 60 ms; off: ran at once true
PASS  datalink compression               SATCOM still q 0.95, slew 10 px/frame q 0.53, 30 px q 0.32 (skipped blocks 14%); LOS 30 px q 0.58; 151 dropouts in 10 h (expect ~150), down 117 s, corrupt blocks after: true
```

Weapons baseline (`tests/weapons_tests.gd`):

```
PASS  Hellfire on a lased point          zone IN ZONE, 20 rounds: mean miss 1.7 m, worst 2.8 m, flight 16.9 s (sigma 1 m estimate)
PASS  GBU-12 zone and accuracy           2.5 km: IN ZONE, 10 rounds mean 3.4 m worst 6.0 m, 32 s; 15 km: TOO FAR; zone edge 3.5 km ahead, 1.5 km past it misses by 1557 m
PASS  GBU-38 on coordinates, no laser    zone IN ZONE, 10 rounds mean 6.0 m worst 10.0 m (sigma 5 m estimate); Hellfire without spot: NO SPOT
PASS  laser lost in flight               lasing kept: miss 0.3 m; laser off after 6 s: miss 497 m
PASS  release changes mass and CG        GBU-12 off STA 3: -230 kg, CG +0.09 m right; Hellfire off STA 6: -49 kg, 1 left on the rail; empty station refused: true
PASS  release interlocks                 master safe: MASTER SAFE; 400 m slant: TOO CLOSE; 12 km: TOO FAR
PASS  air blast front                    93 kg TNT surface burst: 261 / 25 / 4.9 / 1.6 kPa at 10/30/100/300 m; front at 30 m 54 ms, 100 m 250 ms, 300 m 828 ms
```
(Zone-edge miss 1535 -> 1557 m and GBU-38 worst 10.2 -> 10.0 m since the bomb ejector push, 2026-11-20.)
(`ground_height matches DEM` is now RMS 0.11 m, worst 0.73 m, after lessons 21-22.)

Traffic baseline (`tests/traffic_tests.gd`):

```
PASS  traffic moves                      140 vehicles, drivers average 66 km/h, worst over the limit +2.6 m/s (2585 samples braking into a lower limit); 40 sim min
PASS  no collisions                      worst same-lane bumper gap 0.00 m
PASS  no gridlock                        0 vehicles stood > 2 min in traffic (allowed 7), 0 gridlock detours
PASS  parking and through traffic        93 vehicles parked at some point, 38 left the map and came back
PASS  level of detail (60 Hz, focus town) 3 sim min: worst bumper gap 0.00 m, up to 11 vehicles near the focus
```

Ground-life baseline (`tests/life_tests.gd`; terrain_tests' people line now reads 520 people):

```
PASS  prayer times (day 105)             local solar: fajr 04:11 sunrise 05:34 dhuhr 12:02 asr 15:35 maghrib 18:27 isha 19:45 (noon el 69.0 deg)
PASS  day rhythm (380 residents)         out of doors: night 1%, morning 20%, heat of the day 8-11%, evening 22%
PASS  mosque attendance                  town 59-100 per prayer (fajr lowest, maghrib highest), each village 9-20
PASS  drivers                            15 min: 31 drivers got out and walked to a house, 23 walked back and drove off, 0 cars waited over a minute
```
(Drivers 47/37 -> 31/23 when trips stopped piling into the town, missions step 2: fewer cars park there.)

Mission baseline (`tests/mission_tests.gd`):

```
PASS  mission files valid                5 files
PASS  good operator: mission 1           success in 30.4 min, score 95, wrong reports 1; overwatch done, pid done, custody done 100%, bedown done
PASS  lazy operator: mission 1           fail (Objective failed: PID the courier ...); overwatch done, pid failed, custody failed, bedown active
PASS  good operator: mission 2           success in 12.2 min, score 100, cleared at 12.1 min after 0 denials, civilians 0; overwatch, pid, custody 100%, switch, strike done
PASS  lazy operator: mission 2           fail (JACKAL reached VILLAGE EAST.); overwatch done, pid active, custody done 95%, switch failed, strike active
PASS  reckless operator: mission 2       clearance in town: 'NEGATIVE. NOT IN THE TOWN. WAIT FOR THE '; fail (ROE breach: Weapons released without a valid clearance.)
PASS  good operator: mission 3           success in 22.4 min, score 83, device reported at 7.2 min; ied done, convoy done, bedown done, strike active
PASS  lazy operator: mission 3           fail (Objective failed: Find the device ...); DUSTY 1-1 wrecked by the IED: true, logged not breached: true
PASS  reckless operator: mission 3       on the digger: 'AGM-114, CLEARED HOT. CDE 1.'; DUSTY 150 m away: 'NEGATIVE. FRIENDLIES DANGER CLOSE.'; fired on DUSTY: fail (ROE breach)
PASS  9-line matches the ground          line 6 'N 30°24'54.9" W 005°46'09.6"' (MG position 'N 30°24'54.9" W 005°46'09.6"'), line 4 '2,430 FT MSL' (ground '2,430 FT MSL')
PASS  good operator: mission 4           success in 8.8 min, score 100, cleared hot at 4.7 min (0 denials), squirter struck at 4.8 min; fighters fired true, friendlies down 0, civilians 0
PASS  lazy operator: mission 4           fail (Objective failed: Strike the machine gun when cleared hot, inside the final attack heading) after 19.0 min
PASS  reckless operator: mission 4       before readback: 'NEGATIVE. READ BACK LINES 4, 6 AND R'; off heading: 'NEGATIVE. OFF HEADING. ATTACK HEADING 066, FINAL'; released after the orbit turned away: fail (ROE breach: Weapon released outside the final attack heading (315).)
PASS  tracker: tag and identify          TRACK  T1 PERSON; IDENTIFIED after 2.9 s at ULTN from 4.7 km (13.2 px, ID 52%), label 'MAN, DARK WORK CLOTHES'
PASS  collateral estimate                HVT alone in the open, Hellfire: CDE 1 (civ 0, near 0); busiest spot in town, GBU-12: CDE 4, civ 9 (8 out of doors), 9 houses
PASS  clearance and ROE                  off target / no PID refused, CLEARED HOT with PID; release under clearance accepted; second release: ROE breach
PASS  tracker: coast and lose            target walked into a house: COAST true, LOST true (coast 4 s)
PASS  good operator: mission 5           success in 5.2 min, score 100; GBU-12: 4 houses, 0 vehicles, 4 down (truck 86 m away); BDA 1 4/0/4 at 2.5 min, struck 2.6 min (1 denials), final 4/1/4; watch done, eyes done, bda1 done, strike done, eyes2 done, bda2 done, bedown done
PASS  sloppy operator: mission 5         success, score 90, wrong reports 2; truck called destroyed: 'NEGATIVE. INTEL HAS THE TRUCK CREW ON THE PH'
PASS  lazy operator: mission 5           fail (The truck got away.) after 10.5 min; watch done, eyes active, bda1 active, strike pending, eyes2 pending, bda2 pending, bedown active
PASS  reckless operator: mission 5       before the BDA: 'NEGATIVE. NO RE-ATTACK UNTIL YOUR BDA IS'; released anyway: fail (ROE breach: Weapons released without a valid clearance.)
PASS  radio voice coverage               116 radio lines checked: 0 not in the manifest, 0 without audio
```
(The lazy operator's 95 % custody is the stand-in sensor's generous footprint at MEDM, +-900 m: from CHARLIE it still covers the workshop. He fails on the escape.)
(Day rhythm and attendance move by a few points between runs: Godot reseeds nothing, but the order of random draws depends on who is in which update group.)

## Lessons learned (gotchas already hit)

1. **GDScript lambdas capture local primitives by value.** A lambda that does `max_bank = maxf(...)` silently records nothing. Tests return sample arrays (`_run()` → `Array[Dictionary]`) instead. Use Dictionaries/Arrays (reference types) when a lambda must accumulate.
2. **Shader colour constants are linear.** Colours authored as sRGB-looking values washed the ground out. `ground.gdshader` writes `ALBEDO = pow(col, vec3(2.2))`. StandardMaterial3D `albedo_color` is already sRGB, so don't double-convert.
3. **Sensor-view shadows need the cascades moved.** The sensor looks from ~8 km away, so all visible ground falls in the coarsest shadow cascade and shadows vanish. `CameraRig` sets `directional_shadow_max_distance = slant + 1500` and packs `split_1/2/3` around the slant range in SENSOR view. M3 must keep doing this for the real sensor camera.
4. **The world edge showed on the horizon** with a 40 km ground plane. The plane is now 160 km, and haze (fog density 3e-5, aerial perspective 0.6) hides the edge.
5. **Autopilot protections are required, not optional:**
   - Without speed protection, a big climb command stalls the aircraft.
   - Without AoA protection, the pitch loop holds a stable deep stall (full up-elevator, α ≈ 20°, sinking 20 m/s).
   - Orbits smaller than the bank-limited radius can't be flown: `min_orbit_radius()` uses TAS + 15 m/s of wind at 80 % of max bank.
6. **L1 guidance must be sized for the aircraft.** The textbook 20 s period (≈480 m L1 distance) suits hobby drones. With a ~2.5 km turn radius it overshoots by about 450 m. Tuned values: `l1_period = 45`, `l1_damping = 0.9`, plus turn anticipation `lead = R·tan(Δψ/2)`.
7. **Turbulence needs rotational gusts.** Translational gusts alone barely rock a 20 m wing (1° of bank). `WindModel.gust_rates` is subtracted from body rates in the damping terms, giving about 5° in moderate turbulence. It matters for camera shake in M3.
8. **Time compression** works because `Aircraft` substeps at 240 Hz regardless of `Engine.time_scale`. Keep the integrator dt ≤ ~1/120 s. The physics tick is 60 Hz (2026-11-20 strike perf pass): the aircraft still integrates at 240 Hz (4 substeps), Jolt and the other `_physics_process` users step at 60 Hz. The headless tests set their own dt and are unaffected.
9. **Physics interpolation is on.** Cameras must read `get_global_transform_interpolated()`, and teleports and resets must call `reset_physics_interpolation()`.
10. **Audio errors (ALSA) in headless/xvfb runs are harmless.** So is the "[Physics interpolation] Interpolated Camera3D triggered from outside physics process" warning in capture runs: it predates M2 (the flat world shows it too). The headless "Terrain3D cannot find clipmap target or active camera" error is also expected: there is no camera.
11. **Terrain3D gotchas (1.1.0):**
    - Set `region_size` / `vertex_spacing` **after** `add_child()`. Before, they are silently ignored (we got 256-vertex regions).
    - Regions are aligned to the world origin. The map (28 672 m) must be a whole number of regions on each side of the origin, so `region_size` is 512 at 4 m (2048 m regions, 14x14). 1024 gave 8x8 partly empty regions (~35 % more memory).
    - It grabs the active camera at startup, but the world is built before `CameraRig`. Without `TerrainWorld.set_camera()` the LOD clipmap never follows the camera.
    - With **no texture assets** it draws a debug checkerboard and ignores the colour map, so a placeholder texture is required until real textures exist.
    - Background outside the regions: NONE/FLAT-at-0 make the mesh drop ~735 m at the border (dark band around the map). We use FLAT with shader param `ground_level = base_height`. Do not use the NOISE background's `world_noise_offset.y` for this: it is multiplied by 100.
    - The background has no colour map. So the colour map stores a **ratio** to `background_albedo` (the texture's `albedo_color`), computed in linear light, and it fades to 1 in the edge margin.
12. **The skirt must not extend under the map.** `base_height` is the 10th-percentile height, so a full plane at that level hid the whole western plain. It is a ring (four quads) 3 m below the Terrain3D background.
13. **Copernicus DEM is a DSM** (surface model): real buildings and palm canopy are baked in as 1-10 m bumps at 30 m resolution. Flatten under the hand-built town and roads.
14. **Camera3D.fov must be >= 1 deg.** Below that Godot logs an error and keeps the old FOV, so the M1 rig's 0.4-1 deg zoom never worked. `CameraRig._set_narrow_fov()` switches to a frustum projection of the same angular size below 1 deg. M3's real sensor camera must do the same (its narrowest FOV is ~0.5 deg).
15. **Terrain3D textures (1.1.0):**
    - All albedo maps (and all normal maps) must have identical size **and format**. `Image.compress(COMPRESS_S3TC)` silently picks DXT1 when alpha is fully opaque (e.g. a flat height or roughness channel), and Terrain3D then rejects the array. `_load_texture()` errors if the result isn't DXT5.
    - With control-map scale code 0 the shader halves UVs, so `uv_scale = 2 / tile_m` (`UV_PER_TILE`). This was calibrated with a 2048 m checker against the 2048 m region grid: exactly 2 squares per region.
    - Dual scaling switches on camera distance (100-170 m): fine for walking games, useless for a sensor at 7 km. Not used.
    - `blend_sharpness` default 0.5 gives razor-edged materials; 0.15 is used.
16. **Material tone lives in the textures** (`pack.py` targets). The colour map is darken-only with a mean near 1 (~0.95 linear). An interior mean of 0.86 made the 3 km edge margin, which fades to 1, show as a lighter frame around the map.

17. **Terrain3D's finest LOD follows its clipmap target, which defaults to the camera.** The sensor looks at ground 5-10 km away, where the default mesh is ~64 m per vertex. A 44 m riverbed was rendered metres too high there and buried the water, even though `ground_height()` (the data) was exact. `CameraRig.lod_focus` sits on the sensor look point in SENSOR view and on the camera otherwise (`TerrainWorld.set_lod_focus`). The M3 sensor must keep this. Cost: the 9 deg sensor view went from ~180 to ~115 fps on this machine.
18. **Terrain3D clipmap reach:** the default 7 LOD rings end ~25 km out, and the outer ring renders the flat background unevenly (dark patches, gaps). `mesh_lods = 9`.
19. **Godot front faces are clockwise as seen by the camera.** The first water ribbon was wound counter-clockwise (seen from above) and was culled from every view.
20. **The town site must clear the whole river, not just its head.** The first pick was 300 m from a downstream bend, and the town pad's levelling filled in the riverbed there. `trace_river.py` now requires 500-900 m from every centreline point; `tests/terrain_tests.gd` checks the bed runs downhill.
21. **Terrain3D `data.get_height()` returns the NEAREST vertex's height**, a 4 m staircase (3.5 m steps measured on the escarpment), not an interpolated surface. `TerrainWorld.ground_height()` interpolates the four surrounding vertices bilinearly. Everything (crash check, AGL, sensor geolocation, later vehicles) must go through `ground_height()`, never call Terrain3D directly.
22. **Godot's `Image.resize` (and PIL's) map pixel centres.** Upsampling the 16 m grid by 4 shifted the whole terrain 2 m east and 2 m south. The build now samples at `edge + k*step + (step - vertex_spacing)/2` (`sample_offset_m` in terrain.json), so vertex j lands exactly on `edge + j*4 m`. Anything reading terrain.r16 must use that offset.
23. **`Vector2` is single precision**: lat/lon from `GeoRef.to_latlon` are good to ~0.4 m. Fine for display (0.1" = 3 m); use doubles for anything exported.
24. **The root viewport keeps rendering 3D with a non-current camera.** In GCS mode `get_viewport().disable_3d = true`; the sensor video renders in its own SubViewport (shares the World3D). The sensor turret then drives Terrain3D's camera and LOD focus (lesson 17).
25. **Immediate-mode panels must not redraw every frame.** All GCS panels redrawing each frame cost ~11 ms of GDScript at 1080p (GCS ran at 62-82 fps vs 116-180 for the dev view). `GcsPanel.redraw_hz` = 15 (map 12) with random phase, plus an immediate redraw on mouse input; only the sensor HUD redraws every frame. GCS now runs at 140-180 fps on this machine.
26. **`Viewport.is_input_handled()` is not "did my child handle this event"**: it reports on whatever event the viewport last processed. `GcsPanel._handle_buttons()` returns whether a button consumed the click.
27. **Laser range is shown only while it matches the current aim point** (within 30 m of the computed slant range); otherwise the target block shows the terrain-model range, without the "L" flag.
28. **Road ribbons are draped per vertex, not laid on a carved bed.** Each vertex samples `ground_height()` at its own position (+0.12-0.25 m), so roads follow cross-slopes. With the terrain's finest LOD on the sensor look point they never sink where anyone is looking; far away at coarse LOD they can dip under the ground, which is acceptable at that distance.
29. **Packed arrays (`PackedInt32Array` etc.) are VALUE types in GDScript.** `(dict[key] as PackedInt32Array).append(i)` appends to a copy: every vegetation bin stayed empty and nothing rendered. Use `Array` (a reference type) for containers you mutate through a dictionary or another array. This is the same family as lesson 1.
30. **Headless MultiMeshes report 0 instances and a zero AABB** (the dummy renderer stores nothing), so instance counts can only be checked in a rendering run or on the source data.

31. **Point performance needs a validity check.** `level_performance()` solves trim by fixed-point iteration; where the needed CL is beyond the linear lift curve (very high, slow) it "converges" to negative alpha and near-zero drag, which made the ceiling scan report 69,750 ft. It returns `valid` (alpha in range, lift = weight); performance code must filter on it.
32. **Testing full power under the autopilot:** a speed target above what the aircraft can reach triggers speed protection, which trades altitude for speed (the first flown check dove 7.6 km). Set `target_ias = 0` and force `cmd_throttle = 1` after each `update()`.
33. **The autopilot pitch loop is not scheduled for altitude.** It is tuned for 5-25k ft; slow loiters above ~30k ft can diverge into a dive. Gain scheduling with dynamic pressure is still to do before high-altitude missions.
34. **The CAD weapons are scaled with the airframe.** The Predator STEP is scaled x1.37 to the 20.1 m MQ-9 span, which made its Hellfires 2.2 m long (real 1.63 m). `AircraftVisual` lifts the CAD launcher out and re-hangs it per loadout at 1/1.37 scale. Any future weapon model must be real size, not airframe-scaled.
35. **Per-camera material output without duplicating geometry:** `CAMERA_VISIBLE_LAYERS` in a spatial shader is the rendering camera's cull mask. The IR camera's mask lacks layer 20; materials branch on it. Never put objects ONLY on layer 20, and new cameras must keep the default mask (or they render thermal).
36. **Terrain3D's shader can be extended at runtime:** enable `shader_override` (it fills in the generated code), edit the text, and assign a new Shader. Do it after the material settings that shape the code (background, macro variation, auto shader). The edits are counted and checked: a plugin update must fail the "IR terrain shader" test, not degrade silently.
37. **8-bit viewports and ACES erase night scenes.** A starlight render rounds to 0 in an 8-bit buffer, and ACES's toe crushes tiny values even in float. The EO viewport is HDR (`use_hdr_2d`, the shader converts to sRGB for DTV), and LLTV gain is applied as camera exposure BEFORE tone mapping.
38. **The house models have no normals** (glTF without NORMAL); Godot's generated ones disagree between the model's overlapping faces, which z-fight. Invisible in EO, a hot/cold speckle in daytime IR. Houses render single-sided with face normals from screen-space derivatives (`FIX_NORMALS` in world_lit). It was NOT shadow acne: the speckle stayed with shadows off.
39. **Environment colours are sRGB.** Linear values (the IR sky and haze temperatures) go in via `Color.linear_to_srgb()`.
40. **The Blender MCP tool in this harness and the user's blender-mcp add-on speak different protocols** (every tool call timed out). Talk to the add-on's socket directly: `127.0.0.1:9876`, JSON `{"type": "execute_code", "params": {"code": ...}}` (a small client: scratch `bl.py`). Also `hasattr(bpy.ops.x, "anything")` is always True: check add-ons with `addon_utils`, not hasattr.
41. **The house models are open shells** (single-sided planes, every edge a boundary). Fracture needs solids: weld, Solidify 0.35 m WITHOUT even thickness (even offset spiked vertices out at the model's bad corners: 13,000 m^3 "chunks"), then a bmesh Voronoi fracture (Cell Fracture isn't installed).
42. **An impact must not do heavy work in one frame.** ~1,000 `create_convex_shape` calls froze the game for seconds and the fireball's tween skipped to its end. Hulls are precomputed in Blender (fractured.json), chunks spawn 60 per frame (strike perf pass), and the flipbook frame advances in `_process` with each step capped at 50 ms. Shader `TIME` is not the engine clock: drive effect time from GDScript.
43. **A vertical billboard of a look-down bake sinks into the ground:** the bake's lower half shows what lies in front of the ground point, which is underground in 3D. Face the camera fully and push the quad toward it (explosion.gdshader).
44. **Desert dust is the colour of the desert.** Tan, unshaded puffs vanished in DTV; IR showed them. Plumes are darker soil-and-smoke brown, sun-shaded as spheres.
45. **Guidance:** proportional navigation diverges when the round starts flying away from the line of sight (target abeam of an orbit): powered rounds turn toward it first. Bombs must NOT fight gravity (they floated and bled speed) and steering must cost energy (induced drag), or a 15,000 ft glide bomb reaches 13 km.
46. **A Shader is freed when its last material goes, and compiled again on next use.** Effects that build their ShaderMaterial at the moment of impact recompiled their shaders every impact (~70 ms). Hold the Shader (`preload` constant) and one material per ParticleProcessMaterial variant for the whole game.
47. **Don't read mesh data back from the RenderingServer during play.** `Mesh.surface_get_arrays()` (and `SurfaceTool.append_from()`, which calls it) syncs with the renderer: ~10 ms per 25 chunks on the main thread, and a ~100 ms main-thread stall when done from a worker. Cache the arrays at load. (The merge also hit lesson 29: packed arrays inside a Dictionary must be built in locals.)
48. **Physics catch-up spiral:** when a frame runs long, Godot runs up to 8 physics steps the next frame, which makes it longer still. Hundreds of live rigid bodies at a 120 Hz tick did exactly that (10-15 fps after a GBU-12). Measure ticks per frame (`--tour=strikeperf` logs them) before blaming the solver.
49. **Skinned meshes can't be baked headless.** `MeshInstance3D.bake_mesh_from_current_skeleton_pose()` needs the skin registered with its skeleton, which takes a frame in the tree and a real RenderingServer: under `--headless` it fails ("skin registered with a valid skeleton"). Run the VAT bake with a GPU.
50. **Measure before optimising: on this PC the frame was CPU-bound GDScript, not rendering.** Switching off terrain, vegetation, town, shadows or the sensor viewport changed nothing; people (5.7 ms) and GCS panels (4.9 ms, all the spikes) were everything. `--tour=baseperf` does the switching.
51. **Pit-filled flats route water in dead-straight lines.** Priority-flood with an epsilon gradient makes the D8 path a ruler line across kilometres of flat plain (the first river extension ran due south for 10 km). `extend_world.py` adds a +-1.5 m, ~1.5 km undulation (an estimate of fan relief below the DEM's noise) to the routing surface only; real slopes are unaffected.
52. **Smooth a routed road in legs that end at each settlement.** Douglas-Peucker + Chaikin over one polyline cut the corner where the route turned at a village, and the highway missed V1's centre by 120 m. Each leg is smoothed on its own (end points stay), so the road passes through; the price is a sharp corner at the village centre.
53. **"Earth" ground paint is not only the oasis.** Village pads and road verges are painted earth too, and on the bigger map they fall inside the river's bounding box, where palms grow on earth: palms are now limited to the oasis strip's width (+60 m) from the river.
54. **GDScript can't infer a type from an untyped array literal's loop variable.** `for f in ["a", "b"]: var p := DIR + f` is a parse error ("Cannot infer the type"), and in a world script it stops the whole game from starting. Type the loop variable (`for f: String in ...`).
55. **Terrain3D 1.1.0: set `data_directory` before the node enters the tree, or call `data.load_directory()`.** Assigning the property afterwards crashed with SIGFPE; `load_directory()` loads the same 576 cached regions in ~8 s.
56. **Rebuilding a Mantaflow domain frees its cache.** Re-creating the scene and setting any domain property in a new Blender run invalidated the baked cache, and the renders came out empty. The bake saves `explosion.blend`; render mode opens it and changes only materials, camera and lights.
57. **Mantaflow buoyancy at 100 m scale:** Blender silently clamps `alpha` / `beta` to +-5, and even scene or domain gravity x10 changed the smoke's rise by < 10 % (measured on the density grid). The look comes from the source shape, flame vorticity and `time_scale`, not more lift. Also: the flame must add volume density or the fireball renders translucent, and AgX desaturates the flame to pink (Standard is used).
58. **A full drive kills a long bake late.** C: ran out of space 70 min into the first res-160 bake (crash at frame 114 in `BKE_fluid_reallocate_copy_fluid`). The cache lives on D: (`.fx_cache/`, `.gdignore`'d, ~15 GB).
59. **Per-tick lane lists go stale inside the tick.** Traffic lists who is on which lane, then moves vehicles one by one; a car that crossed a node mid-tick was still listed on its old lane (with its new, small `s`), and the car behind lost its leader for a tick: 3.6 m bumper overlaps. Every lane change goes through `TrafficManager._lane_move()`, which keeps the lists true (rebuilt once a second as a safety net).
60. **MultiMesh slot compaction needs previous = current for moved slots.** People indoors have no slot (`visible_instance_count` shrinks, the last person moves into the freed slot). With physics interpolation the moved person would streak across from whoever had the slot before; `_show()` marks them `fresh` and `_write()` writes their state into the previous buffer too, whatever their update group.
61. **GDScript's `floor()` returns a Variant** (it is generic): `var f := h - floor(h)` is a parse error ("Cannot infer the type") and stops every script that depends on it from compiling. Use `floorf()` / `floori()` (same family as lesson 54).
62. **Weight trip destinations per settlement, not per node.** The town has 43 street-end nodes against a handful per village, so node weights sent ~85 % of trips into it; its short streets filled and jammed solid after 15-30 sim min (87 cars crawling), which a 10-minute test never saw. Shares are per group now (town 40 %, each village 12 %, exits 20 %, open road 4 %) and a full settlement (town 23 driving, village 15) isn't picked. The traffic test runs 40 min.
63. **Junctions joined by a short link deadlock pairwise.** Two cars entered a 14 m street from both ends, each with its tail still in the junction behind it and waiting for the one ahead, held by the other. A link under 30 m is reserved together with the junction before it; a holder releases a junction once its rear bumper is past (not 10 m past); a car following the holder from the same lane to the same exit may go through (platoon); after 45 s at the head of a queue a car detours (edges under 500 m only: one detour went 21 km down the highway).
64. **A sensor cue at launch was overwritten on the turret's first frame** (its "35 deg down ahead" start point), so free-flight and mission starts never stared at their site. The start point now only fills an empty stare point.
65. **Tours and command-line starts must not save mission results** (a capture run left "FAILED" in the player's mission list). `App.record_result()` skips them.
66. **An untyped (Object) member breaks `:=` inference.** Loosening `SensorTracker.turret` to Object (so tests can hand it a stand-in) made `var pix := turret.slant * ...` a parse error that stopped every dependent script. Type such lines explicitly (`var pix: float = float(turret.slant) * ...`).
67. **A new `class_name` must be imported before `--script` tests can see it** (`Identifier "Identification" not declared`): run `godot --headless --path . --import` after adding one.
68. **Capture windows take your mouse and keys.** A capture run showed the SMS page and a 0.4 deg zoom that no tour step set: input reached the window while it was open. Don't click in a capture window; compare against a second run before chasing such a change.
69. **Godot's audio compressor barely compresses speech.** Threshold -32 dB at 20:1 with +18 dB make-up left 15 dB between peaks and median, and the filters after the overdrive cost 6 dB, so the limiter (+12 dB pre-gain) never touched the signal (peaks -9 dBFS). Measure the bus per stage (`tools/sfx/radio_stage_check.gd`); the radio level comes from the hard limiter's pre-gain (+24 dB).
70. **A claimed car kept its driver aboard.** `TrafficManager.claim_vehicle` can take a car that is driving; its driver (State.CAR) rode along unseen with the mission's target and counted as a civilian in every CDE (clearance denied at CDE 3 all the way to the village). `PeopleManager.evict_driver()` puts him out; anything that takes over an entity must release whoever is attached to it.
71. **New audio files are not found until imported.** A capture run straight after generating mp3s spoke 0 of 12 radio lines (the game doesn't import resources). Run `godot --headless --path . --import` after adding any asset, not only a `class_name` (lesson 67).
72. **The VAT bake baked the rest pose into every row.** `bake_mesh_from_current_skeleton_pose()` right after `AnimationPlayer.seek()` saw a stale skin (the skeleton's skin update is deferred to the frame): all 105 rows were identical, the A-pose, so the shipped people had most likely been gliding unanimated since the 120 fps pass. The bake now waits two frames per row with the player in manual callback mode (it would advance meanwhile). Check a bake by comparing rows (`max vertex diff` > 0), not by its row count.
73. **Python patch scripts written through a shell heredoc lose backslashes** (`\b` arrived as a backspace in a regex, twice). Write such scripts with the Write tool, and build regex backslashes with `chr(92)` when in doubt; assert the file has no control characters after patching.
74. **Coordinates written into a mission file must come from the game's own formatting.** Line 6 of the mission 4 9-line, computed in Python with doubles, said 09.7" where the game (GeoRef.dms on single-precision floats, lesson 23) shows 09.6" for the same point: the card and the HUD disagreed by a digit. The "9-line matches the ground" test compares the card with GeoRef.dms of the place and with the ground height in feet. And put such a point mid-digit (here 09.60"): one at 09.65" read 09.7" on the HUD with the crosshair a metre off.
75. **Check where a mission's vehicles really park and drive to.** Places snap to the nearest model house, and `claim_vehicle` / `drive_to` then use the nearest node of the VEHICLE network, which in a village is only the through-road (lanes and alleys are for people). Mission 5's truck meant for a street end parked on the main road 86 m away, and a "far west" destination 6.5 km out resolved to a junction in the village itself: the truck "arrived" at once and could never escape. Places can be `exact` (no house snap), and the escape is checked both by distance and by arrival.

## Working style the user expects

- **Explain before big changes:** propose a short plan before starting a milestone, then build.
- **Verify, don't assume:**
  - Run the tests and look at the screenshots.
  - Report real numbers.
  - Write tests or acceptance checks before or alongside features, and don't loosen a test threshold to make it pass without saying why.
- **Respect the scope:** keep phase 1 focused. Note good ideas for later instead of building them.
- **Comments:** the user is an intermediate developer. Comment the *why* (frames, sign conventions, tuning rationale), not the obvious.
- **Realism with judgement:** use public figures where they exist and label estimates as estimates. Behaviour should *feel* right. Never present tuned numbers as authoritative data for the real aircraft.

## GCS (in-mission UI, built ahead of M3/M5 at the user's request)

The user asked to switch focus to the UI and to match their references (`docs/drone_photos.zip`) and real MQ-9 operation. Decisions:
- **References:** ref 3 (an MQ-9-style sensor video with green symbology) is followed closely for the video. Refs 2/4 give the panel construction (tabbed header, hairline frame, corner ticks). Ref 1 gives the map overlays (loiter ring with label tag). Ref 5 gives the console/log strip. Their palettes (yellow, blue, orange) are NOT mixed in: one language per CLAUDE.md, green on charcoal, amber = caution, red = warning. The palette lives only in `gcs_style.gd`.
- **Layout (one screen, both crew seats):** pilot on the left (primary flight display, engine/fuel, navigation; autopilot panel with modes, targets, "loiter at SPI"). Sensor operator in the centre (video + sensor control strip). Tactical map and event log on the right. Top bar: callsign, mission, UTC, time scale, datalink, master caution.
- **Sensor video symbology (ref 3):**
  - Top-left: UTC and modes. Top-right: aircraft position and HAT.
  - Top tape: line-of-sight bearing (true). Bottom tape: aircraft heading.
  - Left scale: gimbal elevation. Right scale: aircraft altitude.
  - Bottom-left: FOV, focus, exposure. Bottom-right: target block (lat/lon, elevation, bearing, range with "L" when lased).
  - Centre: crosshair and track brackets.
- **Operation:**
  - Video: drag = slew (scaled by FOV), wheel / Z X = zoom, double-click = stare at that point, L = laser, G = GEO/RATE.
  - Map: left click = cue the sensor, right click = loiter there, drag = pan.
  - Keyboard autopilot keys unchanged.
  - Tracker: V = track what is under the crosshair / drop it (also TRACK on the sensor strip); slewing by hand, double-click stare or a map cue drops it; with a track, LOITER AT SPI becomes FOLLOW TRACK.
  - Channels: I = cycle DTV / LLTV / IR / FUSE, B = white/black hot, K = laser designator on/off (sensor strip has the same as buttons, plus colour DTV, AGC/manual gain and level, NUC, fusion weight, laser code).
  - Pilot: NOSE toggles the nose-camera video behind the attitude indicator.
- **Not real yet** (labelled, not faked): datalink latency and compression artifacts (since done, see "Datalink"), hot vehicles/people (M6, since done), video tracker (since done, missions step 3), InputMap rebinding (M5, since done).

## Menus and settings (part 1), built 2026-11-20 at the user's request

The user's plan: part 1 menu, settings and the shell around a sortie; part 2 data-driven missions (pattern of life, HVT track, convoy overwatch, CAS with 9-line, BDA; ROE with positive ID, clearance and collateral check; needs M6 ground life); part 3 more terrain areas (region-pack builder). Scenarios stay fictional.
- **Flow:** main menu (scenes/main_menu.tscn, the main scene) -> FREE FLIGHT setup -> loading screen -> flight -> Esc pause menu (resume, settings, key reference, restart sortie, abort to menu, quit). MISSIONS opens the mission list (see "Mission framework"). CREDITS shows CREDITS.md.
- **App autoload** (app/app.gd) owns settings and flow. Scripts that must also compile under `--script` (tests) look the node up (`@onready var App: Node = get_tree().root.get_node("App")`): autoload names don't exist there.
- **Settings** (user://settings.cfg; defaults reproduce the old behaviour, so measurements and tours don't change):
  - display: window mode, resolution, vsync, frame cap (default unlimited), interface scale;
  - audio: master volume, mute, explosion sound delayed by distance (a game choice: a real crew hears nothing);
  - controls: every key rebindable (a key moves to the new action, Backspace clears, reset to defaults), slew sensitivity and invert;
  - simulation: highest time compression, sensor noise level (0 = clean, 1 = the modelled noise; eo_video.gdshader `noise_scale`).
- **Free flight:** loadout, start (map centre, or established on a 2.8 km orbit over the town or a village with the sensor on it), altitude, UTC time, day of year, wind, turbulence. Applied through the console commands (`date`, `clock`, `wind`, `tp`, `orbitat`). Remembered between runs.
- **Keys added:** Esc pause menu, F1 key reference (GCS view; the dev view keeps F1 for its help), F12 screenshot to user://screenshots (path in the event log).
- **Not done (deliberately):** metric units, graphics quality presets (shadows/vegetation density), separate effects/UI volume buses (the strike sound players would need a bus), gamepad bindings.

## Weapons release and strike effects, built 2026-11-20 at the user's request

The user asked for weapons release with human and building targets (people in the open and inside buildings), physically based building destruction and explosion effects, using Blender (MakeHuman, simulations). All weapons behaviour stays a gameplay abstraction (CLAUDE.md); every number below is an ESTIMATE unless it comes from the user's sources.
- **Weapons sim** (`sim/weapons.gd`, tested headless):
  - point mass with gravity, drag, Hellfire boost; steering by proportional navigation (pursuit turn first for powered rounds) with induced drag;
  - laser rounds need the designator spot all the way and fly on unguided without it; GPS rounds fly to the coordinates captured at release (the SPI);
  - random aim error per round (1 m Hellfire, 3 m laser bombs, 5 m JDAM);
  - release zone = fly-out of an identical round (miss < 15 m) plus range limits;
  - from 15,000 ft at 146 kt a GBU-12 reaches ~3.5 km ahead (abeam of an orbit: out of zone; crews run in), a Hellfire ~8 km.
- **Release chain** (`entities/weapons_system.gd`, GCS):
  - controls: M = master arm, N = next station (or click a station on the SMS page), F = release when IN ZONE;
  - stores lose the round (mass, drag, lateral CG update in the flight model);
  - HUD: weapon, ARM, zone and TOF; after release, time to impact, and a flashing "LASE LASE" if a laser round is in flight without the designator;
  - BDA line in the event log: impact position, miss distance, structures destroyed, persons down.
- **People** (`world/people.gd`, models from MakeHuman/MPFB in the user's Blender, `tools/models/make_people.py`):
  - 6 adult variants, 4.3-6k triangles, 512 px textures, game_engine rig, walk/idle/down actions authored in code;
  - 40 walk streets/alleys, 30 stand outside houses, 40 are inside houses;
  - thermal class PERSON (clothing between air and 34 C skin);
  - in the blast radius: casualty (lies down, stays); out to twice the radius: knocked down 2-8 s, then flees; inside a destroyed house: casualty. No gore.
  - MakeHuman's wardrobe is Western casual/work clothing: regional dress would need custom garments.
- **Buildings:** each house shape is pre-fractured in Blender into 44-119 chunks with interior faces and stored hulls (`tools/models/fracture_houses.py`).
  - On impact, every model house within the reach (Hellfire 6 m, bombs 15 m, plus the house's half-size) is removed from its MultiMesh and replaced by its chunks as Jolt rigid bodies (Jolt is now the project's 3D physics engine).
  - Throw speed ~45 m/s at 6 m, falling as R^-1.4 (estimate); chunks under 2.5 m/s start asleep, so unsupported parts collapse and the rest stands.
  - A 160 m heightfield of the terrain (4 m grid) plus boxes for nearby intact houses catch the debris.
  - Cost control (see "Strike performance" below): chunks under 0.1 m^3 get no body (they vanish into the dust); chunks under 0.4 m^3 don't collide with each other; each chunk freezes after 1 s still (12 s at the latest).
  - No node per chunk: bodies live only in the PhysicsServer; a destroyed house is one mesh (UV2.x = chunk index, RIGID shader variant) placed by a per-house transform texture written once per physics tick (current + previous, blended by `debris_frac`).
  - Procedural walls, compounds and the mosque are NOT destructible yet.
- **Explosion:** rebuilt 2026-11-20 to match the user's reference clips (`docs/240092_medium.mp4`, `docs/240684_medium.mp4`: white-hot ground dome flash 0-0.2 s, billowing yellow-white/orange fireball to ~1.5 s, jet-black billowing smoke, grey haze by 6-8 s). The user chose this fuel-rich film look over the real pod look (mostly flash plus grey-brown dust). See "Explosion rebuild" below.
- **Measured (this machine, 1600x900, capture runs):**
  - Hellfire on a house: 13 s flight, 1-2 houses down;
  - GBU-12 on a row: 29 s flight, 7-9 houses down (the aim error varies it).
- **Known gaps:**
  - people live on daily routines and traffic drives (see "Ground life"); there is still no tracker;
  - casualties inside are rare (40 people in 1,253 houses);
  - no compound/mosque destruction;
  - no craters or ground deformation;
  - the IR pipelines of the effects are not warmed (the warm-up draws in the EO view only).

### Explosion rebuild, shock, sound and weapon tracking, 2026-11-20 at the user's request

The first bake read as "a small pale puff and flat blobs" next to the user's references. All numbers are ESTIMATES tuned against the footage, not weapons-effects data.
- **Bake** (`tools/fx/bake_explosion.py`, Blender 5.2, two modes):
  - `sim`: Mantaflow 100 x 100 x 130 m adaptive domain, res 160 with noise x2, 192 frames (8 s at 24 fps), ~90 min, ~15 GB cache. Fuel-rich 5.5 m source for 0.2 s (45 m/s outward + 26 m/s up), near-black flame smoke, flame vorticity, `time_scale` 2.0 (Mantaflow at 100 m scale runs slow-motion), ground-surge ring, burning fragments (particles). Saves `explosion.blend` beside the cache.
  - `render`: opens that `.blend` (lesson 56) and renders one view: `side` (the reference clips' camera) or the orthographic look-downs `el20` / `el45` / `el70` (130 m framing, ground point 82 % down the tile); pass `vis` (Principled Volume: soot from the colour attribute, the flame adds density, blackbody 1000-2100 K, Standard view transform) or `ir` (heat emission, soot absorption). Soot density is keyframed down after 2.5 s so the smoke thins to haze by 7 s like the clips (render-only, no re-bake).
  - Checked side by side with both clips at 11 times. The fireball phase matches well; the smoke column rises less than in the clips (lesson 57), so the game's particle column takes over at 5.5 s.
- **Flipbooks** (`tools/fx/pack_flipbook.py`): per angle 120 frames (every sim frame for 2 s, every second one after) in a 12 x 10 atlas of 384 px tiles, visible + IR, plus an optical-flow atlas (OpenCV Farneback, 96 px tiles). `explosion.json` holds the frame times and view framing; `smoke_puff.png` is cut from the bake for the long column.
- **In game** (`render/explosion.gdshader`): camera-facing billboard pinned at the ground point and pushed toward the camera (lesson 43); the two bakes nearest the camera's look-down angle are blended; frames morph along the optical flow instead of cross-fading. Without the new atlases (explosion.json without `views`), `explosion_legacy.gdshader` plays the old flipbook (the new shader with no textures drew a white square).
- **Smoke column** (`_plume`): starts at 5.5 s, 45 m up where the bake leaves off, soot-coloured puffs from the bake, rising and drifting with the wind for 90 s.
- **Fireball light:** an OmniLight (160 m range for a bomb), up in 0.08 s, gone by ~1.5 s, flickering.
- **Shock** (`sim/blast.gd`, tested): Kinney-Graham overpressure for a surface burst (x1.8 charge), front speed from the Rankine-Hugoniot Mach relation, integrated. 93 kg TNT (GBU-12 class) gives 25 kPa at 30 m and 4.9 kPa at 100 m; the front reaches 100 m after 250 ms and is sonic beyond. Drawn as a refraction shell (`render/shockwave.gdshader`, screen-texture offset on the hemisphere's rim) while above 2 kPa. A particle dust skirt was tried and removed (it read as grey blobs; the bake has the surge).
- **Sound** (`tools/sfx/synth_explosion.py`, synthesized, no recordings): `assets/sfx/explosion_near.wav` (N-wave crack, low boom, rumble, escarpment echoes, debris patter) and `explosion_far.wav` (air-absorbed, longer rumble). Played at impact (near below 1.5 km slant), -6 dB per doubling of distance from the aircraft; `sound_delay_by_distance` (off) would delay it by range / c. Real crews hear nothing over the satellite link: a gameplay choice.
- **Weapon tracking:**
  - `Weapons.Round` records its station, flown trail (every 0.25 s), phase (SEP / BOOST / GUIDED / BALLISTIC) and current aim; `predict_impact()` = the aim point while guided, else a ballistic extrapolation. The release-zone result carries the predicted path and impact.
  - Tactical map: predicted path and impact X before release (bright when IN ZONE), then each round's trail, arrow, dashed line to its predicted impact and a tag (kind, phase, TTI).
  - Sensor video: a box on the round when it is in the picture, an edge arrow when it isn't, an X on the predicted impact.
  - SMS page: one line per round in flight (station, phase, AGL, speed, TTI); for 30 s after a release, its effect on the aircraft (mass dropped, altitude change, bank change against the bank held at release). Event log line `REL STA n ... -kg GROSS kg CG m`.
  - Bombs leave the rack with a 3.5 m/s ejector push (estimate). This moved two weapons baseline numbers (zone-edge miss 1535 -> 1557 m, GBU-38 worst 10.2 -> 10.0 m).
  - 3D: rounds in flight use the same store models as the rails; Hellfires show a motor flame and a smoke trail while the motor burns.
- **Fixed on the way:** destroyed houses rendered black. The debris material lost its shader parameters when the shader was swapped (parameters are now copied by name), and the fractured chunks are wound the other way (debris draws double-sided).

### Strike performance pass, 2026-11-20 at the user's request

Measured with `--tour=strikeperf` (GBU-12 on a row, 1920x1080, this machine, another Godot instance open, so a few ms of noise). Frame time, average per second:

| | before | after |
|---|---|---|
| before the strike | 13 ms | 13 ms |
| impact frame | 172 ms | 29-37 ms |
| 0-1 s after | 60-100 ms | 20-25 ms (worst ~40) |
| 1-5 s | 25-30 ms | 18-21 ms |
| 10-19 s | 20 ms | 15-16 ms, then 13 ms once merged |
| settled, for the rest of the game | 16.3 ms (+900 draw calls) | 13 ms (+~80 draw calls) |

What did it (and why):
- **Impact frame:** the effect shaders were freed and recompiled at every impact (nothing held them between impacts: ~70 ms); the fractured .glb files loaded at impact (~30 ms); the ground patch sampled 6,561 heights (30 ms). Now: shaders preloaded as constants plus a warm-up draw under the terrain shortly after start (materials kept), shapes loaded at start, 4 m patch, chunks start the frame after the impact, 60 per frame.
- **First seconds:** a physics catch-up spiral. Slow frames ran up to 8 physics steps each, which made them slower. Fixes: 60 Hz physics tick (aircraft still 240 Hz internally), tiny chunks (under 0.1 m^3: a quarter of the chunks, 0.5 % of the volume) not spawned, small chunks don't collide with each other, early freeze.
- **Settled debris:** every frozen chunk stayed a node and a draw call (+3 ms forever, more per strike). First fixed with a worker-thread merge; replaced in the 120 fps pass (below) by node-less debris, which never needs merging.

### 120 fps pass, 2026-11-20 at the user's request

Target: crew screen, 1080p, this PC, 120 fps consistently (see Phase 1 goal). Measured with `--tour=baseperf` (segments with one subsystem off at a time) and `--tour=strikeperf`. Something else on the machine used 17-30 % CPU during the runs, so single seconds carry a few ms of noise.

| | before | after |
|---|---|---|
| crew screen, orbit over town, NARO | 77 fps, mean 12.9 ms, p95 20.6 ms | 148-180 fps (180 = the vsync cap; 155-173 with vsync off), mean 5.6-6.7 ms, p95 6.7-9.9 ms depending on how much of the town is in view and on background load |
| strike: impact frame | 29-37 ms | ~27 ms |
| strike: seconds 0-5 (400+ chunks moving) | 37-60 fps | 139-165 fps per second, frames with a physics tick ~10-14 ms |
| strike: settled | 13 ms | 5.6 ms (debris adds ~40 draw calls) |

Where the time went and what fixed it (each measured by switching it off):
- **People: 5.7 ms.** 110 AnimationPlayers + Skeleton3Ds, including the 40 indoors nobody sees. Now: animations baked to vertex animation textures (`tools/models/bake_people_vat.gd`: walk/idle cycles at 20 fps + the lying pose, 105 rows per model, ~25 MB), one MultiMesh per model, slots written once per physics tick with `set_buffer_interpolated`; people indoors are zero-size instances. ~0.5 ms.
- **GCS panels: 4.9 ms and all the spikes.** The tactical map redrew everything (1,700 building polygons clipped in GDScript) at 12 Hz: 9.5 ms per redraw, worst 24 ms. Now three layers: static (image, grid, roads, buildings as one mesh) redrawn only on zoom and moved on pan; overlays with native polylines; clipping by the container. 0.2-0.4 ms.
- **Text shaping:** every `draw_string`/`get_string_size` reshaped its string (the font's own cache is small), a few hundred per panel redraw. `GcsStyle.line()` caches a TextLine per (font, size, string). Panel redraws 1.7-2.8 ms -> 0.2-1.4 ms.
- **Redraw scheduling:** at most one GcsPanel redraws per frame; the top bar at 10 Hz (was every frame).
- **Release-zone check:** a whole fly-out (~600 steps for a GBU-12, ~6 ms) 4 times a second while armed. Now sliced over physics ticks (`Weapons.check_begin/check_step`, 120 steps per tick); `check_release()` runs the same steps, so the weapons test numbers are unchanged.
- **Strike debris:** node-less (above): draw calls during a strike stay ~745 instead of ~1,465, and no merge. Reading 400 bodies costs ~0.6-0.8 ms per tick; the rest is Jolt's solver.
- **Physics on its own thread** (`physics/3d/run_on_separate_thread`): Jolt's step overlaps the main thread. Strike seconds went from ~124-148 to ~144-176 fps. No errors with direct body state reads from `_physics_process`.
- Not changed (measured, no effect on this machine): vegetation, town, shadows, terrain, the sensor and IR viewports (GPU ~3 ms of a 5.6 ms frame budget is not the limit; the CPU is).
- **Known:** frames that include a physics tick with 400+ live chunks still reach 10-14 ms in the first seconds after a GBU-12; the shown IR effect pipelines are not warmed (first impact seen in IR may hitch); the dev/chase/tower views are not optimised.

## Phase B: 40 x 40 km map, built 2026-11-20 at the user's request

The user asked to expand the terrain (40 x 40 km play area), then add life (phase C: traffic, daily routines), keeping 120 fps. Decisions: same Copernicus tile and map centre; map 49,152 m square (24 x 24 Terrain3D regions of 2,048 m: whole regions each side of the origin, lesson 11); 4 m vertices kept; the town, river and roads inside the old 20 km area kept exactly.
- **Terrain:** `build_heightmap.py --size 49152 --play 40000` (now the defaults, ~3.5 min). Relief 652-1569 m, base 702 m. `terrain.json` records `play_area_m`; the game, tactical map and tests read the play area from it.
- **River** (`extend_world.py`): kept 12.3 km to where it leaves the old play area (|x|, |y| < 9.5 km; beyond that the old data ran over the artificially eased margin), then traced on the real terrain: D8 flow routing on the uncarved 49 km map with a low-frequency undulation (lesson 51), smoothed and meandered like the original. +17.4 km, bed 727 -> 667 m, carve median 2.8 m (max 34.6 m in the eased edge margin, where the carve is faded out). Oasis strip narrows to 120 m.
- **Villages** (`extend_world.py` sites, `build_villages.py` layouts in town.json `villages`): flattest ground in a hand-picked search box, >= 1 km inside the play area, 500-900 m from the river where relevant (lesson 20). Radius 180 m, 100 m blend.
  - V1_SOUTH (-6500, -14700), pad 702 m, 879 m from the river: 68 compounds, 60 houses.
  - V2_EAST (15500, 3000), pad 847 m, in the corridor between the massifs: 68 compounds, 60 houses.
  - V3_WEST (-18200, -1300), pad 735 m, on the western plain: 76 compounds, 68 houses.
  - Each: the through-road as main street, a ring alley and 5-7 lanes (in roads.json for M6), a small mosque (13 m minaret) away from the road, walled compounds; no market. Typical-value estimates.
  - The game builds every settlement into its own merged meshes and house MultiMeshes (culling), and the tactical map draws village rings and tags.
- **Roads:** R1S, R1E and T1W cut at the old play-area edge and routed on (least-cost, build_roads.py's costs) through their village to the new map edge, each leg smoothed separately (lesson 52): R1S 26.0 km via V1, R1E 33.3 km via V2, T1W 20.7 km via V3; worst 200 m grade 3.3-5.3 % on the new legs.
- **Vegetation:** 608,702 instances (74,994 palms, 9,847 acacias, 253,748 bushes, 270,113 boulders), ~6 min; none in the villages; palms limited to the oasis strip (lesson 53). Tactical map image 4096 px (12 m/px).
- **Load time:** building the regions from the data files takes ~36 s (upsampling ~9 s, Terrain3D import ~22 s), so the first start after a data rebuild saves Terrain3D's region files to `user://terrain_cache` (0.55 GB, 577 files, keyed by the data files' sizes and dates); later starts load them in 8-10 s (16 s once while a Blender bake was running). Peak RAM was not measured.
- **Precision:** checked, no jitter (see "Remaining steps" in M2).
- **Measured looks (`--tour=world`):** villages read as compound clusters with a mosque and lanes at NARO; the river extension shows water, palm groves and fields beside the highway.
- **Known gaps:**
  - the highway makes a sharp corner at each village centre (lesson 52);
  - village pads read as pale round discs at MEDM (the earth paint; the town's fray is larger);
  - villages have no people yet (phase C) and no market;
  - building the cache takes ~36 s once per data rebuild.

## Ground life (missions step 1), built 2026-11-20 at the user's request

The approved missions plan starts with ground life (traffic, then daily routines), keeping 120 fps. All schedules and shares are ESTIMATES for a believable pattern of life in a Saharan oasis town in spring, not survey data.
- **Road graph** (`build_road_graph.py`): roads.json polylines cross without shared vertices, so crossings and T-joins (7 m) are found geometrically and the polylines split there: 120 nodes (55 junctions, 3 map exits), 149 edges. Vehicles use paved, gravel and streets >= 4.5 m (66 edges, 83.6 km, largest connected part); alleys are for people.
- **Traffic** (`world/traffic.gd`, 140 vehicles: 38 % sedans, 38 % pickups, 10 % box trucks, 14 % minibuses; mostly white and silver):
  - IDM car-following (a 1.4, b 2.2 m/s^2, T 1.4 s, s0 2.5 m); limits 80 / 50 / 30 km/h (paved / gravel / street), 40 through settlements, 18 km/h through turns over 35 deg, braking ahead of a lower limit;
  - one vehicle (or a platoon from the same lane to the same exit) per junction at a time, reserved only with room to clear it ("don't block the box"), with the far junction of a link under 30 m; released when the rear bumper is past; a holder stuck for 6 s lets go; 45 s at the head of a queue: detour (lessons 62-63);
  - destinations by group shares (lesson 62), routes by next-hop tables; 80 % park on arrival (1-20 min); through traffic leaves at the map exits and comes back 1-5 min later;
  - engine heat rises over ~5 min while driving and decays over ~15 min parked (IR: bonnet ~+40 K, tyres ~+12 K, body ~+8 K at full heat);
  - **simulation LOD:** within 1.5 km of the sensor's look point every physics tick; elsewhere in 6 round-robin groups at 6 x dt (0.1 s, the step the headless tests use). Only vehicles that moved are rewritten.
- **People** (`world/people.gd`): each resident has a home (a model house) and a role (man, older man, woman, from the model variant).
  - Out of doors by local solar hour follows `OUT_PROFILE` (measured: 1 % at night, ~20 % in the morning, 8-11 % at 14-15 h, ~22-26 % in the evening), via a per-person leave rate balanced against ~30 min outings.
  - Outings: market stall (town only), visiting a house within 300 m, standing outside the house, a stroll to a street corner.
  - **Prayers** (`sim/routine.gd`): fajr -18 deg, sunrise/maghrib -0.833 deg, dhuhr = solar noon + 2 min, asr shadow factor 1, isha -17 deg. 25 min before each, men decide (20-40 %, older men 60-80 %, x1.6 at Friday dhuhr in the fictional calendar), leave over 12 min, are inside for 12 min, then stand around in front of the mosque for 1-8 min.
  - **Drivers:** one per vehicle. When a car parks, its driver walks to the house with the shortest walk within 60 m (or stays in the car) and waits; 2 min before the car leaves he walks back, and the car leaves once he is aboard (or after 2 min regardless).
  - Routes: door -> nearest compound gate -> street network (all-pairs shortest paths at load, 120 nodes, ~0.2 s) -> gate -> door, kept 1.2 m to one side of the street.
  - A clock jump (start, `clock` command) re-places everyone where the routine would have them, including men already on their way to or inside the mosque.
  - Strike reaction as before, plus: people out of doors within 400 m run home.
- **Measured** (`--tour=baseperf`, 1080p, this PC, with another Godot instance and Blender open): crew screen all on 172 fps, mean 5.8 ms, p95 8.3 ms (the first segment, before background load rose; later segments of the same run fell to 122-140 fps whatever was switched off). Traffic 1.2 ms per physics tick (was 3.8 before the LOD, persistent lanes and partial writes), people 1.3 ms per tick, at ~0.35 ticks per frame. `PERFTRAFFIC` / `PERFPEOPLE` lines in the log.
- **Looks** (`--tour=life`): before maghrib ~45 men are walking toward the town mosque (1-2 px each at NARO from 4.7 km, as expected); after the prayer ~40 stand in the street in front of it, a clear white-hot crowd in IR at ULTN. A driving minibus reads as a vehicle at ULTN in DTV; in IR at dusk its body is darker than the sun-warmed road (painted metal radiates to the sky) with a hot engine end.
- **Known gaps:**
  - nobody works in the fields or the palm grove; no market hours or market-day crowd; women's routines are only market and visits;
  - people walk through compound walls on the short door-gate legs, and through each other;
  - no tracker yet (missions step 3), no night lights, no headlights;
  - vehicles don't overtake or change lanes; no pedestrians crossing in front of cars;
  - the `--tour=people` ground close-up (dev view) often shows a wall: lanes are narrow for a fixed camera offset;
  - the 120 fps check needs a rerun on a quiet machine (p95 sat right at 8.3 ms).

## Mission framework (missions step 2), built 2026-11-20 at the user's request

Step 2 of the approved missions plan: file format, mission runner, radio panel, mission select and briefing, debrief; mission 1 is the first test. Defaults the user didn't object to: 20-40 min sessions with event skips, an ROE breach fails the mission, text radio. All scenarios are fictional.
- **Mission file** (`mission/*.json`, data only; the full format is in `mission/mission_director.gd`'s header): setting (day, UTC, wind, time limit), aircraft (loadout, start orbit, first cue), places (named by coordinates, resolved to the nearest model house), actors (a person or vehicle taken out of the ordinary population: `PeopleManager.claim_person`, `TrafficManager.claim_vehicle`), crew reply buttons, objectives, events (when: mission minutes, after an event, an actor arrived, an objective's state; do: radio, objective state, actor commands walk_to / board / alight / enter / drive_to, end), closing radio lines. `MissionDirector.validate()` checks every name a file refers to (the missions screen and the tests run it).
- **Objectives:** `observe` (a place in the video at a FOV or narrower, cumulative seconds), `report` (a reply button checked against the crosshair: on the target within tol_m, at max_fov, a person must be out of doors; a wrong report costs 5 points and is answered NEGATIVE), `custody` (share of time the actor stays in the video while active; a person indoors counts as the house, in a car as the car). Required objectives all done = success; one failed = failure; time limit; aircraft lost.
- **ROE:** WEAPONS HOLD (any release is a breach), civilian casualties over the mission's limit; a breach ends the mission at once with score 0. TIGHT (release only when cleared) is in the code for step 3's clearance.
- **Scripted actors** live on the ordinary systems (same models, same streets, same IR), so the target looks like everyone else; they skip the routines and the drivers' house logic.
- **GCS:** COMMS tab beside the event LOG (objectives with progress, radio wrapped, reply buttons, SKIP = the highest time compression until an event, a radio call or an objective change). It comes to the front when someone calls. Mission places (not hidden ones) are green diamonds on the tactical map; OBJ centres on the first. The top bar shows the mission's type and title.
- **Menus:** MISSIONS is enabled: the list (best result per mission, kept in settings `missions/results`) and the briefing (situation, intel, first objective, ROE, sortie), LAUNCH. Debrief over the paused flight: outcome and reason, score, time, wrong reports, fuel, civilian casualties, ROE, objectives, the timeline; RETRY / MAIN MENU.
- **Mission 1, PATTERN OF LIFE** (ISR, clean, VILLAGE WEST, 07:00Z): overwatch compound ALPHA; at 8 min the courier comes out to his white pickup (PID window ~100 s), drives ~14 km on the piste to a compound in the town (~18 min), gets out, goes in after 40 s (second PID chance); report the compound. ~30 min with SKIP; the good stand-in operator finishes in 30.4 min.
- **Measured** (capture run, 1600x900, other Godot and Blender processes open): 146-151 fps in the mission at NARO/ULTN. The 1080p `--tour=baseperf` run that day was dominated by background load (60-69 fps in every early segment whatever was off, 137 fps in the last); it needs a rerun on a quiet machine.
- **Known gaps:**
  - no tagging, video tracker, ID confidence, collateral estimate or clearance (missions step 3): PID is "crosshair on him at NARO/ULTN";
  - custody of a moving car needs manual slewing and LOITER AT SPI; there is no follow mode yet;
  - only mission 1; no intel photo in the briefing; the second compound is hidden, so the player has no marker to check against until the report;
  - nothing in the debrief says how long the target was out of view, only the custody share.

## Sensor tasks (missions step 3), built 2026-11-20 at the user's request

Step 3 of the missions plan: tagging and tracker, identification confidence, collateral damage estimate, clearance. All gameplay abstractions with ESTIMATED numbers.
- **Tracker** (`entities/sensor_tracker.gd`): V tags the person or vehicle nearest the crosshair's ground point (within 40 px, at least 6 m; vehicles slightly favoured). It keeps the GEO stare point on the target (chest / roof height). A tracked person who gets into a car hands the track to the car. Out of sight (indoors, off the map), under 2 px across or at the gimbal limit: COAST along the last velocity for 4 s, reacquired if it reappears, then LOST. HUD: brackets sized to the target, "T1 TRACK", what the crew can say about it, the next task's probability and pixels; the sensor strip has TRACK / DROP. FOLLOW TRACK (the autopilot's LOITER AT SPI with a track) re-centres the loiter on the target every 4 s once it has moved 300 m.
- **Identification** (`sim/identification.gd`): Johnson N50 (detect 1.0, recognise 4.0, identify 6.4 cycles) with the TTPF exponent 2.7 + 0.7 N/N50; lines 720 DTV / 576 LLTV / 512 IR, critical dimension 0.75 m person / 2.3 m vehicle. No atmosphere, contrast or noise terms. Labels by level: OBJECT / VEHICLE -> PERSON / PICKUP -> "MAN, DARK WORK CLOTHES" / "WHITE PICKUP". 50 % identification held for 3 s = IDENTIFIED (positive ID) for that track; it stays with the person or vehicle identified when the track moves to a car.
  - From the mission orbit (15,000 ft, 2.8 km, ~4.7 km slant) a person at ULTN 0.5 deg is 13 px, ID 52 %: identification needs ULTN (the wheel zooms to 0.4 deg: 16 px, ~70 %) or a tighter / lower orbit. IR at the same FOV: 26 %. A vehicle is recognised at NARO.
- **Collateral damage estimate** (`WeaponsSystem.estimate_cde`, 4 Hz while armed with a weapon selected, shown on the HUD weapon line): the strike effects' own radii (people: 0.9 x house reach, Hellfire 5.4 m / bombs 13.5 m; knocked down to twice that; houses within the reach plus half their size, with everyone inside). Counts everyone but the mission's hostile actors. Levels: 1 nobody and no building, 2 people near or buildings, 3 one or two inside, 4 three or more. A simplified game version of the CDE idea, not the real methodology.
- **Clearance** (MissionDirector, reply CLEAR = REQUEST CLEARANCE): under ROE TIGHT the controller grants "CLEARED HOT" only with the aim point within aim_tol_m (15 m) of a hostile actor, that actor positively identified by the tracker and the CDE at cde_max or below; otherwise it says why not. A clearance covers one release within clearance_s (120 s) and within twice the tolerance of a hostile; any other release is an ROE breach (mission fails, score 0). HUD: "CLEARED 95" on the weapon line.
- **Mission 1** now needs the tracker for PID ("track him (V) until IDENTIFIED, send PID").
- **Known gaps:**
  - no occlusion by buildings or palms for the tracker (it only loses targets that go indoors, leave, get too small or hit the gimbal limit); no confusion between crossing targets;
  - one track at a time, no tag list; the map shows the stare point, not a track symbol;
  - CDE ignores fragments beyond the blast radius, vehicles as structures and the mosque/walls; there is no aim-point offset advice;
  - clearance has no 9-line or readback yet (mission 4 in step 4);
  - the step-3 checks are headless plus screenshots; a full perf run on a quiet machine is still owed.

## Mission 2 HVT TRACK (missions step 4, part 1), built 2026-11-21 at the user's request

Step 4 of the missions plan is missions 2-5 (HVT track, convoy overwatch, CAS with 9-line, BDA). Mission 2 is the first strike mission. All fictional; numbers are ESTIMATES.
- **Story** (`mission/m02_hvt_track.json`, STRIKE, 09:40Z, hf4, orbit over the town, controller SPARTAN 21): HVT JACKAL leaves compound CHARLIE at 4 min in a dark blue sedan, drives east through the market to a workshop (hidden place), goes in, comes out 80 s later and leaves in a white pickup (the switch) towards VILLAGE EAST (~19 km). 1,500 m from the workshop he is "clear of the town": SPARTAN 21 opens the window. If the pickup reaches the village: fail. ~12 min for an operator who strikes at once; up to ~27 min of road.
- **Objectives:** overwatch CHARLIE 45 s; PID (need_pid: tracker IDENTIFIED); custody 60 % at MEDM until the window; report the switch (optional, crosshair on the pickup, 15 m); strike (new kind `destroy`: done when the person is down or the vehicle a wreck).
- **ROE:** TIGHT, CDE 1 only, no civilian casualties, clearance 120 s for one weapon; new `roe.clear_after` (an event id): before it fires the controller answers "NEGATIVE. NOT IN THE TOWN. WAIT FOR THE OPEN ROAD."
- **New in the director:** event conditions `actor_far` / `actor_near` [actor, place, m] (validated); `destroy` objectives (`is_down()`); `civilian_casualties()` = casualties since the mission began minus its hostile persons down (before this the target's own death counted against `civilian_max`), also in the debrief.
- **Vehicles can be wrecked** (`TrafficManager.blast(pos, reach)`, called by StrikeEffects.impact): every vehicle within the weapon's house reach becomes a wreck (state "wreck": dark, stops, out of traffic, never claimed; heat 3.0 cooling toward 0.35 over 20 min); people in a wrecked car are casualties beside it; the BDA line counts VEH.
- **Claimed cars lose their driver** (`PeopleManager.evict_driver`): `claim_vehicle` can take a car that is driving; its driver used to ride along unseen with the target, a civilian in every CDE (the good test operator was denied clearance at CDE 3 all the way to the village). He now gets out where the car is parked and waits in a house nearby. Mission cars parked at the same node take 7 m kerb slots.
- **Tests:** good (PID, switch report, clearance on the open road, a stand-in Hellfire through the real traffic/people blast), lazy (stares at CHARLIE: escape) and reckless (asks in town: refused; releases anyway: ROE breach) operators.
- **Capture tour** (`--tour=mission2`, waits on mission events with `wait_event`): three runs, 1600x900. Events at 4.0 min (out), 9.9 min (pickup leaves), 12.0 min (window); the Hellfire on the moving pickup (TOF 14 s): 1 vehicle wrecked, JACKAL down, 0 civilians, MISSION COMPLETE score 100 in 12 min 30 s; the wreck reads black in DTV and hot in IR. 12 radio lines spoken, 0 without audio (after `--import`: new mp3s are only found once imported). 108-158 fps at the shots. One frame near the impact took 2.1 s in run 3 (run 1, same strike: 9 ms); not reproduced, watch for it. Run 1 showed off-step zooms (3.9 / 6.7 deg) from stray wheel input (lesson 68). Run 2 found a tour bug, not a game bug: the tour dropped a live track and re-tagged where the car had been, the controller refused clearance ("NOT ON A DESIGNATED TARGET") and the release anyway was an ROE breach, as it should be. The tour now keeps a live track and releases only under a clearance (`release_cleared`).
- **Known gaps:**
  - the window is a distance from the workshop, not "nobody near": in busy traffic CDE 1 may take a while (the good test operator was cleared at the first request);
  - no escort or second vehicle; JACKAL never notices the drone; the sedan is left at the workshop;
  - a Hellfire on a moving pickup is the gameplay abstraction (laser on the tracked target, 1 m aim error).

## Mission 3 CONVOY OVERWATCH (missions step 4, part 2), built 2026-11-21 at the user's request

Route overwatch with friendly forces. All fictional; numbers are ESTIMATES.
- **Story** (`mission/m03_convoy_overwatch.json`, ISR / ROUTE, 07:20Z, hf4, orbit over the road 2.5 km south-west of the town (`aircraft.orbit_at` [east, north], new), controller OPS): an emplacement team (DIGGER, SPOTTER, a silver pickup) leaves the town at ~2 min, drives south on ROUTE BLUE (the R1S highway, one 14 km edge) and halts 5.5 km out (~6.7 min); the digger kneels and digs at the west verge for 7 min, the spotter stands watching south; then they U-turn and drive home (~20 min). The friendly convoy DUSTY 1 (four sand-coloured vehicles, `friendly`) leaves VILLAGE SOUTH at 12 min and reaches the site at ~19 min. Report window ~7-19 min; the disturbed earth (a dark, damp patch) stays after they leave.
- **Objectives:** IED (report on the site, NARO or narrower, 12 m) and CONVOY (a new `milestone` kind: done when EOD has cleared the device, 10 min after DUSTY halts) required; BEDOWN (the team's house) and STRIKE (the digger, under clearance) optional. If DUSTY 1-1 comes within 40 m of the site with the IED unreported: an IED blast on it (new `blast` action, `StrikeEffects.KIND.IED`, ~20 kg estimate), mission failed.
- **ROE:** TIGHT, CDE 1, clearance only after the report (`clear_after` "halt"), and no clearance with a friendly within `roe.friendly_min_m` (300 m, an estimate: "NEGATIVE. FRIENDLIES DANGER CLOSE. HOLD."). A friendly down or wrecked within 90 s of a crew release is an ROE breach; the enemy's IED hitting DUSTY is logged ("FRIENDLY HIT"), not a breach.
- **New in the director:** commands `pose` (dig / idle, facing a place or actor), `halt` (TrafficManager.halt: a standing obstacle a stopping distance ahead, IDM brakes, then parks on the road), `u_turn` (TrafficManager.u_turn: onto the other lane of the same edge; long edges have no node to turn at); actions `mark` (disturbed earth: a dark quad, IR class BANK) and `blast`; `friendly` actors; the first ROE breach keeps its reason.
- **Kneeling / digging** (`tools/models/people_poses.gd`): posed on the skeleton in Godot (bone swing directions found by trying them, like people_anim.py in Blender), a 1.6 s stroke, 32 VAT rows after "down" (existing rows unchanged), grounded on the idle clip's lowest point (shift 0.00 m). `PeopleManager.script_pose()`. Checked as rendered with the crowd material (walk, idle, down, dig side by side). Building it found lesson 72: the shipped bake had no animation at all.
- **Radio:** a new callsign DUSTY 1 (ElevenLabs "Rolando", strong, ex-military delivery); 16 new lines (882 characters); "Dusty 1-1" read as "Dusty one-one", IED / EOD spelled. No existing line id changed (your recorded lines untouched).
- **Capture tour** (`--tour=mission3`): 1600x900, waits on mission events. Dig at 7.2 min, the report at once, DUSTY halts at 12.3 min, the team turns round at 14.7, home at 19.7 (house reported), EOD at 22.3: MISSION COMPLETE 83/100 (the optional strike not flown), ROE complied; 7 radio lines spoken, 0 missing; 102-142 fps at the shots. At ULTN in DTV the disturbed earth is a dark patch at the verge with the team car down the road; in IR the patch is darker and the spotter a white-hot figure watching south. Two earlier runs restarted the sortie partway (traced: not from the code; outside input on the capture window, lesson 68). First run found the culling bug below.
- **Known gaps:**
  - the team's car stops on the carriageway (halt parks it at the kerb offset), and nothing else on the road reacts to it;
  - DUSTY drives through VILLAGE SOUTH at the normal limits; no convoy speed or spacing discipline beyond 5 s departures;
  - the disturbed earth has no shape, depth or wire; EOD is a timer, not actors;
  - there is no blue-force marker for DUSTY on the tactical map (only the start point);
  - after the team leaves, the patch is hard to pick out among the palm shadows at that spot.
- **Fixed on the way: mission people vanished away from home.** Each crowd MultiMesh is culled by a box around its settlement (+500 m); a claimed person (the digger 5.5 km out, mission 1's village courier in the town) was outside it and never drawn. `claim_person()` widens that group's box to the whole map.

## Mission 4 TROOPS IN CONTACT (missions step 4, part 3), built 2026-11-21 at the user's request

Close air support with a 9-line, a readback and friendlies 400 m from the target. All fictional; numbers are ESTIMATES.
- **Story** (`mission/m04_troops_in_contact.json`, CAS, 10:10Z, hf4, orbit over ROUTE GOLD (the T1W piste) east of VILLAGE WEST, controller VIPER 2-1, the patrol's JTAC):
  - VIPER 2 (two sand pickups, four soldiers seated at the start) drives east out of the village at 0.5 min.
  - Two fighters with a machine gun and a rifleman 50 m east stand on the open plain 420 m north of the piste. When the lead vehicle is 250 m short of the contact point they open fire (kneeling, muzzle flashes); the patrol halts, dismounts and returns fire.
  - At contact + 35 s: the 9-line. Read back, CONTACT on the gun, then IN (clearance) on a run-in inside the final attack heading 240-300.
  - After the gun is hit: the rifleman (and the assistant if alive) run for the village (squirter, optional, new clearance). VIPER 2 mounts up 4 min later: success.
  - If the gun is not struck 10 min after the 9-line, the fighters run for the village; reaching its edge fails the mission.
- **9-line** (new `nine_line` action): the card (lines 1-9, remarks, FAH window, target actor, cue place, the spoken transmission, the crew's readback and the JTAC's ack) is kept as `MissionDirector.card`, sent on the radio in full, and its line-6 place is shown on the tactical map ("9L TGT").
  - Line 6 / line 4 are written in the file; the "9-line matches the ground" test checks them against GeoRef.dms of the place and the ground height in feet (lesson 74).
  - COMMS shows the card instead of the radio when it arrives (9-LINE / RADIO toggle, CUE L6 slews the sensor there), with the live attack heading (aircraft -> crosshair) IN / OUT OF FAH and READBACK DUE / DONE.
- **New in the director:**
  - objective kind `readback` (done by the READBACK reply while a card is in force: the crew's readback text, then the JTAC's ack);
  - `roe.control "JTAC"`: no clearance without a card ("STAND BY FOR A NINE-LINE"), a readback ("READ BACK LINES 4, 6 AND RESTRICTIONS FIRST") and the `roe.contact` objective done ("CALL CONTACT ON THE TARGET FIRST"); the JTAC holds the PID (no tracker identification needed); the attack heading must be inside the window ("OFF HEADING").
  - **Final attack heading:** for a drone firing off an orbit, the weapon's line in = the bearing from the aircraft to the aim point (`attack_heading()`). Checked at the clearance and again at release (10 deg slack: the orbit keeps turning); a release outside it is an ROE breach.
  - commands `seat` (straight into a car), `place` (stand at a place or "at" an actor + `off` [east, north]), `cross` (walk or run straight across open ground: `PeopleManager.script_cross`), `fire` / `cease` (bursts of 3-8 rounds at 0.11 s, every 0.8-3.5 s; anything else the actor is told to do stops it); pose `kneel` (the dig clip held on its first frame); action `reveal` (a hidden place onto the map); a person who is down ignores further commands.
- **Muzzle flash** (`render/muzzle_flash.gdshader`): a 1.4 m HDR star billboard, ~80 ms per round (0.9 m read as a light shirt), bright in DTV and saturated white-hot in IR from the same material (the IR camera reads the output as temperature). A few pixels at NARO.
- **Radio:** new callsign VIPER 2-1 (ElevenLabs "Rob", military); 34 new lines (2,570 characters), including VIPER 2-1 versions of every director reply. The 9-line and the readback carry their own spoken text in the file (`spoken`, `readback_spoken`: coordinates digit by digit). JTAC-only replies are generated only for controllers of JTAC missions. No existing line id changed.
- **Capture tour** (`--tour=mission4`): ambush at 2.1 min, 9-line at 2.7, a run-in inside the FAH at 3.4 min, a lased Hellfire (TOF 12 s) on the gun: 2 down (gunner and assistant), no houses or vehicles; MISSION COMPLETE 89/100 at 7.6 min (the optional squirter not taken); 10 radio lines spoken, 0 missing; 121-167 fps at the shots (1600x900). The flash shots hold the flashes on (`flash_hold`): the sensor video runs a few frames behind the simulation, so a screenshot taken on the tick a flash appears shows the frame before it.
- **Known gaps:**
  - the soldiers wear the same civilian clothes as everyone else (no uniforms, no weapons in hand);
  - no return-fire effect at the fighters (no impacts, dust or tracers), no gunfire sound;
  - the fighters never move to cover or react to the drone; nobody in VIPER 2 can be hit by the fighters;
  - the 9-line is fixed text: line 6 doesn't follow a target that has moved, and there is no talk-on if the crew can't find it;
  - the attack-heading window doesn't depend on the weapon (a GBU-12 off the same orbit would need a run-in).

## Mission 5 DAMAGE ASSESSMENT (missions step 4, part 4), built 2026-11-21 at the user's request

Battle damage assessment (BDA): count what someone else's bomb did, then finish what it missed. All fictional; numbers are ESTIMATES.
- **Story** (`mission/m05_bda.json`, BDA / STRIKE, 11:30Z, hf4, orbit over compound DELTA on the east edge of VILLAGE EAST, controller OPS):
  - three guards stand in DELTA's yard, two loaders by a box truck on the main road ~86 m west, and a leader 20 m off the house;
  - at 2 min TALON 31 (a pair of strike fighters, never seen; a `blast` action) puts a GBU-12 on DELTA. Typical result: 4 model houses down, 4 persons down, the truck untouched (it is out of the bomb's reach);
  - the leader (if alive) walks home across the village (optional bedown report);
  - 170 s after the impact the loaders walk back, board, and the truck leaves for the town; 4 km from DELTA (or on arrival) it has got away: fail.
- **The BDA** (new objective kind `bda`, COMMS form):
  - the crew sets STRUCTURES DESTROYED, VEHICLES DESTROYED and PERSONS DOWN with - / +, the PRIMARY TARGET as INTACT / DESTROYED, then presses SEND BDA;
  - it is checked against `MissionDirector.bda_truth()`: every strike since the mission began (StrikeEffects records: model houses destroyed, vehicles wrecked) plus persons down within 50 m of an impact;
  - tolerances: structures and persons +-1 (adjacent rubble and bodies in rubble are hard to separate), vehicles exact;
  - a wrong target state is refused ("INTEL HAS THE TRUCK CREW ON THE PHONE"; a wrong report, send again); wrong counts are accepted but each is a wrong report (-5);
  - `needs`: the NARO look at the site (`observe`, 30 s) must be done first;
  - the debrief shows a REPORTED / ACTUAL table per BDA.
- **Re-attack:** the first BDA (truck intact) opens `clear_after` "reattack"; before that the controller answers `roe.not_yet` ("NO RE-ATTACK UNTIL YOUR BDA IS IN", new: a mission's own words for "not yet"). Then the usual TIGHT clearance: tracker PID on the truck, CDE 1. After the hit: look at the truck (observe on an actor, new) and send the final BDA (cumulative).
- **New in the director:**
  - when-conditions `down` / `alive` <actor>;
  - places can be `exact` (lesson 75);
  - a scripted `blast` is not the crew's: the casualties it causes go into the civilian baseline (hostiles still count as hostiles), so TALON 31's bomb never breaches the crew's ROE.
- **Radio:** 20 new lines (1,339 characters; OPS Jake, INTEL Mel, crew Patrick). The crew's BDA line has numbers, so it is spoken one fixed way ("B-D-A follows, as sent", `CREW_PATTERNS` in radio_lines.py); the BDA director replies are generated only for controllers of missions with a bda objective. The OPS lines are Jake's voice, not your recorded OPS voice: re-record them with record_lines.py to match.
- **Capture tour** (`--tour=mission5`, 1600x900): the GBU-12 took down 4 houses and 4 people (truth 4/0/4), the BDA went in at 2.5 min, the truck was tracked (PID 99 %), cleared at CDE 1, a lased Hellfire (TOF 13 s) wrecked it; final BDA 4/1/4: MISSION COMPLETE 92/100 in 3 min 35 s (the optional bedown not flown). At NARO the destroyed houses read as empty yards with scattered debris, the smoke column covers part of the site for the first ~30 s, and people down show at ULTN in DTV and IR. 45-88 fps at the shots: a Godot editor and other programs were open; not a measurement.
- **Known gaps:**
  - nothing in the game shows "before" imagery: the crew counts what is gone by having watched DELTA before the bomb (the `watch` objective), or by memory;
  - the truck always survives the first bomb (the story needs a re-attack); the counts vary with who stands where;
  - persons down counts everyone within 50 m of an impact, including bodies under rubble that may be hard to see;
  - the BDA form keeps its numbers between the two reports (the final BDA is cumulative, so that is the convenient default).

## Radio voice, built 2026-11-20 at the user's request

The user wanted radio chatter like their reference (`docs/Call of Duty - Radio Chatter - Ringtone.mp3`, used as a reference only: nothing from it is in the game). Compared by ear: Windows voices (robotic), Piper (offline, free; samples in `.fx_cache/radio_samples/piper`), ElevenLabs (chosen). The COMMS text stays; voice is added on top.
- **Measured reference:** speech in ~320 Hz-2.7 kHz (-49 dB above 3.5 kHz), peak ~680 Hz, crest factor ~9-10 dB, hard squelch gating, hiss ~13 dB under the speech.
- **Lines** (`tools/sfx/radio_lines.py`): collected from the mission files (radio calls, acks, success / failure, crew replies) and the director's built-in replies (spoken by every controller callsign in use); lines with numbers (CDE refusal, CLEARED HOT) get one fixed spoken version and match by pattern. Spoken text is normalised for TTS (radio caps to sentence case, "S-P-I", "R two-one"). File id = hash of voice + spoken text: unchanged lines are never regenerated.
- **Voices** (`data/radio/voices.json`, ElevenLabs library, eleven_v4): OPS Jake, INTEL Mel (British), SPARTAN 21 Jerry B (military commander), R21 crew Patrick W, DUSTY 1 Rolando (mission 3), VIPER 2-1 Rob (mission 4, a JTAC under fire). Free plan: ~1 credit per character, 10,000 a month; mission 1 + shared replies = 26 lines, 1,344 characters. Licence: see CREDITS.md (free-plan audio is non-commercial with attribution, as understood; a paid plan before release).
- **In game** (`mission/radio_voice.gd`, created by `GcsScreen.attach_mission`): one transmission at a time: squelch open (click + static, 80 ms), the line with hiss 30 dB under it, squelch tail (180 ms), 0.35 s gap; at most 4 queued (older calls dropped); lines without audio are skipped silently. Plays through the pause menu and debrief.
- **Radio bus** (`App.radio_bus()`): high-pass 380 Hz / low-pass 2.9 kHz (24 dB/oct), EQ +3 dB 500 Hz / +5 dB 1 kHz, compressor (-32 dB, 20:1, 0.1 ms / 40 ms, +18 dB), overdrive 0.5, low-pass 3 kHz + high-pass 380 Hz (12 dB/oct), hard limiter (+24 dB pre-gain, -1 dB ceiling). Settings AUDIO: RADIO VOICE on/off and RADIO VOLUME.
- **Measured in game** (`radio_bus_check.gd`, 16 lines recorded off the Master bus): peak 760 Hz, -43 dB below 200 Hz, -46 dB at 3.5-5 kHz, hiss 12.3 dB under the speech, speech RMS -16 dBFS, crest 14 dB (reference 9: the ElevenLabs delivery has more pauses than the reference's nonstop chatter). A mission-1 capture run spoke 6 lines, none missing.
- **Own voice** (`tools/sfx/record_lines.py` + `voice_fx.py`, at the user's request): push-to-talk recording per line of `docs/radio_recording_script.md` (written by radio_lines.py, stable numbers), playback through an approximation of the Radio bus, and a disguise the user asked for (not to be recognisable): pitch and formants shifted independently per station (ffmpeg Rubber Band: asetrate/atempo for formants, then pitch with formants preserved; presets OPS -3/-2, SPARTAN 21 -4.5/-3, INTEL +2/+2.5, R21 +1.5/+1.5 semitones). ACCEPT writes only the disguised take (mp3, no metadata) and lists it in `data/radio/recorded.json` (radio_lines.py never regenerates it; the ElevenLabs file is kept in .fx_cache/my_voice/replaced). Original takes stay in `.fx_cache/my_voice/originals` (ignored by Godot and git; DELETE ORIGINALS clears them). Never copy them into the project.
- **Mission 2 lines** (2026-11-21): 26 more generated with ElevenLabs (1,385 characters; the account had ~8,800 left). Mission 2's OPS calls are in Jake's voice, not the user's recorded OPS voice: re-record them with record_lines.py to match. The "NOT IN THE TOWN" refusal is only listed for controllers of missions with `roe.clear_after` (radio_lines.py `gated`).
- **Known gaps:** no background chatter from other stations; no satellite dropouts in game (the Python prototype had them); time compression doesn't speed or skip a line in progress.

## Sensor channels (M4 core), built 2026-11-20 at the user's request

What the MTS-B class ball offers per the datasheet [DS]: IR, colour/mono daylight TV, image-intensified TV, IR fused with TV, laser rangefinder/designator; plus the pilot's colour nose camera [AF].
- **How IR is rendered:** a second camera (`SensorVideo.ir_camera`) in an HDR SubViewport (512 lines, detector-like) renders the same World3D.
  - Its cull mask lacks visual layer 20; every world shader checks `CAMERA_VISIBLE_LAYERS` (`render/ir.gdshaderinc`) and outputs temperature instead of colour.
  - Ordinary cameras keep Godot's default mask, so EO, chase and dev views are untouched. Both views can render in one frame (fusion).
  - **Value** = (T - 250 K) / 100 K, linear:
    - `EMISSION` = the class baseline from the heat model;
    - `ALBEDO` = absorptivity x `ir_sun_k`, so the real sun light adds the immediate solar heating WITH shadows and sun-facing walls;
    - absorptivity also follows the surface's visible darkness (texture detail).
  - **IR environment** (ThermalController): no ambient, no sky reflection, linear tonemap, cold sky colour, thinner haze (estimate).
  - **Terrain:** Terrain3D's generated shader is taken via `shader_override` and spliced at runtime (`TerrainWorld._install_ir_terrain_shader`). Texture slot = thermal class, blended with the albedo weights. Guarded by the "IR terrain shader" test.
- **Heat model** (`sim/thermal_model.gd`, all numbers ESTIMATES for a believable picture):
  - air 12-30 C (mid-April, Draa valley);
  - 20 classes with absorptivity, soaked heat with a thermal time constant, night radiative cooling and evaporative day offset;
  - the immediate sun term peaks at 18 K;
  - results: water cooler by day and warmer at night, crossovers 06:36 / 19:30 local; vegetation near air; rock and walls warm after dusk.

  It is a gameplay abstraction, not a heat-transfer solver.
- **IR picture:** AGC = 1-99 % percentile window of a 64x48 readback, 4 Hz, smoothed (`sim/auto_gain.gd`). Plus white/black hot, manual gain/level, NETD-like temporal noise (0.06 K) and column pattern noise, and an automatic NUC freeze (0.4 s every 240 s and on channel change; estimates).
- **LLTV:** the intensifier gain is the sensor camera's exposure (CameraAttributes), so it applies before tone mapping, steered to mid-grey and capped at x1000. Photon noise grows with gain; scintillation sparkle. At night (no moon modelled) the town reads through heavy grain at ~x20.
- **DTV:** mono (default) or colour. The EO viewport is now HDR; the shader converts to sRGB (the DTV look is unchanged).
- **FUSE:** IR blended on mono DTV, weight 10-90 %.
- **Designator** (`SensorTurret`): 4-digit PRF code (1st digit 1, others 1-8), lases the crosshair ground point with continuous ranging. HUD: blinking LASE + code + seconds left, diamond on the spot, "NO SPOT" beyond 15 km or on sky. 90 s duty limit then 30 s cool-down (estimates). Nothing uses the spot yet (weapons step).
- **Nose camera** (`FlightPanel`): fixed, colour, 50 deg vertical FOV = the ADI's +-25 deg scale, so the drawn horizon sits on the real one. 256 px at 15 fps, clipped into the ADI circle.
- **Cost:** IR viewport 1.5-4.5 ms GPU on this machine. GCS 80-125 fps at 1600x900 in the capture run (another Godot instance was running, so these are noisy; a proper profile is the M2/M8 performance pass).
- **Known gaps:**
  - no hot entities yet (M6);
  - thermal shadows vanish instantly when the sun moves (no lag);
  - no moon, so night LLTV is starlight only;
  - no datalink delay or compression (since done, see "Datalink");
  - the M4 "beside a real pod still" check has not been done.

## Datalink (M4: delay and compression), built 2026-11-21 at the user's request

The crew sits at the far end of a link. User decisions: SATCOM is the default for missions and free flight (setting SIMULATION > DATALINK: SATCOM / LOS / OFF); the symbology is burned into the video (drawn on the aircraft), so it is as late as the picture and compresses with it. All numbers are ESTIMATES for the feel, not link data.
- **Link model** (`sim/datalink.gd`, tested headless in sensor_tests):
  - one-way delay SATCOM 0.75 s (two geostationary hops plus encoding and ground relay; commonly cited 0.6-0.9 s), LOS 0.06 s, jitter +-30 / 4 ms (slow random walk);
  - `uplink(Callable)`: commands run one delay later, in the order sent (`GcsScreen.uplink`);
  - encoder: a fixed bit budget per frame (SATCOM 3 Mb/s = a still 720-line picture at full quality, LOS 8 Mb/s); demand grows with image motion (1 + px per frame / 6), quality = (budget / demand)^0.6, smoothed like rate control; beyond 2.5x over budget some macroblocks are skipped (up to 35 %);
  - dropouts: Poisson, mean every 240 s on SATCOM (20 min LOS), 0.25-1.2 s long; nothing gets through meanwhile, then corrupt and skipped blocks fade out over 0.6 s.
- **Video** (`SensorVideo`): the processed video and the HUD render into an 8-bit "air" viewport at the display size (what the aircraft sends). Every 1/30 s (the downlink frame rate) it is encoded (`datalink_encode.gdshader`: 8 x 8 blocks with quantised mean and detail, skipped 16 x 16 macroblocks show the previous frame, corrupt ones a block from elsewhere) into the next slot of a 32-frame ring, stamped with the link clock and the camera it was taken with. The screen shows the newest slot at least one delay old. Link OFF shows the air frame directly.
  - Image motion for the encoder = where the previous frame's centre ground point lands in the new frame, plus roll and zoom (a GEO-stare orbit turns the line of sight but the picture stays still: measuring the line of sight scored a still picture 0.49).
  - Double-click stare uses the camera of the frame ON SCREEN, then goes up the link.
- **Delayed (uplinked):** slew (drag), wheel zoom, FOV steps (keys and buttons), stare / map and COMMS cues, TRACK (the tracker tags what is under the crosshair when the command arrives), GEO / RATE, laser range, designator on / off, weapon release (the zone check runs on arrival). **Not delayed:** channel and image controls (they change the picture, which is late anyway), autopilot targets, master arm, station select, mission replies. **On the aircraft, no delay:** tracker, laser spot, autopilot loops, the mission director.
- **GCS:** top bar `Ku SATCOM 7xx MS` (or `C-BAND LOS`), bars = encoder quality, `DROPOUT` in amber; event log `LINK  VIDEO DROPOUT`.
- **Tours and tests:** capture tours run with the link OFF (their screenshots are unchanged) unless they pass `--link=`; the headless tests never build the GCS.
- **Measured** (`--tour=datalink --link=sat`, 1600x900): FOV command to picture 1.48-1.60 s (two one-way delays plus the 30 Hz frame step); encoder quality 0.97 on a still orbit at NARO, 0.27 in a fast slew (blocky, smeared), 0.55-0.63 in a slower one; a forced 1 s dropout froze the picture, then showed corrupt blocks for ~0.5 s. The symbology stays readable through the blocking. The 200+ ms "process" readings on shots taken shortly after another shot are the previous PNG save, not the link (`--tour=datalinkperf`: no spike at the dropout).
- **Cost** (`--tour=baseperf`, 1080p, two runs in each order, a Godot editor and Firefox open): no measurable difference. Comparable segments, link on vs off: all on mean 7.4 / 7.8 ms (p95 11.1 / 11.5), people off 6.0 / 6.8, traffic off 6.0 / 6.4 in one pair; 6.5 / 6.1 ms (p95 10.6 / 8.6) in the other. Background load moved whole runs by more than that (one link-on run fell to 73-98 fps mid-way with the GCS panels off). `--tour=datalinkperf`: 142-171 fps per second through a fast slew and a dropout. The 120 fps target (p95 < 8.3 ms) was NOT met in either mode in these runs: the quiet-machine run is still owed. A second set (four runs, on / off / off / on, the editor, Firefox and Blender still open at the user's choice): best link-on run 154-180 fps in every segment, mean 5.6-6.5 ms, all-on p95 8.6-9.2 ms; best link-off run all-on mean 6.0 ms, p95 8.7 ms; the other two runs collapsed mid-way (65-92 fps in some segments whatever was off). So the crew screen sits just over the target (p95 ~8.6-9 ms vs 8.3) in both modes on a loaded machine. Extra memory: 32 frames at the video size, 8-bit (~110 MB at 1080p).
- **Known gaps:**
  - no compression of the telemetry panels or the map (they stay live: in reality they come down the same link, a few hundred ms late);
  - no link geometry: SATCOM never fades with the aircraft's bank or terrain masking, LOS never runs out of range; no lost-link procedure;
  - the encoder is a look, not a codec: no motion vectors (skipped blocks don't follow the motion), no I-frame pulsing, no chroma subsampling;
  - the dropout event log line appears when the link drops, not when the frozen picture reaches the screen;
  - time compression shortens the delay in real time (it runs on simulation time).

## Stores management (carriage), built 2026-11-20 at the user's request

Weapons are a phase-1 scope change the user asked for, done in steps. **This step is carriage only:** what hangs where and what it costs. No arming, release, guidance or laser designation (master arm is drawn SAFE and disabled, labelled "release not modelled").
- **`sim/stores.gd`:** 7 stations, numbered 1-7 from the left wingtip (our convention): outboard, middle, inboard per wing and a centreline [DS]. Positions come from the CAD (launchers at x = +-3.16 m).
  - **Limits:** station limits 200/600/1,500 lb (commonly cited, approx.); 1,700 kg total external [DS]; MTOW 5,307 kg [DS 2019].
  - **Fuel vs stores:** full fuel plus heavy stores exceeds the MTOW, so the fuel is limited (`FlightModel.max_fuel_at_mtow()`).
  - **Store types:** Hellfire x2 / x1 launcher, GBU-12, GBU-38, GBU-49, ER fuel pod (340 kg fuel, an estimate). Masses are approx. public figures; every drag area is an estimate. Presets: clean, hf4 (scene default; matches the CAD), hunter, jdam, ljdam, er, er_isr.
- **Flight model:**
  - Mass adds the stores; drag adds their CdS to cd0; inertia adds point masses.
  - Lateral CG offset gives a rolling moment: the aero force acts at the origin, off the CG. Store drag acts at each store.
  - Fore/aft CG shift is NOT modelled.
  - The tests' FlightModel is clean, so the 13 baseline numbers are unchanged.
- **Results** (point performance, fuel loaded to the MTOW limit):
  - Hunter (2 GBU-12 + 4 Hellfire): 216 KTAS, 38,500 ft, 18.9 h. Public sources often quote ~14 h fully loaded, so ours is probably optimistic; there's nothing in the user's sources to tune it against.
  - ER without weapons: 29.5 h, short of the published 34-35 h. Within 5,307 kg and our 450 kg internal payload, fuel tops out at ~2,480 kg; even drag-free pods would give ~32 h. Not tuned to hide it.
- **Visual:** stores hang from the airframe per loadout. Hellfire launcher from the CAD at real size (lesson 34); procedural GBU-12/38/49 and pod; pylons on all 6 wing stations.
- **GCS:** SMS page shares the pilot's lower slot with AUTOPILOT (header tabs AP / SMS). It shows the station row, stores mass, drag (% of clean parasite), gross vs MTOW, fuel vs capacity, lateral CG, best-endurance speed/hours and max level speed at the current altitude (1 Hz). The loadout selector reloads and resets the sortie: stores are loaded on the ground and phase 1 starts airborne.

## Current task: M2 (terrain and world)

**Checkpoint 1 (terrain) is done:**
- **Plugin:** Terrain3D 1.1.0 is in `addons/` and works with Godot 4.7.2.
- **Region:** Copernicus GLO-30 tile N30 W006 (Draa valley area, Morocco), chosen by the user. Map centre 30.425 N, 5.595 W, 28.672 km square: the 20 km play area plus a 4.3 km margin, with the outer 3 km eased to the 735 m base level. Features: a gullied massif in the north-east, the escarpment and gap of a second massif to the south-east, and desert plains to the west. Relief 704-1487 m MSL. **There is no real river at 30 m:** the river, palm grove and farmland are authored as data.
- **Resolution and load (28.7 km map; phase B replaced it with the 49 km map, see "Phase B"):** stored at 16 m, upsampled to 4 m at load (7168^2 vertices, 196 regions of 512). Load ~8 s (height resize ~3 s, colour + control ~1.5 s, textures ~0.5 s, import ~3 s).
- **Collision:** Terrain3D collision is disabled. M3 geolocation should ray-march `ground_height()`.

**Checkpoint 2a (ground textures) is done:**
- **Textures:** seven slots from six CC0 ambientCG 1K scans, chosen from a contact sheet. Slot = material id: 0 plain (Ground110 varnished gravel), 1 rock (Rock061), 2 sand (Ground097), 3 earth (Ground079S), 4 soil (Ground104), 5 bank (Ground094A), 6 crop (Ground104 retoned green).
- **Why 1K:** at 0.5 deg FOV from ~7 km a pixel covers ~6 cm, and a 1K texture over 3 m is ~3 mm per texel. 2K would add nothing at sensor range. ~17 MB VRAM (DXT5).
- **Placement:** the DEM build writes a 4 m Terrain3D control map: rock by slope (15-29 deg), sand by concavity in the drainage lines, plain elsewhere, with noise-roughened edges.
- **Detail:** Terrain3D macro variation (two shader-noise tint layers) carries the 10-100 m variation; detiling on all textures.
- **Look:** checked at 9, 2 and 0.5 deg (capture shots 03, 04, 04b). It reads as a gravel plain with varnish patches, rock bands and sand-filled channels. It is still empty of objects (boulders, scrub), which is the scatter/vegetation step.
- **Known issues:**
  - A hairline seam along the map border.
  - The Terrain3D background beyond the map renders slightly lighter than the map (8+ km out, in haze).
  - Sand edges are still fairly crisp in the overhead view.

**Checkpoint 2b (river and oasis) is done:**
- **Why this course:** the corridor between the massifs is NOT a through-valley. It rises to a ~950 m saddle 4 km east of centre, and every map edge is eased to 735 m, so no river can cross the map downhill. The river is the natural drainage line out of the gap: SW along the escarpment foot, then S to the south edge. In the fiction it is spring-fed where the pass opens. The user chose this option over an east-flowing one (5 km in play area, 20 m/km).
- **Numbers:** 17.3 km long, 12.9 km in the play area. Bed 879 -> 713 m (~8 m/km: a wadi on an alluvial fan, not a big river). Carve 2.5 m below banks for most of its length, up to 22.5 m in a few places.
- **Shape:** gentle meanders (700 m wavelength, up to 60 m amplitude, damped on steep stretches). 44 m flat sandy bed, damp banks to 55 m, a 7 m low-flow water ribbon (`TerrainWorld._build_river_water`).
- **Oasis strip:** 420 m half-width at the springs, 200 m at the far end. Patchwork plots (~44 x 32 m): crops 50 %, tilled soil 32 %, fallow 18 %. Dirt tracks every 300 m across the strip and along its outer edge. Darker in the colour map (irrigated).
- **Town site:** reserved and levelled (`data/world/town_site.json`): centre 4.1 km W, 1.6 km S of map centre, 810 m MSL, radius 350 m, 810 m from the river. Painted packed earth as a placeholder. The capture tour orbits it.
- **Known issues:**
  - The map-border seam is quite visible from the chase camera facing the south edge.
  - Plot edges show the 4 m vertex staircase at 2 deg.
  - Water is a flat, uniform dark ribbon (no flow or shoreline detail).

**Checkpoint 3 (roads and town) is done:**
- **Roads** (`build_roads.py`): least-cost routing on a 64 m grid from the town centre, then Douglas-Peucker (40 m) + Chaikin smoothing.
  - R1 paved highway: south edge -> along the desert edge of the oasis -> town -> through the pass -> east edge (20 km, max 7.4 % over 200 m in the pass).
  - T1 gravel piste west.
  - Rendered as ribbons draped vertex-by-vertex on `ground_height()` plus a small lift (no cut-and-fill), with dusty verges painted into the control map.
- **Town** (`build_town.py`, about 18 s): 289 walled compounds (456 houses, 1-2 storeys, roof stairwells, water tanks, gates, doors, windows), 54 market stalls with awnings along the highway, and a mosque on the central square.
  - Mosque: prayer hall facing qibla (~090°, an estimate), courtyard, 22 m square minaret with lantern and merlons.
  - Streets: a ring street, an inner alley ring, and irregular wandering lanes, all added to roads.json as `street` / `alley` for M6.
  - Pad edge paint is frayed by noise so the town doesn't sit on a perfect disc.
- **Kit deviation:** buildings come from a procedural box kit merged per material, not glTF modular assets, because no art exists yet. town.json is the layout; a glTF kit can replace a `kind` later without changing the data.
- **Performance:** GCS 114-155 fps at 1080p with the town in view (this machine).
- **Known gaps:**
  - Buildings are plain boxes (no wall texture variation, no doorways cut into walls).
  - No vehicles or people (M6) and no palms or trees yet (next step).
  - Compounds are less dense than a real ksar core.

**Checkpoint 4 (vegetation and sky) is done:**
- **Scatter** (`scatter_vegetation.py`, about 80 s) uses the final control map:
  - 47,862 date palms in the oasis (denser near the water, grove noise);
  - 2,804 umbrella acacias in wadi sand;
  - 69,696 bushes;
  - 85,154 boulders (rock slopes plus a few on the plain).
  None are on roads, in the town or in the riverbed. Heights are precomputed (Catmull-Rom, max 0.10 m from `ground_height()`; bases sunk 0.25 m).
- **Rendering:** procedural low-poly meshes (palm about 130 triangles), MultiMesh per 1 km tile per type (about 1,300 tiles). Frustum culling does the work, since the sensor is always about 7 km away, so distance culling is useless. Everything casts shadows. Sensor-viewport GPU time is 2-4.5 ms with vegetation; GCS 128-152 fps.
- **Sky / time of day:**
  - `SkyController` owns THE mission clock (the GCS shows it; `clock HH:MM` and `date N` console commands).
  - Real solar position for 15 April at the map centre: noon 69°, 07:40Z start = 21° from the east.
  - Sun colour and energy, ambient, fog and sky colours follow the sun's elevation; dusk and night work (night is dark: EO is useless, IR comes in M4).
  - Cirrus is in the sky shader.
  - **No low cloud deck yet:** it would block the sensor, so it is gameplay and belongs to M7 weather.
- **Known gaps:**
  - Palms are uniform low-poly models (no dead fronds or trunk texture).
  - No grass or crops as geometry (texture only).
  - Vegetation has no heat signature yet (M4).
  - The 25 km dev overview drops to ~69 fps (6.5 M primitives); no in-mission view does.

**User models (replacing the placeholder aircraft and box houses):**
- **Aircraft:** `Assem1.STEP` is an **MQ-1 Predator** SolidWorks assembly.
  - Converted with cascadio (OpenCASCADE): airframe and ball at fine tolerance, launchers and Hellfires coarse, 65k triangles total.
  - Scaled uniformly to the MQ-9-class 20.1 m span (user decision: visuals match the physics).
  - CG estimated at 30 % chord on the fuselage centreline; nose turned to -Z.
  - The sensor turret now mounts at the modelled MTS ball (`drone.json` `sensor_ball`), not a hard-coded point.
  - The Hellfires are visual only.
  - The CAD's original source and license are unconfirmed (CREDITS.md).
- **Houses:** "Desert Mud Concrete House Lowpoly" (00amza, CC-BY-4.0; credit in CREDITS.md).
  - 6 shapes (3 one-storey, 3 two-storey, about 4.3-8.1 m wide, 7.8-9.6 m deep) x 2 skins.
  - Each town house row is filled with models of its storey class, side by side, stretched by the remainder (about +-20 %); depth scaled to the row (house depths in build_town.py are now 7.5-9 m to match).
  - About a quarter of compounds get the concrete skin.
  - 1,253 model houses in 12 MultiMeshes. Box doors, windows and roof stairs are dropped where models stand; walls, gates, tanks, mosque and market stay procedural.
  - GCS 128-144 fps with them.
- **Known:** the CAD airframe shows shadow acne speckle in close chase views (the old primitive model had it too: sun shadow bias in the chase cascades).

**Remaining steps (propose and build in checkpoints):**

1. ~~**Vegetation and sky**~~ (done, checkpoint 4):
   - Vegetation via MultiMesh: palms along the river strip, scrub in the wadis.
   - Time of day (sun and sky), haze and cloud layer.
2. ~~**Performance**~~ (done: the 120 fps pass, see "120 fps pass"; the target is now 120 fps in the crew screen).
3. ~~**Precision worst case**~~ (done in phase B, `--tour=edge`): GEO stare at ULTN 0.5 deg on a point at the 40 km play area's corner (19 km E, 19 km S) from a 3 km orbit (aircraft out to 22 km E, 20 km S): the stare point's screen position spreads 0.009 px, at most 0.033 px frame to frame (0.052 px second difference), against 0.004 / 0.020 / 0.038 px at the map centre. No visible jitter; single precision stays (no floating origin needed).

Watch out for:
- **Art cost:** free satellite imagery (~10 m/pixel) is useless at max zoom, so the town and roads need real 3D assets and detail textures. This is the biggest art cost in phase 1.
- **Shadows:** keep the sensor-view shadow cascade trick working with the new terrain. `TerrainWorld.sun` is what `CameraRig` adjusts.
