// Loads the files described in tools/DATA_FORMAT.md and provides a terrain
// height sampler built from exactly the grids the terrain meshes use.

async function fetchWithProgress(url, onBytes) {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
  const total = Number(res.headers.get('Content-Length')) || 0;
  if (!res.body || !total) { const b = await res.arrayBuffer(); onBytes(b.byteLength, b.byteLength); return b; }
  const reader = res.body.getReader();
  const out = new Uint8Array(total);
  let got = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    if (got + value.length > out.length) { // server lied about the length; fall back to growing
      const bigger = new Uint8Array(Math.max(out.length * 2, got + value.length));
      bigger.set(out.subarray(0, got)); return finishGrow(bigger, got, value, reader, onBytes, total);
    }
    out.set(value, got); got += value.length; onBytes(got, total);
  }
  return out.buffer.slice(0, got);
}
async function finishGrow(buf, got, value, reader, onBytes, total) {
  buf.set(value, got); got += value.length;
  for (;;) {
    const { done, value: v } = await reader.read();
    if (done) break;
    if (got + v.length > buf.length) { const b = new Uint8Array((got + v.length) * 2); b.set(buf.subarray(0, got)); buf = b; }
    buf.set(v, got); got += v.length; onBytes(got, Math.max(total, got));
  }
  return buf.buffer.slice(0, got);
}

