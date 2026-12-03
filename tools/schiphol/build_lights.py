#!/usr/bin/env python3
"""data/schiphol/lights.bin: every static light, 10 bytes each (format: ../DATA_FORMAT.md,
"Schiphol"). The region is drawn all around the tower, so nothing is cut off behind it.

  the land      as in Los Angeles: lamps sampled along the roads, shops, homes, the windows of
                tall buildings, beacons, signals (helpers shared with ../build_lights.py)
  the airfield  airfield.py: mapped and standard airfield lights, each with what the tower
                sees of its beam, its switching group and its phase
  the aprons    the mapped floodlight masts, and masts along the aprons that have none mapped
  around it     greenhouses under assimilation lighting, harbour and industry, sports pitches
"""
import json
import os
import time

import numpy as np
import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely
from scipy.spatial import cKDTree

import airfield as AF
from region import CACHE, DATA, HALF, OV, SEED, frame, la, log

_la = la("build_lights")   # the helpers of the Los Angeles pipeline
PLACE_SKIP, ROAD_RULES, SKIP_FLAGS = _la.PLACE_SKIP, _la.ROAD_RULES, _la.SKIP_FLAGS
lines_from_geoms, sample_lines, scatter_poly, signals = _la.lines_from_geoms, _la.sample_lines, _la.scatter_poly, _la.signals

KINDS = {
    0: "street_residential", 1: "street_tertiary", 2: "street_secondary", 3: "street_primary", 4: "street_trunk",
    5: "freeway_fixture", 6: "commercial", 7: "window_tower", 8: "beacon", 9: "signal", 10: "home", 11: "service",
    12: "runway_edge", 13: "taxiway_edge", 14: "apron_flood", 15: "port", 16: "sports",
    17: "taxiway_centre", 18: "taxiway_centre_yellow", 19: "runway_centre", 20: "approach", 21: "airfield_red",
    22: "threshold", 23: "runway_guard", 24: "papi", 25: "stand_sign", 26: "greenhouse", 27: "sequenced_flasher",
    28: "obstacle", 29: "stop_bar",
}
NK = len(KINDS)
D_NEAR, D_EXP, P_FLOOR, ARTERIAL_MIN_P = 6000.0, 1.1, 0.20, 0.6
HOME_BASE_NEAR, HOME_BASE_FAR, COMMERCIAL_BASE = 0.40, 0.12, 0.8
VOL = os.path.join(CACHE, "building_volumes.npz")


class Ctx:
    def __init__(self):
        self.fr = frame()
        self.box = (-HALF, HALF, -HALF, HALF)
        self.parts = []  # e, n, h, kind, gain, group, phase   (group < 0: no airfield bytes)

    def add(self, e, n, h, kind, name=None, gain=1.0, group=-1.0, phase=0.0):
        e = np.asarray(e, float).ravel()
        m = e.size
        col = lambda v: np.broadcast_to(np.asarray(v, float), (m,)).copy()
        self.parts.append(np.c_[e, np.asarray(n, float).ravel(), col(h), col(kind), col(gain), col(group), col(phase)])
        log(f"  + {m:8d}  {name or KINDS.get(kind, kind)}")


def wkb(col):
    return shapely.from_wkb(col.to_numpy(zero_copy_only=False))


