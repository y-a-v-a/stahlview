#!/usr/bin/env python3
"""Oblique check from the Stahl House: perspective render of building volumes
(painter's algorithm, flat-shaded walls) with window lights (kind 7), plus a
quantitative ray test: what fraction of window points facing the camera are
occluded by some volume (including their own) before the ray reaches them.

Usage: python3 tools/preview_oblique.py [NAME target_e target_n fov_deg]
  default: downtown (10600, -5500), fov 9 deg -> .cache/oblique_downtown.png
"""
import json
import math
import os
import sys

import numpy as np
import shapely
from PIL import Image, ImageDraw

from common import CACHE, DATA
from preview import load_buildings, load_lights


def terrain_sampler(meta):
    T = meta["terrain"]["mid"]
    a = np.fromfile(os.path.join(DATA, T["file"]), "<u2").reshape(T["height"], T["width"]) / 20.0 - 200

    def f(e, n):
        x = (np.asarray(e) - T["eMin"]) / (T["eMax"] - T["eMin"]) * T["width"] - 0.5
        y = (T["nMax"] - np.asarray(n)) / (T["nMax"] - T["nMin"]) * T["height"] - 0.5
        x0 = np.clip(np.floor(x).astype(int), 0, T["width"] - 2)
        y0 = np.clip(np.floor(y).astype(int), 0, T["height"] - 2)
        fx = np.clip(x - x0, 0, 1)
        fy = np.clip(y - y0, 0, 1)
        return (a[y0, x0] * (1 - fx) * (1 - fy) + a[y0, x0 + 1] * fx * (1 - fy)
                + a[y0 + 1, x0] * (1 - fx) * fy + a[y0 + 1, x0 + 1] * fx * fy)
    return f


def main():
    args = sys.argv[1:]
    name, te, tn, fov = ("downtown", 10600.0, -5500.0, 9.0) if not args else \
        (args[0], float(args[1]), float(args[2]), float(args[3]))
    meta = json.load(open(os.path.join(DATA, "meta.json")))
    ground = terrain_sampler(meta)
    cam = np.array([0.0, 0.0, meta["origin"]["groundElevation"] + 5.0])
    tz = float(ground(te, tn)) + 60
    fwd = np.array([te, tn, tz]) - cam
    dist_t = np.linalg.norm(fwd)
    fwd /= dist_t
    right = np.cross(fwd, [0, 0, 1.0])
    right /= np.linalg.norm(right)
    up = np.cross(right, fwd)
    W, H = 1600, 900
    f = (W / 2) / math.tan(math.radians(fov / 2))

    def proj(P):
        d = P - cam
        x = d @ right
        y = d @ up
        z = d @ fwd
        return W / 2 + f * x / z, H / 2 - f * y / z, z

    vols = load_buildings(meta)
    faces = []
    rad = dist_t * 1.6
    for ring, top, base, fl in vols:
        c = ring.mean(0)
        if np.hypot(*c) > rad:
            continue
        d = c / max(np.hypot(*c), 1)
        if d @ (fwd[:2] / np.linalg.norm(fwd[:2])) < math.cos(math.radians(fov)):
            continue
        g = float(ground(c[0], c[1]))
        nxt = np.roll(ring, -1, 0)
        for a, b in zip(ring, nxt):
            nrm = np.array([b[1] - a[1], -(b[0] - a[0])])
            mid = (a + b) / 2
            if nrm @ (cam[:2] - mid) <= 0:
                continue  # back face
            quad = np.array([[a[0], a[1], g + base], [b[0], b[1], g + base], [b[0], b[1], g + top], [a[0], a[1], g + top]])
            shade = 40 + 50 * abs(nrm[0]) / (np.hypot(*nrm) + 1e-9)
            faces.append((np.linalg.norm(np.r_[mid, g + (base + top) / 2] - cam), quad, (int(shade),) * 3))
        roof = np.c_[ring, np.full(len(ring), g + top)]
        faces.append((np.linalg.norm(np.r_[c, g + top] - cam), roof, (25, 25, 30)))
    faces.sort(key=lambda x: -x[0])
    im = Image.new("RGB", (W, H), (5, 5, 12))
    dr = ImageDraw.Draw(im)
    for _, P, col in faces:
        x, y, z = proj(P)
        if (z <= 1).any():
            continue
        dr.polygon(list(zip(x.tolist(), y.tolist())), fill=col)

    # windows
    e, n, h, k, w = load_lights(meta)
    s = (k == 7) & (np.hypot(e, n) < rad)
    e, n, h = e[s], n[s], h[s] / 10.0
    gz = ground(e, n)
    P = np.c_[e, n, gz + h]
    x, y, z = proj(P)
    vis = (z > 1) & (x >= 0) & (x < W) & (y >= 0) & (y < H)
    # ray occlusion test (plan-view segment vs. volume footprints, height along the ray)
    polys = [shapely.Polygon(r) for r, _, _, _ in vols]
    tree = shapely.STRtree(polys)
    tops = np.array([v[1] for v in vols])
    bases = np.array([v[2] for v in vols])
    idx = np.where(vis)[0]
    rng = np.random.default_rng(0)
    test = rng.choice(idx, min(int(os.environ.get('OBLIQUE_N', 12000)), len(idx)), replace=False)
    occl = np.zeros(len(e), bool)
    own = np.zeros(len(e), bool)
    near_self = np.zeros(len(e), bool)

    def dist_own(i, vi):
        """True if the occluder is the volume whose facade carries this window (within 1.5 m)."""
        return polys[vi].exterior.distance(shapely.Point(e[i], n[i])) < 1.5
    for i in test:
        seg = shapely.LineString([(cam[0], cam[1]), (e[i], n[i])])
        L = seg.length
        for vi in tree.query(seg, predicate="intersects"):
            inter = polys[vi].intersection(seg)
            for piece in getattr(inter, "geoms", [inter]):
                if piece.is_empty or piece.geom_type != "LineString":
                    continue
                for (px, py) in np.asarray(piece.coords):
                    t = math.hypot(px - cam[0], py - cam[1]) / L
                    if t > 1 - 0.3 / L:   # within 0.3 m of the window itself: it's on that facade
                        continue
                    zr = cam[2] + t * (P[i, 2] - cam[2])
                    g = float(ground(px, py))
                    if g + bases[vi] <= zr <= g + tops[vi]:
                        if (1 - t) * L < 2.0:
                            near_self[i] = True
                        occl[i] = True
                        own[i] = (dist_own(i, vi))
                        break
                if occl[i]:
                    break
            if occl[i]:
                break
    tested = len(test)
    print(f"{name}: {vis.sum()} window points in view; ray test on {tested}: "
          f"{occl[test].sum()} occluded ({100*occl[test].mean():.1f}%; occluder adjacent to the window: {own[test].sum()}, crossing within 2 m of the window (quantization): {near_self[test].sum()}), "
          f"visible {tested-occl[test].sum()}")
    # draw the ray-tested windows: yellow = visible from the house, nothing drawn when occluded
    for i in test:
        if not occl[i]:
            dr.rectangle([float(x[i]) - 1, float(y[i]) - 1, float(x[i]) + 1, float(y[i]) + 1], fill=(255, 230, 120))
    p = os.path.join(CACHE, f"oblique_{name}.png")
    im.save(p)
    print(p)


if __name__ == "__main__":
    main()
