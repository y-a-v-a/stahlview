// Building bodies: extruded footprint volumes drawn as dark masses that occlude
// the lights behind them and give tower windows something to sit on. Not lit
// architecture — a little body: sky-lit tops, a cooler or warmer face toward the
// twilight, a whisper of warm city glow on the lower floors, and the same aerial
// perspective as the terrain.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, NOISE, SKY } from './glsl.js';
import { groundUniforms } from './terrain.js';
import { LIGHTMAP, lightMapUniforms } from './lightmap.js';

function signedArea(r) {
  let a = 0;
  for (let i = 0, n = r.length / 2; i < n; i++) {
    const j = (i + 1) % n;
    a += r[i * 2] * r[j * 2 + 1] - r[j * 2] * r[i * 2 + 1];
  }
  return a / 2;
}

// Clean a ring: drop a closing duplicate and zero-length edges, make it CCW (seen from above).
function cleanRing(ring) {
  const pts = [];
  const n = ring.length / 2;
  for (let i = 0; i < n; i++) {
    const e = ring[i * 2], no = ring[i * 2 + 1];
    const p = pts[pts.length - 1];
    if (p && Math.abs(p[0] - e) < 0.05 && Math.abs(p[1] - no) < 0.05) continue;
    pts.push([e, no]);
  }
  if (pts.length > 2) {
    const a = pts[0], z = pts[pts.length - 1];
    if (Math.abs(a[0] - z[0]) < 0.05 && Math.abs(a[1] - z[1]) < 0.05) pts.pop();
  }
  if (pts.length < 3) return null;
  const flat = pts.flat();
  if (signedArea(flat) < 0) pts.reverse();
  return pts;
}

const VERT = /* glsl */ `
  ${CURVE}
  attribute vec4 aNrm;     // xyz normal, w per-building tone (0..1)
  attribute float aGround; // ground elevation under the building
  varying vec3 vWorld, vNormal;
  varying float vTone, vH;
  void main() {
    vWorld = position;
    vNormal = aNrm.xyz;
    vTone = aNrm.w;
    vH = position.y - aGround;
    gl_Position = projectionMatrix * viewMatrix * vec4(earthCurve(position), 1.0);
  }`;

const FRAG = /* glsl */ `
  ${NOISE}
  ${SKY}
  ${LIGHTMAP}
  uniform vec3 uCamPos;
  uniform float uHazeLen, uLightsVis, uCityHaze;
  uniform float uAlbedo, uToneVar, uFacadeLift, uGlowHeight, uGlowGain, uRim, uLampFill, uRoofFill;
  uniform vec3 uGroundGlow;
  uniform sampler2D uDensity;
  uniform vec4 uDensityBounds;
  uniform float uHasDensity;
  varying vec3 vWorld, vNormal;
  varying float vTone, vH;
  void main() {
    vec3 v = vWorld - uCamPos;
    float d = length(v);
    vec3 dir = v / d;
    vec3 n = normalize(vNormal);
    float up = clamp(n.y, 0.0, 1.0);
    float side = 1.0 - up;
    float albedo = uAlbedo * (1.0 + uToneVar * (vTone * 2.0 - 1.0));
    // sky light: tops see the whole sky, facades the sky in the direction they face
    // (the roofs get the terrain's own sky term, so they follow the ground through dusk)
    vec3 skyTop = (uZenith * 0.9 + uHorizon * 0.35) * vec3(1.0, 0.94, 0.86);
    // the sky a facade sees, above the glow band. (The hair on z keeps the bearing defined
    // for a roof's straight-up normal: atan(0, 0) is undefined and turned the roofs black.)
    vec3 skySide = skyColor(normalize(vec3(n.x, 0.3, n.z + 1e-4)));
    vec3 light = skyTop * up * uRim + skySide * side * (0.55 + uFacadeLift);
    // the city's warm glow reaches up the lower floors
    float dens = 0.5;
    if (uHasDensity > 0.5) {
      vec2 uv = (vWorld.xz * vec2(1.0, -1.0) - uDensityBounds.xy) * uDensityBounds.zw;
      dens = texture2D(uDensity, uv).r;
    }
    vec3 glow = (uPollution + vec3(0.004, 0.0024, 0.0012)) * uLightsVis * (0.4 + dens);
    light += glow * uGlowGain * exp(-max(vH, 0.0) / uGlowHeight) * (side + 0.3 * up);
    vec3 col = albedo * light;
    // the street lamps light the roofs and walls about as much as the ground between
    // them, so at night the bodies sink into the carpet instead of reading as cut-outs
    col += uGroundGlow * dens * dens * uLightsVis * (uRoofFill * up + 0.55 * side) * uLampFill;
    // The light of the street in front (lightmap.js): a wall is lit by the lamps it stands
    // beside and by their pools on the pavement, strongest on the lower floors; a roof
    // below the lamps catches their spill. Tone varies with the building, as its albedo.
    float h = max(vH, 0.0);
    vec3 lamps = lampLight(vWorld.xz + n.xz * 7.0);  // (a roof's normal has no xz: it reads the map where it stands)
    col += lamps * (side * uLMFacade * (0.12 + 0.88 * exp(-h / uLMFacadeHeight)) + up * uLMRoof * exp(-h / 7.0))
         * uLightsVis * (1.0 + 2.0 * uToneVar * (vTone * 2.0 - 1.0));
    // the helicopter's searchlight crosses roofs and walls as it crosses the street
    col += searchLight(vWorld.xz) * (up + 0.45 * side) * (1.0 + 3.0 * uToneVar * (vTone * 2.0 - 1.0));
    // the same aerial perspective as the terrain
    float f = 1.0 - exp(-d / uHazeLen);
    vec3 hz = hazeColor(dir);
    col = mix(col, mix(hz * vec3(0.30, 0.33, 0.42), hz * 1.18, smoothstep(1500.0, 25000.0, d)), f);
    float far = 1.0 - exp(-d / 26000.0);
    float low = 1.0 - smoothstep(120.0, 450.0, vWorld.y);
    col += uPollution * uCityHaze * far * far * (0.35 * pollutionAz(dir) + dens) * low;
    gl_FragColor = vec4(col, 1.0);
  }`;

