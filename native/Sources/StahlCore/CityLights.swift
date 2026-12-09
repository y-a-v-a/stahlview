// The city: every static light as one point sprite (the CPU half of src/lights.js),
// binned by view sector (src/sectors.js), and the light-density map / light-pollution
// azimuth profile (lights.js lightDensity).
//
// Faithfulness: the web version keeps positions in float32 arrays but does all the
// arithmetic in double; this port does the same (Double(Float)), and reproduces the
// JavaScript Math.round / Math.hypot semantics, so the vertex buffer is bit-identical
// to the one the browser builds (checked against node in CityLightsTests).
import Foundation
import simd

// MARK: - JavaScript arithmetic

/// The few JavaScript Math semantics the ports need bit-for-bit. Kept in a namespace so
/// they don't clash with similar helpers elsewhere in the module.
enum LightsJS {
    /// `Math.round`: round half toward +∞ (−2.5 → −2, 2.5 → 3); exact for every double.
    @inline(__always) static func round(_ x: Double) -> Double {
        let f = x.rounded(.down)
        return x - f >= 0.5 ? f + 1 : f
    }

    /// V8's two-argument `Math.hypot`: scale by the larger magnitude, Kahan-summed squares.
    /// It can differ from libm's hypot in the last bit, which matters for exact band edges.
    @inline(__always) static func hypot(_ a: Double, _ b: Double) -> Double {
        if a.isNaN || b.isNaN {
            if a.isInfinite || b.isInfinite { return .infinity }
            return .nan
        }
        let x = abs(a), y = abs(b)
        let m = max(x, y)
        if m == .infinity { return .infinity }
        if m == 0 { return 0 }
        // V8's Kahan loop over two terms: the compensation after the first term is
        // always 0, so it reduces to this
        let qx = x / m, qy = y / m
        return (qx * qx + qy * qy).squareRoot() * m
    }

    /// A short decimal literal stored as Float in CONFIG (e.g. 1.45) back to the double
    /// the JavaScript config holds: Float's description is the shortest round-trip decimal.
    static func double(fromFloatLiteral f: Float) -> Double {
        Double("\(f)") ?? Double(f)
    }

    /// sRGB hex → linear, in double precision, exactly as three.js' Color(hex) does.
    static func srgbHexToLinearDouble(_ hex: String) -> SIMD3<Double> {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0
        func lin(_ c: UInt32) -> Double {
            let x = Double(c) / 255
            return x < 0.04045 ? x * 0.0773993808 : pow(x * 0.9478672986 + 0.0521327014, 2.4)
        }
        return SIMD3(lin((v >> 16) & 255), lin((v >> 8) & 255), lin(v & 255))
    }
}

// MARK: - Sectors (src/sectors.js)

let sectorDeg: Double = 10
let sectorBands: [Double] = [2500, 7000, 16000] // m: band edges

/// Bin of a ground point as seen from the living room: band · 64 + 10° azimuth sector.
public func sectorKey(e: Double, n: Double) -> Int {
    let de = e - CONFIG.camera.position.e, dn = n - CONFIG.camera.position.n
    let d = LightsJS.hypot(de, dn)
    var band = 0
    while band < sectorBands.count && d >= sectorBands[band] { band += 1 }
    let deg = ((atan2(de, dn) * 180) / Double.pi + 360).truncatingRemainder(dividingBy: 360)
    let az = Int((deg / sectorDeg).rounded(.down))
    return band * 64 + az
}

/// Running state of sectors.js curvedBoundingSphere, so bins can be bounded without
/// copying their positions out.
struct CurvedBoundsAccumulator {
    let cx = CONFIG.camera.position.e, cz = -CONFIG.camera.position.n
    let curv = CONFIG.earth.curv
    var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
    var far = 0.0

    @inline(__always) mutating func add(_ x: Float, _ y: Float, _ z: Float) {
        let px = Double(x), py = Double(y), pz = Double(z)
        let dx = px - cx, dz = pz - cz
        let d2 = dx * dx + dz * dz
        if d2 > far { far = d2 }
        let p = SIMD3(px, py - d2 * curv, pz)
        lo = simd_min(lo, p); hi = simd_max(hi, p)
    }

    /// Box3.getBoundingSphere (center of the box, half its diagonal), then the margin.
    var sphere: BoundingSphere {
        // an empty Box3 gives center (0,0,0) and radius −1 in three.js
        guard lo.x <= hi.x else { return BoundingSphere(center: .zero, radius: Float(-1 + 40 + 0.04 * far.squareRoot())) }
        let c = (lo + hi) * 0.5
        let s = hi - lo
        var r = (s.x * s.x + s.y * s.y + s.z * s.z).squareRoot() * 0.5
        r += 40 + 0.04 * far.squareRoot() // 0.04 rad ≈ a 64 px sprite at the narrowest zoom
        return BoundingSphere(center: V3(Float(c.x), Float(c.y), Float(c.z)), radius: Float(r))
    }
}

