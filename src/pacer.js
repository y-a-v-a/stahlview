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
//    refresh per frame at full resolution again, and so on down to 30-odd fps. It ends on
//    the first level that holds: a steady 35 fps is far easier on the eye than 50 with
//    every third frame late.
//
// The ladder is only ever descended by what is observed: neither a back-to-back
// benchmark nor EXT_disjoint_timer_query predicts what fits here (the browser's own
// compositing and the GPU's clock scaling take their share, the timer includes the wait
// for the display). The level that held is remembered per window size and display, so
// the next visit starts there. It is tried from the top again after a resize to a
// smaller window, and a note more than a day old is tested once by going one level up.

const MIN_PERIOD = 11;        // ms: never draw faster than ~90 fps
const SLOW_ENOUGH = 25;       // ms: the ladder ends with the first period this long (below that, main.js thins the lights)
const WINDOW = 1200;          // ms of frames per judgement
const MISSED = 0.2;           // share of late frames that counts as not holding…
const MISSED_NOW = 0.35;      // …and the share that needs no second look
const SETTLE = 1500;          // ms after a change of level before judging again (new render targets)
const REMEMBER_DAYS = 7;        // a note older than this is ignored…
const RETRY_DAYS = 1;           // …and one older than this is put to the test: one level up, once
const STORE = 'stahlview.pacer';

const quantile = (a, q) => { const s = [...a].sort((x, y) => x - y); return s[Math.min(s.length - 1, Math.floor(q * s.length))]; };

export class Pacer {
  // enabled: pace and adapt at all (otherwise: every refresh, full resolution).
  // adaptive: step down the ladder when refreshes are missed.
  // A level is { k: refreshes per frame, scale: internal resolution }.
  constructor({ enabled = true, adaptive = true, onLevel = () => {} } = {}) {
    this.enabled = enabled; this.adaptive = adaptive; this.onLevel = onLevel;
    this.P = 1000 / 60;            // ms, display refresh period (estimate)
    this.lastTick = 0; this.lastRender = 0; this.idle = true;
    this.all = []; this.pure = []; this.estAt = 0;
    this.iv = []; this.winStart = 0; this.holdUntil = 0; this.strikes = 0;
    this.stats = { missed: 0, fps: 0 };
    this.key = ''; this.saveAt = Infinity;
    this.probeAt = Infinity; this.probeAny = false; this.probes = 0; // see judge()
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
  }
  // No judging for a while (never shortens a hold already asked for).
  hold(now, ms) { this.holdUntil = Math.max(this.holdUntil, now + ms); this.iv.length = 0; this.winStart = this.holdUntil; this.strikes = 0; }

  setEnabled(on) {
    this.enabled = on;
    if (!on) this.go(0, performance.now()); else if (this.key) this.recall(this.key);
    this.hold(performance.now(), SETTLE);
  }

  // Start from the level that held last time for this window (`key` names its size and
  // density). Returns whether there was such a note.
  recall(key) {
    this.key = key;
    if (!this.enabled || !this.adaptive) return false;
    let note = null;
    try { note = JSON.parse(localStorage.getItem(STORE) || '{}')[key]; } catch { /* no storage */ }
    // (a note taken on another display rate says nothing about this one)
    if (!note || Date.now() - note.at > REMEMBER_DAYS * 864e5 || Math.abs(note.P - this.P) / this.P > 0.1) return false;
    const i = this.levels.findIndex((l) => l.k === note.k && l.scale === note.scale);
    if (i > 0) {
      this.go(i, performance.now());
      if (Date.now() - note.at > RETRY_DAYS * 864e5) { this.probeAt = performance.now() + 20000; this.probeAny = true; }
    }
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
    if (smaller && this.enabled) { this.go(0, performance.now()); this.saveAt = performance.now() + 8000; } else this.recall(key);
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
    if (!this.enabled || !this.adaptive) return;
    if (now >= this.probeAt && missed <= MISSED) {
      // A second opinion, one level up (it comes back down if that does not hold): for a
      // note that is getting old, and — only for the resolution, never for the rate, where
      // failing shows — a while after stepping down, since one bad moment can cost a level.
      this.probeAt = Infinity;
      if (this.level > 0 && (this.probeAny || this.levels[this.level - 1].k === this.current.k)) {
        this.probeAny = false; this.probes++;
        this.go(this.level - 1, now); this.saveAt = now + 8000;
        return;
      }
    }
    if (missed > MISSED) this.strikes++; else this.strikes = 0;
    if ((missed > MISSED_NOW || this.strikes >= 2) && this.level < this.levels.length - 1) {
      this.go(this.level + 1, now);
      this.saveAt = now + 8000; // note it once it has held for a while
      if (this.current.scale < 1 && this.probes < 2) this.probeAt = now + 25000;
    }
  }
}
