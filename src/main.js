// Case Study House Nº 22 — dusk over Los Angeles from the Stahl House.
import * as THREE from 'three';
import { CONFIG } from './config.js';
import { PARAMS } from './params.js';
import { U, CLOCK_BLOCK, lightCommonUniforms } from './glsl.js';
import { loadData, Terrain, decodeLights, decodePaths, decodeBuildings } from './data.js';
import { createBuildings, makeRelocator } from './buildings.js';
import { Timeline, applySky, clockString, clockMinutesForElevation, sunElevationAt } from './timeline.js';
import { createSky, createStars } from './sky.js';
import { createTerrain, groundUniforms } from './terrain.js';
import { createLights, lightDensity, makeLamps } from './lights.js';
import { bakeLightMaps, lightMapUniforms } from './lightmap.js';
import { createTraffic } from './traffic.js';
import { createAircraft, createLightBank, aircraftLightCount } from './aircraft.js';
import { createHelicopters, helicopterLightCount } from './helicopters.js';
import { createPolice, policeLightCount } from './police.js';
import { createHouse } from './house.js';
import { createTower } from './tower.js';
import { createAirport } from './airport.js';
import { setGroundMaps } from './terrain.js';
import { Post, OVERLAY_LAYER } from './post.js';
import { LookControls, sway } from './controls.js';
import { UI } from './ui.js';
import { Pacer } from './pacer.js';

const D2R = Math.PI / 180;
const C = CONFIG.camera;
const SC = CONFIG.scene;
const LOG = `[${SC.log}]`;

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
    if (k === ' ') act('play');
    if (k === 'r') act('replay');
    if (k === 'd') act('drift');
    if (k === 'h') act('house');
    if (k === 'b') act('buildings');
    if (k === 'l') act('reflections');
    if (k === '-' || k === '_') act('slower');
    if (k === '=' || k === '+') act('faster');
  },
  onAction: (name, value) => act(name, value),
});
const scrubState = { active: false, wasPlaying: true };
// sunset speeds offered in the panel; 1 is the 90 s piece, REAL the pace of the real dusk
const REAL = CONFIG.timeline.duration / (60 * (clockMinutesForElevation(sunElevationAt(1)) - clockMinutesForElevation(sunElevationAt(0))));
const SPEEDS = [REAL, 0.25, 0.5, 1, 2, 4];
const timeline = new Timeline(PARAMS.t ?? 0, PARAMS.paused,
  PARAMS.speedReal ? REAL : Math.min(8, Math.max(REAL, PARAMS.speed ?? 1)));

// everything the keys and the controls panel can do
function act(name, value) {
  if (name === 'play') {
    if (timeline.t >= 1 && !timeline.playing) timeline.t = 0;
    timeline.playing = !timeline.playing;
  }
  if (name === 'replay') { timeline.t = 0; timeline.playing = true; }
  if (name === 'drift') controls.drift = !controls.drift;
  if (name === 'steady') {
    pacer.setEnabled(!pacer.enabled);
    try { localStorage.setItem(STEADY, pacer.enabled ? '1' : '0'); } catch { /* no storage */ }
  }
  if (name === 'house' && house) house.visible = !house.visible;
  if (name === 'buildings' && buildings) buildings.visible = !buildings.visible;
  if (name === 'reflections' && hasReflections) setReflections(!reflections);
  if (name === 'speed') timeline.speed = SPEEDS[+value] ?? 1;
  if (name === 'slower' || name === 'faster') {
    let i = SPEEDS.reduce((b, s, j) => (Math.abs(Math.log(s / timeline.speed)) < Math.abs(Math.log(SPEEDS[b] / timeline.speed)) ? j : b), 0);
    i = Math.min(SPEEDS.length - 1, Math.max(0, i + (name === 'faster' ? 1 : -1)));
    timeline.speed = SPEEDS[i];
  }
}

// The lamps' light on the pavement and the walls, and the road in the headlights: baked
// at load (lightmap.js) unless `reflections=0`; the L key only fades it out and in.
let hasReflections = false, reflections = false;
const LM_GAINS = ['uLMGround', 'uLMWater', 'uLMFacade', 'uLMRoof'];
const lmFull = Object.fromEntries(LM_GAINS.map((k) => [k, lightMapUniforms[k].value]));
function setReflections(on) {
  reflections = on;
  for (const k of LM_GAINS) lightMapUniforms[k].value = on ? lmFull[k] : 0;
  if (traffic?.poolPoints) traffic.poolPoints.visible = on;
}

