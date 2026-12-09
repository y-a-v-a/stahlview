import XCTest
import simd
@testable import StahlCore

/// Tests of what came with the web version's second release: the helicopters
/// (Helicopters.swift ← src/helicopters.js), the baked light map (LightMap.swift ←
/// src/lightmap.js), the halos of the lamps under the house (lights.js) and the nearest
/// cars' halos and headlight pools (traffic.js).
///
/// Reference numbers: the real web modules run in node (v24) on the repository's data/
/// ('three' mapped to vendor/three/three.module.js by a module resolve hook).
///  · helicopters: createHelicopters(terrain, bank).update(t, camera) with the camera at
///    its resting place, U.uDpr = 1, U.uFocal = 1870, U.uLightsVis = 1. A frame's words are
///    the 12 lights × [x, y, z, r, g, b, sigma], the uSearch uniform, and — while the beam
///    is visible — its four corners, its taper and its colour, all as float32 bit patterns;
///    hashes are 32-bit FNV-1a over them with −0 counted as +0.
///  · light map: bakeLightMaps(L, makeLamps(L).lamp, meta); 64-bit FNV-1a over each
///    level's RGBA bytes.
///  · halos, pools: the attribute arrays of the extra THREE.Points, 64-bit FNV-1a over their bytes.
final class NightAdditionsTests: XCTestCase {
    static let data: DataSet? = DataSet.locate().flatMap { try? DataSet.load(directory: $0, withBuildings: false) }
    func data() throws -> DataSet {
        guard let d = Self.data else { throw XCTSkip("data/ not found") }
        return d
    }

    /// FNV-1a 64 over the raw bytes of an array of plain values.
    static func fnv64<T>(_ a: [T]) -> UInt64 {
        a.withUnsafeBytes { bytes in
            var h: UInt64 = 0xcbf29ce484222325
            for b in bytes { h ^= UInt64(b); h = h &* 0x100000001b3 }
            return h
        }
    }

    // MARK: - helicopters

