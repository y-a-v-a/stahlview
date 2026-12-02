import XCTest
import simd
@testable import StahlCore

/// Tests of the star port (Stars.swift ← src/sky.js createStars / pts.update).
///
/// The reference numbers come from node (v24): the direction math of sky.js `pts.update`
/// without the `camPos + R ·` placement — siderealHours, clockMinutesForElevation and
/// venusDirection imported from src/timeline.js, the STARS table read from src/sky.js —
/// stored as float32. Cross-check in the same run: `pts.update(el, origin)` / 150000 agrees
/// with these directions to 5.2e-8 at both el = −6 and −18.
/// Hashes are FNV-1a over the 81 × 3 float32 bit patterns as 32-bit words.
final class StarsTests: XCTestCase {
    /// (sun elevation, star index (80 = Venus), [x, y, z] as float32 bit patterns)
    static let jsSamples: [(Double, Int, [UInt32])] = [
        (-6, 0, [0x3f396466, 0xbf2e255b, 0xbde7b701]),   // 0.724188 -0.680258 -0.113142
        (-6, 1, [0x3f2861af, 0x3e5f81f2, 0xbf388eae]),   // 0.657741 0.218269 -0.720927
        (-6, 2, [0x3f70ac92, 0xbeac2b80, 0xbd630a05]),   // 0.940133 -0.336269 -0.055429
        (-6, 7, [0xbf1b74ed, 0x3f418466, 0xbe7a7303]),   // -0.607253 0.755926 -0.244579
        (-6, 14, [0x3f6db925, 0xbe6cd717, 0xbe949079]),   // 0.928606 -0.231289 -0.290165
        (-6, 27, [0x3c438e09, 0x3f108f12, 0xbf5341b7]),   // 0.011936 0.564683 -0.825222
        (-6, 33, [0x3f61c841, 0xbeeaeb5a, 0xbddcc6fa]),   // 0.881962 -0.458827 -0.107801
        (-6, 69, [0xbf638fb2, 0xbe23be1f, 0x3edbc867]),   // -0.888911 -0.159905 0.429263
        (-6, 70, [0xbf5866dd, 0xbe289fce, 0xbf021ca9]),   // -0.845320 -0.164672 -0.508250
        (-6, 79, [0xbed27241, 0x3f14e9a7, 0x3f33b111]),   // -0.411028 0.581690 0.701921
        (-6, 80, [0xbf35acaa, 0x3e74e013, 0x3f29a78c]),   // -0.709666 0.239136 0.662713
        (-18, 0, [0x3f5d34b2, 0xbf00d859, 0x3bda810b]),   // 0.864085 -0.503301 0.006668
        (-18, 1, [0x3f31833b, 0x3ebcd432, 0xbf1e770f]),   // 0.693409 0.368806 -0.619004
        (-18, 2, [0x3f7d0f0f, 0xbdf89bcc, 0x3db86f7a]),   // 0.988511 -0.121391 0.090056
        (-18, 7, [0xbf37011d, 0x3f1bcecb, 0xbeb049aa]),   // -0.714861 0.608624 -0.344312
        (-18, 14, [0x3f7d3c56, 0xbc9053c3, 0xbe14fcfb]),   // 0.989202 -0.017618 -0.145496
        (-18, 27, [0x3c273c86, 0x3f1130c1, 0xbf52d440]),   // 0.010207 0.567150 -0.823551
        (-18, 33, [0x3f778cda, 0xbe817288, 0x3d01bbb3]),   // 0.966993 -0.252827 0.031673
        (-18, 69, [0xbf62cb1f, 0xbeb71d51, 0x3e973c28]),   // -0.885912 -0.357646 0.295381
        (-18, 70, [0xbf3432d8, 0xbeacaf9e, 0xbf20077b]),   // -0.703901 -0.337277 -0.625114
        (-18, 79, [0xbf20b369, 0x3eee91e9, 0x3f1fa1c4]),   // -0.627738 0.465957 0.623562
        (-18, 80, [0xbf55af5c, 0x3d8a55b7, 0x3f0be9ca]),   // -0.834707 0.067546 0.546536
    ]
    static let jsHashes: [(Double, UInt32)] = [(1, 1308699420), (-2, 1831733888), (-6, 1734038779), (-9.5, 5721038), (-12, 1103774337), (-18, 635172078)]

