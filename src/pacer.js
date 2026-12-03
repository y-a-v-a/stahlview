// Frame pacing: an even rhythm matters more than a high one.
//
// A frame that sometimes makes the next display refresh and sometimes misses it is
// shown for uneven lengths of time, and everything that moves — the cars above all —
// visibly goes fast-slow-fast-slow, however exact its position is at each frame. So:
//
//  · the display's refresh period is measured from requestAnimationFrame itself (best
//    from the ticks on which nothing is drawn: while loading, and the ticks skipped below);
//  · frames are drawn on every k-th refresh, never faster than MIN_PERIOD (a 120 or
//    144 Hz display is driven at a steady 60 or 72 fps);
//  · the share of frames that miss their refresh is watched, and while it is too high
//    the renderer steps down a ladder: first a little resolution (85 %), then one more
//    refresh per frame at full resolution again, and so on down to 30-odd fps. It rests
//    on the first level that holds: a steady 35 fps is far easier on the eye than 50
//    with every third frame late;
//  · what holds changes — the same machine that makes every refresh when idle can miss
//    half of them when busy — so after a while of clean running one level up is
//    tried again. If that fails it comes straight back down, and the wait before the
//    next try doubles (30 s, 1 min, 2 min … 10 min), so a machine that really cannot do
//    better is left in peace;
//  · if not even the bottom of the ladder holds, the lateness is not of the renderer's
//    making (every core busy elsewhere starves the browser itself, and then no rate is
//    even — measured: stepping further down only lost frames). Giving up rate or
//    resolution for nothing is the worst of both, so it goes back to the top and stops
//    adapting for a while.
//
// All of this goes by what is observed. Nothing else predicts what fits: not a
// back-to-back benchmark (the browser's compositing and the GPU's clock scaling take
// their share), not EXT_disjoint_timer_query (it includes the wait for the display),
// not a GL fence (at a relaxed pace the GPU clocks down and finishes later than it could).
// The level in use is remembered per window size, so the next visit starts there.

import { CONFIG } from './config.js';
const MIN_PERIOD = 11;        // ms: never draw faster than ~90 fps
const SLOW_ENOUGH = 25;       // ms: the ladder ends with the first period this long (below that, main.js thins the lights)
const WINDOW = 1200;          // ms of frames per judgement
const MISSED = 0.2;           // share of late frames that counts as not holding…
const MISSED_NOW = 0.35;      // …and the share that needs no second look
const CLEAN = 0.05;           // share of late frames below which a level counts as running clean
const SETTLE = 1500;          // ms after a change of level before judging again (new render targets)
const CLIMB_AFTER = 30000;    // ms of clean running before one level up is tried; doubles after each failed try…
const CLIMB_MAX = 600000;     // …up to this
const REMEMBER_DAYS = 7;
const STORE = `${CONFIG.scene.log}.pacer`; // per piece: they do not cost the same

const quantile = (a, q) => { const s = [...a].sort((x, y) => x - y); return s[Math.min(s.length - 1, Math.floor(q * s.length))]; };

export class Pacer {
  // enabled: pace and adapt at all (otherwise: every refresh, full resolution).
  // adaptive: move along the ladder by the refreshes that are missed.
  // A level is { k: refreshes per frame, scale: internal resolution }.
  constructor({ enabled = true, adaptive = true, onLevel = () => {} } = {}) {
    this.enabled = enabled; this.adaptive = adaptive; this.onLevel = onLevel;
    this.P = 1000 / 60;            // ms, display refresh period (estimate)
    this.lastTick = 0; this.lastRender = 0; this.idle = true;
    this.all = []; this.pure = []; this.estAt = 0;
    this.iv = []; this.winStart = 0; this.holdUntil = 0; this.strikes = 0;
    this.cleanSince = 0; this.lateSum = 0; this.windows = 0; this.climbWait = CLIMB_AFTER; this.climbedAt = -Infinity;
    this.stats = { missed: 0, fps: 0 };
    this.key = ''; this.saveAt = Infinity; this.pauseUntil = 0; this.futile = 0;
    this.level = 0; this.levels = [];
    this.rebuild();
  }

  get current() { return this.levels[this.level]; }

  // The ladder for the current refresh period, best first.
  rebuild() {
    const k0 = Math.max(1, Math.ceil(MIN_PERIOD / this.P - 0.05));
    const levels = [];
    for (let k = k0; k === k0 || (k - 1) * this.P < SLOW_ENOUGH; k++) {
      levels.push({ k, scale: 1 }, { k, scale: 0.85 });
    }
    this.levels = levels;
    const was = this.level;
    this.level = 0;
    if (was !== 0) this.onLevel(this.current);
    this.hold(performance.now(), 800);
    if (this.key) this.recall(this.key); // the note may be for this display rate
  }

  go(level, now) {
    level = Math.min(this.levels.length - 1, Math.max(0, level));
    if (level === this.level) return;
    this.level = level;
    this.onLevel(this.current);
    this.hold(now, SETTLE);
    this.saveAt = now + 8000; // note it once it has held for a while
  }
  // No judging for a while (never shortens a hold already asked for).
  hold(now, ms) {
    this.holdUntil = Math.max(this.holdUntil, now + ms);
    this.iv.length = 0; this.winStart = this.holdUntil; this.strikes = 0; this.cleanSince = 0;
  }

  setEnabled(on) {
    this.enabled = on;
    if (!on) { this.go(0, performance.now()); this.saveAt = Infinity; } else if (this.key) this.recall(this.key);
    this.hold(performance.now(), SETTLE);
  }

