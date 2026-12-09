// The one uniform block every shader reads (`struct Globals` in ShaderSourceCommon.swift).
// It is assembled field by field, in the order of the MSL struct, from 16-byte-aligned
// pieces only, so the layout cannot drift apart silently: the tests compare every field's
// offset with the pipeline reflection.
import Foundation
import simd
import StahlCore

/// What one frame needs to know.
public struct FrameInput {
    /// The eye. `aspect` is overwritten with the target's.
    public var camera: Camera
    public var sunElevation: Double
    /// The animation clock in seconds (twinkle, traffic, aircraft); wrapped to an hour inside.
    public var time: Double
    /// 0…1 fade from black.
    public var fade: Float
    /// Device pixels per point of the display the frame is for (1 on a standard display, 2 on Retina).
    public var pixelsPerPoint: Double

    public init(camera: Camera, sunElevation: Double, time: Double, fade: Float = 1, pixelsPerPoint: Double = 1) {
        self.camera = camera; self.sunElevation = sunElevation; self.time = time; self.fade = fade; self.pixelsPerPoint = pixelsPerPoint
    }
}

struct GlobalsBlock {
    private(set) var floats: [Float] = []
    private(set) var fields: [(name: String, offset: Int)] = []

    var byteCount: Int { floats.count * 4 }

    private mutating func mark(_ name: String) { fields.append((name, floats.count * 4)) }
    mutating func put(_ name: String, _ m: M4) {
        mark(name)
        for c in [m.columns.0, m.columns.1, m.columns.2, m.columns.3] { floats.append(contentsOf: [c.x, c.y, c.z, c.w]) }
    }
    mutating func put(_ name: String, _ v: SIMD4<Float>) { mark(name); floats.append(contentsOf: [v.x, v.y, v.z, v.w]) }
    mutating func put(_ name: String, _ v: V3, _ w: Float = 0) { put(name, SIMD4(v.x, v.y, v.z, w)) }
    mutating func put(_ name: String, _ x: Float, _ y: Float, _ z: Float, _ w: Float) { put(name, SIMD4(x, y, z, w)) }
    mutating func putUInt(_ name: String, _ x: UInt32) {
        mark(name)
        floats.append(contentsOf: [Float(bitPattern: x), 0, 0, 0])
    }
    mutating func putArray(_ name: String, _ values: [Float], paddedTo count: Int) {
        mark(name)
        floats.append(contentsOf: values)
        floats.append(contentsOf: [Float](repeating: 0, count: count - values.count))
    }
}

/// The parts of the block that never change after loading.
struct StaticGlobals {
    var eyeBase: V3                 // the eye's resting place
    var dip: Float
    var houseModel: M4
    var houseModelInverse: M4
    var house: HouseGeometry
    var densityBounds: SIMD4<Float>
    var hasDensity: Bool
    var pollAz: [Float]
    /// the baked light map's three levels: bounds (eMin, nMin, 1/width, 1/height) and scales
    var lightMapBounds: [SIMD4<Float>]
    var lightMapScale: V3

    init(meta: Meta, house: HouseGeometry, density: LightDensity?, lightMaps: LightMaps?) {
        lightMapBounds = lightMaps?.levels.map(\.bounds) ?? [SIMD4<Float>](repeating: SIMD4(0, 0, 1, 1), count: 3)
        lightMapScale = lightMaps.map { V3($0.levels[0].scale, $0.levels[1].scale, $0.levels[2].scale) } ?? V3(0, 0, 0)
        let eyeY = meta.origin.groundElevation + CONFIG.camera.eyeHeight
        eyeBase = V3(Float(CONFIG.camera.position.e), Float(eyeY), Float(-CONFIG.camera.position.n))
        // dip of the apparent horizon from the eye (with refraction)
        dip = Float(sqrt(2 * eyeY * CONFIG.earth.curv))
        houseModel = Mat.translation(eyeBase) * Mat.rotationY(Float(-CONFIG.house.heading * .pi / 180))
        houseModelInverse = houseModel.inverse
        self.house = house
        densityBounds = density?.bounds ?? SIMD4(0, 0, 1, 1)
        hasDensity = density != nil
        pollAz = density?.pollAz ?? [Float](repeating: 0.5, count: 36)
    }
}

