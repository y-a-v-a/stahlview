// Terrain: three nested heightmap meshes (near/mid/far), each skipping the cells
// a finer level covers, plus a far ocean apron out past the sea horizon.
// Unlit: dark ground dissolved into the haze; ocean reflects the sky.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, SKY, NOISE } from './glsl.js';
import { LIGHTMAP, lightMapUniforms } from './lightmap.js';

const GM = CONFIG.atmosphere.ground; // a scene with a ground map (data.ground): the polder of Schiphol
const v3 = (a) => new THREE.Vector3(...a);

export const groundUniforms = {
  uGroundGlow: { value: new THREE.Vector3(...CONFIG.atmosphere.groundGlow) },
  uDensity: { value: null },
  uDensityBounds: { value: new THREE.Vector4(0, 0, 1, 1) }, // eMin, nMin, 1/width, 1/height (m)
  uHasDensity: { value: 0 },
  uCityHaze: { value: CONFIG.atmosphere.cityHaze },
  uGroundAlbedo: { value: CONFIG.atmosphere.groundAlbedo },
  uHorizonFeather: { value: CONFIG.atmosphere.horizonFeather },
  ...(GM ? {
    uGndNear: { value: null }, uGndFar: { value: null },
    uGndNearB: { value: new THREE.Vector4(0, 0, 1, 1) }, uGndFarB: { value: new THREE.Vector4(0, 0, 1, 1) }, // eMin, nMax, 1/width, −1/height (m)
    uGndGrass: { value: v3(GM.grass) }, uGndAsphalt: { value: v3(GM.asphalt) }, uGndConcrete: { value: v3(GM.concrete) }, uGndPaint: { value: v3(GM.paint) },
    uGndWet: { value: GM.wet ?? 0 },
  } : {}),
};

// The ground maps of a data set (tools/schiphol/build_ground.py): two images, the field and the region.
export function setGroundMaps(meta, images, anisotropy = 1) {
  for (const [k, name] of [['near', 'uGndNear'], ['far', 'uGndFar']]) {
    const t = new THREE.Texture(images[`ground_${k}`]);
    t.flipY = false; t.colorSpace = THREE.NoColorSpace; t.premultiplyAlpha = false;
    t.wrapS = t.wrapT = THREE.ClampToEdgeWrapping;
    t.magFilter = THREE.LinearFilter; t.minFilter = THREE.LinearMipmapLinearFilter; t.generateMipmaps = true;
    t.anisotropy = anisotropy;
    t.needsUpdate = true;
    groundUniforms[name].value = t;
    const g = meta.ground[k];
    // (row 0 of the image is its north edge: v runs south)
    groundUniforms[`${name}B`].value.set(g.eMin, g.nMax, 1 / (g.eMax - g.eMin), -1 / (g.nMax - g.nMin));
  }
}

const VERT = /* glsl */ `
  ${CURVE}
  varying vec3 vWorld;
  varying float vElev;
  void main() {
    vElev = position.y;
    vec3 p = vec3(position.x, max(position.y, 0.0), position.z);
    vWorld = p;
    p = earthCurve(p);
    gl_Position = projectionMatrix * viewMatrix * vec4(p, 1.0);
  }`;