export async function loadData(dir, onProgress, withBuildings = true) {
  const meta = await (await fetch(`${dir}/meta.json`, { cache: 'no-cache' })).json();
  const files = {
    lights: meta.lights.file, paths: meta.paths.file,
    near: meta.terrain.near.file, mid: meta.terrain.mid.file, far: meta.terrain.far.file,
  };
  // building bodies are optional (older data sets have none)
  if (withBuildings && meta.buildings?.file && meta.buildings.count > 0) files.buildings = meta.buildings.file;
  // Expected sizes give a smooth progress bar even before headers arrive.
  const expect = {
    lights: meta.lights.count * (meta.lights.stride || 8), paths: 4 + meta.paths.count * 4 + meta.paths.points * 4,
    near: meta.terrain.near.width * meta.terrain.near.height * 2,
    mid: meta.terrain.mid.width * meta.terrain.mid.height * 2,
    far: meta.terrain.far.width * meta.terrain.far.height * 2,
  };
  if (files.buildings) expect.buildings = 4 + meta.buildings.count * 8 + (meta.buildings.vertices || meta.buildings.count * 6) * 4;
  const got = Object.fromEntries(Object.keys(files).map((k) => [k, 0]));
  const sum = Object.values(expect).reduce((a, b) => a + b, 0);
  const tick = () => onProgress?.(Object.values(got).reduce((a, b) => a + b, 0) / sum);
  const bufs = {};
  await Promise.all(Object.entries(files).map(async ([k, f]) => {
    try {
      bufs[k] = await fetchWithProgress(`${dir}/${f}`, (n) => { got[k] = Math.min(n, expect[k]); tick(); });
    } catch (err) {
      if (k !== 'buildings') throw err;
      console.warn('[stahlview] buildings unavailable:', err.message); // feature simply off
    }
  }));
  // what only some data sets have: the ground maps (what the ground is made of) and the airfield
  const extras = {};
  if (meta.ground) {
    for (const k of ['near', 'far']) {
      const blob = await (await fetch(`${dir}/${meta.ground[k].file}`)).blob();
      // (row 0 of the file is the north edge; flipped, so that v runs north like the light maps)
      extras[`ground_${k}`] = await createImageBitmap(blob, { imageOrientation: 'flipY', premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
    }
  }
  if (meta.airport?.file) extras.airport = await (await fetch(`${dir}/${meta.airport.file}`)).json();
  return { meta, bufs, extras };
}

// A heightmap level, optionally decimated by `step` (the mesh uses the same grid).
export class HeightGrid {
  constructor(info, buffer, step = 1) {
    const src = new Uint16Array(buffer, 0, info.width * info.height);
    this.info = info;
    const w = Math.floor((info.width - 1) / step) + 1, h = Math.floor((info.height - 1) / step) + 1;
    this.w = w; this.h = h;
    this.z = new Float32Array(w * h);
    for (let j = 0; j < h; j++) for (let i = 0; i < w; i++) this.z[j * w + i] = src[j * step * info.width + i * step] / 20 - 200;
    // sample-center coordinates of the decimated grid
    const dx = (info.eMax - info.eMin) / info.width, dy = (info.nMax - info.nMin) / info.height;
    this.e0 = info.eMin + 0.5 * dx; this.de = dx * step;
    this.n0 = info.nMax - 0.5 * dy; this.dn = dy * step; // row 0 = north
    this.eA = this.e0; this.eB = this.e0 + (w - 1) * this.de;
    this.nA = this.n0 - (h - 1) * this.dn; this.nB = this.n0;
  }
  contains(e, n, margin = 0) {
    return e >= this.eA + margin && e <= this.eB - margin && n >= this.nA + margin && n <= this.nB - margin;
  }
  sample(e, n) {
    const fx = Math.min(Math.max((e - this.e0) / this.de, 0), this.w - 1.001);
    const fy = Math.min(Math.max((this.n0 - n) / this.dn, 0), this.h - 1.001);
    const i = fx | 0, j = fy | 0, u = fx - i, v = fy - j, w = this.w, z = this.z;
    const a = z[j * w + i], b = z[j * w + i + 1], c = z[(j + 1) * w + i], d = z[(j + 1) * w + i + 1];
    return (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v;
  }
}

export class Terrain {
  constructor(meta, bufs) {
    const t = meta.terrain;
    const midStep = t.mid.width * t.mid.height > 900000 ? 2 : 1;
    const farStep = t.far.width * t.far.height > 600000 ? 2 : 1;
    this.near = new HeightGrid(t.near, bufs.near, 1);
    this.mid = new HeightGrid(t.mid, bufs.mid, midStep);
    this.far = new HeightGrid(t.far, bufs.far, farStep);
    this.levels = [this.near, this.mid, this.far];
  }
  // Height from the finest level that renders at this location.
  height(e, n) {
    if (this.near.contains(e, n, this.mid.de)) return this.near.sample(e, n);
    if (this.mid.contains(e, n, this.far.de)) return this.mid.sample(e, n);
    return this.far.sample(e, n);
  }
}

export function decodeLights(meta, buf) {
  const { count, bounds: b } = meta.lights;
  const stride = meta.lights.stride || 8;
  const dv = new DataView(buf);
  const n = Math.min(count, Math.floor(buf.byteLength / stride));
  const e = new Float32Array(n), no = new Float32Array(n), h = new Float32Array(n);
  const kind = new Uint8Array(n), weight = new Uint8Array(n);
  // 10-byte records carry two more bytes for airfield lights (0, 0 = none): the light's place
  // in the order the field is switched on, and its phase (see tools/DATA_FORMAT.md)
  const aux = stride >= 10 ? new Uint8Array(n * 2) : null;
  const se = (b.eMax - b.eMin) / 65535, sn = (b.nMax - b.nMin) / 65535;
  for (let i = 0, o = 0; i < n; i++, o += stride) {
    e[i] = b.eMin + dv.getUint16(o, true) * se;
    no[i] = b.nMin + dv.getUint16(o + 2, true) * sn;
    h[i] = dv.getUint16(o + 4, true) * 0.1;
    kind[i] = dv.getUint8(o + 6);
    weight[i] = dv.getUint8(o + 7);
    if (aux) { aux[i * 2] = dv.getUint8(o + 8); aux[i * 2 + 1] = dv.getUint8(o + 9); }
  }
  return { n, e, no, h, kind, weight, aux };
}

export function decodePaths(meta, buf) {
  const b = meta.paths.bounds;
  const dv = new DataView(buf);
  const se = (b.eMax - b.eMin) / 65535, sn = (b.nMax - b.nMin) / 65535;
  const count = dv.getUint32(0, true);
  const paths = [];
  let o = 4;
  for (let p = 0; p < count && o + 4 <= buf.byteLength; p++) {
    const cls = dv.getUint8(o), flags = dv.getUint8(o + 1), n = dv.getUint16(o + 2, true); o += 4;
    if (o + n * 4 > buf.byteLength) break;
    const pts = new Float32Array(n * 2);
    for (let k = 0; k < n; k++, o += 4) {
      pts[k * 2] = b.eMin + dv.getUint16(o, true) * se;
      pts[k * 2 + 1] = b.nMin + dv.getUint16(o + 2, true) * sn;
    }
    paths.push({ cls, flags, pts });
  }
  return paths;
}

// Building volumes: { ring: Float32Array [e,n,...] (CCW), top, base (m above ground), flags }
export function decodeBuildings(meta, buf) {
  if (!buf || !meta.buildings) return [];
  const b = meta.buildings.bounds;
  const dv = new DataView(buf);
  const se = (b.eMax - b.eMin) / 65535, sn = (b.nMax - b.nMin) / 65535;
  const count = dv.getUint32(0, true);
  const out = [];
  let o = 4;
  for (let i = 0; i < count && o + 8 <= buf.byteLength; i++) {
    const n = dv.getUint16(o, true), top = dv.getUint16(o + 2, true) / 10, base = dv.getUint16(o + 4, true) / 10, flags = dv.getUint16(o + 6, true);
    o += 8;
    if (o + n * 4 > buf.byteLength) break;
    const ring = new Float32Array(n * 2);
    for (let k = 0; k < n; k++, o += 4) {
      ring[k * 2] = b.eMin + dv.getUint16(o, true) * se;
      ring[k * 2 + 1] = b.nMin + dv.getUint16(o + 2, true) * sn;
    }
    if (n >= 3 && top > base) out.push({ ring, top, base, flags });
  }
  return out;
}
