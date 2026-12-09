// Everything the scene is made of, built once from the data set and uploaded to the GPU.
import Foundation
import Metal
import simd
import StahlCore

public enum RenderError: Error, CustomStringConvertible {
    case noDevice
    case allocation(String)
    case shader(String)
    public var description: String {
        switch self {
        case .noDevice: return "No Metal device is available."
        case .allocation(let s): return "Could not allocate \(s)."
        case .shader(let s): return "Shader compilation failed: \(s)"
        }
    }
}

/// An indexed mesh cut into chunks that are culled one by one.
struct ChunkedMesh {
    var vertexBuffer: MTLBuffer
    var indexBuffer: MTLBuffer
    var chunks: [DrawRange]
}

public final class SceneResources {
    public struct Counts {
        public var lights = 0, lightBins = 0, halos = 0, cars = 0, carHalos = 0, carPools = 0, paths = 0
        public var lightMapSizes: [String] = []
        public var lightMapSeconds = 0.0
        public var buildings = 0, buildingTriangles = 0, terrainTriangles = 0, houseBoxes = 0
    }
    public let meta: Meta
    public private(set) var counts = Counts()

    let statics: StaticGlobals
    let cityLights: CityLights
    let lightBuffer: MTLBuffer
    let terrain: [ChunkedMesh]            // near, mid, far, ocean apron
    let buildings: ChunkedMesh?
    let density: MTLTexture
    let carBuffer: MTLBuffer?
    let pathBuffer: MTLBuffer?
    let carCount: Int
    let haloBuffer: MTLBuffer?
    let carHaloBuffer: MTLBuffer?, carPoolBuffer: MTLBuffer?
    let carHaloCount: Int, carPoolCount: Int
    let lightMaps: [MTLTexture]           // the lamps' light on the ground: three nested levels
    let aircraft: AircraftSystem
    let helicopters: HelicopterSystem
    let police: PoliceSystem
    let houseSolid: MTLBuffer, houseGlass: MTLBuffer, housePool: MTLBuffer
    let houseSolidCount: Int, houseGlassCount: Int, housePoolCount: Int

