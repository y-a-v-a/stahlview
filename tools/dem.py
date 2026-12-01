"""AWS Terrain Tiles (terrarium) sampler with an on-disk tile cache."""
import io
import math
import os
import threading
import urllib.request
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from PIL import Image

from common import CACHE

URL = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
TDIR = os.path.join(CACHE, "terrarium")
_lock = threading.Lock()
_mem = {}


def _tile_path(z, x, y):
    return os.path.join(TDIR, str(z), str(x), f"{y}.png")


def _download(z, x, y):
    p = _tile_path(z, x, y)
    if os.path.exists(p):
        return p
    os.makedirs(os.path.dirname(p), exist_ok=True)
    last = None
    for _ in range(4):
        try:
            with urllib.request.urlopen(URL.format(z=z, x=x, y=y), timeout=60) as r:
                data = r.read()
            with open(p + ".tmp", "wb") as f:
                f.write(data)
            os.replace(p + ".tmp", p)
            return p
        except Exception as ex:  # noqa
            last = ex
    raise RuntimeError(f"tile {z}/{x}/{y}: {last}")


def tile(z, x, y):
    key = (z, x, y)
    with _lock:
        if key in _mem:
            return _mem[key]
    p = _download(z, x, y)
    a = np.asarray(Image.open(p).convert("RGB"), dtype=np.float64)
    elev = a[..., 0] * 256.0 + a[..., 1] + a[..., 2] / 256.0 - 32768.0
    with _lock:
        _mem[key] = elev
    return elev


def lonlat_to_px(lon, lat, z):
    """Global pixel coordinates (continuous, pixel centers at +0.5)."""
    n = 2.0 ** z * 256.0
    lon = np.asarray(lon, dtype=np.float64)
    lat = np.radians(np.asarray(lat, dtype=np.float64))
    x = (lon + 180.0) / 360.0 * n
    y = (1.0 - np.log(np.tan(lat) + 1.0 / np.cos(lat)) / math.pi) / 2.0 * n
    return x, y


def sample(lon, lat, z):
    """Bilinear elevation (m) at lon/lat arrays from zoom-z terrarium tiles."""
    lon = np.asarray(lon, dtype=np.float64)
    lat = np.asarray(lat, dtype=np.float64)
    shape = lon.shape
    x, y = lonlat_to_px(lon.ravel(), lat.ravel(), z)
    x -= 0.5
    y -= 0.5
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    fx = x - x0
    fy = y - y0
    # Assemble a mosaic covering the needed pixels.
    px0, px1 = x0.min(), x0.max() + 1
    py0, py1 = y0.min(), y0.max() + 1
    tx0, tx1 = px0 // 256, px1 // 256
    ty0, ty1 = py0 // 256, py1 // 256
    tiles = [(z, tx, ty) for tx in range(tx0, tx1 + 1) for ty in range(ty0, ty1 + 1)]
    with ThreadPoolExecutor(max_workers=16) as ex:
        list(ex.map(lambda t: _download(*t), tiles))
    W = (tx1 - tx0 + 1) * 256
    H = (ty1 - ty0 + 1) * 256
    mos = np.zeros((H, W), dtype=np.float64)
    for (_, tx, ty) in tiles:
        mos[(ty - ty0) * 256:(ty - ty0 + 1) * 256, (tx - tx0) * 256:(tx - tx0 + 1) * 256] = tile(z, tx, ty)
    ox, oy = tx0 * 256, ty0 * 256
    xi = x0 - ox
    yi = y0 - oy
    xi1 = np.minimum(xi + 1, W - 1)
    yi1 = np.minimum(yi + 1, H - 1)
    v = (mos[yi, xi] * (1 - fx) * (1 - fy) + mos[yi, xi1] * fx * (1 - fy)
         + mos[yi1, xi] * (1 - fx) * fy + mos[yi1, xi1] * fx * fy)
    return v.reshape(shape)
