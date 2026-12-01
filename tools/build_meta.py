#!/usr/bin/env python3
"""Assemble data/meta.json from the step outputs in tools/.cache/ and add landmarks."""
import datetime
import json
import os

import numpy as np
import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely

import dem
from common import CACHE, DATA, OVERTURE_RELEASE, Frame

OV = os.path.join(CACHE, "overture")

# name, lat, lon, structure height (m, None if n/a), building name to look up in Overture (optional)
LANDMARKS = [
    ("Wilshire Grand Center", 34.0500, -118.2604, 335, "Wilshire Grand Building"),
    ("U.S. Bank Tower", 34.0511, -118.2543, 310, "U.S. Bank Tower"),
    ("Aon Center", 34.0490, -118.2573, 262, "Aon Center"),
    ("Two California Plaza", 34.0512, -118.2520, 228, "Two California Plaza"),
    ("Los Angeles City Hall", 34.0537, -118.2427, 138, None),
    ("Century Plaza Towers", 34.0587, -118.4139, 174, "Century Plaza Tower I"),
    ("Capitol Records Building", 34.1032, -118.3267, 46, None),
    ("Griffith Observatory", 34.1184, -118.3004, None, None),
    ("Hollywood Sign", 34.1341, -118.3215, None, None),
    ("Dodger Stadium", 34.0739, -118.2400, None, None),
    ("Los Angeles Memorial Coliseum", 34.0141, -118.2879, None, None),
    ("SoFi Stadium", 33.9535, -118.3392, None, None),
    ("Santa Monica Pier Pacific Wheel", 34.0083, -118.4987, 26, None),
    ("LAX runway 06L threshold", 33.94912, -118.43118, None, None),
    ("LAX runway 24R threshold", 33.95211, -118.40197, None, None),
    ("LAX runway 07R threshold", 33.93366, -118.41902, None, None),
    ("LAX runway 25L threshold", 33.93737, -118.38272, None, None),
    ("Port of Los Angeles (container terminals)", 33.7406, -118.2610, None, None),
    ("Vincent Thomas Bridge", 33.7497, -118.2716, 111, None),
    ("Queen Mary, Long Beach", 33.7529, -118.1897, None, None),
    ("San Pedro Hill (Palos Verdes high point)", 33.7465, -118.3348, None, None),
    ("Mt. Orizaba (Catalina Island)", 33.3750, -118.4200, None, None),
]


def building_centroid(name, fr, lat, lon):
    t = pq.read_table(os.path.join(OV, "building.parquet"), columns=["names", "height", "geometry", "bbox"])
    nm = pc.struct_field(t["names"], "primary")
    s = t.filter(pc.equal(nm, name))
    best = None
    for r in s.to_pylist():
        g = shapely.from_wkb(r["geometry"])
        c = g.centroid
        dd = abs(c.y - lat) + abs(c.x - lon)
        if dd < 0.01 and (best is None or dd < best[0]):
            best = (dd, c.y, c.x, r["height"])
    return best


def main():
    o = json.load(open(os.path.join(CACHE, "origin.json")))
    lm = json.load(open(os.path.join(CACHE, "lights_meta.json")))
    pm = json.load(open(os.path.join(CACHE, "paths_meta.json")))
    tm = json.load(open(os.path.join(CACHE, "terrain_meta.json")))
    bm = json.load(open(os.path.join(CACHE, "buildings_meta.json")))
    fr = Frame(o["lat"], o["lon"])
    ground = tm.pop("_groundElevation")

    marks = []
    for name, lat, lon, h, bname in LANDMARKS:
        src = "coordinates"
        if bname:
            b = building_centroid(bname, fr, lat, lon)
            if b:
                _, lat, lon, bh = b
                src = f"overture building '{bname}'"
        e, n = fr.en(lon, lat)
        el = float(dem.sample([lon], [lat], 12)[0])  # z12: ocean reads 0
        d = {"name": name, "e": round(float(e), 1), "n": round(float(n), 1)}
        if h is not None:
            d["height"] = h
        d["elevation"] = round(el, 1)
        d["lat"] = round(lat, 6)
        d["lon"] = round(lon, 6)
        marks.append(d)

    house = {
        "footprint": o["footprint"],
        "source": f"overture building {o['buildingId']} (contains Overture place 'Stahl House' {o['anchorPlace']})",
    }
    if o.get("pool"):
        house["pool"] = o["pool"]["polygon"]
        house["poolSource"] = o["pool"]["source"]
    meta = {
        "origin": {"lat": o["lat"], "lon": o["lon"], "groundElevation": ground},
        "house": house,
        "source": {"overtureRelease": OVERTURE_RELEASE, "dem": "AWS Terrain Tiles (terrarium)",
                   "generated": datetime.date.today().isoformat()},
        "lights": lm,
        "paths": pm,
        "terrain": tm,
        "buildings": bm,
        "landmarks": marks,
    }
    with open(os.path.join(DATA, "meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
    print("wrote data/meta.json")


if __name__ == "__main__":
    main()