const world = new THREE.Scene();
const camera = new THREE.PerspectiveCamera(PARAMS.fov ?? C.fov, 1, C.near, C.far);
camera.rotation.order = 'YXZ';
// only its projection is used: the house is drawn in the world pass with a tighter near/far (see house.js)
const houseCam = new THREE.PerspectiveCamera(camera.fov, 1, 0.03, 200);
const controls = new LookControls(canvas, { heading: PARAMS.heading ?? C.heading, pitch: PARAMS.pitch ?? C.pitch, fov: PARAMS.fov ?? C.fov });
controls.onActivity = () => ui.activity();
controls.drift = PARAMS.drift;

let post, house, buildings, lights, traffic, aircraft, helicopters, police, airport, airLights, stars, sky, meta, quality = 1;
let dpr = 1;
let bufW = 1, bufH = 1;
let renderScale = 1; // internal resolution relative to the display's, lowered by the pacer when it must

const displayDpr = () => PARAMS.dpr ?? Math.min(window.devicePixelRatio || 1, 2);
// the sprites go to the cheaper un-multisampled pass where the pixels are fine enough to hide it
const splitByDefault = () => PARAMS.split ?? displayDpr() >= 2;

// Steady frames first: see pacer.js. A level is { k (refreshes per frame), scale }.
const STEADY = `${SC.log}.steady`;
const stored = (k) => { try { return localStorage.getItem(k); } catch { return null; } };
const sizeKey = () => `${window.innerWidth}x${window.innerHeight}@${displayDpr()}`;
const pacer = new Pacer({
  enabled: PARAMS.pace && stored(STEADY) !== '0', adaptive: PARAMS.auto,
  onLevel: (level) => {
    renderScale = level.scale;
    resize(false);
    qAcc = 0; qN = 0; qQuietUntil = performance.now() + 3000; // the switch itself stalls a few frames
    console.info(`${LOG} ${(1000 / (level.k * pacer.P)).toFixed(0)} fps at ${Math.round(level.scale * 100)}% resolution`);
  },
});
let pacedArea = 0;

function resize(byUser = true) {
  if (byUser) { // the frame costs something else now
    const area = window.innerWidth * window.innerHeight, smaller = area < 0.85 * pacedArea;
    if (smaller || area > pacedArea) pacedArea = area;
    pacer.resized(sizeKey(), smaller);
  }
  dpr = displayDpr() * renderScale;
  renderer.setPixelRatio(dpr);
  renderer.setSize(window.innerWidth, window.innerHeight, false);
  bufW = Math.floor(window.innerWidth * dpr); bufH = Math.floor(window.innerHeight * dpr);
  camera.aspect = houseCam.aspect = window.innerWidth / window.innerHeight;
  post?.setSize(bufW, bufH);
  U.uRes.value.set(bufW, bufH);
  // below the display's own resolution the smallest sprites keep their 1× size in
  // buffer pixels (a little softer on screen) rather than shrink into aliasing
  U.uDpr.value = Math.max(1, dpr);
  const lu = lightCommonUniforms();
  lu.uMinSigma.value = CONFIG.lights.minSigmaPx * Math.max(1, dpr);
  lu.uShimmer.value = CONFIG.twinkle.shimmerPx;
}
window.addEventListener('resize', () => resize());

function pickQuality() {
  if (PARAMS.quality != null) return PARAMS.quality;
  const small = Math.min(screen.width, screen.height) < 820 && matchMedia('(pointer: coarse)').matches;
  return small ? 0.5 : 1;
}

