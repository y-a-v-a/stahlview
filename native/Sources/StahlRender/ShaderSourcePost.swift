// HDR → multi-mip bloom → filmic tone map, vignette, grain, dither. A port of src/post.js.

extension ShaderSource {
    static let post = #"""
struct PostParams {
    float4 a;   // down: texel.xy, karis, 0      up: texel.xy, weight, 0
                // composite: bloomStrength, exposure, vignette, grain
    float4 b;   // composite: time, fade, hasBloom, 0
    float4 c;   // composite: warmth rgb
    float4 d;   // composite: output width, height (px)
};

vertex FullscreenOut post_vert(uint vid [[vertex_id]]) { return fullscreen(vid, 0.0); }

// 13-tap downsample (Jimenez, CoD:AW). The first pass uses a Karis average so
// single bright points don't make the bloom flicker.
static inline float3 tapClean(texture2d<float> src, sampler smp, float2 uv) {
    float3 c = src.sample(smp, uv).rgb;
    return (any(isnan(c)) || any(isinf(c))) ? float3(0.0) : min(c, float3(6.0e4));
}
static inline float karisWeight(float3 c) { return 1.0 / (1.0 + dot(c, float3(0.2126, 0.7152, 0.0722))); }

fragment float4 down_frag(FullscreenOut in [[stage_in]], constant PostParams& p [[buffer(0)]],
                          texture2d<float> src [[texture(0)]], sampler smp [[sampler(0)]]) {
    float2 t = p.a.xy, uv = in.uv;
    float3 a = tapClean(src, smp, uv + float2(-2, 2) * t), b = tapClean(src, smp, uv + float2(0, 2) * t), c = tapClean(src, smp, uv + float2(2, 2) * t);
    float3 d = tapClean(src, smp, uv + float2(-2, 0) * t), e = tapClean(src, smp, uv), f = tapClean(src, smp, uv + float2(2, 0) * t);
    float3 g = tapClean(src, smp, uv + float2(-2, -2) * t), h = tapClean(src, smp, uv + float2(0, -2) * t), i = tapClean(src, smp, uv + float2(2, -2) * t);
    float3 j = tapClean(src, smp, uv + float2(-1, 1) * t), k = tapClean(src, smp, uv + float2(1, 1) * t);
    float3 l = tapClean(src, smp, uv + float2(-1, -1) * t), m = tapClean(src, smp, uv + float2(1, -1) * t);
    float3 g0 = (j + k + l + m) * 0.25, g1 = (a + b + d + e) * 0.25, g2 = (b + c + e + f) * 0.25, g3 = (d + e + g + h) * 0.25, g4 = (e + f + h + i) * 0.25;
    if (p.a.z > 0.5) {
        float w0 = karisWeight(g0), w1 = karisWeight(g1), w2 = karisWeight(g2), w3 = karisWeight(g3), w4 = karisWeight(g4);
        return float4((g0 * w0 * 0.5 + (g1 * w1 + g2 * w2 + g3 * w3 + g4 * w4) * 0.125) / (w0 * 0.5 + (w1 + w2 + w3 + w4) * 0.125), 1.0);
    }
    return float4(g0 * 0.5 + (g1 + g2 + g3 + g4) * 0.125, 1.0);
}

// 3×3 tent upsample, added onto the next-larger mip.
fragment float4 up_frag(FullscreenOut in [[stage_in]], constant PostParams& p [[buffer(0)]],
                        texture2d<float> src [[texture(0)]], texture2d<float> base [[texture(1)]], sampler smp [[sampler(0)]]) {
    float2 t = p.a.xy, uv = in.uv;
    float3 c = src.sample(smp, uv + float2(-1, 1) * t).rgb + src.sample(smp, uv + float2(1, 1) * t).rgb
             + src.sample(smp, uv + float2(-1, -1) * t).rgb + src.sample(smp, uv + float2(1, -1) * t).rgb
             + 2.0 * (src.sample(smp, uv + float2(0, 1) * t).rgb + src.sample(smp, uv + float2(0, -1) * t).rgb
                    + src.sample(smp, uv + float2(-1, 0) * t).rgb + src.sample(smp, uv + float2(1, 0) * t).rgb)
             + 4.0 * src.sample(smp, uv).rgb;
    return float4(base.sample(smp, uv).rgb + c / 16.0 * p.a.z, 1.0);
}

// Filmic shoulder that keeps the darks linear (the night sky is designed in
// these units) and rolls highlights off with a gentle desaturation to white.
static float3 tonemap(float3 x) {
    const float W = 7.0;
    float3 c = x * (1.0 + x / (W * W)) / (1.0 + x);
    float l = dot(x, float3(0.2126, 0.7152, 0.0722));
    float lt = l * (1.0 + l / (W * W)) / (1.0 + l);
    // hue-preserving blend: bright colored sources keep their hue a little longer
    float3 hp = x * (lt / max(l, 1e-5));
    float mx = max(max(hp.r, hp.g), hp.b);
    if (mx > 1.0) hp = mix(hp / mx, float3(1.0), (mx - 1.0) / mx * 0.7); // overexposed channels bleed toward white
    float3 m = mix(hp, c, smoothstep(0.5, 8.0, l));
    // gentle toe for depth in the darks
    return m * m / (m + 0.0015);
}
static inline float3 toSRGB(float3 c) {
    c = saturate(c);
    return mix(c * 12.92, 1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

fragment float4 composite_frag(FullscreenOut in [[stage_in]], constant PostParams& p [[buffer(0)]],
                               texture2d<float> scene [[texture(0)]], texture2d<float> bloom [[texture(1)]], sampler smp [[sampler(0)]]) {
    float3 hdr = max(scene.sample(smp, in.uv).rgb, float3(0.0));
    if (p.b.z > 0.5) hdr += bloom.sample(smp, in.uv).rgb * p.a.x;
    hdr *= p.a.y * p.c.rgb;
    float3 col = tonemap(hdr);
    // vignette (elliptical, soft)
    float2 q = (in.uv - 0.5) * float2(p.d.x / p.d.y, 1.0);
    col *= 1.0 - p.a.z * smoothstep(0.35, 1.25, dot(q, q) * 1.6);
    col *= p.b.y;
    float3 s = toSRGB(col);
    // film grain (luminance-weighted, finer in the darks) + triangular dither against banding
    float2 px = in.position.xy;
    float t = fract(p.b.x * 0.37) * 100.0;
    float gr = hash21(px + t) + hash21(px * 1.37 + t + 11.0) - 1.0;
    s += gr * p.a.w * (0.35 + 0.65 * sqrt(max(s.g, 0.0))) * 0.5;
    float dith = hash21(px + 0.31 * t) + hash21(px.yx * 0.917 + t) - 1.0;
    s += dith / 255.0;
    return float4(s, 1.0);
}
"""#

    static var all: String { common + scene + post }
}