def roads(ctx, rng):
    log("roads")
    t = pq.read_table(os.path.join(OV, "segment.parquet"),
                      columns=["id", "subtype", "class", "subclass", "road_flags", "level_rules", "connectors", "geometry", "bbox"])
    t = t.filter(pc.equal(t["subtype"], "road"))
    cls = np.array(t["class"].to_pylist(), dtype=object)
    sub = np.array(t["subclass"].to_pylist(), dtype=object)
    skip = np.zeros(len(cls), bool)
    for i, (f, lv) in enumerate(zip(t["road_flags"].to_pylist(), t["level_rules"].to_pylist())):
        if f and any(SKIP_FLAGS.intersection(x["values"] or []) for x in f):
            skip[i] = True
        if lv and any((r["value"] or 0) < 0 for r in lv):
            skip[i] = True
    rclass = cls.copy()
    rclass[(cls == "motorway") & (sub == "link")] = "motorway_link"
    rclass[(cls == "service") & (sub == "driveway")] = "driveway"
    L = lines_from_geoms(ctx.fr, wkb(t["geometry"]))
    for c, (kind, spacing, off, two, hdm, drop) in ROAD_RULES.items():
        sel = np.where((rclass == c) & ~skip)[0]
        if not len(sel):
            continue
        li, s, o = sample_lines(rng, L, sel, spacing / 2.0 if two else spacing)
        if drop > 0:
            k = rng.random(li.size) >= drop
            li, s, o = li[k], s[k], o[k]
        e, n, te, tn = L.at(li, s)
        offs = off * rng.uniform(0.85, 1.15, li.size) * np.where(o % 2 == 0, 1.0, -1.0)
        ctx.add(e + tn * offs, n - te * offs, hdm + rng.integers(-10, 11, li.size), kind,
                f"{KINDS[kind]} ({c}, {L.length[sel].sum() / 1000:.0f} km)")

    class Shim:  # signals() of the Los Angeles pipeline takes its context
        def add(self, e, n, h, kind):
            ctx.add(e, n, h, kind)
    signals(Shim(), rng, t, rclass, skip, L)


def places(ctx, rng):
    log("places")
    t = pq.read_table(os.path.join(OV, "place.parquet"), columns=["confidence", "basic_category", "operating_status", "geometry"])
    conf = t["confidence"].to_numpy(zero_copy_only=False)
    cat = np.array(t["basic_category"].to_pylist(), dtype=object)
    st = np.array(t["operating_status"].to_pylist(), dtype=object)
    keep = (np.nan_to_num(conf) >= 0.5) & (st != "permanently_closed") & ~np.isin(cat, list(PLACE_SKIP))
    g = wkb(t["geometry"].filter(keep))
    e, n = ctx.fr.en(shapely.get_x(g), shapely.get_y(g))
    r, a = rng.uniform(0, 4, e.size), rng.uniform(0, 2 * np.pi, e.size)
    ctx.add(e + r * np.cos(a), n + r * np.sin(a), rng.integers(25, 70, e.size), 6)


def homes_and_greenhouses(ctx, rng):
    log("buildings")
    t = pq.read_table(os.path.join(OV, "building.parquet"), columns=["height", "num_floors", "is_underground", "class", "geometry"])
    h = t["height"].to_numpy(zero_copy_only=False).astype(float)
    nf = t["num_floors"].to_numpy(zero_copy_only=False).astype(float)
    und = np.asarray(t["is_underground"].fill_null(False).to_numpy(zero_copy_only=False), bool)
    bcls = np.array([c or "" for c in t["class"].to_pylist()], dtype=object)
    he = np.nan_to_num(np.where(np.isfinite(h), h, nf * 3.4))
    geoms = wkb(t["geometry"])
    tid = shapely.get_type_id(geoms)
    for i in np.where(tid == 6)[0]:
        geoms[i] = max(geoms[i].geoms, key=lambda x: x.area)
    cen = shapely.centroid(geoms)
    ce, cn = ctx.fr.en(shapely.get_x(cen), shapely.get_y(cen))
    area = shapely.area(geoms) * ctx.fr.kx * ctx.fr.ky
    small = {"shed", "garage", "garages", "carport", "roof", "hut", "kiosk", "toilets", "storage_tank", "silo", "greenhouse",
             "transformer_tower", "parking", "houseboat", "static_caravan", "allotment_house", "bunker", "cabin", "shelter",
             "barn", "farm_auxiliary", "industrial", "warehouse", "hangar", "service"}
    hm = (he < 20.0) & ~und & (area >= 30.0) & ~np.isin(bcls, list(small))
    ctx.add(ce[hm] + rng.normal(0, 2.0, hm.sum()), cn[hm] + rng.normal(0, 2.0, hm.sum()), rng.integers(20, 60, hm.sum()), 10)
    # houseboats along the canals: one warm window each
    hb = bcls == "houseboat"
    ctx.add(ce[hb], cn[hb], 18, 10, "home (houseboats)")
    # Greenhouses. Roses, chrysanthemums and tomatoes grow under lamps through the winter night;
    # screens keep most of it in, and still a lit greenhouse is the brightest thing in the polder.
    # One in three of the large ones is lit tonight.
    gh = np.where((bcls == "greenhouse") & (area >= 2500))[0]
    lit = gh[rng.random(len(gh)) < 0.34]
    E, N = [], []
    for i in lit:
        e, n = scatter_poly(rng, ctx.fr, geoms[i], 900.0)
        E.append(e); N.append(n)
    if E:
        E, N = np.concatenate(E), np.concatenate(N)
        ctx.add(E, N, rng.integers(35, 55, E.size), 26, f"greenhouse ({len(lit)} of {len(gh)} lit)")


