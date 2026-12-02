// HDR → multi-mip bloom → filmic tone map, vignette, grain, dither.
// Hand-rolled passes on a single full-screen triangle.
//
// With `split`, the scene is drawn in two passes that share one depth buffer:
//   1. the solid things (house, terrain, buildings, sky) into the multisampled target;
//   2. everything on OVERLAY_LAYER — the light sprites and the glass — on top of the
//      resolved image, without multisampling but still depth-tested against pass 1.
// Soft Gaussian dabs gain nothing from MSAA themselves, and blending a million of them
// into a 4× half-float target is by far the most expensive thing in the frame. The
// price: where a ridge, a tower or a steel edge cuts in front of the lights, that cut
// is decided once per pixel instead of once per sample. On a high-density display the
// pixels are fine enough for that; at 1× it shows as slightly stepped silhouettes
// against the glow, so there everything stays in the one multisampled pass.
import * as THREE from 'three';
import { CONFIG } from './config.js';

export const OVERLAY_LAYER = 1;

const FS_VERT = /* glsl */ `
  varying vec2 vUv;
  void main() { vUv = position.xy * 0.5 + 0.5; gl_Position = vec4(position.xy, 0.0, 1.0); }`;

// 13-tap downsample (Jimenez, CoD:AW). The first pass uses a Karis average so
// single bright points don't make the bloom flicker.
const DOWN_FRAG = /* glsl */ `
  uniform sampler2D uSrc;
  uniform vec2 uTexel;
  uniform float uKaris;
  varying vec2 vUv;
  vec3 s(vec2 o) { vec3 c = texture2D(uSrc, vUv + o * uTexel).rgb; return any(isnan(c)) || any(isinf(c)) ? vec3(0.0) : min(c, vec3(6.0e4)); }
  float kw(vec3 c) { return 1.0 / (1.0 + dot(c, vec3(0.2126, 0.7152, 0.0722))); }
  void main() {
    vec3 a = s(vec2(-2, 2)), b = s(vec2(0, 2)), c = s(vec2(2, 2));
    vec3 d = s(vec2(-2, 0)), e = s(vec2(0, 0)), f = s(vec2(2, 0));
    vec3 g = s(vec2(-2, -2)), h = s(vec2(0, -2)), i = s(vec2(2, -2));
    vec3 j = s(vec2(-1, 1)), k = s(vec2(1, 1)), l = s(vec2(-1, -1)), m = s(vec2(1, -1));
    vec3 g0 = (j + k + l + m) * 0.25, g1 = (a + b + d + e) * 0.25, g2 = (b + c + e + f) * 0.25, g3 = (d + e + g + h) * 0.25, g4 = (e + f + h + i) * 0.25;
    if (uKaris > 0.5) {
      float w0 = kw(g0), w1 = kw(g1), w2 = kw(g2), w3 = kw(g3), w4 = kw(g4);
      gl_FragColor = vec4((g0 * w0 * 0.5 + (g1 * w1 + g2 * w2 + g3 * w3 + g4 * w4) * 0.125) / (w0 * 0.5 + (w1 + w2 + w3 + w4) * 0.125), 1.0);
    } else {
      gl_FragColor = vec4(g0 * 0.5 + (g1 + g2 + g3 + g4) * 0.125, 1.0);
    }
  }`;

// 3×3 tent upsample, added onto the next-larger mip.
const UP_FRAG = /* glsl */ `
  uniform sampler2D uSrc, uBase;
  uniform vec2 uTexel;
  uniform float uWeight;
  varying vec2 vUv;
  void main() {
    vec3 c = texture2D(uSrc, vUv + vec2(-1, 1) * uTexel).rgb + texture2D(uSrc, vUv + vec2(1, 1) * uTexel).rgb
           + texture2D(uSrc, vUv + vec2(-1, -1) * uTexel).rgb + texture2D(uSrc, vUv + vec2(1, -1) * uTexel).rgb
           + 2.0 * (texture2D(uSrc, vUv + vec2(0, 1) * uTexel).rgb + texture2D(uSrc, vUv + vec2(0, -1) * uTexel).rgb
                  + texture2D(uSrc, vUv + vec2(-1, 0) * uTexel).rgb + texture2D(uSrc, vUv + vec2(1, 0) * uTexel).rgb)
           + 4.0 * texture2D(uSrc, vUv).rgb;
    gl_FragColor = vec4(texture2D(uBase, vUv).rgb + c / 16.0 * uWeight, 1.0);
  }`;

const COPY_FRAG = /* glsl */ `
  uniform sampler2D uSrc;
  varying vec2 vUv;
  void main() { gl_FragColor = texture2D(uSrc, vUv); }`;

