// The nearly-absent interface: title, clock, hairline scrubber, loading line,
// cursor hiding and keyboard shortcuts.
const $ = (id) => document.getElementById(id);

export class UI {
  constructor({ enabled, onScrub, onKey }) {
    this.enabled = enabled;
    if (!enabled) document.body.classList.add('noui');
    this.clock = $('clock'); this.scrub = $('scrub'); this.title = $('title'); this.loading = $('loading');
    this.fill = this.scrub.querySelector('.fill'); this.knob = this.scrub.querySelector('.knob');
    this.lastActivity = performance.now();
    this.scrubbing = false;
    const toT = (e) => {
      const r = this.scrub.getBoundingClientRect();
      return Math.min(1, Math.max(0, (e.clientX - r.left) / r.width));
    };
    this.scrub.addEventListener('pointerdown', (e) => {
      e.stopPropagation(); this.scrubbing = true; this.scrub.setPointerCapture(e.pointerId); onScrub(toT(e), true);
    });
    this.scrub.addEventListener('pointermove', (e) => { if (this.scrubbing) onScrub(toT(e), true); });
    this.scrub.addEventListener('pointerup', () => { this.scrubbing = false; onScrub(null, false); });
    window.addEventListener('pointermove', () => this.activity());
    window.addEventListener('keydown', (e) => {
      if (e.metaKey || e.ctrlKey || e.altKey) return;
      const k = e.key.toLowerCase();
      if (k === ' ') e.preventDefault();
      if (k === 'f') {
        if (!document.fullscreenElement) document.documentElement.requestFullscreen?.().catch(() => {});
        else document.exitFullscreen?.();
      }
      onKey(k);
      this.activity();
    });
  }
  activity() {
    this.lastActivity = performance.now();
    document.body.classList.remove('idle');
  }
  setProgress(p) { this.loading.firstElementChild.style.width = `${Math.round(p * 100)}%`; }
  loaded() { this.loading.style.opacity = 0; }
  message(text) { const m = $('msg'); m.textContent = text; m.style.opacity = 1; }
  showTitle(on) { this.title.style.opacity = on ? 1 : 0; }
  update(t, clockText, sinceStart) {
    if (!this.enabled) return;
    const idle = performance.now() - this.lastActivity > 2600;
    document.body.classList.toggle('idle', idle && !this.scrubbing);
    // title: in at 1.5 s, out at 9 s
    this.showTitle(sinceStart > 1.5 && sinceStart < 9);
    if (this.clock.textContent !== clockText) this.clock.textContent = clockText;
    this.clock.style.opacity = sinceStart > 3 ? (idle ? 0.55 : 1) : 0;
    this.scrub.style.opacity = !idle || this.scrubbing ? 1 : 0;
    const pct = `${(t * 100).toFixed(2)}%`;
    this.fill.style.width = pct; this.knob.style.left = pct;
  }
}
