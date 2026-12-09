// Metal Shading Language sources, compiled at launch (no resource bundle, no build step).
// A port of the GLSL in src/glsl.js and the per-object shaders of the web version.
//
// Conventions: scene frame x = east, y = up, z = −north. Depth is reversed (1 near, 0 far).
// All per-frame and art-direction values live in one `Globals` buffer made only of
// float4x4 / float4 / uint4 members, so its layout is the same in Swift and MSL; the
// tests check every member's offset against the pipeline reflection.

enum ShaderSource {
    static let common = #"""
#include <metal_stdlib>
using namespace metal;

struct Globals {
    float4x4 viewProj;        // world → clip
    float4x4 view;            // world → eye
    float4x4 proj;            // eye → clip
    float4x4 houseViewProj;   // house-local → clip (own near/far, depth squeezed in front of the world's)
    float4x4 houseModel;      // house-local → world
    float4 camPos;            // xyz; w = earth curvature coefficient
    float4 camRight;          // xyz; w = tan(fov/2) · aspect
    float4 camUp;             // xyz; w = tan(fov/2)
    float4 camFwd;            // xyz; w = dip of the apparent horizon (rad)
    float4 eyeLocal;          // the eye in house-local coordinates
    float4 sunDir;            // xyz; w = sun elevation (deg)
    float4 moonDir;           // xyz; w = height of the earth's shadow (rad)
    float4 zenith;
    float4 horizon;
    float4 sunGlow;
    float4 belt;
    float4 shadow;
    float4 pollution;
    float4 teal;
    float4 ext;               // xyz = 1 / extinction length; w = haze length (m)
    float4 clock;             // time (s), clock remainder (s), lights visibility, limiting magnitude
    float4 screen;            // buffer width, height (px), focal length (px per radian), pixel ratio
    float4 sprite0;           // minSigma, maxSigma, farFalloff, nearExp
    float4 sprite1;           // nearKnee, twinkle amplitude, twinkle range, twinkle chroma
    float4 sprite2;           // twinkle coherent, shimmer (px), wave scale (m), quality gain
    float4 sprite3;           // wind x, wind y, cull radius (m), irregularity
    float4 sprite4;           // pairs, dab aspect, facade clearance (m), traffic on
    float4 ground0;           // ground glow rgb; w = ground albedo
    float4 ground1;           // density bounds: eMin, nMin, 1/width, 1/height
    float4 ground2;           // city haze, horizon feather, has density, 0
    float4 bld0;              // albedo, tone variation, facade lift, glow height
    float4 bld1;              // glow gain, rim (top light), lamp fill, roof fill
    float4 house0;            // G, CX, XL, yD
    float4 house1;            // yF, zFront, xSide, 0
    float4 sunDisk;           // rgb; w = earthshine
    float4 moonCol;           // rgb
    float4 warmup;            // a just-struck sodium lamp
    float4 sigG;
    float4 sigA;
    float4 sigR;
    float4 head;              // headlight rgb; w = gain
    float4 tail;              // taillight rgb; w = gain
    float4 traffic0;          // car sigma (m), jam, wave speed (m/s), 0
    float4 nearGrow;          // halo of close lights: start (m), exponent, max size factor, gain
    float4 pool;              // the road in the headlights: gain, radius (m), metres ahead of the car, range (m)
    float4 lmB0;              // light map levels: eMin, nMin, 1/width, 1/height (m)
    float4 lmB1;
    float4 lmB2;
    float4 lmScale;           // per level: stored value² × this = irradiance; w = facade height (m)
    float4 lmGain;            // ground, water, facade, roof
    float4 lmSports;          // floodlit turf
    float4 search;            // the helicopter's searchlight on the ground: x, z, radius (m), gain
    float4 searchCol;
    float4 police;            // the police car's light bar on the street: x, z, radius (m), gain
    float4 policeCol;
    float4 beamCol;           // rgb; w = width at the ground / width at the lamp
    uint4 iclock;             // x = whole clock blocks
    float4 pollAz[9];         // 36 azimuth bins of the light-pollution dome
    float4 kinds[17];         // per light kind: gain, sigma (m)
};

// ---- vertex layouts (see StahlCore/GPUTypes.swift) ----
struct LightVertex    { packed_float3 pos; uchar kind, weight, r1, r2; uchar cr, cg, cb, ca; };
struct TerrainVertex  { packed_float3 pos; };
struct BuildingVertex { packed_float3 pos; char nx, ny, nz, tone; float ground; };
struct HouseVertex    { packed_float3 pos; packed_float3 nrm; float mat; };
struct PathPoint      { packed_float4 p; };
struct CarVertex      { packed_float4 path; packed_float4 car; packed_float4 wave; uint stepFlow; uint stepWave; };
struct AircraftVertex { packed_float3 pos; packed_float3 col; float sig; };
struct StarVertex     { packed_float3 dir; float mag; float rnd; };
struct BeamVertex     { packed_float3 pos; packed_float2 uv; };

// smoothstep with the edges in either order (GLSL leaves edge0 > edge1 undefined; the web version relies on it)
static inline float sstep(float e0, float e1, float x) {
    float t = saturate((x - e0) / (e1 - e0));
    return t * t * (3.0 - 2.0 * t);
}

// The earth falls away from the tangent plane: y drops by d²/(2R(1−k)).
static inline float3 earthCurve(constant Globals& g, float3 p) {
    float2 d = p.xz - g.camPos.xz;
    p.y -= dot(d, d) * g.camPos.w;
    return p;
}

// ---- noise ----
static inline float hash11(float p) { p = fract(p * 0.1031); p *= p + 33.33; p *= p + p; return fract(p); }
static inline float hash21(float2 p) { float3 p3 = fract(float3(p.x, p.y, p.x) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
static inline float hash31(float3 p3) { p3 = fract(p3 * 0.1031); p3 += dot(p3, p3.zyx + 31.32); return fract((p3.x + p3.y) * p3.z); }
static float vnoise2(float2 p) {
    float2 i = floor(p), f = fract(p); float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i + float2(1, 0)), u.x), mix(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), u.x), u.y);
}
static float vnoise3(float3 p) {
    float3 i = floor(p), f = fract(p); float3 u = f * f * (3.0 - 2.0 * f);
    float a = mix(mix(hash31(i), hash31(i + float3(1, 0, 0)), u.x), mix(hash31(i + float3(0, 1, 0)), hash31(i + float3(1, 1, 0)), u.x), u.y);
    float b = mix(mix(hash31(i + float3(0, 0, 1)), hash31(i + float3(1, 0, 1)), u.x), mix(hash31(i + float3(0, 1, 1)), hash31(i + float3(1, 1, 1)), u.x), u.y);
    return mix(a, b, u.z);
}

