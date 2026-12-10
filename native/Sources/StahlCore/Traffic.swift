// Traffic: car lights flowing along the stitched paths — the CPU part of src/traffic.js
// `createTraffic`, plus a CPU reference of its vertex shader's motion.
//
// The path points go to the GPU as one flat array (`pathPoints`, the web version's float
// texture); each car (`cars`) finds its own position in the vertex shader from the clock.
// See traffic.js for the reasoning behind the motion model; `position(ofCar:…)` below is a
// line-by-line Swift port of the shader's motion part, in float32.
import Foundation
import simd

public struct TrafficSystem {
    /// What JS writes to the path texture: x = e, y = terrain.height + 1.2, z = −n, len = cumulative
    /// length; all paths' points in order (also paths shorter than 60 m, which get no cars).
    public var pathPoints: [PathPoint]
    public var cars: [CarVertex]
    /// The cars on roads that come within the near-glow distance of the house: drawn a second
    /// time as a soft halo (as the lamps there are).
    public var haloCars: [CarVertex]
    /// The cars on roads that come within CONFIG.traffic.pool.range of the house: drawn once
    /// more as the patch of road their headlights light ahead of them.
    public var poolCars: [CarVertex]

    public init(paths: [TrafficPath], terrain: Terrain, density: Double = 1) {
        self.init(paths: paths, terrain: terrain, density: density, maxCars: CONFIG.traffic.maxCars)
    }

    /// `maxCars` is CONFIG.traffic.maxCars in the app; tests lower it to exercise the thinning.
    init(paths: [TrafficPath], terrain: Terrain, density: Double, maxCars: Int) {
        typealias C = CONFIG.traffic
        let totalPts = paths.reduce(0) { $0 + $1.pts.count / 2 }
        var points: [PathPoint] = []
        points.reserveCapacity(totalPts)
        // one car as JS keeps it before packing:
        // [start, count, length, dir, phase, speed, lane, rand, cls, waves, wavePhase, waveAmp, fade]
        struct Car { var start, n: Int; var len, dir, phase, speed, lane, rand: Double; var cls, waves: Int; var wavePhase, waveAmp, fade, nearest: Double }
        var list: [Car] = []
        var rng = LCG(seed: 12345)
        var o = 0
        let eyeE = CONFIG.camera.position.e, eyeN = CONFIG.camera.position.n
        for p in paths {
            let n = p.pts.count / 2
            guard n > 0 else { continue }
            let start = o
            // the points are float32 (as JS' Float32Array); the length accumulates in double
            var len = 0.0, pe = Double(p.pts[0]), pn = Double(p.pts[1])
            var nearest = Double.infinity // how close this road comes to the house
            for k in 0..<n {
                let e = Double(p.pts[k * 2]), no = Double(p.pts[k * 2 + 1])
                nearest = min(nearest, trafficJSHypot(e - eyeE, no - eyeN))
                len += trafficJSHypot(e - pe, no - pn); pe = e; pn = no
                points.append(PathPoint(x: Float(e), y: Float(terrain.height(e, no) + 1.2), z: Float(-no), len: Float(len)))
                o += 1
            }
            if len < 60 { continue }
            let cls = min(Int(p.cls), 3)
            let spec = C.classes[cls]
            let oneway = p.flags & 1 != 0
            let dirs: [Double] = oneway ? [1] : [1, -1]
            // a ring road has no ends to fade at
            let closed = trafficJSHypot(Double(p.pts[0]) - pe, Double(p.pts[1]) - pn) < 2
            let fade = closed ? 0 : min(C.endFade, 0.15 * len)
            for dir in dirs {
                // traffic waves: a whole number along the path, each direction its own train
                let lam = C.waveLength.0 + (C.waveLength.1 - C.waveLength.0) * rng.next()
                let waves = len >= C.waveMinPath ? max(1, jsRound(len / lam)) : 0
                let wavePhase = rng.next()
                // metres of displacement per unit of jam strength (see the shader)
                let waveAmp = waves != 0 ? len / (2 * Double.pi * Double(waves)) / 1.25 : 0
                let count = jsRound((len / 1000) * spec.density * density * (0.7 + 0.6 * rng.next()))
                for _ in 0..<max(count, 0) {
                    // the order of the R() calls is that of JS: lane, then left to right in the push literal
                    let lane = 2.2 + (rng.next() * Double(spec.lanes)).rounded(.down) * 3.6 + (oneway ? -1.8 * Double(spec.lanes) : 0)
                    let phase = rng.next()
                    let speed = spec.speed.0 + (spec.speed.1 - spec.speed.0) * rng.next()
                    let rand = rng.next()
                    list.append(Car(start: start, n: n, len: len, dir: dir, phase: phase, speed: speed, lane: lane, rand: rand,
                                    cls: cls, waves: waves, wavePhase: wavePhase, waveAmp: waveAmp, fade: fade, nearest: nearest))
                }
            }
        }
        if list.count > maxCars { // uniform thinning (Fisher–Yates with the same LCG, as JS)
            var i = list.count - 1
            while i > 0 {
                let j = Int((rng.next() * Double(i + 1)).rounded(.down))
                list.swapAt(i, j)
                i -= 1
            }
            list.removeLast(list.count - maxCars)
        }
        pathPoints = points
        func pack(_ c: Car) -> CarVertex {
            let length = Float(c.len), speed = Float(c.speed), waves = Float(c.waves)
            // Deliberate deviation from JS: JS takes fround() of the double rate. Here the rates are
            // computed in float32 exactly as the shader computes the remainder term
            // (aCar.y / L and aWave.x * uWaveSpeed / L), so that 64 s of remainder and one
            // whole block advance a car by the very same amount: no jump at a block boundary.
            let flowRate = speed / length
            let waveRate = (waves * Float(C.waveSpeed)) / length
            return CarVertex(start: Float(c.start), count: Float(c.n), length: length, dir: Float(c.dir),
                             phase: Float(c.phase), speed: speed, lane: Float(c.lane), classRand: Float(c.rand + Double(c.cls)),
                             waves: waves, wavePhase: Float(c.wavePhase), waveAmp: Float(c.waveAmp), fade: Float(c.fade),
                             stepFlow: TrafficSystem.blockStep(flowRate), stepWave: TrafficSystem.blockStep(waveRate))
        }
        cars = list.map(pack)
        haloCars = list.filter { $0.nearest < Double(CONFIG.lights.nearGrowStart) }.map(pack)
        poolCars = list.filter { $0.nearest < Double(C.pool.range) }.map(pack)
    }