    static let heliEyeY: Double = 239.29999999999998
    /// frame k is at t = k · 23.3 + 0.07 · k · k s
    static let heliHashes: [UInt32] = [
        3971818982, 3873705731, 543620094, 1674473089, 3920091689, 1176156504, 884171362, 482355565,
        2934174290, 1794659833, 2965265070, 4024425481, 2511702686, 1610579769, 3217633348, 2625197295,
        3315062094, 2496587355, 3396227158, 1771467608, 2360969714, 1058671820, 839617479, 2267339978,
        2657613839, 521738912, 1321678150, 1320234078, 3673141186, 3638615197, 3854518876, 1052956719,
        7231242, 3113241707, 729140784, 2115716058, 3856230240, 2496989671, 2578345272, 2639570147,
        3845562051, 2434399783, 1177220463, 571647041, 3954988814, 1345453040, 2030967425, 4023275428,
        1436234856, 2384212348, 2670232192, 3910247006, 4124293232, 4186004196, 1868554280, 604797000,
        759672829, 478760251, 2013372346, 533181937,
    ]
    static let heliBeamVisible: [Int] = [
        1, 1, 1, 1, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 0, 0, 0, 1, 1, 1, 1, 0, 0, 0,
        1, 1, 0, 0, 0, 0, 1, 1, 1, 0, 0, 0, 0, 1, 1, 1, 1, 0, 0, 1, 1, 1, 0, 0, 0, 1, 1, 0, 0, 0,
    ]
    static let heliFull: [(Int, [UInt32])] = [
        (0, [
            0x443e002e, 0x438b674d, 0x45065544, 0x4019999a, 0x3d0dfd1f, 0x3c4bbedb, 0x3f99999a,
            0x443eabe7, 0x438b674d, 0x45066abc, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x443daa47, 0x438ba74d, 0x4506b5dc, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x443e560b, 0x438c274d, 0x45066000, 0x40bd0000, 0x3daeb676, 0x3cfab3d7, 0x3fc00000,
            0x443dc6e8, 0x438be74d, 0x4506a78d, 0x00000000, 0x00000000, 0x00000000, 0x3fcccccd,
            0x443e560b, 0x438acdb3, 0x45066000, 0x407d3721, 0x4088cc7f, 0x40a00000, 0x400ccccd,
            0xc5650beb, 0x43fe404a, 0x448028a3, 0x4019999a, 0x3d0dfd1f, 0x3c4bbedb, 0x3f99999a,
            0xc5650ad1, 0x43fe404a, 0x4480889c, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0xc5656b58, 0x43fe804a, 0x44805d06, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0xc5650b5e, 0x43ff004a, 0x4480589f, 0x00000000, 0x00000000, 0x00000000, 0x3fc00000,
            0xc5655b59, 0x43fec04a, 0x44805c4a, 0x41d00000, 0x41d00000, 0x41d00000, 0x3fcccccd,
            0xc564eb60, 0x43fdc04a, 0x44805728, 0x41b37945, 0x41b37945, 0x41b37945, 0x4019999a,
            0x4408b99b, 0x45080037, 0x41500000, 0x3e851eb8, 0x443e26ab, 0x438b2f70, 0x450663f8,
            0x443e856a, 0x438a6bf6, 0x45065c08, 0x44072ed3, 0x4289affc, 0x45082147, 0x440a4462,
            0x42607813, 0x4507df27, 0x4105557e, 0x3e204718, 0x3e2d2dd9, 0x3e4a8ce6,
        ]),
        (7, [
            0xc4ba74e5, 0x4393e00e, 0x454e0d1a, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0xc4baa5a9, 0x4393e00e, 0x454de3c1, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0xc4b9e7e5, 0x4394200e, 0x454dc7a9, 0x3ff5c28f, 0x3ff5c28f, 0x3ff5c28f, 0x3f99999a,
            0xc4ba8d47, 0x4394a00e, 0x454df86e, 0x00000000, 0x00000000, 0x00000000, 0x3fc00000,
            0xc4ba0375, 0x4394600e, 0x454dcfca, 0x00000000, 0x00000000, 0x00000000, 0x3fcccccd,
            0xc4ba8d47, 0x43934675, 0x454df86e, 0x00000000, 0x00000000, 0x00000000, 0x400ccccd,
            0x458dd06e, 0x4401f896, 0x442af0a7, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x458dcb39, 0x4401f896, 0x442bac14, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x458d9ef9, 0x44021896, 0x442afb0a, 0x3ff5c28f, 0x3ff5c28f, 0x3ff5c28f, 0x3f99999a,
            0x458dcdd4, 0x44025896, 0x442b4e5d, 0x4019684c, 0x3d0dcf8c, 0x3c4b7d75, 0x3fc00000,
            0x458da6c8, 0x44023896, 0x442b08ed, 0x00000000, 0x00000000, 0x00000000, 0x3fcccccd,
            0x458ddd72, 0x4401b896, 0x442b6a24, 0x3f851eb8, 0x3f851eb8, 0x3f851eb8, 0x4019999a,
            0xc4b535bf, 0x45501e9f, 0x41500000, 0x00000000,
        ]),
        (19, [
            0x44ab57cf, 0x438714a9, 0x4597ee80, 0x4019999a, 0x3d0dfd1f, 0x3c4bbedb, 0x3f99999a,
            0x44abb712, 0x438714a9, 0x4597f178, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x44ab6fb1, 0x438754a9, 0x45981f9e, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x44ab8770, 0x4387d4a9, 0x4597effc, 0x00000000, 0x00000000, 0x00000000, 0x3fc00000,
            0x44ab73a7, 0x438794a9, 0x459817ad, 0x00000000, 0x00000000, 0x00000000, 0x3fcccccd,
            0x44ab8770, 0x43867b10, 0x4597effc, 0x407d37af, 0x4088cccc, 0x40a0005a, 0x400ccccd,
            0x45b58aeb, 0x43cbac3e, 0x45fd3b12, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x45b59379, 0x43cbac3e, 0x45fd24a5, 0x3d91471b, 0x4019999a, 0x3ec71a09, 0x3f99999a,
            0x45b5bc0b, 0x43cbec3e, 0x45fd40f8, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x45b58f32, 0x43cc6c3e, 0x45fd2fdb, 0x00000000, 0x00000000, 0x00000000, 0x3fc00000,
            0x45b5b491, 0x43cc2c3e, 0x45fd3e1e, 0x00000000, 0x00000000, 0x00000000, 0x3fcccccd,
            0x45b5803f, 0x43cb2c3e, 0x45fd2a27, 0x41322221, 0x41322221, 0x41322221, 0x4019999a,
            0x448ffb15, 0x4593e82c, 0x41500000, 0x3e851eb8, 0x44ab4dc5, 0x438740d4, 0x4597f3f9,
            0x44abc11c, 0x4385b54c, 0x4597ebff, 0x448f22ba, 0x42720403, 0x4593f722, 0x4490d371,
            0x4243a4c9, 0x4593d936, 0x40701b77, 0x3d905052, 0x3d9bee1d, 0x3db66042,
        ]),
        (33, [
            0x43dc8cc5, 0x43962d4e, 0x45075cea, 0x4019999a, 0x3d0dfd1f, 0x3c4bbedb, 0x3f99999a,
            0x43ddcd6c, 0x43962d4e, 0x45077753, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x43db868a, 0x43966d4e, 0x4507ba48, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x43dd2d18, 0x4396ed4e, 0x45076a1f, 0x00000000, 0x00000000, 0x00000000, 0x3fc00000,
            0x43dbccf7, 0x4396ad4e, 0x4507acec, 0x00000000, 0x00000000, 0x00000000, 0x3fcccccd,
            0x43dd2d18, 0x439593b4, 0x45076a1f, 0x00000000, 0x00000000, 0x00000000, 0x400ccccd,
            0xc5093538, 0x43f8459f, 0x447951c9, 0x4019999a, 0x3d0dfd1f, 0x3c4bbedb, 0x3f99999a,
            0xc5093720, 0x43f8459f, 0x447a11a2, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0xc5099619, 0x43f8859f, 0x4479a26f, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0xc509362c, 0x43f9059f, 0x4479b1b5, 0x00000000, 0x00000000, 0x00000000, 0x3fc00000,
            0xc509861c, 0x43f8c59f, 0x4479a4fb, 0x00000000, 0x00000000, 0x00000000, 0x3fcccccd,
            0xc5091632, 0x43f7c59f, 0x4479b6cd, 0x41765f71, 0x41765f71, 0x41765f71, 0x4019999a,
            0x43f70583, 0x4501afe0, 0x41500000, 0x00000000,
        ]),
        (52, [
            0x4514e2a7, 0x43991b67, 0x4538cbc4, 0x4019999a, 0x3d0dfd1f, 0x3c4bbedb, 0x3f99999a,
            0x45150bd0, 0x43991b67, 0x4538e476, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x4514c5d8, 0x43995b67, 0x45392a6f, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x4514f73b, 0x4399db67, 0x4538d81d, 0x00000000, 0x00000000, 0x00000000, 0x3fc00000,
            0x4514ce13, 0x43999b67, 0x45391cb7, 0x00000000, 0x00000000, 0x00000000, 0x3fcccccd,
            0x4514f73b, 0x439881cd, 0x4538d81d, 0x00000000, 0x00000000, 0x00000000, 0x400ccccd,
            0x432b1b97, 0x43ca8ff8, 0x45ce4e4e, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x432b8ff6, 0x43ca8ff8, 0x45ce3695, 0x3d91471b, 0x4019999a, 0x3ec71a09, 0x3f99999a,
            0x4331440a, 0x43cacff8, 0x45ce49b8, 0x00000000, 0x00000000, 0x00000000, 0x3f99999a,
            0x432b55c6, 0x43cb4ff8, 0x45ce4272, 0x00000000, 0x00000000, 0x00000000, 0x3fc00000,
            0x433046ff, 0x43cb0ff8, 0x45ce4881, 0x00000000, 0x00000000, 0x00000000, 0x3fcccccd,
            0x43295bb0, 0x43ca0ff8, 0x45ce4005, 0x3f85aaf9, 0x3f85aaf9, 0x3f85aaf9, 0x4019999a,
            0x4518c035, 0x45330d31, 0x41500000, 0x00000000,
        ]),
    ]

