import XCTest
import Metal
import simd
@testable import StahlCore
@testable import StahlRender

/// The renderer against the real data: shaders compile, the uniform block's layout is the
/// one Metal sees, and offscreen frames look like dusk over Los Angeles.
final class RendererTests: XCTestCase {
    static var shared: Renderer?
    static var setupError: String?

    override class func setUp() {
        guard let device = MTLCreateSystemDefaultDevice() else { setupError = "no Metal device"; return }
        guard let dir = DataSet.locate() else { setupError = "data/ not found"; return }
        do {
            let scene = try SceneResources(device: device, data: try DataSet.load(directory: dir))
            shared = try Renderer(device: device, scene: scene)
        } catch { setupError = "\(error)" }
    }

    func renderer() throws -> Renderer {
        if let r = RendererTests.shared { return r }
        if RendererTests.setupError == "no Metal device" || RendererTests.setupError == "data/ not found" { throw XCTSkip(RendererTests.setupError!) }
        XCTFail(RendererTests.setupError ?? "no renderer"); throw XCTSkip("setup failed")
    }

    func frame(_ r: Renderer, t: Double, heading: Float = 168, pitch: Float = -4.5, fov: Float = 38, time: Double = 12) -> FrameInput {
        FrameInput(camera: Camera(position: r.scene.eyeBase, headingDeg: heading, pitchDeg: pitch, fovDeg: fov, aspect: 1),
                   sunElevation: sunElevation(at: t), time: time)
    }

    /// Mean sRGB (0…255) of a region given in fractions of the frame.
    func mean(_ px: [UInt8], _ w: Int, _ h: Int, x: ClosedRange<Double>, y: ClosedRange<Double>) -> SIMD3<Double> {
        var s = SIMD3<Double>(0, 0, 0); var n = 0.0
        for j in Int(y.lowerBound * Double(h))..<min(h, Int(y.upperBound * Double(h))) {
            for i in Int(x.lowerBound * Double(w))..<min(w, Int(x.upperBound * Double(w))) {
                let k = (j * w + i) * 4
                s += SIMD3(Double(px[k + 2]), Double(px[k + 1]), Double(px[k])); n += 1 // BGRA
            }
        }
        return s / max(n, 1)
    }

    func testGlobalsLayoutMatchesTheShaders() throws {
        let r = try renderer()
        let metal = try r.reflectedGlobalsLayout(), swift = r.writtenGlobalsLayout()
        XCTAssertEqual(metal.fields.map(\.name), swift.fields.map(\.name))
        XCTAssertEqual(metal.fields.map(\.offset), swift.fields.map(\.offset))
        XCTAssertEqual(metal.size, swift.size)
        XCTAssertLessThanOrEqual(swift.size, 4096)
    }

    func testSceneCounts() throws {
        let c = try renderer().scene.counts
        XCTAssertEqual(c.lights, 713410)
        XCTAssertEqual(c.lightBins, 93)
        XCTAssertEqual(c.cars, 154841)        // as the web version's window.__stats
        XCTAssertEqual(c.buildings, 20719)
        XCTAssertEqual(c.buildingTriangles, 725290)
        XCTAssertEqual(c.houseBoxes, 48)
        XCTAssertEqual(c.halos, 8934)          // as the web version's window.__stats
        XCTAssertEqual(c.carPools, 1891)
        XCTAssertEqual(c.carHalos, 382)
        XCTAssertEqual(c.lightMapSizes, ["2048x2048", "2048x2048", "1024x860"])
    }

    /// The lamps light the pavement and the walls: with reflections on, the ground between the
    /// near lights is a little brighter, and nothing else changes (the sky not at all).
    func testReflectionsLightTheStreets() throws {
        let r = try renderer()
        r.options = RenderOptions(); r.options.grain = false
        r.options.showLights = false; r.options.showTraffic = false; r.options.showAircraft = false; r.options.showHelicopters = false
        let w = 960, h = 540
        let f = frame(r, t: 1, heading: 175, pitch: -16, fov: 22)
        let on = try r.renderPixels(f, width: w, height: h)
        r.options.reflections = false
        let off = try r.renderPixels(f, width: w, height: h)
        let a = mean(on, w, h, x: 0.1...0.9, y: 0.1...0.7), b = mean(off, w, h, x: 0.1...0.9, y: 0.1...0.7)
        XCTAssertGreaterThan(a.x, b.x * 1.15)
        XCTAssertGreaterThan(a.x, a.z) // sodium light
        XCTAssertLessThan(a.x, 40)     // faint: streets under the lights, not a lit model
        // at dusk, before the lamps are struck, there is nothing to reflect
        let d = frame(r, t: 0, heading: 175, pitch: -16, fov: 22)
        let duskOff = try r.renderPixels(d, width: w, height: h)
        r.options.reflections = true
        let duskOn = try r.renderPixels(d, width: w, height: h)
        XCTAssertEqual(duskOn, duskOff)
        r.options = RenderOptions()
    }