/// Bounding sphere of scene positions (x = e, y, z = −n) as the shaders draw them: after
/// the earth-curvature drop, with room for the sprite radius, the dab lift and the sway.
public func curvedBoundingSphere(_ positions: [V3]) -> BoundingSphere {
    var acc = CurvedBoundsAccumulator()
    for p in positions { acc.add(p.x, p.y, p.z) }
    return acc.sphere
}

// MARK: - Palette

/// lights.js buildPalette: per kind, colors with their cumulative probability.
enum LightPalette {
    typealias Entry = (color: SIMD3<Double>, cum: Double)

    static let table: [[Entry]] = build()

    static func build() -> [[Entry]] {
        typealias P = CONFIG.palette
        let L = LightsJS.srgbHexToLinearDouble
        func list(_ arr: [String], _ w: Double) -> [(SIMD3<Double>, Double)] {
            arr.map { (L($0), w / Double(arr.count)) }
        }
        func sodium(_ w: Double) -> [(SIMD3<Double>, Double)] { list(P.sodium, w) }
        var t = [[(SIMD3<Double>, Double)]](repeating: [], count: 17)
        t[0] = sodium(0.58) + list(P.ledWarm, 0.32) + list(P.ledCool, 0.10)
        t[1] = sodium(0.62) + list(P.ledWarm, 0.30) + list(P.ledCool, 0.08)
        t[2] = sodium(0.90) + list(P.ledWarm, 0.08) + list(P.ledCool, 0.02)
        t[3] = sodium(0.92) + list(P.ledWarm, 0.07) + list(P.ledCool, 0.01)
        t[4] = t[3]
        t[5] = sodium(0.9) + list(P.ledWarm, 0.1)
        t[6] = list(P.ledCool, 0.30) + list(P.mercury, 0.10) + list(P.ledWarm, 0.35) + sodium(0.20) + list(P.accents, 0.05)
        t[7] = list(P.office, 1)
        t[8] = [(L(P.beacon), 1)]
        t[9] = [(L(P.signalGreen), 1)] // animated in the shader
        t[10] = list(P.home, 0.9) + list(P.ledWarm, 0.06) + [(L(P.tv), 0.04)]
        t[11] = list(P.ledCool, 0.30) + list(P.mercury, 0.12) + sodium(0.40) + list(P.ledWarm, 0.15) + list(P.accents, 0.03)
        t[12] = [(L(P.runway), 1)]
        t[13] = [(L(P.taxiway), 1)]
        t[14] = [(L(P.apron), 1)]
        t[15] = list([P.port], 0.85) + list(P.ledCool, 0.15)
        t[16] = [(L(P.sports), 1)]
        return t.map { entries in
            var acc = 0.0
            let tot = entries.reduce(0.0) { $0 + $1.1 }
            return entries.map { (c, w) in acc += w / tot; return (color: c, cum: acc) }
        }
    }

    /// The sodium "amber-ness" of a color decides whether it gets the HPS warm-up.
    @inline(__always) static func isSodium(_ c: SIMD3<Double>) -> Bool { c.x > 0.6 && c.z < c.x * 0.25 }

    /// Pick for kind k (0…16) and r ∈ [0, 1).
    @inline(__always) static func pick(kind k: Int, r: Double) -> SIMD3<Double> {
        let entries = table[k]
        for e in entries where r < e.cum { return e.color }
        return entries[entries.count - 1].color
    }

    /// Per kind, per entry: the four color bytes (sqrt-encoded rgb, sodium flag in bit 7 of a).
    static let encoded: [[(r: UInt8, g: UInt8, b: UInt8, sodium: UInt8)]] = table.map { entries in
        entries.map { e in
            let c = e.color
            func enc(_ v: Double) -> UInt8 { UInt8(LightsJS.round(v.squareRoot() * 255)) }
            return (enc(c.x), enc(c.y), enc(c.z), isSodium(c) ? 128 : 0)
        }
    }
}

// MARK: - The lights

public struct LightBin {
    /// start/count into CityLights.vertices; bounds = curvedBoundingSphere of the bin
    public var range: DrawRange
    /// original file indices of the bin's lights, ascending
    public var ids: [UInt32]
    public init(range: DrawRange, ids: [UInt32]) { self.range = range; self.ids = ids }
}

public struct CityLights {
    /// all lights, grouped bin after bin, file order kept inside each bin
    public var vertices: [LightVertex]
    /// sorted by sector key (the web version keeps Map insertion order instead; the set of
    /// bins and their contents are identical)
    public var bins: [LightBin]
    /// sector key of each bin, parallel to `bins`
    public var keys: [Int]
    public var total: Int
    /// The lamps close under the house, in file order: they are drawn a second time as a wide
    /// soft glow around their dab (lights.js "halos"). Windows, beacons and signals have none.
    public var haloVertices: [LightVertex]
    /// original file indices of the halo lights, ascending
    public var haloIds: [UInt32]

