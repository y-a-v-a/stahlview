import XCTest
import simd
@testable import StahlCore

/// Tests of the aircraft port (Aircraft.swift ← src/aircraft.js): two streams of arrivals,
/// one to each runway complex, and a departure off each.
///
/// The reference numbers come from running the real web modules in node (v24) on the
/// repository's data/ ('three' mapped to vendor/three/three.module.js by a module resolve
/// hook): createAircraft(meta, terrain, createLightBank(n)), update(t), then the bank's
/// position, aCol and aSig attributes. One light = [x, y, z, r, g, b, sigma] as float32 bit
/// patterns, like AircraftVertex. Hashes are FNV-1a over those 75 × 7 words, with −0
/// counted as +0 and the position of a slot that is off counted as the origin (the web
/// version's bank.off() leaves the old position in place):
/// h = 2166136261; for (w of words) h = Math.imul(h ^ w, 16777619) >>> 0.
/// If data/ changes (the runway heights come from the terrain), regenerate these constants.
final class AircraftTests: XCTestCase {
    static let data: DataSet? = TrafficTests.data
    /// On a terrain decoded bit for bit as data.js does it (see TrafficTests.jsExactTerrain).
    static let jsSystem: AircraftSystem? = data.flatMap { d in TrafficTests.jsTerrain.map { AircraftSystem(meta: d.meta, terrain: $0) } }

    func jsSystem() throws -> AircraftSystem {
        guard let s = Self.jsSystem else { throw XCTSkip("data/ not found") }
        return s
    }

    static func words(_ v: [AircraftVertex]) -> [UInt32] {
        v.flatMap { [$0.x, $0.y, $0.z, $0.r, $0.g, $0.b, $0.sigma].map { $0 == 0 ? 0 : $0.bitPattern } }
    }

    // MARK: - Reference values from the JS run

