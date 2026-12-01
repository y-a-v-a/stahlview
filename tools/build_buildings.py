#!/usr/bin/env python3
"""Generate data/buildings.bin (solid building volumes) plus the tower window
(kind 7) and beacon (kind 8) lights generated from exactly those volumes.

Volume sets (all inside the lights region, n <= north cutoff):
  (a) every building with height >= 20 m            -> gets window lights
  (b) mid-rise 12..20 m within MID_RADIUS of origin
  (c) every building within NEAR_RADIUS of origin (default height 4.5 m)
Height = Overture `height`, else num_floors * 3.5, else (c only) 4.5 m.
The Stahl House itself is excluded (it is in meta.house).

Overlapping duplicates (> 70 % of the smaller footprint) between different
buildings are resolved by keeping the more specific one (has parts > named >
explicit height > taller). Buildings with Overture building_parts are emitted
as their parts (own height, min_height -> base) instead of one outline.

Outputs:
  data/buildings.bin
  .cache/buildings_meta.json   (merged into meta.json by build_meta.py)
  .cache/building_volumes.npz  (volumes in local meters + window/beacon points,
                                read by build_lights.py)
"""
import json
import math
import os
import struct

import numpy as np
import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely

import dem
from build_lights import SEED, Ctx, bbox_mask, wkb
from common import CACHE, DATA

OV = os.path.join(CACHE, "overture")
TALL = 20.0
MID_MIN = 12.0
MID_RADIUS = 8000.0
NEAR_RADIUS = 2500.0
DEFAULT_H = 4.5
PART_DEFAULT_H = 6.0       # parts with neither height nor num_floors
DUP_OVERLAP = 0.70
SIMPLIFY = 0.5
MIN_AREA = 20.0
WINDOW_OFFSET = 0.3        # meters outward from the facade plane
CLAMP_RADIUS = 150.0      # foreground line-of-sight clamp radius (m)
WINDOW_MIN_TOP = 10.0      # volumes lower than this get no windows


def log(*a):
    print(*a, flush=True)


def to_en(fr, g):
    return shapely.transform(g, lambda c: np.c_[fr.en(c[:, 0], c[:, 1])])


def exterior_poly(g):
    """Largest polygon's exterior ring as a Polygon (holes dropped)."""
    if g is None or g.is_empty:
        return None
    if g.geom_type == "MultiPolygon":
        g = max(g.geoms, key=lambda x: x.area)
    if g.geom_type != "Polygon":
        return None
    return shapely.Polygon(g.exterior.coords)


def clean_ring(p):
    """Simplified, valid, CCW ring (n x 2, not closed) or None."""
    p = p.simplify(SIMPLIFY, preserve_topology=True)
    if not p.is_valid:
        p = shapely.make_valid(p)
        p = exterior_poly(p) if p.geom_type in ("Polygon", "MultiPolygon") else None
        if p is None:
            return None
    if p.area < MIN_AREA:
        return None
    p = shapely.geometry.polygon.orient(p, 1.0)
    xy = np.asarray(p.exterior.coords)[:-1]
    if len(xy) < 3:
        return None
    return xy


