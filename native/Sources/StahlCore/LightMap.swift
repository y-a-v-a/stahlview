// What the lamps do to the ground — the CPU half of src/lightmap.js. Every street light
// throws a pool of its own colour on the asphalt under it; shop fronts spill onto the
// sidewalk; the aprons of the airport and the port are floodlit. Added up over the whole
// city that is the faint light in which the streets themselves are seen, and it is what the
// walls standing along those streets are lit by.
//
// A million lamps cannot be summed per pixel, but they do not move, so the sum is baked
// once at load into three nested maps of irradiance (a clipmap around the house: metres
// per texel grow with distance, as the pixels' footprint on the ground does). The terrain
// and the building bodies read it with one filtered lookup per level.
//
// The pools lean toward the house: at the grazing angle the city is seen from, pavement
// throws most of a lamp's light forward, so the lit patch reaches from the pole toward the
// viewer. The eye never leaves the room, so that too is baked.
import Foundation
import simd

public struct LightMapLevel {
    public var width, height: Int
    /// RGBA8, row 0 = south: sqrt-encoded irradiance of the street lamps in rgb, of the stadium floodlights in a
    public var pixels: [UInt8]
    /// stored value² × scale = irradiance
    public var scale: Float
    /// eMin, nMin, 1/width, 1/height (m)
    public var bounds: SIMD4<Float>
}

public struct LightMaps {
    public var levels: [LightMapLevel]

    /// exp(−q) for q in 0…4.6, by table: the bake evaluates it some forty million times
    static let expN = 1024, expMax = 4.6
    static let expTable: [Float] = (0...expN).map { Float(exp(-(Double($0) / Double(expN)) * expMax)) }

    /// lights.js makeLamps `lamp`: the light's linear colour and its relative brightness
    /// (weight × the lamp-to-lamp spread the shader applies).
    @inline(__always) static func lamp(_ i: Int, kind: Int, weight: UInt8) -> (color: SIMD3<Double>, gain: Double) {
        let r = Double((hashU32(UInt32(truncatingIfNeeded: i)) >> 16) & 0xffff) / 65536
        let c = LightPalette.pick(kind: min(kind, 16), r: r)
        let r3 = Double(hashU32(UInt32(truncatingIfNeeded: i &+ 7919)) & 127) / 127
        return (c, (Double(weight) / 16) * (0.3 + 1.6 * r3 * r3))
    }

    /// The three levels are baked side by side. `detail` scales the texel counts (web: 0.5 on slow machines).
    public init(lights L: DecodedLights, meta: Meta, detail: Double = 1) {
        typealias R = CONFIG.reflections
        let b = meta.lights.bounds
        func size(_ s: Int) -> Int { max(256, Int(LightsJS.round(Double(s) * detail / 2)) * 2) }
        let boxes: [(e0: Double, e1: Double, n0: Double, n1: Double, W: Int)] = [
            (R.levels[0].e0, R.levels[0].e1, R.levels[0].n0, R.levels[0].n1, size(R.sizes[0])),
            (R.levels[1].e0, R.levels[1].e1, R.levels[1].n0, R.levels[1].n1, size(R.sizes[1])),
            (b.eMin, b.eMax, b.nMin, b.nMax, size(R.sizes[2])),
        ]
        var out = [LightMapLevel?](repeating: nil, count: boxes.count)
        out.withUnsafeMutableBufferPointer { ptr in
            let base = UnsafeMutablePointerBox(ptr.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: boxes.count) { i in
                let bx = boxes[i]
                base.p[i] = LightMaps.bakeLevel(L, e0: bx.e0, e1: bx.e1, n0: bx.n0, n1: bx.n1, W: bx.W)
            }
        }
        levels = out.map { $0! }
    }

    private final class UnsafeMutablePointerBox: @unchecked Sendable {
        let p: UnsafeMutablePointer<LightMapLevel?>
        init(_ p: UnsafeMutablePointer<LightMapLevel?>) { self.p = p }
    }

