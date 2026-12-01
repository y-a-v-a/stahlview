// Case Study House Nº 22 — dusk over Los Angeles from the Stahl House.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { PARAMS } from './params.js';
import { U, lightCommonUniforms } from './glsl.js';
import { loadData, Terrain, decodeLights, decodePaths, decodeBuildings } from './data.js';
import { createBuildings, makeRelocator } from './buildings.js';
import { Timeline, applySky, clockString } from './timeline.js';
import { createSky, createStars } from './sky.js';
import { createTerrain, groundUniforms } from './terrain.js';
import { createLights, lightDensity } from './lights.js';
import { createTraffic } from './traffic.js';
import { createAircraft } from './aircraft.js';
import { createHouse } from './house.js';
import { Post } from './post.js';
import { LookControls, sway } from './controls.js';
import { UI } from './ui.js';

const D2R = Math.PI / 180;
const C = CONFIG.camera;

const renderer = new THREE.WebGLRenderer({ antialias: false, alpha: false, powerPreference: 'high-performance', stencil: false });
renderer.autoClear = false;
renderer.setClearColor(0x000000, 1);
document.body.prepend(renderer.domElement);
const canvas = renderer.domElement;
canvas.tabIndex = 0;

const ui = new UI({
  enabled: PARAMS.ui,
  onScrub: (t, active) => {
    if (active) { if (!scrubState.active) scrubState.wasPlaying = timeline.playing; scrubState.active = true; timeline.playing = false; timeline.t = t; }
    else { scrubState.active = false; timeline.playing = scrubState.wasPlaying; }
  },
  onKey: (k) => {
    if (k === ' ') timeline.playing = !timeline.playing;
    if (k === 'r') { timeline.t = 0; timeline.playing = true; }
    if (k === 'h' && house) house.visible = !house.visible;
    if (k === 'b' && buildings) buildings.visible = !buildings.visible;
  },
});
const scrubState = { active: false, wasPlaying: true };
const timeline = new Timeline(PARAMS.t ?? 0, PARAMS.paused);

const world = new THREE.Scene();
const houseScene = new THREE.Scene();
const camera = new THREE.PerspectiveCamera(PARAMS.fov ?? C.fov, 1, C.near, C.far);
camera.rotation.order = 'YXZ';
const houseCam = new THREE.PerspectiveCamera(camera.fov, 1, 0.03, 200);
houseCam.rotation.order = 'YXZ';
const controls = new LookControls(canvas, { heading: PARAMS.heading ?? C.heading, pitch: PARAMS.pitch ?? C.pitch, fov: PARAMS.fov ?? C.fov });
controls.onActivity = () => ui.activity();

let post, house, buildings, lights, traffic, aircraft, stars, sky, meta, quality = 1;
let dpr = 1;
let bufW = 1, bufH = 1;

function resize() {
  dpr = PARAMS.dpr ?? Math.min(window.devicePixelRatio || 1, 2);
  renderer.setPixelRatio(dpr);
  renderer.setSize(window.innerWidth, window.innerHeight, false);
  bufW = Math.floor(window.innerWidth * dpr); bufH = Math.floor(window.innerHeight * dpr);
  camera.aspect = houseCam.aspect = window.innerWidth / window.innerHeight;
  post?.setSize(bufW, bufH);
  U.uRes.value.set(bufW, bufH);
  U.uDpr.value = dpr;
  const lu = lightCommonUniforms();
  lu.uMinSigma.value = CONFIG.lights.minSigmaPx * dpr;
  lu.uShimmer.value = CONFIG.twinkle.shimmerPx;
}
window.addEventListener('resize', resize);

function pickQuality() {
  if (PARAMS.quality != null) return PARAMS.quality;
  const small = Math.min(screen.width, screen.height) < 820 && matchMedia('(pointer: coarse)').matches;
  return small ? 0.5 : 1;
}

