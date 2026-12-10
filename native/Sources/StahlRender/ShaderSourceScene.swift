// The scene's shaders: sky, stars, terrain, building bodies, the city's lights, traffic,
// aircraft and the house. Ports of src/sky.js, terrain.js, buildings.js, lights.js,
// traffic.js, aircraft.js and house.js.

extension ShaderSource {
    static let scene = #"""
// ============================== sky ==============================
// A full-screen triangle on the far plane, drawn after the solids: only the pixels where
// the sky is actually seen get shaded.
vertex FullscreenOut sky_vert(uint vid [[vertex_id]]) { return fullscreen(vid, 0.0); }

fragment float4 sky_frag(FullscreenOut in [[stage_in]], constant Globals& g [[buffer(1)]]) {
    float3 dir = normalize(g.camFwd.xyz + in.ndc.x * g.camRight.w * g.camRight.xyz + in.ndc.y * g.camUp.w * g.camUp.xyz);
    float dip = g.camFwd.w;
    float3 sunDir = g.sunDir.xyz, moonDir = g.moonDir.xyz;
    float3 col = skyColor(g, dir);
    float alt = asin(clamp(dir.y, -1.0, 1.0)) + dip;
    // Setting sun: a reddened disk with a soft aureole.
    float sunAlt = asin(clamp(sunDir.y, -1.0, 1.0)) + dip;
    if (sunAlt > -0.01) {
        float c = dot(dir, sunDir);
        float ang = acos(clamp(c, -1.0, 1.0));
        float3 redden = float3(1.0, 0.55 + 0.4 * smoothstep(0.0, 0.08, sunAlt), 0.25 + 0.5 * smoothstep(0.0, 0.1, sunAlt));
        float disk = 1.0 - smoothstep(0.0042, 0.0050, ang);
        col += g.sunDisk.rgb * redden * disk * step(0.0, alt);
        col += float3(1.0, 0.55, 0.25) * redden * (0.9 * exp(-ang / 0.012) + 0.25 * exp(-ang / 0.06));
    }
    // Crescent moon with earthshine.
    float mc = dot(dir, moonDir);
    if (mc > 0.9999) {
        float3 f = moonDir;
        float3 r = normalize(cross(f, float3(0.0, 1.0, 0.0)));
        float3 u = cross(r, f);
        float R = 0.0047;
        float2 q = float2(dot(dir - f, r), dot(dir - f, u)) / R;
        float rr = dot(q, q);
        if (rr < 1.15) {
            float3 n = float3(q, sqrt(max(1.0 - rr, 0.0)));
            float3 s = float3(dot(sunDir, r), dot(sunDir, u), dot(sunDir, -f));
            float lit = smoothstep(-0.05, 0.12, dot(n, normalize(s)));
            float edge = 1.0 - smoothstep(0.92, 1.08, rr);
            float mottled = 0.85 + 0.15 * vnoise2(q * 4.0 + 3.0);
            float lowRed = smoothstep(-0.01, 0.12, alt);
            float3 tint = mix(float3(1.0, 0.45, 0.2), float3(1.0), lowRed);
            col += g.moonCol.rgb * tint * mottled * edge * (lit + g.sunDisk.w) * step(0.0, alt);
        }
    }
    return float4(col, 1.0);
}

// ============================== stars ==============================
struct StarOut {
    float4 position [[position]];
    float pointSize [[point_size]];
    float3 color [[user(color)]];
    float sigma [[user(sigma), flat]];
    float size [[user(size), flat]];
};
struct StarIn {
    float3 color [[user(color)]];
    float sigma [[user(sigma), flat]];
    float size [[user(size), flat]];
};

vertex StarOut star_vert(uint vid [[vertex_id]], const device StarVertex* stars [[buffer(0)]], constant Globals& g [[buffer(1)]]) {
    StarVertex sv = stars[vid];
    float time = g.clock.x, magLimit = g.clock.w, dpr = g.screen.w;
    float3 dir = normalize(float3(sv.dir));
    float alt = asin(clamp(dir.y, -1.0, 1.0)) + g.camFwd.w;
    // atmospheric extinction near the horizon (and LA haze)
    float airmass = 1.0 / (sin(max(alt, 0.0)) + 0.08);
    float m = sv.mag + 0.35 * (airmass - 1.0);
    float vis = sstep(magLimit + 0.3, magLimit - 0.6, m);
    float I = pow(10.0, -0.4 * (m + 1.0)) * vis;
    float tw = 1.0 + (0.18 + 0.4 * sstep(0.5, 0.05, alt)) *
        (0.6 * sin(time * (11.0 + 7.0 * sv.rnd) + sv.rnd * 50.0) + 0.4 * sin(time * (17.0 + 5.0 * sv.rnd) + sv.rnd * 91.0));
    float3 tint = mix(float3(1.0, 0.86, 0.7), float3(0.85, 0.9, 1.0), fract(sv.rnd * 7.31));
    StarOut o;
    o.color = tint * I * tw * 2.2;
    o.sigma = 0.75 * dpr * (1.0 + 0.35 * clamp(-sv.mag, 0.0, 4.0));
    o.size = o.sigma * 6.0;
    o.pointSize = o.size;
    o.position = g.viewProj * float4(g.camPos.xyz + dir * 150000.0, 1.0);
    if (I < 1e-4 || alt < 0.0) o.position = float4(2.0, 2.0, 2.0, 1.0);
    return o;
}

fragment float4 star_frag(StarIn in [[stage_in]], float2 pc [[point_coord]]) {
    float2 p = (pc - 0.5) * in.size;
    float gs = exp(-0.5 * dot(p, p) / (in.sigma * in.sigma));
    return float4(in.color * gs, 1.0);
}

// ============================== terrain ==============================
// Unlit: dark ground dissolved into the haze; the ocean reflects the sky.
struct TerrainOut {
    float4 position [[position]];
    float3 world;
    float elev;
};

vertex TerrainOut terrain_vert(uint vid [[vertex_id]], const device TerrainVertex* verts [[buffer(0)]], constant Globals& g [[buffer(1)]]) {
    float3 pos = float3(verts[vid].pos);
    TerrainOut o;
    o.elev = pos.y;
    float3 p = float3(pos.x, max(pos.y, 0.0), pos.z);
    o.world = p;
    o.position = g.viewProj * float4(earthCurve(g, p), 1.0);
    return o;
}

static float3 oceanColor(constant Globals& g, float3 world, float3 dir) {
    // Wind-roughened water: the reflection comes from a little higher in the sky.
    float3 r = reflect(dir, float3(0.0, 1.0, 0.0));
    float rough = 0.012 + 0.03 * vnoise2(world.xz / 900.0 + g.clock.x * 0.01);
    r.y = abs(r.y) + rough;
    float c = saturate(-dir.y);
    float fres = 0.02 + 0.98 * pow(1.0 - c, 5.0);
    return skyColor(g, normalize(r)) * fres * 0.9;
}

static inline float densityAt(constant Globals& g, texture2d<float> density, sampler smp, float3 world, bool clip) {
    float2 uv = (world.xz * float2(1.0, -1.0) - g.ground1.xy) * g.ground1.zw;
    float dens = density.sample(smp, uv).r;
    if (clip) dens *= step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
    return dens;
}

fragment float4 terrain_frag(TerrainOut in [[stage_in]], constant Globals& g [[buffer(1)]],
                             texture2d<float> density [[texture(0)]], sampler smp [[sampler(0)]],
                             texture2d<float> lm0 [[texture(1)]], texture2d<float> lm1 [[texture(2)]], texture2d<float> lm2 [[texture(3)]],
                             sampler lmSmp [[sampler(1)]]) {
    LightMapTextures lm = { lm0, lm1, lm2, lmSmp };
    float3 v = in.world - g.camPos.xyz;
    float d = length(v);
    float3 dir = v / d;
    float lightsVis = g.clock.z;
    // A whisper of form: the slopes are lit by the sky above and, at night, by the
    // warm glow of the basin they face. Chaparral and canyons vary the tone a little.
    float3 nrm = normalize(cross(dfdx(in.world), dfdy(in.world)));
    if (nrm.y < 0.0) nrm = -nrm;
    float nearF = exp(-d / 1500.0);                     // form only where it can be resolved
    nrm = normalize(mix(float3(0.0, 1.0, 0.0), nrm, nearF));
    float pa0 = pollutionAz(g, float3(0.0, 0.0, 1.0));
    float3 skyAmb = g.zenith.rgb * 0.9 + g.horizon.rgb * 0.35;
    float3 basin = g.pollution.rgb * (0.4 + pa0) * 0.5;
    float towardBasin = max(dot(nrm, normalize(float3(0.0, 0.35, 1.0))), 0.0); // the basin lies south
    float3 ground = g.ground0.w * float3(1.0, 0.94, 0.86) * (skyAmb * (0.25 + 0.75 * nrm.y) + basin * towardBasin);
    ground *= mix(1.0, 0.6 + 0.8 * vnoise2(in.world.xz / 55.0) * vnoise2(in.world.xz / 210.0 + 3.0), nearF);
    float dens = 0.0;
    if (g.ground2.z > 0.5) {
        dens = densityAt(g, density, smp, in.world, true);
        ground += g.ground0.rgb * dens * dens * lightsVis;
    }
    // the pools of the street lamps on the pavement
    float3 lamps = lampLight(g, lm, in.world.xz) * lightsVis;
    float3 col = ground + lamps * g.lmGain.x + (searchLight(g, in.world.xz) + policeLight(g, in.world.xz)) * (0.6 + 0.8 * vnoise2(in.world.xz / 9.0));
    if (in.elev <= 0.3) {
        // on water the same light lies as a broken, slowly moving sheen
        float time = g.clock.x;
        float ripple = 0.55 + 0.9 * vnoise2(in.world.xz / 14.0 + float2(time * 0.11, -time * 0.07)) * vnoise2(in.world.xz / 47.0 - time * 0.03);
        col = oceanColor(g, in.world, dir) + lamps * g.lmGain.y * ripple;
    }
    col = aerial(g, col, dir, d, in.world.y, dens);
    // the far city dissolves into a luminous haze just under the horizon
    float far = 1.0 - exp(-d / 26000.0);
    float below = max(-(asin(clamp(dir.y, -1.0, 1.0)) + g.camFwd.w), 0.0);
    col += g.pollution.rgb * pollutionAz(g, dir) * g.ground2.y * exp(-below / 0.012) * far;
    return float4(col, 1.0);
}

// ============================== building bodies ==============================
// Extruded footprints drawn as dark masses that occlude the lights behind them and give
// tower windows something to sit on: sky-lit tops, a cooler or warmer face toward the
// twilight, a whisper of warm city glow on the lower floors, the terrain's aerial perspective.
struct BuildingOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float tone;
    float h;
};

