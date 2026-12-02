// The eye never leaves the living room, so everything in the city can be binned once
// by where it lies as seen from there — bearing × distance band — and each bin drawn
// as its own object. three.js then frustum-culls the bins: the vertex shaders (which
// do all the animation) only run for the part of the basin that is in view.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { U } from './glsl.js';

const SECTOR_DEG = 10;
const BANDS = [2500, 7000, 16000]; // m: band edges; depression angle ≈ eye height / distance

export function sectorKey(e, n) {
  const de = e - CONFIG.camera.position[0], dn = n - CONFIG.camera.position[1];
  const d = Math.hypot(de, dn);
  let band = 0;
  while (band < BANDS.length && d >= BANDS[band]) band++;
  const az = Math.floor((((Math.atan2(de, dn) * 180) / Math.PI + 360) % 360) / SECTOR_DEG);
  return band * 64 + az;
}

// Bounding sphere of scene positions (x = e, y, z = −n) as the shaders draw them: after
// the earth-curvature drop, with room for the sprite radius, the dab lift and the sway.
export function curvedBoundingSphere(pos) {
  const cx = CONFIG.camera.position[0], cz = -CONFIG.camera.position[1];
  const curv = U.uCurv.value;
  const box = new THREE.Box3();
  const p = new THREE.Vector3();
  let far = 0;
  for (let i = 0; i < pos.length; i += 3) {
    const dx = pos[i] - cx, dz = pos[i + 2] - cz;
    const d2 = dx * dx + dz * dz;
    if (d2 > far) far = d2;
    box.expandByPoint(p.set(pos[i], pos[i + 1] - d2 * curv, pos[i + 2]));
  }
  const s = box.getBoundingSphere(new THREE.Sphere());
  s.radius += 40 + 0.04 * Math.sqrt(far); // 0.04 rad ≈ a 64 px sprite at the narrowest zoom
  return s;
}
