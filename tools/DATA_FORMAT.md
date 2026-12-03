# Data format

All files live in `data/` and are produced by the pipeline in `tools/`. The
renderer only ever reads these files; it never talks to a map service.

Everything is little-endian. All positions are in a local tangent frame
centered on the Stahl House (origin), in meters:

```
e = (lon - lon0) * cos(lat0) * R * PI / 180     // east
n = (lat - lat0) * R * PI / 180                 // north
R = 6371008.8
```

The renderer maps this to three.js as `x = e, y = up, z = -n`.

## data/meta.json

```jsonc
{
  "origin": { "lat": 34.1004, "lon": -118.3702, "groundElevation": 240.0 }, // verified house location, DEM elevation (m)
  "house": {
    "footprint": [[e, n], ...],      // real building footprint polygon, local meters (from Overture buildings)
    "source": "overture id ..."
  },
  "source": { "overtureRelease": "2026-xx-xx.x", "dem": "AWS Terrain Tiles (terrarium)", "generated": "ISO date" },
  "lights": {
    "file": "lights.bin", "count": 0, "stride": 8,
    "bounds": { "eMin": 0, "eMax": 0, "nMin": 0, "nMax": 0 },   // quantization bounds, meters
    "kinds": { "0": "street_residential", "...": "..." },
    "countsByKind": { "0": 0 }
  },
  "paths": { "file": "paths.bin", "count": 0, "points": 0, "bounds": { /* same shape as lights.bounds */ } },
  "terrain": {
    "near": { "file": "terrain_near.bin", "width": 0, "height": 0, "eMin": 0, "eMax": 0, "nMin": 0, "nMax": 0 },
    "mid":  { /* same */ },
    "far":  { /* same */ },
    "encoding": "u16: elevation_m = v / 20 - 200"
  },
  "landmarks": [ { "name": "US Bank Tower", "e": 0, "n": 0, "height": 310 } ]   // best effort, for debugging/labels
}
```

## data/lights.bin

`count` records of 8 bytes, globally shuffled with a seeded RNG so that **any
prefix is a uniform random subsample** (the renderer uses this for LOD).

| offset | type | field | meaning |
|---|---|---|---|
| 0 | u16 | xq | `e = eMin + xq / 65535 * (eMax - eMin)` |
| 2 | u16 | zq | `n = nMin + zq / 65535 * (nMax - nMin)` |
| 4 | u16 | h  | height above local ground, decimeters (street lights ~80-120, windows = floor height) |
| 6 | u8  | kind | see below |
| 7 | u8  | weight | brightness compensation for distance decimation, `w = weight / 16` (16 = 1.0) |

Kinds:

| kind | name | source |
|---|---|---|
| 0 | street_residential | lights sampled along residential / unclassified / living_street |
| 1 | street_tertiary | sampled along tertiary |
| 2 | street_secondary | sampled along secondary |
| 3 | street_primary | sampled along primary |
| 4 | street_trunk | sampled along non-freeway trunk |
| 5 | freeway_fixture | sparse fixtures along motorway_link / interchanges (freeways themselves are lit by traffic, see paths) |
| 6 | commercial | Overture places (shops, restaurants, gas stations ...) |
| 7 | window_tower | lit windows on facades of tall buildings (height >= 20 m), only facades facing the origin |
| 8 | beacon | red aviation beacon on roofs of buildings >= 100 m |
| 9 | signal | traffic signal at intersections of major roads (secondary and up) |
| 10 | home | porch / window light at a (decimated) building centroid |
| 11 | service | lights along service roads, parking aisles, alleys |
| 12 | runway | airport runway edge lights |
| 13 | taxiway | airport taxiway lights (blue in reality) |
| 14 | apron | airport apron / terminal floodlights |
| 15 | port | port / heavy industrial yard floodlights (Port of LA / Long Beach, refineries) |
| 16 | sports | stadium / sports field floodlights |

