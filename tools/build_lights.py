#!/usr/bin/env python3
"""Generate data/lights.bin (8-byte records, see DATA_FORMAT.md).

Sources (all from tools/.cache/overture/*.parquet, see fetch_overture.py):
  roads      -> kinds 0,1,2,3,4,5,11 (sampled along segments) and 9 (signals)
  places     -> kind 6
  buildings  -> kinds 10 (homes), 7 (tower windows), 8 (beacons)
  infra      -> kinds 12,13,14 (runway/taxiway/apron)
  land_use   -> kinds 15 (port/refinery), 16 (stadiums)

Writes tools/.cache/lights_meta.json (merged into meta.json by build_meta.py).
"""
import json
import math
import os
import time

import numpy as np
import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely
from scipy.spatial import cKDTree

import dem
from common import (CACHE, DATA, LAT_MAX, LAT_MIN, LON_MAX, LON_MIN, NORTH_CUTOFF_M, Frame,
                    load_origin)

OV = os.path.join(CACHE, "overture")
SEED = 22  # Case Study House #22

KINDS = {
    0: "street_residential", 1: "street_tertiary", 2: "street_secondary", 3: "street_primary",
    4: "street_trunk", 5: "freeway_fixture", 6: "commercial", 7: "window_tower", 8: "beacon",
    9: "signal", 10: "home", 11: "service", 12: "runway", 13: "taxiway", 14: "apron", 15: "port",
    16: "sports",
}

# ---- decimation parameters (tuned to land at ~0.7-1.1M lights) ----
D_NEAR = 6000.0          # full density inside this radius
D_EXP = 1.1
P_FLOOR = 0.20           # floor of the distance keep-probability
ARTERIAL_MIN_P = 0.6     # kinds 2,3,4,9
HOME_BASE_NEAR = 0.40    # home base rate within 4 km
HOME_BASE_FAR = 0.12     # home base rate beyond 15 km
COMMERCIAL_BASE = 0.8

# ---- road sampling: class -> (kind, spacing m, lateral offset m, two_sided, h dm, dropout) ----
ROAD_RULES = {
    "residential": (0, 55.0, 5.0, False, 85, 0.0),
    "unclassified": (0, 55.0, 5.0, False, 85, 0.0),
    "living_street": (0, 55.0, 5.0, False, 85, 0.0),
    "tertiary": (1, 40.0, 6.0, False, 95, 0.0),
    "secondary": (2, 32.0, 9.0, True, 105, 0.0),
    "primary": (3, 26.0, 9.5, True, 110, 0.0),
    "trunk": (4, 26.0, 10.0, True, 120, 0.0),
    "service": (11, 45.0, 3.0, False, 60, 0.5),
    "motorway_link": (5, 60.0, 7.0, False, 130, 0.0),
}
SKIP_FLAGS = {"is_tunnel", "is_under_construction", "is_abandoned", "is_indoor", "is_covered"}

PLACE_SKIP = {
    "beach", "park", "historic_site", "hiking_trail", "mountain", "cemetery", "nature_reserve",
    "natural_feature", "river", "lake", "trail", "landmark_and_historical_building", "dog_park",
    "playground", "garden", "scenic_viewpoint", "campground", "golf_course", "forest",
}


def log(*a):
    print(*a, flush=True)


class Ctx:
    def __init__(self):
        self.lat0, self.lon0 = load_origin()
        self.fr = Frame(self.lat0, self.lon0)
        e0, n0 = self.fr.en(LON_MIN, LAT_MIN)
        e1, n1 = self.fr.en(LON_MAX, LAT_MAX)
        self.box = (float(e0), float(e1), float(n0), float(min(n1, NORTH_CUTOFF_M)))
        self.parts = []  # (e, n, h, kind)

    def add(self, e, n, h, kind, name=None):
        e = np.asarray(e, dtype=np.float64).ravel()
        n = np.asarray(n, dtype=np.float64).ravel()
        h = np.broadcast_to(np.asarray(h, dtype=np.float64), e.shape).copy()
        k = np.full(e.shape, kind, dtype=np.uint8) if np.isscalar(kind) else np.asarray(kind, np.uint8)
        self.parts.append((e, n, h, k))
        log(f"  + {len(e):8d}  {name or KINDS.get(kind, kind)}")


