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
| `Int128`, `UInt128` | `Int128`, `UInt128` (read-only) | `Union{...,Missing}` |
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
| `Decimal` | *(not materializable; keep in lazy/query side)* | |
| `Array` (fixed-size list) | *(not materializable; keep in lazy/query side or `explode`)* | |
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
| `ZonedDateTime` (single zone per column) | `Datetime` in that zone |
| `Second`, `Minute`, `Hour`, `Day`, `Week` | `Duration` (`:ms`) |
| `Symbol`, `Char` | `String` |
| `Tuple` | `Struct` with fields `"1"`, `"2"`, ... |
| Plain Julia `struct` | `Struct` with its fields |
| `AbstractDict` | `List` of `Struct{key, value}` |
| `CategoricalArray` of strings | `Categorical` (nested values are stored as `String`) |
| `Series` | Preserved with its existing dtype |
| Any other pooled array | Materialized as its element type (not `Categorical`) |

Columns with an abstract element type (such as `Vector{Any}`) are promoted to their common Julia type (e.g. `Any[1, 2.5]` becomes `Float64`), or raise an error if no common type exists.

## Nullability

On a materialized `DataFrame` or `Series`, columns without nulls report a concrete element type (`T`), while columns with nulls report `Union{T,Missing}`. On a `LazyFrame`, [`collect_schema`](@ref) cannot know null counts without executing the query and conservatively reports every column as `Union{T,Missing}`.

## Current gaps

- **`Decimal`** columns can be cast and queried (`cast_decimal`, `Selectors.decimal()`) and written to disk, but cannot yet be materialized into Julia vectors. Cast to `Float64` or `String` before reading values into Julia.
- **`Array`** (fixed-size list) columns can be selected (`Selectors.array()`), created via `Lists.to_array` or `concat_arr`, and written to disk, but cannot yet be materialized directly into Julia. Use `explode` to unpack elements as rows. See [Limitations](@ref).
