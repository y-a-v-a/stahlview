// Uniforms shared by every material (one object, referenced everywhere, so a
// single per-frame update reaches all shaders) and the GLSL chunks that read them.
import * as THREE from 'three';
import { CONFIG } from './config.js';

const v3 = () => new THREE.Vector3();
export const CLOCK_BLOCK = 64; // s

export const U = {
  uTime: { value: 0 },          // animation clock (s)
  // The same clock as whole blocks of CLOCK_BLOCK seconds plus the remainder, for things
  // that travel: a float32 holds an hour only to 0.24 ms, which is millimetres of jitter
  // per frame on a moving car. Phases accumulated over the whole blocks are kept in
  // exact integer arithmetic (see traffic.js).
  uClockBlock: { value: 0 }, uClockRem: { value: 0 },
  uSunEl: { value: 2 },         // sun elevation (deg)
  uSunDir: { value: v3() },
  uMoonDir: { value: v3() },
  uCamPos: { value: v3() },
  uCurv: { value: 1 / (2 * CONFIG.earth.radius * (1 - CONFIG.earth.refraction)) },
  uDip: { value: 0.008 },       // depression of the apparent horizon (rad)
  uZenith: { value: v3() }, uHorizon: { value: v3() }, uSunGlow: { value: v3() },
  uBelt: { value: v3() }, uShadow: { value: v3() }, uShadowH: { value: 0 },
  uPollution: { value: v3() }, uTeal: { value: v3() },
  uPollAz: { value: new Array(36).fill(0.5) },
  uHazeLen: { value: 12000 },
  uLightsVis: { value: 1 },
  uExt: { value: v3() },        // 1 / extinction length per channel
  uFocal: { value: 1000 },      // px per radian (drawing-buffer pixels)
  uDpr: { value: 1 },
  uRes: { value: new THREE.Vector2(1, 1) },
};

export const CURVE = /* glsl */ `
uniform vec3 uCamPos;
uniform float uCurv;
// The earth falls away from the tangent plane: y drops by d²/(2R(1−k)).
vec3 earthCurve(vec3 p) {
  vec2 d = p.xz - uCamPos.xz;
  p.y -= dot(d, d) * uCurv;
  return p;
}
`;

export const NOISE = /* glsl */ `
float hash11(float p) { p = fract(p * 0.1031); p *= p + 33.33; p *= p + p; return fract(p); }
float hash21(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
float hash31(vec3 p3) { p3 = fract(p3 * 0.1031); p3 += dot(p3, p3.zyx + 31.32); return fract((p3.x + p3.y) * p3.z); }
float vnoise2(vec2 p) {
  vec2 i = floor(p), f = fract(p); vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash21(i), hash21(i + vec2(1, 0)), u.x), mix(hash21(i + vec2(0, 1)), hash21(i + vec2(1, 1)), u.x), u.y);
}
float vnoise3(vec3 p) {
  vec3 i = floor(p), f = fract(p); vec3 u = f * f * (3.0 - 2.0 * f);
  float a = mix(mix(hash31(i), hash31(i + vec3(1, 0, 0)), u.x), mix(hash31(i + vec3(0, 1, 0)), hash31(i + vec3(1, 1, 0)), u.x), u.y);
  float b = mix(mix(hash31(i + vec3(0, 0, 1)), hash31(i + vec3(1, 0, 1)), u.x), mix(hash31(i + vec3(0, 1, 1)), hash31(i + vec3(1, 1, 1)), u.x), u.y);
  return mix(a, b, u.z);
}
`;