    /// Hashes at t_k = k · 15.37 + 0.013 · k · k s, k = 0 … 239 (0 … ~4400 s).
    static let jsHashes: [UInt32] = [
        1147352615, 1084677404, 3912481194, 3605484261, 90830508, 2357052301, 291482579, 2992786182,
        2805057128, 1836035560, 3311511631, 2735062572, 523055440, 2189550403, 1235774068, 116195191,
        393220846, 965324014, 3400116476, 3429733946, 1486671902, 769364163, 1227446187, 3642634177,
        830280172, 1431487928, 2514580516, 457061885, 3861153720, 2013414432, 243631758, 1234486926,
        3461025550, 3715090360, 1175388996, 1299420301, 4029781542, 3555449630, 3911913794, 1193172674,
        591551350, 767324241, 3748635244, 2481786580, 3520667506, 3062761710, 2637626778, 2838636438,
        2766680018, 116533891, 1539661561, 2147527894, 3659829893, 3477004613, 3400214846, 428345713,
        2587377563, 2151508113, 1957436815, 513560484, 1790338858, 3644496379, 1258760805, 42446993,
        1055155840, 945025210, 1212504960, 3581106503, 3936289169, 1092590652, 4154135285, 2098872452,
        3406925755, 4151331728, 405192788, 1255825267, 454148798, 3631062938, 588515837, 1239769207,
        3445234860, 4189925068, 2474540530, 348576331, 1743109610, 1490580163, 775727881, 3514680910,
        2210849475, 641898955, 2775617962, 3839316449, 3471185220, 3402100004, 1738176305, 769546469,
        143764466, 1395489535, 2133910598, 427269258, 2048914204, 2791602581, 2312146274, 2448743191,
        1079139136, 2107843297, 1150069533, 2137946655, 4235411135, 664536809, 4214091909, 3894552076,
        3414629537, 1375558518, 2905823272, 2662433425, 1446795599, 2532864782, 3141837, 578397991,
        1281664930, 3733441791, 3348789513, 570824723, 2921347558, 3898351172, 4015375498, 2030643579,
        4122715614, 4153253473, 678831558, 2068770924, 22592397, 1253771374, 816319967, 344340726,
        488857007, 293673482, 739955366, 1226049133, 103956995, 4219368961, 2184329142, 80721267,
        1345966086, 1143497349, 4039480127, 2562976708, 4007808010, 2897251962, 1260653481, 3821745428,
        1111064313, 2159513348, 3551446267, 133842138, 1571273540, 1710834133, 884529772, 2991693720,
        1639097700, 2991466615, 3993790181, 1678951556, 3718768580, 3488946610, 3403652034, 4060856431,
        2792715079, 2168278176, 357435983, 659166294, 3555080061, 4245451733, 3479357329, 862102065,
        1731698128, 2248728328, 1161932280, 3450708361, 2411875497, 2092136744, 4163616235, 1420305220,
        992803034, 3516519438, 1822293353, 983261405, 3184623728, 1937291387, 2469554776, 367331955,
        130297254, 1837660017, 2425906731, 1542548384, 1825283180, 2630773554, 2124684292, 253657974,
        1097705589, 1321260153, 3692691861, 3251358706, 2099285477, 67053431, 3775910134, 3053726581,
        588835693, 2103347941, 4122054247, 424312470, 1741358056, 3044366868, 1727069522, 2023232114,
        2277895362, 1472146982, 1548170284, 4045465070, 4135637527, 1042777193, 3113530768, 72815411,
        4053306730, 2768925954, 1816332501, 3568830658, 4266788963, 3112811121, 716491774, 282071789,
        2980217461, 1847003231, 3399970851, 2805001, 3798938872, 3613951278, 2223213305, 3564952420,
    ]
    /// How many of the lights are lit at those times.
    static let jsLit: [Int] = [
        42, 46, 43, 43, 43, 43, 43, 44, 43, 43, 41, 43, 45, 43, 43, 42, 47, 46, 46, 39, 46, 44, 43, 43,
        45, 45, 43, 40, 37, 41, 41, 48, 47, 45, 46, 46, 45, 43, 47, 47, 46, 40, 41, 42, 41, 41, 40, 44,
        43, 45, 46, 47, 44, 47, 46, 45, 43, 44, 43, 42, 45, 43, 43, 40, 43, 45, 44, 43, 45, 48, 46, 42,
        42, 44, 46, 45, 44, 44, 43, 42, 39, 44, 43, 44, 40, 41, 47, 45, 43, 46, 46, 46, 45, 46, 45, 46,
        41, 40, 41, 40, 40, 44, 45, 46, 44, 45, 45, 44, 46, 45, 46, 45, 39, 41, 45, 46, 44, 43, 42, 42,
        42, 47, 49, 44, 43, 43, 43, 47, 43, 46, 42, 42, 42, 43, 43, 43, 41, 44, 45, 43, 47, 45, 44, 43,
        46, 45, 44, 43, 42, 41, 42, 38, 42, 47, 46, 45, 46, 44, 42, 46, 45, 42, 42, 40, 42, 45, 44, 44,
        43, 48, 47, 45, 45, 42, 46, 42, 42, 46, 44, 43, 39, 43, 43, 42, 42, 45, 43, 44, 43, 47, 46, 46,
        44, 42, 44, 44, 43, 40, 42, 40, 44, 47, 47, 44, 46, 44, 45, 47, 42, 41, 40, 41, 44, 45, 42, 46,
        47, 46, 45, 46, 44, 43, 41, 41, 45, 47, 43, 43, 44, 43, 46, 46, 42, 42, 43, 49, 42, 44, 42, 42,
    ]
    /// t = 100.5 s: the first ten lights, [x, y, z, r, g, b, sigma]
    static let js_t100_5: [UInt32] = [
        0x474b3d66, 0x4538a64d, 0x46188625, 0x420223cc, 0x420223cc, 0x420223cc, 0x40a00000,
        0x474b3f97, 0x4538a64d, 0x4618cd9b, 0x404ccccd, 0x3d3d517f, 0x3c87d492, 0x3fcccccd,
        0x474b3b34, 0x4538a64d, 0x46183eae, 0x3dc1b424, 0x404ccccd, 0x3f04bc06, 0x3fcccccd,
        0x474b3d66, 0x4538c64d, 0x46188625, 0x00000000, 0x00000000, 0x00000000, 0x40000000,
        0x474b3d66, 0x4538764d, 0x46188625, 0x00000000, 0x00000000, 0x00000000, 0x3fe66666,
        0x47209764, 0x45149e88, 0x462d7865, 0x41fdc32b, 0x41fdc32b, 0x41fdc32b, 0x40a00000,
        0x47209995, 0x45149e88, 0x462dbfdc, 0x404ccccd, 0x3d3d517f, 0x3c87d492, 0x3fcccccd,
        0x47209532, 0x45149e88, 0x462d30ee, 0x3dc1b424, 0x404ccccd, 0x3f04bc06, 0x3fcccccd,
        0x47209764, 0x4514be88, 0x462d7865, 0x00000000, 0x00000000, 0x00000000, 0x40000000,
        0x47209764, 0x45146e88, 0x462d7865, 0x00000000, 0x00000000, 0x00000000, 0x3fe66666,
    ]

    // MARK: - Equality with the JS run

    func testLightCount() {
        XCTAssertEqual(AircraftSystem.lightCount, 75)
    }

    func testFirstLightsMatchJavaScript() throws {
        let w = Self.words(try jsSystem().lights(at: 100.5))
        for k in 0..<Self.js_t100_5.count {
            XCTAssertEqual(Float(bitPattern: w[k]), Float(bitPattern: Self.js_t100_5[k]), "light \(k / 7), component \(k % 7)")
        }
    }

