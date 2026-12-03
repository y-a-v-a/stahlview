// Loads the files described in tools/DATA_FORMAT.md and provides a terrain
// height sampler built from exactly the grids the terrain meshes use.
import Foundation

public struct Bounds: Codable, Equatable {
    public var eMin, eMax, nMin, nMax: Double
    public init(eMin: Double, eMax: Double, nMin: Double, nMax: Double) {
        self.eMin = eMin; self.eMax = eMax; self.nMin = nMin; self.nMax = nMax
    }
}

public struct Meta: Codable {
    public struct Origin: Codable { public var lat, lon, groundElevation: Double }
    public struct House: Codable {
        public var footprint: [[Double]]
        public var pool: [[Double]]?
    }
    public struct Lights: Codable {
        public var file: String
        public var count: Int
        public var stride: Int?
        public var bounds: Bounds
    }
    public struct Paths: Codable {
        public var file: String
        public var count: Int
        public var points: Int
        public var bounds: Bounds
    }
    public struct TerrainLevel: Codable {
        public var file: String
        public var width, height: Int
        public var eMin, eMax, nMin, nMax: Double
        public init(file: String, width: Int, height: Int, eMin: Double, eMax: Double, nMin: Double, nMax: Double) {
            self.file = file; self.width = width; self.height = height
            self.eMin = eMin; self.eMax = eMax; self.nMin = nMin; self.nMax = nMax
        }
    }
    public struct TerrainSet: Codable { public var near, mid, far: TerrainLevel }
    public struct Buildings: Codable {
        public var file: String
        public var count: Int
        public var vertices: Int?
        public var bounds: Bounds
    }
    public struct Landmark: Codable {
        public var name: String
        public var e, n: Double
        public var height: Double?
        public var elevation: Double?
    }
    public var origin: Origin
    public var house: House
    public var lights: Lights
    public var paths: Paths
    public var terrain: TerrainSet
    public var buildings: Buildings?
    public var landmarks: [Landmark]?
}

public enum DataError: Error, CustomStringConvertible {
    case missing(String)
    case malformed(String)
    public var description: String {
        switch self {
        case .missing(let s): return "missing: \(s)"
        case .malformed(let s): return "malformed: \(s)"
        }
    }
}

/// Little-endian reads from a byte buffer, tolerant of unaligned offsets.
@usableFromInline struct ByteReader {
    @usableFromInline let base: UnsafeRawBufferPointer
    @usableFromInline init(_ base: UnsafeRawBufferPointer) { self.base = base }
    @inlinable func u8(_ o: Int) -> UInt8 { base[o] }
    @inlinable func u16(_ o: Int) -> UInt16 { UInt16(base[o]) | (UInt16(base[o + 1]) << 8) }
    @inlinable func u32(_ o: Int) -> UInt32 {
        UInt32(base[o]) | (UInt32(base[o + 1]) << 8) | (UInt32(base[o + 2]) << 16) | (UInt32(base[o + 3]) << 24)
    }
}

// MARK: - Terrain

/// A heightmap level, optionally decimated by `step` (the mesh uses the same grid).
public final class HeightGrid {
    public let w: Int, h: Int
    public let z: [Float]
    /// sample-center coordinates of the grid: column i is at e0 + i·de, row j (0 = north) at n0 − j·dn
    public let e0, de, n0, dn: Double
    public let eA, eB, nA, nB: Double

    public init(info: Meta.TerrainLevel, data: Data, step: Int = 1) throws {
        guard data.count >= info.width * info.height * 2 else { throw DataError.malformed("\(info.file): too short") }
        let w = (info.width - 1) / step + 1, h = (info.height - 1) / step + 1
        var z = [Float](repeating: 0, count: w * h)
        data.withUnsafeBytes { raw in
            let r = ByteReader(raw)
            for j in 0..<h {
                for i in 0..<w {
                    z[j * w + i] = Float(Double(r.u16((j * step * info.width + i * step) * 2)) / 20 - 200) // in double, then rounded, as the web version does
                }
            }
        }
        self.w = w; self.h = h; self.z = z
        let dx = (info.eMax - info.eMin) / Double(info.width), dy = (info.nMax - info.nMin) / Double(info.height)
        e0 = info.eMin + 0.5 * dx; de = dx * Double(step)
        n0 = info.nMax - 0.5 * dy; dn = dy * Double(step) // row 0 = north
        eA = e0; eB = e0 + Double(w - 1) * de
        nA = n0 - Double(h - 1) * dn; nB = n0
    }