def wkb(col):
    return shapely.from_wkb(col.to_numpy(zero_copy_only=False))


def bbox_mask(t, ctx, margin=0.0):
    """Row mask for features whose bbox intersects the (north-cut) region."""
    bb = t["bbox"]
    lonA, latA = ctx.fr.lonlat(ctx.box[0], ctx.box[2])
    lonB, latB = ctx.fr.lonlat(ctx.box[1], ctx.box[3])
    return pc.and_(
        pc.and_(pc.less_equal(pc.struct_field(bb, "xmin"), float(lonB) + margin),
                pc.greater_equal(pc.struct_field(bb, "xmax"), float(lonA) - margin)),
        pc.and_(pc.less_equal(pc.struct_field(bb, "ymin"), float(latB) + margin),
                pc.greater_equal(pc.struct_field(bb, "ymax"), float(latA) - margin)))


# ------------------------------------------------------------------------------------------
# Polyline sampling (vectorized over many lines)
# ------------------------------------------------------------------------------------------
class Lines:
    """A set of polylines in e/n with a global cumulative-length index."""

    def __init__(self, e, n, idx):
        # e, n: vertex coords; idx: line index per vertex (sorted, contiguous)
        self.e, self.n, self.idx = e, n, idx
        nl = int(idx.max()) + 1 if len(idx) else 0
        self.nl = nl
        same = np.r_[False, idx[1:] == idx[:-1]]
        dl = np.zeros(len(e))
        dl[1:] = np.hypot(np.diff(e), np.diff(n))
        dl[~same] = 0.0
        self.length = np.bincount(idx, weights=dl, minlength=nl)
        # global cumulative with a gap of 1 m between lines so ranges are disjoint
        gap = np.zeros(len(e))
        gap[~same] = 1.0
        gap[0] = 0.0
        self.G = np.cumsum(dl + gap)
        first = np.searchsorted(idx, np.arange(nl))
        self.start = self.G[np.minimum(first, len(e) - 1)] if len(e) else np.zeros(0)

    def at(self, li, s):
        """Positions and unit tangents at distance s along line li."""
        S = self.start[li] + s
        j = np.searchsorted(self.G, S, side="right") - 1
        j = np.clip(j, 0, len(self.G) - 2)
        # ensure j and j+1 belong to the same line
        bad = self.idx[np.minimum(j + 1, len(self.idx) - 1)] != li
        j[bad] -= 1
        seg = self.G[j + 1] - self.G[j]
        f = np.where(seg > 0, (S - self.G[j]) / np.where(seg > 0, seg, 1), 0.0)
        f = np.clip(f, 0, 1)
        de = self.e[j + 1] - self.e[j]
        dn = self.n[j + 1] - self.n[j]
        L = np.hypot(de, dn)
        L[L == 0] = 1.0
        return self.e[j] + f * de, self.n[j] + f * dn, de / L, dn / L


def lines_from_geoms(fr, geoms):
    xy, gi = shapely.get_coordinates(geoms, return_index=True)
    e, n = fr.en(xy[:, 0], xy[:, 1])
    return Lines(e, n, gi)


def sample_lines(rng, L, lines_sel, spacing, jitter=0.3):
    """Jittered sample distances along the selected lines. Returns (line idx, s, ordinal)."""
    lens = L.length[lines_sel]
    nmax = np.ceil(lens / (spacing * (1 - jitter))).astype(np.int64) + 1
    li = np.repeat(lines_sel, nmax)
    steps = spacing * (1 + rng.uniform(-jitter, jitter, li.size))
    grp_start = np.r_[0, np.cumsum(nmax)[:-1]]
    first = np.zeros(li.size, bool)
    first[grp_start] = True
    steps[first] = rng.uniform(0, spacing, first.sum())
    cs = np.cumsum(steps)
    base = np.repeat(cs[grp_start] - steps[grp_start], nmax)
    s = cs - base
    ordinal = np.arange(li.size) - np.repeat(grp_start, nmax)
    keep = s < np.repeat(lens, nmax)
    return li[keep], s[keep], ordinal[keep]