vertex BuildingOut building_vert(uint vid [[vertex_id]], const device BuildingVertex* verts [[buffer(0)]], constant Globals& g [[buffer(1)]]) {
    BuildingVertex bv = verts[vid];
    float3 pos = float3(bv.pos);
    BuildingOut o;
    o.world = pos;
    o.normal = float3(float(bv.nx), float(bv.ny), float(bv.nz)) / 127.0;
    o.tone = float(bv.tone) / 127.0;
    o.h = pos.y - bv.ground;
    o.position = g.viewProj * float4(earthCurve(g, pos), 1.0);
    return o;
}

fragment float4 building_frag(BuildingOut in [[stage_in]], constant Globals& g [[buffer(1)]],
                              texture2d<float> density [[texture(0)]], sampler smp [[sampler(0)]],
                              texture2d<float> lm0 [[texture(1)]], texture2d<float> lm1 [[texture(2)]], texture2d<float> lm2 [[texture(3)]],
                              sampler lmSmp [[sampler(1)]]) {
    LightMapTextures lm = { lm0, lm1, lm2, lmSmp };
    float3 v = in.world - g.camPos.xyz;
    float d = length(v);
    float3 dir = v / d;
    float lightsVis = g.clock.z;
    float3 n = normalize(in.normal);
    float up = saturate(n.y);
    float side = 1.0 - up;
    float albedo = g.bld0.x * (1.0 + g.bld0.y * (in.tone * 2.0 - 1.0));
    // sky light: tops see the whole sky, facades the sky in the direction they face
    // (the roofs get the terrain's own sky term, so they follow the ground through dusk)
    float3 skyTop = (g.zenith.rgb * 0.9 + g.horizon.rgb * 0.35) * float3(1.0, 0.94, 0.86);
    // the sky a facade sees, above the glow band (the hair on z keeps the bearing defined for a roof's straight-up normal)
    float3 skySide = skyColor(g, normalize(float3(n.x, 0.3, n.z + 1e-4)));
    float3 light = skyTop * up * g.bld1.y + skySide * side * (0.55 + g.bld0.z);
    // the city's warm glow reaches up the lower floors
    float dens = 0.5;
    if (g.ground2.z > 0.5) dens = densityAt(g, density, smp, in.world, false);
    float3 glow = (g.pollution.rgb + float3(0.004, 0.0024, 0.0012)) * lightsVis * (0.4 + dens);
    light += glow * g.bld1.x * exp(-max(in.h, 0.0) / g.bld0.w) * (side + 0.3 * up);
    float3 col = albedo * light;
    // the street lamps light the roofs and walls about as much as the ground between
    // them, so at night the bodies sink into the carpet instead of reading as cut-outs
    col += g.ground0.rgb * dens * dens * lightsVis * (g.bld1.w * up + 0.55 * side) * g.bld1.z;
    // The light of the street in front: a wall is lit by the lamps it stands beside and by
    // their pools on the pavement, strongest on the lower floors; a roof below the lamps
    // catches their spill. Tone varies with the building, as its albedo.
    float h = max(in.h, 0.0);
    float3 lamps = lampLight(g, lm, in.world.xz + n.xz * 7.0);  // (a roof's normal has no xz: it reads the map where it stands)
    col += lamps * (side * g.lmGain.z * (0.12 + 0.88 * exp(-h / g.lmScale.w)) + up * g.lmGain.w * exp(-h / 7.0))
         * lightsVis * (1.0 + 2.0 * g.bld0.y * (in.tone * 2.0 - 1.0));
    // the helicopter's searchlight crosses roofs and walls as it crosses the street
    col += searchLight(g, in.world.xz) * (up + 0.45 * side) * (1.0 + 3.0 * g.bld0.y * (in.tone * 2.0 - 1.0));
    // the police car's light bar flashes on the walls it passes
    col += policeWall(g, in.world.xz, n.xz, h) * (1.0 + 3.0 * g.bld0.y * (in.tone * 2.0 - 1.0));
    col = aerial(g, col, dir, d, in.world.y, dens);
    return float4(col, 1.0);
}