// ---- sky model ----
static inline float bearingOf(float3 dir) { return atan2(dir.x, -dir.z); } // 0 = north, clockwise
static float pollutionAz(constant Globals& g, float3 dir) {
    float f = fract(bearingOf(dir) / 6.2831853) * 36.0;
    int i = min(int(f), 35);
    int j = (i + 1) % 36;
    return mix(g.pollAz[i >> 2][i & 3], g.pollAz[j >> 2][j & 3], fract(f));
}
// Display-referred dusk sky. Altitude is measured from the apparent (dipped) horizon.
static float3 skyColor(constant Globals& g, float3 dir) {
    float dip = g.camFwd.w, shadowH = g.moonDir.w;
    float a = max(asin(clamp(dir.y, -1.0, 1.0)) + dip, 0.0);
    float2 sd = normalize(g.sunDir.xz + float2(1e-5, 0.0));
    float2 vd = normalize(dir.xz + float2(1e-5, 0.0));
    float sunSide = saturate(0.5 + 0.5 * dot(sd, vd));
    float anti = pow(1.0 - sunSide, 1.6);

    float3 col = mix(g.horizon.rgb, g.zenith.rgb, pow(saturate(a / 1.5708), 0.42));
    // Earth's shadow rising in the east, the pink Belt of Venus resting on it.
    float sh = 1.0 - smoothstep(shadowH - 0.035, shadowH + 0.035, a);
    col = mix(col, g.shadow.rgb, sh * anti * 0.85);
    float bq = (a - shadowH - 0.075) / 0.075;
    float belt = exp(-bq * bq);
    col += g.belt.rgb * belt * anti;
    // Twilight glow over the sunset: a tight hot band and a broad pink-orange dome.
    float s4 = sunSide * sunSide; s4 *= s4;
    float s8 = s4 * s4;
    col += g.sunGlow.rgb * (0.75 * s8 * s8 + 0.25 * s4) * exp(-a / 0.075);
    col += g.sunGlow.rgb * float3(0.95, 0.70, 0.88) * 0.30 * s4 * exp(-a / 0.30);
    float tq = (a - 0.2) / 0.11;
    col += g.teal.rgb * (length(g.sunGlow.rgb) * 1.6) * s4 * exp(-tq * tq);
    // Light pollution: a low dirty-orange dome, strongest over the densest city.
    float pa = pollutionAz(g, dir);
    col += g.pollution.rgb * pa * (1.6 * exp(-a / 0.010) + 0.55 * exp(-a / 0.022) + 0.04 * exp(-a / 0.1));
    return col;
}
// The color of the air between us and a distant surface.
// Below the horizon the air is lit less directly than the sky above it: a cooler,
// mauve-blue version of the horizon sky (warm only toward the sunset and the city glow).
static float3 hazeColor(constant Globals& g, float3 dir) {
    float3 h = normalize(float3(dir.x, 0.0, dir.z));
    h.y = 0.01 - g.camFwd.w;
    float3 sky = skyColor(g, normalize(h));
    float3 cool = g.shadow.rgb * 1.15 + g.horizon.rgb * 0.35 + g.pollution.rgb * pollutionAz(g, dir) * 0.5;
    return mix(sky, cool, 0.5) * 0.9;
}
// The terrain's and the buildings' shared aerial perspective.
static float3 aerial(constant Globals& g, float3 col, float3 dir, float d, float worldY, float dens) {
    float f = 1.0 - exp(-d / g.ext.w);
    // layered: near haze is thin and cool, far haze pale and luminous, so successive ridges step back in value
    float3 hz = hazeColor(g, dir);
    col = mix(col, mix(hz * float3(0.30, 0.33, 0.42), hz * 1.18, smoothstep(1500.0, 25000.0, d)), f);
    // the low haze over the basin glows with the light of the city beneath it
    // (it is a low layer: terrain rising out of it — Palos Verdes, the mountains — stays dark)
    float far = 1.0 - exp(-d / 26000.0);
    float low = 1.0 - smoothstep(120.0, 450.0, worldY);
    col += g.pollution.rgb * g.ground2.x * far * far * (0.35 * pollutionAz(g, dir) + dens) * low;
    return col;
}

