// Building bodies: extruded footprint volumes drawn as dark masses that occlude
// the lights behind them and give tower windows something to sit on. Not lit
// architecture — a little body: sky-lit tops, a cooler or warmer face toward the
// twilight, a whisper of warm city glow on the lower floors, and the same aerial
// perspective as the terrain.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, NOISE, SKY, srgbHexToLinear } from './glsl.js';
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

// A scene may light its facades (config.buildings.facades; flags in buildings.bin): rows of
// windows, the glass of a terminal from end to end, the decks of a car park, a greenhouse roof.
const FAC = CONFIG.buildings.facades;

const VERT = /* glsl */ `
  ${FAC ? '#define FACADES' : ''}
  ${CURVE}
  attribute vec4 aNrm;     // xyz normal, w per-building tone (0..1)
  attribute float aGround; // ground elevation under the building
  varying vec3 vWorld, vNormal;
  varying float vTone, vH;
#ifdef FACADES
  attribute vec3 aFac;     // metres along the wall, flags, height of the body
  varying vec3 vFac;
#endif
  void main() {
#ifdef FACADES
    vFac = aFac;
#endif
    vWorld = position;
    vNormal = aNrm.xyz;
    vTone = aNrm.w;
    vH = position.y - aGround;
    gl_Position = projectionMatrix * viewMatrix * vec4(earthCurve(position), 1.0);
  }`;

