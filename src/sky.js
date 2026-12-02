// Sky dome (a full-screen triangle on the far plane, behind everything), sun, crescent moon, stars.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, SKY, NOISE } from './glsl.js';
import { siderealHours, clockMinutesForElevation, venusDirection } from './timeline.js';

export function createSky() {
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute([-1, -1, 0, 3, -1, 0, -1, 3, 0], 3));
  const mat = new THREE.ShaderMaterial({
    uniforms: {
      ...U,
      uInvProj: { value: new THREE.Matrix4() },
      uCamWorld: { value: new THREE.Matrix4() },
      uSunDisk: { value: new THREE.Vector3(...CONFIG.sky.sunDisk) },
      uMoonCol: { value: new THREE.Vector3(...CONFIG.sky.moon) },
      uEarthshine: { value: CONFIG.sky.earthshine },
    },
    vertexShader: /* glsl */ `
      varying vec2 vNdc;
      void main() { vNdc = position.xy; gl_Position = vec4(position.xy, 1.0, 1.0); }`,
    fragmentShader: /* glsl */ `
      ${NOISE}
      ${SKY}
      uniform mat4 uInvProj, uCamWorld;
      uniform vec3 uSunDisk, uMoonCol;
      uniform float uEarthshine;
      varying vec2 vNdc;
      void main() {
        vec4 v = uInvProj * vec4(vNdc, 1.0, 1.0);
        vec3 dir = normalize((uCamWorld * vec4(normalize(v.xyz / v.w), 0.0)).xyz);
        vec3 col = skyColor(dir);
        float alt = asin(clamp(dir.y, -1.0, 1.0)) + uDip;
        // Setting sun: a reddened, slightly flattened disk with a soft aureole.
        float sunAlt = asin(uSunDir.y) + uDip;
        if (sunAlt > -0.01) {
          vec3 sd = uSunDir;
          float c = dot(dir, sd);
          float ang = acos(clamp(c, -1.0, 1.0));
          vec3 redden = vec3(1.0, 0.55 + 0.4 * smoothstep(0.0, 0.08, sunAlt), 0.25 + 0.5 * smoothstep(0.0, 0.1, sunAlt));
          float disk = 1.0 - smoothstep(0.0042, 0.0050, ang);
          col += uSunDisk * redden * disk * step(0.0, alt);
          col += vec3(1.0, 0.55, 0.25) * redden * (0.9 * exp(-ang / 0.012) + 0.25 * exp(-ang / 0.06));
        }
        // Crescent moon with earthshine.
        float mc = dot(dir, uMoonDir);
        if (mc > 0.9999) {
          vec3 f = uMoonDir;
          vec3 r = normalize(cross(f, vec3(0.0, 1.0, 0.0)));
          vec3 u = cross(r, f);
          float R = 0.0047;
          vec2 q = vec2(dot(dir - f, r), dot(dir - f, u)) / R;
          float rr = dot(q, q);
          if (rr < 1.15) {
            vec3 n = vec3(q, sqrt(max(1.0 - rr, 0.0)));
            vec3 s = vec3(dot(uSunDir, r), dot(uSunDir, u), dot(uSunDir, -f));
            float lit = smoothstep(-0.05, 0.12, dot(n, normalize(s)));
            float edge = 1.0 - smoothstep(0.92, 1.08, rr);
            float mottled = 0.85 + 0.15 * vnoise2(q * 4.0 + 3.0);
            float lowRed = smoothstep(-0.01, 0.12, alt);
            vec3 tint = mix(vec3(1.0, 0.45, 0.2), vec3(1.0), lowRed);
            col += uMoonCol * tint * mottled * edge * (lit + uEarthshine) * step(0.0, alt);
          }
        }
        gl_FragColor = vec4(col, 1.0);
      }`,
    // on the far plane and after the other opaque things: only the pixels where the
    // sky is actually seen get shaded
    depthTest: true, depthFunc: THREE.LessEqualDepth, depthWrite: false,
  });
  const mesh = new THREE.Mesh(geo, mat);
  mesh.frustumCulled = false;
  mesh.renderOrder = 3;
  mesh.onBeforeRender = (r, s, cam) => {
    mat.uniforms.uInvProj.value.copy(cam.projectionMatrixInverse);
    mat.uniforms.uCamWorld.value.copy(cam.matrixWorld);
  };
  return mesh;
}

