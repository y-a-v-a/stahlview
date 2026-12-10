# For agents (and people) working on this repository

There are two versions of the same piece: the web version (`src/`, three.js) and the native
macOS version (`native/`, Swift and Metal). They are meant to show the same picture and
offer the same features. The web version usually leads.

## Keeping the two in step

`parity/features.json` maps every source file of both versions to a feature, and records
the state each file was in when the two sides of that feature last agreed.

    node parity/parity.mjs            # what is out of step? exit 1 if anything is
    node parity/parity.mjs diff <id>  # what changed in that feature since they agreed
    node parity/parity.mjs sync <id>  # record that they agree again
    node parity/parity.mjs list       # the whole map, with tests and notes

The rule: **leave every change with `node parity/parity.mjs` reporting agreement.**

1. Run the check before you start (it tells you about work someone left undone) and after
   you change anything under `src/`, `index.html` or `native/Sources/`.
2. For each feature it names, read `diff <id>` and make the same change on the other side.
   The feature's entry names the counterpart files, the tests, and anything odd about it.
3. Prove it (below), then `sync <id>` and commit `parity/features.json` with the change.
4. A new source file must go into a feature in `parity/features.json`. A new feature gets
   an entry of its own with files on both sides — or, if it truly belongs to one side only,
   an `"only"` with the reason.

`sync` is a statement that the two sides agree. Don't run it to silence the check. If you
are asked to change one side only and leave the other for later, don't sync: the open item
is the record of that debt. The `parity` workflow runs the same check on every pull request
and on `main`, so the debt shows there as a failed check until the other side follows.

## Proving it

- **Numbers.** The native tests compare the Swift ports with the output of the web modules
  themselves, run in node on `data/`. `parity/reference/night-additions.mjs` is the worked
  example (how to load the modules, what to hash); regenerate the constants in the matching
  test when the web module changes. Then `cd native && swift test`.
- **Pictures.** Same moment, same size, both versions, compared cell by cell:

      PORT=8023 node server.mjs      # then open, in a 2560×1289 canvas:
      # http://localhost:8023/?t=1&paused=1&time=12&ui=0&pace=0&auto=0&sway=0&grain=0
      cd native && swift build -c release
      .build/release/StahlView --snapshot native.png --size 2560x1289 --t 1 --time 12 --no-grain
      .build/release/StahlView --compare web.png native.png

  Save the web frame from the canvas (`canvas.toBlob` inside a double
  `requestAnimationFrame`). A good port differs by less than 1 of 255 at night and 2 at dusk.
  URL parameters and flags correspond one to one (`?heading=163&fov=14` ↔
  `--heading 163 --fov 14`, `?house=0` ↔ `--no-house`).

## Conventions that make porting mechanical

- `src/config.js` and `native/Sources/StahlCore/Config.swift` use the same names and values.
- One web module ↔ one Swift file in `StahlCore`, function for function, except shaders:
  all native scene shaders live in `native/Sources/StahlRender/ShaderSourceScene.swift`,
  and the uniform block in `Globals.swift` must list its fields in the same order as the
  shader struct (a test checks it).
- Arithmetic follows JavaScript: doubles while computing, rounded to float32 where the web
  version stores into a Float32Array. That is what makes buffers come out bit for bit.
