// Art direction lives here — a faithful transcription of src/config.js.
// Everything is in scene-linear units unless noted; colors given as sRGB hex strings
// are linearized with `srgbHexToLinear`.
import Foundation
import simd

public typealias V3 = SIMD3<Float>

public enum CONFIG {
    public enum timeline {
        public static let sunStart: Double = 1.0       // deg, last gold on the horizon
        public static let sunEnd: Double = -18.0       // deg, astronomical night
        public static let duration: Double = 90        // s of autoplay from t=0 to t=1, then rest in full night
        /// t → sun elevation; the blue hour (−2°…−8°) gets the most time
        public static let keys: [(t: Double, el: Double)] = [(0, 1.0), (0.12, -1), (0.55, -7.8), (0.8, -12.5), (1, -18)]
        // Dec 1 at the house. Used for the sun/moon/star geometry and the clock.
        public static let latitude: Double = 34.1004
        public static let longitude: Double = -118.3702
        public static let declination: Double = -21.8  // sun declination on Dec 1
        public static let solarNoonMinutes: Double = 11 * 60 + 42.5 // local standard time of solar noon
        public static let moonLag: Double = 22, moonDeclination: Double = -28.5 // a young waxing crescent low in the WSW
        public static let venusLag: Double = 31, venusDeclination: Double = -24.5
    }

    public enum camera {
        public static let eyeHeight: Double = 2.2      // m above the DEM ground at the origin (slab + eye)
        public static let position: (e: Double, n: Double) = (4.2, -11.5) // inside the living room, ~3 m back from the south glass
        public static let fov: Double = 38, heading: Double = 168, pitch: Double = -4.5
        public static let headingMin: Double = 95, headingMax: Double = 290, pitchMin: Double = -25, pitchMax: Double = 12
        public static let fovMin: Double = 9, fovMax: Double = 55
        public static let near: Double = 2, far: Double = 260000
        public static let sway: Double = 0.035         // m of idle positional sway
        /// drift mode (D): the view wanders slowly on its own. [centre, amplitude] in deg for
        /// heading and pitch, [tightest, widest] for the fov; speeds are upper limits.
        public enum drift {
            public static let heading: (Double, Double) = (178, 62)
            public static let pitch: (Double, Double) = (-5.5, 3.2)
            public static let fov: (Double, Double) = (13, 44)
            public static let panSpeed: Double = 0.011  // of the vertical fov per second
            public static let zoomSpeed: Double = 0.012 // fraction of the fov per second
            public static let pull: Double = 0.04       // 1/s, how eagerly the view closes on its wandering target
            public static let inertia: Double = 3.5     // s, low-pass on the drift velocity
            public static let hold: Double = 4          // s of rest after the user lets go
        }
    }

    public enum earth {
        public static let radius: Double = 6371000
        public static let refraction: Double = 0.13
        /// y drops by d²·curv
        public static let curv: Double = 1 / (2 * radius * (1 - refraction))
    }

    public struct SkyKey {
        public var el: Double
        public var zenith, horizon, sunGlow, belt, shadow: V3
        public var shadowH: Float
        public var pollution: V3
    }

