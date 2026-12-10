// Schiphol from the control tower of Schiphol-Centrum: what differs from Los Angeles
// (config.js). Objects are merged key by key; arrays replace the ones they are laid over.
//
// The eye is in the cab, 90 m above the polder, and can turn all the way round: the piers
// and aprons at its feet, the six runways around them, Amsterdam on the north-eastern
// horizon, the greenhouses of Aalsmeer in the south, the sea in the west.

export const SCHIPHOL = {
  scene: { id: 'schiphol', log: 'schiphol', data: 'data/schiphol', room: 'tower', air: 'airport' },

  timeline: {
    // Dec 1 again, 52° north: the sun sets at 16:31 in the south-west and dusk takes its time.
    latitude: 52.3075, longitude: 4.7624, declination: -21.8,
    solarNoonMinutes: 12 * 60 + 30, // CET
    utcOffset: 1, clock24: true,
    moon: { lag: 33, declination: -19.5 },  // the same young crescent, a little higher in this sky
    venus: { lag: 31, declination: -24.5 },
  },

  camera: {
    eyeHeight: 90.4,      // m above the apron: the cab floor of the 101 m tower, and a standing controller
    position: [0, 0],     // the axis of the tower
    orbit: 3.75,          // m: the eye walks round the cab with the heading, so one always stands at the glass
    leanIn: 1.45,         // m: and leans over the desk to look down
    fov: 44, heading: 118, pitch: -8.5,
    headingWrap: true, pitchMin: -42, pitchMax: 14,
    fovMin: 7, fovMax: 62,
    sway: 0.03,
    drift: { heading: [150, 175], pitch: [-7.5, 4.5], fov: [11, 50] },
  },

  palette: {
    apron: '#f3f6ff',
    // per kind: [colour, weight] lists, replacing or adding to the table of lights.js
    kinds: {
      // Dutch streets: warm-white LED and the sodium that is left
      0: [['#ffd9a8', 0.3], ['#ffe2b8', 0.25], ['#ffa94d', 0.2], ['#ffb25e', 0.15], ['#e4ecff', 0.1]],
      1: [['#ffd9a8', 0.3], ['#ffe2b8', 0.2], ['#ffa94d', 0.25], ['#ffb25e', 0.17], ['#e4ecff', 0.08]],
      2: [['#ffa94d', 0.3], ['#ff9d3c', 0.2], ['#ffb25e', 0.2], ['#ffd9a8', 0.22], ['#e4ecff', 0.08]],
      3: [['#ffa94d', 0.3], ['#ff9d3c', 0.25], ['#ffb25e', 0.2], ['#ffd9a8', 0.2], ['#e4ecff', 0.05]],
      12: [['#fff2d8', 1]],                                                  // runway edge
      13: [['#2a56ff', 0.7], ['#3a66ff', 0.3]],                              // taxiway edge
      14: [['#f3f6ff', 0.34], ['#e6eeff', 0.3], ['#fff0d4', 0.16], ['#ffb25e', 0.2]], // floodlights: LED, some sodium left
      17: [['#18ff7c', 0.6], ['#2aff8e', 0.4]],                              // taxiway centre line
      18: [['#ffc81e', 1]],
      19: [['#fff6e4', 1]],                                                  // runway centre line, touchdown zone
      20: [['#fff4de', 0.7], ['#ffeccc', 0.3]],                              // approach
      21: [['#ff1c10', 1]],
      22: [['#20ff62', 1]],                                                  // threshold
      23: [['#ffb300', 1]],                                                  // runway guard lights
      24: [['#ff2a1a', 0.75], ['#fff2e0', 0.25]],                            // PAPI: seen from the side, mostly red
      25: [['#ffc040', 0.55], ['#fff0d0', 0.3], ['#ffe2b8', 0.15]],          // docking displays, stand lamps
      26: [['#ffb45a', 0.5], ['#ffa040', 0.3], ['#ff86c8', 0.2]],            // assimilation lighting: sodium, LED pink
      27: [['#f4f8ff', 1]],
      28: [['#ff1408', 1]],
      29: [['#ff1830', 1]],
    },
  },

  // Per kind: [gain, sigma (m)]. 0–16 as in Los Angeles; 17 and up are the airfield.
  kinds: [
    [1.15, 1.0], [1.35, 1.1], [3.0, 1.5], [3.4, 1.6], [3.4, 1.6], [2.6, 1.5], [1.0, 1.1], [0.6, 0.55], [3.1, 0.8], [0.75, 0.6],
    [0.55, 0.7], [0.85, 1.0],
    [2.9, 0.75],  // 12 runway edge
    [1.25, 0.6],  // 13 taxiway edge — blue is dim to the eye
    [8.5, 2.3],   // 14 apron floodlight
    [5.2, 2.5],   // 15 harbour, industry
    [8.7, 3.5],   // 16 sports
    [1.7, 0.55],  // 17 taxiway centre line
    [1.7, 0.55],  // 18 the yellow ones where a taxiway leaves a runway
    [3.6, 0.6],   // 19 runway centre line, touchdown zone
    [5.2, 0.8],   // 20 approach
    [2.8, 0.6],   // 21 red: runway end, approach side rows
    [4.2, 0.7],   // 22 threshold
    [3.4, 0.7],   // 23 runway guard lights
    [4.5, 0.8],   // 24 PAPI
    [1.1, 0.9],   // 25 stand displays
    [3.0, 6.0],   // 26 greenhouse
    [36, 1.0],    // 27 sequenced flasher
    [2.0, 0.7],   // 28 obstacle light
    [2.8, 0.6],   // 29 stop bar
  ],

  lights: {
    cullRadius: 14,
    maxSigmaPx: 1.15, nearGrowStart: 900, nearGrowMax: 2.6, nearHalo: 0.22,
    pairs: 0.04, dabAspect: 0.3,
    noHalo: [7, 8, 9, 12, 13, 17, 18, 19, 20, 21, 22, 23, 24, 27, 28, 29],
  },

  // The field is switched on from the tower as the light goes: system by system, between
  // these two sun elevations (deg). Each light knows its place in that order.
  airfield: { on: [1.9, -1.4], floodWarmup: 0.9 },

  atmosphere: {
    extinction: [30000, 15500, 7800],
    hazeLength: 11000, nightHazeLength: 19000,
    groundAlbedo: 0.05,
    cityHaze: 3.2, horizonFeather: 1.15,
    // the ground map (data.ground): what grass, asphalt, concrete and paint reflect, relative
    // to groundAlbedo, of the sky and of the lamps
    ground: { grass: [0.62, 0.7, 0.42], asphalt: [0.5, 0.5, 0.54], concrete: [1.75, 1.72, 1.62], paint: [4.2, 4.2, 4.0], wet: 0.035 },
  },

  reflections: {
    ground: 0.016, water: 0.02, facade: 0.02, roof: 0.011, lean: 0.35,
    kinds: [
      [0.55, 6.5], [0.65, 7.0], [1.0, 8.0], [1.1, 8.5], [1.1, 8.5], [0.9, 9.0], [0.5, 5.0], [0, 0], [0, 0], [0, 0],
      [0.14, 3.5], [0.6, 8.0],
      [0.05, 3.0],  // 12 runway edge
      [0.02, 2.5],  // 13 taxiway edge
      [1.35, 34],   // 14 a floodlight of an apron mast (three to a mast)
      [1.3, 25],    // 15 harbour
      [2.2, 40],    // 16 sports
      [0.03, 2.0], [0.03, 2.0], [0.04, 2.5], [0.06, 3.0], [0.03, 2.0], [0.04, 2.5], [0, 0], [0, 0],
      [0.12, 5.0],  // 25 stand displays, the lamps of the bridge
      [0.9, 26],    // 26 greenhouse
      [0, 0], [0, 0], [0.03, 2.0],
    ],
    levels: [[-2600, 2600, -2600, 2600], [-9000, 9000, -9000, 9000]],
    sizes: [2048, 2048, 2048],
  },

  twinkle: { amplitude: 0.42, range: 13000, coherent: 0.8 },

  buildings: {
    albedo: 0.07, topLight: 1.0, skipRadius: 16, chunkSize: 2200,
    // lit facades, drawn by the building shader on the bodies near the field (flags in buildings.bin)
    facades: {
      gain: 0.3,            // scene-linear radiance of a lit window
      glazed: 0.11,         // of the glass of the terminal and the piers
      decks: 0.055,         // of the open decks of a car park
      glassRoof: 0.16,      // of a lit greenhouse, seen from above
      floor: 3.5, bay: 3.3, // m: storey height, window bay
      warm: '#ffcf96', cool: '#dfe9ff',
    },
  },

  traffic: {
    classes: [
      { density: 58, speed: [24, 31], lanes: 3 },  // motorway (per carriageway): the A4 on a December evening
      { density: 16, speed: [14, 20], lanes: 2 },
      { density: 11, speed: [9, 15], lanes: 2 },
      { density: 5, speed: [8, 13], lanes: 1 },
    ],
    jam: 0.5,
    pool: { gain: 0.05, radius: 4.5, ahead: 13, range: 2600 },
  },

  // The cab: a ring of outward-leaning glass under a dark ceiling, a desk of screens below it.
  tower: {
    sides: 12, radius: 5.6,   // the glass ring at sill height (m)
    lean: 15,                 // deg the glass leans outward
    sill: -0.95, head: 1.5,   // m relative to the eye: sill of the glass (the desk reaches it), head of the glass
    floor: -1.72,
    desk: 0.85, eave: 1.1,    // m: depth of the desk, overhang of the roof
    mullion: 0.04,            // m, width of the posts between the panes
    screens: 0.022,           // radiance of what glows on the desk
  },

  // The airfield at work (airport.js). South-westerly wind: landing 18R and 18C, taking
  // off from 24 and 18L.
  airport: {
    landing: [
      { runway: '18R', every: 150, share: [0.45, 0.4, 0.15] },   // s between arrivals; shares of [medium, heavy, regional]
      { runway: '18C', every: 190, share: [0.6, 0.2, 0.2] },
    ],
    departing: ['24', '18L'],
    warmup: 1500,        // s the field has been running when the piece opens
    turnaround: [240, 620], // s an aircraft stays at its stand
    parked: 0.42,        // share of the stands that hold an aircraft for the night
    glide: 3.0, finalLength: 26000,
    taxiSpeed: 13, turnSpeed: 6, laneSpeed: 7, pushSpeed: 1.8,
    separation: 95,      // m kept behind the aircraft ahead
    landingGain: 46, taxiGain: 16, navGain: 6, strobeGain: 46, beaconGain: 15, logoGain: 2.6, cabinGain: 0.7,
    pool: { gain: 0.11, radius: 9, ahead: 26 },   // the taxi light on the pavement
    // tugs, buses, follow-me cars on the apron roads: one per `every` metres of road
    vehicles: { every: 260, speed: [5, 10], beacon: 5.5, head: 2.2, tail: 0.8 },
    body: 4.2,           // a white aircraft under the floodlights: this much lighter than the pavement
    // [name, length, wingspan, tail height (m), approach speed (m/s), cabin windows per side]
    types: [
      ['medium', 38, 35, 12.2, 70, 26],
      ['heavy', 68, 62, 17.5, 74, 44],
      ['regional', 34, 28, 10.4, 66, 20],
    ],
    // tail colours of the logo lights: mostly one airline's blue here
    liveries: [['#62b6ff', 0.5], ['#f4f6ff', 0.24], ['#ff8a2a', 0.1], ['#3ddc6a', 0.08], ['#ffd23a', 0.08]],
  },

  post: { bloomStrength: 0.034 },
};
