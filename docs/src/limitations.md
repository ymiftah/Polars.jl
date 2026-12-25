# Limitations

Known gaps and sharp edges in Polars.jl worth skimming before you hit them.

## I/O limitations

- **CSV scanning has no `hive_partitioning` option, unlike parquet/IPC.** Hive partitioning is
  always disabled for CSV scans, with no way to turn it on. See [Developer](@ref) for why.

- **`allow_missing_columns` (parquet/CSV/IPC scan options) only covers files *missing* a column
  present in the reference schema, not files with an *extra* column beyond it.** The reference
  schema is whichever file/fragment gets scanned first, so ordering matters when relying on this
  option. `scan_parquet` additionally takes `allow_extra_columns` for the converse case (an extra
  column is silently dropped rather than raising) — **`scan_csv`/`scan_ipc` have no equivalent.**
  See [Developer](@ref) for why.

- **A `Decimal`-typed column can be queried/cast (`cast_decimal`, `Selectors.decimal()`) but not
  materialized back into Julia.** Reading its values (`df[:col]`) raises an error — there's no
  Julia-side decimal type this package maps it to yet, unlike every other dtype in
  [Data types](@ref). Keep decimal columns on the lazy/query side (cast to `Float64`/`String`
  before collecting if you need the values in Julia). The rest of the frame is unaffected:
  `schema`/`collect_schema` give `Any` as the type of such a column, and `show` prints it.

- **An `Int128` or `UInt128` column can be read into Julia, but not made from Julia values.** Such a
  column comes from a file, or from integers too large for an `Int64` in a CSV or JSON file.

- **An `Array` (fixed-size list)-typed column can be selected/built from an existing List column
  (`Selectors.array()`, `Lists.to_array`) but not materialized back into Julia**, same shape of gap
  as `Decimal` above — the Arrow schema decoder recognizes the format but has no read path for it
  yet, and `show` prints its values as `(not readable)`. Select/pass the column onward instead of
  collecting its values directly (e.g. write straight to parquet), or `explode(df, ["col"])` it to
  get its elements as rows.

- **Scan a file again after replacing it.** A `LazyFrame` made by `scan_parquet` or `scan_ipc`
  remembers the layout of its file once it has been looked at (by `collect_schema`, or by collecting a
  query built on it). Collecting it after the file has been replaced can fail with an error from inside
  polars, or give wrong values: those of another column, or integers made of the bytes of floats.
  polars itself has this limitation, py-polars included.

- **Polars trusts the sizes a file declares.** A damaged file normally raises an error, but one that
  declares an absurd size can end the Julia process (see the next point).

- **Polars ends the Julia process if it can't get the memory it asks for.** That is not an error Julia
  could catch. A mistaken size is enough, such as the `10^12` in `Strings.pad_start(col("s"), 10^12)`.

## Date/time limitations

- **A `DateTime` holds whole milliseconds.** The microseconds and nanoseconds of a column are rounded
  down when it is read into Julia. `Dt.timestamp` gives them as integers.

- **A `lit(dt::DateTime)` literal only covers the years 1678–2262.** It is built at nanosecond
  resolution, so that comparing it with a column of any resolution is exact, and
  `lit(DateTime(2300, 1, 1))` raises `InexactError` rather than silently producing a wrong value. A
  `DateTime` *column* is stored at microsecond resolution and has no such limit in practice (it
  covers about 290,000 years either side of 1970), nor does `lit(d::Date)`. `lit(t::Dates.Time)` is
  nanoseconds since midnight and always fits.

- **A `:ns`-resolution `DateTime` literal compares transparently against a column at a different
  native resolution (e.g. `:us`), but `join`ing on mismatched resolutions errors.** A `filter`/`==`
  comparison between a `lit(dt::DateTime)` (always `:ns`) and a `:us` column works with no
  extra step — polars aligns the units itself. `innerjoin`/etc. on a Datetime key does not do this
  alignment: joining two frames whose Datetime key columns are at different `time_unit`s raises a
  `PolarsError` ("datatypes of join keys don't match") rather than silently producing wrong
  matches — cast one side to the other's resolution first (`cast_datetime(expr; time_unit)`).