    static func words(_ f: HelicopterFrame) -> [UInt32] {
        var v: [Float] = []
        for l in f.lights { v += [l.x, l.y, l.z, l.r, l.g, l.b, l.sigma] }
        v += [f.search.x, f.search.y, f.search.z, f.search.w]
        if f.beamVisible {
            for b in f.beam { v += [b.x, b.y, b.z] }
            v += [f.beamTaper, f.beamColor.x, f.beamColor.y, f.beamColor.z]
        }
        return v.map { $0 == 0 ? 0 : $0.bitPattern }
    }

    func heliFrame(_ s: HelicopterSystem, _ t: Double) -> HelicopterFrame {
        let eye = SIMD3<Double>(CONFIG.camera.position.e, Self.heliEyeY, -CONFIG.camera.position.n)
        return s.frame(at: t, eye: eye, focal: 1870, pixelRatio: 1, lightsVisibility: 1)
    }

    func testHelicoptersMatchJavaScript() throws {
        let s = HelicopterSystem(terrain: try data().terrain)
        for (k, ref) in Self.heliFull {
            let t = Double(k) * 23.3 + 0.07 * Double(k) * Double(k)
            let w = Self.words(heliFrame(s, t))
            XCTAssertEqual(w.count, ref.count, "frame \(k)")
            for i in 0..<min(w.count, ref.count) {
                XCTAssertEqual(Float(bitPattern: w[i]), Float(bitPattern: ref[i]), "frame \(k), word \(i)")
            }
        }
        for k in 0..<Self.heliHashes.count {
            let t = Double(k) * 23.3 + 0.07 * Double(k) * Double(k)
            let f = heliFrame(s, t)
            XCTAssertEqual(f.beamVisible, Self.heliBeamVisible[k] == 1, "frame \(k)")
            XCTAssertEqual(TrafficTests.fnv(Self.words(f)), Self.heliHashes[k], "frame \(k), t = \(t)")
        }
    }

