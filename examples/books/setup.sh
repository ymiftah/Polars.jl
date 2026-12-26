#!/bin/bash
# setup.sh <guide clone> <cookbook clone> [python]: prepares build/ and makes the Python references.
#   git clone https://github.com/jeroenjanssens/python-polars-the-definitive-guide
#   git clone https://github.com/PacktPublishing/Polars-Cookbook
# Needs a Python with requirements.txt, about 3 GB of disk, and 8 GB of memory for g18. The clones are only read.
set -e
cd "$(dirname "$0")"; G=$(realpath "$1"); C=$(realpath "$2"); PY=$(command -v "${3:-python3}")
mkdir -p build/{ref,refadj,jl,work}
$PY extract.py "$G" "$C"
[ -d build/cookbook ] || { cp -r "$C" build/cookbook; rm -rf build/cookbook/.git; }
mkdir -p build/cookbook/data/output/jl
# Links to the book's data, so that new files don't end up in the clone. Chapter 1 writes over the trips that chapter 16 reads,
# so it gets a folder of its own.
[ -d build/work/data ] || cp -rs "$G/data" build/work/data
for i in $(seq -w 1 18); do mkdir -p build/work/g$i/out; [ $i = 01 ] || ln -sfn ../data build/work/g$i/data; done
mkdir -p build/work/g01/data/citibike; cp "$G/data/citibike/nyc-neighborhoods.geojson" build/work/g01/data/citibike
# The trips of chapter 1 aren't in the book's repository: the cell downloads them.
if [ ! -e build/work/g01/data/citibike/202403-citibike-tripdata.csv ]; then
    curl -fsSo build/trips.zip https://s3.amazonaws.com/tripdata/202403-citibike-tripdata.zip
    unzip -qo build/trips.zip "*.csv" -x "*/*" -d build/work/g01/data/citibike; rm build/trips.zip
fi
# Random and packaged data, the same for both languages
$PY - <<'P'
import numpy as np, polars as pl, plotly.data
rng = np.random.default_rng(1729); rng.random(); o = "build/work/g08/out/"
pl.DataFrame({"x": rng.normal(loc=5, scale=3, size=1_000_000)}).write_parquet(o + "normal.parquet")
pl.DataFrame({"x": rng.integers(low=0, high=10_000, size=1_729)}).write_parquet(o + "ints.parquet")
pl.DataFrame({"x": rng.integers(low=0, high=10_000, size=10_000_000)}).write_parquet(o + "large.parquet")
pl.from_pandas(plotly.data.iris()).write_csv("build/work/iris.csv")
P
refs() { for n in "$@"; do $PY runref.py $n 2> /dev/null; done; }
refs $(seq -f 'c%02g' 1 12) &
refs g{02..05} g{07..17} &
wait
refs g01 g06 g18 # one at a time, for the memory
export ADJ=1; refs c02 c07 c08 g13
