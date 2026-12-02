import XCTest
import simd
@testable import StahlCore

final class FoundationTests: XCTestCase {
    func testVertexLayouts() {
        XCTAssertEqual(MemoryLayout<LightVertex>.stride, 20)
        XCTAssertEqual(MemoryLayout<TerrainVertex>.stride, 12)
        XCTAssertEqual(MemoryLayout<BuildingVertex>.stride, 20)
        XCTAssertEqual(MemoryLayout<HouseVertex>.stride, 28)
        XCTAssertEqual(MemoryLayout<PathPoint>.stride, 16)
        XCTAssertEqual(MemoryLayout<CarVertex>.stride, 56)
        XCTAssertEqual(MemoryLayout<AircraftVertex>.stride, 28)
        XCTAssertEqual(MemoryLayout<StarVertex>.stride, 20)
        XCTAssertEqual(MemoryLayout<LightVertex>.offset(of: \.kind), 12)
        XCTAssertEqual(MemoryLayout<LightVertex>.offset(of: \.cr), 16)
        XCTAssertEqual(MemoryLayout<BuildingVertex>.offset(of: \.ground), 16)
        XCTAssertEqual(MemoryLayout<CarVertex>.offset(of: \.stepFlow), 48)
    }

    func testHexToLinear() {
        XCTAssertEqual(srgbHexToLinear("#ffffff"), V3(1, 1, 1))
        XCTAssertEqual(srgbHexToLinear("#000000"), V3(0, 0, 0))
        let c = srgbHexToLinear("#ffa94d") // sodium
        XCTAssertEqual(c.x, 1, accuracy: 1e-6)
        XCTAssertEqual(c.y, 0.3968, accuracy: 2e-3)
        XCTAssertEqual(c.z, 0.0742, accuracy: 2e-3)
    }

    func testHashAndLCGMatchJavaScript() {
        // values computed with the web version's hashU32 / LCG in node
        XCTAssertEqual(hashU32(0), 493009611)
        XCTAssertEqual(hashU32(1), 1059954845)
        XCTAssertEqual(hashU32(713409), 2180184003)
        var r = LCG(seed: 12345)
        XCTAssertEqual(r.next(), Double((12345 &* 1664525 &+ 1013904223) as UInt32) / 4294967296)
        XCTAssertEqual(r.state, 87628868)
    }

    func testTimelineKeys() {
        XCTAssertEqual(sunElevation(at: 0), 1.0)
        XCTAssertEqual(sunElevation(at: 1), -18)
        XCTAssertEqual(sunElevation(at: 0.06), 0, accuracy: 1e-12)
        XCTAssertEqual(sunElevation(at: 2), -18)
        // strictly decreasing
        var last = 10.0
        for i in 0...100 { let e = sunElevation(at: Double(i) / 100); XCTAssertLessThan(e, last); last = e }
    }

    func testClockAtDusk() {
        // Dec 1 in Los Angeles: sunset about 4:44 PM, astronomical night about 6:14 PM
        XCTAssertEqual(clockString(forElevation: -0.83), "4:44 PM")
        let night = clockMinutes(forElevation: -18)
        XCTAssertEqual(night, 18 * 60 + 13, accuracy: 6)
        XCTAssertEqual(Timeline.realSpeed, 90.0 / (60 * (night - clockMinutes(forElevation: 1))), accuracy: 1e-12)
        XCTAssertEqual(Timeline.realSpeed, 0.0153, accuracy: 0.002) // ≈ 98 min
    }

    func testSunSetsInTheSouthwest() {
        let s = SkyState(sunElevation: 0)
        XCTAssertEqual(s.sunDir.y, 0, accuracy: 1e-5)
        XCTAssertEqual(simd_length(s.sunDir), 1, accuracy: 1e-5)
        let az = atan2(Double(s.sunDir.x), Double(-s.sunDir.z)) * 180 / .pi
        XCTAssertEqual((az + 360).truncatingRemainder(dividingBy: 360), 243.4, accuracy: 0.5) // WSW in December
        // the young moon follows the sun down, still above the horizon at sunset
        XCTAssertGreaterThan(s.moonDir.y, 0.1)
    }

