// Building bodies: extruded footprint volumes (the CPU half of src/buildings.js), drawn
// as dark masses that occlude the lights behind them. One vertex and one index buffer;
// a DrawRange per 3000 m spatial chunk for culling.
//
// Faithfulness: positions, normals, tones and ground heights are built exactly as the
// web version builds them (same float32/double mix, Math.round, Math.hypot, the LCG).
// The only intended difference is the roof triangulation: three.js uses earcut, this
// port its own ear clipper (`triangulate`), so the roof *indices* (not the vertices)
// can differ from the browser's.
import Foundation
import simd

// MARK: - Ring cleanup

/// Signed area of a ring (positive = counter-clockwise seen from above, e right, n up).
func ringSignedArea(_ r: [SIMD2<Double>]) -> Double {
    var a = 0.0
    let n = r.count
    for i in 0..<n {
        let j = (i + 1) % n
        a += r[i].x * r[j].y - r[j].x * r[i].y
    }
    return a / 2
}

/// buildings.js cleanRing: drop a closing duplicate and zero-length edges, make it CCW.
/// `ring` is [e, n, e, n, …] as decoded (float32); the result is in double as in JS.
func cleanRing(_ ring: [Float]) -> [SIMD2<Double>]? {
    var pts: [SIMD2<Double>] = []
    let n = ring.count / 2
    pts.reserveCapacity(n)
    for i in 0..<n {
        let e = Double(ring[i * 2]), no = Double(ring[i * 2 + 1])
        if let p = pts.last, abs(p.x - e) < 0.05 && abs(p.y - no) < 0.05 { continue }
        pts.append(SIMD2(e, no))
    }
    if pts.count > 2 {
        let a = pts[0], z = pts[pts.count - 1]
        if abs(a.x - z.x) < 0.05 && abs(a.y - z.y) < 0.05 { pts.removeLast() }
    }
    if pts.count < 3 { return nil }
    if ringSignedArea(pts) < 0 { pts.reverse() }
    return pts
}

// MARK: - Triangulation

/// Ear clipping of a simple polygon without holes. Returns index triples into `polygon`.
///
/// - Every triangle is counter-clockwise (positive area in the polygon's own x/y frame),
///   whichever way the input winds. Triangles over collinear or duplicate vertices come
///   out with zero area (never reversed), so a polygon of n vertices gives n − 2 triangles.
/// - The ear test is exact for the data's coordinates (float32 values, differences and
///   products that fit a double), and inclusive: a vertex on the would-be diagonal blocks
///   the ear, so the remaining polygon stays simple.
/// - If no proper ear is found (only for self-touching or self-intersecting input) the
///   test is relaxed in two steps; if even that fails it returns what it has. It always
///   terminates (at most 3·n vertex visits per clipped ear).
public func triangulate(polygon: [SIMD2<Double>]) -> [Int] {
    let n = polygon.count
    if n < 3 { return [] }
    var area2 = 0.0
    for i in 0..<n {
        let a = polygon[i], b = polygon[(i + 1) % n]
        area2 += a.x * b.y - b.x * a.y
    }
    if !(area2 != 0) { return [] } // zero or NaN area: nothing to fill

    // doubly linked list in CCW order
    var prev = [Int](repeating: 0, count: n), next = [Int](repeating: 0, count: n)
    let ccw = area2 > 0
    for i in 0..<n {
        if ccw { next[i] = (i + 1) % n; prev[i] = (i + n - 1) % n }
        else { next[i] = (i + n - 1) % n; prev[i] = (i + 1) % n }
    }
    var out: [Int] = []
    out.reserveCapacity(3 * (n - 2))
    let p = polygon

    @inline(__always) func orient(_ a: Int, _ b: Int, _ c: Int) -> Double {
        let ax = p[a].x, ay = p[a].y
        return (p[b].x - ax) * (p[c].y - ay) - (p[b].y - ay) * (p[c].x - ax)
    }

    // mode 0: no other vertex inside or on the ear; 1: none strictly inside; 2: any convex vertex
    func isEar(_ a: Int, _ b: Int, _ c: Int, mode: Int) -> Bool {
        let o = orient(a, b, c)
        if o < 0 { return false }        // reflex
        if o == 0 { return true }         // collinear or duplicate: removing it costs no area
        if mode >= 2 { return true }
        let pa = p[a], pb = p[b], pc = p[c]
        let minX = min(pa.x, pb.x, pc.x), maxX = max(pa.x, pb.x, pc.x)
        let minY = min(pa.y, pb.y, pc.y), maxY = max(pa.y, pb.y, pc.y)
        var q = next[c]
        while q != a {
            let pq = p[q]
            if pq.x >= minX && pq.x <= maxX && pq.y >= minY && pq.y <= maxY
                && pq != pa && pq != pb && pq != pc {
                let s0 = orient(a, b, q), s1 = orient(b, c, q), s2 = orient(c, a, q)
                if mode == 0 {
                    if s0 >= 0 && s1 >= 0 && s2 >= 0 { return false }
                } else {
                    if s0 > 0 && s1 > 0 && s2 > 0 { return false }
                }
            }
            q = next[q]
        }
        return true
    }

    var remaining = n
    var cur = ccw ? 0 : n - 1
    var stall = 0, mode = 0
    while remaining > 3 {
        let a = prev[cur], c = next[cur]
        if isEar(a, cur, c, mode: mode) {
            out.append(a); out.append(cur); out.append(c)
            next[a] = c; prev[c] = a
            remaining -= 1
            cur = c
            stall = 0; mode = 0
            continue
        }
        cur = c
        stall += 1
        if stall >= remaining {      // a whole lap without an ear: relax the test
            stall = 0
            mode += 1
            if mode > 2 { return out } // give up with what we have
        }
    }
    if remaining == 3 {
        let a = prev[cur], c = next[cur]
        if orient(a, cur, c) >= 0 { out.append(a); out.append(cur); out.append(c) }
    }
    return out
}