// The brightest stars (RA hours, Dec deg, visual magnitude). It's LA: only these survive.
const STARS = [
  [6.752, -16.72, -1.46], [5.278, 46.0, 0.08], [5.242, -8.2, 0.13], [7.655, 5.22, 0.34], [5.919, 7.41, 0.5],
  [19.846, 8.87, 0.76], [4.599, 16.51, 0.86], [18.616, 38.78, 0.03], [7.755, 28.03, 1.14], [22.961, -29.62, 1.16],
  [20.69, 45.28, 1.25], [10.14, 11.97, 1.35], [6.977, -28.97, 1.5], [7.577, 31.89, 1.58], [5.419, 6.35, 1.64],
  [5.438, 28.61, 1.65], [5.604, -1.2, 1.69], [5.679, -1.94, 1.77], [5.533, -0.3, 2.23], [22.137, -46.96, 1.74],
  [12.9, 55.96, 1.77], [11.062, 61.75, 1.79], [3.405, 49.86, 1.79], [7.14, -26.39, 1.83], [13.792, 49.31, 1.86],
  [5.992, 44.95, 1.9], [6.629, 16.4, 1.92], [2.53, 89.26, 1.98], [6.378, -17.96, 1.98], [9.46, -8.66, 1.98],
  [2.12, 23.46, 2.0], [0.727, -17.99, 2.04], [18.921, -26.3, 2.05], [5.796, -9.67, 2.06], [0.14, 29.09, 2.06],
  [1.162, 35.62, 2.05], [14.845, 74.16, 2.08], [17.582, 12.56, 2.08], [3.136, 40.96, 2.1], [2.065, 42.33, 2.1],
  [11.818, 14.57, 2.13], [0.675, 56.54, 2.24], [0.153, 59.15, 2.28], [20.37, 40.26, 2.23], [17.943, 51.49, 2.24],
  [13.399, 54.93, 2.23], [21.736, 9.88, 2.39], [23.063, 28.08, 2.42], [23.079, 15.21, 2.49], [0.221, 15.18, 2.83],
  [0.945, 60.72, 2.15], [0.438, -42.31, 2.4], [3.038, 4.09, 2.54], [3.791, 24.11, 2.87], [21.526, -5.57, 2.9],
  [22.096, -0.32, 2.95], [21.784, -16.13, 2.87], [19.512, 27.96, 3.05], [19.771, 10.61, 2.72], [18.403, -34.38, 1.85],
  [14.848, -16.04, 2.75], [15.738, 6.43, 2.63], [15.578, 26.71, 2.23], [20.77, 33.97, 2.48], [1.43, 60.24, 2.68],
  [2.971, -40.3, 2.88], [3.967, -13.51, 2.95], [22.711, -46.88, 2.1], [17.244, 14.39, 3.1], [16.49, -26.43, 0.96],
  [14.261, 19.18, -0.05], [13.42, -11.16, 0.97], [19.162, -21.02, 2.6], [18.35, -29.83, 2.7], [20.188, -0.82, 3.2],
  [22.36, -1.39, 3.6], [23.29, 3.28, 3.7], [1.524, 15.35, 3.6], [21.31, 62.59, 2.45], [20.35, -14.78, 3.05],
];

