// Look-around controls (src/controls.js) as pure logic: drag with inertia, wheel / pinch
// zoom of the field of view, the unattended drift, and the idle sway of the eye.
// No views and no events: the app feeds it input. Times are in seconds, angles in degrees,
// distances in points.
import Foundation

private let C = CONFIG.camera.self
private let D = CONFIG.camera.drift.self
@inline(__always) private func clamp(_ x: Double, _ a: Double, _ b: Double) -> Double { min(b, max(a, x)) }

public struct LookControls {
    public var heading, pitch, fov, targetFov: Double
    /// drift mode (D): the view wanders slowly on its own
    public var drift: Bool = false
    public private(set) var dragging: Bool = false

    // deg/s angular velocity (inertia)
    var vh: Double = 0, vp: Double = 0
    var lastT: Double = 0                  // s, time of the last drag sample
    // drift state (see driftStep)
    var driftT: Double, driftHold: Double = 0
    var dvh: Double = 0, dvp: Double = 0, dvz: Double = 0

    /// `driftPhase` replaces JS's Math.random()·1000: where on its wandering path the drift starts.
    public init(heading: Double = CONFIG.camera.heading, pitch: Double = CONFIG.camera.pitch,
                fov: Double = CONFIG.camera.fov, driftPhase: Double = 0) {
        self.heading = heading; self.pitch = pitch; self.fov = fov; self.targetFov = fov
        self.driftT = driftPhase
    }

    /// The fling velocity (deg/s) the view keeps after a drag.
    public var velocity: (heading: Double, pitch: Double) { (vh, vp) }

    /// pointerdown
    public mutating func beginDrag(now: Double) {
        dragging = true; vh = 0; vp = 0; lastT = now
        yieldDrift()
    }

    /// pointermove while dragging. dx right, dy down (as the browser's clientY), in points.
    public mutating func drag(dx: Double, dy: Double, viewHeight: Double, now: Double) {
        guard dragging else { return }
        let k = fov / max(1, viewHeight)   // deg per point
        let dh = -dx * k, dp = dy * k      // grab-the-world feel
        heading += dh; pitch += dp
        let dt = max(0.001, now - lastT)   // JS: max(1 ms, …)
        lastT = now
        // low-passed velocity for the release fling
        vh = vh * 0.6 + (dh / dt) * 0.4
        vp = vp * 0.6 + (dp / dt) * 0.4
        clampAngles()
    }

    /// pointerup: keeps the fling unless the pointer rested more than 80 ms before letting go.
    public mutating func endDrag(now: Double) {
        guard dragging else { return }
        dragging = false
        if now - lastT > 0.080 { vh = 0; vp = 0 }
    }

    /// Wheel in pixels (deltaMode 0).
    public mutating func scroll(deltaY: Double) {
        targetFov = clamp(targetFov * exp(deltaY * 0.0015), C.fovMin, C.fovMax)
        yieldDrift()
    }

    /// Trackpad pinch increment (NSEvent.magnification: +0.02 = fingers apart = zoom in).
    public mutating func magnify(_ magnification: Double) {
        targetFov = clamp(targetFov / max(0.01, 1 + magnification), C.fovMin, C.fovMax)
        yieldDrift()
    }

    mutating func clampAngles() {
        heading = clamp(heading, C.headingMin, C.headingMax)
        pitch = clamp(pitch, C.pitchMin, C.pitchMax)
    }

    // The hand always wins: drift stops dead and picks up again, from wherever the view
    // was left, a few seconds after the last drag or zoom.
    mutating func yieldDrift() { driftHold = D.hold; dvh = 0; dvp = 0; dvz = 0 }

    // Drift chases a target that wanders on slow incommensurate sines, at a capped and
    // low-passed speed, so it never starts, stops or turns abruptly. The pan speed is
    // proportional to the field of view: the same pace on screen at any zoom.
    mutating func driftStep(_ dt: Double) {
        if dragging { driftHold = D.hold; return }
        if driftHold > 0 { driftHold -= dt; return }
        driftT += dt
        let t = driftT, w = 2 * Double.pi
        let th = D.heading.0 + D.heading.1 * (0.82 * sin(w * t / 420) + 0.18 * sin(w * t / 173 + 1.9))
        let tp = D.pitch.0 + D.pitch.1 * (0.75 * sin(w * t / 263 + 0.6) + 0.25 * sin(w * t / 97 + 4.0))
        let tz = 0.5 * log(D.fov.0 * D.fov.1) + 0.5 * log(D.fov.1 / D.fov.0)
            * (0.7 * sin(w * t / 197 + 2.4) + 0.3 * sin(w * t / 89 + 0.3))
        let cap = fov * D.panSpeed, ease = 1 - exp(-dt / D.inertia)
        dvh += (clamp((th - heading) * D.pull, -cap, cap) - dvh) * ease
        dvp += (clamp((tp - pitch) * D.pull, -cap, cap) - dvp) * ease
        dvz += (clamp((tz - log(targetFov)) * D.pull, -D.zoomSpeed, D.zoomSpeed) - dvz) * ease
        heading += dvh * dt; pitch += dvp * dt
        targetFov = clamp(targetFov * exp(dvz * dt), C.fovMin, C.fovMax)
    }

    public mutating func update(dt: Double) {
        if drift { driftStep(dt) }
        if !dragging {
            heading += vh * dt; pitch += vp * dt
            let damp = exp(-dt * 4.0)
            vh *= damp; vp *= damp
            let h0 = heading, p0 = pitch
            clampAngles()
            if h0 != heading { vh = 0 }
            if p0 != pitch { vp = 0 }
        }
        fov += (targetFov - fov) * (1 - exp(-dt * 7))
    }
}

/// Sway: slow, incommensurate drift of a few centimetres (breathing, weight shifts).
/// x, y, z in meters (scaled by `amount`); h, p in degrees.
public struct Sway: Equatable {
    public var x, y, z, h, p: Double
    public init(x: Double, y: Double, z: Double, h: Double, p: Double) { self.x = x; self.y = y; self.z = z; self.h = h; self.p = p }
    public static let none = Sway(x: 0, y: 0, z: 0, h: 0, p: 0)
}

public func sway(time t: Double, amount: Double) -> Sway {
    Sway(
        x: amount * (0.6 * sin(t * 0.21) + 0.4 * sin(t * 0.077 + 1.3)),
        y: amount * 0.35 * sin(t * 0.26 + 0.4),
        z: amount * (0.5 * sin(t * 0.13 + 2.1) + 0.5 * sin(t * 0.051)),
        h: 0.04 * sin(t * 0.09 + 0.7),
        p: 0.025 * sin(t * 0.11 + 2.0)
    )
}
