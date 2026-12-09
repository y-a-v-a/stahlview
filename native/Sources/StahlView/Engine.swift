// The piece's state and its frame loop: timeline, look controls, the animation clock,
// loading, and the governor that keeps the frame rate even.
import AppKit
import MetalKit
import QuartzCore
import StahlCore
import StahlRender

enum Action {
    case play, replay, drift, house, buildings, reflections, slower, faster, speed(Int), steady
}

final class Engine: NSObject, MTKViewDelegate {
    let args: Arguments
    let device: MTLDevice
    let queue: MTLCommandQueue
    let hud = HUDModel()

    private(set) var renderer: Renderer?
    var timeline: Timeline
    var controls: LookControls
    private var governor: FrameGovernor
    private var level = FrameGovernor.Level.full

    // clocks (seconds on the display link's timebase)
    private var anim = 0.0                 // twinkle, traffic, aircraft
    private var lastTarget: CFTimeInterval = 0
    private var loadedAt: CFTimeInterval = 0
    private var refreshIndex = 0
    private var refreshPeriod = 1.0 / 60
    private var inFlight = 0
    private var hidden = false

    // frames per second, as drawn
    private var fpsFrames = 0
    private var fpsSince: CFTimeInterval = 0

    // scrubbing remembers whether the sunset was playing
    private var scrubWasPlaying: Bool?

    private let defaults = UserDefaults.standard
    private enum Key { static let drift = "drift", speed = "speed", steady = "steady", house = "house", buildings = "buildings", reflections = "reflections" }