// ---- lights (static lights, cars, aircraft) ----
static inline float3 extinction(constant Globals& g, float d) { return exp(-d * g.ext.xyz); }

// Scintillation from warm air rising off the basin: per-light incommensurate
// sines whose amplitude grows with range and is modulated by a slowly drifting
// turbulence field, so neighborhoods breathe in gentle waves.
static float3 twinkle(constant Globals& g, float3 wp, float d, float r1, float r2, float r3) {
    float time = g.clock.x;
    float twAmp = g.sprite1.y, twRange = g.sprite1.z, twChroma = g.sprite1.w, twCoherent = g.sprite2.x, waveScale = g.sprite2.z;
    float2 wind = g.sprite3.xy;
    float2 cell = wp.xz / waveScale + wind * time * 0.001;
    float turb = vnoise3(float3(cell, time * 0.045));
    float waves = 0.25 + 1.5 * turb * turb;
    float A = twAmp * (1.0 - exp(-max(d - 500.0, 0.0) / twRange)) * waves;
    float t = time * 6.2831853;
    float s = 0.5 * sin(t * (1.5 + 2.6 * r1) + r2 * 40.0)
            + 0.3 * sin(t * (3.3 + 3.9 * r2) + r3 * 40.0)
            + 0.2 * sin(t * (6.1 + 2.9 * r3) + r1 * 40.0);
    // plus a spatially coherent part: patches of a few hundred meters brighten and dim
    // together, which survives the averaging of many far lights per pixel
    float coh = clamp((vnoise3(float3(wp.xz / 800.0 + wind * time * 0.02, time * 1.6)) - 0.5) * 3.2, -1.0, 1.0);
    float Ac = twCoherent * (1.0 - exp(-max(d - 1500.0, 0.0) / (twRange * 1.6))) * waves;
    float m = max(1.0 + A * s + Ac * coh, 0.0);
    float c = twChroma * A * smoothstep(9000.0, 30000.0, d);
    return m * float3(1.0 + c * sin(t * (2.3 + r2) + r1 * 9.0), 1.0, 1.0 + c * sin(t * (2.9 + r3) + r2 * 9.0));
}

