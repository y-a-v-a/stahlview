"""Shared constants and helpers for the Schiphol pipeline (see README.md in this folder)."""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
ROOT = os.path.dirname(TOOLS)
sys.path.insert(0, TOOLS)

from common import Frame, OVERTURE_RELEASE  # noqa: E402  (the same release as Los Angeles)

CACHE = os.path.join(TOOLS, ".cache", "schiphol")
OV = os.path.join(CACHE, "overture")
DATA = os.path.join(ROOT, "data", "schiphol")
os.makedirs(OV, exist_ok=True)
os.makedirs(DATA, exist_ok=True)

# The control tower of Schiphol-Centrum (refined by find_tower.py -> .cache/schiphol/origin.json).
APPROX_LAT, APPROX_LON = 52.3080, 4.7620

# Everything that is drawn: 22 km around the tower. Amsterdam, Haarlem, Leiden, the coast.
HALF = 22000.0
R = 6371008.8
import math  # noqa: E402
LAT_MIN = APPROX_LAT - HALF / (R * math.pi / 180)
LAT_MAX = APPROX_LAT + HALF / (R * math.pi / 180)
LON_MIN = APPROX_LON - HALF / (R * math.pi / 180 * math.cos(math.radians(APPROX_LAT)))
LON_MAX = APPROX_LON + HALF / (R * math.pi / 180 * math.cos(math.radians(APPROX_LAT)))

SEED = 1967  # the year Schiphol-Centrum opened


def load_origin():
    p = os.path.join(CACHE, "origin.json")
    if os.path.exists(p):
        with open(p) as f:
            o = json.load(f)
        return o["lat"], o["lon"]
    return APPROX_LAT, APPROX_LON


def frame():
    return Frame(*load_origin())


def la(name):
    """A module of the Los Angeles pipeline (the folder above), whatever shares its name here."""
    import importlib.util
    spec = importlib.util.spec_from_file_location(f"la_{name}", os.path.join(TOOLS, f"{name}.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def log(*a):
    print(*a, flush=True)
