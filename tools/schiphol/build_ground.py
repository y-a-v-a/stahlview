#!/usr/bin/env python3
"""data/schiphol/ground_{near,far}.png: what the ground is made of, for the terrain shader.

The polder is flat (the terrain files are zeros), so everything that makes the ground a
picture is in these two maps: `near` is the airfield at 2 m per texel, `far` the whole
region at about 11 m.

  R  water: sea, lakes, the Ringvaart, canals — and in `near` the ditches of the polder
  G  pavement: 0 grass and fields · 110 asphalt (runways, taxiways, roads) · 220 concrete (aprons)
  B  paint: the white markings of the runways (`near` only)

Row 0 is the north edge, column 0 the west edge. Coverage is antialiased (drawn at twice
the size and averaged), so a line thinner than a texel still leaves its share.
"""
import json
import os

import numpy as np
import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely
from PIL import Image, ImageDraw

from airfield import Airfield
from region import CACHE, DATA, HALF, OV, frame, log

Image.MAX_IMAGE_PIXELS = None
SIZE, SS = 4096, 2
NEAR_BOX = (-4600.0, 3600.0, -2900.0, 5300.0)       # eMin, eMax, nMin, nMax: the field
FAR_BOX = (-HALF, HALF, -HALF, HALF)
ASPHALT, CONCRETE = 110, 220
CANAL_W = {"canal": 14.0, "river": 20.0, "stream": 3.0, "ditch": 2.4, "drain": 1.6, "fairway": 0.0}
ROAD_W = {"motorway": 14.0, "trunk": 10.0, "primary": 9.0, "secondary": 8.0, "tertiary": 7.0,
          "residential": 5.5, "unclassified": 5.5, "living_street": 5.0, "service": 4.0}


class Canvas:
    def __init__(self, box):
        self.box = box
        self.n = SIZE * SS
        self.img = Image.new("L", (self.n, self.n), 0)
        self.dr = ImageDraw.Draw(self.img)
        self.sx = self.n / (box[1] - box[0])
        self.sy = self.n / (box[3] - box[2])
        self.clip = shapely.box(box[0], box[2], box[1], box[3])

    def px(self, xy):
        xy = np.asarray(xy, float)
        return np.c_[(xy[:, 0] - self.box[0]) * self.sx, (self.box[3] - xy[:, 1]) * self.sy].ravel().tolist()

    def polygon(self, g, value):
        """Fill a shapely (multi)polygon in local metres; its holes are cut out again."""
        if g is None or g.is_empty:
            return
        for p in getattr(g, "geoms", [g]):
            if p.geom_type != "Polygon" or p.is_empty:
                continue
            self.dr.polygon(self.px(p.exterior.coords), fill=value)
            for h in p.interiors:
                self.dr.polygon(self.px(h.coords), fill=0)

    def polygons(self, geoms, value):
        geoms = [g for g in shapely.intersection(np.asarray(geoms, dtype=object), self.clip) if not g.is_empty]
        for g in sorted(geoms, key=lambda g: -g.area):   # big first: a lake in an island's hole comes back
            self.polygon(g, value)

    def done(self):
        return np.asarray(self.img.resize((SIZE, SIZE), Image.BOX))


def to_en(fr, geoms):
    return shapely.transform(geoms, lambda c: np.c_[fr.en(c[:, 0], c[:, 1])])


def water(fr, canvas, min_width):
    t = pq.read_table(os.path.join(OV, "water.parquet"), columns=["subtype", "class", "geometry"])
    g = to_en(fr, shapely.from_wkb(t["geometry"].to_numpy(zero_copy_only=False)))
    cls = np.array(t["class"].to_pylist(), dtype=object)
    tid = shapely.get_type_id(g)
    hit = shapely.intersects(g, canvas.clip)
    poly = ((tid == 3) | (tid == 6)) & hit & ~np.isin(cls, ["swimming_pool", "wastewater"])
    canvas.polygons(g[poly], 255)
    n = int(poly.sum())
    for c, w in CANAL_W.items():
        m = (tid == 1) & hit & (cls == c)
        if w >= min_width and m.any():
            canvas.polygons(shapely.buffer(g[m], w / 2, cap_style="flat"), 255)
            n += int(m.sum())
    return n