    /// Builds the geometry (a second or two of CPU work; safe to call off the main thread).
    /// `progress` is called with 0…1 from the calling thread.
    public init(device: MTLDevice, data: DataSet, progress: ((Double) -> Void)? = nil) throws {
        meta = data.meta
        func buffer<T>(_ array: [T], _ what: String) throws -> MTLBuffer {
            let count = max(array.count, 1) * MemoryLayout<T>.stride
            guard let b = device.makeBuffer(length: count, options: .storageModeShared) else { throw RenderError.allocation(what) }
            array.withUnsafeBytes { src in if let base = src.baseAddress, !array.isEmpty { b.contents().copyMemory(from: base, byteCount: src.count) } }
            b.label = what
            return b
        }
        func mesh(_ m: TerrainMesh, _ what: String) throws -> ChunkedMesh {
            ChunkedMesh(vertexBuffer: try buffer(m.vertices, what + " vertices"), indexBuffer: try buffer(m.indices, what + " indices"), chunks: m.chunks)
        }
        progress?(0.02)
        let t = data.terrain
        let near = TerrainMesh(grid: t.near, inner: nil)
        let mid = TerrainMesh(grid: t.mid, inner: t.near)
        let far = TerrainMesh(grid: t.far, inner: t.mid)
        let apron = TerrainMesh.oceanApron()
        terrain = [try mesh(near, "terrain near"), try mesh(mid, "terrain mid"), try mesh(far, "terrain far"), try mesh(apron, "ocean")]
        counts.terrainTriangles = (near.indices.count + mid.indices.count + far.indices.count + apron.indices.count) / 3
        progress?(0.25)

        let lights = CityLights(lights: data.lights, terrain: t)
        cityLights = lights
        lightBuffer = try buffer(lights.vertices, "lights")
        counts.lights = lights.total; counts.lightBins = lights.bins.count
        haloBuffer = lights.haloVertices.isEmpty ? nil : try buffer(lights.haloVertices, "light halos")
        counts.halos = lights.haloVertices.count
        progress?(0.4)

        // the lamps' light on the pavement and the walls, baked once
        let t0 = Date()
        let maps = LightMaps(lights: data.lights, meta: data.meta)
        var lmTextures: [MTLTexture] = []
        for (i, lv) in maps.levels.enumerated() {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: lv.width, height: lv.height, mipmapped: true)
            d.usage = [.shaderRead, .renderTarget] // (render target: the mip chain is generated on the GPU)
            guard let tex = device.makeTexture(descriptor: d) else { throw RenderError.allocation("light map") }
            lv.pixels.withUnsafeBytes { p in
                tex.replace(region: MTLRegionMake2D(0, 0, lv.width, lv.height), mipmapLevel: 0, withBytes: p.baseAddress!, bytesPerRow: lv.width * 4)
            }
            tex.label = "light map \(i)"
            lmTextures.append(tex)
            counts.lightMapSizes.append("\(lv.width)x\(lv.height)")
        }
        if let queue = device.makeCommandQueue(), let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            for tex in lmTextures { blit.generateMipmaps(for: tex) }
            blit.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
        }
        lightMaps = lmTextures
        counts.lightMapSeconds = Date().timeIntervalSince(t0)
        progress?(0.5)

        let dens = LightDensity(lights: data.lights, meta: data.meta)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: dens.width, height: dens.height, mipmapped: false)
        td.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: td) else { throw RenderError.allocation("density texture") }
        dens.pixels.withUnsafeBytes { p in
            tex.replace(region: MTLRegionMake2D(0, 0, dens.width, dens.height), mipmapLevel: 0, withBytes: p.baseAddress!, bytesPerRow: dens.width)
        }
        tex.label = "light density"
        density = tex
        progress?(0.6)

        if !data.buildings.isEmpty {
            let b = BuildingMesh(volumes: data.buildings, terrain: t, camE: CONFIG.camera.position.e, camN: CONFIG.camera.position.n)
            buildings = ChunkedMesh(vertexBuffer: try buffer(b.vertices, "building vertices"), indexBuffer: try buffer(b.indices, "building indices"), chunks: b.chunks)
            counts.buildings = b.buildingCount; counts.buildingTriangles = b.triangleCount
        } else {
            buildings = nil
        }
        progress?(0.8)

        let traffic = TrafficSystem(paths: data.paths, terrain: t)
        carCount = traffic.cars.count
        counts.cars = carCount; counts.paths = data.paths.count
        if carCount > 0 {
            carBuffer = try buffer(traffic.cars, "cars")
            // two points of padding: the shader may read one past a path's end before it clamps
            pathBuffer = try buffer(traffic.pathPoints + [PathPoint](repeating: traffic.pathPoints.last ?? PathPoint(x: 0, y: 0, z: 0, len: 0), count: 2), "path points")
            carHaloBuffer = traffic.haloCars.isEmpty ? nil : try buffer(traffic.haloCars, "car halos")
            carPoolBuffer = traffic.poolCars.isEmpty ? nil : try buffer(traffic.poolCars, "car pools")
        } else {
            carBuffer = nil; pathBuffer = nil; carHaloBuffer = nil; carPoolBuffer = nil
        }
        carHaloCount = traffic.haloCars.count; carPoolCount = traffic.poolCars.count
        counts.carHalos = carHaloCount; counts.carPools = carPoolCount
        progress?(0.92)

        aircraft = AircraftSystem(meta: data.meta, terrain: t)
        helicopters = HelicopterSystem(terrain: t)
        police = PoliceSystem(paths: data.paths, terrain: t)
        let house = HouseGeometry()
        houseSolid = try buffer(house.solid, "house"); houseSolidCount = house.solid.count
        houseGlass = try buffer(house.glass, "glass"); houseGlassCount = house.glass.count
        housePool = try buffer(house.pool, "pool"); housePoolCount = house.pool.count
        counts.houseBoxes = house.boxCount
        statics = StaticGlobals(meta: data.meta, house: house, density: dens, lightMaps: maps)
        progress?(1)
    }

    /// The eye's resting place in the living room (scene coordinates).
    public var eyeBase: V3 { statics.eyeBase }
}
