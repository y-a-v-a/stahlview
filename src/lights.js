// The city: every static light as one point sprite, all animation on the GPU.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, NOISE, LIGHT_COMMON, SPRITE_FRAG, lightCommonUniforms, srgbHexToLinear } from './glsl.js';
import { sectorKey, curvedBoundingSphere } from './sectors.js';

// ---- palette: per kind, a weighted list of colors (chosen per light by hash) ----
function buildPalette() {
  const P = CONFIG.palette;
  const L = srgbHexToLinear;
  const list = (arr, w) => arr.map((h) => [L(h), w / arr.length]);
  const sodium = (w) => list(P.sodium, w);
  const table = [];
  table[0] = [...sodium(0.58), ...list(P.ledWarm, 0.32), ...list(P.ledCool, 0.10)];
  table[1] = [...sodium(0.62), ...list(P.ledWarm, 0.30), ...list(P.ledCool, 0.08)];
  table[2] = [...sodium(0.90), ...list(P.ledWarm, 0.08), ...list(P.ledCool, 0.02)];
  table[3] = [...sodium(0.92), ...list(P.ledWarm, 0.07), ...list(P.ledCool, 0.01)];
  table[4] = table[3];
  table[5] = [...sodium(0.9), ...list(P.ledWarm, 0.1)];
  table[6] = [...list(P.ledCool, 0.30), ...list(P.mercury, 0.10), ...list(P.ledWarm, 0.35), ...sodium(0.20), ...list(P.accents, 0.05)];
  table[7] = list(P.office, 1);
  table[8] = [[L(P.beacon), 1]];
  table[9] = [[L(P.signal.green), 1]]; // animated in the shader
  table[10] = [...list(P.home, 0.9), ...list(P.ledWarm, 0.06), [L(P.tv), 0.04]];
  table[11] = [...list(P.ledCool, 0.30), ...list(P.mercury, 0.12), ...sodium(0.40), ...list(P.ledWarm, 0.15), ...list(P.accents, 0.03)];
  table[12] = [[L(P.runway), 1]];
  table[13] = [[L(P.taxiway), 1]];
  table[14] = [[L(P.apron), 1]];
  table[15] = [...list([P.port], 0.85), ...list(P.ledCool, 0.15)];
  table[16] = [[L(P.sports), 1]];
  // a scene's own kinds, and its own mix for the shared ones (config.schiphol.js)
  for (const [k, entries] of Object.entries(P.kinds || {})) table[+k] = entries.map(([hex, w]) => [L(hex), w]);
  return Array.from(table, (entries) => entries || table[0]).map((entries) => {
    let acc = 0; const tot = entries.reduce((s, e) => s + e[1], 0);
    return entries.map(([c, w]) => [c, (acc += w / tot)]);
  });
}

function hashU32(i) {
  let h = Math.imul(i ^ 0x9e3779b9, 0x85ebca6b);
  h ^= h >>> 13; h = Math.imul(h, 0xc2b2ae35); h ^= h >>> 16;
  return h >>> 0;
}

const NK = CONFIG.kinds.length; // light kinds of this scene
const AF = CONFIG.airfield;      // a scene with an airfield: its lights are switched from the tower

// The sodium "amber-ness" of a color decides whether it gets the HPS warm-up.
const isSodium = (c) => c[0] > 0.6 && c[2] < c[0] * 0.25;

// Per light: its colour (by hash from its kind's palette) and how bright this particular
// lamp is. Shared with lightmap.js, so every pool on the pavement has its lamp's colour.
export function makeLamps(L) {
  const pal = buildPalette();
  const colorOf = (i, k) => {
    const r = ((hashU32(i) >>> 16) & 0xffff) / 65536;
    const entries = pal[k] || pal[0];
    for (const [cc, cum] of entries) if (r < cum) return cc;
    return entries[entries.length - 1][0];
  };
  // (weight × the skewed lamp-to-lamp spread the shader applies)
  const lamp = (i, kind, out) => {
    const c = colorOf(i, Math.min(kind, NK - 1));
    out[0] = c[0]; out[1] = c[1]; out[2] = c[2];
    const r3 = (hashU32(i + 7919) & 127) / 127;
    return (L.weight[i] / 16) * (0.3 + 1.6 * r3 * r3);
  };
  return { colorOf, lamp };
}