// A point sprite has a single depth, so on a grazing view of the ground its lower
// half would sink into the terrain. Slide the vertex toward the eye along the view
// ray (screen position unchanged) by roughly the depth range the sprite spans.
static inline float4 pullForward(constant Globals& g, float4 mv, float sigmaPx, float d, float heightBelowEye) {
    float delta = 3.2 * sigmaPx / g.screen.z;                 // angular half-height of the sprite
    float k = clamp(delta * d / max(heightBelowEye, 25.0), 0.0, 0.1); // capped: limits leaks past ridge crests
    return float4(mv.xyz * (1.0 - k), 1.0);
}

// Gaussian sprite sizing. Far (unresolved) lights are drawn at the minimum size and
// dimmed by the area ratio, so the distance merges into a luminous haze. Near lights
// are capped at a small dab: nearness becomes brightness instead of size, compressed
// by a soft knee so the foreground never blows out. Writes the peak-intensity factor.
static inline float spriteSigma(constant Globals& g, float sigmaWorld, float d, thread float& energy) {
    float minSigma = g.sprite0.x, maxSigma = g.sprite0.y;
    float sTrue = sigmaWorld * g.screen.z / max(d, 1.0);
    float s = clamp(sTrue, minSigma, maxSigma);
    if (sTrue < minSigma) {
        energy = pow(sTrue / minSigma, g.sprite0.z);
    } else {
        float b = pow(sTrue / s, g.sprite0.w) - 1.0;   // 0 until the size cap is reached
        energy = 1.0 + b / (1.0 + b / g.sprite1.x);
    }
    return s;
}

// Really close lights get a second sprite, drawn only for the few thousand lamps on the
// hillside under the house: a wide soft glow around the dab, which grows toward the lamp's
// true size as it comes nearer. Keeping it out of the main pass keeps that pass — a
// million sprites — exactly as cheap as it was.
static inline float haloSigma(constant Globals& g, float sigmaWorld, float d, float grow, thread float& energy) {
    float maxSigma = g.sprite0.y;
    float sTrue = sigmaWorld * g.screen.z / max(d, 1.0);
    float cap = maxSigma * (1.0 + grow * (min(pow(max(g.nearGrow.x / max(d, 1.0), 1.0), g.nearGrow.y), g.nearGrow.z) - 1.0));
    float s = clamp(sTrue, maxSigma, cap);
    float b = max(sTrue / s - 1.0, 0.0);
    energy = g.nearGrow.w * (1.0 + b / (1.0 + b / g.sprite1.x)) * smoothstep(1.0, 1.6, s / maxSigma);
    return s;
}

