# Casts, and how a Julia type becomes the type of a column.

"""
Maps a Julia type to its `polars_value_type_t` C enum code for a *plain, parameter-free* dtype
match -- returns `nothing` if `dtype` isn't one of these.

Deliberately excludes `DateTime` and the duration `Period` subtypes even though polars has dtypes
for them: those need a time unit (and `DateTime` a time zone) that a bare `polars_value_type_t`
code can't carry, so `cast` and [`Selectors.by_dtype`](@ref) each handle them separately
(before/after calling this, respectively) rather than through this shared table.

Single source of truth for the plain-dtype mapping, used by both.
"""
function _plain_value_type_code(dtype)
    return if dtype == Missing
        PolarsValueTypeNull
    elseif dtype == Bool
        PolarsValueTypeBoolean
    elseif dtype == UInt8
        PolarsValueTypeUInt8
    elseif dtype == UInt16
        PolarsValueTypeUInt16
    elseif dtype == UInt32
        PolarsValueTypeUInt32
    elseif dtype == UInt64
        PolarsValueTypeUInt64
    elseif dtype == Int8
        PolarsValueTypeInt8
    elseif dtype == Int16
        PolarsValueTypeInt16
    elseif dtype == Int32
        PolarsValueTypeInt32
    elseif dtype == Int64
        PolarsValueTypeInt64
    elseif dtype == Float32
        PolarsValueTypeFloat32
    elseif dtype == Float64
        PolarsValueTypeFloat64
    elseif dtype == String
        PolarsValueTypeString
    elseif dtype == Vector{UInt8}
        PolarsValueTypeBinary
    elseif dtype == Date
        PolarsValueTypeDate
    elseif dtype == Dates.Time
        PolarsValueTypeTime
    else
        nothing
    end
end

"""
    cast(expr::Polars.Expr, dtype::Type; time_unit::Symbol=:us,
         time_zone::Union{Nothing,AbstractString}=nothing, strict::Bool=true,
         wrap_numerical::Bool=false)::Polars.Expr
    cast(dtype::Type; kwargs...)::Base.Callable

Casts the series represented by the expression to the provided `dtype`.

Supported targets: `Missing`, the physical numeric types, `Bool`, `String`, `Vector{UInt8}`
(Binary), `Date`, `Dates.Time`, `DateTime` (naive or timezone-aware -- see `time_unit`/`time_zone`
below), and `Dates.Nanosecond`/`Dates.Microsecond`/`Dates.Millisecond` (Duration, resolution
implied by the chosen `Period` subtype). Any other target raises an error.

A `Decimal{P, S}` of DataDecimals.jl is a target too, short for [`cast_decimal`](@ref), as are lists, such as
`Vector{String}`, structs, such as `@NamedTuple{a::Int64, b::String}`, and maps, such as `Dict{String, Int64}`. For a
Categorical, see [`cast_categorical`](@ref).

`time_unit`/`time_zone` only apply to a `DateTime` target (ignored otherwise), and [`Polars.Datetime`](@ref) is one with both
of them:
- `time_unit`: one of `:ns`, `:us` (default), `:ms`
- `time_zone`: `nothing` (default, naive) or an IANA time zone name

`strict`: if `true` (default), a value that can't be cast, such as `300` to `UInt8` or `"x"` to `Int64`,
raises a `PolarsError` when the query is run. If `false`, it becomes `missing`.

`wrap_numerical`: if `true`, an integer that is out of the range of an integer `dtype` wraps around, as with `%` in
Julia: `300` becomes `44` as a `UInt8`.
"""
function cast(
        expr, dtype;
        time_unit::OptionName = :us, time_zone::Union{Nothing, AbstractString} = nothing,
        strict::Bool = true, wrap_numerical::Bool = false
    )
    if wrap_numerical && dtype isa Type && nonmissingtype(dtype) <: Union{Base.BitInteger, Float16, Float32, Float64}
        nonmissingtype(dtype) <: Union{Int128, UInt128} && throw(ArgumentError("`wrap_numerical` is for integers of up to 64 bits"))
        return Expr(API.polars_expr_cast_wrapping(expr, _plain_value_type_code(nonmissingtype(dtype))))
    end
    if dtype isa Datetime
        return cast_datetime(expr; dtype.time_unit, dtype.time_zone, strict)
    elseif dtype == DateTime
        return cast_datetime(expr; time_unit, time_zone, strict)
    elseif dtype == Dates.Nanosecond
        return cast_duration(expr; time_unit = :ns, strict)
    elseif dtype == Dates.Microsecond
        return cast_duration(expr; time_unit = :us, strict)
    elseif dtype == Dates.Millisecond
        return cast_duration(expr; time_unit = :ms, strict)
    elseif dtype isa Type{<:Decimal}
        return _cast_decimal(expr, dtype; strict)
    elseif dtype === Int128 || dtype === UInt128
        return Expr(API.polars_expr_cast_128_bits(expr, dtype === Int128, strict))
    end
    dtype isa Type && Missing <: dtype && dtype !== Missing && dtype !== Any &&
        return cast(expr, nonmissingtype(dtype); time_unit, time_zone, strict)
    dtype isa Type && dtype <: Union{AbstractVector, NamedTuple, Tuple, AbstractDict} && dtype !== Vector{UInt8} &&
        return Expr(polars_expr_cast_to_dtype_of(expr, _dtype_series(dtype, "dtype"; option = "dtype"), strict))

    value_type = _plain_value_type_code(dtype)
    value_type === nothing && error(
        dtype isa Type ? "could not cast to type $dtype" :
            "could not cast to $(repr(dtype)): the type to cast to is a Julia type, as in `cast(expr, Float64)`"
    )

    return Expr((strict ? API.polars_expr_strict_cast : API.polars_expr_cast)(expr, value_type))
