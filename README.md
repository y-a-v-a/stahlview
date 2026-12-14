# Case Study House Nº 22

![Night view from the living room](docs/night.png)

![Dusk, lights coming on](docs/dusk.png)

Dusk over Los Angeles, seen from the living room of the Stahl House (Pierre Koenig,
1959, 1635 Woods Drive). The sun sets over the Pacific, the basin fills with haze,
and the city switches on — street by street, from the real map — until the whole
grid lies under the glass as a carpet of amber and white light that breathes in the
warm air rising off the basin. Under the lamps the pavement is faintly lit; two strings
of landing lights hang in the east, one for each runway complex of LAX; and somewhere
over the flats a police helicopter circles with its searchlight on the ground.

![A police helicopter working the flats](docs/helicopter.png)

three.js (WebGL2), plain ES modules, no build step, no network at runtime.

## Schiphol Tower

![Schiphol from its control tower at night](docs/schiphol-night.png)

A second piece on the same engine: the same December dusk, 9000 km away, seen from the
cab of the control tower of Amsterdam Airport Schiphol (`schiphol.html`, or `/schiphol`).
The view turns all the way round: the piers and aprons at the foot of the tower, six
runways in the polder around them, Amsterdam on the horizon in the north-east, the
greenhouses of Aalsmeer in the south, ditches and lakes holding the last of the sky.

![Dusk: the field has just been switched on](docs/schiphol-dusk.png)

Everything is where it is in the world. The airfield comes from OpenStreetMap, where some
ten thousand of its lights are mapped one by one — runway edges and centre lines, touchdown
zones, approach systems, the green centre lines and blue edges of the taxiways, stop bars —
and what is not mapped is completed to the ICAO patterns. The buildings have their real
heights (3DBAG); the piers are glass from end to end, the offices have their lit windows.
As the light goes, the tower switches the field on, runway by runway, and the floodlights
of the aprons come up.

And the field works. Aircraft come down the glide path to the Polderbaan and the
Zwanenburgbaan, a string of landing lights in the north; they roll out, leave by a real
exit and taxi over the real taxiways to a stand. Others are pushed back, taxi out, wait
their turn and take off from the Kaagbaan and the Aalsmeerbaan. None of them is modelled:
an aircraft is its lights — red and green in their proper sectors, the beacons, the
strobes, the taxi light and its patch on the pavement, the lit fin, a row of cabin windows
— and, where the floodlights fall on it, a pale shape on the apron. Tugs and buses with
amber beacons go about between them.

![The evening arrivals on final for the Zwanenburgbaan](docs/schiphol-approach.png)

The traffic is invented (a seeded simulation, the same every time); the runway use is a
real one, for a south-westerly wind. Not for navigation.

## Run

```sh
npm start            # → http://localhost:8022/  and  http://localhost:8022/schiphol
```

Any static file server works (`python3 -m http.server`); all URLs are relative, so
the folder can be published as-is on GitHub Pages. The map data in `data/` is
~8.5 MB (Schiphol: ~10 MB in `data/schiphol/`) and is fetched once with a hairline
progress bar.

### Deploying to Vercel

The repository deploys as it is: a static site with no build step. `vercel.json` says so
(no framework, no install or build command, so the repository root is served) and
`.vercelignore` leaves the data pipeline, the mock tools, the screenshots and the local
server out of the upload, so only `index.html`, `schiphol.html`, `src/`, `vendor/` and
`data/` are served (`cleanUrls` makes the second page `/schiphol`).
Either import the Git repository in the Vercel dashboard (no settings to change), or run
`npx vercel` in this folder for a preview and `npx vercel --prod` for production.

The piece autoplays from the last sunlight (sun +2°) into astronomical night (−18°)
in about 90 s and then stays in the night, which is meant to be lingered in.