# ------------------------------------------------------------------------------------------
def roads(ctx, rng):
    log("roads")
    t = pq.read_table(os.path.join(OV, "segment.parquet"),
                      columns=["id", "subtype", "class", "subclass", "road_flags", "level_rules",
                               "connectors", "geometry", "bbox"])
    t = t.filter(pc.and_(pc.equal(t["subtype"], "road"), bbox_mask(t, ctx)))
    cls = np.array(t["class"].to_pylist(), dtype=object)
    sub = np.array(t["subclass"].to_pylist(), dtype=object)
    flags = t["road_flags"].to_pylist()
    levels = t["level_rules"].to_pylist()
    skip = np.zeros(len(cls), bool)
    for i, (f, lv) in enumerate(zip(flags, levels)):
        if f:
            for x in f:
                if SKIP_FLAGS.intersection(x["values"] or []):
                    skip[i] = True
        if lv:
            if any((r["value"] or 0) < 0 for r in lv):
                skip[i] = True
    log(f"  segments in region: {len(cls)}, skipped (tunnel/covered/underground/...): {skip.sum()}")
    rclass = cls.copy()
    rclass[(cls == "motorway") & (sub == "link")] = "motorway_link"
    rclass[(cls == "service") & (sub == "driveway")] = "driveway"
    geoms = wkb(t["geometry"])
    L = lines_from_geoms(ctx.fr, geoms)

    for c, (kind, spacing, off, two, hdm, drop) in ROAD_RULES.items():
        sel = np.where((rclass == c) & ~skip)[0]
        if not len(sel):
            continue
        if two:
            li, s, o = sample_lines(rng, L, sel, spacing / 2.0)  # alternate sides -> staggered
        else:
            li, s, o = sample_lines(rng, L, sel, spacing)
        if drop > 0:
            k = rng.random(li.size) >= drop
            li, s, o = li[k], s[k], o[k]
        e, n, te, tn = L.at(li, s)
        side = np.where(o % 2 == 0, 1.0, -1.0)
        offs = off * rng.uniform(0.85, 1.15, li.size) * side
        e = e + tn * offs           # normal = (tn, -te)
        n = n - te * offs
        h = hdm + rng.integers(-10, 11, li.size)
        ctx.add(e, n, h, kind, f"{KINDS[kind]} ({c}, {L.length[sel].sum()/1000:.0f} km)")

    signals(ctx, rng, t, rclass, skip, L)


def signals(ctx, rng, t, rclass, skip, L):
    major = {"secondary", "primary", "trunk"}
    conn = t["connectors"].to_pylist()
    pos = {}
    segs_at = {}
    for i in np.where(np.isin(rclass, list(major)) & ~skip)[0]:
        cl = conn[i]
        if not cl:
            continue
        for c in cl:
            cid = c["connector_id"]
            segs_at.setdefault(cid, []).append(i)
            if cid not in pos:
                pos[cid] = (i, float(c["at"] or 0.0))
    ids = [c for c, v in segs_at.items() if len(v) >= 3]
    if not ids:
        return
    li = np.array([pos[c][0] for c in ids])
    s = np.array([pos[c][1] for c in ids]) * L.length[li] * 0.99999
    e, n, _, _ = L.at(li, s)
    # cluster nodes within ~35 m (single linkage) -> one signal cluster per intersection
    tree = cKDTree(np.c_[e, n])
    pairs = tree.query_pairs(35.0, output_type="ndarray")
    parent = np.arange(len(e))

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    for a, b in pairs:
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[ra] = rb
    roots = np.array([find(a) for a in range(len(e))])
    u, inv = np.unique(roots, return_inverse=True)
    ce = np.bincount(inv, weights=e) / np.bincount(inv)
    cn = np.bincount(inv, weights=n) / np.bincount(inv)
    ang = rng.uniform(0, 2 * np.pi, len(u))
    d = rng.uniform(2.5, 4.5, len(u))
    E = np.r_[ce + np.cos(ang) * d, ce - np.cos(ang) * d]
    N = np.r_[cn + np.sin(ang) * d, cn - np.sin(ang) * d]
    h = 60 + rng.integers(-5, 6, E.size)
    log(f"  signal nodes: {len(e)} -> intersections: {len(u)}")
    ctx.add(E, N, h, 9)