end
cast(dtype; kwargs...) = expr -> cast(expr, dtype; kwargs...)
function _cast_decimal(expr, dtype::Type; strict::Bool = true)
    T = Base.unwrap_unionall(dtype) # `Decimal{10, 2}` leaves the type of the integer open
    # `Union{}`, which is a subtype of everything, has no parameters.
    precision, scale = T isa DataType ? T.parameters : (nothing, nothing)
    precision isa Integer && scale isa Integer || error("could not cast to type $dtype, which has no precision and scale")
    return cast_decimal(expr, precision, _decimal_scale(scale); strict)
end

"""
    cast_datetime(expr::Polars.Expr; time_unit::Symbol=:us,
                  time_zone::Union{Nothing,AbstractString}=nothing, strict::Bool=true)::Polars.Expr

Casts `expr` to `Datetime(time_unit, time_zone)`.

The same as `expr |> cast(DateTime; time_unit, time_zone)`.

- `time_unit`: one of `:ns`, `:us` (default), `:ms`
- `time_zone`: `nothing` (default, naive) or an IANA time zone name
- `strict`: whether a value that can't be cast raises an error (default) or becomes `missing`
"""
function cast_datetime(
        expr::ExprLike; time_unit::OptionName = :us, time_zone::Union{Nothing, AbstractString} = nothing,
        strict::Bool = true
    )
    cast = strict ? API.polars_expr_strict_cast_datetime : API.polars_expr_cast_datetime
    return Expr(cast(expr, time_unit, _str(time_zone)...))
end
@curry cast_datetime(; time_unit::OptionName = :us, time_zone::Union{Nothing, AbstractString} = nothing, strict::Bool = true)

"""
    cast_duration(expr::Polars.Expr; time_unit::Symbol=:us, strict::Bool=true)::Polars.Expr

Casts `expr` to `Duration(time_unit)`.

The same as `expr |> cast(Nanosecond)`, `cast(Microsecond)` or `cast(Millisecond)`, with the unit as a keyword.

- `time_unit`: one of `:ns`, `:us` (default), `:ms`
- `strict`: whether a value that can't be cast raises an error (default) or becomes `missing`
"""
function cast_duration(expr::ExprLike; time_unit::OptionName = :us, strict::Bool = true)
    cast = strict ? API.polars_expr_strict_cast_duration : API.polars_expr_cast_duration
    return Expr(cast(expr, time_unit))
end
@curry cast_duration(; time_unit::OptionName = :us, strict::Bool = true)