export function createStars() {
  const n = STARS.length + 1; // + Venus
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(new Float32Array(n * 3), 3));
  const mag = new Float32Array(n), rnd = new Float32Array(n);
  STARS.forEach((s, i) => { mag[i] = s[2]; rnd[i] = Math.random(); });
  mag[n - 1] = -4.3; rnd[n - 1] = 0.5;
  geo.setAttribute('aMag', new THREE.BufferAttribute(mag, 1));
  geo.setAttribute('aRnd', new THREE.BufferAttribute(rnd, 1));
  const mat = new THREE.ShaderMaterial({
    uniforms: { ...U, uMagLimit: { value: 3 } },
    vertexShader: /* glsl */ `
      uniform float uTime, uMagLimit, uDpr, uDip;
      attribute float aMag, aRnd;
      varying vec3 vColor; varying float vSigma, vSize;
      void main() {
        vec3 dir = normalize(position);
        float alt = asin(dir.y) + uDip;
        // atmospheric extinction near the horizon (and LA haze)
        float airmass = 1.0 / (sin(max(alt, 0.0)) + 0.08);
        float m = aMag + 0.35 * (airmass - 1.0);
        float vis = smoothstep(uMagLimit + 0.3, uMagLimit - 0.6, m);
        float I = pow(10.0, -0.4 * (m + 1.0)) * vis;
        float tw = 1.0 + (0.18 + 0.4 * smoothstep(0.5, 0.05, alt)) *
          (0.6 * sin(uTime * (11.0 + 7.0 * aRnd) + aRnd * 50.0) + 0.4 * sin(uTime * (17.0 + 5.0 * aRnd) + aRnd * 91.0));
        vec3 tint = mix(vec3(1.0, 0.86, 0.7), vec3(0.85, 0.9, 1.0), fract(aRnd * 7.31));
        vColor = tint * I * tw * 2.2;
        vSigma = 0.75 * uDpr * (1.0 + 0.35 * clamp(-aMag, 0.0, 4.0));
        vSize = vSigma * 6.0;
        gl_PointSize = vSize;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
        if (I < 1e-4 || alt < 0.0) gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
      }`,
    fragmentShader: /* glsl */ `
      varying vec3 vColor; varying float vSigma, vSize;
      void main() {
        vec2 p = (gl_PointCoord - 0.5) * vSize;
        float g = exp(-0.5 * dot(p, p) / (vSigma * vSigma));
        gl_FragColor = vec4(vColor * g, 1.0);
      }`,
    blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor,
    depthWrite: false, depthTest: true, transparent: true,
  });
  const pts = new THREE.Points(geo, mat);
  pts.frustumCulled = false;
  pts.renderOrder = -90;
  const tmp = new THREE.Vector3();
  const R = 150000;
  const D2R = Math.PI / 180;
  const phi = CONFIG.timeline.latitude * D2R;
  pts.update = (sunEl, camPos) => {
    const lst = siderealHours(clockMinutesForElevation(sunEl));
    const pos = geo.attributes.position.array;
    STARS.forEach(([ra, dec], i) => {
      const H = (lst - ra) * 15 * D2R, d = dec * D2R;
      const sinAlt = Math.sin(phi) * Math.sin(d) + Math.cos(phi) * Math.cos(d) * Math.cos(H);
      const alt = Math.asin(sinAlt);
      const az = Math.atan2(Math.sin(H), Math.cos(H) * Math.sin(phi) - Math.tan(d) * Math.cos(phi)) + Math.PI;
      pos[i * 3] = camPos.x + R * Math.sin(az) * Math.cos(alt);
      pos[i * 3 + 1] = camPos.y + R * sinAlt;
      pos[i * 3 + 2] = camPos.z - R * Math.cos(az) * Math.cos(alt);
    });
    venusDirection(sunEl, tmp);
    pos[(n - 1) * 3] = camPos.x + R * tmp.x; pos[(n - 1) * 3 + 1] = camPos.y + R * tmp.y; pos[(n - 1) * 3 + 2] = camPos.z + R * tmp.z;
    geo.attributes.position.needsUpdate = true;
    // limiting magnitude grows as the sky darkens; LA's sky caps it near 3
    const lim = [[-1, -6], [-3, -4.4], [-5, -1.6], [-7, 0.2], [-9, 1.3], [-12, 2.3], [-15, 2.9], [-18, 3.25]];
    mat.uniforms.uMagLimit.value = interp(lim, sunEl);
  };
  return pts;
}

function interp(keys, x) {
  if (x >= keys[0][0]) return keys[0][1];
  for (let i = 1; i < keys.length; i++) if (x >= keys[i][0]) {
    const a = keys[i - 1], b = keys[i];
    return a[1] + (b[1] - a[1]) * (x - a[0]) / (b[0] - a[0]);
  }
  return keys[keys.length - 1][1];
}