// ============================== the city's lights ==============================
// Every static light is one point sprite; all animation happens here.
static inline float rampDown(float sunEl, float thr, float width) { return 1.0 - smoothstep(thr - width, thr, sunEl); }

// Two variants of one shader: the city (every light, a small dab) and, for the lamps
// close under the house only, their halo (see haloSigma).
static SpriteOut lightSprite(LightVertex lv, constant Globals& g, bool halo) {
    float3 position = float3(lv.pos);
    int kind = int(lv.kind);
    float r1 = float(lv.r1) / 255.0, r2 = float(lv.r2) / 255.0;
    float cw = float(lv.ca);
    float sodium = step(127.5, cw);
    float r3 = fmod(cw, 128.0) / 127.0;
    float3 enc = float3(float(lv.cr), float(lv.cg), float(lv.cb)) / 255.0;
    float3 col = enc * enc;
    float sunEl = g.sunDir.w, time = g.clock.x, lightsVis = g.clock.z;
    float minSigma = g.sprite0.x, focal = g.screen.z;

    float3 wp = earthCurve(g, position);
    float3 rel = wp - g.camPos.xyz;
    float d = length(rel);

    // ---- switch-on choreography (thresholds in sun elevation, deg) ----
    float on = 1.0;
    float patchN = vnoise2(position.xz / 2600.0 + 17.0) * 0.7 + vnoise2(position.xz / 700.0) * 0.3;
    if (kind <= 5 || kind == 11) {           // photocells: whole neighborhoods in waves
        float thr = mix(-0.3, -4.2, saturate(0.78 * patchN + 0.22 * r2)) + (kind == 11 ? 0.5 : 0.0);
        on = rampDown(sunEl, thr, 0.38);
    } else if (kind == 6) {                  // shops & neon first
        on = rampDown(sunEl, mix(2.4, -2.5, r2), 0.15);
    } else if (kind == 7 || kind == 10) {    // people coming home
        on = rampDown(sunEl, 0.6 - 12.5 * pow(r2, 0.85), 0.12);
        // at night a few lights go off and on again, every few minutes
        float period = 50.0 + 220.0 * r1;
        float slot = floor(time / period + r3 * 13.0);
        on *= step(0.05, hash11(slot * 1.37 + r2 * 311.0));
    } else if (kind == 8) {
        on = rampDown(sunEl, -2.6 - 0.8 * r2, 0.1);
    } else if (kind == 15) {
        on = rampDown(sunEl, mix(0.0, -3.0, r2), 0.3);
    } else if (kind == 16) {                 // the game ends somewhere during the evening
        float field = hash21(floor(position.xz / 450.0));
        float off = mix(-11.0, -17.5, fract(field * 7.7));
        on = rampDown(sunEl, mix(-1.5, -3.5, field), 0.2) * smoothstep(off - 0.3, off, sunEl);
        if (field < 0.3) on = 0.0;           // not every field is in use tonight
    }
    // A just-struck HPS lamp glows dim and pinkish before reaching full amber.
    if (sodium > 0.5) col = mix(g.warmup.rgb * 0.25, col, smoothstep(0.0, 1.0, on));
    // lamps differ: wattage, age, dirt, shielding — a skewed spread of brightness
    float I = g.kinds[kind].x * on * on * (0.3 + 1.6 * r3 * r3);

    // ---- animated kinds ----
    if (kind == 8) {                         // aviation beacon, ~1.2 s, incandescent fade
        float x = fract(time / 1.25 + r1);
        I *= smoothstep(0.0, 0.08, x) * (1.0 - smoothstep(0.32, 0.5, x)) * 0.95 + 0.05;
    } else if (kind == 9) {                  // signals: green → amber → red
        float2 cell = floor(position.xz / 70.0);
        float period = 62.0 + 26.0 * hash21(cell);
        float ph = fract(time / period + hash21(cell + 7.1) + step(0.5, r2) * 0.5);
        col = ph < 0.44 ? g.sigG.rgb : (ph < 0.5 ? g.sigA.rgb : g.sigR.rgb);
    }

    // ---- size, energy, atmosphere ----
    float sizeJit = 1.0 + g.sprite3.w * (2.0 * r1 - 1.0);
    float energy;
    // (a porch light grows less than a street lamp; windows, beacons and signals have no halo)
    float sigma = halo ? haloSigma(g, g.kinds[kind].y * sizeJit, d, kind == 10 ? 0.75 : 1.0, energy)
                       : spriteSigma(g, g.kinds[kind].y * sizeJit, d, energy);
    float sDab = halo ? g.sprite0.y : sigma;   // the halo sits exactly on its dab: same lift, same depth
    float3 tw = twinkle(g, wp, d, r1, r2, r3);
    float3 ext = extinction(g, d);
    float w = float(lv.weight) / 16.0;
    SpriteOut o;
    o.color = col * I * energy * tw * ext * w * lightsVis * g.sprite2.w;

    bool onBuilding = kind == 7 || kind == 8;
    if (!onBuilding) wp.y += sDab * d / focal;   // sit the dab on its lamp, not in the ground
    float4 mv = g.view * float4(wp, 1.0);
    float4 mvp = pullForward(g, mv, sDab, d, g.camPos.y - wp.y);
    // windows and beacons only need to clear their own facade: a few meters, so they
    // never jump in front of the towers standing before them
    if (onBuilding) mvp = float4(mv.xyz * (1.0 - min(g.sprite4.z / d, 0.1)), 1.0);
    o.position = g.proj * mvp;
    // heat-haze: sub-pixel drift near the horizon, coherent across neighborhoods
    float sh = g.sprite2.y * g.screen.w * smoothstep(2500.0, 25000.0, d);
    float2 q = wp.xz / 260.0;
    float2 off = float2(vnoise3(float3(q, time * 1.7)), vnoise3(float3(q + 31.0, time * 1.3))) - 0.5;
    o.position.xy += off * sh * 2.0 / g.screen.xy * o.position.w;

    // painterly dabs: resolved lights become rotated, slightly elongated blobs, and a
    // few of them tight pairs — subtle at this scale, but it breaks the mechanical look
    float near = smoothstep(minSigma * 1.05, minSigma * 1.6, sigma);
    float ang = r3 * 6.2831853;
    float pair = (r1 > 1.0 - g.sprite4.x && (kind <= 4 || kind == 6 || kind == 10)) ? 1.15 * near : 0.0;
    if (halo) pair = 0.0;
    o.shape = halo ? float4(cos(ang), sin(ang), 1.0 + 0.3 * g.sprite4.y * r2, 0.0)
                   : float4(cos(ang), sin(ang), 1.0 + g.sprite4.y * near * r2, pair);
    o.sigma = sigma;
    o.size = min(sigma * (6.0 + 2.4 * pair), 64.0);
    o.pointSize = o.size;
    float lum = dot(o.color, float3(0.3, 0.5, 0.2));
    if (length(rel.xz) < g.sprite3.z || lum < 1e-4 || mv.z > -1.0) return spriteCulled();
    return o;
}