export const SKY = /* glsl */ `
uniform vec3 uSunDir, uMoonDir;
uniform float uSunEl, uDip, uShadowH;
uniform vec3 uZenith, uHorizon, uSunGlow, uBelt, uShadow, uPollution, uTeal;
uniform float uPollAz[36];

float bearingOf(vec3 dir) { return atan(dir.x, -dir.z); } // 0 = north, clockwise
float pollutionAz(vec3 dir) {
  float f = fract(bearingOf(dir) / 6.2831853) * 36.0;
  int i = int(f);
  return mix(uPollAz[i], uPollAz[(i + 1) % 36], fract(f));
}
// Display-referred dusk sky. Altitude is measured from the apparent (dipped) horizon.
vec3 skyColor(vec3 dir) {
  float a = max(asin(clamp(dir.y, -1.0, 1.0)) + uDip, 0.0);
  vec2 sd = normalize(uSunDir.xz + vec2(1e-5, 0.0));
  vec2 vd = normalize(dir.xz + vec2(1e-5, 0.0));
  float sunSide = clamp(0.5 + 0.5 * dot(sd, vd), 0.0, 1.0);
  float anti = pow(1.0 - sunSide, 1.6);

  vec3 col = mix(uHorizon, uZenith, pow(clamp(a / 1.5708, 0.0, 1.0), 0.42));
  // Earth's shadow rising in the east, the pink Belt of Venus resting on it.
  float sh = 1.0 - smoothstep(uShadowH - 0.035, uShadowH + 0.035, a);
  col = mix(col, uShadow, sh * anti * 0.85);
  float belt = exp(-pow((a - uShadowH - 0.075) / 0.075, 2.0));
  col += uBelt * belt * anti;
  // Twilight glow over the sunset: a tight hot band and a broad pink-orange dome.
  float s4 = sunSide * sunSide; s4 *= s4;
  float s8 = s4 * s4;
  col += uSunGlow * (0.75 * s8 * s8 + 0.25 * s4) * exp(-a / 0.075);
  col += uSunGlow * vec3(0.95, 0.70, 0.88) * 0.30 * s4 * exp(-a / 0.30);
  col += uTeal * (length(uSunGlow) * 1.6) * s4 * exp(-pow((a - 0.2) / 0.11, 2.0));
  // Light pollution: a low dirty-orange dome, strongest over the densest city.
  float pa = pollutionAz(dir);
  col += uPollution * pa * (1.6 * exp(-a / 0.010) + 0.55 * exp(-a / 0.022) + 0.04 * exp(-a / 0.1));
  return col;
}
// The color of the air between us and a distant surface.
// Below the horizon the air is lit less directly than the sky above it: a cooler,
// mauve-blue version of the horizon sky (warm only toward the sunset and the city glow).
vec3 hazeColor(vec3 dir) {
  vec3 h = normalize(vec3(dir.x, 0.0, dir.z));
  h.y = 0.01 - uDip;
  vec3 sky = skyColor(normalize(h));
  vec3 cool = uShadow * 1.15 + uHorizon * 0.35 + uPollution * pollutionAz(dir) * 0.5;
  return mix(sky, cool, 0.5) * 0.9;
}
`;

// Shared by the static lights, cars and aircraft.
export const LIGHT_COMMON = /* glsl */ `
uniform float uTime, uLightsVis, uFocal, uDpr;
uniform vec3 uExt;
uniform vec2 uRes;
uniform float uMinSigma, uMaxSigma, uFarFalloff, uNearExp, uNearKnee;
uniform vec4 uNearGrow; // halo of close lights: start (m), exponent, max size factor, gain
uniform float uTwAmp, uTwRange, uTwChroma, uShimmer, uWaveScale, uTwCoherent;
uniform vec2 uWind;

vec3 extinction(float d) { return exp(-d * uExt); }

// Scintillation from warm air rising off the basin: per-light incommensurate
// sines whose amplitude grows with range and is modulated by a slowly drifting
// turbulence field, so neighborhoods breathe in gentle waves.
vec3 twinkle(vec3 wp, float d, float r1, float r2, float r3, out float turb) {
  vec2 cell = wp.xz / uWaveScale + uWind * uTime * 0.001;
  turb = vnoise3(vec3(cell, uTime * 0.045));
  float waves = 0.25 + 1.5 * turb * turb;
  float A = uTwAmp * (1.0 - exp(-max(d - 500.0, 0.0) / uTwRange)) * waves;
  float t = uTime * 6.2831853;
  float s = 0.5 * sin(t * (1.5 + 2.6 * r1) + r2 * 40.0)
          + 0.3 * sin(t * (3.3 + 3.9 * r2) + r3 * 40.0)
          + 0.2 * sin(t * (6.1 + 2.9 * r3) + r1 * 40.0);
  // plus a spatially coherent part: patches of a few hundred meters brighten and dim
  // together, which survives the averaging of many far lights per pixel
  float coh = clamp((vnoise3(vec3(wp.xz / 800.0 + uWind * uTime * 0.02, uTime * 1.6)) - 0.5) * 3.2, -1.0, 1.0);
  float Ac = uTwCoherent * (1.0 - exp(-max(d - 1500.0, 0.0) / (uTwRange * 1.6))) * waves;
  float m = max(1.0 + A * s + Ac * coh, 0.0);
  float c = uTwChroma * A * smoothstep(9000.0, 30000.0, d);
  return m * vec3(1.0 + c * sin(t * (2.3 + r2) + r1 * 9.0), 1.0, 1.0 + c * sin(t * (2.9 + r3) + r2 * 9.0));
}

// A point sprite has a single depth, so on a grazing view of the ground its lower
// half would sink into the terrain. Slide the vertex toward the eye along the view
// ray (screen position unchanged) by roughly the depth range the sprite spans.
vec4 pullForward(vec4 mv, float sigmaPx, float d, float heightBelowEye) {
  float delta = 3.2 * sigmaPx / uFocal;                  // angular half-height of the sprite
  float k = clamp(delta * d / max(heightBelowEye, 25.0), 0.0, 0.1); // capped: limits leaks past ridge crests
  return vec4(mv.xyz * (1.0 - k), 1.0);
}

// Gaussian sprite sizing. Far (unresolved) lights are drawn at the minimum size and
// dimmed by the area ratio, so the distance merges into a luminous haze. Near lights
// are capped at a small dab: nearness becomes brightness instead of size, compressed
// by a soft knee so the foreground never blows out. Writes the peak-intensity factor.
float spriteSigma(float sigmaWorld, float d, out float energy) {
  float sTrue = sigmaWorld * uFocal / max(d, 1.0);
  float s = clamp(sTrue, uMinSigma, uMaxSigma);
  if (sTrue < uMinSigma) {
    energy = pow(sTrue / uMinSigma, uFarFalloff);
  } else {
    float b = pow(sTrue / s, uNearExp) - 1.0;   // 0 until the size cap is reached
    energy = 1.0 + b / (1.0 + b / uNearKnee);
  }
  return s;
}

// Really close lights get a second sprite, drawn only for the few thousand lamps on the
// hillside under the house (lights.js, traffic.js): a wide soft glow around the dab, which
// grows toward the lamp's true size as it comes nearer. Keeping it out of the main pass
// keeps that pass — a million sprites — exactly as cheap as it was.
float haloSigma(float sigmaWorld, float d, float grow, out float energy) {
  float sTrue = sigmaWorld * uFocal / max(d, 1.0);
  float cap = uMaxSigma * (1.0 + grow * (min(pow(max(uNearGrow.x / max(d, 1.0), 1.0), uNearGrow.y), uNearGrow.z) - 1.0));
  float s = clamp(sTrue, uMaxSigma, cap);
  float b = max(sTrue / s - 1.0, 0.0);
  energy = uNearGrow.w * (1.0 + b / (1.0 + b / uNearKnee)) * smoothstep(1.0, 1.6, s / uMaxSigma);
  return s;
}
`;