    func testHashesMatchJavaScript() throws {
        let s = try jsSystem()
        for k in 0..<Self.jsHashes.count {
            let t = Double(k) * 15.37 + 0.013 * Double(k) * Double(k)
            let v = s.lights(at: t)
            XCTAssertEqual(TrafficTests.fnv(Self.words(v)), Self.jsHashes[k], "t = \(t)")
            XCTAssertEqual(v.filter { $0.r + $0.g + $0.b > 0 }.count, Self.jsLit[k], "t = \(t)")
        }
    }

    // MARK: - Behaviour

    func testOffSlotsAndGeometry() throws {
        let s = try jsSystem()
        let fwd = SIMD2(Float(sin(263 * Double.pi / 180)), Float(cos(263 * Double.pi / 180)))
        var sawOff = false, sawLit = false
        for t in stride(from: 0.0, to: 1200, by: 7.3) {
            let v = s.lights(at: t)
            XCTAssertEqual(v.count, AircraftSystem.lightCount)
            for slot in 0..<(AircraftSystem.lightCount / 5) {
                let l = Array(v[slot * 5..<slot * 5 + 5])
                if l.allSatisfy({ $0 == .off }) { sawOff = true; continue }
                XCTAssertFalse(l.contains(.off), "a slot is either all off or all placed")
                sawLit = true
                // wingtips 36 m apart, perpendicular to the track, at the body's height
                let red = SIMD2(l[1].x, l[1].z), green = SIMD2(l[2].x, l[2].z), body = SIMD2(l[0].x, l[0].z)
                XCTAssertEqual(simd_distance(red, green), 36, accuracy: 0.01)
                XCTAssertEqual(simd_distance((red + green) / 2, body), 0, accuracy: 0.01)
                XCTAssertEqual(abs(simd_dot(simd_normalize(red - green), SIMD2(fwd.x, -fwd.y))), 0, accuracy: 1e-3)
                // the strobe 2 m above, the beacon 3 m below
                XCTAssertEqual(l[3].y - l[0].y, 2, accuracy: 1e-3)
                XCTAssertEqual(l[4].y - l[0].y, -3, accuracy: 1e-3)
                XCTAssertEqual([l[0].sigma, l[1].sigma, l[2].sigma, l[3].sigma, l[4].sigma], [5, 1.6, 1.6, 2, 1.8])
                // red light on the red wing, green on the green one
                if l[1].r > 0 { XCTAssertGreaterThan(l[1].r, l[1].g); XCTAssertGreaterThan(l[2].g, l[2].r) }
            }
        }
        XCTAssertTrue(sawOff); XCTAssertTrue(sawLit)
    }

    /// Two strings of pearls: both runway complexes have arrivals on final at the same time,
    /// side by side (the complexes lie a couple of kilometres apart across the approach).
    func testTwoParallelApproachStreams() throws {
        let s = try jsSystem()
        XCTAssertEqual(s.streams.count, 2)
        XCTAssertEqual(s.departures.count, 2)
        let de = s.streams[0].e - s.streams[1].e, dn = s.streams[0].n - s.streams[1].n
        let across = abs(de * s.left.e + dn * s.left.n)
        XCTAssertGreaterThan(across, 1000); XCTAssertLessThan(across, 3500)
        var both = 0, samples = 0
        for t in stride(from: 0.0, to: 3000, by: 11.0) {
            let v = s.lights(at: t)
            var onFinal = [0, 0]
            for (i, st) in s.streams.enumerated() {
                for k in 0..<st.count where v[st.first + k * 5].r > 0 { onFinal[i] += 1 }
            }
            samples += 1
            if onFinal[0] >= 2 && onFinal[1] >= 2 { both += 1 }
        }
        XCTAssertGreaterThan(Double(both) / Double(samples), 0.9)
    }

    /// Arrivals descend along the glideslope toward their threshold and never pop.
    func testArrivalsDescendSmoothly() throws {
        let s = try jsSystem()
        var previous = s.lights(at: 0)
        for step in 1...600 {
            let now = s.lights(at: Double(step) * 0.5)
            for slot in 0..<13 {
                let a = previous[slot * 5], b = now[slot * 5]
                if a == .off || b == .off { continue }
                let moved = simd_distance(SIMD3(a.x, a.y, a.z), SIMD3(b.x, b.y, b.z))
                if moved > 1000 { continue } // wrapped around to the far end of the approach
                XCTAssertLessThan(moved, 45, "slot \(slot) at step \(step)")
                XCTAssertLessThanOrEqual(b.y, a.y + 0.01, "an arrival never climbs")
            }
            previous = now
        }
    }
}