vertex SpriteOut light_vert(uint vid [[vertex_id]], const device LightVertex* verts [[buffer(0)]], constant Globals& g [[buffer(1)]]) {
    return lightSprite(verts[vid], g, false);
}
vertex SpriteOut light_halo_vert(uint vid [[vertex_id]], const device LightVertex* verts [[buffer(0)]], constant Globals& g [[buffer(1)]]) {
    return lightSprite(verts[vid], g, true);
}

// ============================== traffic ==============================
// Car lights flowing along the stitched paths; each car finds its own position here.
// The motion is a closed form of the clock, built to be smooth frame to frame:
//  · a car's flow coordinate advances at its own constant speed and wraps at the path's end;
//  · traffic waves bunch the cars: a whole number of waves per path, drifting slowly
//    backwards. Every phase is kept small (fractions of a cycle); the clock comes in whole
//    blocks plus a remainder, and what a car or a wave gains per block is a 32-bit fraction
//    of a cycle, multiplied up in wrapping integer arithmetic;
//  · the path is followed as a C¹ curve (cubic Hermite through the points, in 3D);
//  · cars fade in and out over the last metres of an open path instead of popping.
static inline float blocks(uint clockBlock, uint step) { return float(clockBlock * step) * (1.0 / 4294967296.0); }

