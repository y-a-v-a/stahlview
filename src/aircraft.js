// The evening string of pearls: LAX arrivals on the 3° glideslope from the east,
// plus one departure climbing out over the ocean. A handful of points updated on
// the CPU each frame.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, NOISE, LIGHT_COMMON, SPRITE_FRAG, lightCommonUniforms, srgbHexToLinear } from './glsl.js';

const R_EARTH = 6371008.8;

export function createAircraft(meta, terrain) {
  const A = CONFIG.aircraft;
  const o = meta.origin;
  const toLocal = (lat, lon) => [
    (lon - o.lon) * Math.cos(o.lat * Math.PI / 180) * R_EARTH * Math.PI / 180,
    (lat - o.lat) * R_EARTH * Math.PI / 180,
  ];
  const hdg = A.runwayHeading * Math.PI / 180;
  const fwd = [Math.sin(hdg), Math.cos(hdg)]; // direction of landing (e, n)
  const runways = A.thresholds.map(([lat, lon]) => {
    const [e, n] = toLocal(lat, lon);
    return { e, n, z: terrain.height(e, n) };
  });
  // Arrivals alternate between the two runways, one every `spacing` metres of approach.
  const NARR = 8;
  const LIGHTS_PER = 5; // landing, red nav, green nav, strobe, beacon
  const NDEP = 1;
  const N = (NARR + NDEP) * LIGHTS_PER;
  const pos = new Float32Array(N * 3), col = new Float32Array(N * 3), sig = new Float32Array(N);
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(pos, 3));
  geo.setAttribute('aCol', new THREE.BufferAttribute(col, 3));
  geo.setAttribute('aSig', new THREE.BufferAttribute(sig, 1));
  const P = CONFIG.palette;
  const cLand = srgbHexToLinear(P.aircraftLanding), cRed = srgbHexToLinear(P.navRed), cGreen = srgbHexToLinear(P.navGreen), cStrobe = srgbHexToLinear(P.strobe);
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

  const tan = Math.tan(A.glide * Math.PI / 180);
  const camE = 0, camN = 0;
  const set = (slot, k, e, n, alt, c, gain, s) => {
    const i = slot * LIGHTS_PER + k;
    pos[i * 3] = e; pos[i * 3 + 1] = alt; pos[i * 3 + 2] = -n;
    col[i * 3] = c[0] * gain; col[i * 3 + 1] = c[1] * gain; col[i * 3 + 2] = c[2] * gain;
    sig[i] = s;
  };
  const off = (slot) => { for (let k = 0; k < LIGHTS_PER; k++) set(slot, k, 0, 0, 0, [0, 0, 0], 0, 1); };

  points.update = (time) => {
    const cycle = NARR * A.spacing;
    for (let s = 0; s < NARR; s++) {
      const rw = runways[s % 2];
      // distance to go before the threshold; negative = rolling out on the runway
      const x = cycle - ((time * A.speed + s * A.spacing + (s % 2) * 1700) % cycle) - 3000;
      if (x > 62000) { off(s); continue; }
      const roll = Math.max(-x, 0);
      const along = x > 0 ? x : -roll * (1 - Math.min(roll / 5000, 1) * 0.5);
      const e = rw.e - fwd[0] * along, n = rw.n - fwd[1] * along;
      const alt = rw.z + 18 + Math.max(x, 0) * tan;
      // brightness lobe of the landing lights: they point down the approach path
      const toCam = [camE - e, camN - n];
      const dl = Math.hypot(toCam[0], toCam[1]);
      const dot = (toCam[0] * fwd[0] + toCam[1] * fwd[1]) / dl;
      const lobe = 0.38 + 0.62 * Math.pow(Math.max(dot, 0), 1.5);
      const fadeIn = Math.min(1, (62000 - x) / 6000);
      const landingOn = x > -2500 ? 1 : Math.max(0, 1 - (-2500 - x) / 1500);
      set(s, 0, e, n, alt, cLand, A.landingGain * lobe * fadeIn * landingOn, 5);
      // wingtips: ±18 m perpendicular to the track (left wing red)
      const le = -fwd[1], ln = fwd[0];
      set(s, 1, e + le * 18, n + ln * 18, alt, cRed, A.navGain * fadeIn, 1.6);
      set(s, 2, e - le * 18, n - ln * 18, alt, cGreen, A.navGain * fadeIn, 1.6);
      // white strobes: double flash ~1 Hz once within ~20 km
      const ph = (time + s * 0.37) % 1.1;
      const strobe = (ph < 0.05 || (ph > 0.16 && ph < 0.21)) && x < 20000 && x > -800 ? 1 : 0;
      set(s, 3, e, n, alt + 2, cStrobe, A.strobeGain * strobe * fadeIn, 2.0);
      // red anti-collision beacon on the belly, slower
      const bph = (time * 0.8 + s * 0.21) % 1;
      set(s, 4, e, n, alt - 3, cRed, A.navGain * 2.2 * (bph < 0.12 ? 1 : 0) * fadeIn, 1.8);
    }
    // One departure: rolling west off 25R and climbing out over the bay, every ~4 min.
    const dslot = NARR;
    const T = 240, td = time % T;
    if (td < 170) {
      const rw = runways[0];
      const dist = 2400 + td * 85;                // m from the threshold, westwards
      const climb = Math.max(0, dist - 2400 - 1500) * 0.11;
      const e = rw.e + fwd[0] * dist, n = rw.n + fwd[1] * dist - Math.max(0, dist - 9000) * 0.25;
      const alt = rw.z + 10 + climb;
      const fade = Math.min(1, td / 3) * Math.min(1, (170 - td) / 20);
      set(dslot, 0, e, n, alt, cLand, A.landingGain * 0.18 * fade * Math.max(0, 1 - td / 40), 4);
      set(dslot, 1, e - fwd[1] * 18, n + fwd[0] * 18, alt, cRed, A.navGain * fade, 1.6);
      set(dslot, 2, e + fwd[1] * 18, n - fwd[0] * 18, alt, cGreen, A.navGain * fade, 1.6);
      const ph = time % 1.1;
      set(dslot, 3, e, n, alt + 2, cStrobe, A.strobeGain * ((ph < 0.05 || (ph > 0.16 && ph < 0.21)) ? 1 : 0) * fade, 2.0);
      set(dslot, 4, e, n, alt - 3, cRed, A.navGain * 2.2 * ((time * 0.8) % 1 < 0.12 ? 1 : 0) * fade, 1.8);
    } else off(dslot);
    geo.attributes.position.needsUpdate = true;
    geo.attributes.aCol.needsUpdate = true;
    geo.attributes.aSig.needsUpdate = true;
  };
  return points;
}