async function init() {
  resize();
  post = new Post(renderer, { msaa: PARAMS.msaa, bloom: PARAMS.bloom });
  post.setSize(bufW, bufH);
  if (!PARAMS.grain) post.composite.uniforms.uGrain.value = 0;
  let data;
  try {
    data = await loadData(PARAMS.data, (p) => ui.setProgress(p), PARAMS.buildings);
  } catch (err) {
    console.error(err);
    ui.message(`Could not load the map data from “${PARAMS.data}/”.`);
    return;
  }
  meta = data.meta;
  const terrain = new Terrain(meta, data.bufs);
  const L = decodeLights(meta, data.bufs.lights);
  const paths = decodePaths(meta, data.bufs.paths);

  const eyeY = meta.origin.groundElevation + C.eyeHeight;
  camBase.set(C.position[0], eyeY, -C.position[1]);

  sky = createSky(); world.add(sky);
  stars = createStars(); world.add(stars);
  world.add(createTerrain(terrain));
  const dens = lightDensity(L, meta);
  groundUniforms.uDensity.value = dens.texture;
  groundUniforms.uDensityBounds.value.copy(dens.bounds);
  groundUniforms.uHasDensity.value = 1;
  U.uPollAz.value = dens.pollAz;
  let relocate = null;
  if (data.bufs.buildings) {
    const vols = decodeBuildings(meta, data.bufs.buildings);
    buildings = createBuildings(vols, terrain, C.position[0], C.position[1]);
    world.add(buildings);
    if (CONFIG.buildings.relocateLights) relocate = makeRelocator(buildings.footprints, C.position[0], C.position[1]);
  }
  lights = createLights(L, terrain, relocate); lights.visible = PARAMS.lights; world.add(lights);
  quality = pickQuality();
  lights.setQuality(quality);
  if (PARAMS.traffic) { traffic = createTraffic(paths, terrain, quality < 1 ? 0.6 : 1); world.add(traffic); }
  if (PARAMS.aircraft) { aircraft = createAircraft(meta, terrain); world.add(aircraft); }
  house = createHouse();
  house.position.copy(camBase);
  house.visible = PARAMS.house;
  houseScene.add(house);
  // dip of the apparent horizon from the eye (with refraction)
  U.uDip.value = Math.sqrt(2 * eyeY * U.uCurv.value);

  if (PARAMS.debug) setupLabels();
  ui.setProgress(1);
  ui.loaded();
  loadedAt = performance.now();
  window.__stats = { lights: L.n, cars: traffic?.count ?? 0, paths: paths.length, buildings: buildings?.userData ?? null, relocated: relocate?.count() ?? 0 };
  console.info('[stahlview]', window.__stats);
}

const camBase = new THREE.Vector3(0, 240, 0);
let loadedAt = 0;
let last = performance.now();
let anim = 0;
let frames = 0;
const frameTimes = [];
let running = true;

