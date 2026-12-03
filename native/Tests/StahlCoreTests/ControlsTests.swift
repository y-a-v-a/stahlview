import XCTest
@testable import StahlCore

final class ControlsTests: XCTestCase {
    let C = CONFIG.camera.self
    let D = CONFIG.camera.drift.self

    // MARK: drag

    func testDragGrabsTheWorld() {
        var c = LookControls()
        XCTAssertEqual(c.heading, 168); XCTAssertEqual(c.pitch, -4.5); XCTAssertEqual(c.fov, 38)
        c.beginDrag(now: 10)
        XCTAssertTrue(c.dragging)
        c.drag(dx: 40, dy: 0, viewHeight: 800, now: 10.016)
        // drag right → heading decreases by dx · fov / viewHeight
        XCTAssertEqual(c.heading, 168 - 40 * 38 / 800, accuracy: 1e-12)
        XCTAssertEqual(c.pitch, -4.5, accuracy: 1e-12)
        // drag down (dy > 0, as clientY) → pitch increases: the world is pulled down
        c.drag(dx: 0, dy: 20, viewHeight: 800, now: 10.032)
        XCTAssertEqual(c.pitch, -4.5 + 20 * 38 / 800, accuracy: 1e-12)
        // the sensitivity follows the fov
        var z = LookControls(fov: 10)
        z.beginDrag(now: 0)
        z.drag(dx: -100, dy: 0, viewHeight: 1000, now: 0.01)
        XCTAssertEqual(z.heading, 168 + 1.0, accuracy: 1e-12)
        // moves without a drag are ignored
        var idle = LookControls()
        idle.drag(dx: 50, dy: 50, viewHeight: 800, now: 1)
        XCTAssertEqual(idle.heading, 168); XCTAssertEqual(idle.pitch, -4.5)
    }

    /// Same input as the real controls.js in node (down at 1000 ms, two moves of (+30, +10) px
    /// 16 ms apart in an 800 px tall view, up 8 ms later, then 30 updates of 1/60 s).
    func testFlingMatchesJavaScript() {
        var c = LookControls()
        c.beginDrag(now: 1.000)
        c.drag(dx: 30, dy: 10, viewHeight: 800, now: 1.016)
        c.drag(dx: 30, dy: 10, viewHeight: 800, now: 1.032)
        XCTAssertEqual(c.heading, 165.15, accuracy: 1e-9)
        XCTAssertEqual(c.pitch, -3.55, accuracy: 1e-9)
        XCTAssertEqual(c.velocity.heading, -57, accuracy: 1e-6)
        XCTAssertEqual(c.velocity.pitch, 19, accuracy: 1e-6)
        c.endDrag(now: 1.040)
        XCTAssertFalse(c.dragging)
        for _ in 0..<30 { c.update(dt: 1.0 / 60) }
        XCTAssertEqual(c.heading, 152.41324887543362, accuracy: 1e-6)
        XCTAssertEqual(c.pitch, 0.6955837081887885, accuracy: 1e-6)
        XCTAssertEqual(c.velocity.heading, -7.714111144486932, accuracy: 1e-6)
        XCTAssertEqual(c.velocity.pitch, 2.571370381495644, accuracy: 1e-6)
        XCTAssertEqual(c.fov, 38, accuracy: 1e-12)
    }

    func testFlingContinuesAndDecays() {
        var c = LookControls()
        c.beginDrag(now: 0)
        for i in 1...5 { c.drag(dx: -10, dy: 0, viewHeight: 760, now: Double(i) * 0.016) } // drag left → heading up
        let v0 = c.velocity.heading
        XCTAssertGreaterThan(v0, 0)
        c.endDrag(now: 0.09) // 10 ms after the last move: the fling is kept
        var h = c.heading, lastStep = Double.infinity
        for _ in 0..<60 {
            c.update(dt: 1.0 / 60)
            let step = c.heading - h
            XCTAssertGreaterThan(step, 0)          // keeps going the same way…
            XCTAssertLessThan(step, lastStep)      // …ever slower
            lastStep = step; h = c.heading
        }
        // damping exp(−4 dt): after 1 s the velocity is e^−4 of what it was
        XCTAssertEqual(c.velocity.heading, v0 * exp(-4.0), accuracy: 1e-9 * v0)
        // and the whole glide converges to v0 / 4 deg past the release point
        var far = c
        for _ in 0..<600 { far.update(dt: 1.0 / 60) }
        XCTAssertLessThan(abs(far.velocity.heading), 1e-6)
    }

