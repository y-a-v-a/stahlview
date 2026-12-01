// URL parameters → a frozen settings object. All optional.
const q = new URLSearchParams(location.search);
const num = (k, d) => (q.has(k) && q.get(k) !== '' && Number.isFinite(+q.get(k)) ? +q.get(k) : d);
const bool = (k, d) => (q.has(k) ? !['0', 'false', 'no', 'off'].includes(q.get(k)) : d);

export const PARAMS = Object.freeze({
  data: (q.get('data') || 'data').replace(/\/+$/, ''),
  t: q.has('t') ? Math.min(1, Math.max(0, num('t', 0))) : null,
  paused: bool('paused', false),
  heading: num('heading', null),
  pitch: num('pitch', null),
  fov: num('fov', null),
  ui: bool('ui', true),
  house: bool('house', true),
  quality: q.has('quality') ? Math.min(1, Math.max(0.02, num('quality', 1))) : null,
  auto: bool('auto', true),       // automatic quality reduction on slow frames
  msaa: num('msaa', 4),
  dpr: num('dpr', null),
  lights: bool('lights', true),
  buildings: bool('buildings', true),
  traffic: bool('traffic', true),
  aircraft: bool('aircraft', true),
  bloom: bool('bloom', true),
  grain: bool('grain', true),
  time: num('time', null),         // fixed animation clock (s) for reproducible screenshots
  sway: bool('sway', true),
  debug: bool('debug', false),
});
