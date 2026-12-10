#!/usr/bin/env python3
"""The airfield itself, from OpenStreetMap: runways, taxiways, stands, holding positions,
the floodlight masts and some ten thousand individually mapped airfield lights
(aeroway=navigationaid) -> osm/schiphol_aeroway.json.gz.

Overture carries the runways and taxiways too, but not the lights, the stands or the masts.
Overpass has no pinned releases, so the extract is kept in the repository: this script only
queries again when the file is missing (delete it to refresh; `timestamp` says how old it is).
"""
import gzip
import json
import os
import time
import urllib.parse
import urllib.request

from region import HERE, log

OUT = os.path.join(HERE, "osm", "schiphol_aeroway.json.gz")
AIRPORT = "52.24,4.67,52.39,4.83"      # the whole field, Polderbaan to Rijsenhout
CORE = "52.27,4.70,52.37,4.82"
QUERY = f"""[out:json][timeout:90];(
  nwr["aeroway"]({AIRPORT});
  nwr["man_made"~"^(tower|mast)$"]({CORE});
);out body geom;"""
SERVERS = ["https://overpass-api.de/api/interpreter", "https://overpass.private.coffee/api/interpreter",
           "https://overpass.kumi.systems/api/interpreter"]
KEEP = {"aeroway", "navigationaid", "ref", "name", "width", "height", "surface", "runway", "man_made",
        "tower:type", "light:colour", "light:direction", "holding_position:type", "aerodrome_marking",
        "building", "building:levels", "layer"}


def query():
    data = urllib.parse.urlencode({"data": QUERY}).encode()
    for attempt in range(6):
        for url in SERVERS:
            try:
                req = urllib.request.Request(url, data=data, headers={"User-Agent": "map-data-script/1.0"})
                with urllib.request.urlopen(req, timeout=150) as r:
                    return json.loads(r.read())
            except Exception as ex:  # busy servers answer 429 / 502 / 504
                log(f"  {url}: {ex}")
        time.sleep(10 * (attempt + 1))
    raise SystemExit("no Overpass server answered")


def compact(d):
    out = []
    for e in d["elements"]:
        t = {k: v for k, v in e.get("tags", {}).items() if k in KEEP}
        if not t:
            continue
        o = {"t": e["type"][0], "id": e["id"], "tags": t}
        if e["type"] == "node":
            o["p"] = [e["lon"], e["lat"]]
        elif e["type"] == "way":
            o["nodes"] = e["nodes"]
            o["g"] = [[p["lon"], p["lat"]] for p in e["geometry"]]
        else:  # multipolygon: outer rings only
            o["rings"] = [[[p["lon"], p["lat"]] for p in m["geometry"]]
                          for m in e.get("members", []) if m.get("role") == "outer" and m.get("geometry")]
        out.append(o)
    out.sort(key=lambda o: (o["t"], o["id"]))
    return {"timestamp": d["osm3s"]["timestamp_osm_base"], "license": "© OpenStreetMap contributors, ODbL 1.0",
            "elements": out}


def load():
    with gzip.open(OUT, "rt") as f:
        return json.load(f)


if __name__ == "__main__":
    if os.path.exists(OUT):
        log(f"cached: {OUT} ({load()['timestamp']})")
    else:
        os.makedirs(os.path.dirname(OUT), exist_ok=True)
        cached = os.path.join(HERE, "..", ".cache", "schiphol", "osm", "aeroway.json")
        d = json.load(open(cached)) if os.path.exists(cached) else query()
        c = compact(d)
        with gzip.GzipFile(OUT, "w", mtime=0) as f:
            f.write(json.dumps(c, separators=(",", ":")).encode())
        log(f"{len(c['elements'])} elements -> {OUT} ({os.path.getsize(OUT) / 1e3:.0f} kB, {c['timestamp']})")
