# Credits and third-party assets

## 3D models

- **Houses:** This work is based on "Desert Mud Concrete House Lowpoly"
  (https://sketchfab.com/3d-models/desert-mud-concrete-house-lowpoly-bd4917fa72c84e41aa1e5299871f1b2e)
  by 00amza (https://sketchfab.com/00amza), licensed under CC-BY-4.0
  (http://creativecommons.org/licenses/by/4.0/).
  Used in `assets/models/house/`, split into variants and placed by `tools/models/prepare_house.py`. The license text is kept next to the model.
- **Aircraft:** `Assem1.STEP`, an MQ-1 Predator CAD assembly (SolidWorks 2011, with MTS ball, launchers and Hellfires), supplied by the project owner. It was converted by `tools/models/convert_drone.py` and scaled to a 20.1 m span. **Its original source and license still need to be confirmed before any public release.**

- **People** (`assets/models/people/`): generated with MakeHuman via MPFB 2 for Blender (base mesh, skins, clothes, hair from the MakeHuman system assets, released CC0 by the MakeHuman project). Animations authored for this project.
- **Fractured houses** (`assets/models/house/fractured/`): derived from the "Desert Mud Concrete House Lowpoly" models above (same CC-BY-4.0 attribution applies).

## Images

- `assets/ui/loading_mq9.jpg` (loading screen): an MQ-9 Reaper in flight over desert mountains, black and white. Supplied by the user. It appears to be a U.S. Air Force photo (U.S. government works are public domain), but the source and licence have not been confirmed: check before any release.

## Audio

- **Radio voices** (`assets/sfx/radio/*.mp3`): voices generated with ElevenLabs (https://elevenlabs.io), model eleven_v4,
  library voices "Jake - Trustworthy and Confident" (OPS), "Mel" (INTEL), "Jerry B. - Military Commander" (SPARTAN 21)
  and "Patrick W - Calm and friendly" (the R21 crew). Generated on a free ElevenLabs plan: as understood at the time,
  free-plan audio is for non-commercial use and must credit ElevenLabs. **A paid plan is needed before any commercial
  release; check ElevenLabs' current terms.** Lines are listed in `data/radio/manifest.json` (`tools/sfx/radio_lines.py`).
- **Explosion and radio furniture sounds** (`assets/sfx/explosion_*.wav`, `radio_open/close/hiss.wav`): synthesized by
  `tools/sfx/synth_explosion.py` and `tools/sfx/synth_radio.py`, no recordings.

## Terrain data

- **Elevation:** Copernicus GLO-30 Digital Elevation Model. Produced using Copernicus WorldDEM-30 © DLR e.V. 2010-2014 and © Airbus Defence and Space GmbH 2014-2018, provided under COPERNICUS by the European Union and ESA; all rights reserved. The map is a fictionalised region built from tile N30 W006.

## Textures

- **Ground textures:** ambientCG (https://ambientcg.com), CC0: Ground110, Rock061, Ground097, Ground079S, Ground104, Ground094A. Tone-matched by `tools/textures/pack.py`.

## Software

- **Terrain3D 1.1.0** by Tokisan Games and contributors, MIT license (`addons/terrain_3d/LICENSE.txt`).
- **Godot Engine 4.7**, MIT license.
- **Build tools:** cascadio (OpenCASCADE, LGPL) and trimesh (MIT) are used only by the asset conversion scripts. They are not shipped with the game.