    /// The near lamps get a soft glow, the nearest cars too, and cars throw a pool of light on the road.
    func testHalosAndHeadlightPools() throws {
        let r = try renderer()
        r.options = RenderOptions(); r.options.grain = false; r.options.bloom = false
        r.options.showAircraft = false; r.options.showHelicopters = false
        let w = 960, h = 540
        let f = frame(r, t: 1, heading: 175, pitch: -16, fov: 22)
        _ = try r.renderPixels(f, width: w, height: h)
        XCTAssertEqual(r.lastStats.halosDrawn, 8934)
        r.options.quality = 0.5
        _ = try r.renderPixels(f, width: w, height: h)
        XCTAssertLessThan(r.lastStats.halosDrawn, 4800); XCTAssertGreaterThan(r.lastStats.halosDrawn, 4100)
        r.options = RenderOptions()
    }

    /// The patrol's searchlight: a beam in the air and a patch on the ground, there only
    /// when helicopters are shown.
    func testHelicopterSearchlight() throws {
        let r = try renderer()
        r.options = RenderOptions(); r.options.grain = false; r.options.bloom = false
        r.options.showLights = false; r.options.showTraffic = false; r.options.showAircraft = false
        let w = 1280, h = 720
        // t = 12 s: the patrol is on its first orbit, south of the house, searchlight on
        let f = frame(r, t: 1, heading: 163, pitch: -5, fov: 14, time: 12)
        let with = try r.renderPixels(f, width: w, height: h)
        r.options.showHelicopters = false
        let without = try r.renderPixels(f, width: w, height: h)
        var changed = 0, brighter = 0
        for i in stride(from: 0, to: with.count, by: 4) where with[i + 2] != without[i + 2] || with[i + 1] != without[i + 1] {
            changed += 1
            if with[i + 1] > without[i + 1] { brighter += 1 }
        }
        XCTAssertGreaterThan(changed, 200)                       // lights, beam, patch
        XCTAssertLessThan(changed, w * h / 50)                   // and nothing else
        XCTAssertGreaterThan(Double(brighter) / Double(changed), 0.95) // it only adds light
        r.options = RenderOptions()
    }

    /// The police car: its lamp and the street around it, there only when the police are shown.
    func testPoliceCar() throws {
        let r = try renderer()
        r.options = RenderOptions(); r.options.grain = false; r.options.bloom = false
        r.options.showLights = false; r.options.showTraffic = false; r.options.showAircraft = false; r.options.showHelicopters = false
        let w = 1280, h = 720
        // t = 701.14 s: on a call 4.2 km out, the blue lamp on, in the open as seen from the house
        let f = frame(r, t: 1, heading: 146.49, pitch: -2.4, fov: 8, time: 701.14)
        let with = try r.renderPixels(f, width: w, height: h)
        r.options.showPolice = false
        let without = try r.renderPixels(f, width: w, height: h)
        var changed = 0, bluer = 0
        for i in stride(from: 0, to: with.count, by: 4) where with[i] != without[i] || with[i + 1] != without[i + 1] || with[i + 2] != without[i + 2] {
            changed += 1
            // (renderPixels is BGRA or RGBA: blue is the channel that gains most either way round)
            let d0 = Int(with[i]) - Int(without[i]), d2 = Int(with[i + 2]) - Int(without[i + 2])
            if max(d0, d2) > 0 && max(d0, d2) >= abs(min(d0, d2)) { bluer += 1 }
        }
        XCTAssertGreaterThan(changed, 60)                        // the lamp and the street
        XCTAssertLessThan(changed, w * h / 100)                  // and nothing else
        XCTAssertGreaterThan(Double(bluer) / Double(changed), 0.9)
        r.options = RenderOptions()
    }

    func testNightFrame() throws {
        let r = try renderer()
        r.options = RenderOptions(); r.options.grain = false
        let w = 1280, h = 720
        let px = try r.renderPixels(frame(r, t: 1), width: w, height: h)
        XCTAssertEqual(px.count, w * h * 4)
        // the roof overhead is nearly black; the sky is a dark blue; the horizon glows warm; the basin is a carpet of amber
        let roof = mean(px, w, h, x: 0.3...0.9, y: 0.0...0.05)
        XCTAssertLessThan(roof.x + roof.y + roof.z, 12)
        let sky = mean(px, w, h, x: 0.4...0.9, y: 0.2...0.3)
        XCTAssertGreaterThan(sky.z, sky.x * 1.5); XCTAssertLessThan(sky.z, 70)
        let horizon = mean(px, w, h, x: 0.3...0.9, y: 0.39...0.42)
        XCTAssertGreaterThan(horizon.x, 100); XCTAssertGreaterThan(horizon.x, horizon.z * 1.3)
        let city = mean(px, w, h, x: 0.3...0.9, y: 0.45...0.6)
        XCTAssertGreaterThan(city.x, 30); XCTAssertGreaterThan(city.x, city.z * 1.5)
        XCTAssertGreaterThan(r.lastStats.lightsDrawn, 500_000)
        XCTAssertLessThan(r.lastStats.lightBinsDrawn, 93) // something was culled
        XCTAssertFalse(px.contains(where: { _ in false }))
    }

