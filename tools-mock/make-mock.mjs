// Plausible fake data in exactly the format of tools/DATA_FORMAT.md, so the
// renderer can be developed before the real pipeline output exists.
//   node tools-mock/make-mock.mjs [outDir=data-mock]
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const OUT = process.argv[2] || 'data-mock';
mkdirSync(OUT, { recursive: true });

// ---------- seeded RNG / noise ----------
let seed = 0x9e3779b9;
function rnd() { // mulberry32
  seed |= 0; seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
}
function hash2(x, y) {
  let h = Math.imul(x | 0, 374761393) + Math.imul(y | 0, 668265263);
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  return ((h ^ (h >>> 16)) >>> 0) / 4294967296;
}
function vnoise(x, y) {
  const xi = Math.floor(x), yi = Math.floor(y), xf = x - xi, yf = y - yi;
  const u = xf * xf * (3 - 2 * xf), v = yf * yf * (3 - 2 * yf);
  const a = hash2(xi, yi), b = hash2(xi + 1, yi), c = hash2(xi, yi + 1), d = hash2(xi + 1, yi + 1);
  return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v;
}
function fbm(x, y, oct = 4) {
  let s = 0, a = 0.5, f = 1;
  for (let i = 0; i < oct; i++) { s += a * vnoise(x * f, y * f); f *= 2.03; a *= 0.5; }
  return s;
}
const clamp01 = (x) => Math.max(0, Math.min(1, x));
const smooth = (a, b, x) => { const t = clamp01((x - a) / (b - a)); return t * t * (3 - 2 * t); };

