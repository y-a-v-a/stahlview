#!/usr/bin/env python3
"""Overture Maps features around Schiphol -> tools/.cache/schiphol/overture/<theme>.parquet.

The same fetcher as Los Angeles (../fetch_overture.py), pointed at another box.
Usage: python3 fetch.py [theme ...]
"""
import sys

from region import LAT_MAX, LAT_MIN, LON_MAX, LON_MIN, OV

import fetch_overture as fo

THEMES = ["infrastructure", "water", "land_use", "segment", "building", "building_part", "place"]

if __name__ == "__main__":
    fo.set_region(LON_MIN, LON_MAX, LAT_MIN, LAT_MAX, OV)
    for th in (sys.argv[1:] or THEMES):
        fo.fetch(th)
