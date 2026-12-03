#!/usr/bin/env python3
"""data/schiphol/paths.bin: the roads the traffic runs on (A4, A5, A9, A10 and the main roads),
stitched exactly as for Los Angeles (../build_paths.py), all around the tower."""
import os

from region import CACHE, DATA, HALF, OV, frame, la

if __name__ == "__main__":
    la("build_paths").build(frame(), (-HALF, HALF, -HALF, HALF), OV, DATA, os.path.join(CACHE, "paths_meta.json"))
