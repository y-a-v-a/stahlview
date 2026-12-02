// Terrain: three nested heightmap meshes (near/mid/far), each skipping the cells a
// finer level covers, plus a far ocean apron out past the sea horizon. Each mesh is cut
// into square chunks of cells with their own bounds, so only what is in view is drawn.
import Foundation
import simd

public struct TerrainMesh {
    public var vertices: [TerrainVertex]
    public var indices: [UInt32]
    /// start/count into `indices`
    public var chunks: [DrawRange]

    /// One heightmap level. Cells entirely inside `inner` (shrunk by one coarse cell, so the
    /// levels overlap slightly) are skipped.
    public init(grid: HeightGrid, inner: HeightGrid?, chunkCells: Int = 48) {
        let w = grid.w, h = grid.h
        var verts = [TerrainVertex]()
        verts.reserveCapacity(w * h)
        for j in 0..<h {
            let n = grid.n0 - Double(j) * grid.dn
            for i in 0..<w {
                verts.append(TerrainVertex(x: Float(grid.e0 + Double(i) * grid.de), y: grid.z[j * w + i], z: Float(-n)))
            }
        }
        var idx = [UInt32]()
        idx.reserveCapacity((w - 1) * (h - 1) * 6)
        var chunks = [DrawRange]()
        var cj = 0
        while cj < h - 1 {
            var ci = 0
            while ci < w - 1 {
                let start = idx.count
                for j in cj..<min(cj + chunkCells, h - 1) {
                    let nTop = grid.n0 - Double(j) * grid.dn, nBot = nTop - grid.dn
                    for i in ci..<min(ci + chunkCells, w - 1) {
                        let eL = grid.e0 + Double(i) * grid.de, eR = eL + grid.de
                        if let inner, eL >= inner.eA + grid.de, eR <= inner.eB - grid.de, nBot >= inner.nA + grid.dn, nTop <= inner.nB - grid.dn { continue }
                        let a = UInt32(j * w + i), b = a + 1, c = a + UInt32(w), d = c + 1
                        idx.append(a); idx.append(c); idx.append(b); idx.append(b); idx.append(c); idx.append(d)
                    }
                }
                if idx.count > start {
                    // bounds over the chunk's whole block of vertices (a little generous where cells were skipped)
                    var pts = [V3]()
                    pts.reserveCapacity((chunkCells + 1) * (chunkCells + 1))
                    for j in cj...min(cj + chunkCells, h - 1) {
                        for i in ci...min(ci + chunkCells, w - 1) { let v = verts[j * w + i]; pts.append(V3(v.x, max(v.y, 0), v.z)) }
                    }
                    chunks.append(DrawRange(start: start, count: idx.count - start, bounds: TerrainMesh.curvedBounds(pts)))
                }
                ci += chunkCells
            }
            cj += chunkCells
        }
        vertices = verts; indices = idx; self.chunks = chunks
    }

    /// Ocean apron: a coarse polar grid a hair below sea level (so land always wins),
    /// reaching past the horizon.
    public static func oceanApron(rings: Int = 48, segments: Int = 256, r0: Double = 20000, r1: Double = 240000, sectors: Int = 16) -> TerrainMesh {
        var verts = [TerrainVertex]()
        for k in 0...rings {
            let r = r0 * pow(r1 / r0, Double(k) / Double(rings))
            for s in 0..<segments {
                let a = Double(s) / Double(segments) * 2 * Double.pi
                verts.append(TerrainVertex(x: Float(cos(a) * r), y: -3, z: Float(sin(a) * r)))
            }
        }
        var idx = [UInt32]()
        var chunks = [DrawRange]()
        let per = segments / sectors
        for sec in 0..<sectors {
            let start = idx.count
            var pts = [V3]()
            for k in 0..<rings {
                for s in (sec * per)..<(sec == sectors - 1 ? segments : (sec + 1) * per) {
                    let a = UInt32(k * segments + s), b = UInt32(k * segments + (s + 1) % segments)
                    let c = a + UInt32(segments), d = b + UInt32(segments)
                    idx.append(contentsOf: [a, c, b, b, c, d])
                    for q in [a, b, c, d] { let v = verts[Int(q)]; pts.append(V3(v.x, 0, v.z)) }
                }
            }
            chunks.append(DrawRange(start: start, count: idx.count - start, bounds: curvedBounds(pts)))
        }
        var m = TerrainMesh()
        m.vertices = verts; m.indices = idx; m.chunks = chunks
        return m
    }

    private init() { vertices = []; indices = []; chunks = [] }

    /// Bounds of scene positions as the shader draws them: after the earth-curvature drop
    /// (measured from the eye's place in the room), with a little room for the idle sway.
    static func curvedBounds(_ pts: [V3]) -> BoundingSphere {
        let cx = Float(CONFIG.camera.position.e), cz = Float(-CONFIG.camera.position.n)
        let curv = Float(CONFIG.earth.curv)
        var s = BoundingSphere(boxOf: pts.lazy.map { p -> V3 in
            let dx = p.x - cx, dz = p.z - cz
            return V3(p.x, p.y - (dx * dx + dz * dz) * curv, p.z)
        })
        s.radius += 2
        return s
    }
}
