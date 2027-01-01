# Limitations

Known gaps, upstream Polars caveats, and sharp edges in Polars.jl.

## I/O limitations

- **No `hive_partitioning` for CSV scans:** unlike `scan_parquet` and `scan_ipc`, CSV scanning always disables Hive partitioning (an upstream Polars limitation).
- **`allow_missing_columns` vs. `allow_extra_columns`:** `allow_missing_columns` handles files missing columns present in the first scanned file's schema, not files with extra columns. `scan_parquet` also accepts `allow_extra_columns` to drop extra columns silently; `scan_csv` and `scan_ipc` do not.
- **`Decimal` results can be `missing` for lack of digits:** the sum of a `Decimal(3, 2)` and a `Decimal(3, 1)` column is computed with 3 digits, and is `missing` where it needs more. Cast narrow columns, which come from a file or `cast_decimal`, first (e.g. `col("x") |> cast(Decimal{38, 2})`). Columns and literals made from Julia decimals always have 38 digits.
- **`Int128` / `UInt128` values in lists and structs:** a column of these can be made from a Julia vector, but a list or a struct can't contain them.
- **Parquet statistics bug in external Polars 0.55 files:** filtering a scan of a Parquet file written by another tool using Polars 0.55 can drop rows when a column has many nulls in large row groups (≳ 200,000 rows) or small data pages. Read such files with `scan_parquet(path; use_statistics = false)`. Files written by `write_parquet` and `sink_parquet` in Polars.jl ≥ 0.9.1 avoid this issue.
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

- **`UInt64` mixed with signed integers:** arithmetic between a `UInt64` column and a column of signed integers uses `Float64`, which is only exact below $2^{53}$. Cast one of the two. Plain numbers, as in `col("id") + 1`, don't change the type of the column.
- **Small integer types overflow:** as in Python, a plain number takes the type of the column, so `col("n") * 100` of an `Int8` column wraps around without an error. Cast the column first, or give the number a type: `col("n") * lit(100; dtype = Int64)` is an `Int64`.
- **Integer division and remainder by zero:** `÷`, `%`, `fld`, and `mod` on integer columns return `missing` on division by zero (rather than throwing `DivideError`); `/` returns `Inf` or `NaN` as in Julia.
- **Float `÷`, `%`, `fld`, and `mod`:** Polars computes these from the rounded quotient rather than Julia's exact remainder, which can differ near integer multiples (e.g. `1.0 ÷ 0.1` gives `10.0` in Polars vs `9.0` in Julia). `÷` and `fld` by `0.0` give `Inf` rather than `NaN`.
- **Nested `over` on a bare column:** `col("x") |> over("g") |> over("h")` shuffles values; compute the inner `over` in a separate `with_columns` step.
- **Sorted float joins with `NaN`:** joining two sorted frames on a floating-point key drops `NaN` keys in the in-memory engine.
- **`sort_by` with multiple keys including lists or structs:** raises an error in the in-memory engine. Use a single key, `sort` the frame, or collect with `engine = :streaming`.
- **`pct_change` on struct columns:** aborts the Julia process; apply `pct_change` to individual struct fields instead.
- **`Lists.contains` and `is_in` on nested lists/structs with null lists:** raises an error if an entire list entry is `missing`. Filter out missing rows first.
- **No `slice` keyword on joins:** upstream Polars panics on `JoinArgs.slice` in this version; apply `head`, `tail`, or `slice` after the join instead.
- **`select` after `crossjoin` + `filter` on suffixed columns:** filtering on a suffixed column from a `crossjoin` and dropping that column in an immediately following `select` can raise a "not found" error. Keep the filtered column in `select` or `collect` before selecting.
- **`arg_sort_by` with several columns in groups:** in `agg` and `over`, the positions are wrong, or `gather` fails with them, in Python too. For the order by several columns, combine these in a struct: `arg_sort_by(as_struct("a", "b"))`.
- **No `rolling_rank_by`:** upstream Polars gives wrong ranks if rows share a time and one of them is null, or if the time column isn't sorted. For a window of a number of rows, use [`rolling_rank`](@ref). For one of a length of time, use [`rank`](@ref) with [`rolling`](@ref) of an expression: `col("x") |> rank(; method = :average) |> last |> rolling("t"; period = "2d")`, on a sorted column without equal times.
- **`cumulative_eval` with `min_samples = 0`:** the result has one row less than the column, in Python too. Use 1, the default.
- **`Polars.Meta.is_literal` on temporal literals:** returns `false` for `lit(Date(...))`, `lit(Time(...))`, `lit(DateTime(...))`, and `lit(::Period)` because they are represented as casts over integer literals. Query results and optimization are unaffected.
- **`Polars.Meta.tree_format` and `show_graph` on UDFs:** fail on `map_batches` and `map_elements` expressions because Polars cannot resolve their input types without a schema.

