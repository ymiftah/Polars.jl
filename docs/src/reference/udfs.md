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