// ---- the lamps' light on the ground (StahlCore/LightMap.swift) ----
// lightMap(xz).rgb is the irradiance of the street lamps at a point of the ground, .a that
// of the stadium floodlights; lampsOn / sportsOn repeat the switch-on choreography of the
// lights, so a neighbourhood's pavement lights up with its lamps.
struct LightMapTextures { texture2d<float> lm0; texture2d<float> lm1; texture2d<float> lm2; sampler smp; };

static inline float lmWeight(float4 b, float2 en) {
    float2 uv = (en - b.xy) * b.zw;
    float2 edge = min(uv, 1.0 - uv);
    return saturate(min(edge.x, edge.y) * 14.0); // a level hands over to the next across its outer 7 %
}
static inline float4 lmTap(texture2d<float> t, sampler smp, float4 b, float s, float2 en, float2 dx, float2 dy) {
    float4 c = t.sample(smp, (en - b.xy) * b.zw, gradient2d(dx * b.zw, dy * b.zw));
    return c * c * s;
}
// (one lookup wherever a single level covers the point — nearly everywhere; the gradients
// are taken up front because the lookups sit in branches)
static float4 lightMap(constant Globals& g, LightMapTextures lm, float2 xz) {
    float2 en = float2(xz.x, -xz.y);
    float2 dx = dfdx(en), dy = dfdy(en);
    float w0 = lmWeight(g.lmB0, en);
    if (w0 >= 1.0) return lmTap(lm.lm0, lm.smp, g.lmB0, g.lmScale.x, en, dx, dy);
    if (w0 > 0.0) return mix(lmTap(lm.lm1, lm.smp, g.lmB1, g.lmScale.y, en, dx, dy), lmTap(lm.lm0, lm.smp, g.lmB0, g.lmScale.x, en, dx, dy), w0);
    float w1 = lmWeight(g.lmB1, en);
    if (w1 >= 1.0) return lmTap(lm.lm1, lm.smp, g.lmB1, g.lmScale.y, en, dx, dy);
    float4 far = lmTap(lm.lm2, lm.smp, g.lmB2, g.lmScale.z, en, dx, dy) * lmWeight(g.lmB2, en);
    if (w1 > 0.0) return mix(far, lmTap(lm.lm1, lm.smp, g.lmB1, g.lmScale.y, en, dx, dy), w1);
    return far;
}
// (the noise is only looked up while the lamps are coming on, between sun −0° and −5°)
static inline float lampsOn(constant Globals& g, float2 xz) {
    float sunEl = g.sunDir.w;
    if (sunEl < -4.85) return 1.0;
    if (sunEl > 0.35) return 0.0;
    float patchN = vnoise2(xz / 2600.0 + 17.0) * 0.7 + vnoise2(xz / 700.0) * 0.3;
    float thr = mix(-0.3, -4.2, saturate(0.78 * patchN + 0.11));
    float on = 1.0 - smoothstep(thr - 0.6, thr, sunEl);
    return on * on;
}
static inline float sportsOn(constant Globals& g, float2 xz) {
    float sunEl = g.sunDir.w;
    float field = hash21(floor(xz / 450.0));
    float end = mix(-11.0, -17.5, fract(field * 7.7));
    float on = (1.0 - smoothstep(mix(-1.5, -3.5, field) - 0.2, mix(-1.5, -3.5, field), sunEl)) * smoothstep(end - 0.3, end, sunEl);
    return field < 0.3 ? 0.0 : on * on;
}
// the searchlight's patch: a bright core with a soft skirt
static inline float3 searchLight(constant Globals& g, float2 xz) {
    if (g.search.w <= 0.0) return float3(0.0);
    float2 q = (xz - g.search.xy) / g.search.z;
    float r2 = dot(q, q);
    return g.searchCol.rgb * g.search.w * (exp(-1.4 * r2 * r2) + 0.12 * exp(-0.35 * r2));
}
// The police car's light bar on the street: a low lamp, brightest beside the car, reaching
// far. A wall catches it only if it faces the car, and mostly on its lower floors; a roof
// (no xz in its normal) not at all.
static inline float3 policeLight(constant Globals& g, float2 xz) {
    if (g.police.w <= 0.0) return float3(0.0);
    float2 q = (xz - g.police.xy) / g.police.z;
    float f = 1.0 / (1.0 + dot(q, q));
    return g.policeCol.rgb * g.police.w * f * f;
}
static inline float3 policeWall(constant Globals& g, float2 xz, float2 nxz, float h) {
    if (g.police.w <= 0.0) return float3(0.0);
    float2 to = g.police.xy - xz;
    float facing = max(dot(nxz, to) / (length(to) + 1.0), 0.0);
    return policeLight(g, xz) * facing * exp(-h / 9.0) * 1.6;
}
// the lamp light arriving at a point of the ground, in scene-linear units before albedo
static float3 lampLight(constant Globals& g, LightMapTextures lm, float2 xz) {
    if (g.sunDir.w > 0.35 || g.lmScale.z <= 0.0) return float3(0.0); // daylight, or no map
    float4 v = lightMap(g, lm, xz);
    float3 c = v.rgb * lampsOn(g, xz);
    if (v.a > 0.0) c += g.lmSports.rgb * v.a * sportsOn(g, xz);
    return c;
}