| Input | |
|---|---|
| drag | look around (with inertia) |
| wheel / pinch | zoom (FOV 55° … 9°) — telephoto into downtown or down an avenue |
| hairline at the bottom | scrub through dusk (appears on mouse move) |
| C, or the ≡ at the bottom left | controls panel: drift, play / pause, replay, sunset speed, layers, reflections, frame rate and steady pacing, fullscreen |
| D | drift: the view pans and zooms very slowly on its own; drag or zoom at any time, it resumes a few seconds after you let go |
| space | play / pause the sunset |
| R | replay from sunset |
| − / + | sunset speed: real time (98 min), ¼, ½, 1× (90 s), 2×, 4× |
| H | hide / show the house |
| B | hide / show the building bodies |
| L | fade the lamps' light on the pavement and the walls out / in |
| F | fullscreen |
| I, or "credits" in the controls panel | copyright, license and credits |

## Native macOS app

`native/` holds the same piece rebuilt in Swift and Metal as a macOS app that runs full
screen: `cd native && swift run -c release StahlView`, or `native/scripts/build-app.sh` for
a `Stahl View.app`. See [native/README.md](native/README.md).

The two versions are kept in step by a map of which files are the same feature:
`node parity/parity.mjs` says what has changed on one side and not yet on the other. See
[AGENTS.md](AGENTS.md).

## Sketches

`sketches/` holds studies for pieces that do not exist yet. They are not part of the piece,
have no native counterpart and are not in the parity map.

- `sketches/nocturne.html`: the IJ from the A'DAM tower, after Whistler's nocturnes. A study
  of the three things such a piece would need and the engine does not have: reflections of
  the lights on rippled water, bokeh, and a painted look (mist, a blue-green ground, gold
  lights, a canvas). The bank, the trains and the ships are invented; nothing is read from
  the map. Every slider is also a URL parameter (`?eye=3&fov=30&time=40&ui=0`).

## URL parameters

| param | meaning |
|---|---|
| `t=0..1` | timeline position (0 = sun +2°, 1 = −18°) |
| `paused=1` | don't advance the timeline |
| `speed=x` | sunset speed, 1 = the 90 s default; `speed=real` for the true pace of dusk |
| `drift=1` | start with the slow automatic pan and zoom on (tuned in `CONFIG.camera.drift`) |
| `heading=deg` | view direction, 0 = north, clockwise (default 168) |
| `pitch=deg` | (default −4.5) |
| `fov=deg` | vertical field of view (default 38) |
| `ui=0` | no title / clock / scrubber |
| `house=0` | hide the house |
| `data=dir` | data directory (default `data`; `data-mock` for the generated mock) |
| `quality=0..1` | fraction of lights drawn (prefix subsample, brightness compensated) |
| `auto=0` | don't step down in frame rate, resolution or light count when frames are late |
| `pace=0` | draw on every display refresh at full resolution (no frame pacing; see Performance) |
| `time=s` | freeze the animation clock (twinkle, traffic, aircraft) — for reproducible screenshots |
| `msaa=0/4/8`, `dpr=1..2`, `bloom=0`, `grain=0`, `sway=0` | rendering knobs |
| `split=0/1` | draw the light sprites in a second, un-multisampled pass (default: on when the device pixel ratio is ≥ 2; see Performance) |
| `lights=0`, `traffic=0`, `aircraft=0`, `helicopters=0`, `police=0`, `buildings=0` | hide layers |
| `reflections=0` | no lamp light on the pavement and the walls, no road in the headlights (and no light maps baked at load) |
| `debug=1` | landmark labels (from `meta.landmarks`) for composing views |

Example screenshot state: `?t=1&paused=1&time=12&heading=116&fov=12&ui=0`.

The same parameters work on `schiphol.html` (defaults there: heading 118, pitch −8.5,
fov 44; `house=0` hides the cab; there are no helicopters). `tools/shot.mjs` takes such
a frame with headless Chrome: `node tools/shot.mjs out.png "?t=1&paused=1&time=12" --page schiphol.html`.

## Files