export function createLights(L, terrain, relocate = null) {
  const n = L.n;
  const pos = new Float32Array(n * 3);
  const meta = new Uint8Array(n * 4);
  const color = new Uint8Array(n * 4);
  const { colorOf } = makeLamps(L);
  const lift0 = CONFIG.lights.lift, liftK = CONFIG.lights.liftPerKm / 1000;
  for (let i = 0; i < n; i++) {
    let e = L.e[i], no = L.no[i], lh = L.h[i];
    const h = hashU32(i);
    if (relocate && (L.kind[i] === 6 || L.kind[i] === 10)) {
      const r = relocate(e, no, lh, L.kind[i], ((h >>> 24) & 255) / 255);
      if (r) { e = r[0]; no = r[1]; lh = r[2]; }
    }
    const d = Math.hypot(e, no);
    // windows and beacons sit on their building: no extra lift
    const lift = L.kind[i] === 7 || L.kind[i] === 8 ? 0.3 : lift0 + liftK * d;
    const y = terrain.height(e, no) + lh + lift;
    pos[i * 3] = e; pos[i * 3 + 1] = y; pos[i * 3 + 2] = -no;
    const k = Math.min(L.kind[i], NK - 1);
    meta[i * 4] = k; meta[i * 4 + 1] = L.weight[i];
    meta[i * 4 + 2] = h & 255; meta[i * 4 + 3] = (h >>> 8) & 255;
    // an airfield light brings its own two bytes: its phase and its place in the switching order
    if (L.aux && L.aux[i * 2]) { meta[i * 4 + 2] = L.aux[i * 2 + 1]; meta[i * 4 + 3] = L.aux[i * 2]; }
    const c = colorOf(i, k);
    // store sqrt-encoded so dim channels keep precision
    color[i * 4] = Math.round(Math.sqrt(c[0]) * 255);
    color[i * 4 + 1] = Math.round(Math.sqrt(c[1]) * 255);
    color[i * 4 + 2] = Math.round(Math.sqrt(c[2]) * 255);
    color[i * 4 + 3] = (isSodium(c) && !(AF && k >= 12 && k !== 15) ? 128 : 0) | (hashU32(i + 7919) & 127);
  }
  const kinds = CONFIG.kinds;
  const P = CONFIG.palette;
  const uniforms = {
    ...U, ...lightCommonUniforms(),
    uKindGain: { value: kinds.map((k) => k[0]) },
    uKindSize: { value: kinds.map((k) => k[1]) },
    uQualityGain: { value: 1 },
    uCull: { value: CONFIG.lights.cullRadius },
    uIrreg: { value: CONFIG.lights.irregularity },
    uPairs: { value: CONFIG.lights.pairs },
    uFacadeClear: { value: CONFIG.buildings.facadeClear },
    uDabAspect: { value: CONFIG.lights.dabAspect },
    uWarmup: { value: new THREE.Vector3(...srgbHexToLinear(P.sodiumWarmup)) },
    uSigG: { value: new THREE.Vector3(...srgbHexToLinear(P.signal.green)) },
    uSigA: { value: new THREE.Vector3(...srgbHexToLinear(P.signal.amber)) },
    uSigR: { value: new THREE.Vector3(...srgbHexToLinear(P.signal.red)) },
  };
  if (AF) uniforms.uFieldOn = { value: new THREE.Vector3(AF.on[0], AF.on[1], AF.floodWarmup) };
  // Two variants of one shader: the city (every light, a small dab) and, for the lamps
  // close under the house only, their halo (see haloSigma in glsl.js).
  const material = (halo) => new THREE.ShaderMaterial({
    uniforms,
    vertexShader: /* glsl */ `
      ${halo ? '#define HALO' : ''}
      ${AF ? '#define AIRFIELD' : ''}
      ${CURVE}
      ${NOISE}
      ${LIGHT_COMMON}
      uniform float uSunEl;
      uniform float uKindGain[${NK}], uKindSize[${NK}];
#ifdef AIRFIELD
      uniform vec3 uFieldOn; // sun elevation at which the first and the last system come on; warm-up of the floodlights (deg)
#endif
      uniform float uQualityGain, uCull, uIrreg, uPairs, uDabAspect, uFacadeClear;
      uniform vec3 uWarmup, uSigG, uSigA, uSigR;
      attribute vec4 aMeta;   // kind, weight, rand, rand (0..255)
      attribute vec4 aColor;  // normalized: sqrt-encoded rgb; w·255 = bit7 sodium | 7-bit rand
      varying vec3 vColor;
      varying float vSigma, vSize;
      varying vec4 vShape;

      float rampDown(float thr, float width) { return 1.0 - smoothstep(thr - width, thr, uSunEl); }

      void main() {
        int kind = int(aMeta.x + 0.5);
        float r1 = aMeta.z / 255.0, r2 = aMeta.w / 255.0;
        float cw = floor(aColor.w * 255.0 + 0.5);
        float sodium = step(127.5, cw);
        float r3 = mod(cw, 128.0) / 127.0;
        vec3 col = aColor.rgb * aColor.rgb;

        vec3 wp = earthCurve(position);
        vec3 rel = wp - uCamPos;
        float d = length(rel);

        // ---- switch-on choreography (thresholds in sun elevation, deg) ----
        float on = 1.0;
        float patchN = vnoise2(position.xz / 2600.0 + 17.0) * 0.7 + vnoise2(position.xz / 700.0) * 0.3;
        if (kind <= 5 || kind == 11) {           // photocells: whole neighborhoods in waves
          float thr = mix(-0.3, -4.2, clamp(0.78 * patchN + 0.22 * r2, 0.0, 1.0)) + (kind == 11 ? 0.5 : 0.0);
          on = rampDown(thr, 0.38);
        } else if (kind == 6) {                  // shops & neon first
          on = rampDown(mix(2.4, -2.5, r2), 0.15);
        } else if (kind == 7 || kind == 10) {    // people coming home
          on = rampDown(0.6 - 12.5 * pow(r2, 0.85), 0.12);
          // at night a few lights go off and on again, every few minutes
          float period = 50.0 + 220.0 * r1;
          float slot = floor(uTime / period + r3 * 13.0);
          on *= step(0.05, hash11(slot * 1.37 + r2 * 311.0));
        } else if (kind == 8) {
          on = rampDown(-2.6 - 0.8 * r2, 0.1);
        } else if (kind == 15) {
          on = rampDown(mix(0.0, -3.0, r2), 0.3);
        } else if (kind == 16) {                 // the game ends somewhere during the evening
          float field = hash21(floor(position.xz / 450.0));
          on = rampDown(mix(-1.5, -3.5, field), 0.2) * smoothstep(mix(-11.0, -17.5, fract(field * 7.7)) - 0.3, mix(-11.0, -17.5, fract(field * 7.7)), uSunEl);
          if (field < 0.3) on = 0.0;             // not every field is in use tonight
        }
#ifdef AIRFIELD
        // The airfield is switched on from the tower as the light goes, system by system:
        // r2 is a light's place in that order (the data says which runway it belongs to).
        // The floodlights of the aprons take their time to come up.
        if (kind == 26) {
          on = rampDown(mix(1.5, -2.0, r2), 0.4);   // the greenhouses have been lit since the afternoon
        } else if (kind >= 12 && kind != 15 && kind != 16) {
          on = rampDown(mix(uFieldOn.x, uFieldOn.y, r2), kind == 14 ? uFieldOn.z : 0.04);
        }
#endif
        // A just-struck HPS lamp glows dim and pinkish before reaching full amber.
        if (sodium > 0.5) col = mix(uWarmup * 0.25, col, smoothstep(0.0, 1.0, on));
        // lamps differ: wattage, age, dirt, shielding — a skewed spread of brightness
        float spread = 0.3 + 1.6 * r3 * r3;
#ifdef AIRFIELD
        if (kind == 12 || kind == 13 || kind >= 17) spread = 0.88 + 0.24 * r3;   // airfield lights are kept alike
#endif
        float I = uKindGain[kind] * on * on * spread;

        // ---- animated kinds ----
        float t = uTime;
        if (kind == 8) {                         // aviation beacon, ~1.2 s, incandescent fade
          float x = fract(t / 1.25 + r1);
          I *= smoothstep(0.0, 0.08, x) * (1.0 - smoothstep(0.32, 0.5, x)) * 0.95 + 0.05;
        } else if (kind == 9) {                  // signals: green → amber → red
          vec2 cell = floor(position.xz / 70.0);
          float period = 62.0 + 26.0 * hash21(cell);
          float ph = fract(t / period + hash21(cell + 7.1) + step(0.5, r2) * 0.5);
          col = ph < 0.44 ? uSigG : (ph < 0.5 ? uSigA : uSigR);
        }

#ifdef AIRFIELD
        if (kind == 23) {                        // runway guard lights: a pair flashing in turn
          float x = fract(t * 0.72 + r1);
          I *= smoothstep(0.0, 0.07, x) * (1.0 - smoothstep(0.4, 0.5, x));
        } else if (kind == 27) {                 // sequenced flashers: the flash runs in to the threshold twice a second
          I *= step(fract(t * 2.0 - r1 * 0.92), 0.055);
        }
#endif
        // ---- size, energy, atmosphere ----
        float sizeJit = 1.0 + uIrreg * (2.0 * r1 - 1.0);
        float energy;
#ifdef HALO
        // (a porch light grows less than a street lamp; windows, beacons and signals have no halo)
        float sigma = haloSigma(uKindSize[kind] * sizeJit, d, kind == 10 ? 0.75 : 1.0, energy);
#else
        float sigma = spriteSigma(uKindSize[kind] * sizeJit, d, energy);
#endif
        float turb;
        vec3 tw = twinkle(wp, d, r1, r2, r3, turb);
        vec3 ext = extinction(d);
        float w = aMeta.y / 16.0;
        vColor = col * I * energy * tw * ext * w * uLightsVis * uQualityGain;

        bool onBuilding = kind == 7 || kind == 8;
#ifdef HALO
        float sDab = uMaxSigma;   // the halo sits exactly on its dab: same lift, same depth
#else
        float sDab = sigma;
#endif
        if (!onBuilding) wp.y += sDab * d / uFocal;   // sit the dab on its lamp, not in the ground
        vec4 mv = viewMatrix * vec4(wp, 1.0);
        vec4 mvp = pullForward(mv, sDab, d, uCamPos.y - wp.y);
        // windows and beacons only need to clear their own facade: a few meters, so they
        // never jump in front of the towers standing before them
        if (onBuilding) mvp = vec4(mv.xyz * (1.0 - min(uFacadeClear / d, 0.1)), 1.0);
        gl_Position = projectionMatrix * mvp;
        // heat-haze: sub-pixel drift near the horizon, coherent across neighborhoods
        float sh = uShimmer * uDpr * smoothstep(2500.0, 25000.0, d);
        vec2 q = wp.xz / 260.0;
        vec2 off = vec2(vnoise3(vec3(q, t * 1.7)), vnoise3(vec3(q + 31.0, t * 1.3))) - 0.5;
        gl_Position.xy += off * sh * 2.0 / uRes * gl_Position.w;

        // painterly dabs: resolved lights become rotated, slightly elongated blobs, and a
        // few of them tight pairs — subtle at this scale, but it breaks the mechanical look
        float near = smoothstep(uMinSigma * 1.05, uMinSigma * 1.6, sigma);
        float ang = r3 * 6.2831853;
        float pair = (r1 > 1.0 - uPairs && (kind <= 4 || kind == 6 || kind == 10)) ? 1.15 * near : 0.0;
        #ifdef HALO
        pair = 0.0;
        vShape = vec4(cos(ang), sin(ang), 1.0 + 0.3 * uDabAspect * r2, 0.0);
#else
        vShape = vec4(cos(ang), sin(ang), 1.0 + uDabAspect * near * r2, pair);
#endif
        vSigma = sigma;
        vSize = min(sigma * (6.0 + 2.4 * pair), 64.0);
        gl_PointSize = vSize;
        float lum = dot(vColor, vec3(0.3, 0.5, 0.2));
        if (length(rel.xz) < uCull || lum < 1e-4 || mv.z > -1.0) {
          gl_Position = vec4(2.0, 2.0, 2.0, 1.0); gl_PointSize = 0.0;
        }
      }`,
    fragmentShader: SPRITE_FRAG,
    blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor, blendEquation: THREE.AddEquation,
    depthTest: true, depthWrite: false, transparent: true,
  });
  // One Points object per sector of the view (see sectors.js), each keeping the file
  // order, so a prefix of every bin is still the same uniform subsample of the city.
  const bins = new Map();
  for (let i = 0; i < n; i++) {
    const key = sectorKey(pos[i * 3], -pos[i * 3 + 2]);
    let b = bins.get(key);
    if (!b) bins.set(key, (b = []));
    b.push(i);
  }
  const mat = material(false);
  const group = new THREE.Group();
  const parts = [];
  for (const ids of bins.values()) {
    const m = ids.length;
    const bp = new Float32Array(m * 3), bm = new Uint8Array(m * 4), bc = new Uint8Array(m * 4);
    for (let j = 0; j < m; j++) {
      const i = ids[j];
      bp.set(pos.subarray(i * 3, i * 3 + 3), j * 3);
      bm.set(meta.subarray(i * 4, i * 4 + 4), j * 4);
      bc.set(color.subarray(i * 4, i * 4 + 4), j * 4);
    }
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.BufferAttribute(bp, 3));
    geo.setAttribute('aMeta', new THREE.BufferAttribute(bm, 4));
    geo.setAttribute('aColor', new THREE.BufferAttribute(bc, 4, true));
    geo.boundingSphere = curvedBoundingSphere(bp);
    const points = new THREE.Points(geo, mat);
    points.renderOrder = 10;
    group.add(points);
    parts.push({ geo, ids: Uint32Array.from(ids) });
  }
  // the halos: the lamps within reach of the near growth, in file order
  {
    const [eyeE, eyeN] = CONFIG.camera.position;
    const reach = CONFIG.lights.nearGrowStart * 1.02;
    const ids = [];
    for (let i = 0; i < n; i++) {
      const k = meta[i * 4];
      if (CONFIG.lights.noHalo.includes(k)) continue;
      if (Math.hypot(pos[i * 3] - eyeE, -pos[i * 3 + 2] - eyeN) < reach) ids.push(i);
    }
    const m = ids.length;
    const bp = new Float32Array(m * 3), bm = new Uint8Array(m * 4), bc = new Uint8Array(m * 4);
    for (let j = 0; j < m; j++) {
      const i = ids[j];
      bp.set(pos.subarray(i * 3, i * 3 + 3), j * 3);
      bm.set(meta.subarray(i * 4, i * 4 + 4), j * 4);
      bc.set(color.subarray(i * 4, i * 4 + 4), j * 4);
    }
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.BufferAttribute(bp, 3));
    geo.setAttribute('aMeta', new THREE.BufferAttribute(bm, 4));
    geo.setAttribute('aColor', new THREE.BufferAttribute(bc, 4, true));
    const halos = new THREE.Points(geo, material(true));
    halos.frustumCulled = false; // a few thousand points all around the house
    halos.renderOrder = 9;       // under the dabs
    if (CONFIG.lights.nearHalo > 0) group.add(halos);
    parts.push({ geo, ids: Uint32Array.from(ids) });
    group.userData.halos = m;
  }
  group.setQuality = (q) => {
    const count = Math.max(1, Math.floor(n * q));
    for (const { geo, ids } of parts) {
      // how many of this bin's lights are among the first `count` of the file
      let lo = 0, hi = ids.length;
      while (lo < hi) { const mid = (lo + hi) >> 1; if (ids[mid] < count) lo = mid + 1; else hi = mid; }
      geo.setDrawRange(0, lo);
    }
    mat.uniforms.uQualityGain.value = n / count;
  };
  Object.assign(group.userData, { bins: parts.length - 1 });
  return group;
}

