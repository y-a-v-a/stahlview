// Offscreen modes: one still (--snapshot) and a timing run (--benchmark).
import Foundation
import Metal
import StahlCore
import StahlRender

enum Headless {
    static func makeRenderer(_ args: Arguments) throws -> Renderer {
        guard let device = MTLCreateSystemDefaultDevice() else { throw RenderError.noDevice }
        guard let dir = DataSet.locate(explicit: args.data) else { throw DataError.missing("the data directory (pass --data <dir>)") }
        let data = try DataSet.load(directory: dir, withBuildings: args.buildings)
        let scene = try SceneResources(device: device, data: data)
        let renderer = try Renderer(device: device, scene: scene)
        renderer.options.bloom = args.bloom; renderer.options.grain = args.grain
        renderer.options.showHouse = args.house; renderer.options.showBuildings = args.buildings
        renderer.options.showLights = args.lights; renderer.options.showTraffic = args.traffic; renderer.options.showAircraft = args.aircraft
        renderer.options.showHelicopters = args.helicopters; renderer.options.showPolice = args.police; renderer.options.reflections = args.reflections
        renderer.options.quality = args.quality ?? 1
        renderer.options.extinction = args.extinction
        return renderer
    }

    static func frame(_ args: Arguments, renderer: Renderer, time: Double? = nil) -> FrameInput {
        typealias C = CONFIG.camera
        let cam = Camera(position: renderer.scene.eyeBase, headingDeg: Float(args.heading ?? C.heading), pitchDeg: Float(args.pitch ?? C.pitch),
                         fovDeg: Float(args.fov ?? C.fov), aspect: 1)
        return FrameInput(camera: cam, sunElevation: sunElevation(at: args.t ?? 1), time: time ?? args.time ?? 12)
    }

    static func snapshot(_ args: Arguments, to path: String) -> Int32 {
        do {
            let renderer = try makeRenderer(args)
            let image = try renderer.snapshot(frame(args, renderer: renderer), width: args.size.w, height: args.size.h, renderScale: args.scale ?? 1)
            try Renderer.writePNG(image, to: URL(fileURLWithPath: path))
            let s = renderer.lastStats, c = renderer.scene.counts
            print("wrote \(path) (\(args.size.w)×\(args.size.h)); lights \(s.lightsDrawn)/\(c.lights) in \(s.lightBinsDrawn)/\(c.lightBins) bins, cars \(c.cars), buildings \(c.buildings), \(s.drawCalls) draw calls")
            return 0
        } catch {
            FileHandle.standardError.write("stahlview: \(error)\n".data(using: .utf8)!)
            return 1
        }
    }

    /// Renders `frames` frames offscreen as fast as the GPU goes and reports the GPU time per frame.
    static func benchmark(_ args: Arguments, frames: Int) -> Int32 {
        do {
            let renderer = try makeRenderer(args)
            let device = renderer.device
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: args.size.w, height: args.size.h, mipmapped: false)
            d.usage = [.renderTarget]; d.storageMode = .private
            guard let target = device.makeTexture(descriptor: d), let queue = device.makeCommandQueue() else { throw RenderError.allocation("benchmark target") }
            var gpu: [Double] = []
            let lock = NSLock()
            let start = Date()
            for i in 0..<(frames + 10) {
                autoreleasepool {
                    guard let cb = queue.makeCommandBuffer() else { return }
                    renderer.render(frame(args, renderer: renderer, time: 12 + Double(i) / 60), to: target, commandBuffer: cb, renderScale: args.scale ?? 1)
                    cb.addCompletedHandler { b in
                        if i >= 10 { lock.lock(); gpu.append(b.gpuEndTime - b.gpuStartTime); lock.unlock() }
                    }
                    cb.commit()
                    cb.waitUntilCompleted()
                }
            }
            let wall = Date().timeIntervalSince(start)
            gpu.sort()
            guard !gpu.isEmpty else { return 1 }
            let ms = { (x: Double) in String(format: "%.2f ms", x * 1000) }
            print("\(args.size.w)×\(args.size.h) scale \(args.scale ?? 1): GPU median \(ms(gpu[gpu.count / 2])), 95th \(ms(gpu[min(gpu.count - 1, gpu.count * 95 / 100)])), max \(ms(gpu.last!)) → \(Int(1 / gpu[gpu.count / 2])) fps possible; \(frames + 10) frames in \(String(format: "%.2f", wall)) s")
            return 0
        } catch {
            FileHandle.standardError.write("stahlview: \(error)\n".data(using: .utf8)!)
            return 1
        }
    }
}