```
index.html          page, import map, UI markup: Los Angeles
schiphol.html       the same page for Schiphol (`<html data-scene="schiphol">`)
server.mjs          tiny static server for `npm start`
src/scene.js        which of the two pieces this page is
src/config.js       ALL art direction: sky keyframes, palette, per-kind gains/sizes,
                    extinction, twinkle, traffic, aircraft, house dimensions, post
src/config.schiphol.js  what differs at Schiphol, laid over config.js: place and time,
                    the airfield's light kinds, the cab, the traffic of the airfield
src/main.js         setup, render loop, auto quality, context loss, debug labels
src/params.js       URL parameters
src/data.js         loader (progress), terrain height grids, binary decoders
src/glsl.js         shared uniforms + GLSL chunks (earth curvature, noise, sky model,
                    extinction, scintillation, sprite sizing)
src/timeline.js     t → sun elevation → sun/moon/Venus direction, sky uniforms, clock
src/sky.js          full-screen sky (twilight, Belt of Venus, light-pollution dome,
                    setting sun, crescent moon with earthshine), ~80 real bright stars
src/terrain.js      near/mid/far heightmap meshes + ocean apron, aerial perspective
src/buildings.js    building bodies from buildings.bin: dark extruded volumes in spatial chunks
src/lights.js       the city: point sprites in view-sector bins, switch-on choreography,
                    twinkle, palette; light density map and azimuth glow profile
src/sectors.js      bearing × distance bins as seen from the house, for frustum culling
src/lightmap.js     the lamps' light on the ground: three nested irradiance maps baked at load,
                    read by the terrain and the building bodies; the searchlight's patch
src/traffic.js      cars moving along paths.bin, positioned in the vertex shader (smooth
                    closed-form motion: traffic waves, C¹ paths, an exact clock); the road
                    in the headlights of the cars near the house
src/aircraft.js     LAX arrivals on the 3° glideslope, one stream to each runway complex,
                    and departures; the light bank everything that flies is drawn from
src/helicopters.js  a police helicopter with its searchlight, and one on a long circuit
src/police.js       a police car on a call: its light bar, and the street flashing with it
src/house.js        the living-room corner: steel, glass sheen, polished floor, pool
src/tower.js        Schiphol: the cab of the control tower — leaning glass, the desk and its screens
src/airport.js      Schiphol: the airfield at work — a seeded simulation of arrivals, taxiing
                    over the real taxiway graph, turnarounds, pushbacks and departures; the
                    aircraft's lights and pale bodies; the vehicles on the apron roads
src/post.js         the scene passes (MSAA solids, optional sprite overlay pass), then
                    HDR → 7-mip bloom → filmic tone map, vignette, grain, dither
src/pacer.js        frame pacing: an even frame rate the renderer can hold, found by watching
                    for missed display refreshes
src/controls.js     drag / zoom / idle sway / drift
src/ui.js           title, clock, scrubber, keys, controls panel, cursor hiding
vendor/three/       three.js r187 (three.module.js + three.core.js), MIT
tools/              the data pipeline (separate; see tools/DATA_FORMAT.md)
tools/schiphol/     the pipeline for data/schiphol/ (see its README)
tools/shot.mjs      screenshots with headless Chrome, and a pixel diff of two of them
tools-mock/         `npm run mock` writes plausible fake data to data-mock/;
                    make-buildings-mock.mjs writes a synthetic buildings.bin next to the real data (data-bmock/)
```

## How it works (short)

- **Coordinates**: local meters around the house (x = east, y = up, z = −north). Every
  world-space vertex shader drops y by d²/(2R(1−k)) (R = 6371 km, refraction k = 0.13),
  which puts Palos Verdes and Catalina where they belong on a true horizon.
- **Exposure adaptation** is art-directed: the sky is authored in display-referred units
  per sun elevation (`CONFIG.sky.keys`), and the city's brightness follows
  `CONFIG.lightsVisibility`, so lights are faint against the bright dusk and full at night.