    /// lights.js createLights, CPU part (no relocation: CONFIG.buildings.relocateLights is unset on the web).
    public init(lights L: DecodedLights, terrain: Terrain) {
        let n = L.n
        let lift0 = CONFIG.lights.lift, liftK = CONFIG.lights.liftPerKm / 1000
        let pal = LightPalette.table, enc = LightPalette.encoded
        let zero = LightVertex(x: 0, y: 0, z: 0, kind: 0, weight: 0, r1: 0, r2: 0, cr: 0, cg: 0, cb: 0, ca: 0)
        var file = [LightVertex](repeating: zero, count: n)
        var key = [UInt8](repeating: 0, count: n) // band·64 + az ≤ 3·64 + 35 < 256
        var binSize = [Int](repeating: 0, count: 256)
        L.e.withUnsafeBufferPointer { Le in
        L.no.withUnsafeBufferPointer { Lno in
        L.h.withUnsafeBufferPointer { Lh in
        L.kind.withUnsafeBufferPointer { Lk in
        L.weight.withUnsafeBufferPointer { Lw in
            for i in 0..<n {
                let e = Double(Le[i]), no = Double(Lno[i]), lh = Double(Lh[i])
                let h = hashU32(UInt32(truncatingIfNeeded: i))
                let rawKind = Lk[i]
                let d = LightsJS.hypot(e, no)
                // windows and beacons sit on their building: no extra lift
                let lift = rawKind == 7 || rawKind == 8 ? 0.3 : lift0 + liftK * d
                let y = terrain.height(e, no) + lh + lift
                let k = Int(min(rawKind, 16))
                let r = Double((h >> 16) & 0xffff) / 65536
                let entries = pal[k]
                var ci = entries.count - 1
                for j in 0..<entries.count where r < entries[j].cum { ci = j; break }
                let c = enc[k][ci]
                file[i] = LightVertex(x: Le[i], y: Float(y), z: -Lno[i],
                                      kind: UInt8(k), weight: Lw[i],
                                      r1: UInt8(h & 255), r2: UInt8((h >> 8) & 255),
                                      cr: c.r, cg: c.g, cb: c.b,
                                      ca: c.sodium | UInt8(hashU32(UInt32(truncatingIfNeeded: i &+ 7919)) & 127))
                // sectors.js uses pos[i*3] and −pos[i*3+2]: the float32 e and n
                let s = sectorKey(e: e, n: no)
                key[i] = UInt8(s)
                binSize[s] += 1
            }
        }}}}}

        // stable counting sort by key: bins in key order, file order inside each bin
        var start = [Int](repeating: 0, count: 256)
        var acc = 0
        for s in 0..<256 { start[s] = acc; acc += binSize[s] }
        var verts = [LightVertex](repeating: zero, count: n)
        var ids = [UInt32](repeating: 0, count: n)
        var fill = start
        for i in 0..<n {
            let s = Int(key[i])
            verts[fill[s]] = file[i]
            ids[fill[s]] = UInt32(i)
            fill[s] += 1
        }
        var bins: [LightBin] = []
        var keys: [Int] = []
        for s in 0..<256 where binSize[s] > 0 {
            let lo = start[s], hi = lo + binSize[s]
            var bounds = CurvedBoundsAccumulator()
            for j in lo..<hi { let v = verts[j]; bounds.add(v.x, v.y, v.z) }
            bins.append(LightBin(range: DrawRange(start: lo, count: hi - lo, bounds: bounds.sphere), ids: Array(ids[lo..<hi])))
            keys.append(s)
        }
        // the halos: the lamps within reach of the near growth, in file order
        let eyeE = CONFIG.camera.position.e, eyeN = CONFIG.camera.position.n
        let reach = Double(CONFIG.lights.nearGrowStart) * 1.02
        var halos: [LightVertex] = [], haloIds: [UInt32] = []
        for i in 0..<n {
            let v = file[i]
            if v.kind == 7 || v.kind == 8 || v.kind == 9 { continue }
            if LightsJS.hypot(Double(v.x) - eyeE, -Double(v.z) - eyeN) < reach { halos.append(v); haloIds.append(UInt32(i)) }
        }
        self.haloVertices = halos
        self.haloIds = haloIds
        self.vertices = verts
        self.bins = bins
        self.keys = keys
        self.total = n
    }

