// What the lamps do to the ground. Every street light throws a pool of its own colour
// on the asphalt under it; shop fronts spill onto the sidewalk; the aprons of the airport
// and the port are floodlit. Added up over the whole city that is the faint light in which
// the streets themselves are seen — ribbons of lit pavement under the strings of pearls —
// and it is what the walls standing along those streets are lit by.
//
// A million lamps cannot be summed per pixel, but they do not move, so the sum is baked
// once at load into three nested maps of irradiance (a clipmap around the house: metres
// per texel grow with distance, as the pixels' footprint on the ground does). The terrain
// and the building bodies read it with one filtered lookup per level.
//
// The pools lean toward the house: at the grazing angle the city is seen from, pavement
// throws most of a lamp's light forward, so the lit patch reaches from the pole toward the
// viewer. The eye never leaves the room, so that too is baked.
import * as THREE from 'three';
import { CONFIG } from './config.js';

// The fourth channel holds the one kind of floodlight that is switched by its own rule:
// the stadiums of Los Angeles, the apron masts of an airfield.
const FIELD = CONFIG.airfield;
const SPORTS = FIELD ? 14 : 16;
// exp(−q) for q in 0…4.6, by table: the bake evaluates it some forty million times
const EXP_N = 1024, EXP_MAX = 4.6;
const EXP = new Float32Array(EXP_N + 1);
for (let i = 0; i <= EXP_N; i++) EXP[i] = Math.exp(-(i / EXP_N) * EXP_MAX);
const EXP_K = EXP_N / EXP_MAX;

export const lightMapUniforms = {
  uLM0: { value: null }, uLM1: { value: null }, uLM2: { value: null },
  uLMB0: { value: new THREE.Vector4(0, 0, 1, 1) },  // eMin, nMin, 1/width, 1/height (m)
  uLMB1: { value: new THREE.Vector4(0, 0, 1, 1) },
  uLMB2: { value: new THREE.Vector4(0, 0, 1, 1) },
  uLMScale: { value: new THREE.Vector3(0, 0, 0) },  // per level: stored value² × this = irradiance
  uLMGround: { value: CONFIG.reflections.ground },
  uLMWater: { value: CONFIG.reflections.water },
  uLMFacade: { value: CONFIG.reflections.facade },
  uLMRoof: { value: CONFIG.reflections.roof },
  uLMFacadeHeight: { value: CONFIG.reflections.facadeHeight },
  uLMSports: { value: FIELD ? new THREE.Vector3(0.96, 0.98, 1.0) : new THREE.Vector3(0.9, 1.0, 0.93) }, // floodlit turf (or concrete)
  uLMField: { value: FIELD ? new THREE.Vector3(FIELD.on[0], FIELD.on[1], FIELD.floodWarmup) : new THREE.Vector3() },
  // the police helicopter's searchlight on the ground (helicopters.js): x, z, radius (m), gain
  uSearch: { value: new THREE.Vector4(0, 0, 1, 0) },
  uSearchCol: { value: new THREE.Vector3(1, 1, 1) },
  // the police car's light bar on the street around it (police.js): x, z, radius (m), gain
  uPolice: { value: new THREE.Vector4(0, 0, 1, 0) },
  uPoliceCol: { value: new THREE.Vector3(0, 0, 0) },
};

