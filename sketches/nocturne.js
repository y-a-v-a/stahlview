// Nocturne: the IJ. A sketch, not a piece.
//
// The question it answers: can lights across dark water, seen from the A'DAM tower, be
// made to look like a Whistler nocturne with this way of drawing (a light is a dab)?
// Three things are new compared with Los Angeles and Schiphol, and they are all here:
//
//   1. Reflections. Every light is drawn a second time as a streak lying on the water,
//      at the point where a mirror would show it, as long and as wide as the roughness
//      of the water makes it (see REFL_VERT), and broken up by a moving ripple pattern.
//   2. Bokeh. A light out of focus becomes a disc instead of a dab; so does its streak.
//   3. The painting: mist, a blue-green ground with gold lights, a canvas.
//
// The bank is invented (a quay, a station hall, trains on a viaduct, two ferries and a
// barge) so that there is something to reflect. Nothing here is read from the map.
//
//   sketches/nocturne.html?eye=100&fov=24&time=40&ui=0     every slider is a parameter
import * as THREE from 'three';

// ---------------------------------------------------------------- parameters

const SPEC = [
  ['View'],
  ['eye', 'eye height', 2, 120, 100, 1, 'm'],
  ['fov', 'field of view', 8, 50, 38, 0.5, '°'],
  ['Water'],
  ['rough', 'roughness', 0.02, 0.3, 0.09, 0.005, ''],
  ['stretch', 'stretch', 0.3, 6, 1, 0.05, '×'],
  ['breakup', 'break-up', 0, 1, 0.6, 0.01, ''],
  ['Lens'],
  ['aperture', 'aperture', 0, 4, 1.5, 0.05, ''],
  ['focus', 'focus', 20, 3000, 150, 1, 'm', 'log'],
  ['Air'],
  ['mist', 'mist', 0, 1, 0.5, 0.01, ''],
  ['lights', 'lights', 0.1, 1, 1, 0.01, ''],
  ['exposure', 'exposure', 0.4, 4, 1.6, 0.05, ''],
  ['Paint'],
  ['nocturne', 'nocturne', 0, 1, 0.8, 0.01, ''],
  ['canvas', 'canvas', 0, 1, 0.5, 0.01, ''],
  ['Time'],
  ['speed', 'speed', 0, 4, 1, 0.1, '×'],
];
const PRESETS = {
  'A’DAM tower': { eye: 100, fov: 38, rough: 0.09, stretch: 1, breakup: 0.6, aperture: 1.5, focus: 150, mist: 0.5, exposure: 1.6, nocturne: 0.8, canvas: 0.5, heading: 0, tilt: 0 },
  'From the quay': { eye: 3, fov: 30, rough: 0.09, stretch: 1, breakup: 0.4, aperture: 0.8, focus: 430, mist: 0.6, exposure: 1.6, nocturne: 0.85, canvas: 0.5, heading: 0, tilt: 1.8 },
  'Photograph': { eye: 100, fov: 38, rough: 0.07, stretch: 1, breakup: 0.8, aperture: 0, focus: 430, mist: 0.15, exposure: 1.6, nocturne: 0, canvas: 0, heading: 0, tilt: 0 },
};

const query = new URLSearchParams(location.search);
const P = { heading: 0, tilt: 0 };
for (const s of SPEC) if (s.length > 1) P[s[0]] = s[4];
for (const k of Object.keys(P)) if (query.has(k) && isFinite(Number(query.get(k)))) P[k] = Number(query.get(k));
const FROZEN = query.has('time') ? Number(query.get('time')) : null;
const SHOW_UI = query.get('ui') !== '0';

// ---------------------------------------------------------------- the place (invented)

// x to the right, y up, the far bank is at negative z. The eye stands at x = z = 0.
const NEAR_SHORE = -80, FAR_SHORE = -420;
const SKYLINE_HALF = 2048;                 // the skyline texture covers x = ±2048 m, 2 m a texel