# ------------------------------------------------------------------------------------------
def places(ctx, rng):
    log("places")
    t = pq.read_table(os.path.join(OV, "place.parquet"),
                      columns=["confidence", "basic_category", "operating_status", "geometry", "bbox"])
    t = t.filter(bbox_mask(t, ctx))
    conf = t["confidence"].to_numpy(zero_copy_only=False)
    cat = np.array(t["basic_category"].to_pylist(), dtype=object)
    st = np.array(t["operating_status"].to_pylist(), dtype=object)
    keep = (np.nan_to_num(conf) >= 0.5) & (st != "permanently_closed") & ~np.isin(cat, list(PLACE_SKIP))
    g = wkb(t["geometry"].filter(keep))
    e, n = ctx.fr.en(shapely.get_x(g), shapely.get_y(g))
    r = rng.uniform(0, 4, e.size)
    a = rng.uniform(0, 2 * np.pi, e.size)
    e = e + r * np.cos(a)
    n = n + r * np.sin(a)
    h = rng.integers(25, 70, e.size)
    ctx.add(e, n, h, 6)


# ------------------------------------------------------------------------------------------
def buildings(ctx, rng):
    log("buildings")
    t = pq.read_table(os.path.join(OV, "building.parquet"),
                      columns=["id", "names", "height", "min_height", "num_floors", "is_underground",
                               "class", "geometry", "bbox"])
    t = t.filter(bbox_mask(t, ctx))
    house_id = json.load(open(os.path.join(CACHE, "origin.json")))["buildingId"]
    ids = t["id"].to_numpy(zero_copy_only=False)
    h = t["height"].to_numpy(zero_copy_only=False).astype(float)
    mh = t["min_height"].to_numpy(zero_copy_only=False).astype(float)
    nf = t["num_floors"].to_numpy(zero_copy_only=False).astype(float)
    und = np.asarray(t["is_underground"].fill_null(False).to_numpy(zero_copy_only=False), bool)
    bcls = np.array(t["class"].to_pylist(), dtype=object)
    he = np.where(np.isfinite(h), h, nf * 3.5)
    he = np.nan_to_num(he)
    geoms = wkb(t["geometry"])
    # largest polygon of multipolygons
    tid = shapely.get_type_id(geoms)
    for i in np.where(tid == 6)[0]:
        geoms[i] = max(geoms[i].geoms, key=lambda x: x.area)
    cen = shapely.centroid(geoms)
    ce, cn = ctx.fr.en(shapely.get_x(cen), shapely.get_y(cen))
    area = shapely.area(geoms) * ctx.fr.kx * ctx.fr.ky
    tall = he >= 20.0
    log(f"  buildings in region: {len(ids)}, tall (>=20 m): {tall.sum()}, >=100 m: {(he >= 100).sum()}")

    # --- homes: all non-tall above-ground buildings except sheds / tiny structures
    small_cls = {"shed", "garage", "garages", "carport", "roof", "hut", "kiosk", "toilets",
                 "storage_tank", "silo", "greenhouse", "transformer_tower", "parking"}
    hm = (~tall) & (~und) & (area >= 30.0) & ~np.isin(bcls, list(small_cls)) & (ids != house_id)
    E = ce[hm] + rng.normal(0, 2.0, hm.sum())
    N = cn[hm] + rng.normal(0, 2.0, hm.sum())
    hh = rng.integers(20, 60, hm.sum())
    ctx.add(E, N, hh, 10)

    # --- tower windows (kind 7) and beacons (kind 8)
    WE, WN, WH = [], [], []
    BE, BN, BH = [], [], []
    for i in np.where(tall & ~und)[0]:
        g = shapely.orient_polygons(geoms[i]) if hasattr(shapely, "orient_polygons") else shapely.geometry.polygon.orient(geoms[i])
        xy = np.asarray(g.exterior.coords)
        pe, pn = ctx.fr.en(xy[:, 0], xy[:, 1])
        if shapely.Polygon(np.c_[pe, pn]).area <= 0:
            continue
        height = min(float(he[i]), 650.0)
        base = float(mh[i]) if np.isfinite(mh[i]) and mh[i] < height - 8 else 0.0
        fh = 4.0
        if np.isfinite(nf[i]) and nf[i] >= 3:
            fh = float(np.clip((height - base) / nf[i], 3.0, 5.5))
        nfl = int((height - base - 1.5) // fh)
        if nfl < 1:
            continue
        d = math.hypot(ce[i], cn[i])
        floor_step = 2 if d > 15000 else 1
        occ = rng.beta(2.0, 2.6)  # mean ~0.43, wide spread: some towers dark, some glowing
        step = rng.uniform(6.0, 9.0)
        fl = np.arange(0, nfl, floor_step)
        fz = base + fl * fh + fh * 0.55
        for k in range(len(pe) - 1):
            de, dn = pe[k + 1] - pe[k], pn[k + 1] - pn[k]
            el = math.hypot(de, dn)
            if el < 3.0:
                continue
            nx, ny = dn / el, -de / el            # outward normal for CCW polygon
            me, mn = (pe[k] + pe[k + 1]) / 2, (pn[k] + pn[k + 1]) / 2
            if nx * (0 - me) + ny * (0 - mn) <= 0:
                continue
            ncol = max(1, int(round(el / step)))
            f = (np.arange(ncol) + 0.5) / ncol
            ge = pe[k] + f * de + nx * 0.6
            gn = pn[k] + f * dn + ny * 0.6
            GE = np.repeat(ge[None, :], len(fz), 0).ravel()
            GN = np.repeat(gn[None, :], len(fz), 0).ravel()
            GZ = np.repeat(fz[:, None], ncol, 1).ravel()
            lit = rng.random(GE.size) < occ
            WE.append(GE[lit]); WN.append(GN[lit]); WH.append(GZ[lit] * 10)
        if he[i] >= 100:
            top = height + 3.0
            if area[i] > 2000:
                # two beacons near opposite ends of the longest axis
                mrr = shapely.minimum_rotated_rectangle(shapely.Polygon(np.c_[pe, pn]))
                rc = np.asarray(mrr.exterior.coords)[:4]
                e01 = np.hypot(*(rc[1] - rc[0]))
                e12 = np.hypot(*(rc[2] - rc[1]))
                ax = (rc[1] - rc[0]) if e01 > e12 else (rc[2] - rc[1])
                for sgn in (-0.3, 0.3):
                    BE.append(ce[i] + ax[0] * sgn); BN.append(cn[i] + ax[1] * sgn); BH.append(top * 10)
            else:
                BE.append(ce[i]); BN.append(cn[i]); BH.append(top * 10)
    if WE:
        ctx.add(np.concatenate(WE), np.concatenate(WN), np.concatenate(WH), 7)
    if BE:
        ctx.add(np.array(BE), np.array(BN), np.array(BH), 8)


# ------------------------------------------------------------------------------------------
def scatter_poly(rng, fr, geom, density_m2):
    """Uniform random points (e, n) inside a lon/lat polygon at the given density."""
    xy = shapely.get_coordinates(geom)
    pe, pn = fr.en(xy[:, 0], xy[:, 1])
    # transform polygon into e/n
    gen = shapely.transform(geom, lambda c: np.c_[fr.en(c[:, 0], c[:, 1])])
    a = gen.area
    k = rng.poisson(a / density_m2)
    if k == 0:
        return np.zeros(0), np.zeros(0)
    minx, miny, maxx, maxy = gen.bounds
    out_e, out_n = [], []
    shapely.prepare(gen)
    need = k
    while need > 0:
        m = int(need * (maxx - minx) * (maxy - miny) / max(a, 1) * 1.2) + 10
        x = rng.uniform(minx, maxx, m)
        y = rng.uniform(miny, maxy, m)
        inside = shapely.contains_xy(gen, x, y)
        out_e.append(x[inside][:need]); out_n.append(y[inside][:need])
        need -= min(need, inside.sum())
    return np.concatenate(out_e), np.concatenate(out_n)


def airports(ctx, rng):
    log("airports")
    t = pq.read_table(os.path.join(OV, "infrastructure.parquet"),
                      columns=["subtype", "class", "names", "geometry", "bbox"])
    t = t.filter(pc.and_(pc.equal(t["subtype"], "airport"), bbox_mask(t, ctx)))
    cls = np.array(t["class"].to_pylist(), dtype=object)
    geoms = wkb(t["geometry"])
    lin = shapely.get_type_id(geoms) == 1
    for c, kind, spacing, off, two in (("runway", 12, 60.0, 25.0, True),
                                       ("taxiway", 13, 40.0, 10.0, False),
                                       ("taxilane", 13, 40.0, 8.0, False)):
        sel = np.where((cls == c) & lin)[0]
        if not len(sel):
            continue
        L = lines_from_geoms(ctx.fr, geoms[sel])
        ids = np.arange(len(sel))
        if two:
            li, s, _ = sample_lines(rng, L, ids, spacing, jitter=0.03)
            e, n, te, tn = L.at(li, s)
            E = np.r_[e + tn * off, e - tn * off]
            N = np.r_[n - te * off, n + te * off]
        else:
            li, s, o = sample_lines(rng, L, ids, spacing / 2, jitter=0.1)
            e, n, te, tn = L.at(li, s)
            side = np.where(o % 2 == 0, 1.0, -1.0) * off
            E, N = e + tn * side, n - te * side
        ctx.add(E, N, 3, kind, f"{KINDS[kind]} ({c}: {len(sel)} lines, {L.length.sum()/1000:.1f} km)")
    sel = np.where((cls == "apron") & ~lin)[0]
    E, N = [], []
    for i in sel:
        e, n = scatter_poly(rng, ctx.fr, geoms[i], 2500.0)
        E.append(e); N.append(n)
    if E:
        E = np.concatenate(E); N = np.concatenate(N)
        ctx.add(E, N, rng.integers(120, 220, E.size), 14, f"apron ({len(sel)} polygons)")


def port_and_sports(ctx, rng):
    log("port / refineries / stadiums")
    t = pq.read_table(os.path.join(OV, "land_use.parquet"),
                      columns=["subtype", "class", "names", "source_tags", "geometry", "bbox"])
    t = t.filter(bbox_mask(t, ctx))
    cls = np.array(t["class"].to_pylist(), dtype=object)
    names = [(x or {}).get("primary") or "" for x in t["names"].to_pylist()]
    tags = [dict(x or {}) for x in t["source_tags"].to_pylist()]
    geoms = wkb(t["geometry"])
    cen = shapely.centroid(geoms)
    cx, cy = shapely.get_x(cen), shapely.get_y(cen)
    port = []
    for i in range(len(cls)):
        if cls[i] not in ("industrial", "works"):
            continue
        tg = tags[i]
        ind = tg.get("industrial", "")
        nm = names[i].lower()
        in_bay = cy[i] < 33.80 and -118.30 < cx[i] < -118.15
        refinery = ("refinery" in nm) or ind == "refinery"
        terminal = ind in ("port", "terminal") or tg.get("man_made") == "container_terminal"
        if (in_bay and cls[i] == "industrial") or refinery or terminal:
            port.append(i)
    if port:
        u = shapely.union_all(geoms[port])
        E, N = scatter_poly(rng, ctx.fr, u, 4000.0)
        lon, lat = ctx.fr.lonlat(E, N)
        el = dem.sample(lon, lat, 13)
        land = el > 0.3
        log(f"  port/refinery polygons: {len(port)}, union area {shapely.transform(u, lambda c: np.c_[ctx.fr.en(c[:, 0], c[:, 1])]).area/1e6:.1f} km2, "
            f"points {E.size}, dropped over water {int((~land).sum())}")
        E, N = E[land], N[land]
        ctx.add(E, N, rng.integers(150, 320, E.size), 15)

    # stadiums (large ones only)
    E, N, used = [], [], []
    for i in np.where(cls == "stadium")[0]:
        g = geoms[i]
        if shapely.get_type_id(g) not in (3, 6):
            continue
        gen = shapely.transform(g, lambda c: np.c_[ctx.fr.en(c[:, 0], c[:, 1])])
        if gen.area < 25000:
            continue
        if gen.geom_type == "MultiPolygon":
            gen = max(gen.geoms, key=lambda x: x.area)
        k = 8 if gen.area > 60000 else 6
        ring = gen.exterior
        f = (np.arange(k) + rng.uniform(0, 1)) / k
        pts = [ring.interpolate(x, normalized=True) for x in f]
        E += [p.x for p in pts]; N += [p.y for p in pts]
        used.append(f"{names[i] or '?'} ({gen.area/1e3:.0f}k m2)")
    if E:
        log("  stadiums: " + ", ".join(used))
        E = np.array(E); N = np.array(N)
        ctx.add(E, N, rng.integers(330, 450, E.size), 16)


# ------------------------------------------------------------------------------------------
def decimate(ctx, rng, e, n, h, k):
    d = np.hypot(e, n)
    p = np.where(d < D_NEAR, 1.0, (D_NEAR / np.maximum(d, 1)) ** D_EXP)
    p = np.maximum(p, P_FLOOR)
    art = np.isin(k, [2, 3, 4, 9])
    p = np.where(art, np.maximum(p, ARTERIAL_MIN_P), p)
    nodec = np.isin(k, [7, 8, 12, 13, 14, 15, 16])
    p = np.where(nodec, 1.0, p)
    keep_p = p.copy()
    home = k == 10
    t = np.clip((d - 4000.0) / 11000.0, 0, 1)
    base = np.exp(np.log(HOME_BASE_NEAR) * (1 - t) + np.log(HOME_BASE_FAR) * t)
    keep_p[home] *= base[home]
    keep_p[k == 6] *= COMMERCIAL_BASE
    keep = rng.random(e.size) < keep_p
    w = np.minimum(np.round(16.0 / p), 255).astype(np.uint8)
    return keep, w


def main():
    t0 = time.time()
    ctx = Ctx()
    log(f"origin {ctx.lat0:.7f},{ctx.lon0:.7f}  region e {ctx.box[0]:.0f}..{ctx.box[1]:.0f} "
        f"n {ctx.box[2]:.0f}..{ctx.box[3]:.0f}")
    rng = np.random.default_rng(SEED)
    roads(ctx, np.random.default_rng([SEED, 1]))
    places(ctx, np.random.default_rng([SEED, 2]))
    buildings(ctx, np.random.default_rng([SEED, 3]))
    airports(ctx, np.random.default_rng([SEED, 4]))
    port_and_sports(ctx, np.random.default_rng([SEED, 5]))

    e = np.concatenate([p[0] for p in ctx.parts])
    n = np.concatenate([p[1] for p in ctx.parts])
    h = np.concatenate([p[2] for p in ctx.parts])
    k = np.concatenate([p[3] for p in ctx.parts])
    eMin, eMax, nMin, nMax = ctx.box
    inside = (e >= eMin) & (e <= eMax) & (n >= nMin) & (n <= nMax) & (np.hypot(e, n) > 25.0)
    e, n, h, k = e[inside], n[inside], h[inside], k[inside]
    raw = np.bincount(k, minlength=17)
    keep, w = decimate(ctx, rng, e, n, h, k)
    e, n, h, k, w = e[keep], n[keep], h[keep], k[keep], w[keep]
    perm = rng.permutation(e.size)
    e, n, h, k, w = e[perm], n[perm], h[perm], k[perm], w[perm]

    rec = np.zeros(e.size, dtype=[("xq", "<u2"), ("zq", "<u2"), ("h", "<u2"), ("kind", "u1"), ("w", "u1")])
    rec["xq"] = np.clip(np.round((e - eMin) / (eMax - eMin) * 65535), 0, 65535)
    rec["zq"] = np.clip(np.round((n - nMin) / (nMax - nMin) * 65535), 0, 65535)
    rec["h"] = np.clip(np.round(h), 0, 65535)
    rec["kind"] = k
    rec["w"] = w
    rec.tofile(os.path.join(DATA, "lights.bin"))
    counts = np.bincount(k, minlength=17)
    log("\nkind                 raw      kept")
    for i in range(17):
        log(f"{i:2d} {KINDS[i]:18s} {raw[i]:8d} {counts[i]:8d}")
    log(f"total {raw.sum()} -> {e.size}  ({e.size*8/1e6:.1f} MB)  {time.time()-t0:.0f}s")
    meta = {"file": "lights.bin", "count": int(e.size), "stride": 8,
            "bounds": {"eMin": round(eMin, 3), "eMax": round(eMax, 3), "nMin": round(nMin, 3), "nMax": round(nMax, 3)},
            "kinds": {str(i): KINDS[i] for i in range(17)},
            "countsByKind": {str(i): int(counts[i]) for i in range(17)}}
    with open(os.path.join(CACHE, "lights_meta.json"), "w") as f:
        json.dump(meta, f, indent=1)


if __name__ == "__main__":
    main()
