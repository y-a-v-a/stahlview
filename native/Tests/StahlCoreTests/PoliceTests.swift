import XCTest
import simd
@testable import StahlCore

/// The police car (Police.swift ← src/police.js).
///
/// Reference numbers: the web module itself run in node on the repository's data/ —
/// `node --import ./parity/reference/three-hook.mjs parity/reference/police.mjs` prints the
/// constants below. createPolice(paths, terrain, bank).update(t, camera) with the camera at
/// its resting place, U.uDpr = 1, U.uFocal = 1870, at t = 3.37 k + 0.011 k². A frame's words
/// are the 2 lights × [x, y, z, r, g, b, sigma], then uPolice and uPoliceCol, as float32 bit
/// patterns with −0 counted as +0; between calls (when the web version leaves stale values
/// in place) the two lights off and [0, 0, 1, 0], [0, 0, 0]. Hashes are 32-bit FNV-1a.
final class PoliceTests: XCTestCase {
    func data() throws -> DataSet { try NightAdditionsTests().data() }

    static let eyeY: Double = 239.29999999999998
    static let routeCount = 29
    static let routeLengths: UInt32 = 0xdf8968b7 // FNV-1a of the lengths as float32
    static let routePoints = 2715
    static let onCall = 141, lit = 54 // of the 400 frames
    static let hashes: [UInt32] = [
        0xd0359695, 0xd563604c, 0x3eac6680, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0x79d0e685, 0x810a803c, 0x75c1f10d, 0xbba456d5, 0x66c338dd, 0xe3b70a23, 0xf1ef49b4,
        0x63b1887e, 0xe53a43ec, 0x0b33a651, 0x33f4af7a, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xf98446f0, 0x6b3f4df7, 0x0d32c575, 0x4ea1b53a, 0x36ab6cd8, 0xc7129593, 0xb1ecfe98, 0x2b376d01,
        0x71b5761b, 0x6615246d, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0x97c7cb6e, 0xe474c3e6, 0x85412969, 0xc86aae97, 0xe6124490,
        0xbbbdbf6e, 0x9bc74151, 0xeb7a6256, 0xd65db068, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0x09cfb837,
        0x67bcf09f, 0x6db04909, 0x718384b6, 0x46b8092e, 0x2a54eabe, 0x4c616a3f, 0xaf2d3256, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0x8da4f689, 0xfe98db24, 0xb2a2c16d, 0x96ef0a27, 0x7ccb09e3, 0xf679366a, 0x9f0c7433,
        0xb04f025c, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xe8deb90d, 0xaa0f0ddf, 0xd20fda05, 0xab7cfa18, 0x79478f8c,
        0x69d8f136, 0xbd5941b1, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xfa18ab6b, 0x6ffe0eca, 0x7ed9cb37, 0x1b6f2d5b, 0xe63931cb, 0x2f235d17,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0x87bea7cf, 0x52df2521, 0xe648772a, 0xbaad96ed, 0x485e9f74, 0x73d8d80a,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0x1d3ce3d5, 0x6765a17e, 0x5d895be2, 0x9bdb8b4c,
        0x0ac0a212, 0xe6c0aa73, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xe5f89965, 0xb17026a1, 0x62f1dce1, 0x43752d77, 0xbcbe2a9d, 0x4a0778e2, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xab566f60, 0x09ab66d3, 0x6042f8a9, 0xd1513849, 0xf417ce76,
        0xb6a82c97, 0xd6c171cf, 0x279c121f, 0xcdccd5e2, 0xf54cac99, 0xac33d11a, 0x97dd2216, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd497d6f6, 0x659ed25c, 0x2d1836ef, 0x196731d2, 0xe493f0da, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0x7ed26b05, 0x2634572d, 0x7984f3a7, 0xc9e10bbc, 0xb01b4db4, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xa46008fd, 0xdcd5ca58, 0xbd7ba135,
        0xe2311655, 0x423a85a8, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0x186bc6a5, 0x55eeaa40, 0x7486f2de, 0x55757696, 0x24b52c62, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0x7acf71d9,
        0x964a6d13, 0xc4538686, 0xd9a3bea1, 0xf6879f80, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xa3606686, 0x610f7b3c, 0x77e10ca7, 0xeb53239e,
        0x6c9fe042, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0x7b58595e, 0x2f6951aa, 0xf38da8ff, 0x03774cea, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xb5237328, 0xfe98f66d, 0x49040650,
        0xdec09f07, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xbcb6b66a, 0x758eefd4,
        0x4ff36209, 0xef852f39, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0x51576ce6,
        0xac8496a8, 0xe5de3513, 0x7e280ee0, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
        0xa18f5668, 0x9d719b1e, 0xaa65bfc2, 0x68732a6d, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf, 0xd6c171cf,
    ]
    static let full: [(Int, [UInt32])] = [
        (43, [
            0x4360a322, 0x424c43dd, 0x458540f9, 0x41200000, 0x3dbb10c6, 0x3cc6eb61, 0x3fb33333,
            0x43600517, 0x424c43dd, 0x45854744, 0x00000000, 0x00000000, 0x00000000, 0x3fb33333,
            0x436591a7, 0x45886e19, 0x41c00000, 0x3e23d70a, 0x3f800000, 0x3c15a705, 0x3b1f22b4,
        ]),
        (0, [
            0x44cde193, 0x42846d9a, 0x457117cc, 0x41200000, 0x3dbb10c6, 0x3cc6eb61, 0x3fb33333,
            0x44cde0d8, 0x42846d9a, 0x457107cd, 0x00000000, 0x00000000, 0x00000000, 0x3fb33333,
            0x44d331e8, 0x45774854, 0x41c00000, 0x3e23d70a, 0x3f800000, 0x3c15a705, 0x3b1f22b4,
        ]),
        (213, [
            0xc4db415f, 0x42968db4, 0x45083e29, 0x00000000, 0x00000000, 0x00000000, 0x3fb33333,
            0xc4db2162, 0x42968db4, 0x45083dbb, 0x3dbb10c6, 0x3eca7a0b, 0x41200000, 0x3fb33333,
            0xc4e131af, 0x450bf18d, 0x41c00000, 0x3e23d70a, 0x3c15a705, 0x3d21fb3c, 0x3f800000,
        ]),
        (395, [
            0x45217411, 0x42953e03, 0x4555856a, 0x41200000, 0x3dbb10c6, 0x3cc6eb61, 0x3fb33333,
            0x45217411, 0x42953e03, 0x4555956a, 0x00000000, 0x00000000, 0x00000000, 0x3fb33333,
            0x4525de0b, 0x455b6169, 0x41c00000, 0x3e23d70a, 0x3f800000, 0x3c15a705, 0x3b1f22b4,
        ]),
    ]