    func testRestBeforeReleaseDropsTheFling() {
        var c = LookControls()
        c.beginDrag(now: 0)
        c.drag(dx: 20, dy: 5, viewHeight: 800, now: 0.016)
        c.endDrag(now: 0.016 + 0.081) // rested 81 ms
        XCTAssertEqual(c.velocity.heading, 0); XCTAssertEqual(c.velocity.pitch, 0)
        let h = c.heading
        c.update(dt: 0.1)
        XCTAssertEqual(c.heading, h)

        var k = LookControls()
        k.beginDrag(now: 0)
        k.drag(dx: 20, dy: 5, viewHeight: 800, now: 0.016)
        k.endDrag(now: 0.016 + 0.079) // 79 ms: kept
        XCTAssertNotEqual(k.velocity.heading, 0)
    }

    func testVelocityDtHasOneMillisecondFloor() {
        var c = LookControls()
        c.beginDrag(now: 5)
        c.drag(dx: -8, dy: 0, viewHeight: 800, now: 5) // same timestamp as the press
        let dh = 8.0 * 38 / 800
        XCTAssertEqual(c.velocity.heading, 0.4 * dh / 0.001, accuracy: 1e-9)
        // and a fresh press clears it
        c.endDrag(now: 5.01)
        c.beginDrag(now: 6)
        XCTAssertEqual(c.velocity.heading, 0)
    }

    // MARK: clamps

    func testClamps() {
        var c = LookControls()
        c.beginDrag(now: 0)
        c.drag(dx: 1e5, dy: 1e5, viewHeight: 800, now: 0.016)
        XCTAssertEqual(c.heading, C.headingMin); XCTAssertEqual(c.heading, 95)
        XCTAssertEqual(c.pitch, C.pitchMax); XCTAssertEqual(c.pitch, 12)
        c.drag(dx: -1e6, dy: -1e6, viewHeight: 800, now: 0.032)
        XCTAssertEqual(c.heading, 290); XCTAssertEqual(c.pitch, -25)

        // a fling into a limit stops dead there
        var f = LookControls(heading: 100, pitch: 10)
        f.beginDrag(now: 0)
        f.drag(dx: 40, dy: 40, viewHeight: 800, now: 0.01) // heading → 98.1, pitch → 11.9
        f.endDrag(now: 0.02)
        XCTAssertLessThan(f.velocity.heading, 0); XCTAssertGreaterThan(f.velocity.pitch, 0)
        f.update(dt: 0.1) // −76 and +76 deg/s for 0.1 s: past both limits
        XCTAssertEqual(f.heading, 95); XCTAssertEqual(f.pitch, 12)
        XCTAssertEqual(f.velocity.heading, 0); XCTAssertEqual(f.velocity.pitch, 0)
    }

    func testZoomClampsAndEases() {
        var c = LookControls()
        c.scroll(deltaY: 100)
        XCTAssertEqual(c.targetFov, 38 * exp(100 * 0.0015), accuracy: 1e-12)
        XCTAssertEqual(c.fov, 38) // eased, not jumped
        c.update(dt: 1.0 / 60)
        XCTAssertEqual(c.fov, 38 + (c.targetFov - 38) * (1 - exp(-7.0 / 60)), accuracy: 1e-12)
        for _ in 0..<180 { c.update(dt: 1.0 / 60) }
        XCTAssertEqual(c.fov, c.targetFov, accuracy: 1e-6 * c.targetFov)

        c.scroll(deltaY: 1e5); XCTAssertEqual(c.targetFov, 55)
        c.scroll(deltaY: -1e5); XCTAssertEqual(c.targetFov, 9)

        var m = LookControls()
        m.magnify(0.02) // fingers apart: zoom in
        XCTAssertEqual(m.targetFov, 38 / 1.02, accuracy: 1e-12)
        m.magnify(-0.2)
        XCTAssertEqual(m.targetFov, 38 / 1.02 / 0.8, accuracy: 1e-12)
        m.magnify(-0.99); XCTAssertEqual(m.targetFov, 55)
        for _ in 0..<200 { m.magnify(0.1) }; XCTAssertEqual(m.targetFov, 9)
        for _ in 0..<300 { m.update(dt: 1.0 / 60) }
        XCTAssertEqual(m.fov, 9, accuracy: 1e-6)
    }

    // MARK: drift