- **Datetime or Duration columns of two different units are compared, added and so on in the coarser
  one.** `Nanosecond(1500)` in one column equals `Microsecond(1)` in another. A plain value next to a
  column, as in `col("d") == Microsecond(1)`, never rounds the column, but is rounded itself if the
  column is the coarser one.

## Expression/function limitations

- **Computing with a `UInt64` column and a signed integer is done in `Float64`**, which is exact below
  2^53 only: `col("id") + 1`, `col("hash") % 10`, or `col("id") == col("n")` with an `Int64` column
  `n`. Write `col("hash") % UInt64(10)`, or cast one of the columns. Comparing with a plain integer, as
  in `col("id") == 5`, is exact, and so are the values that `fill_null`, `coalesce` and `when` pick.

- **The streaming engine's `arg_min` and `arg_max` can return any of several equal values**, not
  always the first.

- **Dividing an integer column by zero with `÷`, `%`, `fld` or `mod` gives `missing`**, where Julia
  throws a `DivideError`. `/` gives `Inf` or `NaN`, as in Julia.

- **On `Float` columns, `÷`, `%`, `fld` and `mod` start from the rounded quotient**, where Julia computes
  the exact remainder. They can differ where the quotient is within rounding error of a whole number:
  `1.0 ÷ 0.1` is `10.0` on a column and `9.0` in Julia. `÷` and `fld` by `0.0` give `Inf`, not `NaN`.

- **`Strings.titlecase` is broken.** The binding exists but errors at runtime. See
  [Developer](@ref) for why.