    /// For tests and synthetic terrain.
    public init(w: Int, h: Int, z: [Float], e0: Double, de: Double, n0: Double, dn: Double) {
        precondition(z.count == w * h)
        self.w = w; self.h = h; self.z = z
        self.e0 = e0; self.de = de; self.n0 = n0; self.dn = dn
        eA = e0; eB = e0 + Double(w - 1) * de
        nA = n0 - Double(h - 1) * dn; nB = n0
    }

    public func contains(_ e: Double, _ n: Double, margin: Double = 0) -> Bool {
        e >= eA + margin && e <= eB - margin && n >= nA + margin && n <= nB - margin
    }

    public func sample(_ e: Double, _ n: Double) -> Double {
        let fx = min(max((e - e0) / de, 0), Double(w) - 1.001)
        let fy = min(max((n0 - n) / dn, 0), Double(h) - 1.001)
        let i = Int(fx), j = Int(fy)
        let u = fx - Double(i), v = fy - Double(j)
        let a = Double(z[j * w + i]), b = Double(z[j * w + i + 1])
        let c = Double(z[(j + 1) * w + i]), d = Double(z[(j + 1) * w + i + 1])
        return (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v
    }
}

public final class Terrain {
    public let near, mid, far: HeightGrid
    public init(near: HeightGrid, mid: HeightGrid, far: HeightGrid) {
        self.near = near; self.mid = mid; self.far = far
    }
    public convenience init(meta: Meta, near: Data, mid: Data, far: Data) throws {
        let t = meta.terrain
        let midStep = t.mid.width * t.mid.height > 900000 ? 2 : 1
        let farStep = t.far.width * t.far.height > 600000 ? 2 : 1
        self.init(near: try HeightGrid(info: t.near, data: near, step: 1),
                  mid: try HeightGrid(info: t.mid, data: mid, step: midStep),
                  far: try HeightGrid(info: t.far, data: far, step: farStep))
    }
    /// Height from the finest level that renders at this location.
    public func height(_ e: Double, _ n: Double) -> Double {
        if near.contains(e, n, margin: mid.de) { return near.sample(e, n) }
        if mid.contains(e, n, margin: far.de) { return mid.sample(e, n) }
        return far.sample(e, n)
    }
}

// MARK: - Lights, paths, buildings

public struct DecodedLights {
    public var n: Int
    public var e, no, h: [Float]
    public var kind, weight: [UInt8]
    public init(n: Int, e: [Float], no: [Float], h: [Float], kind: [UInt8], weight: [UInt8]) {
        self.n = n; self.e = e; self.no = no; self.h = h; self.kind = kind; self.weight = weight
    }
}

public func decodeLights(meta: Meta, data: Data) -> DecodedLights {
    let b = meta.lights.bounds
    let stride = meta.lights.stride ?? 8
    let n = min(meta.lights.count, data.count / stride)
    var e = [Float](repeating: 0, count: n), no = e, h = e
    var kind = [UInt8](repeating: 0, count: n), weight = kind
    let se = (b.eMax - b.eMin) / 65535, sn = (b.nMax - b.nMin) / 65535
    data.withUnsafeBytes { raw in
        let r = ByteReader(raw)
        var o = 0
        for i in 0..<n {
            e[i] = Float(b.eMin + Double(r.u16(o)) * se)
            no[i] = Float(b.nMin + Double(r.u16(o + 2)) * sn)
            h[i] = Float(Double(r.u16(o + 4)) * 0.1)
            kind[i] = r.u8(o + 6)
            weight[i] = r.u8(o + 7)
            o += stride
        }
    }
    return DecodedLights(n: n, e: e, no: no, h: h, kind: kind, weight: weight)
}

public struct TrafficPath {
    public var cls: UInt8
    public var flags: UInt8
    /// [e, n, e, n, …]
    public var pts: [Float]
    public init(cls: UInt8, flags: UInt8, pts: [Float]) { self.cls = cls; self.flags = flags; self.pts = pts }
}

public func decodePaths(meta: Meta, data: Data) -> [TrafficPath] {
    let b = meta.paths.bounds
    let se = (b.eMax - b.eMin) / 65535, sn = (b.nMax - b.nMin) / 65535
    var paths: [TrafficPath] = []
    guard data.count >= 4 else { return paths }
    data.withUnsafeBytes { raw in
        let r = ByteReader(raw)
        let count = Int(r.u32(0))
        var o = 4
        var p = 0
        while p < count && o + 4 <= raw.count {
            let cls = r.u8(o), flags = r.u8(o + 1), n = Int(r.u16(o + 2)); o += 4
            if o + n * 4 > raw.count { break }
            var pts = [Float](repeating: 0, count: n * 2)
            for k in 0..<n {
                pts[k * 2] = Float(b.eMin + Double(r.u16(o)) * se)
                pts[k * 2 + 1] = Float(b.nMin + Double(r.u16(o + 2)) * sn)
                o += 4
            }
            paths.append(TrafficPath(cls: cls, flags: flags, pts: pts))
            p += 1
        }
    }
    return paths
}

/// A building volume: ring [e, n, …] (CCW seen from above, not closed), top/base in m above ground.
public struct BuildingVolume {
    public var ring: [Float]
    public var top, base: Float
    public var flags: UInt16
    public init(ring: [Float], top: Float, base: Float, flags: UInt16) {
        self.ring = ring; self.top = top; self.base = base; self.flags = flags
    }
}

public func decodeBuildings(meta: Meta, data: Data) -> [BuildingVolume] {
    guard let mb = meta.buildings, data.count >= 4 else { return [] }
    let b = mb.bounds
    let se = (b.eMax - b.eMin) / 65535, sn = (b.nMax - b.nMin) / 65535
    var out: [BuildingVolume] = []
    data.withUnsafeBytes { raw in
        let r = ByteReader(raw)
        let count = Int(r.u32(0))
        out.reserveCapacity(count)
        var o = 4
        var i = 0
        while i < count && o + 8 <= raw.count {
            let n = Int(r.u16(o))
            let top = Float(r.u16(o + 2)) / 10, base = Float(r.u16(o + 4)) / 10
            let flags = r.u16(o + 6)
            o += 8
            if o + n * 4 > raw.count { break }
            var ring = [Float](repeating: 0, count: n * 2)
            for k in 0..<n {
                ring[k * 2] = Float(b.eMin + Double(r.u16(o)) * se)
                ring[k * 2 + 1] = Float(b.nMin + Double(r.u16(o + 2)) * sn)
                o += 4
            }
            if n >= 3 && top > base { out.append(BuildingVolume(ring: ring, top: top, base: base, flags: flags)) }
            i += 1
        }
    }
    return out
}

// MARK: - The data set on disk

public struct DataSet {
    public var meta: Meta
    public var terrain: Terrain
    public var lights: DecodedLights
    public var paths: [TrafficPath]
    public var buildings: [BuildingVolume]