    /// Cycles gained per clock block as a 32-bit fraction: round(fract(64 · rate) · 2³²), where
    /// a result of exactly 2³² wraps to 0 (JS `>>> 0`).
    public static func blockStep(_ rate: Float) -> UInt32 {
        let c = CONFIG.traffic.clockBlock * Double(rate)
        let x = ((c - c.rounded(.down)) * 4294967296).rounded(.toNearestOrAwayFromZero) // Math.round on x ≥ 0
        return UInt32(truncatingIfNeeded: UInt64(x))
    }

    // MARK: - CPU reference of the vertex shader's motion

    /// Clock-dependent part of the motion: the flow coordinate u and the arc length s along
    /// the path (after the waves, before the direction flip), as in the shader.
    func flow(ofCar i: Int, clockBlock: UInt32, clockRem: Float) -> (u: Float, s: Float) {
        let c = cars[i]
        let L = c.length
        let cls = c.classRand.rounded(.down)
        // cycles accumulated over the whole clock blocks, modulo 1: exact, the product wraps
        func blocks(_ step: UInt32) -> Float { Float(clockBlock &* step) * (1.0 / 4294967296.0) }
        let u = fract(c.phase + blocks(c.stepFlow) + clockRem * (c.speed / L))
        var s = u * L
        if c.waves > 0.5 {
            let jam: Float = cls < 0.5 ? CONFIG.traffic.jam : CONFIG.traffic.jam * 0.5
            let th: Float = 6.2831853 * fract(c.waves * u + blocks(c.stepWave) + clockRem * (c.waves * Float(CONFIG.traffic.waveSpeed) / L) + c.wavePhase)
            s += jam * c.waveAmp * (sin(th) - 0.125 * sin(2.0 * th))
            s = min(max(s - L * (s / L).rounded(.down), 0), L) // whole waves: the warp wraps with the path
        }
        return (u, s)
    }

