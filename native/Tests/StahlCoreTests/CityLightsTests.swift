import XCTest
import simd
@testable import StahlCore

/// Shared real data set for the tests that need it (loaded once).
enum CityTestData {
    static let set: DataSet? = {
        guard let dir = DataSet.locate() else { return nil }
        return try? DataSet.load(directory: dir)
    }()
    static func require() throws -> DataSet {
        guard let s = set else { throw XCTSkip("data/ not found") }
        return s
    }

    /// The terrain exactly as the web version decodes it: `u16 / 20 − 200` in double, then
    /// rounded once to float32. The raw u16 is recovered from each Float sample, so the
    /// exact cross-checks hold whichever way DataModel decodes. (An earlier DataModel did the
    /// math in Float, rounding twice: one float32 ulp off for 60 % of the light heights.)
    /// The *WithDataSetTerrain tests check that DataModel now matches this exactly.
    static let jsTerrain: Terrain? = {
        guard let t = set?.terrain else { return nil }
        func fix(_ g: HeightGrid) -> HeightGrid {
            let z = g.z.map { v -> Float in
                let u = ((Double(v) + 200) * 20).rounded()
                return Float(u / 20 - 200)
            }
            return HeightGrid(w: g.w, h: g.h, z: z, e0: g.e0, de: g.de, n0: g.n0, dn: g.dn)
        }
        return Terrain(near: fix(t.near), mid: fix(t.mid), far: fix(t.far))
    }()
    static func requireJSTerrain() throws -> (DataSet, Terrain) {
        let s = try require()
        return (s, jsTerrain!)
    }
}