const FRAG = /* glsl */ `
  ${NOISE}
  ${SKY}
  ${LIGHTMAP}
  uniform vec3 uCamPos;
  uniform float uHazeLen, uLightsVis, uTime;
  uniform vec3 uGroundGlow;
  uniform sampler2D uDensity;
  uniform vec4 uDensityBounds;
  uniform float uHasDensity, uCityHaze, uGroundAlbedo, uHorizonFeather;
  varying vec3 vWorld;
  varying float vElev;

  vec3 oceanColor(vec3 dir, float d) {
    // Wind-roughened water: the reflection comes from a little higher in the sky.
    vec3 r = reflect(dir, vec3(0.0, 1.0, 0.0));
    float rough = 0.012 + 0.03 * vnoise2(vWorld.xz / 900.0 + uTime * 0.01);
    r.y = abs(r.y) + rough;
    float c = clamp(-dir.y, 0.0, 1.0);
    float fres = 0.02 + 0.98 * pow(1.0 - c, 5.0);
    return skyColor(normalize(r)) * fres * 0.9;
  }

  void main() {
    vec3 v = vWorld - uCamPos;
    float d = length(v);
    vec3 dir = v / d;
    // A whisper of form: the slopes are lit by the sky above and, at night, by the
    // warm glow of the basin they face. Chaparral and canyons vary the tone a little.
    vec3 nrm = normalize(cross(dFdx(vWorld), dFdy(vWorld)));
    if (nrm.y < 0.0) nrm = -nrm;
    float nearF = exp(-d / 1500.0);                     // form only where it can be resolved
    nrm = normalize(mix(vec3(0.0, 1.0, 0.0), nrm, nearF));
    float pa0 = pollutionAz(vec3(0.0, 0.0, 1.0));
    vec3 skyAmb = uZenith * 0.9 + uHorizon * 0.35;
    vec3 basin = uPollution * (0.4 + pa0) * 0.5;
    float towardBasin = max(dot(nrm, normalize(vec3(0.0, 0.35, 1.0))), 0.0); // the basin lies south
    vec3 ground = uGroundAlbedo * vec3(1.0, 0.94, 0.86) * (skyAmb * (0.25 + 0.75 * nrm.y) + basin * towardBasin);
    ground *= mix(1.0, 0.6 + 0.8 * vnoise2(vWorld.xz / 55.0) * vnoise2(vWorld.xz / 210.0 + 3.0), nearF);
    float dens = 0.0;
    if (uHasDensity > 0.5) {
      vec2 uv = (vWorld.xz * vec2(1.0, -1.0) - uDensityBounds.xy) * uDensityBounds.zw;
      dens = texture2D(uDensity, uv).r;
      dens *= step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
      ground += uGroundGlow * dens * dens * uLightsVis;
    }
    // the pools of the street lamps on the pavement (lightmap.js)
    vec3 lamps = lampLight(vWorld.xz) * uLightsVis;
    vec3 col = ground + lamps * uLMGround + (searchLight(vWorld.xz) + policeLight(vWorld.xz)) * (0.6 + 0.8 * vnoise2(vWorld.xz / 9.0));
    if (vElev <= 0.3) {
      // on water the same light lies as a broken, slowly moving sheen
      float ripple = 0.55 + 0.9 * vnoise2(vWorld.xz / 14.0 + vec2(uTime * 0.11, -uTime * 0.07)) * vnoise2(vWorld.xz / 47.0 - uTime * 0.03);
      col = oceanColor(dir, d) + lamps * uLMWater * ripple;
    }
    float f = 1.0 - exp(-d / uHazeLen);
    // layered aerial perspective: near haze is thin and cool, far haze pale and luminous,
    // so successive ridges step back in value
    vec3 hz = hazeColor(dir);
    col = mix(col, mix(hz * vec3(0.30, 0.33, 0.42), hz * 1.18, smoothstep(1500.0, 25000.0, d)), f);
    // the low haze over the basin glows with the light of the city beneath it
    float far = 1.0 - exp(-d / 26000.0);
    // (it is a low layer: terrain rising out of it — Palos Verdes, the mountains — stays dark)
    float low = 1.0 - smoothstep(120.0, 450.0, vWorld.y);
    col += uPollution * uCityHaze * far * far * (0.35 * pollutionAz(dir) + dens) * low;
    // the far city dissolves into a luminous haze just under the horizon
    float below = max(-(asin(clamp(dir.y, -1.0, 1.0)) + uDip), 0.0);
    col += uPollution * pollutionAz(dir) * uHorizonFeather * exp(-below / 0.012) * far;
    gl_FragColor = vec4(col, 1.0);
  }`;