## Streaming engine limitations

`collect(lf; engine = :streaming)` and all `sink_*` functions run on Polars' streaming engine. In Polars 0.55, the streaming engine differs from the default in-memory engine in several cases.

**Row order is not preserved identically.** Sort explicitly when order matters, including before `group_by_dynamic`, `rolling`, `join_asof`, `shift`, or `cum_sum`:

- `innerjoin`, `crossjoin`, and `unpivot` may return rows in a different order than in memory.
- `leftjoin` only preserves left row order when `maintain_order = :left`.
- `rightjoin` and `outerjoin` with `maintain_order` do not fix the order of unmatched rows.

**Silent behavioral differences from the in-memory engine:**

- `group_by_dynamic` on an unsorted column without extra keys computes without raising an error (in-memory raises).
- `join_asof` with `by` does not verify sortedness in either engine, and misses matches in streaming mode if the right key has trailing `missing` values.
- `Strings.to_date` and `Strings.to_datetime` without an explicit `format` infer the format per batch; a parse failure in one batch turns the entire batch to `missing` even with `strict = true`. Always pass `format` in streaming mode.
- `group_by`, `unique`, and joins on the keys of a preceding `rolling(lf, index_column, keys)` can emit duplicate keys.
- A comparison with a literal on the left of `shift` or `forward_fill` (e.g. `lit(100) > (col("x") |> shift(3))`) drops rows; write `(col("x") |> shift(3)) < 100` instead.
- `cum_min` and `cum_max` on `Categorical` columns reset across batches.
- `col("x") |> is_in(col("l"))` returns `false` rather than `missing` where the list `l` is `missing`.
- `Lists.head`, `Lists.tail`, and `Lists.slice` with column-valued offsets/lengths mishandle missing values; fill missing offsets/lengths first.
- `to_physical` on a `Categorical` column does not guarantee first-appearance numbering.
- `Polars.item` inside `group_by` ignores `missing` values alongside a single non-null value.
- Mixing a length-1 expression with longer expressions broadcasts it instead of raising.
- `arg_min` and `arg_max` may return any tie (not always the first), and return `missing` if all values are `NaN` or equal to the integer type's bound.
- Edge-case discrepancies exist for `max_horizontal` with `NaN`, `nan_max`/`nan_min` on all-infinite inputs, `entropy` in `group_by`, single-pair `cov`, and `-0.0` becoming `0.0` in `group_by`/`unique` keys.

**Operations that error in streaming mode (collect with the default engine up to that point):** `std`/`var` of durations; `cov`/`cor` of `Bool`, `Decimal`, `Date`, or `Time` columns; `join_asof` with `by` and missing keys; and `Lists.diff` or column-indexed `Lists.head`/`tail`/`slice` with runs of missing lists.

## Exports

Several functions and the `Polars.Meta` submodule are intentionally not exported to avoid collisions with `Base` or to leave extension generics open for optional packages (StatsBase.jl, CategoricalArrays.jl):

| Symbol | Qualified form | Reason |
|---|---|---|
| `item` | `Polars.item(...)` | Generic, collision-prone name |
| `version` | `Polars.version()` | Generic, collision-prone name |
| `kurtosis` | `Polars.kurtosis(...)` | Left open for StatsBase.jl |
| `sample`, `mode` | `Polars.sample(df; ...)`, `Polars.mode(expr)` | Left open for StatsBase.jl |
| `cut` | `Polars.cut(...)` | Left open for CategoricalArrays.jl |
| `time` | `Polars.time("h", 30)` | `Base.time` is the clock. It works for expressions, as in `time(col("h"), 30)` |
| `lt` | `Base.lt(...)` | Collides with unexported `Base.lt` |
| `Dt.time` | `Dt.time(...)` | Collides with `Base.time` |
| `Strings.contains`, `replace`, `join`, `reverse` | `Strings.foo(...)` | Collide with `Base` names |
| `Lists.head`, `tail`, `shift`, `gather`, `gather_every`, `sample_n`, `union`, `std`, `var`, `agg`, `get`, `contains`, `filter`, `item`, `apply` | `Lists.foo(...)` | Collide with `Base` or top-level `Polars` names (and `apply` is qualified-only) |
| `Arrays.head`, `tail`, `slice`, `shift`, `get`, `contains`, `mean`, `std`, `var`, `agg`, `apply`, `unique`, ... | `Arrays.foo(...)` | As for `Lists` |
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
- The `schema` of a [`DataFrame`](@ref) takes Julia types, which can't say the time zone or the unit of a `Datetime`. Cast these columns afterwards, with [`cast_datetime`](@ref) or `Dt.replace_time_zone`.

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