    /// Sky keyframes indexed by sun elevation (deg). Values are display-referred
    /// linear radiance (exposure adaptation is baked into these + lightsVisibility).
    public enum sky {
        public static let keys: [SkyKey] = [
            //      el,  zenith,                         horizon (away),               sunGlow,                    belt (pink),               earth shadow,               shadowH, pollution
            SkyKey(el: 2.0, zenith: V3(0.055, 0.135, 0.420), horizon: V3(0.400, 0.285, 0.285), sunGlow: V3(1.70, 0.80, 0.32), belt: V3(0.40, 0.22, 0.30), shadow: V3(0.13, 0.14, 0.22), shadowH: 0.000, pollution: V3(0.000, 0.000, 0.000)),
            SkyKey(el: 0.0, zenith: V3(0.044, 0.100, 0.330), horizon: V3(0.320, 0.215, 0.255), sunGlow: V3(1.55, 0.60, 0.21), belt: V3(0.44, 0.22, 0.31), shadow: V3(0.10, 0.11, 0.19), shadowH: 0.012, pollution: V3(0.000, 0.000, 0.000)),
            SkyKey(el: -2.0, zenith: V3(0.030, 0.068, 0.225), horizon: V3(0.160, 0.112, 0.170), sunGlow: V3(1.00, 0.34, 0.11), belt: V3(0.30, 0.15, 0.22), shadow: V3(0.062, 0.074, 0.135), shadowH: 0.045, pollution: V3(0.004, 0.002, 0.001)),
            SkyKey(el: -4.0, zenith: V3(0.020, 0.044, 0.150), horizon: V3(0.068, 0.062, 0.115), sunGlow: V3(0.58, 0.19, 0.066), belt: V3(0.11, 0.065, 0.10), shadow: V3(0.036, 0.046, 0.090), shadowH: 0.085, pollution: V3(0.012, 0.007, 0.003)),
            SkyKey(el: -6.0, zenith: V3(0.012, 0.027, 0.095), horizon: V3(0.026, 0.034, 0.080), sunGlow: V3(0.27, 0.090, 0.036), belt: V3(0.025, 0.016, 0.028), shadow: V3(0.022, 0.028, 0.058), shadowH: 0.13, pollution: V3(0.022, 0.012, 0.005)),
            SkyKey(el: -9.0, zenith: V3(0.0068, 0.0140, 0.050), horizon: V3(0.0125, 0.0175, 0.045), sunGlow: V3(0.095, 0.034, 0.017), belt: V3(0.0, 0.0, 0.0), shadow: V3(0.012, 0.016, 0.034), shadowH: 0.20, pollution: V3(0.026, 0.014, 0.006)),
            SkyKey(el: -12.0, zenith: V3(0.0042, 0.0062, 0.0200), horizon: V3(0.0080, 0.0110, 0.0290), sunGlow: V3(0.030, 0.012, 0.008), belt: V3(0.0, 0.0, 0.0), shadow: V3(0.008, 0.010, 0.020), shadowH: 0.26, pollution: V3(0.030, 0.016, 0.0068)),
            SkyKey(el: -15.0, zenith: V3(0.0038, 0.0047, 0.0130), horizon: V3(0.0078, 0.0110, 0.0280), sunGlow: V3(0.008, 0.004, 0.003), belt: V3(0.0, 0.0, 0.0), shadow: V3(0.007, 0.009, 0.018), shadowH: 0.30, pollution: V3(0.032, 0.0165, 0.0068)),
            SkyKey(el: -18.0, zenith: V3(0.0036, 0.0043, 0.0115), horizon: V3(0.0080, 0.0115, 0.0300), sunGlow: V3(0.000, 0.000, 0.000), belt: V3(0.0, 0.0, 0.0), shadow: V3(0.007, 0.009, 0.018), shadowH: 0.30, pollution: V3(0.033, 0.017, 0.0068)),
        ]
        public static let teal = V3(0.00, 0.020, 0.018)   // the thin green-teal band between the warm glow and the blue
        public static let sunDisk = V3(28, 11, 2.6)       // HDR radiance of the setting sun's disk
        public static let moon = V3(4.0, 3.6, 3.1)
        public static let earthshine: Float = 0.004
    }

    /// Lights: how bright the city is relative to the sky as the eye adapts. [sunElevation, visibility]
    public static let lightsVisibility: [(Double, Double)] = [(2, 0.12), (1, 0.16), (0, 0.21), (-1, 0.29), (-2, 0.39), (-3, 0.5), (-4, 0.61), (-6, 0.8), (-8, 0.92), (-10, 0.97), (-12, 1.0), (-18, 1.0)]

