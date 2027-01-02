# Lazy API

Polars offers two execution modes: an *eager* API (`DataFrame`) and a *lazy* API (`LazyFrame`). In the eager API, every operation executes immediately. In the lazy API, operations are recorded in a query plan and nothing runs until you call `collect` or write to disk with a `sink_*` function.

```@setup lazy-api
using Polars, Chain, Dates
```

## Why use the lazy API?

Because Polars sees the entire query before executing it, the query optimizer can transform the plan to avoid unnecessary work:

- **Predicate pushdown** — applies `filter` conditions as early as possible (including directly during Parquet scans, skipping row groups using statistics).
- **Projection pushdown** — reads only the columns actually needed by the query.
- **Expression simplification & common subplan elimination** — simplifies redundant operations and avoids recomputing shared subplans.
- **Streaming execution** — processes the data in batches, so that it can be larger than RAM.

As a rule of thumb, prefer the lazy API whenever a query has more than one or two steps or starts from a file on disk.

## Creating a `LazyFrame`

Start a lazy query from a file with `scan_parquet`, `scan_csv`, `scan_ipc`, or `scan_ndjson`, or convert an existing `DataFrame` with `lazy`:

```@example lazy-api
df = DataFrame((;
    store = ["Downtown", "Downtown", "Riverside", "Uptown", "Riverside"],
    category = ["Coffee", "Bakery", "Coffee", "Tea", "Coffee"],
    qty = [2, 1, 3, 2, 4],
    price = [3.5, 2.8, 4.75, 3.0, 3.5],
))

q = @chain df begin
    lazy
    with_columns((col("qty") * col("price")) |> alias("revenue"))
    filter(col("category") == "Coffee")
    group_by("store")
    agg(col("revenue") |> sum |> alias("total_revenue"))
    sort("total_revenue"; rev = true)
end
```

At this point no data has been processed. Call `collect` to execute the optimized plan:

```@example lazy-api
collect(q)
```

## Inspecting the query plan

Use `explain` to inspect the query plan Polars will run. By default (`optimized = true`), it shows the plan after all optimizer passes:

```@example lazy-api
println(explain(q))
```

Pass `optimized = false` to compare against the raw, unoptimized plan:

```@example lazy-api
println(explain(q; optimized = false))
```

## Schema resolution without execution

`collect_schema` resolves the output column names and types from the query plan without executing it:

```@example lazy-api
collect_schema(q)
```

This is useful for validating complex pipelines before paying the cost of execution. Because the data has not been scanned yet, `collect_schema` conservatively reports every column as nullable (`Union{T,Missing}`).

## Streaming execution

`collect` runs the query on the streaming engine, which works on parts of the data. The result keeps the order of the rows only where the query asks for one, with `maintain_order = true` or a `sort`. The in-memory engine, which the functions of a `DataFrame` use, keeps it more often:

```@example lazy-api
collect(q; engine = :in_memory)
```

[`set_engine_affinity`](@ref) chooses it for all queries. To keep the entire pipeline out-of-core from input to output, combine a lazy `scan_*` source with a streaming `sink_*` destination (`sink_parquet`, `sink_csv`, `sink_ipc`, `sink_ndjson`):

```@example lazy-api
in_path = tempname() * ".parquet"
out_path = tempname() * ".parquet"
write_parquet(in_path, df)

@chain scan_parquet(in_path) begin
    filter(col("qty") >= 2)
    with_columns((col("qty") * col("price")) |> alias("revenue"))
    sink_parquet(out_path)
end

read_parquet(out_path)
```

To handle the result in Julia instead of writing it to a file, read it in batches. The query runs meanwhile, and only one batch ahead:

```julia
for df in collect_batches(q; chunk_size = 100_000)
    # Do something with the next 100,000 rows
end
```

!!! note "Differences between the engines"
    Apart from the order of the rows, a few edge cases differ. See [The streaming engine](@ref) for details.