    /// The real controls.js in node: drift on from the defaults with driftT = 0, 1/60 s steps.
    func testDriftMatchesJavaScript() {
        var c = LookControls(driftPhase: 0)
        c.drift = true
        let refs: [(t: Int, h: Double, p: Double, fov: Double, target: Double)] = [
            (30, 178.56724181549595, -4.295477603043847, 32.78927088581006, 32.747029709644146),
            (300, 180.35362222244697, -3.905707433313311, 19.127996898240877, 19.136247506318227),
            (1800, 187.47722334454565, -7.219453973409, 30.34600162722547, 30.33472029385321),
            (3600, 178.18927742593036, -7.677700981444459, 24.043828002845665, 24.006070548219785),
        ]
        var steps = 0
        for r in refs {
            while steps < r.t * 60 { c.update(dt: 1.0 / 60); steps += 1 }
            XCTAssertEqual(c.heading, r.h, accuracy: 1e-6, "heading at \(r.t) s")
            XCTAssertEqual(c.pitch, r.p, accuracy: 1e-6, "pitch at \(r.t) s")
            XCTAssertEqual(c.fov, r.fov, accuracy: 1e-6, "fov at \(r.t) s")
            XCTAssertEqual(c.targetFov, r.target, accuracy: 1e-6, "targetFov at \(r.t) s")
        }
    }

    func testDriftStaysInBoundsAndUnderSpeedCapsForAnHour() {
        for phase in [0.0, 137.5, 512.25, 999.9] {
            var c = LookControls(driftPhase: phase)
            c.drift = true
            let dt = 1.0 / 60
            var hLo = Double.infinity, hHi = -Double.infinity, pLo = Double.infinity, pHi = -Double.infinity
            var fLo = Double.infinity, fHi = -Double.infinity
            var worstPan = 0.0, worstZoom = 0.0
            for i in 0..<(3600 * 60) {
                let h0 = c.heading, p0 = c.pitch, z0 = c.targetFov, fov0 = c.fov
                c.update(dt: dt)
                // pan speed never over fov · panSpeed (deg/s), zoom never over zoomSpeed (per s)
                let pan = max(abs(c.heading - h0), abs(c.pitch - p0)) / dt / (fov0 * D.panSpeed)
                let zoom = abs(log(c.targetFov / z0)) / dt / D.zoomSpeed
                worstPan = max(worstPan, pan); worstZoom = max(worstZoom, zoom)
                if i > 60 * 60 { // after the first minute: the view has closed on its wandering target
                    hLo = min(hLo, c.heading); hHi = max(hHi, c.heading)
                    pLo = min(pLo, c.pitch); pHi = max(pHi, c.pitch)
                    fLo = min(fLo, c.fov); fHi = max(fHi, c.fov)
                }
            }
            // the target's own envelope, centre ± amplitude, with a little slack for the lag
            XCTAssertGreaterThanOrEqual(hLo, D.heading.0 - D.heading.1 - 1, "phase \(phase)")
            XCTAssertLessThanOrEqual(hHi, D.heading.0 + D.heading.1 + 1, "phase \(phase)")
            XCTAssertGreaterThanOrEqual(pLo, D.pitch.0 - D.pitch.1 - 0.5, "phase \(phase)")
            XCTAssertLessThanOrEqual(pHi, D.pitch.0 + D.pitch.1 + 0.5, "phase \(phase)")
            XCTAssertGreaterThanOrEqual(fLo, D.fov.0 * 0.97, "phase \(phase)")
            XCTAssertLessThanOrEqual(fHi, D.fov.1 * 1.03, "phase \(phase)")
            // and well inside the hard limits
            XCTAssertGreaterThan(hLo, C.headingMin); XCTAssertLessThan(hHi, C.headingMax)
            XCTAssertGreaterThan(pLo, C.pitchMin); XCTAssertLessThan(pHi, C.pitchMax)
            // speed caps. The pan cap (fov · panSpeed) is applied before the 3.5 s low-pass, as in
            // controls.js, so while zooming in at the full 1.2 %/s the speed carries the slightly
            // larger cap of a few seconds before: at most a factor exp(zoomSpeed · inertia) ≈ 1.043.
            XCTAssertGreaterThan(worstPan, 0.9, "phase \(phase)") // (the cap is reached)
            XCTAssertLessThanOrEqual(worstPan, exp(D.zoomSpeed * D.inertia) * 1.002, "phase \(phase)")
            XCTAssertLessThanOrEqual(worstZoom, 1 + 1e-9, "phase \(phase)")
            // and it does actually wander
            XCTAssertGreaterThan(hHi - hLo, 40)
            XCTAssertGreaterThan(fHi / fLo, 1.8)
        }
    }