const FRAG = /* glsl */ `
  ${FAC ? '#define FACADES' : ''}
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
#ifdef FACADES
  varying vec3 vFac;
  uniform vec4 uFacGain;   // windows, terminal glass, car-park decks, greenhouse roof
  uniform vec2 uFacGrid;   // storey height, bay width (m)
  uniform vec3 uFacWarm, uFacCool;
  float duskOn(float thr, float w) { return 1.0 - smoothstep(thr - w, thr, uSunEl); }
  // what a wall or a roof gives off by itself
  vec3 facade(float side, float up, float h) {
    int fl = int(vFac.y + 0.5);
    float H = vFac.z, along = vFac.x;
    float seed = vTone * 61.0 + 1.0;
    vec3 e = vec3(0.0);
    if (side > 0.5) {
      if ((fl & 4) != 0) {
        // terminal and piers: glass from end to end above the apron level, the lounges behind it
        float y0 = min(4.6, H * 0.4), y1 = H - 1.1;
        float band = smoothstep(y0, y0 + 0.25, h) * (1.0 - smoothstep(y1 - 0.25, y1, h));
        float fwA = fwidth(along) , fwH = fwidth(h);
        float post = mix(smoothstep(0.0, 0.10 + fwA, abs(fract(along / 1.5) - 0.5) * 1.5), 0.88, smoothstep(0.3, 0.9, fwA));
        float mid = (y0 + y1) * 0.5;
        float slab = mix(smoothstep(0.0, 0.22 + fwH, abs(h - mid)), 0.92, smoothstep(0.4, 1.2, fwH));
        // behind the glass: lounges of different brightness, the ceiling lights high in each
        // storey, people and furniture dark against them lower down
        float storey = step(mid, h), y = h > mid ? (h - mid) / max(y1 - mid, 0.5) : (h - y0) / max(mid - y0, 0.5);
        float bay = hash21(vec2(floor(along / 9.0), seed + storey * 5.0));
        float room = (0.35 + 1.1 * bay * bay) * (0.55 + 0.75 * vnoise2(vec2(along / 23.0, seed + storey)));
        room *= mix(0.55, 1.25, smoothstep(0.1, 0.9, y));
        float clutter = vnoise2(vec2(along / 0.7, seed * 2.0 + storey * 3.0)) * vnoise2(vec2(along / 2.9, seed));
        room *= 1.0 - 0.75 * smoothstep(0.22, 0.5, clutter) * (1.0 - smoothstep(0.25, 0.6, y)) * (1.0 - smoothstep(0.2, 0.7, fwA));
        vec3 tone = mix(uFacCool, uFacWarm, vnoise2(vec2(along / 26.0, seed * 3.0)));
        e = tone * uFacGain.y * band * post * slab * room * duskOn(2.5, 1.0);
      } else if ((fl & 16) != 0) {
        // a car park: open decks under cool tube light, the parapets dark
        float fy = fract(h / 3.0);
        float fwH = fwidth(h / 3.0);
        float deck = mix(smoothstep(0.36, 0.42, fy) * (1.0 - smoothstep(0.9, 0.96, fy)), 0.5, smoothstep(0.3, 0.9, fwH));
        float col = 0.75 + 0.25 * step(0.08, abs(fract(along / 7.5) - 0.5));
        e = uFacCool * uFacGain.z * deck * col * step(h, H - 0.4) * duskOn(-0.5, 1.5);
      } else if ((fl & 2) != 0) {
        // windows: a grid of bays and storeys, some of them lit — more as the evening comes
        vec2 g = vec2(along / uFacGrid.y, h / uFacGrid.x);
        vec2 cell = floor(g), f = fract(g);
        float r = hash21(cell + seed), r2 = hash21(cell * 1.7 + seed + 9.0);
        float tall = step(13.0, H);
        float share = mix(0.30, mix(0.12, 0.5, fract(seed * 0.37)), tall);       // homes; offices differ a lot
        float lit = step(r, share) * duskOn(mix(1.2, -7.0, r2), 0.15);
        lit *= step((cell.y + 1.0) * uFacGrid.x, H + 0.4) * step(0.9, h + 0.9);   // not above the eaves
        vec2 fw = fwidth(g);
        vec2 a = smoothstep(vec2(0.18, 0.30) - fw, vec2(0.18, 0.30) + fw, f) * (1.0 - smoothstep(vec2(0.82, 0.74) - fw, vec2(0.82, 0.74) + fw, f));
        float win = a.x * a.y * lit * (0.55 + 0.9 * r2);
        // too far to tell the windows apart: their mean
        float mean = share * 0.28 * duskOn(-2.9, 4.0) * step(h, H - 0.5);
        float blur = smoothstep(0.35, 0.9, max(fw.x, fw.y));
        vec3 tone = mix(uFacWarm, uFacCool, tall * step(0.45, fract(seed * 1.91)) * 0.85 + 0.15 * r);
        e = tone * uFacGain.x * mix(win, mean, blur);
      }
    } else if ((fl & 4) != 0 && up > 0.5) {
      // the roof of a terminal: rows of skylights over the halls, faintly lit from below
      vec2 g = vWorld.xz * mat2(0.829, 0.559, -0.559, 0.829) / vec2(8.0, 13.0);   // (Schiphol's piers lie every way: any grid will do)
      vec2 cell = floor(g), f = fract(g);
      vec2 fw = fwidth(g);
      float lit = step(0.7, hash21(cell + seed)) * step(H, 30.0);
      vec2 a = smoothstep(vec2(0.3, 0.2) - fw, vec2(0.3, 0.2) + fw, f) * (1.0 - smoothstep(vec2(0.7, 0.8) - fw, vec2(0.7, 0.8) + fw, f));
      float sky = mix(a.x * a.y * lit, 0.06, smoothstep(0.3, 0.8, max(fw.x, fw.y)));
      e = mix(uFacCool, uFacWarm, hash21(cell * 1.3 + seed)) * uFacGain.y * 0.1 * sky * (0.4 + hash21(cell + 4.0)) * duskOn(1.5, 1.0);
    } else if ((fl & 8) != 0 && up > 0.5 && fract(seed * 0.618) < 0.34) {
      // a greenhouse under assimilation light: the roof glows, ridge by ridge
      float ridge = 0.72 + 0.28 * abs(sin(dot(vWorld.xz, vec2(0.78, 0.62)) * 0.785));
      vec3 tone = fract(seed * 2.7) < 0.25 ? vec3(1.0, 0.42, 0.72) : vec3(1.0, 0.63, 0.25);
      e = tone * uFacGain.w * ridge * duskOn(1.5, 0.6);
    }
    return e;
  }
#endif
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
    // the police car's light bar flashes on the walls it passes
    col += policeWall(vWorld.xz, n.xz, h) * (1.0 + 3.0 * uToneVar * (vTone * 2.0 - 1.0));
#ifdef FACADES
    col += facade(side, up, h);
#endif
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
    if (!c) chunks.set(key, (c = { pos: [], nrm: [], gnd: [], idx: [], fac: [] }));
    const tone = Math.round(R() * 127);
    let along = 0;
    const push = (x, y, z, nx, ny, nz, s = 0) => {
      c.pos.push(x, y, z);
      c.nrm.push(Math.round(nx * 127), Math.round(ny * 127), Math.round(nz * 127), tone);
      c.gnd.push(gmin);
      if (FAC) c.fac.push(s, vol.flags, vol.top - Math.max(vol.base, 0));
      return c.pos.length / 3 - 1;
    };
    // walls: one quad per edge, outward normal (CCW ring → outward is to the right of a→b)
    for (let i = 0; i < pts.length; i++) {
      const [ae, an] = pts[i], [be, bn] = pts[(i + 1) % pts.length];
      const de = be - ae, dn = bn - an, len = Math.hypot(de, dn);
      if (len < 0.05) continue;
      const nx = dn / len, nz = de / len; // three.js: x = e, z = −n → normal (dn, 0, de)/len
      const a0 = push(ae, bottom, -an, nx, 0, nz, along), b0 = push(be, bottom, -bn, nx, 0, nz, along + len);
      const a1 = push(ae, top, -an, nx, 0, nz, along), b1 = push(be, top, -bn, nx, 0, nz, along + len);
      along += len;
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
  if (FAC) Object.assign(uniforms, {
    uFacGain: { value: new THREE.Vector4(FAC.gain, FAC.glazed, FAC.decks, FAC.glassRoof) },
    uFacGrid: { value: new THREE.Vector2(FAC.floor, FAC.bay) },
    uFacWarm: { value: new THREE.Vector3(...srgbHexToLinear(FAC.warm)) }, uFacCool: { value: new THREE.Vector3(...srgbHexToLinear(FAC.cool)) },
  });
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
    if (FAC) geo.setAttribute('aFac', new THREE.Float32BufferAttribute(c.fac, 3));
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
