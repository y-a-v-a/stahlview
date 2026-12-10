#!/usr/bin/env python3
"""data/schiphol/terrain_{near,mid,far}.bin: the polder. It is flat, a few metres below the
sea, and from 90 m up no dike or dune shows, so the three grids are level ground at 0 m in
the same format as Los Angeles (the renderer wants its three nested meshes; they carry the
curve of the earth). What the ground is made of is in ground_*.png (build_ground.py).
"""
import json
import os

import numpy as np

from region import CACHE, DATA, HALF, log

LEVELS = {"near": (3000.0, 96), "mid": (HALF, 176), "far": (70000.0, 280)}   # half side (m), cells

if __name__ == "__main__":
    meta = {"encoding": "u16: elevation_m = v / 20 - 200"}
    for name, (half, n) in LEVELS.items():
        np.full(n * n, 4000, "<u2").tofile(os.path.join(DATA, f"terrain_{name}.bin"))
        meta[name] = {"file": f"terrain_{name}.bin", "width": n, "height": n, "eMin": -half, "eMax": half,
                      "nMin": -half, "nMax": half, "metersPerPixel": round(2 * half / n, 1)}
        log(f"{name}: {n} x {n}, {2 * half / n:.0f} m per cell")
    with open(os.path.join(CACHE, "terrain_meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