// Light density (for the warm ground wash) and its azimuthal profile (for the
// light-pollution dome), both derived from the data itself.
export function lightDensity(L, meta) {
  const b = meta.lights.bounds;
  const W = 384, H = Math.max(8, Math.round(W * (b.nMax - b.nMin) / (b.eMax - b.eMin)));
  const g = new Float32Array(W * H);
  const az = new Float32Array(36);
  const kg = CONFIG.kinds.map((k) => k[0]);
  for (let i = 0; i < L.n; i++) {
    const w = (L.weight[i] / 16) * (kg[L.kind[i]] || 1);
    const x = Math.floor(((L.e[i] - b.eMin) / (b.eMax - b.eMin)) * W);
    const y = Math.floor(((L.no[i] - b.nMin) / (b.nMax - b.nMin)) * H);
    if (x >= 0 && x < W && y >= 0 && y < H) g[y * W + x] += w;
    const d = Math.hypot(L.e[i], L.no[i]);
    if (d > 800) {
      const bear = (Math.atan2(L.e[i], L.no[i]) / (Math.PI * 2) + 1) % 1;
      az[Math.floor(bear * 36) % 36] += w * Math.exp(-d / 30000) / (1 + d / 6000);
    }
  }
  // blur (separable box ×2)
  const tmp = new Float32Array(W * H);
  const R = 2;
  for (let pass = 0; pass < 2; pass++) {
    for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
      let s = 0, c = 0;
      for (let k = -R; k <= R; k++) { const xx = x + k; if (xx >= 0 && xx < W) { s += g[y * W + xx]; c++; } }
      tmp[y * W + x] = s / c;
    }
    for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
      let s = 0, c = 0;
      for (let k = -R; k <= R; k++) { const yy = y + k; if (yy >= 0 && yy < H) { s += tmp[yy * W + x]; c++; } }
      g[y * W + x] = s / c;
    }
  }
  // normalize by a high percentile so the city reads 0..1
  const sorted = Float32Array.from(g).sort();
  const p = sorted[Math.floor(sorted.length * 0.985)] || 1;
  const tex = new Uint8Array(W * H);
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    // texture row 0 = south (nMin) so that uv.y = (n − nMin)/span
    tex[y * W + x] = Math.round(Math.min(1, Math.sqrt(g[y * W + x] / p)) * 255);
  }
  const texture = new THREE.DataTexture(tex, W, H, THREE.RedFormat, THREE.UnsignedByteType);
  texture.magFilter = THREE.LinearFilter; texture.minFilter = THREE.LinearFilter;
  texture.needsUpdate = true;
  // circular smoothing of the azimuth profile, normalized with a floor
  const sm = new Array(36).fill(0);
  for (let i = 0; i < 36; i++) for (let k = -3; k <= 3; k++) sm[i] += az[(i + k + 36) % 36] * Math.exp(-(k * k) / 6);
  const mx = Math.max(...sm) || 1;
  const pollAz = sm.map((v) => 0.18 + 0.82 * Math.pow(v / mx, 0.8));
  return {
    texture, pollAz,
    bounds: new THREE.Vector4(b.eMin, b.nMin, 1 / (b.eMax - b.eMin), 1 / (b.nMax - b.nMin)),
  };
}