// The polder: flat, so the picture of the ground is all in what it is made of — grass,
// asphalt, concrete, paint, and a great deal of water — read from the ground maps.
const FRAG_MAP = /* glsl */ `
  ${NOISE}
  ${SKY}
  ${LIGHTMAP}
  uniform vec3 uCamPos;
  uniform float uHazeLen, uLightsVis, uTime;
  uniform vec3 uGroundGlow;
  uniform sampler2D uDensity;
  uniform vec4 uDensityBounds;
  uniform float uHasDensity, uCityHaze, uGroundAlbedo, uHorizonFeather;
  uniform sampler2D uGndNear, uGndFar;
  uniform vec4 uGndNearB, uGndFarB;
  uniform vec3 uGndGrass, uGndAsphalt, uGndConcrete, uGndPaint;
  uniform float uGndWet;
  varying vec3 vWorld;
  varying float vElev;

  // water, pavement, paint at a point (e, n)
  vec3 groundMap(vec2 en) {
    vec2 dx = dFdx(en), dy = dFdy(en);
    vec2 un = (en - uGndNearB.xy) * uGndNearB.zw;
    vec2 edge = min(un, 1.0 - un);
    float wn = clamp(min(edge.x, edge.y) * 20.0, 0.0, 1.0);
    vec3 near = vec3(0.0), far = vec3(0.0);
    if (wn > 0.0) near = textureGrad(uGndNear, un, dx * uGndNearB.zw, dy * uGndNearB.zw).rgb;
    if (wn < 1.0) {
      vec2 uf = (en - uGndFarB.xy) * uGndFarB.zw;
      if (uf.x > 0.0 && uf.x < 1.0 && uf.y > 0.0 && uf.y < 1.0) far = textureGrad(uGndFar, uf, dx * uGndFarB.zw, dy * uGndFarB.zw).rgb;
      else far = vec3(step(en.x, -22000.0 + 0.381 * (en.y + 5300.0)), 0.0, 0.0);   // beyond the map: the North Sea west of the coast
      far.b = 0.0;
    }
    return mix(far, near, wn);
  }

  vec3 waterColor(vec3 dir) {
    vec3 r = reflect(dir, vec3(0.0, 1.0, 0.0));
    float rough = 0.012 + 0.03 * vnoise2(vWorld.xz / 900.0 + uTime * 0.01);
    r.y = abs(r.y) + rough;
    float c = clamp(-dir.y, 0.0, 1.0);
    float fres = 0.02 + 0.98 * pow(1.0 - c, 5.0);
    return skyColor(normalize(r)) * fres * 0.9;
  }

  void main() {
    vec3 v = vWorld - uCamPos;
    float d = length(v);
    vec3 dir = v / d;
    vec3 g = groundMap(vec2(vWorld.x, -vWorld.z));
    float asphalt = smoothstep(0.08, 0.36, g.g), concrete = smoothstep(0.5, 0.8, g.g);
    vec3 tint = mix(mix(uGndGrass, uGndAsphalt, asphalt), uGndConcrete, concrete);
    tint = mix(tint, uGndPaint, g.b * asphalt);
    float nearF = exp(-d / 2500.0);
    // fields and verges are not one green; pavement is patched and stained
    float mott = vnoise2(vWorld.xz / 38.0) * vnoise2(vWorld.xz / 170.0 + 3.0);
    tint *= mix(1.0, mix(0.55 + 1.1 * mott, 0.82 + 0.4 * vnoise2(vWorld.xz / 11.0), asphalt), nearF);
    vec3 skyAmb = uZenith * 0.9 + uHorizon * 0.35;
    vec3 ground = uGroundAlbedo * tint * skyAmb;
    float dens = 0.0;
    if (uHasDensity > 0.5) {
      vec2 uv = (vWorld.xz * vec2(1.0, -1.0) - uDensityBounds.xy) * uDensityBounds.zw;
      dens = texture2D(uDensity, uv).r;
      dens *= step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
      ground += uGroundGlow * dens * dens * uLightsVis;
    }
    vec3 lamps = lampLight(vWorld.xz) * uLightsVis;
    vec3 col = ground + lamps * uLMGround * tint;
    // December: the pavement is damp, and at this grazing angle it mirrors a little of the sky
    float graze = pow(1.0 - clamp(-dir.y, 0.0, 1.0), 5.0);
    col += skyColor(normalize(vec3(dir.x, abs(dir.y) + 0.04, dir.z))) * uGndWet * graze * asphalt;
    if (g.r > 0.003) {
      float ripple = 0.55 + 0.9 * vnoise2(vWorld.xz / 14.0 + vec2(uTime * 0.11, -uTime * 0.07)) * vnoise2(vWorld.xz / 47.0 - uTime * 0.03);
      col = mix(col, waterColor(dir) + lamps * uLMWater * ripple, g.r);
    }
    float f = 1.0 - exp(-d / uHazeLen);
    vec3 hz = hazeColor(dir);
    col = mix(col, mix(hz * vec3(0.30, 0.33, 0.42), hz * 1.18, smoothstep(1500.0, 25000.0, d)), f);
    float far = 1.0 - exp(-d / 26000.0);
    col += uPollution * uCityHaze * far * far * (0.35 * pollutionAz(dir) + dens);
    float below = max(-(asin(clamp(dir.y, -1.0, 1.0)) + uDip), 0.0);
    col += uPollution * pollutionAz(dir) * uHorizonFeather * exp(-below / 0.012) * far;
    gl_FragColor = vec4(col, 1.0);
  }`;
