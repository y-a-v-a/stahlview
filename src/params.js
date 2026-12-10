// URL parameters → a frozen settings object. All optional.
import { CONFIG } from './config.js';
const q = new URLSearchParams(location.search);
const num = (k, d) => (q.has(k) && q.get(k) !== '' && Number.isFinite(+q.get(k)) ? +q.get(k) : d);
const bool = (k, d) => (q.has(k) ? !['0', 'false', 'no', 'off'].includes(q.get(k)) : d);

export const PARAMS = Object.freeze({
  data: (q.get('data') || CONFIG.scene.data).replace(/\/+$/, ''),
  t: q.has('t') ? Math.min(1, Math.max(0, num('t', 0))) : null,
  paused: bool('paused', false),
  speed: num('speed', null),       // sunset speed, 1 = the 90 s default; "real" = the true pace
  speedReal: q.get('speed') === 'real',
  drift: bool('drift', false),     // slow automatic pan and zoom
  heading: num('heading', null),
  pitch: num('pitch', null),
  fov: num('fov', null),
  ui: bool('ui', true),
  house: bool('house', true),
  quality: q.has('quality') ? Math.min(1, Math.max(0.02, num('quality', 1))) : null,
  auto: bool('auto', true),       // step down in rate / detail when refreshes are missed, and thin the lights on slow frames
  pace: bool('pace', true),       // even frame pacing (pacer.js); 0 = draw on every display refresh at full detail
  msaa: num('msaa', 4),
  split: q.has('split') ? bool('split', true) : null, // draw the light sprites in a second, un-multisampled pass
  dpr: num('dpr', null),
  lights: bool('lights', true),
  buildings: bool('buildings', true),
  traffic: bool('traffic', true),
  aircraft: bool('aircraft', true),
  helicopters: bool('helicopters', true),
  police: bool('police', true),
  reflections: bool('reflections', true), // the lamps' light on the pavement and the walls
  bloom: bool('bloom', true),
  grain: bool('grain', true),
  time: num('time', null),         // fixed animation clock (s) for reproducible screenshots
  sway: bool('sway', true),
  debug: bool('debug', false),
});
