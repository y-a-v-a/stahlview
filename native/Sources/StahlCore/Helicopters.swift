// Two helicopters over the basin, as there always are — a transcription of src/helicopters.js.
//
//  · The patrol: a police helicopter working the flats below the house. It circles a
//    spot for a minute or two with its searchlight on the ground — a thin needle of
//    light through the haze, ending in a small bright patch that wanders over streets
//    and roofs — then moves on to the next call.
//  · The circuit: a tour or news helicopter on a long loop along the hills, out to
//    downtown and back over the flats, passing close by the house once a lap.
//
// Positions are closed forms of the clock (so a fixed clock freezes them like everything
// else). The lights are points drawn with the aircraft's; the beam is one eye-facing quad;
// the patch on the ground is not drawn at all: the terrain and the building bodies are lit
// by it (searchLight in the shaders), so it lies over roofs and walls as it should.
import Foundation
import simd

/// A corner of the searchlight beam: scene position, then (u, v): −1…1 across, 0 at the lamp, 1 at the ground. 20 bytes.
public struct BeamVertex: Equatable {
    public var x, y, z: Float
    public var u, v: Float
    public init(x: Float, y: Float, z: Float, u: Float, v: Float) { self.x = x; self.y = y; self.z = z; self.u = u; self.v = v }
}

public struct HelicopterFrame {
    /// `HelicopterSystem.lightCount` light points (the patrol's six, then the circuit's)
    public var lights: [AircraftVertex]
    /// the searchlight's patch on the ground: x, z (scene), radius (m), gain
    public var search: SIMD4<Float>
    public var searchColor: SIMD3<Float>
    public var beamVisible: Bool
    /// a triangle strip: lamp left, lamp right, ground left, ground right
    public var beam: [BeamVertex]
    /// beam color × gain; width at the ground / width at the lamp
    public var beamColor: SIMD3<Float>
    public var beamTaper: Float
}

public struct HelicopterSystem {
    static let lightsPer = 6 // red nav, green nav, white tail, red beacon, white strobe, search / landing light
    public static let lightCount = 2 * lightsPer

    public struct Position { public var e, n, alt: Double; var ce = 0.0, cn = 0.0, rho = 0.0 }

    // the patrol's schedule: [dwell at station 0][transit][dwell at station 1]… and around again
    struct Station { var e, n, dwell, z: Double }
    let stations: [Station]
    let legs: [Double]
    let cycle: Double
    // the circuit: a closed Catmull-Rom curve through the waypoints, flown at constant speed
    let pts: [SIMD3<Double>]
    let cum: [Double]
    let terrain: Terrain
    let cRed, cGreen, cWhite, cSearch: SIMD3<Double>

    static func smooth(_ v: Double) -> Double { let x = min(1, max(0, v)); return x * x * x * (x * (x * 6 - 15) + 10) }
    static func sstep(_ a: Double, _ b: Double, _ v: Double) -> Double { let x = min(1, max(0, (v - a) / (b - a))); return x * x * (3 - 2 * x) }
    /// JS `%` kept positive
    static func mod(_ a: Double, _ m: Double) -> Double { (a.truncatingRemainder(dividingBy: m) + m).truncatingRemainder(dividingBy: m) }

