#!/usr/bin/env python3
"""data/schiphol/airport.json: the field as the aircraft use it (src/airport.js).

  nodes    [e, n] in metres, one per OpenStreetMap node of a taxiway, taxilane, stand line or runway
  edges    [a, b, kind]: 0 taxiway, 1 taxilane, 2 stand lead-in line, 3 runway centre line
  runways  name, ref, width, both ends (designator, threshold, end of the pavement, heading) and
           the nodes on the centre line with their distance from end a: where taxiways meet it
  stands   ref, the nodes of the lead-in line from the taxilane to the nose position, its length
  holds    node -> the runway it protects: where a departure waits for its line-up clearance

  service  the service roads on and along the aprons (Overture), as polylines [e, n, e, n, …]:
           where the tugs, buses and follow-me cars drive

Only the part of the network that hangs together with the runways is kept.
"""
import json
import os

import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
from scipy.spatial import cKDTree

import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely

from airfield import Airfield
from region import DATA, OV, frame, log


def service_roads(A):
    fr = frame()
    t = pq.read_table(os.path.join(OV, "segment.parquet"), columns=["subtype", "class", "geometry"])
    t = t.filter(pc.and_(pc.equal(t["subtype"], "road"), pc.equal(t["class"], "service")))
    g = shapely.from_wkb(t["geometry"].to_numpy(zero_copy_only=False))
    g = shapely.transform(g, lambda c: np.c_[fr.en(c[:, 0], c[:, 1])])
    zone = shapely.union_all([shapely.Polygon(a["xy"]).buffer(0) for a in A.aprons]).buffer(25)
    g = g[shapely.intersects(g, zone)]
    m = shapely.line_merge(shapely.union_all(shapely.intersection(g, zone)))
    parts = [p for p in getattr(m, "geoms", [m]) if p.geom_type == "LineString" and p.length >= 150]
    parts.sort(key=lambda p: -p.length)
    return [[round(float(v), 1) for xy in shapely.simplify(p, 0.8).coords for v in xy] for p in parts]

if __name__ == "__main__":
    A = Airfield()
    ids, xy = {}, []

    def node(nid, p):
        if nid not in ids:
            ids[nid] = len(xy)
            xy.append((float(p[0]), float(p[1])))
        return ids[nid]

    edges = {}

    def way(nodes, pts, kind):
        idx = [node(n, p) for n, p in zip(nodes, pts)]
        for a, b in zip(idx[:-1], idx[1:]):
            if a != b:
                edges.setdefault((min(a, b), max(a, b)), kind)
        return idx

    for t in A.taxiways:
        way(t["nodes"], t["xy"], 1 if t["lane"] else 0)
    rw_nodes = []
    for w in A.by("runway", "w"):
        if w["tags"].get("name") in {r["name"] for r in A.runways}:
            rw_nodes.append((w["tags"]["name"], way(w["nodes"], A.en(w["g"]), 3)))
    twy_idx = set(i for e in edges for i in e)
    twy_tree_ids = np.array(sorted(twy_idx))
    twy_tree = cKDTree(np.array(xy)[twy_tree_ids])
    stands, snapped = [], 0
    for s in A.stands:
        pts, nodes = s["xy"], s["nodes"]
        if A.entry_end(s) == 1:
            pts, nodes = pts[::-1], nodes[::-1]
        if nodes[0] not in ids:   # the line does not touch the network: tie its entry to the nearest node
            d, j = twy_tree.query(pts[0])
            if d > 80:
                continue
            a = node(nodes[0], pts[0])
            edges.setdefault((min(a, int(twy_tree_ids[j])), max(a, int(twy_tree_ids[j]))), 2)
            snapped += 1
        idx = way(nodes, pts, 2)
        stands.append({"ref": s["ref"], "path": idx, "length": round(float(np.hypot(*np.diff(pts, axis=0).T).sum()), 1)})

    P = np.array(xy)
    E = np.array([[a, b, k] for (a, b), k in edges.items()])
    comp_n, comp = connected_components(coo_matrix((np.ones(len(E)), (E[:, 0], E[:, 1])), shape=(len(P), len(P))), directed=False)
    main = np.bincount(comp).argmax()
    keep = comp == main
    log(f"graph: {len(P)} nodes, {len(E)} edges, {comp_n} components; the largest has {keep.sum()} nodes")
    remap = -np.ones(len(P), int)
    remap[keep] = np.arange(keep.sum())
    E = E[keep[E[:, 0]] & keep[E[:, 1]]]
    E[:, 0], E[:, 1] = remap[E[:, 0]], remap[E[:, 1]]
    deg = np.bincount(np.r_[E[E[:, 2] != 3, 0], E[E[:, 2] != 3, 1]], minlength=keep.sum())
    runways = []
    for r in A.runways:
        on = sorted({i for name, idx in rw_nodes if name == r["name"] for i in idx if keep[i]})
        s, _ = A.runway_coords(r, P[on])
        cl = sorted((round(float(v), 1), int(remap[i]), bool(deg[remap[i]] > 0)) for v, i in zip(s, on))
        runways.append({"name": r["name"], "ref": r["ref"], "width": r["width"], "length": round(r["length"], 1),
                        "a": [round(float(v), 1) for v in r["a"]], "axis": [round(float(v), 6) for v in r["axis"]],
                        "ends": [{"des": e["des"], "thr": [round(float(v), 1) for v in e["thr"]],
                                  "pav": [round(float(v), 1) for v in e["pav"]], "hdg": round(e["hdg"], 2)} for e in r["ends"]],
                        "nodes": [[n, s_] for s_, n, _ in cl], "exits": [[n, s_] for s_, n, x in cl if x]})
        log(f"  {r['ref']:8s} {len(cl)} centre-line nodes, {sum(x for _, _, x in cl)} where a taxiway meets it")
    stands = [dict(s, path=[int(remap[i]) for i in s["path"]]) for s in stands if all(keep[i] for i in s["path"])]
    holds = {}
    for hp in A.holds:
        if hp["id"] in ids and keep[ids[hp["id"]]] and hp["type"] in ("runway", None):
            ri = A.nearest_runway(hp["xy"], reach=250.0, lateral=450.0)[0]
            if ri >= 0:
                holds[int(remap[ids[hp["id"]]])] = A.runways[ri]["ref"]
    service = service_roads(A)
    log(f"service roads: {len(service)} stretches, {sum(np.hypot(*np.diff(np.array(s).reshape(-1, 2), axis=0).T).sum() for s in service) / 1000:.1f} km")
    out = {"source": f"OpenStreetMap, {A.timestamp}", "nodes": [[round(x, 1), round(y, 1)] for x, y in P[keep]],
           "edges": E.tolist(), "runways": runways, "stands": stands, "holds": holds, "service": service}
    path = os.path.join(DATA, "airport.json")
    with open(path, "w") as f:
        json.dump(out, f, separators=(",", ":"))
    log(f"stands: {len(stands)} ({snapped} tied to the network), holds: {len(holds)} -> {path} ({os.path.getsize(path) / 1e3:.0f} kB)")
