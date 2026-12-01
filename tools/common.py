"""Shared constants and helpers for the stahlview map-data pipeline."""
import math
import os

import numpy as np

TOOLS = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(TOOLS)
CACHE = os.path.join(TOOLS, ".cache")
DATA = os.path.join(ROOT, "data")
os.makedirs(CACHE, exist_ok=True)
os.makedirs(DATA, exist_ok=True)

OVERTURE_RELEASE = "2026-11-18.0"
OVERTURE_BUCKET = "overturemaps-us-west-2"

R = 6371008.8

# Lights / paths bounding box (degrees)
LAT_MIN, LAT_MAX = 33.70, 34.115
LON_MIN, LON_MAX = -118.56, -117.98

# Approximate origin (refined by find_origin.py -> .cache/origin.json)
APPROX_LAT, APPROX_LON = 34.1003, -118.3702

# Things north of the house beyond this are behind the viewer and dropped.
NORTH_CUTOFF_M = 300.0


def load_origin():
    import json
    p = os.path.join(CACHE, "origin.json")
    if os.path.exists(p):
        with open(p) as f:
            o = json.load(f)
        return o["lat"], o["lon"]
    return APPROX_LAT, APPROX_LON


class Frame:
    """Local tangent frame (e east, n north, meters) per DATA_FORMAT.md."""

    def __init__(self, lat0, lon0):
        self.lat0 = lat0
        self.lon0 = lon0
        self.kx = math.cos(math.radians(lat0)) * R * math.pi / 180.0
        self.ky = R * math.pi / 180.0

    def en(self, lon, lat):
        lon = np.asarray(lon, dtype=np.float64)
        lat = np.asarray(lat, dtype=np.float64)
        return (lon - self.lon0) * self.kx, (lat - self.lat0) * self.ky

    def lonlat(self, e, n):
        return self.lon0 + np.asarray(e) / self.kx, self.lat0 + np.asarray(n) / self.ky
