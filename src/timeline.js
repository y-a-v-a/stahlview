// t ∈ [0,1] → sun elevation → sun/moon/planet directions, sky colors, clock.
import * as THREE from 'three';
import { CONFIG } from './config.js';

const D2R = Math.PI / 180;
const TL = CONFIG.timeline;
const sinPhi = Math.sin(TL.latitude * D2R), cosPhi = Math.cos(TL.latitude * D2R);

export function sunElevationAt(t) {
  const k = TL.keys;
  if (!k) return TL.sunStart + (TL.sunEnd - TL.sunStart) * t;
  for (let i = 1; i < k.length; i++) if (t <= k[i][0]) {
    const f = (t - k[i - 1][0]) / (k[i][0] - k[i - 1][0]);
    return k[i - 1][1] + (k[i][1] - k[i - 1][1]) * f;
  }
  return k[k.length - 1][1];
}

// Afternoon hour angle (deg) at which the sun reaches elevation `el`.
export function hourAngleForElevation(el, decl = TL.declination) {
  const d = decl * D2R;
  const c = (Math.sin(el * D2R) - sinPhi * Math.sin(d)) / (cosPhi * Math.cos(d));
  return Math.acos(Math.max(-1, Math.min(1, c))) / D2R;
}

// Horizontal direction (three.js frame: x east, y up, z south) of a body.
export function directionFromHourAngle(H, decl, out = new THREE.Vector3()) {
  const h = H * D2R, d = decl * D2R;
  const sinAlt = sinPhi * Math.sin(d) + cosPhi * Math.cos(d) * Math.cos(h);
  const alt = Math.asin(sinAlt);
  const A = Math.atan2(Math.sin(h), Math.cos(h) * sinPhi - Math.tan(d) * cosPhi); // from south, westward
  const az = A + Math.PI; // from north, clockwise
  const ca = Math.cos(alt);
  return out.set(Math.sin(az) * ca, sinAlt, -Math.cos(az) * ca);
}

export function clockMinutesForElevation(el) {
  return TL.solarNoonMinutes + hourAngleForElevation(el) * 4;
}
export function clockString(el) {
  const m = clockMinutesForElevation(el);
  let hh = Math.floor(m / 60) % 24; const mm = Math.floor(m % 60);
  if (TL.clock24) return `${String(hh).padStart(2, '0')}:${String(mm).padStart(2, '0')}`;
  const ap = hh >= 12 ? 'PM' : 'AM'; hh = hh % 12 || 12;
  return `${hh}:${String(mm).padStart(2, '0')} ${ap}`;
}

// Local sidereal time (hours) on Dec 1 2026 at the eye for a clock time (minutes, local standard time).
export function siderealHours(minutesPST) {
  const utHours = minutesPST / 60 - TL.utcOffset;        // PST = UT − 8
  const jd = 2461375.5 + utHours / 24;                   // JD of 2026-12-01 00:00 UT is 2461375.5
  const gmst = 18.697374558 + 24.06570982441908 * (jd - 2451545.0);
  return (((gmst + TL.longitude / 15) % 24) + 24) % 24;
}

function lerpKeys(keys, el) {
  if (el >= keys[0][0]) return keys[0];
  for (let i = 1; i < keys.length; i++) {
    if (el >= keys[i][0]) {
      const a = keys[i - 1], b = keys[i], f = (el - a[0]) / (b[0] - a[0]);
      return a.map((va, k) => (Array.isArray(va) ? va.map((x, j) => x + (b[k][j] - x) * f) : va + (b[k] - va) * f));
    }
  }
  return keys[keys.length - 1];
}
export function curve(pairs, el) {
  const k = lerpKeys(pairs, el);
  return k[1];
}

// Fill the shared sky uniforms for a sun elevation.
export function applySky(U, el) {
  const k = lerpKeys(CONFIG.sky.keys, el);
  U.uZenith.value.fromArray(k[1]);
  U.uHorizon.value.fromArray(k[2]);
  U.uSunGlow.value.fromArray(k[3]);
  U.uBelt.value.fromArray(k[4]);
  U.uShadow.value.fromArray(k[5]);
  U.uShadowH.value = k[6];
  U.uPollution.value.fromArray(k[7]);
  U.uTeal.value.fromArray(CONFIG.sky.teal);
  const H = hourAngleForElevation(el);
  directionFromHourAngle(H, TL.declination, U.uSunDir.value);
  directionFromHourAngle(H - TL.moon.lag, TL.moon.declination, U.uMoonDir.value);
  U.uSunEl.value = el;
  U.uLightsVis.value = curve(CONFIG.lightsVisibility, el);
  const night = Math.min(1, Math.max(0, (-el - 4) / 10));
  U.uHazeLen.value = CONFIG.atmosphere.hazeLength + (CONFIG.atmosphere.nightHazeLength - CONFIG.atmosphere.hazeLength) * night;
}

export function venusDirection(el, out) {
  return directionFromHourAngle(hourAngleForElevation(el) - TL.venus.lag, TL.venus.declination, out);
}

// Playback state.
export class Timeline {
  constructor(t0 = 0, paused = false, speed = 1) { this.t = t0; this.playing = !paused; this.speed = speed; }
  update(dt) {
    if (this.playing && this.t < 1) this.t = Math.min(1, this.t + dt * this.speed / TL.duration);
  }
  get sunEl() { return sunElevationAt(this.t); }
}
