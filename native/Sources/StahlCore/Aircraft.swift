// The evening string of pearls: LAX arrivals on the 3° glideslope from the east, plus one
// departure climbing out over the ocean — a transcription of src/aircraft.js. A handful of
// points recomputed on the CPU each frame; all arithmetic in double as in JS, stored as float32.
import Foundation

public struct AircraftSystem {
    static let arrivals = 8
    static let lightsPer = 5   // landing, red nav, green nav, strobe, beacon
    static let departures = 1
    public static let lightCount = 45    // (8 arrivals + 1 departure) × 5 lights

    static let rEarth = 6371008.8

    struct Runway { var e, n, z: Double }
    let runways: [Runway]
    let fwd: (e: Double, n: Double)        // direction of landing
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
        fwd = (sin(hdg), cos(hdg))
        runways = A.thresholds.map { t in
            let (e, n) = toLocal(t.lat, t.lon)
            return Runway(e: e, n: n, z: terrain.height(e, n))
        }
        tanGlide = tan(A.glide * Double.pi / 180)
        typealias P = CONFIG.palette
        cLand = aircraftHexToLinear(P.aircraftLanding); cRed = aircraftHexToLinear(P.navRed)
        cGreen = aircraftHexToLinear(P.navGreen); cStrobe = aircraftHexToLinear(P.strobe)
    }

    /// aircraft.js `points.update(time)`: exactly `lightCount` entries; slots that are off are
    /// `AircraftVertex.off`; r, g, b = linear color × gain.
    public func lights(at time: Double) -> [AircraftVertex] {
        typealias A = CONFIG.aircraft
        let NARR = AircraftSystem.arrivals, PER = AircraftSystem.lightsPer
        var out = [AircraftVertex](repeating: .off, count: AircraftSystem.lightCount)
        func set(_ slot: Int, _ k: Int, _ e: Double, _ n: Double, _ alt: Double, _ c: SIMD3<Double>, _ gain: Double, _ s: Double) {
            out[slot * PER + k] = AircraftVertex(x: Float(e), y: Float(alt), z: Float(-n),
                                                 r: Float(c.x * gain), g: Float(c.y * gain), b: Float(c.z * gain), sigma: Float(s))
        }
        func off(_ slot: Int) { for k in 0..<PER { out[slot * PER + k] = .off } }
        let camE = 0.0, camN = 0.0

        let cycle = Double(NARR) * A.spacing
        for s in 0..<NARR {
            let rw = runways[s % 2]
            // distance to go before the threshold; negative = rolling out on the runway
            let x = cycle - (time * A.speed + Double(s) * A.spacing + Double(s % 2) * 1700).truncatingRemainder(dividingBy: cycle) - 3000
            if x > 62000 { off(s); continue }
            let roll = max(-x, 0)
            let along = x > 0 ? x : -roll * (1 - min(roll / 5000, 1) * 0.5)
            let e = rw.e - fwd.e * along, n = rw.n - fwd.n * along
            let alt = rw.z + 18 + max(x, 0) * tanGlide
            // brightness lobe of the landing lights: they point down the approach path
            let toCam = (camE - e, camN - n)
            let dl = trafficJSHypot(toCam.0, toCam.1)
            let dot = (toCam.0 * fwd.e + toCam.1 * fwd.n) / dl
            let lobe = 0.38 + 0.62 * pow(max(dot, 0), 1.5)
            let fadeIn = min(1, (62000 - x) / 6000)
            let landingOn = x > -2500 ? 1 : max(0, 1 - (-2500 - x) / 1500)
            set(s, 0, e, n, alt, cLand, A.landingGain * lobe * fadeIn * landingOn, 5)
            // wingtips: ±18 m perpendicular to the track (left wing red)
            let le = -fwd.n, ln = fwd.e
            set(s, 1, e + le * 18, n + ln * 18, alt, cRed, A.navGain * fadeIn, 1.6)
            set(s, 2, e - le * 18, n - ln * 18, alt, cGreen, A.navGain * fadeIn, 1.6)
            // white strobes: double flash ~1 Hz once within ~20 km
            let ph = (time + Double(s) * 0.37).truncatingRemainder(dividingBy: 1.1)
            let strobe: Double = (ph < 0.05 || (ph > 0.16 && ph < 0.21)) && x < 20000 && x > -800 ? 1 : 0
            set(s, 3, e, n, alt + 2, cStrobe, A.strobeGain * strobe * fadeIn, 2.0)
            // red anti-collision beacon on the belly, slower
            let bph = (time * 0.8 + Double(s) * 0.21).truncatingRemainder(dividingBy: 1)
            set(s, 4, e, n, alt - 3, cRed, A.navGain * 2.2 * (bph < 0.12 ? 1 : 0) * fadeIn, 1.8)
        }
        // One departure: rolling west off 25R and climbing out over the bay, every ~4 min.
        let dslot = NARR
        let T = 240.0, td = time.truncatingRemainder(dividingBy: T)
        if td < 170 {
            let rw = runways[0]
            let dist = 2400 + td * 85                // m from the threshold, westwards
            let climb = max(0, dist - 2400 - 1500) * 0.11
            let e = rw.e + fwd.e * dist, n = rw.n + fwd.n * dist - max(0, dist - 9000) * 0.25
            let alt = rw.z + 10 + climb
            let fade = min(1, td / 3) * min(1, (170 - td) / 20)
            set(dslot, 0, e, n, alt, cLand, A.landingGain * 0.18 * fade * max(0, 1 - td / 40), 4)
            set(dslot, 1, e - fwd.n * 18, n + fwd.e * 18, alt, cRed, A.navGain * fade, 1.6)
            set(dslot, 2, e + fwd.n * 18, n - fwd.e * 18, alt, cGreen, A.navGain * fade, 1.6)
            let ph = time.truncatingRemainder(dividingBy: 1.1)
            set(dslot, 3, e, n, alt + 2, cStrobe, A.strobeGain * ((ph < 0.05 || (ph > 0.16 && ph < 0.21)) ? 1 : 0) * fade, 2.0)
            set(dslot, 4, e, n, alt - 3, cRed, A.navGain * 2.2 * ((time * 0.8).truncatingRemainder(dividingBy: 1) < 0.12 ? 1 : 0) * fade, 1.8)
        } else { off(dslot) }
        return out
    }
}

/// sRGB hex → linear RGB in double precision, exactly as three.js' Color (setHex + SRGBToLinear).
private func aircraftHexToLinear(_ hex: String) -> SIMD3<Double> {
    var s = hex
    if s.hasPrefix("#") { s.removeFirst() }
    let v = UInt32(s, radix: 16) ?? 0
    func lin(_ c: UInt32) -> Double {
        let x = Double(c) / 255
        return x < 0.04045 ? x * 0.0773993808 : pow(x * 0.9478672986 + 0.0521327014, 2.4)
    }
    return SIMD3(lin((v >> 16) & 255), lin((v >> 8) & 255), lin(v & 255))
}