// The same cars are drawn up to three times: as their lights (mode 0), those on the nearest
// roads as a soft halo around them (1), and those near the house as the patch of road their
// headlights light ahead of them (2).
static SpriteOut carSprite(CarVertex cv, constant Globals& g, const device PathPoint* pts, int mode) {
    float4 aPath = float4(cv.path), aCar = float4(cv.car), aWave = float4(cv.wave);
    float clockRem = g.clock.y, lightsVis = g.clock.z, focal = g.screen.z;
    uint clockBlock = g.iclock.x;
    float uJam = g.traffic0.y, waveSpeed = g.traffic0.z;

    float L = aPath.z, n = aPath.y, dir = aPath.w;
    float rnd = fract(aCar.w);
    float cls = floor(aCar.w);
    // Flow coordinate: the car's place along the path at its own constant speed.
    float u = fract(aCar.x + blocks(clockBlock, cv.stepFlow) + clockRem * (aCar.y / L));
    float s = u * L;
    if (aWave.x > 0.5) {
        // Traffic waves. In the frame of the wave train (which drifts backwards at the wave
        // speed) every car moves as G(q) = q + A·(sin θ − ⅛ sin 2θ): a narrow slow (dense)
        // stretch down to 1 − jam of the nominal speed and a broad, flat free flow up to
        // 1 + 0.6 jam. jam < 1 keeps G monotonic: cars never pass through each other or reverse.
        float jam = cls < 0.5 ? uJam : uJam * 0.5;
        float th = 6.2831853 * fract(aWave.x * u + blocks(clockBlock, cv.stepWave) + clockRem * (aWave.x * waveSpeed / L) + aWave.y);
        s += jam * aWave.z * (sin(th) - 0.125 * sin(2.0 * th));
        s = clamp(s - L * floor(s / L), 0.0, L); // whole waves: the warp wraps with the path
    }
    // open paths: appear and leave gently
    float ends = aWave.w > 0.0 ? smoothstep(0.0, aWave.w, min(s, L - s)) : 1.0;
    if (dir < 0.0) s = L - s;
    // locate the segment by arc length (binary search on the cumulative length)
    int base = int(aPath.x);
    float lo = 0.0, hi = n - 1.0;
    for (int it = 0; it < 16; it++) {
        if (hi - lo <= 1.0) break;
        float mid = floor((lo + hi) * 0.5);
        if (pts[base + int(mid)].p.w < s) lo = mid; else hi = mid;
    }
    // Cubic Hermite through the segment's ends (height included). The tangent at a point is
    // the mean of the unit chords on either side, times the segment's own length: the
    // heading is continuous along the whole path.
    int i0 = base + int(lo);
    float4 a = float4(pts[i0].p), b = float4(pts[i0 + 1].p);
    float4 a0 = float4(pts[i0 - (lo > 0.5 ? 1 : 0)].p), b1 = float4(pts[i0 + (lo < n - 2.5 ? 2 : 1)].p);
    float seg = max(b.w - a.w, 1e-3);
    float3 ab = b.xyz - a.xyz, c = ab / seg;
    float3 cin = a.w - a0.w > 1e-3 ? (a.xyz - a0.xyz) / (a.w - a0.w) : c;
    float3 cout = b1.w - b.w > 1e-3 ? (b1.xyz - b.xyz) / (b1.w - b.w) : c;
    float3 ta = seg * 0.5 * (cin + c), tb = seg * 0.5 * (c + cout);
    float f = saturate((s - a.w) / seg), f2 = f * f, f3 = f2 * f;
    float3 p = a.xyz + (3.0 * f2 - 2.0 * f3) * ab + (f3 - 2.0 * f2 + f) * ta + (f3 - f2) * tb;
    float2 vel = 6.0 * (f - f2) * ab.xz + (3.0 * f2 - 4.0 * f + 1.0) * ta.xz + (3.0 * f2 - 2.0 * f) * tb.xz;
    // (a hairpin in the data can stall the curve for an instant: head along the chord there)
    float2 tang = normalize(dot(vel, vel) > 1e-3 * seg * seg ? vel : ab.xz + 1e-4) * dir;
    float2 right = float2(-tang.y, tang.x);
    p.xz += right * aCar.z;

    if (mode == 2) {
        // The road in the headlights: a patch of lit asphalt a few car lengths ahead, lying
        // flat, so from up here it is a thin ellipse — as wide as the beam, as tall as the
        // depression angle leaves of its length.
        p.xz += tang * g.pool.z;
        p.y -= 0.9;
        float3 wp = earthCurve(g, p);
        float3 rel = wp - g.camPos.xyz;
        float d = length(rel);
        float sx = g.pool.y * focal / max(d, 1.0);                // half-width on screen (px)
        float flat_ = clamp(-rel.y / max(d, 1.0), 0.02, 1.0);     // sine of the depression angle
        float sy = sx * flat_ * 1.8;                              // (the patch is longer than wide)
        float kx = max(g.sprite0.x / sx, 1.0), ky = max(0.5 * g.screen.w / sy, 1.0);
        float sigma = sx * kx;
        float vis = lightsVis * lightsVis * (1.0 - smoothstep(0.55 * g.pool.w, g.pool.w, d));
        SpriteOut o;
        o.color = g.head.rgb * (g.pool.x / (kx * ky)) * extinction(g, d) * vis * g.sprite4.w * ends;
        float4 mv = g.view * float4(wp, 1.0);
        o.position = g.proj * pullForward(g, mv, sy * ky, d, g.camPos.y - wp.y);
        o.shape = float4(0.0, 1.0, sigma / (sy * ky), 0.0);       // squeezed vertically
        o.sigma = sigma;
        o.size = min(sigma * 6.0, 64.0);
        o.pointSize = o.size;
        if (vis <= 0.0 || mv.z > -1.0) return spriteCulled();
        return o;
    }

    float3 wp = earthCurve(g, p);
    float3 rel = wp - g.camPos.xyz;
    float d = length(rel);
    // headlights toward us (forward lobe), taillights away
    float toward = dot(tang, normalize(-rel.xz));
    float head = smoothstep(-0.12, 0.12, toward);
    float tw0 = max(toward, 0.0);
    float lobe = 0.3 + 0.7 * tw0 * tw0;
    float3 col = mix(g.tail.rgb * g.tail.w, g.head.rgb * g.head.w * lobe, head);

    float energy;
    float sigma = mode == 1 ? haloSigma(g, g.traffic0.x, d, 1.0, energy) : spriteSigma(g, g.traffic0.x, d, energy);
    float sDab = mode == 1 ? g.sprite0.y : sigma;   // the halo sits exactly on its dab: same lift, same depth
    float3 tw = twinkle(g, wp, d, rnd, fract(rnd * 7.3), fract(rnd * 13.1));
    float vis = max(lightsVis, 0.35);       // headlights are on before the street lights
    SpriteOut o;
    o.color = col * energy * tw * extinction(g, d) * vis * g.sprite4.w * ends;
    wp.y += sDab * d / focal;
    float4 mv = g.view * float4(wp, 1.0);
    o.position = g.proj * pullForward(g, mv, sDab, d, g.camPos.y - wp.y);
    o.shape = float4(1.0, 0.0, 1.0, 0.0);
    o.sigma = sigma;
    o.size = min(sigma * 6.0, 64.0);
    o.pointSize = o.size;
    if (mv.z > -1.0) return spriteCulled();
    return o;
}

