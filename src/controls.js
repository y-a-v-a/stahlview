// Look-around controls: drag with inertia, wheel / pinch zoom of the FOV,
// and an almost imperceptible idle sway of the eye.
import { CONFIG } from './config.js';

const C = CONFIG.camera;
const D = CONFIG.camera.drift;
const clamp = (x, a, b) => Math.min(b, Math.max(a, x));

export class LookControls {
  constructor(el, { heading = C.heading, pitch = C.pitch, fov = C.fov } = {}) {
    this.el = el;
    this.heading = heading; this.pitch = pitch; this.fov = fov;
    this.targetFov = fov;
    this.vh = 0; this.vp = 0;          // deg/s angular velocity (inertia)
    this.dragging = false;
    this.pointers = new Map();
    this.pinchDist = 0;
    this.lastMove = 0;
    this.onActivity = () => {};
    // drift: an unattended slow pan and zoom over the city (see driftStep)
    this.drift = false;
    this.driftT = Math.random() * 1000; this.driftHold = 0;
    this.dvh = 0; this.dvp = 0; this.dvz = 0;
    el.addEventListener('pointerdown', (e) => this.down(e));
    window.addEventListener('pointermove', (e) => this.move(e));
    window.addEventListener('pointerup', (e) => this.up(e));
    window.addEventListener('pointercancel', (e) => this.up(e));
    el.addEventListener('wheel', (e) => {
      e.preventDefault();
      const k = e.deltaMode === 1 ? 0.05 : 0.0015;
      this.targetFov = clamp(this.targetFov * Math.exp(e.deltaY * k), C.fovMin, C.fovMax);
      this.yieldDrift();
      this.onActivity();
    }, { passive: false });
    el.style.touchAction = 'none';
  }
  degPerPx() { return this.fov / this.el.clientHeight; }
  down(e) {
    this.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    this.el.setPointerCapture?.(e.pointerId);
    if (this.pointers.size === 2) {
      const [a, b] = [...this.pointers.values()];
      this.pinchDist = Math.hypot(a.x - b.x, a.y - b.y);
    }
    this.dragging = true; this.vh = 0; this.vp = 0; this.lastT = performance.now();
    this.yieldDrift();
    this.onActivity();
  }
  move(e) {
    this.onActivity();
    const p = this.pointers.get(e.pointerId);
    if (!p) return;
    const dx = e.clientX - p.x, dy = e.clientY - p.y;
    p.x = e.clientX; p.y = e.clientY;
    if (this.pointers.size === 2) {
      const [a, b] = [...this.pointers.values()];
      const d = Math.hypot(a.x - b.x, a.y - b.y);
      if (this.pinchDist > 0) this.targetFov = clamp(this.targetFov * this.pinchDist / d, C.fovMin, C.fovMax);
      this.pinchDist = d;
      return;
    }
    const k = this.degPerPx();
    const dh = -dx * k, dp = dy * k;  // grab-the-world feel
    this.heading += dh; this.pitch += dp;
    const now = performance.now(), dt = Math.max(1, now - this.lastT) / 1000;
    this.lastT = now;
    // low-passed velocity for the release fling
    this.vh = this.vh * 0.6 + (dh / dt) * 0.4;
    this.vp = this.vp * 0.6 + (dp / dt) * 0.4;
    this.clampAngles();
  }
  up(e) {
    this.pointers.delete(e.pointerId);
    if (this.pointers.size < 2) this.pinchDist = 0;
    if (this.pointers.size === 0) {
      this.dragging = false;
      if (performance.now() - this.lastT > 80) { this.vh = 0; this.vp = 0; }
    }
  }
  clampAngles() {
    // soft limits: the heading range is a little wider when zoomed in
    if (C.headingWrap) this.heading = ((this.heading % 360) + 360) % 360;
    else this.heading = clamp(this.heading, C.headingMin, C.headingMax);
    this.pitch = clamp(this.pitch, C.pitchMin, C.pitchMax);
  }
  // The hand always wins: drift stops dead and picks up again, from wherever
  // the view was left, a few seconds after the last drag or zoom.
  yieldDrift() { this.driftHold = D.hold; this.dvh = this.dvp = this.dvz = 0; }
  // Drift chases a target that wanders on slow incommensurate sines, at a capped
  // and low-passed speed, so it never starts, stops or turns abruptly. The pan
  // speed is proportional to the field of view: the same pace on screen at any zoom.
  driftStep(dt) {
    if (this.dragging) { this.driftHold = D.hold; return; }
    if (this.driftHold > 0) { this.driftHold -= dt; return; }
    const t = (this.driftT += dt), w = 2 * Math.PI;
    const th = D.heading[0] + D.heading[1] * (0.82 * Math.sin(w * t / 420) + 0.18 * Math.sin(w * t / 173 + 1.9));
    const tp = D.pitch[0] + D.pitch[1] * (0.75 * Math.sin(w * t / 263 + 0.6) + 0.25 * Math.sin(w * t / 97 + 4.0));
    const tz = 0.5 * Math.log(D.fov[0] * D.fov[1]) + 0.5 * Math.log(D.fov[1] / D.fov[0])
      * (0.7 * Math.sin(w * t / 197 + 2.4) + 0.3 * Math.sin(w * t / 89 + 0.3));
    const cap = this.fov * D.panSpeed, ease = 1 - Math.exp(-dt / D.inertia);
    // (a view that turns all the way round goes to its target the short way)
    const dh = C.headingWrap ? ((th - this.heading + 540) % 360 + 360) % 360 - 180 : th - this.heading;
    this.dvh += (clamp(dh * D.pull, -cap, cap) - this.dvh) * ease;
    this.dvp += (clamp((tp - this.pitch) * D.pull, -cap, cap) - this.dvp) * ease;
    this.dvz += (clamp((tz - Math.log(this.targetFov)) * D.pull, -D.zoomSpeed, D.zoomSpeed) - this.dvz) * ease;
    this.heading += this.dvh * dt; this.pitch += this.dvp * dt;
    this.targetFov = clamp(this.targetFov * Math.exp(this.dvz * dt), C.fovMin, C.fovMax);
  }
  update(dt) {
    if (this.drift) this.driftStep(dt);
    if (!this.dragging) {
      this.heading += this.vh * dt; this.pitch += this.vp * dt;
      const damp = Math.exp(-dt * 4.0);
      this.vh *= damp; this.vp *= damp;
      const before = [this.heading, this.pitch];
      this.clampAngles();
      if (before[0] !== this.heading) this.vh = 0;
      if (before[1] !== this.pitch) this.vp = 0;
    }
    this.fov += (this.targetFov - this.fov) * (1 - Math.exp(-dt * 7));
  }
}

// Sway: slow, incommensurate drift of a few centimetres (breathing, weight shifts).
export function sway(t, amount) {
  return {
    x: amount * (0.6 * Math.sin(t * 0.21) + 0.4 * Math.sin(t * 0.077 + 1.3)),
    y: amount * 0.35 * Math.sin(t * 0.26 + 0.4),
    z: amount * (0.5 * Math.sin(t * 0.13 + 2.1) + 0.5 * Math.sin(t * 0.051)),
    h: 0.04 * Math.sin(t * 0.09 + 0.7),     // deg
    p: 0.025 * Math.sin(t * 0.11 + 2.0),
  };
}