    static func time(_ k: Int) -> Double { Double(k) * 3.37 + 0.011 * Double(k) * Double(k) }
    static func words(_ f: PoliceFrame) -> [UInt32] {
        var v: [Float] = []
        for l in f.lights { v += [l.x, l.y, l.z, l.r, l.g, l.b, l.sigma] }
        v += [f.wash.x, f.wash.y, f.wash.z, f.wash.w, f.washColor.x, f.washColor.y, f.washColor.z]
        return v.map { $0 == 0 ? 0 : $0.bitPattern }
    }
    func frame(_ s: PoliceSystem, _ t: Double) -> PoliceFrame {
        s.frame(at: t, eye: SIMD3(CONFIG.camera.position.e, Self.eyeY, -CONFIG.camera.position.n), focal: 1870, pixelRatio: 1)
    }

    func testRoutesMatchJavaScript() throws {
        let d = try data()
        let s = PoliceSystem(paths: d.paths, terrain: d.terrain)
        XCTAssertEqual(s.routes.count, Self.routeCount)
        XCTAssertEqual(s.routes.reduce(0) { $0 + $1.pts.count / 2 }, Self.routePoints)
        XCTAssertEqual(TrafficTests.fnv(s.routes.map { Float($0.len).bitPattern }), Self.routeLengths)
    }

