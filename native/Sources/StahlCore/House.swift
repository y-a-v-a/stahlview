// Case Study House #22, the living room corner: the CPU part of src/house.js createHouse.
//
// House-local frame (meters): origin at the eye, +x to the right when facing the glass,
// y up, −z toward the main glass wall. The renderer yaws it by CONFIG.house.heading.
//
// Every box is 12 triangles, counter-clockwise seen from outside (three.js' front faces),
// with flat outward normals and its material on all 36 vertices. Box corners are emitted
// exactly at the box's extents (three.js builds a centred box and translates it, which in
// float32 can land a few ulps off; the difference is below 1e-6 m).
import Foundation
import simd

public enum HouseMaterial: Float { case steel = 0, floor = 1, deck = 2, wall = 3, frame = 4, terrace = 5 }

/// One axis-aligned box of the house, as house.js lists them: [x0, x1, y0, y1, z0, z1, material].
public struct HouseBox: Equatable {
    public var x0, x1, y0, y1, z0, z1: Float
    public var material: HouseMaterial
    public init(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float, _ z0: Float, _ z1: Float, _ material: HouseMaterial) {
        self.x0 = x0; self.x1 = x1; self.y0 = y0; self.y1 = y1; self.z0 = z0; self.z1 = z1; self.material = material
    }
    public var lo: V3 { V3(x0, y0, z0) }
    public var hi: V3 { V3(x1, y1, z1) }

    /// 36 vertices: faces +x, −x, +y, −y, +z, −z (three.js' order), two triangles each.
    public var vertices: [HouseVertex] {
        let lo = self.lo, hi = self.hi
        var out: [HouseVertex] = []
        out.reserveCapacity(36)
        for axis in 0..<3 {
            for sign: Float in [1, -1] {
                var n = V3.zero; n[axis] = sign
                // u × v = n: e(a+1) × e(a+2) = e(a); for the negative face swap them
                var u = V3.zero, v = V3.zero
                u[(axis + 1) % 3] = 1; v[(axis + 2) % 3] = 1
                if sign < 0 { swap(&u, &v) }
                // the face corner in direction n + su·u + sv·v from the centre, taken straight
                // from lo/hi by the signs (no float rounding of centre ± half size)
                func corner(_ su: Float, _ sv: Float) -> V3 {
                    let s = n + su * u + sv * v       // each component ±1
                    return V3(s.x > 0 ? hi.x : lo.x, s.y > 0 ? hi.y : lo.y, s.z > 0 ? hi.z : lo.z)
                }
                let q = [corner(-1, -1), corner(1, -1), corner(1, 1), corner(-1, 1)]
                for i in [0, 1, 2, 0, 2, 3] {
                    let p = q[i]
                    out.append(HouseVertex(x: p.x, y: p.y, z: p.z, nx: n.x, ny: n.y, nz: n.z, material: material.rawValue))
                }
            }
        }
        return out
    }
}

public struct HouseGeometry {
    public var solid: [HouseVertex]        // all boxes merged, non-indexed triangles, in the JS order of boxes
    public var glass: [PositionVertex]     // the three panes, 6 vertices each, as glassGeo
    public var pool: [PositionVertex]      // the pool surface rectangles, 6 vertices each, as poolGeo
    // the constants the shaders need (house.js uniforms): uG, uCX, uXL, uYD, uYF, uZFront, uXSide
    public var G, CX, XL, yD, yF, zFront, xSide: Float
    public var boxCount: Int

    public init() {
        let H = CONFIG.house.self
        let G = H.glassDistance            // glass plane at z = −G
        let CX = H.cornerOffset            // west glass plane at x = CX
        let yF = -H.slabBelowEye           // floor top
        let yD = yF + H.ceiling            // deck underside
        let yB = yD - 0.26                 // beam bottoms
        let XL = -H.eastOffset             // east glass plane (left)
        let zBack = H.backDistance
        let zFront = -G - H.overhang, xSide = CX + H.overhang

        let boxes = HouseGeometry.boxes()
        var solid: [HouseVertex] = []
        solid.reserveCapacity(boxes.count * 36)
        for b in boxes { solid += b.vertices }

        var gp: [PositionVertex] = []
        func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3) {
            for p in [a, b, c, a, c, d] { gp.append(PositionVertex(x: p.x, y: p.y, z: p.z)) }
        }
        let yLo = yF + 0.045, yHi = yB - 0.04
        quad(V3(XL, yLo, -G), V3(CX, yLo, -G), V3(CX, yHi, -G), V3(XL, yHi, -G))
        quad(V3(CX, yLo, -G), V3(CX, yLo, zBack), V3(CX, yHi, zBack), V3(CX, yHi, -G))
        quad(V3(XL, yLo, zBack), V3(XL, yLo, -G), V3(XL, yHi, -G), V3(XL, yHi, zBack))

        var pool: [PositionVertex] = []
        let yW = yF - 0.24
        for (x0, x1, z0, z1) in H.pool {
            for (x, z) in [(x0, z0), (x0, z1), (x1, z1), (x0, z0), (x1, z1), (x1, z0)] {
                pool.append(PositionVertex(x: x, y: yW, z: z))
            }
        }

