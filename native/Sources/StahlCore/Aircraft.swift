// The evening strings of pearls: LAX arrivals on the 3° glideslope from the east, one
// string to each of the two runway complexes, flown side by side as the real parallel
// approaches are, plus departures climbing out over the ocean — a transcription of
// src/aircraft.js. A handful of points recomputed on the CPU each frame; all arithmetic in
// double as in JS, stored as float32. The helicopters (Helicopters.swift) add their lights
// to the same draw.
import Foundation

public struct AircraftSystem {
    static let lightsPer = 5   // landing, red nav, green nav, strobe, beacon
    /// (6 + 7 arrivals + 2 departures) × 5 lights
    public static let lightCount = (CONFIG.aircraft.streams.reduce(0) { $0 + $1.count } + CONFIG.aircraft.departures.count) * lightsPer
    static let visible = 62000.0 // m of final approach drawn; an arrival fades in at its far end

    static let rEarth = 6371008.8

    struct Stream { var e, n, z: Double; var speed, spacing, phase, cycle: Double; var count, first: Int }
    struct Departure { var e, n, z: Double; var stream: Int; var period, offset, turn: Double; var first: Int }
    let streams: [Stream]
    let departures: [Departure]
    let fwd: (e: Double, n: Double)        // direction of landing
    let left: (e: Double, n: Double)       // to the pilot's left (south, landing west)
    let tanGlide: Double
    // linear colors in double, as three.js' Color gives them to JS
    let cLand, cRed, cGreen, cStrobe: SIMD3<Double>

    public init(meta: Meta, terrain: Terrain) {
        typealias A = CONFIG.aircraft
        let o = meta.origin
        func toLocal(_ lat: Double, _ lon: Double) -> (Double, Double) {
            ((lon - o.lon) * cos(o.lat * Double.pi / 180) * AircraftSystem.rEarth * Double.pi / 180,
             (lat - o.lat) * AircraftSystem.rEarth * Double.pi / 180)
        }
        let hdg = A.runwayHeading * Double.pi / 180
        let f = (e: sin(hdg), n: cos(hdg))
        fwd = f
        left = (-f.n, f.e)
        var first = 0
        var st: [Stream] = []
        for s in A.streams {
            let (e, n) = toLocal(s.lat, s.lon)
            st.append(Stream(e: e, n: n, z: terrain.height(e, n), speed: s.speed, spacing: s.spacing, phase: s.phase,
                             cycle: Double(s.count) * s.spacing, count: s.count, first: first))
            first += s.count * AircraftSystem.lightsPer
        }
        streams = st
        var dp: [Departure] = []
        for d in A.departures {
            let rw = st[d.stream]
            // the inner runway of the complex: `side` metres to the left of the arrivals' centreline
            dp.append(Departure(e: rw.e + left.e * d.side, n: rw.n + left.n * d.side, z: rw.z, stream: d.stream,
                                period: d.period, offset: d.offset, turn: d.turn, first: first))
            first += AircraftSystem.lightsPer
        }
        departures = dp
        tanGlide = tan(A.glide * Double.pi / 180)
        typealias P = CONFIG.palette
        cLand = LightsJS.srgbHexToLinearDouble(P.aircraftLanding); cRed = LightsJS.srgbHexToLinearDouble(P.navRed)
        cGreen = LightsJS.srgbHexToLinearDouble(P.navGreen); cStrobe = LightsJS.srgbHexToLinearDouble(P.strobe)
    }

