#!/usr/bin/env python3
"""The origin of the scene: the control tower of Schiphol-Centrum, as mapped
(aeroway=tower, 'Controltower Schiphol Centre', 101 m) -> .cache/schiphol/origin.json."""
import json
import os

from fetch_osm import load
from region import CACHE, log

if __name__ == "__main__":
    t = next(e for e in load()["elements"] if e["t"] == "n" and e["tags"].get("aeroway") == "tower"
             and "Centre" in e["tags"].get("name", ""))
    o = {"lat": t["p"][1], "lon": t["p"][0], "height": float(t["tags"]["height"]), "name": t["tags"]["name"],
         "source": f"OpenStreetMap node {t['id']}"}
    with open(os.path.join(CACHE, "origin.json"), "w") as f:
        json.dump(o, f, indent=1)
    log(o)