// For fragment shaders (needs NOISE and uSunEl, which SKY declares).
// lightMap(xz).rgb is the irradiance of the street lamps at a point of the ground, .a that
// of the stadium floodlights; lampsOn / sportsOn repeat the switch-on choreography of
// lights.js, so a neighbourhood's pavement lights up with its lamps.
export const LIGHTMAP = /* glsl */ `
uniform sampler2D uLM0, uLM1, uLM2;
uniform vec4 uLMB0, uLMB1, uLMB2;
uniform vec3 uLMScale, uLMSports;
uniform float uLMGround, uLMWater, uLMFacade, uLMRoof, uLMFacadeHeight;
// (one lookup wherever a single level covers the point — nearly everywhere; the gradients
// are taken up front because the lookups sit in branches)
float lmWeight(vec4 b, vec2 en) {
  vec2 uv = (en - b.xy) * b.zw;
  vec2 edge = min(uv, 1.0 - uv);
  return clamp(min(edge.x, edge.y) * 14.0, 0.0, 1.0); // a level hands over to the next across its outer 7 %
}
vec4 lmTap(sampler2D t, vec4 b, float s, vec2 en, vec2 dx, vec2 dy) {
  vec4 c = textureGrad(t, (en - b.xy) * b.zw, dx * b.zw, dy * b.zw);
  return c * c * s;
}
vec4 lightMap(vec2 xz) {
  vec2 en = vec2(xz.x, -xz.y);
  vec2 dx = dFdx(en), dy = dFdy(en);
  float w0 = lmWeight(uLMB0, en);
  if (w0 >= 1.0) return lmTap(uLM0, uLMB0, uLMScale.x, en, dx, dy);
  if (w0 > 0.0) return mix(lmTap(uLM1, uLMB1, uLMScale.y, en, dx, dy), lmTap(uLM0, uLMB0, uLMScale.x, en, dx, dy), w0);
  float w1 = lmWeight(uLMB1, en);
  if (w1 >= 1.0) return lmTap(uLM1, uLMB1, uLMScale.y, en, dx, dy);
  vec4 far = lmTap(uLM2, uLMB2, uLMScale.z, en, dx, dy) * lmWeight(uLMB2, en);
  if (w1 > 0.0) return mix(far, lmTap(uLM1, uLMB1, uLMScale.y, en, dx, dy), w1);
  return far;
}
// (the noise is only looked up while the lamps are coming on, between sun −0° and −5°)
float lampsOn(vec2 xz) {
  if (uSunEl < -4.85) return 1.0;
  if (uSunEl > 0.35) return 0.0;
  float patchN = vnoise2(xz / 2600.0 + 17.0) * 0.7 + vnoise2(xz / 700.0) * 0.3;
  float thr = mix(-0.3, -4.2, clamp(0.78 * patchN + 0.11, 0.0, 1.0));
  float on = 1.0 - smoothstep(thr - 0.6, thr, uSunEl);
  return on * on;
}
${FIELD ? `
// (here the fourth channel is the floodlights of the aprons: they come up with their masts)
uniform vec3 uLMField;
float sportsOn(vec2 xz) {
  float thr = mix(uLMField.x, uLMField.y, 0.92);
  float on = 1.0 - smoothstep(thr - uLMField.z, thr, uSunEl);
  return on * on;
}
float sportsOnLA(vec2 xz) {` : `float sportsOn(vec2 xz) {`}
  float field = hash21(floor(xz / 450.0));
  float end = mix(-11.0, -17.5, fract(field * 7.7));
  float on = (1.0 - smoothstep(mix(-1.5, -3.5, field) - 0.2, mix(-1.5, -3.5, field), uSunEl)) * smoothstep(end - 0.3, end, uSunEl);
  return field < 0.3 ? 0.0 : on * on;
}
// the searchlight's patch: a bright core with a soft skirt
uniform vec4 uSearch;
uniform vec3 uSearchCol;
vec3 searchLight(vec2 xz) {
  if (uSearch.w <= 0.0) return vec3(0.0);
  vec2 q = (xz - uSearch.xy) / uSearch.z;
  float r2 = dot(q, q);
  return uSearchCol * uSearch.w * (exp(-1.4 * r2 * r2) + 0.12 * exp(-0.35 * r2));
}
// The police car's light bar on the street: a low lamp, brightest beside the car, reaching
// far. A wall catches it only if it faces the car, and mostly on its lower floors; a roof
// (no xz in its normal) not at all.
uniform vec4 uPolice;
uniform vec3 uPoliceCol;
vec3 policeLight(vec2 xz) {
  if (uPolice.w <= 0.0) return vec3(0.0);
  vec2 q = (xz - uPolice.xy) / uPolice.z;
  float f = 1.0 / (1.0 + dot(q, q));
  return uPoliceCol * uPolice.w * f * f;
}
vec3 policeWall(vec2 xz, vec2 nxz, float h) {
  if (uPolice.w <= 0.0) return vec3(0.0);
  vec2 to = uPolice.xy - xz;
  float facing = max(dot(nxz, to) / (length(to) + 1.0), 0.0);
  return policeLight(xz) * facing * exp(-h / 9.0) * 1.6;
}
// the lamp light arriving at a point of the ground, in scene-linear units before albedo
vec3 lampLight(vec2 xz) {
  if (uSunEl > ${FIELD ? (FIELD.on[0] + 0.1).toFixed(2) : '0.35'} || uLMScale.z <= 0.0) return vec3(0.0); // daylight, or no map
  vec4 lm = lightMap(xz);
  vec3 c = lm.rgb * lampsOn(xz);
  if (lm.a > 0.0) c += uLMSports * lm.a * sportsOn(xz);
  return c;
}
`;

// One level: Gaussian pools summed into a float grid, stored as sqrt-encoded bytes.
function bakeLevel(L, lamp, { e0, e1, n0, n1, W }, eye) {
  const R = CONFIG.reflections;
  const H = Math.max(4, Math.round(W * (n1 - n0) / (e1 - e0)));
  const sx = W / (e1 - e0), sy = H / (n1 - n0);     // texels per metre
  const acc = new Float32Array(W * H * 4);
  const lean = R.lean, reach = 1 + lean;
  const c = [0, 0, 0];
  for (let i = 0; i < L.n; i++) {
    const kind = L.kind[i];
    const spec = R.kinds[kind];
    if (!spec || spec[0] <= 0) continue;
    let sigma = spec[1], spread = 1;
    // (seen from a tower the texels show: a pool is drawn no smaller than one, and dimmed to match)
    if (FIELD && sigma * sx < 1.05) { spread = (sigma * sx / 1.05) ** 2; sigma = 1.05 / sx; }
    const e = L.e[i], n = L.no[i];
    const pad = 3.2 * sigma * reach + 2 / sx;
    if (e < e0 - pad || e > e1 + pad || n < n0 - pad || n > n1 + pad) continue;
    const gain = lamp(i, kind, c) * spec[0] * spread;
    if (gain <= 0) continue;
    const ch = kind === SPORTS ? 3 : 0;
    const lum = 0.3 * c[0] + 0.5 * c[1] + 0.2 * c[2];
    const fx = (e - e0) * sx - 0.5, fy = (n - n0) * sy - 0.5; // texel centres at integers
    const sig = sigma * sx;                                  // in texels
    if (sig < 0.62) {
      // smaller than a texel: deposit the pool's integral over the four texels around it
      const amount = gain * 2 * Math.PI * sig * sig * reach;
      const x0 = Math.floor(fx), y0 = Math.floor(fy), u = fx - x0, v = fy - y0;
      for (let dy = 0; dy < 2; dy++) for (let dx = 0; dx < 2; dx++) {
        const x = x0 + dx, y = y0 + dy;
        if (x < 0 || x >= W || y < 0 || y >= H) continue;
        const w = amount * (dx ? u : 1 - u) * (dy ? v : 1 - v), o = (y * W + x) * 4;
        if (ch) acc[o + 3] += w * lum; else { acc[o] += w * c[0]; acc[o + 1] += w * c[1]; acc[o + 2] += w * c[2]; }
      }
      continue;
    }
    // toward the eye (unit vector in the map plane): the pool is stretched and shifted that way
    let ux = eye[0] - e, uy = eye[1] - n;
    const ud = Math.hypot(ux, uy) || 1; ux /= ud; uy /= ud;
    const k = lean * Math.min(1, ud / 400);                  // (not under our own feet)
    const sr = sig * (1 + k), shift = sig * k * 0.9;
    const rad = Math.ceil(3 * sr + shift);
    const ir2 = 0.5 / (sr * sr), it2 = 0.5 / (sig * sig);
    const xa = Math.max(0, Math.round(fx) - rad), xb = Math.min(W - 1, Math.round(fx) + rad);
    const ya = Math.max(0, Math.round(fy) - rad), yb = Math.min(H - 1, Math.round(fy) + rad);
    for (let y = ya; y <= yb; y++) {
      const dy = y - fy;
      for (let x = xa; x <= xb; x++) {
        const dx = x - fx;
        const a = dx * ux + dy * uy - shift, b = dx * uy - dy * ux;
        const q = a * a * ir2 + b * b * it2;
        if (q >= EXP_MAX) continue;
        const w = gain * EXP[(q * EXP_K) | 0], o = (y * W + x) * 4;
        if (ch) acc[o + 3] += w * lum; else { acc[o] += w * c[0]; acc[o + 1] += w * c[1]; acc[o + 2] += w * c[2]; }
      }
    }
  }
  // Scale: a high percentile of the lit texels (with headroom), so that a few stacked
  // floodlights do not cost the ordinary street its precision. Brighter than that clips.
  let lit = 0;
  const sample = new Float32Array(Math.ceil(acc.length / (4 * 7)));
  for (let o = 0; o < acc.length; o += 4 * 7) { const m = Math.max(acc[o], acc[o + 1], acc[o + 2], acc[o + 3]); if (m > 0) sample[lit++] = m; }
  const sorted = sample.subarray(0, lit).sort();
  const scale = (sorted[Math.floor(lit * 0.998)] || 1) * 2.5;
  const data = new Uint8Array(W * H * 4);
  const inv = 1 / scale;
  for (let o = 0; o < acc.length; o++) { const v = acc[o] * inv; data[o] = v >= 1 ? 255 : (Math.sqrt(v) * 255 + 0.5) | 0; }
  const tex = new THREE.DataTexture(data, W, H, THREE.RGBAFormat, THREE.UnsignedByteType);
  tex.magFilter = THREE.LinearFilter; tex.minFilter = THREE.LinearMipmapLinearFilter;
  tex.generateMipmaps = true;
  tex.wrapS = tex.wrapT = THREE.ClampToEdgeWrapping;
  tex.needsUpdate = true;
  return { tex, scale, bounds: new THREE.Vector4(e0, n0, 1 / (e1 - e0), 1 / (n1 - n0)), W, H };
}

// `lamp(i, kind, out)` writes the light's linear colour into out and returns its
// relative brightness (weight × the lamp-to-lamp spread), as lights.js draws it.
export async function bakeLightMaps(L, lamp, meta, { anisotropy = 1, detail = 1 } = {}) {
  const R = CONFIG.reflections;
  const b = meta.lights.bounds;
  const eye = CONFIG.camera.position;
  const size = (s) => Math.max(256, Math.round(s * detail / 2) * 2);
  const [near, mid] = R.levels;
  const boxes = [
    { e0: near[0], e1: near[1], n0: near[2], n1: near[3], W: size(R.sizes[0]) },
    { e0: mid[0], e1: mid[1], n0: mid[2], n1: mid[3], W: size(R.sizes[1]) },
    { e0: b.eMin, e1: b.eMax, n0: b.nMin, n1: b.nMax, W: size(R.sizes[2]) },
  ];
  const t0 = performance.now();
  const levels = [];
  for (const box of boxes) {
    levels.push(bakeLevel(L, lamp, box, eye));
    await new Promise((r) => setTimeout(r, 0)); // let the page breathe between levels
  }
  levels.forEach((lv, i) => {
    lv.tex.anisotropy = anisotropy;
    lightMapUniforms[`uLM${i}`].value = lv.tex;
    lightMapUniforms[`uLMB${i}`].value.copy(lv.bounds);
  });
  lightMapUniforms.uLMScale.value.set(levels[0].scale, levels[1].scale, levels[2].scale);
  return { levels, ms: performance.now() - t0 };
}
