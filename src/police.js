// A police car on a call: now and then one runs a boulevard below the house with its
// lights on, then switches them off again and is one of the cars.
//
// There is no car. There are the two lamps of its light bar, red and blue, flashing in
// turn — points in the aircraft's light bank — and what they do to the street: the
// pavement and the walls around it flash with them (policeLight in lightmap.js, laid on
// the ground and the building bodies like the helicopter's searchlight).
//
// Everything is a closed form of the clock (so `time=` freezes it like everything else):
// the clock is cut into periods, each with one call; which road, which way, where along it
// and when within the period come from a hash of the period's number.
import { CONFIG } from './config.js';
import { U, srgbHexToLinear } from './glsl.js';
import { lightMapUniforms } from './lightmap.js';

const LIGHTS = 2; // red, blue
export const policeLightCount = () => LIGHTS;

const sstep = (a, b, x) => { x = Math.min(1, Math.max(0, (x - a) / (b - a))); return x * x * (3 - 2 * x); };
// (the integer hash of lights.js)
function hashU32(i) {
  let h = Math.imul(i ^ 0x9e3779b9, 0x85ebca6b);
  h ^= h >>> 13; h = Math.imul(h, 0xc2b2ae35); h ^= h >>> 16;
  return h >>> 0;
}

// The roads it may take: of each path of the right class, the longest stretch inside the
// beat (a circle on the flats), if that is long enough to be worth a run.
export function policeRoutes(paths) {
  const C = CONFIG.police;
  const [be, bn, br] = C.beat;
  const routes = [];
  for (const p of paths) {
    if (!C.classes.includes(Math.min(p.cls, 3))) continue;
    const n = p.pts.length / 2;
    let best = null, first = -1, len = 0;
    for (let k = 0; k <= n; k++) {
      const inside = k < n && Math.hypot(p.pts[k * 2] - be, p.pts[k * 2 + 1] - bn) < br;
      if (inside) {
        if (first < 0) { first = k; len = 0; } else len += Math.hypot(p.pts[k * 2] - p.pts[k * 2 - 2], p.pts[k * 2 + 1] - p.pts[k * 2 - 1]);
      } else if (first >= 0) {
        if (!best || len > best.len) best = { first, count: k - first, len };
        first = -1;
      }
    }
    if (!best || best.len < C.minLength) continue;
    const pts = p.pts.subarray(best.first * 2, (best.first + best.count) * 2);
    const cum = [0];
    for (let k = 1; k < best.count; k++) cum.push(cum[k - 1] + Math.hypot(pts[k * 2] - pts[k * 2 - 2], pts[k * 2 + 1] - pts[k * 2 - 1]));
    routes.push({ pts, cum, len: cum[best.count - 1] });
  }
  return routes;
}

// Where the car is at `time`, or null between calls: { e, n, he, hn (heading), fade }.
export function policeCall(routes, time) {
  const C = CONFIG.police;
  if (!routes.length) return null;
  const T = time + C.offset;
  const k = Math.floor(T / C.period), tl = T - k * C.period;
  const rand = (j) => hashU32((k * 4 + j) >>> 0) / 4294967296;
  const route = routes[Math.floor(rand(0) * routes.length)];
  const dir = rand(1) < 0.5 ? 1 : -1;
  const run = Math.min(route.len, C.speed * C.duration), dur = run / C.speed;
  const td = tl - rand(2) * (C.period - dur);
  if (td < 0 || td > dur) return null;
  let s = rand(3) * (route.len - run) + C.speed * td;
  if (dir < 0) s = route.len - s;
  const { pts, cum } = route;
  let lo = 0, hi = cum.length - 1;
  while (hi - lo > 1) { const mid = (lo + hi) >> 1; if (cum[mid] <= s) lo = mid; else hi = mid; }
  const ae = pts[lo * 2], an = pts[lo * 2 + 1], de = pts[lo * 2 + 2] - ae, dn = pts[lo * 2 + 3] - an;
  const seg = Math.max(cum[lo + 1] - cum[lo], 1e-6), f = Math.min(1, Math.max(0, (s - cum[lo]) / seg));
  const l = Math.hypot(de, dn) || 1;
  return {
    e: ae + de * f, n: an + dn * f, he: dir * de / l, hn: dir * dn / l,
    // the lights come on and go off over a moment, somewhere along the road
    fade: sstep(0, C.fade, td) * sstep(0, C.fade, dur - td),
  };
}

// The light bar: red and blue in turn, each a quick double flash. → [red, blue], 0 or 1
export function policeFlash(time) {
  const ph = (time * CONFIG.police.rate) % 1;
  const x = (ph % 0.5) * 2;
  const on = x < 0.2 || (x > 0.36 && x < 0.56) ? 1 : 0;
  return ph < 0.5 ? [on, 0] : [0, on];
}

export function createPolice(paths, terrain, bank) {
  const C = CONFIG.police;
  const cRed = srgbHexToLinear(C.red), cBlue = srgbHexToLinear(C.blue);
  const routes = policeRoutes(paths);
  const first = bank.alloc(LIGHTS);
  const wash = lightMapUniforms.uPolice.value, washCol = lightMapUniforms.uPoliceCol.value;
  const update = (time, camera) => {
    const p = policeCall(routes, time);
    if (!p) { bank.off(first, LIGHTS); wash.w = 0; return; }
    const [r, b] = policeFlash(time);
    const alt = terrain.height(p.e, p.n) + C.height;
    // The lamps get what the cars' lights get in the vertex shader (traffic.js): lifted by
    // the sprite's own size and slid toward the eye along the line of sight (pullForward in
    // glsl.js), so that seen at a grazing angle they do not sink into the ground — and so
    // that the light bar shows exactly where the headlights around it do.
    const ex = camera.position.x, ey = camera.position.y, en = -camera.position.z;
    const d = Math.hypot(p.e - ex, alt - ey, p.n - en);
    const ang = Math.max(C.sigma / d, CONFIG.lights.minSigmaPx * U.uDpr.value / U.uFocal.value); // the sprite's size (rad)
    const top = alt + ang * d;
    const k = Math.min(0.1, Math.max(0, 3.2 * ang * d / Math.max(ey - top, 25)));
    const le = p.e + (ex - p.e) * k, ln = p.n + (en - p.n) * k, la = top + (ey - top) * k;
    // red on the driver's side
    bank.set(first, le - p.hn * 0.5, ln + p.he * 0.5, la, cRed, C.gain * p.fade * r, C.sigma);
    bank.set(first + 1, le + p.hn * 0.5, ln - p.he * 0.5, la, cBlue, C.gain * p.fade * b, C.sigma);
    wash.set(p.e, -p.n, C.washRadius, C.washGain * p.fade * (r + b));
    washCol.set(cRed[0] * r + cBlue[0] * b, cRed[1] * r + cBlue[1] * b, cRed[2] * r + cBlue[2] * b);
  };
  return { update, routes, at: (time) => policeCall(routes, time) };
}