    func testSkyInterpolation() {
        let a = SkyState(sunElevation: 5) // above the first key: clamped
        XCTAssertEqual(a.zenith, CONFIG.sky.keys[0].zenith)
        let b = SkyState(sunElevation: -1)
        XCTAssertEqual(b.zenith.x, (0.044 + 0.030) / 2, accuracy: 1e-6)
        XCTAssertEqual(b.shadowH, (0.012 + 0.045) / 2, accuracy: 1e-6)
        XCTAssertEqual(b.lightsVisibility, 0.29, accuracy: 1e-6)
        let c = SkyState(sunElevation: -30) // below the last key: clamped
        XCTAssertEqual(c.pollution, CONFIG.sky.keys.last!.pollution)
        XCTAssertEqual(c.lightsVisibility, 1)
        XCTAssertEqual(SkyState(sunElevation: -9).hazeLength, 9000 + 11000 * 0.5, accuracy: 0.01)
        XCTAssertEqual(SkyState(sunElevation: -18).magLimit, 3.25)
    }

    func testTimelinePlayback() {
        var t = Timeline()
        t.update(45); XCTAssertEqual(t.t, 0.5, accuracy: 1e-12)
        t.update(100); XCTAssertEqual(t.t, 1)
        t.playing = false
        t.togglePlay(); XCTAssertEqual(t.t, 0); XCTAssertTrue(t.playing) // play at the end restarts
        XCTAssertEqual(t.speedIndex, 3)
        t.stepSpeed(1); XCTAssertEqual(t.speed, 2)
        t.stepSpeed(5); XCTAssertEqual(t.speed, 4)
        t.stepSpeed(-9); XCTAssertEqual(t.speed, Timeline.realSpeed)
    }

    func testCameraConventions() {
        var cam = Camera(position: V3(0, 100, 0), headingDeg: 0, pitchDeg: 0, fovDeg: 40, aspect: 2)
        XCTAssertEqual(simd_distance(cam.forward, V3(0, 0, -1)), 0, accuracy: 1e-6) // north is −z
        cam.headingDeg = 90
        XCTAssertEqual(simd_distance(cam.forward, V3(1, 0, 0)), 0, accuracy: 1e-6)  // east is +x
        XCTAssertEqual(simd_distance(cam.right, V3(0, 0, 1)), 0, accuracy: 1e-6)    // south to the right
        cam.pitchDeg = 30
        XCTAssertEqual(cam.forward.y, 0.5, accuracy: 1e-6)
        // a point straight ahead lands in the middle; reversed depth: near → 1, far → 0
        let ahead = cam.position + cam.forward * 1000
        let ndc = cam.project(ahead)!
        XCTAssertEqual(ndc.x, 0, accuracy: 1e-5); XCTAssertEqual(ndc.y, 0, accuracy: 1e-5)
        let c = cam.viewProjection * SIMD4(ahead.x, ahead.y, ahead.z, 1)
        XCTAssertEqual(c.z / c.w, cam.near / 1000, accuracy: 1e-7)
        // a point at the top edge of the view
        let top = cam.position + cam.forward * 100 + cam.up * 100 * cam.tanHalfFov
        XCTAssertEqual(cam.project(top)!.y, 1, accuracy: 1e-4)
        XCTAssertNil(cam.project(cam.position - cam.forward * 10))
    }