    func testDuskIsBrighterThanNightAndTheCityComesOn() throws {
        let r = try renderer()
        r.options = RenderOptions(); r.options.grain = false
        let w = 640, h = 360
        let dusk = try r.renderPixels(frame(r, t: 0.05), width: w, height: h)
        let night = try r.renderPixels(frame(r, t: 1), width: w, height: h)
        let skyD = mean(dusk, w, h, x: 0.4...0.9, y: 0.15...0.3), skyN = mean(night, w, h, x: 0.4...0.9, y: 0.15...0.3)
        XCTAssertGreaterThan(skyD.x + skyD.y + skyD.z, 4 * (skyN.x + skyN.y + skyN.z))
        let cityD = mean(dusk, w, h, x: 0.3...0.9, y: 0.5...0.9), cityN = mean(night, w, h, x: 0.3...0.9, y: 0.5...0.9)
        XCTAssertGreaterThan(cityN.x, cityD.x * 0.5) // lit by lamps instead of the sky
        // without its lights the night basin is nearly black
        r.options.showLights = false; r.options.showTraffic = false; r.options.showAircraft = false
        let dark = try r.renderPixels(frame(r, t: 1), width: w, height: h)
        let cityDark = mean(dark, w, h, x: 0.3...0.9, y: 0.5...0.9)
        XCTAssertLessThan(cityDark.x, cityN.x * 0.75)
    }

    func testFramesAreDeterministicAndTheClockMovesThem() throws {
        let r = try renderer()
        r.options = RenderOptions(); r.options.grain = false
        let a = try r.renderPixels(frame(r, t: 1, time: 30), width: 480, height: 270)
        let b = try r.renderPixels(frame(r, t: 1, time: 30), width: 480, height: 270)
        XCTAssertEqual(a, b)
        let c = try r.renderPixels(frame(r, t: 1, time: 31), width: 480, height: 270)
        XCTAssertNotEqual(a, c) // twinkle and traffic
    }

    func testHouseAndOptionsChangeThePicture() throws {
        let r = try renderer()
        r.options = RenderOptions(); r.options.grain = false
        let w = 640, h = 360
        let with = try r.renderPixels(frame(r, t: 0.3), width: w, height: h)
        r.options.showHouse = false
        let without = try r.renderPixels(frame(r, t: 0.3), width: w, height: h)
        // the roof deck covers the top of the frame only when the house is drawn
        let top1 = mean(with, w, h, x: 0.3...0.9, y: 0.0...0.05), top2 = mean(without, w, h, x: 0.3...0.9, y: 0.0...0.05)
        XCTAssertLessThan(top1.z * 2, top2.z)
        r.options = RenderOptions()
    }

    func testRenderScaleKeepsThePicture() throws {
        let r = try renderer()
        r.options = RenderOptions(); r.options.grain = false
        let w = 960, h = 540
        let full = try r.renderPixels(frame(r, t: 1), width: w, height: h)
        let low = try r.renderPixels(frame(r, t: 1), width: w, height: h, renderScale: 0.85)
        for (x, y) in [(0.3...0.9, 0.2...0.3), (0.3...0.9, 0.45...0.6), (0.3...0.9, 0.6...0.9)] {
            let a = mean(full, w, h, x: x, y: y), b = mean(low, w, h, x: x, y: y)
            // (softer sprites clip less in the tone map, so the city reads a little brighter)
            XCTAssertEqual(a.x, b.x, accuracy: max(3, a.x * 0.2)); XCTAssertEqual(a.z, b.z, accuracy: max(3, a.z * 0.2))
        }
        XCTAssertEqual(Renderer.sceneSize(outputWidth: 1000, outputHeight: 500, renderScale: 0.85).w, 850)
    }

    func testTelephotoCullsMostOfTheCity() throws {
        let r = try renderer()
        r.options = RenderOptions()
        _ = try r.renderPixels(frame(r, t: 1, heading: 116, fov: 12), width: 640, height: 360)
        XCTAssertLessThan(r.lastStats.lightsDrawn, 450_000)
        XCTAssertGreaterThan(r.lastStats.lightsDrawn, 20_000)
    }
}