vertex SpriteOut car_vert(uint vid [[vertex_id]], const device CarVertex* cars [[buffer(0)]], constant Globals& g [[buffer(1)]],
                          const device PathPoint* pts [[buffer(2)]]) {
    return carSprite(cars[vid], g, pts, 0);
}
vertex SpriteOut car_halo_vert(uint vid [[vertex_id]], const device CarVertex* cars [[buffer(0)]], constant Globals& g [[buffer(1)]],
                               const device PathPoint* pts [[buffer(2)]]) {
    return carSprite(cars[vid], g, pts, 1);
}
vertex SpriteOut car_pool_vert(uint vid [[vertex_id]], const device CarVertex* cars [[buffer(0)]], constant Globals& g [[buffer(1)]],
                               const device PathPoint* pts [[buffer(2)]]) {
    return carSprite(cars[vid], g, pts, 2);
}

// ============================== aircraft ==============================
vertex SpriteOut aircraft_vert(uint vid [[vertex_id]], const device AircraftVertex* verts [[buffer(0)]], constant Globals& g [[buffer(1)]]) {
    AircraftVertex av = verts[vid];
    float3 aCol = float3(av.col);
    if (dot(aCol, aCol) < 1e-8) return spriteCulled();
    float3 wp = earthCurve(g, float3(av.pos));
    float d = length(wp - g.camPos.xyz);
    float energy;
    float sigma = spriteSigma(g, av.sig, d, energy);
    float3 tw = twinkle(g, wp, d, 0.3, 0.6, 0.9);
    SpriteOut o;
    o.color = aCol * energy * mix(float3(1.0), tw, 0.5) * extinction(g, d) * max(g.clock.z, 0.5);
    o.position = g.viewProj * float4(wp, 1.0);
    o.shape = float4(1.0, 0.0, 1.0, 0.0);
    o.sigma = sigma; o.size = min(sigma * 6.0, 64.0); o.pointSize = o.size;
    return o;
}

