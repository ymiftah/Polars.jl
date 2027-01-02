# Limitations

Known gaps, upstream Polars caveats, and sharp edges in Polars.jl.

## I/O limitations

- **No `hive_partitioning` for CSV scans:** unlike `scan_parquet` and `scan_ipc`, CSV scanning always disables Hive partitioning (an upstream Polars limitation).
- **Files with other columns:** `missing_columns = :insert` is for files that lack a column of the first one, `extra_columns = :ignore` for files that have more. `scan_ipc` only has the first of the two options, as in Python.
- **`Int128` / `UInt128` values in lists and structs:** a column of these can be made from a Julia vector, but a list or a struct can't contain them.
- **Parquet files written by Polars before 2.0:** filtering a scan of one can drop rows when a column has many nulls in large row groups (≳ 200,000 rows) or small data pages, as the file has a wrong count of them. Read such files with `scan_parquet(path; use_statistics = false)`. This isn't needed for files written by Polars.jl.
- **Case-insensitive filesystems with [`PartitionByKey`](@ref):** on macOS and Windows, a `sink_*` function with `PartitionByKey` raises an error if two key values differ only in case (e.g. `"a"` and `"A"`). Normalize keys first, e.g. `col("k") |> Strings.lowercase |> alias("k_lower")`.
- **A single quote character in a CSV field:** a field like `5" nail`, with a `"` that isn't doubled, makes reading fail with "CSV malformed", as it does in Python. If quotes mean nothing in the file, read it with `quote_char = nothing`.
- **Blank lines in `scan_ndjson`:** `slice(scan_ndjson(path), offset, length)` counts blank lines as rows, offsetting the slice.
- **Re-scan after replacing a file:** a `LazyFrame` from `scan_parquet` or `scan_ipc` caches file metadata after its first inspection (`collect_schema` or `collect`). Replacing the file on disk and collecting the same `LazyFrame` can fail or return corrupted data. Create a fresh `scan_*` call after replacing a file.
- **Out-of-memory aborts the Julia process:** Polars terminates the process (uncatchable from Julia) if an allocation fails—for example, a huge padding width such as `col("s") |> Strings.pad_start(10^12)`, a damaged file declaring an invalid size, or a streaming `top_k` / sorted `head` of `10^9` rows.

## Date and time limitations

- **`DateTime` millisecond precision:** Julia's `Dates.DateTime` stores whole milliseconds, so microsecond and nanosecond columns are truncated down when read into Julia. Use `Dt.timestamp` to extract exact sub-millisecond timestamps as integers.
- **`DateTime` values next to nanosecond columns:** a `DateTime` or `ZonedDateTime` value has microsecond resolution, like a `DateTime` column and as in Python. Compared with a `:ns` column, it equals every time within its microsecond, so `==` and `<=` hold for `00:00:00.000000999` and the value `00:00:00`.
- **Joining on mismatched `Datetime` time units:** comparisons between `Datetime`s of different units align the units automatically, but joins (`innerjoin`, etc.) require identical `time_unit`s on both keys and raise a `PolarsError` otherwise. Cast one side first (e.g. `col("ts") |> cast(DateTime; time_unit = :us)`).
- **Comparing across time zones:** comparing a column with a `ZonedDateTime` of another time zone raises an error. Convert the value with `astimezone`, or the column with `Dt.convert_time_zone`.
- **Time zones with DST past 2037:** reading time-zone-aware datetimes with DST rules beyond 2037 into Julia raises `UnhandledTimeError` from TimeZones.jl. Convert to UTC with `col("ts") |> Dt.convert_time_zone("UTC")` or strip the time zone with `col("ts") |> Dt.replace_time_zone(nothing)` first.
- **Mixed temporal units:** operations combining two `Datetime` or `Duration` columns of different units run at the coarser unit (e.g. `Nanosecond(1500)` equals `Microsecond(1)`), as in Python. So do those with a single value, and a `DateTime` and all periods but `Nanosecond` have microseconds: a column in nanoseconds plus `Day(1)` is rounded to microseconds. Add `Nanosecond(Day(1))` to keep all digits.

## Expression and query limitations