/// What flies, as far as the shaders that are not its own need to know.
struct AirGlobals {
    var search = SIMD4<Float>(0, 0, 1, 0)   // the searchlight's patch: x, z, radius (m), gain
    var searchColor = V3(1, 1, 1)
    var police = SIMD4<Float>(0, 0, 1, 0)   // the police car's light bar on the street: x, z, radius (m), gain
    var policeColor = V3(0, 0, 0)
    var beamColor = V3(0, 0, 0)
    var beamTaper: Float = 1
}

extension GlobalsBlock {
    /// Focal length in buffer pixels per radian, and the buffer's pixel ratio.
    static func optics(input: FrameInput, sceneHeight: Int, renderScale: Double) -> (focal: Float, dpr: Float) {
        (Float(sceneHeight) / 2 / input.camera.tanHalfFov, Float(max(1, input.pixelsPerPoint * renderScale)))
    }

    /// Scene buffer size in pixels, the internal resolution scale and the light quality gain complete the frame.
    static func assemble(input: FrameInput, statics s: StaticGlobals, sceneWidth: Int, sceneHeight: Int,
                         renderScale: Double, qualityGain: Float, trafficOn: Bool, extinction: Bool,
                         reflections: Bool = true, air: AirGlobals = AirGlobals()) -> GlobalsBlock {
        var cam = input.camera
        cam.aspect = Float(sceneWidth) / Float(max(sceneHeight, 1))
        let sky = SkyState(sunElevation: input.sunElevation)
        // the world keeps depth [0, 0.9]; the house, with its own tight near/far, the front tenth
        let proj = Mat.depthRange(cam.projection, lo: 0, hi: 0.9)
        let view = cam.view
        let houseProj = Mat.depthRange(Mat.perspectiveReverseZ(fovYDeg: cam.fovDeg, aspect: cam.aspect, near: 0.2, far: 200), lo: 0.9, hi: 1)
        let eyeLocal = s.houseModelInverse * SIMD4(cam.position.x, cam.position.y, cam.position.z, 1)

        // Shaders get the clock wrapped to an hour so float32 phases stay precise; the wrap
        // is a single invisible re-shuffle of twinkle phases and car positions per hour.
        let t = input.time.truncatingRemainder(dividingBy: 3600)
        let block = CONFIG.traffic.clockBlock
        let clockBlock = UInt32(max(0, floor(t / block)))
        let clockRem = Float(t - Double(clockBlock) * block)

        let (focal, dpr) = optics(input: input, sceneHeight: sceneHeight, renderScale: renderScale)
        // below the display's own resolution the smallest sprites keep their 1× size in
        // buffer pixels (a little softer on screen) rather than shrink into aliasing
        let minSigma = CONFIG.lights.minSigmaPx * dpr
        // near-light dab size: defined at 1080 px of height, grows gently when zooming in
        let maxSigma = max(minSigma * 1.25, CONFIG.lights.maxSigmaPx * (Float(sceneHeight) / 1080)
                           * pow(max(1, Float(CONFIG.camera.fov) / cam.fovDeg), CONFIG.lights.zoomSizeExp))

        typealias L = CONFIG.lights
        typealias T = CONFIG.twinkle
        typealias A = CONFIG.atmosphere
        typealias B = CONFIG.buildings
        typealias P = CONFIG.palette
        let h = s.house

        var g = GlobalsBlock()
        g.put("viewProj", proj * view)
        g.put("view", view)
        g.put("proj", proj)
        g.put("houseViewProj", houseProj * view * s.houseModel)
        g.put("houseModel", s.houseModel)
        g.put("camPos", cam.position, Float(CONFIG.earth.curv))
        g.put("camRight", cam.right, cam.tanHalfFov * cam.aspect)
        g.put("camUp", cam.up, cam.tanHalfFov)
        g.put("camFwd", cam.forward, s.dip)
        g.put("eyeLocal", eyeLocal)
        g.put("sunDir", sky.sunDir, Float(input.sunElevation))
        g.put("moonDir", sky.moonDir, sky.shadowH)
        g.put("zenith", sky.zenith)
        g.put("horizon", sky.horizon)
        g.put("sunGlow", sky.sunGlow)
        g.put("belt", sky.belt)
        g.put("shadow", sky.shadow)
        g.put("pollution", sky.pollution)
        g.put("teal", sky.teal)
        g.put("ext", extinction ? V3(1, 1, 1) / A.extinction : V3(0, 0, 0), sky.hazeLength)
        g.put("clock", Float(t), clockRem, sky.lightsVisibility, sky.magLimit)
        g.put("screen", Float(sceneWidth), Float(sceneHeight), focal, dpr)
        g.put("sprite0", minSigma, maxSigma, L.farFalloff, L.nearExp)
        g.put("sprite1", L.nearKnee, T.amplitude, T.range, T.chroma)
        g.put("sprite2", T.coherent, T.shimmerPx, T.waveScale, qualityGain)
        g.put("sprite3", T.wind.0, T.wind.1, L.cullRadius, L.irregularity)
        g.put("sprite4", L.pairs, L.dabAspect, B.facadeClear, trafficOn ? 1 : 0)
        g.put("ground0", A.groundGlow, A.groundAlbedo)
        g.put("ground1", s.densityBounds)
        g.put("ground2", A.cityHaze, A.horizonFeather, s.hasDensity ? 1 : 0, 0)
        g.put("bld0", B.albedo, B.toneVariation, B.facadeLift, B.glowHeight)
        g.put("bld1", B.glowGain, B.topLight, B.lampFill, B.roofFill)
        g.put("house0", h.G, h.CX, h.XL, h.yD)
        g.put("house1", h.yF, h.zFront, h.xSide, 0)
        g.put("sunDisk", CONFIG.sky.sunDisk, CONFIG.sky.earthshine)
        g.put("moonCol", CONFIG.sky.moon)
        g.put("warmup", srgbHexToLinear(P.sodiumWarmup))
        g.put("sigG", srgbHexToLinear(P.signalGreen))
        g.put("sigA", srgbHexToLinear(P.signalAmber))
        g.put("sigR", srgbHexToLinear(P.signalRed))
        g.put("head", srgbHexToLinear(P.headlight), CONFIG.traffic.headGain)
        g.put("tail", srgbHexToLinear(P.taillight), CONFIG.traffic.tailGain)
        g.put("traffic0", CONFIG.traffic.sigma, CONFIG.traffic.jam, Float(CONFIG.traffic.waveSpeed), 0)
        g.put("nearGrow", L.nearGrowStart, L.nearGrowExp, L.nearGrowMax, L.nearHalo)
        typealias PL = CONFIG.traffic.pool
        g.put("pool", PL.gain, PL.radius, PL.ahead, PL.range)
        typealias R = CONFIG.reflections
        g.put("lmB0", s.lightMapBounds[0])
        g.put("lmB1", s.lightMapBounds[1])
        g.put("lmB2", s.lightMapBounds[2])
        g.put("lmScale", s.lightMapScale, R.facadeHeight)
        // (the L key only fades the reflections out and in: the map stays)
        let on: Float = reflections ? 1 : 0
        g.put("lmGain", R.ground * on, R.water * on, R.facade * on, R.roof * on)
        g.put("lmSports", R.sports)
        g.put("search", air.search)
        g.put("searchCol", air.searchColor)
        g.put("police", air.police)
        g.put("policeCol", air.policeColor)
        g.put("beamCol", air.beamColor, air.beamTaper)
        g.putUInt("iclock", clockBlock)
        g.putArray("pollAz", s.pollAz, paddedTo: 36)
        g.putArray("kinds", CONFIG.kinds.flatMap { [$0.gain, $0.sigma, 0, 0] }, paddedTo: 17 * 4)
        return g
    }
}