        self.solid = solid; self.glass = gp; self.pool = pool
        self.G = G; self.CX = CX; self.XL = XL; self.yD = yD; self.yF = yF
        self.zFront = zFront; self.xSide = xSide
        self.boxCount = boxes.count
    }

    /// createHouse's box list, verbatim (same order, same numbers).
    public static func boxes(midBeamOverhang: Bool = CONFIG.house.midBeamOverhang) -> [HouseBox] {
        let H = CONFIG.house.self
        let G = H.glassDistance
        let CX = H.cornerOffset
        let yF = -H.slabBelowEye
        let yD = yF + H.ceiling
        let yB = yD - 0.26
        let OH = H.overhang
        let XL = -H.eastOffset
        let zBack = H.backDistance
        let zFront = -G - OH, xSide = CX + OH, xEast = XL - OH
        let bay: Float = 6.1                 // 20 ft
        var boxes: [HouseBox] = []
        func push(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float, _ z0: Float, _ z1: Float, _ m: HouseMaterial) {
            boxes.append(HouseBox(x0, x1, y0, y1, z0, z1, m))
        }
        // floor slab, continuing ~0.55 m past the glass as a thin concrete edge
        push(XL - 0.55, CX + 0.55, yF - 0.18, yF, -G - 0.55, zBack, .floor)
        // pool terrace on the west, a step down, out to the hillside edge
        push(CX + 0.55, 15.0, yF - 0.5, yF - 0.18, -G + 1.0, 5.7, .terrace)
        push(CX + 0.55, 6.4, yF - 0.5, yF - 0.18, 5.7, 8.0, .terrace)
        push(14.2, 15.0, yF - 0.5, yF - 0.18, 5.7, zBack + 1.5, .terrace)
        push(CX + 0.55, 15.0, yF - 1.4, yF - 0.5, -G + 1.0, zBack + 1.5, .wall) // pool basin / terrace mass
        // roof deck (underside at yD) with the overhangs, and the fascia channel
        push(xEast, xSide, yD, yD + 0.22, zFront, zBack + 2, .deck)
        let yFa = yB + 0.08                  // fascia bottom: a slim C-channel capping the beam ends
        push(xEast, xSide, yFa, yD + 0.22, zFront - 0.06, zFront, .steel)
        push(xSide, xSide + 0.06, yFa, yD + 0.22, zFront - 0.06, zBack + 2, .steel)
        push(xEast - 0.06, xEast, yFa, yD + 0.22, zFront - 0.06, zBack + 2, .steel)
        // I-beams running out toward the view, over the side glass and mid-span
        func ibeam(_ x: Float, _ z0: Float, _ z1: Float) {
            push(x - 0.055, x + 0.055, yD - 0.014, yD, z0, z1, .steel)
            push(x - 0.005, x + 0.005, yB + 0.014, yD - 0.014, z0, z1, .steel)
            push(x - 0.055, x + 0.055, yB, yB + 0.014, z0, z1, .steel)
        }
        let midX = CX - bay                  // a 20 ft bay from the west corner
        for x in [CX, XL] { ibeam(x, zFront, zBack + 2) }
        ibeam(midX, midBeamOverhang ? zFront : -G, zBack + 2)
        // cross beam over the south glass, out to both side overhangs
        func ibeamX(_ z: Float, _ x0: Float, _ x1: Float) {
            push(x0, x1, yD - 0.016, yD, z - 0.075, z + 0.075, .steel)
            push(x0, x1, yB + 0.016, yD - 0.016, z - 0.006, z + 0.006, .steel)
            push(x0, x1, yB, yB + 0.016, z - 0.075, z + 0.075, .steel)
        }
        ibeamX(-G, xEast, xSide)
        // slender 4" H-columns at the corners and along the side glass
        func column(_ x: Float, _ z: Float) {
            let h0 = yF, h1 = yB
            push(x - 0.051, x + 0.051, h0, h1, z - 0.051, z - 0.041, .steel)
            push(x - 0.051, x + 0.051, h0, h1, z + 0.041, z + 0.051, .steel)
            push(x - 0.004, x + 0.004, h0, h1, z - 0.041, z + 0.041, .steel)
        }
        column(CX, -G); column(XL, -G)
        column(CX, -G + bay); column(XL, -G + bay); column(CX, -G + 2 * bay); column(XL, -G + 2 * bay)
        // glass frames: sill track, head channel, and the sliding-panel stiles
        func frameZ(_ x0: Float, _ x1: Float) {
            push(x0, x1, yF, yF + 0.045, -G - 0.035, -G + 0.035, .frame)
            push(x0, x1, yB - 0.04, yB, -G - 0.035, -G + 0.035, .frame)
        }
        frameZ(XL, CX)
        for x in [CX, XL] {
            push(x - 0.035, x + 0.035, yF, yF + 0.045, -G, zBack, .frame)
            push(x - 0.035, x + 0.035, yB - 0.04, yB, -G, zBack, .frame)
            push(x - 0.03, x + 0.03, yF, yB, -G + bay / 2 - 0.03, -G + bay / 2 + 0.03, .frame)
        }
        push(midX - 0.022, midX + 0.022, yF, yB, -G - 0.03, -G + 0.03, .frame) // sliding-panel stile
        return boxes
    }
}
