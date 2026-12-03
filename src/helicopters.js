// Two helicopters over the basin, as there always are.
//
//  · The patrol: a police helicopter working the flats below the house. It circles a
//    spot for a minute or two with its searchlight on the ground — a thin needle of
//    light through the haze, ending in a small bright patch that wanders over streets
//    and roofs — then moves on to the next call.
//  · The circuit: a tour or news helicopter on a long loop along the hills, out to
//    downtown and back over the flats, passing close by the house once a lap.
//
// Positions are closed forms of the clock (so `time=` freezes them like everything else).
// The lights are points in the aircraft's light bank; the beam is one camera-facing quad;
// the patch on the ground is not drawn at all: the terrain and the building bodies are
// lit by it (searchLight in lightmap.js), so it lies over roofs and walls as it should.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, srgbHexToLinear } from './glsl.js';
import { lightMapUniforms } from './lightmap.js';

const LIGHTS_PER = 6; // red nav, green nav, white tail, red beacon, white strobe, search / landing light
export const helicopterLightCount = () => 2 * LIGHTS_PER;

const smooth = (x) => { x = Math.min(1, Math.max(0, x)); return x * x * x * (x * (x * 6 - 15) + 10); };
const sstep = (a, b, x) => { x = Math.min(1, Math.max(0, (x - a) / (b - a))); return x * x * (3 - 2 * x); };

// The patrol's schedule: [dwell at station 0][transit][dwell at station 1]… and around again.
function patrolPath(H, terrain) {
  const st = H.stations.map(([e, n, dwell]) => ({ e, n, dwell, z: terrain.height(e, n) }));
  const legs = st.map((a, i) => {
    const b = st[(i + 1) % st.length];
    return Math.hypot(b.e - a.e, b.n - a.n) / H.transitSpeed;
  });
  const cycle = st.reduce((s, a, i) => s + a.dwell + legs[i], 0);
  const omega = H.orbitSpeed / H.radius;
  const RAMP = 26; // s to spiral out of / into the orbit
  return (time) => {
    let t = ((time + H.offset) % cycle + cycle) % cycle;
    let ce = 0, cn = 0, cz = 0, rho = 0;
    for (let i = 0; i < st.length; i++) {
      const a = st[i], b = st[(i + 1) % st.length];
      if (t < a.dwell) {
        ce = a.e; cn = a.n; cz = a.z;
        rho = smooth(t / RAMP) * smooth((a.dwell - t) / RAMP);
        break;
      }
      t -= a.dwell;
      if (t < legs[i]) {
        const f = smooth(t / legs[i]);
        ce = a.e + (b.e - a.e) * f; cn = a.n + (b.n - a.n) * f; cz = a.z + (b.z - a.z) * f;
        break;
      }
      t -= legs[i];
    }
    const th = omega * time;
    return {
      e: ce + rho * H.radius * Math.cos(th), n: cn + rho * H.radius * Math.sin(th),
      alt: cz + H.height + 25 * (1 - rho), // a little higher on the way to the next call
      ce, cn, rho,
    };
  };
}

// The circuit: a closed Catmull-Rom curve through the waypoints, flown at constant speed.
function circuitPath(H) {
  const W = H.waypoints, K = W.length, SUB = 160;
  const pts = [];
  for (let i = 0; i < K; i++) {
    const p0 = W[(i + K - 1) % K], p1 = W[i], p2 = W[(i + 1) % K], p3 = W[(i + 2) % K];
    for (let s = 0; s < SUB; s++) {
      const t = s / SUB, t2 = t * t, t3 = t2 * t;
      pts.push([0, 1, 2].map((c) => 0.5 * (2 * p1[c] + (p2[c] - p0[c]) * t + (2 * p0[c] - 5 * p1[c] + 4 * p2[c] - p3[c]) * t2 + (3 * p1[c] - p0[c] - 3 * p2[c] + p3[c]) * t3)));
    }
  }
  const cum = [0];
  for (let i = 0; i < pts.length; i++) {
    const a = pts[i], b = pts[(i + 1) % pts.length];
    cum.push(cum[i] + Math.hypot(b[0] - a[0], b[1] - a[1]));
  }
  const total = cum[pts.length];
  return (time) => {
    const s = (((time + H.offset) * H.speed) % total + total) % total;
    let lo = 0, hi = pts.length;
    while (hi - lo > 1) { const mid = (lo + hi) >> 1; if (cum[mid] <= s) lo = mid; else hi = mid; }
    const a = pts[lo], b = pts[(lo + 1) % pts.length];
    const f = (s - cum[lo]) / Math.max(cum[lo + 1] - cum[lo], 1e-6);
    return { e: a[0] + (b[0] - a[0]) * f, n: a[1] + (b[1] - a[1]) * f, alt: a[2] + (b[2] - a[2]) * f };
  };
}

