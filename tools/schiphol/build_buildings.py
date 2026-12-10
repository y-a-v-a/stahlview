#!/usr/bin/env python3
"""data/schiphol/buildings.bin: the building volumes (format: ../DATA_FORMAT.md).

Two sources:
  near  the square of NEAR m around the tower: every 3DBAG part with its measured roof height
        (fetch_3dbag.py). From the tower every roof on the field is seen from above.
  far   beyond it, from Overture as in Los Angeles: every building of 20 m and more, and the
        12..20 m ones within MID_RADIUS.

flags (u16): bit0 has window lights (kind 7 points, far buildings only)
             bit1 lit facade: the renderer draws lit windows on its walls (near buildings)
             bit2 glazed: terminal and piers, glass from end to end
             bit3 glass roof (greenhouse)
             bit4 open decks (multi-storey car park)

Also writes .cache/schiphol/building_volumes.npz for build_lights.py: the volumes, window
points (kind 7), beacons (kind 8) and steady obstacle lights (kind 28).
"""
import json
import math
import os
import struct

import numpy as np
import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely

from fetch_3dbag import NEAR
from fetch_osm import load as load_osm
from region import CACHE, DATA, HALF, OV, SEED, frame, log

TALL, MID_MIN, MID_RADIUS = 20.0, 12.0, 9000.0
SIMPLIFY, MIN_AREA = 0.6, 14.0
MIN_TOP = 2.4
LIT_CLASSES = {"office", "hotel", "apartments", "commercial", "retail", "hospital", "university", "college", "school",
               "civic", "government", "public", "dormitory", "residential", "transportation", "train_station"}
DARK_CLASSES = {"industrial", "warehouse", "hangar", "roof", "shed", "garage", "garages", "service", "storage_tank", "silo",
                "transformer_tower", "carport", "bunker", "barn", "farm_auxiliary"}
F_WIN, F_LIT, F_GLAZED, F_GLASSROOF, F_DECKS = 1, 2, 4, 8, 16


def to_en(fr, g):
    return shapely.transform(g, lambda c: np.c_[fr.en(c[:, 0], c[:, 1])])


def exterior(g):
    if g is None or g.is_empty:
        return None
    if g.geom_type == "MultiPolygon":
        g = max(g.geoms, key=lambda x: x.area)
    return shapely.Polygon(g.exterior.coords) if g.geom_type == "Polygon" else None


def clean_ring(p):
    p = p.simplify(SIMPLIFY, preserve_topology=True)
    if not p.is_valid:
        p = exterior(shapely.make_valid(p))
        if p is None:
            return None
    if p.area < MIN_AREA:
        return None
    p = shapely.geometry.polygon.orient(p, 1.0)
    xy = np.asarray(p.exterior.coords)[:-1]
    return xy if len(xy) >= 3 else None