    func testFrustum() {
        let cam = Camera(position: V3(0, 0, 0), headingDeg: 180, pitchDeg: 0, fovDeg: 40, aspect: 1.5)
        let f = Frustum(viewProjection: cam.viewProjection)
        XCTAssertTrue(f.intersects(BoundingSphere(center: V3(0, 0, 5000), radius: 1)))     // south, ahead
        XCTAssertFalse(f.intersects(BoundingSphere(center: V3(0, 0, -5000), radius: 1)))   // behind
        XCTAssertFalse(f.intersects(BoundingSphere(center: V3(5000, 0, 1000), radius: 100)))
        XCTAssertTrue(f.intersects(BoundingSphere(center: V3(5000, 0, 1000), radius: 5000)))
        XCTAssertFalse(f.intersects(BoundingSphere(center: V3(0, 0, 0.5), radius: 0.2)))   // before the near plane
    }

    func testDepthRangeAndFiniteProjection() {
        let p = Mat.perspectiveReverseZ(fovYDeg: 40, aspect: 1, near: 0.2, far: 200)
        func depth(_ m: M4, _ d: Float) -> Float { let c = m * SIMD4(0, 0, -d, 1); return c.z / c.w }
        XCTAssertEqual(depth(p, 0.2), 1, accuracy: 1e-6)
        XCTAssertEqual(depth(p, 200), 0, accuracy: 1e-6)
        let q = Mat.depthRange(p, lo: 0.9, hi: 1)
        XCTAssertEqual(depth(q, 0.2), 1, accuracy: 1e-6)
        XCTAssertEqual(depth(q, 200), 0.9, accuracy: 1e-6)
        // the house (squeezed into the front tenth) is always in front of the world beyond 2.23 m
        let world = Mat.perspectiveReverseZInfinite(fovYDeg: 40, aspect: 1, near: 2)
        XCTAssertLessThan(depth(world, 2.23), 0.9)
    }

    func testHeightGridSampling() {
        // a plane z = e + 2n sampled on a 4×3 grid
        let w = 4, h = 3
        var z = [Float]()
        for j in 0..<h { for i in 0..<w { z.append(Float(Double(i) * 10 + 2 * (100 - Double(j) * 10))) } }
        let g = HeightGrid(w: w, h: h, z: z, e0: 0, de: 10, n0: 100, dn: 10)
        XCTAssertEqual(g.sample(15, 95), 15 + 190, accuracy: 1e-9)
        XCTAssertEqual(g.sample(-50, 95), 0 + 190, accuracy: 1e-9) // clamped at the edge
        XCTAssertTrue(g.contains(10, 90)); XCTAssertFalse(g.contains(10, 90, margin: 15)); XCTAssertFalse(g.contains(31, 90))
    }

    func testRealDataDecodes() throws {
        guard let dir = DataSet.locate() else { throw XCTSkip("data/ not found") }
        let d = try DataSet.load(directory: dir)
        XCTAssertEqual(d.lights.n, d.meta.lights.count)
        XCTAssertEqual(d.paths.count, d.meta.paths.count)
        XCTAssertEqual(d.paths.reduce(0) { $0 + $1.pts.count / 2 }, d.meta.paths.points)
        XCTAssertEqual(d.buildings.count, d.meta.buildings!.count)
        XCTAssertEqual(d.buildings.reduce(0) { $0 + $1.ring.count / 2 }, d.meta.buildings!.vertices!)
        let b = d.meta.lights.bounds
        XCTAssertGreaterThanOrEqual(Double(d.lights.e.min()!), b.eMin - 0.01)
        XCTAssertLessThanOrEqual(Double(d.lights.e.max()!), b.eMax + 0.01)
        XCTAssertLessThanOrEqual(d.lights.kind.max()!, 16)
        // the house stands on its hill: ground at the origin ≈ meta.origin.groundElevation; downtown is lower
        XCTAssertEqual(d.terrain.height(0, 0), d.meta.origin.groundElevation, accuracy: 8)
        XCTAssertLessThan(d.terrain.height(10000, -5500), 150)
        XCTAssertLessThanOrEqual(d.terrain.height(-30000, -40000), 0) // the Pacific
    }
}