struct SpriteOut {
    float4 position [[position]];
    float pointSize [[point_size]];
    float3 color [[user(color)]];
    float sigma [[user(sigma), flat]];
    float size [[user(size), flat]];
    float4 shape [[user(shape), flat]];  // cos, sin, aspect, pair offset (in σ; 0 = single dab)
};
struct SpriteIn {
    float3 color [[user(color)]];
    float sigma [[user(sigma), flat]];
    float size [[user(size), flat]];
    float4 shape [[user(shape), flat]];
};

static inline SpriteOut spriteCulled() {
    SpriteOut o;
    o.position = float4(2.0, 2.0, 2.0, 1.0); o.pointSize = 1.0;
    o.color = float3(0.0); o.sigma = 1.0; o.size = 1.0; o.shape = float4(1.0, 0.0, 1.0, 0.0);
    return o;
}

// Gaussian dab, shared by every light.
fragment float4 sprite_frag(SpriteIn in [[stage_in]], float2 pc [[point_coord]]) {
    float2 p = (pc - 0.5) * in.size;
    p = float2x2(float2(in.shape.x, -in.shape.y), float2(in.shape.y, in.shape.x)) * p;   // rotated, slightly elongated dab
    p.x *= in.shape.z;
    float is2 = 1.0 / (in.sigma * in.sigma);
    float gs;
    if (in.shape.w > 0.0) {                                       // a tight pair (two-headed pole, a porch and a window)
        float2 o = float2(in.shape.w * in.sigma, 0.0);
        float2 a = p - o, b = p + o;
        gs = 0.62 * (exp(-0.5 * dot(a, a) * is2) + 0.8 * exp(-0.5 * dot(b, b) * is2));
    } else {
        gs = exp(-0.5 * dot(p, p) * is2);
    }
    // zero at the sprite edge. Clamped, not discarded: adding black is the same picture.
    gs = max(gs - 0.011, 0.0);
    return float4(in.color * gs, 1.0);
}

// A full-screen triangle from the vertex id.
struct FullscreenOut { float4 position [[position]]; float2 ndc; float2 uv; };
static inline FullscreenOut fullscreen(uint vid, float z) {
    FullscreenOut o;
    float2 p = float2(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0);
    o.position = float4(p, z, 1.0);
    o.ndc = p;
    o.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
    return o;
}
"""#
}