const COMPOSITE_FRAG = /* glsl */ `
  uniform sampler2D uScene, uBloom;
  uniform float uBloomStrength, uExposure, uVignette, uGrain, uTime, uFade, uHasBloom;
  uniform vec3 uWarmth;
  uniform vec2 uRes;
  varying vec2 vUv;

  // Filmic shoulder that keeps the darks linear (the night sky is designed in
  // these units) and rolls highlights off with a gentle desaturation to white.
  vec3 tonemap(vec3 x) {
    const float W = 7.0;
    vec3 c = x * (1.0 + x / (W * W)) / (1.0 + x);
    float l = dot(x, vec3(0.2126, 0.7152, 0.0722));
    float lt = l * (1.0 + l / (W * W)) / (1.0 + l);
    // hue-preserving blend: bright colored sources keep their hue a little longer
    vec3 hp = x * (lt / max(l, 1e-5));
    float mx = max(max(hp.r, hp.g), hp.b);
    if (mx > 1.0) hp = mix(hp / mx, vec3(1.0), (mx - 1.0) / mx * 0.7); // overexposed channels bleed toward white
    vec3 m = mix(hp, c, smoothstep(0.5, 8.0, l));
    // gentle toe for depth in the darks
    return m * m / (m + 0.0015);
  }
  vec3 toSRGB(vec3 c) {
    c = clamp(c, 0.0, 1.0);
    return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
  }
  float hash(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }

  void main() {
    vec3 hdr = texture2D(uScene, vUv).rgb;
    if (uHasBloom > 0.5) hdr += texture2D(uBloom, vUv).rgb * uBloomStrength;
    hdr *= uExposure * uWarmth;
    vec3 col = tonemap(hdr);
    // vignette (elliptical, soft)
    vec2 q = (vUv - 0.5) * vec2(uRes.x / uRes.y, 1.0);
    col *= 1.0 - uVignette * smoothstep(0.35, 1.25, dot(q, q) * 1.6);
    col *= uFade;
    vec3 s = toSRGB(col);
    // film grain (luminance-weighted, finer in the darks) + triangular dither against banding
    vec2 px = gl_FragCoord.xy;
    float t = fract(uTime * 0.37) * 100.0;
    float gr = hash(px + t) + hash(px * 1.37 + t + 11.0) - 1.0;
    s += gr * uGrain * (0.35 + 0.65 * sqrt(max(s.g, 0.0))) * 0.5;
    float dith = hash(px + 0.31 * t) + hash(px.yx * 0.917 + t) - 1.0;
    s += dith / 255.0;
    gl_FragColor = vec4(s, 1.0);
  }`;