    public enum palette {
        public static let sodium = ["#ffa94d", "#ff9d3c", "#ffb25e", "#ffbd70", "#ff9030"]
        public static let sodiumWarmup = "#ff6a5a"   // a just-struck HPS lamp: dim and pinkish
        public static let ledWarm = ["#ffd9a8", "#ffe2b8"]
        public static let ledCool = ["#e4ecff", "#d8e6ff", "#eef2ff"]
        public static let mercury = ["#c8ece2", "#bfe6ee"]
        public static let home = ["#ffc07e", "#ffb46c", "#ffcf98", "#ffa860"]
        public static let tv = "#9fbcff"
        public static let office = ["#ffe4b8", "#ffd9a0", "#f0f2ff", "#e2ecff"]
        public static let accents = ["#ff3fa4", "#2effd6", "#ff2a1a", "#3cff66", "#7a5cff"]
        public static let beacon = "#ff1a0c"
        public static let signalGreen = "#16ff90", signalAmber = "#ffa000", signalRed = "#ff1408"
        public static let runway = "#fff2d8", taxiway = "#2a56ff", apron = "#eef3ff", port = "#ff8a26", sports = "#f2f7ff"
        public static let headlight = "#fff1dc", taillight = "#ff1c0c"
        public static let aircraftLanding = "#ffffff", navRed = "#ff2010", navGreen = "#30ff70", strobe = "#ffffff"
    }

    /// Per kind: (gain = HDR peak of a resolved sprite, sigma = apparent glow size in m)
    public static let kinds: [(gain: Float, sigma: Float)] = [
        (1.25, 1.0), // 0 street_residential — dimmer, warmer: the dark blocks between the boulevards
        (1.45, 1.1), // 1 street_tertiary
        (3.6, 1.5),  // 2 street_secondary — the boulevards: strings of amber pearls
        (4.0, 1.6),  // 3 street_primary
        (4.0, 1.6),  // 4 street_trunk
        (2.6, 1.5),  // 5 freeway_fixture
        (1.0, 1.1),  // 6 commercial
        (0.6, 0.55), // 7 window_tower
        (3.1, 0.8),  // 8 beacon
        (0.75, 0.6), // 9 signal
        (0.55, 0.7), // 10 home
        (0.85, 1.0), // 11 service
        (2.79, 0.8), // 12 runway
        (1.86, 0.7), // 13 taxiway
        (3.72, 2),   // 14 apron
        (5.58, 2.5), // 15 port
        (8.68, 3.5), // 16 sports
    ]

    public enum lights {
        public static let minSigmaPx: Float = 0.6     // px; unresolved lights are drawn this size and dimmed by area
        public static let maxSigmaPx: Float = 1.25    // px at 1080 px of height: near lights are small crisp dabs
        public static let zoomSizeExp: Float = 0.25   // dabs grow as (38°/fov)^this when zooming in
        public static let nearExp: Float = 1.0        // once capped, brightness grows as (true size / cap)^this…
        public static let nearKnee: Float = 3.0       // …compressed by a soft knee (max ≈ 1 + knee)
        // Really close lights are bigger: besides its dab, a lamp nearer than nearGrowStart gets a
        // soft glow that grows as (nearGrowStart / distance)^nearGrowExp times the dab, up to
        // nearGrowMax times, at nearHalo of the dab's brightness.
        public static let nearGrowStart: Float = 1900, nearGrowExp: Float = 0.75, nearGrowMax: Float = 3.4, nearHalo: Float = 0.3
        public static let pairs: Float = 0.1          // fraction of street/shop/home lights drawn as tight pairs
        public static let dabAspect: Float = 0.45     // max elongation of a near dab
        public static let farFalloff: Float = 2.05    // exponent of the area-dimming (2 = physical inverse square)
        public static let lift: Double = 1.5          // m above ground, plus liftPerKm per km of distance
        public static let liftPerKm: Double = 0.25
        public static let irregularity: Float = 0.35  // ± size jitter
        public static let cullRadius: Float = 30      // m: nothing is drawn inside the house
    }

