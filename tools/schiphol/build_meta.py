#!/usr/bin/env python3
"""data/schiphol/meta.json: the origin and what the other steps wrote about their files."""
import datetime
import json
import os

from airfield import Airfield
from region import CACHE, DATA, OVERTURE_RELEASE, frame, log

LANDMARKS = [  # lat, lon, height (m): for ?debug=1
    ("Rembrandttoren", 52.3445, 4.9165, 135), ("A'DAM Toren", 52.3840, 4.9020, 100), ("Zuidas", 52.3380, 4.8730, 105),
    ("Johan Cruijff ArenA", 52.3143, 4.9419, 70), ("Hoofddorp", 52.3030, 4.6890, 40), ("Haarlem", 52.3810, 4.6370, 40),
    ("Amstelveen", 52.3020, 4.8610, 60), ("IJmuiden (Tata Steel)", 52.4760, 4.5990, 80), ("Leiden", 52.1600, 4.4930, 40),
    ("Aalsmeer", 52.2620, 4.7620, 20), ("Westeinderplassen", 52.2500, 4.7200, 2), ("Zandvoort", 52.3730, 4.5330, 30),
]

if __name__ == "__main__":
    o = json.load(open(os.path.join(CACHE, "origin.json")))
    fr = frame()
    rd = lambda name: json.load(open(os.path.join(CACHE, f"{name}_meta.json")))
    A = Airfield()
    marks = []
    for name, lat, lon, h in LANDMARKS:
        e, n = fr.en(lon, lat)
        marks.append({"name": name, "e": round(float(e)), "n": round(float(n)), "height": h, "elevation": 0, "lat": lat, "lon": lon})
    for r in A.runways:
        for end in r["ends"]:
            marks.append({"name": f"{end['des']} {r['name']}", "e": round(float(end["thr"][0])), "n": round(float(end["thr"][1])),
                          "height": 4, "elevation": 0})
    meta = {
        "origin": {"lat": o["lat"], "lon": o["lon"], "groundElevation": 0.0, "towerHeight": o["height"], "name": o["name"],
                   "source": o["source"]},
        "source": {"overtureRelease": OVERTURE_RELEASE, "openStreetMap": A.timestamp, "buildings": "3DBAG (near), Overture (far)",
                   "generated": datetime.date.today().isoformat()},
        "lights": rd("lights"), "paths": rd("paths"), "terrain": rd("terrain"), "buildings": rd("buildings"),
        "ground": rd("ground"), "airport": {"file": "airport.json"}, "landmarks": marks,
    }
    with open(os.path.join(DATA, "meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
    log(f"meta.json: {meta['lights']['count']} lights, {meta['paths']['count']} paths, {meta['buildings']['count']} volumes")