def main():
    ctx = Ctx()
    fr = ctx.fr
    origin = json.load(open(os.path.join(CACHE, "origin.json")))
    house_id = origin["buildingId"]

    t = pq.read_table(os.path.join(OV, "building.parquet"),
                      columns=["id", "names", "height", "num_floors", "is_underground", "has_parts",
                               "geometry", "bbox"])
    t = t.filter(bbox_mask(t, ctx))
    ids = t["id"].to_numpy(zero_copy_only=False)
    h = t["height"].to_numpy(zero_copy_only=False).astype(float)
    nf = t["num_floors"].to_numpy(zero_copy_only=False).astype(float)
    und = np.asarray(t["is_underground"].fill_null(False).to_numpy(zero_copy_only=False), bool)
    named = np.array([bool((x or {}).get("primary")) for x in t["names"].to_pylist()])
    names = [(x or {}).get("primary") for x in t["names"].to_pylist()]
    he = np.where(np.isfinite(h), h, nf * 3.5)
    he_known = np.isfinite(he)
    he = np.nan_to_num(he)
    # Height bleeding: a low building (few floors, absurd m/floor) glued to a tower often inherits
    # the tower's height from the height model (e.g. the 2-floor, "191 m" plaza wrapping US Bank
    # Tower). If such a building touches a building at least 0.6x as tall, use num_floors * 3.5.
    sus = np.where(np.isfinite(h) & np.isfinite(nf) & (nf > 0) & (h >= TALL) & (h / np.maximum(nf, 1) > 20))[0]
    if len(sus):
        allg = wkb(t["geometry"])
        tall_i = np.where(he >= TALL)[0]
        ttree = shapely.STRtree(allg[tall_i])
        for i in sus:
            for j in tall_i[ttree.query(shapely.buffer(allg[i], 0.00002), predicate="intersects")]:
                if j != i and he[j] >= 0.6 * h[i] and he[j] >= TALL and named[j]:
                    log(f"height bleeding: {ids[i][:12]} '{names[i]}' {h[i]:.0f} m / {nf[i]:.0f} floors "
                        f"touches '{names[j]}' {he[j]:.0f} m -> {nf[i]*3.5:.1f} m")
                    he[i] = nf[i] * 3.5
                    h[i] = he[i]
                    break
    bb = t["bbox"]
    cx = (pc.struct_field(bb, "xmin").to_numpy() + pc.struct_field(bb, "xmax").to_numpy()) / 2
    cy = (pc.struct_field(bb, "ymin").to_numpy() + pc.struct_field(bb, "ymax").to_numpy()) / 2
    ce, cn = fr.en(cx, cy)
    d = np.hypot(ce, cn)
    eMin, eMax, nMin, nMax = ctx.box
    inreg = (ce >= eMin) & (ce <= eMax) & (cn >= nMin) & (cn <= nMax) & ~und & (ids != house_id)
    set_a = inreg & (he >= TALL)
    set_b = inreg & (he >= MID_MIN) & (he < TALL) & (d < MID_RADIUS)
    set_c = inreg & (d < NEAR_RADIUS) & ~set_a & ~set_b
    sel = np.where(set_a | set_b | set_c)[0]
    he = np.where(set_c & ~he_known, DEFAULT_H, he)
    he = np.where(set_c & (he <= 0), DEFAULT_H, he)
    log(f"candidates: (a) tall {set_a.sum()}  (b) mid-rise {set_b.sum()}  (c) near {set_c.sum()}")

    geoms = wkb(t["geometry"].take(sel))
    polys = []
    for g in geoms:
        p = exterior_poly(g)
        polys.append(to_en(fr, p) if p is not None else None)
    ok = np.array([p is not None and p.area >= MIN_AREA for p in polys])
    sel = sel[ok]
    polys = [p for p, k in zip(polys, ok) if k]
    has_parts = np.asarray(t["has_parts"].fill_null(False).to_numpy(zero_copy_only=False), bool)

    # ---- dedupe overlapping duplicates between different buildings
    parr = np.array(polys, dtype=object)
    areas = shapely.area(parr)
    score = np.lexsort((he[sel], np.isfinite(h[sel]), named[sel], has_parts[sel]))[::-1]  # best first
    rank = np.empty(len(sel), int)
    rank[score] = np.arange(len(sel))
    tree = shapely.STRtree(parr)
    pi, pj = tree.query(parr, predicate="intersects")
    m = pi < pj
    pi, pj = pi[m], pj[m]
    inter = shapely.area(shapely.intersection(parr[pi], parr[pj]))
    frac = inter / np.minimum(areas[pi], areas[pj])
    dup = frac > DUP_OVERLAP
    drop = np.zeros(len(sel), bool)
    order = np.argsort(np.minimum(rank[pi[dup]], rank[pj[dup]]))
    for a, b in zip(pi[dup][order], pj[dup][order]):
        if drop[a] or drop[b]:
            continue
        loser = b if rank[a] < rank[b] else a
        drop[loser] = True
    log(f"duplicates dropped: {drop.sum()} (tall: {(drop & set_a[sel]).sum()})")
    for k in np.where(drop & set_a[sel])[0][:10]:
        log(f"   dropped {ids[sel[k]][:12]} '{names[sel[k]]}' h={he[sel[k]]:.0f}")
    keep = ~drop
    sel = sel[keep]
    polys = [p for p, k in zip(polys, keep) if k]

    # ---- parts
    pt = pq.read_table(os.path.join(OV, "building_part.parquet"))
    pbid = pt["building_id"].to_numpy(zero_copy_only=False)
    ph = pt["height"].to_numpy(zero_copy_only=False).astype(float)
    pmh = pt["min_height"].to_numpy(zero_copy_only=False).astype(float)
    pnf = pt["num_floors"].to_numpy(zero_copy_only=False).astype(float)
    pund = np.asarray(pt["is_underground"].fill_null(False).to_numpy(zero_copy_only=False), bool)
    pgeo = wkb(pt["geometry"])
    parts_of = {}
    for k in range(len(pbid)):
        parts_of.setdefault(pbid[k], []).append(k)

    vols = []   # dict(ring, top, base, bidx, win, nf)
    parts_stats = {"buildings_with_parts": 0, "parts_emitted": 0, "parts_dropped": 0,
                   "parts_default_height": 0, "parts_from_floors": 0}
    for k, bi in enumerate(sel):
        bid = ids[bi]
        win = bool(set_a[bi])
        plist = parts_of.get(bid, [])
        emitted = 0
        if plist:
            for q in plist:
                if pund[q]:
                    parts_stats["parts_dropped"] += 1
                    continue
                top = ph[q]
                if not np.isfinite(top):
                    if np.isfinite(pnf[q]) and pnf[q] > 0:
                        top = pnf[q] * 3.5
                        parts_stats["parts_from_floors"] += 1
                    else:
                        top = min(PART_DEFAULT_H, he[bi])
                        parts_stats["parts_default_height"] += 1
                base = pmh[q] if np.isfinite(pmh[q]) else 0.0
                if top - base < 1.0:
                    parts_stats["parts_dropped"] += 1
                    continue
                p = exterior_poly(pgeo[q])
                ring = clean_ring(to_en(fr, p)) if p is not None else None
                if ring is None:
                    parts_stats["parts_dropped"] += 1
                    continue
                vols.append({"ring": ring, "top": float(top), "base": float(base), "bidx": int(bi),
                             "win": win, "nf": pnf[q], "part": True})
                emitted += 1
            if emitted:
                parts_stats["buildings_with_parts"] += 1
                parts_stats["parts_emitted"] += emitted
        if not emitted:
            ring = clean_ring(polys[k])
            if ring is None:
                continue
            vols.append({"ring": ring, "top": float(he[bi]), "base": 0.0, "bidx": int(bi), "win": win,
                         "nf": nf[bi], "part": False})
    cat = {"a": 0, "b": 0, "c": 0}
    for v in vols:
        bi = v["bidx"]
        cat["a" if set_a[bi] else "b" if set_b[bi] else "c"] += 1
    log(f"volumes: {len(vols)}  by set {cat}  parts {parts_stats}")

    # ---- keep the immediate foreground below the house's line of sight. Overture heights of
    # hillside houses are measured from their lowest (downhill) ground; placed on the DEM at their
    # centroid, the neighbours right next to the Stahl House would rise above its floor level and
    # wall off the view (e.g. the house 28 m to the ESE: 12.3 m tall, ground 6 m lower). The real
    # house looks out unobstructed, so within CLAMP_RADIUS and in front of the house (n < +20 m)
    # volume tops are clamped to the house's ground elevation + 0.5 m (min 3 m).
    ground0 = float(dem.sample([ctx.lon0], [ctx.lat0], 15)[0])
    for v in vols:
        c = v["ring"].mean(0)
        if math.hypot(*c) < CLAMP_RADIUS and c[1] < 20:
            lon, lat = fr.lonlat(c[0], c[1])
            g = float(dem.sample([lon], [lat], 15)[0])
            mx = max(ground0 + 0.5 - g, 3.0)
            if v["top"] > mx:
                log(f"foreground clamp: {ids[v['bidx']][:12]} at e={c[0]:.0f} n={c[1]:.0f} ground {g:.1f}: "
                    f"top {v['top']:.1f} -> {mx:.1f} m")
                v["top"] = mx
                v["base"] = min(v["base"], mx - 1.0)

    # ---- quantize rings now (u16 over tight bounds) and repair what quantization broke, so the
    # rings in buildings.bin are simple + CCW and windows are generated on exactly those rings.
    allxy = np.concatenate([v["ring"] for v in vols])
    bnd = {"eMin": round(float(allxy[:, 0].min()) - 0.5, 3), "eMax": round(float(allxy[:, 0].max()) + 0.5, 3),
           "nMin": round(float(allxy[:, 1].min()) - 0.5, 3), "nMax": round(float(allxy[:, 1].max()) + 0.5, 3)}
    sx = (bnd["eMax"] - bnd["eMin"]) / 65535
    sy = (bnd["nMax"] - bnd["nMin"]) / 65535

    def quant(r):
        q = np.c_[np.round((r[:, 0] - bnd["eMin"]) / sx), np.round((r[:, 1] - bnd["nMin"]) / sy)]
        q = np.clip(q, 0, 65535)
        keep = np.any(q != np.roll(q, 1, axis=0), axis=1)     # drop consecutive duplicates
        q = q[keep]
        return q

    def deq(q):   # exactly the reader's formula (DATA_FORMAT), so validity is checked on what is read
        return np.c_[bnd["eMin"] + q[:, 0] / 65535 * (bnd["eMax"] - bnd["eMin"]),
                     bnd["nMin"] + q[:, 1] / 65535 * (bnd["nMax"] - bnd["nMin"])]

    nrep, ndrop, nhull = 0, 0, 0
    good = []
    for v in vols:
        r = v["ring"]
        ok = False
        for attempt in range(3):
            q = quant(r)
            if len(q) >= 3:
                p = shapely.Polygon(deq(q))
                if p.is_valid and p.area >= MIN_AREA and p.exterior.is_ccw:
                    ok = True
                    break
                if p.is_valid and p.area >= MIN_AREA:
                    r = deq(q)[::-1]
                    continue
            # repair: make valid, keep the largest polygon, simplify a bit more
            p = shapely.make_valid(shapely.Polygon(r))
            p = exterior_poly(p) if p.geom_type in ("Polygon", "MultiPolygon", "GeometryCollection") and not p.is_empty else None
            if p is None and attempt == 0:
                polys_ = [g for g in getattr(shapely.make_valid(shapely.Polygon(r)), "geoms", []) if g.geom_type == "Polygon"]
                p = max(polys_, key=lambda g: g.area) if polys_ else None
            if p is None:
                break
            p = shapely.geometry.polygon.orient(p.simplify(SIMPLIFY * (attempt + 2), preserve_topology=True), 1.0)
            r = np.asarray(p.exterior.coords)[:-1]
            nrep += 1
        if not ok:   # last resort: convex hull of the original ring
            hp = shapely.geometry.polygon.orient(shapely.Polygon(v["ring"]).convex_hull, 1.0)
            if hp.geom_type == "Polygon":
                q = quant(np.asarray(hp.exterior.coords)[:-1])
                p = shapely.Polygon(deq(q)) if len(q) >= 3 else None
                ok = p is not None and p.is_valid and p.area >= MIN_AREA and p.exterior.is_ccw
                nhull += ok
        if ok:
            v["ring"] = deq(q)
            v["q"] = q.astype("<u2")
            good.append(v)
        else:
            ndrop += 1
    vols = good
    log(f"quantization: {nrep} ring repairs, {nhull} convex-hull fallbacks, {ndrop} volumes dropped, {len(vols)} remain")

    # ---- windows (kind 7) and beacons (kind 8)
    rng = np.random.default_rng([SEED, 7])
    vpolys = np.array([shapely.Polygon(v["ring"]) for v in vols], dtype=object)
    vtop = np.array([v["top"] for v in vols])
    vbase = np.array([v["base"] for v in vols])
    vb = np.array([v["bidx"] for v in vols])
    vtree = shapely.STRtree(vpolys)
    occ_of, step_of = {}, {}
    WE, WN, WH, WV = [], [], [], []
    for vi, v in enumerate(vols):
        if not v["win"] or v["top"] < WINDOW_MIN_TOP:
            continue
        bi = v["bidx"]
        if bi not in occ_of:   # per-building occupancy and column step (consistent across parts)
            occ_of[bi] = rng.beta(2.0, 2.6)
            step_of[bi] = rng.uniform(6.0, 9.0)
        occ, step = occ_of[bi], step_of[bi]
        top, base = min(v["top"], 650.0), v["base"]
        fh = 4.0
        if np.isfinite(v["nf"]) and v["nf"] >= 3:
            fh = float(np.clip(top / v["nf"], 3.0, 5.5))
        f0 = math.ceil(base / fh)
        f1 = int((top - 1.5) // fh)
        if f1 < f0:
            continue
        ring = v["ring"]
        cxy = ring.mean(0)
        floor_step = 2 if math.hypot(*cxy) > 15000 else 1
        fz = np.arange(f0, f1 + 1, floor_step) * fh + fh * 0.55
        fz = fz[(fz > base) & (fz < top)]
        if not len(fz):
            continue
        nxt = np.roll(ring, -1, axis=0)
        for a, b in zip(ring, nxt):
            de, dn = b - a
            el = math.hypot(de, dn)
            if el < 3.0:
                continue
            nx, ny = dn / el, -de / el           # outward normal (CCW ring)
            me, mn = (a + b) / 2
            if nx * (0 - me) + ny * (0 - mn) <= 0:
                continue
            ncol = max(1, int(round(el / step)))
            f = (np.arange(ncol) + 0.5) / ncol
            ge = a[0] + f * de
            gn = a[1] + f * dn
            GE = np.repeat(ge[None, :], len(fz), 0).ravel()
            GN = np.repeat(gn[None, :], len(fz), 0).ravel()
            GZ = np.repeat(fz[:, None], ncol, 1).ravel()
            lit = rng.random(GE.size) < occ
            WE.append(GE[lit] + nx * WINDOW_OFFSET)
            WN.append(GN[lit] + ny * WINDOW_OFFSET)
            WH.append(GZ[lit])
            WV.append(np.full(lit.sum(), vi))
    WE = np.concatenate(WE); WN = np.concatenate(WN); WH = np.concatenate(WH); WV = np.concatenate(WV)
    # hide windows that sit inside another volume (adjacent taller part / attached building)
    probe = shapely.points(WE, WN)  # window position is already 0.2 m outside its facade
    pidx, vidx = vtree.query(probe, predicate="within")
    hidden = np.zeros(WE.size, bool)
    m = (vidx != WV[pidx]) & (WH[pidx] >= vbase[vidx]) & (WH[pidx] <= vtop[vidx] + 0.5)
    hidden[pidx[m]] = True
    log(f"windows: {WE.size} lit, {hidden.sum()} hidden inside adjacent volumes -> {(~hidden).sum()}")
    WE, WN, WH, WV = WE[~hidden], WN[~hidden], WH[~hidden], WV[~hidden]
    flags = np.zeros(len(vols), np.uint16)
    flags[np.unique(WV)] |= 1

    BE, BN, BH = [], [], []
    tall_b = sorted({v["bidx"] for v in vols if he[v["bidx"]] >= 100 and set_a[v["bidx"]]})
    for bi in tall_b:
        cand = [i for i in range(len(vols)) if vb[i] == bi]
        vi = max(cand, key=lambda i: (vtop[i], vpolys[i].area))
        p = vpolys[vi]
        c = p.centroid
        topz = vtop[vi] + 3.0
        if p.area > 2000:
            mrr = shapely.minimum_rotated_rectangle(p)
            rc = np.asarray(mrr.exterior.coords)[:4]
            ax = (rc[1] - rc[0]) if np.hypot(*(rc[1] - rc[0])) > np.hypot(*(rc[2] - rc[1])) else (rc[2] - rc[1])
            for sgn in (-0.3, 0.3):
                BE.append(c.x + ax[0] * sgn); BN.append(c.y + ax[1] * sgn); BH.append(topz)
        else:
            BE.append(c.x); BN.append(c.y); BH.append(topz)
    log(f"beacons: {len(BE)} on {len(tall_b)} buildings >= 100 m")

    # ---- write buildings.bin
    allxy = np.concatenate([v["ring"] for v in vols])
    buf = bytearray(struct.pack("<I", len(vols)))
    nverts = 0
    for vi, v in enumerate(vols):
        r = v["q"]
        top = int(np.clip(round(v["top"] * 10), 0, 65535))
        base = int(np.clip(round(v["base"] * 10), 0, 65535))
        buf += struct.pack("<HHHH", len(r), top, base, int(flags[vi]))
        buf += r.astype("<u2").tobytes()
        nverts += len(r)
    with open(os.path.join(DATA, "buildings.bin"), "wb") as f:
        f.write(buf)
    cat = {"a": 0, "b": 0, "c": 0}
    for v in vols:
        bi = v["bidx"]
        cat["a" if set_a[bi] else "b" if set_b[bi] else "c"] += 1
    log(f"buildings.bin by set {cat}")
    log(f"buildings.bin: {len(vols)} volumes, {nverts} vertices, {len(buf)} bytes, "
        f"{int(flags.sum())} with windows")
    meta = {"file": "buildings.bin", "count": len(vols), "vertices": nverts, "bounds": bnd,
            "countsBySet": {"tall_ge20m": cat["a"], "midrise_12_20m": cat["b"], "near_all": cat["c"]},
            "withWindows": int(flags.sum()), "parts": parts_stats,
            "radii": {"midrise": MID_RADIUS, "near": NEAR_RADIUS}}
    with open(os.path.join(CACHE, "buildings_meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
    off = np.r_[0, np.cumsum([len(v["ring"]) for v in vols])]
    np.savez_compressed(os.path.join(CACHE, "building_volumes.npz"),
                        xy=allxy, off=off, top=vtop, base=vbase, bidx=vb,
                        building_id=np.array([ids[v["bidx"]] for v in vols]),
                        we=WE, wn=WN, wh=WH * 10.0, be=np.array(BE), bn=np.array(BN), bh=np.array(BH) * 10.0)


if __name__ == "__main__":
    main()