async function init() {
  resize(false);
  post = new Post(renderer, { msaa: PARAMS.msaa, bloom: PARAMS.bloom, split: splitByDefault() });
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
  if (meta.ground) setGroundMaps(meta, data.extras, Math.min(8, renderer.capabilities.getMaxAnisotropy()));
  world.add(createTerrain(terrain));
  const dens = lightDensity(L, meta);
  groundUniforms.uDensity.value = dens.texture;
  groundUniforms.uDensityBounds.value.copy(dens.bounds);
  groundUniforms.uHasDensity.value = 1;
  U.uPollAz.value = dens.pollAz;
  quality = pickQuality();
  let lightMaps = null;
  if (PARAMS.reflections) {
    lightMaps = await bakeLightMaps(L, makeLamps(L).lamp, meta, {
      anisotropy: Math.min(8, renderer.capabilities.getMaxAnisotropy()), detail: quality < 1 ? 0.5 : 1,
    });
  }
  let relocate = null;
  if (data.bufs.buildings) {
    const vols = decodeBuildings(meta, data.bufs.buildings);
    buildings = createBuildings(vols, terrain, C.position[0], C.position[1]);
    world.add(buildings);
    if (CONFIG.buildings.relocateLights) relocate = makeRelocator(buildings.footprints, C.position[0], C.position[1]);
  }
  lights = createLights(L, terrain, relocate); lights.visible = PARAMS.lights; world.add(lights);
  lights.setQuality(quality);
  if (PARAMS.traffic) { traffic = createTraffic(paths, terrain, quality < 1 ? 0.6 : 1, PARAMS.reflections); world.add(traffic); }
  // everything that flies (and the police car's light bar) shares one small bank of light points
  hasReflections = !!lightMaps;
  setReflections(hasReflections);
  if (SC.air === 'airport') {
    // an airfield at work: aircraft landing, taxiing, parked and taking off, all of them lights
    if (PARAMS.aircraft && data.extras.airport) { airport = createAirport(data.extras.airport, PARAMS.time ?? 0); world.add(airport.points, airport.bodies); airLights = airport.bank; }
  } else if (PARAMS.aircraft || PARAMS.helicopters || PARAMS.police) {
    airLights = createLightBank((PARAMS.aircraft ? aircraftLightCount() : 0) + (PARAMS.helicopters ? helicopterLightCount() : 0) + (PARAMS.police ? policeLightCount() : 0));
    world.add(airLights.points);
    if (PARAMS.aircraft) aircraft = createAircraft(meta, terrain, airLights);
    if (PARAMS.helicopters) { helicopters = createHelicopters(terrain, airLights); world.add(helicopters.beam); }
    if (PARAMS.police) police = createPolice(paths, terrain, airLights);
  }
  house = SC.room === 'tower' ? createTower(houseCam.projectionMatrix) : createHouse(houseCam.projectionMatrix);
  house.position.copy(camBase);
  house.visible = PARAMS.house;
  world.add(house);
  // dip of the apparent horizon from the eye (with refraction)
  U.uDip.value = Math.sqrt(2 * eyeY * U.uCurv.value);

  // the sprites are drawn in the overlay pass (see post.js); the glass puts itself there
  for (const o of [stars, lights, traffic, airLights?.points, helicopters?.beam, airport?.pools]) o?.traverse((c) => c.layers.set(OVERLAY_LAYER));
  world.add(post.backdrop);

  if (PARAMS.debug) setupLabels();
  ui.setProgress(1);
  ui.loaded();
  loadedAt = performance.now();
  // start where it held last time; judge the frames only once the page has warmed up
  // (the first seconds after loading run slow whatever the level — with a level known
  // to hold there is no hurry at all)
  pacedArea = window.innerWidth * window.innerHeight;
  pacer.hold(loadedAt, pacer.recall(sizeKey()) ? 12000 : 5000);
  window.__stats = { lights: L.n, halos: lights.userData.halos, cars: traffic?.count ?? 0, carPools: traffic?.pools ?? 0, paths: paths.length, buildings: buildings?.userData ?? null, relocated: relocate?.count() ?? 0,
    lightMaps: lightMaps && { ms: Math.round(lightMaps.ms), sizes: lightMaps.levels.map((l) => `${l.W}x${l.H}`) } };
  console.info(LOG, window.__stats);
}

const camBase = new THREE.Vector3(0, 240, 0);
let loadedAt = 0;
let last = performance.now();
let anim = 0;
let fpsN = 0, fpsT = last;
let frames = 0;
const frameTimes = [];
let running = true;

