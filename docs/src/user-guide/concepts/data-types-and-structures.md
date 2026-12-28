# Data types and structures

Polars is built on the Apache Arrow columnar memory format. This section introduces its core data structures (`Series`, `DataFrame`, and `LazyFrame`) and how Polars data types map to Julia types.

```@setup data-types
using Polars, Dates, Tables
```

## Data structures

Polars.jl exposes three primary data structures:

- **`Series`** — a 1-dimensional, homogeneous, named column of data (`AbstractVector{T}`).
- **`DataFrame`** — a 2-dimensional, eager columnar table made of `Series` of equal length.
- **`LazyFrame`** — a lazy query plan over a table or file source; operations are optimized and executed when you call `collect` or a `sink_*` function.

### [`Series`](@id ug-series)

Create a `Series` by giving it a name and a vector of values:

```@example data-types
s = Series("a", [1, 2, 3, 4, 5])
```

Because `Series{T}` is an `AbstractVector{T}`, standard Julia indexing, slicing, and length queries work directly:

```@example data-types
s[1], s[2:4], length(s)
```

### [`DataFrame`](@id ug-dataframe)

A `DataFrame` can be constructed from any [Tables.jl](https://github.com/JuliaData/Tables.jl) source. Most commonly, pass a `NamedTuple` of equal-length vectors:

```@example data-types
df = DataFrame((;
    integer = [1, 2, 3],
    date = [Date(2025, 1, 1), Date(2025, 1, 2), Date(2025, 1, 3)],
    float = [4.0, 5.0, 6.0],
    string = ["a", "b", "c"],
))
```

A vector of `NamedTuple`s (row-oriented) works as well:

```@example data-types
DataFrame([
    (; a = 1, b = "x"),
    (; a = 2, b = "y"),
])
```

### Inspecting a `DataFrame`

Common inspection functions include `head`, `tail`, `describe`, `names`, `size`, and `Tables.schema`:

```@example data-types
head(df, 2)
```

```@example data-types
describe(df)
```

```@example data-types
names(df), size(df)
```

Index a column by `Symbol` or `String` to retrieve a `Series`, or pass `(row, col)` to read a single cell:

```@example data-types
df[:integer], df[2, :string]
```

## [Data types](@id ug-data-types)

Unlike Python Polars, which defines wrapper dtype classes (`pl.Int64`, `pl.String`), Polars.jl represents Polars data types directly using standard Julia types:

| Group | Polars dtype | Julia type |
|---|---|---|
| Numeric | `Int8`–`Int64`, `UInt8`–`UInt64`, `Float32`, `Float64` | `Int8`–`Int64`, `UInt8`–`UInt64`, `Float32`, `Float64` |
| Text & Binary | `String`, `Binary` | `String`, `Vector{UInt8}` |
| Boolean | `Boolean` | `Bool` |
| Temporal | `Date`, `Time`, `Datetime`, `Duration` | `Date`, `Dates.Time`, `DateTime` / `ZonedDateTime`, `Millisecond` / `Microsecond` / `Nanosecond` |
| Nested | `List(T)`, `Struct` | `Vector{T}`, `NamedTuple` |
| Categorical | `Categorical`, `Enum` | `String` (or `CategoricalArray` on input) |

See [Data types](@ref) in the API reference for the complete type mapping, including `Decimal`, `Array`, and `Int128`/`UInt128`.

## Missing values (`missing` vs `NaN`)

In Polars, null values are represented in Julia as `missing`. A column without nulls has a concrete element type (e.g. `Int64`); a column with at least one null has element type `Union{T,Missing}`:

```@example data-types
df_nulls = DataFrame((;
    x = [1, missing, 3],
    y = [1.0, NaN, 3.0],
))
Tables.schema(df_nulls)
```

Note the distinction between `missing` (Polars `null`, valid for any data type) and `NaN` (IEEE 754 floating-point "not a number"):

- `is_null`, `fill_null`, and `drop_nulls` target `missing` values.
- `is_nan`, `fill_nan`, and `drop_nans` target floating-point `NaN` values.

```@example data-types
select(
    df_nulls,
    col("x") |> is_null |> alias("x_is_null"),
    col("y") |> is_nan |> alias("y_is_nan"),
)
```