    func testDriftYieldsToTheHand() {
        var c = LookControls(driftPhase: 40)
        c.drift = true
        let dt = 1.0 / 60
        for _ in 0..<(60 * 60) { c.update(dt: dt) }
        c.beginDrag(now: 100)
        c.drag(dx: 5, dy: 0, viewHeight: 800, now: 100.016)
        // while held, drift does nothing, however long
        var h = c.heading, p = c.pitch
        for _ in 0..<120 { c.update(dt: dt) }
        XCTAssertEqual(c.heading, h); XCTAssertEqual(c.pitch, p)
        c.endDrag(now: 102) // rested: no fling
        h = c.heading; p = c.pitch
        // still for `hold` seconds after letting go…
        for _ in 0..<Int((D.hold - 0.1) / dt) { c.update(dt: dt) }
        XCTAssertEqual(c.heading, h); XCTAssertEqual(c.pitch, p)
        // …then it picks up again from where the view was left, gently
        for _ in 0..<12 { c.update(dt: dt) }
        XCTAssertNotEqual(c.heading, h)
        XCTAssertLessThan(abs(c.heading - h), 1e-3)
        for _ in 0..<(60 * 30) { c.update(dt: dt) }
        XCTAssertGreaterThan(abs(c.heading - h) + abs(c.pitch - p), 0.05)

        // a zoom yields too: the target fov is left alone for `hold` seconds
        c.scroll(deltaY: -50)
        let z = c.targetFov
        for _ in 0..<Int((D.hold - 0.1) / dt) { c.update(dt: dt) }
        XCTAssertEqual(c.targetFov, z)
        for _ in 0..<60 { c.update(dt: dt) }
        XCTAssertNotEqual(c.targetFov, z)
        // and so does a pinch
        c.magnify(0.05)
        let y = c.targetFov
        for _ in 0..<Int((D.hold - 0.1) / dt) { c.update(dt: dt) }
        XCTAssertEqual(c.targetFov, y)
    }

    func testDriftIsDeterministicForAPhase() {
        func run(_ phase: Double) -> LookControls {
            var c = LookControls(driftPhase: phase)
            c.drift = true
            for _ in 0..<(600 * 60) { c.update(dt: 1.0 / 60) }
            return c
        }
        let a = run(321), b = run(321), d = run(322)
        XCTAssertEqual(a.heading, b.heading); XCTAssertEqual(a.pitch, b.pitch)
        XCTAssertEqual(a.fov, b.fov); XCTAssertEqual(a.targetFov, b.targetFov)
        XCTAssertNotEqual(a.heading, d.heading)
    }

    func testDriftOffDoesNothing() {
        var c = LookControls()
        for _ in 0..<600 { c.update(dt: 1.0 / 60) }
        XCTAssertEqual(c.heading, 168); XCTAssertEqual(c.pitch, -4.5); XCTAssertEqual(c.fov, 38)
    }

    // MARK: sway

    func testSwayMatchesJavaScript() {
        // sway(t, CONFIG.camera.sway) from the real controls.js in node
        let refs: [(Double, Double, Double, Double, Double, Double)] = [
            (0, 0.013489814595840704, 0.004770374693280969, 0.01510616391635529, 0.02576870748950764, 0.022732435670642044),
            (1, 0.018115580562287965, 0.0075106814366745645, 0.014725517042548153, 0.028414130896704314, 0.021452945740870224),
            (12.5, 0.02115457249953615, -0.005963136446032318, 0.0007755557217770166, 0.0387145543451962, -0.0057823453100505455),
            (100, 0.023339427202641774, 0.011689992407535538, -0.006205811721685518, -0.010870425056437698, 0.010504175920666024),
            (1234.5, 0.03298037215193705, 0.00980186743498328, -0.01005245419212941, -0.0384591866796615, -0.010537000240283588),
        ]
        XCTAssertEqual(C.sway, 0.035)
        for (t, x, y, z, h, p) in refs {
            let s = sway(time: t, amount: C.sway)
            XCTAssertEqual(s.x, x, accuracy: 1e-14, "x at \(t)")
            XCTAssertEqual(s.y, y, accuracy: 1e-14, "y at \(t)")
            XCTAssertEqual(s.z, z, accuracy: 1e-14, "z at \(t)")
            XCTAssertEqual(s.h, h, accuracy: 1e-14, "h at \(t)")
            XCTAssertEqual(s.p, p, accuracy: 1e-14, "p at \(t)")
        }
        // amount scales the position only
        let a = sway(time: 7, amount: 0), b = sway(time: 7, amount: 1)
        XCTAssertEqual(a.x, 0); XCTAssertEqual(a.y, 0); XCTAssertEqual(a.z, 0)
        XCTAssertEqual(a.h, b.h); XCTAssertEqual(a.p, b.p)
    }
}