  // Start from the level in use last time for this window (`key` names its size and
  // density). Returns whether there was such a note.
  recall(key) {
    this.key = key;
    if (!this.enabled || !this.adaptive) return false;
    let note = null;
    try { note = JSON.parse(localStorage.getItem(STORE) || '{}')[key]; } catch { /* no storage */ }
    // (a note taken on another display rate says nothing about this one)
    if (!note || Date.now() - note.at > REMEMBER_DAYS * 864e5 || Math.abs(note.P - this.P) / this.P > 0.1) return false;
    const i = this.levels.findIndex((l) => l.k === note.k && l.scale === note.scale);
    if (i > 0) { this.go(i, performance.now()); this.saveAt = Infinity; }
    return i >= 0;
  }
  remember() {
    this.saveAt = Infinity;
    if (!this.key) return;
    try {
      const notes = JSON.parse(localStorage.getItem(STORE) || '{}');
      notes[this.key] = { ...this.current, P: +this.P.toFixed(2), at: Date.now() };
      localStorage.setItem(STORE, JSON.stringify(notes));
    } catch { /* no storage */ }
  }
  // The window changed: if it got smaller, more may fit now.
  resized(key, smaller) {
    this.key = key;
    if (smaller && this.enabled) this.go(0, performance.now()); else this.recall(key);
    this.hold(performance.now(), SETTLE);
  }

  // Call on every animation frame. `active`: there is something to draw.
  // Returns whether to draw on this one.
  tick(now, active = true) {
    const iv = now - this.lastTick;
    this.lastTick = now;
    if (iv > 0 && iv < 100) {
      this.all.push(iv);
      if (this.idle) this.pure.push(iv); // nothing was drawn since the last tick: a clean refresh interval
    }
    if (now - this.estAt > 1000) this.estimate(now);
    if (!active) { this.idle = true; return false; }
    const k = this.enabled ? this.current.k : 1;
    if (now - this.lastRender < (k - 0.5) * this.P) { this.idle = true; return false; }
    if (this.lastRender && now - this.lastRender < 250) this.iv.push(now - this.lastRender);
    this.lastRender = now; this.idle = false;
    this.judge(now, k);
    return true;
  }

  estimate(now) {
    this.estAt = now;
    let P = this.P;
    if (this.pure.length >= 20) P = quantile(this.pure, 0.5);
    else if (this.all.length >= 30) {
      // drawing on every refresh there are no clean intervals, and a busy GPU only ever
      // stretches them: take the cluster of the shortest ones, and only let the estimate come down
      const base = quantile(this.all, 0.1);
      P = Math.min(P, quantile(this.all.filter((x) => x < base * 1.4), 0.5));
    }
    this.all.length = 0; this.pure.length = 0;
    P = Math.min(40, Math.max(4, P));
    if (Math.abs(P - this.P) / this.P > 0.12) { this.P = P; this.rebuild(); } else this.P += (P - this.P) * 0.3;
  }

  // The tab was hidden: forget the running measurements.
  reset(now = performance.now()) {
    this.lastTick = now; this.lastRender = 0; this.idle = true;
    this.all.length = 0; this.pure.length = 0;
    this.hold(now, 800);
  }

  judge(now, k) {
    if (now < this.holdUntil) { this.iv.length = 0; return; }
    if (now >= this.saveAt) this.remember();
    if (now - this.winStart < WINDOW || this.iv.length < 12) return;
    const missed = this.iv.filter((x) => x > (k + 0.5) * this.P).length / this.iv.length;
    this.stats.missed = missed;
    this.stats.fps = 1000 * this.iv.length / this.iv.reduce((s, x) => s + x, 0);
    this.iv.length = 0; this.winStart = now;
    if (!this.enabled || !this.adaptive || now < this.pauseUntil) return;

    // the bottom of the ladder and still not holding: this is not ours to fix
    this.futile = this.level === this.levels.length - 1 && missed > MISSED ? this.futile + 1 : 0;
    if (this.futile >= 4) {
      this.futile = 0;
      this.pauseUntil = now + 2 * this.climbWait;
      this.climbWait = Math.min(this.climbWait * 2, CLIMB_MAX);
      this.go(0, now); this.saveAt = Infinity;
      return;
    }
    if (missed > MISSED) this.strikes++; else this.strikes = 0;
    if ((missed > MISSED_NOW || this.strikes >= 2) && this.level < this.levels.length - 1) {
      // straight back down after a climb: wait twice as long before the next one
      if (now - this.climbedAt < 20000) this.climbWait = Math.min(this.climbWait * 2, CLIMB_MAX);
      this.go(this.level + 1, now);
      return;
    }
    // a level reached by climbing has held for a good while: the next climb need not wait long
    if (missed <= MISSED && now - this.climbedAt > 60000 && now - this.climbedAt < 60000 + 2 * WINDOW) this.climbWait = CLIMB_AFTER;
    // running clean below the top (few late frames over the whole wait, no bad stretch
    // in it): try one level up
    if (missed > MISSED / 2) { this.cleanSince = 0; return; }
    if (!this.cleanSince) { this.cleanSince = now; this.lateSum = 0; this.windows = 0; }
    this.lateSum += missed; this.windows++;
    if (this.level > 0 && now - this.cleanSince >= this.climbWait) {
      if (this.lateSum / this.windows <= CLEAN) { this.climbedAt = now; this.go(this.level - 1, now); }
      else this.cleanSince = 0;
    }
  }
}
