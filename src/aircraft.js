// The evening strings of pearls: LAX arrivals on the 3° glideslope from the east, one
// string to each of the two runway complexes, flown side by side as the real parallel
// approaches are, plus departures climbing out over the ocean. A handful of points
// updated on the CPU each frame. The helicopters (helicopters.js) share the light bank.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, NOISE, LIGHT_COMMON, SPRITE_FRAG, lightCommonUniforms, srgbHexToLinear } from './glsl.js';

const R_EARTH = 6371008.8;

// lat, lon → local metres (e, n) around the origin
export function localFrame(meta) {
  const o = meta.origin;
  return (lat, lon) => [
    (lon - o.lon) * Math.cos(o.lat * Math.PI / 180) * R_EARTH * Math.PI / 180,
    (lat - o.lat) * R_EARTH * Math.PI / 180,
  ];
}

// A fixed number of light points written from JavaScript: set(i, …) each frame, then commit().
export function createLightBank(N) {
  const pos = new Float32Array(N * 3), col = new Float32Array(N * 3), sig = new Float32Array(N);
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(pos, 3));
  geo.setAttribute('aCol', new THREE.BufferAttribute(col, 3));
  geo.setAttribute('aSig', new THREE.BufferAttribute(sig, 1));
  for (const a of Object.values(geo.attributes)) a.setUsage(THREE.DynamicDrawUsage);
  const mat = new THREE.ShaderMaterial({
    uniforms: { ...U, ...lightCommonUniforms() },
    vertexShader: /* glsl */ `
      ${CURVE}
      ${NOISE}
      ${LIGHT_COMMON}
      attribute vec3 aCol;
      attribute float aSig;
      varying vec3 vColor; varying float vSigma, vSize; varying vec4 vShape;
      void main() {
        vec3 wp = earthCurve(position);
        float d = length(wp - uCamPos);
        float energy;
        float sigma = spriteSigma(aSig, d, energy);
        float turb;
        vec3 tw = twinkle(wp, d, 0.3, 0.6, 0.9, turb);
        vColor = aCol * energy * mix(vec3(1.0), tw, 0.5) * extinction(d) * max(uLightsVis, 0.5);
        vec4 mv = viewMatrix * vec4(wp, 1.0);
        gl_Position = projectionMatrix * mv;
        vShape = vec4(1.0, 0.0, 1.0, 0.0);
        vSigma = sigma; vSize = min(sigma * 6.0, 64.0); gl_PointSize = vSize;
        if (dot(aCol, aCol) < 1e-8) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); gl_PointSize = 0.0; }
      }`,
    fragmentShader: SPRITE_FRAG,
    blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor,
    depthTest: true, depthWrite: false, transparent: true,
  });
  const points = new THREE.Points(geo, mat);
  points.frustumCulled = false;
  points.renderOrder = 12;
  let used = 0;
  return {
    points,
    alloc(n) { const first = used; used += n; if (used > N) throw new Error('light bank too small'); return first; },
    // e, n, altitude (m); c = linear rgb; s = glow size (m)
    set(i, e, n, alt, c, gain, s) {
      pos[i * 3] = e; pos[i * 3 + 1] = alt; pos[i * 3 + 2] = -n;
      col[i * 3] = c[0] * gain; col[i * 3 + 1] = c[1] * gain; col[i * 3 + 2] = c[2] * gain;
      sig[i] = s;
    },
    off(i, n = 1) { for (let k = i; k < i + n; k++) { col[k * 3] = col[k * 3 + 1] = col[k * 3 + 2] = 0; sig[k] = 1; } },
    commit() {
      geo.attributes.position.needsUpdate = true;
      geo.attributes.aCol.needsUpdate = true;
      geo.attributes.aSig.needsUpdate = true;
    },
  };
}

const LIGHTS_PER = 5; // landing, red nav, green nav, strobe, beacon
export const aircraftLightCount = () =>
  (CONFIG.aircraft.streams.reduce((s, st) => s + st.count, 0) + CONFIG.aircraft.departures.length) * LIGHTS_PER;

