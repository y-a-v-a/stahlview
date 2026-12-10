#!/usr/bin/env python3
"""The airfield as a model: runways with their thresholds, every light on the field, the
taxi network as a graph, the stands. Read by build_lights.py, build_ground.py and
build_airport.py; run directly it prints a summary and draws .cache/schiphol/airfield.png.

Lights. OpenStreetMap has about ten thousand of Schiphol's airfield lights as single nodes
(aeroway=navigationaid: approach, threshold, edge, centre line, touchdown zone, stop bars,
taxiway centre line and edge, PAPI), and the floodlight masts of the aprons. Those are used
where they are; what is not mapped is laid out as ICAO Annex 14 prescribes, on the mapped
runway and taxiway geometry, and only where no mapped light of that sort is near.

Most airfield lights are aimed: at the pilot on the approach, along the runway, along the
taxiway. The eye of this piece never leaves the tower, so what it gets of each beam is
worked out here, once, and written into the light's weight.
"""
import math
import os

import numpy as np
from scipy.spatial import cKDTree

from fetch_osm import load
from region import CACHE, SEED, frame, log

# ---- light kinds (the first seventeen are those of Los Angeles; see DATA_FORMAT.md) ----
K_RWY_EDGE, K_TWY_EDGE, K_APRON = 12, 13, 14
K_TWY_CL, K_TWY_CL_Y, K_RWY_CL, K_APPROACH, K_RED, K_THRESHOLD = 17, 18, 19, 20, 21, 22
K_GUARD, K_PAPI, K_SIGN, K_GREENHOUSE, K_FLASH, K_OBSTACLE, K_STOPBAR = 23, 24, 25, 26, 27, 28, 29

RUNWAYS = {  # name -> designators (OSM carries them on some of the ways only)
    "Polderbaan": ("18R", "36L"), "Zwanenburgbaan": ("18C", "36C"), "Aalsmeerbaan": ("18L", "36R"),
    "Kaagbaan": ("06", "24"), "Buitenveldertbaan": ("09", "27"), "Oostbaan": ("04", "22"),
}
# approach lighting per landing direction: 3 = precision, category II/III (900 m, red side rows,
# touchdown zone), 1 = simple (420 m), 0 = none (18L and 36L are never landed on)
APPROACH = {"18R": 3, "18C": 3, "36R": 3, "06": 3, "27": 3, "36C": 3, "22": 1, "09": 1, "24": 1, "04": 1,
            "36L": 0, "18L": 0}
# the runways in use tonight (south-westerly wind): sequenced flashers run on these approaches
LANDING = ("18R", "18C")
# when each system is switched on, as the tower does it at dusk: 0 = first … 1 = last
SWITCH = {"Polderbaan": 0.10, "Kaagbaan": 0.22, "Zwanenburgbaan": 0.34, "Aalsmeerbaan": 0.46,
          "Buitenveldertbaan": 0.58, "Oostbaan": 0.70}


def unit(v):
    v = np.asarray(v, float)
    return v / (np.hypot(*v) or 1.0)


def bearing(v):
    """Compass bearing (deg) of a vector (e, n)."""
    return math.degrees(math.atan2(v[0], v[1])) % 360.0


class Lights:
    def __init__(self):
        self.rows = []  # e, n, h (dm), kind, gain (1 = full), group (0..1), phase (0..1)

    def add(self, e, n, kind, h=0.0, gain=1.0, group=0.5, phase=None, rng=None):
        e = np.atleast_1d(np.asarray(e, float))
        n = np.atleast_1d(np.asarray(n, float))
        m = e.size
        ph = (rng.random(m) if rng is not None else np.full(m, 0.5)) if phase is None else np.broadcast_to(phase, (m,))
        self.rows.append(np.c_[e, n, np.broadcast_to(h, (m,)), np.full(m, kind), np.broadcast_to(gain, (m,)),
                               np.broadcast_to(group, (m,)), ph])

    def table(self):
        return np.concatenate(self.rows) if self.rows else np.zeros((0, 7))