def roads(fr, canvas, classes):
    t = pq.read_table(os.path.join(OV, "segment.parquet"), columns=["subtype", "class", "road_flags", "geometry"])
    t = t.filter(pc.and_(pc.equal(t["subtype"], "road"), pc.is_in(t["class"], value_set=__import__("pyarrow").array(classes))))
    flags = t["road_flags"].to_pylist()
    ok = np.array([not (f and any({"is_tunnel", "is_indoor"} & set(x["values"] or []) for x in f)) for f in flags])
    g = to_en(fr, shapely.from_wkb(t["geometry"].to_numpy(zero_copy_only=False)))
    cls = np.array(t["class"].to_pylist(), dtype=object)
    hit = shapely.intersects(g, canvas.clip) & ok
    for c in classes:
        m = hit & (cls == c)
        if m.any():
            canvas.polygons(shapely.buffer(g[m], ROAD_W[c] / 2, cap_style="round"), ASPHALT - 18)
    return int(hit.sum())


def rect(end, s0, s1, c0, c1):
    """A rectangle on a runway: s along the landing direction from the threshold, c across."""
    d, thr = end["dir"], end["thr"]
    r = np.array([d[1], -d[0]])
    return shapely.Polygon([thr + d * s + r * c for s, c in ((s0, c0), (s1, c0), (s1, c1), (s0, c1))])


def pavement(A, canvas, with_paint):
    for a in A.aprons:
        canvas.polygons([shapely.Polygon(a["xy"]).buffer(0)], CONCRETE)
    for t in A.taxiways:
        canvas.polygons([shapely.LineString(t["xy"]).buffer(t["width"] / 2 + (2.0 if t["lane"] else 4.0), cap_style="round")],
                        CONCRETE if t["lane"] else ASPHALT)
    for r in A.runways:
        canvas.polygons([shapely.LineString([r["a"], r["b"]]).buffer(r["width"] / 2 + 7.5, cap_style="flat")], ASPHALT)
    if not with_paint:
        return None
    paint = Canvas(canvas.box)
    for r in A.runways:
        W, L = r["width"], r["length"]
        ax = r["axis"]
        side = np.array([ax[1], -ax[0]])
        for c in (W / 2 - 1.2, -W / 2 + 1.2):          # side stripes
            paint.polygons([shapely.LineString([r["a"] + side * c, r["b"] + side * c]).buffer(0.7, cap_style="flat")], 255)
        for s in np.arange(60.0, L - 60, 50.0):         # centre line: 30 m of paint, 20 m of gap
            paint.polygons([shapely.LineString([r["a"] + ax * s, r["a"] + ax * (s + 30)]).buffer(0.6, cap_style="flat")], 255)
        for end in r["ends"]:
            paint.polygons([rect(end, 6, 36, -W / 2 + 3, -1.5), rect(end, 6, 36, 1.5, W / 2 - 3)], 128)   # the piano keys
            paint.polygons([rect(end, 400, 460, 9, 18), rect(end, 400, 460, -18, -9)], 255)               # aiming point
            for s in (150, 300, 600, 750, 900):                                                           # touchdown zone
                paint.polygons([rect(end, s, s + 22.5, 9, 15), rect(end, s, s + 22.5, -15, -9)], 150)
    return paint.done()


def build(fr, A, box, name, min_canal, road_classes, with_paint):
    w = Canvas(box)
    nw = water(fr, w, min_canal)
    p = Canvas(box)
    nr = roads(fr, p, road_classes)
    paint = pavement(A, p, with_paint)
    R, G = w.done(), p.done()
    B = paint if paint is not None else np.zeros_like(R)
    # (pavement is not water: bridges and the taxiways over the motorway win)
    R = np.where(G > 60, np.minimum(R, 255 - G), R).astype(np.uint8)
    img = Image.fromarray(np.dstack([R, G, B]), "RGB")
    out = os.path.join(DATA, f"ground_{name}.png")
    img.save(out, optimize=True)
    log(f"{name}: {nw} water features, {nr} road segments, water {100 * (R > 127).mean():.1f} %, "
        f"paved {100 * (G > 60).mean():.1f} % -> {out} ({os.path.getsize(out) / 1e3:.0f} kB)")
    return {"file": f"ground_{name}.png", "size": SIZE, "eMin": box[0], "eMax": box[1], "nMin": box[2], "nMax": box[3],
            "metersPerPixel": round((box[1] - box[0]) / SIZE, 2)}


if __name__ == "__main__":
    fr = frame()
    A = Airfield()
    meta = {
        "near": build(fr, A, NEAR_BOX, "near", 1.5, list(ROAD_W), True),
        "far": build(fr, A, FAR_BOX, "far", 12.0, ["motorway", "trunk", "primary", "secondary", "tertiary"], False),
        "channels": "R water, G pavement (110 asphalt, 220 concrete), B white paint",
    }
    with open(os.path.join(CACHE, "ground_meta.json"), "w") as f:
        json.dump(meta, f, indent=1)