def land(ctx, rng):
    log("harbour, industry, sports")
    t = pq.read_table(os.path.join(OV, "land_use.parquet"), columns=["subtype", "class", "geometry"])
    cls = np.array(t["class"].to_pylist(), dtype=object)
    geoms = wkb(t["geometry"])
    area = shapely.area(geoms) * ctx.fr.kx * ctx.fr.ky
    ind = np.where(np.isin(cls, ["industrial", "works"]) & (area > 60000))[0]
    if len(ind):
        u = shapely.union_all(geoms[ind])
        E, N = scatter_poly(rng, ctx.fr, u, 6500.0)
        ctx.add(E, N, rng.integers(150, 320, E.size), 15, f"port ({len(ind)} industrial areas)")
    # football and hockey pitches under their floodlights: four to six masts each
    pit = np.where((cls == "pitch") & (area > 4500) & (area < 12000) & (shapely.get_type_id(geoms) == 3))[0]
    E, N = [], []
    for i in pit:
        gen = shapely.transform(geoms[i], lambda c: np.c_[ctx.fr.en(c[:, 0], c[:, 1])])
        ring = gen.exterior
        k = 6 if gen.area > 7500 else 4
        for f in (np.arange(k) + rng.uniform(0, 1)) / k:
            p = ring.interpolate(f, normalized=True)
            E.append(p.x); N.append(p.y)
    ctx.add(np.array(E), np.array(N), rng.integers(140, 180, len(E)), 16, f"sports ({len(pit)} pitches)", gain=0.3)
    st = np.where((cls == "stadium") & (area > 25000))[0]
    E, N = [], []
    for i in st:
        gen = shapely.transform(geoms[i], lambda c: np.c_[ctx.fr.en(c[:, 0], c[:, 1])])
        if gen.geom_type == "MultiPolygon":
            gen = max(gen.geoms, key=lambda x: x.area)
        for f in (np.arange(8) + rng.uniform(0, 1)) / 8:
            p = gen.exterior.interpolate(f, normalized=True)
            E.append(p.x); N.append(p.y)
    if E:
        ctx.add(np.array(E), np.array(N), rng.integers(330, 450, len(E)), 16, f"sports ({len(st)} stadiums)")