export function createBuildings(volumes, terrain, camE = 0, camN = 0) {
  const B = CONFIG.buildings;
  const CH = B.chunkSize;
  const chunks = new Map(); // key → { pos:[], nrm:[], gnd:[], idx:[] }
  const footprints = [];    // for relocating lights that fall inside a body
  let rnd = 99;
  const R = () => ((rnd = (Math.imul(rnd, 1664525) + 1013904223) >>> 0) / 4294967296);
  let tris = 0;
  for (const vol of volumes) {
    const pts = cleanRing(vol.ring);
    if (!pts) continue;
    let ce = 0, cn = 0;
    for (const [e, n] of pts) { ce += e; cn += n; }
    ce /= pts.length; cn /= pts.length;
    // the Stahl House itself (and anything we stand in) is drawn by house.js
    if (Math.hypot(ce - camE, cn - camN) < B.skipRadius) continue;
    const gc = terrain.height(ce, cn);
    let gmin = Infinity;
    for (const [e, n] of pts) gmin = Math.min(gmin, terrain.height(e, n));
    gmin = Math.min(gmin, gc);
    // heights are measured from the lowest ground under the footprint, so hillside
    // houses don't tower above their downhill neighbours
    const top = gmin + vol.top;
    const bottom = vol.base > 0 ? gmin + vol.base : gmin - B.sink;
    const key = `${Math.floor(ce / CH)},${Math.floor(cn / CH)}`;
    let c = chunks.get(key);
    if (!c) chunks.set(key, (c = { pos: [], nrm: [], gnd: [], idx: [] }));
    const tone = Math.round(R() * 127);
    const push = (x, y, z, nx, ny, nz) => {
      c.pos.push(x, y, z);
      c.nrm.push(Math.round(nx * 127), Math.round(ny * 127), Math.round(nz * 127), tone);
      c.gnd.push(gmin);
      return c.pos.length / 3 - 1;
    };
    // walls: one quad per edge, outward normal (CCW ring → outward is to the right of a→b)
    for (let i = 0; i < pts.length; i++) {
      const [ae, an] = pts[i], [be, bn] = pts[(i + 1) % pts.length];
      const de = be - ae, dn = bn - an, len = Math.hypot(de, dn);
      if (len < 0.05) continue;
      const nx = dn / len, nz = de / len; // three.js: x = e, z = −n → normal (dn, 0, de)/len
      const a0 = push(ae, bottom, -an, nx, 0, nz), b0 = push(be, bottom, -bn, nx, 0, nz);
      const a1 = push(ae, top, -an, nx, 0, nz), b1 = push(be, top, -bn, nx, 0, nz);
      c.idx.push(a0, b0, b1, a0, b1, a1);
      tris += 2;
    }
    // roof
    const contour = pts.map(([e, n]) => new THREE.Vector2(e, n));
    let faces = [];
    try { faces = THREE.ShapeUtils.triangulateShape(contour, []); } catch { faces = []; }
    if (faces.length) {
      const base = pts.map(([e, n]) => push(e, top, -n, 0, 1, 0));
      for (const [i, j, k] of faces) c.idx.push(base[i], base[j], base[k]);
      tris += faces.length;
    }
    footprints.push({ pts, ce, cn, top: vol.top, base: vol.base });
  }

  const group = new THREE.Group();
  const uniforms = {
    ...U, ...groundUniforms, ...lightMapUniforms,
    uAlbedo: { value: B.albedo }, uToneVar: { value: B.toneVariation },
    uFacadeLift: { value: B.facadeLift }, uGlowHeight: { value: B.glowHeight },
    uGlowGain: { value: B.glowGain }, uRim: { value: B.topLight }, uLampFill: { value: B.lampFill }, uRoofFill: { value: B.roofFill },
  };
  const mat = new THREE.ShaderMaterial({
    uniforms, vertexShader: VERT, fragmentShader: FRAG, side: THREE.DoubleSide,
    // pushed back a hair so window points on the facade plane always win
    polygonOffset: true, polygonOffsetFactor: 1, polygonOffsetUnits: 2,
  });
  for (const c of chunks.values()) {
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(c.pos, 3));
    geo.setAttribute('aNrm', new THREE.BufferAttribute(new Int8Array(c.nrm), 4, true));
    geo.setAttribute('aGround', new THREE.Float32BufferAttribute(c.gnd, 1));
    geo.setIndex(new THREE.BufferAttribute(new Uint32Array(c.idx), 1));
    geo.computeBoundingSphere();
    // earth curvature moves far chunks down; widen the bounds so culling stays conservative
    const s = geo.boundingSphere;
    const dist = Math.hypot(s.center.x, s.center.z);
    s.radius += dist * dist * U.uCurv.value + 50;
    const mesh = new THREE.Mesh(geo, mat);
    mesh.renderOrder = 2;
    group.add(mesh);
  }
  // The aNrm.w tone was written as 0..127 into a normalized Int8 → 0..1 in the shader.
  group.userData = { tris, chunks: chunks.size, count: footprints.length };
  group.footprints = footprints;
  return group;
}