    /// aircraft.js `update(time)`: exactly `lightCount` entries; slots that are off are
    /// `AircraftVertex.off`; r, g, b = linear color × gain.
    public func lights(at time: Double) -> [AircraftVertex] {
        typealias A = CONFIG.aircraft
        let PER = AircraftSystem.lightsPer, VISIBLE = AircraftSystem.visible
        var out = [AircraftVertex](repeating: .off, count: AircraftSystem.lightCount)
        func set(_ i: Int, _ e: Double, _ n: Double, _ alt: Double, _ c: SIMD3<Double>, _ gain: Double, _ s: Double) {
            out[i] = AircraftVertex(x: Float(e), y: Float(alt), z: Float(-n),
                                    r: Float(c.x * gain), g: Float(c.y * gain), b: Float(c.z * gain), sigma: Float(s))
        }
        // one aircraft's five lights. (le, ln): unit vector to its left
        func plane(_ first: Int, _ seed: Double, _ e: Double, _ n: Double, _ alt: Double, _ landing: Double, _ fade: Double, _ strobeOn: Bool) {
            let le = left.e, ln = left.n
            set(first, e, n, alt, cLand, landing, 5)
            // wingtips, ±18 m (left wing red)
            set(first + 1, e + le * 18, n + ln * 18, alt, cRed, A.navGain * fade, 1.6)
            set(first + 2, e - le * 18, n - ln * 18, alt, cGreen, A.navGain * fade, 1.6)
            // white strobes: a double flash about once a second
            let ph = (time + seed * 0.37).truncatingRemainder(dividingBy: 1.1)
            let strobe: Double = (ph < 0.05 || (ph > 0.16 && ph < 0.21)) && strobeOn ? 1 : 0
            set(first + 3, e, n, alt + 2, cStrobe, A.strobeGain * strobe * fade, 2.0)
            // red anti-collision beacon on the belly, slower
            let bph = (time * 0.8 + seed * 0.21).truncatingRemainder(dividingBy: 1)
            set(first + 4, e, n, alt - 3, cRed, A.navGain * 2.2 * (bph < 0.12 ? 1 : 0) * fade, 1.8)
        }
        let camE = CONFIG.camera.position.e, camN = CONFIG.camera.position.n

        for (si, st) in streams.enumerated() {
            for s in 0..<st.count {
                let first = st.first + s * PER
                // distance to go before the threshold; negative = rolling out on the runway
                let x = st.cycle - (time * st.speed + (Double(s) + st.phase) * st.spacing).truncatingRemainder(dividingBy: st.cycle) - 3000
                if x > VISIBLE { continue }
                let roll = max(-x, 0)
                let along = x > 0 ? x : -roll * (1 - min(roll / 5000, 1) * 0.5)
                let e = st.e - fwd.e * along, n = st.n - fwd.n * along
                // the flare: the last 15 m of height are given up gently
                let alt = st.z + 4 + max(x, 0) * tanGlide + 14 * min(1, max(x, 0) / 400)
                // brightness lobe of the landing lights: they point down the approach path
                let dl = trafficJSHypot(camE - e, camN - n)
                let dot = ((camE - e) * fwd.e + (camN - n) * fwd.n) / dl
                let lobe = 0.38 + 0.62 * pow(max(dot, 0), 1.5)
                let fadeIn = min(1, (VISIBLE - x) / 6000)
                let landingOn = x > -2500 ? 1 : max(0, 1 - (-2500 - x) / 1500)
                plane(first, Double(s) + Double(si) * 3.3, e, n, alt, A.landingGain * lobe * fadeIn * landingOn, fadeIn, x < 20000 && x > -800)
            }
        }
        // Departures: rolling west off the inner runway and climbing out over the bay.
        for dp in departures {
            let td = (time + dp.offset).truncatingRemainder(dividingBy: dp.period)
            if td >= 170 { continue }
            let dist = 2400 + td * 85                // m from the arrival threshold, westwards
            let climb = max(0, dist - 2400 - 1500) * 0.11
            // past the shoreline it turns away, to the south or the north
            let turn = max(0, dist - 9000) * dp.turn
            let e = dp.e + fwd.e * dist + left.e * turn, n = dp.n + fwd.n * dist + left.n * turn
            let alt = dp.z + 10 + climb
            let fade = min(1, td / 3) * min(1, (170 - td) / 20)
            plane(dp.first, Double(dp.stream) * 5.1 + 0.5, e, n, alt, A.landingGain * 0.18 * fade * max(0, 1 - td / 40), fade, true)
        }
        return out
    }
}
