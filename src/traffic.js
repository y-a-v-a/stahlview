// Traffic: car lights flowing along the stitched paths. Path points live in a
// float texture; each car finds its own position in the vertex shader.
//
// The motion is a closed form of the clock, built to be smooth frame to frame:
//  · a car's flow coordinate advances at its own constant speed and wraps at the path's end;
//  · traffic waves bunch the cars: a whole number of waves per path (so the warp wraps
//    with the path and no car is ever pushed past an end), drifting slowly backwards.
//    Every phase is kept small (fractions of a cycle) — float32 has no precision to
//    spare for a sine of a large argument, and a coarse phase moves the cars in steps.
//    The clock comes in whole blocks plus a remainder; what a car or a wave gains per
//    block is a 32-bit fraction of a cycle, multiplied up in wrapping integer arithmetic;
//  · the path is followed as a C¹ curve (cubic Hermite through the points, in 3D), so the
//    heading, and with it the lane offset and the head/tail colour, never snaps at a vertex;
//  · cars fade in and out over the last metres of an open path instead of popping.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CLOCK_BLOCK, CURVE, NOISE, LIGHT_COMMON, SPRITE_FRAG, lightCommonUniforms, srgbHexToLinear } from './glsl.js';

export function createTraffic(paths, terrain, density = 1, withPools = true) {
  const TW = 2048;
  const totalPts = paths.reduce((s, p) => s + p.pts.length / 2, 0);
  const TH = Math.max(1, Math.ceil(totalPts / TW));
  const tex = new Float32Array(TW * TH * 4);
  const C = CONFIG.traffic;
  const cars = []; // [start, count, length, dir, phase, speed, lane, rand, cls, waves, wavePhase, waveAmp, fade, nearest]
  let rnd = 12345;
  const R = () => ((rnd = (Math.imul(rnd, 1664525) + 1013904223) >>> 0) / 4294967296);
  let o = 0;
  const [eyeE, eyeN] = CONFIG.camera.position;
  for (const p of paths) {
    const n = p.pts.length / 2;
    const start = o;
    let len = 0, pe = p.pts[0], pn = p.pts[1];
    let nearest = Infinity; // how close this road comes to the house
    for (let k = 0; k < n; k++, o++) {
      const e = p.pts[k * 2], no = p.pts[k * 2 + 1];
      nearest = Math.min(nearest, Math.hypot(e - eyeE, no - eyeN));
      len += Math.hypot(e - pe, no - pn); pe = e; pn = no;
      tex[o * 4] = e; tex[o * 4 + 1] = terrain.height(e, no) + 1.2; tex[o * 4 + 2] = -no; tex[o * 4 + 3] = len;
    }
    if (len < 60) continue;
    const cls = Math.min(p.cls, 3);
    const spec = C.classes[cls];
    const dirs = p.flags & 1 ? [1] : [1, -1];
    // a ring road has no ends to fade at
    const closed = Math.hypot(p.pts[0] - pe, p.pts[1] - pn) < 2;
    const fade = closed ? 0 : Math.min(C.endFade, 0.15 * len);
    for (const dir of dirs) {
      // traffic waves: a whole number along the path, each direction its own train
      const lam = C.waveLength[0] + (C.waveLength[1] - C.waveLength[0]) * R();
      const waves = len >= C.waveMinPath ? Math.max(1, Math.round(len / lam)) : 0;
      const wavePhase = R();
      // metres of displacement per unit of jam strength (see the shader)
      const waveAmp = waves ? len / (2 * Math.PI * waves) / 1.25 : 0;
      const count = Math.round((len / 1000) * spec.density * density * (0.7 + 0.6 * R()));
      for (let c = 0; c < count; c++) {
        const lane = 2.2 + Math.floor(R() * spec.lanes) * 3.6 + (p.flags & 1 ? -1.8 * spec.lanes : 0);
        cars.push([start, n, len, dir, R(), spec.speed[0] + (spec.speed[1] - spec.speed[0]) * R(), lane, R(), cls, waves, wavePhase, waveAmp, fade, nearest]);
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

  const blockStep = (rate) => { const c = CLOCK_BLOCK * Math.fround(rate); return Math.round((c - Math.floor(c)) * 4294967296) >>> 0; };
  const geometry = (list) => {
    const N = list.length;
    const aPath = new Float32Array(N * 4), aCar = new Float32Array(N * 4), aWave = new Float32Array(N * 4);
    const aStep = new Uint32Array(N * 2);
    list.forEach((c, i) => {
      aPath.set([c[0], c[1], c[2], c[3]], i * 4);
      aCar.set([c[4], c[5], c[6], c[7] + c[8]], i * 4); // w: rand in fract, class in integer part
      aWave.set([c[9], c[10], c[11], c[12]], i * 4);
      // cycles gained per clock block, as 32-bit fractions: [flow, waves]
      aStep[i * 2] = blockStep(c[5] / c[2]);
      aStep[i * 2 + 1] = blockStep(c[9] * C.waveSpeed / c[2]);
    });
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.BufferAttribute(new Float32Array(N * 3), 3)); // unused, sizes the draw
    geo.setAttribute('aPath', new THREE.BufferAttribute(aPath, 4));
    geo.setAttribute('aCar', new THREE.BufferAttribute(aCar, 4));
    geo.setAttribute('aWave', new THREE.BufferAttribute(aWave, 4));
    geo.setAttribute('aStep', new THREE.BufferAttribute(aStep, 2)); // integer attribute (uvec2)
    return geo;
  };
  const N = cars.length;
  const geo = geometry(cars);
  const P = CONFIG.palette;
  const uniforms = {
    ...U, ...lightCommonUniforms(),
    uPool: { value: new THREE.Vector4(C.pool.gain, C.pool.radius, C.pool.ahead, C.pool.range) },
    uPathTex: { value: pathTex },
    uHead: { value: new THREE.Vector3(...srgbHexToLinear(P.headlight)) },
    uTail: { value: new THREE.Vector3(...srgbHexToLinear(P.taillight)) },
    uHeadGain: { value: C.headGain }, uTailGain: { value: C.tailGain },
    uCarSigma: { value: C.sigma }, uJam: { value: C.jam }, uWaveSpeed: { value: C.waveSpeed },
    uTrafficOn: { value: 1 },
  };
  // The same cars are drawn twice: as their lights, and (those near the house, `pool`)
  // as the patch of road their headlights light ahead of them.
  const material = (pool, halo = false) => new THREE.ShaderMaterial({
    uniforms,
    vertexShader: /* glsl */ `
      ${pool ? '#define POOL' : ''}
      ${CONFIG.airfield ? '#define POOL_NEAR' : ''}
      ${halo ? '#define HALO' : ''}
      ${CURVE}
      ${NOISE}
      ${LIGHT_COMMON}
      uniform sampler2D uPathTex;
      uniform vec3 uHead, uTail;
      uniform float uHeadGain, uTailGain, uCarSigma, uJam, uWaveSpeed, uTrafficOn;
      uniform vec4 uPool; // gain, radius (m), metres ahead of the car, range (m)
      uniform uint uClockBlock; // the clock: whole blocks…
      uniform float uClockRem;  // …and the remainder (s), see glsl.js
      attribute vec4 aPath; // start texel, count, length (m), direction ±1
      attribute vec4 aCar;  // phase, speed (m/s), lane offset (m), class + rand
      attribute uvec2 aStep; // cycles gained per clock block (flow, waves) as 32-bit fractions
      attribute vec4 aWave; // waves along the path (0 = none), wave phase (cycles), m per unit jam, end fade (m)
      varying vec3 vColor;
      varying float vSigma, vSize;
      varying vec4 vShape;
      vec4 pt(float i) {
        int w = textureSize(uPathTex, 0).x;
        int ii = int(i);
        return texelFetch(uPathTex, ivec2(ii % w, ii / w), 0);
      }
      // cycles accumulated over the whole clock blocks, modulo 1: exact, the product wraps
      float blocks(uint step) { return float(uClockBlock * step) * (1.0 / 4294967296.0); }
      void main() {
        float L = aPath.z, n = aPath.y, dir = aPath.w;
        float rnd = fract(aCar.w);
        float cls = floor(aCar.w);
        // Flow coordinate: the car's place along the path at its own constant speed.
        float u = fract(aCar.x + blocks(aStep.x) + uClockRem * (aCar.y / L));
        float s = u * L;
        if (aWave.x > 0.5) {
          // Traffic waves. In the frame of the wave train (which drifts backwards at
          // uWaveSpeed) every car moves as G(q) = q + A·(sin θ − ⅛ sin 2θ): its speed there
          // is 1 + jam·(cos θ − ¼ cos 2θ)/1.25 of the nominal one, i.e. a narrow slow
          // (dense) stretch down to 1 − jam and a broad, flat free flow up to 1 + 0.6 jam.
          // jam < 1 keeps G monotonic: cars never pass through each other or reverse.
          float jam = cls < 0.5 ? uJam : uJam * 0.5;
          float th = 6.2831853 * fract(aWave.x * u + blocks(aStep.y) + uClockRem * (aWave.x * uWaveSpeed / L) + aWave.y);
          s += jam * aWave.z * (sin(th) - 0.125 * sin(2.0 * th));
          s = clamp(s - L * floor(s / L), 0.0, L); // whole waves: the warp wraps with the path
        }
        // open paths: appear and leave gently
        float ends = aWave.w > 0.0 ? smoothstep(0.0, aWave.w, min(s, L - s)) : 1.0;
        if (dir < 0.0) s = L - s;
        // locate the segment by arc length (binary search on the cumulative length)
        float lo = 0.0, hi = n - 1.0;
        for (int it = 0; it < 16; it++) {
          if (hi - lo <= 1.0) break;
          float mid = floor((lo + hi) * 0.5);
          if (pt(aPath.x + mid).w < s) lo = mid; else hi = mid;
        }
        // Cubic Hermite through the segment's ends (height included: the terrain under a
        // road is sampled per point and would kink the climb). The tangent at a point is
        // the mean of the unit chords on either side, times the segment's own length: the
        // heading is continuous along the whole path, the speed is the nominal one through
        // a gentle bend and eases off by cos(turn/2) into a sharp corner.
        float i0 = aPath.x + lo;
        vec4 a = pt(i0), b = pt(i0 + 1.0);
        vec4 a0 = pt(i0 - (lo > 0.5 ? 1.0 : 0.0)), b1 = pt(i0 + (lo < n - 2.5 ? 2.0 : 1.0));
        float seg = max(b.w - a.w, 1e-3);
        vec3 ab = b.xyz - a.xyz, c = ab / seg;
        vec3 cin = a.w - a0.w > 1e-3 ? (a.xyz - a0.xyz) / (a.w - a0.w) : c;
        vec3 cout = b1.w - b.w > 1e-3 ? (b1.xyz - b.xyz) / (b1.w - b.w) : c;
        vec3 ta = seg * 0.5 * (cin + c), tb = seg * 0.5 * (c + cout);
        float f = clamp((s - a.w) / seg, 0.0, 1.0), f2 = f * f, f3 = f2 * f;
        vec3 p = a.xyz + (3.0 * f2 - 2.0 * f3) * ab + (f3 - 2.0 * f2 + f) * ta + (f3 - f2) * tb;
        vec2 vel = 6.0 * (f - f2) * ab.xz + (3.0 * f2 - 4.0 * f + 1.0) * ta.xz + (3.0 * f2 - 2.0 * f) * tb.xz;
        // (a hairpin in the data can stall the curve for an instant: head along the chord there)
        vec2 tang = normalize(dot(vel, vel) > 1e-3 * seg * seg ? vel : ab.xz + 1e-4) * dir;
        vec2 right = vec2(-tang.y, tang.x);
        p.xz += right * aCar.z;

#ifdef POOL
        // The road in the headlights: a patch of lit asphalt a few car lengths ahead, lying
        // flat, so from up here it is a thin ellipse — as wide as the beam, as tall as the
        // depression angle leaves of its length.
        p.xz += tang * uPool.z;
        p.y -= 0.9;
        vec3 wp = earthCurve(p);
        vec3 rel = wp - uCamPos;
        float d = length(rel);
        float sx = uPool.y * uFocal / max(d, 1.0);               // half-width on screen (px)
        float flat_ = clamp(-rel.y / max(d, 1.0), 0.02, 1.0);     // sine of the depression angle
        float sy = sx * flat_ * 1.8;                              // (the patch is longer than wide)
        float kx = max(uMinSigma / sx, 1.0), ky = max(0.5 * uDpr / sy, 1.0);
        float sigma = sx * kx;
        float vis = uLightsVis * uLightsVis * (1.0 - smoothstep(0.55 * uPool.w, uPool.w, d));
#ifdef POOL_NEAR
        vis *= 1.0 - smoothstep(6.0, 10.0, sigma);               // (seen from close above, the patch outgrows its sprite)
#endif
        vColor = uHead * (uPool.x / (kx * ky)) * extinction(d) * vis * uTrafficOn * ends;
        vec4 mv = viewMatrix * vec4(wp, 1.0);
        gl_Position = projectionMatrix * pullForward(mv, sy * ky, d, uCamPos.y - wp.y);
        vShape = vec4(0.0, 1.0, sigma / (sy * ky), 0.0);          // squeezed vertically
        vSigma = sigma;
        vSize = min(sigma * 6.0, 64.0);
        gl_PointSize = vSize;
        if (vis <= 0.0) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); gl_PointSize = 0.0; }
#else
        vec3 wp = earthCurve(p);
        vec3 rel = wp - uCamPos;
        float d = length(rel);
        // headlights toward us (forward lobe), taillights away
        float toward = dot(tang, normalize(-rel.xz));
        float head = smoothstep(-0.12, 0.12, toward);
        float lobe = 0.3 + 0.7 * pow(max(toward, 0.0), 2.0);
        vec3 col = mix(uTail * uTailGain, uHead * uHeadGain * lobe, head);

        float energy;
#ifdef HALO
        float sigma = haloSigma(uCarSigma, d, 1.0, energy);
#else
        float sigma = spriteSigma(uCarSigma, d, energy);
#endif
        float turb;
        vec3 tw = twinkle(wp, d, rnd, fract(rnd * 7.3), fract(rnd * 13.1), turb);
        float vis = max(uLightsVis, 0.35);       // headlights are on before the street lights
        vColor = col * energy * tw * extinction(d) * vis * uTrafficOn * ends;
#ifdef HALO
        float sDab = uMaxSigma;   // the halo sits exactly on its dab: same lift, same depth
#else
        float sDab = sigma;
#endif
        wp.y += sDab * d / uFocal;
        vec4 mv = viewMatrix * vec4(wp, 1.0);
        gl_Position = projectionMatrix * pullForward(mv, sDab, d, uCamPos.y - wp.y);
        vShape = vec4(1.0, 0.0, 1.0, 0.0);
        vSigma = sigma;
        vSize = min(sigma * 6.0, 64.0);
        gl_PointSize = vSize;
#endif
        if (mv.z > -1.0) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); gl_PointSize = 0.0; }
      }`,
    fragmentShader: SPRITE_FRAG,
    blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor,
    depthTest: true, depthWrite: false, transparent: true,
  });
  const points = new THREE.Points(geo, material(false));
  points.frustumCulled = false;
  points.renderOrder = 11;
  points.count = N;
  // the glow of really close lights (haloSigma in glsl.js), for cars on the nearest roads
  if (CONFIG.lights.nearHalo > 0) {
    const near = cars.filter((c) => c[13] < CONFIG.lights.nearGrowStart);
    const halos = new THREE.Points(geometry(near), material(false, true));
    halos.frustumCulled = false;
    halos.renderOrder = 10;
    points.add(halos);
  }
  if (C.pool.gain > 0 && withPools) {
    const near = cars.filter((c) => c[13] < C.pool.range);
    const pools = new THREE.Points(geometry(near), material(true));
    pools.frustumCulled = false;
    pools.renderOrder = 9; // under the lights
    points.add(pools);
    points.pools = near.length;
    points.poolPoints = pools;
  }
  return points;
}