    /// A CPU reference of the vertex shader's motion: the car's scene position (before earth
    /// curvature, with the lane offset included) at a clock given as whole blocks + remainder.
    /// Float32 throughout, as on the GPU.
    public func position(ofCar i: Int, clockBlock: UInt32, clockRem: Float) -> SIMD3<Float> {
        let c = cars[i]
        let L = c.length, n = c.count, dir = c.dir
        var s = flow(ofCar: i, clockBlock: clockBlock, clockRem: clockRem).s
        if dir < 0 { s = L - s }
        func pt(_ k: Float) -> SIMD4<Float> { let q = pathPoints[Int(k)]; return SIMD4(q.x, q.y, q.z, q.len) }
        // locate the segment by arc length (binary search on the cumulative length)
        var lo: Float = 0, hi: Float = n - 1
        for _ in 0..<16 {
            if hi - lo <= 1 { break }
            let mid = ((lo + hi) * 0.5).rounded(.down)
            if pt(c.start + mid).w < s { lo = mid } else { hi = mid }
        }
        // cubic Hermite through the segment's ends; tangents = mean of the unit chords × segment length
        let i0 = c.start + lo
        let a = pt(i0), b = pt(i0 + 1)
        let a0 = pt(i0 - (lo > 0.5 ? 1 : 0)), b1 = pt(i0 + (lo < n - 2.5 ? 2 : 1))
        let seg = max(b.w - a.w, 1e-3)
        let ab = b.xyz - a.xyz, ch = ab / seg
        let cin = a.w - a0.w > 1e-3 ? (a.xyz - a0.xyz) / (a.w - a0.w) : ch
        let cout = b1.w - b.w > 1e-3 ? (b1.xyz - b.xyz) / (b1.w - b.w) : ch
        let ta = seg * 0.5 * (cin + ch), tb = seg * 0.5 * (ch + cout)
        let f = min(max((s - a.w) / seg, 0), 1), f2 = f * f, f3 = f2 * f
        var p = a.xyz + (3 * f2 - 2 * f3) * ab + (f3 - 2 * f2 + f) * ta + (f3 - f2) * tb
        let ab2 = SIMD2(ab.x, ab.z), ta2 = SIMD2(ta.x, ta.z), tb2 = SIMD2(tb.x, tb.z)
        let vel = 6 * (f - f2) * ab2 + (3 * f2 - 4 * f + 1) * ta2 + (3 * f2 - 2 * f) * tb2
        // (a hairpin in the data can stall the curve for an instant: head along the chord there)
        let tang = simd_normalize(simd_dot(vel, vel) > 1e-3 * seg * seg ? vel : ab2 + 1e-4) * dir
        let right = SIMD2(-tang.y, tang.x)
        p.x += right.x * c.lane
        p.z += right.y * c.lane
        return p
    }
}

private extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

/// Metal's fract: x − floor(x), kept below 1.
@inline(__always) private func fract(_ x: Float) -> Float { min(x - x.rounded(.down), 0x1.fffffep-1) }

/// JS Math.round for x ≥ 0 (ties up).
@inline(__always) private func jsRound(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) } // Math.round: halves go up

/// V8's Math.hypot for two arguments (max-scaled, Kahan-compensated sum), so that path
/// lengths match the web version to the last bit.
func trafficJSHypot(_ a: Double, _ b: Double) -> Double {
    let x = abs(a), y = abs(b)
    let m = max(x, y)
    if m == .infinity { return .infinity }
    if m == 0 { return 0 }
    var sum = 0.0, comp = 0.0
    for v in [x, y] {
        let q = v / m
        let summand = q * q - comp
        let prelim = sum + summand
        comp = (prelim - sum) - summand
        sum = prelim
    }
    return sum.squareRoot() * m
}
