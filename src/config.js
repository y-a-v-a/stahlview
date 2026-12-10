// Art direction lives here. Everything is in scene-linear units unless noted;
// colors are sRGB hex strings and get linearized at load.
//
// This is Los Angeles from the Stahl House. The other piece, Schiphol from its control
// tower, is this configuration with the differences of config.schiphol.js laid over it.
import { SCENE } from './scene.js';
import { SCHIPHOL } from './config.schiphol.js';

const LA = {
  // what the page is called, where its data lives, and which modules it is made of
  scene: {
    id: 'la', log: 'stahlview', data: 'data',
    room: 'house',       // house.js: the living room | tower.js: the cab of the control tower
    air: 'approach',     // aircraft.js + helicopters.js | 'airport': airport.js, an airfield at work
  },

  timeline: {
    sunStart: 1.0,       // deg, last gold on the horizon
    sunEnd: -18.0,       // deg, astronomical night
    duration: 90,        // s of autoplay from t=0 to t=1, then rest in full night
    // t → sun elevation; the blue hour (−2°…−8°) gets the most time
    keys: [[0, 1.0], [0.12, -1], [0.55, -7.8], [0.8, -12.5], [1, -18]],
    // Dec 1 at the house. Used for the sun/moon/star geometry and the clock.
    latitude: 34.1004,
    longitude: -118.3702,
    declination: -21.8,  // sun declination on Dec 1
    solarNoonMinutes: 11 * 60 + 42.5, // local standard time of solar noon (equation of time + longitude)
    utcOffset: -8,       // h: Pacific Standard Time
    clock24: false,      // 4:44 PM
    moon: { lag: 22, declination: -28.5 },  // a young waxing crescent low in the WSW (near the major lunar standstill)
    venus: { lag: 31, declination: -24.5 },
  },

  camera: {
    eyeHeight: 2.2,      // m above the DEM ground at the origin (slab + eye)
    position: [4.2, -11.5], // e, n (m): inside the living room, ~3 m back from the south glass, mid-width
    fov: 38, heading: 168, pitch: -4.5,
    headingMin: 95, headingMax: 290, pitchMin: -25, pitchMax: 12,
    headingWrap: false,  // true: the view turns all the way round (no heading limits)
    fovMin: 9, fovMax: 55,
    near: 2, far: 260000,
    sway: 0.035,         // m of idle positional sway
    // drift mode (D): the view wanders slowly on its own. [centre, amplitude] in deg for
    // heading and pitch, [tightest, widest] for the fov; speeds are upper limits.
    drift: {
      heading: [178, 62], pitch: [-5.5, 3.2], fov: [13, 44],
      panSpeed: 0.011,   // of the vertical fov per second (≈ 90 s to cross the frame's height)
      zoomSpeed: 0.012,  // fraction of the fov per second
      pull: 0.04,        // 1/s, how eagerly the view closes on its wandering target
      inertia: 3.5,      // s, low-pass on the drift velocity
      hold: 4,           // s of rest after the user lets go
    },
  },

  earth: { radius: 6371000, refraction: 0.13 },

  // Sky keyframes indexed by sun elevation (deg). Values are display-referred
  // linear radiance (exposure adaptation is baked into these + lightsVisibility).
  sky: {
    keys: [
      //  el,  zenith,                horizon (away),        sunGlow,              belt (pink),          earth shadow,         shadowH, pollution
      [ 2.0, [0.055, 0.135, 0.420], [0.400, 0.285, 0.285], [1.70, 0.80, 0.32], [0.40, 0.22, 0.30], [0.13, 0.14, 0.22], 0.000, [0.000, 0.000, 0.000]],
      [ 0.0, [0.044, 0.100, 0.330], [0.320, 0.215, 0.255], [1.55, 0.60, 0.21], [0.44, 0.22, 0.31], [0.10, 0.11, 0.19], 0.012, [0.000, 0.000, 0.000]],
      [-2.0, [0.030, 0.068, 0.225], [0.160, 0.112, 0.170], [1.00, 0.34, 0.11], [0.30, 0.15, 0.22], [0.062, 0.074, 0.135], 0.045, [0.004, 0.002, 0.001]],
      [-4.0, [0.020, 0.044, 0.150], [0.068, 0.062, 0.115], [0.58, 0.19, 0.066], [0.11, 0.065, 0.10], [0.036, 0.046, 0.090], 0.085, [0.012, 0.007, 0.003]],
      [-6.0, [0.012, 0.027, 0.095], [0.026, 0.034, 0.080], [0.27, 0.090, 0.036], [0.025, 0.016, 0.028], [0.022, 0.028, 0.058], 0.13, [0.022, 0.012, 0.005]],
      [-9.0, [0.0068, 0.0140, 0.050], [0.0125, 0.0175, 0.045], [0.095, 0.034, 0.017], [0.0, 0.0, 0.0], [0.012, 0.016, 0.034], 0.20, [0.026, 0.014, 0.006]],
      [-12.0, [0.0042, 0.0062, 0.0200], [0.0080, 0.0110, 0.0290], [0.030, 0.012, 0.008], [0.0, 0.0, 0.0], [0.008, 0.010, 0.020], 0.26, [0.030, 0.016, 0.0068]],
      [-15.0, [0.0038, 0.0047, 0.0130], [0.0078, 0.0110, 0.0280], [0.008, 0.004, 0.003], [0.0, 0.0, 0.0], [0.007, 0.009, 0.018], 0.30, [0.032, 0.0165, 0.0068]],
      [-18.0, [0.0036, 0.0043, 0.0115], [0.0080, 0.0115, 0.0300], [0.000, 0.000, 0.000], [0.0, 0.0, 0.0], [0.007, 0.009, 0.018], 0.30, [0.033, 0.017, 0.0068]],
    ],
    teal: [0.00, 0.020, 0.018],        // the thin green-teal band between the warm glow and the blue (scaled with sunGlow)
    sunDisk: [28, 11, 2.6],             // HDR radiance of the setting sun's disk
    moon: [4.0, 3.6, 3.1], earthshine: 0.004,
    dither: 1.0,
  },

  // Lights: how bright the city is relative to the sky as the eye adapts.
  // [sunElevation, visibility]
  lightsVisibility: [[2, 0.12], [1, 0.16], [0, 0.21], [-1, 0.29], [-2, 0.39], [-3, 0.5], [-4, 0.61], [-6, 0.8], [-8, 0.92], [-10, 0.97], [-12, 1.0], [-18, 1.0]],

  palette: {
    sodium: ['#ffa94d', '#ff9d3c', '#ffb25e', '#ffbd70', '#ff9030'],
    sodiumWarmup: '#ff6a5a',   // a just-struck HPS lamp: dim and pinkish
    ledWarm: ['#ffd9a8', '#ffe2b8'],
    ledCool: ['#e4ecff', '#d8e6ff', '#eef2ff'],
    mercury: ['#c8ece2', '#bfe6ee'],
    home: ['#ffc07e', '#ffb46c', '#ffcf98', '#ffa860'],
    tv: '#9fbcff',
    office: ['#ffe4b8', '#ffd9a0', '#f0f2ff', '#e2ecff'],
    accents: ['#ff3fa4', '#2effd6', '#ff2a1a', '#3cff66', '#7a5cff'],
    beacon: '#ff1a0c',
    signal: { green: '#16ff90', amber: '#ffa000', red: '#ff1408' },
    runway: '#fff2d8', taxiway: '#2a56ff', apron: '#eef3ff', port: '#ff8a26', sports: '#f2f7ff',
    headlight: '#fff1dc', taillight: '#ff1c0c',
    aircraftLanding: '#ffffff', navRed: '#ff2010', navGreen: '#30ff70', strobe: '#ffffff',
  },

  // Per kind: [gain (HDR peak of a resolved sprite), sigma (m, apparent glow size)]
  kinds: [
    [1.25, 1.0], // 0 street_residential — dimmer, warmer: the dark blocks between the boulevards
    [1.45, 1.1], // 1 street_tertiary
    [3.6, 1.5], // 2 street_secondary — the boulevards: strings of amber pearls
    [4.0, 1.6], // 3 street_primary
    [4.0, 1.6], // 4 street_trunk
    [2.6, 1.5], // 5 freeway_fixture
    [1.0, 1.1], // 6 commercial
    [0.6, 0.55], // 7 window_tower
    [3.1, 0.8], // 8 beacon
    [0.75, 0.6], // 9 signal
    [0.55, 0.7], // 10 home
    [0.85, 1.0], // 11 service
    [2.79, 0.8], // 12 runway
    [1.86, 0.7], // 13 taxiway
    [3.72, 2], // 14 apron
    [5.58, 2.5], // 15 port
    [8.68, 3.5], // 16 sports
  ],

  lights: {
    minSigmaPx: 0.6,    // CSS px; unresolved lights are drawn this size and dimmed by area
    maxSigmaPx: 1.25,    // px at 1080 px of height: near lights are small crisp dabs (≈4–6 px)
    zoomSizeExp: 0.25,   // dabs grow as (38°/fov)^this when zooming in
    nearExp: 1.0,        // once capped, brightness grows as (true size / cap)^this…
    nearKnee: 3.0,       // …compressed by a soft knee (max ≈ 1 + knee)
    // Really close lights are bigger: besides its dab, a lamp nearer than nearGrowStart gets a
    // soft glow that grows as (nearGrowStart / distance)^nearGrowExp times the dab, up to
    // nearGrowMax times, at nearHalo of the dab's brightness.
    nearGrowStart: 1900, nearGrowExp: 0.75, nearGrowMax: 3.4, nearHalo: 0.3,
    pairs: 0.1,          // fraction of street/shop/home lights drawn as tight pairs
    dabAspect: 0.45,     // max elongation of a near dab
    farFalloff: 2.05,    // exponent of the area-dimming (2 = physical inverse square)
    lift: 1.5,           // m above ground, plus liftPerKm per km of distance
    liftPerKm: 0.25,
    irregularity: 0.35,  // ± size jitter
    cullRadius: 30,      // m: nothing is drawn inside the house
    noHalo: [7, 8, 9],   // kinds that stay small and sharp however close: windows, beacons, signals
  },

  atmosphere: {
    // Extinction length per channel (m). Blue dies first → distant lights redden.
    extinction: [34000, 16500, 7500],
    hazeLength: 9000,    // m, aerial perspective of the terrain at dusk (LA haze)
    nightHazeLength: 20000,
    groundGlow: [0.008, 0.0045, 0.0022], // faint warm ground light under the street lamps at night
    groundAlbedo: 0.052, // sky-lit terrain (dark chaparral)
    cityHaze: 4.0,       // in-scattered city light in the low haze over the basin (× pollution color)
    horizonFeather: 1.3, // luminous haze hugging the horizon from below (× pollution color)
  },

  // What the lamps do to the ground and the walls (lightmap.js). Deliberately faint: the
  // city stays a field of lights on black, the streets under them are only just there.
  reflections: {
    ground: 0.013,      // albedo × gain of the pavement under the lamps
    water: 0.009,        // the same light on harbour water and the marina
    facade: 0.017,      // on the walls along the street…
    facadeHeight: 13,    // …fading up the facade over this height (m)
    roof: 0.007,         // spill onto roofs lower than the lamps
    lean: 0.7,           // how far the pools reach toward the viewer (forward scattering at grazing angles)
    // per kind: [irradiance under the lamp, radius σ of its pool (m)]
    kinds: [
      [0.55, 6.5], // 0 street_residential
      [0.65, 7.0], // 1 street_tertiary
      [1.0, 8.0],  // 2 street_secondary
      [1.1, 8.5],  // 3 street_primary
      [1.1, 8.5],  // 4 street_trunk
      [0.9, 9.0],  // 5 freeway_fixture
      [0.5, 5.0],  // 6 commercial: shop fronts and neon on the sidewalk
      [0, 0],      // 7 window_tower
      [0, 0],      // 8 beacon
      [0, 0],      // 9 signal
      [0.14, 3.5], // 10 home: a porch, a lit window on the lawn
      [0.6, 8.0],  // 11 service: parking lots
      [0.15, 5.0], // 12 runway
      [0.08, 4.0], // 13 taxiway
      [1.3, 22],   // 14 apron
      [1.3, 25],   // 15 port
      [2.2, 40],   // 16 sports (kept apart in the map: the fields go dark when the game ends)
    ],
    // the two inner levels of the map, [eMin, eMax, nMin, nMax] in m; the third is the whole city
    levels: [[-3600, 3600, -6600, 600], [-9500, 13500, -22500, 500]],
    sizes: [2048, 2048, 1024], // texels across each level
  },

  twinkle: {
    amplitude: 0.46,     // at very long range
    range: 12000,        // m: amplitude = A·(1 − exp(−(d − 500)/range))
    coherent: 0.9,       // amplitude of the patch-coherent shimmer at long range
    chroma: 0.22,        // fraction of the amplitude that goes to color flicker far away
    shimmerPx: 0.38,     // sub-pixel heat-haze displacement near the horizon
    waveScale: 1700,     // m, size of the drifting turbulence cells
    wind: [0.9, 0.35],   // m/s-ish drift of the turbulence field (in cell units per 1000 s)
  },

  // Building bodies: dark masses, not lit architecture.
  buildings: {
    albedo: 0.05,        // reflectance of the facades/roofs to sky and city light
    toneVariation: 0.14, // ± per-building tone, separates overlapping towers
    topLight: 0.95,      // how much sky the roofs catch, relative to open ground (1 = the same)
    roofFill: 1.1,       // roofs' share of the lamp fill below (× lampFill; ≈ 1 keeps them level with the streets)
    facadeLift: 0.08,    // facades a touch lighter than roofs so the volume reads
    glowHeight: 30,      // m: the warm city glow fades up the facade over this height
    glowGain: 1.0,
    lampFill: 0.85,      // share of the ground's street-lamp glow that the bodies also receive
    sink: 3,             // m: walls extend below the lowest ground under the footprint
    chunkSize: 3000,     // m: spatial chunks for frustum culling
    skipRadius: 30,      // m around the eye: the house itself is modelled separately
    relocateLights: false, // move shop/home lights found inside a body onto a viewer-facing facade (the pipeline already snaps them)
    facadeClear: 6,      // m: windows/beacons are drawn this far in front of their facade
  },

  traffic: {
    // cars per km per direction, speed range m/s
    classes: [
      { density: 110, speed: [20, 30], lanes: 4 }, // motorway (per carriageway)
      { density: 13, speed: [10, 15], lanes: 2 }, // trunk
      { density: 13, speed: [8, 14], lanes: 2 },  // primary
      { density: 6, speed: [8, 13], lanes: 1 },   // secondary
    ],
    headGain: 3.2, tailGain: 1.8, sigma: 1.2,
    jam: 0.72,           // 0..1 strength of the traffic-wave clumping (halved off the motorways); must stay < 1
    waveLength: [1800, 4200], // m: spacing of the traffic waves, chosen per path and direction
    waveSpeed: 5,        // m/s: the waves drift backwards through the traffic
    waveMinPath: 600,    // m: shorter paths carry no wave
    endFade: 60,         // m over which cars fade in and out at the ends of a path
    maxCars: 180000,
    // the road in the headlights, for cars on roads that come within `range` m of the house:
    // scene-linear peak, half-width of the patch (m), how far ahead of the car it lies (m)
    pool: { gain: 0.045, radius: 4.5, ahead: 13, range: 4200 },
  },

  aircraft: {
    glide: 3.0, runwayHeading: 263,
    // Two streams of arrivals, flown side by side: one to each runway complex. Each has
    // its own speed and spacing, so the two strings of pearls slide past each other and
    // the picture never repeats. count × spacing must cover the 65 km that are drawn.
    streams: [
      { threshold: [33.9520, -118.4019], speed: 76, spacing: 11000, count: 6, phase: 0.0 },  // 24R, the north complex
      { threshold: [33.9372, -118.3823], speed: 80, spacing: 9300, count: 7, phase: 0.45 },  // 25L, the south complex
    ],
    // Departures off the inner runway of a complex (`side` m to the left of its arrivals,
    // seen landing), one every `period` s; past the shoreline they bend away by `turn`.
    departures: [
      { stream: 1, side: -230, period: 240, offset: 0, turn: 0.25 },    // 25R, turning south over the bay
      { stream: 0, side: 230, period: 310, offset: 140, turn: -0.10 },  // 24L, straight out, then north
    ],
    landingGain: 34, navGain: 3.2, strobeGain: 40,
  },

  helicopters: {
    navGain: 2.4, beaconGain: 7, strobeGain: 26,
    searchColor: '#e6eeff',
    // The police helicopter: circles each station [e, n (m), dwell (s)] with its searchlight
    // on the ground, then flies on to the next.
    patrol: {
      stations: [[450, -2150, 125], [-1500, -3300, 100], [1100, -4700, 130], [2400, -2900, 110]],
      radius: 340, orbitSpeed: 27, transitSpeed: 34, // m, m/s, m/s (mean over a leg)
      height: 215,        // m above the ground of the station
      offset: 20,         // s: where in its round it is at time 0
      sweep: 130,         // m: how far the light wanders from the middle of the orbit
      spotRadius: 13, spotGain: 0.26,  // the patch on the ground: m, scene-linear peak
      lampRadius: 0.6, beamGain: 0.36, // the needle in the haze: m at the lamp, peak there
      lampGain: 5, glareGain: 60,      // the lamp seen from the side / when it swings our way
    },
    // The other one: a long loop [e, n, altitude (m above sea level)] along the hills,
    // out to downtown and back over the flats.
    circuit: {
      waypoints: [
        [-6200, -1700, 520], [-2600, -1000, 500], [900, -1350, 470], [4600, -700, 520],
        [8600, -3300, 480], [11000, -5900, 520], [8200, -8600, 430], [3000, -7100, 400], [-3600, -5600, 430],
      ],
      speed: 50, offset: 55, landingGain: 26,
    },
  },

  // A police car on a call (police.js): only its light bar, and the street flashing with it.
  police: {
    classes: [2, 3],             // the road classes it takes: the boulevards
    beat: [500, -3400, 3200],    // e, n, radius (m): the part of the flats it works
    minLength: 1200,             // m of a road inside the beat for it to be worth a run
    period: 130, offset: 40,     // s: one call per period, at some moment within it
    speed: 27, duration: 48,     // m/s; s with the lights on (less on a short road)
    fade: 1.5,                   // s: the lights coming on and going off
    rate: 1.35,                  // red-blue cycles per second
    red: '#ff1808', blue: '#1838ff',
    gain: 10, sigma: 1.4, height: 1.7,  // the lamps: peak, glow size (m), m above the road
    washRadius: 24, washGain: 0.16,     // the street around it: m, scene-linear peak
  },

  house: {
    heading: 180,        // HOUSE_HEADING: the direction the main glass wall faces (deg, 0 = north)
    // Real footprint (meta.house.footprint): living wing e 0…9.2, south glass at n −14.6.
    glassDistance: 3.1,  // m from the eye to the south glass
    cornerOffset: 4.1,   // m to the right of the eye: the west glass (pool side) and the corner column
    eastOffset: 5.0,     // m to the left of the eye: the east glass
    backDistance: 12.0,  // m behind the eye: where the living wing meets the bedroom wing
    ceiling: 2.75, slabBelowEye: 1.6, overhang: 2.4,
    midBeamOverhang: false, // run the mid-span beam out to the fascia (true) or stop it at the glass line (reads lighter)
    // pool (meta.house.pool) as rectangles in house-local coordinates relative to the eye:
    // [x0, x1, z0, z1], x to the right (west), z backwards (north)
    pool: [[4.2, 14.2, 8.0, 12.0], [6.4, 14.2, 5.7, 8.0]],
  },

  post: {
    bloomStrength: 0.03,
    bloomRadius: 0.6,    // falloff of the wider mips (each level is weighted by this once more)
    exposure: 1.0,
    warmth: [1.02, 1.0, 0.98],
    vignette: 0.32,
    grain: 0.022,
    streak: 0.0,         // anamorphic streak on the brightest sources (0 = off)
  },
};

// b laid over a: objects merge key by key, everything else (arrays too) is replaced
function overlay(a, b) {
  if (!b || typeof b !== 'object' || Array.isArray(b) || !a || typeof a !== 'object' || Array.isArray(a)) return b;
  const out = { ...a };
  for (const k of Object.keys(b)) out[k] = k in a ? overlay(a[k], b[k]) : b[k];
  return out;
}

export const CONFIG = SCENE === 'schiphol' ? overlay(LA, SCHIPHOL) : LA;
