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

## Indexing and slicing

Indexing a single position (`series[i]`) returns a Julia scalar (or `missing`). Slicing (`series[a:b]`) returns a zero-copy `Series` view sharing the underlying buffer:

```@example series
df[:x][2:3]
```

## Bulk export

To convert an entire `Series` into a native Julia `Vector` in one pass (optionally zero-copy for non-null fixed-width numeric columns), use [`read_series`](@ref).
