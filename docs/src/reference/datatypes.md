# Data types

Polars.jl has no dedicated dtype wrapper types (no `pl.Int64`/`pl.Utf8`-style objects) — a polars
dtype is represented directly as the equivalent Julia type, and nullability is layered on top via
`Union{T,Missing}`. This table is the full mapping.

```@setup datatypes
using Polars, Dates
```

## Mapping

| polars dtype | Julia type (non-null) | Julia type (nullable) |
|---|---|---|
| `Boolean` | `Bool` | `Union{Bool,Missing}` |
| `Int8`/`Int16`/`Int32`/`Int64` | `Int8`/`Int16`/`Int32`/`Int64` | `Union{...,Missing}` |
| `UInt8`/`UInt16`/`UInt32`/`UInt64` | `UInt8`/`UInt16`/`UInt32`/`UInt64` | `Union{...,Missing}` |
| `Int128`/`UInt128` | `Int128`/`UInt128` (only when reading) | `Union{...,Missing}` |
| `Float32`/`Float64` | `Float32`/`Float64` | `Union{...,Missing}` |
| `String`/`Utf8` | `String` | `Union{String,Missing}` |
| `Binary` | `Vector{UInt8}` | `Union{Vector{UInt8},Missing}` |
| `Date` | `Dates.Date` | `Union{Date,Missing}` |
| `Time` | `Dates.Time` (always nanosecond-resolution) | `Union{Time,Missing}` |
| `Datetime` (any time unit, naive) | `Dates.DateTime` | `Union{DateTime,Missing}` |
| `Datetime` (any time unit, tz-aware) | `TimeZones.ZonedDateTime` (needs `using TimeZones`) | same, `Union{...,Missing}` |
| `Duration` (ms/µs/ns) | `Dates.Millisecond`/`Microsecond`/`Nanosecond` | `Union{...,Missing}` |
| `List(T)` | `Vector{T}` (plain nested `Vector`, not a `Series`) | `Union{Vector{T},Missing}` |
| `Struct` | `NamedTuple` (one field per struct field) | `Union{NamedTuple{...},Missing}` |
| `Categorical`/`Enum` | `String` (dictionary-encoded; resolved via the referenced dictionary's own type) | `Union{String,Missing}` |
| `Decimal(P, S)` | `Decimal{P, S, Int128}` of [DataDecimals.jl](https://github.com/JuliaData/DataDecimals.jl) | `Union{...,Missing}` |
| `Array(T, N)` (fixed-size list) | `Vector{T}`, as for a `List` | `Union{Vector{T},Missing}` |
| `Null` | `Missing` (always) | |

```@example datatypes
df = DataFrame((; x = [1, 2, missing, 4], y = ["a", "b", "c", "d"]))
import Tables
Tables.schema(df)
```

A `DateTime` holds whole milliseconds, so a finer `Datetime` is rounded down when it is read. Use
`Dt.timestamp` to get its microseconds or nanoseconds as integers.

## Building a column from Julia values

`DataFrame(table)` accepts the Julia types above, plus these:

| Julia element type | Becomes |
|---|---|
| `DateTime` | `Datetime` at microsecond resolution |
| `ZonedDateTime` (one zone per column) | `Datetime` in that zone |
| `Dates.Second`, `Minute`, `Hour`, `Day`, `Week` | `Duration` in milliseconds |
| `Symbol`, `Char` | `String` |
| `Tuple` | `Struct` with fields `"1"`, `"2"`, ... |
| a plain `struct` | `Struct` with its fields |
| `AbstractDict` | `List` of `Struct`s with fields `key` and `value` |
| `Decimal{P, S}`, `DecimalValue` | `Decimal(38, S)`, as sums and products of fewer digits can be null in polars |
| `CategoricalArray` of strings | `Categorical` (a categorical value inside a list or a struct is stored as its string) |
| a `Series` | that same column, dtype included |
| any other pooled column | its values, not a `Categorical` |

A column of an abstract element type such as `Any` gets its dtype from its values: the type Julia
promotes them to, so `Any[1, 2.5]` becomes `Float64`. It raises an error if they have no type in common.

## Decimals

A `Decimal` is an exact number with a fixed number of digits after the point, such as an amount of money.
With DataDecimals.jl, `dec"1.25"` is one, and `Decimal{10, 2}` is the type of those with 2 digits after the
point and 10 in all:

```@example datatypes
using DataDecimals
prices = DataFrame((; item = ["a", "b"], price = [dec"19.99", dec"5.00"]))
select(prices, col("item"), col("price") * 3, alias(col("price") > dec"10", "expensive"))
```

`cast(col("x"), Decimal{10, 2})` turns a column into decimals, and `schema_overrides = Dict("x" => Decimal{10, 2})`
reads one of a CSV file as such.

## Nullability

A column with zero nulls reports a non-`Union` `eltype`; one with any nulls reports
`Union{T,Missing}` — see [Series](@ref) and [DataFrame](@ref)'s `Tables.schema` for where this is
observed. `collect_schema` on a `LazyFrame` (see [LazyFrame](@ref)) hasn't executed the query, so it
can't know actual null counts and conservatively reports every column as nullable.
