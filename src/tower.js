// The cab of the control tower at Schiphol-Centrum: a ring of outward-leaning glass under
// a dark ceiling, a low desk of screens along it. Nearly a silhouette, as the living room
// of the Stahl House is (house.js): lit by the sky through the glass, by the glow of the
// field from below, and by its own screens.
//
// Cab-local frame (metres): origin on the axis of the tower at the height of the eye,
// x = east, y = up, z = south. The eye walks round the cab with the heading (main.js), so
// whichever way one looks, one is standing at the glass.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, SKY, NOISE } from './glsl.js';
import { OVERLAY_LAYER } from './post.js';

// Drawn with its own tight projection, squeezed into the front tenth of the depth range
// (see house.js).
const CLIP = /* glsl */ `
  uniform mat4 uHouseProj;
  vec4 houseClip(vec4 mv) {
    vec4 c = uHouseProj * mv;
    c.z = (c.z + c.w) * 0.1 - c.w;
    return c;
  }`;

const MAT = { steel: 0, desk: 1, body: 2, ceiling: 3, floor: 4 };

export function createTower(projection) {
  const T = CONFIG.tower;
  const N = T.sides;
  const lean = Math.tan(T.lean * Math.PI / 180);
  const yS = T.sill, yH = T.head, yF = T.floor;
  const rS = T.radius, rH = rS + (yH - yS) * lean;        // apothem of the glass ring at sill and head
  const rD = rS - T.desk;                                 // inner edge of the desk
  const yD = yS - 0.1;                                    // … which is a little lower than the sill: the top slopes to the user
  const corner = (k, r) => { const a = ((k + 0.5) / N) * Math.PI * 2, c = r / Math.cos(Math.PI / N); return [Math.sin(a) * c, -Math.cos(a) * c]; };

  const pos = [], nor = [], mat = [], uv = [];
  const quad = (a, b, c, d, m, uvs) => {
    const n = new THREE.Vector3().subVectors(new THREE.Vector3(...b), new THREE.Vector3(...a))
      .cross(new THREE.Vector3().subVectors(new THREE.Vector3(...d), new THREE.Vector3(...a))).normalize();
    const v = [a, b, c, a, c, d], t = uvs ? [uvs[0], uvs[1], uvs[2], uvs[0], uvs[2], uvs[3]] : null;
    for (let i = 0; i < 6; i++) { pos.push(...v[i]); nor.push(n.x, n.y, n.z); mat.push(m); uv.push(...(t ? t[i] : [0, 0])); }
  };
  // a bar between two points with a rectangular section (w across `side`, t along `out`)
  const bar = (p, q, side, out, w, t, m) => {
    const c = (o, s, u) => [o[0] + side[0] * s + out[0] * u, o[1] + side[1] * s + out[1] * u, o[2] + side[2] * s + out[2] * u];
    const a = [c(p, -w, -t), c(p, w, -t), c(p, w, t), c(p, -w, t)], b = [c(q, -w, -t), c(q, w, -t), c(q, w, t), c(q, -w, t)];
    for (let i = 0; i < 4; i++) { const j = (i + 1) % 4; quad(a[i], a[j], b[j], b[i], m); quad(a[j], a[i], b[i], b[j], m); }
  };

  const side = 2 * rS * Math.tan(Math.PI / N);            // length of one side of the ring at the sill
  for (let k = 0; k < N; k++) {
    const [x0, z0] = corner(k - 1, rS), [x1, z1] = corner(k, rS);
    const [hx0, hz0] = corner(k - 1, rH), [hx1, hz1] = corner(k, rH);
    const [dx0, dz0] = corner(k - 1, rD), [dx1, dz1] = corner(k, rD);
    const a = (k / N) * Math.PI * 2, out = [Math.sin(a), 0, -Math.cos(a)];
    // the post at the corner between this pane and the next, leaning with the glass
    const [cx, cz] = corner(k, 1);
    const cl = Math.hypot(cx, cz), co = [cx / cl, 0, cz / cl], cs = [-co[2], 0, co[0]];
    bar([x1, yS, z1], [hx1, yH, hz1], cs, co, T.mullion / 2, 0.045, MAT.steel);
    // sill and head rails
    bar([x0, yS, z0], [x1, yS, z1], [0, 1, 0], out, 0.025, 0.05, MAT.steel);
    bar([hx0, yH - 0.05, hz0], [hx1, yH - 0.05, hz1], [0, 1, 0], out, 0.06, 0.07, MAT.steel);
    // the desk: its top (with the screens), its front down to the floor
    const s0 = k * side;
    quad([dx0, yD, dz0], [dx1, yD, dz1], [x1, yS, z1], [x0, yS, z0], MAT.desk, [[s0, 0], [s0 + side, 0], [s0 + side, 1], [s0, 1]]);
    quad([dx0, yF, dz0], [dx1, yF, dz1], [dx1, yD, dz1], [dx0, yD, dz0], MAT.body);
    // floor and ceiling (the ceiling runs on outside as the eave of the roof)
    quad([0, yF, 0], [dx1, yF, dz1], [dx0, yF, dz0], [0, yF, 0], MAT.floor);
    const [ex0, ez0] = corner(k - 1, rH + T.eave), [ex1, ez1] = corner(k, rH + T.eave);
    quad([0, yH, 0], [ex0, yH, ez0], [ex1, yH, ez1], [0, yH, 0], MAT.ceiling);
    quad([ex0, yH, ez0], [ex0, yH + 0.5, ez0], [ex1, yH + 0.5, ez1], [ex1, yH, ez1], MAT.steel);
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
  geo.setAttribute('normal', new THREE.Float32BufferAttribute(nor, 3));
  geo.setAttribute('aMat', new THREE.Float32BufferAttribute(mat, 1));
  geo.setAttribute('aUV', new THREE.Float32BufferAttribute(uv, 2));

  const uniforms = {
    ...U,
    uEyeLocal: { value: new THREE.Vector3() },
    uHouseProj: { value: projection },
    uScreens: { value: T.screens },
    uRing: { value: new THREE.Vector3(rS, rD, side) },
  };
  const mesh = new THREE.Mesh(geo, new THREE.ShaderMaterial({
    uniforms, side: THREE.DoubleSide,
    vertexShader: /* glsl */ `
      ${CLIP}
      attribute float aMat;
      attribute vec2 aUV;
      varying vec3 vLocal, vNormal;
      varying vec2 vUV;
      varying float vMat;
      void main() {
        vLocal = position; vNormal = normal; vMat = aMat; vUV = aUV;
        gl_Position = houseClip(modelViewMatrix * vec4(position, 1.0));
      }`,
    fragmentShader: /* glsl */ `
      ${NOISE}
      ${SKY}
      uniform vec3 uEyeLocal, uRing;
      uniform float uLightsVis, uScreens, uTime;
      varying vec3 vLocal, vNormal;
      varying vec2 vUV;
      varying float vMat;

      // One screen of the desk: p in 0..1 across it, id picks what it shows.
      vec3 screen(vec2 p, float id) {
        vec2 q = p - 0.5;
        float kind = fract(id * 7.31);
        vec3 c;
        if (kind < 0.4) {
          // ground radar: the field in outline, returns as dots, a slow sweep
          float r = length(q * vec2(1.0, 0.72)), a = atan(q.y, q.x);
          float sweep = pow(fract((a / 6.2831853) - uTime * 0.21 - id), 6.0);
          float rings = smoothstep(0.008, 0.0, abs(fract(r * 5.0) - 0.5) - 0.485);
          float dots = step(0.985, hash21(floor(p * vec2(34.0, 22.0)) + id));
          c = vec3(0.10, 0.34, 0.20) * (0.22 + 0.5 * rings + 1.6 * sweep * step(r, 0.47)) + vec3(0.9, 0.75, 0.3) * dots * 0.7;
          c *= step(r, 0.5);
        } else if (kind < 0.75) {
          // flight strips: rows of pale text, one of them selected
          float row = floor(p.y * 14.0), fy = fract(p.y * 14.0);
          float ink = step(0.25, fy) * step(fy, 0.7) * step(0.35, hash21(vec2(floor(p.x * 26.0), row + id * 13.0))) * step(hash21(vec2(row, id)), 0.8);
          vec3 tone = hash21(vec2(row, id + 3.0)) > 0.86 ? vec3(0.95, 0.55, 0.16) : vec3(0.42, 0.62, 0.80);
          c = vec3(0.015, 0.02, 0.03) + tone * ink * 0.55;
        } else {
          // a map of the sector: thin lines on dark blue
          float l = smoothstep(0.012, 0.0, abs(fract(p.x * 3.0 + 0.4 * sin(p.y * 5.0 + id)) - 0.5) - 0.485)
                  + smoothstep(0.012, 0.0, abs(fract(p.y * 2.4 + 0.3 * sin(p.x * 4.0 - id)) - 0.5) - 0.485);
          float tags = step(0.93, hash21(floor(p * vec2(18.0, 12.0)) + id * 5.0));
          c = vec3(0.012, 0.03, 0.07) + vec3(0.12, 0.3, 0.42) * l * 0.4 + vec3(0.5, 0.75, 0.6) * tags * 0.35;
        }
        vec2 e = smoothstep(vec2(0.0), vec2(0.03), p) * smoothstep(vec2(0.0), vec2(0.03), 1.0 - p);
        return c * e.x * e.y;
      }
      // the desk top at (s along the ring in m, t from its inner edge to the glass): its screens
      vec3 screens(vec2 st, out float lit) {
        float pitch = uRing.z / 5.0;                         // five to a side
        float id = floor(st.x / pitch);
        vec2 p = vec2(fract(st.x / pitch), st.y);
        p = (p - vec2(0.5, 0.56)) / vec2(0.8, 0.56) + 0.5;
        lit = step(0.0, p.x) * step(p.x, 1.0) * step(0.0, p.y) * step(p.y, 1.0) * step(0.3, hash11(id * 3.7 + 1.0));
        return screen(clamp(p, 0.0, 1.0), id + 1.0) * lit;
      }

      void main() {
        vec3 n = normalize(vNormal);
        if (!gl_FrontFacing) n = -n;
        int m = int(vMat + 0.5);
        float r = length(vLocal.xz);
        // sky through the glass on every side; the ceiling and whatever faces down see the
        // lit field below; deep inside it is darker
        float open = mix(0.35, 1.0, smoothstep(uRing.y - 2.5, uRing.x, r));
        vec3 upSky = uZenith * 1.3 + uHorizon * 0.5;
        vec3 sideSky = skyColor(normalize(vec3(n.x, 0.1, n.z + 1e-4)));
        vec3 below = hazeColor(normalize(vec3(n.x + 1e-3, 0.0, n.z))) * 0.35 + (uPollution * 6.0 + vec3(0.016, 0.012, 0.008)) * uLightsVis;
        float up = max(n.y, 0.0), down = max(-n.y, 0.0), hor = 1.0 - abs(n.y);
        vec3 light = (upSky * up * 0.45 + sideSky * hor * 0.8 + below * down) * open;
        // the screens light what is near them: the ceiling over the desk, the posts
        float nearDesk = smoothstep(uRing.y - 1.6, uRing.x - 0.2, r);
        light += vec3(0.25, 0.42, 0.5) * uScreens * nearDesk * (0.25 + 0.75 * down) * 0.35;
        vec3 albedo = m == 0 ? vec3(0.07, 0.074, 0.08) : (m == 3 ? vec3(0.10, 0.10, 0.105) : (m == 4 ? vec3(0.05, 0.05, 0.055) : vec3(0.045, 0.047, 0.05)));
        vec3 col = albedo * light;
        if (m == 1) {
          float lit;
          vec3 s = screens(vUV, lit);
          // a screen seen flat from the side is dimmer
          vec3 vdir = normalize(vLocal - uEyeLocal);
          col = mix(col, s * uScreens * (0.35 + 0.65 * abs(dot(vdir, n))), lit);
        }
        gl_FragColor = vec4(col, 1.0);
      }`,
  }));
  mesh.frustumCulled = false;
  mesh.renderOrder = -200;             // first: everything behind it fails the depth test

  // The glass: a faint sheen, a little loss, and in it — because it leans out over the desk —
  // the ghost of the screens below.
  const gp = [], gn = [];
  for (let k = 0; k < N; k++) {
    const [x0, z0] = corner(k - 1, rS), [x1, z1] = corner(k, rS);
    const [hx0, hz0] = corner(k - 1, rH), [hx1, hz1] = corner(k, rH);
    const a = (k / N) * Math.PI * 2;
    const nx = -Math.sin(a), nz = Math.cos(a), ny = lean, nl = Math.hypot(1, lean); // inward, tipped up
    const v = [[x0, yS, z0], [x1, yS, z1], [hx1, yH, hz1], [x0, yS, z0], [hx1, yH, hz1], [hx0, yH, hz0]];
    for (const p of v) { gp.push(...p); gn.push(nx / nl, -ny / nl, nz / nl); }
  }
  const glassGeo = new THREE.BufferGeometry();
  glassGeo.setAttribute('position', new THREE.Float32BufferAttribute(gp, 3));
  glassGeo.setAttribute('normal', new THREE.Float32BufferAttribute(gn, 3));
  const glass = new THREE.Mesh(glassGeo, new THREE.ShaderMaterial({
    uniforms,
    vertexShader: /* glsl */ `
      ${CLIP}
      varying vec3 vLocal, vNormal;
      void main() { vLocal = position; vNormal = normal; gl_Position = houseClip(modelViewMatrix * vec4(position, 1.0)); }`,
    fragmentShader: /* glsl */ `
      ${NOISE}
      uniform vec3 uEyeLocal, uZenith, uHorizon, uPollution, uRing;
      uniform float uLightsVis, uScreens;
      varying vec3 vLocal, vNormal;
      void main() {
        vec3 vdir = normalize(vLocal - uEyeLocal);
        vec3 n = normalize(vNormal);
        float c = min(abs(dot(vdir, n)), 1.0);
        float fres = 0.04 + 0.96 * pow(1.0 - c, 5.0);
        vec3 room = mix(uZenith * 0.3, uHorizon * 0.2, smoothstep(0.6, -0.6, vdir.y)) + uPollution * 0.5 * uLightsVis;
        vec3 col = room * fres * 0.3;
        // the reflected ray goes down to the desk: where it lands on it, a breath of screen light
        vec3 r = reflect(vdir, n);
        float hit = step(r.y, -0.05);
        float low = smoothstep(0.9, 0.0, vLocal.y - (${yS.toFixed(3)}));
        col += vec3(0.16, 0.30, 0.36) * uScreens * fres * hit * low * 0.9;
        col *= 0.85 + 0.3 * vnoise2(vLocal.xy * vec2(0.8, 3.0) + vLocal.z);
        gl_FragColor = vec4(col, 0.06);                  // transmission ≈ 94 %
      }`,
    transparent: true, depthWrite: false,
    blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneMinusSrcAlphaFactor,
  }));
  glass.frustumCulled = false;
  glass.renderOrder = 20;              // last: over the lights seen through it
  glass.layers.set(OVERLAY_LAYER);

  const group = new THREE.Group();
  group.add(mesh, glass);
  const inv = new THREE.Matrix4();
  group.updateEye = (camPos) => {
    group.updateMatrixWorld(true);
    inv.copy(group.matrixWorld).invert();
    uniforms.uEyeLocal.value.copy(camPos).applyMatrix4(inv);
  };
  return group;
}