    /// lights.js setQuality: how many of each bin's vertices to draw for a quality 0…1
    /// (each bin's prefix = its lights among the first ⌊n·q⌋ of the file), and the
    /// brightness gain n/count that keeps the city's total light constant.
    public func drawCounts(quality q: Double) -> (counts: [Int], halos: Int, gain: Float) {
        let count = max(1, Int((Double(total) * q).rounded(.down)))
        let c = UInt32(clamping: count)
        func prefix(_ ids: [UInt32]) -> Int {
            var lo = 0, hi = ids.count
            while lo < hi { let mid = (lo + hi) >> 1; if ids[mid] < c { lo = mid + 1 } else { hi = mid } }
            return lo
        }
        return (bins.map { prefix($0.ids) }, prefix(haloIds), Float(Double(total) / Double(count)))
    }
}

// MARK: - Light density (lights.js lightDensity)

public struct LightDensity {
    public var width: Int, height: Int
    /// R8 texture, row 0 = south (nMin), exactly as the JS `tex`
    public var pixels: [UInt8]
    /// light-pollution strength per 10° of bearing (0 = north, clockwise), 36 entries
    public var pollAz: [Float]
    /// eMin, nMin, 1/(eMax−eMin), 1/(nMax−nMin)
    public var bounds: SIMD4<Float>

    public init(lights L: DecodedLights, meta: Meta) {
        let b = meta.lights.bounds
        let W = 384
        let H = max(8, Int(LightsJS.round(Double(W) * (b.nMax - b.nMin) / (b.eMax - b.eMin))))
        var g = [Float](repeating: 0, count: W * H)
        var az = [Float](repeating: 0, count: 36)
        let kg = CONFIG.kinds.map { LightsJS.double(fromFloatLiteral: $0.gain) }
        let spanE = b.eMax - b.eMin, spanN = b.nMax - b.nMin
        for i in 0..<L.n {
            let k = Int(L.kind[i])
            let gain = k < kg.count && kg[k] != 0 ? kg[k] : 1 // `kg[kind] || 1`
            let w = (Double(L.weight[i]) / 16) * gain
            let e = Double(L.e[i]), no = Double(L.no[i])
            let xf = (((e - b.eMin) / spanE) * Double(W)).rounded(.down)
            let yf = (((no - b.nMin) / spanN) * Double(H)).rounded(.down)
            if xf >= 0 && xf < Double(W) && yf >= 0 && yf < Double(H) {
                let idx = Int(yf) * W + Int(xf)
                g[idx] = Float(Double(g[idx]) + w)
            }
            let d = LightsJS.hypot(e, no)
            if d > 800 {
                let bear = (atan2(e, no) / (Double.pi * 2) + 1).truncatingRemainder(dividingBy: 1)
                let a = Int((bear * 36).rounded(.down)) % 36
                az[a] = Float(Double(az[a]) + w * exp(-d / 30000) / (1 + d / 6000))
            }
        }
        // blur (separable box ×2), float32 storage, double sums as in JS
        var tmp = [Float](repeating: 0, count: W * H)
        let R = 2
        for _ in 0..<2 {
            for y in 0..<H {
                for x in 0..<W {
                    var s = 0.0, c = 0
                    for k in -R...R { let xx = x + k; if xx >= 0 && xx < W { s += Double(g[y * W + xx]); c += 1 } }
                    tmp[y * W + x] = Float(s / Double(c))
                }
            }
            for y in 0..<H {
                for x in 0..<W {
                    var s = 0.0, c = 0
                    for k in -R...R { let yy = y + k; if yy >= 0 && yy < H { s += Double(tmp[yy * W + x]); c += 1 } }
                    g[y * W + x] = Float(s / Double(c))
                }
            }
        }
        // normalize by a high percentile so the city reads 0..1
        let sorted = g.sorted()
        let pv = Double(sorted[Int((Double(sorted.count) * 0.985).rounded(.down))])
        let p = pv == 0 || pv.isNaN ? 1 : pv
        var tex = [UInt8](repeating: 0, count: W * H)
        for i in 0..<(W * H) {
            tex[i] = UInt8(LightsJS.round(min(1, (Double(g[i]) / p).squareRoot()) * 255))
        }
        // circular smoothing of the azimuth profile, normalized with a floor
        var sm = [Double](repeating: 0, count: 36)
        for i in 0..<36 {
            for k in -3...3 { sm[i] += Double(az[(i + k + 36) % 36]) * exp(-Double(k * k) / 6) }
        }
        let mxv = sm.max() ?? 0
        let mx = mxv == 0 || mxv.isNaN ? 1 : mxv
        self.width = W
        self.height = H
        self.pixels = tex
        self.pollAz = sm.map { Float(0.18 + 0.82 * pow($0 / mx, 0.8)) }
        self.bounds = SIMD4(Float(b.eMin), Float(b.nMin), Float(1 / (b.eMax - b.eMin)), Float(1 / (b.nMax - b.nMin)))
    }
}
