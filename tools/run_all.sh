#!/usr/bin/env bash
# Rebuild everything in data/ from scratch (downloads are cached in tools/.cache/).
set -euo pipefail
cd "$(dirname "$0")"
python3 fetch_overture.py          # Overture GeoParquet -> .cache/overture/*.parquet (skips cached themes)
python3 find_origin.py             # Stahl House footprint + pool -> .cache/origin.json
python3 build_terrain.py           # terrarium tiles -> data/terrain_{near,mid,far}.bin
python3 build_buildings.py         # -> data/buildings.bin (+ window/beacon points for build_lights)
python3 build_lights.py            # -> data/lights.bin
python3 build_paths.py             # -> data/paths.bin
python3 build_meta.py              # -> data/meta.json (incl. landmarks)
python3 validate.py                # format + sanity checks, terrain previews
python3 preview.py                 # .cache/preview_full.png