def beam(e, n, az, floor, power=4.0, both=False):
    """What the tower (the origin) sees of a light at (e, n) aimed along compass bearing az."""
    to_eye = np.degrees(np.arctan2(-np.asarray(e, float), -np.asarray(n, float)))
    c = np.cos(np.radians(to_eye - az))
    c = np.abs(c) if both else np.maximum(c, 0.0)
    return floor + (1.0 - floor) * c ** power


class Airfield:
    def __init__(self):
        self.fr = frame()
        osm = load()
        self.timestamp = osm["timestamp"]
        self.el = osm["elements"]
        self.rng = np.random.default_rng([SEED, 100])
        self._runways()
        self._taxiways()
        self._stands()
        self._mapped_lights()
        self._fill_lights()

    def en(self, lonlat):
        a = np.asarray(lonlat, float).reshape(-1, 2)
        e, n = self.fr.en(a[:, 0], a[:, 1])
        return np.c_[e, n]

    def by(self, aeroway, t=None):
        return [e for e in self.el if e["tags"].get("aeroway") == aeroway and (t is None or e["t"] == t)]

    # ------------------------------------------------------------------ runways
    def _runways(self):
        ways = {}
        for w in self.by("runway", "w"):
            name = w["tags"].get("name")
            if name in RUNWAYS:
                ways.setdefault(name, []).append(w)
        self.runways = []
        self.runway_nodes = {}  # osm node id -> runway index
        for name, (lo, hi) in RUNWAYS.items():
            ws = ways[name]
            main = max((w for w in ws if w["tags"].get("runway") != "displaced_threshold"), key=lambda w: len(w["g"]))
            pts = np.concatenate([self.en(w["g"]) for w in ws])
            m = self.en(main["g"])
            ax = unit(m[-1] - m[0])
            s = (pts - m[0]) @ ax
            p0, p1 = m[0] + ax * s.min(), m[0] + ax * s.max()      # the ends of the pavement
            t0, t1 = m[0], m[-1]                                    # the landing thresholds
            width = float(main["tags"].get("width", 45))
            ends = []
            for thr, pav, d in ((t0, p0, ax), (t1, p1, -ax)):
                hdg = bearing(d)
                des = min((lo, hi), key=lambda x: abs((int(x[:2]) * 10 - hdg + 180) % 360 - 180))
                ends.append({"des": des, "thr": thr, "pav": pav, "dir": d, "hdg": hdg, "approach": APPROACH[des]})
            ends.sort(key=lambda x: x["des"] != lo)
            r = {"name": name, "ref": f"{lo}/{hi}", "ends": ends, "width": width, "length": float(s.max() - s.min()),
                 "a": ends[0]["pav"], "b": ends[1]["pav"], "axis": unit(ends[1]["pav"] - ends[0]["pav"]),
                 "switch": SWITCH[name]}
            for w in ws:
                for nid in w["nodes"]:
                    self.runway_nodes[nid] = len(self.runways)
            self.runways.append(r)

    def runway_coords(self, r, p):
        """Along (from end a) and across (to the right of a->b) coordinates of points p."""
        d = np.asarray(p, float).reshape(-1, 2) - r["a"]
        ax = r["axis"]
        return d @ ax, d[:, 0] * ax[1] - d[:, 1] * ax[0]

    def nearest_runway(self, p, reach=1300.0, lateral=120.0):
        """Index of the runway whose strip (with its approaches) each point lies in, or -1."""
        p = np.asarray(p, float).reshape(-1, 2)
        best = np.full(len(p), -1)
        bl = np.full(len(p), np.inf)
        for i, r in enumerate(self.runways):
            s, c = self.runway_coords(r, p)
            m = (s > -reach) & (s < r["length"] + reach) & (np.abs(c) < lateral) & (np.abs(c) < bl)
            best[m] = i
            bl[m] = np.abs(c[m])
        return best

    # ------------------------------------------------------------------ taxiways
    def _taxiways(self):
        self.taxiways = []
        for w in self.by("taxiway", "w") + self.by("taxilane", "w"):
            if len(w["g"]) < 2:
                continue
            self.taxiways.append({"id": w["id"], "nodes": w["nodes"], "xy": self.en(w["g"]), "ref": w["tags"].get("ref"),
                                  "lane": w["tags"]["aeroway"] == "taxilane",
                                  "width": float(w["tags"].get("width", 23) or 23)})
        self.holds = []
        for nd in self.by("holding_position", "n"):
            self.holds.append({"id": nd["id"], "xy": self.en(nd["p"])[0], "type": nd["tags"].get("holding_position:type"),
                               "ref": nd["tags"].get("ref")})
        self.aprons = []
        for a in self.by("apron"):
            rings = [a["g"]] if a["t"] == "w" else a.get("rings", [])
            for g in rings:
                if len(g) >= 4:
                    self.aprons.append({"name": a["tags"].get("name"), "xy": self.en(g)})

    # ------------------------------------------------------------------ stands
    def _stands(self):
        self.stands = []
        seen = set()
        for w in self.by("parking_position", "w"):
            ref = w["tags"].get("ref")
            if not ref or len(w["g"]) < 2:
                continue
            xy = self.en(w["g"])
            if np.hypot(*np.diff(xy, axis=0).T).sum() < 15:
                continue
            # several lead-in lines can serve one stand (a wide-body centre line and two
            # narrow-body ones beside it): keep the longest per ref
            self.stands.append({"ref": ref, "id": w["id"], "nodes": w["nodes"], "xy": xy})
        best = {}
        for s in self.stands:
            L = np.hypot(*np.diff(s["xy"], axis=0).T).sum()
            if s["ref"] not in best or L > best[s["ref"]][0]:
                best[s["ref"]] = (L, s)
        self.stand_lines = self.stands
        self.stands = [v[1] for v in best.values()]
        self.stand_nodes = [{"ref": nd["tags"].get("ref"), "xy": self.en(nd["p"])[0]} for nd in self.by("parking_position", "n")
                            if nd["tags"].get("ref") not in best and nd["tags"].get("ref") not in seen]

    # ------------------------------------------------------------------ lights: as mapped
    def _mapped_lights(self):
        L = self.L = Lights()
        rng = self.rng
        nav = [e for e in self.by("navigationaid", "n") if e["tags"].get("navigationaid")]
        P = self.en([e["p"] for e in nav])
        typ = np.array([e["tags"]["navigationaid"] for e in nav])
        col = np.array([e["tags"].get("light:colour", "") for e in nav])
        dirs = np.array([float(e["tags"]["light:direction"]) if e["tags"].get("light:direction", "").replace(".", "").isdigit()
                         else np.nan for e in nav])
        rw = self.nearest_runway(P)
        self.mapped = {t: P[typ == t] for t in np.unique(typ)}
        self.mapped_tree = {t: cKDTree(p) for t, p in self.mapped.items()}
        grp = np.array([self.runways[i]["switch"] if i >= 0 else 0.5 for i in rw])
        # a light without a mapped direction is aimed along its runway, away from the runway's
        # middle (approach, threshold, end: at the aircraft arriving over that end)
        az = dirs.copy()
        for i in np.where(np.isnan(az) & (rw >= 0))[0]:
            r = self.runways[rw[i]]
            s, _ = self.runway_coords(r, P[i])
            az[i] = bearing(-r["axis"] if s[0] < r["length"] / 2 else r["axis"])
        az = np.nan_to_num(az)
        e, n = P[:, 0], P[:, 1]

        def put(m, kind, h, gain, group=None, phase=None):
            if m.any():
                L.add(e[m], n[m], kind, h[m] if np.ndim(h) else h, gain[m] if np.ndim(gain) else gain,
                      grp[m] if group is None else group, phase, rng)

        white = col != "red"
        put((typ == "rwe") & white, K_RWY_EDGE, 5, 1.0)
        put((typ == "rwe") & ~white, K_RED, 5, 0.8)
        g = beam(e, n, az, 0.16, 4.0, both=True)                  # inset, shining both ways along the runway
        put((typ == "rwc") & white, K_RWY_CL, 0, g)
        put((typ == "rwc") & ~white, K_RED, 0, g)
        put(typ == "tdz", K_RWY_CL, 0, 0.8 * beam(e, n, az, 0.14, 4.0))
        g = beam(e, n, az, 0.24, 3.0)                              # elevated: seen from behind as a glint
        hs = np.zeros(len(e))                                      # approach masts rise away from the threshold
        for i in np.where((typ == "als") & (rw >= 0))[0]:
            r = self.runways[rw[i]]
            s, _ = self.runway_coords(r, P[i])
            out = max(-s[0], s[0] - r["length"], 0.0)
            hs[i] = 6 + 34 * min(out / 900.0, 1.0)
        put((typ == "als") & white, K_APPROACH, hs, g)
        put((typ == "als") & ~white, K_RED, hs, 0.8 * g)
        put((typ == "rwt") & (col == "green"), K_THRESHOLD, 3, beam(e, n, az, 0.22, 3.0))
        put((typ == "rwt") & (col == "red"), K_RED, 3, beam(e, n, az, 0.22, 3.0))
        put(typ == "rel", K_RED, 3, beam(e, n, az, 0.22, 3.0))
        put(typ == "sbl", K_STOPBAR, 0, beam(e, n, az, 0.22, 3.0), group=0.8)
        put(typ == "papi", K_PAPI, 8, 1.0)
        put((typ == "txc") & (col != "yellow"), K_TWY_CL, 0, 1.0, group=0.8)
        put((typ == "txc") & (col == "yellow"), K_TWY_CL_Y, 0, 1.0, group=0.8)
        put(typ == "txe", K_TWY_EDGE, 4, 1.0, group=0.8)
        self.n_mapped = len(P)

        # floodlight masts of the aprons, and what else stands tall on the field
        masts, obstacles = [], []
        for nd in self.el:
            t = nd["tags"]
            if nd["t"] != "n" or t.get("man_made") not in ("mast", "tower"):
                continue
            p = self.en(nd["p"])[0]
            try:
                h = float(t.get("height", "nan"))
            except ValueError:
                h = float("nan")
            if t.get("tower:type") == "lighting":
                masts.append(p)
            elif t.get("tower:type") in ("communication", "radar_station", "radar") or (h == h and h >= 20):
                obstacles.append((p[0], p[1], h if h == h else 30.0))
        self.masts = np.array(masts).reshape(-1, 2)
        self.obstacles = np.array(obstacles).reshape(-1, 3)

    def unmapped(self, typ, e, n, radius):
        """Which of the points have no mapped light of this type within radius."""
        t = self.mapped_tree.get(typ)
        if t is None:
            return np.ones(len(e), bool)
        d, _ = t.query(np.c_[e, n])
        return d > radius

    # ------------------------------------------------------------------ lights: to the standard
    def _fill_lights(self):
        L, rng = self.L, self.rng
        self.generated = {}

        def note(k, m):
            self.generated[k] = self.generated.get(k, 0) + int(m)

        for r in self.runways:
            ax, W, LEN, sw = r["axis"], r["width"], r["length"], r["switch"]
            right = np.array([ax[1], -ax[0]])
            at = lambda s, c: (r["a"][0] + ax[0] * s + right[0] * c, r["a"][1] + ax[1] * s + right[1] * c)
            az0 = bearing(ax)
            # edge lights, 60 m apart, 1.5 m outside the pavement
            s = np.arange(0.0, LEN + 1, 60.0)
            for c in (W / 2 + 1.5, -W / 2 - 1.5):
                e, n = at(s, np.full(len(s), c))
                m = self.unmapped("rwe", e, n, 35.0)
                L.add(e[m], n[m], K_RWY_EDGE, 5, 1.0, sw, None, rng)
                note("rwe", m.sum())
            # centre line, 15 m apart: white, red and white alternating over the last 900 m,
            # red over the last 300 m — as the pilot rolling toward that end sees it
            s = np.arange(7.5, LEN, 15.0)
            e, n = at(s, np.zeros(len(s)))
            m = self.unmapped("rwc", e, n, 10.0)
            to_end = np.minimum(s, LEN - s)
            red = (to_end < 300) | ((to_end < 900) & ((np.round(s / 15) % 2) == 0))
            g = beam(e, n, az0, 0.16, 4.0, both=True)
            L.add(e[m & ~red], n[m & ~red], K_RWY_CL, 0, g[m & ~red], sw, None, rng)
            L.add(e[m & red], n[m & red], K_RED, 0, 0.7 * g[m & red], sw, None, rng)
            note("rwc", m.sum())
            for k, end in enumerate(r["ends"]):
                d = end["dir"]                       # the direction of landing over this end
                rt = np.array([d[1], -d[0]])
                thr = end["thr"]
                P = lambda s, c: (thr[0] + d[0] * np.asarray(s, float) + rt[0] * np.asarray(c, float),
                                  thr[1] + d[1] * np.asarray(s, float) + rt[1] * np.asarray(c, float))
                back = bearing(-d)                   # these lights look at the aircraft on the approach
                cat = end["approach"]
                # threshold: a green bar across the runway, wing bars beside it
                c = np.r_[np.arange(-W / 2, W / 2 + 0.1, 3.0), W / 2 + 3 + np.arange(5) * 2.5, -W / 2 - 3 - np.arange(5) * 2.5]
                e, n = P(np.zeros(len(c)), c)
                m = self.unmapped("rwt", e, n, 25.0) if cat else np.zeros(len(c), bool)
                L.add(e[m], n[m], K_THRESHOLD, 3, beam(e[m], n[m], back, 0.22, 3.0), sw, None, rng)
                note("rwt", m.sum())
                # runway end: red, across the far end of the pavement, facing down the runway
                c = np.arange(-W / 2, W / 2 + 0.1, 6.0)
                e, n = end["pav"][0] + rt[0] * c, end["pav"][1] + rt[1] * c
                m = self.unmapped("rel", e, n, 40.0) & self.unmapped("rwt", e, n, 12.0)
                L.add(e[m], n[m], K_RED, 3, beam(e[m], n[m], bearing(d), 0.22, 3.0), sw, None, rng)
                note("rel", m.sum())
                if cat == 3:
                    # touchdown zone: barrettes of three either side of the centre line, 30 m apart, 900 m
                    s = np.repeat(np.arange(30.0, 901, 30.0), 6)
                    c = np.tile([9.0, 10.5, 12.0, -9.0, -10.5, -12.0], len(s) // 6)
                    e, n = P(s, c)
                    m = self.unmapped("tdz", e, n, 40.0)
                    L.add(e[m], n[m], K_RWY_CL, 0, 0.8 * beam(e[m], n[m], back, 0.14, 4.0), sw, None, rng)
                    note("tdz", m.sum())
                if cat:
                    # approach: centre-line barrettes every 30 m, crossbars, and for category II/III
                    # the red side rows over the inner 270 m
                    reach = 900.0 if cat == 3 else 420.0
                    s0 = np.arange(30.0, reach + 1, 30.0)
                    S, C, R = [np.repeat(s0, 3)], [np.tile([-1.5, 0.0, 1.5], len(s0))], [np.zeros(len(s0) * 3, bool)]
                    for sb, half in ((300.0, 15.0), (150.0, 11.0)) if cat == 3 else ((300.0, 15.0),):
                        cb = np.r_[np.arange(4.5, half + 0.1, 1.5), -np.arange(4.5, half + 0.1, 1.5)]
                        S.append(np.full(len(cb), sb)); C.append(cb); R.append(np.zeros(len(cb), bool))
                    if cat == 3:
                        sr = np.repeat(np.arange(30.0, 271, 30.0), 6)
                        S.append(sr); C.append(np.tile([9.0, 10.5, 12.0, -9.0, -10.5, -12.0], len(sr) // 6)); R.append(np.ones(len(sr), bool))
                    S, C, R = np.concatenate(S), np.concatenate(C), np.concatenate(R)
                    e, n = P(-S, C)
                    m = self.unmapped("als", e, n, 60.0)
                    g = beam(e, n, back, 0.24, 3.0)
                    h = 6 + 34 * S / 900.0
                    L.add(e[m & ~R], n[m & ~R], K_APPROACH, h[m & ~R], g[m & ~R], sw, None, rng)
                    L.add(e[m & R], n[m & R], K_RED, h[m & R], 0.8 * g[m & R], sw, None, rng)
                    note("als", m.sum())
                    if not self.unmapped("papi", *[np.atleast_1d(v) for v in P(400.0, -W / 2 - 15)], 250.0)[0]:
                        pass
                    else:
                        e, n = P(np.full(4, 400.0), -W / 2 - 15 - np.arange(4) * 9.0)
                        L.add(e, n, K_PAPI, 8, 1.0, sw, None, rng)
                        note("papi", 4)
                if end["des"] in LANDING:
                    # sequenced flashers, running in toward the threshold twice a second
                    s = np.arange(300.0, 901, 30.0)
                    e, n = P(-s, np.zeros(len(s)))
                    L.add(e, n, K_FLASH, 6 + 34 * s / 900.0, beam(e, n, back, 0.3, 2.0), sw, (900.0 - s) / 660.0)
                    note("flash", len(s))

        # taxiways: green centre line where none is mapped (15 m apart, half that in the bends),
        # yellow alternating with green where a taxiway leaves a runway; blue edges
        E, N, Y, AZ = [], [], [], []
        BE, BN = [], []
        for t in self.taxiways:
            xy = t["xy"]
            seg = np.hypot(*np.diff(xy, axis=0).T)
            cum = np.r_[0, np.cumsum(seg)]
            if cum[-1] < 8:
                continue
            s = np.arange(7.5, cum[-1], 15.0)
            j = np.clip(np.searchsorted(cum, s, side="right") - 1, 0, len(seg) - 1)
            f = (s - cum[j]) / np.maximum(seg[j], 1e-6)
            p = xy[j] + (xy[j + 1] - xy[j]) * f[:, None]
            tang = (xy[j + 1] - xy[j]) / np.maximum(seg[j], 1e-6)[:, None]
            E.append(p[:, 0]); N.append(p[:, 1]); AZ.append(np.degrees(np.arctan2(tang[:, 0], tang[:, 1])))
            Y.append((np.arange(len(s)) % 2) == 1)
            if not t["lane"]:
                sb = np.arange(20.0, cum[-1], 50.0)
                j = np.clip(np.searchsorted(cum, sb, side="right") - 1, 0, len(seg) - 1)
                f = (sb - cum[j]) / np.maximum(seg[j], 1e-6)
                p = xy[j] + (xy[j + 1] - xy[j]) * f[:, None]
                tang = (xy[j + 1] - xy[j]) / np.maximum(seg[j], 1e-6)[:, None]
                for sgn in (1.0, -1.0):
                    off = sgn * (t["width"] / 2 + 1.5)
                    BE.append(p[:, 0] + tang[:, 1] * off); BN.append(p[:, 1] - tang[:, 0] * off)
        e, n, y, az = map(np.concatenate, (E, N, Y, AZ))
        # (not on the runways themselves, where taxiways are mapped across them)
        rwi = self.nearest_runway(np.c_[e, n], reach=0.0, lateral=1e9)
        off = np.full(len(e), np.inf)
        for i, r in enumerate(self.runways):
            s, c = self.runway_coords(r, np.c_[e, n])
            inside = (s > 0) & (s < r["length"])
            off = np.where(inside, np.minimum(off, np.abs(c)), off)
        m = self.unmapped("txc", e, n, 11.0) & (off > 12.0)
        # thin out where several mapped ways run on top of each other
        if m.any():
            idx = np.where(m)[0]
            tree = cKDTree(np.c_[e[idx], n[idx]])
            drop = np.zeros(len(idx), bool)
            for a, b in tree.query_pairs(6.0):
                if not drop[a]:
                    drop[b] = True
            m[idx[drop]] = False
        g = beam(e, n, az, 0.55, 2.0, both=True)
        yel = m & y & (off < 95.0)
        L.add(e[m & ~yel], n[m & ~yel], K_TWY_CL, 0, g[m & ~yel], 0.8, None, rng)
        L.add(e[yel], n[yel], K_TWY_CL_Y, 0, g[yel], 0.8, None, rng)
        note("txc", m.sum())
        e, n = np.concatenate(BE), np.concatenate(BN)
        off = np.full(len(e), np.inf)
        for i, r in enumerate(self.runways):
            s, c = self.runway_coords(r, np.c_[e, n])
            off = np.where((s > -60) & (s < r["length"] + 60), np.minimum(off, np.abs(c)), off)
        m = self.unmapped("txe", e, n, 45.0) & (off > r["width"] / 2 + 8)
        L.add(e[m], n[m], K_TWY_EDGE, 4, 1.0, 0.8, None, rng)
        note("txe", m.sum())

        # holding positions: a red stop bar across the taxiway where none is mapped, and the
        # runway guard lights, a pair of alternately flashing yellows either side
        segs = []
        for t in self.taxiways:
            xy = t["xy"]
            mid = (xy[1:] + xy[:-1]) / 2
            d = xy[1:] - xy[:-1]
            for q, dd in zip(mid, d):
                segs.append((q[0], q[1], dd[0], dd[1], t["width"]))
        segs = np.array(segs)
        stree = cKDTree(segs[:, :2])
        for hp in self.holds:
            if hp["type"] not in ("runway", None) or (hp["ref"] or "").startswith("NO"):
                continue
            dist, j = stree.query(hp["xy"])
            if dist > 60:
                continue
            tg = unit(segs[j, 2:4])
            nr = np.array([tg[1], -tg[0]])
            w = segs[j, 4]
            # the bar faces the aircraft holding short: away from the nearest runway
            ri = self.nearest_runway(hp["xy"], reach=200.0, lateral=400.0)[0]
            if ri < 0:
                continue
            r = self.runways[ri]
            _, c = self.runway_coords(r, hp["xy"])
            away = np.array([r["axis"][1], -r["axis"][0]]) * np.sign(c[0])
            face = bearing(tg if tg @ away > 0 else -tg)
            c = np.arange(-w / 2 + 1.5, w / 2 - 1.4, 3.0)
            e, n = hp["xy"][0] + nr[0] * c, hp["xy"][1] + nr[1] * c
            m = self.unmapped("sbl", e, n, 30.0)
            L.add(e[m], n[m], K_STOPBAR, 0, beam(e[m], n[m], face, 0.22, 3.0), 0.8, None, rng)
            note("sbl", m.sum())
            for sgn in (1.0, -1.0):
                q = hp["xy"] + nr * sgn * (w / 2 + 4.0)
                for k in (0, 1):
                    qq = q + nr * sgn * 0.6 * k
                    L.add(qq[0], qq[1], K_GUARD, 10, float(beam(qq[0], qq[1], face, 0.3, 2.0)), 0.8, 0.25 + 0.5 * k)
                note("guard", 2)

        # stands: the docking display at the nose end of each lead-in line, and a lamp or two
        # of the jet bridge beside it
        for s in self.stand_lines:
            xy = s["xy"]
            nose = xy[-1] if self.entry_end(s) == 0 else xy[0]
            tail = xy[0] if self.entry_end(s) == 0 else xy[-1]
            d = unit(nose - tail)
            q = nose + d * 9.0
            L.add(q[0], q[1], K_SIGN, 55, 1.0, 0.9, None, rng)
        note("stand displays", len(self.stand_lines))

        # obstacle lights on the masts and radar towers of the field
        for e, n, h in self.obstacles:
            L.add(e, n, K_OBSTACLE, h * 10, 1.0, 0.3, None, rng)
        note("obstacle", len(self.obstacles))

    def entry_end(self, s):
        """0 if the stand's line is drawn from the taxilane inward, 1 if the other way: the entry
        is the end that touches the taxi network (or, failing that, lies nearer to it)."""
        if not hasattr(self, "_twy_nodes"):
            self._twy_nodes = {nid for t in self.taxiways for nid in t["nodes"]}
            self._twy_tree = cKDTree(np.concatenate([t["xy"] for t in self.taxiways]))
        a, b = s["nodes"][0] in self._twy_nodes, s["nodes"][-1] in self._twy_nodes
        if a != b:
            return 0 if a else 1
        da, _ = self._twy_tree.query(s["xy"][0])
        db, _ = self._twy_tree.query(s["xy"][-1])
        return 0 if da <= db else 1


NAMES = {12: "runway edge", 13: "taxiway edge", 14: "apron flood", 17: "taxiway centre", 18: "taxiway centre (yellow)",
         19: "runway centre / touchdown", 20: "approach", 21: "red", 22: "threshold", 23: "runway guard", 24: "papi",
         25: "sign / stand", 27: "sequenced flasher", 28: "obstacle", 29: "stop bar"}

if __name__ == "__main__":
    A = Airfield()
    log(f"OSM extract of {A.timestamp}")
    for r in A.runways:
        log(f"  {r['ref']:8s} {r['name']:18s} {r['length']:.0f} x {r['width']:.0f} m   " +
            "   ".join(f"{e['des']}: thr ({e['thr'][0]:.0f}, {e['thr'][1]:.0f}) hdg {e['hdg']:.0f}°" for e in r["ends"]))
    T = A.L.table()
    log(f"taxiways {len(A.taxiways)}, holding positions {len(A.holds)}, stands {len(A.stands)} "
        f"(+{len(A.stand_nodes)} as points), aprons {len(A.aprons)}, masts {len(A.masts)}, obstacles {len(A.obstacles)}")
    log(f"lights: {A.n_mapped} mapped, generated {A.generated}")
    for k in sorted(set(T[:, 3].astype(int))):
        log(f"  {k:2d} {NAMES.get(k, '?'):28s} {(T[:, 3] == k).sum():6d}   mean gain {T[T[:, 3] == k, 4].mean():.2f}")
    # a picture to check it by
    from PIL import Image, ImageDraw
    S, half = 3000, 7200.0
    img = Image.new("RGB", (S, S), (6, 8, 12))
    dr = ImageDraw.Draw(img)
    px = lambda p: [(float((q[0] + half) / (2 * half) * S), float((half - (q[1] - 1500.0)) / (2 * half) * S)) for q in np.asarray(p).reshape(-1, 2)]
    for a in A.aprons:
        dr.polygon(px(a["xy"]), fill=(26, 28, 34))
    for r in A.runways:
        dr.line(px([r["a"], r["b"]]), fill=(44, 46, 52), width=max(2, int(r["width"] / (2 * half) * S)))
    for t in A.taxiways:
        dr.line(px(t["xy"]), fill=(40, 44, 40) if not t["lane"] else (36, 36, 48), width=2)
    for s in A.stand_lines:
        dr.line(px(s["xy"]), fill=(70, 60, 30), width=1)
    COL = {12: (255, 240, 210), 13: (60, 90, 255), 17: (40, 255, 120), 18: (255, 200, 40), 19: (255, 255, 255), 20: (255, 250, 230),
           21: (255, 40, 30), 22: (40, 255, 90), 23: (255, 190, 0), 24: (255, 120, 120), 25: (255, 170, 60), 27: (200, 220, 255),
           28: (255, 0, 0), 29: (255, 30, 60)}
    for e, n, h, k, g, grp, ph in T:
        (x, y), = px([e, n])
        c = tuple(int(v * (0.35 + 0.65 * g)) for v in COL.get(int(k), (255, 0, 255)))
        dr.point((x, y), fill=c)
    for p in A.masts:
        (x, y), = px(p)
        dr.ellipse((x - 3, y - 3, x + 3, y + 3), outline=(255, 230, 160))
    out = os.path.join(CACHE, "airfield.png")
    img.save(out)
    log(out)
