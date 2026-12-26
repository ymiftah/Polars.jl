# Two Polars books in Polars.jl

The code of two books about Polars for Python, written again with Polars.jl, to see which everyday uses it supports:

- **g01–g18**: [Python Polars: The Definitive Guide](https://github.com/jeroenjanssens/python-polars-the-definitive-guide),
  18 chapters, 514 code cells
- **c01–c12**: [Polars Cookbook](https://github.com/PacktPublishing/Polars-Cookbook), 12 chapters, 538 code cells

`port/<chapter>.jl` holds a chapter. Each call names the cell that it follows, as in `check("g04-05", df)`: chapter 4, code cell 5.
The original cells run in Python Polars 1.43.2, and every table is compared with it: values, types, columns and row order.

## Result

Run on 2026-12-26 with Polars.jl 0.8.0 (Rust Polars 0.55.2) and Julia 1.13.5.

| Cells | |
|--:|---|
| 1,052 | in both books |
| 116 | left out: plotting, pandas and other packages, cloud services, shell commands |
| **936** | **about Polars** |
| 777 (83 %) | work with what Polars.jl has |
| 120 (13 %) | work another way, which ran here; the port says how |
| 39 (4 %) | have no alternative that was tested |

No cell crashed Julia. Of the tables and values that Python also gives, none has wrong numbers. These differ:

- `describe` returns its statistics as text (c03-07, c04-08).
- Random samples and an estimate against an exact count (g08-25, g08-31, g11-23), a tie at the end of a top 10 (g13-12), and
  the categories that a column could have against those it has (g12-13).
- 32 cells, nearly all in c07, match after a change to the Python side: they show the first rows of a `group_by` whose order isn't
  defined, need more rows to find the types of a file, or mark a column as sorted that isn't (`Adj` in `runref.py`).
- c08-18 should fail: see `pivot` below.

Where a default differs from Python's (see below), the port passes the argument, so those cells count as the same.

14 cells give the same values with other types, such as Int64 for Int32. About 160 cells only define something, print or write a file. They ran, but there's no result to compare.

## Behaviour that can surprise

- `pivot` with several values for one cell keeps the first without a word. Python raises an error; `agg = Polars.item(element())` does too.
- `sort` of a frame puts missing values last, and `sort` of an expression puts them first. Python puts them first in both.
- `rank` defaults to `:dense` and `ewm_mean` to `ignore_nulls = true`, as in Rust. Python has `average` and `False`.
- `map_elements` turns the whole column into Julia values first. A point and a polygon in each of 670,000 rows needed over 8 GB,
  against 2 GB in Polars (g01-18).
- `join_asof` takes no numeric tolerance. `tolerance = "1i"` on integers ends in "internal panic in polars", caught as an error.
- `Strings.strip_chars(col("x"))` returns a function, not an expression. Write `Strings.strip_chars(col("x"), lit(missing))`.
- `sum("x")`, `max("x")` and `first("x")` with the name of a column fail with an error about characters or methods.

## What is missing, by how much it gets in the way

**Every day**

- Types for some columns of a CSV (`schema_overrides`). Without it, a file whose ids look like numbers at first can only be read by
  looking at all of it (`infer_schema_length = nothing`); with `try_parse_dates` that took 26 s for 300,000 rows,
  against 0.4 s in Python with the types given.
  Column names for a file without a header, and encodings other than UTF-8.
- `group_by` on a `DataFrame` (only `lazy(df)` has it), its shortcuts (`sum`, `head`, `len`), and going through the groups:
  `partition_by`, `map_groups`, `for (name, group) in …`.
- `!` and `~` on an expression or a selector; `not(…)` works on expressions. Selectors in arithmetic or aggregations need
  `Selectors.as_expr`.
- One name where a list is expected (`drop(df, "a")`), several columns in one `col("a", "b")`, several conditions in `filter`,
  `when` without `otherwise`, and new columns as keywords (`select(df; y = …)`).
- `DataFrame` versions of `sample`, `gather_every`, `is_duplicated`, `is_unique` and `n_unique`; `hstack` of two frames; `rename` with a function.
- `infer_schema_length` for `read_json`, which its own error message recommends.

**Data in and out**

- Delta Lake and Iceberg. Reading the Parquet files of a Delta table directly also reads replaced rows: 684 instead of 171 here.
- Excel, databases, Avro and DuckDB have no functions of their own, but XLSX.jl, SQLite.jl, Avro.jl and DuckDB.jl work with
  `DataFrame(…)` and give the same results (c02, c10, g06). Other databases weren't tested.
- Reading from memory (`IOBuffer`), and JSON held in a text column (`json_decode`, `json_path_match`).

**Types**

- Enum, and the functions of Categorical. Decimal and Array columns can't be read into Julia.

**Functions**

- Expressions: `mode`, `hash`, `approx_n_unique`, `search_sorted`, `unique_counts`, `repeat_by`, `arg_true`, `rolling`, `rolling_map`,
  `contains_any`, `to_time`, `to_titlecase`, `int_ranges`, `datetime_ranges`, `len` of a column.
- Frames: `align_frames`, `concat` with `align`, `unstack`, `collect_all`, `estimated_size`, `glimpse`, `profile`, `set_sorted`.
- Tools: settings for how tables print, a picture of a query plan (`explain` gives text), `assert_frame_equal`.

The cloud chapter (c11) needs accounts, so its cells weren't run.

## Run it

```bash
git clone https://github.com/jeroenjanssens/python-polars-the-definitive-guide
git clone https://github.com/PacktPublishing/Polars-Cookbook
pip install -r requirements.txt
julia --project=. -e 'using Pkg; Pkg.instantiate()'
./setup.sh <guide clone> <cookbook clone>   # makes the Python results in build/, about 3 minutes
./run.sh                                    # all chapters, or ./run.sh g04 c02
```

`setup.sh` also downloads the bike trips of chapter g01. The Rust plugin of that chapter is replaced by the same formulas in
`support/polars_geo.py`. `run.sh` prints every cell that isn't plainly the same, and keeps the output of each chapter in `build/jl`.

The books' code is under the MIT licence: see [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES).
