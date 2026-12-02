import XCTest
import simd
@testable import StahlCore

final class HouseTests: XCTestCase {
    /// Per-box extents (x0, x1, y0, y1, z0, z1, material) of the merged geometry that the real
    /// src/house.js createHouse builds, measured in node (three.js BoxGeometry, 36 vertices per box)
    /// and rounded to 1e-6.
    static let jsBoxes: [(Float, Float, Float, Float, Float, Float, Float)] = [
        (-5.55, 4.65, -1.78, -1.6, -3.65, 12, 1),
        (4.65, 15, -2.1, -1.78, -2.1, 5.7, 5),
        (4.65, 6.4, -2.1, -1.78, 5.7, 8, 5),
        (14.2, 15, -2.1, -1.78, 5.7, 13.5, 5),
        (4.65, 15, -3, -2.1, -2.1, 13.5, 3),
        (-7.4, 6.5, 1.15, 1.37, -5.5, 14, 2),
        (-7.4, 6.5, 0.97, 1.37, -5.56, -5.5, 0),
        (6.5, 6.56, 0.97, 1.37, -5.56, 14, 0),
        (-7.46, -7.4, 0.97, 1.37, -5.56, 14, 0),
        (4.045, 4.155, 1.136, 1.15, -5.5, 14, 0),
        (4.095, 4.105, 0.904, 1.136, -5.5, 14, 0),
        (4.045, 4.155, 0.89, 0.904, -5.5, 14, 0),
        (-5.055, -4.945, 1.136, 1.15, -5.5, 14, 0),
        (-5.005, -4.995, 0.904, 1.136, -5.5, 14, 0),
        (-5.055, -4.945, 0.89, 0.904, -5.5, 14, 0),
        (-2.055, -1.945, 1.136, 1.15, -3.1, 14, 0),
        (-2.005, -1.995, 0.904, 1.136, -3.1, 14, 0),
        (-2.055, -1.945, 0.89, 0.904, -3.1, 14, 0),
        (-7.4, 6.5, 1.134, 1.15, -3.175, -3.025, 0),
        (-7.4, 6.5, 0.906, 1.134, -3.106, -3.094, 0),
        (-7.4, 6.5, 0.89, 0.906, -3.175, -3.025, 0),
        (4.049, 4.151, -1.6, 0.89, -3.151, -3.141, 0),
        (4.049, 4.151, -1.6, 0.89, -3.059, -3.049, 0),
        (4.096, 4.104, -1.6, 0.89, -3.141, -3.059, 0),
        (-5.051, -4.949, -1.6, 0.89, -3.151, -3.141, 0),
        (-5.051, -4.949, -1.6, 0.89, -3.059, -3.049, 0),
        (-5.004, -4.996, -1.6, 0.89, -3.141, -3.059, 0),
        (4.049, 4.151, -1.6, 0.89, 2.949, 2.959, 0),
        (4.049, 4.151, -1.6, 0.89, 3.041, 3.051, 0),
        (4.096, 4.104, -1.6, 0.89, 2.959, 3.041, 0),
        (-5.051, -4.949, -1.6, 0.89, 2.949, 2.959, 0),
        (-5.051, -4.949, -1.6, 0.89, 3.041, 3.051, 0),
        (-5.004, -4.996, -1.6, 0.89, 2.959, 3.041, 0),
        (4.049, 4.151, -1.6, 0.89, 9.049, 9.059, 0),
        (4.049, 4.151, -1.6, 0.89, 9.141, 9.151, 0),
        (4.096, 4.104, -1.6, 0.89, 9.059, 9.141, 0),
        (-5.051, -4.949, -1.6, 0.89, 9.049, 9.059, 0),
        (-5.051, -4.949, -1.6, 0.89, 9.141, 9.151, 0),
        (-5.004, -4.996, -1.6, 0.89, 9.059, 9.141, 0),
        (-5, 4.1, -1.6, -1.555, -3.135, -3.065, 4),
        (-5, 4.1, 0.85, 0.89, -3.135, -3.065, 4),
        (4.065, 4.135, -1.6, -1.555, -3.1, 12, 4),
        (4.065, 4.135, 0.85, 0.89, -3.1, 12, 4),
        (4.07, 4.13, -1.6, 0.89, -0.08, -0.02, 4),
        (-5.035, -4.965, -1.6, -1.555, -3.1, 12, 4),
        (-5.035, -4.965, 0.85, 0.89, -3.1, 12, 4),
        (-5.03, -4.97, -1.6, 0.89, -0.08, -0.02, 4),
        (-2.022, -1.978, -1.6, 0.89, -3.13, -3.07, 4),
    ]
    /// glassGeo and poolGeo positions from the real house.js
    static let jsGlass: [Float] = [-5, -1.555, -3.1, 4.1, -1.555, -3.1, 4.1, 0.85, -3.1, -5, -1.555, -3.1, 4.1, 0.85, -3.1, -5, 0.85, -3.1, 4.1, -1.555, -3.1, 4.1, -1.555, 12, 4.1, 0.85, 12, 4.1, -1.555, -3.1, 4.1, 0.85, 12, 4.1, 0.85, -3.1, -5, -1.555, 12, -5, -1.555, -3.1, -5, 0.85, -3.1, -5, -1.555, 12, -5, 0.85, -3.1, -5, 0.85, 12]
    static let jsPool: [Float] = [4.2, -1.84, 8, 4.2, -1.84, 12, 14.2, -1.84, 12, 4.2, -1.84, 8, 14.2, -1.84, 12, 14.2, -1.84, 8, 6.4, -1.84, 5.7, 6.4, -1.84, 8, 14.2, -1.84, 8, 6.4, -1.84, 5.7, 14.2, -1.84, 8, 14.2, -1.84, 5.7]

