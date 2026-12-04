"""Pre-render the tactical map image (CLAUDE.md: the map panel is a 2D image
plus vector overlays, not a second 3D camera).

    python -P tools/map/render_map.py data/terrain data/textures data/map

Output: data/map/tactical_map.png, 4096 x 4096, covering the whole terrain
square (pixel (0, 0) = north-west corner, north up), ~12 m per pixel.

Look: a dark, desaturated "satellite" base like the map reference (ref 1):
material tones from the control map (the same per-vertex materials the 3D
terrain uses), lit by a hillshade from the NW, then darkened so the green
vector overlays stay legible on top.
"""
import json
import os
import sys
import zlib

import numpy as np
from PIL import Image

SIZE = 4096          # 49 km map: ~12 m per pixel (the 28.7 km map used 2048)


def main():
    terrain_dir, tex_dir, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
    meta = json.load(open(os.path.join(terrain_dir, "terrain.json")))
    mats = json.load(open(os.path.join(tex_dir, "materials.json")))
    n = meta["samples"]
    h = np.fromfile(os.path.join(terrain_dir, "terrain.r16"), "<u2").reshape(n, n).astype(np.float32)
    h = h / 65535.0 * (meta["height_max_m"] - meta["height_min_m"]) + meta["height_min_m"]
    m = int(round(meta["size_m"] / meta["vertex_spacing_m"]))
    ctrl = np.frombuffer(zlib.decompress(open(os.path.join(terrain_dir, "control.bin.z"), "rb").read()), "<u4").reshape(m, m)

    # Sample the control map at map-pixel centres (nearest vertex).
    idx = ((np.arange(SIZE) + 0.5) * m / SIZE).astype(int)
    c = ctrl[np.ix_(idx, idx)]
    base = (c >> 27) & 31
    over = (c >> 22) & 31
    blend = ((c >> 14) & 255).astype(np.float32)[..., None] / 255.0
    tones = np.array([mm["tone_srgb"] for mm in sorted(mats, key=lambda x: x["slot"])], np.float32)
    col = tones[base] * (1 - blend) + tones[over] * blend

    # Hillshade (sun from the NW at 45 deg, the cartographic convention).
    hs = np.asarray(Image.fromarray(h).resize((SIZE, SIZE), Image.BICUBIC))
    px = meta["size_m"] / SIZE
    gy, gx = np.gradient(hs, px)
    nrm = np.dstack([-gx, gy, np.ones_like(gx)])  # gy: image rows run south
    nrm /= np.linalg.norm(nrm, axis=2, keepdims=True)
    light = np.array([-0.5, 0.5, 0.707])
    light /= np.linalg.norm(light)
    shade = np.clip((nrm @ light) / light[2], 0.35, 1.4)

    lum = col.mean(axis=2, keepdims=True)
    col = lum + (col - lum) * 0.55          # desaturate
    out = col * shade[..., None] * 0.55     # darken under the overlays
    os.makedirs(out_dir, exist_ok=True)
    Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8)).save(os.path.join(out_dir, "tactical_map.png"))
    print(f"map {SIZE}x{SIZE} @ {px:.1f} m/px")


if __name__ == "__main__":
    main()
