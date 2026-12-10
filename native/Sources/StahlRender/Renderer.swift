// The frame: one multisampled HDR pass for the whole scene, then bloom and the tone map.
//
// Everything is drawn in a single render pass into memoryless 4× multisampled targets
// (half-float color, float depth) that are resolved in place — on Apple GPUs the samples
// never leave tile memory. Order: the house first (it masks what is behind the roof and
// floor), terrain, buildings, the sky on the far plane where it is still visible, then
// the additive sprites (stars, the city, cars, aircraft) and the glass over them.
import Foundation
import Metal
import simd
import StahlCore

public struct RenderOptions: Equatable {
    public var bloom = true
    public var grain = true
    public var showHouse = true
    public var showBuildings = true
    public var showLights = true
    public var showTraffic = true
    public var showAircraft = true
    public var showHelicopters = true
    public var showPolice = true
    /// The lamps' light on the pavement, the water and the walls, and the road in the headlights.
    public var reflections = true
    /// Fraction of the city's lights drawn (any prefix of lights.bin is a uniform subsample; brightness is compensated).
    public var quality: Double = 1
    /// Per-channel extinction of the lights with distance (CONFIG.atmosphere.extinction: blue dies
    /// first, the far city reddens). The web version declares this but never sets its uniform, so
    /// the picture it draws — the one all the other art direction was tuned against — has none.
    /// Off by default to match it.
    public var extinction = false
    public init() {}
}

public struct FrameStats {
    public var drawCalls = 0
    public var lightsDrawn = 0
    public var lightBinsDrawn = 0
    public var halosDrawn = 0
    public var terrainChunksDrawn = 0
    public var buildingChunksDrawn = 0
}

public final class Renderer {
    public let device: MTLDevice
    public let scene: SceneResources
    public let outputFormat: MTLPixelFormat
    public let sampleCount: Int
    public var options = RenderOptions()
    public private(set) var lastStats = FrameStats()

    static let hdrFormat = MTLPixelFormat.rgba16Float
    static let depthFormat = MTLPixelFormat.depth32Float
    static let bloomLevels = 7

    private let library: MTLLibrary, preciseLibrary: MTLLibrary
    private var pTerrain, pBuilding, pHouse, pPool, pSky, pStars, pLights, pCars, pAircraft, pGlass: MTLRenderPipelineState!
    private var pLightHalos, pCarHalos, pCarPools, pBeam: MTLRenderPipelineState!
    private var pDown, pUp, pComposite: MTLRenderPipelineState!
    private let dsSolid, dsRead, dsNone: MTLDepthStencilState
    private let linearClamp: MTLSamplerState, lightMapSampler: MTLSamplerState
    private var beamBuffers: [MTLBuffer] = []
    static let airLightCount = AircraftSystem.lightCount + HelicopterSystem.lightCount + PoliceSystem.lightCount

    // per-frame dynamic data, three deep so a frame in flight is never overwritten
    private static let ring = 3
    private var ringIndex = 0
    private var globalsBuffers: [MTLBuffer] = []
    private var starBuffers: [MTLBuffer] = []
    private var aircraftBuffers: [MTLBuffer] = []
    private let starCount: Int

    // render targets
    private var sceneSize = (w: 0, h: 0)
    private var msaaColor: MTLTexture?, msaaDepth: MTLTexture?, hdr: MTLTexture?
    private var mips: [MTLTexture] = [], ups: [MTLTexture] = []