    public init(terrain: Terrain) {
        typealias H = CONFIG.helicopters
        self.terrain = terrain
        let st = H.patrol.stations.map { Station(e: $0.e, n: $0.n, dwell: $0.dwell, z: terrain.height($0.e, $0.n)) }
        stations = st
        legs = st.indices.map { i in
            let a = st[i], b = st[(i + 1) % st.count]
            return trafficJSHypot(b.e - a.e, b.n - a.n) / H.patrol.transitSpeed
        }
        var c = 0.0
        for i in st.indices { c += st[i].dwell + legs[i] }
        cycle = c

        let W = H.circuit.waypoints, K = W.count, SUB = 160
        var p: [SIMD3<Double>] = []
        for i in 0..<K {
            let p0 = W[(i + K - 1) % K], p1 = W[i], p2 = W[(i + 1) % K], p3 = W[(i + 2) % K]
            for s in 0..<SUB {
                let t = Double(s) / Double(SUB), t2 = t * t, t3 = t2 * t
                var q = SIMD3<Double>()
                for k in 0..<3 {
                    q[k] = 0.5 * (2 * p1[k] + (p2[k] - p0[k]) * t + (2 * p0[k] - 5 * p1[k] + 4 * p2[k] - p3[k]) * t2 + (3 * p1[k] - p0[k] - 3 * p2[k] + p3[k]) * t3)
                }
                p.append(q)
            }
        }
        var cu = [0.0]
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            cu.append(cu[i] + trafficJSHypot(b.x - a.x, b.y - a.y))
        }
        pts = p; cum = cu
        typealias P = CONFIG.palette
        cRed = LightsJS.srgbHexToLinearDouble(P.navRed); cGreen = LightsJS.srgbHexToLinearDouble(P.navGreen)
        cWhite = LightsJS.srgbHexToLinearDouble(P.strobe); cSearch = LightsJS.srgbHexToLinearDouble(H.searchColor)
    }

    public func patrol(at time: Double) -> Position {
        typealias H = CONFIG.helicopters.patrol
        let omega = H.orbitSpeed / H.radius
        let RAMP = 26.0 // s to spiral out of / into the orbit
        var t = HelicopterSystem.mod(time + H.offset, cycle)
        var ce = 0.0, cn = 0.0, cz = 0.0, rho = 0.0
        for i in stations.indices {
            let a = stations[i], b = stations[(i + 1) % stations.count]
            if t < a.dwell {
                ce = a.e; cn = a.n; cz = a.z
                rho = HelicopterSystem.smooth(t / RAMP) * HelicopterSystem.smooth((a.dwell - t) / RAMP)
                break
            }
            t -= a.dwell
            if t < legs[i] {
                let f = HelicopterSystem.smooth(t / legs[i])
                ce = a.e + (b.e - a.e) * f; cn = a.n + (b.n - a.n) * f; cz = a.z + (b.z - a.z) * f
                break
            }
            t -= legs[i]
        }
        let th = omega * time
        return Position(e: ce + rho * H.radius * cos(th), n: cn + rho * H.radius * sin(th),
                        alt: cz + H.height + 25 * (1 - rho), // a little higher on the way to the next call
                        ce: ce, cn: cn, rho: rho)
    }

    public func circuit(at time: Double) -> Position {
        typealias H = CONFIG.helicopters.circuit
        let total = cum[pts.count]
        let s = HelicopterSystem.mod((time + H.offset) * H.speed, total)
        var lo = 0, hi = pts.count
        while hi - lo > 1 { let mid = (lo + hi) >> 1; if cum[mid] <= s { lo = mid } else { hi = mid } }
        let a = pts[lo], b = pts[(lo + 1) % pts.count]
        let f = (s - cum[lo]) / max(cum[lo + 1] - cum[lo], 1e-6)
        return Position(e: a.x + (b.x - a.x) * f, n: a.y + (b.y - a.y) * f, alt: a.z + (b.z - a.z) * f)
    }

    /// helicopters.js `update(time, camera)`. `eye` is the camera in scene coordinates;
    /// `focal` (px per radian) and `pixelRatio` keep the beam from getting thinner than a pixel;
    /// `lightsVisibility` is the eye's adaptation (SkyState).
    public func frame(at time: Double, eye: SIMD3<Double>, focal: Double, pixelRatio: Double, lightsVisibility: Double) -> HelicopterFrame {
        typealias H = CONFIG.helicopters
        typealias S = CONFIG.helicopters.patrol
        let sstep = HelicopterSystem.sstep
        let PER = HelicopterSystem.lightsPer
        var out = [AircraftVertex](repeating: .off, count: HelicopterSystem.lightCount)
        func set(_ i: Int, _ e: Double, _ n: Double, _ alt: Double, _ c: SIMD3<Double>, _ gain: Double, _ s: Double) {
            out[i] = AircraftVertex(x: Float(e), y: Float(alt), z: Float(-n),
                                    r: Float(c.x * gain), g: Float(c.y * gain), b: Float(c.z * gain), sigma: Float(s))
        }
        let camE = CONFIG.camera.position.e, camN = CONFIG.camera.position.n
        // nav lights as seen from the house: red on the left, green on the right, white astern
        func navLights(_ first: Int, _ p: Position, _ he: Double, _ hn: Double, _ seed: Double) -> Double {
            let dx = camE - p.e, dn = camN - p.n
            var dl = trafficJSHypot(dx, dn); if dl == 0 { dl = 1 }
            let ce = dx / dl, cn = dn / dl
            let ahead = he * ce + hn * cn            // cos of the eye's bearing off the nose
            let onLeft = -hn * ce + he * cn          // > 0: the eye is on the port side
            let fore = sstep(-0.42, -0.26, ahead)
            set(first, p.e - hn * 1.5, p.n + he * 1.5, p.alt, cRed, H.navGain * fore * sstep(-0.12, 0.12, onLeft), 1.2)
            set(first + 1, p.e + hn * 1.5, p.n - he * 1.5, p.alt, cGreen, H.navGain * fore * sstep(-0.12, 0.12, -onLeft), 1.2)
            set(first + 2, p.e - he * 6, p.n - hn * 6, p.alt + 0.5, cWhite, H.navGain * 0.8 * (1 - fore), 1.2)
            // red anti-collision beacon, an incandescent pulse about 45 times a minute
            let b = (time * 0.76 + seed).truncatingRemainder(dividingBy: 1)
            set(first + 3, p.e, p.n, p.alt + 1.5, cRed, H.beaconGain * sstep(0, 0.06, b) * (1 - sstep(0.1, 0.22, b)), 1.5)
            // white strobe, one sharp flash a little out of step with the beacon
            let s = (time * 0.83 + seed * 1.7).truncatingRemainder(dividingBy: 1)
            set(first + 4, p.e - he * 5, p.n - hn * 5, p.alt + 1, cWhite, H.strobeGain * (s < 0.045 ? 1 : 0), 1.6)
            return ahead
        }
        func heading(_ path: (Double) -> Position) -> (Double, Double) {
            let a = path(time - 0.4), b = path(time + 0.4)
            let de = b.e - a.e, dn = b.n - a.n
            var l = trafficJSHypot(de, dn); if l == 0 { l = 1 }
            return (de / l, dn / l)
        }

        // ---- the patrol ----
        let p = patrol(at: time)
        let (he, hn) = heading(patrol(at:))
        _ = navLights(0, p, he, hn, 0.13)
        // the searchlight is on while it circles, and now and then goes dark for a while
        let on = sstep(0.3, 0.7, p.rho) * sstep(-0.9, -0.72, sin(time * 0.043 + 0.6))
        // where it points: around the middle of the orbit, sweeping as the observer searches
        let te = p.ce + S.sweep * (0.62 * sin(time * 0.23 + 1.3) + 0.38 * sin(time * 0.71 + 0.4))
        let tn = p.cn + S.sweep * (0.62 * sin(time * 0.19 + 4.1) + 0.38 * sin(time * 0.83 + 2.2))
        let tz = terrain.height(te, tn)
        // the lamp itself, seen from the side; a glare when the beam swings toward the house
        let axis = SIMD3(te - p.e, tz - p.alt, -(tn - p.n))
        var len = simd_length(axis); if len == 0 { len = 1 }
        let toEye = SIMD3(eye.x - p.e, eye.y - p.alt, eye.z + p.n)
        var dEye = simd_length(toEye); if dEye == 0 { dEye = 1 }
        let align = max(0, simd_dot(axis, toEye) / (len * dEye))
        set(5, p.e, p.n, p.alt - 1.2, cSearch, on * (S.lampGain + S.glareGain * pow(align, 24)), 2.2)
        let visible = on > 0.002
        var beam = [BeamVertex](repeating: BeamVertex(x: 0, y: 0, z: 0, u: 0, v: 0), count: 4)
        var taper = 1.0
        var beamCol = SIMD3<Double>()
        if visible {
            // half-widths: the lamp's, and the patch's — never thinner on screen than a pixel or so
            let px = 0.9 * pixelRatio / focal
            let w0 = max(S.lampRadius, px * dEye), w1 = max(S.spotRadius * 0.7, px * dEye)
            let c = simd_cross(axis, toEye)
            let cl = simd_length(c)
            let side = cl > 0 ? c / cl : SIMD3(0, 0, 0)
            let y0 = p.alt - 1.2
            func v(_ x: Double, _ y: Double, _ z: Double, _ u: Float, _ vv: Float) -> BeamVertex { BeamVertex(x: Float(x), y: Float(y), z: Float(z), u: u, v: vv) }
            beam = [
                v(p.e - side.x * w0, y0 - side.y * w0, -p.n - side.z * w0, -1, 0),
                v(p.e + side.x * w0, y0 + side.y * w0, -p.n + side.z * w0, 1, 0),
                v(te - side.x * w1, tz - side.y * w1, -tn - side.z * w1, -1, 1),
                v(te + side.x * w1, tz + side.y * w1, -tn + side.z * w1, 1, 1),
            ]
            taper = w1 / w0
            // the beam is seen by the haze it lights: brightness per unit of width falls as the
            // cone widens (and a needle drawn wider than it is, is drawn fainter)
            let g = S.beamGain * on * (S.lampRadius / w0) * max(lightsVisibility, 0.3)
            beamCol = cSearch * g
        }

        // ---- the circuit ----
        let c = circuit(at: time)
        let (ce, cn) = heading(circuit(at:))
        let ahead = navLights(PER, c, ce, cn, 0.61)
        // landing light: on, pointing ahead — bright only when it comes toward the house
        set(PER + 5, c.e + ce * 2, c.n + cn * 2, c.alt - 1, cWhite, H.circuit.landingGain * (0.04 + 0.96 * pow(max(ahead, 0), 5)), 2.4)

        return HelicopterFrame(lights: out,
                               search: SIMD4(Float(te), Float(-tn), Float(S.spotRadius), Float(on * S.spotGain)),
                               searchColor: SIMD3(Float(cSearch.x), Float(cSearch.y), Float(cSearch.z)),
                               beamVisible: visible, beam: beam,
                               beamColor: SIMD3(Float(beamCol.x), Float(beamCol.y), Float(beamCol.z)), beamTaper: Float(taper))
    }
}
