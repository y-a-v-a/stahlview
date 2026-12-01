# Map-data pipeline

Builds everything in `../data/` (format: [DATA_FORMAT.md](DATA_FORMAT.md)) from
Overture Maps (release pinned in `common.py`) and AWS Terrain Tiles.
Downloads are cached in `tools/.cache/` (gitignored), so reruns are fast and
all randomness is seeded: the same inputs give byte-identical outputs.

## Requirements

Python 3.11+ with `pip install pyarrow shapely scipy numpy pillow`.
Network: anonymous HTTPS to `overturemaps-us-west-2.s3.amazonaws.com` and
`s3.amazonaws.com` (elevation tiles).

## Run

```sh
tools/run_all.sh          # everything, end to end (~3 min with a warm cache, ~5 min cold)
```

or step by step (from `tools/`):

| step | command | output |
|---|---|---|
| 1 | `python3 fetch_overture.py [segment building building_part place infrastructure land_use]` | `.cache/overture/<theme>.parquet` (bbox-filtered via row-group stats; delete a file to refetch) |
| 2 | `python3 find_origin.py` | `.cache/origin.json`: Stahl House footprint, pool, origin |
| 3 | `python3 build_terrain.py` | `data/terrain_{near,mid,far}.bin` |
| 4a | `python3 build_buildings.py` | `data/buildings.bin`, `.cache/building_volumes.npz` (volumes + kind 7/8 points) |
| 4b | `python3 build_lights.py` | `data/lights.bin` (needs 4a) |
| 5 | `python3 build_paths.py` | `data/paths.bin` |
| 6 | `python3 build_meta.py` | `data/meta.json` (merges step outputs, adds landmarks) |
| 7 | `python3 validate.py` | format/sanity checks, `.cache/preview_terrain_*.png` |
| 8 | `python3 preview.py [NAME e0 e1 n0 n1 [px]] [--kinds=7,8] [--nopaths] [--now] [--gain=X] [--dot=N]` | `.cache/preview_NAME.png` top-down render |

Steps 3-5 only need step 2 (the origin); 4b needs 4a; step 6 needs 2-5.
`preview.py ... --bodies` draws the building volumes (filled, shaded by height) under the lights;
`python3 preview_oblique.py` renders a perspective view from the house to check window placement.

## Tuning

Building volume selection (`MID_RADIUS`, `NEAR_RADIUS`, `DEFAULT_H`, dedupe threshold) is at the top of
`build_buildings.py`. Light density knobs live at the top of `build_lights.py` (`P_FLOOR`,
`HOME_BASE_*`, `COMMERCIAL_BASE`, `ROAD_RULES`). Path stitching knobs at the
top of `build_paths.py` (`MAX_TURN`, `NAME_BONUS`, `SPACING`, `MIN_LEN`).