// ---------- terrain ----------
// Coastline polygon (land inside). Rough Santa Monica Bay / Palos Verdes / San Pedro Bay.
const coast = [
  [-60000, -6500], [-28000, -7800], [-18000, -8500], [-13500, -9200], [-11700, -10100], [-12700, -12500],
  [-9500, -15500], [-6400, -17800], [-3700, -23900], [-1900, -28900], [-2500, -33000], [-4600, -36700],
  [-1000, -40000], [3700, -41100], [9200, -41000], [12000, -39000], [16600, -37800], [24800, -40000],
  [45000, -52000], [90000, -70000], [90000, 30000], [-60000, 30000],
];
function inPoly(x, y, poly) {
  let inside = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const [xi, yi] = poly[i], [xj, yj] = poly[j];
    if ((yi > y) !== (yj > y) && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}
function coastDist(x, y) {
  let best = 1e12;
  for (let i = 0; i < 19; i++) {
    const [ax, ay] = coast[i], [bx, by] = coast[i + 1];
    const dx = bx - ax, dy = by - ay;
    const t = clamp01(((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy));
    const ex = ax + t * dx - x, ey = ay + t * dy - y;
    best = Math.min(best, ex * ex + ey * ey);
  }
  return Math.sqrt(best);
}
// Hill profile across the Santa Monica Mountains, as a function of a wobbled northing.
const prof = [[-30000, 15], [-20000, 30], [-8000, 55], [-1500, 75], [-900, 88], [-600, 120], [-300, 180], [0, 240],
  [400, 300], [1200, 380], [2500, 470], [4000, 420], [6000, 230], [12000, 250], [30000, 300]];
function profile(n) {
  if (n <= prof[0][0]) return prof[0][1];
  for (let i = 1; i < prof.length; i++) if (n < prof[i][0]) {
    const [a, va] = prof[i - 1], [b, vb] = prof[i];
    const t = (n - a) / (b - a); return va + (vb - va) * (t * t * (3 - 2 * t));
  }
  return prof[prof.length - 1][1];
}
function gauss(x, y, cx, cy, rx, ry) { const dx = (x - cx) / rx, dy = (y - cy) / ry; return Math.exp(-(dx * dx + dy * dy)); }

function rawElev(e, n) {
  // Catalina island
  const ce = e + 4600, cn = n + 80000, ang = 0.32;
  const ue = (ce * Math.cos(ang) + cn * Math.sin(ang)) / 17000, un = (-ce * Math.sin(ang) + cn * Math.cos(ang)) / 4500;
  const ci = 1 - (ue * ue + un * un);
  if (ci > -0.15 && !inPoly(e, n, coast)) {
    return ci > 0 ? 640 * Math.pow(ci, 0.7) * (0.75 + 0.5 * fbm(e / 3000, n / 3000)) : -30 + 200 * ci;
  }
  const land = inPoly(e, n, coast);
  const cd = coastDist(e, n);
  if (!land) return -15 - Math.min(cd * 0.04, 800);
  const wob = 400 * Math.sin(e / 2900) + 250 * Math.sin(e / 1300);
  const eastFade = smooth(16000, 8000, e);
  const p = profile(n + wob * smooth(-3000, -500, n));
  const hillMask = clamp01((p - 90) / 200) * eastFade;
  let h = 25 + (p - 25) * (0.25 + 0.75 * eastFade);
  h += hillMask * (fbm(e / 1400, n / 1400, 5) - 0.5) * 220;
  // gentle basin slope towards the coast, plus a little texture
  h = Math.min(h, h * 0.4 + 0.6 * (8 + cd * 0.004 + 60 * smooth(-30000, -2000, n)) + 2000 * hillMask);
  h += (fbm(e / 5000, n / 5000) - 0.5) * 15;
  h += 140 * gauss(e, n, -5500, -12500, 1800, 1500);                   // Baldwin Hills
  h += 420 * gauss(e, n, -6000, -38500, 6500, 3800) * smooth(0, 1200, cd); // Palos Verdes
  h += 330 * gauss(e, n, 28000, -11000, 9000, 2500);                   // Puente Hills
  h += 120 * gauss(e, n, 4000, -30500, 2500, 1500);                    // Dominguez hills (low)
  // Santa Ana Mountains (SE, beyond the basin)
  const sa = gauss(e, n, 70000, -48000, 14000, 30000) * (0.7 + 0.6 * fbm(e / 6000, n / 6000));
  h += 1600 * sa * smooth(-60000, -20000, n);
  return Math.max(h, 1 + Math.min(cd * 0.01, 4));
}
// Force the origin to 240 m and keep everything continuous.
const ORIGIN_FIX = 240 - rawElev(0, 0);
function elev(e, n) { return rawElev(e, n) + ORIGIN_FIX * Math.exp(-(e * e + n * n) / (450 * 450)); }

function writeTerrain(name, eMin, eMax, nMin, nMax, res) {
  const w = Math.round((eMax - eMin) / res), h = Math.round((nMax - nMin) / res);
  const buf = new Uint16Array(w * h);
  for (let j = 0; j < h; j++) {
    const n = nMax - ((j + 0.5) / h) * (nMax - nMin);
    for (let i = 0; i < w; i++) {
      const e = eMin + ((i + 0.5) / w) * (eMax - eMin);
      buf[j * w + i] = Math.max(0, Math.min(65535, Math.round((elev(e, n) + 200) * 20)));
    }
  }
  writeFileSync(join(OUT, `terrain_${name}.bin`), Buffer.from(buf.buffer));
  return { file: `terrain_${name}.bin`, width: w, height: h, eMin, eMax, nMin, nMax };
}

const LB = { eMin: -32000, eMax: 34000, nMin: -46000, nMax: 6000 };
console.time('terrain');
const tNear = writeTerrain('near', -2500, 2500, -2500, 2500, 15);
const tMid = writeTerrain('mid', LB.eMin, LB.eMax, LB.nMin, LB.nMax, 60);
const tFar = writeTerrain('far', -57700, 80700, -100100, 11100, 250);
console.timeEnd('terrain');

// ---------- lights ----------
const L = []; // [e, n, hDm, kind]
const isLand = (e, n) => elev(e, n) > 0.5;
function keep(e, n) { // distance decimation; returns weight (16 = 1) or 0
  const d = Math.hypot(e, n);
  const p = Math.min(1, Math.pow(5200 / Math.max(d, 1), 0.7));
  return rnd() < p ? Math.min(255, Math.round(16 / p)) : 0;
}
function add(e, n, hDm, kind, decimate = true) {
  if (e < LB.eMin || e > LB.eMax || n < LB.nMin || n > LB.nMax) return;
  if (!isLand(e, n)) return;
  const w = decimate ? keep(e, n) : 16;
  if (w) L.push([e, n, hDm, kind, w]);
}
function urban(e, n) { // 0..1 density of the city at this spot
  const z = elev(e, n);
  if (z < 0.5 || z > 170) return 0;
  if (n > -500 + 300 * Math.sin(e / 2000)) return 0; // hills handled separately
  let u = smooth(0.25, 0.5, fbm(e / 2500 + 7, n / 2500 - 3));   // parks / industrial gaps
  u *= 1 - 0.85 * gauss(e, n, -5500, -12500, 1500, 1200);       // Baldwin Hills oil fields
  u *= 1 - 0.8 * gauss(e, n, -6000, -38500, 4000, 2500);        // PV is greener
  return u;
}
console.time('lights');
// Residential grid: N-S streets every 110 m, E-W every 150 m.
const ART = 805, A0e = -580, A0n = -600;
for (let e = LB.eMin; e < LB.eMax; e += 110) {
  for (let n = LB.nMin; n < -500; n += 45) {
    const jj = e + (rnd() - 0.5) * 6, nn = n + (rnd() - 0.5) * 8;
    if (rnd() < urban(jj, nn)) add(jj, nn, 75 + rnd() * 30, rnd() < 0.2 ? 1 : 0);
  }
}
for (let n = LB.nMin; n < -500; n += 150) {
  for (let e = LB.eMin; e < LB.eMax; e += 50) {
    const jj = e + (rnd() - 0.5) * 8, nn = n + (rnd() - 0.5) * 6;
    if (rnd() < urban(jj, nn)) add(jj, nn, 75 + rnd() * 30, rnd() < 0.2 ? 1 : 0);
  }
}
// Arterials every ~800 m, lit on both sides every ~35 m.
const arterialsNS = [], arterialsEW = [];
for (let e = A0e - ART * 40; e < LB.eMax; e += ART) if (e > LB.eMin) arterialsNS.push(e);
for (let n = A0n; n > LB.nMin; n -= ART) arterialsEW.push(n);
function kindFor(i) { return i % 4 === 0 ? 3 : i % 4 === 2 ? 2 : (i % 8 === 1 ? 4 : 2); }
arterialsNS.forEach((e, i) => {
  const k = kindFor(i + 100);
  for (let n = LB.nMin; n < -560; n += 35) for (const s of [-12, 12]) {
    const ee = e + s + (rnd() - 0.5) * 2, nn = n + (s > 0 ? 17 : 0) + (rnd() - 0.5) * 4;
    if (urban(ee, nn) > 0.05 || rnd() < 0.3) add(ee, nn, 95 + rnd() * 25, k);
  }
});
arterialsEW.forEach((n, i) => {
  const k = i === 0 ? 3 : kindFor(i);
  for (let e = LB.eMin; e < LB.eMax; e += 35) for (const s of [-12, 12]) {
    const ee = e + (s > 0 ? 17 : 0) + (rnd() - 0.5) * 4, nn = n + s + (rnd() - 0.5) * 2;
    if (urban(ee, nn) > 0.05 || rnd() < 0.3) add(ee, nn, 95 + rnd() * 25, k);
  }
});
// Diagonal boulevards (Wilshire-, Venice-, Crenshaw-like).
const diags = [
  [[-11500, -9600], [-4000, -6200], [3000, -5400], [11000, -5600]],
  [[-12500, -12300], [-2000, -9800], [10500, -7800]],
  [[-1500, -9000], [-2500, -15000], [-1800, -26000]],
  [[2500, -5000], [6000, -14000], [9000, -30000]],
];
const lerp = (a, b, t) => a + (b - a) * t;
for (const d of diags) for (let s = 0; s < d.length - 1; s++) {
  const [a, b] = [d[s], d[s + 1]]; const len = Math.hypot(b[0] - a[0], b[1] - a[1]);
  for (let x = 0; x < len; x += 33) {
    const t = x / len, e = lerp(a[0], b[0], t), n = lerp(a[1], b[1], t);
    const nx = -(b[1] - a[1]) / len, ny = (b[0] - a[0]) / len;
    for (const s2 of [-13, 13]) add(e + nx * s2, n + ny * s2, 100, 3);
  }
}
// Signals (two heads per arterial intersection) and commercial clusters around them.
for (const e of arterialsNS) for (const n of arterialsEW) {
  if (urban(e, n) < 0.05) continue;
  const w = keep(e, n); if (!w) continue;
  if (isLand(e, n) && e > LB.eMin && e < LB.eMax) {
    L.push([e + 9, n - 9, 50, 9, w]);
    L.push([e - 9, n + 9, 51, 9, w]); // the second head of a pair: 'h' parity marks the cross street
  }
  const nc = Math.floor(rnd() * 14);
  for (let c = 0; c < nc; c++) add(e + (rnd() - 0.5) * 260, n + (rnd() - 0.5) * 60, 40 + rnd() * 50, 6);
  for (let c = 0; c < nc / 2; c++) add(e + (rnd() - 0.5) * 60, n + (rnd() - 0.5) * 260, 40 + rnd() * 50, 6);
}
// Homes: decimated building centroids.
for (let i = 0; i < 900000; i++) {
  const e = lerp(LB.eMin, LB.eMax, rnd()), n = lerp(LB.nMin, -500, rnd());
  if (rnd() < urban(e, n)) add(e, n, 30 + rnd() * 40, 10);
}
// Hollywood Hills: sparse winding streets and houses on the slopes.
for (let i = 0; i < 260000; i++) {
  const e = lerp(-14000, 14000, rnd()), n = lerp(-1200, 4500, rnd());
  const z = elev(e, n);
  if (z < 60 || z > 420) continue;
  const contour = Math.abs(Math.sin(z / 9 + fbm(e / 500, n / 500) * 6));
  if (contour < 0.12 && rnd() < 0.5 * smooth(0.2, 0.55, fbm(e / 900, n / 900))) {
    if (Math.hypot(e, n) < 60) continue; // not inside the house
    add(e, n, rnd() < 0.5 ? 70 : 35, rnd() < 0.55 ? 10 : 0);
  }
}
// Service / parking lots: dense clusters.
for (let c = 0; c < 2600; c++) {
  const ce = lerp(LB.eMin, LB.eMax, rnd()), cn = lerp(LB.nMin, -800, rnd());
  if (urban(ce, cn) < 0.1) continue;
  const m = 6 + Math.floor(rnd() * 20);
  for (let k = 0; k < m; k++) add(ce + (rnd() - 0.5) * 140, cn + (rnd() - 0.5) * 90, 90, 11);
}
// Towers: downtown, Century City, Koreatown, Westwood, Hollywood.
const clusters = [[11000, -5500, 900, 70, 310], [-4350, -4830, 450, 18, 240], [6800, -5300, 700, 20, 120],
  [-7100, -6200, 500, 14, 140], [2600, -1500, 500, 8, 100], [-200, -9200, 900, 10, 90]];
const landmarks = [];
for (const [cx, cy, r, count, hmax] of clusters) {
  for (let b = 0; b < count; b++) {
    const a = rnd() * Math.PI * 2, rr = r * Math.sqrt(rnd());
    const be = cx + Math.cos(a) * rr, bn = cy + Math.sin(a) * rr;
    const H = Math.min(hmax, 25 + Math.pow(rnd(), 1.8) * hmax);
    const W = 20 + rnd() * 30, D = 20 + rnd() * 30;
    if (H > 250) landmarks.push({ name: 'Mock tower', e: Math.round(be), n: Math.round(bn), height: Math.round(H) });
    const lit = 0.18 + rnd() * 0.35;
    // facades facing the origin: west (-e) if be>0 ... and north (+n) since we look south
    const faces = [];
    faces.push(be > 0 ? [-W / 2, 0, 0, 1, D] : [W / 2, 0, 0, 1, D]); // e-facing facade (span along n)
    faces.push([0, D / 2, 1, 0, W]);                                  // north facade (span along e)
    for (const [ox, oy, sx, sy, span] of faces) {
      for (let f = 3.8; f < H - 2; f += 3.9) for (let c = -span / 2 + 1.5; c < span / 2; c += 3.1) {
        if (rnd() > lit) continue;
        const w = keep(be, bn); if (!w) continue;
        L.push([be + ox + sx * c, bn + oy + sy * c, Math.round(f * 10), 7, w]);
      }
    }
    if (H >= 100) for (const [dx, dy] of [[-1, -1], [1, 1], [1, -1], [-1, 1]]) L.push([be + dx * W / 2, bn + dy * D / 2, Math.round(H * 10 + 20), 8, 16]);
  }
}
// LAX: runways (heading 263), taxiways, aprons.
const rwyDir = [Math.sin(263 * Math.PI / 180), Math.cos(263 * Math.PI / 180)];
const rwys = [[-1120, -18150, 3380], [-1300, -18400, 3100], [-2940, -16500, 2720], [-2700, -16250, 3130]];
for (const [te, tn, len] of rwys) {
  for (let x = 0; x <= len; x += 60) for (const s of [-23, 23]) {
    const e = te + rwyDir[0] * x - rwyDir[1] * s, n = tn + rwyDir[1] * x + rwyDir[0] * s;
    L.push([e, n, 4, 12, 16]);
  }
  for (let x = 0; x <= len; x += 45) for (const s of [-110, 110]) {
    const e = te + rwyDir[0] * x - rwyDir[1] * s, n = tn + rwyDir[1] * x + rwyDir[0] * s;
    if (rnd() < 0.8) L.push([e, n, 4, 13, 16]);
  }
}
for (let i = 0; i < 900; i++) L.push([-3300 + (rnd() - 0.5) * 2600, -17300 + (rnd() - 0.5) * 700, 150, 14, 16]);
// Port of LA / Long Beach and refineries.
for (let c = 0; c < 70; c++) {
  const ce = lerp(8000, 19000, rnd()), cn = lerp(-41000, -37000, rnd());
  for (let k = 0; k < 40; k++) add(ce + (rnd() - 0.5) * 400, cn + (rnd() - 0.5) * 300, 200 + rnd() * 200, 15, false);
}
for (const [ce, cn] of [[2000, -27000], [8000, -31000], [13000, -33500]]) for (let k = 0; k < 500; k++)
  add(ce + (rnd() - 0.5) * 1500, cn + (rnd() - 0.5) * 1000, 100 + rnd() * 300, 15, false);
// Sports fields: stadiums + school fields.
const sports = [[12000, -2900, 160], [7600, -9560, 140], [2850, -16400, 160]];
for (let i = 0; i < 45; i++) sports.push([lerp(-12000, 30000, rnd()), lerp(-35000, -2000, rnd()), 50]);
for (const [ce, cn, r] of sports) { if (!isLand(ce, cn)) continue; for (let k = 0; k < 16; k++) { const a = k / 16 * Math.PI * 2; L.push([ce + Math.cos(a) * r, cn + Math.sin(a) * r * 0.7, 300, 16, 16]); } }
// Freeway fixtures at interchanges.
for (let i = 0; i < 3000; i++) add(lerp(-12000, 30000, rnd()), lerp(-40000, -1000, rnd()), 140, 5);
console.timeEnd('lights');

// shuffle (any prefix = uniform subsample)
for (let i = L.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [L[i], L[j]] = [L[j], L[i]]; }
const lb = new DataView(new ArrayBuffer(L.length * 8));
const counts = {};
L.forEach(([e, n, h, k, w], i) => {
  lb.setUint16(i * 8, Math.round((e - LB.eMin) / (LB.eMax - LB.eMin) * 65535), true);
  lb.setUint16(i * 8 + 2, Math.round((n - LB.nMin) / (LB.nMax - LB.nMin) * 65535), true);
  lb.setUint16(i * 8 + 4, Math.max(0, Math.min(65535, Math.round(h))), true);
  lb.setUint8(i * 8 + 6, k); lb.setUint8(i * 8 + 7, w);
  counts[k] = (counts[k] || 0) + 1;
});
writeFileSync(join(OUT, 'lights.bin'), Buffer.from(lb.buffer));

// ---------- paths ----------
const fw = [
  [[11500, -5200], [8000, -3600], [5200, -2600], [3200, -1200], [2900, 800], [2600, 4500]],     // 101
  [[-11500, -10000], [-6000, -9000], [0, -8800], [6000, -8000], [11000, -7000], [20000, -6500], [33000, -6000]], // 10
  [[-8500, 5800], [-8500, 0], [-7000, -8000], [-4000, -15000], [-2000, -18800], [2000, -26000], [10000, -34000], [25000, -40000]], // 405
  [[10500, -6500], [10200, -14000], [10000, -20000], [9000, -35000], [9200, -39500]],                // 110
  [[-3000, -19200], [5000, -19400], [20000, -19500], [32000, -20000]],                               // 105
  [[13000, -4000], [20000, -10000], [30000, -20000], [33000, -24000]],                               // 5
  [[17000, -8000], [16500, -20000], [16000, -36500]],                                                 // 710
  [[0, -27000], [15000, -27200], [33000, -27500]],                                                     // 91
  [[-9500, -15000], [-6000, -14500], [-3500, -12500]],                                                 // 90
];
function resample(poly, step = 30) {
  const out = [];
  for (let s = 0; s < poly.length - 1; s++) {
    const [a, b] = [poly[s], poly[s + 1]]; const len = Math.hypot(b[0] - a[0], b[1] - a[1]);
    const m = Math.max(1, Math.round(len / step));
    for (let k = 0; k < m; k++) out.push([lerp(a[0], b[0], k / m) + (rnd() - 0.5) * 2, lerp(a[1], b[1], k / m) + (rnd() - 0.5) * 2]);
  }
  out.push(poly[poly.length - 1]);
  return out;
}
const paths = [];
for (const p of fw) paths.push([0, 0, resample(p)]);
arterialsNS.forEach((e, i) => { if (i % 2 === 0 && e > -14000 && e < 30000) paths.push([i % 4 === 0 ? 2 : 3, 0, resample([[e, -700], [e, -38000]])]); });
arterialsEW.forEach((n, i) => { if (i % 2 === 0) paths.push([i % 4 === 0 ? 2 : 3, 0, resample([[-12000, n], [32000, n]])]); });
for (const d of diags) paths.push([1, 0, resample(d)]);
// split long paths to stay < 65535 points and drop off-land points
const PB = { ...LB };
let total = 0;
const parts = [];
for (const [cls, flags, pts] of paths) {
  let cur = [];
  for (const p of pts) {
    const ok = isLand(p[0], p[1]) && p[0] > PB.eMin && p[0] < PB.eMax && p[1] > PB.nMin && p[1] < PB.nMax;
    if (ok) cur.push(p); else { if (cur.length >= 2) parts.push([cls, flags, cur]); cur = []; }
  }
  if (cur.length >= 2) parts.push([cls, flags, cur]);
}
for (const p of parts) total += p[2].length;
const pb = new DataView(new ArrayBuffer(4 + parts.length * 4 + total * 4));
let o = 0; pb.setUint32(o, parts.length, true); o += 4;
for (const [cls, flags, pts] of parts) {
  pb.setUint8(o, cls); pb.setUint8(o + 1, flags); pb.setUint16(o + 2, pts.length, true); o += 4;
  for (const [e, n] of pts) {
    pb.setUint16(o, Math.round((e - PB.eMin) / (PB.eMax - PB.eMin) * 65535), true);
    pb.setUint16(o + 2, Math.round((n - PB.nMin) / (PB.nMax - PB.nMin) * 65535), true); o += 4;
  }
}
writeFileSync(join(OUT, 'paths.bin'), Buffer.from(pb.buffer));

const kinds = ['street_residential', 'street_tertiary', 'street_secondary', 'street_primary', 'street_trunk', 'freeway_fixture',
  'commercial', 'window_tower', 'beacon', 'signal', 'home', 'service', 'runway', 'taxiway', 'apron', 'port', 'sports'];
const meta = {
  origin: { lat: 34.1004, lon: -118.3702, groundElevation: 240.0 },
  house: { footprint: [[-12, 8], [6, 8], [6, -3], [-12, -3]], source: 'mock' },
  source: { overtureRelease: 'mock', dem: 'procedural mock', generated: new Date().toISOString() },
  lights: { file: 'lights.bin', count: L.length, stride: 8, bounds: LB, kinds: Object.fromEntries(kinds.map((k, i) => [i, k])), countsByKind: counts },
  paths: { file: 'paths.bin', count: parts.length, points: total, bounds: PB },
  terrain: { near: tNear, mid: tMid, far: tFar, encoding: 'u16: elevation_m = v / 20 - 200' },
  landmarks,
};
writeFileSync(join(OUT, 'meta.json'), JSON.stringify(meta, null, 1));
console.log('lights', L.length, counts, 'paths', parts.length, 'points', total, 'origin elev', elev(0, 0).toFixed(1), 'n=-600:', elev(0, -600).toFixed(1));