    public init(device: MTLDevice, scene: SceneResources, outputFormat: MTLPixelFormat = .bgra8Unorm, sampleCount: Int = 4) throws {
        self.device = device; self.scene = scene; self.outputFormat = outputFormat
        self.sampleCount = device.supportsTextureSampleCount(sampleCount) ? sampleCount : 1
        library = try Renderer.makeLibrary(device: device, precise: false)
        preciseLibrary = try Renderer.makeLibrary(device: device, precise: true)

        func depthState(_ compare: MTLCompareFunction, write: Bool) -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = compare; d.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: d)!
        }
        // reversed depth: nearer is greater
        dsSolid = depthState(.greaterEqual, write: true)
        dsRead = depthState(.greaterEqual, write: false)
        dsNone = depthState(.always, write: false)
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear; sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
        linearClamp = device.makeSamplerState(descriptor: sd)!
        sd.mipFilter = .linear; sd.maxAnisotropy = 8
        lightMapSampler = device.makeSamplerState(descriptor: sd)!

        starCount = Stars.catalog.count + 1
        for _ in 0..<Renderer.ring {
            guard let g = device.makeBuffer(length: 4096, options: .storageModeShared),
                  let s = device.makeBuffer(length: starCount * MemoryLayout<StarVertex>.stride, options: .storageModeShared),
                  let a = device.makeBuffer(length: Renderer.airLightCount * MemoryLayout<AircraftVertex>.stride, options: .storageModeShared),
                  let b = device.makeBuffer(length: 4 * MemoryLayout<BeamVertex>.stride, options: .storageModeShared)
            else { throw RenderError.allocation("frame buffers") }
            globalsBuffers.append(g); starBuffers.append(s); aircraftBuffers.append(a); beamBuffers.append(b)
        }
        try buildPipelines()
    }

    /// The shaders are compiled twice. Almost everything uses the fast-math build (the light
    /// vertex shader runs 870 000 times a frame and is a good third quicker for it). The
    /// functions in `preciseFunctions` come from an IEEE-strict build: the traffic's phase
    /// arithmetic must not be reordered (cars would step at clock-block boundaries), and the
    /// bloom's NaN guards must not be optimized away.
    static let preciseFunctions: Set<String> = ["car_vert", "car_halo_vert", "car_pool_vert", "down_frag", "up_frag", "composite_frag"]

    static func makeLibrary(device: MTLDevice, precise: Bool) throws -> MTLLibrary {
        let opts = MTLCompileOptions()
        if #available(macOS 15.0, *) { opts.mathMode = precise ? .safe : .fast } else { opts.fastMathEnabled = !precise }
        do { return try device.makeLibrary(source: ShaderSource.all, options: opts) }
        catch { throw RenderError.shader("\(error)") }
    }

    private func function(_ name: String) -> MTLFunction? {
        (Renderer.preciseFunctions.contains(name) ? preciseLibrary : library).makeFunction(name: name)
    }

    private enum Blend { case opaque, additive, premultiplied }

    private func scenePipeline(_ vertex: String, _ fragment: String, _ blend: Blend, label: String) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.label = label
        guard let v = function(vertex), let f = function(fragment) else { throw RenderError.shader("missing \(vertex)/\(fragment)") }
        d.vertexFunction = v; d.fragmentFunction = f
        d.rasterSampleCount = sampleCount
        d.depthAttachmentPixelFormat = Renderer.depthFormat
        let c = d.colorAttachments[0]!
        c.pixelFormat = Renderer.hdrFormat
        switch blend {
        case .opaque: break
        case .additive:
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        case .premultiplied:
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        }
        do { return try device.makeRenderPipelineState(descriptor: d) }
        catch { throw RenderError.shader("\(label): \(error)") }
    }

    private func postPipeline(_ fragment: String, format: MTLPixelFormat, label: String) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.label = label
        guard let v = function("post_vert"), let f = function(fragment) else { throw RenderError.shader("missing \(fragment)") }
        d.vertexFunction = v; d.fragmentFunction = f
        d.colorAttachments[0].pixelFormat = format
        do { return try device.makeRenderPipelineState(descriptor: d) }
        catch { throw RenderError.shader("\(label): \(error)") }
    }

    private func buildPipelines() throws {
        pTerrain = try scenePipeline("terrain_vert", "terrain_frag", .opaque, label: "terrain")
        pBuilding = try scenePipeline("building_vert", "building_frag", .opaque, label: "buildings")
        pHouse = try scenePipeline("house_vert", "house_frag", .opaque, label: "house")
        pPool = try scenePipeline("glass_vert", "pool_frag", .opaque, label: "pool")
        pSky = try scenePipeline("sky_vert", "sky_frag", .opaque, label: "sky")
        pStars = try scenePipeline("star_vert", "star_frag", .additive, label: "stars")
        pLights = try scenePipeline("light_vert", "sprite_frag", .additive, label: "lights")
        pCars = try scenePipeline("car_vert", "sprite_frag", .additive, label: "traffic")
        pAircraft = try scenePipeline("aircraft_vert", "sprite_frag", .additive, label: "aircraft")
        pGlass = try scenePipeline("glass_vert", "glass_frag", .premultiplied, label: "glass")
        pLightHalos = try scenePipeline("light_halo_vert", "sprite_frag", .additive, label: "light halos")
        pCarHalos = try scenePipeline("car_halo_vert", "sprite_frag", .additive, label: "car halos")
        pCarPools = try scenePipeline("car_pool_vert", "sprite_frag", .additive, label: "car pools")
        pBeam = try scenePipeline("beam_vert", "beam_frag", .additive, label: "searchlight beam")
        pDown = try postPipeline("down_frag", format: Renderer.hdrFormat, label: "bloom down")
        pUp = try postPipeline("up_frag", format: Renderer.hdrFormat, label: "bloom up")
        pComposite = try postPipeline("composite_frag", format: outputFormat, label: "composite")
    }

    // MARK: - targets

    private func texture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, samples: Int = 1, usage: MTLTextureUsage, memoryless: Bool = false, label: String) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(w, 1), height: max(h, 1), mipmapped: false)
        d.usage = usage
        if samples > 1 { d.textureType = .type2DMultisample; d.sampleCount = samples }
        d.storageMode = memoryless && device.hasUnifiedMemory ? .memoryless : .private
        let t = device.makeTexture(descriptor: d)
        t?.label = label
        return t
    }

    private func ensureTargets(width w: Int, height h: Int) {
        if sceneSize.w == w && sceneSize.h == h && hdr != nil { return }
        sceneSize = (w, h)
        hdr = texture(Renderer.hdrFormat, w, h, usage: [.renderTarget, .shaderRead], label: "hdr")
        if sampleCount > 1 {
            msaaColor = texture(Renderer.hdrFormat, w, h, samples: sampleCount, usage: .renderTarget, memoryless: true, label: "msaa color")
        } else {
            msaaColor = nil
        }
        msaaDepth = texture(Renderer.depthFormat, w, h, samples: sampleCount, usage: .renderTarget, memoryless: true, label: "depth")
        mips = []; ups = []
        var mw = w, mh = h
        for i in 0..<Renderer.bloomLevels {
            mw = max(1, (mw + 1) / 2); mh = max(1, (mh + 1) / 2)
            if let m = texture(Renderer.hdrFormat, mw, mh, usage: [.renderTarget, .shaderRead], label: "bloom mip \(i)"),
               let u = texture(Renderer.hdrFormat, mw, mh, usage: [.renderTarget, .shaderRead], label: "bloom up \(i)") {
                mips.append(m); ups.append(u)
            }
        }
    }

    /// The internal (scene) resolution for an output size and scale.
    public static func sceneSize(outputWidth: Int, outputHeight: Int, renderScale: Double) -> (w: Int, h: Int) {
        let s = min(1, max(0.25, renderScale))
        return (max(1, Int((Double(outputWidth) * s).rounded(.down))), max(1, Int((Double(outputHeight) * s).rounded(.down))))
    }

    // MARK: - the frame

    /// Encodes a frame into `output` (a drawable's texture or an offscreen target of `outputFormat`).
    public func render(_ input: FrameInput, to output: MTLTexture, commandBuffer cb: MTLCommandBuffer, renderScale: Double = 1) {
        let size = Renderer.sceneSize(outputWidth: output.width, outputHeight: output.height, renderScale: renderScale)
        ensureTargets(width: size.w, height: size.h)
        guard let hdr, let msaaDepth, mips.count == Renderer.bloomLevels else { return }
        var stats = FrameStats()
        let effectiveScale = Double(size.h) / Double(max(output.height, 1))

        // ---- per-frame data ----
        ringIndex = (ringIndex + 1) % Renderer.ring
        let lightDraw = scene.cityLights.drawCounts(quality: min(1, max(0.01, options.quality)))
        // what flies (and the police car's light bar): one small bank of light points
        var airLights = options.showAircraft ? scene.aircraft.lights(at: input.time) : [AircraftVertex](repeating: .off, count: AircraftSystem.lightCount)
        var air = AirGlobals()
        var beam: [BeamVertex]?
        let (focal, dpr) = GlobalsBlock.optics(input: input, sceneHeight: size.h, renderScale: effectiveScale)
        let eye = SIMD3(Double(input.camera.position.x), Double(input.camera.position.y), Double(input.camera.position.z))
        if options.showHelicopters {
            let h = scene.helicopters.frame(at: input.time, eye: eye, focal: Double(focal), pixelRatio: Double(dpr),
                                            lightsVisibility: Double(SkyState(sunElevation: input.sunElevation).lightsVisibility))
            airLights += h.lights
            air = AirGlobals(search: h.search, searchColor: h.searchColor, beamColor: h.beamColor, beamTaper: h.beamTaper)
            if h.beamVisible { beam = h.beam }
        } else {
            airLights += [AircraftVertex](repeating: .off, count: HelicopterSystem.lightCount)
        }
        if options.showPolice {
            let c = scene.police.frame(at: input.time, eye: eye, focal: Double(focal), pixelRatio: Double(dpr))
            airLights += c.lights
            air.police = c.wash; air.policeColor = c.washColor
        } else {
            airLights += [AircraftVertex](repeating: .off, count: PoliceSystem.lightCount)
        }
        let block = GlobalsBlock.assemble(input: input, statics: scene.statics, sceneWidth: size.w, sceneHeight: size.h,
                                          renderScale: effectiveScale, qualityGain: lightDraw.gain, trafficOn: options.showTraffic, extinction: options.extinction,
                                          reflections: options.reflections, air: air)
        let gbuf = globalsBuffers[ringIndex]
        precondition(block.byteCount <= gbuf.length)
        block.floats.withUnsafeBytes { gbuf.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }

        let stars = Stars.vertices(sunElevation: input.sunElevation)
        let sbuf = starBuffers[ringIndex]
        stars.withUnsafeBytes { sbuf.contents().copyMemory(from: $0.baseAddress!, byteCount: min($0.count, sbuf.length)) }
        let abuf = aircraftBuffers[ringIndex]
        airLights.withUnsafeBytes { abuf.contents().copyMemory(from: $0.baseAddress!, byteCount: min($0.count, abuf.length)) }
        let bbuf = beamBuffers[ringIndex]
        if let beam { beam.withUnsafeBytes { bbuf.contents().copyMemory(from: $0.baseAddress!, byteCount: min($0.count, bbuf.length)) } }

        var cam = input.camera
        cam.aspect = Float(size.w) / Float(size.h)
        let frustum = Frustum(viewProjection: cam.viewProjection)

        // ---- the scene ----
        let rp = MTLRenderPassDescriptor()
        if let msaaColor {
            rp.colorAttachments[0].texture = msaaColor
            rp.colorAttachments[0].resolveTexture = hdr
            rp.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            rp.colorAttachments[0].texture = hdr
            rp.colorAttachments[0].storeAction = .store
        }
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rp.depthAttachment.texture = msaaDepth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 0 // reversed depth: 0 is infinitely far
        rp.depthAttachment.storeAction = .dontCare
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        enc.label = "scene"
        enc.setCullMode(.none)
        enc.setVertexBuffer(gbuf, offset: 0, index: 1)
        enc.setFragmentBuffer(gbuf, offset: 0, index: 1)
        enc.setFragmentTexture(scene.density, index: 0)
        enc.setFragmentSamplerState(linearClamp, index: 0)
        for (i, t) in scene.lightMaps.enumerated() { enc.setFragmentTexture(t, index: 1 + i) }
        enc.setFragmentSamplerState(lightMapSampler, index: 1)

        func drawChunks(_ mesh: ChunkedMesh) -> Int {
            var visible = 0
            enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
            // adjacent visible chunks are drawn as one range
            var runStart = -1, runCount = 0
            func flush() {
                if runCount > 0 {
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: runCount, indexType: .uint32, indexBuffer: mesh.indexBuffer, indexBufferOffset: runStart * 4)
                    stats.drawCalls += 1
                }
                runCount = 0
            }
            for c in mesh.chunks where frustum.intersects(c.bounds) {
                visible += 1
                if runCount > 0 && c.start == runStart + runCount { runCount += c.count }
                else { flush(); runStart = c.start; runCount = c.count }
            }
            flush()
            return visible
        }

        // the house: steel, slabs and the pool, in the front tenth of the depth range
        if options.showHouse {
            enc.setDepthStencilState(dsSolid)
            enc.setRenderPipelineState(pHouse)
            enc.setVertexBuffer(scene.houseSolid, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: scene.houseSolidCount)
            enc.setRenderPipelineState(pPool)
            enc.setVertexBuffer(scene.housePool, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: scene.housePoolCount)
            stats.drawCalls += 2
        }

        // terrain: near, mid, far, ocean — each coarser level pushed back a little under the finer one
        enc.setDepthStencilState(dsSolid)
        enc.setRenderPipelineState(pTerrain)
        let bias: [(Float, Float)] = [(0, 0), (-4, -1), (-8, -2), (-16, -4)]
        for (i, mesh) in scene.terrain.enumerated() {
            enc.setDepthBias(bias[i].0, slopeScale: bias[i].1, clamp: 0)
            stats.terrainChunksDrawn += drawChunks(mesh)
        }

        if options.showBuildings, let b = scene.buildings {
            // pushed back a hair so window points on the facade plane always win
            enc.setDepthBias(-2, slopeScale: -1, clamp: 0)
            enc.setRenderPipelineState(pBuilding)
            stats.buildingChunksDrawn += drawChunks(b)
        }
        enc.setDepthBias(0, slopeScale: 0, clamp: 0)

        // the sky, on the far plane, where nothing else was drawn
        enc.setDepthStencilState(dsRead)
        enc.setRenderPipelineState(pSky)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        stats.drawCalls += 1

        // light: stars, the city, cars, aircraft
        enc.setRenderPipelineState(pStars)
        enc.setVertexBuffer(sbuf, offset: 0, index: 0)
        enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: starCount)
        stats.drawCalls += 1

        if options.showLights {
            enc.setRenderPipelineState(pLights)
            enc.setVertexBuffer(scene.lightBuffer, offset: 0, index: 0)
            for (i, bin) in scene.cityLights.bins.enumerated() {
                let n = lightDraw.counts[i]
                guard n > 0, frustum.intersects(bin.range.bounds) else { continue }
                enc.drawPrimitives(type: .point, vertexStart: bin.range.start, vertexCount: n)
                stats.drawCalls += 1; stats.lightBinsDrawn += 1; stats.lightsDrawn += n
            }
            // the soft glow of the lamps close under the house
            if CONFIG.lights.nearHalo > 0, lightDraw.halos > 0, let halos = scene.haloBuffer {
                enc.setRenderPipelineState(pLightHalos)
                enc.setVertexBuffer(halos, offset: 0, index: 0)
                enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: lightDraw.halos)
                stats.drawCalls += 1; stats.halosDrawn += lightDraw.halos
            }
        }
        if options.showTraffic, let cars = scene.carBuffer, let paths = scene.pathBuffer {
            enc.setVertexBuffer(paths, offset: 0, index: 2)
            // the road in the headlights, the glow of the nearest cars, then the cars themselves
            if options.reflections, CONFIG.traffic.pool.gain > 0, let pools = scene.carPoolBuffer {
                enc.setRenderPipelineState(pCarPools)
                enc.setVertexBuffer(pools, offset: 0, index: 0)
                enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: scene.carPoolCount)
                stats.drawCalls += 1
            }
            if CONFIG.lights.nearHalo > 0, let halos = scene.carHaloBuffer {
                enc.setRenderPipelineState(pCarHalos)
                enc.setVertexBuffer(halos, offset: 0, index: 0)
                enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: scene.carHaloCount)
                stats.drawCalls += 1
            }
            enc.setRenderPipelineState(pCars)
            enc.setVertexBuffer(cars, offset: 0, index: 0)
            enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: scene.carCount)
            stats.drawCalls += 1
        }
        if options.showAircraft || options.showHelicopters || options.showPolice {
            enc.setRenderPipelineState(pAircraft)
            enc.setVertexBuffer(abuf, offset: 0, index: 0)
            enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: Renderer.airLightCount)
            stats.drawCalls += 1
        }
        if beam != nil {
            enc.setRenderPipelineState(pBeam)
            enc.setVertexBuffer(bbuf, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            stats.drawCalls += 1
        }
        // the glass, last: over the city lights seen through it
        if options.showHouse {
            enc.setRenderPipelineState(pGlass)
            enc.setVertexBuffer(scene.houseGlass, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: scene.houseGlassCount)
            stats.drawCalls += 1
        }
        enc.endEncoding()

        // ---- bloom ----
        func post(_ target: MTLTexture, _ pipeline: MTLRenderPipelineState, _ params: [SIMD4<Float>], _ textures: [MTLTexture], label: String) {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = target
            d.colorAttachments[0].loadAction = .dontCare
            d.colorAttachments[0].storeAction = .store
            guard let e = cb.makeRenderCommandEncoder(descriptor: d) else { return }
            e.label = label
            e.setRenderPipelineState(pipeline)
            var p = params
            e.setFragmentBytes(&p, length: MemoryLayout<SIMD4<Float>>.stride * p.count, index: 0)
            for (i, t) in textures.enumerated() { e.setFragmentTexture(t, index: i) }
            e.setFragmentSamplerState(linearClamp, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        let zero = SIMD4<Float>(repeating: 0)
        if options.bloom {
            // downsample chain
            var src = hdr
            for i in 0..<mips.count {
                post(mips[i], pDown, [SIMD4(1 / Float(src.width), 1 / Float(src.height), i == 0 ? 1 : 0, 0), zero, zero, zero], [src], label: "bloom down \(i)")
                src = mips[i]
            }
            // upsample: ups[i] = mips[i] + w · tent(ups[i+1]); wide mips weighted by bloomRadius
            var prev = mips[mips.count - 1]
            for i in stride(from: mips.count - 2, through: 0, by: -1) {
                post(ups[i], pUp, [SIMD4(1 / Float(prev.width), 1 / Float(prev.height), CONFIG.post.bloomRadius, 0), zero, zero, zero], [prev, mips[i]], label: "bloom up \(i)")
                prev = ups[i]
            }
        }

        // ---- tone map to the output ----
        typealias P = CONFIG.post
        let wrapped = Float(input.time.truncatingRemainder(dividingBy: 3600))
        post(output, pComposite, [
            SIMD4(P.bloomStrength, P.exposure, P.vignette, options.grain ? P.grain : 0),
            SIMD4(wrapped, input.fade, options.bloom ? 1 : 0, 0),
            SIMD4(P.warmth.x, P.warmth.y, P.warmth.z, 0),
            SIMD4(Float(output.width), Float(output.height), 0, 0),
        ], [hdr, options.bloom ? ups[0] : hdr], label: "composite")
        lastStats = stats
    }

    // MARK: - reflection, for the tests

    /// The offsets of `Globals`' members as Metal sees them: (name, offset) in declaration order.
    func reflectedGlobalsLayout() throws -> (size: Int, fields: [(name: String, offset: Int)]) {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "light_vert")
        d.fragmentFunction = library.makeFunction(name: "sprite_frag")
        d.rasterSampleCount = sampleCount
        d.depthAttachmentPixelFormat = Renderer.depthFormat
        d.colorAttachments[0].pixelFormat = Renderer.hdrFormat
        var reflection: MTLRenderPipelineReflection?
        _ = try device.makeRenderPipelineState(descriptor: d, options: [.bindingInfo, .bufferTypeInfo], reflection: &reflection)
        for b in reflection?.vertexBindings ?? [] {
            if let bb = b as? MTLBufferBinding, bb.index == 1, let st = bb.bufferStructType {
                return (bb.bufferDataSize, st.members.map { ($0.name, $0.offset) })
            }
        }
        throw RenderError.shader("no reflection for Globals")
    }

    /// The fields of the Globals block as Swift writes them.
    func writtenGlobalsLayout() -> (size: Int, fields: [(name: String, offset: Int)]) {
        let cam = Camera(position: scene.eyeBase, headingDeg: 168, pitchDeg: -4.5, fovDeg: 38, aspect: 1)
        let b = GlobalsBlock.assemble(input: FrameInput(camera: cam, sunElevation: -18, time: 0), statics: scene.statics,
                                      sceneWidth: 640, sceneHeight: 360, renderScale: 1, qualityGain: 1, trafficOn: true, extinction: false)
        return (b.byteCount, b.fields)
    }
}
