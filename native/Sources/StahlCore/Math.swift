// Matrices, the camera and frustum culling.
//
// Scene frame (as in the web version): x = east, y = up, z = −north, right-handed; the
// camera looks down its own −z. Clip space is Metal's (z ∈ [0, 1]) with *reversed* depth:
// 1 at the near plane, 0 at infinity, which with a float depth buffer keeps a 260 km
// scene free of z-fighting.
import Foundation
import simd

public typealias M4 = simd_float4x4

public enum Mat {
    public static func rotationY(_ a: Float) -> M4 {
        let c = cos(a), s = sin(a)
        return M4(columns: (SIMD4(c, 0, -s, 0), SIMD4(0, 1, 0, 0), SIMD4(s, 0, c, 0), SIMD4(0, 0, 0, 1)))
    }
    public static func rotationX(_ a: Float) -> M4 {
        let c = cos(a), s = sin(a)
        return M4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, c, s, 0), SIMD4(0, -s, c, 0), SIMD4(0, 0, 0, 1)))
    }
    public static func translation(_ t: V3) -> M4 {
        M4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(t.x, t.y, t.z, 1)))
    }
    /// Reversed-depth perspective with the far plane at infinity: z_ndc = near / distance.
    public static func perspectiveReverseZInfinite(fovYDeg: Float, aspect: Float, near: Float) -> M4 {
        let f = 1 / tan(fovYDeg * .pi / 360)
        return M4(columns: (SIMD4(f / aspect, 0, 0, 0), SIMD4(0, f, 0, 0), SIMD4(0, 0, 0, -1), SIMD4(0, 0, near, 0)))
    }
    /// Reversed-depth perspective with a finite far plane: z_ndc = 1 at near, 0 at far.
    public static func perspectiveReverseZ(fovYDeg: Float, aspect: Float, near: Float, far: Float) -> M4 {
        let f = 1 / tan(fovYDeg * .pi / 360)
        let a = near / (far - near), b = near * far / (far - near)
        return M4(columns: (SIMD4(f / aspect, 0, 0, 0), SIMD4(0, f, 0, 0), SIMD4(0, 0, a, -1), SIMD4(0, 0, b, 0)))
    }
    /// Remaps a projection's depth from [0, 1] into [lo, hi] (z' = lo·w + (hi − lo)·z).
    public static func depthRange(_ p: M4, lo: Float, hi: Float) -> M4 {
        var m = matrix_identity_float4x4
        m.columns.2.z = hi - lo
        m.columns.3.z = lo
        return m * p
    }
}

/// The eye. Heading in degrees clockwise from north, pitch up, as in the web version's
/// `camera.rotation.set(pitch, −heading, 0)` with Euler order YXZ.
public struct Camera {
    public var position: V3
    public var headingDeg: Float
    public var pitchDeg: Float
    public var fovDeg: Float
    public var aspect: Float
    public var near: Float = Float(CONFIG.camera.near)

    public init(position: V3, headingDeg: Float, pitchDeg: Float, fovDeg: Float, aspect: Float) {
        self.position = position; self.headingDeg = headingDeg; self.pitchDeg = pitchDeg
        self.fovDeg = fovDeg; self.aspect = aspect
    }

    /// camera → world rotation
    public var rotation: M4 { Mat.rotationY(-headingDeg * .pi / 180) * Mat.rotationX(pitchDeg * .pi / 180) }
    public var world: M4 { Mat.translation(position) * rotation }
    public var view: M4 { rotation.transpose * Mat.translation(-position) }
    public var projection: M4 { Mat.perspectiveReverseZInfinite(fovYDeg: fovDeg, aspect: aspect, near: near) }
    public var viewProjection: M4 { projection * view }
    public var right: V3 { let c = rotation.columns.0; return V3(c.x, c.y, c.z) }
    public var up: V3 { let c = rotation.columns.1; return V3(c.x, c.y, c.z) }
    public var forward: V3 { let c = rotation.columns.2; return -V3(c.x, c.y, c.z) }
    public var tanHalfFov: Float { tan(fovDeg * .pi / 360) }

    /// World point → normalized device coordinates (x, y ∈ [−1, 1], y up); nil behind the eye.
    public func project(_ p: V3) -> SIMD2<Float>? {
        let c = viewProjection * SIMD4(p.x, p.y, p.z, 1)
        guard c.w > 1e-6 else { return nil }
        return SIMD2(c.x / c.w, c.y / c.w)
    }
}

public struct BoundingSphere: Equatable {
    public var center: V3
    public var radius: Float
    public init(center: V3, radius: Float) { self.center = center; self.radius = radius }

    /// The sphere around the bounding box of the points (as three.js' Box3.getBoundingSphere).
    public init(boxOf points: some Sequence<V3>) {
        var lo = V3(repeating: .infinity), hi = V3(repeating: -.infinity)
        for p in points { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        if lo.x > hi.x { self.init(center: .zero, radius: 0); return }
        self.init(center: (lo + hi) * 0.5, radius: simd_length(hi - lo) * 0.5)
    }
}

/// The view frustum's side and near planes (the far plane is at infinity). Normals point inward.
public struct Frustum {
    public var planes: [SIMD4<Float>]

    public init(viewProjection m: M4) {
        let t = m.transpose // rows of m
        let r0 = t.columns.0, r1 = t.columns.1, r2 = t.columns.2, r3 = t.columns.3
        // left, right, bottom, top; near (reversed depth: z_clip ≤ w)
        planes = [r3 + r0, r3 - r0, r3 + r1, r3 - r1, r3 - r2].map { p in
            let l = simd_length(SIMD3(p.x, p.y, p.z))
            return l > 0 ? p / l : p
        }
    }

    public func intersects(_ s: BoundingSphere) -> Bool {
        for p in planes where p.x * s.center.x + p.y * s.center.y + p.z * s.center.z + p.w < -s.radius { return false }
        return true
    }
}

/// The LCG the web version uses for all its reproducible randomness
/// (`rnd = (Math.imul(rnd, 1664525) + 1013904223) >>> 0; return rnd / 2³²`).
public struct LCG {
    public var state: UInt32
    public init(seed: UInt32) { state = seed }
    public mutating func next() -> Double {
        state = state &* 1664525 &+ 1013904223
        return Double(state) / 4294967296
    }
}

/// `hashU32` of the web version: a 32-bit integer hash.
@inlinable public func hashU32(_ i: UInt32) -> UInt32 {
    var h = (i ^ 0x9e3779b9) &* 0x85ebca6b
    h ^= h >> 13
    h = h &* 0xc2b2ae35
    h ^= h >> 16
    return h
}