- **Lights**: each light is a gaussian sprite in an HDR target. Resolved lights have a
  world-space glow size; unresolved ones are clamped to ~1.2 px and dimmed by the area
  ratio (exponent `farFalloff`), so the distance merges into a luminous haze. Near lights
  are capped at a small dab (`maxSigmaPx`, defined at 1080 px height) and their nearness
  becomes brightness through a soft knee (`nearExp`, `nearKnee`); bloom gives the halo. Extinction
  is per channel (blue dies first), so the far city turns amber. Sprites are slid toward
  the eye along the view ray so they don't sink into the grazing terrain.
- **Really close lights are bigger.** A lamp within `nearGrowStart` (1.9 km) of the house
  also gets a soft glow around its dab, growing as it comes nearer (`nearGrowExp`,
  `nearGrowMax`, `nearHalo`), so the hillside under the glass steps forward from the
  flats. Windows, beacons and signals stay small and sharp. The glows are a second,
  small set of sprites (about 9,000 lamps and the cars on the nearest roads), so the pass
  that draws the whole city is untouched.
- **Reflections** (`src/lightmap.js`, `CONFIG.reflections`): every street lamp throws a
  pool of its own colour on the asphalt, shop fronts spill onto the sidewalk, aprons and
  docks are floodlit. The sum over all 714k lights is baked at load (~0.5 s) into three
  nested maps around the house (3.5 m, 11 m and 52 m per texel). The terrain reads it as
  faintly lit pavement — the streets themselves become visible under the strings of
  pearls — and the building bodies as the light of the street in front of a wall,
  strongest on the lower floors, plus the spill on roofs lower than the lamps. On harbour
  water it lies as a slowly moving sheen. The pools lean toward the house (`lean`):
  seen at a grazing angle, pavement throws most of the light forward, and since the eye
  never leaves the room that is baked too. The pavement switches on with its
  neighbourhood's photocells, and a floodlit field goes dark when its game ends. Cars on
  roads within 4 km carry the patch of road in their headlights with them. All of it is
  deliberately faint; L fades it out for comparison.
- **Twinkle**: per light, three incommensurate sines (1.5–9 Hz) whose amplitude grows
  with range (≈0 at 500 m, 15 % at 5 km, ~45 % at 30 km+) and is modulated by a slowly
  drifting turbulence field (neighborhoods shimmer in waves), a patch-coherent component
  (`twinkle.coherent`) that survives the averaging of many far lights per pixel, faint
  chromatic flicker and sub-pixel heat-haze displacement near the horizon. All on the GPU.
  The shader clock is wrapped to one hour to keep float32 phases precise.
- **Switch-on**: photocell street lights in spatially coherent waves between −1° and −5°
  with an HPS warm-up from dim pink to amber; shops and neon first; homes and office
  windows at random down to −12°; beacons at −3°; stadiums on for part of the evening;
  and at night a few windows go dark and light up again every few minutes.
- **Building bodies** (optional `buildings.bin`): extruded footprints, walls sunk below the
  lowest ground under the ring, heights measured from that lowest ground, roofs triangulated
  with `THREE.ShapeUtils`. Nearly black with the terrain's aerial perspective, a sky-lit top,
  facades that see the twilight sky they face, a little warm city glow up the lower floors,
  the ground's street-lamp glow (so they sink into the carpet) and ±25 % tone per building.
  They write depth (with polygon offset) so they occlude lights and traffic; window and
  beacon points are drawn 6 m in front of their facade, so they never jump in front of
  nearer towers. Tunables in `CONFIG.buildings`.
- **Aircraft**: LAX lands to the west on both runway complexes at once, so there are two
  strings of arrivals on the 3° glideslope, 24R and 25L, each with its own speed and
  spacing (`CONFIG.aircraft.streams`) — they slide past each other and the picture never
  repeats — and departures off the inner runways, bending away over the bay.