- **`UInt64` mixed with signed integers:** arithmetic between a `UInt64` column and a column of signed integers gives an `Int128`. Plain numbers, as in `col("id") + 1`, don't change the type of the column.
- **Small integer types overflow:** as in Python, a plain number takes the type of the column, so `col("n") * 100` of an `Int8` column wraps around without an error. Cast the column first, or give the number a type: `col("n") * lit(100; dtype = Int64)` is an `Int64`.
- **Integer division and remainder by zero:** `÷`, `%`, `fld`, and `mod` on integer columns return `missing` on division by zero (rather than throwing `DivideError`); `/` returns `Inf` or `NaN` as in Julia.
- **Float `÷`, `%`, `fld`, and `mod`:** Polars computes these from the rounded quotient rather than Julia's exact remainder, which can differ near integer multiples (e.g. `1.0 ÷ 0.1` gives `10.0` in Polars vs `9.0` in Julia). `÷` and `fld` by `0.0` give `Inf` rather than `NaN`.
- **No `slice` keyword on joins:** upstream Polars panics on `JoinArgs.slice` in this version; apply `head`, `tail`, or `slice` after the join instead.
- **`Polars.Meta.is_literal` on temporal literals:** returns `false` for `lit(Date(...))`, `lit(Time(...))`, `lit(DateTime(...))`, and `lit(::Period)` because they are represented as casts over integer literals. Query results and optimization are unaffected.
- **`Polars.Meta.tree_format` and `show_graph` on functions of Julia:** fail for `map_batches` and `map_elements`, as Polars can't find out the types that go into them without a frame.

## The streaming engine

A query of a `LazyFrame` runs on the streaming engine of Polars, as in Python since 2.0, and so do all `sink_*` functions. The functions of a `DataFrame` use the in-memory engine. Choose it for a query with `collect(lf; engine = :in_memory)`, or for all with [`set_engine_affinity`](@ref).

**The order of the rows is only kept where the query asks for it.** `innerjoin`, `leftjoin`, `crossjoin`, `group_by`, `unique` and `unpivot` may return them in another order, and not the same one each time. Use `maintain_order` or `sort`, also before `shift`, `cum_sum`, `group_by_dynamic`, `rolling` and `join_asof`. `rightjoin` and `outerjoin` with `maintain_order` don't fix the order of the rows without a match.

**A few results differ from those of the in-memory engine:**

- Numbers are added up in parallel, so the last digit of a `sum`, `mean` or `std` of `Float64`s can differ from one run to the next.
- `group_by_dynamic` on an unsorted column computes without an error.
- `Strings.to_date` and `Strings.to_datetime` without a `format` find out the format for each part of the data. Pass the `format`.
- An expression with a single value next to longer ones, such as `col("x") |> filter(col("x") == 2)`, is repeated instead of raising an error.
- `cov` and `cor` of `Bool`, `Decimal` and `Date` columns raise an error, and so does `Lists.diff` if the first lists are `missing`.

## Exports

Several functions and the `Polars.Meta` submodule are intentionally not exported to avoid collisions with `Base` or to leave extension generics open for optional packages (StatsBase.jl, CategoricalArrays.jl):

