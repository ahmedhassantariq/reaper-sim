"""Pack ambientCG PBR sets into Terrain3D's two-texture layout.

    python -P tools/textures/pack.py <dir with unzipped ambientCG sets> data/textures

Terrain3D wants, per ground material, two RGBA images of identical size:
  <slot>_<name>_albedo_height.png   RGB = albedo (sRGB),  A = height (displacement)
  <slot>_<name>_normal_rough.png    RGB = normal (OpenGL, +Y up, as Godot), A = roughness

Tone: each texture's mean colour is moved to a target tone (sRGB) per
material, by a per-channel multiply in LINEAR light. That keeps the texture's
own contrast and grain but makes materials consistent with each other; the
source photos vary a lot in exposure. The macro colour map then only adds km-scale variation.
Target tones are eyeballed estimates for a stony Saharan margin, not measured
data: tune them against reference imagery.

The slot order here IS the material id used by the control map (see
tools/dem/build_heightmap.py) and, later, by the M4 heat model.
"""
import glob
import json
import os
import sys

import numpy as np
from PIL import Image

SIZE = 1024
# slot: (name, ambientCG id, target mean tone sRGB, physical tile size m, normal depth)
# Normal depth (Terrain3D normal_depth, 0..2): kept low on flat-lying
# materials. Seen from 5-10 km, centimetre relief must not read as crumpled
# paper; rock keeps more so slopes still look broken.
# Tile sizes: ambientCG ground scans cover roughly 1-3 m; values are chosen so
# pebbles/ripples read at a plausible scale, then checked in the sensor view.
MATERIALS = [
    ("plain", "Ground110", (0.43, 0.37, 0.31), 3.0, 0.25),     # varnished gravel (hammada)
    ("rock", "Rock061", (0.50, 0.40, 0.31), 6.0, 0.6),         # layered sandstone
    ("sand", "Ground097", (0.62, 0.53, 0.41), 4.0, 0.25),      # wadi sand (dusty, not dune-bright)
    ("earth", "Ground079S", (0.60, 0.51, 0.40), 3.0, 0.3),     # packed sandy dirt, tracks
    ("soil", "Ground104", (0.45, 0.36, 0.27), 3.0, 0.4),       # tilled field soil
    ("bank", "Ground094A", (0.47, 0.41, 0.34), 3.0, 0.4),      # damp riverbank mud
    # Crops: the furrowed soil scan retoned green. Seen from 5-10 km a plot of
    # wheat or alfalfa is a flat green field with row texture; no foliage needed.
    ("crop", "Ground104", (0.27, 0.34, 0.15), 3.0, 0.3),
]


def srgb_to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def linear_to_srgb(c):
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(np.maximum(c, 0), 1 / 2.4) - 0.055)


def load(path, mode):
    return np.asarray(Image.open(path).convert(mode).resize((SIZE, SIZE), Image.LANCZOS), np.float32) / 255.0


def main():
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    manifest = []
    for slot, (name, aid, tone, tile_m, normal_depth) in enumerate(MATERIALS):
        f = lambda kind: glob.glob(os.path.join(src, aid, f"*_{kind}.jpg"))[0]
        col = srgb_to_linear(load(f("Color"), "RGB"))
        target = srgb_to_linear(np.array(tone, np.float32))
        col = col * (target / col.reshape(-1, 3).mean(0))
        clipped = float((col > 1.0).any(-1).mean())
        col = np.clip(col, 0, 1)
        height = load(f("Displacement"), "L")
        normal = load(f("NormalGL"), "RGB")
        rough = load(f("Roughness"), "L")
        a = np.dstack([linear_to_srgb(col), height])
        n = np.dstack([normal, rough])
        base = f"{slot}_{name}"
        Image.fromarray((a * 255 + 0.5).astype(np.uint8), "RGBA").save(os.path.join(out, base + "_albedo_height.png"))
        Image.fromarray((n * 255 + 0.5).astype(np.uint8), "RGBA").save(os.path.join(out, base + "_normal_rough.png"))
        manifest.append({"slot": slot, "name": name, "source": f"ambientCG {aid} (CC0)", "tone_srgb": tone,
                         "tile_m": tile_m, "normal_depth": normal_depth, "albedo_height": base + "_albedo_height.png",
                         "normal_rough": base + "_normal_rough.png"})
        print(f"{slot} {name:6s} {aid:11s} clipped {clipped * 100:.2f} % of texels")
    with open(os.path.join(out, "materials.json"), "w") as fh:
        json.dump(manifest, fh, indent=2)


if __name__ == "__main__":
    main()