/// FNV-1a 64 over the raw bytes of an array of plain structs.
func cityFNV1a64<T>(_ a: [T]) -> UInt64 {
    a.withUnsafeBytes { raw in
        var h: UInt64 = 0xcbf29ce484222325
        for b in raw { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }
}

/// Reference values from the real web modules, produced by running src/lights.js
/// (createLights with relocate = null, lightDensity) and src/sectors.js in node 24 on the
/// repository's data/ (three resolved to vendor/three/three.module.js through a module
/// resolve hook), bins re-sorted by sector key. Regenerate if the data or the JS changes.
enum JSRefLights {
    static let binCount = 93
    /// (sector key, light count) of every bin, by key
    static let bins: [(key: Int, count: Int)] = [(0, 8), (1, 6), (2, 9), (3, 9), (4, 6), (5, 24), (6, 60), (7, 199), (8, 1500), (9, 1160), (10, 780), (11, 911), (12, 794), (13, 861), (14, 1022), (15, 839), (16, 816), (17, 842), (18, 612), (19, 1073), (20, 1177), (21, 1721), (22, 1503), (23, 1017), (24, 1116), (25, 313), (26, 312), (27, 245), (28, 61), (29, 28), (30, 13), (31, 9), (32, 2), (33, 2), (34, 2), (35, 3), (72, 4176), (73, 7693), (74, 5253), (75, 5123), (76, 4922), (77, 4666), (78, 5177), (79, 7874), (80, 6894), (81, 7008), (82, 7331), (83, 7136), (84, 6867), (85, 10183), (86, 15992), (87, 3099), (88, 2098), (89, 1195), (90, 1098), (91, 377), (136, 1493), (137, 8086), (138, 11898), (139, 48506), (140, 39195), (141, 13428), (142, 9913), (143, 8690), (144, 8354), (145, 7448), (146, 8816), (147, 10808), (148, 9069), (149, 9122), (150, 13720), (151, 22507), (152, 10705), (153, 2367), (154, 757), (155, 122), (200, 998), (201, 19567), (202, 14099), (203, 24301), (204, 34417), (205, 46481), (206, 50447), (207, 38036), (208, 38980), (209, 31055), (210, 25845), (211, 8791), (212, 868), (213, 120), (216, 855), (217, 271), (218, 58)]
    /// FNV-1a 64 of all 713410 vertices as 20-byte LightVertex records, bins in key order
    static let vertexFNV: UInt64 = 0xe2dc404d932eb5ea
    /// (file index, x, y, z, kind, weight, r1, r2, cr, cg, cb, ca)
    static let samples: [(Int, Float, Float, Float, [UInt8])] = [
        (0, 31005.677734375, 94.26533508300781, 14921.6201171875, [11, 80, 203, 186, 211, 227, 255, 83]),
        (1, -3305.334716796875, 25.674055099487305, 11017.0263671875, [0, 33, 157, 160, 255, 170, 85, 239]),
        (2, -8859.6357421875, 80.60745239257812, 6227.94873046875, [7, 16, 149, 92, 255, 225, 177, 45]),
        (3, 28174.744140625, 66.13980865478516, 17656.4765625, [2, 27, 40, 3, 255, 148, 54, 214]),
        (5, 23460.595703125, 18.653844833374023, 38741.828125, [10, 80, 170, 213, 255, 201, 143, 5]),
        (6, -4182.97314453125, 94.09051513671875, 4261.287109375, [6, 16, 144, 143, 255, 148, 54, 145]),
        (7, 19410.583984375, 194.49258422851562, 80.33528137207031, [0, 58, 217, 212, 255, 182, 103, 148]),
        (8, 11731.0458984375, 34.522621154785156, 36082.8984375, [15, 16, 47, 117, 255, 129, 36, 252]),
        (11, -5759.7880859375, 49.3736457824707, 9559.302734375, [1, 32, 224, 94, 255, 212, 160, 123]),
        (14, 18977.0625, 178.79202270507812, 1030.4893798828125, [3, 27, 235, 215, 255, 182, 103, 243]),
        (22, 9662.8505859375, 50.32659149169922, 20465.896484375, [9, 27, 53, 251, 23, 255, 135, 121]),
        (42, -6348.955078125, 147.9884033203125, 4469.240234375, [7, 16, 157, 243, 238, 240, 255, 105]),
        (84, -1092.0889892578125, 35.325443267822266, 17784.39453125, [13, 16, 123, 201, 39, 78, 255, 14]),
        (394, 10203.9384765625, 114.67151641845703, 5462.48974609375, [5, 33, 202, 205, 255, 148, 54, 176]),
        (504, 11253.51953125, 27.19754409790039, 38388.85546875, [4, 27, 250, 55, 255, 222, 177, 59]),
        (1000, 9376.82421875, 131.7692413330078, 3335.074951171875, [2, 27, 85, 225, 255, 161, 69, 131]),
        (1125, 20850.498046875, 20.76185417175293, 32098.2734375, [12, 16, 161, 33, 255, 240, 211, 28]),
        (1228, -1066.012451171875, 50.795589447021484, 18628.521484375, [14, 16, 61, 174, 236, 241, 255, 31]),
        (2395, 23488.302734375, 52.736759185791016, 35157.37109375, [16, 16, 4, 255, 240, 246, 255, 64]),
        (5230, 8874.8505859375, 115.92659759521484, 38986.71875, [8, 16, 135, 95, 255, 26, 15, 190]),
        (12345, -3848.052490234375, 27.67449951171875, 9678.3291015625, [10, 29, 183, 199, 255, 185, 116, 224]),
        (15013, 6271.27197265625, 55.492767333984375, 12938.541015625, [0, 42, 207, 221, 255, 148, 54, 218]),
        (30026, -6204.71923828125, 70.17314910888672, 7373.05908203125, [2, 27, 51, 19, 255, 161, 69, 135]),
        (45039, 35636.70703125, 44.67194747924805, 29804.6328125, [6, 80, 106, 92, 194, 234, 222, 125]),
        (60052, 4719.71826171875, 39.94011306762695, 28432.416015625, [2, 27, 178, 94, 255, 170, 85, 228]),
        (75065, 24772.572265625, 22.435625076293945, 39717.9765625, [11, 80, 112, 142, 211, 227, 255, 82]),
        (90078, 22609.033203125, 45.4909782409668, 20212.794921875, [11, 80, 242, 19, 255, 135, 44, 194]),
        (99999, 10296.021484375, 156.68992614746094, 280.7637634277344, [10, 29, 204, 140, 255, 160, 87, 144]),
        (105091, -1487.3114013671875, 284.06622314453125, 34469.89453125, [0, 80, 242, 126, 236, 240, 255, 6]),
        (120104, -5278.1875, 61.30327224731445, 6709.5244140625, [6, 24, 250, 165, 255, 57, 155, 94]),
        (135117, 8191.97119140625, 22.369104385375977, 41701.73828125, [11, 80, 241, 233, 255, 212, 160, 83]),
        (150130, -568.1136474609375, 52.690608978271484, 3242.727294921875, [6, 16, 203, 176, 194, 234, 222, 57]),
        (165143, 4326.12548828125, 36.81476974487305, 27110.134765625, [7, 16, 178, 17, 255, 225, 177, 106]),
        (180156, 8855.29296875, 111.42582702636719, 4107.37451171875, [7, 16, 112, 191, 255, 212, 151, 82]),
        (195169, -4829.18212890625, 66.41752624511719, 6535.09033203125, [10, 22, 217, 139, 255, 160, 87, 173]),
        (210182, 29846.90234375, 35.47975540161133, 27883.802734375, [2, 27, 206, 208, 255, 182, 103, 193]),
        (225195, 50.38908004760742, 54.97704315185547, 17146.169921875, [7, 16, 78, 123, 255, 225, 177, 39]),
        (240208, 6717.83251953125, 81.58067321777344, 4213.4033203125, [7, 16, 17, 33, 238, 240, 255, 82]),
        (250000, 33980.84765625, 38.116127014160156, 37950.375, [3, 27, 33, 58, 255, 182, 103, 163]),
        (255221, -207.11668395996094, 46.43685531616211, 15563.9482421875, [3, 27, 208, 174, 255, 148, 54, 224]),
        (270234, -10053.4521484375, 52.483272552490234, 7897.04638671875, [7, 16, 16, 122, 238, 240, 255, 39]),
        (500000, 24154.8828125, 147.29779052734375, 482.56036376953125, [2, 27, 158, 221, 255, 148, 54, 239]),
        (713409, -6779.2177734375, 88.23832702636719, 6293.6181640625, [5, 26, 195, 247, 255, 170, 85, 240]),
    ]
    /// (key, center x, y, z, radius) of every 9th bin
    static let binBounds: [(Int, Double, Double, Double, Double)] = [
        (0, 25.534883975982666, 243.85393212926562, -209.0205192565918, 146.19404451309202),
        (9, 1284.5424461364746, 171.40085293450628, 223.30303812026978, 1362.4499304756202),
        (18, -207.9315708875656, 121.67926950818376, 1293.8510780334473, 1365.1915228182984),
        (27, -1314.1469802856445, 288.26469262706104, -144.37720108032227, 1328.3533236118622),
        (72, 4752.3138427734375, 143.3544085531423, -144.37720108032227, 2572.170618861017),
        (81, 600.0334575176239, 88.20926340613457, 4750.7293701171875, 2653.038970547691),
        (90, -4737.0992431640625, 248.1409264218692, 609.4528255462646, 2647.2672223231393),
        (143, 5158.1298828125, 55.18530146277084, 10560.419189453125, 5923.440899992637),
        (152, -10497.568359375, 96.36962206870673, 5222.728271484375, 5902.034231057307),
        (205, 23135.45361328125, -95.57520842132143, 26544.4189453125, 22927.977644324135),
        (216, -15666.83349609375, 46.21411122945675, 6772.457763671875, 2946.7148842019274),
    ]
    /// setQuality(q): (q, uQualityGain, per-bin draw counts by key)
    static let quality: [(Double, Double, [Int])] = [
        (1, 1, [8, 6, 9, 9, 6, 24, 60, 199, 1500, 1160, 780, 911, 794, 861, 1022, 839, 816, 842, 612, 1073, 1177, 1721, 1503, 1017, 1116, 313, 312, 245, 61, 28, 13, 9, 2, 2, 2, 3, 4176, 7693, 5253, 5123, 4922, 4666, 5177, 7874, 6894, 7008, 7331, 7136, 6867, 10183, 15992, 3099, 2098, 1195, 1098, 377, 1493, 8086, 11898, 48506, 39195, 13428, 9913, 8690, 8354, 7448, 8816, 10808, 9069, 9122, 13720, 22507, 10705, 2367, 757, 122, 998, 19567, 14099, 24301, 34417, 46481, 50447, 38036, 38980, 31055, 25845, 8791, 868, 120, 855, 271, 58]),
        (0.5, 2, [4, 5, 6, 4, 4, 12, 28, 98, 728, 553, 395, 459, 386, 434, 485, 392, 396, 425, 302, 571, 610, 849, 741, 519, 565, 155, 140, 128, 29, 11, 5, 6, 1, 0, 1, 1, 2083, 3833, 2619, 2502, 2396, 2330, 2599, 4002, 3395, 3526, 3671, 3556, 3389, 5099, 7964, 1491, 1071, 624, 541, 216, 747, 3990, 5922, 24220, 19660, 6703, 4930, 4333, 4180, 3695, 4459, 5490, 4546, 4556, 6786, 11325, 5293, 1201, 376, 57, 513, 9895, 7015, 12283, 17070, 23415, 25256, 19036, 19454, 15485, 12925, 4444, 434, 56, 430, 141, 29]),
        (0.37, 2.702709870018677, [4, 5, 3, 4, 3, 9, 21, 71, 542, 383, 287, 336, 290, 314, 351, 288, 292, 339, 237, 431, 457, 638, 563, 392, 413, 115, 108, 93, 19, 11, 3, 3, 0, 0, 0, 1, 1519, 2821, 1925, 1845, 1752, 1752, 1968, 2970, 2489, 2600, 2748, 2626, 2530, 3726, 5948, 1088, 808, 475, 394, 158, 541, 2957, 4388, 17969, 14626, 4943, 3600, 3218, 3085, 2727, 3319, 4075, 3294, 3396, 5097, 8481, 3920, 902, 276, 42, 375, 7228, 5165, 9058, 12599, 17360, 18532, 14102, 14385, 11436, 9611, 3286, 321, 40, 314, 101, 24]),
        (0.001, 1000.5750350631137, [0, 0, 0, 0, 0, 0, 0, 0, 6, 1, 0, 1, 0, 1, 1, 0, 1, 0, 0, 2, 0, 2, 0, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 2, 6, 4, 2, 4, 6, 6, 5, 7, 5, 12, 7, 11, 14, 5, 3, 1, 0, 1, 0, 8, 5, 52, 34, 15, 10, 5, 8, 7, 10, 11, 12, 8, 6, 26, 9, 0, 2, 0, 1, 21, 9, 32, 37, 50, 53, 44, 50, 22, 34, 6, 2, 0, 0, 0, 0]),
        (0, 713410, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    ]
    static let densW = 384, densH = 322
    static let densFNV: UInt64 = 0xcd0860a054f53178
    static let densSum = 14789749
    static let densPixels: [(Int, UInt8)] = [(0, 0), (1000, 0), (50000, 0), (100000, 171), (123456, 129), (123647, 69)]
    static let pollAz: [Double] = [
        0.18, 0.18, 0.18, 0.18001362567090132, 0.18058948241831918, 0.20020957229692668, 0.26640690080822327, 0.36794116915779146, 0.5164403228754653, 0.6829343778661441, 0.8327166326465605, 0.9424915819291793, 0.9965697872705113, 1, 0.9818318206846048, 0.9523303943002226, 0.9211121100026101, 0.8799753507293451, 0.8226380147290913, 0.7622603421883731, 0.7093399314111044, 0.6716543216974553, 0.6305037813642917, 0.5706582459250852, 0.48645719202230064, 0.39020061136505757, 0.3027830606607054, 0.24324231974226185, 0.20740902325986244, 0.19154890457434837, 0.18321136549085426, 0.18034591627839222, 0.18, 0.18, 0.18, 0.18,
    ]
    static let densBounds: [Double] = [-17477.115, -44529.627, 0.00001872521612316758, 0.000022306676787652057]
}

final class CityLightsTests: XCTestCase {

    // MARK: synthetic helpers

    /// Flat terrain at height z everywhere.
    static func flatTerrain(_ z: Float = 100) -> Terrain {
        let g = { (de: Double) in HeightGrid(w: 4, h: 4, z: [Float](repeating: z, count: 16), e0: -200000, de: de, n0: 200000, dn: de) }
        return Terrain(near: g(130000), mid: g(130000), far: g(130000))
    }

    static func syntheticLights(_ n: Int, seed: UInt32 = 7) -> DecodedLights {
        var r = LCG(seed: seed)
        var e = [Float](), no = [Float](), h = [Float](), kind = [UInt8](), w = [UInt8]()
        for _ in 0..<n {
            e.append(Float((r.next() - 0.5) * 50000))
            no.append(Float(-r.next() * 40000))
            h.append(Float(Double(Int(r.next() * 200)) * 0.1))
            kind.append(UInt8(Int(r.next() * 18)))  // includes 17 → clamped to 16
            w.append(UInt8(8 + Int(r.next() * 24)))
        }
        return DecodedLights(n: n, e: e, no: no, h: h, kind: kind, weight: w)
    }

    // MARK: palette

    func testPaletteCumulativeTable() {
        let t = LightPalette.table
        XCTAssertEqual(t.count, 17)
        for (k, entries) in t.enumerated() {
            XCTAssertFalse(entries.isEmpty, "kind \(k)")
            XCTAssertEqual(entries.last!.cum, 1, accuracy: 1e-12, "kind \(k)")
            for j in 1..<max(1, entries.count) where entries.count > 1 {
                XCTAssertGreaterThan(entries[j].cum, entries[j - 1].cum, "kind \(k)")
            }
        }
        // sizes follow buildPalette: 5 sodium + 2 warm + 3 cool for the streets
        XCTAssertEqual(t[0].count, 10)
        XCTAssertEqual(t[5].count, 7)
        XCTAssertEqual(t[6].count, 3 + 2 + 2 + 5 + 5)
        XCTAssertEqual(t[10].count, 4 + 2 + 1)
        XCTAssertEqual(t[15].count, 4)
        XCTAssertEqual(t[4].map(\.cum), t[3].map(\.cum))
        // kind 0: sodium takes the first 58 %
        XCTAssertEqual(t[0][4].cum, 0.58, accuracy: 1e-12)
        XCTAssertEqual(t[2][4].cum, 0.90, accuracy: 1e-12)
    }

    func testSodiumFlag() {
        for h in CONFIG.palette.sodium { XCTAssertTrue(LightPalette.isSodium(LightsJS.srgbHexToLinearDouble(h)), h) }
        XCTAssertTrue(LightPalette.isSodium(LightsJS.srgbHexToLinearDouble(CONFIG.palette.port)))
        for h in CONFIG.palette.ledCool + CONFIG.palette.ledWarm + CONFIG.palette.mercury + CONFIG.palette.office {
            XCTAssertFalse(LightPalette.isSodium(LightsJS.srgbHexToLinearDouble(h)), h)
        }
        // the JS rule (r > 0.6, b < r/4) also flags the red beacon: it gets the HPS warm-up tint on the web too
        XCTAssertTrue(LightPalette.isSodium(LightsJS.srgbHexToLinearDouble(CONFIG.palette.beacon)))
        XCTAssertFalse(LightPalette.isSodium(LightsJS.srgbHexToLinearDouble(CONFIG.palette.tv)))
        // the encoded table carries the flag
        XCTAssertEqual(LightPalette.encoded[2][0].sodium, 128)
        XCTAssertEqual(LightPalette.encoded[7][0].sodium, 0)
        // the double conversion agrees with the Float one in Config.swift
        let c = LightsJS.srgbHexToLinearDouble("#ffa94d"), f = srgbHexToLinear("#ffa94d")
        XCTAssertEqual(Float(c.y), f.y)
    }

    func testJSArithmetic() {
        XCTAssertEqual(LightsJS.round(2.5), 3)
        XCTAssertEqual(LightsJS.round(-2.5), -2)
        XCTAssertEqual(LightsJS.round(-0.5), 0)
        XCTAssertEqual(LightsJS.round(0.49999999999999994), 0)
        XCTAssertEqual(LightsJS.round(1.4999), 1)
        XCTAssertEqual(LightsJS.hypot(3, 4), 5)
        XCTAssertEqual(LightsJS.hypot(-3, 0), 3)
        XCTAssertEqual(LightsJS.hypot(0, 0), 0)
        XCTAssertEqual(LightsJS.double(fromFloatLiteral: 1.45), 1.45)
        XCTAssertEqual(LightsJS.double(fromFloatLiteral: 0.55), 0.55)
    }

    // MARK: sectors

    func testSectorKeyEdges() {
        let ce = CONFIG.camera.position.e, cn = CONFIG.camera.position.n
        func key(bearing: Double, dist: Double) -> Int {
            let a = bearing * .pi / 180
            return sectorKey(e: ce + dist * sin(a), n: cn + dist * cos(a))
        }
        XCTAssertEqual(sectorKey(e: ce, n: cn + 100), 0)              // due north, band 0, sector 0
        XCTAssertEqual(sectorKey(e: ce, n: cn), 0)                    // at the eye: atan2(0, 0) = 0
        XCTAssertEqual(sectorKey(e: ce + 2499.999, n: cn), 9)          // due east, just inside band 0
        XCTAssertEqual(sectorKey(e: ce + 2500, n: cn), 64 + 9)         // band edges are inclusive above
        XCTAssertEqual(sectorKey(e: ce, n: cn - 7000), 2 * 64 + 18)    // due south
        XCTAssertEqual(sectorKey(e: ce, n: cn - 6999.99), 1 * 64 + 18)
        XCTAssertEqual(sectorKey(e: ce - 16000, n: cn), 3 * 64 + 27)   // due west
        XCTAssertEqual(sectorKey(e: ce - 1e6, n: cn), 3 * 64 + 27)     // far beyond the last band
        XCTAssertEqual(key(bearing: 9.99, dist: 100), 0)
        XCTAssertEqual(key(bearing: 10.01, dist: 100), 1)
        XCTAssertEqual(key(bearing: 359.99, dist: 100), 35)            // just west of north
        XCTAssertEqual(key(bearing: 180.01, dist: 3000), 64 + 18)
        XCTAssertEqual(key(bearing: 179.99, dist: 3000), 64 + 17)
        // every key is band·64 + 0…35
        for b in stride(from: 0.0, to: 360, by: 0.7) {
            for d in [1.0, 2600, 9000, 20000] {
                let k = key(bearing: b, dist: d)
                XCTAssertTrue((0...3).contains(k / 64) && (0..<36).contains(k % 64))
            }
        }
    }

    func testCurvedBoundingSphere() {
        let ce = Float(CONFIG.camera.position.e), cz = Float(-CONFIG.camera.position.n)
        // one point at the eye: the point itself plus the 40 m margin
        let s0 = curvedBoundingSphere([V3(ce, 10, cz)])
        XCTAssertEqual(s0.center, V3(ce, 10, cz))
        XCTAssertEqual(s0.radius, 40, accuracy: 1e-5)
        // two points 10 km east: the curvature drop and the 0.04·distance margin
        let d: Float = 10000
        let s = curvedBoundingSphere([V3(ce + d, 0, cz), V3(ce + d, 0, cz - 100)])
        let curv = CONFIG.earth.curv
        let d2a = Double(d) * Double(d), d2b = d2a + 100 * 100
        XCTAssertEqual(Double(s.center.y), -(d2a + d2b) / 2 * curv, accuracy: 1e-3)
        let dy = (d2b - d2a) * curv
        XCTAssertEqual(Double(s.radius), (100 * 100 + dy * dy).squareRoot() / 2 + 40 + 0.04 * d2b.squareRoot(), accuracy: 1e-3)
        // matches the box sphere of the curved points
        let curved = [V3(ce + d, Float(-d2a * curv), cz), V3(ce + d, Float(-d2b * curv), cz - 100)]
        XCTAssertEqual(BoundingSphere(boxOf: curved).center.x, s.center.x, accuracy: 1e-2)
    }

    // MARK: synthetic lights

    func testVertexEncodingSynthetic() {
        let n = 3000
        let L = Self.syntheticLights(n)
        let terrain = Self.flatTerrain(100)
        let city = CityLights(lights: L, terrain: terrain)
        XCTAssertEqual(city.total, n)
        XCTAssertEqual(city.vertices.count, n)
        // map back to file order
        var byFile = [LightVertex?](repeating: nil, count: n)
        for b in city.bins { for (j, id) in b.ids.enumerated() { byFile[Int(id)] = city.vertices[b.range.start + j] } }
        for i in 0..<n {
            guard let v = byFile[i] else { XCTFail("light \(i) missing"); continue }
            let h = hashU32(UInt32(i))
            XCTAssertEqual(v.kind, min(L.kind[i], 16))
            XCTAssertEqual(v.weight, L.weight[i])
            XCTAssertEqual(v.r1, UInt8(h & 255))
            XCTAssertEqual(v.r2, UInt8((h >> 8) & 255))
            XCTAssertEqual(v.ca & 127, UInt8(hashU32(UInt32(i + 7919)) & 127))
            XCTAssertEqual(v.x, L.e[i])
            XCTAssertEqual(v.z, -L.no[i])
            let e = Double(L.e[i]), no = Double(L.no[i])
            let lift = L.kind[i] == 7 || L.kind[i] == 8 ? 0.3 : 1.5 + 0.00025 * (e * e + no * no).squareRoot()
            XCTAssertEqual(Double(v.y), 100 + Double(L.h[i]) + lift, accuracy: 1e-3)
            // the color is one of the kind's palette entries, flag included
            let k = Int(v.kind)
            XCTAssertTrue(LightPalette.encoded[k].contains { $0.r == v.cr && $0.g == v.cg && $0.b == v.cb && $0.sodium == v.ca & 128 })
        }
        // sodium amber dominates the boulevards (kind 2: 90 %)
        let k2 = city.vertices.filter { $0.kind == 2 }
        let amber = k2.filter { $0.ca & 128 != 0 }.count
        XCTAssertGreaterThan(Double(amber) / Double(max(1, k2.count)), 0.75)
    }

    func testBinsSynthetic() {
        let n = 5000
        let L = Self.syntheticLights(n, seed: 3)
        let city = CityLights(lights: L, terrain: Self.flatTerrain())
        var seen = [Bool](repeating: false, count: n)
        var next = 0
        for (bi, b) in city.bins.enumerated() {
            XCTAssertEqual(b.range.start, next)
            XCTAssertEqual(b.range.count, b.ids.count)
            next += b.range.count
            if bi > 0 { XCTAssertGreaterThan(city.keys[bi], city.keys[bi - 1]) }
            for (j, id) in b.ids.enumerated() {
                if j > 0 { XCTAssertGreaterThan(id, b.ids[j - 1]) }
                XCTAssertFalse(seen[Int(id)]); seen[Int(id)] = true
                XCTAssertEqual(sectorKey(e: Double(L.e[Int(id)]), n: Double(L.no[Int(id)])), city.keys[bi])
            }
            // bounds contain every curved point of the bin
            let s = b.range.bounds
            for v in city.vertices[b.range.start..<b.range.start + b.range.count] {
                let dx = Double(v.x) - CONFIG.camera.position.e, dz = Double(v.z) + CONFIG.camera.position.n
                let p = V3(v.x, Float(Double(v.y) - (dx * dx + dz * dz) * CONFIG.earth.curv), v.z)
                XCTAssertLessThanOrEqual(simd_distance(p, s.center), s.radius)
            }
        }
        XCTAssertEqual(next, n)
        XCTAssertTrue(seen.allSatisfy { $0 })
    }

    func testDrawCountsPrefixProperty() {
        let n = 4000
        let L = Self.syntheticLights(n, seed: 11)
        let city = CityLights(lights: L, terrain: Self.flatTerrain())
        for q in [0.0, 0.0001, 0.1, 0.25, 0.5, 0.731, 0.999, 1.0] {
            let (counts, _, gain) = city.drawCounts(quality: q)
            let count = max(1, Int(floor(Double(n) * q)))
            XCTAssertEqual(counts.count, city.bins.count)
            XCTAssertEqual(counts.reduce(0, +), count, "q \(q)")   // exactly the first `count` lights of the file
            XCTAssertEqual(gain, Float(Double(n) / Double(count)))
            for (b, c) in zip(city.bins, counts) {
                XCTAssertTrue(b.ids[..<c].allSatisfy { $0 < count })
                XCTAssertTrue(b.ids[c...].allSatisfy { $0 >= count })
            }
        }
        XCTAssertEqual(city.drawCounts(quality: 1).counts, city.bins.map(\.range.count))
    }

    func testLightDensitySynthetic() throws {
        // one heavy light in the middle and a light far to the south: the blur spreads it 5×5 (twice → 9×9)
        let meta = try JSONDecoder().decode(Meta.self, from: Data("""
        {"origin":{"lat":0,"lon":0,"groundElevation":0},"house":{"footprint":[]},
         "lights":{"file":"x","count":2,"bounds":{"eMin":-1000,"eMax":2840,"nMin":-3000,"nMax":0}},
         "paths":{"file":"x","count":0,"points":0,"bounds":{"eMin":0,"eMax":1,"nMin":0,"nMax":1}},
         "terrain":{"near":{"file":"x","width":1,"height":1,"eMin":0,"eMax":1,"nMin":0,"nMax":1},
                    "mid":{"file":"x","width":1,"height":1,"eMin":0,"eMax":1,"nMin":0,"nMax":1},
                    "far":{"file":"x","width":1,"height":1,"eMin":0,"eMax":1,"nMin":0,"nMax":1}}}
        """.utf8))
        let L = DecodedLights(n: 2, e: [925, 0], no: [-1505, -2000], h: [0, 0], kind: [3, 0], weight: [16, 16])
        let d = LightDensity(lights: L, meta: meta)
        XCTAssertEqual(d.width, 384)
        XCTAssertEqual(d.height, 300) // round(384·3000/3840)
        XCTAssertEqual(d.pixels.count, 384 * 300)
        // the 98.5th percentile is 0 here (almost all empty) → divide by 1. Two 5×5 box blurs
        // leave 4.0 (kind 3 gain × weight 1) / 25 = 0.16 in the center → round(sqrt(0.16)·255) = 102
        let x = Int(floor((925.0 + 1000) / 3840 * 384)), y = Int(floor((-1505.0 + 3000) / 3000 * 300))
        XCTAssertEqual(d.pixels[y * 384 + x], 102)
        XCTAssertGreaterThan(d.pixels[y * 384 + x + 4], 0)                                                       // still inside the 9×9 support
        XCTAssertEqual(d.pixels[y * 384 + x + 5], 0)                                                             // outside it
        XCTAssertEqual(d.pixels[0], 0)
        XCTAssertEqual(d.pollAz.count, 36)
        // all light is to the south (bearing ~150°…180°): the dome peaks there and floors at 0.18 in the north
        let peak = d.pollAz.indices.max { d.pollAz[$0] < d.pollAz[$1] }!
        XCTAssertTrue((14...18).contains(peak), "peak sector \(peak)")
        XCTAssertEqual(d.pollAz[peak], 1, accuracy: 1e-6)
        XCTAssertEqual(d.pollAz[0], 0.18, accuracy: 1e-6)
        XCTAssertEqual(d.bounds, SIMD4<Float>(-1000, -3000, Float(1.0 / 3840), Float(1.0 / 3000)))
    }

    // MARK: real data, cross-checked against the web version

    func testRealLightsStructure() throws {
        let ds = try CityTestData.require()
        let t0 = Date()
        let city = CityLights(lights: ds.lights, terrain: ds.terrain)
        print("CityLights.init: \(Int(Date().timeIntervalSince(t0) * 1000)) ms for \(city.total) lights, \(city.bins.count) bins")
        XCTAssertEqual(city.total, 713410)
        XCTAssertEqual(city.vertices.count, 713410)
        var seen = [Bool](repeating: false, count: city.total)
        var next = 0
        for b in city.bins {
            XCTAssertEqual(b.range.start, next)
            XCTAssertEqual(b.range.count, b.ids.count)
            next += b.range.count
            for j in 1..<b.ids.count { XCTAssertLessThan(b.ids[j - 1], b.ids[j]) }
            for id in b.ids { XCTAssertFalse(seen[Int(id)]); seen[Int(id)] = true }
        }
        XCTAssertEqual(next, city.total)
        XCTAssertTrue(seen.allSatisfy { $0 })
    }

    /// With DataSet's own terrain: bit-identical to the JS-exact terrain (guards DataModel's decoding).
    func testRealLightsWithDataSetTerrain() throws {
        let (ds, jsT) = try CityTestData.requireJSTerrain()
        let a = CityLights(lights: ds.lights, terrain: ds.terrain), b = CityLights(lights: ds.lights, terrain: jsT)
        XCTAssertEqual(a.keys, b.keys)
        var maxDy: Float = 0, ulpDiffs = 0
        for (u, v) in zip(a.vertices, b.vertices) {
            XCTAssertTrue(u.x == v.x && u.z == v.z && u.kind == v.kind && u.weight == v.weight && u.r1 == v.r1 && u.r2 == v.r2
                          && u.cr == v.cr && u.cg == v.cg && u.cb == v.cb && u.ca == v.ca)
            if u.y != v.y { ulpDiffs += 1; maxDy = max(maxDy, abs(u.y - v.y)) }
        }
        print("lights: \(ulpDiffs) of \(a.total) heights differ from the JS-exact terrain, by at most \(maxDy) m")
        XCTAssertEqual(ulpDiffs, 0, "DataModel's terrain decoding no longer matches the web version")
    }

    func testRealLightsMatchJavaScript() throws {
        let (ds, jsT) = try CityTestData.requireJSTerrain()
        let city = CityLights(lights: ds.lights, terrain: jsT)
        XCTAssertEqual(city.bins.count, JSRefLights.binCount)
        XCTAssertEqual(city.keys, JSRefLights.bins.map(\.key))
        XCTAssertEqual(city.bins.map(\.range.count), JSRefLights.bins.map(\.count))
        // every byte of every light
        XCTAssertEqual(cityFNV1a64(city.vertices), JSRefLights.vertexFNV, "vertex buffer differs from the web version")
        // spot checks by file index
        var where_ = [Int: Int]()
        for b in city.bins { for (j, id) in b.ids.enumerated() { where_[Int(id)] = b.range.start + j } }
        for (i, x, y, z, bytes) in JSRefLights.samples {
            let v = city.vertices[where_[i]!]
            XCTAssertEqual(v.x, x, "light \(i)"); XCTAssertEqual(v.y, y, "light \(i)"); XCTAssertEqual(v.z, z, "light \(i)")
            XCTAssertEqual([v.kind, v.weight, v.r1, v.r2, v.cr, v.cg, v.cb, v.ca], bytes, "light \(i)")
        }
        // bin bounds (three.js stores them in double; ours are Float)
        for (key, cx, cy, cz, r) in JSRefLights.binBounds {
            let b = city.bins[city.keys.firstIndex(of: key)!].range.bounds
            XCTAssertEqual(Double(b.center.x), cx, accuracy: abs(cx) * 1e-6 + 1e-3)
            XCTAssertEqual(Double(b.center.y), cy, accuracy: abs(cy) * 1e-6 + 1e-3)
            XCTAssertEqual(Double(b.center.z), cz, accuracy: abs(cz) * 1e-6 + 1e-3)
            XCTAssertEqual(Double(b.radius), r, accuracy: r * 1e-6 + 1e-3)
        }
        // setQuality
        for (q, gain, counts) in JSRefLights.quality {
            let dc = city.drawCounts(quality: q)
            XCTAssertEqual(dc.counts, counts, "q \(q)")
            XCTAssertEqual(dc.gain, Float(gain), "q \(q)")
        }
    }

    func testRealDensityMatchesJavaScript() throws {
        let ds = try CityTestData.require()
        let d = LightDensity(lights: ds.lights, meta: ds.meta)
        XCTAssertEqual(d.width, JSRefLights.densW)
        XCTAssertEqual(d.height, JSRefLights.densH)
        XCTAssertEqual(d.pixels.reduce(0) { $0 + Int($1) }, JSRefLights.densSum)
        XCTAssertEqual(cityFNV1a64(d.pixels), JSRefLights.densFNV, "density texture differs from the web version")
        for (i, v) in JSRefLights.densPixels { XCTAssertEqual(d.pixels[i], v, "pixel \(i)") }
        XCTAssertEqual(d.pollAz.count, 36)
        for (a, b) in zip(d.pollAz, JSRefLights.pollAz) { XCTAssertEqual(a, Float(b), accuracy: 1e-6) }
        XCTAssertEqual(d.bounds, SIMD4<Float>(JSRefLights.densBounds.map { Float($0) }))
    }
}
