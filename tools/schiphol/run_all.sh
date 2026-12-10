#!/bin/sh
# Everything in data/schiphol/, end to end. PYTHON=tools/.venv/bin/python tools/schiphol/run_all.sh
set -e
cd "$(dirname "$0")"
PY="${PYTHON:-python3}"
"$PY" fetch.py              # Overture themes for the region        -> ../.cache/schiphol/overture/
[ -f osm/schiphol_aeroway.json.gz ] || "$PY" fetch_osm.py   # the airfield from OpenStreetMap (kept in the repository)
"$PY" find_tower.py         # the origin: the control tower
"$PY" fetch_3dbag.py        # roof heights around the field
"$PY" build_terrain.py
"$PY" build_ground.py
"$PY" build_buildings.py
"$PY" build_lights.py
"$PY" build_paths.py
"$PY" build_airport.py
"$PY" build_meta.py