Kinds 12-16 are best effort; absent kinds simply have a count of 0.

## data/paths.bin

Traffic paths: stitched centerlines that moving car lights travel along.

```
u32 pathCount
repeat pathCount:
  u8  class      // 0 motorway, 1 trunk, 2 primary, 3 secondary
  u8  flags      // bit0: oneway (travel direction = point order). If 0, traffic flows both ways.
  u16 n          // number of points (>= 2)
  n * { u16 xq, u16 zq }   // quantized with paths.bounds, resampled at ~30 m spacing
```

## data/terrain_*.bin

Row-major `width * height` u16 heightmaps, `elevation_m = v / 20 - 200`.
Row 0 is the **north** edge (n = nMax), column 0 is the **west** edge (e = eMin).
Sample centers: pixel (i, j) is at `e = eMin + (i + 0.5) / width * (eMax - eMin)`,
`n = nMax - (j + 0.5) / height * (nMax - nMin)`.

Ocean is elevation <= 0 (the DEM includes bathymetry, so the sea is negative).

- `near`: ~5 km square around the house at ~15 m / px (foreground hillside)
- `mid`: the full lights bounding box at ~60 m / px
- `far`: lat 33.2..34.2, lon -119.0..-117.5 at ~250 m / px (distant silhouettes: Palos Verdes, Catalina, Santa Ana Mountains)

## Additions made by the pipeline (all additive; nothing above changed)

- `house.pool`: optional polygon `[[e, n], ...]` of the swimming pool (Overture
  base/water `swimming_pool` touching the footprint), plus `house.poolSource`.
- `terrain.{near,mid,far}` also carry `zoom` (terrarium zoom sampled) and
  `metersPerPixel`.
- `paths` also carries `spacing` (m) and `statsByClass` (`"class/oneway"` ->
  paths / points / km). `paths.bounds` is computed from the path points and is
  not identical to `lights.bounds`; always dequantize each file with its own
  bounds.
- `lights.bounds.nMax` is the north cutoff (+300 m): nothing behind the viewer
  is emitted. The same cutoff clips `paths`.
- `landmarks[]`: `height` (structure height, m) is present only where known;
  every entry also has `elevation` (DEM ground elevation, m) and `lat`/`lon`.
- Terrarium tiles at z >= 11 store the sea as exactly 0 m; `near`/`mid`
  substitute z10 bathymetry (clamped to <= -1 m) there, so "ocean <= 0" holds
  with the coast at ~0..1 m.

## data/buildings.bin (building bodies)

Solid volumes for buildings, so the renderer can draw dark masses that occlude
the lights behind them and give tower windows something to sit on.
`meta.buildings = { file, count, vertices, bounds: {eMin,eMax,nMin,nMax} }`.

```
u32 count
repeat count:
  u16 n            // number of footprint vertices (ring, not closed, counter-clockwise seen from above)
  u16 top          // top height above local ground, decimeters
  u16 base         // bottom height above local ground, decimeters (0 for whole buildings; > 0 for upper building parts)
  u16 flags        // bit0: has window lights (kind 7) generated from this volume
  n * { u16 xq, u16 zq }   // quantized with meta.buildings.bounds (same scheme as lights)
```

Volumes are either whole buildings or Overture building parts (when a building
has parts, its parts replace the whole outline). Window lights (kind 7) are
generated from exactly these volumes, on facades facing the origin.

### buildings.bin: pipeline notes (additive)

- `meta.buildings` also carries `countsBySet` (volumes from: buildings >= 20 m,
  12-20 m mid-rise within `radii.midrise`, all buildings within `radii.near`),
  `withWindows`, `parts` (building_part usage stats) and `radii`.
- Rings: simple, CCW, not closed, >= 3 vertices, area >= 20 m² as dequantized
  with the formula above (validity is checked on the dequantized u16 values).
  Exterior ring only (courtyards filled). Volumes are clipped to the lights
  region by centroid, so a few vertices can lie slightly beyond
  `lights.bounds.nMax`; `buildings.bounds` covers all of them.
