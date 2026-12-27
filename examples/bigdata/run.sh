#!/bin/bash
# run.sh [small|full] [case...]: makes the data of each case (once), runs it in Julia and in Python, and compares the results.
# JULIA and PYTHON choose the programs. PDSH is the folder of a clone of polars-benchmark, which the pdsh case needs.
# full needs 15 GB of memory and up to 25 GB of disk for a case; delete build/full after it.
cd "$(dirname "$0")"; here=$PWD; size=${1:-small}; [ $# = 0 ] || shift
case $size in small) scale=0.1 ;; full) scale=10 ;; *) echo "small or full?"; exit 1 ;; esac
[ $# = 0 ] && set -- pdsh files functions dbbench billion timeseries events s3
mkdir -p build/$size; cd build/$size; rm -rf out
export PYTHONPATH=$here PYTHONDONTWRITEBYTECODE=1
run_julia() { "${JULIA:-julia}" -t2 --startup-file=no --project="$here" "$here/$1.jl" "${@:2}"; }
run_python() { "${PYTHON:-python3}" "$here/$1.py" "${@:2}"; }
fetch() { [ -s ../stations.csv ] || curl -fsSo ../stations.csv https://raw.githubusercontent.com/gunnarmorling/1brc/db064194be375edc02d6dbcd21268ad40f7e2869/data/weather_stations.csv; }
make_data() {
    case $1 in
        tpch) "${TPCHGEN:-tpchgen-cli}" parquet -s $scale --output-dir=tpch_raw > /dev/null && run_julia decimals && rm -r tpch_raw ;;
        dbbench) run_python data_dbbench $size ;;
        billion) fetch && run_python data billion $size ;;
        timeseries | events) run_python data $1 $size ;;
    esac
}
data() {
    local set=$1; case $1 in pdsh | files | functions) set=tpch ;; s3) return ;; esac
    [ -e $set.made ] || { echo "== $1: data"; make_data $set && touch $set.made; }
}
failed=0
for name in "$@"; do
    data $name || { failed=1; continue; }
    arguments=(); [ $name = pdsh ] && arguments=($scale)
    echo "== $name: Julia"; run_julia $name "${arguments[@]}" || failed=1
    [ -e "$here/$name.py" ] || continue # files and functions check their results themselves
    [ $name = pdsh ] && arguments+=("${PDSH:?is not set to the clone of polars-benchmark}")
    echo "== $name: Python"; run_python $name "${arguments[@]}" || failed=1
done
[ -d out ] && { echo "== The results of Julia, compared with those of Python"; run_python compare || failed=1; }
exit $failed
