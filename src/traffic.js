// Traffic: car lights flowing along the stitched paths. Path points live in a
// float texture; each car finds its own position in the vertex shader.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, NOISE, LIGHT_COMMON, SPRITE_FRAG, lightCommonUniforms, srgbHexToLinear } from './glsl.js';

export function createTraffic(paths, terrain, density = 1) {
  const TW = 2048;
  const totalPts = paths.reduce((s, p) => s + p.pts.length / 2, 0);
  const TH = Math.max(1, Math.ceil(totalPts / TW));
  const tex = new Float32Array(TW * TH * 4);
  const C = CONFIG.traffic;
  const cars = []; // [start, count, length, dir, phase, speed, lane, rand, cls]
  let rnd = 12345;
  const R = () => ((rnd = (Math.imul(rnd, 1664525) + 1013904223) >>> 0) / 4294967296);
  let o = 0;
  for (const p of paths) {
    const n = p.pts.length / 2;
    const start = o;
    let len = 0, pe = p.pts[0], pn = p.pts[1];
    for (let k = 0; k < n; k++, o++) {
      const e = p.pts[k * 2], no = p.pts[k * 2 + 1];
      len += Math.hypot(e - pe, no - pn); pe = e; pn = no;
      tex[o * 4] = e; tex[o * 4 + 1] = terrain.height(e, no) + 1.2; tex[o * 4 + 2] = -no; tex[o * 4 + 3] = len;
    }
    if (len < 60) continue;
    const cls = Math.min(p.cls, 3);
    const spec = C.classes[cls];
    const dirs = p.flags & 1 ? [1] : [1, -1];
    for (const dir of dirs) {
      const count = Math.round((len / 1000) * spec.density * density * (0.7 + 0.6 * R()));
      for (let c = 0; c < count; c++) {
        const lane = 2.2 + Math.floor(R() * spec.lanes) * 3.6 + (p.flags & 1 ? -1.8 * spec.lanes : 0);
        cars.push([start, n, len, dir, R(), spec.speed[0] + (spec.speed[1] - spec.speed[0]) * R(), lane, R(), cls]);
      }
    }
  }
  if (cars.length > C.maxCars) { // uniform thinning
    for (let i = cars.length - 1; i > 0; i--) { const j = Math.floor(R() * (i + 1)); [cars[i], cars[j]] = [cars[j], cars[i]]; }
    cars.length = C.maxCars;
  }
  const pathTex = new THREE.DataTexture(tex, TW, TH, THREE.RGBAFormat, THREE.FloatType);
  pathTex.minFilter = pathTex.magFilter = THREE.NearestFilter;
  pathTex.needsUpdate = true;

  const N = cars.length;
  const aPath = new Float32Array(N * 4), aCar = new Float32Array(N * 4);
  cars.forEach((c, i) => {
    aPath.set([c[0], c[1], c[2], c[3]], i * 4);
    aCar.set([c[4], c[5], c[6], c[7] + c[8]], i * 4); // w: rand in fract, class in integer part
  });
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(new Float32Array(N * 3), 3)); // unused, sizes the draw
  geo.setAttribute('aPath', new THREE.BufferAttribute(aPath, 4));
  geo.setAttribute('aCar', new THREE.BufferAttribute(aCar, 4));
  const P = CONFIG.palette;
  const mat = new THREE.ShaderMaterial({
    uniforms: {
      ...U, ...lightCommonUniforms(),
      uPathTex: { value: pathTex },
      uHead: { value: new THREE.Vector3(...srgbHexToLinear(P.headlight)) },
      uTail: { value: new THREE.Vector3(...srgbHexToLinear(P.taillight)) },
      uHeadGain: { value: C.headGain }, uTailGain: { value: C.tailGain },
      uCarSigma: { value: C.sigma }, uJam: { value: C.jam },
      uTrafficOn: { value: 1 },
    },
    vertexShader: /* glsl */ `
      ${CURVE}
      ${NOISE}
      ${LIGHT_COMMON}
      uniform sampler2D uPathTex;
      uniform vec3 uHead, uTail;
      uniform float uHeadGain, uTailGain, uCarSigma, uJam, uTrafficOn;
      attribute vec4 aPath; // start texel, count, length (m), direction ±1
      attribute vec4 aCar;  // phase, speed (m/s), lane offset (m), class + rand
      varying vec3 vColor;
      varying float vSigma, vSize;
      varying vec4 vShape;
      vec4 pt(float i) {
        int w = textureSize(uPathTex, 0).x;
        int ii = int(i);
        return texelFetch(uPathTex, ivec2(ii % w, ii / w), 0);
      }
      void main() {
        float L = aPath.z, n = aPath.y, dir = aPath.w;
        float rnd = fract(aCar.w);
        float cls = floor(aCar.w);
        // σ: distance travelled in "flow space"; cars bunch where the warp compresses
        // it (jams), and the jam pattern itself drifts backwards like a real traffic wave.
        float sig = fract(aCar.x + uTime * aCar.y / L) * L;
        float k = 6.2831853 / (1800.0 + 2400.0 * fract(aPath.x * 0.6180339));
        float jam = (cls < 0.5 ? uJam : uJam * 0.5);
        float s = sig + jam / k * sin(k * (sig + uTime * 5.0) + aPath.x);
        s = clamp(s, 0.0, L);
        if (dir < 0.0) s = L - s;
        // locate the segment by arc length (binary search on the cumulative length)
        float lo = 0.0, hi = n - 1.0;
        for (int it = 0; it < 16; it++) {
          if (hi - lo <= 1.0) break;
          float mid = floor((lo + hi) * 0.5);
          if (pt(aPath.x + mid).w < s) lo = mid; else hi = mid;
        }
        vec4 a = pt(aPath.x + lo), b = pt(aPath.x + lo + 1.0);
        float f = clamp((s - a.w) / max(b.w - a.w, 1e-3), 0.0, 1.0);
        vec3 p = mix(a.xyz, b.xyz, f);
        vec2 tang = normalize(b.xz - a.xz + 1e-4) * dir;
        vec2 right = vec2(-tang.y, tang.x);
        p.xz += right * aCar.z;

        vec3 wp = earthCurve(p);
        vec3 rel = wp - uCamPos;
        float d = length(rel);
        // headlights toward us (forward lobe), taillights away
        float toward = dot(tang, normalize(-rel.xz));
        float head = smoothstep(-0.12, 0.12, toward);
        float lobe = 0.3 + 0.7 * pow(max(toward, 0.0), 2.0);
        vec3 col = mix(uTail * uTailGain, uHead * uHeadGain * lobe, head);

        float energy;
        float sigma = spriteSigma(uCarSigma, d, energy);
        float turb;
        vec3 tw = twinkle(wp, d, rnd, fract(rnd * 7.3), fract(rnd * 13.1), turb);
        float vis = max(uLightsVis, 0.35);       // headlights are on before the street lights
        vColor = col * energy * tw * extinction(d) * vis * uTrafficOn;
        wp.y += sigma * d / uFocal;
        vec4 mv = viewMatrix * vec4(wp, 1.0);
        gl_Position = projectionMatrix * pullForward(mv, sigma, d, uCamPos.y - wp.y);
        vShape = vec4(1.0, 0.0, 1.0, 0.0);
        vSigma = sigma;
        vSize = min(sigma * 6.0, 64.0);
        gl_PointSize = vSize;
        if (mv.z > -1.0) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); gl_PointSize = 0.0; }
      }`,
    fragmentShader: SPRITE_FRAG,
    blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor,
    depthTest: true, depthWrite: false, transparent: true,
  });
  const points = new THREE.Points(geo, mat);
  points.frustumCulled = false;
  points.renderOrder = 11;
  points.count = N;
  return points;
}