    public enum atmosphere {
        /// Extinction length per channel (m). Blue dies first → distant lights redden.
        public static let extinction = V3(34000, 16500, 7500)
        public static let hazeLength: Double = 9000        // m, aerial perspective of the terrain at dusk (LA haze)
        public static let nightHazeLength: Double = 20000
        public static let groundGlow = V3(0.008, 0.0045, 0.0022) // faint warm ground light under the street lamps at night
        public static let groundAlbedo: Float = 0.052      // sky-lit terrain (dark chaparral)
        public static let cityHaze: Float = 4.0            // in-scattered city light in the low haze over the basin
        public static let horizonFeather: Float = 1.3      // luminous haze hugging the horizon from below
    }

    public enum twinkle {
        public static let amplitude: Float = 0.46     // at very long range
        public static let range: Float = 12000        // m: amplitude = A·(1 − exp(−(d − 500)/range))
        public static let coherent: Float = 0.9       // amplitude of the patch-coherent shimmer at long range
        public static let chroma: Float = 0.22        // fraction of the amplitude that goes to color flicker far away
        public static let shimmerPx: Float = 0.38     // sub-pixel heat-haze displacement near the horizon
        public static let waveScale: Float = 1700     // m, size of the drifting turbulence cells
        public static let wind: (Float, Float) = (0.9, 0.35)
    }

    /// Building bodies: dark masses, not lit architecture.
    public enum buildings {
        public static let albedo: Float = 0.05
        public static let toneVariation: Float = 0.14
        public static let topLight: Float = 0.95
        public static let roofFill: Float = 1.1
        public static let facadeLift: Float = 0.08
        public static let glowHeight: Float = 30
        public static let glowGain: Float = 1.0
        public static let lampFill: Float = 0.85
        public static let sink: Double = 3            // m: walls extend below the lowest ground under the footprint
        public static let chunkSize: Double = 3000    // m: spatial chunks for frustum culling
        public static let skipRadius: Double = 30     // m around the eye: the house itself is modelled separately
        public static let facadeClear: Float = 6      // m: windows/beacons are drawn this far in front of their facade
    }

    public struct TrafficClass {
        public var density: Double  // cars per km per direction
        public var speed: (Double, Double) // m/s
        public var lanes: Int
    }

    public enum traffic {
        public static let classes: [TrafficClass] = [
            TrafficClass(density: 110, speed: (20, 30), lanes: 4), // motorway (per carriageway)
            TrafficClass(density: 13, speed: (10, 15), lanes: 2),  // trunk
            TrafficClass(density: 13, speed: (8, 14), lanes: 2),   // primary
            TrafficClass(density: 6, speed: (8, 13), lanes: 1),    // secondary
        ]
        public static let headGain: Float = 3.2, tailGain: Float = 1.8, sigma: Float = 1.2
        public static let jam: Float = 0.72            // 0..1 strength of the traffic-wave clumping; must stay < 1
        public static let waveLength: (Double, Double) = (1800, 4200) // m: spacing of the traffic waves
        public static let waveSpeed: Double = 5        // m/s: the waves drift backwards through the traffic
        public static let waveMinPath: Double = 600    // m: shorter paths carry no wave
        public static let endFade: Double = 60         // m over which cars fade in and out at the ends of a path
        public static let maxCars: Int = 180000
        /// the road in the headlights, for cars on roads that come within `range` m of the house:
        /// scene-linear peak, half-width of the patch (m), how far ahead of the car it lies (m)
        public enum pool { public static let gain: Float = 0.045, radius: Float = 4.5, ahead: Float = 13, range: Float = 4200 }
        /// The shader clock comes in whole blocks of this many seconds plus a remainder.
        public static let clockBlock: Double = 64
    }

    public struct ArrivalStream {
        public var lat, lon: Double       // runway threshold
        public var speed, spacing: Double // m/s, m
        public var count: Int
        public var phase: Double
    }
    public struct Departure {
        public var stream: Int
        public var side, period, offset, turn: Double
    }