def main():
    fr = frame()
    rng = np.random.default_rng([SEED, 7])
    # ---- Overture buildings: classes and names for everything, volumes for the far set
    t = pq.read_table(os.path.join(OV, "building.parquet"),
                      columns=["id", "names", "height", "num_floors", "is_underground", "class", "geometry", "bbox"])
    bb = t["bbox"]
    cx = (pc.struct_field(bb, "xmin").to_numpy() + pc.struct_field(bb, "xmax").to_numpy()) / 2
    cy = (pc.struct_field(bb, "ymin").to_numpy() + pc.struct_field(bb, "ymax").to_numpy()) / 2
    ce, cn = fr.en(cx, cy)
    h = t["height"].to_numpy(zero_copy_only=False).astype(float)
    nf = t["num_floors"].to_numpy(zero_copy_only=False).astype(float)
    und = np.asarray(t["is_underground"].fill_null(False).to_numpy(zero_copy_only=False), bool)
    cls = np.array([c or "" for c in t["class"].to_pylist()], dtype=object)
    names = np.array([(x or {}).get("primary") or "" for x in t["names"].to_pylist()], dtype=object)
    he = np.nan_to_num(np.where(np.isfinite(h), h, nf * 3.4))
    d = np.hypot(ce, cn)
    in_near = (np.abs(ce) < NEAR) & (np.abs(cn) < NEAR)
    in_reg = (np.abs(ce) < HALF) & (np.abs(cn) < HALF) & ~und
    far_tall = in_reg & ~in_near & (he >= TALL)
    far_mid = in_reg & ~in_near & (he >= MID_MIN) & (he < TALL) & (d < MID_RADIUS)
    log(f"overture: {len(he)} buildings; far tall {far_tall.sum()}, far mid-rise {far_mid.sum()}")

    vols = []  # ring, top, base, flags, win (generate window points)
    sel = np.where(far_tall | far_mid)[0]
    geoms = shapely.from_wkb(t["geometry"].take(sel).to_numpy(zero_copy_only=False))
    for i, g in zip(sel, geoms):
        p = exterior(g)
        ring = clean_ring(to_en(fr, p)) if p is not None else None
        if ring is not None:
            vols.append({"ring": ring, "top": float(min(he[i], 400.0)), "base": 0.0, "flags": 0,
                         "win": bool(far_tall[i]) and cls[i] not in DARK_CLASSES, "nf": nf[i]})
    n_far = len(vols)

    # ---- near: 3DBAG parts, classed by the Overture building and the OSM terminal they stand in
    z = np.load(os.path.join(CACHE, "3dbag.npz"), allow_pickle=False)
    nsel = np.where(in_near & ~und)[0]
    og = shapely.from_wkb(t["geometry"].take(nsel).to_numpy(zero_copy_only=False))
    otree = shapely.STRtree(og)
    term = [shapely.Polygon(e["g"]) for e in load_osm()["elements"]
            if e["t"] == "w" and e["tags"].get("aeroway") == "terminal" and len(e["g"]) >= 4]
    ttree = shapely.STRtree(term)
    off = z["off"]
    n_low = 0
    stats = {"glazed": 0, "lit": 0, "decks": 0, "glassroof": 0}
    for k in range(len(off) - 1):
        top = float(z["top"][k])
        if not np.isfinite(top) or top < MIN_TOP:
            n_low += 1
            continue
        ll = shapely.Polygon(z["xy"][off[k]:off[k + 1]])
        ring = clean_ring(to_en(fr, ll))
        if ring is None:
            continue
        c = ll.representative_point()
        j = otree.query(c, predicate="within")
        oc = cls[nsel[j[0]]] if len(j) else ""
        on = names[nsel[j[0]]] if len(j) else ""
        area = shapely.Polygon(ring).area
        flags = 0
        if len(ttree.query(c, predicate="within")) or "pier" in on.lower() or "Terminal" in on or "Plaza" in on:
            flags |= F_GLAZED
            stats["glazed"] += 1
        elif bool(z["glass"][k]) or oc == "greenhouse":
            flags |= F_GLASSROOF
            stats["glassroof"] += 1
        elif oc == "parking":
            flags |= F_DECKS
            stats["decks"] += 1
        elif oc in LIT_CLASSES or (oc not in DARK_CLASSES and top >= 13.0 and area < 9000) or (oc in ("house", "") and top >= 5.0 and area < 600):
            flags |= F_LIT
            stats["lit"] += 1
        vols.append({"ring": ring, "top": min(top, 200.0), "base": 0.0, "flags": flags, "win": False, "nf": float("nan")})
    log(f"3dbag: {len(off) - 1} parts, {n_low} lower than {MIN_TOP} m dropped, {len(vols) - n_far} volumes; {stats}")

    # ---- quantize (u16 over tight bounds); what quantization breaks is dropped or hulled
    allxy = np.concatenate([v["ring"] for v in vols])
    bnd = {"eMin": round(float(allxy[:, 0].min()) - 0.5, 3), "eMax": round(float(allxy[:, 0].max()) + 0.5, 3),
           "nMin": round(float(allxy[:, 1].min()) - 0.5, 3), "nMax": round(float(allxy[:, 1].max()) + 0.5, 3)}

    def quant(r):
        q = np.c_[np.round((r[:, 0] - bnd["eMin"]) / (bnd["eMax"] - bnd["eMin"]) * 65535),
                  np.round((r[:, 1] - bnd["nMin"]) / (bnd["nMax"] - bnd["nMin"]) * 65535)]
        q = np.clip(q, 0, 65535)
        return q[np.any(q != np.roll(q, 1, axis=0), axis=1)]

    def deq(q):
        return np.c_[bnd["eMin"] + q[:, 0] / 65535 * (bnd["eMax"] - bnd["eMin"]),
                     bnd["nMin"] + q[:, 1] / 65535 * (bnd["nMax"] - bnd["nMin"])]

    good, nhull, ndrop = [], 0, 0
    for v in vols:
        q = quant(v["ring"])
        p = shapely.Polygon(deq(q)) if len(q) >= 3 else None
        if p is None or not p.is_valid or p.area < MIN_AREA:
            hp = shapely.geometry.polygon.orient(shapely.Polygon(v["ring"]).convex_hull, 1.0)
            q = quant(np.asarray(hp.exterior.coords)[:-1]) if hp.geom_type == "Polygon" else q[:0]
            p = shapely.Polygon(deq(q)) if len(q) >= 3 else None
            if p is None or not p.is_valid or p.area < MIN_AREA:
                ndrop += 1
                continue
            nhull += 1
        if not p.exterior.is_ccw:
            q = q[::-1]
        v["ring"], v["q"] = deq(q), q.astype("<u2")
        good.append(v)
    vols = good
    log(f"quantization: {nhull} convex-hull fallbacks, {ndrop} dropped, {len(vols)} volumes")

    # ---- window points (kind 7) on the far towers, on the facades that face the tower
    vpolys = np.array([shapely.Polygon(v["ring"]) for v in vols], dtype=object)
    vtop = np.array([v["top"] for v in vols])
    vtree = shapely.STRtree(vpolys)
    WE, WN, WH, WV = [], [], [], []
    for vi, v in enumerate(vols):
        if not v["win"] or v["top"] < 10:
            continue
        occ, step = rng.beta(2.0, 2.6), rng.uniform(6.0, 9.0)
        top = v["top"]
        fh = float(np.clip(top / v["nf"], 3.0, 5.5)) if np.isfinite(v["nf"]) and v["nf"] >= 3 else 3.6
        ring = v["ring"]
        far = math.hypot(*ring.mean(0)) > 12000
        fz = np.arange(1 if far else 0, int((top - 1.5) // fh) + 1, 2 if far else 1) * fh + fh * 0.55
        fz = fz[fz < top]
        if not len(fz):
            continue
        for a, b in zip(ring, np.roll(ring, -1, axis=0)):
            de, dn = b - a
            el = math.hypot(de, dn)
            if el < 3.0:
                continue
            nx, ny = dn / el, -de / el
            me, mn = (a + b) / 2
            if nx * -me + ny * -mn <= 0:
                continue
            ncol = max(1, int(round(el / step)))
            f = (np.arange(ncol) + 0.5) / ncol
            GE = np.repeat((a[0] + f * de)[None, :], len(fz), 0).ravel()
            GN = np.repeat((a[1] + f * dn)[None, :], len(fz), 0).ravel()
            GZ = np.repeat(fz[:, None], ncol, 1).ravel()
            lit = rng.random(GE.size) < occ
            WE.append(GE[lit] + nx * 0.3); WN.append(GN[lit] + ny * 0.3); WH.append(GZ[lit]); WV.append(np.full(lit.sum(), vi))
    WE, WN, WH, WV = (np.concatenate(x) if x else np.zeros(0) for x in (WE, WN, WH, WV))
    WV = WV.astype(int)
    pi, vj = vtree.query(shapely.points(WE, WN), predicate="within")
    hidden = np.zeros(WE.size, bool)
    hidden[pi[(vj != WV[pi]) & (WH[pi] <= vtop[vj] + 0.5)]] = True
    WE, WN, WH, WV = WE[~hidden], WN[~hidden], WH[~hidden], WV[~hidden]
    for vi in np.unique(WV):
        vols[vi]["flags"] |= F_WIN
    log(f"windows: {WE.size} points on {len(np.unique(WV))} far buildings ({hidden.sum()} hidden in neighbours)")

    # ---- aviation lights: flashing beacons on what is 100 m and taller, steady red obstacle
    # lights on what stands 38 m and taller within 7 km of the field
    BE, BN, BH, OE, ON, OH = [], [], [], [], [], []
    cen = np.array([v["ring"].mean(0) for v in vols])
    order = np.argsort(-vtop)
    taken = []
    for vi in order:
        if vtop[vi] < 38:
            break
        c = cen[vi]
        if any(math.hypot(c[0] - q[0], c[1] - q[1]) < 45 for q in taken):
            continue
        if vtop[vi] >= 100:
            BE.append(c[0]); BN.append(c[1]); BH.append(vtop[vi] + 3)
            taken.append(c)
        elif math.hypot(*c) < 7000:
            OE.append(c[0]); ON.append(c[1]); OH.append(vtop[vi] + 2)
            taken.append(c)
    log(f"beacons: {len(BE)}, obstacle lights: {len(OE)}")

    buf = bytearray(struct.pack("<I", len(vols)))
    nverts = 0
    for v in vols:
        r = v["q"]
        buf += struct.pack("<HHHH", len(r), int(np.clip(round(v["top"] * 10), 0, 65535)), int(round(v["base"] * 10)), v["flags"])
        buf += r.tobytes()
        nverts += len(r)
    with open(os.path.join(DATA, "buildings.bin"), "wb") as f:
        f.write(buf)
    fl = np.array([v["flags"] for v in vols])
    meta = {"file": "buildings.bin", "count": len(vols), "vertices": nverts, "bounds": bnd,
            "countsBySet": {"near_3dbag": int(len(vols) - n_far + 0), "far_overture": int(n_far)},
            "flags": {"windows": int((fl & F_WIN > 0).sum()), "litFacade": int((fl & F_LIT > 0).sum()),
                      "glazed": int((fl & F_GLAZED > 0).sum()), "glassRoof": int((fl & F_GLASSROOF > 0).sum()),
                      "openDecks": int((fl & F_DECKS > 0).sum())},
            "radii": {"near": NEAR, "midrise": MID_RADIUS}}
    with open(os.path.join(CACHE, "buildings_meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
    off2 = np.r_[0, np.cumsum([len(v["ring"]) for v in vols])]
    np.savez_compressed(os.path.join(CACHE, "building_volumes.npz"), xy=np.concatenate([v["ring"] for v in vols]), off=off2,
                        top=vtop, flags=fl, we=WE, wn=WN, wh=WH * 10.0, be=np.array(BE), bn=np.array(BN), bh=np.array(BH) * 10.0,
                        oe=np.array(OE), on=np.array(ON), oh=np.array(OH) * 10.0)
    log(f"buildings.bin: {len(vols)} volumes, {nverts} vertices, {len(buf) / 1e6:.2f} MB; {meta['flags']}")


if __name__ == "__main__":
    main()
