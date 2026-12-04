"""Pack the explosion renders (tools/fx/bake_explosion.py) into flipbook
atlases for the game.

    python -P tools/fx/pack_flipbook.py <cache_dir> assets/fx

Input: <cache_dir>/render/<view>/{vis,ir}_###.png (+ view.json) for the
look-down views el20, el45, el70.
Output (assets/fx):
  explosion_<view>_vis.png   RGBA, 12 x 10 tiles of TILE px: colour + alpha
  explosion_<view>_ir.png    RGBA: heat in RGB (greyscale), alpha = soot
  explosion_<view>_flow.png  RGBA8, FLOW_TILE px tiles: optical flow from
                             each frame to the next (R, G = x, y, 0.5 = 0,
                             +-FLOW_MAX of a tile), so the shader can morph
                             between frames instead of cross-fading
                             (a 12 fps tail would otherwise visibly step)
  explosion.json             frame times, grid, views (elevation, framing)
Frames: every sim frame for the first 2 s (the fast fireball), every
second frame after (the slow smoke): 120 frames over 8 s.
"""
import json
import os
import sys

import cv2
import numpy as np
from PIL import Image

VIEWS = ["el20", "el45", "el70"]
TILE = 384
FLOW_TILE = 96
FLOW_MAX = 0.12          # flow encoded as +-FLOW_MAX tile widths
COLS, ROWS = 12, 10
FPS = 24


def frame_list():
    return list(range(1, 49)) + list(range(50, 193, 2))


def main():
    cache, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    frames = frame_list()
    assert len(frames) <= COLS * ROWS
    meta = {"columns": COLS, "rows": ROWS, "frames": len(frames), "tile_px": TILE, "flow_tile_px": FLOW_TILE,
            "flow_max": FLOW_MAX, "times_s": [round((f - 1) / FPS, 4) for f in frames], "views": []}
    for view in VIEWS:
        vdir = os.path.join(cache, "render", view)
        vmeta = json.load(open(os.path.join(vdir, "view.json")))
        for pas in ("vis", "ir"):
            atlas = Image.new("RGBA", (COLS * TILE, ROWS * TILE), (0, 0, 0, 0))
            lum = []
            for i, f in enumerate(frames):
                im = Image.open(os.path.join(vdir, "%s_%03d.png" % (pas, f))).convert("RGBA")
                if im.size != (TILE, TILE):
                    im = im.resize((TILE, TILE), Image.LANCZOS)
                if pas == "ir":
                    a = np.asarray(im).astype(np.float32)
                    heat = a[..., :3].max(-1)                  # emission is grey
                    # Soot coverage from the VISIBLE render of the same frame: the
                    # thermal pass's absorption made thin smoke spread over the
                    # whole domain nearly opaque (the domain box showed in game).
                    # The shader thins it further for LWIR.
                    vis = Image.open(os.path.join(vdir, "vis_%03d.png" % f)).convert("RGBA")
                    if vis.size != (TILE, TILE):
                        vis = vis.resize((TILE, TILE), Image.LANCZOS)
                    alpha = np.maximum(np.asarray(vis)[..., 3].astype(np.float32), np.clip(heat * 1.5, 0, 255))
                    im = Image.fromarray(np.dstack([heat, heat, heat, alpha]).astype(np.uint8), "RGBA")
                # Faint haze (alpha < 8/255) spread across the whole domain showed
                # the tile's square edge in game: cut it, feathered.
                a = np.asarray(im).astype(np.float32)
                a[..., 3] = np.where(a[..., 3] < 8.0, 0.0, np.clip((a[..., 3] - 8.0) * 1.4, 0, a[..., 3]))
                if pas == "ir":
                    a[..., :3] = np.where(a[..., :3] < 4.0, 0.0, a[..., :3])
                im = Image.fromarray(a.astype(np.uint8), "RGBA")
                atlas.paste(im, ((i % COLS) * TILE, (i // COLS) * TILE))
                if pas == "vis":
                    a = np.asarray(im.resize((FLOW_TILE, FLOW_TILE), Image.LANCZOS)).astype(np.float32) / 255.0
                    # Flow on the premultiplied brightness + alpha: smoke is dark,
                    # its edges (alpha) carry most of the motion.
                    lum.append(np.clip((a[..., :3].mean(-1) * a[..., 3] + a[..., 3]) * 127.0, 0, 255).astype(np.uint8))
            atlas.save(os.path.join(out, "explosion_%s_%s.png" % (view, pas)), optimize=True)
            if pas == "vis":
                flow_atlas = np.full((ROWS * FLOW_TILE, COLS * FLOW_TILE, 4), 128, np.uint8)
                flow_atlas[..., 2] = 0
                flow_atlas[..., 3] = 255
                worst = 0.0
                for i in range(len(frames) - 1):
                    fl = cv2.calcOpticalFlowFarneback(lum[i], lum[i + 1], None, 0.5, 3, 15, 3, 5, 1.2, 0)
                    fl /= float(FLOW_TILE)                      # in tile widths
                    worst = max(worst, float(np.abs(fl).max()))
                    enc = np.clip(fl / FLOW_MAX * 127.0 + 128.0, 0, 255).astype(np.uint8)
                    r, c = divmod(i, COLS)
                    flow_atlas[r * FLOW_TILE:(r + 1) * FLOW_TILE, c * FLOW_TILE:(c + 1) * FLOW_TILE, :2] = enc
                Image.fromarray(flow_atlas, "RGBA").save(os.path.join(out, "explosion_%s_flow.png" % view))
                print(f"{view}: flow max {worst:.3f} tile widths (encoded +-{FLOW_MAX})")
        meta["views"].append(vmeta)
        print(f"{view}: packed {len(frames)} frames")
    json.dump(meta, open(os.path.join(out, "explosion.json"), "w"), indent=1)
    # Puff for the long particle column (StrikeEffects._plume): a crop of the
    # baked smoke at ~4 s, feathered to a round sprite.
    src = Image.open(os.path.join(cache, "render", "el45", "vis_098.png")).convert("RGBA")
    a = np.asarray(src).astype(np.float32)
    ys, xs = np.nonzero(a[..., 3] > 40)
    if len(xs):
        cx, cy = int(np.median(xs)), int(np.percentile(ys, 35))
        r = int(min(max(xs.max() - xs.min(), 32) * 0.35, src.size[0] // 2))
        crop = src.crop((cx - r, cy - r, cx + r, cy + r)).resize((256, 256), Image.LANCZOS)
        c = np.asarray(crop).astype(np.float32)
        yy, xx = np.mgrid[0:256, 0:256]
        d = np.hypot(xx - 127.5, yy - 127.5) / 128.0
        c[..., 3] *= np.clip((1.0 - d) / 0.35, 0, 1)
        Image.fromarray(c.astype(np.uint8), "RGBA").save(os.path.join(out, "smoke_puff.png"))
        print("smoke_puff.png from el45 frame 98")


if __name__ == "__main__":
    main()