"""
    cast_decimal(expr::Polars.Expr, precision::Integer, scale::Integer; strict::Bool=true)::Polars.Expr
    cast_decimal(precision::Integer, scale::Integer; strict::Bool=true)::Base.Callable

Casts `expr` to `Decimal(precision, scale)` (`1 <= precision <= 38`; `scale` is the number of
digits after the decimal point). With `strict` (default), a value that can't be cast raises an error,
otherwise it becomes `missing`.

Note: the values of a `Decimal` column are read as `Decimal`s of DataDecimals.jl. With `using
DataDecimals`, `dec"1.25"` is such a value, which can be used in an expression and in a column, and
`expr |> cast(Decimal{10, 2})` is the same as `expr |> cast_decimal(10, 2)`.
"""
function cast_decimal(expr::ExprLike, precision::Integer, scale::Integer; strict::Bool = true)
    1 <= precision <= 38 && 0 <= scale <= precision || throw(
        ArgumentError("a decimal has 1 to 38 digits in total, and at most as many after the point, not $precision and $scale")
    )
    cast = strict ? API.polars_expr_strict_cast_decimal : API.polars_expr_cast_decimal
    return Expr(cast(expr, precision, scale))
end
@curry cast_decimal(precision::Integer, scale::Integer; strict::Bool = true)

"""
    cast_categorical(expr::Polars.Expr; strict::Bool=true)::Polars.Expr

Casts `expr` to `Categorical`, using the global category registry shared by every Categorical
column in the session; there is no per-column category set. The values of a Categorical column are
read as `String`s. See [`Categoricals`](@ref expr-categorical) for its functions, and cast it to
`String` first for those of `Strings`. With `strict` (default), a value that can't be cast raises an
error, otherwise it becomes `missing`.
"""
function cast_categorical(expr::ExprLike; strict::Bool = true)
    cast = strict ? API.polars_expr_strict_cast_categorical : API.polars_expr_cast_categorical
    return Expr(cast(expr))
end
@curry cast_categorical(; strict::Bool = true)

"""
    cast_enum(expr::Polars.Expr, categories; strict::Bool=true)::Polars.Expr
    cast_enum(categories; strict::Bool=true)::Base.Callable

Casts `expr` to an `Enum`: strings that can only be one of `categories`, which are all known beforehand.
`categories` is a vector of different strings, or a Julia enum, which stands for the names of its values in
the order that they have in Julia.

An `Enum` column is sorted and compared in the order of `categories`, unlike a `Categorical`, whose order
is that of the strings. With `strict` (default), a value that isn't one of `categories` raises an error,
otherwise it becomes `missing`.

```julia
sizes = ["small", "medium", "large"]
with_columns(df, col("size") |> cast_enum(sizes))
filter(df, (col("size") |> cast_enum(sizes)) >= "medium")
```

Note: the values of an `Enum` column are read as `String`s. The functions of
[`Categoricals`](@ref expr-categorical) work for it too.
"""
function cast_enum(expr::ExprLike, categories::AbstractVector{<:AbstractString}; strict::Bool = true)
    names = isempty(categories) ? (C_NULL, C_NULL, 0) : _names(categories)
    return Expr(API.polars_expr_cast_enum(expr, names..., strict))
end
cast_enum(expr::ExprLike, ::Type{T}; strict::Bool = true) where {T <: Enum} =
    cast_enum(expr, [string(value) for value in sort!(collect(instances(T)))]; strict)
@curry cast_enum(categories; strict::Bool = true)

export cast, cast_datetime, cast_duration, cast_decimal, cast_categorical, cast_enum

"""
    Polars.Datetime(time_unit::Symbol=:us, time_zone::Union{Nothing,AbstractString}=nothing)

The type of a column of dates with a time in another unit, or in a time zone. Where a function takes the type of a column,
such as `schema` and `schema_overrides` of [`DataFrame`](@ref) and [`read_csv`](@ref), or [`cast`](@ref), `DateTime` is
the one in microseconds without a time zone, and Julia has none for the others.

- `time_unit`: `:ms`, `:us` or `:ns`.
- `time_zone`: the name of a time zone, such as `"Europe/Paris"`.

```julia
read_ndjson("events.ndjson"; schema_overrides = ["at" => Polars.Datetime(:ms, "UTC")])
```
"""
struct Datetime
    time_unit::Symbol
    time_zone::Union{Nothing, String}
    function Datetime(time_unit::OptionName, time_zone::Union{Nothing, AbstractString} = nothing)
        Symbol(time_unit) in (:ms, :us, :ns) ||
            throw(ArgumentError("unknown time_unit $(repr(time_unit)): use one of :ms, :us, :ns"))
        return new(Symbol(time_unit), time_zone === nothing ? nothing : String(time_zone))
    end
