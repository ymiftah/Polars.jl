# LazyFrame

A lazy representation of a query plan. Operations on a `LazyFrame` are recorded rather than executed until `collect` or a `sink_*` function runs the optimized plan.

All query verbs (`select`, `with_columns`, `filter`, `sort`, `group_by`, joins, `concat`, ...) work on both `DataFrame` and `LazyFrame` and are documented on the [DataFrame](@ref) page.

```@setup lazyframe
using Polars
df = DataFrame((; x = [1, 2, 3], y = ["a", "b", "c"]))
```

```@docs
Polars.LazyFrame
```

## Creating a `LazyFrame`

```@docs
lazy
```

```@example lazyframe
lf = lazy(df)
```

When reading from disk or cloud storage, prefer `scan_parquet`, `scan_csv`, `scan_ipc`, or `scan_ndjson` (see [Input/output](@ref)) over `read_* |> lazy` so Polars can push predicates and projections down to the file reader.

## Executing a query

```@docs
Base.collect
```

`collect` accepts an `engine` keyword: `:default`, `:in_memory`, or `:streaming` (batch execution for datasets larger than RAM; see [Streaming engine limitations](@ref)).

```@example lazyframe
collect(lf)
```

```@example lazyframe
collect(lf; engine = :streaming)
```

To run several queries at once, so that what they have in common is computed only once:

```@docs
collect_all
```

```@example lazyframe
totals, rows = collect_all([select(lf, col("x") |> sum), filter(lf, col("x") > 1)])
totals
```

## Reading the result in batches

A result that doesn't fit into memory can be read in parts, while the query is still running:

```@docs
collect_batches
sink_batches
```

```@example lazyframe
for batch in collect_batches(lf; chunk_size = 2)
    println(batch["x"])
end
```

## Cloning a plan

```@docs
Polars.clone
Polars.clear
```

## Schema inspection

```@docs
collect_schema
match_to_schema
```

Resolves output column names and types without executing the query. Because actual null counts are unknown prior to execution, all columns are reported as nullable (`Union{T,Missing}`).

```@example lazyframe
collect_schema(lf)
```

## Query plan inspection and caching

```@docs
explain
explain_all
cache
inspect
```

```@example lazyframe
println(explain(lf))
```

To see how long each step of a query takes:

```@docs
profile
```

```@example lazyframe
result, times = profile(sort(lf, "x"; rev = true))
times
```

## Optimizations

```@docs
QueryOptFlags
```

```@example lazyframe
query = filter(with_columns(lf; z = col("x") * 2), col("x") > 1)
println(explain(query; optimizations = QueryOptFlags(; predicate_pushdown = false)))
```

## Grouping

```@docs
Polars.LazyGroupBy
```

Returned by `group_by`, `group_by_dynamic`, and `rolling` on a `LazyFrame`. Pass it to [`agg`](@ref) to produce a `LazyFrame` of grouped aggregations, or to one of the shortcuts (`sum`, `len`, `head`, ...) listed under [Aggregation and group-by](@ref).
