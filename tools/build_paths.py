#!/usr/bin/env python3
"""Generate data/paths.bin: stitched traffic polylines (see DATA_FORMAT.md).

Classes: 0 motorway, 1 trunk, 2 primary, 3 secondary (links/ramps excluded).
Segments are oriented in travel direction when one-way (Overture
access_restrictions: access_type=denied, when.heading=backward (or forward),
no mode/using qualifier), then greedily chained through shared connectors,
keeping class and one-way-ness, preferring the smallest turn angle with a
bonus for the same name / route ref. Chains are clipped to the region
(north cutoff), resampled at ~30 m, dropped if < 300 m and split at 65535
points.

Writes tools/.cache/paths_meta.json (merged into meta.json by build_meta.py).
"""
import json
import math
import os
import struct

import numpy as np
import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely

from common import CACHE, DATA, LAT_MAX, LAT_MIN, LON_MAX, LON_MIN, NORTH_CUTOFF_M, Frame, load_origin

OV = os.path.join(CACHE, "overture")
CLASSES = {"motorway": 0, "trunk": 1, "primary": 2, "secondary": 3}
SPACING = 30.0
MIN_LEN = 300.0
MAX_TURN = 60.0          # degrees
NAME_BONUS = 20.0        # degrees of turn forgiven for same name/ref
HEAD_DIST = 25.0         # meters used to estimate end headings


def oneway_dir(ar):
    """+1 forward-only, -1 backward-only, 0 two-way."""
    for a in ar or []:
        w = a["when"] or {}
        if a["access_type"] != "denied" or w.get("mode") or w.get("using") or w.get("during"):
            continue
        bt = a["between"]
        if bt and (bt[1] - bt[0]) < 0.5:
            continue
        if w.get("heading") == "backward":
            return 1
        if w.get("heading") == "forward":
            return -1
    return 0


def heading_at(e, n, from_end):
    """Unit heading of the last (from_end) / first HEAD_DIST meters of a polyline (travel order)."""
    if from_end:
        e, n = e[::-1], n[::-1]
    d = np.cumsum(np.r_[0, np.hypot(np.diff(e), np.diff(n))])
    j = min(int(np.searchsorted(d, HEAD_DIST)), len(e) - 1)
    j = max(j, 1)
    v = np.array([e[j] - e[0], n[j] - n[0]])
    if from_end:
        v = -v
    L = np.hypot(*v)
    return v / L if L > 0 else v


def resample(e, n, spacing):
    d = np.r_[0, np.cumsum(np.hypot(np.diff(e), np.diff(n)))]
    L = d[-1]
    k = max(2, int(round(L / spacing)) + 1)
    s = np.linspace(0, L, k)
    return np.interp(s, d, e), np.interp(s, d, n), L


def main():
    lat0, lon0 = load_origin()
    fr = Frame(lat0, lon0)
    eMin, n0 = fr.en(LON_MIN, LAT_MIN)
    eMax, n1 = fr.en(LON_MAX, LAT_MAX)
    build(fr, (float(eMin), float(eMax), float(n0), float(min(n1, NORTH_CUTOFF_M))), OV, DATA,
          os.path.join(CACHE, "paths_meta.json"))