// ============================== the searchlight beam ==============================
// One quad from the lamp to the ground, turned to the eye.
struct BeamOut {
    float4 position [[position]];
    float3 uv;   // u·q, v, q — q is the width at this end: u/q stays straight across the trapezoid
};

vertex BeamOut beam_vert(uint vid [[vertex_id]], const device BeamVertex* verts [[buffer(0)]], constant Globals& g [[buffer(1)]]) {
    BeamVertex bv = verts[vid];
    float2 uv = float2(bv.uv);
    float q = mix(1.0, g.beamCol.w, uv.y);
    BeamOut o;
    o.uv = float3(uv.x * q, uv.y, q);
    o.position = g.viewProj * float4(earthCurve(g, float3(bv.pos)), 1.0);
    return o;
}

fragment float4 beam_frag(BeamOut in [[stage_in]], constant Globals& g [[buffer(1)]]) {
    float u = in.uv.x / in.uv.z;
    float w = mix(1.0, g.beamCol.w, in.uv.y);
    float across = max(1.0 - u * u, 0.0);
    // light scattered out of a cone: the same flux through a wider section is fainter
    // per unit of width, so the needle is bright at the lamp and nearly gone at the ground
    float along = (1.0 / w) * smoothstep(0.0, 0.02, in.uv.y) * exp(-1.1 * in.uv.y) * (1.0 - 0.5 * smoothstep(0.8, 1.0, in.uv.y));
    return float4(g.beamCol.rgb * across * sqrt(across) * along, 1.0);
}

// ============================== the house ==============================
// Case Study House #22, the living room corner: steel, glass, concrete. Nearly a
// silhouette: lit only by the sky through the glass and, at night, by the faint warm
// glow of the city on the ceiling.
// House-local frame (meters): origin at the eye's resting place, +x to the right when
// facing the glass, y up, −z toward the main glass wall.
struct HouseOut {
    float4 position [[position]];
    float3 local;
    float3 normalL;
    float3 world;
    float mat [[flat]];
};

vertex HouseOut house_vert(uint vid [[vertex_id]], const device HouseVertex* verts [[buffer(0)]], constant Globals& g [[buffer(1)]]) {
    HouseVertex hv = verts[vid];
    HouseOut o;
    o.local = float3(hv.pos);
    o.normalL = float3(hv.nrm);
    o.mat = hv.mat;
    o.world = (g.houseModel * float4(o.local, 1.0)).xyz;
    o.position = g.houseViewProj * float4(o.local, 1.0);
    return o;
}

// light reaching a surface: sky through the glass and the city glow from below
static float3 houseAmbient(constant Globals& g, float3 nW, float3 pL) {
    float G = g.house0.x, CX = g.house0.y, XL = g.house0.z;
    float inside = step(-G, pL.z) * step(pL.x, CX) * step(XL, pL.x);
    // glass on three sides: only deep toward the bedroom wing does it get dark
    float depth = max(pL.z + G - 4.0, 0.0);
    float open = mix(1.0, exp(-depth / 4.0) * 0.8, inside);
    float3 upSky = g.zenith.rgb * 1.4 + g.horizon.rgb * 0.5;
    float3 side = skyColor(g, normalize(float3(nW.x, 0.08, nW.z)));
    float3 city = (g.pollution.rgb * 5.0 + float3(0.012, 0.007, 0.004)) * g.clock.z;
    float3 fromBelow = hazeColor(g, normalize(float3(nW.x + 0.001, 0.0, nW.z))) * 0.3 + city;
    float up = max(nW.y, 0.0), down = max(-nW.y, 0.0), hor = 1.0 - abs(nW.y);
    return (upSky * up * 0.5 + side * hor * 0.9 + fromBelow * down) * open;
}

