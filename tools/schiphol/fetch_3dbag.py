#!/usr/bin/env python3
"""Building volumes around the airfield from 3DBAG (3dbag.nl, CC BY 4.0): every building of
the Dutch register with its roof height measured from the national lidar survey (AHN). The
LoD 1.2 layer is used: footprints, split where the height changes, one height per part.

Overture's buildings have a height for one in six here; near the tower, where every roof is
seen from above, that is not enough. -> .cache/schiphol/3dbag.npz
"""
import json
import os
import time
import urllib.parse
import urllib.request

import numpy as np

from region import CACHE, R, load_origin, log
import math

NEAR = 4600.0      # m: half the side of the square around the tower that is fetched
OUT = os.path.join(CACHE, "3dbag.npz")
WFS = "https://data.3dbag.nl/api/BAG3D/wfs"
PROPS = "identificatie,b3_h_70p,b3_h_max,b3_h_maaiveld,b3_dak_type,b3_kas_warenhuis,status,geom"
PAGE = 5000


def page(bbox, start):
    q = {"service": "WFS", "version": "2.0.0", "request": "GetFeature", "typeNames": "BAG3D:lod12",
         "outputFormat": "application/json", "srsName": "EPSG:4326", "count": PAGE, "startIndex": start,
         "propertyName": PROPS, "sortBy": "fid", "bbox": ",".join(f"{v:.6f}" for v in bbox) + ",EPSG:4326"}
    url = WFS + "?" + urllib.parse.urlencode(q)
    for attempt in range(5):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "map-data-script/1.0"}), timeout=180) as r:
                return json.loads(r.read())["features"]
        except Exception as ex:
            log(f"  retry {attempt}: {ex}")
            time.sleep(5 + 5 * attempt)
    raise SystemExit("3DBAG did not answer")


if __name__ == "__main__":
    if os.path.exists(OUT):
        raise SystemExit(f"cached: {OUT}")
    lat0, lon0 = load_origin()
    dlat = NEAR / (R * math.pi / 180)
    dlon = dlat / math.cos(math.radians(lat0))
    bbox = (lon0 - dlon, lat0 - dlat, lon0 + dlon, lat0 + dlat)
    rings, off, top, hmax, ident, glass = [], [0], [], [], [], []
    start = 0
    while True:
        fs = page(bbox, start)
        for f in fs:
            p, g = f["properties"], f["geometry"]
            if p.get("b3_h_70p") is None or p.get("b3_h_maaiveld") is None or g is None:
                continue
            polys = [g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]
            for poly in polys:
                xy = np.asarray(poly[0], float)[:, :2]   # exterior ring, lon / lat
                if len(xy) < 4:
                    continue
                rings.append(xy); off.append(off[-1] + len(xy))
                top.append(p["b3_h_70p"] - p["b3_h_maaiveld"])
                hmax.append((p.get("b3_h_max") or p["b3_h_70p"]) - p["b3_h_maaiveld"])
                ident.append(p["identificatie"]); glass.append(bool(p.get("b3_kas_warenhuis")))
        start += len(fs)
        log(f"  {start} features, {len(top)} parts")
        if len(fs) < PAGE:
            break
    np.savez_compressed(OUT, xy=np.concatenate(rings), off=np.array(off), top=np.array(top), hmax=np.array(hmax),
                        id=np.array(ident), glass=np.array(glass))
    log(f"{len(top)} parts -> {OUT}")
