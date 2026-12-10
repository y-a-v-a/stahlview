# Stahl View, native

The same piece as the web version in the repository root — dusk over Los Angeles from the
living room of Case Study House Nº 22 — rebuilt as a macOS app in Swift and Metal. It reads
the same files in `data/` and draws the same picture: compared cell by cell with frames
grabbed from the web version at the same size and moment, it differs by less than two of
255 levels at dusk and 0.2 at night.

## Run

    cd native
    swift run -c release StahlView            # a window; F for full screen
    scripts/build-app.sh                      # → native/build/Stahl View.app (data and icon inside)

Requires macOS 14 and the Swift toolchain (Xcode or the command line tools). No other
dependencies.

| | |
|---|---|
| drag | look around |
| scroll, pinch | zoom |
| the hairline | scrub through dusk |
| space, R | pause, replay |
| − + | slower, faster (down to real time) |
| D | slow drift of the gaze |
| H, B | house, building bodies |
| L | reflections of the lamps on streets and walls |
| C, I | controls, credits |
| F, esc | full screen |
| S | save a 4K still |

The display is kept awake while the app runs; the interface and the cursor disappear when
you sit still. Drift, speed, the toggles and full screen are remembered.

Command line flags mirror the web version's URL parameters (`--t 0.6 --paused --heading 200
--fov 24 --drift --no-house --no-reflections --no-helicopters --no-police --fullscreen` …; see `Sources/StahlView/Arguments.swift`), plus:

    StahlView --snapshot out.png --size 3840x2160 --t 0.7     # a still, no window
    StahlView --benchmark 300 --size 2560x1440 --t 1          # GPU time per frame

## How it is built

Metal, directly. SceneKit is in maintenance and RealityKit has no place for 700 000 point
sprites with their own vertex shader; this scene is a handful of custom shaders, which is
what Metal is for.

- `StahlCore` — no graphics: configuration, data decoding, the sunset timeline, the camera,
  and the geometry builders (terrain, lights, buildings, traffic, aircraft, helicopters,
  stars, house) and the light map.
  Each is tested against the JavaScript it was ported from, on the real data; the light,
  building and traffic buffers and the light map come out byte for byte the same.
- `StahlRender` — the renderer. The whole scene goes into one 4× multisampled HDR pass with
  reversed floating-point depth (memoryless, resolved once), then a 7-level bloom and the
  filmic tone map. Terrain chunks and light bins are culled against the frustum. Shaders
  are Metal Shading Language, compiled at launch, so there is no build step beyond
  `swift build`.
- The night's finer points follow the web version: the lamps are baked at launch into three
  nested maps of the light they throw on the ground (about a second, on all cores), which
  the terrain and the buildings read, so streets and facades glow faintly under them; lamps
  and cars close under the house get a soft halo, cars a pool of light on the road; two
  streams of arrivals descend side by side into LAX; two helicopters are out, one
  circling with a searchlight, one flying its circuit over the basin; and now and then a
  police car runs a boulevard, red and blue, the street flashing with it.
- `StahlView` — the app: an AppKit window, a display link, input, the interface in SwiftUI.

Frames are timed by when they reach the glass. If the display's refresh cannot be held, a
governor draws on every second refresh or at 85 % resolution rather than stutter, and climbs
back when it can ("steady" in the controls).

On an Apple M2 the night view takes about 10 ms of GPU time at 2560×1440 — 70 fps on a 70 Hz
display, with room to spare.

One deliberate oddity: the web version configures a per-channel extinction of the city
lights with distance but never applies it, and everything else was tuned by eye against
that picture. The native version matches it; `--extinction` turns the reddening on.

    swift test          # 115 tests; the renderer tests need a Metal device and ../data
