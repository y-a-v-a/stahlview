#!/usr/bin/env python3
"""Download the Overture Maps features inside the region bbox to tools/.cache/.

Uses anonymous S3 via pyarrow. For every parquet file of a theme the footer is
read, row groups whose bbox statistics intersect the region are selected, those
row groups are read (only the needed columns) and rows are filtered on the
bbox struct. Result: one local parquet per theme in tools/.cache/overture/.

Usage: python3 tools/fetch_overture.py [theme ...]
  themes: segment building building_part place infrastructure land_use   (default: all)
"""
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.fs as pafs
import pyarrow.parquet as pq

from common import CACHE, LAT_MAX, LAT_MIN, LON_MAX, LON_MIN, OVERTURE_BUCKET, OVERTURE_RELEASE

# Slight margin around the lights bbox.
XMIN, XMAX = LON_MIN - 0.01, LON_MAX + 0.01
YMIN, YMAX = LAT_MIN - 0.01, LAT_MAX + 0.01

THEMES = {
    "segment": ("transportation", "segment",
                ["id", "names", "subtype", "class", "subclass", "connectors", "road_flags",
                 "access_restrictions", "routes", "level_rules", "geometry", "bbox"]),
    "building": ("buildings", "building",
                 ["id", "names", "height", "min_height", "num_floors", "is_underground", "subtype",
                  "class", "has_parts", "geometry", "bbox"]),
    "building_part": ("buildings", "building_part",
                      ["id", "names", "height", "min_height", "num_floors", "min_floor", "is_underground",
                       "level", "building_id", "geometry", "bbox"]),
    "place": ("places", "place",
              ["id", "names", "confidence", "basic_category", "taxonomy", "operating_status",
               "geometry", "bbox"]),
    "infrastructure": ("base", "infrastructure",
                       ["id", "names", "subtype", "class", "height", "surface", "source_tags",
                        "geometry", "bbox"]),
    "land_use": ("base", "land_use",
                 ["id", "names", "subtype", "class", "surface", "source_tags", "geometry", "bbox"]),
    # (not used by the Los Angeles pipeline; tools/schiphol/ draws its ground map from it)
    "water": ("base", "water",
              ["id", "names", "subtype", "class", "is_salt", "is_intermittent", "source_tags", "geometry", "bbox"]),
}
DEFAULT_THEMES = ["segment", "building", "building_part", "place", "infrastructure", "land_use"]

OUT = os.path.join(CACHE, "overture")
os.makedirs(OUT, exist_ok=True)


def set_region(lon_min, lon_max, lat_min, lat_max, out_dir):
    """Fetch another region into another cache directory (used by tools/schiphol/)."""
    global XMIN, XMAX, YMIN, YMAX, OUT
    XMIN, XMAX, YMIN, YMAX = lon_min - 0.01, lon_max + 0.01, lat_min - 0.01, lat_max + 0.01
    OUT = out_dir
    os.makedirs(OUT, exist_ok=True)


def s3():
    return pafs.S3FileSystem(anonymous=True, region="us-west-2", connect_timeout=30,
                             request_timeout=120)


def rg_intersects(md, rgi, names):
    rg = md.row_group(rgi)
    st = {}
    for ci in range(rg.num_columns):
        c = rg.column(ci)
        if c.path_in_schema in names:
            s = c.statistics
            if s is None or not s.has_min_max:
                return True
            st[c.path_in_schema] = (s.min, s.max)
    if len(st) < 4:
        return True
    xmin_min = st["bbox.xmin"][0]
    xmax_max = st["bbox.xmax"][1]
    ymin_min = st["bbox.ymin"][0]
    ymax_max = st["bbox.ymax"][1]
    return not (xmin_min > XMAX or xmax_max < XMIN or ymin_min > YMAX or ymax_max < YMIN)


def process_file(path, columns):
    fs = s3()
    for attempt in range(4):
        try:
            pf = pq.ParquetFile(path, filesystem=fs)
            md = pf.metadata
            names = {"bbox.xmin", "bbox.xmax", "bbox.ymin", "bbox.ymax"}
            rgs = [i for i in range(md.num_row_groups) if rg_intersects(md, i, names)]
            if not rgs:
                return None, 0
            cols = [c for c in columns if c in pf.schema_arrow.names]
            tables = []
            for i in rgs:
                t = pf.read_row_group(i, columns=cols)
                b = t.column("bbox")
                m = pc.and_(
                    pc.and_(pc.less_equal(pc.struct_field(b, "xmin"), XMAX),
                            pc.greater_equal(pc.struct_field(b, "xmax"), XMIN)),
                    pc.and_(pc.less_equal(pc.struct_field(b, "ymin"), YMAX),
                            pc.greater_equal(pc.struct_field(b, "ymax"), YMIN)))
                t = t.filter(m)
                if t.num_rows:
                    tables.append(t)
            if not tables:
                return None, len(rgs)
            return pa.concat_tables(tables), len(rgs)
        except Exception as ex:  # transient network errors
            print(f"  retry {attempt} {path}: {ex}", flush=True)
            time.sleep(2 + attempt * 3)
    raise RuntimeError(f"failed {path}")


def fetch(theme):
    th, ty, columns = THEMES[theme]
    out = os.path.join(OUT, f"{theme}.parquet")
    if os.path.exists(out):
        print(f"{theme}: cached ({out})")
        return
    fs = s3()
    prefix = f"{OVERTURE_BUCKET}/release/{OVERTURE_RELEASE}/theme={th}/type={ty}/"
    files = [f.path for f in fs.get_file_info(pafs.FileSelector(prefix)) if f.path.endswith(".parquet")]
    print(f"{theme}: {len(files)} files", flush=True)
    t0 = time.time()
    tables = []
    nrg = 0
    with ThreadPoolExecutor(max_workers=16) as ex:
        for i, (t, k) in enumerate(ex.map(lambda p: process_file(p, columns), files)):
            nrg += k
            if t is not None:
                tables.append(t)
            if (i + 1) % 16 == 0:
                print(f"  {i+1}/{len(files)} files, {nrg} row groups, "
                      f"{sum(x.num_rows for x in tables)} rows, {time.time()-t0:.0f}s", flush=True)
    tab = pa.concat_tables(tables, promote_options="permissive")
    pq.write_table(tab, out + ".tmp", compression="zstd")
    os.replace(out + ".tmp", out)
    print(f"{theme}: {tab.num_rows} rows -> {out} ({time.time()-t0:.0f}s)")


if __name__ == "__main__":
    for th in (sys.argv[1:] or DEFAULT_THEMES):
        fetch(th)