// Lights of kinds 6 (commercial) and 10 (home) that fall inside a body would be
// buried. Move them onto the facade facing the viewer, at a plausible height.
export function makeRelocator(footprints, camE, camN) {
  const CELL = 60;
  const grid = new Map();
  footprints.forEach((f, idx) => {
    let e0 = Infinity, e1 = -Infinity, n0 = Infinity, n1 = -Infinity;
    for (const [e, n] of f.pts) { e0 = Math.min(e0, e); e1 = Math.max(e1, e); n0 = Math.min(n0, n); n1 = Math.max(n1, n); }
    f.bbox = [e0, e1, n0, n1];
    for (let x = Math.floor(e0 / CELL); x <= Math.floor(e1 / CELL); x++) for (let y = Math.floor(n0 / CELL); y <= Math.floor(n1 / CELL); y++) {
      const k = x * 100003 + y;
      let a = grid.get(k); if (!a) grid.set(k, (a = [])); a.push(idx);
    }
  });
  const inside = (pts, e, n) => {
    let c = false;
    for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) {
      const [xi, yi] = pts[i], [xj, yj] = pts[j];
      if ((yi > n) !== (yj > n) && e < ((xj - xi) * (n - yi)) / (yj - yi) + xi) c = !c;
    }
    return c;
  };
  let moved = 0;
  const fn = (e, n, h, kind, rand) => {
    const a = grid.get(Math.floor(e / CELL) * 100003 + Math.floor(n / CELL));
    if (!a) return null;
    for (const idx of a) {
      const f = footprints[idx];
      const [e0, e1, n0, n1] = f.bbox;
      if (e < e0 || e > e1 || n < n0 || n > n1 || !inside(f.pts, e, n)) continue;
      if (f.base > 0 && h < f.base) continue; // under an elevated part: not buried
      // nearest point on an edge whose outward side faces the viewer
      let best = null, bd = Infinity;
      for (let i = 0; i < f.pts.length; i++) {
        const [ae, an] = f.pts[i], [be, bn] = f.pts[(i + 1) % f.pts.length];
        const de = be - ae, dn = bn - an, len2 = de * de + dn * dn;
        if (len2 < 1e-4) continue;
        const ox = dn, oy = -de;                        // outward (CCW ring)
        const mx = (ae + be) / 2, my = (an + bn) / 2;
        if (ox * (camE - mx) + oy * (camN - my) <= 0) continue;
        const t = Math.min(0.85, Math.max(0.15, ((e - ae) * de + (n - an) * dn) / len2));
        const pe = ae + de * t, pn = an + dn * t;
        const dd = (pe - e) ** 2 + (pn - n) ** 2;
        if (dd < bd) { bd = dd; const l = Math.sqrt(len2); best = [pe + (ox / l) * 0.6, pn + (oy / l) * 0.6]; }
      }
      if (!best) return null;
      moved++;
      const hmax = Math.max(2.2, f.top - 1);
      const hh = kind === 10 ? Math.min(hmax, 2.2 + rand * 3.8) : Math.min(hmax, 2.5 + rand * 4.5);
      return [best[0], best[1], hh];
    }
    return null;
  };
  fn.count = () => moved;
  return fn;
}
