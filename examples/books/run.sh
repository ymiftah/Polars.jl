#!/bin/bash
# run.sh [chapter...]: runs the Julia ports (all of them by default) and compares them with Python Polars.
# JULIA and PYTHON choose the programs; PYTHON needs the packages of requirements.txt.
cd "$(dirname "$0")"; [ $# = 0 ] && set -- $(basename -s .jl port/*.jl)
for n in "$@"; do "${JULIA:-julia}" -t2 --startup-file=no --project=. harness.jl "$n" > "build/jl/$n.log" 2>&1; grep -a "^ERROR" "build/jl/$n.log"; done
"${PYTHON:-python3}" compare.py "$@"