function mulberry32(a) {
  return () => { a |= 0; a = (a + 0x6d2b79f5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
const rnd = mulberry32(22);
const pick = (a) => a[Math.floor(rnd() * a.length)];

const WARM = [1.0, 0.72, 0.42], LAMP = [1.0, 0.8, 0.55], SODIUM = [1.0, 0.62, 0.28], NEUTRAL = [1.0, 0.9, 0.75];
const COOL = [0.75, 0.9, 1.0], TV = [0.5, 0.65, 1.0], RED = [1.0, 0.12, 0.06], GREEN = [0.1, 1.0, 0.45], WHITE = [1, 0.97, 0.9];

/** boxes: x (centre), zf (the face toward the eye), w, d, h, y0 */
const boxes = [];
/** lights: [x, y, z, r, g, b (already times intensity), radius m, phase, flicker type] */
const essential = [], rest = [];
const light = (list, x, y, z, col, I, size = 0.3, type = 0) => list.push([x, y, z, col[0] * I, col[1] * I, col[2] * I, size, rnd() * 100, type]);

function windows(b, pLit, I = 1) {
  const n = Math.floor(b.w / 3.3), floors = Math.floor((b.h - 3) / 3.3);
  for (let i = 0; i < n; i++) for (let j = 0; j < floors; j++) {
    if (rnd() > pLit) continue;
    const r = rnd(), col = r < 0.7 ? WARM : r < 0.9 ? NEUTRAL : r < 0.98 ? COOL : TV;
    light(rest, b.x - b.w / 2 + (i + 0.5) * b.w / n, 2.5 + (j + 0.5) * 3.3, b.zf + 0.4, col, (0.025 + 0.05 * rnd()) * I, 0.5);
  }
}

// the station: a long hall on the water, glazed along its foot
const STATION = { x: -300, zf: FAR_SHORE - 1, w: 340, d: 85, h: 23, y0: 0 };
boxes.push(STATION);
for (let x = -165; x <= 165; x += 2.8) light(essential, STATION.x + x, 5.5, STATION.zf + 0.4, WARM, 0.05, 0.5);
for (let x = -160; x <= 160; x += 11) if (rnd() < 0.7) light(essential, STATION.x + x, 13, STATION.zf + 0.4, NEUTRAL, 0.04, 0.5);

// the viaducts the trains run on, either side of the station
const TRACK_Z = FAR_SHORE - 6, TRACK_Y = 6.5;
for (const s of [-1, 1]) boxes.push({ x: STATION.x + s * 937, zf: FAR_SHORE - 1, w: 1525, d: 10, h: TRACK_Y, y0: 0 });

// the front row behind the viaducts
for (let x = -2000; x < 1700;) {
  const tower = rnd() < 0.06, w = tower ? 24 + rnd() * 12 : 22 + rnd() * 45, h = tower ? 45 + rnd() * 40 : 13 + rnd() * 20;
  if (Math.abs(x + w / 2 - STATION.x) > 175 + w / 2) {
    const b = { x: x + w / 2, zf: FAR_SHORE - 28 - rnd() * 6, w, d: 22 + rnd() * 20, h, y0: 0 };
    boxes.push(b); windows(b, tower ? 0.22 : 0.14);
    if (h > 44) light(essential, b.x, h + 1.5, b.zf - b.d / 2, RED, 0.12, 0.3, 2);
  }
  x += w + 4 + rnd() * 14;
}
// the town behind
for (let i = 0; i < 380; i++) {
  const tower = rnd() < 0.035, r = rnd();
  const b = { x: (rnd() * 2 - 1) * 2600, zf: FAR_SHORE - 90 - r * r * 2600, w: 20 + rnd() * 40, d: 20 + rnd() * 30, h: tower ? 40 + rnd() * 70 : 10 + rnd() * 16, y0: 0 };
  boxes.push(b);
  if (tower) { windows(b, 0.2); light(essential, b.x, b.h + 1.5, b.zf - b.d / 2, RED, 0.12, 0.3, 2); } else if (rnd() < 0.3) windows(b, 0.1);
}
for (let i = 0; i < 3000; i++) {
  const r = rnd(), street = rnd() < 0.7;
  light(rest, (rnd() * 2 - 1) * 3200, street ? 7 + rnd() * 4 : 8 + rnd() * 22, FAR_SHORE - 100 - r * r * 4000, street ? SODIUM : pick([NEUTRAL, WARM, COOL]), street ? 0.22 : 0.08, 0.3);
}
// the quays
for (let x = -1700; x <= 1700; x += 27) light(essential, x + rnd() * 2, 8, FAR_SHORE + 1, LAMP, 0.3, 0.25);
for (let x = -900; x <= 900; x += 32) light(essential, x + rnd() * 2, 7.5, NEAR_SHORE - 2, LAMP, 0.3, 0.25);
// marks on the water: the ferry landings, and buoys along the fairway
const FERRIES = [{ a: [120, NEAR_SHORE - 14], b: [40, FAR_SHORE + 14], phase: 0 }, { a: [-330, NEAR_SHORE - 14], b: [-250, FAR_SHORE + 14], phase: 50 }];
for (const f of FERRIES) { light(essential, f.a[0] + 14, 4, f.a[1] + 10, GREEN, 0.3, 0.2, 1); light(essential, f.b[0] - 14, 4, f.b[1] - 10, RED, 0.3, 0.2, 1); }
for (const [x, z, c] of [[-520, -200, RED], [-900, -310, GREEN], [480, -310, GREEN], [860, -200, RED]]) light(essential, x, 3, z, c, 0.25, 0.2, 1);

// ---------------------------------------------------------------- what moves

const smooth = (s) => { s = Math.min(1, Math.max(0, s)); return s * s * (3 - 2 * s); };
const movers = [];

function ferry(def) {
  const [ax, az] = def.a, [bx, bz] = def.b, L = Math.hypot(bx - ax, bz - az), hx = (bx - ax) / L, hz = (bz - az) / L;
  const lights = [];
  for (const side of [-1, 1]) {
    for (let i = 0; i < 10; i++) lights.push({ a: -10.3 + i * 2.3, u: 4.6, c: side * 3.7, col: COOL, I: 0.06, size: 0.5 });
    lights.push({ a: 0, u: 3.2, c: side * 4.7, col: side < 0 ? RED : GREEN, I: 0.2, size: 0.2 });
  }
  lights.push({ a: -15, u: 7, c: 0, col: WHITE, I: 0.7, size: 0.3 }, { a: 15, u: 7, c: 0, col: WHITE, I: 0.7, size: 0.3 }, { a: 0, u: 9.5, c: 0, col: WHITE, I: 0.3, size: 0.2 });
  return {
    lights, parts: [[34, 3.4, 9, 0.7], [22, 3, 7, 3.9]],
    pose(t) {
      const u = (((t + def.phase) % 100) + 100) % 100;
      const s = u < 35 ? smooth(u / 35) : u < 50 ? 1 : u < 85 ? 1 - smooth((u - 50) / 35) : 0;
      return { x: ax + (bx - ax) * s, z: az + (bz - az) * s, hx, hz };
    },
  };
}
function barge() {
  const lights = [
    { a: -44, u: 5, c: 0, col: WHITE, I: 0.5, size: 0.2 }, { a: 43, u: 7.5, c: 0, col: WHITE, I: 0.5, size: 0.2 },
    { a: 36, u: 6, c: 5.2, col: RED, I: 0.3, size: 0.2 }, { a: 36, u: 6, c: -5.2, col: GREEN, I: 0.3, size: 0.2 },
  ];
  for (let i = 0; i < 3; i++) lights.push({ a: 32 + i * 2.4, u: 4.4, c: 4.3, col: WARM, I: 0.06, size: 0.5 });
  return {
    lights, parts: [[92, 2.6, 10.5, 0.3], [9, 3.2, 8.4, 3.2, 36]],
    pose(t) { const x = 1000 - ((((t * 6 + 760) % 2000) + 2000) % 2000); return { x, z: -250, hx: -1, hz: 0 }; },
  };
}
/** A train: comes in along the viaduct, stands in the hall, leaves on the other side. */
function train(dir, phase) {
  const lights = [], COACH = 26, N = 6;
  for (let k = 0; k < N; k++) for (let i = 0; i < 9; i++) lights.push({ a: 2.6 + k * COACH + i * 2.6, u: TRACK_Y + 2.7, c: 0, col: NEUTRAL, I: 0.07, size: 0.45, z: 1.7 });
  for (const c of [-0.7, 0.7]) {
    lights.push({ a: 0.2, u: TRACK_Y + 1.5, c, col: WHITE, I: 0.5, size: 0.2, z: 1.75, across: c });
    lights.push({ a: N * COACH - 0.2, u: TRACK_Y + 1.5, c, col: RED, I: 0.15, size: 0.2, z: 1.75, across: c });
  }
  return {
    lights, parts: [[N * COACH, 3.6, 3, TRACK_Y + 2.3, N * COACH / 2]], train: true,
    pose(t) {
      const u = (((t + phase) % 240) + 240) % 240;
      // the head of the train, measured along its way: 1400 m out, into the hall, 1400 m out again
      const s = u < 110 ? -1400 * Math.pow(1 - u / 110, 1.4) : u < 130 ? 0 : 1400 * Math.pow((u - 130) / 110, 1.6);
      return { x: STATION.x - dir * (s - 78), z: TRACK_Z, hx: dir, hz: 0 };
    },
  };
}
for (const f of FERRIES) movers.push(ferry(f));
movers.push(barge(), train(1, 60), train(-1, 180));
const MOVING = movers.reduce((n, m) => n + m.lights.length, 0);

// ---------------------------------------------------------------- shaders

const NOISE = /* glsl */`
  float hash21(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
  float vnoise(vec2 p) {
    vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x), mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
  }
`;
// The sky is the whole palette: the water mirrors it and the mist is its horizon.
const SKY = /* glsl */`
  uniform float uMist;
  vec3 skyCol(vec3 d) {
    float e = max(d.y, 0.0);
    vec3 zen = vec3(0.0025, 0.005, 0.009), hor = vec3(0.010, 0.014, 0.018);
    vec3 c = mix(hor, zen, pow(smoothstep(0.0, 0.6, e), 0.55));
    return c + (0.5 + uMist) * vec3(0.030, 0.022, 0.014) * exp(-e * 9.0);   // the glow of the town in the mist
  }
  vec3 fogCol() { return skyCol(vec3(0.0, 0.0, -1.0)); }
`;
const shared = {
  uTime: { value: 0 }, uMist: { value: 0.5 }, uFogK: { value: 0.0006 }, uPxPerRad: { value: 2000 }, uRes: { value: new THREE.Vector2(1, 1) },
  uGain: { value: 20 }, uExposure: { value: 1.6 }, uAp: { value: 1.5 }, uInvFocus: { value: 1 / 150 }, uRough: { value: 0.09 }, uStretch: { value: 1 }, uBreakup: { value: 0.6 },
};

const SKY_MAT = new THREE.ShaderMaterial({
  uniforms: shared, side: THREE.BackSide, depthWrite: false, depthTest: false,
  vertexShader: /* glsl */`varying vec3 vD; void main() { vD = position; gl_Position = projectionMatrix * viewMatrix * vec4(position + cameraPosition, 1.0); }`,
  fragmentShader: /* glsl */`${SKY} varying vec3 vD; void main() { gl_FragColor = vec4(skyCol(normalize(vD)), 1.0); }`,
});

const SOLID_MAT = new THREE.ShaderMaterial({
  uniforms: shared,
  vertexShader: /* glsl */`
    varying vec3 vW; varying float vUp; varying float vH;
    float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    void main() {
      #ifdef USE_INSTANCING
        mat4 m = modelMatrix * instanceMatrix;
      #else
        mat4 m = modelMatrix;
      #endif
      vec4 w = m * vec4(position, 1.0);
      vW = w.xyz; vUp = normal.y; vH = hash(m[3].xz * 0.137);
      gl_Position = projectionMatrix * viewMatrix * w;
    }`,
  fragmentShader: /* glsl */`
    ${SKY}
    uniform float uFogK;
    varying vec3 vW; varying float vUp; varying float vH;
    void main() {
      float d = length(vW - cameraPosition);
      vec3 c = vec3(0.0035, 0.0045, 0.006) * (0.65 + 0.7 * vH);
      if (vUp > 0.5) c *= 1.25;                                             // roofs see the sky
      c += vec3(0.010, 0.006, 0.003) * exp(-max(vW.y, 0.0) / 7.0);          // the street lamps on the lower floors
      gl_FragColor = vec4(mix(c, fogCol(), 1.0 - exp(-uFogK * d)), 1.0);
    }`,
});

// The water itself: a mirror of the sky and of the dark bank, rippled. The lights are not
// in it; they are drawn on top as streaks.
const WATER_MAT = new THREE.ShaderMaterial({
  uniforms: { ...shared, uSkyline: { value: null }, uShore: { value: FAR_SHORE }, uHalf: { value: SKYLINE_HALF } },
  depthWrite: false,
  vertexShader: /* glsl */`varying vec3 vW; void main() { vec4 w = modelMatrix * vec4(position, 1.0); vW = w.xyz; gl_Position = projectionMatrix * viewMatrix * w; }`,
  fragmentShader: /* glsl */`
    ${NOISE} ${SKY}
    uniform float uTime, uFogK, uRough, uShore, uHalf; uniform sampler2D uSkyline;
    varying vec3 vW;
    float ripple(vec2 p, float far) {
      return vnoise(p * 0.11 + vec2(uTime * 0.06, uTime * 0.21)) + far * 0.5 * vnoise(p * 0.47 - vec2(uTime * 0.35, uTime * 0.19))
        + far * far * 0.22 * vnoise(p * vec2(1.9, 1.3) + vec2(uTime * 0.6, -uTime * 0.8));
    }
    void main() {
      vec3 V = vW - cameraPosition; float d = length(V); V /= d;
      float far = 1.0 / (1.0 + d / 400.0);
      vec2 p = vW.xz; float h0 = ripple(p, far);
      vec2 g = vec2(ripple(p + vec2(1.0, 0.0), far), ripple(p + vec2(0.0, 1.0), far)) - h0;
      vec3 N = normalize(vec3(-g.x * uRough * 9.0, 1.0, -g.y * uRough * 9.0));
      vec3 R = reflect(V, N); R.y = abs(R.y) + 1e-3;
      vec3 refl = skyCol(R);
      if (R.z < -1e-3 && vW.z > uShore) {
        // what the mirror shows beyond the shore: sky, unless a building stands in the way
        float t = (uShore - vW.z) / R.z, hx = vW.x + R.x * t, need = R.y * t;
        float have = texture2D(uSkyline, vec2((hx + uHalf) / (2.0 * uHalf), 0.5)).r * 100.0;
        float soft = 1.5 + uRough * t * 1.5;
        vec3 bank = mix(vec3(0.0035, 0.0045, 0.006), fogCol(), 1.0 - exp(-uFogK * t));
        refl = mix(refl, bank, smoothstep(need - soft, need + soft, have));
      }
      float F = 0.02 + 0.98 * pow(1.0 - max(dot(-V, N), 0.0), 5.0);
      vec3 c = mix(vec3(0.0012, 0.0026, 0.0034), refl, F);
      gl_FragColor = vec4(mix(c, fogCol(), 1.0 - exp(-uFogK * d)), 1.0);
    }`,
});

// A light: a soft dab when it is in focus, a disc when it is not, a glow when the mist is thick.
const LIGHT_MAT = new THREE.ShaderMaterial({
  uniforms: shared, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending,
  vertexShader: /* glsl */`
    uniform float uTime, uFogK, uMist, uPxPerRad, uAp, uInvFocus, uGain; uniform vec2 uRes;
    attribute vec3 iPos; attribute vec3 iCol; attribute vec3 iAux;
    varying vec2 vQ; varying vec3 vCol; varying float vBokeh;
    void main() {
      vec4 mv = viewMatrix * vec4(iPos, 1.0);
      float d = length(mv.xyz), tau = uFogK * d;
      float r0 = max(iAux.x / d, 1.2 / uPxPerRad);            // its own size, or the smallest dab
      float rho = uAp * abs(1.0 / d - uInvFocus);             // the blur circle, in radians
      float haze = uMist * tau * 0.004;
      float R = sqrt(r0 * r0 + rho * rho + haze * haze);
      float Rpx = min(R * uPxPerRad, 90.0);
      vec4 clip = projectionMatrix * mv;
      clip.xy += position.xy * 2.2 * Rpx * 2.0 / uRes * clip.w;
      gl_Position = clip; vQ = position.xy * 2.2;
      float f = 1.0 + 0.06 * sin(uTime * (2.0 + fract(iAux.y) * 3.0) + iAux.y) * min(d / 800.0, 1.5);
      if (iAux.z > 1.5) f *= 0.25 + 0.75 * smoothstep(0.0, 1.0, sin(uTime * 1.6 + iAux.y) * 0.5 + 0.5);   // beacon
      else if (iAux.z > 0.5) f *= step(fract(uTime * 0.25 + iAux.y), 0.3);                                 // flashing mark
      vCol = iCol * uGain * f * exp(-tau) / (3.14159 * d * d * R * R) * (R * uPxPerRad / Rpx) * (R * uPxPerRad / Rpx);
      vBokeh = rho * rho / (R * R);
    }`,
  fragmentShader: /* glsl */`
    varying vec2 vQ; varying vec3 vCol; varying float vBokeh;
    void main() {
      float q = length(vQ);
      float dab = 2.0 * exp(-2.0 * q * q);
      float disc = smoothstep(1.08, 0.92, q) * (0.8 + 0.3 * q * q);     // a little brighter at the rim, as lenses do
      gl_FragColor = vec4(vCol * mix(dab, disc, vBokeh), 1.0);
    }`,
});

// The reflection of a light, as a patch lying on the water.
//
// Flat water would show the light at one point, where a mirror would: at an angle a0 below
// the horizon. Rippled water has facets tilted every way, with slopes of about uRough, and
// every facet that happens to send the light to the eye glints. A facet tilted toward the
// eye by an angle t shows the light 2t lower, so the glints spread up and down over
// s = 2·rough·dL/(dE+dL) radians (dE, dL: from the mirror point to the eye and to the
// light), which is the streak. Tilted sideways, a facet moves the glint only sin(a) as
// far, which on the water comes to the same width everywhere: s times the height of the eye.
//
// So the streak is as long, in the picture, from the tower as from the quay. But from the
// tower a low lamp has dL much smaller than dE and s shrinks to a dash under the quay,
// while from the quay it runs most of the way to your feet. uStretch is the painter's
// thumb on that scale.
const REFL_VERT = /* glsl */`
  uniform float uTime, uFogK, uMist, uPxPerRad, uAp, uInvFocus, uRough, uStretch, uBreakup, uGain, uShore, uHalf, uExposure;
  uniform sampler2D uSkyline;
  attribute vec3 iPos; attribute vec3 iCol; attribute vec3 iAux;
  varying vec3 vCol; varying vec2 vW; varying vec2 vHv; varying vec4 vPar;
  void main() {
    float hE = cameraPosition.y, hL = iPos.y;
    vec2 hv = iPos.xz - cameraPosition.xz; float Rh = length(hv); hv /= Rh;
    float rP = Rh * hE / (hE + hL);
    float dE = sqrt(rP * rP + hE * hE), dL = sqrt((Rh - rP) * (Rh - rP) + hL * hL);
    float a0 = atan(hE, rP);
    float s = 2.0 * uRough * dL / (dE + dL) * uStretch;
    // out of focus, in the mist, or too small to draw: the same blur as the light itself
    float dist = dE + dL, tau = uFogK * dist;
    float r0 = max(iAux.x / dist, 1.2 / uPxPerRad), rho = uAp * abs(1.0 / dist - uInvFocus), haze = uMist * tau * 0.004;
    float blur = sqrt(r0 * r0 + rho * rho + haze * haze);
    float sLong = sqrt(s * s + blur * blur);                               // radians, up and down the picture
    float wide = sqrt(s * s / (uStretch * uStretch) * hE * hE + blur * blur * dE * dE);   // metres, across
    // the patch: from 2.5 s above the mirror point (but never beyond the light) to 2.5 s below
    float aTop = max(a0 - 2.2 * sLong, atan(hE, Rh * 0.995)), aBot = min(a0 + 2.2 * sLong, 1.3);
    float r = hE / tan(position.y > 0.0 ? aTop : aBot);
    vec2 across = vec2(-hv.y, hv.x);
    vec2 p = cameraPosition.xz + hv * r + across * position.x * 2.2 * wide;
    gl_Position = projectionMatrix * viewMatrix * vec4(p.x, 0.0, p.y, 1.0);
    vW = p; vHv = hv;
    float f = 1.0;
    if (iAux.z > 1.5) f = 0.25 + 0.75 * smoothstep(0.0, 1.0, sin(uTime * 1.6 + iAux.y) * 0.5 + 0.5);
    else if (iAux.z > 0.5) f = step(fract(uTime * 0.25 + iAux.y), 0.3);
    float fresnel = 0.02 + 0.98 * pow(1.0 - sin(a0), 5.0);
    vCol = iCol * uGain * f * fresnel * exp(-tau) / (6.28318 * dist * dist * (wide / dE) * sLong);
    bool gone = hL < 0.2 || iPos.z > cameraPosition.z;
    // a light behind the front row only reaches the water if it clears the roofs on the shore
    if (iPos.z < uShore - 45.0) {
      vec2 P = cameraPosition.xz + hv * rP;
      float k = (uShore - P.y) / (iPos.z - P.y), roof = texture2D(uSkyline, vec2((P.x + (iPos.x - P.x) * k + uHalf) / (2.0 * uHalf), 0.5)).r * 100.0;
      if (k < 0.0 || hL * k < roof) gone = true;
    }
    // and a streak spread so thin that it cannot be seen is not drawn: those are the costly ones
    if (max(vCol.r, max(vCol.g, vCol.b)) * uExposure < 0.004) gone = true;
    if (gone) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); return; }
    // ripples are about 2.5 m; they stop showing where that is less than a pixel, or less than the blur
    float ripplePx = 2.5 * sin(a0) / dE * uPxPerRad;
    float keep = uBreakup * clamp(ripplePx / 1.5, 0.0, 1.0) * clamp(2.0 / (blur * dE + 1e-3), 0.0, 1.0);
    vPar = vec4(a0, sLong, wide, keep);
  }`;
const REFL_MAT = new THREE.ShaderMaterial({
  uniforms: { ...shared, uSkyline: { value: null }, uShore: { value: FAR_SHORE }, uHalf: { value: SKYLINE_HALF } },
  transparent: true, depthWrite: false, blending: THREE.AdditiveBlending,
  vertexShader: REFL_VERT,
  fragmentShader: /* glsl */`
    ${NOISE}
    uniform float uTime;
    varying vec3 vCol; varying vec2 vW; varying vec2 vHv; varying vec4 vPar;
    void main() {
      vec2 rel = vW - cameraPosition.xz;
      float along = dot(rel, vHv), side = dot(rel, vec2(-vHv.y, vHv.x));
      float gw = (atan(cameraPosition.y, along) - vPar.x) / vPar.y, gu = side / vPar.z;
      // the patch is cut at 2.2 s; fade to nothing before the cut, so that no edge shows
      float env = exp(-0.5 * (gu * gu + gw * gw)) * smoothstep(2.2, 1.3, max(abs(gu), abs(gw)));
      float near = 1.0 / (1.0 + length(rel) / 120.0);
      float n = 0.5 * vnoise(vW * 0.42 + vec2(uTime * 0.35, uTime * 0.9)) + 0.5 * mix(vnoise(vW * 1.1 - vec2(uTime * 0.8, uTime * 0.5)), vnoise(vW * vec2(3.4, 2.3) + vec2(uTime * 1.1, -uTime * 1.4)), near);
      float glint = smoothstep(0.42, 0.72, n) * 3.0;
      gl_FragColor = vec4(vCol * env * mix(1.0, glint, vPar.w), 1.0);
    }`,
});

// ---------------------------------------------------------------- the scene

const canvas = document.getElementById('c');
const renderer = new THREE.WebGLRenderer({ canvas, antialias: false, powerPreference: 'high-performance' });
renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
renderer.autoClear = false;
const scene = new THREE.Scene();
const camera = new THREE.PerspectiveCamera(24, 1, 3, 16000);
camera.rotation.order = 'YXZ';

const sky = new THREE.Mesh(new THREE.SphereGeometry(100, 24, 12), SKY_MAT);
sky.frustumCulled = false; sky.renderOrder = -3; scene.add(sky);

const water = new THREE.Mesh(new THREE.PlaneGeometry(16000, 9000).rotateX(-Math.PI / 2), WATER_MAT);
water.position.set(0, 0, -3900); water.renderOrder = -2; scene.add(water);

const unit = new THREE.BoxGeometry(1, 1, 1);
const solids = new THREE.InstancedMesh(unit, SOLID_MAT, boxes.length + 2);
{
  const m = new THREE.Matrix4(), put = (i, x, y, z, w, h, d) => { m.makeScale(w, h, d); m.setPosition(x, y, z); solids.setMatrixAt(i, m); };
  boxes.forEach((b, i) => put(i, b.x, b.y0 + b.h / 2, b.zf - b.d / 2, b.w, b.h, b.d));
  put(boxes.length, 0, 0, FAR_SHORE - 4500, 16000, 3, 9000);        // the far bank, its quay wall facing the water
  put(boxes.length + 1, 0, 0, NEAR_SHORE + 300, 16000, 3, 600);     // the near bank
  solids.frustumCulled = false; scene.add(solids);
}
for (const mv of movers) {
  mv.group = new THREE.Group();
  for (const [len, h, wid, yc, xc = 0] of mv.parts) {
    const part = new THREE.Mesh(unit, SOLID_MAT); part.scale.set(len, h, wid); part.position.set(xc, yc, 0); part.frustumCulled = false; mv.group.add(part);
  }
  scene.add(mv.group);
}

// the skyline the water mirrors: the tallest thing standing on the shore, per 2 m of bank
{
  const n = 2048, data = new Uint8Array(n * 4);
  for (const b of boxes) {
    if (b.zf < FAR_SHORE - 40) continue;
    const i0 = Math.max(0, Math.floor((b.x - b.w / 2 + SKYLINE_HALF) / 2)), i1 = Math.min(n - 1, Math.ceil((b.x + b.w / 2 + SKYLINE_HALF) / 2));
    for (let i = i0; i <= i1; i++) data[i * 4] = Math.max(data[i * 4], Math.min(255, Math.round(b.h * 2.55)));
  }
  const tex = new THREE.DataTexture(data, n, 1, THREE.RGBAFormat);
  tex.minFilter = tex.magFilter = THREE.LinearFilter; tex.needsUpdate = true;
  WATER_MAT.uniforms.uSkyline.value = REFL_MAT.uniforms.uSkyline.value = tex;
}

// the lights: what moves first, then what must always show, then the rest in random order,
// so that any prefix of the buffer is an even thinning of the town
for (let i = rest.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [rest[i], rest[j]] = [rest[j], rest[i]]; }
const fixed = [...essential, ...rest], COUNT = MOVING + fixed.length;
const aPos = new Float32Array(COUNT * 3), aCol = new Float32Array(COUNT * 3), aAux = new Float32Array(COUNT * 3);
{
  let i = 0;
  for (const mv of movers) for (const l of mv.lights) { aCol.set([l.col[0] * l.I, l.col[1] * l.I, l.col[2] * l.I], i * 3); aAux.set([l.size, rnd() * 100, 0], i * 3); i++; }
  for (const l of fixed) { aPos.set(l.slice(0, 3), i * 3); aCol.set(l.slice(3, 6), i * 3); aAux.set(l.slice(6, 9), i * 3); i++; }
}
const posAttr = new THREE.InstancedBufferAttribute(aPos, 3); posAttr.setUsage(THREE.DynamicDrawUsage);
const colAttr = new THREE.InstancedBufferAttribute(aCol, 3), auxAttr = new THREE.InstancedBufferAttribute(aAux, 3);
function sprites(material, order) {
  const g = new THREE.InstancedBufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute([-1, -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0], 3));
  g.setIndex([0, 1, 2, 0, 2, 3]);
  g.setAttribute('iPos', posAttr); g.setAttribute('iCol', colAttr); g.setAttribute('iAux', auxAttr);
  const mesh = new THREE.Mesh(g, material); mesh.frustumCulled = false; mesh.renderOrder = order; scene.add(mesh);
  return g;
}
const reflGeo = sprites(REFL_MAT, 1), lightGeo = sprites(LIGHT_MAT, 2);

function moveThings(t) {
  let i = 0;
  for (const mv of movers) {
    const p = mv.pose(t);
    mv.group.position.set(p.x, 0, p.z); mv.group.rotation.y = Math.atan2(-p.hz, p.hx);
    for (const l of mv.lights) {
      // a train's lights sit on the side of the coach that faces the water, whichever way it runs
      const cx = mv.train ? 0 : -l.c * p.hz, cz = mv.train ? l.z : l.c * p.hx, ax = mv.train && l.across ? l.across * 0 : 0;
      aPos[i * 3] = p.x + l.a * p.hx + cx + ax; aPos[i * 3 + 1] = l.u; aPos[i * 3 + 2] = p.z + l.a * p.hz + cz; i++;
    }
  }
  posAttr.needsUpdate = true;
}

// ---------------------------------------------------------------- from the scene to the canvas

const tri = new THREE.BufferGeometry();
tri.setAttribute('position', new THREE.Float32BufferAttribute([-1, -1, 0, 3, -1, 0, -1, 3, 0], 3));
const quad = new THREE.Mesh(tri, null); quad.frustumCulled = false;
const quadScene = new THREE.Scene(); quadScene.add(quad);
const quadCam = new THREE.Camera();
const FS_VERT = /* glsl */`varying vec2 vUv; void main() { vUv = position.xy * 0.5 + 0.5; gl_Position = vec4(position.xy, 0.0, 1.0); }`;
const fsMat = (fragmentShader, uniforms, extra = {}) => new THREE.ShaderMaterial({ vertexShader: FS_VERT, fragmentShader, uniforms, depthTest: false, depthWrite: false, ...extra });

const downMat = fsMat(/* glsl */`
  uniform sampler2D tSrc; uniform vec2 uTexel; varying vec2 vUv;
  void main() {
    vec3 c = texture2D(tSrc, vUv).rgb * 4.0;
    c += texture2D(tSrc, vUv + uTexel * vec2(1.0, 1.0)).rgb + texture2D(tSrc, vUv + uTexel * vec2(-1.0, 1.0)).rgb;
    c += texture2D(tSrc, vUv + uTexel * vec2(1.0, -1.0)).rgb + texture2D(tSrc, vUv + uTexel * vec2(-1.0, -1.0)).rgb;
    gl_FragColor = vec4(c / 8.0, 1.0);
  }`, { tSrc: { value: null }, uTexel: { value: new THREE.Vector2() } });
const upMat = fsMat(/* glsl */`
  uniform sampler2D tSrc; uniform vec2 uTexel; varying vec2 vUv;
  void main() {
    vec3 c = texture2D(tSrc, vUv + uTexel * vec2(2.0, 0.0)).rgb + texture2D(tSrc, vUv + uTexel * vec2(-2.0, 0.0)).rgb;
    c += texture2D(tSrc, vUv + uTexel * vec2(0.0, 2.0)).rgb + texture2D(tSrc, vUv + uTexel * vec2(0.0, -2.0)).rgb;
    c += 2.0 * (texture2D(tSrc, vUv + uTexel * vec2(1.0, 1.0)).rgb + texture2D(tSrc, vUv + uTexel * vec2(-1.0, 1.0)).rgb);
    c += 2.0 * (texture2D(tSrc, vUv + uTexel * vec2(1.0, -1.0)).rgb + texture2D(tSrc, vUv + uTexel * vec2(-1.0, -1.0)).rgb);
    gl_FragColor = vec4(c / 12.0, 1.0);
  }`, { tSrc: { value: null }, uTexel: { value: new THREE.Vector2() } }, { blending: THREE.AdditiveBlending, transparent: true });

// The painting: a blue-green ground that is never quite black, lights that stay gold,
// thin horizontal washes and the weave of a canvas.
const finalMat = fsMat(/* glsl */`
  ${NOISE}
  uniform sampler2D tScene, tBloom; uniform float uBloom, uExposure, uNocturne, uCanvas, uSeed; varying vec2 vUv;
  void main() {
    vec3 c = (texture2D(tScene, vUv).rgb + texture2D(tBloom, vUv).rgb * uBloom) * uExposure;
    float m = max(max(c.r, c.g), max(c.b, 1e-4)); c *= (1.0 - exp(-m)) / m;          // bright lights keep their colour
    float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
    // what is warm is a light and stays gold; everything else sinks into the ground
    float warm = clamp((c.r - c.b) / (l + 0.02) * 1.6, 0.0, 1.0);
    vec3 ground = l * vec3(0.62, 1.0, 1.06) + vec3(0.004, 0.011, 0.014);
    vec3 gold = mix(c, l * vec3(1.45, 1.0, 0.42), 0.45);
    c = mix(c, mix(ground, gold, warm), uNocturne);
    vec2 px = gl_FragCoord.xy;
    float weave = sin(px.x * 2.094) * sin(px.y * 2.094);
    float wash = vnoise(px * vec2(0.003, 0.045)) - 0.5, tooth = vnoise(px * 0.5) - 0.5;
    c *= 1.0 + uCanvas * (0.05 * weave + 0.12 * wash + 0.05 * tooth);
    vec2 v = vUv - 0.5; c *= 1.0 - 0.35 * dot(v, v);
    c = pow(max(c, 0.0), vec3(1.0 / 2.2));
    c += (hash21(px + uSeed) - 0.5) * (1.5 / 255.0 + 0.02 * uCanvas * 0.5);
    gl_FragColor = vec4(c, 1.0);
  }`, { tScene: { value: null }, tBloom: { value: null }, uBloom: { value: 0.1 }, uExposure: { value: 1.6 }, uNocturne: { value: 0.8 }, uCanvas: { value: 0.5 }, uSeed: { value: 0 } });

const LEVELS = 6;
let sceneRT = null, mips = [];
function resize() {
  const w = window.innerWidth, h = window.innerHeight;
  renderer.setSize(w, h, false);
  const size = renderer.getDrawingBufferSize(new THREE.Vector2());
  sceneRT?.dispose(); mips.forEach((m) => m.dispose());
  sceneRT = new THREE.WebGLRenderTarget(size.x, size.y, { type: THREE.HalfFloatType, samples: 4, depthBuffer: true });
  mips = [];
  for (let i = 0, mw = size.x, mh = size.y; i < LEVELS; i++) {
    mw = Math.max(1, mw >> 1); mh = Math.max(1, mh >> 1);
    mips.push(new THREE.WebGLRenderTarget(mw, mh, { type: THREE.HalfFloatType, depthBuffer: false, minFilter: THREE.LinearFilter, magFilter: THREE.LinearFilter }));
  }
  camera.aspect = size.x / size.y;
  shared.uRes.value.copy(size);
}
window.addEventListener('resize', resize); resize();

function pass(mat, target) { quad.material = mat; renderer.setRenderTarget(target); renderer.render(quadScene, quadCam); }

// ---------------------------------------------------------------- looking around, and the panel

const outputs = {};
function buildPanel() {
  const panel = document.getElementById('panel');
  if (!SHOW_UI) { panel.classList.add('hidden'); document.getElementById('title').classList.add('hidden'); return; }
  for (const s of SPEC) {
    if (s.length === 1) { const h = document.createElement('h2'); h.textContent = s[0]; panel.append(h); continue; }
    const [key, label, min, max, , step, unit, scale] = s, log = scale === 'log';
    const row = document.createElement('label'); row.className = 'row';
    const name = document.createElement('span'); name.textContent = label;
    const input = document.createElement('input'); input.type = 'range';
    input.min = log ? Math.log(min) : min; input.max = log ? Math.log(max) : max; input.step = log ? 0.001 : step;
    const out = document.createElement('output');
    const show = () => { input.value = log ? Math.log(P[key]) : P[key]; out.textContent = `${+P[key].toFixed(step < 0.1 ? 2 : step < 1 ? 1 : 0)}${unit}`; };
    input.addEventListener('input', () => { P[key] = log ? Math.round(Math.exp(Number(input.value))) : Number(input.value); show(); });
    outputs[key] = show; show();
    row.append(name, input, out); panel.append(row);
  }
  const h = document.createElement('h2'); h.textContent = 'Start from'; panel.append(h);
  const buttons = document.createElement('div'); buttons.className = 'buttons'; panel.append(buttons);
  for (const [name, values] of Object.entries(PRESETS)) {
    const b = document.createElement('button'); b.textContent = name;
    b.addEventListener('click', () => { Object.assign(P, values); Object.values(outputs).forEach((f) => f()); });
    buttons.append(b);
  }
  const link = document.createElement('button'); link.textContent = 'Copy link to this look';
  link.addEventListener('click', async () => {
    const q = Object.entries(P).map(([k, v]) => `${k}=${+Number(v).toFixed(3)}`).join('&');
    const url = `${location.origin}${location.pathname}?${q}`;
    try { await navigator.clipboard.writeText(url); link.textContent = 'Copied'; } catch { history.replaceState(null, '', url); link.textContent = 'In the address bar'; }
    setTimeout(() => { link.textContent = 'Copy link to this look'; }, 1600);
  });
  buttons.append(link);
  const p = document.createElement('p'); p.textContent = 'Drag to look, scroll to zoom, space to pause, U hides this.'; panel.append(p);
}
buildPanel();

let paused = false, drag = null;
canvas.addEventListener('pointerdown', (e) => { drag = { x: e.clientX, y: e.clientY }; canvas.setPointerCapture(e.pointerId); });
canvas.addEventListener('pointermove', (e) => {
  if (!drag) return;
  const k = P.fov / window.innerHeight;
  P.heading -= (e.clientX - drag.x) * k; P.tilt += (e.clientY - drag.y) * k;
  P.heading = Math.max(-75, Math.min(75, P.heading)); P.tilt = Math.max(-40, Math.min(25, P.tilt));
  drag = { x: e.clientX, y: e.clientY };
});
canvas.addEventListener('pointerup', () => { drag = null; });
canvas.addEventListener('wheel', (e) => { e.preventDefault(); P.fov = Math.max(8, Math.min(50, P.fov * Math.exp(e.deltaY * 0.0015))); outputs.fov?.(); }, { passive: false });
window.addEventListener('keydown', (e) => {
  if (e.key === ' ') { paused = !paused; e.preventDefault(); }
  if (e.key === 'u' || e.key === 'U') { document.getElementById('panel').classList.toggle('hidden'); document.getElementById('title').classList.toggle('hidden'); }
});

// ---------------------------------------------------------------- the frame

let clock = FROZEN ?? 40, last = performance.now(), frames = 0;
function frame(now) {
  const dt = Math.min(0.1, (now - last) / 1000); last = now;
  if (FROZEN === null && !paused) clock += dt * P.speed;

  // high up the eye is in the tower, 80 m from the water; low down it stands on the edge of the quay
  camera.fov = P.fov; camera.position.set(0, P.eye, (NEAR_SHORE + 1) * (1 - smooth((P.eye - 5) / 55)));
  const fovRad = P.fov * Math.PI / 180;
  // looking 8.4° down puts the horizon in the upper third at the default field of view; zooming keeps the centre
  camera.rotation.set((P.tilt - 8.4) * Math.PI / 180, -P.heading * Math.PI / 180, 0);
  camera.updateProjectionMatrix();

  shared.uTime.value = clock % 3600; shared.uMist.value = P.mist; shared.uFogK.value = 0.00012 + P.mist * 0.0011;
  shared.uPxPerRad.value = shared.uRes.value.y / (2 * Math.tan(fovRad / 2));
  shared.uAp.value = P.aperture; shared.uInvFocus.value = 1 / P.focus;
  shared.uExposure.value = P.exposure; shared.uRough.value = P.rough; shared.uStretch.value = P.stretch; shared.uBreakup.value = P.breakup;
  const n = MOVING + essential.length + Math.floor(rest.length * P.lights);
  lightGeo.instanceCount = reflGeo.instanceCount = n;
  moveThings(clock);

  renderer.setRenderTarget(sceneRT); renderer.clear(); renderer.render(scene, camera);
  // the glow: down a chain of halvings and back up, each level added to the one above
  for (let i = 0; i < LEVELS; i++) {
    const src = i ? mips[i - 1] : sceneRT;
    downMat.uniforms.tSrc.value = src.texture; downMat.uniforms.uTexel.value.set(1 / src.width, 1 / src.height); pass(downMat, mips[i]);
  }
  for (let i = LEVELS - 1; i > 0; i--) {
    upMat.uniforms.tSrc.value = mips[i].texture; upMat.uniforms.uTexel.value.set(1 / mips[i].width, 1 / mips[i].height); pass(upMat, mips[i - 1]);
  }
  finalMat.uniforms.tScene.value = sceneRT.texture; finalMat.uniforms.tBloom.value = mips[0].texture;
  finalMat.uniforms.uBloom.value = (0.035 + 0.11 * P.mist) / LEVELS * 3; finalMat.uniforms.uExposure.value = P.exposure;
  finalMat.uniforms.uNocturne.value = P.nocturne; finalMat.uniforms.uCanvas.value = P.canvas;
  finalMat.uniforms.uSeed.value = FROZEN === null ? (now % 1000) * 0.37 : 0;
  pass(finalMat, null);

  if (++frames === 3) window.__ready = true;
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