export function createHelicopters(terrain, bank) {
  const H = CONFIG.helicopters;
  const P = CONFIG.palette;
  const cRed = srgbHexToLinear(P.navRed), cGreen = srgbHexToLinear(P.navGreen), cWhite = srgbHexToLinear(P.strobe);
  const cSearch = srgbHexToLinear(H.searchColor);
  const [camE, camN] = CONFIG.camera.position;
  const patrol = patrolPath(H.patrol, terrain), circuit = circuitPath(H.circuit);
  const firstP = bank.alloc(LIGHTS_PER), firstC = bank.alloc(LIGHTS_PER);

  // ---- the searchlight beam: one quad from the lamp to the ground, turned to the eye ----
  const bpos = new Float32Array(12);
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(bpos, 3).setUsage(THREE.DynamicDrawUsage));
  geo.setAttribute('aUv', new THREE.Float32BufferAttribute([-1, 0, 1, 0, -1, 1, 1, 1], 2));
  geo.setIndex([0, 1, 2, 2, 1, 3]);
  const beamU = {
    ...U,
    uBeamCol: { value: new THREE.Vector3() },
    uBeamTaper: { value: 1 },   // width at the ground / width at the lamp
  };
  const beam = new THREE.Mesh(geo, new THREE.ShaderMaterial({
    uniforms: beamU,
    vertexShader: /* glsl */ `
      ${CURVE}
      uniform float uBeamTaper;
      attribute vec2 aUv;
      varying vec3 vUv; // u·q, v, q — q is the width at this end: u/q stays straight across the trapezoid
      void main() {
        float q = mix(1.0, uBeamTaper, aUv.y);
        vUv = vec3(aUv.x * q, aUv.y, q);
        gl_Position = projectionMatrix * viewMatrix * vec4(earthCurve(position), 1.0);
      }`,
    fragmentShader: /* glsl */ `
      uniform vec3 uBeamCol;
      uniform float uBeamTaper;
      varying vec3 vUv;
      void main() {
        float u = vUv.x / vUv.z;
        float w = mix(1.0, uBeamTaper, vUv.y);
        float across = max(1.0 - u * u, 0.0);
        // light scattered out of a cone: the same flux through a wider section is fainter
        // per unit of width, so the needle is bright at the lamp and nearly gone at the ground
        float along = (1.0 / w) * smoothstep(0.0, 0.02, vUv.y) * exp(-1.1 * vUv.y) * (1.0 - 0.5 * smoothstep(0.8, 1.0, vUv.y));
        gl_FragColor = vec4(uBeamCol * across * sqrt(across) * along, 1.0);
      }`,
    blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor,
    depthTest: true, depthWrite: false, transparent: true, side: THREE.DoubleSide,
  }));
  beam.frustumCulled = false;
  beam.renderOrder = 13;

  const search = lightMapUniforms.uSearch.value, searchCol = lightMapUniforms.uSearchCol.value;

  // nav lights as seen from the house: red on the left, green on the right, white astern
  const navLights = (first, p, he, hn, time, seed, fade) => {
    const dx = camE - p.e, dn = camN - p.n, dl = Math.hypot(dx, dn) || 1;
    const ce = dx / dl, cn = dn / dl;
    const ahead = he * ce + hn * cn;            // cos of the eye's bearing off the nose
    const onLeft = -hn * ce + he * cn;          // > 0: the eye is on the port side
    const fore = sstep(-0.42, -0.26, ahead);
    bank.set(first, p.e - hn * 1.5, p.n + he * 1.5, p.alt, cRed, H.navGain * fade * fore * sstep(-0.12, 0.12, onLeft), 1.2);
    bank.set(first + 1, p.e + hn * 1.5, p.n - he * 1.5, p.alt, cGreen, H.navGain * fade * fore * sstep(-0.12, 0.12, -onLeft), 1.2);
    bank.set(first + 2, p.e - he * 6, p.n - hn * 6, p.alt + 0.5, cWhite, H.navGain * 0.8 * fade * (1 - fore), 1.2);
    // red anti-collision beacon, an incandescent pulse about 45 times a minute
    const b = (time * 0.76 + seed) % 1;
    bank.set(first + 3, p.e, p.n, p.alt + 1.5, cRed, H.beaconGain * fade * sstep(0, 0.06, b) * (1 - sstep(0.1, 0.22, b)), 1.5);
    // white strobe, one sharp flash a little out of step with the beacon
    const s = (time * 0.83 + seed * 1.7) % 1;
    bank.set(first + 4, p.e - he * 5, p.n - hn * 5, p.alt + 1, cWhite, H.strobeGain * fade * (s < 0.045 ? 1 : 0), 1.6);
    return ahead;
  };
  const heading = (path, time) => {
    const a = path(time - 0.4), b = path(time + 0.4);
    const de = b.e - a.e, dn = b.n - a.n, l = Math.hypot(de, dn) || 1;
    return [de / l, dn / l];
  };

  const side = new THREE.Vector3(), axis = new THREE.Vector3(), toEye = new THREE.Vector3();
  const update = (time, camera) => {
    // ---- the patrol ----
    const p = patrol(time);
    const [he, hn] = heading(patrol, time);
    navLights(firstP, p, he, hn, time, 0.13, 1);
    // the searchlight is on while it circles, and now and then goes dark for a while
    const S = H.patrol;
    const on = sstep(0.3, 0.7, p.rho) * sstep(-0.9, -0.72, Math.sin(time * 0.043 + 0.6));
    // where it points: around the middle of the orbit, sweeping as the observer searches
    const te = p.ce + S.sweep * (0.62 * Math.sin(time * 0.23 + 1.3) + 0.38 * Math.sin(time * 0.71 + 0.4));
    const tn = p.cn + S.sweep * (0.62 * Math.sin(time * 0.19 + 4.1) + 0.38 * Math.sin(time * 0.83 + 2.2));
    const tz = terrain.height(te, tn);
    // the lamp itself, seen from the side; a glare when the beam swings toward the house
    axis.set(te - p.e, tz - p.alt, -(tn - p.n));
    const len = axis.length() || 1;
    toEye.set(camera.position.x - p.e, camera.position.y - p.alt, camera.position.z + p.n);
    const dEye = toEye.length() || 1;
    const align = Math.max(0, axis.dot(toEye) / (len * dEye));
    bank.set(firstP + 5, p.e, p.n, p.alt - 1.2, cSearch, on * (S.lampGain + S.glareGain * Math.pow(align, 24)), 2.2);
    beam.visible = on > 0.002;
    search.set(te, -tn, S.spotRadius, on * S.spotGain);
    searchCol.set(cSearch[0], cSearch[1], cSearch[2]);
    if (beam.visible) {
      // half-widths: the lamp's, and the patch's — never thinner on screen than a pixel or so
      const px = 0.9 * U.uDpr.value / U.uFocal.value;
      const w0 = Math.max(S.lampRadius, px * dEye), w1 = Math.max(S.spotRadius * 0.7, px * dEye);
      side.crossVectors(axis, toEye).normalize();
      const y0 = p.alt - 1.2;
      bpos.set([
        p.e - side.x * w0, y0 - side.y * w0, -p.n - side.z * w0,
        p.e + side.x * w0, y0 + side.y * w0, -p.n + side.z * w0,
        te - side.x * w1, tz - side.y * w1, -tn - side.z * w1,
        te + side.x * w1, tz + side.y * w1, -tn + side.z * w1,
      ]);
      geo.attributes.position.needsUpdate = true;
      beamU.uBeamTaper.value = w1 / w0;
      // the beam is seen by the haze it lights: brightness per unit of width falls as the
      // cone widens (and a needle drawn wider than it is, is drawn fainter)
      const g = S.beamGain * on * (S.lampRadius / w0) * Math.max(U.uLightsVis.value, 0.3);
      beamU.uBeamCol.value.set(cSearch[0] * g, cSearch[1] * g, cSearch[2] * g);
    }

    // ---- the circuit ----
    const c = circuit(time);
    const [ce, cn] = heading(circuit, time);
    const ahead = navLights(firstC, c, ce, cn, time, 0.61, 1);
    // landing light: on, pointing ahead — bright only when it comes toward the house
    bank.set(firstC + 5, c.e + ce * 2, c.n + cn * 2, c.alt - 1, cWhite, H.circuit.landingGain * (0.04 + 0.96 * Math.pow(Math.max(ahead, 0), 5)), 2.4);
  };
  return { beam, update };
}
