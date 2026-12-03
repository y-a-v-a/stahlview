# Schiphol: the map-data pipeline

Builds everything in `../../data/schiphol/` — the second piece, Schiphol from its control
tower (`schiphol.html`). It follows the Los Angeles pipeline one folder up and shares its
helpers and its file formats ([DATA_FORMAT.md](../DATA_FORMAT.md), section *Schiphol*); what
is different here is the airfield, which comes from OpenStreetMap light by light.

The frame is local metres around the tower of Schiphol-Centrum (52.3075° N, 4.7624° E):
22 km in every direction, since the view turns all the way round.

## Sources

| what | from | licence |
|---|---|---|
| roads, buildings, places, land use, water | Overture Maps (release pinned in `../common.py`) | ODbL / CDLA Permissive 2.0 |
| the airfield: runways, taxiways, aprons, stands, holding positions, 10 127 mapped lights, 190 floodlight masts, the tower | OpenStreetMap via Overpass (`aeroway=*`, masts and towers); the extract is kept in `osm/` so a build does not depend on a public server | ODbL |
| roof heights within 4.6 km of the tower | 3DBAG (TU Delft 3D geoinformation, 3DGI), WFS, LoD 1.2 | CC BY 4.0 |

The polder is flat and lies a few metres below the sea; no elevation model is used.

## Run

Python 3.11+ with `pyarrow shapely scipy numpy pillow` (the same as the Los Angeles pipeline).

```sh
tools/schiphol/run_all.sh
```

or step by step, from this folder:

| step | command | output |
|---|---|---|
| 1 | `fetch.py` | `../.cache/schiphol/overture/<theme>.parquet` |
| 2 | `fetch_osm.py` | `osm/schiphol_aeroway.json.gz` (committed; delete to refetch) |
| 3 | `find_tower.py` | `.cache/schiphol/origin.json` |
| 4 | `fetch_3dbag.py` | `.cache/schiphol/3dbag.npz` |
| 5 | `build_terrain.py` | `terrain_{near,mid,far}.bin`: level ground, in the format the renderer expects |
| 6 | `build_ground.py` | `ground_{near,far}.png`: water, pavement and runway paint, for the terrain shader |
| 7 | `build_buildings.py` | `buildings.bin`, with flags for glazed terminals, lit facades, parking decks, greenhouses |
| 8 | `build_lights.py` | `lights.bin` (needs 7): the land, the airfield, the aprons, greenhouses, harbour, pitches |
| 9 | `build_paths.py` | `paths.bin`: the roads the traffic runs on |
| 10 | `build_airport.py` | `airport.json`: the taxi network, runways, stands and service roads the aircraft and vehicles use |
| 11 | `build_meta.py` | `meta.json` |

All randomness is seeded (`region.SEED`); the same inputs give the same files.

## The airfield (`airfield.py`)

`Airfield` reads the OpenStreetMap extract and turns it into what the other steps need:
the six runways with their thresholds, the taxiway graph, aprons, stands, masts — and the
table of airfield lights. A light that is mapped is used where it is mapped (edge, centre
line, touchdown zone, approach, stop bars, PAPI: ten thousand of them). What is not mapped
is filled in to the ICAO Annex 14 patterns: missing runway edge and centre-line lights, the
approach systems of runways that have none drawn, taxiway centre lines at 15 – 30 m, guard
lights at the holding positions, stand displays.

Each light carries three things beyond its position:

- how much of its beam the tower gets (`beam()`): runway and approach lights shine along
  the runway, so from the side they are a fraction of what a pilot sees;
- its place in the order in which the field is switched on as the light goes (by runway
  and by system: `SWITCH`);
- a phase, for the lights that flash: the sequenced flashers that run in to the threshold,
  the alternating guard lights.

## Tuning

`build_lights.py`: `D_NEAR`, `P_FLOOR`, `HOME_BASE_*` (how the land thins out with distance);
the share of greenhouses lit is in `homes_and_greenhouses`. `build_buildings.py`: which
classes get lit windows (`LIT_CLASSES`), what counts as a terminal. `build_ground.py`: the
two map boxes and the widths of canals and roads. Everything about how it looks is in
`src/config.schiphol.js`.
