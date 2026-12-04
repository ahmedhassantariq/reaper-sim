"""Read a Copernicus GLO-30 DEM tile (Cloud-Optimised GeoTIFF) with numpy only.

GLO-30 tiles are float32, DEFLATE-compressed, with TIFF predictor 3
("floating point"). tifffile needs the heavy `imagecodecs` package to undo
that predictor, so we decode the tiles ourselves:

  1. zlib-inflate each tile.
  2. Per row, the bytes are stored as 4 byte-planes (MSB plane first), each
     plane horizontally differenced -> cumulative sum mod 256 undoes it.
  3. Re-interleave the planes as big-endian float32.

Returns (heights[rows, cols] float32, lon0, lat0, dlon, dlat) where (lon0, lat0)
is the CENTRE of pixel (0, 0) (GLO-30 GeoKey RasterType = PixelIsPoint) and
dlat is negative (rows go south).
"""
import zlib

import numpy as np
import tifffile


def read_glo30(path):
    with tifffile.TiffFile(path) as tf:
        page = tf.pages[0]
        if page.compression != 8 or page.predictor != 3 or page.dtype != np.float32:
            raise ValueError("expected DEFLATE + float predictor float32 tile")
        h, w = page.shape
        tw, th = page.tilewidth, page.tilelength
        scale = page.tags["ModelPixelScaleTag"].value
        tie = page.tags["ModelTiepointTag"].value
        fh = tf.filehandle
        out = np.empty((h, w), np.float32)
        tiles_x = (w + tw - 1) // tw
        for i, (off, cnt) in enumerate(zip(page.dataoffsets, page.databytecounts)):
            fh.seek(off)
            raw = np.frombuffer(zlib.decompress(fh.read(cnt)), np.uint8)
            rows = raw.reshape(th, tw * 4)
            rows = np.cumsum(rows, axis=1, dtype=np.uint8)  # undo byte differencing (wraps mod 256)
            planes = rows.reshape(th, 4, tw).transpose(0, 2, 1)  # -> (row, col, byte MSB..LSB)
            tile = np.ascontiguousarray(planes).view(">f4").reshape(th, tw)
            ty, tx = divmod(i, tiles_x)
            y0, x0 = ty * th, tx * tw
            out[y0:y0 + th, x0:x0 + tw] = tile[: min(th, h - y0), : min(tw, w - x0)]
    # Tiepoint maps raster (0,0) -> (lon, lat); PixelIsPoint, so that's a pixel centre.
    return out, tie[3], tie[4], scale[0], -scale[1]