// Gaussian dab, shared fragment code. vSigma in px, vSize = point size in px.
export const SPRITE_FRAG = /* glsl */ `
varying vec3 vColor;
varying float vSigma, vSize;
varying vec4 vShape; // cos, sin, aspect, pair offset (in σ; 0 = single dab)
void main() {
  vec2 p = (gl_PointCoord - 0.5) * vSize;
  p = mat2(vShape.x, -vShape.y, vShape.y, vShape.x) * p;   // rotated, slightly elongated dab
  p.x *= vShape.z;
  float is2 = 1.0 / (vSigma * vSigma);
  float g;
  if (vShape.w > 0.0) {                                       // a tight pair (two-headed pole, a porch and a window)
    vec2 o = vec2(vShape.w * vSigma, 0.0);
    vec2 a = p - o, b = p + o;
    g = 0.62 * (exp(-0.5 * dot(a, a) * is2) + 0.8 * exp(-0.5 * dot(b, b) * is2));
  } else {
    g = exp(-0.5 * dot(p, p) * is2);
  }
  // zero at the sprite edge. Clamped, not discarded: adding black is the same picture,
  // and a discard makes every sprite fragment far more expensive in a multisampled target.
  g = max(g - 0.011, 0.0);
  gl_FragColor = vec4(vColor * g, 1.0);
}
`;

let _lu = null;
// One shared set (the sizes are rescaled with devicePixelRatio in main.js).
export function lightCommonUniforms() {
  const c = CONFIG;
  return _lu || (_lu = {
    uMinSigma: { value: c.lights.minSigmaPx },
    uMaxSigma: { value: c.lights.maxSigmaPx },
    uFarFalloff: { value: c.lights.farFalloff },
    uNearExp: { value: c.lights.nearExp },
    uNearKnee: { value: c.lights.nearKnee },
    uNearGrow: { value: new THREE.Vector4(c.lights.nearGrowStart, c.lights.nearGrowExp, c.lights.nearGrowMax, c.lights.nearHalo) },
    uTwAmp: { value: c.twinkle.amplitude },
    uTwRange: { value: c.twinkle.range },
    uTwChroma: { value: c.twinkle.chroma },
    uTwCoherent: { value: c.twinkle.coherent },
    uShimmer: { value: c.twinkle.shimmerPx },
    uWaveScale: { value: c.twinkle.waveScale },
    uWind: { value: new THREE.Vector2(...c.twinkle.wind) },
  });
}

export function srgbHexToLinear(hex) {
  const c = new THREE.Color(hex); // three converts sRGB hex to linear working space
  return [c.r, c.g, c.b];
}