end
Datetime(; time_unit::OptionName = :us, time_zone::Union{Nothing, AbstractString} = nothing) = Datetime(time_unit, time_zone)

"""What names the type of a column."""
const _DType = Union{Type, Datetime}

"""An empty series of the type that `type` becomes in polars. `option` is where the caller got it."""
_empty_series(type::Type, name = "return_type"; option = "return_type") =
    type === Missing ? Series(name, Missing[]) : _empty_nullable_series(nonmissingtype(type), name, option)
_empty_nullable_series(::Type{T}, name, option) where {P, S, T <: Decimal{P, S}} =
    _select_column(DataFrame(), alias(_cast_decimal(lit(Missing[]), T; strict = false), name))
function _empty_nullable_series(::Type{T}, name, option) where {T}
    isconcretetype(T) || throw(
        ArgumentError("`$option` must be a concrete type such as `Float64` or `Vector{Int64}`, not `$T`")
    )
    return try
        Series(name, Union{Missing, _has_maps(T) ? _maptype(T) : T}[])
    catch err
        throw(ArgumentError("`$option = $T` has no counterpart in polars: $(sprint(showerror, err))"))
    end
end

"""
An empty series of exactly the type `dtype`, for when the user names the type of a column: unlike `_empty_series`,
which has that of a column of these values, it keeps the unit of a length of time and the digits of a `Decimal`.
"""
_empty_series(type::Datetime, name = "return_type"; option = "return_type") = _dtype_series(type, name; option)
_dtype_series(dtype::_DType, name; option) =
    _select_column(DataFrame(), alias(_null_of(dtype, option), name))[1:0]

"""Expressions for whether `column` has any number with a fraction where `target` has an integer, also in lists and
structs."""
function _fractions(column::Expr, @nospecialize(own), @nospecialize(target))
    own, target = nonmissingtype(own), nonmissingtype(target)
    if own <: Union{AbstractFloat, Decimal} && target <: Integer
        # `trunc` doesn't take a decimal.
        return Expr[any(column != (own <: Decimal ? round(column) : trunc(column)))]
    elseif own <: AbstractVector && target <: AbstractVector
        return _fractions(explode(column), eltype(own), eltype(target))
    elseif own <: NamedTuple && target <: NamedTuple
        return Base.reduce(
            vcat, (
                _fractions(Structs.field_by_name(column, String(field)), fieldtype(own, field), fieldtype(target, field))
                    for field in fieldnames(own) if hasfield(target, field)
            ); init = Expr[]
        )
    end
    return Expr[]
end

"""A null of the type `T`."""
_null_of(::Type{Missing}, option) = lit(missing)
_null_of(type::Datetime, option) = cast_datetime(lit(missing); type.time_unit, type.time_zone, strict = false)
function _null_of(::Type{T}, option) where {T}
    Missing <: T && T !== Any && return _null_of(nonmissingtype(T), option)
    T <: Dates.Period && !(T <: Union{Dates.Millisecond, Dates.Microsecond, Dates.Nanosecond}) && throw(
        ArgumentError("`$option`: a length of time in polars is a number of `Millisecond`s, `Microsecond`s or `Nanosecond`s, not of `$T`s")
    )
    (T === DateTime || T <: Union{Dates.Period, Decimal{<:Any, <:Any}, Int128, UInt128} || _plain_value_type_code(T) !== nothing) &&
        return cast(lit(missing), T; strict = false)
    T <: Enum && isconcretetype(T) && return cast_enum(lit(missing), T; strict = false)
    # The message of this one says what is wrong with `T`.
    if !isconcretetype(T) || !(T <: Union{AbstractVector, Tuple, NamedTuple}) || fieldcount(T) == 0
        return first(extend_constant(lit(_empty_series(T; option)), missing, 1))
    end
    T <: AbstractVector && return implode(_null_of(eltype(T), option))
    return as_struct([alias(_null_of(F, option), string(name)) for (name, F) in zip(fieldnames(T), fieldtypes(T))]...)
end