    let house = HouseGeometry()
    let tol: Float = 1e-5

    func p(_ v: HouseVertex) -> V3 { V3(v.x, v.y, v.z) }
    func n(_ v: HouseVertex) -> V3 { V3(v.nx, v.ny, v.nz) }

    func testBoxCountMatchesJS() {
        XCTAssertEqual(house.boxCount, 48)
        XCTAssertEqual(house.boxCount, Self.jsBoxes.count)
        XCTAssertEqual(house.solid.count, 36 * house.boxCount)
    }

    /// Same boxes, same order, same numbers as the real house.js, both from the box list and as
    /// measured on the merged vertices.
    func testBoxesMatchJavaScript() {
        let boxes = HouseGeometry.boxes()
        XCTAssertEqual(boxes.count, Self.jsBoxes.count)
        for (i, (b, r)) in zip(boxes, Self.jsBoxes).enumerated() {
            let got = [b.x0, b.x1, b.y0, b.y1, b.z0, b.z1], want = [r.0, r.1, r.2, r.3, r.4, r.5]
            for (g, w) in zip(got, want) { XCTAssertEqual(g, w, accuracy: tol, "box \(i)") }
            XCTAssertEqual(b.material.rawValue, r.6, "box \(i) material")
            // measured on the merged geometry
            var lo = V3(repeating: .infinity), hi = V3(repeating: -.infinity)
            for v in house.solid[(i * 36)..<(i * 36 + 36)] {
                lo = simd_min(lo, p(v)); hi = simd_max(hi, p(v))
                XCTAssertEqual(v.material, r.6, "box \(i) vertex material")
            }
            let m = [lo.x, hi.x, lo.y, hi.y, lo.z, hi.z]
            for (g, w) in zip(m, want) { XCTAssertEqual(g, w, accuracy: tol, "box \(i) vertices") }
        }
        // and the sorted sets agree too (order-independent cross-check)
        func key(_ e: [Float]) -> String { e.map { String(format: "%.5f", $0) }.joined(separator: ",") }
        let ours = boxes.map { key([$0.x0, $0.x1, $0.y0, $0.y1, $0.z0, $0.z1, $0.material.rawValue]) }.sorted()
        let theirs = Self.jsBoxes.map { key([$0.0, $0.1, $0.2, $0.3, $0.4, $0.5, $0.6]) }.sorted()
        XCTAssertEqual(ours, theirs)
    }