def field(ctx, rng):
    log("the airfield")
    A = AF.Airfield()
    T = A.L.table()
    for k in sorted(set(T[:, 3].astype(int))):
        m = T[:, 3] == k
        ctx.add(T[m, 0], T[m, 1], T[m, 2], k, None, T[m, 4], T[m, 5], T[m, 6])
    # Floodlight masts. Each carries a cluster of floodlights some 25 m up; aprons without mapped
    # masts get one every 90 m along their edge.
    masts = [A.masts]
    tree = cKDTree(A.masts)
    for a in A.aprons:
        p = shapely.Polygon(a["xy"]).buffer(0)
        if p.is_empty or p.area < 12000:
            continue
        ring = p.exterior if p.geom_type == "Polygon" else max(p.geoms, key=lambda x: x.area).exterior
        s = np.arange(45.0, ring.length, 90.0)
        q = np.array([[pt.x, pt.y] for pt in (ring.interpolate(v) for v in s)]).reshape(-1, 2)
        if len(q):
            d, _ = tree.query(q)
            masts.append(q[d > 110.0])
    gen = np.concatenate(masts[1:]) if len(masts) > 1 else np.zeros((0, 2))
    if len(gen):   # (not two generated masts on top of each other where aprons touch)
        keep = np.ones(len(gen), bool)
        for a, b in cKDTree(gen).query_pairs(60.0):
            if keep[a]:
                keep[b] = False
        gen = gen[keep]
    allm = np.concatenate([A.masts, gen])
    k = 3
    e = np.repeat(allm[:, 0], k) + rng.normal(0, 0.9, len(allm) * k)
    n = np.repeat(allm[:, 1], k) + rng.normal(0, 0.9, len(allm) * k)
    ctx.add(e, n, rng.integers(230, 290, e.size), 14, f"apron_flood ({len(A.masts)} mapped masts, {len(gen)} placed)",
            1.0, 0.92, rng.random(e.size))
    # a red light on top of each mast
    ctx.add(allm[:, 0], allm[:, 1], 300, 28, "obstacle (mast tops)", 0.6, 0.3, rng.random(len(allm)))


def tower_lights(ctx):
    log("windows, beacons, obstacle lights (build_buildings.py)")
    z = np.load(VOL)
    ctx.add(z["we"], z["wn"], z["wh"], 7)
    ctx.add(z["be"], z["bn"], z["bh"], 8)
    ctx.add(z["oe"], z["on"], z["oh"], 28, "obstacle (tall buildings)", 1.0, 0.3, 0.5)


def snap_out_of_volumes(T):
    """Shop and home points inside a building body are moved onto its nearest wall; shops inside
    the terminal are indoors and dropped. Returns the rows to keep."""
    z = np.load(VOL)
    xy, off = z["xy"], z["off"]
    polys = shapely.polygons([shapely.linearrings(xy[off[i]:off[i + 1]]) for i in range(len(off) - 1)])
    tree = shapely.STRtree(polys)
    cand = np.where(np.isin(T[:, 3], [6, 10]))[0]
    pi, vi = tree.query(shapely.points(T[cand, 0], T[cand, 1]), predicate="within")
    m = T[cand[pi], 2] / 10.0 <= z["top"][vi]
    pi, vi = pi[m], vi[m]
    pi, first = np.unique(pi, return_index=True)
    vi = vi[first]
    idx = cand[pi]
    keep = np.ones(len(T), bool)
    indoors = (z["flags"][vi] & 4 > 0) & (T[idx, 3] == 6)
    keep[idx[indoors]] = False
    rings = shapely.get_exterior_ring(polys[vi])
    p = shapely.points(T[idx, 0], T[idx, 1])
    q = shapely.line_interpolate_point(rings, shapely.line_locate_point(rings, p))
    qe, qn = shapely.get_x(q), shapely.get_y(q)
    de, dn = qe - T[idx, 0], qn - T[idx, 1]
    L = np.hypot(de, dn)
    L[L == 0] = 1.0
    T[idx, 0] = qe + de / L * 0.4
    T[idx, 1] = qn + dn / L * 0.4
    T[idx, 2] = np.minimum(T[idx, 2], np.maximum(z["top"][vi] * 10 - 5, 15))
    # Street lamps inside a body: a road through a building, or under it. On the top deck of a
    # car park they stand on the roof; anywhere else they are indoors.
    cand = np.where((T[:, 3] <= 5) | (T[:, 3] == 9) | (T[:, 3] == 11))[0]
    pi, vi = tree.query(shapely.points(T[cand, 0], T[cand, 1]), predicate="within")
    pi, first = np.unique(pi, return_index=True)
    vi = vi[first]
    deck = z["flags"][vi] & 16 > 0
    T[cand[pi[deck]], 2] = z["top"][vi[deck]] * 10 + 45
    low = z["top"][vi] < 3.0
    keep[cand[pi[~deck & ~low]]] = False
    log(f"snapped {idx.size} shop / home lights onto facades, dropped {int(indoors.sum())} shops inside the terminal, "
        f"{int((~deck & ~low).sum())} street lamps under roofs; {int(deck.sum())} lifted onto parking decks")
    return keep


