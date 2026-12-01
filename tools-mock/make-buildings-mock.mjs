// Synthetic buildings.bin (format: tools/DATA_FORMAT.md, "data/buildings.bin") built
// around the REAL data in data/, so building bodies can be developed before the
// pipeline delivers them. Writes data-bmock/ (meta + buildings.bin, other files symlinked).
//   node tools-mock/make-buildings-mock.mjs [src=data] [out=data-bmock]
import { readFileSync, writeFileSync, mkdirSync, symlinkSync, existsSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';

const SRC = process.argv[2] || 'data', OUT = process.argv[3] || 'data-bmock';
mkdirSync(OUT, { recursive: true });
const meta = JSON.parse(readFileSync(join(SRC, 'meta.json'), 'utf8'));
for (const f of [meta.lights.file, meta.paths.file, meta.terrain.near.file, meta.terrain.mid.file, meta.terrain.far.file]) {
  const dst = join(OUT, f);
  if (existsSync(dst)) rmSync(dst);
  symlinkSync(resolve(SRC, f), dst);
}

let seed = 7;
const rnd = () => ((seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0) / 4294967296);
const lb = meta.lights.bounds;
const buf = readFileSync(join(SRC, meta.lights.file));
const N = meta.lights.count;
const towers = new Map(); // 70 m cells of kind-7 window lights → extents + max height
const homes = [];
for (let i = 0; i < N; i++) {
  const o = i * 8, k = buf[o + 6];
  if (k !== 7 && k !== 10) continue;
  const e = lb.eMin + buf.readUInt16LE(o) / 65535 * (lb.eMax - lb.eMin);
  const n = lb.nMin + buf.readUInt16LE(o + 2) / 65535 * (lb.nMax - lb.nMin);
  const h = buf.readUInt16LE(o + 4) / 10;
  if (k === 7) {
    const key = `${Math.floor(e / 70)},${Math.floor(n / 70)}`;
    const t = towers.get(key) || { e0: 1e9, e1: -1e9, n0: 1e9, n1: -1e9, h: 0, c: 0 };
    t.e0 = Math.min(t.e0, e); t.e1 = Math.max(t.e1, e); t.n0 = Math.min(t.n0, n); t.n1 = Math.max(t.n1, n);
    t.h = Math.max(t.h, h); t.c++; towers.set(key, t);
  } else if (Math.hypot(e - 4.2, n + 11.5) < 2500 && rnd() < 0.8) homes.push([e, n]);
}
const vols = []; // [ring[[e,n]...], top m, base m, flags]
const box = (e0, e1, n0, n1) => [[e0, n0], [e1, n0], [e1, n1], [e0, n1]]; // CCW seen from above
for (const t of towers.values()) {
  if (t.c < 6) continue;
  // windows lie on the facades facing the house: keep those faces just behind the
  // window points and grow the volume away from the viewer where the cell is thin
  let { e0, e1, n0, n1 } = t;
  e0 += 0.3; e1 -= 0.3; n1 -= 0.3; n0 += 0.3;
  if (n1 - n0 < 12) n0 = n1 - 12 - rnd() * 20;
  if (e1 - e0 < 12) { if ((e0 + e1) / 2 > 4.2) e1 = e0 + 12 + rnd() * 20; else e0 = e1 - 12 - rnd() * 20; }
  vols.push([box(e0, e1, n0, n1), t.h + 3, 0, 1]);
}
for (const [e, n] of homes) {
  const w = 8 + rnd() * 8, d = 8 + rnd() * 6, a = rnd() * Math.PI;
  const ring = [[-w / 2, -d / 2], [w / 2, -d / 2], [w / 2, d / 2], [-w / 2, d / 2]].map(([x, y]) =>
    [e + x * Math.cos(a) - y * Math.sin(a), n + x * Math.sin(a) + y * Math.cos(a)]);
  vols.push([ring, 4 + rnd() * 4, 0, 0]);
}
let eMin = 1e9, eMax = -1e9, nMin = 1e9, nMax = -1e9, verts = 0;
for (const [r] of vols) for (const [e, n] of r) { eMin = Math.min(eMin, e); eMax = Math.max(eMax, e); nMin = Math.min(nMin, n); nMax = Math.max(nMax, n); verts++; }
const dv = new DataView(new ArrayBuffer(4 + vols.length * 8 + verts * 4));
let o = 0; dv.setUint32(o, vols.length, true); o += 4;
for (const [ring, top, base, flags] of vols) {
  dv.setUint16(o, ring.length, true); dv.setUint16(o + 2, Math.round(top * 10), true);
  dv.setUint16(o + 4, Math.round(base * 10), true); dv.setUint16(o + 6, flags, true); o += 8;
  for (const [e, n] of ring) {
    dv.setUint16(o, Math.round((e - eMin) / (eMax - eMin) * 65535), true);
    dv.setUint16(o + 2, Math.round((n - nMin) / (nMax - nMin) * 65535), true); o += 4;
  }
}
writeFileSync(join(OUT, 'buildings.bin'), Buffer.from(dv.buffer));
meta.buildings = { file: 'buildings.bin', count: vols.length, vertices: verts, bounds: { eMin, eMax, nMin, nMax }, source: 'mock' };
writeFileSync(join(OUT, 'meta.json'), JSON.stringify(meta, null, 1));
console.log('volumes', vols.length, 'vertices', verts);