- **No `slice` option on any join verb** (`innerjoin`, `leftjoin`, ..., `join_asof`). Verified live
  that `JoinArgs.slice` panics unconditionally in the current polars version regardless of collect
  engine (`"impl error: slice is not handled"`) — caught cleanly as a `PolarsError`, not a crash,
  but there is no working codepath behind it to expose. `head`/`tail` on the joined result cover
  the common cases (e.g. `head(innerjoin(a, b, "k"), 10)`); there is no offset+length frame-level
  `slice` yet either (see `plans/parity/api_gap_audit.md`'s Group 6).

- **`Polars.Meta.is_literal` reports `false` for a `Date`/`Time`/`DateTime` literal**
  (`lit(Date(2024, 1, 1))`, etc.), diverging from py-polars. These are built as a cast over an
  integer literal rather than a genuine `Literal` node (see [Literals & casting](@ref)), so
  `is_literal` correctly reports what the expression tree actually contains. This is cosmetic
  only and has no effect on query results or performance.

## Exports

A number of functions and one whole submodule are deliberately not exported — always reached
qualified (`Polars.foo(...)` or `Namespace.foo(...)`) even after `using Polars`. Two reasons
account for all of them:

- **Name collision with an existing `Base` binding** (exported or not) — exporting would shadow,
  or conflict with, that name in every module that does `using Polars`.
- **Deliberately left open for an extension package's own generic** — the bare name resolves to
  that package's function once its extension is loaded (StatsBase.jl, CategoricalArrays.jl), and
  to nothing at all otherwise; the qualified `Polars.foo(...)` form works either way.

| Name | Reached as | Why |
|---|---|---|
| `item` (`DataFrame`/`Series`/`Expr` aggregation) | `Polars.item(...)` | Generic, collision-prone name |
| `version` | `Polars.version()` | Generic, collision-prone name |
| `kurtosis` | `Polars.kurtosis(...)` | Left open for StatsBase.jl's own `kurtosis` |
| `cut` | `Polars.cut(...)` | Left open for CategoricalArrays.jl's own `cut` |
| `Base.lt` | `Base.lt(...)` | Collides with an unexported internal `Base` binding |
| `Dt.time` | `Dt.time(...)` | Collides with `Base.time` |
| `Strings.contains`/`replace`/`join`/`reverse` | `Strings.foo(...)` | Collide with the matching `Base` names |
| `Lists.tail`/`shift`/`gather`/`gather_every`/`sample_n`/`union`/`std`/`var`/`agg`/`get`/`contains`/`head` | `Lists.foo(...)` | Collide with the matching top-level `Polars`/`Base` names |
| `Lists.apply` | `Lists.apply(...)` | Deliberately left qualified-only (no collision) |
| `Selectors.all`/`float`/`string`/`time`/`contains` | `Selectors.foo(...)` | Collide with the matching `Base` names |
| `Meta` (whole submodule) | `Polars.Meta.foo(...)` | `Base.Meta` is itself an exported `Base` submodule; exporting `Meta` too would make plain `using Polars` immediately ambiguous-error on the bare name |

See [Developer](@ref) for the full API-design rationale behind these choices.

## Feature coverage

- Some polars capabilities aren't compiled into this package's build. If you hit an "activate 'X'
  feature" panic message, please open an issue.

- **No `.arr` namespace (operations on Array-dtype columns) and no direct construction from raw
  Julia nested data.** `Selectors.array()` and `Lists.to_array` (List → Array, given a fixed width)
  cover selection and List-to-Array construction — there is simply nothing else that operates on an
  Array column once built, and no path straight from a Julia nested literal to one.

## Performance notes

- Eager `DataFrame` operations are not as query-optimized as operations built directly on lazy
  frames — the optimizer only sees the outer `lazy()` call and the final `collect`, not the
  intermediate steps. For performance-critical workflows, construct the full query on `LazyFrame`
  before collecting.

## Concurrency

- **No handle is safe to share across Julia tasks/threads without external synchronization.**
  `DataFrame`/`LazyFrame`/`Series`/`Expr`/`Value` have no internal locking; concurrent mutation (or
  a mutation racing a read) from two tasks on the *same* handle is a data race, same as any other
  unsynchronized shared mutable Julia object. Give each task/thread its own handle (`clone()` a
  `LazyFrame` if you need to fan a query out), or synchronize access yourself.

- **polars' own parallelism is independent of Julia's thread pool.** Operations that support it
  run multithreaded regardless of `JULIA_NUM_THREADS`, sized by the `POLARS_MAX_THREADS`
  environment variable (or the number of CPUs if unset). Running many polars queries concurrently
  from several Julia tasks can oversubscribe the machine — set `POLARS_MAX_THREADS` explicitly if
  that's a concern.

- **`DataFrame(table)` aliases fixed-width numeric column `Vector`s rather than copying them** —
  writing to an element of the source `Vector` afterwards changes the `DataFrame` too. Resizing it
  is memory-safe but can change the `DataFrame` as well, so treat the source as read-only while the
  `DataFrame` lives; see [Developer](@ref) for exactly which column types this applies to.

## Storing polars objects

- **A `DataFrame`, `LazyFrame`, `Series` or `Expr` cannot be saved in a precompiled package or
  serialized.** The data lives on the Rust side, and neither mechanism can carry it over. A
  module-level `const ADULT = col("age") > 18` in a package therefore raises an error when it is
  used after loading. Build it at run time instead: in a function, or in the module's `__init__`.
  To move data between processes, write it to a file (e.g. [`write_parquet`](@ref)) or `collect`
  it into Julia `Vector`s.

- **`deepcopy` returns the same object.** None of these types can be modified through this
  package, so a separate copy would behave identically.

- **`finalize(x)` releases `x`'s hold on its data without waiting for the garbage collector.** Using
  `x` afterwards raises an error.

See [Developer](@ref) for the implementation detail behind these gaps, plus notes on memory
management, error handling, and internal Cargo feature configuration.