const FRAGMENT = GM ? FRAG_MAP : FRAG;

function buildLevel(grid, inner, offset) {
  const { w, h, z } = grid;
  const pos = new Float32Array(w * h * 3);
  for (let j = 0; j < h; j++) {
    const n = grid.n0 - j * grid.dn;
    for (let i = 0; i < w; i++) {
      const k = (j * w + i) * 3;
      pos[k] = grid.e0 + i * grid.de;
      pos[k + 1] = z[j * w + i];
      pos[k + 2] = -n;
    }
  }
  // Skip cells entirely inside the finer level (shrunk by one coarse cell so the levels overlap slightly).
  const idx = [];
  for (let j = 0; j < h - 1; j++) {
    const nTop = grid.n0 - j * grid.dn, nBot = nTop - grid.dn;
    for (let i = 0; i < w - 1; i++) {
      const eL = grid.e0 + i * grid.de, eR = eL + grid.de;
      if (inner && eL >= inner.eA + grid.de && eR <= inner.eB - grid.de && nBot >= inner.nA + grid.dn && nTop <= inner.nB - grid.dn) continue;
      const a = j * w + i, b = a + 1, c = a + w, d = c + 1;
      idx.push(a, c, b, b, c, d);
    }
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(pos, 3));
  geo.setIndex(new THREE.BufferAttribute(idx.length > 65535 * 3 ? new Uint32Array(idx) : new Uint32Array(idx), 1));
  const mat = new THREE.ShaderMaterial({
    uniforms: { ...U, ...groundUniforms, ...lightMapUniforms },
    vertexShader: VERT, fragmentShader: FRAGMENT,
    polygonOffset: offset > 0, polygonOffsetFactor: offset, polygonOffsetUnits: offset * 4,
  });
  const mesh = new THREE.Mesh(geo, mat);
  mesh.frustumCulled = false;
  return mesh;
}

export function createTerrain(terrain) {
  const group = new THREE.Group();
  group.add(buildLevel(terrain.near, null, 0));
  group.add(buildLevel(terrain.mid, terrain.near, 1));
  group.add(buildLevel(terrain.far, terrain.mid, 2));
  // Ocean apron: a coarse polar grid at sea level reaching past the horizon.
  const rings = 48, segs = 256, r0 = 20000, r1 = 240000;
  const pos = [], idx = [];
  for (let k = 0; k <= rings; k++) {
    const r = r0 * Math.pow(r1 / r0, k / rings);
    for (let s = 0; s < segs; s++) {
      const a = (s / segs) * Math.PI * 2;
      pos.push(Math.cos(a) * r, -3, Math.sin(a) * r); // a hair below the coast so land always wins
    }
  }
  for (let k = 0; k < rings; k++) for (let s = 0; s < segs; s++) {
    const a = k * segs + s, b = k * segs + ((s + 1) % segs), c = a + segs, d = b + segs;
    idx.push(a, c, b, b, c, d);
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
  geo.setIndex(idx);
  const mat = new THREE.ShaderMaterial({
    uniforms: { ...U, ...groundUniforms, ...lightMapUniforms }, vertexShader: VERT, fragmentShader: FRAGMENT,
    polygonOffset: true, polygonOffsetFactor: 4, polygonOffsetUnits: 16,
  });
  const apron = new THREE.Mesh(geo, mat);
  apron.frustumCulled = false;
  apron.renderOrder = 1;
  group.add(apron);
  return group;
}
