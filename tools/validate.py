#!/usr/bin/env python3
"""Validate data/ against DATA_FORMAT.md and print a few spot checks.

Also writes tools/.cache/preview_terrain_{near,mid,far}.png (hillshade-ish
grayscale, ocean tinted blue).
"""
import json
import math
import os
import struct

import numpy as np
from PIL import Image

from common import CACHE, DATA, Frame

ok = True


def check(cond, msg):
    global ok
    print(("OK   " if cond else "FAIL ") + msg)
    ok &= bool(cond)


def main():
    meta = json.load(open(os.path.join(DATA, "meta.json")))
    fr = Frame(meta["origin"]["lat"], meta["origin"]["lon"])
    L = meta["lights"]
    sz = os.path.getsize(os.path.join(DATA, L["file"]))
    check(sz == L["count"] * L["stride"], f"lights.bin size {sz} == {L['count']} * {L['stride']}")
    check(sum(L["countsByKind"].values()) == L["count"], "countsByKind sums to count")
    r = np.fromfile(os.path.join(DATA, L["file"]),
                    dtype=[("xq", "<u2"), ("zq", "<u2"), ("h", "<u2"), ("kind", "u1"), ("w", "u1")])
    bc = np.bincount(r["kind"], minlength=17)
    check(all(bc[int(k)] == v for k, v in L["countsByKind"].items()), "countsByKind matches file")
    check(r["kind"].max() <= 16, "kinds in 0..16")
    check(r["w"].min() >= 16, f"weights >= 16 (min {r['w'].min()}, max {r['w'].max()})")
    b = L["bounds"]
    e = b["eMin"] + r["xq"] / 65535 * (b["eMax"] - b["eMin"])
    n = b["nMin"] + r["zq"] / 65535 * (b["nMax"] - b["nMin"])
    # shuffle check: kind mix in first 10% vs all
    k10 = np.bincount(r["kind"][: len(r) // 10], minlength=17) / (len(r) // 10)
    check(np.abs(k10 - bc / len(r)).max() < 0.01, "prefix is a uniform subsample (kind mix of first 10%)")
    # ocean check against mid terrain
    T = meta["terrain"]["mid"]
    tm = np.fromfile(os.path.join(DATA, T["file"]), "<u2").reshape(T["height"], T["width"]) / 20.0 - 200
    i = np.clip(((e - T["eMin"]) / (T["eMax"] - T["eMin"]) * T["width"]).astype(int), 0, T["width"] - 1)
    j = np.clip(((T["nMax"] - n) / (T["nMax"] - T["nMin"]) * T["height"]).astype(int), 0, T["height"] - 1)
    wet = tm[j, i] < -5
    print(f"     lights over terrain < -5 m (60 m grid; piers/breakwaters/harbour): {wet.sum()} "
          f"({100*wet.mean():.2f}%) kinds {np.bincount(r['kind'][wet], minlength=17).tolist()}")
    check(wet.mean() < 0.005, "essentially no lights in the ocean")

    P = meta["paths"]
    raw = open(os.path.join(DATA, P["file"]), "rb").read()
    cnt = struct.unpack_from("<I", raw, 0)[0]
    off, pts, minn = 4, 0, 1e9
    for _ in range(cnt):
        c, fl, k = struct.unpack_from("<BBH", raw, off)
        assert c <= 3 and fl <= 1 and k >= 2
        off += 4 + 4 * k
        pts += k
    check(off == len(raw), f"paths.bin parses exactly ({len(raw)} bytes)")
    check(cnt == P["count"] and pts == P["points"], f"paths count {cnt} / points {pts} match meta")

    for name in ("near", "mid", "far"):
        T = meta["terrain"][name]
        p = os.path.join(DATA, T["file"])
        check(os.path.getsize(p) == T["width"] * T["height"] * 2, f"terrain_{name} size {T['width']}x{T['height']}")
        a = np.fromfile(p, "<u2").reshape(T["height"], T["width"]) / 20.0 - 200
        gy, gx = np.gradient(a)
        shade = np.clip(128 + (gx - gy) * (4 if name == "far" else 8), 0, 255)
        rgb = np.stack([shade, shade, shade], -1)
        rgb[a <= 0] = (20, 40, 90)
        Image.fromarray(rgb.astype(np.uint8)).save(os.path.join(CACHE, f"preview_terrain_{name}.png"))
        if name == "near":
            c = a[T["height"] // 2 - 1:T["height"] // 2 + 1, T["width"] // 2 - 1:T["width"] // 2 + 1].mean()
            print(f"     near terrain at origin ~{c:.1f} m (meta groundElevation {meta['origin']['groundElevation']})")

    # buildings.bin
    from preview import load_buildings
    import shapely
    B = meta["buildings"]
    vols = load_buildings(meta)
    check(len(vols) == B["count"] and sum(len(v[0]) for v in vols) == B["vertices"],
          f"buildings.bin parses exactly: {len(vols)} volumes, {B['vertices']} vertices, "
          f"{os.path.getsize(os.path.join(DATA, B['file']))} bytes")
    polys = [shapely.Polygon(v[0]) for v in vols]
    bad = sum(1 for p, v in zip(polys, vols) if len(v[0]) < 3 or not p.is_valid or not p.exterior.is_ccw or p.area < 19.5)
    for p, v in zip(polys, vols):
        if len(v[0]) < 3 or not p.is_valid or not p.exterior.is_ccw or p.area < 19.5:
            print("     bad ring:", len(v[0]), p.is_valid, shapely.is_valid_reason(p), p.exterior.is_ccw, round(p.area, 1), v[1:])
    check(bad == 0, f"rings simple, CCW, >= 3 vertices, area >= 20 m2 (bad: {bad})")
    check(all(v[1] > v[2] for v in vols), "top > base for all volumes")
    check(sum(v[3] & 1 for v in vols) == B["withWindows"], f"flags bit0 count == withWindows ({B['withWindows']})")
    # every window light sits on a flagged volume's facade, between base and top
    tree = shapely.STRtree(polys)
    w7 = np.where(r["kind"] == 7)[0]
    pts = shapely.points(e[w7], n[w7])
    pi, vi = tree.query(pts, predicate="dwithin", distance=1.2)
    fl = np.array([vols[j][3] & 1 for j in vi], bool)
    hz = r["h"][w7][pi] / 10.0
    zr = np.array([vols[j][2] - 0.1 for j in vi]), np.array([vols[j][1] + 0.1 for j in vi])
    good = fl & (hz >= zr[0]) & (hz <= zr[1])
    onf = np.zeros(len(w7), bool)
    onf[pi[good]] = True
    check(onf.mean() > 0.99, f"window lights within 1.2 m of a flagged volume, between its base and top: "
          f"{100*onf.mean():.2f}%")
    tops = {}
    for nm, lat, lon, lo, hi in (("U.S. Bank Tower", 34.0511, -118.2543, 300, 320),
                                ("Wilshire Grand", 34.0500, -118.2604, 240, 340),
                                ("Century Plaza Tower I", 34.05945, -118.41387, 165, 185),
                                ("Capitol Records", 34.1032, -118.3267, 40, 55)):
        ee, nn = fr.en(lon, lat)
        hit = [v[1] for p, v in zip(polys, vols) if p.distance(shapely.Point(ee, nn)) < 25]
        check(hit and lo <= max(hit) <= hi, f"{nm}: tallest volume within 25 m = {max(hit) if hit else None} m")

    # spot checks
    def around(lat, lon, rad, kinds):
        ee, nn = fr.en(lon, lat)
        s = (np.hypot(e - ee, n - nn) < rad) & np.isin(r["kind"], kinds)
        return s, float(ee), float(nn)

    s, ee, nn = around(34.0511, -118.2543, 45, [7])
    check(s.sum() > 50 and r["h"][s].max() > 2800,
          f"US Bank Tower (e={ee:.0f}, n={nn:.0f}): {s.sum()} window lights, max h {r['h'][s].max()} dm")
    s, ee, nn = around(33.9425, -118.408, 2500, [12, 13, 14])
    check(s.sum() > 2000, f"LAX airfield lights within 2.5 km: {s.sum()}")
    for nm, lat, lon in (("Wilshire Blvd @ Fairfax", 34.0629, -118.3614), ("La Cienega @ Pico", 34.0549, -118.3760)):
        s, ee, nn = around(lat, lon, 150, [2, 3, 4])
        check(s.sum() >= 8, f"{nm}: {s.sum()} arterial lights within 150 m")
    hp = meta["house"]["footprint"]
    print(f"     house footprint {len(hp)-1} vertices, origin {meta['origin']}")
    print("ALL OK" if ok else "SOME CHECKS FAILED")


if __name__ == "__main__":
    main()