    /// One level: Gaussian pools summed into a float grid, stored as sqrt-encoded bytes.
    static func bakeLevel(_ L: DecodedLights, e0: Double, e1: Double, n0: Double, n1: Double, W: Int) -> LightMapLevel {
        typealias R = CONFIG.reflections
        let SPORTS = 16
        let H = max(4, Int(LightsJS.round(Double(W) * (n1 - n0) / (e1 - e0))))
        let sx = Double(W) / (e1 - e0), sy = Double(H) / (n1 - n0)     // texels per metre
        var acc = [Float](repeating: 0, count: W * H * 4)
        let lean = R.lean, reach = 1 + lean
        let eyeE = CONFIG.camera.position.e, eyeN = CONFIG.camera.position.n
        let EXP = expTable
        let expMax = LightMaps.expMax, expK = Double(expN) / expMax
        acc.withUnsafeMutableBufferPointer { acc in
        EXP.withUnsafeBufferPointer { EXP in
            // (the sums are kept in float32, as the web version's Float32Array does)
            @inline(__always) func add(_ o: Int, _ w: Double, _ c: SIMD3<Double>, _ lum: Double, _ sports: Bool) {
                if sports { acc[o + 3] = Float(Double(acc[o + 3]) + w * lum) }
                else {
                    acc[o] = Float(Double(acc[o]) + w * c.x); acc[o + 1] = Float(Double(acc[o + 1]) + w * c.y); acc[o + 2] = Float(Double(acc[o + 2]) + w * c.z)
                }
            }
            for i in 0..<L.n {
                let kind = Int(L.kind[i])
                guard kind < R.kinds.count else { continue }
                let spec = R.kinds[kind]
                if spec.gain <= 0 { continue }
                let sigma = spec.sigma
                let e = Double(L.e[i]), n = Double(L.no[i])
                let pad = 3.2 * sigma * reach + 2 / sx
                if e < e0 - pad || e > e1 + pad || n < n0 - pad || n > n1 + pad { continue }
                let lp = lamp(i, kind: kind, weight: L.weight[i])
                let gain = lp.gain * spec.gain
                if gain <= 0 { continue }
                let c = lp.color
                let sports = kind == SPORTS
                let lum = 0.3 * c.x + 0.5 * c.y + 0.2 * c.z
                let fx = (e - e0) * sx - 0.5, fy = (n - n0) * sy - 0.5 // texel centres at integers
                let sig = sigma * sx                                  // in texels
                if sig < 0.62 {
                    // smaller than a texel: deposit the pool's integral over the four texels around it
                    let amount = gain * 2 * Double.pi * sig * sig * reach
                    let x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
                    let u = fx - Double(x0), v = fy - Double(y0)
                    for dy in 0..<2 { for dx in 0..<2 {
                        let x = x0 + dx, y = y0 + dy
                        if x < 0 || x >= W || y < 0 || y >= H { continue }
                        add((y * W + x) * 4, amount * (dx != 0 ? u : 1 - u) * (dy != 0 ? v : 1 - v), c, lum, sports)
                    } }
                    continue
                }
                // toward the eye (unit vector in the map plane): the pool is stretched and shifted that way
                var ux = eyeE - e, uy = eyeN - n
                var ud = LightsJS.hypot(ux, uy); if ud == 0 { ud = 1 }
                ux /= ud; uy /= ud
                let k = lean * min(1, ud / 400)                      // (not under our own feet)
                let sr = sig * (1 + k), shift = sig * k * 0.9
                let rad = Int((3 * sr + shift).rounded(.up))
                let ir2 = 0.5 / (sr * sr), it2 = 0.5 / (sig * sig)
                let rx = Int(LightsJS.round(fx)), ry = Int(LightsJS.round(fy))
                let xa = max(0, rx - rad), xb = min(W - 1, rx + rad)
                let ya = max(0, ry - rad), yb = min(H - 1, ry + rad)
                if xa > xb || ya > yb { continue }
                for y in ya...yb {
                    let dy = Double(y) - fy
                    for x in xa...xb {
                        let dx = Double(x) - fx
                        let a = dx * ux + dy * uy - shift, bq = dx * uy - dy * ux
                        let q = a * a * ir2 + bq * bq * it2
                        if q >= expMax { continue }
                        add((y * W + x) * 4, gain * Double(EXP[Int(q * expK)]), c, lum, sports)
                    }
                }
            }
        }}
        // Scale: a high percentile of the lit texels (with headroom), so that a few stacked
        // floodlights do not cost the ordinary street its precision. Brighter than that clips.
        var sample: [Float] = []
        var o = 0
        while o < acc.count {
            let m = max(acc[o], acc[o + 1], acc[o + 2], acc[o + 3])
            if m > 0 { sample.append(m) }
            o += 4 * 7
        }
        sample.sort()
        let lit = sample.count
        let pick: Float = lit > 0 ? sample[min(lit - 1, Int((Double(lit) * 0.998).rounded(.down)))] : 0
        let scale = Double(pick == 0 ? 1 : pick) * 2.5
        var data = [UInt8](repeating: 0, count: W * H * 4)
        let inv = 1 / scale
        for j in 0..<acc.count {
            let v = Double(acc[j]) * inv
            data[j] = v >= 1 ? 255 : UInt8(Int(v.squareRoot() * 255 + 0.5))
        }
        return LightMapLevel(width: W, height: H, pixels: data, scale: Float(scale),
                             bounds: SIMD4(Float(e0), Float(n0), Float(1 / (e1 - e0)), Float(1 / (n1 - n0))))
    }
}
