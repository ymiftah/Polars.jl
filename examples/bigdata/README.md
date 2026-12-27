# Big data with Polars.jl

Established benchmarks and typical pipelines, written with Polars.jl and compared with Python Polars on the same files.

```bash
pip install -r requirements.txt
git clone https://github.com/pola-rs/polars-benchmark && git -C polars-benchmark checkout a252141a && export PDSH=$PWD/polars-benchmark
julia --project=. -e 'using Pkg; Pkg.instantiate()'
./run.sh small             # everything, on up to 10 million rows: a few minutes
./run.sh full timeseries   # one case at the size of the table below
```

It works with the released library. With one of your own, build it with `cargo build --release` for times that mean something.
CI runs everything but `s3` at the small size.

## Result

`./run.sh full` on 2026-12-27 with 4 cores, 15 GB of memory and Julia 1.13.5: the released library of Polars.jl 0.8.0 (Rust Polars 0.55.2)
against Python Polars 1.43.2. **All results are the same**, also with the Polars.jl of this repository at the small size.
`billion` ran with a release build of this repository, as the next release reads CSV files faster: 0.8.0 took 55.5 s. Its times are medians.

| Case | What it does | Rows | Julia | Python |
|---|---|--:|--:|--:|
| `pdsh` | the 22 business queries of [PDS-H](https://github.com/pola-rs/polars-benchmark), with many joins | 60 million order lines | 20.2 s | 22.2 s |
| `dbbench` | the 10 group-bys of [db-benchmark](https://github.com/duckdblabs/db-benchmark) | 100 million, the last 25 million | 23.5 s | 27.4 s |
| | its 5 joins | 10 million on each side | 2.1 s | 2.0 s |
| `billion` | the [one billion row challenge](https://github.com/gunnarmorling/1brc): 15 GB of text | 1 billion | 27.4 s | 22.2 s |
| `timeseries` | last quote before a trade, hourly bars, rolling and running values | 60 million | 9.2 s | 8.6 s |
| `events` | nested JSON logs: lists to rows, sessions, the latest of each | 2 million | 7.1 s | 9.6 s |
| `s3` | Parquet files in a public bucket, without an account | 1 year of weather | 1.6 s | 1.4 s |
| `files` | a folder for each year, and sorting more than fits into memory | 60 million | 38.7 s | |
| `functions` | Julia functions on every row, and large columns in Julia | 60 million | see below | |

PDS-H is derived from TPC-H. These results aren't comparable with published TPC-H results, as they don't follow its rules.

## What to know

- **The next release reads large CSV files about as fast as Python, the released 0.8.0 at less than half that speed.** 250 million rows of
  `billion`, which fit into memory, took 5.1 s against 4.7 s in Python and 12.0 s with 0.8.0. The whole billion doesn't fit, so the disk counts too:
  between 22 and 33 s, against 21 to 23 s in Python. Parquet is faster still: `sink_parquet(scan_csv(…), …)` converts a file.
- **`sort` needs the whole table in memory**, in Python too. 60 million rows of 16 columns were too much for 15 GB, and the process was
  killed. `files.jl` writes a folder for each year and sorts one after the other, with 5 GB.
- **Make a `Vector` of a column before a loop over it.** `sum(df["x"])` reads one value at a time: 9.4 s for 60 million, against 0.5 s for
  `collect(df["x"])`. Better still, let Polars do it: `select(df, sum(col("x")))`.
- **Julia functions are fast enough for large data**: over 60 million rows, `map_batches` took 0.9 s and `map_elements` 0.4 s on numbers and
  2.0 s on text. An expression took 0.4 s.
- **A Julia integer makes small integer columns Int64.** `col("x") + 1` on an Int16 column gives Int64, where Python keeps Int16. With
  `Int16(1)` it stays small. A query with many such sums took 0.2 s instead of 0.8 s.

Files with the queries of others: `pdsh.jl` is under the Apache License 2.0 ([LICENSE-APACHE](LICENSE-APACHE)), and `dbbench.jl`, `dbbench.py`
and `data_dbbench.py` under the [Mozilla Public License 2.0](https://mozilla.org/MPL/2.0/).