    static func altAz(_ v: StarVertex) -> (alt: Double, az: Double) {
        let alt = asin(Double(v.y)) * 180 / .pi
        var az = atan2(Double(v.x), -Double(v.z)) * 180 / .pi // from north, clockwise (x east, z south)
        if az < 0 { az += 360 }
        return (alt, az)
    }

    func testMatchesJavaScript() {
        for (el, i, w) in Self.jsSamples {
            let v = Stars.vertices(sunElevation: el)[i]
            XCTAssertEqual([v.x, v.y, v.z].map(\.bitPattern), w, "el \(el), star \(i)")
        }
        for (el, h) in Self.jsHashes {
            let v = Stars.vertices(sunElevation: el)
            XCTAssertEqual(TrafficTests.fnv(v.flatMap { [$0.x, $0.y, $0.z].map(\.bitPattern) }), h, "el \(el)")
        }
    }

    func testLayout() {
        let v = Stars.vertices(sunElevation: -10)
        XCTAssertEqual(Stars.catalog.count, 80)
        XCTAssertEqual(v.count, 81)
        for (i, s) in v.enumerated() {
            XCTAssertEqual(simd_length(SIMD3(s.x, s.y, s.z)), 1, accuracy: 1e-6, "star \(i)")
            XCTAssertTrue(s.rnd >= 0 && s.rnd < 1)
            if i < 80 { XCTAssertEqual(s.mag, Float(Stars.catalog[i].mag)) }
        }
        XCTAssertEqual(v[80].mag, -4.3); XCTAssertEqual(v[80].rnd, 0.5)
        XCTAssertEqual(v[0].mag, -1.46) // Sirius first, as in sky.js
        // the random numbers are fixed and differ from star to star
        XCTAssertEqual(v.map(\.rnd), Stars.vertices(sunElevation: -3).map(\.rnd))
        XCTAssertGreaterThan(Set(v.map(\.rnd)).count, 75)
    }

    func testPolarisStandsDueNorthAtTheLatitude() {
        for el in [-6.0, -18.0] {
            let (alt, az) = Self.altAz(Stars.vertices(sunElevation: el)[27]) // α UMi, dec 89.26°
            XCTAssertEqual(alt, CONFIG.timeline.latitude, accuracy: 0.8)
            XCTAssertTrue(az < 1.5 || az > 358.5, "azimuth \(az)")
        }
    }

    func testVenusLowInTheSouthwestAfterSunset() {
        let v = Stars.vertices(sunElevation: -6)[80]
        let (alt, az) = Self.altAz(v)
        XCTAssertTrue(alt > 5 && alt < 25, "altitude \(alt)")
        XCTAssertTrue(az > 200 && az < 250, "azimuth \(az)")
        // and it is the timeline's Venus
        XCTAssertEqual(SIMD3(v.x, v.y, v.z), SkyState(sunElevation: -6).venusDir)
        // it sinks as the dusk deepens
        XCTAssertLessThan(Self.altAz(Stars.vertices(sunElevation: -18)[80]).alt, alt)
    }

    func testOrionAndSiriusHaveNotRisenAtDusk() {
        // Dec 1, 5–6 PM in LA: Sirius and Rigel are still below the eastern horizon, rising
        let a = Stars.vertices(sunElevation: -6), b = Stars.vertices(sunElevation: -18)
        for i in [0, 2] { // Sirius, Rigel
            XCTAssertLessThan(a[i].y, 0); XCTAssertLessThan(b[i].y, 0)
            XCTAssertGreaterThan(a[i].x, 0) // east
            XCTAssertGreaterThan(b[i].y, a[i].y) // rising
        }
        // Vega high in the west, setting
        XCTAssertGreaterThan(a[7].y, 0.6); XCTAssertLessThan(a[7].x, 0)
        XCTAssertLessThan(b[7].y, a[7].y)
    }

    /// The sky turns about the celestial pole: the angle between two stars never changes.
    func testRigidRotation() {
        let a = Stars.vertices(sunElevation: -2), b = Stars.vertices(sunElevation: -16)
        func dir(_ s: StarVertex) -> SIMD3<Float> { SIMD3(s.x, s.y, s.z) }
        for (i, j) in [(0, 7), (2, 27), (14, 70), (33, 79)] {
            XCTAssertEqual(simd_dot(dir(a[i]), dir(a[j])), simd_dot(dir(b[i]), dir(b[j])), accuracy: 1e-6)
        }
    }
}