def main():
    t0 = time.time()
    ctx = Ctx()
    roads(ctx, np.random.default_rng([SEED, 1]))
    places(ctx, np.random.default_rng([SEED, 2]))
    homes_and_greenhouses(ctx, np.random.default_rng([SEED, 3]))
    land(ctx, np.random.default_rng([SEED, 5]))
    field(ctx, np.random.default_rng([SEED, 4]))
    tower_lights(ctx)
    T = np.concatenate(ctx.parts)
    eMin, eMax, nMin, nMax = ctx.box
    T = T[(T[:, 0] >= eMin) & (T[:, 0] <= eMax) & (T[:, 1] >= nMin) & (T[:, 1] <= nMax) & (np.hypot(T[:, 0], T[:, 1]) > 25.0)]
    T = T[snap_out_of_volumes(T)]
    k = T[:, 3].astype(int)
    raw = np.bincount(k, minlength=NK)
    rng = np.random.default_rng(SEED)
    d = np.hypot(T[:, 0], T[:, 1])
    p = np.maximum(np.where(d < D_NEAR, 1.0, (D_NEAR / np.maximum(d, 1)) ** D_EXP), P_FLOOR)
    p = np.where(np.isin(k, [2, 3, 4, 9]), np.maximum(p, ARTERIAL_MIN_P), p)
    p = np.where((k >= 12) | np.isin(k, [7, 8]), 1.0, p)
    keep_p = p.copy()
    tt = np.clip((d - 4000.0) / 11000.0, 0, 1)
    keep_p[k == 10] *= np.exp(np.log(HOME_BASE_NEAR) * (1 - tt) + np.log(HOME_BASE_FAR) * tt)[k == 10]
    keep_p[k == 6] *= COMMERCIAL_BASE
    keep = rng.random(len(T)) < keep_p
    w = np.clip(np.round(16.0 / p * T[:, 4]), 1, 255)
    T, k, w = T[keep], k[keep], w[keep]
    perm = rng.permutation(len(T))
    T, k, w = T[perm], k[perm], w[perm]

    rec = np.zeros(len(T), dtype=[("xq", "<u2"), ("zq", "<u2"), ("h", "<u2"), ("kind", "u1"), ("w", "u1"), ("group", "u1"), ("phase", "u1")])
    rec["xq"] = np.clip(np.round((T[:, 0] - eMin) / (eMax - eMin) * 65535), 0, 65535)
    rec["zq"] = np.clip(np.round((T[:, 1] - nMin) / (nMax - nMin) * 65535), 0, 65535)
    rec["h"] = np.clip(np.round(T[:, 2]), 0, 65535)
    rec["kind"] = k
    rec["w"] = w
    af = T[:, 5] >= 0
    rec["group"] = np.where(af, 1 + np.round(np.clip(T[:, 5], 0, 1) * 254), 0)
    rec["phase"] = np.where(af, 1 + np.round(np.clip(T[:, 6], 0, 1) * 254), 0)
    rec.tofile(os.path.join(DATA, "lights.bin"))
    counts = np.bincount(k, minlength=NK)
    log("\nkind                        raw      kept")
    for i in range(NK):
        log(f"{i:2d} {KINDS[i]:22s} {raw[i]:8d} {counts[i]:8d}")
    log(f"total {raw.sum()} -> {len(T)}  ({len(T) * 10 / 1e6:.1f} MB)  {time.time() - t0:.0f}s")
    meta = {"file": "lights.bin", "count": int(len(T)), "stride": 10,
            "bounds": {"eMin": eMin, "eMax": eMax, "nMin": nMin, "nMax": nMax},
            "kinds": {str(i): KINDS[i] for i in range(NK)}, "countsByKind": {str(i): int(counts[i]) for i in range(NK)}}
    with open(os.path.join(CACHE, "lights_meta.json"), "w") as f:
        json.dump(meta, f, indent=1)


if __name__ == "__main__":
    main()