export class Post {
  constructor(renderer, { msaa = 4, bloom = true, split = true } = {}) {
    this.renderer = renderer;
    this.useBloom = bloom;
    this.scene = new THREE.Scene();
    this.cam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute([-1, -1, 0, 3, -1, 0, -1, 3, 0], 3));
    this.quad = new THREE.Mesh(geo, null);
    this.quad.frustumCulled = false;
    this.scene.add(this.quad);
    const rtOpts = { type: THREE.HalfFloatType, format: THREE.RGBAFormat, depthBuffer: false, minFilter: THREE.LinearFilter, magFilter: THREE.LinearFilter };
    split = split && msaa > 0; // without MSAA there is nothing to gain: one pass, one target
    this.split = split;
    // pass 1 (or the only one): multisampled. When split, its depth is resolved too…
    this.depth = split ? new THREE.DepthTexture(4, 4, THREE.UnsignedIntType) : null;
    this.hdr = new THREE.WebGLRenderTarget(4, 4, { ...rtOpts, depthBuffer: true, depthTexture: this.depth, samples: msaa });
    this.hdr.resolveDepthBuffer = split;
    // …and pass 2 draws the overlay, single-sampled, on a copy of the resolved image with that depth
    this.lit = split ? new THREE.WebGLRenderTarget(4, 4, { ...rtOpts, depthBuffer: true, depthTexture: this.depth }) : this.hdr;
    this.backdrop = new THREE.Mesh(geo, new THREE.ShaderMaterial({
      uniforms: { uSrc: { value: this.hdr.texture } }, vertexShader: FS_VERT, fragmentShader: COPY_FRAG, depthTest: false, depthWrite: false,
    }));
    this.backdrop.frustumCulled = false;
    this.backdrop.renderOrder = -1000;
    this.backdrop.layers.set(OVERLAY_LAYER);
    this.backdrop.visible = this.lit !== this.hdr;
    this.mips = [];
    this.ups = [];
    for (let i = 0; i < 7; i++) { this.mips.push(new THREE.WebGLRenderTarget(4, 4, rtOpts)); this.ups.push(new THREE.WebGLRenderTarget(4, 4, rtOpts)); }
    const P = CONFIG.post;
    this.down = new THREE.ShaderMaterial({ uniforms: { uSrc: { value: null }, uTexel: { value: new THREE.Vector2() }, uKaris: { value: 0 } }, vertexShader: FS_VERT, fragmentShader: DOWN_FRAG, depthTest: false, depthWrite: false });
    this.up = new THREE.ShaderMaterial({ uniforms: { uSrc: { value: null }, uBase: { value: null }, uTexel: { value: new THREE.Vector2() }, uWeight: { value: 1 } }, vertexShader: FS_VERT, fragmentShader: UP_FRAG, depthTest: false, depthWrite: false });
    this.composite = new THREE.ShaderMaterial({
      uniforms: {
        uScene: { value: this.lit.texture }, uBloom: { value: null },
        uBloomStrength: { value: P.bloomStrength }, uExposure: { value: P.exposure },
        uWarmth: { value: new THREE.Vector3(...P.warmth) }, uVignette: { value: P.vignette }, uGrain: { value: P.grain },
        uTime: { value: 0 }, uFade: { value: 0 }, uRes: { value: new THREE.Vector2(1, 1) }, uHasBloom: { value: bloom ? 1 : 0 },
      },
      vertexShader: FS_VERT, fragmentShader: COMPOSITE_FRAG, depthTest: false, depthWrite: false,
    });
  }

  setSize(w, h) {
    this.hdr.setSize(w, h);
    if (this.lit !== this.hdr) this.lit.setSize(w, h);
    let mw = w, mh = h;
    for (let i = 0; i < this.mips.length; i++) {
      mw = Math.max(1, Math.ceil(mw / 2)); mh = Math.max(1, Math.ceil(mh / 2));
      this.mips[i].setSize(mw, mh); this.ups[i].setSize(mw, mh);
    }
    this.composite.uniforms.uRes.value.set(w, h);
  }

  // Draws the scene into this.lit. The scene must contain this.backdrop.
  renderScene(scene, camera) {
    const r = this.renderer;
    r.setRenderTarget(this.hdr);
    r.clear(true, true, false);
    if (this.lit === this.hdr) {
      camera.layers.enableAll();
      r.render(scene, camera);
      return;
    }
    camera.layers.set(0);
    r.render(scene, camera);
    camera.layers.set(OVERLAY_LAYER);
    r.setRenderTarget(this.lit);
    r.clear(true, false, false); // color only (the backdrop repaints it); the depth is pass 1's
    r.render(scene, camera);
  }

  pass(mat, target) {
    this.quad.material = mat;
    this.renderer.setRenderTarget(target);
    this.renderer.render(this.scene, this.cam);
  }

  render(time, fade) {
    const r = this.renderer;
    if (this.useBloom) {
      // downsample chain
      let src = this.lit;
      for (let i = 0; i < this.mips.length; i++) {
        this.down.uniforms.uSrc.value = src.texture;
        this.down.uniforms.uTexel.value.set(1 / src.width, 1 / src.height);
        this.down.uniforms.uKaris.value = i === 0 ? 1 : 0;
        this.pass(this.down, this.mips[i]);
        src = this.mips[i];
      }
      // upsample: ups[i] = mips[i] + w · tent(ups[i+1]); wide mips weighted by bloomRadius
      const radius = CONFIG.post.bloomRadius;
      let prev = this.mips[this.mips.length - 1];
      for (let i = this.mips.length - 2; i >= 0; i--) {
        this.up.uniforms.uSrc.value = prev.texture;
        this.up.uniforms.uBase.value = this.mips[i].texture;
        this.up.uniforms.uTexel.value.set(1 / prev.width, 1 / prev.height);
        this.up.uniforms.uWeight.value = radius;
        this.pass(this.up, this.ups[i]);
        prev = this.ups[i];
      }
      this.composite.uniforms.uBloom.value = this.ups[0].texture;
    }
    this.composite.uniforms.uTime.value = time;
    this.composite.uniforms.uFade.value = fade;
    this.pass(this.composite, null);
    r.setRenderTarget(null);
  }

  dispose() {
    this.hdr.dispose(); this.lit.dispose(); this.depth?.dispose(); this.mips.forEach((m) => m.dispose()); this.ups.forEach((m) => m.dispose());
    for (const m of [this.down, this.up, this.composite, this.backdrop.material]) m.dispose();
  }
}