    /// Reads a data directory (the repository's `data/`).
    public static func load(directory dir: URL, withBuildings: Bool = true) throws -> DataSet {
        func read(_ name: String) throws -> Data {
            let url = dir.appendingPathComponent(name)
            guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw DataError.missing(url.path) }
            return d
        }
        let meta: Meta
        do { meta = try JSONDecoder().decode(Meta.self, from: try read("meta.json")) }
        catch let e as DataError { throw e }
        catch { throw DataError.malformed("meta.json: \(error)") }
        let terrain = try Terrain(meta: meta, near: try read(meta.terrain.near.file),
                                  mid: try read(meta.terrain.mid.file), far: try read(meta.terrain.far.file))
        let lights = decodeLights(meta: meta, data: try read(meta.lights.file))
        let paths = decodePaths(meta: meta, data: try read(meta.paths.file))
        var buildings: [BuildingVolume] = []
        // building bodies are optional (older data sets have none)
        if withBuildings, let mb = meta.buildings, mb.count > 0, let d = try? read(mb.file) {
            buildings = decodeBuildings(meta: meta, data: d)
        }
        return DataSet(meta: meta, terrain: terrain, lights: lights, paths: paths, buildings: buildings)
    }

    /// Finds the data directory: an explicit path, $STAHLVIEW_DATA, the app bundle's
    /// Resources/data, or a `data/` next to (or above) the executable or the working directory.
    public static func locate(explicit: String? = nil) -> URL? {
        let fm = FileManager.default
        func ok(_ u: URL) -> Bool { fm.fileExists(atPath: u.appendingPathComponent("meta.json").path) }
        var candidates: [URL] = []
        if let explicit { candidates.append(URL(fileURLWithPath: explicit)) }
        if let env = ProcessInfo.processInfo.environment["STAHLVIEW_DATA"] { candidates.append(URL(fileURLWithPath: env)) }
        if let res = Bundle.main.resourceURL { candidates.append(res.appendingPathComponent("data")) }
        var starts = [URL(fileURLWithPath: fm.currentDirectoryPath)]
        if let exe = Bundle.main.executableURL { starts.append(exe.deletingLastPathComponent()) }
        starts.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent()) // the source tree, for `swift run` and tests
        for s in starts {
            var u = s.standardizedFileURL
            for _ in 0..<8 {
                candidates.append(u.appendingPathComponent("data"))
                let parent = u.deletingLastPathComponent()
                if parent.path == u.path { break }
                u = parent
            }
        }
        return candidates.first(where: ok)
    }
}