function frame(now) {
  if (!running) return;
  requestAnimationFrame(frame);
  if (document.hidden) { last = now; return; }
  const dt = Math.min(0.1, Math.max(0, (now - last) / 1000));
  last = now;
  if (!loadedAt) return;
  anim = PARAMS.time != null ? PARAMS.time : anim + dt;
  const since = (now - loadedAt) / 1000;

  if (since > 2.0) timeline.update(dt); // let the room fade in before the sun moves
  const el = timeline.sunEl;
  applySky(U, el);
  // Shaders get the clock wrapped to an hour so float32 phases stay precise; the wrap
  // is a single invisible re-shuffle of twinkle phases and car positions per hour.
  U.uTime.value = anim % 3600;

  controls.update(dt);
  const s = PARAMS.sway ? sway(anim, C.sway) : { x: 0, y: 0, z: 0, h: 0, p: 0 };
  const hd = (controls.heading + s.h) * D2R;
  camera.position.set(camBase.x + s.x, camBase.y + s.y, camBase.z + s.z);
  camera.rotation.set((controls.pitch + s.p) * D2R, -hd, 0);
  camera.fov = controls.fov;
  camera.updateProjectionMatrix();
  camera.updateMatrixWorld();
  houseCam.position.copy(camera.position); houseCam.quaternion.copy(camera.quaternion);
  houseCam.fov = camera.fov; houseCam.updateProjectionMatrix(); houseCam.updateMatrixWorld();
  U.uCamPos.value.copy(camera.position);
  U.uFocal.value = (bufH / 2) / Math.tan((camera.fov * D2R) / 2);
  // near-light dab size: defined at 1080 px of height, grows gently when zooming in
  const lu = lightCommonUniforms();
  lu.uMaxSigma.value = Math.max(lu.uMinSigma.value * 1.25,
    CONFIG.lights.maxSigmaPx * (bufH / 1080) * Math.pow(Math.max(1, C.fov / camera.fov), CONFIG.lights.zoomSizeExp));

  stars.update(el, camera.position);
  aircraft?.update(anim);
  house.updateEye(camera.position, camera.fov);

  renderer.setRenderTarget(post.hdr);
  renderer.clear(true, true, false);
  renderer.render(world, camera);
  if (house.visible) {
    renderer.clearDepth();
    renderer.render(houseScene, houseCam);
  }
  const fade = Math.min(1, since / 3.0);
  post.render(anim, fade * fade * (3 - 2 * fade));
  ui.update(timeline.t, clockString(el), since);
  if (PARAMS.debug) updateLabels();

  frames++;
  if (frames === 3) window.__ready = true;
  autoQuality(dt, since);
}

// Lower the light count if the frame rate suffers (any prefix of lights.bin is a uniform subsample).
let qAcc = 0, qN = 0;
function autoQuality(dt, since) {
  if (!PARAMS.auto || PARAMS.quality != null || since < 5) return;
  qAcc += dt; qN++;
  if (qAcc < 2.5) return;
  const avg = qAcc / qN; qAcc = 0; qN = 0;
  frameTimes.push(avg);
  if (avg > 0.024 && quality > 0.25) {
    quality = Math.max(0.25, quality * 0.75);
    lights.setQuality(quality);
    console.info(`[stahlview] frame ${(avg * 1000).toFixed(1)} ms → quality ${quality.toFixed(2)}`);
  }
}

// ?debug=1: landmark labels for composing views
let labelEls = [];
function setupLabels() {
  const box = document.getElementById('labels');
  labelEls = (meta.landmarks || []).map((l) => {
    const s = document.createElement('span'); s.textContent = l.name; box.appendChild(s);
    const y = (l.elevation ?? 0) + (l.height ?? 30);
    return { el: s, p: new THREE.Vector3(l.e, y, -l.n) };
  });
}
const tmpV = new THREE.Vector3();
function updateLabels() {
  for (const { el, p } of labelEls) {
    const d2 = (p.x - camera.position.x) ** 2 + (p.z - camera.position.z) ** 2;
    tmpV.copy(p); tmpV.y -= d2 * U.uCurv.value;
    tmpV.project(camera);
    const vis = tmpV.z < 1 && Math.abs(tmpV.x) < 1.1 && Math.abs(tmpV.y) < 1.1;
    el.style.display = vis ? 'block' : 'none';
    if (vis) { el.style.left = `${(tmpV.x * 0.5 + 0.5) * 100}%`; el.style.top = `${(0.5 - tmpV.y * 0.5) * 100}%`; }
  }
}

canvas.addEventListener('webglcontextlost', (e) => {
  e.preventDefault(); running = false;
  ui.message('The graphics context was lost — reloading…');
}, false);
canvas.addEventListener('webglcontextrestored', () => location.reload(), false);
document.addEventListener('visibilitychange', () => { last = performance.now(); });

window.__app = { timeline, controls, U, get quality() { return quality; } };
init().catch((err) => { console.error(err); ui.message('Something went wrong.'); });
requestAnimationFrame(frame);