    public enum aircraft {
        public static let glide: Double = 3.0, runwayHeading: Double = 263
        // Two streams of arrivals, flown side by side: one to each runway complex. Each has
        // its own speed and spacing, so the two strings of pearls slide past each other and
        // the picture never repeats. count × spacing must cover the 65 km that are drawn.
        public static let streams: [ArrivalStream] = [
            ArrivalStream(lat: 33.9520, lon: -118.4019, speed: 76, spacing: 11000, count: 6, phase: 0.0),  // 24R, the north complex
            ArrivalStream(lat: 33.9372, lon: -118.3823, speed: 80, spacing: 9300, count: 7, phase: 0.45),  // 25L, the south complex
        ]
        // Departures off the inner runway of a complex (`side` m to the left of its arrivals,
        // seen landing), one every `period` s; past the shoreline they bend away by `turn`.
        public static let departures: [Departure] = [
            Departure(stream: 1, side: -230, period: 240, offset: 0, turn: 0.25),    // 25R, turning south over the bay
            Departure(stream: 0, side: 230, period: 310, offset: 140, turn: -0.10),  // 24L, straight out, then north
        ]
        public static let landingGain: Double = 34, navGain: Double = 3.2, strobeGain: Double = 40
    }

    public enum helicopters {
        public static let navGain: Double = 2.4, beaconGain: Double = 7, strobeGain: Double = 26
        public static let searchColor = "#e6eeff"
        /// The police helicopter: circles each station (e, n in m, dwell in s) with its searchlight
        /// on the ground, then flies on to the next.
        public enum patrol {
            public static let stations: [(e: Double, n: Double, dwell: Double)] = [(450, -2150, 125), (-1500, -3300, 100), (1100, -4700, 130), (2400, -2900, 110)]
            public static let radius: Double = 340, orbitSpeed: Double = 27, transitSpeed: Double = 34 // m, m/s, m/s (mean over a leg)
            public static let height: Double = 215        // m above the ground of the station
            public static let offset: Double = 20         // s: where in its round it is at time 0
            public static let sweep: Double = 130         // m: how far the light wanders from the middle of the orbit
            public static let spotRadius: Double = 13, spotGain: Double = 0.26  // the patch on the ground: m, scene-linear peak
            public static let lampRadius: Double = 0.6, beamGain: Double = 0.36 // the needle in the haze: m at the lamp, peak there
            public static let lampGain: Double = 5, glareGain: Double = 60      // the lamp seen from the side / when it swings our way
        }
        /// The other one: a long loop (e, n, altitude in m above sea level) along the hills,
        /// out to downtown and back over the flats.
        public enum circuit {
            public static let waypoints: [SIMD3<Double>] = [
                SIMD3(-6200, -1700, 520), SIMD3(-2600, -1000, 500), SIMD3(900, -1350, 470), SIMD3(4600, -700, 520),
                SIMD3(8600, -3300, 480), SIMD3(11000, -5900, 520), SIMD3(8200, -8600, 430), SIMD3(3000, -7100, 400), SIMD3(-3600, -5600, 430),
            ]
            public static let speed: Double = 50, offset: Double = 55, landingGain: Double = 26
        }
    }

    /// A police car on a call (Police.swift): only its light bar, and the street flashing with it.
    public enum police {
        public static let classes = [2, 3]             // the road classes it takes: the boulevards
        public static let beat: (e: Double, n: Double, radius: Double) = (500, -3400, 3200) // m: the part of the flats it works
        public static let minLength: Double = 1200     // m of a road inside the beat for it to be worth a run
        public static let period: Double = 130, offset: Double = 40   // s: one call per period, at some moment within it
        public static let speed: Double = 27, duration: Double = 48   // m/s; s with the lights on (less on a short road)
        public static let fade: Double = 1.5           // s: the lights coming on and going off
        public static let rate: Double = 1.35          // red-blue cycles per second
        public static let red = "#ff1808", blue = "#1838ff"
        public static let gain: Double = 10, sigma: Double = 1.4, height: Double = 1.7 // the lamps: peak, glow size (m), m above the road
        public static let washRadius: Double = 24, washGain: Double = 0.16            // the street around it: m, scene-linear peak
    }