// MARK: - The mesh

public struct BuildingMesh {
    public var vertices: [BuildingVertex]
    /// absolute indices into `vertices`
    public var indices: [UInt32]
    /// start/count into `indices`, one per 3000 m spatial chunk, sorted by chunk key (e, then n)
    public var chunks: [DrawRange]
    /// chunk key (⌊ce/3000⌋, ⌊cn/3000⌋) of each chunk, parallel to `chunks`
    public var chunkKeys: [SIMD2<Int>]
    /// vertex range of each chunk, parallel to `chunks` (the indices of a chunk only refer to its own vertices)
    public var chunkVertexRanges: [Range<Int>]
    public var triangleCount: Int
    public var buildingCount: Int

    /// The JS value of a u16/10 height that was decoded into a Float (`dv.getUint16() / 10`
    /// in double), when the Float is exactly such a value; otherwise the Float itself.
    static func jsDecimeters(_ f: Float) -> Double {
        let d = Double(f)
        let u = (d * 10).rounded()
        if u >= 0 && u <= 65535 && Float(u / 10) == f { return u / 10 }
        return d
    }

    /// buildings.js createBuildings, CPU part.
    public init(volumes: [BuildingVolume], terrain: Terrain, camE: Double, camN: Double) {
        typealias B = CONFIG.buildings
        let CH = B.chunkSize
        struct Chunk { var verts: [BuildingVertex] = []; var idx: [UInt32] = [] }
        var chunks: [SIMD2<Int>: Chunk] = [:]
        var rnd = LCG(seed: 99)
        var tris = 0
        var count = 0
        for vol in volumes {
            guard let pts = cleanRing(vol.ring) else { continue }
            var ce = 0.0, cn = 0.0
            for q in pts { ce += q.x; cn += q.y }
            ce /= Double(pts.count); cn /= Double(pts.count)
            // the Stahl House itself (and anything we stand in) is drawn by the house mesh
            if LightsJS.hypot(ce - camE, cn - camN) < B.skipRadius { continue }
            let gc = terrain.height(ce, cn)
            var gmin = Double.infinity
            for q in pts { gmin = min(gmin, terrain.height(q.x, q.y)) }
            gmin = min(gmin, gc)
            // heights are measured from the lowest ground under the footprint
            let volTop = Self.jsDecimeters(vol.top), volBase = Self.jsDecimeters(vol.base)
            let top = gmin + volTop
            let bottom = volBase > 0 ? gmin + volBase : gmin - B.sink
            let key = SIMD2(Int((ce / CH).rounded(.down)), Int((cn / CH).rounded(.down)))
            var c = chunks[key] ?? Chunk()
            chunks[key] = nil // keep the arrays uniquely referenced while appending
            let tone = Int8(LightsJS.round(rnd.next() * 127))
            let g = Float(gmin)
            func push(_ x: Double, _ y: Double, _ z: Double, _ nx: Double, _ ny: Double, _ nz: Double) -> UInt32 {
                c.verts.append(BuildingVertex(x: Float(x), y: Float(y), z: Float(z),
                                              nx: Int8(LightsJS.round(nx * 127)), ny: Int8(LightsJS.round(ny * 127)),
                                              nz: Int8(LightsJS.round(nz * 127)), tone: tone, ground: g))
                return UInt32(c.verts.count - 1)
            }
            // walls: one quad per edge, outward normal (CCW ring → outward is to the right of a→b)
            for i in 0..<pts.count {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                let de = b.x - a.x, dn = b.y - a.y, len = LightsJS.hypot(de, dn)
                if len < 0.05 { continue }
                let nx = dn / len, nz = de / len // x = e, z = −n → normal (dn, 0, de)/len
                let a0 = push(a.x, bottom, -a.y, nx, 0, nz), b0 = push(b.x, bottom, -b.y, nx, 0, nz)
                let a1 = push(a.x, top, -a.y, nx, 0, nz), b1 = push(b.x, top, -b.y, nx, 0, nz)
                c.idx.append(contentsOf: [a0, b0, b1, a0, b1, a1])
                tris += 2
            }
            // roof
            let faces = triangulate(polygon: pts)
            if !faces.isEmpty {
                let base = UInt32(c.verts.count)
                for q in pts { _ = push(q.x, top, -q.y, 0, 1, 0) }
                for f in faces { c.idx.append(base + UInt32(f)) }
                tris += faces.count / 3
            }
            chunks[key] = c
            count += 1
        }

        // concatenate the chunks in key order
        let keys = chunks.keys.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        var verts: [BuildingVertex] = [], idx: [UInt32] = []
        verts.reserveCapacity(chunks.values.reduce(0) { $0 + $1.verts.count })
        idx.reserveCapacity(chunks.values.reduce(0) { $0 + $1.idx.count })
        var ranges: [DrawRange] = [], vranges: [Range<Int>] = []
        let curv = CONFIG.earth.curv
        for k in keys {
            let c = chunks[k]!
            let v0 = verts.count, i0 = idx.count
            verts.append(contentsOf: c.verts)
            for i in c.idx { idx.append(i + UInt32(v0)) }
            // three.js computeBoundingSphere: center of the box, radius to the farthest vertex
            var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
            for v in c.verts {
                let q = SIMD3(Double(v.x), Double(v.y), Double(v.z))
                lo = simd_min(lo, q); hi = simd_max(hi, q)
            }
            let center = (lo + hi) * 0.5
            var r2 = 0.0
            for v in c.verts {
                let dx = center.x - Double(v.x), dy = center.y - Double(v.y), dz = center.z - Double(v.z)
                r2 = max(r2, dx * dx + dy * dy + dz * dz)
            }
            var radius = r2.squareRoot()
            // earth curvature moves far chunks down; widen the bounds so culling stays conservative
            let dist = LightsJS.hypot(center.x, center.z)
            radius += dist * dist * curv + 50
            ranges.append(DrawRange(start: i0, count: c.idx.count,
                                    bounds: BoundingSphere(center: V3(Float(center.x), Float(center.y), Float(center.z)), radius: Float(radius))))
            vranges.append(v0..<verts.count)
        }
        self.vertices = verts
        self.indices = idx
        self.chunks = ranges
        self.chunkKeys = keys
        self.chunkVertexRanges = vranges
        self.triangleCount = tris
        self.buildingCount = count
    }
}