- Parts of one building may overlap (e.g. US Bank Tower's stepped crown is
  stacked parts all with base 0); different buildings never overlap by > 70 %.
- The Stahl House itself is not in buildings.bin (it is `meta.house`).
- Window lights (kind 7) are on the facade plane, 0.3 m outward, but both
  files are u16-quantized over ~53 km x 44 km (steps ~0.81 m in e, ~0.68 m in
  n), so a window can end up to ~0.4 m inside its own wall. Pull window points
  toward the eye by >= ~0.6 m (or depth-bias them) when testing against bodies.
- Commercial (6) and home (10) lights that fell inside a volume (between its
  base and top) are moved onto the nearest facade (+0.3 m outward) and capped
  below the roof, so the bodies don't swallow them.

## Schiphol (`data/schiphol/`)

The second piece uses the same files with these additions. A renderer that does not know
them can still draw the data set: the extra light kinds and bytes are simply more of the same.

- `meta.origin` is the control tower: `groundElevation` 0, `towerHeight` (m). There is no `house`.
- `lights.bounds` and `paths.bounds` are the whole square around the tower (no north cutoff).
- `lights.stride` is **10**: each record has two more bytes, `group` and `phase`. Both are 0
  for ordinary lights. For an airfield light, `(group − 1) / 254` is its place in the order
  in which the field is switched on (0 first, 1 last), and `(phase − 1) / 254` its phase: the
  position of a sequenced flasher in its run, which lamp of a pair of guard lights it is.
  `weight` of an airfield light already includes how much of its beam reaches the tower.
- Light kinds beyond 16:

  | kind | | colour |
  |---|---|---|
  | 12 | runway edge | white |
  | 13 | taxiway edge | blue |
  | 14 | apron floodlight (three to a mast) | white, some sodium |
  | 17 | taxiway centre line | green |
  | 18 | taxiway centre line on a runway exit | yellow |
  | 19 | runway centre line, touchdown zone | white |
  | 20 | approach lights | white |
  | 21 | runway end, approach side rows, the red of a centre line's last 900 m | red |
  | 22 | threshold | green |
  | 23 | runway guard lights (flashing in turn) | yellow |
  | 24 | PAPI | red and white |
  | 25 | stand displays and lamps | amber, white |
  | 26 | greenhouse under assimilation lighting | sodium, pink |
  | 27 | sequenced flasher of an approach system | white |
  | 28 | obstacle light (masts, tall buildings) | red |
  | 29 | stop bar | red |

- `terrain_*.bin` are level ground at 0 m (value 4000).
- `meta.ground.{near,far}`: two RGB images (`file`, `size`, `eMin`…`nMax`), row 0 = north.
  R water, G pavement (0 grass, ~110 asphalt, ~220 concrete), B white paint (`near` only).
  `near` is the airfield at 2 m per texel, `far` the whole square.
- `buildings.bin` flags: bit 0 has window lights (kind 7 points) · bit 1 lit windows drawn on
  the facade · bit 2 glazed from end to end (terminal, piers) · bit 3 glass roof (greenhouse)
  · bit 4 open decks (car park).
- `meta.airport.file` → `airport.json`:
  `nodes` `[e, n]` · `edges` `[a, b, kind]` (0 taxiway, 1 taxilane, 2 stand lead-in line,
  3 runway centre line) · `runways` (`ref`, `width`, `length`, `a`, `axis`, `ends[]` with
  `des`, `thr`, `pav`, `hdg`; `nodes` and `exits` as `[node, metres from a]`) · `stands`
  (`ref`, `path` of nodes from the taxilane to the nose position, `length`) · `holds`
  (node → runway) · `service` (apron service roads as flat `[e, n, …]` polylines).

