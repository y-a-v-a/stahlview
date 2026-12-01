// Art direction lives here. Everything is in scene-linear units unless noted;
// colors are sRGB hex strings and get linearized at load.

export const CONFIG = {
  timeline: {
    sunStart: 2.0,       // deg, last gold on the horizon
    sunEnd: -18.0,       // deg, astronomical night
    duration: 90,        // s of autoplay from t=0 to t=1, then rest in full night
    // Dec 1 at the house. Used for the sun/moon/star geometry and the clock.
    latitude: 34.1004,
    longitude: -118.3702,
    declination: -21.8,  // sun declination on Dec 1
    solarNoonMinutes: 11 * 60 + 42.5, // local standard time of solar noon (equation of time + longitude)
    moon: { lag: 19, declination: -23 },    // waxing crescent: hour angle lags the sun by `lag` degrees
    venus: { lag: 31, declination: -24.5 },
  },

  camera: {
    eyeHeight: 2.2,      // m above the DEM ground at the origin (slab + eye)
    fov: 38, heading: 175, pitch: -5,
    headingMin: 95, headingMax: 265, pitchMin: -25, pitchMax: 12,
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
      [ 2.0, [0.090, 0.165, 0.360], [0.300, 0.290, 0.330], [1.40, 0.72, 0.30], [0.30, 0.20, 0.24], [0.15, 0.16, 0.22], 0.000, [0.000, 0.000, 0.000]],
      [ 0.0, [0.062, 0.115, 0.270], [0.240, 0.210, 0.260], [1.25, 0.52, 0.19], [0.40, 0.22, 0.28], [0.12, 0.13, 0.19], 0.012, [0.000, 0.000, 0.000]],
      [-2.0, [0.040, 0.078, 0.200], [0.150, 0.120, 0.170], [0.95, 0.33, 0.11], [0.30, 0.15, 0.21], [0.070, 0.080, 0.135], 0.045, [0.004, 0.002, 0.001]],
      [-4.0, [0.024, 0.048, 0.135], [0.075, 0.066, 0.108], [0.56, 0.19, 0.066], [0.11, 0.065, 0.10], [0.040, 0.048, 0.088], 0.085, [0.012, 0.007, 0.003]],
      [-6.0, [0.014, 0.028, 0.086], [0.036, 0.035, 0.064], [0.27, 0.090, 0.036], [0.025, 0.016, 0.028], [0.022, 0.028, 0.055], 0.13, [0.024, 0.014, 0.006]],
      [-9.0, [0.0075, 0.0140, 0.044], [0.018, 0.018, 0.034], [0.095, 0.034, 0.017], [0.0, 0.0, 0.0], [0.012, 0.015, 0.030], 0.20, [0.034, 0.019, 0.008]],
      [-12.0, [0.0046, 0.0068, 0.0205], [0.011, 0.011, 0.019], [0.030, 0.012, 0.008], [0.0, 0.0, 0.0], [0.008, 0.009, 0.016], 0.26, [0.040, 0.022, 0.0095]],
      [-15.0, [0.0030, 0.0040, 0.0110], [0.008, 0.008, 0.012], [0.008, 0.004, 0.003], [0.0, 0.0, 0.0], [0.006, 0.006, 0.010], 0.30, [0.042, 0.023, 0.010]],
      [-18.0, [0.0024, 0.0031, 0.0072], [0.006, 0.0062, 0.0090], [0.000, 0.000, 0.000], [0.0, 0.0, 0.0], [0.005, 0.005, 0.008], 0.30, [0.043, 0.0235, 0.0102]],
    ],
    teal: [0.00, 0.020, 0.018],        // the thin green-teal band between the warm glow and the blue (scaled with sunGlow)
    sunDisk: [60, 26, 7],             // HDR radiance of the setting sun's disk
    moon: [1.6, 1.45, 1.25], earthshine: 0.035,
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
    [3.2, 2.2], // 0 street_residential
    [3.6, 2.4], // 1 street_tertiary
    [4.6, 2.8], // 2 street_secondary
    [5.0, 3.0], // 3 street_primary
    [5.0, 3.0], // 4 street_trunk
    [4.0, 3.0], // 5 freeway_fixture
    [3.0, 2.6], // 6 commercial
    [1.5, 1.1], // 7 window_tower
    [5.0, 1.6], // 8 beacon
    [3.0, 1.4], // 9 signal
    [1.5, 1.4], // 10 home
    [3.0, 2.2], // 11 service
    [4.5, 1.6], // 12 runway
    [3.0, 1.4], // 13 taxiway
    [6.0, 4.0], // 14 apron
    [9.0, 5.0], // 15 port
    [14.0, 7.0], // 16 sports
  ],

  lights: {
    minSigmaPx: 0.62,    // CSS px; unresolved lights are drawn this size and dimmed by area
    maxSigmaPx: 7.0,
    farFalloff: 1.55,    // exponent of the area-dimming (2 = physical inverse square)
    lift: 1.5,           // m above ground, plus liftPerKm per km of distance
    liftPerKm: 0.25,
    irregularity: 0.35,  // ± size jitter
    cullRadius: 30,      // m: nothing is drawn inside the house
  },

  atmosphere: {
    // Extinction length per channel (m). Blue dies first → distant lights redden.
    extinction: [62000, 41000, 23000],
    hazeLength: 13000,   // m, aerial perspective of the terrain
    nightHazeLength: 22000,
    groundGlow: [0.030, 0.016, 0.008], // faint warm ground light under the street lamps at night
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
      { density: 52, speed: [20, 30], lanes: 4 }, // motorway
      { density: 13, speed: [10, 15], lanes: 2 }, // trunk
      { density: 9, speed: [8, 14], lanes: 2 },   // primary
      { density: 4.5, speed: [8, 13], lanes: 1 }, // secondary
    ],
    headGain: 4.2, tailGain: 2.0, sigma: 1.6,
    jam: 0.72,           // 0..1 strength of the traffic-wave clumping
    maxCars: 90000,
  },

  aircraft: {
    speed: 78, spacing: 9500, glide: 3.0, runwayHeading: 263,
    thresholds: [[33.9372, -118.3823], [33.9520, -118.4019]], // 25L, 24R
    landingGain: 34, navGain: 3.2, strobeGain: 40,
  },

  house: {
    heading: 180,        // HOUSE_HEADING: the direction the main glass wall faces (deg, 0 = north)
    glassDistance: 2.5,  // m from the eye to the glass
    cornerOffset: 3.2,   // m to the right of the eye: the cantilevered corner column
    ceiling: 2.75, slabBelowEye: 1.6, overhang: 2.45,
  },

  post: {
    bloomStrength: 0.085,
    bloomRadius: 0.82,   // how much the wide mips contribute (0..1)
    exposure: 1.0,
    warmth: [1.025, 1.0, 0.965],
    vignette: 0.32,
    grain: 0.022,
    streak: 0.0,         // anamorphic streak on the brightest sources (0 = off)
  },
};
