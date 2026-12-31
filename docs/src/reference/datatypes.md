# Data types

Polars.jl maps Polars data types directly to standard Julia types, representing nullability with `Union{T,Missing}`.

```@setup datatypes
using Polars, Dates, Tables
```

## Type mapping

| Polars dtype | Julia type (non-null) | Julia type (nullable) |
|---|---|---|
| `Boolean` | `Bool` | `Union{Bool,Missing}` |
| `Int8`, `Int16`, `Int32`, `Int64` | `Int8`, `Int16`, `Int32`, `Int64` | `Union{...,Missing}` |
| `UInt8`, `UInt16`, `UInt32`, `UInt64` | `UInt8`, `UInt16`, `UInt32`, `UInt64` | `Union{...,Missing}` |
| `Int128`, `UInt128` | `Int128`, `UInt128` | `Union{...,Missing}` |
| `Float32`, `Float64` | `Float32`, `Float64` | `Union{...,Missing}` |
| `String` (`Utf8`) | `String` | `Union{String,Missing}` |
| `Binary` | `Vector{UInt8}` | `Union{Vector{UInt8},Missing}` |
| `Date` | `Dates.Date` | `Union{Date,Missing}` |
| `Time` | `Dates.Time` (nanosecond resolution) | `Union{Time,Missing}` |
| `Datetime` (naive) | `Dates.DateTime` | `Union{DateTime,Missing}` |
| `Datetime` (tz-aware) | `TimeZones.ZonedDateTime` (requires `using TimeZones`) | `Union{ZonedDateTime,Missing}` |
| `Duration` (`:ms`, `:us`, `:ns`) | `Dates.Millisecond`, `Microsecond`, `Nanosecond` | `Union{...,Missing}` |
| `List(T)` | `Vector{T}` | `Union{Vector{T},Missing}` |
| `Struct` | `NamedTuple` | `Union{NamedTuple{...},Missing}` |
| `Categorical` / `Enum` | `String` | `Union{String,Missing}` |
| `Decimal(P, S)` | `Decimal{P, S, Int128}` of [DataDecimals.jl](https://github.com/JuliaData/DataDecimals.jl) | `Union{...,Missing}` |
| `Array(T, N)` (fixed-size list) | `Vector{T}`, as for a `List` | `Union{Vector{T},Missing}` |
| `Null` | `Missing` | |

```@example datatypes
df = DataFrame((; x = [1, 2, missing, 4], y = ["a", "b", "c", "d"]))
Tables.schema(df)
```

!!! note "Sub-millisecond `DateTime` precision"
    Julia's `Dates.DateTime` stores whole milliseconds, so microsecond or nanosecond `Datetime` columns are truncated to milliseconds when read into Julia. Use `Dt.timestamp` to extract exact sub-millisecond timestamps as integers.

## Constructing columns from Julia values

In addition to the types above, `DataFrame(table)` converts these Julia inputs:

| Julia element type | Resulting Polars dtype |
|---|---|
| `DateTime` | `Datetime` (`:us`) |
| `ZonedDateTime` | `Datetime` (`:us`) in the zone of the first value, which the others are converted to. `UTC` for a zone that is only an offset |
| `Nanosecond` | `Duration` (`:ns`) |
| Any other length of time, from `Microsecond` to `Week`, and a `CompoundPeriod` | `Duration` (`:us`) |
| `Decimal{P, S}`, `DecimalValue` | `Decimal(38, S)` |
| `Symbol`, `Char` | `String` |
| The values of an `@enum` | `Enum` with their names (`String` in lists and structs) |
| `AbstractVector` | `List` |
| `Tuple` | `Struct` with fields `"1"`, `"2"`, ... |
| Plain Julia `struct` | `Struct` with its fields |
| `AbstractDict` whose keys are strings or symbols | `Struct` with a field for each key of any row |
| Any other `AbstractDict` | `List` of `Struct{key, value}` |
| `CategoricalArray` of strings | `Categorical` (nested values are stored as `String`) |
| `Series` | Preserved with its existing dtype |
| Any other pooled array | Materialized as its element type (not `Categorical`) |

Columns with an abstract element type (such as `Vector{Any}`) are promoted to their common Julia type (e.g. `Any[1, 2.5]` becomes `Float64`), or raise an error if no common type exists. With `strict = false`, as in `DataFrame((; a = Any[1, "x"]); strict = false)`, such a column is stored as text.

## Decimals

A `Decimal` is an exact number with a fixed number of digits after the point, such as an amount of money. With DataDecimals.jl, `dec"19.99"` is a decimal, and `Decimal{10, 2}` is the type of those with 10 digits, 2 of them after the point:

```@example datatypes
using DataDecimals

prices = DataFrame((; item = ["a", "b"], price = [dec"19.99", dec"5.00"]))
select(
    prices,
    col("item"),
    col("price") * 3 |> alias("total"),
    (col("price") > dec"10") |> alias("expensive"),
)
```

Use `cast(Decimal{10, 2})` to convert a column to decimals, and `schema_overrides = Dict("x" => Decimal{10, 2})` to read a CSV column as such.

## Nullability

On a materialized `DataFrame` or `Series`, columns without nulls report a concrete element type (`T`), while columns with nulls report `Union{T,Missing}`. On a `LazyFrame`, [`collect_schema`](@ref) cannot know null counts without executing the query and conservatively reports every column as `Union{T,Missing}`.
