#!/usr/bin/env python3
"""Locate the Stahl House footprint in Overture buildings and fix the origin.

Strategy: take the Overture place "Stahl House" (historic_site) as the
anchor (fallback: the approximate coordinate), list building footprints
within 120 m, and choose the footprint containing / nearest to the anchor
that is a plausible single-family house (area 150..600 m^2). Prints the
candidates so the choice can be reviewed. Writes .cache/origin.json with the
centroid and the footprint in local meters (relative to that centroid).
"""
import json
import os

import numpy as np
import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely

from common import APPROX_LAT, APPROX_LON, CACHE, Frame

OV = os.path.join(CACHE, "overture")


def find_pool(fr, lat0, lon0, house):
    """Swimming pool (Overture base/water, class swimming_pool) touching/next to the house, local m."""
    import pyarrow.fs as pafs
    from concurrent.futures import ThreadPoolExecutor
    import fetch_overture as fo
    d = 0.0008
    fo.XMIN, fo.XMAX, fo.YMIN, fo.YMAX = lon0 - d, lon0 + d, lat0 - d, lat0 + d
    fs = fo.s3()
    prefix = f"{fo.OVERTURE_BUCKET}/release/{fo.OVERTURE_RELEASE}/theme=base/type=water/"
    files = [x.path for x in fs.get_file_info(pafs.FileSelector(prefix)) if x.path.endswith(".parquet")]
    best = None
    with ThreadPoolExecutor(16) as ex:
        for t, _ in ex.map(lambda p: fo.process_file(p, ["id", "class", "geometry", "bbox"]), files):
            if t is None:
                continue
            for r in t.to_pylist():
                if r["class"] != "swimming_pool":
                    continue
                g = shapely.from_wkb(r["geometry"])
                xy = shapely.get_coordinates(g)
                e, n = fr.en(xy[:, 0], xy[:, 1])
                pg = shapely.Polygon(np.c_[e, n])
                dist = pg.distance(house)
                if dist < 5 and (best is None or dist < best[0]):
                    best = (dist, r["id"], [[round(float(a), 2), round(float(b), 2)] for a, b in zip(e, n)])
    if best:
        print(f"pool: Overture water {best[1]} ({best[0]:.1f} m from footprint): {best[2]}")
        return {"polygon": best[2], "source": f"overture water {best[1]}"}
    print("pool: not found")
    return None


def main():
    pl = pq.read_table(os.path.join(OV, "place.parquet"), columns=["id", "names", "basic_category", "geometry"])
    nm = pc.struct_field(pl["names"], "primary")
    hits = pl.filter(pc.equal(nm, "Stahl House")).to_pylist()
    if hits:
        g = shapely.from_wkb(hits[0]["geometry"])
        alon, alat = g.x, g.y
        print(f"anchor: Overture place {hits[0]['id']} '{hits[0]['names']['primary']}' "
              f"({hits[0]['basic_category']}) at {alat:.6f},{alon:.6f}")
    else:
        alon, alat = APPROX_LON, APPROX_LAT
        print("anchor: approximate coordinate")

    d = 0.0015
    b = pq.read_table(os.path.join(OV, "building.parquet"),
                      columns=["id", "names", "height", "num_floors", "class", "subtype", "geometry", "bbox"])
    bb = b["bbox"]
    m = pc.and_(pc.and_(pc.greater(pc.struct_field(bb, "xmax"), alon - d), pc.less(pc.struct_field(bb, "xmin"), alon + d)),
                pc.and_(pc.greater(pc.struct_field(bb, "ymax"), alat - d), pc.less(pc.struct_field(bb, "ymin"), alat + d)))
    near = b.filter(m).to_pylist()
    fa = Frame(alat, alon)
    pt = shapely.Point(0, 0)
    cands = []
    for r in near:
        g = shapely.from_wkb(r["geometry"])
        if g.geom_type == "MultiPolygon":
            g = max(g.geoms, key=lambda x: x.area)
        xy = np.asarray(g.exterior.coords)
        e, n = fa.en(xy[:, 0], xy[:, 1])
        pg = shapely.Polygon(np.c_[e, n])
        dist = pg.distance(pt)
        cands.append((dist, pg.area, r, pg))
    cands.sort(key=lambda c: c[0])
    print("buildings near anchor (distance m, area m2, id, class, height):")
    for dist, area, r, pg in cands[:12]:
        c = pg.centroid
        print(f"  {dist:6.1f}  {area:7.1f}  {r['id']}  {r['class']}  h={r['height']}  "
              f"centroid e={c.x:.1f} n={c.y:.1f} verts={len(pg.exterior.coords)-1}")
    good = [c for c in cands if c[0] < 40 and 120 <= c[1] <= 700]
    if not good:
        raise SystemExit("no plausible footprint found")
    dist, area, r, pg = good[0]
    c = pg.centroid
    lon0, lat0 = fa.lonlat(c.x, c.y)
    lon0, lat0 = float(lon0), float(lat0)
    fr = Frame(lat0, lon0)
    g = shapely.from_wkb(r["geometry"])
    if g.geom_type == "MultiPolygon":
        g = max(g.geoms, key=lambda x: x.area)
    xy = np.asarray(g.exterior.coords)
    e, n = fr.en(xy[:, 0], xy[:, 1])
    fp = [[round(float(a), 2), round(float(b_), 2)] for a, b_ in zip(e, n)]
    pool = find_pool(fr, lat0, lon0, shapely.Polygon(fp))
    out = {"lat": round(lat0, 7), "lon": round(lon0, 7), "buildingId": r["id"], "area": round(area, 1),
           "footprint": fp, "pool": pool, "anchorPlace": hits[0]["id"] if hits else None,
           "anchorOffset": [round(-c.x, 2), round(-c.y, 2)]}
    with open(os.path.join(CACHE, "origin.json"), "w") as f:
        json.dump(out, f, indent=1)
    print(f"chosen {r['id']} area {area:.0f} m2, centroid {lat0:.7f},{lon0:.7f}")
    print("footprint (e,n):", fp)


if __name__ == "__main__":
    main()
