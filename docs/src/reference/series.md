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

```@docs
is_empty
equals
```

[`Polars.item`](@ref) also accepts a length-1 `Series` and returns its sole value.

## Functions of expressions

Functions for expressions take a `Series` as well, and so do those of [`Strings`](@ref expr-string), [`Dt`](@ref expr-datetime), [`Lists`](@ref expr-list) and the other modules. They give a new `Series`, or a single value where there is only one, such as for `arg_max`, `null_count` and `index_of`:

```@example series
df[:x] |> cum_sum
```

```@example series
df[:x] |> fill_null(strategy = :forward), Strings.uppercase(df[:y]), null_count(df[:x])
```

What Julia has for every vector, such as `unique`, `sort`, `replace`, `vcat` and `copy`, does here what it does for any vector, and gives a `Vector`. Two functions give a [`DataFrame`](@ref): `value_counts` and `describe`.

```@example series
value_counts(df[:y]; sort = true)
```

## Statistics

```@docs
Base.sum(::Polars.Series)
```

```@example series
sum(df[:x]), mean(df[:x]), maximum(df[:x]), count(ismissing, df[:x])
```

## Changing values

These return a new `Series`, and leave the one they are given as it is.

```@docs
append
scatter
Polars.set
zip_with
new_from_index
shrink_dtype
```

```@example series
scatter(df[:x], [0, -1], 10)
```

## Conversion

```@docs
to_frame
```

## Parts in memory

```@docs
chunk_lengths
n_chunks
rechunk
```

## Indexing and slicing

Indexing a single position (`series[i]`) returns a Julia scalar (or `missing`). Slicing (`series[a:b]`) returns a zero-copy `Series` view sharing the underlying buffer:

```@example series
df[:x][2:3]
```

## Bulk export

To convert an entire `Series` into a native Julia `Vector` in one pass (optionally zero-copy for non-null fixed-width numeric columns), use [`read_series`](@ref).