    func testTrianglesHaveOutwardFlatNormals() {
        let boxes = HouseGeometry.boxes()
        for t in 0..<(house.solid.count / 3) {
            let a = house.solid[t * 3], b = house.solid[t * 3 + 1], c = house.solid[t * 3 + 2]
            let cr = simd_cross(p(b) - p(a), p(c) - p(a))
            XCTAssertGreaterThan(simd_length(cr), 0, "triangle \(t) degenerate")
            let g = simd_normalize(cr)
            // flat: all three vertices carry the same unit, axis-aligned normal
            XCTAssertEqual(n(a), n(b)); XCTAssertEqual(n(a), n(c))
            XCTAssertEqual(simd_length(n(a)), 1, accuracy: 1e-6)
            XCTAssertEqual(abs(n(a).x) + abs(n(a).y) + abs(n(a).z), 1, accuracy: 1e-6)
            // the geometric normal (counter-clockwise front face, as three.js) agrees with the stored one
            XCTAssertGreaterThan(simd_dot(g, n(a)), 0.9999, "triangle \(t)")
            // outward: from the box centre toward the face
            let box = boxes[t / 12]
            let centre = (box.lo + box.hi) * 0.5
            let faceMid = (p(a) + p(b) + p(c)) / 3
            XCTAssertGreaterThan(simd_dot(faceMid - centre, n(a)), 0, "triangle \(t) faces inward")
        }
    }

    func testEveryBoxHasSixClosedFaces() {
        for b in 0..<house.boxCount {
            let vs = house.solid[(b * 36)..<(b * 36 + 36)]
            var count: [V3: Int] = [:]
            for v in vs { count[n(v), default: 0] += 1 }
            XCTAssertEqual(count.count, 6, "box \(b)")
            XCTAssertTrue(count.values.allSatisfy { $0 == 6 }, "box \(b)")
            // each face's two triangles cover the full face: four distinct corners on its plane
            for (normal, _) in count {
                let face = vs.filter { n($0) == normal }.map { p($0) }
                XCTAssertEqual(Set(face.map { "\($0)" }).count, 4, "box \(b) face \(normal)")
            }
            // the box's 8 corners all appear
            XCTAssertEqual(Set(vs.map { "\(p($0))" }).count, 8, "box \(b)")
        }
    }

    func testFloorSlabAndRoofDeck() {
        let H = CONFIG.house.self
        let G = H.glassDistance, CX = H.cornerOffset, XL = -H.eastOffset, yF = -H.slabBelowEye
        let yD = yF + H.ceiling
        func bounds(_ b: Int) -> (V3, V3, Float) {
            var lo = V3(repeating: .infinity), hi = V3(repeating: -.infinity)
            for v in house.solid[(b * 36)..<(b * 36 + 36)] { lo = simd_min(lo, p(v)); hi = simd_max(hi, p(v)) }
            return (lo, hi, house.solid[b * 36].material)
        }
        let (flo, fhi, fm) = bounds(0)
        XCTAssertEqual(fm, HouseMaterial.floor.rawValue)
        XCTAssertEqual(flo.x, XL - 0.55, accuracy: tol); XCTAssertEqual(fhi.x, CX + 0.55, accuracy: tol)
        XCTAssertEqual(flo.y, yF - 0.18, accuracy: tol); XCTAssertEqual(fhi.y, yF, accuracy: tol)
        XCTAssertEqual(flo.z, -G - 0.55, accuracy: tol); XCTAssertEqual(fhi.z, H.backDistance, accuracy: tol)
        // in plain numbers
        XCTAssertEqual(flo.x, -5.55, accuracy: tol); XCTAssertEqual(fhi.x, 4.65, accuracy: tol)
        XCTAssertEqual(flo.y, -1.78, accuracy: tol); XCTAssertEqual(fhi.y, -1.6, accuracy: tol)
        XCTAssertEqual(flo.z, -3.65, accuracy: tol); XCTAssertEqual(fhi.z, 12, accuracy: tol)

        let (dlo, dhi, dm) = bounds(5)
        XCTAssertEqual(dm, HouseMaterial.deck.rawValue)
        XCTAssertEqual(dlo.x, XL - H.overhang, accuracy: tol); XCTAssertEqual(dhi.x, CX + H.overhang, accuracy: tol)
        XCTAssertEqual(dlo.y, yD, accuracy: tol); XCTAssertEqual(dhi.y, yD + 0.22, accuracy: tol)
        XCTAssertEqual(dlo.z, -G - H.overhang, accuracy: tol); XCTAssertEqual(dhi.z, H.backDistance + 2, accuracy: tol)
        XCTAssertEqual(dlo.x, -7.4, accuracy: tol); XCTAssertEqual(dhi.x, 6.5, accuracy: tol)
        XCTAssertEqual(dlo.y, 1.15, accuracy: tol); XCTAssertEqual(dhi.y, 1.37, accuracy: tol)
        XCTAssertEqual(dlo.z, -5.5, accuracy: tol); XCTAssertEqual(dhi.z, 14, accuracy: tol)
        // exactly one floor and one deck box
        let mats = HouseGeometry.boxes().map(\.material)
        XCTAssertEqual(mats.filter { $0 == .floor }.count, 1)
        XCTAssertEqual(mats.filter { $0 == .deck }.count, 1)
    }