export function createAircraft(meta, terrain, bank) {
  const A = CONFIG.aircraft;
  const toLocal = localFrame(meta);
  const hdg = A.runwayHeading * Math.PI / 180;
  const fwd = [Math.sin(hdg), Math.cos(hdg)]; // direction of landing (e, n)
  const left = [-fwd[1], fwd[0]];             // to the pilot's left (south, landing west)
  const P = CONFIG.palette;
  const cLand = srgbHexToLinear(P.aircraftLanding), cRed = srgbHexToLinear(P.navRed), cGreen = srgbHexToLinear(P.navGreen), cStrobe = srgbHexToLinear(P.strobe);
  const tan = Math.tan(A.glide * Math.PI / 180);
  const [camE, camN] = CONFIG.camera.position;

  const streams = A.streams.map((st) => {
    const [e, n] = toLocal(...st.threshold);
    return { ...st, e, n, z: terrain.height(e, n), first: bank.alloc(st.count * LIGHTS_PER), cycle: st.count * st.spacing };
  });
  const departures = A.departures.map((dp) => {
    const rw = streams[dp.stream];
    // the inner runway of the complex: `side` metres to the left of the arrivals' centreline
    const e = rw.e + left[0] * dp.side, n = rw.n + left[1] * dp.side;
    return { ...dp, e, n, z: rw.z, first: bank.alloc(LIGHTS_PER) };
  });
  const VISIBLE = 62000; // m of final approach drawn; an arrival fades in at its far end

  // one aircraft's five lights. (le, ln): unit vector to its left
  const plane = (first, time, seed, e, n, alt, le, ln, landing, fade, strobeOn) => {
    bank.set(first, e, n, alt, cLand, landing, 5);
    // wingtips, ±18 m (left wing red)
    bank.set(first + 1, e + le * 18, n + ln * 18, alt, cRed, A.navGain * fade, 1.6);
    bank.set(first + 2, e - le * 18, n - ln * 18, alt, cGreen, A.navGain * fade, 1.6);
    // white strobes: a double flash about once a second
    const ph = (time + seed * 0.37) % 1.1;
    const strobe = (ph < 0.05 || (ph > 0.16 && ph < 0.21)) && strobeOn ? 1 : 0;
    bank.set(first + 3, e, n, alt + 2, cStrobe, A.strobeGain * strobe * fade, 2.0);
    // red anti-collision beacon on the belly, slower
    const bph = (time * 0.8 + seed * 0.21) % 1;
    bank.set(first + 4, e, n, alt - 3, cRed, A.navGain * 2.2 * (bph < 0.12 ? 1 : 0) * fade, 1.8);
  };

  const update = (time) => {
    streams.forEach((st, si) => {
      for (let s = 0; s < st.count; s++) {
        const first = st.first + s * LIGHTS_PER;
        // distance to go before the threshold; negative = rolling out on the runway
        const x = st.cycle - ((time * st.speed + (s + st.phase) * st.spacing) % st.cycle) - 3000;
        if (x > VISIBLE) { bank.off(first, LIGHTS_PER); continue; }
        const roll = Math.max(-x, 0);
        const along = x > 0 ? x : -roll * (1 - Math.min(roll / 5000, 1) * 0.5);
        const e = st.e - fwd[0] * along, n = st.n - fwd[1] * along;
        // the flare: the last 15 m of height are given up gently
        const alt = st.z + 4 + Math.max(x, 0) * tan + 14 * Math.min(1, Math.max(x, 0) / 400);
        // brightness lobe of the landing lights: they point down the approach path
        const dl = Math.hypot(camE - e, camN - n);
        const dot = ((camE - e) * fwd[0] + (camN - n) * fwd[1]) / dl;
        const lobe = 0.38 + 0.62 * Math.pow(Math.max(dot, 0), 1.5);
        const fadeIn = Math.min(1, (VISIBLE - x) / 6000);
        const landingOn = x > -2500 ? 1 : Math.max(0, 1 - (-2500 - x) / 1500);
        plane(first, time, s + si * 3.3, e, n, alt, left[0], left[1],
          A.landingGain * lobe * fadeIn * landingOn, fadeIn, x < 20000 && x > -800);
      }
    });
    // Departures: rolling west off the inner runway and climbing out over the bay.
    for (const dp of departures) {
      const td = (time + dp.offset) % dp.period;
      if (td >= 170) { bank.off(dp.first, LIGHTS_PER); continue; }
      const dist = 2400 + td * 85;                // m from the arrival threshold, westwards
      const climb = Math.max(0, dist - 2400 - 1500) * 0.11;
      // past the shoreline it turns away, to the south or the north
      const turn = Math.max(0, dist - 9000) * dp.turn;
      const e = dp.e + fwd[0] * dist + left[0] * turn, n = dp.n + fwd[1] * dist + left[1] * turn;
      const alt = dp.z + 10 + climb;
      const fade = Math.min(1, td / 3) * Math.min(1, (170 - td) / 20);
      plane(dp.first, time, dp.stream * 5.1 + 0.5, e, n, alt, left[0], left[1],
        A.landingGain * 0.18 * fade * Math.max(0, 1 - td / 40), fade, true);
    }
  };
  return { update };
}
