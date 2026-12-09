// A police car on a call: now and then one runs a boulevard below the house with its
// lights on, then switches them off again and is one of the cars — a transcription of
// src/police.js.
//
// There is no car. There are the two lamps of its light bar, red and blue, flashing in
// turn — points drawn with the aircraft's — and what they do to the street: the pavement
// and the walls around it flash with them (policeLight / policeWall in the shaders, laid
// on the ground and the building bodies like the helicopter's searchlight).
//
// Everything is a closed form of the clock (so a fixed clock freezes it like everything
// else): the clock is cut into periods, each with one call; which road, which way, where
// along it and when within the period come from a hash of the period's number.
import Foundation
import simd

public struct PoliceFrame {
    /// `PoliceSystem.lightCount` light points: red, blue
    public var lights: [AircraftVertex]
    /// the light bar on the street around the car: x, z (scene), radius (m), gain
    public var wash: SIMD4<Float>
    public var washColor: SIMD3<Float>
}

public struct PoliceSystem {
    public static let lightCount = 2 // red, blue

    /// A road it may take: its points (e, n as the path file has them, float32), the length up to each, the whole length.
    public struct Route { public var pts: [Float]; public var cum: [Double]; public var len: Double }
    /// Where the car is: position, heading, and how far its lights have come on (0…1).
    public struct Call: Equatable { public var e, n, he, hn, fade: Double }

    public let routes: [Route]
    let terrain: Terrain
    let cRed, cBlue: SIMD3<Double>

    static func sstep(_ a: Double, _ b: Double, _ v: Double) -> Double { let x = min(1, max(0, (v - a) / (b - a))); return x * x * (3 - 2 * x) }

    public init(paths: [TrafficPath], terrain: Terrain) {
        self.terrain = terrain
        routes = PoliceSystem.routes(paths: paths)
        cRed = LightsJS.srgbHexToLinearDouble(CONFIG.police.red)
        cBlue = LightsJS.srgbHexToLinearDouble(CONFIG.police.blue)
    }

    /// The roads it may take: of each path of the right class, the longest stretch inside the
    /// beat (a circle on the flats), if that is long enough to be worth a run.
    public static func routes(paths: [TrafficPath]) -> [Route] {
        typealias C = CONFIG.police
        let be = C.beat.e, bn = C.beat.n, br = C.beat.radius
        var routes: [Route] = []
        for p in paths {
            if !C.classes.contains(min(Int(p.cls), 3)) { continue }
            let n = p.pts.count / 2
            func pt(_ k: Int) -> (e: Double, n: Double) { (Double(p.pts[k * 2]), Double(p.pts[k * 2 + 1])) }
            var best: (first: Int, count: Int, len: Double)?
            var first = -1, len = 0.0
            for k in 0...n {
                let inside = k < n && trafficJSHypot(pt(k).e - be, pt(k).n - bn) < br
                if inside {
                    if first < 0 { first = k; len = 0 } else { len += trafficJSHypot(pt(k).e - pt(k - 1).e, pt(k).n - pt(k - 1).n) }
                } else if first >= 0 {
                    if best == nil || len > best!.len { best = (first, k - first, len) }
                    first = -1
                }
            }
            guard let b = best, b.len >= C.minLength else { continue }
            let pts = Array(p.pts[(b.first * 2)..<((b.first + b.count) * 2)])
            var cum = [0.0]
            for k in 1..<b.count {
                cum.append(cum[k - 1] + trafficJSHypot(Double(pts[k * 2]) - Double(pts[k * 2 - 2]), Double(pts[k * 2 + 1]) - Double(pts[k * 2 - 1])))
            }
            routes.append(Route(pts: pts, cum: cum, len: cum[b.count - 1]))
        }
        return routes
    }

    /// Where the car is at `time`, or nil between calls.
    public func call(at time: Double) -> Call? {
        typealias C = CONFIG.police
        if routes.isEmpty { return nil }
        let T = time + C.offset
        let k = (T / C.period).rounded(.down), tl = T - k * C.period
        func rand(_ j: Double) -> Double { Double(hashU32(UInt32(truncatingIfNeeded: Int64(k * 4 + j)))) / 4294967296 }
        let route = routes[Int((rand(0) * Double(routes.count)).rounded(.down))]
        let dir: Double = rand(1) < 0.5 ? 1 : -1
        let run = min(route.len, C.speed * C.duration), dur = run / C.speed
        let td = tl - rand(2) * (C.period - dur)
        if td < 0 || td > dur { return nil }
        var s = rand(3) * (route.len - run) + C.speed * td
        if dir < 0 { s = route.len - s }
        let pts = route.pts, cum = route.cum
        var lo = 0, hi = cum.count - 1
        while hi - lo > 1 { let mid = (lo + hi) >> 1; if cum[mid] <= s { lo = mid } else { hi = mid } }
        let ae = Double(pts[lo * 2]), an = Double(pts[lo * 2 + 1])
        let de = Double(pts[lo * 2 + 2]) - ae, dn = Double(pts[lo * 2 + 3]) - an
        let seg = max(cum[lo + 1] - cum[lo], 1e-6), f = min(1, max(0, (s - cum[lo]) / seg))
        var l = trafficJSHypot(de, dn); if l == 0 { l = 1 }
        return Call(e: ae + de * f, n: an + dn * f, he: dir * de / l, hn: dir * dn / l,
                    // the lights come on and go off over a moment, somewhere along the road
                    fade: PoliceSystem.sstep(0, C.fade, td) * PoliceSystem.sstep(0, C.fade, dur - td))
    }

