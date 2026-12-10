// Reference numbers for native/Tests/StahlCoreTests/PoliceTests.swift, from src/police.js
// itself run on data/ (see night-additions.mjs for the pattern).
//
//   node --import ./parity/reference/three-hook.mjs parity/reference/police.mjs
//
// It prints the constants of the test. A frame's words are the 2 lights × [x, y, z, r, g,
// b, sigma], then uPolice and uPoliceCol, as float32 bit patterns with −0 counted as +0;
// between calls (when the web version leaves stale values in place) a frame is the two
// lights off — [0, 0, 0, 0, 0, 0, 1] — and [0, 0, 1, 0], [0, 0, 0]. Hashes are 32-bit FNV-1a.
import fs from 'node:fs';
const R = new URL('../../', import.meta.url).href;
const DATA = new URL('../../data/', import.meta.url);
const { CONFIG } = await import(R + 'src/config.js');
const { U } = await import(R + 'src/glsl.js');
const { Terrain, decodePaths } = await import(R + 'src/data.js');
const { createLightBank } = await import(R + 'src/aircraft.js');
const { createPolice, policeLightCount } = await import(R + 'src/police.js');
const { lightMapUniforms } = await import(R + 'src/lightmap.js');
const ab = (f) => { const b = fs.readFileSync(new URL(f, DATA)); return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength); };
const meta = JSON.parse(fs.readFileSync(new URL('meta.json', DATA), 'utf8'));
const terrain = new Terrain(meta, { near: ab(meta.terrain.near.file), mid: ab(meta.terrain.mid.file), far: ab(meta.terrain.far.file) });
const fnv32 = (ws, h = 2166136261) => { for (let w of ws) { if (w === 0x80000000) w = 0; h = Math.imul(h ^ w, 16777619) >>> 0; } return h; };
const bits = (a) => Array.from(new Uint32Array(new Float32Array(a).buffer));
const hex = (w) => '0x' + w.toString(16).padStart(8, '0');

const n = policeLightCount();
const bank = createLightBank(n);
const police = createPolice(decodePaths(meta, ab(meta.paths.file)), terrain, bank);
U.uDpr.value = 1; U.uFocal.value = 1870;
const eyeY = meta.origin.groundElevation + CONFIG.camera.eyeHeight;
const camera = { position: { x: CONFIG.camera.position[0], y: eyeY, z: -CONFIG.camera.position[1] } };
const g = bank.points.geometry.attributes;
const words = (t) => {
  police.update(t, camera);
  if (!police.at(t)) return bits([0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0]);
  const P = g.position.array, C = g.aCol.array, S = g.aSig.array, o = [];
  for (let i = 0; i < n; i++) o.push(P[i * 3], P[i * 3 + 1], P[i * 3 + 2], C[i * 3], C[i * 3 + 1], C[i * 3 + 2], S[i]);
  return bits([...o, ...lightMapUniforms.uPolice.value.toArray(), ...lightMapUniforms.uPoliceCol.value.toArray()]);
};
const T = (k) => k * 3.37 + 0.011 * k * k;
const hashes = [], on = [], lit = [];
for (let k = 0; k < 400; k++) {
  const w = words(T(k));
  hashes.push(fnv32(w));
  if (police.at(T(k))) { on.push(k); if (w[3] || w[4] || w[5] || w[10] || w[11] || w[12]) lit.push(k); }
}
const rows = (a, per, f) => { let s = ''; for (let i = 0; i < a.length; i += per) s += '        ' + a.slice(i, i + per).map(f).join(', ') + ',\n'; return s; };
console.log(`    static let eyeY: Double = ${eyeY}`);
console.log(`    static let routeCount = ${police.routes.length}`);
console.log(`    static let routeLengths: UInt32 = ${hex(fnv32(bits(police.routes.map((r) => r.len))))} // FNV-1a of the lengths as float32`);
console.log(`    static let routePoints = ${police.routes.reduce((s, r) => s + r.pts.length / 2, 0)}`);
console.log(`    static let onCall = ${on.length}, lit = ${lit.length} // of the 400 frames`);
console.log(`    static let hashes: [UInt32] = [\n${rows(hashes, 8, hex)}    ]`);
console.log(`    static let full: [(Int, [UInt32])] = [`);
for (const k of [43, lit[0], lit[Math.floor(lit.length / 2)], lit[lit.length - 1]]) console.log(`        (${k}, [\n${rows(words(T(k)), 7, hex).replace(/^ {8}/gm, '            ')}        ]),`);
console.log('    ]');