- **Helicopters** (`CONFIG.helicopters`): a police helicopter circles a station over the
  flats for a couple of minutes with its searchlight on the ground, then flies on to the
  next. The beam is one camera-facing quad, bright at the lamp and nearly gone at the
  ground (the same flux through a wider cone); the patch itself is not drawn but lit:
  terrain and buildings receive it, so it crosses roofs and walls as it crosses the
  street. The second helicopter flies a long loop along the hills, out to downtown and
  back, and passes the house at 1.3 km once a lap. Red shows on the left, green on the
  right and white astern, by where the house is as seen from the cockpit.
- **Police** (`CONFIG.police`): now and then a police car runs a boulevard on the flats
  with its lights on. There is no car: two lamps, red and blue, each a quick double flash
  in turn, and what they do to the street — the pavement and the walls that face the car
  flash with them (roofs do not: the lamp is below them). One call per period, on a road,
  in a direction and at a moment that are a hash of the period's number, so `time=`
  freezes it like everything else. Seen from the house it is often behind a block and
  shows only between buildings, as the cars do.
- **Traffic**: path points live in a float texture; each car does a binary search on
  cumulative length in the vertex shader. A traffic-wave warp makes cars bunch into
  slowly back-propagating jams. Headlights toward you (forward lobe), taillights away.
- **Post**: 13-tap/Karis downsample and tent upsample bloom over 7 mips, a filmic
  shoulder that keeps darks linear and lets bright sources bleed toward white while
  preserving hue, vignette, grain and triangular dither (no banding in the dark sky).

## Performance

Designed for laptop GPUs: ~714k static lights + ~150k cars, each a 3–20 px point
sprite with all animation in the vertex shader; no per-frame CPU loops over lights
(only ~80 stars and ~90 aircraft and helicopter lights are updated on the CPU). If frames run clearly
slower than the paced rate (and over 24 ms) the light count is reduced (any prefix of `lights.bin` is a uniform
subsample, brightness-compensated). Small touch devices start at `quality=0.5`.
Device pixel ratio is capped at 2. Rendering pauses in hidden tabs.

The frame is fill-bound, not vertex-bound, and almost all of the fill is the sprites
being blended into the 4× multisampled half-float target. What keeps that cheap:

- **One pass into the MSAA target.** The house is drawn in the world pass (its own
  near/far projection, depth squeezed in front of the world's) instead of after a
  mid-frame depth clear, which made the GPU store and reload the whole multisampled
  target. Drawn first, it also masks the sky, terrain and lights behind the roof and floor;
  the sky is drawn last, on the far plane, only where it is seen.
- **No `discard` in the sprite shader** — the Gaussian is clamped to zero instead.
  Same picture; in a multisampled target the discard cost about as much as everything else.
- **Split pass on high-density displays** (`split`, default when the pixel ratio is ≥ 2):
  the solids are resolved first, then the sprites and the glass are drawn on top without
  multisampling, depth-tested against the resolved depth. The sprites then cost a
  quarter. Occlusion of a light by an edge in front of it is decided per pixel rather
  than per sample, which is invisible at 2× but slightly steps silhouettes against
  the glow at 1× — hence the default. `split=1` forces it (about a third faster at 1×).
- **Frustum culling of the lights**: the eye never leaves the room, so lights are binned
  by bearing × distance from it (`src/sectors.js`); zoomed-in and panned views skip most
  of the vertex work.

Measured on an Apple M2, night view, full window (frame time on the GPU):
1440×693 at 1×: 10.5 → 7.2 ms (`split=1`: 4.9 ms); 2880×1386 at 2×: 22.5 → 10.9 ms.

What came after v1.0.0 — the light on the pavement and the walls, the glows of the close
lamps, the road in the headlights, the second stream of arrivals and the helicopters —
was held to that budget: frames rendered back to back with a forced GPU sync take 5–6 %
longer than v1.0.0 on the same machine (13.8 → 14.5 ms at 2560×1300 at 1×, 19.7 → 20.9 ms
at 3456×2000 at 2×, headless Chrome). The light map costs one filtered lookup per pixel of ground (the level is
chosen in a branch, with explicit gradients), and the noise that switches the pavement
on with its neighbourhood is only evaluated during the half hour it matters.

### Smooth motion

Two things make moving lights look fast-slow-fast-slow, and both are handled:

- **Where a car is.** A car's position is a closed form of the clock, and every step of
  it is kept smooth and precise in float32 (`src/traffic.js`): phases stay fractions of
  a cycle (a sine of a large argument moves in steps — that alone used to jolt half the
  cars by more than half a metre per frame); what accumulates over the hour is carried in
  wrapping integer arithmetic; traffic waves come in whole numbers per path, so no car is
  pushed past the end of its road and parked there; paths are followed as C¹ curves in
  3D, so the heading and the lane offset never snap at a vertex; cars fade in and out at
  the ends of a path. Frame-to-frame jolt of the median car: 0.7 m → 0.8 cm (the float32
  floor of a 45 km wide scene).
- **When a frame is shown.** A frame that sometimes makes the next display refresh and
  sometimes misses it is shown for uneven lengths of time. `src/pacer.js` measures the
  display's refresh period, draws on every k-th refresh, and watches the share of late
  frames: while too many are late it steps down — 85 % of the resolution, then one more
  refresh per frame at full resolution — and rests on the first level that holds. What
  holds changes with what else the machine is doing (the same M2 at 2560×1290 on a
  70 Hz display made every refresh when idle and half of them when busy: 46 fps with
  every other frame late → a steady 35 fps), so after 30 s of clean running it tries one
  level up again, waiting twice as long after each failed try. The level is remembered
  per window size. The controls panel shows the frame rate and the share of late
  frames; "steady" there (or `pace=0`) turns the pacing off.

Measured as displayed (each car's step on screen between the frames actually shown;
unevenness = standard deviation of the step over its mean, median over the cars in view;
M2, 2560×1233 at 1×, 70 Hz): at a clean 70 fps, 50 % before → 8 %, the largest step
3.4× the mean → 1.3×. With the GPU work doubled: 44 fps with 41 % of the frames off
the beat and 49 % unevenness before → an even 35 fps, none off the beat, 5 %; back at
70 fps and full resolution within 35 s of the load ending. With all eight cores kept
busy by other processes: 40 fps, 34 % off the beat, 82 % before → 30 fps, 19 % off the
beat, 34 % — better, not smooth; in the worst of it nothing holds, and the pacer then
returns to the full rate and stops adapting for a while. Heat alone made no difference:
straight after 14 minutes of that load the machine was back at a clean 70 fps.

## Data and credits

- Map data: © [Overture Maps Foundation](https://overturemaps.org) and
  © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) (ODbL; Overture
  places under CDLA Permissive 2.0). The files in `data/` are derived from them and stay
  under those licenses; the MIT license below covers the code only. Elevation: AWS Terrain Tiles (Mapzen / Terrarium;
  sources include USGS 3DEP, SRTM, GMTED, ETOPO1). See `tools/` and
  `tools/DATA_FORMAT.md` for how `data/` is produced.
- Schiphol: the airfield and its lights © OpenStreetMap contributors (ODbL), the extract is
  in `tools/schiphol/osm/`; building heights around the airport from
  [3DBAG](https://3dbag.nl) (3D geoinformation research group, TU Delft, and 3DGI; CC BY 4.0).
  The piece is independent work, not affiliated with Royal Schiphol Group or LVNL.
- [three.js](https://threejs.org) (MIT).
- The Stahl House, Case Study House #22, by Pierre Koenig (1959–60); the house model here
  is a simplified, approximate homage built on its real footprint.
- Inspiration: Alex Israel's aerial night paintings of Los Angeles; Julius Shulman's 1960
  photograph of the living room at night; David Hockney's LA.

The same credits are shown in the piece itself (press I).

## License

The code is released under the [MIT License](LICENSE). The map data in `data/` and the
vendored three.js keep their own licenses, as listed above.

---

© 2026 Vincent Bruijn