    /// Both fly smoothly, stay clear of the ground, and the patrol circles its stations.
    func testHelicoptersFlySmoothly() throws {
        let d = try data()
        let s = HelicopterSystem(terrain: d.terrain)
        var onStation = 0, steps = 0
        var pp = s.patrol(at: 0), pc = s.circuit(at: 0)
        func speed(_ a: HelicopterSystem.Position, _ b: HelicopterSystem.Position) -> Double {
            let de = b.e - a.e, dn = b.n - a.n
            return (de * de + dn * dn).squareRoot() / 0.25
        }
        for i in 1...6000 {
            let t = Double(i) * 0.25
            let p = s.patrol(at: t), c = s.circuit(at: t)
            XCTAssertLessThan(speed(pp, p), 90, "patrol at t = \(t)")
            XCTAssertLessThan(speed(pc, c), 60, "circuit at t = \(t)")
            XCTAssertGreaterThan(p.alt - d.terrain.height(p.e, p.n), 100)
            XCTAssertGreaterThan(c.alt - d.terrain.height(c.e, c.n), 60)
            if p.rho > 0.99 { onStation += 1 }
            steps += 1
            pp = p; pc = c
        }
        XCTAssertGreaterThan(Double(onStation) / Double(steps), 0.3) // on its orbit a third of the time, on the way or spiralling the rest
        // the circuit keeps its speed
        XCTAssertEqual(speed(s.circuit(at: 100), s.circuit(at: 100.25)), CONFIG.helicopters.circuit.speed, accuracy: 0.5)
    }

    /// The beam runs from the lamp to the patch on the ground, and the patch is where the shaders light it.
    func testSearchlightGeometry() throws {
        let d = try data()
        let s = HelicopterSystem(terrain: d.terrain)
        var seen = 0
        for i in 0..<400 {
            let f = heliFrame(s, Double(i) * 3.1)
            XCTAssertEqual(f.lights.count, HelicopterSystem.lightCount)
            guard f.beamVisible else { continue }
            seen += 1
            let lamp = f.lights[5], b = f.beam
            let top = (SIMD3<Float>(b[0].x, b[0].y, b[0].z) + SIMD3<Float>(b[1].x, b[1].y, b[1].z)) / 2
            let foot = (SIMD3<Float>(b[2].x, b[2].y, b[2].z) + SIMD3<Float>(b[3].x, b[3].y, b[3].z)) / 2
            XCTAssertEqual(simd_distance(top, SIMD3<Float>(lamp.x, lamp.y, lamp.z)), 0, accuracy: 0.01)
            XCTAssertEqual(foot.x, f.search.x, accuracy: 0.01)
            XCTAssertEqual(foot.z, f.search.y, accuracy: 0.01)
            XCTAssertEqual(Double(foot.y), d.terrain.height(Double(foot.x), Double(-foot.z)), accuracy: 0.05)
            XCTAssertGreaterThan(f.search.w, 0)
            XCTAssertLessThanOrEqual(f.search.w, Float(CONFIG.helicopters.patrol.spotGain))
            XCTAssertGreaterThanOrEqual(f.beamTaper, 1)
            XCTAssertEqual([b[0].u, b[1].u, b[2].u, b[3].u], [-1, 1, -1, 1])
            XCTAssertEqual([b[0].v, b[1].v, b[2].v, b[3].v], [0, 0, 1, 1])
        }
        XCTAssertGreaterThan(seen, 100)
        XCTAssertLessThan(seen, 400) // now and then it goes dark
    }

