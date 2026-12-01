// Art direction lives here. Everything is in scene-linear units unless noted;
// colors are sRGB hex strings and get linearized at load.

export const CONFIG = {
  timeline: {
    sunStart: 2.0,       // deg, last gold on the horizon
    sunEnd: -18.0,       // deg, astronomical night
    duration: 90,        // s of autoplay from t=0 to t=1, then rest in full night
    // t → sun elevation; the blue hour (−2°…−8°) gets the most time
    keys: [[0, 2], [0.14, -1], [0.58, -7.8], [0.82, -12.5], [1, -18]],
    // Dec 1 at the house. Used for the sun/moon/star geometry and the clock.
    latitude: 34.1004,
    longitude: -118.3702,
    declination: -21.8,  // sun declination on Dec 1
    solarNoonMinutes: 11 * 60 + 42.5, // local standard time of solar noon (equation of time + longitude)
    moon: { lag: 22, declination: -28.5 },  // a young waxing crescent low in the WSW (near the major lunar standstill)
    venus: { lag: 31, declination: -24.5 },
  },

  camera: {
    eyeHeight: 2.2,      // m above the DEM ground at the origin (slab + eye)
    position: [4.2, -11.5], // e, n (m): inside the living room, ~3 m back from the south glass, mid-width
    fov: 38, heading: 175, pitch: -5,
    headingMin: 95, headingMax: 290, pitchMin: -25, pitchMax: 12,
    fovMin: 9, fovMax: 55,
    near: 2, far: 260000,
    sway: 0.035,         // m of idle positional sway
  },

  earth: { radius: 6371000, refraction: 0.13 },

  // Sky keyframes indexed by sun elevation (deg). Values are display-referred
  // linear radiance (exposure adaptation is baked into these + lightsVisibility).
  sky: {
    keys: [
      //  el,  zenith,                horizon (away),        sunGlow,              belt (pink),          earth shadow,         shadowH, pollution
      [ 2.0, [0.070, 0.155, 0.400], [0.215, 0.235, 0.345], [1.40, 0.70, 0.28], [0.36, 0.21, 0.27], [0.15, 0.16, 0.22], 0.000, [0.000, 0.000, 0.000]],
      [ 0.0, [0.050, 0.105, 0.300], [0.170, 0.165, 0.260], [1.25, 0.50, 0.18], [0.42, 0.22, 0.29], [0.12, 0.13, 0.19], 0.012, [0.000, 0.000, 0.000]],
      [-2.0, [0.036, 0.074, 0.210], [0.120, 0.105, 0.165], [0.95, 0.33, 0.11], [0.30, 0.15, 0.21], [0.070, 0.080, 0.135], 0.045, [0.004, 0.002, 0.001]],
      [-4.0, [0.022, 0.047, 0.140], [0.060, 0.060, 0.112], [0.56, 0.19, 0.066], [0.11, 0.065, 0.10], [0.040, 0.048, 0.088], 0.085, [0.012, 0.007, 0.003]],
      [-6.0, [0.012, 0.027, 0.090], [0.026, 0.033, 0.074], [0.27, 0.090, 0.036], [0.025, 0.016, 0.028], [0.022, 0.028, 0.055], 0.13, [0.024, 0.014, 0.006]],
      [-9.0, [0.0062, 0.0130, 0.046], [0.012, 0.016, 0.040], [0.095, 0.034, 0.017], [0.0, 0.0, 0.0], [0.012, 0.015, 0.030], 0.20, [0.026, 0.014, 0.006]],
      [-12.0, [0.0036, 0.0058, 0.0190], [0.0060, 0.0078, 0.0175], [0.030, 0.012, 0.008], [0.0, 0.0, 0.0], [0.008, 0.009, 0.016], 0.26, [0.030, 0.016, 0.0068]],
      [-15.0, [0.0022, 0.0032, 0.0098], [0.0038, 0.0052, 0.0125], [0.008, 0.004, 0.003], [0.0, 0.0, 0.0], [0.006, 0.006, 0.010], 0.30, [0.032, 0.0165, 0.0068]],
      [-18.0, [0.0017, 0.0024, 0.0072], [0.0030, 0.0042, 0.0105], [0.000, 0.000, 0.000], [0.0, 0.0, 0.0], [0.005, 0.005, 0.008], 0.30, [0.033, 0.017, 0.0068]],
    ],
    teal: [0.00, 0.020, 0.018],        // the thin green-teal band between the warm glow and the blue (scaled with sunGlow)
    sunDisk: [28, 11, 2.6],             // HDR radiance of the setting sun's disk
    moon: [4.0, 3.6, 3.1], earthshine: 0.004,
    dither: 1.0,
  },

  // Lights: how bright the city is relative to the sky as the eye adapts.
  // [sunElevation, visibility]
  lightsVisibility: [[2, 0.05], [0, 0.09], [-2, 0.2], [-4, 0.42], [-6, 0.66], [-8, 0.84], [-10, 0.93], [-13, 1.0], [-18, 1.0]],

  palette: {
    sodium: ['#ffa94d', '#ff9d3c', '#ffb25e', '#ffbd70', '#ff9030'],
    sodiumWarmup: '#ff6a5a',   // a just-struck HPS lamp: dim and pinkish
    ledWarm: ['#ffd9a8', '#ffe2b8'],
    ledCool: ['#e4ecff', '#d8e6ff', '#eef2ff'],
    mercury: ['#c8ece2', '#bfe6ee'],
    home: ['#ffc07e', '#ffb46c', '#ffcf98', '#ffa860'],
    tv: '#9fbcff',
    office: ['#ffe4b8', '#f0f2ff', '#e2ecff', '#e6ffee'],
    accents: ['#ff3fa4', '#2effd6', '#ff2a1a', '#3cff66', '#7a5cff'],
    beacon: '#ff1a0c',
    signal: { green: '#16ff90', amber: '#ffa000', red: '#ff1408' },
    runway: '#fff2d8', taxiway: '#2a56ff', apron: '#eef3ff', port: '#ff8a26', sports: '#f2f7ff',
    headlight: '#fff1dc', taillight: '#ff1c0c',
    aircraftLanding: '#ffffff', navRed: '#ff2010', navGreen: '#30ff70', strobe: '#ffffff',
  },

  // Per kind: [gain (HDR peak of a resolved sprite), sigma (m, apparent glow size)]
  kinds: [
    [1.98, 1.1], // 0 street_residential
    [2.23, 1.2], // 1 street_tertiary
    [2.85, 1.4], // 2 street_secondary
    [3.1, 1.5], // 3 street_primary
    [3.1, 1.5], // 4 street_trunk
    [2.48, 1.5], // 5 freeway_fixture
    [1.86, 1.3], // 6 commercial
    [0.93, 0.55], // 7 window_tower
    [3.1, 0.8], // 8 beacon
    [0.81, 0.6], // 9 signal
    [0.93, 0.7], // 10 home
    [1.86, 1.1], // 11 service
    [2.79, 0.8], // 12 runway
    [1.86, 0.7], // 13 taxiway
    [3.72, 2], // 14 apron
    [5.58, 2.5], // 15 port
    [8.68, 3.5], // 16 sports
  ],

  lights: {
    minSigmaPx: 0.6,    // CSS px; unresolved lights are drawn this size and dimmed by area
    maxSigmaPx: 3.2,
    farFalloff: 1.85,    // exponent of the area-dimming (2 = physical inverse square)
    lift: 1.5,           // m above ground, plus liftPerKm per km of distance
    liftPerKm: 0.25,
    irregularity: 0.35,  // ± size jitter
    cullRadius: 30,      // m: nothing is drawn inside the house
  },

  atmosphere: {
    // Extinction length per channel (m). Blue dies first → distant lights redden.
    extinction: [42000, 23000, 11000],
    hazeLength: 7000,    // m, aerial perspective of the terrain at dusk (LA haze)
    nightHazeLength: 20000,
    groundGlow: [0.008, 0.0045, 0.0022], // faint warm ground light under the street lamps at night
    cityHaze: 4.0,       // in-scattered city light in the low haze over the basin (× pollution color)
  },

  twinkle: {
    amplitude: 0.46,     // at very long range
    range: 12000,        // m: amplitude = A·(1 − exp(−(d − 500)/range))
    chroma: 0.22,        // fraction of the amplitude that goes to color flicker far away
    shimmerPx: 0.38,     // sub-pixel heat-haze displacement near the horizon
    waveScale: 1700,     // m, size of the drifting turbulence cells
    wind: [0.9, 0.35],   // m/s-ish drift of the turbulence field (in cell units per 1000 s)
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
    jam: 0.72,           // 0..1 strength of the traffic-wave clumping
    maxCars: 180000,
  },

  aircraft: {
    speed: 78, spacing: 9500, glide: 3.0, runwayHeading: 263,
    thresholds: [[33.9372, -118.3823], [33.9520, -118.4019]], // 25L, 24R
    landingGain: 34, navGain: 3.2, strobeGain: 40,
  },

  house: {
    heading: 180,        // HOUSE_HEADING: the direction the main glass wall faces (deg, 0 = north)
    // Real footprint (meta.house.footprint): living wing e 0…9.2, south glass at n −14.6.
    glassDistance: 3.1,  // m from the eye to the south glass
    cornerOffset: 4.1,   // m to the right of the eye: the west glass (pool side) and the corner column
    eastOffset: 5.0,     // m to the left of the eye: the east glass
    backDistance: 12.0,  // m behind the eye: where the living wing meets the bedroom wing
    ceiling: 2.75, slabBelowEye: 1.6, overhang: 2.4,
    // pool (meta.house.pool) as rectangles in house-local coordinates relative to the eye:
    // [x0, x1, z0, z1], x to the right (west), z backwards (north)
    pool: [[4.2, 14.2, 8.0, 12.0], [6.4, 14.2, 5.7, 8.0]],
  },

  post: {
    bloomStrength: 0.03,
    bloomRadius: 0.7,    // falloff of the wider mips (each level is weighted by this once more)
    exposure: 1.0,
    warmth: [1.02, 1.0, 0.98],
    vignette: 0.32,
    grain: 0.022,
    streak: 0.0,         // anamorphic streak on the brightest sources (0 = off)
  },
};