    init?(args: Arguments) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.args = args; self.device = device; self.queue = queue
        let speed = args.speed ?? (defaults.object(forKey: Key.speed) as? Double).map { min(8, max(Timeline.realSpeed, $0)) } ?? 1
        timeline = Timeline(t: args.t ?? 0, paused: args.paused, speed: speed)
        controls = LookControls(heading: args.heading ?? CONFIG.camera.heading, pitch: args.pitch ?? CONFIG.camera.pitch,
                                fov: min(CONFIG.camera.fovMax, max(CONFIG.camera.fovMin, args.fov ?? CONFIG.camera.fov)),
                                driftPhase: Double.random(in: 0..<1000))
        controls.drift = args.drift ?? defaults.bool(forKey: Key.drift)
        let steady = args.pace && (defaults.object(forKey: Key.steady) as? Bool ?? true)
        governor = FrameGovernor(enabled: steady)
        super.init()
        hud.uiEnabled = args.ui
    }

    // MARK: - loading

    /// Reads the data and builds the scene off the main thread.
    func load(completion: @escaping () -> Void) {
        let args = self.args, device = self.device
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                guard let dir = DataSet.locate(explicit: args.data) else { throw DataError.missing("the map data") }
                let report = { (p: Double) in DispatchQueue.main.async { self?.hud.progress = p } }
                report(0.05)
                let data = try DataSet.load(directory: dir, withBuildings: args.buildings)
                report(0.2)
                let scene = try SceneResources(device: device, data: data) { p in report(0.2 + 0.6 * p) }
                let renderer = try Renderer(device: device, scene: scene)
                report(1)
                DispatchQueue.main.async {
                    guard let self else { return }
                    renderer.options.bloom = args.bloom; renderer.options.grain = args.grain
                    renderer.options.showLights = args.lights; renderer.options.showTraffic = args.traffic; renderer.options.showAircraft = args.aircraft
                    renderer.options.showHelicopters = args.helicopters; renderer.options.showPolice = args.police
                    renderer.options.reflections = args.reflections && (self.defaults.object(forKey: Key.reflections) as? Bool ?? true)
                    renderer.options.quality = args.quality ?? 1
                    renderer.options.extinction = args.extinction
                    renderer.options.showHouse = args.house && (self.defaults.object(forKey: Key.house) as? Bool ?? true)
                    renderer.options.showBuildings = args.buildings && (self.defaults.object(forKey: Key.buildings) as? Bool ?? true)
                    self.renderer = renderer
                    self.loadedAt = CACurrentMediaTime()
                    // judge the frames only once things have warmed up
                    self.governor.hold(now: self.loadedAt, seconds: 5)
                    self.hud.loaded = true
                    self.syncHUD()
                    let c = scene.counts
                    NSLog("[stahlview] %d lights in %d bins (%d with a halo), %d cars on %d paths (%d halos, %d headlight pools), %d buildings (%d triangles), terrain %d triangles, light maps %@ baked in %.2f s",
                          c.lights, c.lightBins, c.halos, c.cars, c.paths, c.carHalos, c.carPools, c.buildings, c.buildingTriangles, c.terrainTriangles,
                          c.lightMapSizes.joined(separator: ", "), c.lightMapSeconds)
                    completion()
                }
            } catch {
                DispatchQueue.main.async {
                    NSLog("[stahlview] %@", "\(error)")
                    self?.hud.message = "Could not load the map data."
                    self?.hud.loaded = true
                }
            }
        }
    }

    // MARK: - actions

    func perform(_ action: Action) {
        switch action {
        case .play: timeline.togglePlay()
        case .replay: timeline.replay()
        case .drift:
            controls.drift.toggle()
            defaults.set(controls.drift, forKey: Key.drift)
        case .house:
            if let r = renderer { r.options.showHouse.toggle(); defaults.set(r.options.showHouse, forKey: Key.house) }
        case .buildings:
            if let r = renderer, args.buildings { r.options.showBuildings.toggle(); defaults.set(r.options.showBuildings, forKey: Key.buildings) }
        case .reflections:
            if let r = renderer, args.reflections { r.options.reflections.toggle(); defaults.set(r.options.reflections, forKey: Key.reflections) }
        case .slower: timeline.stepSpeed(-1); defaults.set(timeline.speed, forKey: Key.speed)
        case .faster: timeline.stepSpeed(1); defaults.set(timeline.speed, forKey: Key.speed)
        case .speed(let i):
            if Timeline.speeds.indices.contains(i) { timeline.speed = Timeline.speeds[i]; defaults.set(timeline.speed, forKey: Key.speed) }
        case .steady:
            governor.enabled.toggle()
            level = governor.level
            defaults.set(governor.enabled, forKey: Key.steady)
        }
        syncHUD()
    }

    /// The hairline at the bottom: `t` while dragging, nil when let go.
    func scrub(_ t: Double?) {
        if let t {
            if scrubWasPlaying == nil { scrubWasPlaying = timeline.playing }
            timeline.playing = false
            timeline.t = min(1, max(0, t))
        } else if let was = scrubWasPlaying {
            timeline.playing = was
            scrubWasPlaying = nil
        }
        syncHUD()
    }

    private func syncHUD() {
        hud.set(\.drift, controls.drift)
        hud.set(\.playing, timeline.playing && timeline.t < 1)
        hud.set(\.house, renderer?.options.showHouse ?? true)
        hud.set(\.buildings, renderer?.options.showBuildings ?? true)
        hud.set(\.reflections, renderer?.options.reflections ?? true)
        hud.set(\.speedIndex, Timeline.speeds.firstIndex(of: timeline.speed) ?? -1)
        hud.set(\.steady, governor.enabled)
    }

    // MARK: - the frame

    /// The window was resized, hidden or shown: what a frame costs has changed.
    func surfaceChanged() { governor.reset(now: CACurrentMediaTime()) }

    func setHidden(_ h: Bool) {
        hidden = h
        if !h { lastTarget = 0; lastShown = 0; surfaceChanged() }
    }

    /// Called on every display refresh. Draws on every `divisor`-th one.
    func tick(view: MTKView, link: CADisplayLink) {
        if hidden { lastTarget = 0; return }
        // the display's own refresh period, at its fastest
        let maxFps = Double(view.window?.screen?.maximumFramesPerSecond ?? 60)
        refreshPeriod = maxFps > 0 ? 1 / maxFps : link.duration
        refreshIndex += 1
        if refreshIndex % max(1, level.divisor) != 0 { return }
        // never queue more than two frames: a late GPU must not turn into latency
        if inFlight >= 2 { return }   // (the frame after it is then seen to be late)
        pendingTarget = link.targetTimestamp
        view.draw()
    }
    private var pendingTarget: CFTimeInterval = 0
    private var lastShown: CFTimeInterval = 0
    private final class Shown { var time: CFTimeInterval = 0 }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { surfaceChanged() }

    func draw(in view: MTKView) {
        let target = pendingTarget > 0 ? pendingTarget : CACurrentMediaTime()
        // the step of the clocks is the step between the moments the frames are shown
        let dt = lastTarget > 0 ? min(0.1, max(0, target - lastTarget)) : 0
        lastTarget = target
        guard let renderer else { clear(view); return }

        let since = target - loadedAt
        anim = args.time ?? (anim + dt)
        if since > 2.0 { timeline.update(dt) }   // let the room fade in before the sun moves
        controls.update(dt: dt)
        let s = args.sway ? sway(time: anim, amount: CONFIG.camera.sway) : Sway.none
        let base = renderer.scene.eyeBase
        let camera = Camera(position: base + V3(Float(s.x), Float(s.y), Float(s.z)),
                            headingDeg: Float(controls.heading + s.h), pitchDeg: Float(controls.pitch + s.p),
                            fovDeg: Float(controls.fov), aspect: 1)
        let f = min(1, max(0, since / 3.0))
        let scale = Double(view.window?.backingScaleFactor ?? 1)
        let input = FrameInput(camera: camera, sunElevation: timeline.sunEl, time: anim, fade: Float(f * f * (3 - 2 * f)), pixelsPerPoint: scale)

        guard let drawable = view.currentDrawable, let cb = queue.makeCommandBuffer() else { return }
        renderer.render(input, to: drawable.texture, commandBuffer: cb, renderScale: args.scale ?? level.scale)

        // Was it shown a whole frame period after the one before it? (Judged by the spacing of
        // the frames on glass, so the compositor's constant latency does not count as lateness.)
        let period = refreshPeriod
        let expected = period * Double(max(1, level.divisor))
        let shown = Shown()
        drawable.addPresentedHandler { d in shown.time = d.presentedTime }
        inFlight += 1
        cb.addCompletedHandler { [weak self] b in
            let gpu = b.gpuEndTime - b.gpuStartTime
            DispatchQueue.main.async { self?.inFlight -= 1 }
            // (the presented handler runs once the frame is on glass; give it a few refreshes)
            DispatchQueue.main.asyncAfter(deadline: .now() + expected + 3 * period) {
                guard let self else { return }
                var late = false
                if shown.time > 0 {
                    if self.lastShown > 0, shown.time > self.lastShown, shown.time - self.lastShown < 0.25 {
                        late = shown.time - self.lastShown > expected + 0.5 * period
                    }
                    self.lastShown = shown.time
                }
                self.recordFrame(gpuTime: gpu, late: late)
            }
        }
        if level.divisor > 1 {
            // hold every frame for the same number of refreshes
            cb.present(drawable, afterMinimumDuration: Double(level.divisor) * period - 0.5 * period)
        } else {
            cb.present(drawable)
        }
        cb.commit()

        // interface
        hud.set(\.t, timeline.t)
        hud.set(\.clockText, clockString(forElevation: timeline.sunEl))
        hud.set(\.since, since)
        syncHUD()
        fpsFrames += 1
        if fpsSince == 0 { fpsSince = target }
        if target - fpsSince >= 0.5 {
            let fps = Double(fpsFrames) / (target - fpsSince)
            var text = "\(Int(fps.rounded())) fps"
            if level.scale < 1 { text += " · \(Int((level.scale * 100).rounded()))% res" }
            if governor.lateShare >= 0.03 { text += " · \(Int((governor.lateShare * 100).rounded()))% late" }
            hud.set(\.fpsText, text)
            if args.exitAfter != nil { NSLog("[stahlview] %@ (level %@)", text, level.description) }
            fpsFrames = 0; fpsSince = target
        }
    }

    private func recordFrame(gpuTime: Double, late: Bool) {
        guard renderer != nil else { return }
        if let new = governor.record(gpuTime: gpuTime, refreshPeriod: refreshPeriod, late: late, now: CACurrentMediaTime()) {
            level = new
            let w = governor.lastWindow
            NSLog("[stahlview] now %.0f fps at %d%% resolution (GPU %.1f ms median, %.1f ms 85th; %d%% of frames late; display %.0f Hz)",
                  1 / (refreshPeriod * Double(new.divisor)), Int((new.scale * 100).rounded()),
                  (w?.gpuMedian ?? 0) * 1000, (w?.gpu85 ?? 0) * 1000, Int(((w?.lateShare ?? 0) * 100).rounded()), 1 / refreshPeriod)
        }
    }

    private func clear(_ view: MTKView) {
        guard let rp = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let cb = queue.makeCommandBuffer() else { return }
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        cb.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
        cb.present(drawable)
        cb.commit()
    }

    // MARK: - stills

    /// Renders the current view offscreen (4K wide by default) and writes it as a PNG.
    func saveStill(aspect: Double, to url: URL, width: Int = 3840) throws {
        guard let renderer else { return }
        let base = renderer.scene.eyeBase
        let camera = Camera(position: base, headingDeg: Float(controls.heading), pitchDeg: Float(controls.pitch), fovDeg: Float(controls.fov), aspect: 1)
        let h = max(16, Int((Double(width) / max(0.2, aspect)).rounded()))
        let input = FrameInput(camera: camera, sunElevation: timeline.sunEl, time: anim, fade: 1, pixelsPerPoint: 2)
        let image = try renderer.snapshot(input, width: width, height: h)
        try Renderer.writePNG(image, to: url)
    }
}