function frame(now) {
  if (!running) return;
  requestAnimationFrame(frame);
  if (document.hidden) { last = now; fpsN = 0; fpsT = now; pacer.reset(now); return; }
  if (!pacer.tick(now, loadedAt > 0)) return; // not on this refresh (or nothing to draw yet)
  // frames actually drawn per second, refreshed twice a second (shown in the controls panel)
  if (++fpsN && now - fpsT >= 500) { ui.setFps(fpsN * 1000 / (now - fpsT), renderScale, pacer.stats.missed); fpsN = 0; fpsT = now; }
  const dt = Math.min(0.1, Math.max(0, (now - last) / 1000));
  last = now;
  anim = PARAMS.time != null ? PARAMS.time : anim + dt;
  const since = (now - loadedAt) / 1000;

  if (since > 2.0) timeline.update(dt); // let the room fade in before the sun moves
  const el = timeline.sunEl;
  applySky(U, el);
  // Shaders get the clock wrapped to an hour so float32 phases stay precise; the wrap
  // is a single invisible re-shuffle of twinkle phases and car positions per hour.
  U.uTime.value = anim % 3600;
  U.uClockBlock.value = Math.floor(U.uTime.value / CLOCK_BLOCK);
  U.uClockRem.value = U.uTime.value % CLOCK_BLOCK;

  controls.update(dt);
  const s = PARAMS.sway ? sway(anim, C.sway) : { x: 0, y: 0, z: 0, h: 0, p: 0 };
  const hd = (controls.heading + s.h) * D2R;
  // (in the tower the eye walks round the cab as the view turns)
  // …and steps up to the glass to look down)
  const orbit = C.orbit ? C.orbit + (C.leanIn || 0) * Math.min(1, Math.max(0, (-controls.pitch - 8) / 26)) : 0, oh = controls.heading * D2R;
  camera.position.set(camBase.x + s.x + orbit * Math.sin(oh), camBase.y + s.y, camBase.z + s.z - orbit * Math.cos(oh));
  camera.rotation.set((controls.pitch + s.p) * D2R, -hd, 0);
  camera.fov = controls.fov;
  camera.updateProjectionMatrix();
  camera.updateMatrixWorld();
  houseCam.fov = camera.fov; houseCam.updateProjectionMatrix();
  U.uCamPos.value.copy(camera.position);
  U.uFocal.value = (bufH / 2) / Math.tan((camera.fov * D2R) / 2);
  // near-light dab size: defined at 1080 px of height, grows gently when zooming in
  const lu = lightCommonUniforms();
  lu.uMaxSigma.value = Math.max(lu.uMinSigma.value * 1.25,
    CONFIG.lights.maxSigmaPx * (bufH / 1080) * Math.pow(Math.max(1, C.fov / camera.fov), CONFIG.lights.zoomSizeExp));

  stars.update(el, camera.position);
  aircraft?.update(anim);
  airport?.update(anim, camera);
  helicopters?.update(anim, camera);
  police?.update(anim, camera);
  airLights?.commit();
  house.updateEye(camera.position, camera.fov);

  const fade = Math.min(1, since / 3.0);
  post.renderScene(world, camera);
  post.render(anim, fade * fade * (3 - 2 * fade));
  ui.update(timeline.t, clockString(el), since);
  ui.setState({
    drift: controls.drift, steady: pacer.enabled, play: timeline.playing && timeline.t < 1,
    house: house.visible, buildings: buildings?.visible ?? false, reflections,
    speed: SPEEDS.indexOf(timeline.speed),
  });
  if (PARAMS.debug) updateLabels();

  frames++;
  if (frames === 3) window.__ready = true;
  autoQuality(dt, since);
}

// Lower the light count if the frame rate suffers (any prefix of lights.bin is a uniform subsample).
let qAcc = 0, qN = 0, qQuietUntil = 0, qSlow = 0;
function autoQuality(dt, since) {
  // (not while the pacer has found the lateness to be none of the renderer's doing: thinning would not help either)
  if (!PARAMS.auto || PARAMS.quality != null || since < 5 || performance.now() < Math.max(qQuietUntil, pacer.pauseUntil)) return;
  qAcc += dt; qN++;
  if (qAcc < 2.5) return;
  const avg = qAcc / qN; qAcc = 0; qN = 0;
  frameTimes.push(avg);
  // (slow means: clearly slower than the rhythm the pacer is asking for)
  const paced = (pacer.enabled ? pacer.current.k : 1) * pacer.P / 1000;
  // …and for two periods running: this is the last resort, and it is not taken back
  const slow = avg > Math.max(0.024, 1.5 * paced);
  qSlow = slow ? qSlow + 1 : 0;
  if (qSlow >= 2 && quality > 0.25) {
    qSlow = 0;
    quality = Math.max(0.25, quality * 0.75);
    lights.setQuality(quality);
    console.info(`${LOG} frame ${(avg * 1000).toFixed(1)} ms → quality ${quality.toFixed(2)}`);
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

window.__app = {
  timeline, controls, U, lightMapUniforms, renderer, world, camera,
  get quality() { return quality; }, get post() { return post; }, pacer,
  get parts() { return { sky, stars, lights, traffic, aircraft, helicopters, police, airport, airLights, buildings, house }; },
};
init().catch((err) => { console.error(err); ui.message('Something went wrong.'); });
requestAnimationFrame(frame);
