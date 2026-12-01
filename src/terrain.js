// Terrain: three nested heightmap meshes (near/mid/far), each skipping the cells
// a finer level covers, plus a far ocean apron out past the sea horizon.
// Unlit: dark ground dissolved into the haze; ocean reflects the sky.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U, CURVE, SKY, NOISE } from './glsl.js';

export const groundUniforms = {
  uGroundGlow: { value: new THREE.Vector3(...CONFIG.atmosphere.groundGlow) },
  uDensity: { value: null },
  uDensityBounds: { value: new THREE.Vector4(0, 0, 1, 1) }, // eMin, nMin, 1/width, 1/height (m)
  uHasDensity: { value: 0 },
  uCityHaze: { value: CONFIG.atmosphere.cityHaze },
};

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
  uniform vec3 uCamPos;
  uniform float uHazeLen, uLightsVis, uTime;
  uniform vec3 uGroundGlow;
  uniform sampler2D uDensity;
  uniform vec4 uDensityBounds;
  uniform float uHasDensity, uCityHaze;
  varying vec3 vWorld;
  varying float vElev;

  vec3 oceanColor(vec3 dir, float d) {
    // Wind-roughened water: the reflection comes from a little higher in the sky.
    vec3 r = reflect(dir, vec3(0.0, 1.0, 0.0));
    float rough = 0.012 + 0.03 * vnoise2(vWorld.xz / 900.0 + uTime * 0.01);
    r.y = abs(r.y) + rough;
    float c = clamp(-dir.y, 0.0, 1.0);
    float fres = 0.02 + 0.98 * pow(1.0 - c, 5.0);
    return skyColor(normalize(r)) * fres * 0.62;
  }

  void main() {
    vec3 v = vWorld - uCamPos;
    float d = length(v);
    vec3 dir = v / d;
    vec3 ground = vec3(0.006, 0.006, 0.008) * (0.5 + 0.5 * smoothstep(-6.0, 0.0, uSunEl));
    // chaparral and canyons: a little tonal variation so near hills aren't flat cut-outs
    ground *= 0.6 + 0.8 * vnoise2(vWorld.xz / 55.0) * vnoise2(vWorld.xz / 210.0 + 3.0);
    float dens = 0.0;
    if (uHasDensity > 0.5) {
      vec2 uv = (vWorld.xz * vec2(1.0, -1.0) - uDensityBounds.xy) * uDensityBounds.zw;
      dens = texture2D(uDensity, uv).r;
      dens *= step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
      ground += uGroundGlow * dens * dens * uLightsVis;
    }
    vec3 col = ground;
    if (vElev <= 0.3) col = oceanColor(dir, d);
    float f = 1.0 - exp(-d / uHazeLen);
    col = mix(col, hazeColor(dir), f);
    // the low haze over the basin glows with the light of the city beneath it
    float far = 1.0 - exp(-d / 26000.0);
    // (it is a low layer: terrain rising out of it — Palos Verdes, the mountains — stays dark)
    float low = 1.0 - smoothstep(120.0, 450.0, vWorld.y);
    col += uPollution * uCityHaze * far * far * (0.35 * pollutionAz(dir) + dens) * low;
    gl_FragColor = vec4(col, 1.0);
  }`;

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
    uniforms: { ...U, ...groundUniforms },
    vertexShader: VERT, fragmentShader: FRAG,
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
    uniforms: { ...U, ...groundUniforms }, vertexShader: VERT, fragmentShader: FRAG,
    polygonOffset: true, polygonOffsetFactor: 4, polygonOffsetUnits: 16,
  });
  const apron = new THREE.Mesh(geo, mat);
  apron.frustumCulled = false;
  apron.renderOrder = 1;
  group.add(apron);
  return group;
}
