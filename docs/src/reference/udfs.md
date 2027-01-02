# Julia functions in queries

`map_elements` and `map_batches` run custom Julia functions inside a Polars query. Prefer native [Expressions](@ref) whenever possible—Polars cannot optimize or vectorize custom Julia functions the way it executes native expressions.

```@docs
map_elements
map_batches
rolling_map
```

```@setup udfs
using Polars, Chain
```

## Choosing between `map_elements` and `map_batches`

**One value at a time (`map_elements`):** skips `missing` values by default unless `skip_nulls = false`:

```@example udfs
df = DataFrame((;
    account = ["a", "a", "a", "b", "b"],
    change = [5, -8, 3, missing, 2],
))

with_columns(
    df,
    col("change") |> map_elements(bitstring ∘ Int8; return_type = String) |> alias("bits"),
)
```

**One column at a time (`map_batches`):** receives a `Series` and returns a vector of results—useful for stateful computations such as a running balance floored at zero:

```@example udfs
balance(changes) = accumulate(
    (total, change) -> max(0, total + coalesce(change, 0)),
    collect(changes);
    init = 0,
)

with_columns(
    df,
    col("change") |> map_batches(balance; return_type = Int64) |> alias("balance"),
)
```

!!! note "Why the function calls collect"
    The function gets its column as a [`Series`](@ref), and `collect(changes)` turns that into an array of Julia, a `Vector`. Unlike `collect` of a `LazyFrame`, it doesn't run a query.

    The `Vector` is required

    - to change values in place, as `sort!` does: a `Series` is read-only;
    - for functions that only take a `Vector`, as those of some packages do;
    - for Julia's rules for `missing`: `sum(series)` skips missing values, `sum(collect(series))` is `missing`.

    It is also much faster for a loop that reads `series[i]` one by one. A `Series` is an `AbstractVector`, so `cumsum(series)`, `sort(series)` or `series .* 2` work without `collect`. The examples on this page collect first, because a `Vector` works everywhere.

    `map_elements` needs none of this, as its function gets one Julia value at a time.

**One group at a time (`over`):** pipe into [`over`](@ref) to invoke the function once per partition:

```@example udfs
with_columns(
    df,
    col("change") |> map_batches(balance; return_type = Int64) |> over("account") |> alias("balance"),
)
```

**One scalar per group (`returns_scalar = true`):** combine `map_batches` with `agg`:

```@example udfs
closest_to_zero(changes) = argmin(abs, skipmissing(collect(changes)))

@chain df begin
    lazy
    group_by("account")
    agg(
        col("change") |> map_batches(
            closest_to_zero;
            return_type = Int64,
            returns_scalar = true,
        ) |> alias("closest"),
    )
    sort("account")
    collect
end
```

**Multiple columns:** pass a vector of expressions to `map_batches`, or combine columns with [`as_struct`](@ref) for `map_elements` (which passes a `NamedTuple` per row):

```@example udfs
people = DataFrame((; name = ["ada", "grace"], year = [1815, 1906]))

select(
    people,
    as_struct(col("name"), col("year")) |>
        map_elements(row -> "$(row.name) ($(row.year))"; return_type = String) |>
        alias("label"),
)
```

## Lazy queries

Both functions work the same way on a `LazyFrame`. Building the query doesn't call your function. `collect`, or a function such as [`sink_parquet`](@ref), does:

```@example udfs
cd(mktempdir()) # hide
write_parquet("changes.parquet", df)

query = @chain scan_parquet("changes.parquet") begin
    with_columns(
        col("change") |> map_elements(x -> x^2; return_type = Int64) |> alias("squared"),
    )
    filter(col("account") == "a")
end
print(explain(query))
```

The plan shows the function as `julia_udf()`. Here, Polars applies the filter while it reads the file (`SELECTION`), so the function is only called for the rows that are left:

```@example udfs
collect(query)
```

What the optimizer can do depends on what it knows about the function:

- **Unused columns:** if the result doesn't need the new column, the function isn't called.
- **`map_elements`:** a filter on other columns can run first, as above.
- **`map_batches`:** the function gets the whole column, before any later filter, because it may need every row, as a running total does. If each row is independent of the others, `elementwise = true` lets the filter run first.
- **Streaming:** `collect(query; engine = :streaming)` and the `sink_*` functions pass the column in parts to `map_elements`, and to `map_batches` with `elementwise = true`. Otherwise, `map_batches` needs the whole column in memory.
- **`return_type`:** without it, `explain`, `collect_schema` or `collect` first calls the function on made-up data, to find the type of the column.

For a function of a whole frame, `map_batches(f, query)` is lazy too: `f` gets a `DataFrame` and returns one.

## Example: fitting a curve per group

When a per-group function needs multiple columns, pack them with [`as_struct`](@ref) so Polars can fit groups in parallel, and return a `NamedTuple` that [`unnest`](@ref) expands into columns:

```@example udfs
t = repeat(0.0:0.5:3.0, 2)
signal = [5 .* exp.(-0.8 .* t[1:7]); 2 .* exp.(-0.3 .* t[8:14])]
sensor_df = DataFrame((; sensor = repeat(["a", "b"], inner = 7), t, signal))

function fit_decay(series)
    rows = collect(series)
    ts = [row.t for row in rows]
    ys = [row.signal for row in rows]
    intercept, slope = [ones(length(ts)) ts] \ log.(ys)
    return (; a = exp(intercept), k = -slope)
end

Decay = @NamedTuple{a::Float64, k::Float64}

@chain sensor_df begin
    lazy
    group_by("sensor")
    agg(
        as_struct(col("t"), col("signal")) |>
            map_batches(fit_decay; return_type = Decay, returns_scalar = true) |>
            alias("fit"),
    )
    unnest(["fit"])
    sort("sensor")
    collect
end
```

To score rows with a trained model in streaming mode, pass a vector of columns to `map_batches` with `elementwise = true`:

```julia
predict_rows(columns...) = predict(model, reduce(hcat, collect.(columns)))

@chain scan_parquet("rows.parquet") begin
    with_columns(
        map_batches(
            predict_rows,
            [col("x"), col("y")];
            return_type = Float64,
            elementwise = true,
        ) |> alias("prediction"),
    )
    sink_parquet("predicted.parquet")
end
```

## Concurrency and safety notes

- **Concurrent execution:** Polars may call your function concurrently from multiple Rust worker threads regardless of `JULIA_NUM_THREADS`. Protect any shared state with a lock, and do not index thread-local buffers by `Threads.threadid()`.
- **Return fresh arrays:** return a newly allocated vector from each `map_batches` call rather than reusing a shared buffer.
- **Avoid lock inversions:** do not run a Polars query while holding a lock that a UDF also acquires, and do not wait inside a UDF on a task that runs another Polars query.
- **Task state:** UDFs run on Polars' threads and do not inherit the caller's RNG seed, logger, scoped values, or task-local storage.
- **Stack size:** Polars worker threads have a smaller stack than Julia's main thread, so deep recursion can overflow sooner.
- **Batching and call count:** Polars may split columns into batches, pass empty batches, or elide unused calls.
- **Errors and interruption:** exceptions raised inside a UDF abort the query and surface as a [`PolarsError`](@ref) with the original message. `Ctrl-C` stops the query, but not a function that is running: it is waited for.
- **Concurrency limits and precompilation:** each concurrent UDF query reserves a dedicated thread for the lifetime of the Julia process (bound high concurrency with a `Base.Semaphore`). UDF queries cannot execute during package precompilation.

## Performance tips

- Always pass `return_type` so Polars does not invoke your function during query planning to infer the schema.
- Set `elementwise = true` on `map_batches` when each row is independent, enabling parallel batch execution in the streaming engine.
- Pack multi-column inputs with [`as_struct`](@ref) inside [`agg`](@ref) so groups can run in parallel.
- Returning primitive numeric values is significantly cheaper than returning strings, lists, or `NamedTuple`s across many small calls.