| Symbol | Qualified form | Reason |
|---|---|---|
| `item` | `Polars.item(...)` | Generic, collision-prone name |
| `version` | `Polars.version()` | Generic, collision-prone name |
| `kurtosis` | `Polars.kurtosis(...)` | Left open for StatsBase.jl |
| `sample`, `mode` | `Polars.sample(df; ...)`, `Polars.mode(expr)` | Left open for StatsBase.jl |
| `reduce`, `repeat`, `ones`, `zeros`, `set` | `Polars.reduce(...)`, ... | Collide with `Base` names, or are generic |
| `cut` | `Polars.cut(...)` | Left open for CategoricalArrays.jl |
| `time` | `Polars.time("h", 30)` | `Base.time` is the clock. It works for expressions, as in `time(col("h"), 30)` |
| `lt` | `Base.lt(...)` | Collides with unexported `Base.lt` |
| `Dt.time` | `Dt.time(...)` | Collides with `Base.time` |
| `Strings.contains`, `replace`, `join`, `reverse` | `Strings.foo(...)` | Collide with `Base` names |
| `Lists.head`, `tail`, `shift`, `gather`, `gather_every`, `sample_n`, `union`, `std`, `var`, `agg`, `get`, `contains`, `filter`, `item`, `apply` | `Lists.foo(...)` | Collide with `Base` or top-level `Polars` names (and `apply` is qualified-only) |
| `Arrays.head`, `tail`, `slice`, `shift`, `get`, `contains`, `mean`, `std`, `var`, `agg`, `apply`, `unique`, ... | `Arrays.foo(...)` | As for `Lists` |
| `Binaries.size`, `contains`, `get`, `head`, `slice`, ... | `Binaries.foo(...)` | As for `Lists` |
| `Categoricals.slice` | `Categoricals.slice(...)` | Collides with the top-level `slice` |
| `Selectors.all`, `float`, `string`, `time`, `contains`, `empty`, `first`, `last` | `Selectors.foo(...)` | Collide with `Base` names |
| `Selectors.enum`, `exclude`, `as_expr` | `Selectors.foo(...)` | Only have the qualified form. The [`exclude`](@ref) that is exported is for expressions |
| `Meta` | `Polars.Meta.foo(...)` | Collides with exported `Base.Meta` |

Some names are shared with other packages, so that they work for the types of both: the joins and `describe` with DataFrames.jl, `shuffle` with Random, and `dot` with LinearAlgebra. These are still exported by two packages, and Julia reports them as not defined when both are loaded with `using`:

| Package | Names |
|---|---|
| DataFrames.jl | `DataFrame`, `flatten`, `rename`, `select`, `unstack` |
| StatsBase.jl | `entropy`, `rle` |
| LinearAlgebra | `rank` |

Load one of the two with `import`, as in `using Polars; import DataFrames`, and write `DataFrames.select(...)` for its functions. Or choose for a single name: `using Polars: select`.

## Feature coverage

- Some optional Cargo features of upstream Polars are not enabled in the default build. If you hit an `"activate 'X' feature"` error, please open an issue.
- No Julia value makes an `Array` (fixed-size list) column directly: use `Lists.to_array` or `concat_arr`. A vector of the values of an `@enum` makes an `Enum` column, and so does [`cast_enum`](@ref). Its values are `String`s when they are read into Julia.

## Performance notes

- Prefer building multi-step queries on `LazyFrame` rather than chaining eager `DataFrame` calls so the query optimizer can see and fuse the full plan.
- `sort`, `top_k` and `bottom_k` with `stable = true` keep the whole input in memory, also where only the first rows are needed, as in `head(sort(lf, "a"; stable = true), 10)`.

## Concurrency and memory

- **Handles are not thread-safe:** do not mutate or share a single `DataFrame`, `LazyFrame`, `Series`, `Expr`, or `Value` across concurrent Julia tasks without external synchronization. Use `Polars.clone` to fan out a `LazyFrame`.
- **Ctrl-C stops all queries that are running,** also those of other Julia tasks, which fail with a [`PolarsError`](@ref). The in-memory engine only stops between the steps of a query, and sometimes only at its end. If Julia was started with `--threads=1`, it ignores the first Ctrl-C itself, so press it again.
- **Independent thread pool:** Polars runs its own multithreaded rayon pool sized by `POLARS_MAX_THREADS` (independent of `JULIA_NUM_THREADS`). Set `POLARS_MAX_THREADS` if running many queries concurrently from Julia tasks.
- **Zero-copy input aliasing:** `DataFrame(table)` aliases plain fixed-width numeric `Vector{T}` columns without copying. Treat source vectors as read-only while the `DataFrame` is alive.

## Serialization and lifecycle

- **No precompilation or serialization:** `DataFrame`, `LazyFrame`, `Series`, and `Expr` hold Rust-side memory and cannot be saved in precompiled packages (avoid module-level `const ADULT = col("age") > 18`; build expressions in functions or `__init__`) or passed through `Serialization`. Exchange data between processes via Parquet/IPC files or by collecting into Julia vectors.
- **`deepcopy` returns the same object** because all handle types are logically immutable from Julia.
- **`finalize(x)`** frees Rust-side memory immediately; using `x` afterward raises an error.

See [Developer](@ref) for implementation details behind these behaviors.
