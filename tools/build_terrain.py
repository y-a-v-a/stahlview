#!/usr/bin/env python3
"""Build data/terrain_{near,mid,far}.bin from AWS terrarium tiles.

Grids are regular in the local e/n frame (row 0 = north, col 0 = west),
sampled bilinearly. Encoding: u16 v = (elev + 200) * 20.

Terrarium tiles at z >= 11 encode the ocean as exactly 0 m (land DEM only),
while z <= 10 tiles include bathymetry. Where the high-zoom value is ~0 we
substitute the z10 bathymetry (clamped to <= -1 m) so the sea is negative.

Writes tools/.cache/terrain_meta.json (merged into meta.json by build_meta.py).
"""
import json
import os

import numpy as np

import dem
from common import CACHE, DATA, LAT_MAX, LAT_MIN, LON_MAX, LON_MIN, Frame, load_origin

BATHY_Z = 10


def elev_grid(fr, eMin, eMax, nMin, nMax, W, H, z):
    i = np.arange(W)
    j = np.arange(H)
    e = eMin + (i + 0.5) / W * (eMax - eMin)
    n = nMax - (j + 0.5) / H * (nMax - nMin)
    E, N = np.meshgrid(e, n)
    lon, lat = fr.lonlat(E, N)
    hi = dem.sample(lon, lat, z)
    if z > BATHY_Z:
        sea = hi < 0.05
        if sea.any():
            lo = dem.sample(lon[sea], lat[sea], BATHY_Z)
            hi[sea] = np.minimum(lo, -1.0)
    return hi


def encode(el):
    v = np.clip(np.round((el + 200.0) * 20.0), 0, 65535).astype("<u2")
    return v


def main():
    lat0, lon0 = load_origin()
    fr = Frame(lat0, lon0)
    out = {}

    # near: 5040 m square around the house, 15 m/px, z13
    half = 2520.0
    levels = {"near": (-half, half, -half, half, 336, 336, 13)}
    # mid: the full lights bbox, ~60 m/px, z11
    e0, n0 = fr.en(LON_MIN, LAT_MIN)
    e1, n1 = fr.en(LON_MAX, LAT_MAX)
    e0, n0, e1, n1 = float(e0), float(n0), float(e1), float(n1)
    levels["mid"] = (e0, e1, n0, n1, int(round((e1 - e0) / 60)), int(round((n1 - n0) / 60)), 11)
    # far: lat 33.2..34.2, lon -119..-117.5, ~250 m/px, z9
    fe0, fn0 = fr.en(-119.0, 33.2)
    fe1, fn1 = fr.en(-117.5, 34.2)
    fe0, fn0, fe1, fn1 = float(fe0), float(fn0), float(fe1), float(fn1)
    levels["far"] = (fe0, fe1, fn0, fn1, int(round((fe1 - fe0) / 250)), int(round((fn1 - fn0) / 250)), 9)

    for name, (eMin, eMax, nMin, nMax, W, H, z) in levels.items():
        el = elev_grid(fr, eMin, eMax, nMin, nMax, W, H, z)
        v = encode(el)
        fn = f"terrain_{name}.bin"
        v.tofile(os.path.join(DATA, fn))
        out[name] = {"file": fn, "width": W, "height": H, "eMin": round(eMin, 2), "eMax": round(eMax, 2),
                     "nMin": round(nMin, 2), "nMax": round(nMax, 2), "zoom": z,
                     "metersPerPixel": round((eMax - eMin) / W, 2)}
        print(f"{name}: {W}x{H} z{z} {(eMax-eMin)/W:.1f} m/px  elev {el.min():.0f}..{el.max():.0f} m")
    out["encoding"] = "u16: elevation_m = v / 20 - 200"
    g = dem.sample([lon0], [lat0], 15)[0]
    out["_groundElevation"] = round(float(g), 1)
    print("ground elevation at origin (z15):", g)
    with open(os.path.join(CACHE, "terrain_meta.json"), "w") as f:
        json.dump(out, f, indent=1)


if __name__ == "__main__":
    main()