    /// The light bar: red and blue in turn, each a quick double flash. → (red, blue), 0 or 1
    public static func flash(at time: Double) -> (red: Double, blue: Double) {
        let ph = (time * CONFIG.police.rate).truncatingRemainder(dividingBy: 1)
        let x = ph.truncatingRemainder(dividingBy: 0.5) * 2
        let on: Double = x < 0.2 || (x > 0.36 && x < 0.56) ? 1 : 0
        return ph < 0.5 ? (on, 0) : (0, on)
    }

    /// police.js `update(time, camera)`. `eye` is the camera in scene coordinates; `focal`
    /// (px per radian) and `pixelRatio` give the size of the smallest sprite.
    public func frame(at time: Double, eye: SIMD3<Double>, focal: Double, pixelRatio: Double) -> PoliceFrame {
        typealias C = CONFIG.police
        var out = PoliceFrame(lights: [AircraftVertex](repeating: .off, count: PoliceSystem.lightCount), wash: SIMD4(0, 0, 1, 0), washColor: SIMD3(0, 0, 0))
        guard let p = call(at: time) else { return out }
        let (r, b) = PoliceSystem.flash(at: time)
        let alt = terrain.height(p.e, p.n) + C.height
        // The lamps get what the cars' lights get in the vertex shader: lifted by the sprite's
        // own size and slid toward the eye along the line of sight (pullForward), so that seen
        // at a grazing angle they do not sink into the ground — and so that the light bar
        // shows exactly where the headlights around it do.
        let ex = eye.x, ey = eye.y, en = -eye.z
        let d = policeJSHypot(p.e - ex, alt - ey, p.n - en)
        // (the config keeps minSigmaPx as a Float; JavaScript has the decimal number, as a double)
        let minSigmaPx = (Double(CONFIG.lights.minSigmaPx) * 1e6).rounded() / 1e6
        let ang = max(C.sigma / d, minSigmaPx * pixelRatio / focal) // the sprite's size (rad)
        let top = alt + ang * d
        let k = min(0.1, max(0, 3.2 * ang * d / max(ey - top, 25)))
        let le = p.e + (ex - p.e) * k, ln = p.n + (en - p.n) * k, la = top + (ey - top) * k
        func vertex(_ e: Double, _ n: Double, _ c: SIMD3<Double>, _ gain: Double) -> AircraftVertex {
            AircraftVertex(x: Float(e), y: Float(la), z: Float(-n), r: Float(c.x * gain), g: Float(c.y * gain), b: Float(c.z * gain), sigma: Float(C.sigma))
        }
        // red on the driver's side
        out.lights[0] = vertex(le - p.hn * 0.5, ln + p.he * 0.5, cRed, C.gain * p.fade * r)
        out.lights[1] = vertex(le + p.hn * 0.5, ln - p.he * 0.5, cBlue, C.gain * p.fade * b)
        out.wash = SIMD4(Float(p.e), Float(-p.n), Float(C.washRadius), Float(C.washGain * p.fade * (r + b)))
        out.washColor = SIMD3(Float(cRed.x * r + cBlue.x * b), Float(cRed.y * r + cBlue.y * b), Float(cRed.z * r + cBlue.z * b))
        return out
    }
}

/// V8's Math.hypot for three arguments (max-scaled, Kahan-compensated sum), as `trafficJSHypot` is for two.
func policeJSHypot(_ a: Double, _ b: Double, _ c: Double) -> Double {
    let v = [abs(a), abs(b), abs(c)]
    let m = v.max()!
    if m == .infinity { return .infinity }
    if m == 0 { return 0 }
    var sum = 0.0, comp = 0.0
    for x in v {
        let q = x / m
        let summand = q * q - comp
        let prelim = sum + summand
        comp = (prelim - sum) - summand
        sum = prelim
    }
    return sum.squareRoot() * m
}