    /// What the lamps do to the ground and the walls (LightMap.swift). Deliberately faint: the
    /// city stays a field of lights on black, the streets under them are only just there.
    public enum reflections {
        public static let ground: Float = 0.013       // albedo × gain of the pavement under the lamps
        public static let water: Float = 0.009        // the same light on harbour water and the marina
        public static let facade: Float = 0.017       // on the walls along the street…
        public static let facadeHeight: Float = 13    // …fading up the facade over this height (m)
        public static let roof: Float = 0.007         // spill onto roofs lower than the lamps
        public static let lean: Double = 0.7          // how far the pools reach toward the viewer (forward scattering at grazing angles)
        /// per kind: (irradiance under the lamp, radius σ of its pool in m)
        public static let kinds: [(gain: Double, sigma: Double)] = [
            (0.55, 6.5), // 0 street_residential
            (0.65, 7.0), // 1 street_tertiary
            (1.0, 8.0),  // 2 street_secondary
            (1.1, 8.5),  // 3 street_primary
            (1.1, 8.5),  // 4 street_trunk
            (0.9, 9.0),  // 5 freeway_fixture
            (0.5, 5.0),  // 6 commercial: shop fronts and neon on the sidewalk
            (0, 0),      // 7 window_tower
            (0, 0),      // 8 beacon
            (0, 0),      // 9 signal
            (0.14, 3.5), // 10 home: a porch, a lit window on the lawn
            (0.6, 8.0),  // 11 service: parking lots
            (0.15, 5.0), // 12 runway
            (0.08, 4.0), // 13 taxiway
            (1.3, 22),   // 14 apron
            (1.3, 25),   // 15 port
            (2.2, 40),   // 16 sports (kept apart in the map: the fields go dark when the game ends)
        ]
        /// the two inner levels of the map, (eMin, eMax, nMin, nMax) in m; the third is the whole city
        public static let levels: [(e0: Double, e1: Double, n0: Double, n1: Double)] = [(-3600, 3600, -6600, 600), (-9500, 13500, -22500, 500)]
        public static let sizes = [2048, 2048, 1024]  // texels across each level
        public static let sports = V3(0.9, 1.0, 0.93) // floodlit turf
    }

    public enum house {
        public static let heading: Double = 180        // the direction the main glass wall faces (deg, 0 = north)
        public static let glassDistance: Float = 3.1   // m from the eye to the south glass
        public static let cornerOffset: Float = 4.1    // m to the right of the eye: the west glass (pool side) and the corner column
        public static let eastOffset: Float = 5.0      // m to the left of the eye: the east glass
        public static let backDistance: Float = 12.0   // m behind the eye: where the living wing meets the bedroom wing
        public static let ceiling: Float = 2.75, slabBelowEye: Float = 1.6, overhang: Float = 2.4
        public static let midBeamOverhang = false
        /// pool as rectangles in house-local coordinates relative to the eye: [x0, x1, z0, z1]
        public static let pool: [(Float, Float, Float, Float)] = [(4.2, 14.2, 8.0, 12.0), (6.4, 14.2, 5.7, 8.0)]
    }

    public enum post {
        public static let bloomStrength: Float = 0.03
        public static let bloomRadius: Float = 0.6
        public static let exposure: Float = 1.0
        public static let warmth = V3(1.02, 1.0, 0.98)
        public static let vignette: Float = 0.32
        public static let grain: Float = 0.022
    }
}

/// sRGB hex ("#rrggbb") → linear RGB, as three.js' Color does.
public func srgbHexToLinear(_ hex: String) -> V3 {
    var s = hex
    if s.hasPrefix("#") { s.removeFirst() }
    let v = UInt32(s, radix: 16) ?? 0
    func lin(_ c: UInt32) -> Float {
        let x = Double(c) / 255
        return Float(x < 0.04045 ? x * 0.0773993808 : pow(x * 0.9478672986 + 0.0521327014, 2.4))
    }
    return V3(lin((v >> 16) & 255), lin((v >> 8) & 255), lin(v & 255))
}
