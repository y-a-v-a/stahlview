// The nearly-absent interface: title, clock, hairline scrubber, loading line,
// cursor hiding, keyboard shortcuts and the controls panel (C).
const $ = (id) => document.getElementById(id);

export class UI {
  constructor({ enabled, onScrub, onKey, onAction }) {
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
    // controls panel: every button names an action (data-act, optional data-val)
    this.menu = $('menu'); this.panel = $('panel'); this.panelOpen = false; this.stateKey = '';
    this.menu.addEventListener('click', () => { this.togglePanel(); this.menu.blur(); });
    this.panel.addEventListener('click', (e) => {
      const b = e.target.closest('button');
      if (!b) return;
      b.blur(); // so that space keeps meaning play / pause
      if (b.dataset.act === 'fullscreen') this.fullscreen();
      else if (b.dataset.act === 'close') this.togglePanel(false);
      else if (b.dataset.act === 'credits') this.toggleCredits(true);
      else onAction(b.dataset.act, b.dataset.val);
    });
    // credits: closed by its button, a click beside the card, Esc or I
    this.credits = $('credits'); this.creditsOpen = false;
    this.credits.addEventListener('click', (e) => {
      if (e.target === this.credits || e.target.closest('button')) this.toggleCredits(false);
    });
    window.addEventListener('keydown', (e) => {
      if (e.metaKey || e.ctrlKey || e.altKey) return;
      const k = e.key.toLowerCase();
      if (this.creditsOpen) {
        // the card is modal: only its own keys; Tab, Enter and space are left to its links and button
        if (k === 'escape' || k === 'i') this.toggleCredits(false);
        return;
      }
      if (k === ' ') e.preventDefault();
      if (k === 'f') this.fullscreen();
      if (k === 'c') this.togglePanel();
      if (k === 'i' && this.enabled) this.toggleCredits(true);
      if (k === 'escape') this.togglePanel(false);
      onKey(k);
      this.activity();
    });
  }
  fullscreen() {
    if (!document.fullscreenElement) document.documentElement.requestFullscreen?.().catch(() => {});
    else document.exitFullscreen?.();
  }
  togglePanel(on = !this.panelOpen) {
    this.panelOpen = on;
    document.body.classList.toggle('panel', on);
  }
  toggleCredits(on = !this.creditsOpen) {
    this.creditsOpen = on;
    document.body.classList.toggle('credits', on);
    if (on) this.credits.querySelector('button').focus({ preventScroll: true }); else document.activeElement?.blur?.();
  }
  // reflect the app's state in the panel: { drift, play, house, buildings, speed (index) }
  setState(s) {
    const key = JSON.stringify(s);
    if (key === this.stateKey) return;
    this.stateKey = key;
    for (const b of this.panel.querySelectorAll('button[data-act]')) {
      const a = b.dataset.act;
      if (a === 'speed') b.classList.toggle('on', +b.dataset.val === s.speed);
      else if (a in s) b.classList.toggle('on', !!s[a]);
      if (a === 'play') b.textContent = s.play ? 'pause' : 'play';
      if (a === 'drift') b.textContent = s.drift ? 'on' : 'off';
    }
  }
  // frames drawn per second; the resolution if reduced; the share of frames shown late
  setFps(fps, scale = 1, late = 0) {
    if (!this.panelOpen) return;
    $('fps').textContent = `${Math.round(fps)} fps${scale < 1 ? ` · ${Math.round(scale * 100)}% res` : ''}${late >= 0.03 ? ` · ${Math.round(late * 100)}% late` : ''}`;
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
    const idle = !this.panelOpen && !this.creditsOpen && performance.now() - this.lastActivity > 2600;
    document.body.classList.toggle('idle', idle && !this.scrubbing);
    // title: in at 1.5 s, out at 9 s
    this.showTitle(sinceStart > 1.5 && sinceStart < 9);
    if (this.clock.textContent !== clockText) this.clock.textContent = clockText;
    this.clock.style.opacity = sinceStart > 3 ? (idle ? 0.55 : 1) : 0;
    this.scrub.style.opacity = !idle || this.scrubbing ? 1 : 0;
    this.menu.style.opacity = sinceStart > 3 && !idle ? 1 : 0;
    const pct = `${(t * 100).toFixed(2)}%`;
    this.fill.style.width = pct; this.knob.style.left = pct;
  }
}