    func testShaderConstants() {
        // the uniforms of the real house.js
        XCTAssertEqual(house.G, 3.1, accuracy: tol)
        XCTAssertEqual(house.CX, 4.1, accuracy: tol)
        XCTAssertEqual(house.XL, -5, accuracy: tol)
        XCTAssertEqual(house.yD, 1.15, accuracy: tol)
        XCTAssertEqual(house.yF, -1.6, accuracy: tol)
        XCTAssertEqual(house.zFront, -5.5, accuracy: tol)
        XCTAssertEqual(house.xSide, 6.5, accuracy: tol)
    }

    func testGlassPanes() {
        XCTAssertEqual(house.glass.count, 18)
        for (i, v) in house.glass.enumerated() {
            XCTAssertEqual(v.x, Self.jsGlass[i * 3], accuracy: tol, "glass \(i).x")
            XCTAssertEqual(v.y, Self.jsGlass[i * 3 + 1], accuracy: tol, "glass \(i).y")
            XCTAssertEqual(v.z, Self.jsGlass[i * 3 + 2], accuracy: tol, "glass \(i).z")
        }
        // the panes lie on their planes: south z = −G, west x = CX, east x = XL
        for v in house.glass[0..<6] { XCTAssertEqual(v.z, -house.G, accuracy: tol) }
        for v in house.glass[6..<12] { XCTAssertEqual(v.x, house.CX, accuracy: tol) }
        for v in house.glass[12..<18] { XCTAssertEqual(v.x, house.XL, accuracy: tol) }
        // between the sill track and the head channel
        for v in house.glass {
            XCTAssertTrue(abs(v.y - (house.yF + 0.045)) < tol || abs(v.y - (house.yD - 0.26 - 0.04)) < tol)
        }
    }

    func testPool() {
        XCTAssertEqual(house.pool.count, 6 * CONFIG.house.pool.count)
        XCTAssertEqual(house.pool.count, 12)
        for (i, v) in house.pool.enumerated() {
            XCTAssertEqual(v.y, house.yF - 0.24, accuracy: tol)
            XCTAssertEqual(v.x, Self.jsPool[i * 3], accuracy: tol, "pool \(i).x")
            XCTAssertEqual(v.y, Self.jsPool[i * 3 + 1], accuracy: tol, "pool \(i).y")
            XCTAssertEqual(v.z, Self.jsPool[i * 3 + 2], accuracy: tol, "pool \(i).z")
        }
    }

    func testNoNaNs() {
        for v in house.solid {
            for c in [v.x, v.y, v.z, v.nx, v.ny, v.nz, v.material] { XCTAssertTrue(c.isFinite) }
            XCTAssertNotNil(HouseMaterial(rawValue: v.material))
        }
        for v in house.glass + house.pool { XCTAssertTrue(v.x.isFinite && v.y.isFinite && v.z.isFinite) }
    }

    func testMidBeamOverhangSwitch() {
        let off = HouseGeometry.boxes(midBeamOverhang: false), on = HouseGeometry.boxes(midBeamOverhang: true)
        XCTAssertEqual(off.count, on.count)
        XCTAssertEqual(off, HouseGeometry.boxes()) // CONFIG.house.midBeamOverhang is false
        for i in 0..<off.count {
            if (15...17).contains(i) {
                // the mid-span I-beam starts at the glass, or out at the fascia when the switch is on
                XCTAssertEqual(off[i].z0, -house.G, accuracy: tol)
                XCTAssertEqual(on[i].z0, house.zFront, accuracy: tol)
                XCTAssertEqual(off[i].z1, on[i].z1)
            } else {
                XCTAssertEqual(off[i], on[i], "box \(i)")
            }
        }
    }
}
