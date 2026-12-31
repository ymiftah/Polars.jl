# Series

A single named, homogeneous column of data implementing `AbstractVector{T}`.

```@setup series
using Polars
df = DataFrame((; x = [1, 2, missing, 4], y = ["a", "b", "c", "d"]))
```

```@docs
Series
```

The type parameter `T` reflects the column's actual nullability: a column with no nulls has a concrete element type, while one containing nulls has element type `Union{Missing,T}`. See [Data types](@ref) for the complete mapping.

```@example series
df[:x]
```

## Attributes

```@docs
Polars.name
Polars.dtype
```

[`Polars.item`](@ref) also accepts a length-1 `Series` and returns its sole value.

## Statistics

```@docs
Base.sum(::Polars.Series)
```

```@example series
sum(df[:x]), mean(df[:x]), maximum(df[:x]), count(ismissing, df[:x])
```

These functions take a `Series` as well, and give what the expressions of the same name do:

- `n_unique(series)` is a number, and `rank(series)` another `Series`.
- `value_counts(series)` and `describe(series)` give a `DataFrame`.

For any other expression, write it in a query: `select(df, col("x") |> cum_sum)["x"]`. The functions that Julia has for every vector, such as `unique`, `sort`, `filter`, `vcat` and `copy`, work too, and give a `Vector`.

```@example series
value_counts(df[:y]; sort = true)
```

## Indexing and slicing

Indexing a single position (`series[i]`) returns a Julia scalar (or `missing`). Slicing (`series[a:b]`) returns a zero-copy `Series` view sharing the underlying buffer:

```@example series
df[:x][2:3]
```

## Bulk export

To convert an entire `Series` into a native Julia `Vector` in one pass (optionally zero-copy for non-null fixed-width numeric columns), use [`read_series`](@ref).