def build(fr, box, ov, data, meta_path):
    """Stitch the paths of a region (box: eMin, eMax, nMin, nMax in the frame fr). Also used by
    tools/schiphol/build_paths.py."""
    eMin, eMax, nMin, nMax = box

    t = pq.read_table(os.path.join(ov, "segment.parquet"),
                      columns=["id", "names", "class", "subclass", "road_flags", "access_restrictions",
                               "routes", "connectors", "geometry"])
    m = pc.and_(pc.is_in(t["class"], value_set=__import__("pyarrow").array(list(CLASSES))),
                pc.invert(pc.fill_null(pc.equal(t["subclass"], "link"), False)))
    t = t.filter(m)
    cls = [CLASSES[c] for c in t["class"].to_pylist()]
    names = [(x or {}).get("primary") for x in t["names"].to_pylist()]
    refs = []
    for r in t["routes"].to_pylist():
        refs.append({x["ref"] for x in (r or []) if x.get("ref")} | {x["name"] for x in (r or []) if x.get("name")})
    flags = t["road_flags"].to_pylist()
    ars = t["access_restrictions"].to_pylist()
    conns = t["connectors"].to_pylist()
    geoms = shapely.from_wkb(t["geometry"].to_numpy(zero_copy_only=False))

    segs = []  # dict per usable segment
    ntunnel = 0
    for i in range(len(cls)):
        if flags[i] and any("is_tunnel" in (f["values"] or []) for f in flags[i]):
            ntunnel += 1
            continue
        cn = sorted(conns[i] or [], key=lambda c: c["at"])
        if len(cn) < 2:
            continue
        xy = shapely.get_coordinates(geoms[i])
        e, n = fr.en(xy[:, 0], xy[:, 1])
        a, b = cn[0]["connector_id"], cn[-1]["connector_id"]
        ow = oneway_dir(ars[i])
        if ow == -1:
            e, n, a, b = e[::-1], n[::-1], b, a
        segs.append({"c": cls[i], "ow": ow != 0, "e": e, "n": n, "a": a, "b": b,
                     "name": names[i], "refs": refs[i],
                     "len": float(np.sum(np.hypot(np.diff(e), np.diff(n))))})
    print(f"segments: {len(segs)} usable, {ntunnel} tunnels skipped")
    nodes = {}
    for si, s in enumerate(segs):
        nodes.setdefault(s["a"], []).append(si)
        nodes.setdefault(s["b"], []).append(si)
    used = np.zeros(len(segs), bool)

    def same_road(s, t_):
        if s["name"] and t_["name"] and s["name"] == t_["name"]:
            return True
        return bool(s["refs"] & t_["refs"])

    def best_next(cur, node, forward):
        """cur: (seg dict, oriented e, n). Returns (si, flip) of best continuation or None."""
        s, ce, cnn = cur
        h0 = heading_at(ce, cnn, from_end=forward)
        best, bscore = None, 1e9
        for sj in nodes.get(node, []):
            if used[sj]:
                continue
            t_ = segs[sj]
            if t_["c"] != s["c"] or t_["ow"] != s["ow"]:
                continue
            if forward:
                if t_["a"] == node:
                    flip = False
                elif t_["b"] == node and not t_["ow"]:
                    flip = True
                else:
                    continue
            else:
                if t_["b"] == node:
                    flip = False
                elif t_["a"] == node and not t_["ow"]:
                    flip = True
                else:
                    continue
            te, tn = (t_["e"][::-1], t_["n"][::-1]) if flip else (t_["e"], t_["n"])
            h1 = heading_at(te, tn, from_end=not forward)
            ang = math.degrees(math.acos(float(np.clip(np.dot(h0, h1), -1, 1))))
            if ang > MAX_TURN:
                continue
            score = ang - (NAME_BONUS if same_road(s, t_) else 0.0)
            if score < bscore:
                best, bscore = (sj, flip), score
        return best

    chains = []
    order = np.argsort([-s["len"] for s in segs])
    for si in order:
        if used[si]:
            continue
        used[si] = True
        s = segs[si]
        E = [s["e"]]
        N = [s["n"]]
        head, tail = s["a"], s["b"]
        # forward
        cur = (s, s["e"], s["n"])
        while True:
            nx = best_next(cur, tail, True)
            if nx is None:
                break
            sj, flip = nx
            used[sj] = True
            t_ = segs[sj]
            te, tn = (t_["e"][::-1], t_["n"][::-1]) if flip else (t_["e"], t_["n"])
            E.append(te[1:]); N.append(tn[1:])
            tail = t_["a"] if flip else t_["b"]
            cur = (t_, te, tn)
            if tail == head:
                break
        # backward
        cur = (s, s["e"], s["n"])
        while head != tail:
            nx = best_next(cur, head, False)
            if nx is None:
                break
            sj, flip = nx
            used[sj] = True
            t_ = segs[sj]
            te, tn = (t_["e"][::-1], t_["n"][::-1]) if flip else (t_["e"], t_["n"])
            E.insert(0, te[:-1]); N.insert(0, tn[:-1])
            head = t_["b"] if flip else t_["a"]
            cur = (t_, te, tn)
        chains.append((s["c"], 1 if s["ow"] else 0, np.concatenate(E), np.concatenate(N)))
    print(f"chains: {len(chains)}")

    # clip to region, resample, filter
    out = []
    for c, fl, e, n in chains:
        inside = (e >= eMin) & (e <= eMax) & (n >= nMin) & (n <= nMax)
        if not inside.any():
            continue
        # split into runs of inside vertices
        idx = np.where(inside)[0]
        brk = np.where(np.diff(idx) > 1)[0]
        for run in np.split(idx, brk + 1):
            if len(run) < 2:
                continue
            re_, rn, L = resample(e[run], n[run], SPACING)
            if L < MIN_LEN:
                continue
            for k in range(0, len(re_) - 1, 65534):
                pe, pn = re_[k:k + 65535], rn[k:k + 65535]
                if len(pe) >= 2:
                    out.append((c, fl, pe, pn))
    allE = np.concatenate([p[2] for p in out])
    allN = np.concatenate([p[3] for p in out])
    b = {"eMin": round(float(allE.min()) - 1, 3), "eMax": round(float(allE.max()) + 1, 3),
         "nMin": round(float(allN.min()) - 1, 3), "nMax": round(float(allN.max()) + 1, 3)}
    buf = bytearray(struct.pack("<I", len(out)))
    npts = 0
    for c, fl, pe, pn in out:
        xq = np.clip(np.round((pe - b["eMin"]) / (b["eMax"] - b["eMin"]) * 65535), 0, 65535).astype("<u2")
        zq = np.clip(np.round((pn - b["nMin"]) / (b["nMax"] - b["nMin"]) * 65535), 0, 65535).astype("<u2")
        buf += struct.pack("<BBH", c, fl, len(pe))
        buf += np.c_[xq, zq].astype("<u2").tobytes()
        npts += len(pe)
    with open(os.path.join(data, "paths.bin"), "wb") as f:
        f.write(buf)
    stats = {}
    for c, fl, pe, pn in out:
        k = (c, fl)
        st = stats.setdefault(k, [0, 0, 0.0])
        st[0] += 1
        st[1] += len(pe)
        st[2] += (len(pe) - 1) * SPACING / 1000
    for (c, fl), (cnt, pts, km) in sorted(stats.items()):
        print(f"class {c} oneway {fl}: {cnt} paths, {pts} pts, ~{km:.0f} km")
    print(f"total {len(out)} paths, {npts} points, {len(buf)} bytes")
    meta = {"file": "paths.bin", "count": len(out), "points": npts, "bounds": b,
            "spacing": SPACING,
            "statsByClass": {f"{c}/{fl}": {"paths": v[0], "points": v[1], "km": round(v[2])}
                             for (c, fl), v in sorted(stats.items())}}
    with open(meta_path, "w") as f:
        json.dump(meta, f, indent=1)


if __name__ == "__main__":
    main()
