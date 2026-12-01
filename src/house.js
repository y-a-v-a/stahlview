// Case Study House #22, the living room corner: steel, glass, concrete.
// Real dimensions, nearly a silhouette: lit only by the sky through the glass
// and, at night, by the faint warm glow of the city on the ceiling.
//
// House-local frame (meters): origin at the eye, +x to the right when facing the
// glass, y up, −z toward the main glass wall. The group is yawed by HOUSE_HEADING.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, SKY, NOISE } from './glsl.js';

export const HOUSE_HEADING = CONFIG.house.heading;

const MAT = { steel: 0, floor: 1, deck: 2, wall: 3, frame: 4, terrace: 5 };

function mergeBoxes(boxes) {
  const pos = [], nor = [], mat = [];
  for (const [x0, x1, y0, y1, z0, z1, m] of boxes) {
    const g = new THREE.BoxGeometry(x1 - x0, y1 - y0, z1 - z0).toNonIndexed();
    g.translate((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2);
    pos.push(...g.attributes.position.array);
    nor.push(...g.attributes.normal.array);
    for (let i = 0; i < g.attributes.position.count; i++) mat.push(m);
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
  geo.setAttribute('normal', new THREE.Float32BufferAttribute(nor, 3));
  geo.setAttribute('aMat', new THREE.Float32BufferAttribute(mat, 1));
  return geo;
}

export function createHouse() {
  const H = CONFIG.house;
  const G = H.glassDistance;           // glass plane at z = −G
  const CX = H.cornerOffset;           // west glass plane at x = CX
  const yF = -H.slabBelowEye;          // floor top
  const yD = yF + H.ceiling;           // deck underside
  const yB = yD - 0.305;               // beam bottoms (12" I-beams)
  const OH = H.overhang;
  const XL = -H.eastOffset;            // east glass plane (left)
  const zBack = H.backDistance;
  const zFront = -G - OH, xSide = CX + OH, xEast = XL - OH;
  const bay = 6.1;                     // 20 ft
  const boxes = [];
  // floor slab, continuing ~0.55 m past the glass as a thin concrete edge
  boxes.push([XL - 0.55, CX + 0.55, yF - 0.32, yF, -G - 0.55, zBack, MAT.floor]);
  // pool terrace on the west, a step down, out to the hillside edge
  boxes.push([CX + 0.55, 15.0, yF - 0.5, yF - 0.18, -G + 1.0, 5.7, MAT.terrace]);
  boxes.push([CX + 0.55, 6.4, yF - 0.5, yF - 0.18, 5.7, 8.0, MAT.terrace]);
  boxes.push([14.2, 15.0, yF - 0.5, yF - 0.18, 5.7, zBack + 1.5, MAT.terrace]);
  boxes.push([CX + 0.55, 15.0, yF - 1.4, yF - 0.5, -G + 1.0, zBack + 1.5, MAT.wall]); // pool basin / terrace mass
  // roof deck (underside at yD) with the overhangs, and the fascia channel
  boxes.push([xEast, xSide, yD, yD + 0.22, zFront, zBack + 2, MAT.deck]);
  const yFa = yB + 0.08;               // fascia bottom: a slim C-channel capping the beam ends
  boxes.push([xEast, xSide, yFa, yD + 0.22, zFront - 0.06, zFront, MAT.steel]);
  boxes.push([xSide, xSide + 0.06, yFa, yD + 0.22, zFront - 0.06, zBack + 2, MAT.steel]);
  boxes.push([xEast - 0.06, xEast, yFa, yD + 0.22, zFront - 0.06, zBack + 2, MAT.steel]);
  // I-beams running out toward the view, over the side glass and mid-span
  const ibeam = (x, z0, z1) => {
    boxes.push([x - 0.075, x + 0.075, yD - 0.016, yD, z0, z1, MAT.steel]);
    boxes.push([x - 0.006, x + 0.006, yB + 0.016, yD - 0.016, z0, z1, MAT.steel]);
    boxes.push([x - 0.075, x + 0.075, yB, yB + 0.016, z0, z1, MAT.steel]);
  };
  const midX = CX - bay;               // a 20 ft bay from the west corner
  for (const x of [CX, midX, XL]) ibeam(x, zFront, zBack + 2);
  // cross beam over the south glass, out to both side overhangs
  const ibeamX = (z, x0, x1) => {
    boxes.push([x0, x1, yD - 0.016, yD, z - 0.075, z + 0.075, MAT.steel]);
    boxes.push([x0, x1, yB + 0.016, yD - 0.016, z - 0.006, z + 0.006, MAT.steel]);
    boxes.push([x0, x1, yB, yB + 0.016, z - 0.075, z + 0.075, MAT.steel]);
  };
  ibeamX(-G, xEast, xSide);
  // slender 4" H-columns at the corners and along the side glass
  const column = (x, z) => {
    const h0 = yF, h1 = yB;
    boxes.push([x - 0.051, x + 0.051, h0, h1, z - 0.051, z - 0.041, MAT.steel]);
    boxes.push([x - 0.051, x + 0.051, h0, h1, z + 0.041, z + 0.051, MAT.steel]);
    boxes.push([x - 0.004, x + 0.004, h0, h1, z - 0.041, z + 0.041, MAT.steel]);
  };
  column(CX, -G); column(XL, -G);
  column(CX, -G + bay); column(XL, -G + bay); column(CX, -G + 2 * bay); column(XL, -G + 2 * bay);
  // glass frames: sill track, head channel, and the sliding-panel stiles
  const frameZ = (x0, x1) => {
    boxes.push([x0, x1, yF, yF + 0.045, -G - 0.035, -G + 0.035, MAT.frame]);
    boxes.push([x0, x1, yB - 0.04, yB, -G - 0.035, -G + 0.035, MAT.frame]);
  };
  frameZ(XL, CX);
  for (const x of [CX, XL]) {
    boxes.push([x - 0.035, x + 0.035, yF, yF + 0.045, -G, zBack, MAT.frame]);
    boxes.push([x - 0.035, x + 0.035, yB - 0.04, yB, -G, zBack, MAT.frame]);
    boxes.push([x - 0.03, x + 0.03, yF, yB, -G + bay / 2 - 0.03, -G + bay / 2 + 0.03, MAT.frame]);
  }
  boxes.push([midX - 0.022, midX + 0.022, yF, yB, -G - 0.03, -G + 0.03, MAT.frame]); // sliding-panel stile

  const geo = mergeBoxes(boxes);
  const lamps = [new THREE.Vector3(-3.4, yD - 0.55, 6.0), new THREE.Vector3(2.8, yD - 0.45, 9.0)];

  const uniforms = {
    ...U,
    uLocalFromWorld: { value: new THREE.Matrix4() },
    uEyeLocal: { value: new THREE.Vector3() },
    uG: { value: G }, uCX: { value: CX }, uXL: { value: XL }, uYD: { value: yD }, uYF: { value: yF },
    uZFront: { value: zFront }, uXSide: { value: xSide },
    uLamp0: { value: lamps[0] }, uLamp1: { value: lamps[1] },
    uLampGain: { value: 1 }, uFov: { value: 38 },
  };

  const mat = new THREE.ShaderMaterial({
    uniforms,
    vertexShader: /* glsl */ `
      attribute float aMat;
      varying vec3 vLocal, vNormalL, vWorld;
      varying float vMat;
      void main() {
        vLocal = position; vNormalL = normal; vMat = aMat;
        vec4 w = modelMatrix * vec4(position, 1.0);
        vWorld = w.xyz;
        gl_Position = projectionMatrix * viewMatrix * w;
      }`,
    fragmentShader: /* glsl */ `
      ${NOISE}
      ${SKY}
      uniform vec3 uCamPos, uEyeLocal;
      uniform mat4 modelMatrix;
      uniform float uLightsVis, uG, uCX, uXL, uYD, uYF, uZFront, uXSide;
      varying vec3 vLocal, vNormalL, vWorld;
      varying float vMat;

      // light reaching a surface: sky through the glass and the city glow from below
      vec3 ambient(vec3 nL, vec3 nW, vec3 pL) {
        float inside = step(-uG, pL.z) * step(pL.x, uCX) * step(uXL, pL.x);
        // glass on three sides: only deep toward the bedroom wing does it get dark
        float depth = max(pL.z + uG - 4.0, 0.0);
        float open = mix(1.0, exp(-depth / 4.0) * 0.8, inside);
        vec3 upSky = uZenith * 1.4 + uHorizon * 0.5;
        vec3 side = skyColor(normalize(vec3(nW.x, 0.08, nW.z)));
        vec3 city = (uPollution * 5.0 + vec3(0.012, 0.007, 0.004)) * uLightsVis;
        vec3 fromBelow = hazeColor(normalize(vec3(nW.x + 0.001, 0.0, nW.z))) * 0.3 + city;
        float up = max(nW.y, 0.0), down = max(-nW.y, 0.0), hor = 1.0 - abs(nW.y);
        return (upSky * up * 0.5 + side * hor * 0.9 + fromBelow * down) * open;
      }

      void main() {
        vec3 nL = normalize(vNormalL);
        vec3 nW = normalize((modelMatrix * vec4(nL, 0.0)).xyz);
        vec3 V = normalize(vWorld - uCamPos);
        int m = int(vMat + 0.5);
        vec3 albedo = m == 1 ? vec3(0.20, 0.19, 0.18) : (m == 3 ? vec3(0.10, 0.095, 0.09) : (m == 5 ? vec3(0.07, 0.068, 0.065) : vec3(0.075, 0.08, 0.085)));
        if (m == 2) {
          // exposed corrugated deck: ribs every 0.3 m, running out toward the view
          float x = vLocal.x / 0.3;
          float fw = fwidth(x);
          float rib = 0.5 + 0.5 * sin(x * 6.2831853);
          rib = mix(rib, 0.5, smoothstep(0.25, 0.6, fw));
          albedo = vec3(0.06, 0.06, 0.064) * (0.6 + 0.8 * rib);
        }
        vec3 col = albedo * ambient(nL, nW, vLocal);
        if (m == 1 && nL.y > 0.5) {
          // polished concrete: a dim, soft mirror of the dark roof and the sky beyond it
          vec3 eL = uEyeLocal;
          vec3 vL = normalize(vLocal - eL);
          vec3 rL = reflect(vL, vec3(0.0, 1.0, 0.0));
          float tHit = (uYD - vLocal.y) / max(rL.y, 1e-3);
          vec3 h = vLocal + rL * tHit;
          float underRoof = step(uZFront, h.z) * step(h.x, uXSide);
          vec3 rW = normalize((modelMatrix * vec4(rL, 0.0)).xyz);
          vec3 refl = mix(skyColor(rW), vec3(0.004, 0.004, 0.005) + uPollution * uLightsVis, underRoof);
          float fres = 0.03 + 0.5 * pow(1.0 - max(rL.y, 0.0), 5.0);
          float smudge = 0.75 + 0.25 * vnoise2(vLocal.xz * 1.7);
          col += refl * fres * smudge * 0.6;
        }
        gl_FragColor = vec4(col, 1.0);
      }`,
  });
  mat.extensions = { derivatives: true };
  const mesh = new THREE.Mesh(geo, mat);
  mesh.frustumCulled = false;

  // Glass: almost nothing. A faint fresnel sheen and the reflections of two globe lamps.
  const glassGeo = new THREE.BufferGeometry();
  const gp = [];
  const quad = (a, b, c, d) => gp.push(...a, ...b, ...c, ...a, ...c, ...d);
  quad([XL, yF + 0.045, -G], [CX, yF + 0.045, -G], [CX, yB - 0.04, -G], [XL, yB - 0.04, -G]);
  quad([CX, yF + 0.045, -G], [CX, yF + 0.045, zBack], [CX, yB - 0.04, zBack], [CX, yB - 0.04, -G]);
  quad([XL, yF + 0.045, zBack], [XL, yF + 0.045, -G], [XL, yB - 0.04, -G], [XL, yB - 0.04, zBack]);
  glassGeo.setAttribute('position', new THREE.Float32BufferAttribute(gp, 3));
  const glassMat = new THREE.ShaderMaterial({
    uniforms,
    vertexShader: /* glsl */ `
      varying vec3 vLocal;
      void main() { vLocal = position; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }`,
    fragmentShader: /* glsl */ `
      ${NOISE}
      uniform vec3 uEyeLocal, uLamp0, uLamp1, uZenith, uHorizon, uPollution;
      uniform float uG, uCX, uXL, uLampGain, uLightsVis, uTime, uSunEl, uFov;
      varying vec3 vLocal;
      // pane: 0 south, 1 west (x = uCX), 2 east (x = uXL); the lamp seen in it is its mirror image
      float lampImage(vec3 lamp, vec3 vdir, int pane) {
        vec3 m = pane == 1 ? vec3(2.0 * uCX - lamp.x, lamp.y, lamp.z)
               : pane == 2 ? vec3(2.0 * uXL - lamp.x, lamp.y, lamp.z)
               : vec3(lamp.x, lamp.y, -2.0 * uG - lamp.z);
        vec3 toM = m - uEyeLocal;
        float dist = length(toM);
        float c = dot(vdir, toM / dist);
        float ang = acos(clamp(c, -1.0, 1.0));
        float r = 0.13 / dist;                         // angular radius of the globe
        float x = clamp(ang / r, 0.0, 1.0);
        // an opal glass globe: bright, softly limb-brightened, with a faint halo
        float disk = (1.0 - smoothstep(0.88, 1.0, ang / r)) * (0.75 + 0.25 * x * x);
        float core = exp(-ang * ang / (r * r * 0.07));   // the bulb glowing through the opal glass
        return disk * 0.35 + core * 1.6 + exp(-ang * ang / (r * r * 3.0)) * 0.08;
      }
      void main() {
        vec3 vdir = normalize(vLocal - uEyeLocal);
        int pane = abs(vLocal.x - uCX) < 0.01 ? 1 : (abs(vLocal.x - uXL) < 0.01 ? 2 : 0);
        vec3 n = pane == 0 ? vec3(0.0, 0.0, 1.0) : vec3(pane == 1 ? -1.0 : 1.0, 0.0, 0.0);
        float c = min(abs(dot(vdir, n)), 1.0);
        float fres = 0.04 + 0.96 * pow(1.0 - c, 5.0);
        // what the glass reflects: the dim room (a soft gradient) and the lamps
        vec3 room = mix(uZenith * 0.35, uHorizon * 0.25, smoothstep(0.6, -0.6, vdir.y)) + uPollution * 0.6 * uLightsVis;
        vec3 lampCol = vec3(1.0, 0.66, 0.36) * uLampGain * smoothstep(-2.0, -7.0, uSunEl) * 0.03 * smoothstep(16.0, 30.0, uFov);
        vec3 col = room * fres * 0.5;
        col += lampCol * (lampImage(uLamp0, vdir, pane) + 0.6 * lampImage(uLamp1, vdir, pane));
        // a few faint wipe marks catch the light
        col *= 0.85 + 0.3 * vnoise2(vLocal.xy * vec2(0.8, 3.0) + vLocal.z);
        float a = 0.06;                                 // transmission ≈ 94 %
        gl_FragColor = vec4(col, a);
      }`,
    transparent: true, depthWrite: false,
    blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneMinusSrcAlphaFactor,
  });
  const glass = new THREE.Mesh(glassGeo, glassMat);
  glass.frustumCulled = false;
  glass.renderOrder = 5;

  // The pool outside the west glass: still, dark water mirroring the afterglow.
  const poolPos = [];
  const yW = yF - 0.24;
  for (const [x0, x1, z0, z1] of H.pool) poolPos.push(x0, yW, z0, x0, yW, z1, x1, yW, z1, x0, yW, z0, x1, yW, z1, x1, yW, z0);
  const poolGeo = new THREE.BufferGeometry();
  poolGeo.setAttribute('position', new THREE.Float32BufferAttribute(poolPos, 3));
  const poolMat = new THREE.ShaderMaterial({
    uniforms,
    vertexShader: /* glsl */ `
      varying vec3 vWorld, vLocal;
      void main() { vLocal = position; vec4 w = modelMatrix * vec4(position, 1.0); vWorld = w.xyz; gl_Position = projectionMatrix * viewMatrix * w; }`,
    fragmentShader: /* glsl */ `
      ${NOISE}
      ${SKY}
      uniform vec3 uCamPos;
      uniform float uTime, uLightsVis;
      varying vec3 vWorld, vLocal;
      void main() {
        vec3 V = normalize(vWorld - uCamPos);
        // the faintest ripple from the evening breeze
        vec2 q = vLocal.xz * 1.3 + vec2(uTime * 0.05, uTime * 0.03);
        vec3 n = normalize(vec3((vnoise2(q) - 0.5) * 0.015, 1.0, (vnoise2(q + 9.0) - 0.5) * 0.015));
        vec3 r = reflect(V, n);
        r.y = abs(r.y);
        float fres = 0.02 + 0.98 * pow(1.0 - max(-V.y, 0.0), 5.0);
        vec3 col = skyColor(r) * fres * 0.9 + vec3(0.002, 0.004, 0.005);
        gl_FragColor = vec4(col, 1.0);
      }`,
  });
  const pool = new THREE.Mesh(poolGeo, poolMat);
  pool.frustumCulled = false;

  const group = new THREE.Group();
  group.add(mesh, glass, pool);
  group.rotation.y = -HOUSE_HEADING * Math.PI / 180;
  const inv = new THREE.Matrix4();
  group.updateEye = (camPos, fov) => {
    uniforms.uFov.value = fov;
    group.updateMatrixWorld(true);
    inv.copy(group.matrixWorld).invert();
    uniforms.uEyeLocal.value.copy(camPos).applyMatrix4(inv);
  };
  return group;
}
