// Reference numbers for the native tests, from the web modules themselves run on data/.
// This one produced the constants in native/Tests/StahlCoreTests/AircraftTests.swift and
// NightAdditionsTests.swift (aircraft, helicopters, light map, halos, headlight pools); use
// it as the pattern for other modules.
//
//   node --import ./parity/reference/three-hook.mjs parity/reference/night-additions.mjs [out.json]
//
// It prints a summary and writes everything to out.json (default: reference.json in the
// current directory). The header of each test says how its numbers are hashed.
import fs from 'node:fs';
const R = new URL('../../', import.meta.url).href;
const DATA = new URL('../../data/', import.meta.url);
const { CONFIG } = await import(R + 'src/config.js');
const { U } = await import(R + 'src/glsl.js');
const { Terrain, decodePaths, decodeLights } = await import(R + 'src/data.js');
const { createAircraft, createLightBank, aircraftLightCount } = await import(R + 'src/aircraft.js');
const { createHelicopters, helicopterLightCount } = await import(R + 'src/helicopters.js');
const { createLights, makeLamps } = await import(R + 'src/lights.js');
const { bakeLightMaps, lightMapUniforms } = await import(R + 'src/lightmap.js');
const { createTraffic } = await import(R + 'src/traffic.js');
const ab = (f) => { const b = fs.readFileSync(new URL(f, DATA)); return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength); };
const meta = JSON.parse(fs.readFileSync(new URL('meta.json', DATA), 'utf8'));
const terrain = new Terrain(meta, { near: ab(meta.terrain.near.file), mid: ab(meta.terrain.mid.file), far: ab(meta.terrain.far.file) });
const u32 = (f) => new Uint32Array(f.buffer, f.byteOffset, f.byteLength / 4);
const fnv32 = (ws, h = 2166136261) => { for (let w of ws) { if (w === 0x80000000) w = 0; h = Math.imul(h ^ w, 16777619) >>> 0; } return h; };
const fnv64 = (bytes) => { let h = 0xcbf29ce484222325n; for (const b of bytes) { h ^= BigInt(b); h = (h * 0x100000001b3n) & 0xffffffffffffffffn; } return '0x' + h.toString(16); };
const bytes = (a) => new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
const out = {};

// ---- aircraft ----
{
  const n = aircraftLightCount();
  const bank = createLightBank(n);
  const ac = createAircraft(meta, terrain, bank);
  const g = bank.points.geometry.attributes;
  const words = () => { const P = u32(g.position.array), C = u32(g.aCol.array), S = u32(g.aSig.array); const o = []; for (let i = 0; i < n; i++) { const off = !C[i*3] && !C[i*3+1] && !C[i*3+2] && S[i] === 0x3f800000; /* bank.off() leaves the old position: count it as the origin */ o.push(off ? 0 : P[i*3], off ? 0 : P[i*3+1], off ? 0 : P[i*3+2], C[i*3], C[i*3+1], C[i*3+2], S[i]); } return o; };
  out.aircraft = { count: n, hashes: [], lit: [] };
  for (let k = 0; k < 240; k++) {
    const t = k * 15.37 + 0.013 * k * k; ac.update(t);
    out.aircraft.hashes.push(fnv32(words()));
    let lit = 0; const c = g.aCol.array; for (let i = 0; i < n; i++) if (c[i*3] + c[i*3+1] + c[i*3+2] > 0) lit++;
    out.aircraft.lit.push(lit);
  }
  ac.update(100.5);
  out.aircraft.t100 = Array.from(words().slice(0, 70));
}
// ---- helicopters ----
{
  const n = helicopterLightCount();
  const bank = createLightBank(n);
  const h = createHelicopters(terrain, bank);
  U.uDpr.value = 1; U.uFocal.value = 1870; U.uLightsVis.value = 1;
  const eyeY = meta.origin.groundElevation + CONFIG.camera.eyeHeight;
  const camera = { position: { x: CONFIG.camera.position[0], y: eyeY, z: -CONFIG.camera.position[1] } };
  const g = bank.points.geometry.attributes;
  const f32 = (arr) => Array.from(new Float32Array(arr));
  out.heli = { count: n, eyeY, frames: [] };
  for (let k = 0; k < 60; k++) {
    const t = k * 23.3 + 0.07 * k * k; h.update(t, camera);
    const P = g.position.array, C = g.aCol.array, S = g.aSig.array;
    const lights = []; for (let i = 0; i < n; i++) lights.push(P[i*3], P[i*3+1], P[i*3+2], C[i*3], C[i*3+1], C[i*3+2], S[i]);
    const fr = { t, lights, search: f32(lightMapUniforms.uSearch.value.toArray()), visible: h.beam.visible };
    if (h.beam.visible) {
      fr.beam = Array.from(h.beam.geometry.attributes.position.array);
      fr.taper = Math.fround(h.beam.material.uniforms.uBeamTaper.value);
      fr.col = f32(h.beam.material.uniforms.uBeamCol.value.toArray());
    }
    out.heli.frames.push(fr);
  }
}
// ---- lights: halos, light map ----
{
  const L = decodeLights(meta, ab(meta.lights.file));
  const lights = createLights(L, terrain, null);
  const halos = lights.children.find((c) => c.renderOrder === 9);
  const hg = halos.geometry.attributes;
  out.halos = { count: lights.userData.halos, pos: fnv64(bytes(hg.position.array)), meta: fnv64(bytes(hg.aMeta.array)), color: fnv64(bytes(hg.aColor.array)) };
  const lm = await bakeLightMaps(L, makeLamps(L).lamp, meta, {});
  out.lightmap = lm.levels.map((lv) => {
    const d = lv.tex.image.data; let sum = 0; for (const b of d) sum += b;
    const hist = new Array(8).fill(0); for (const b of d) hist[b >> 5]++;
    const samples = []; for (let i = 0; i < 64; i++) { const o = Math.floor((i + 0.37) / 64 * d.length / 4) * 4; samples.push([o, d[o], d[o+1], d[o+2], d[o+3]]); }
    return { W: lv.W, H: lv.H, scale: lv.scale, bounds: lv.bounds.toArray(), fnv: fnv64(d), sum, hist, samples };
  });
}
// ---- traffic: halos and pools ----
{
  const paths = decodePaths(meta, ab(meta.paths.file));
  const pts = createTraffic(paths, terrain, 1, true);
  const halos = pts.children.find((c) => c.renderOrder === 10), pools = pts.poolPoints;
  const desc = (p) => { const a = p.geometry.attributes; return { count: a.aPath.count, path: fnv64(bytes(a.aPath.array)), car: fnv64(bytes(a.aCar.array)), wave: fnv64(bytes(a.aWave.array)) }; };
  out.traffic = { cars: pts.count, halos: desc(halos), pools: desc(pools) };
}
fs.writeFileSync(process.argv[2] || 'reference.json', JSON.stringify(out));
console.log(JSON.stringify({ aircraft: out.aircraft.count, lit0: out.aircraft.lit.slice(0, 5), heliOn: out.heli.frames.filter((f) => f.visible).length, halos: out.halos, lightmap: out.lightmap.map((l) => ({ W: l.W, H: l.H, scale: l.scale, fnv: l.fnv, sum: l.sum })), traffic: out.traffic }, null, 1));