    // MARK: - the light map

    static let jsLightMap: [(width: Int, height: Int, scale: Double, fnv: UInt64, sum: Int, bounds: [Double])] = [
        (width: 2048, height: 2048, scale: 11.31920337677002, fnv: 0xd22fd4b072676fcb, sum: 214025322, bounds: [-3600, -6600, 0.0001388888888888889, 0.0001388888888888889]),
        (width: 2048, height: 2048, scale: 15.964465141296387, fnv: 0x289946347ed367cc, sum: 130282635, bounds: [-9500, -22500, 4.347826086956522e-05, 4.347826086956522e-05]),
        (width: 1024, height: 860, scale: 12.239787578582764, fnv: 0x7890aa8bbfb8f855, sum: 33158596, bounds: [-17477.115, -44529.627, 1.872521612316758e-05, 2.2306676787652057e-05]),
    ]
    /// (byte offset, r, g, b, a) of a few texels per level
    static let jsLightMapSamples: [[(Int, UInt8, UInt8, UInt8, UInt8)]] = [
        [(96992, 11, 8, 4, 0), (1145568, 8, 5, 7, 0), (2194144, 34, 22, 12, 0), (3242720, 123, 69, 24, 0), (4291296, 9, 8, 6, 0), (5339872, 0, 0, 0, 0), (6388448, 54, 57, 60, 0), (7437024, 50, 39, 31, 0), (8485600, 10, 7, 5, 0), (9534176, 17, 18, 21, 0), (10582752, 50, 33, 17, 0), (11631328, 30, 30, 31, 0), (12679904, 16, 10, 4, 0), (13728480, 0, 0, 0, 0), (14777056, 139, 127, 126, 0), (15825632, 21, 15, 8, 0)],
        [(96992, 0, 0, 0, 0), (1145568, 0, 0, 0, 0), (2194144, 0, 0, 0, 0), (3242720, 0, 0, 0, 0), (4291296, 0, 0, 0, 0), (5339872, 0, 0, 0, 0), (6388448, 0, 0, 0, 0), (7437024, 0, 0, 0, 0), (8485600, 22, 27, 26, 0), (9534176, 0, 0, 0, 0), (10582752, 0, 0, 0, 0), (11631328, 33, 21, 9, 0), (12679904, 22, 14, 6, 0), (13728480, 0, 0, 0, 0), (14777056, 0, 0, 0, 0), (15825632, 0, 0, 0, 0)],
        [(20364, 0, 0, 0, 0), (240524, 0, 0, 0, 0), (460684, 152, 77, 21, 0), (680844, 0, 0, 0, 0), (901004, 111, 75, 42, 0), (1121164, 0, 0, 0, 0), (1341324, 62, 42, 26, 0), (1561484, 0, 0, 0, 0), (1781644, 0, 0, 0, 0), (2001804, 35, 22, 10, 0), (2221964, 0, 0, 0, 0), (2442124, 0, 0, 0, 0), (2662284, 0, 0, 0, 0), (2882444, 2, 1, 1, 0), (3102604, 8, 6, 4, 0), (3322764, 11, 7, 3, 0)],
    ]
    static let maps: LightMaps? = data.map { LightMaps(lights: $0.lights, meta: $0.meta) }

    func testLightMapMatchesJavaScript() throws {
        guard let maps = Self.maps else { throw XCTSkip("data/ not found") }
        XCTAssertEqual(maps.levels.count, 3)
        for (i, ref) in Self.jsLightMap.enumerated() {
            let lv = maps.levels[i]
            XCTAssertEqual(lv.width, ref.width); XCTAssertEqual(lv.height, ref.height)
            XCTAssertEqual(lv.pixels.count, ref.width * ref.height * 4)
            XCTAssertEqual(lv.scale, Float(ref.scale), "level \(i)")
            XCTAssertEqual(lv.bounds, SIMD4<Float>(ref.bounds.map { Float($0) }))
            for (o, r, g, b, a) in Self.jsLightMapSamples[i] {
                XCTAssertEqual([lv.pixels[o], lv.pixels[o + 1], lv.pixels[o + 2], lv.pixels[o + 3]], [r, g, b, a], "level \(i), byte \(o)")
            }
            XCTAssertEqual(lv.pixels.reduce(0) { $0 + Int($1) }, ref.sum, "level \(i)")
            XCTAssertEqual(Self.fnv64(lv.pixels), ref.fnv, "level \(i) differs from the web version")
        }
    }

