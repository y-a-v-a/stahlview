#!/usr/bin/env python3
"""Render top-down preview PNGs of data/lights.bin and data/paths.bin.

Usage:
  python3 tools/preview.py                      # full extent -> .cache/preview_full.png
  python3 tools/preview.py NAME e0 e1 n0 n1 [px]  # window (local meters) -> .cache/preview_NAME.png
  options: --kinds=7,8 (only these kinds) --nopaths --nolights --gain=X --dot=N --now (ignore weight) --bodies (draw buildings.bin)
"""
import json
import os
import sys

import numpy as np
from PIL import Image

from common import CACHE, DATA

COL = {
    0: (255, 170, 80), 1: (255, 185, 95), 2: (255, 200, 110), 3: (255, 215, 130), 4: (255, 225, 150),
    5: (200, 220, 255), 6: (255, 255, 255), 7: (120, 255, 120), 8: (255, 0, 0), 9: (255, 40, 200),
    10: (255, 140, 40), 11: (160, 110, 60), 12: (255, 255, 0), 13: (60, 120, 255), 14: (0, 255, 255),
    15: (255, 90, 0), 16: (255, 255, 255),
}
PCOL = {0: (255, 40, 40), 1: (255, 120, 0), 2: (200, 0, 255), 3: (0, 160, 255)}


def load_lights(meta):
    m = meta["lights"]
    b = m["bounds"]
    r = np.fromfile(os.path.join(DATA, m["file"]),
                    dtype=[("xq", "<u2"), ("zq", "<u2"), ("h", "<u2"), ("kind", "u1"), ("w", "u1")])
    e = b["eMin"] + r["xq"] / 65535 * (b["eMax"] - b["eMin"])
    n = b["nMin"] + r["zq"] / 65535 * (b["nMax"] - b["nMin"])
    return e, n, r["h"], r["kind"], r["w"]


def load_paths(meta):
    m = meta["paths"]
    b = m["bounds"]
    raw = open(os.path.join(DATA, m["file"]), "rb").read()
    cnt = int(np.frombuffer(raw, "<u4", 1, 0)[0])
    off = 4
    out = []
    for _ in range(cnt):
        c, fl, k = np.frombuffer(raw, "u1", 2, off).tolist() + [int(np.frombuffer(raw, "<u2", 1, off + 2)[0])]
        off += 4
        q = np.frombuffer(raw, "<u2", 2 * k, off).reshape(-1, 2)
        off += 4 * k
        e = b["eMin"] + q[:, 0] / 65535 * (b["eMax"] - b["eMin"])
        n = b["nMin"] + q[:, 1] / 65535 * (b["nMax"] - b["nMin"])
        out.append((c, fl, e, n))
    assert off == len(raw), (off, len(raw))
    return out


def load_buildings(meta):
    """List of (ring e/n array, top m, base m, flags)."""
    m = meta["buildings"]
    b = m["bounds"]
    raw = open(os.path.join(DATA, m["file"]), "rb").read()
    cnt = int(np.frombuffer(raw, "<u4", 1, 0)[0])
    off = 4
    out = []
    for _ in range(cnt):
        k, top, base, fl = np.frombuffer(raw, "<u2", 4, off).tolist()
        off += 8
        q = np.frombuffer(raw, "<u2", 2 * k, off).reshape(-1, 2)
        off += 4 * k
        e = b["eMin"] + q[:, 0] / 65535 * (b["eMax"] - b["eMin"])
        n = b["nMin"] + q[:, 1] / 65535 * (b["nMax"] - b["nMin"])
        out.append((np.c_[e, n], top / 10.0, base / 10.0, fl))
    assert off == len(raw), (off, len(raw))
    return out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = {a.split("=")[0]: (a.split("=") + [""])[1] for a in sys.argv[1:] if a.startswith("--")}
    meta = json.load(open(os.path.join(DATA, "meta.json")))
    b = meta["lights"]["bounds"]
    if args:
        name = args[0]
        e0, e1, n0, n1 = map(float, args[1:5])
        px = int(args[5]) if len(args) > 5 else 1600
    else:
        name, e0, e1, n0, n1, px = "full", b["eMin"], b["eMax"], b["nMin"], b["nMax"], 2400
    W = px
    H = int(round(px * (n1 - n0) / (e1 - e0)))
    img = np.zeros((H, W, 3), np.float64)
    sc = W / (e1 - e0)

    if "--bodies" in opts:
        from PIL import ImageDraw
        bim = Image.new("RGB", (W, H))
        d = ImageDraw.Draw(bim)
        for ring, top, base, fl in sorted(load_buildings(meta), key=lambda v: v[1]):
            if ring[:, 0].max() < e0 or ring[:, 0].min() > e1 or ring[:, 1].max() < n0 or ring[:, 1].min() > n1:
                continue
            g = int(np.clip(25 + 40 * np.log2(1 + top / 5.0), 25, 230))
            col = (g // 2, g // 2, g) if fl & 1 else (g, g, g)
            pts = list(zip(((ring[:, 0] - e0) * sc).tolist(), ((n1 - ring[:, 1]) * sc).tolist()))
            d.polygon(pts, fill=col, outline=(min(255, g + 40),) * 3)
        img += np.asarray(bim, np.float64) * 0.8
    if "--nolights" not in opts:
        e, n, h, k, w = load_lights(meta)
        sel = np.ones(e.size, bool)
        if "--kinds" in opts:
            sel = np.isin(k, [int(x) for x in opts["--kinds"].split(",")])
        x = ((e - e0) * sc).astype(int)
        y = ((n1 - n) * sc).astype(int)
        ok = sel & (x >= 0) & (x < W) & (y >= 0) & (y < H)
        cols = np.array([COL[i] for i in range(17)], np.float64)
        gain = float(opts.get("--gain") or (0.35 if not args else 1.0))
        dot = int(opts.get("--dot") or (1 if not args else 2))
        wt = (w[ok] / 16.0) * gain
        if "--now" in opts:
            wt = np.full(ok.sum(), gain)
        for dx in range(dot):
            for dy in range(dot):
                xx = np.clip(x[ok] + dx, 0, W - 1)
                yy = np.clip(y[ok] + dy, 0, H - 1)
                for c in range(3):
                    np.add.at(img[..., c], (yy, xx), cols[k[ok], c] * wt)
    if "--nopaths" not in opts and os.path.exists(os.path.join(DATA, "paths.bin")):
        from PIL import ImageDraw
        pim = Image.new("RGB", (W, H))
        d = ImageDraw.Draw(pim)
        for c, fl, pe, pn in load_paths(meta):
            pts = list(zip(((pe - e0) * sc).tolist(), ((n1 - pn) * sc).tolist()))
            d.line(pts, fill=PCOL[c], width=1)
        img += np.asarray(pim, np.float64) * 0.6
    # origin marker
    ox, oy = int((0 - e0) * sc), int((n1 - 0) * sc)
    if 0 <= ox < W and 0 <= oy < H:
        img[max(0, oy - 3):oy + 4, max(0, ox - 3):ox + 4] = (0, 255, 255)
    out = np.clip(img, 0, 255).astype(np.uint8)
    p = os.path.join(CACHE, f"preview_{name}.png")
    Image.fromarray(out).save(p)
    print(p, W, H)


if __name__ == "__main__":
    main()