fragment float4 house_frag(HouseOut in [[stage_in]], constant Globals& g [[buffer(1)]]) {
    float yD = g.house0.w, zFront = g.house1.y, xSide = g.house1.z;
    float3 nL = normalize(in.normalL);
    float3 nW = normalize((g.houseModel * float4(nL, 0.0)).xyz);
    int m = int(in.mat + 0.5);
    float3 albedo = m == 1 ? float3(0.20, 0.19, 0.18) : (m == 3 ? float3(0.10, 0.095, 0.09) : (m == 5 ? float3(0.07, 0.068, 0.065) : float3(0.075, 0.08, 0.085)));
    if (m == 2) {
        // exposed corrugated deck: ribs every 0.3 m, running out toward the view
        float x = in.local.x / 0.3;
        float fw = fwidth(x);
        float rib = 0.5 + 0.5 * sin(x * 6.2831853);
        rib = mix(rib, 0.5, smoothstep(0.12, 0.4, fw));
        albedo = float3(0.06, 0.06, 0.064) * (0.86 + 0.28 * rib);
    }
    float3 col = albedo * houseAmbient(g, nW, in.local);
    if (m == 1 && nL.y > 0.5) {
        // polished concrete: a dim, soft mirror of the dark roof and the sky beyond it
        float3 vL = normalize(in.local - g.eyeLocal.xyz);
        float3 rL = reflect(vL, float3(0.0, 1.0, 0.0));
        float tHit = (yD - in.local.y) / max(rL.y, 1e-3);
        float3 h = in.local + rL * tHit;
        float underRoof = step(zFront, h.z) * step(h.x, xSide);
        float3 rW = normalize((g.houseModel * float4(rL, 0.0)).xyz);
        float3 refl = mix(skyColor(g, rW), float3(0.004, 0.004, 0.005) + g.pollution.rgb * g.clock.z, underRoof);
        float fres = 0.03 + 0.5 * pow(1.0 - max(rL.y, 0.0), 5.0);
        float smudge = 0.75 + 0.25 * vnoise2(in.local.xz * 1.7);
        col += refl * fres * smudge * 0.6;
    }
    return float4(col, 1.0);
}

// Glass: almost nothing — a faint fresnel sheen and ~6 % loss in transmission.
struct GlassOut { float4 position [[position]]; float3 local; float3 world; };

vertex GlassOut glass_vert(uint vid [[vertex_id]], const device TerrainVertex* verts [[buffer(0)]], constant Globals& g [[buffer(1)]]) {
    GlassOut o;
    o.local = float3(verts[vid].pos);
    o.world = (g.houseModel * float4(o.local, 1.0)).xyz;
    o.position = g.houseViewProj * float4(o.local, 1.0);
    return o;
}

fragment float4 glass_frag(GlassOut in [[stage_in]], constant Globals& g [[buffer(1)]]) {
    float CX = g.house0.y, XL = g.house0.z;
    float3 vdir = normalize(in.local - g.eyeLocal.xyz);
    int pane = abs(in.local.x - CX) < 0.01 ? 1 : (abs(in.local.x - XL) < 0.01 ? 2 : 0);
    float3 n = pane == 0 ? float3(0.0, 0.0, 1.0) : float3(pane == 1 ? -1.0 : 1.0, 0.0, 0.0);
    float c = min(abs(dot(vdir, n)), 1.0);
    float fres = 0.04 + 0.96 * pow(1.0 - c, 5.0);
    // what the glass reflects: the dim room, as a barely perceptible fresnel sheen
    float3 room = mix(g.zenith.rgb * 0.35, g.horizon.rgb * 0.25, sstep(0.6, -0.6, vdir.y)) + g.pollution.rgb * 0.6 * g.clock.z;
    float3 col = room * fres * 0.35;
    // a few faint wipe marks catch the light
    col *= 0.85 + 0.3 * vnoise2(in.local.xy * float2(0.8, 3.0) + in.local.z);
    return float4(col, 0.06);                          // transmission ≈ 94 %
}

// The pool outside the west glass: still, dark water mirroring the afterglow.
fragment float4 pool_frag(GlassOut in [[stage_in]], constant Globals& g [[buffer(1)]]) {
    float3 V = normalize(in.world - g.camPos.xyz);
    // the faintest ripple from the evening breeze
    float time = g.clock.x;
    float2 q = in.local.xz * 1.3 + float2(time * 0.05, time * 0.03);
    float3 n = normalize(float3((vnoise2(q) - 0.5) * 0.015, 1.0, (vnoise2(q + 9.0) - 0.5) * 0.015));
    float3 r = reflect(V, n);
    r.y = abs(r.y);
    float fres = 0.02 + 0.98 * pow(1.0 - max(-V.y, 0.0), 5.0);
    float3 col = skyColor(g, r) * fres * 0.9 + float3(0.002, 0.004, 0.005);
    return float4(col, 1.0);
}
"""#
}