    /// Streets on black: part of every level is lit, part is dark; the stadium channel is used sparingly.
    func testLightMapIsStreetsOnBlack() throws {
        guard let maps = Self.maps else { throw XCTSkip("data/ not found") }
        for lv in maps.levels {
            var lit = 0, sports = 0
            for o in stride(from: 0, to: lv.pixels.count, by: 4) {
                if lv.pixels[o] > 8 { lit += 1 }
                if lv.pixels[o + 3] > 0 { sports += 1 }
            }
            let n = Double(lv.width * lv.height)
            XCTAssertGreaterThan(Double(lit) / n, 0.03)
            XCTAssertLessThan(Double(lit) / n, 0.95)
            XCTAssertLessThan(Double(sports) / n, 0.1)
        }
        // the nearest level lies over the flats south of the house
        let b = maps.levels[0].bounds
        XCTAssertEqual(b.x, -3600); XCTAssertEqual(b.y, -6600)
    }

    // MARK: - halos and headlight pools

    func testLightHalosMatchJavaScript() throws {
        let d = try data()
        let city = CityLights(lights: d.lights, terrain: d.terrain)
        let h = city.haloVertices
        XCTAssertEqual(h.count, 8934)
        XCTAssertEqual(city.haloIds.count, h.count)
        XCTAssertEqual(city.haloIds, city.haloIds.sorted())
        var pos: [Float] = [], meta: [UInt8] = [], color: [UInt8] = []
        for v in h { pos += [v.x, v.y, v.z]; meta += [v.kind, v.weight, v.r1, v.r2]; color += [v.cr, v.cg, v.cb, v.ca] }
        XCTAssertEqual(Self.fnv64(pos), 0x5f9e9b1ede8b32a9)
        XCTAssertEqual(Self.fnv64(meta), 0x749be4583e8eb562)
        XCTAssertEqual(Self.fnv64(color), 0xf1aeaa449b4259e4)
        // within reach of the house, and never a window, a beacon or a signal
        let reach = Double(CONFIG.lights.nearGrowStart) * 1.02
        for v in h {
            XCTAssertLessThan(hypot(Double(v.x) - CONFIG.camera.position.e, -Double(v.z) - CONFIG.camera.position.n), reach)
            XCTAssertFalse(v.kind == 7 || v.kind == 8 || v.kind == 9)
        }
        // quality: the halos thin out with the lights they belong to
        XCTAssertEqual(city.drawCounts(quality: 1).halos, h.count)
        let half = city.drawCounts(quality: 0.5).halos
        XCTAssertEqual(half, city.haloIds.filter { $0 < UInt32(city.total / 2) }.count)
        XCTAssertEqual(Double(half), Double(h.count) / 2, accuracy: Double(h.count) * 0.06)
    }

    func testCarHalosAndPoolsMatchJavaScript() throws {
        let d = try data()
        let s = TrafficSystem(paths: d.paths, terrain: d.terrain)
        XCTAssertEqual(s.cars.count, 154841)
        func check(_ cars: [CarVertex], _ count: Int, _ path: UInt64, _ car: UInt64, _ wave: UInt64, _ what: String) {
            XCTAssertEqual(cars.count, count, what)
            var a: [Float] = [], b: [Float] = [], c: [Float] = []
            for v in cars {
                a += [v.start, v.count, v.length, v.dir]; b += [v.phase, v.speed, v.lane, v.classRand]; c += [v.waves, v.wavePhase, v.waveAmp, v.fade]
            }
            XCTAssertEqual(Self.fnv64(a), path, what)
            XCTAssertEqual(Self.fnv64(b), car, what)
            XCTAssertEqual(Self.fnv64(c), wave, what)
        }
        check(s.haloCars, 382, 0xb6f56d7072f9cd0e, 0x211321da419466c7, 0x73551206baa55721, "halos")
        check(s.poolCars, 1891, 0xf270302be2a7c3c2, 0x36c969b1d2f6985, 0x21866587a90d13ff, "pools")
        // every halo car is also a pool car (1.9 km lies inside 4.2 km), and all of them are cars
        func key(_ v: CarVertex) -> [Float] { [v.start, v.phase, v.lane, v.dir, v.speed] }
        let all = Set(s.cars.map(key)), pools = Set(s.poolCars.map(key))
        for c in s.haloCars { XCTAssertTrue(pools.contains(key(c))) }
        for c in s.poolCars { XCTAssertTrue(all.contains(key(c))) }
    }
}