    func testFramesMatchJavaScript() throws {
        let d = try data()
        let s = PoliceSystem(paths: d.paths, terrain: d.terrain)
        for (k, ref) in Self.full {
            let w = Self.words(frame(s, Self.time(k)))
            XCTAssertEqual(w.count, ref.count, "frame \(k)")
            for i in 0..<min(w.count, ref.count) {
                XCTAssertEqual(Float(bitPattern: w[i]), Float(bitPattern: ref[i]), "frame \(k), word \(i)")
            }
        }
        var onCall = 0, lit = 0
        for k in 0..<Self.hashes.count {
            let t = Self.time(k)
            let f = frame(s, t)
            if s.call(at: t) != nil { onCall += 1; if f.wash.w > 0 { lit += 1 } }
            XCTAssertEqual(TrafficTests.fnv(Self.words(f)), Self.hashes[k], "frame \(k), t = \(t)")
        }
        XCTAssertEqual(onCall, Self.onCall)
        XCTAssertEqual(lit, Self.lit)
    }

    /// One call per period: it drives its road at its speed, the lights come on and go off
    /// gently, and between calls there is nothing — no lamp, no light on the street.
    func testACallIsARunAlongARoad() throws {
        typealias C = CONFIG.police
        let d = try data()
        let s = PoliceSystem(paths: d.paths, terrain: d.terrain)
        var calls = 0, wasOn = s.call(at: 0) != nil, onTime = 0.0 // (time 0 may fall inside a call)
        let dt = 0.25
        var prev: PoliceSystem.Call?
        for i in 0..<Int(20 * C.period / dt) {
            let t = Double(i) * dt
            let c = s.call(at: t)
            let f = frame(s, t)
            if let c {
                onTime += dt
                if !wasOn { calls += 1; XCTAssertLessThan(c.fade, 0.2, "t = \(t): the lights come on from nothing") }
                if let p = prev {
                    let v = ((c.e - p.e) * (c.e - p.e) + (c.n - p.n) * (c.n - p.n)).squareRoot() / dt
                    XCTAssertEqual(v, C.speed, accuracy: 0.6, "t = \(t)") // (a little less through a bend of the polyline)
                }
                XCTAssertEqual((c.he * c.he + c.hn * c.hn).squareRoot(), 1, accuracy: 1e-9)
                XCTAssertLessThan(((c.e - C.beat.e) * (c.e - C.beat.e) + (c.n - C.beat.n) * (c.n - C.beat.n)).squareRoot(), C.beat.radius)
                // red and blue never at once, and the street has the colour of the lamp that is on
                XCTAssertTrue(f.lights[0].r == 0 || f.lights[1].b == 0)
                XCTAssertLessThanOrEqual(f.wash.w, Float(C.washGain))
            } else {
                if wasOn, let p = prev { XCTAssertLessThan(p.fade, 0.2, "t = \(t): and go off to nothing") }
                XCTAssertEqual(f.lights, [.off, .off])
                XCTAssertEqual(f.wash.w, 0)
            }
            wasOn = c != nil; prev = c
        }
        XCTAssertGreaterThanOrEqual(calls, 19); XCTAssertLessThanOrEqual(calls, 21) // (one may straddle either end)
        // on for well under half of the time: it is an event, not a fixture
        XCTAssertLessThan(onTime, 0.4 * 20 * C.period)
        XCTAssertGreaterThan(onTime, 0.2 * 20 * C.period)
    }

    func testFlashIsADoubleFlashEachInTurn() {
        var red = 0, blue = 0, both = 0
        let n = 20000
        for i in 0..<n {
            let f = PoliceSystem.flash(at: Double(i) * 0.0005 + 40)
            if f.red > 0 { red += 1 }; if f.blue > 0 { blue += 1 }; if f.red > 0 && f.blue > 0 { both += 1 }
        }
        XCTAssertEqual(both, 0)
        XCTAssertEqual(Double(red) / Double(n), 0.2, accuracy: 0.01)  // 2 × 0.2 of half a cycle
        XCTAssertEqual(Double(blue) / Double(n), 0.2, accuracy: 0.01)
    }
}
