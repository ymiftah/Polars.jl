"""
    Expr

Internal structure representing a value in a Polars expression.
This should not be constructed directly but rather use helper functions
such as [`col`](@ref).
"""
mutable struct Expr
    ptr::Ptr{polars_expr_t}

    Expr(ptr) = _own_handle!(polars_expr_destroy, new(ptr))
end

"""
    Selector

A column selector, made by a function of [`Selectors`](@ref).

`|`, `&`, `-`, `⊻` and `~` combine selectors into another one. Anywhere else, a selector is the
expression for the columns it selects, so that what is computed from it is computed for every one of
them: `Selectors.numeric() * 2`, `sum(Selectors.numeric())`.
"""
struct Selector
    expr::Expr
end

function Base.show(io::IO, expr::Expr)
    return print(io, String(_written_bytes((user, callback) -> API.polars_expr_show(expr, user, callback))))
end
Base.show(io::IO, selector::Selector) = print(io, "Selector: ", selector.expr)

"""What a function on expressions takes, for its first argument at least. `ccall` accepts either one."""
const ExprLike = Union{Expr, Selector}

Base.unsafe_convert(::Type{Ptr{polars_expr_t}}, expr::Expr) = _handle_ptr(expr)
Base.unsafe_convert(::Type{Ptr{polars_expr_t}}, selector::Selector) = _handle_ptr(selector.expr)
Base.deepcopy_internal(expr::Expr, ::IdDict) = expr # see handles.jl

# `Expr` has no iteration protocol, so without this method it would hit Base's generic
# `broadcastable(x) = collect(x)` fallback and fail with a confusing `MethodError: no method
# matching length(::Expr)` inside a dot-broadcast expression like `col("x") .> 1`. Wrapping in
# `Ref` marks `Expr` as a scalar for broadcasting purposes -- the same idiom
# `AbstractString`/`Symbol`/`Missing` use -- so it participates as-is instead of being iterated.
# Refer to https://docs.julialang.org/en/v1/manual/interfaces/#man-interfaces-broadcasting
Base.Broadcast.broadcastable(expr::ExprLike) = Ref(expr)

Base.convert(::Type{Expr}, selector::Selector) = selector.expr
Base.convert(::Type{Expr}, ::Colon) = col("*")
function Base.convert(::Type{Expr}, v::Int32)
    out = polars_expr_literal_i32(v)
    return Expr(out)
end
# Next to a UInt64 column, an Int64 literal makes polars compute in Float64, which can't tell integers
# from 2^53 on apart. An untyped literal keeps to integers. It becomes an Int64 by itself or next to a
# smaller integer type only if it is as large as these are, so smaller ones need to have the type.
Base.convert(::Type{Expr}, v::Int64) =
    v < 2^53 ? Expr(polars_expr_literal_i64(v)) : _untyped_literal(v)

"""An integer literal that takes the type of the column it is combined with, if it fits in there. Not
for negative ones: these turn a UInt64 column into an Int64 one, and its values above that into nulls."""
_untyped_literal(v::Int64) = Expr(API.polars_expr_literal_untyped_int(v))

_choice(v) = convert(Expr, v)
# The smallest type that holds a negative one is no wider than the column, unless it has to be.
_choice(v::Int64) = v >= 0 ? _untyped_literal(v) :
    v >= typemin(Int8) ? convert(Expr, Int8(v)) :
    v >= typemin(Int16) ? convert(Expr, Int16(v)) :
    v >= typemin(Int32) ? convert(Expr, Int32(v)) : convert(Expr, v)

"""
    _choices(values)::Vector{Expr}

Converts values of which an operation picks one per row. Integers among them must not change the type
of the columns, which for a UInt64 column would be to an inexact Float64.
"""
_choices(values) = any(v -> v isa ExprLike, values) ?
    Expr[_choice(v) for v in values] :
    Expr[convert(Expr, v) for v in values]
function Base.convert(::Type{Expr}, v::UInt32)
    out = polars_expr_literal_u32(v)
    return Expr(out)
end
function Base.convert(::Type{Expr}, v::UInt64)
    out = polars_expr_literal_u64(v)
    return Expr(out)
end
# These have no literal of their own, hence the cast, as for a `Date` below.
Base.convert(::Type{Expr}, v::T) where {T <: Union{Int8, Int16, UInt8, UInt16}} =
    cast(convert(Expr, Int32(v)), T)
Base.convert(::Type{Expr}, v::AbstractIrrational) = convert(Expr, Float64(v))
function Base.convert(::Type{Expr}, v::Bool)
    out = polars_expr_literal_bool(v)
    return Expr(out)
end
function Base.convert(::Type{Expr}, f::Float32)
    out = polars_expr_literal_f32(f)
    return Expr(out)
end
# There is no C function for a Float16 literal, nor for a cast to it. A Float32 holds the same value.
Base.convert(::Type{Expr}, f::Float16) = convert(Expr, Float32(f))
function Base.convert(::Type{Expr}, f::Float64)
    out = polars_expr_literal_f64(f)
    return Expr(out)
end
function Base.convert(::Type{Expr}, ::Missing)
    out = polars_expr_literal_null()
    return Expr(out)
end
function Base.convert(::Type{Expr}, s::String)
    return Expr(polars_expr_literal_utf8(_str(s)...))
end
Base.convert(::Type{Expr}, s::AbstractString) = convert(Expr, String(s))
Base.convert(::Type{Expr}, c::AbstractChar) = convert(Expr, string(c)) # as a column of them is sent
Base.convert(::Type{Expr}, v::AbstractVector) = convert(Expr, DataFrame((; literal = collect(v)))[:literal])
Base.convert(::Type{Expr}, series::Series) = Expr(API.polars_expr_lit_series(series))

# Date/Time/DateTime literals: there is no dedicated `polars_expr_literal_date`/etc. FFI
# primitive, so these compose the existing integer-literal + cast primitives instead, from the
# integers polars itself stores these types as.
#
# One consequence of building these as `cast(lit(integer), dtype)` rather than a genuine literal
# node: `Polars.Meta.is_literal` reports `false` for them (a `Cast(Literal(...))` tree, not a
# `Literal` node) -- cosmetic only, since polars' constant-folding optimizer collapses
# `Cast(Literal(...))` before execution regardless. See docs/src/limitations.md.
function Base.convert(::Type{Expr}, d::Date)
    # days since 1970-01-01
    days = Int32(Dates.value(d - Date(1970, 01, 01)))
    return cast(convert(Expr, days), Date)
end
function Base.convert(::Type{Expr}, t::Dates.Time)
    # nanoseconds since midnight
    ns = Int64(Dates.value(t))
    return cast(convert(Expr, ns), Dates.Time)
end
function Base.convert(::Type{Expr}, dt::DateTime)
    # Microseconds since 1970-01-01, as in a column of `DateTime`s, and as in py-polars. In nanoseconds, an
    # Int64 goes from 1678 to 2262 only, and polars makes a null of each `Date` outside of that when it
    # compares a column of these with the literal, such as of the 9999-12-31 that stands for "no end".
    us = Dates.Microsecond(dt - DateTime(1970, 01, 01)).value
    return cast_datetime(convert(Expr, us); time_unit = :us, strict = false)
end
Base.convert(::Type{Expr}, p::Dates.Nanosecond) =
    cast_duration(convert(Expr, Dates.value(p)); time_unit = :ns, strict = false)
# In nanoseconds if they fit. Polars computes in the coarser of two units, so a
# literal in a coarser one would round the values of the column. A finer one is itself converted.
function Base.convert(::Type{Expr}, p::Dates.FixedPeriod)
    try
        return convert(Expr, Dates.Nanosecond(p))
    catch e
        e isa InexactError || rethrow()
    end
    return cast_duration(convert(Expr, Dates.value(Dates.Microsecond(p))); time_unit = :us, strict = false)
end

# From its digits, since there is no C function for a literal of this type. For the precision, see `_wiretype`.
function Base.convert(::Type{Expr}, x::DataDecimals.AbstractDecimal)
    x = convert(_wiredecimal(DataDecimals.scale(x)), x)
    return cast_decimal(convert(Expr, string(x)), precision(x), DataDecimals.scale(x); strict = false)
end

Base.convert(::Type{Expr}, p::Dates.CompoundPeriod) =
    convert(Expr, _total(p, "can't be a value, as months and years differ in length. Add it to a column of dates instead"))

# Anything else. A `MethodError` would only say that there is no such method of `convert`.
Base.convert(::Type{Expr}, x::Expr) = x
Base.convert(::Type{Expr}, x) =
    throw(ArgumentError("a value of type `$(typeof(x))` can't be used in an expression$(_instead_of(x))"))

_instead_of(x) = ""
_instead_of(::Tuple) = ": use a vector for several values, as in `[1, 2]`"
_instead_of(::Nothing) = ": use `missing` for a null, and `is_null` to find these"
_instead_of(x::Symbol) = ": use `col($(repr(x)))` for the column, or $(repr(string(x))) for the string"
_instead_of(::Real) = ": convert it to a type that polars has first, such as `Int64` or `Float64`"
_instead_of(::Dates.Period) = ", as months and years differ in length. Add it to a column of dates instead"
_instead_of(::Function) = ": use `map_batches` or `map_elements` to call it on a column"

# Derived comparison DSL primitives -- polars' C ABI only wraps `eq`/`lt`/`gt` directly (see
# `@wrap_simple_ops` below); `<=`/`>=`/`!=` compose them with `not`, which preserves polars' null
# propagation correctly (`not` of a null is null, matching what `<=`/`>=`/`!=` must do when an
# operand is incomparable). Not exported -- these are an internal implementation detail of the
# operators below, unlike `eq`/`gt`/`lt`, which mirror real `polars::Expr` methods 1:1.
_le(a::Expr, b::Expr) = not(gt(a, b))
_ge(a::Expr, b::Expr) = not(Base.lt(a, b))
_neq(a::Expr, b::Expr) = not(eq(a, b))

_true_div(a::Expr, b::Expr) = Expr(API.polars_expr_div(a, b))

"""
    Base.lt(a::Polars.Expr, b::Polars.Expr)::Polars.Expr

Elementwise `a < b` -- the named-function form of the `<` operator. Call it qualified as `Base.lt(a, b)`, or use `a < b`.

See also [the polars documentation](https://docs.rs/polars/latest/polars/prelude/enum.Expr.html#method.lt).
"""
Base.lt(a::Expr, b::Expr) = Expr(API.polars_expr_lt(a, b)) # `Base` doesn't export it, so `@wrap_simple_ops` can't make it
Base.lt(a::ExprLike, b) = Base.lt(convert(Expr, a), convert(Expr, b))

@wrap_expr_method eq_missing(expr::Expr, other::Expr) polars_expr_eq_missing """
Compare `expr` with other `Expr` on equality where `missing == missing`: two nulls are equal, and a null
and a value aren't, so the result is never null. `==` gives null as soon as one of them is.""" curried = true
@wrap_expr_method ne_missing(expr::Expr, other::Expr) polars_expr_neq_missing """
Compare `expr` with other `Expr` on non-equality where `missing == missing`: the opposite of
[`eq_missing`](@ref). `!=` gives null as soon as one of them is.""" curried = true
export eq_missing, ne_missing

# For each `op`, this generates (with an `E` for `ExprLike`):
#   - `(E, E)`      -- the plain case. Two selectors have their own `|`, `&` and `-`, see selectors.jl
#   - `(E, Any)` / `(Any, E)`  -- `convert`s the literal side to an `Expr` first
#   - `(E, Missing)` / `(Missing, E)`  -- strictly more specific than Base's own
#     `missing.jl` fallbacks (e.g. `==(::Any, ::Missing) = missing`), which would otherwise tie
#     with the `(E, Any)` method above and make `col("x") == missing` raise a `MethodError:
#     ambiguous`. These route `missing` through `convert(Expr, missing)` -- a real DSL null
#     literal -- so it participates in the DSL's own null-propagation instead of Julia's.
for (op, dsl) in (
        (:(==), :eq), (:!=, :_neq),
        (:<, :(Base.lt)), (:<=, :_le),
        (:>, :gt), (:>=, :_ge),
        (:+, :add), (:-, :sub), (:*, :mul), (:/, :_true_div), (:^, :pow),
        (:&, :and), (:|, :or),
    )
    @eval begin
        Base.$op(a::ExprLike, b::ExprLike) = $dsl(convert(Expr, a), convert(Expr, b))
        Base.$op(a::ExprLike, b) = $dsl(convert(Expr, a), convert(Expr, b))
        Base.$op(a, b::ExprLike) = $dsl(convert(Expr, a), convert(Expr, b))
        Base.$op(a::ExprLike, ::Missing) = $dsl(convert(Expr, a), convert(Expr, missing))
        Base.$op(::Missing, b::ExprLike) = $dsl(convert(Expr, missing), convert(Expr, b))
    end
end

# Months and years have no fixed length, so they can't be a `Duration` value: polars moves the dates by them.
const _CalendarPeriod = Union{Dates.Month, Dates.Quarter, Dates.Year, Dates.CompoundPeriod}
Base.:+(a::ExprLike, p::_CalendarPeriod) = _move(a, p)
Base.:+(p::_CalendarPeriod, a::ExprLike) = _move(a, p)
Base.:-(a::ExprLike, p::_CalendarPeriod) = _move(a, p, -)
_move(a, p::Dates.FixedPeriod, sign = +) = sign(a, p)
_move(a, p::Dates.Period, sign = +) = Dt.offset_by(a, _duration_string(sign(p)))
# One after the other, the longest first, as Julia does.
_move(a, p::Dates.CompoundPeriod, sign = +) = foldl((a, p) -> _move(a, p, sign), p.periods; init = convert(Expr, a))

Base.xor(a, b::ExprLike) = xor(convert(Expr, a), convert(Expr, b))
Base.xor(a::ExprLike, b::ExprLike) = xor(convert(Expr, a), convert(Expr, b))

# Julia rewrites a literal negative exponent, `x^-1`, to a call of `inv`, which an `Expr` hasn't got.
Base.literal_pow(::typeof(^), x::ExprLike, ::Val{p}) where {p} = x^p

"""
    -(expr::Polars.Expr)::Polars.Expr

Unary negation.
"""
Base.:-(expr::ExprLike) = Expr(API.polars_expr_neg(expr))
# Not equivalent to `0 - expr`: on an unsigned-integer column, `0 - expr` silently
# wraps (e.g. `UInt8` `0-1` gives `0xff`) where this raises instead, matching upstream's own
# per-dtype overflow validation.
Base.:+(expr::ExprLike) = convert(Expr, expr)

"""
    /(a::Polars.Expr, b)::Polars.Expr
    /(a, b::Polars.Expr)::Polars.Expr

True divide `a` by `b`: the result is not rounded, so dividing two integer columns gives a `Float64`
one.

Note: a `Decimal` or a `Duration` divided by a number keeps its type.
"""
Base.:/(::Expr, ::Expr)

"""
    fld(a::Polars.Expr, b)::Polars.Expr
    fld(a, b::Polars.Expr)::Polars.Expr
    floor_div(a, b)::Polars.Expr

Floor divide `a` by `b`: the quotient, rounded down.

Note: an integer divided by zero is `missing`, not an error.
"""
Base.fld(a::Expr, b::Expr) = Expr(API.polars_expr_floor_div(a, b))

"""
    mod(a::Polars.Expr, b)::Polars.Expr
    mod(a, b::Polars.Expr)::Polars.Expr

Remainder of `fld(a, b)`, see [`fld`](@ref): it has the sign of `b`.

Note: an integer modulo zero is `missing`, not an error.
"""
Base.mod(a::Expr, b::Expr) = Expr(API.polars_expr_rem(a, b))

"""
    div(a::Polars.Expr, b)::Polars.Expr
    div(a, b::Polars.Expr)::Polars.Expr

The quotient of `a` and `b`, rounded toward zero. Also spelled `a ÷ b`.

Note: polars itself only rounds down, so this takes a few steps more than [`fld`](@ref), which gives
the same if no value is negative. An integer divided by zero is `missing`, not an error. A `Decimal`
or a `Duration` can only be divided with `/`.
"""
Base.div(a::Expr, b::Expr) = fld(a, b) + _rounded_away(a, b) # a `Bool` leaves the type as it is, `1` doesn't

"""
    rem(a::Polars.Expr, b)::Polars.Expr
    rem(a, b::Polars.Expr)::Polars.Expr

Remainder of `div(a, b)`, see [`div`](@ref): it has the sign of `a`. Also spelled `a % b`.

Note: polars itself only has [`mod`](@ref), which gives the same if no value is negative, so this
takes a few steps more. The remainder of an integer and zero is `missing`, not an error.
"""
Base.rem(a::Expr, b::Expr) = when(_rounded_away(a, b), mod(a, b) - b, mod(a, b))

"""Whether rounding `a / b` down took it further from zero: it is negative and not a whole number."""
function _rounded_away(a::Expr, b::Expr)
    m = mod(a, b) # has the sign of `b`
    return (m != 0) & ((m < 0) != (a < 0))
end

for f in (:fld, :mod, :div, :rem)
    @eval Base.$f(a::ExprLike, b) = $f(convert(Expr, a), convert(Expr, b))
    @eval Base.$f(a, b::ExprLike) = $f(convert(Expr, a), convert(Expr, b))
    @eval Base.$f(a::ExprLike, b::ExprLike) = $f(convert(Expr, a), convert(Expr, b))
end

const floor_div = fld
export floor_div

"""
    !expr
    ~expr

Negate a boolean expression, the same as [`Polars.not`](@ref): `filter(df, !(col("x") |> is_in([1, 2])))`.
"""
Base.:!(expr::Expr) = not(expr)
Base.:~(expr::Expr) = not(expr)

"""
    col(name::Union{String,Symbol})::Polars.Expr
    col(names...)::Polars.Expr
    col(names::AbstractVector)::Polars.Expr

Returns an expression referencing a column in a dataframe. The special
column name `"*"` will select all columns in the dataframe.

Several names select multiple columns by name: `col("a", "b") |> sum` sums each of the two.
"""
col(name::AbstractString) = Expr(polars_expr_col(_str(name)...))
col(name::Symbol) = col(String(name))
col(first::ColId, second::ColId, rest::ColId...) = col(ColId[first, second, rest...])
col(names::AbstractVector{<:ColId}) = Expr(polars_expr_cols(_names(names)...))

"""
    _as_expr(x)::Expr

Coerces a column reference to an `Expr`: a `String`/`Symbol` becomes `col(x)`; an existing `Expr`
passes through unchanged. Shared by every verb that accepts either a column name or a full
expression (`select`, `filter`, `group_by`, `sort`, `join`, `over`, ...), in place of each one
repeating its own `ex -> ex isa String ? col(ex) : ex` inline.

A `Series` is a column by itself.

Anything else is an `ArgumentError`.
"""
_as_expr(x::AbstractString) = col(String(x))
_as_expr(x::Symbol) = col(String(x))
_as_expr(x::ExprLike) = convert(Expr, x)
_as_expr(x::Series) = convert(Expr, x)
_as_expr(x) = throw(
    ArgumentError(
        "expected a column, given by its name, an expression or a selector, not a value of type `$(typeof(x))`. " *
            _not_a_column(x)
    )
)

"""The expression of a number: a value, or the name of a column that has one for each row."""
_count(x) = convert(Expr, x)
_count(x::ColId) = _as_expr(x)

_not_a_column(x) = "Use `lit` for a column of a single value"

# Base would compare the expression with each of the values, and fail on the first result, which is no `Bool`.
for T in (:Array, :AbstractRange, :Tuple, :(Base.Any32), :Set) # one each, as Base has methods for these
    @eval Base.in(::ExprLike, ::$T) =
        throw(ArgumentError("`expr in values` can't be an expression: write `is_in(expr, values)` or `expr |> is_in(values)`"))
end
# `sum("a")` is the function of Base, of the characters of a string.
_not_a_column(::AbstractChar) =
    "A function of Base takes the name of a column for text, as in `sum(\"a\")`, `first(\"a\")` or `maximum(\"a\")`: " *
    "write `sum(col(\"a\"))` or `col(\"a\") |> sum`"
_not_a_column(::Bool) =
    "A comparison with the name of a column is one of two strings, as in `\"a\" == \"x\"`, and `ismissing` and `in` are " *
    "about the expression itself: write `col(\"a\") == \"x\"`, `is_null(col(\"a\"))` or `is_in(col(\"a\"), values)`. " *
    "Use `lit` for a column of a single value"
_not_a_column(::Function) =
    "A function with a piped form returns a function when its last argument is left out, as `Strings.strip_chars(expr)` " *
    "does: pass that argument, which is `lit(missing)` where polars has a default"
_not_a_column(::Pair) =
    "Name a new column with `alias`, as in `col(\"a\") * 2 |> alias(\"double\")`, or with a keyword, as in " *
    "`with_columns(df; double = col(\"a\") * 2)`"

"""
    nth(n::Int64)::Polars.Expr

Returns an expression referencing the nth column in a dataframe.
`n` counts from 0: `nth(0)` is the first column. Negative numbers reference columns starting from the
end: `nth(-1)` is the last one.

Note: brackets count from 1, as everywhere in Julia, so `df[:, 1]` is the column of `nth(0)`. Before
Polars.jl 0.11, `nth` counted from 1 as well.
"""
nth(n) = Expr(polars_expr_nth(n))

"""
    element()::Polars.Expr

A placeholder for "the values in this group", used to build the `agg` expression passed to
[`pivot`](@ref) -- e.g. `element() |> sum`, `element() |> first`. In [`Arrays.apply`](@ref Polars.Arrays.apply),
[`Arrays.agg`](@ref Polars.Arrays.agg), `Lists.apply` and `Lists.agg`, it stands for the items of a row.
"""
function element()
    return Expr(API.polars_expr_element())
end

"""
    len()::Polars.Expr

The number of rows in the current context: a whole frame in [`select`](@ref)/[`with_columns`](@ref),
or the current group inside [`agg`](@ref) (e.g. `agg(group_by(df, "g"), len() |> alias("n"))` for a
group-size count). Includes `null`s, unlike [`Polars.count`](@ref) (which only counts non-null
values of a specific expression).
"""
function len()
    return Expr(API.polars_expr_len())
end

@wrap_expr_method alias(expr::Expr, s::AbstractString) polars_expr_alias "Renames the result of this expression to a new name." curried = true
alias(expr::ExprLike, name::Symbol) = alias(expr, String(name))
alias(name::Symbol) = alias(String(name))
@wrap_expr_method prefix(expr::Expr, s::AbstractString) polars_expr_prefix "Adds a prefix to the name of the resulting expression." curried = true
@wrap_expr_method suffix(expr::Expr, s::AbstractString) polars_expr_suffix "Adds a suffix to the name of the resulting expression." curried = true
@wrap_expr_method prefix_fields(expr::Expr, s::AbstractString) polars_expr_prefix_fields "Adds a prefix to every *field name* of a Struct-typed expression (contrast [`prefix`](@ref), which renames the expression's own output name, not its fields)." curried = true
@wrap_expr_method suffix_fields(expr::Expr, s::AbstractString) polars_expr_suffix_fields "Adds a suffix to every *field name* of a Struct-typed expression (contrast [`suffix`](@ref), which renames the expression's own output name, not its fields)." curried = true

"""
    lit(x)::Polars.Expr

Transforms a literal value as an expression which will broadcast when used with other
expressions.

Note: a vector is a column of its values, and a [`Series`](@ref) one that keeps its name.
"""
function lit(v)
    return convert(Expr, v)
end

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
         time_zone::Union{Nothing,AbstractString}=nothing, strict::Bool=true)::Polars.Expr
    cast(dtype::Type; kwargs...)::Base.Callable

Casts the series represented by the expression to the provided `dtype`.

Supported targets: `Missing`, the physical numeric types, `Bool`, `String`, `Vector{UInt8}`
(Binary), `Date`, `Dates.Time`, `DateTime` (naive or timezone-aware -- see `time_unit`/`time_zone`
below), and `Dates.Nanosecond`/`Dates.Microsecond`/`Dates.Millisecond` (Duration, resolution
implied by the chosen `Period` subtype). Any other target raises an error.

A `Decimal{P, S}` of DataDecimals.jl is a target too, short for [`cast_decimal`](@ref). `Categorical`,
`List`, and `Struct` have no Julia type for this form -- see [`cast_categorical`](@ref) for the first.

`time_unit`/`time_zone` only apply to a `DateTime` target (ignored otherwise):
- `time_unit`: one of `:ns`, `:us` (default), `:ms`
- `time_zone`: `nothing` (default, naive) or an IANA time zone name

`strict`: if `true` (default), a value that can't be cast, such as `300` to `UInt8` or `"x"` to `Int64`,
raises a `PolarsError` when the query is run. If `false`, it becomes `missing`.
"""
function cast(
        expr, dtype;
        time_unit::Symbol = :us, time_zone::Union{Nothing, AbstractString} = nothing,
        strict::Bool = true
    )
    if dtype == DateTime
        return cast_datetime(expr; time_unit, time_zone, strict)
    elseif dtype == Dates.Nanosecond
        return cast_duration(expr; time_unit = :ns, strict)
    elseif dtype == Dates.Microsecond
        return cast_duration(expr; time_unit = :us, strict)
    elseif dtype == Dates.Millisecond
        return cast_duration(expr; time_unit = :ms, strict)
    elseif dtype isa Type{<:Decimal}
        return _cast_decimal(expr, dtype; strict)
    end

    value_type = _plain_value_type_code(dtype)
    value_type === nothing && error(
        dtype isa Type ? "could not cast to type $dtype" :
            "could not cast to $(repr(dtype)): the type to cast to is a Julia type, as in `cast(expr, Float64)`"
    )

    return Expr((strict ? API.polars_expr_strict_cast : API.polars_expr_cast)(expr, value_type))
end
cast(dtype; kwargs...) = expr -> cast(expr, dtype; kwargs...)
_cast_decimal(expr, ::Type{<:Decimal{P, S}}; strict::Bool = true) where {P, S} =
    cast_decimal(expr, P, _decimal_scale(S); strict)
_cast_decimal(expr, dtype; strict::Bool = true) = error("could not cast to type $dtype, which has no precision and scale")

"""
    cast_datetime(expr::Polars.Expr; time_unit::Symbol=:us,
                  time_zone::Union{Nothing,AbstractString}=nothing, strict::Bool=true)::Polars.Expr

Casts `expr` to `Datetime(time_unit, time_zone)`.

Also reachable as `cast(expr, DateTime; time_unit, time_zone)` -- this is the underlying
implementation. `Datetime` needs its own entry point because `polars_value_type_t` (what the plain
`cast` dispatches on) can't carry a time unit or time zone.

- `time_unit`: one of `:ns`, `:us` (default), `:ms`
- `time_zone`: `nothing` (default, naive) or an IANA time zone name
- `strict`: whether a value that can't be cast raises an error (default) or becomes `missing`
"""
function cast_datetime(
        expr::ExprLike; time_unit::Symbol = :us, time_zone::Union{Nothing, AbstractString} = nothing,
        strict::Bool = true
    )
    cast = strict ? API.polars_expr_strict_cast_datetime : API.polars_expr_cast_datetime
    return Expr(cast(expr, time_unit, _str(time_zone)...))
end
@curry cast_datetime(; time_unit::Symbol = :us, time_zone::Union{Nothing, AbstractString} = nothing, strict::Bool = true)

"""
    cast_duration(expr::Polars.Expr; time_unit::Symbol=:us, strict::Bool=true)::Polars.Expr

Casts `expr` to `Duration(time_unit)`.

Also reachable via `cast(expr, Dates.Nanosecond|Microsecond|Millisecond)`, which just calls this
with the unit implied by the chosen `Period` subtype -- this named form is for when you'd rather
pass `time_unit` as a keyword.

- `time_unit`: one of `:ns`, `:us` (default), `:ms`
- `strict`: whether a value that can't be cast raises an error (default) or becomes `missing`
"""
function cast_duration(expr::ExprLike; time_unit::Symbol = :us, strict::Bool = true)
    cast = strict ? API.polars_expr_strict_cast_duration : API.polars_expr_cast_duration
    return Expr(cast(expr, time_unit))
end
@curry cast_duration(; time_unit::Symbol = :us, strict::Bool = true)

"""
    cast_decimal(expr::Polars.Expr, precision::Integer, scale::Integer; strict::Bool=true)::Polars.Expr
    cast_decimal(precision::Integer, scale::Integer; strict::Bool=true)::Base.Callable

Casts `expr` to `Decimal(precision, scale)` (`1 <= precision <= 38`; `scale` is the number of
digits after the decimal point). With `strict` (default), a value that can't be cast raises an error,
otherwise it becomes `missing`.

Note: the values of a `Decimal` column are read as `Decimal`s of DataDecimals.jl. With `using
DataDecimals`, `dec"1.25"` is such a value, which can be used in an expression and in a column, and
`cast(expr, Decimal{10, 2})` is the same as `cast_decimal(expr, 10, 2)`.
"""
function cast_decimal(expr::ExprLike, precision::Integer, scale::Integer; strict::Bool = true)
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
filter(df, cast_enum(col("size"), sizes) >= "medium")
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

"""
    when(cond, then)::Polars.Expr
    when(cond, then, otherwise)::Polars.Expr

Start a `when-then-otherwise` expression: evaluates to `then` for rows where `cond` is `true`, and to
`otherwise` for the other rows, or to `missing` if there is no `otherwise`. `then` and `otherwise` are
expressions or plain values (as with [`lit`](@ref)). `cond` is an expression, or the name of a Boolean
column.

Note: a string in the place of `then` or `otherwise` is that string, and not the name of a column:
`when(col("x") > 0, "positive", "other")`. Use [`col`](@ref) for a column.
"""
function when(cond::Union{ExprLike, ColId}, then, otherwise = missing)
    then, otherwise = _choices((then, otherwise))
    out = API.polars_expr_when_then_otherwise(_condition(cond), then, otherwise)
    return Expr(out)
end
when(::Union{ExprLike, ColId}) = throw(
    ArgumentError(
        "when needs the value for the rows where the condition holds: when(cond, then) or " *
            "when(cond, then, otherwise). For several conditions, it is " *
            "when(cond1 => then1, cond2 => then2; otherwise = value)"
    )
)

_condition(cond::ColId) = _as_expr(cond)
_condition(cond) = convert(Expr, cond)

"""
    when(pairs::Pair...; otherwise = missing)::Polars.Expr

Chained `when-then-otherwise` expression. Evaluates each `cond => value` pair in order and takes the
first `value` whose `cond` is `true`, falling back to `otherwise` if none match, or to `missing` if
there is no `otherwise`. Each `cond` is an expression or the name of a Boolean column; each `value` and
`otherwise` are expressions or plain values (as with [`lit`](@ref)).

```julia
when(col("x") == 1 => "one", col("x") == 2 => "two"; otherwise = "other")
```

Note: a string in the place of a `value` or of `otherwise` is that string, and not the name of a column.
"""
function when(pairs::Pair...; otherwise = missing)
    isempty(pairs) && otherwise === missing && throw(
        ArgumentError(
            "when needs a condition and a value: when(cond, then), when(cond, then, otherwise) or " *
                "when(cond1 => then1, cond2 => then2; otherwise = value)"
        )
    )
    conds = Expr[_condition(first(p)) for p in pairs]
    vals = _choices((map(last, pairs)..., otherwise))
    otherwise = pop!(vals)
    return Expr(API.polars_expr_when_then(conds, vals, length(conds), otherwise))
end

# We just copy the rust code here and generate functions on the fly.
@wrap_simple_ops begin
    gen_impl_expr!(polars_expr_keep_name, Expr::keep_name, "Keeps `expr`'s original column name, overriding any rename that would otherwise result from the operation it's applied to (e.g. after an arithmetic operator or a namespaced function call).")
    gen_impl_expr!(polars_expr_to_lowercase, Expr::to_lowercase, "Lowercases the name of the resulting expression.")
    gen_impl_expr!(polars_expr_to_uppercase, Expr::to_uppercase, "Uppercases the name of the resulting expression.")

    gen_impl_expr!(polars_expr_sum, Expr::sum, "Sums the non-null values of `expr`, one result per group (or a single overall value outside a `group_by`).")
    gen_impl_expr!(polars_expr_min, Expr::min, "Returns the minimum non-null value of `expr`, one result per group (or a single overall value outside a `group_by`). Like other aggregations, `NaN` values are ignored -- see [`nan_min`](@ref) to propagate `NaN` into the result instead.")
    gen_impl_expr!(polars_expr_max, Expr::max, "Returns the maximum non-null value of `expr`, one result per group (or a single overall value outside a `group_by`). Like other aggregations, `NaN` values are ignored -- see [`nan_max`](@ref) to propagate `NaN` into the result instead.")
    gen_impl_expr!(polars_expr_arg_min, Expr::arg_min, "Returns the (0-indexed) row position of the minimum value of `expr` within its group.")
    gen_impl_expr!(polars_expr_arg_max, Expr::arg_max, "Returns the (0-indexed) row position of the maximum value of `expr` within its group.")
    gen_impl_expr!(polars_expr_nan_min, Expr::nan_min, "Like [`min`](@ref), but propagates `NaN`: if any value in the group is `NaN`, the result is `NaN` instead of the ordinary minimum.")
    gen_impl_expr!(polars_expr_nan_max, Expr::nan_max, "Like [`max`](@ref), but propagates `NaN`: if any value in the group is `NaN`, the result is `NaN` instead of the ordinary maximum.")

    gen_impl_expr!(polars_expr_floor, Expr::floor, "Rounds each value of `expr` down to the nearest integer.")
    gen_impl_expr!(polars_expr_ceil, Expr::ceil, "Rounds each value of `expr` up to the nearest integer.")
    gen_impl_expr!(polars_expr_abs, Expr::abs, "Absolute value of each value of `expr`.")
    gen_impl_expr!(polars_expr_cos, Expr::cos, "Cosine of each value of `expr`, in radians.")
    gen_impl_expr!(polars_expr_sin, Expr::sin, "Sine of each value of `expr`, in radians.")
    gen_impl_expr!(polars_expr_tan, Expr::tan, "Tangent of each value of `expr`, in radians.")
    gen_impl_expr!(polars_expr_cosh, Expr::cosh, "Hyperbolic cosine of each value of `expr`.")
    gen_impl_expr!(polars_expr_sinh, Expr::sinh, "Hyperbolic sine of each value of `expr`.")
    gen_impl_expr!(polars_expr_tanh, Expr::tanh, "Hyperbolic tangent of each value of `expr`.")
    gen_impl_expr!(polars_expr_arccos, Expr::arccos, "Inverse cosine of each value of `expr`, in radians.")
    gen_impl_expr!(polars_expr_arcsin, Expr::arcsin, "Inverse sine of each value of `expr`, in radians.")
    gen_impl_expr!(polars_expr_arctan, Expr::arctan, "Inverse tangent of each value of `expr`, in radians.")
    gen_impl_expr!(polars_expr_arccosh, Expr::arccosh, "Inverse hyperbolic cosine of each value of `expr`.")
    gen_impl_expr!(polars_expr_arcsinh, Expr::arcsinh, "Inverse hyperbolic sine of each value of `expr`.")
    gen_impl_expr!(polars_expr_arctanh, Expr::arctanh, "Inverse hyperbolic tangent of each value of `expr`.")
    gen_impl_expr!(polars_expr_cot, Expr::cot, "Cotangent of each value of `expr`, in radians.")
    gen_impl_expr!(polars_expr_degrees, Expr::degrees, "Converts each value of `expr` from radians to degrees.")
    gen_impl_expr!(polars_expr_radians, Expr::radians, "Converts each value of `expr` from degrees to radians.")

    gen_impl_expr!(polars_expr_sqrt, Expr::sqrt, "Square root of each value of `expr`.")
    gen_impl_expr!(polars_expr_cbrt, Expr::cbrt, "Cube root of each value of `expr`.")
    gen_impl_expr!(polars_expr_sign, Expr::sign, "Sign of each value of `expr`: `-1`, `0`, or `1` (float dtypes only; `NaN` maps to `NaN`).")
    gen_impl_expr!(polars_expr_exp, Expr::exp, "`e` raised to each value of `expr`.")
    gen_impl_expr!(polars_expr_log1p, Expr::log1p, "Natural logarithm of `1 + expr`, elementwise -- more accurate than `log(lit(ℯ), expr + 1)` for values near zero.")

    gen_impl_expr!(polars_expr_rle, Expr::rle, "Run-length-encodes `expr`: collapses each run of consecutive identical values into one row, a `Struct{len, value}` (see [Struct](@ref expr-struct)) holding the run's length and the repeated value. Consecutive `null`s form a run like any other value.")
    gen_impl_expr!(polars_expr_rle_id, Expr::rle_id, "Maps each value of `expr` to a 0-indexed run ID: rows in the same run of consecutive identical values share an ID, which increments at each run boundary. Unlike [`rle`](@ref), the column keeps its length -- one output row per input row.")

    gen_impl_expr!(polars_expr_n_unique, Expr::n_unique, "Counts the number of distinct values in `expr` (`null` counts as one distinct value), one result per group (or a single overall count outside a `group_by`).")
    gen_impl_expr!(polars_expr_is_duplicated, Expr::is_duplicated, "Row-wise boolean flag: `true` for every occurrence of a value that appears more than once in `expr`. See [`is_unique`](@ref) for the complementary flag.")
    gen_impl_expr!(polars_expr_is_unique, Expr::is_unique, "Row-wise boolean flag: `true` for every value that appears exactly once in `expr`. See [`is_duplicated`](@ref) for the complementary flag.")
    gen_impl_expr!(polars_expr_is_first_distinct, Expr::is_first_distinct, "Row-wise boolean flag: `true` only for the first occurrence of each distinct value in `expr`. See [`is_last_distinct`](@ref) for the complementary flag.")
    gen_impl_expr!(polars_expr_is_last_distinct, Expr::is_last_distinct, "Row-wise boolean flag: `true` only for the last occurrence of each distinct value in `expr`. See [`is_first_distinct`](@ref) for the complementary flag.")
    gen_impl_expr!(polars_expr_count, Expr::count, "Counts the number of non-null values in `expr`, one result per group (or a single overall count outside a `group_by`). See [`null_count`](@ref) for the complementary count.")
    gen_impl_expr!(polars_expr_first, Expr::first, "Returns the first value of `expr` within its group, by row order (not sorted order).")
    gen_impl_expr!(polars_expr_last, Expr::last, "Returns the last value of `expr` within its group, by row order (not sorted order).")

    gen_impl_expr!(polars_expr_not, Expr::not, "Logical negation of a boolean expression: `true`↔`false`, and `null` stays `null` (matches polars' three-valued logic). Also written `!expr` or `~expr`.")
    gen_impl_expr!(polars_expr_is_finite, Expr::is_finite, "Row-wise boolean flag: `true` where the (float) value is finite (neither `±Inf` nor `NaN`); `null` stays `null`.")
    gen_impl_expr!(polars_expr_is_infinite, Expr::is_infinite, "Row-wise boolean flag: `true` where the (float) value is `Inf` or `-Inf`; `null` stays `null`.")
    gen_impl_expr!(polars_expr_is_nan, Expr::is_nan, "Row-wise boolean flag: `true` where the (float) value is `NaN`; `null` stays `null` (a `null` is not `NaN`).")
    gen_impl_expr!(polars_expr_is_null, Expr::is_null, "Row-wise boolean flag: `true` where the value is `null`.")
    gen_impl_expr!(polars_expr_is_not_null, Expr::is_not_null, "Row-wise boolean flag: `true` where the value is not `null`.")
    gen_impl_expr!(polars_expr_null_count, Expr::null_count, "Counts the number of `null` values in `expr`, one result per group (or a single overall count outside a `group_by`). See [`count`](@ref) for the complementary count.")
    gen_impl_expr!(polars_expr_drop_nans, Expr::drop_nans, "Removes `NaN` values from `expr`, shortening the column. Compare the frame-level `drop_nans` (see [DataFrame](@ref)), which drops whole rows instead of individual values.")
    gen_impl_expr!(polars_expr_drop_nulls, Expr::drop_nulls, "Removes `null` values from `expr`, shortening the column -- the expression-level counterpart to the frame-level `drop_nulls` (see [DataFrame](@ref)), which drops whole rows instead of individual values.")

    gen_impl_expr!(polars_expr_implode, Expr::implode, "Collects every value of `expr` in the current context (or per group, inside `agg`) into a single `List` value (see [List](@ref expr-list)).")
    gen_impl_expr!(polars_expr_reverse, Expr::reverse, "Reverses the row order of `expr`'s values.")

    gen_impl_expr!(polars_expr_arg_unique, Expr::arg_unique, "The row indices of the first occurrence of each distinct value of `expr`, counting from 0, in order of first appearance.")
    gen_impl_expr!(polars_expr_to_physical, Expr::to_physical, "The physical (storage) representation of `expr` -- e.g. a `Date` becomes its `Int32` days-since-epoch, a `Categorical` its `UInt32` index. Leaves already-physical dtypes unchanged.")
    gen_impl_expr!(polars_expr_lower_bound, Expr::lower_bound, "A single-row column holding the smallest value `expr`'s dtype can represent.")
    gen_impl_expr!(polars_expr_upper_bound, Expr::upper_bound, "A single-row column holding the largest value `expr`'s dtype can represent.")

    gen_impl_expr_binary!(polars_expr_eq, Expr::eq, "Elementwise equality between `a` and `b` -- the named-function form of `a .== b` (see [Named binary functions](@ref)). Comparing against `null` gives `null`, not `false` (three-valued logic).")
    gen_impl_expr_binary!(polars_expr_gt, Expr::gt, "Elementwise `a > b` -- the named-function form of `a .> b`.")
    gen_impl_expr_binary!(polars_expr_or, Expr::or, "Elementwise logical OR between two boolean expressions -- the named-function form of `a .| b`.")
    gen_impl_expr_binary!(polars_expr_xor, Expr::xor, "Elementwise logical XOR between two boolean expressions -- the named-function form of `a .⊻ b`.")
    gen_impl_expr_binary!(polars_expr_and, Expr::and, "Elementwise logical AND between two boolean expressions -- the named-function form of `a .& b`.")

    gen_impl_expr_binary!(polars_expr_pow, Expr::pow, "Elementwise `a ^ b` -- the named-function form of the `^` operator.")
    gen_impl_expr_binary!(polars_expr_add, Expr::add, "Elementwise `a + b` -- the named-function form of the `+` operator.")
    gen_impl_expr_binary!(polars_expr_sub, Expr::sub, "Elementwise `a - b` -- the named-function form of the `-` operator.")
    gen_impl_expr_binary!(polars_expr_mul, Expr::mul, "Elementwise `a * b` -- the named-function form of the `*` operator.")
    # The division operations are hand-written (near the operator overload loop), not generated here --
    # it needs literal-argument `convert` overloads the macro's plain `(Expr, Expr)` shape can't
    # express (mirroring `is_in`/`fill_null`'s own curried forms further down).

    gen_impl_expr_binary!(polars_expr_fill_null, Expr::fill_null, "Replaces every `null` value in `a` with the corresponding value of `b`.\n\n!!! note \"Has a curried form\"\n    `fill_null(value)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
    gen_impl_expr_binary!(polars_expr_fill_nan, Expr::fill_nan, "Replaces every `NaN` value in `a` with the corresponding value of `b`.\n\n!!! note \"Has a curried form\"\n    `fill_nan(value)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
    gen_impl_expr_binary!(polars_expr_is_in, Expr::is_in, "Row-wise boolean flag: `true` where the value of `a` appears in `b`, a `Vector` or `Set` of values or a `List` expression.\n\n!!! note \"Has a curried form\"\n    `is_in(values)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)

    gen_impl_expr_binary!(polars_expr_shift, Expr::shift, "Shifts `a`'s values down by `b` rows (negative `b` shifts up), filling the vacated positions with `null`.\n\n!!! note \"Has a curried form\"\n    `shift(n)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
    gen_impl_expr_binary!(polars_expr_pct_change, Expr::pct_change, "Percent change between each value of `a` and the value `b` rows earlier: `(a[i] - a[i-b]) / a[i-b]`.\n\n!!! note \"Has a curried form\"\n    `pct_change(n)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)

    gen_impl_expr_binary!(polars_expr_arctan2, Expr::arctan2, "Two-argument inverse tangent: `arctan2(y, x)` is the angle in radians between the positive x-axis and the point `(x, y)`, using both signs to pick the correct quadrant. Note the `y`-then-`x` argument order, matching upstream polars and C's `atan2`.")
    gen_impl_expr_binary!(polars_expr_dot, Expr::dot, "The dot product of two columns: the sum of their elementwise product, as a single row.")
end

# See `Count` in `src/macros.jl`.
for f in (:shift, :pct_change, :dot, :arctan2)
    @eval $f(a::ExprLike, b::ColId) = $f(a, _count(b))
end

"""
    entropy(expr::Polars.Expr; base::Real=ℯ, normalize::Bool=true)::Polars.Expr
    entropy(; base::Real=ℯ, normalize::Bool=true)

The Shannon entropy of `expr`'s value distribution, as a single row. `base` is the logarithm base
(`ℯ` for nats, `2` for bits); `normalize=true` normalizes the counts into probabilities first.

!!! note "Has a curried form"
    The keyword-only method above, for `|>` pipelines.
"""
@wrap_expr_method entropy(expr::Expr; base::Real = ℯ, normalize::Bool = true) polars_expr_entropy curried = true

"""
    extend_constant(expr::Polars.Expr, value, n)::Polars.Expr

Appends `n` copies of `value` to the end of `expr`. `value` and `n` may be expressions or plain
scalars; `value` may be `missing`, which appends nulls.
"""
@wrap_expr_method extend_constant(expr::Expr, value::Expr, n::Count) polars_expr_extend_constant

"""
    shuffle(expr::Polars.Expr; seed::Union{Nothing,Integer}=nothing)::Polars.Expr

Randomly permutes `expr`'s values. `seed` makes the permutation reproducible; `nothing` (the
default) draws a fresh seed from the OS each call.
"""
@wrap_expr_method shuffle(expr::Expr; seed::Union{Nothing, Integer} = nothing) polars_expr_shuffle

"""
    Base.reshape(expr::Polars.Expr, dims::Integer...)::Polars.Expr

Reshapes `expr` into an `Array`-dtype column of the given dimensions. A `-1` as the *first*
dimension is inferred from the length (only that position; a `-1` elsewhere raises a
`PolarsError`).

Note: each value of an `Array` column is read as a `Vector`, like that of a `List` column.
"""
function Base.reshape(expr::ExprLike, dims::Integer...)
    isempty(dims) && throw(ArgumentError("reshape needs at least one dimension"))
    return Expr(API.polars_expr_reshape(expr, collect(Int64, dims), length(dims)))
end

export entropy, extend_constant, shuffle

"""
    unique(expr::Polars.Expr; maintain_order::Bool=false)::Polars.Expr

Returns the distinct values of `expr`, shortening the column. Inside `agg`, per-group distinct
values are automatically collected into a `List` (see [List](@ref expr-list)) so the aggregation
still produces one row per group.

`maintain_order` (default `false`) preserves the order values first appear in; the default allows
more optimization but does not guarantee any particular order. This is a separate, hand-written
method (not `@generate_expr_fns`-derived like most other `Expr` methods) precisely because it
needs this extra keyword, dispatching between polars' own `Expr::unique`/`Expr::unique_stable`.

!!! note
    Extends `Base.unique` (which otherwise operates on collections); `unique` collides with an
    exported `Base` name, so this is `Base.unique(...)`, not a plain `function unique(...)` -- see
    the matching note on [`tail`](@ref)'s definition for why that distinction matters.
"""
Base.unique(expr::ExprLike; maintain_order::Bool = false) =
    Expr(maintain_order ? API.polars_expr_unique_stable(expr) : API.polars_expr_unique(expr))

@wrap_expr_method flatten(expr::Expr; empty_as_null::Bool = true, keep_nulls::Bool = true) polars_expr_flatten "Explodes a `List`-typed `expr` back into one row per element -- the expression-level inverse of [`implode`](@ref). `empty_as_null`: an empty list produces one `null` row when `true` (default), rather than disappearing. `keep_nulls`: a `null` list entry produces one `null` row when `true` (default), rather than disappearing."
export flatten

"""
    all(expr::Polars.Expr; ignore_nulls::Bool=true)::Polars.Expr

Whether every value of `expr` is `true`, one result per group (or a single overall value outside
a `group_by`). If `ignore_nulls` is `false`, three-valued (Kleene) logic applies: a `null` present
with no `false` value makes the result `null`. Extends `Base.all` (a Base-exported name) rather
than being a plain function, so it's reachable unqualified -- see [`any`](@ref) for the
complementary reduction, and the top-level [`all_horizontal`](@ref)/[`any_horizontal`](@ref) for
the row-wise (not per-column) versions across multiple expressions.
"""
@wrap_expr_method Base.all(expr::Expr; ignore_nulls::Bool = true) polars_expr_all

"""
    any(expr::Polars.Expr; ignore_nulls::Bool=true)::Polars.Expr

Whether any value of `expr` is `true`, one result per group (or a single overall value outside
a `group_by`). If `ignore_nulls` is `false`, three-valued (Kleene) logic applies: a `null` present
with no `true` value makes the result `null`. See [`all`](@ref) for the complementary reduction.
"""
@wrap_expr_method Base.any(expr::Expr; ignore_nulls::Bool = true) polars_expr_any

"""
    log(base::Polars.Expr, x::Polars.Expr)::Polars.Expr

Logarithm of `x` in base `base` -- e.g. `log(lit(2), col("x"))` for log base 2. For the natural
logarithm, use `lit(ℯ)`.

!!! note "The base comes first"
    Argument order matches `Base.log(b, x)`, where the base is the first argument
    (`log(2, 8) == 3`). Both arguments are expressions, so writing them the other way round
    produces a different number rather than an error.
"""
function Base.log(base::ExprLike, x::ExprLike)
    out = API.polars_expr_log(x, base)
    return Expr(out)
end

Base.log(base::Real, x::ExprLike) = log(convert(Expr, base), x)

"""
    log(expr::Polars.Expr)::Polars.Expr

Compute the natural logarithm of `expr`.
"""
Base.log(expr::ExprLike) = log(convert(Expr, ℯ), expr)

"""
    log10(expr::Polars.Expr)::Polars.Expr

Base-10 logarithm of each value of `expr`.
"""
Base.log10(expr::ExprLike) = log(convert(Expr, 10), expr)

"""
    log2(expr::Polars.Expr)::Polars.Expr

Base-2 logarithm of each value of `expr`.
"""
Base.log2(expr::ExprLike) = log(convert(Expr, 2), expr)

"""
    maximum(expr::Polars.Expr)::Polars.Expr

The same as [`max(expr)`](@ref Base.max(::Polars.Expr)), under the name that Julia has for the largest value of a collection.
"""
Base.maximum(expr::ExprLike) = max(expr)

"""
    minimum(expr::Polars.Expr)::Polars.Expr

The same as [`min(expr)`](@ref Base.min(::Polars.Expr)), under the name that Julia has for the smallest value of a collection.
"""
Base.minimum(expr::ExprLike) = min(expr)

"""
    has_nulls(expr::Polars.Expr)::Polars.Expr

Whether `expr` contains any `null` value, one result per group (or a single overall value outside
a `group_by`).
"""
has_nulls(expr::ExprLike) = null_count(expr) > 0
export has_nulls

# `is_in` checks against a list, so a vector becomes a single one. `convert(Expr, ::AbstractVector)` has a row
# for each value instead.
is_in(expr::ExprLike, other::AbstractVector) = is_in(expr, implode(convert(Expr, other)))
is_in(other::AbstractSet) = is_in(collect(other))
is_in(expr::ExprLike, other::AbstractSet) = is_in(expr, collect(other))

# `log`/`rem` (and, elsewhere, `replace`/`diff`/`round`) deliberately get no curry at all. It isn't
# a dispatch-ambiguity concern, Julia always prefers Base's own concrete-type methods (e.g.
# `log(::Float64)`) over anything added here, so no ambiguity would occur. It's type piracy: a
# curry that's actually useful for plain numeric literals needs an untyped or broadly-typed second
# argument, which means claiming argument-type combinations Base currently leaves undefined (e.g.
# `log(1, 2)` on two bare `Int`s is a `MethodError` today). That silently changes global Base
# behavior for types this package doesn't own -- Aqua's piracy check flags it, and it's fragile
# against future Base/other-package additions for the same combination.
#
# A curry typed narrowly to `Expr` would avoid the piracy, but would then only accept
# already-constructed `Expr`s, not bare literals -- defeating the ergonomic point of currying at
# all, so it isn't worth doing either.

# See `_choices`: the value fills in for a null, so it doesn't change the column's type.
fill_null(expr::ExprLike, value::Int64) = fill_null(expr, _choice(value))

"""
    fill_null(expr::Polars.Expr; strategy::Symbol, limit::Union{Nothing,Integer}=nothing)::Polars.Expr
    fill_null(; strategy::Symbol, limit::Union{Nothing,Integer}=nothing)

Replaces every `null` value in `expr` using a fill *strategy* instead of a fixed value (see the
2-arg `fill_null(expr, value)` above for that form).

`strategy` is one of:
- `:forward`/`:backward` -- propagate the nearest non-null value in that direction; `limit` caps
  how many consecutive nulls a single value may fill (`nothing` for unlimited)
- `:mean`/`:min`/`:max` -- the column's own aggregate
- `:zero`/`:one` -- a fixed numeric fill, dtype-appropriate

`limit` only applies to `:forward`/`:backward` and is ignored otherwise.

!!! note "Has a curried form"
    The keyword-only method above, for `|>` pipelines.
"""
function fill_null(expr::ExprLike; strategy::Union{Nothing, Symbol} = nothing, limit::Union{Nothing, Integer} = nothing)
    if strategy === nothing
        limit === nothing || throw(ArgumentError("fill_null: `limit` is for a `strategy`, and there is none"))
        return x -> fill_null(x, expr) # `col("x") |> fill_null(col("y"))`
    end
    return Expr(API.polars_expr_fill_null_with_strategy(expr, strategy, Nullable(limit)))
end
@curry fill_null(; strategy::Symbol, limit::Union{Nothing, Integer} = nothing)

"""
    forward_fill(expr::Polars.Expr; limit::Union{Nothing,Integer}=nothing)::Polars.Expr
    forward_fill(; limit::Union{Nothing,Integer}=nothing)

Fills every `null` value in `expr` with the last non-null value seen before it. `limit` caps
how many consecutive nulls a single value may fill (`nothing` for unlimited). Shorthand for
`fill_null(expr; strategy=:forward, limit)`.

!!! note "Has a curried form"
    The keyword-only method above, for `|>` pipelines.
"""
forward_fill(expr::ExprLike; limit::Union{Nothing, Integer} = nothing) = fill_null(expr; strategy = :forward, limit)
@curry forward_fill(; limit::Union{Nothing, Integer} = nothing)

"""
    backward_fill(expr::Polars.Expr; limit::Union{Nothing,Integer}=nothing)::Polars.Expr
    backward_fill(; limit::Union{Nothing,Integer}=nothing)

Fills every `null` value in `expr` with the next non-null value found after it. `limit` caps
how many consecutive nulls a single value may fill (`nothing` for unlimited). Shorthand for
`fill_null(expr; strategy=:backward, limit)`.

!!! note "Has a curried form"
    The keyword-only method above, for `|>` pipelines.
"""
backward_fill(expr::ExprLike; limit::Union{Nothing, Integer} = nothing) = fill_null(expr; strategy = :backward, limit)
@curry backward_fill(; limit::Union{Nothing, Integer} = nothing)

export forward_fill, backward_fill

@wrap_expr_method shift_and_fill(expr::Expr, n::Count, fill_value::Expr) polars_expr_shift_and_fill "Like [`shift`](@ref), but the positions vacated by the shift are filled with `fill_value` instead of `missing`."
# See `_choices`: the value fills in for a null, so it doesn't change the column's type.
shift_and_fill(expr::ExprLike, n, fill_value::Int64) = shift_and_fill(expr, _count(n), _choice(fill_value))
export shift_and_fill

"""
    round(expr::Polars.Expr, decimals::Integer=0; mode::Symbol=:half_to_even)::Polars.Expr

Rounds to `decimals` decimal places, breaking ties according to `mode`: one of
`:half_to_even` (default, banker's rounding), `:half_away_from_zero`, `:to_zero`.
"""
@wrap_expr_method Base.round(expr::Expr, decimals::Integer = 0; mode::Symbol = :half_to_even) polars_expr_round

@wrap_expr_method round_sig_figs(expr::Expr, digits::Integer) polars_expr_round_sig_figs "Round to a number of significant figures." curried = true

"""
    trunc(expr::Polars.Expr, decimals::Integer=0)::Polars.Expr

Truncate underlying floating point array toward zero to given decimal.
"""
@wrap_expr_method Base.trunc(expr::Expr, decimals::Integer = 0) polars_expr_truncate

"""
    is_close(a::Polars.Expr, b; abs_tol=0.0, rel_tol=1e-9, nans_equal::Bool=false)::Polars.Expr

Check whether floating point values are close to each other: whether their difference is at most `abs_tol`,
or at most `rel_tol` times the larger of their absolute values. `b` is a number, an expression, or the name
of a column.

- `abs_tol`: the largest difference, which can't be negative.
- `rel_tol`: the largest difference relative to the values, which can't be negative.
- `nans_equal`: whether two `NaN`s are close to each other.

Note: `a ≈ b` does the same with the tolerance of Julia's `isapprox`, about `1.5e-8` relative to the values.
"""
@wrap_expr_method is_close(expr::Expr, other::Count; abs_tol::Real = 0.0, rel_tol::Real = 1.0e-9, nans_equal::Bool = false) polars_expr_is_close curried = true

"""
    a ≈ b
    isapprox(a, b; atol=0, rtol=atol > 0 ? 0 : √eps(), nans::Bool=false)::Polars.Expr

Check whether floating point values are close to each other, as `isapprox` does for `Float64` in Julia. One
of `a` and `b` can be a number. See [`is_close`](@ref) for the tolerances of Polars.

Note: columns of integers and of `Float32` have the default tolerance of `Float64` too, where Julia has none
for integers, and a larger one for `Float32`.
"""
function Base.isapprox(a::ExprLike, b::ExprLike; atol::Real = 0, rtol::Real = atol > 0 ? 0 : √eps(Float64), nans::Bool = false)
    return is_close(a, b; abs_tol = atol, rel_tol = rtol, nans_equal = nans)
end
Base.isapprox(a::ExprLike, b::Number; options...) = isapprox(a, convert(Expr, b); options...)
Base.isapprox(a::Number, b::ExprLike; options...) = isapprox(convert(Expr, a), b; options...)

export round_sig_figs, is_close

@wrap_expr_method clip(expr::Expr, min::Count, max::Count) polars_expr_clip "Clips the values to the `[min, max]` range (values outside are set to the nearest bound)." curried = true
export clip

@wrap_expr_method clip_min(expr::Expr, min::Count) polars_expr_clip_min "Clips values below `min` up to `min` (values `>= min`, and any `missing`, pass through unchanged). The single-sided counterpart to [`clip`](@ref); see [`clip_max`](@ref) for the upper-bound-only form." curried = true

@wrap_expr_method clip_max(expr::Expr, max::Count) polars_expr_clip_max "Clips values above `max` down to `max` (values `<= max`, and any `missing`, pass through unchanged). The single-sided counterpart to [`clip`](@ref); see [`clip_min`](@ref) for the lower-bound-only form." curried = true

export clip_min, clip_max

"""
    is_between(expr::Polars.Expr, lower_bound, upper_bound; closed::Symbol=:both)::Polars.Expr

Check if the values are between `lower_bound` and `upper_bound` (accepted as expressions or
literals). Returns a `Boolean` expression.

`closed` controls which sides of the interval are inclusive: `:both` (default), `:left`, `:right`,
or `:none`.

If `lower_bound` is greater than `upper_bound`, the result is `false` everywhere, since no value
can satisfy the condition.
"""
@wrap_expr_method is_between(
    expr::Expr, lower_bound::Expr, upper_bound::Expr; closed::Symbol = :both
) polars_expr_is_between curried = true

export is_between

"""
    replace(expr::Polars.Expr, old, new)::Polars.Expr
    replace(expr::Polars.Expr, old_new::Pair...)::Polars.Expr
    replace(expr::Polars.Expr, mapping::AbstractDict)::Polars.Expr

Replaces values equal to `old` with the corresponding `new` value. `old` and `new` are single values,
vectors of the same length, or expressions. Values not found in `old` are left unchanged.

The values can also be given as pairs, `replace(col("size"), "S" => "small", "L" => "large")`, or as a
dictionary.
"""
@wrap_expr_method Base.replace(expr::Expr, old::Expr, new::Expr) polars_expr_replace
Base.replace(expr::ExprLike, pair::Pair, pairs::Pair...) = replace(expr, _old_new((pair, pairs...))...)
Base.replace(expr::ExprLike, mapping::AbstractDict) =
    isempty(mapping) ? convert(Expr, expr) : replace(expr, _old_new(mapping)...)

"""The keys and the values of pairs or of a dictionary, each with the element type that they have in common."""
function _old_new(pairs)
    isempty(pairs) && throw(ArgumentError("replace_strict needs at least one value to replace"))
    return [first(pair) for pair in pairs], [last(pair) for pair in pairs]
end

"""
    replace_strict(expr::Polars.Expr, old, new; default=nothing)::Polars.Expr
    replace_strict(expr::Polars.Expr, old_new::Pair...; default=nothing)::Polars.Expr
    replace_strict(expr::Polars.Expr, mapping::AbstractDict; default=nothing)::Polars.Expr

Like [`replace`](@ref), but values not found in `old` take the value `default`. If that is not given,
finding one raises an error when the query runs; pass `default = missing` to make them `null`.
"""
function replace_strict(expr::ExprLike, old, new; default = nothing)
    old = convert(Expr, old)
    new = convert(Expr, new)
    default = default === nothing ? C_NULL : convert(Expr, default)
    return Expr(API.polars_expr_replace_strict(expr, old, new, default))
end

@curry replace_strict(old, new; default = nothing)
replace_strict(expr::ExprLike, pair::Pair, pairs::Pair...; default = nothing) =
    replace_strict(expr, _old_new((pair, pairs...))...; default)
replace_strict(expr::ExprLike, mapping::AbstractDict; default = nothing) =
    replace_strict(expr, _old_new(mapping)...; default)
replace_strict(pair::Pair, pairs::Pair...; default = nothing) = expr -> replace_strict(expr, pair, pairs...; default)
replace_strict(mapping::AbstractDict; default = nothing) = expr -> replace_strict(expr, mapping; default)

export replace_strict

"""
    prod(expr::Polars.Expr)::Polars.Expr

Product of the values.

"""
@wrap_expr_method Base.prod(expr::Expr) polars_expr_product

"""
    over(expr::Polars.Expr, partition_by...; mapping_strategy::Symbol=:group_to_rows,
         order_by=nothing, descending::Bool=false, nulls_last::Bool=false)::Polars.Expr

Applies `expr` within groups defined by `partition_by` (columns or expressions), broadcasting
the per-group result back over every row of that group — e.g. `col("x") |> sum |> over("g")`
returns, per row, the sum of `x` within that row's `g` group.

- `mapping_strategy`: how the per-group result maps back onto rows -- `:group_to_rows` (default,
  one output value per input row, in the original row order), `:explode` (concatenate each
  group's result in group order -- only sensible when the frame is already sorted by
  `partition_by`), or `:join` (collect each group's result into a list, joined back onto every
  row of that group).
- `order_by`: an optional column/expression (string/symbol/`Expr`), or a vector of several, to sort by
  *within* each group before evaluating `expr`, without affecting the frame's own row order.
  `descending`/`nulls_last` control that ordering.

Without any `partition_by`, the whole frame is one group.
"""
function over(
        expr::ExprLike, partition_by...;
        mapping_strategy::Symbol = :group_to_rows,
        order_by = nothing,
        descending::Bool = false,
        nulls_last::Bool = false
    )
    partition_by = _expr_vector(partition_by)
    if order_by isa Union{AbstractVector, Tuple}
        # What polars does itself for several.
        order_by = length(order_by) == 1 ? only(order_by) : as_struct(order_by...)
    end
    order_by = order_by === nothing ? C_NULL : _as_expr(order_by)
    out = API.polars_expr_over(
        expr, partition_by, length(partition_by), order_by, descending, nulls_last, mapping_strategy
    )
    return Expr(out)
end

"""
    over(partition_by...; kwargs...)::Base.Callable

Curried form of [`over`](@ref) for use with `|>`, mirroring Python polars' `.over("g")` — e.g.
`col("x") |> sum |> over("g")`. Only accepts column names (`String`s, `Symbol`s, or `Vector`s of them), not `Expr` partition keys
(an `Expr` argument is ambiguous with `over`'s own `expr` argument and always resolves to that
instead); for expression-valued partition keys, call `over(expr, partition_by...)` directly.
`kwargs` (`mapping_strategy`/`order_by`/`descending`/`nulls_last`) forward to `over` unchanged.
"""
over(partition_by::Vararg{Union{ColId, AbstractVector{<:ColId}}}; kwargs...) =
    expr -> over(expr, partition_by...; kwargs...)

export over

"""
    sort_by(expr::Polars.Expr, by...; rev=false, nulls_last::Bool=false, maintain_order::Bool=false)::Polars.Expr

Sorts the values of `expr` according to `by` (columns or expressions), rather than by `expr`'s
own values -- typically used inside [`over`](@ref)/[`agg`](@ref) for "most recent row per group",
"top N per group", etc. `rev` is either a single `Bool` (applied to every `by` expression) or a
`Vector{Bool}` the same length as `by`.
"""
function sort_by(expr::ExprLike, by...; rev = false, nulls_last::Bool = false, maintain_order::Bool = false)
    by = _expr_vector(by)
    n_by = length(by)
    return Expr(API.polars_expr_sort_by(expr, by, n_by, _descending(rev, n_by), nulls_last, maintain_order))
end

"""
    sort_by(by...; rev=false, nulls_last::Bool=false, maintain_order::Bool=false)::Base.Callable

Curried form of [`sort_by`](@ref) for use with `|>` — e.g. `col("x") |> sort_by("y"; rev=true)`.
Only accepts column names (`String`s, `Symbol`s, or `Vector`s of them), not `Expr` by-keys (an `Expr` argument is ambiguous
with `sort_by`'s own `expr` argument and always resolves to that instead); for expression-valued
by-keys, call `sort_by(expr, by...; kwargs...)` directly.
"""
function sort_by(by::Vararg{Union{ColId, AbstractVector{<:ColId}}}; rev = false, nulls_last::Bool = false, maintain_order::Bool = false)
    return expr -> sort_by(expr, by...; rev, nulls_last, maintain_order)
end

export sort_by

"""
    arg_sort(expr::Polars.Expr; descending::Bool=false, nulls_last::Bool=false)::Polars.Expr

Returns the index values that would sort `expr`, counting from 0.
"""
@wrap_expr_method arg_sort(
    expr::Expr; descending::Bool = false, nulls_last::Bool = false
) polars_expr_arg_sort curried = true

export arg_sort

@wrap_simple_ops begin
    gen_impl_expr!(polars_expr_peak_min, Expr::peak_min, "Get a boolean mask of the local minimum peaks: `true` where a value is smaller than both of its neighbours.")
    gen_impl_expr!(polars_expr_peak_max, Expr::peak_max, "Get a boolean mask of the local maximum peaks: `true` where a value is larger than both of its neighbours.")
end

"""
    index_of(expr::Polars.Expr, element)::Polars.Expr

Find the index of a value: that of the first occurrence of `element` in `expr`, 0-based, or `null`
if it's not found. `element` is a plain value, which may be `missing`, or an expression that gives a
single value.

It is an error if `element` can't be of the type of the column without losing something, such as a
`Float64` in an integer column.
"""
index_of(expr::ExprLike, element) = Expr(API.polars_expr_index_of(expr, _index_of_element(element)))

@curry index_of(element)

# A literal has to be of a type that goes into that of the column without a loss, whatever its value: so a
# number has no type, a `DateTime` or a duration has the unit it has in Julia, and a decimal its own digits only.
_index_of_element(x) = convert(Expr, x)
_index_of_element(x::Integer) =
    typemin(Int64) <= x <= typemax(Int64) ? _untyped_literal(Int64(x)) : convert(Expr, x)
_index_of_element(x::Bool) = convert(Expr, x)
_index_of_element(x::Float64) = Expr(API.polars_expr_literal_untyped_float(x))
_index_of_element(x::Dates.Millisecond) = cast_duration(convert(Expr, x); time_unit = :ms, strict = false)
_index_of_element(x::Dates.Microsecond) = cast_duration(convert(Expr, x); time_unit = :us, strict = false)
_index_of_element(x::DateTime) = cast_datetime(convert(Expr, x); time_unit = :ms, strict = false)
_index_of_element(x::Decimal) = _cast_decimal(convert(Expr, x), typeof(x); strict = false)

"""
    arg_true(expr::Polars.Expr)::Polars.Expr

Get the indices where `expr` evaluates `true`, 0-based. [`arg_where`](@ref) is another name of it.
"""
arg_true(expr::ExprLike) = Expr(API.polars_expr_arg_where(expr))

"""
    arg_where(condition::Polars.Expr)::Polars.Expr

Get the indices where `condition` evaluates `true`, 0-based. The same as [`arg_true`](@ref).
"""
arg_where(condition::ExprLike) = arg_true(condition)

"""
    search_sorted(expr::Polars.Expr, element; side::Symbol=:any, descending::Bool=false)::Polars.Expr

Find indices where elements should be inserted to maintain order: for each value of `element`, an index
of `expr`, 0-based, at which it could be inserted with `expr` staying sorted. `expr` has to be
sorted already.

- `element`: a plain value, a vector of them, or an expression.
- `side`: `:any` (default) returns any of the suitable indices, `:left` the leftmost of them, and `:right`
  the rightmost.
- `descending`: whether `expr` is sorted in descending order.
"""
function search_sorted(expr::ExprLike, element; side::Symbol = :any, descending::Bool = false)
    return Expr(API.polars_expr_search_sorted(expr, convert(Expr, element), side, descending))
end

@curry search_sorted(element; side::Symbol = :any, descending::Bool = false)

"""
    repeat_by(expr::Polars.Expr, by)::Polars.Expr

Repeat the column `n` times, where `n` is determined by the values in `by`. This yields an `Expr` of
dtype `List`: each value becomes a list of `n` copies of it. `by` is a number, the name of a column or an
expression.
"""
repeat_by(expr::ExprLike, by) = Expr(API.polars_expr_repeat_by(expr, _as_expr(by)))
repeat_by(expr::ExprLike, by::Real) = repeat_by(expr, convert(Expr, by))

"""
    repeat_by(by)::Base.Callable

Curried form of [`repeat_by`](@ref) for use with `|>`. `by` is a number or the name of a column.
"""
repeat_by(by::Union{Integer, ColId}) = expr -> repeat_by(expr, by)

"""
    hash_values(expr::Polars.Expr; seed::Integer=0, seed_1::Integer=seed, seed_2::Integer=seed,
                seed_3::Integer=seed)::Polars.Expr

Compute the hash of every element, as a `UInt64`. The four seeds make another hash function.

Note: this is `Expr.hash` of polars. `Base.hash` is the hash of the expression itself.

The hashes are not guaranteed to be the same in another version of polars.
"""
function hash_values(
        expr::ExprLike; seed::Integer = 0, seed_1::Integer = seed, seed_2::Integer = seed, seed_3::Integer = seed
    )
    return Expr(API.polars_expr_hash(expr, seed, seed_1, seed_2, seed_3))
end

@curry hash_values(; seed::Integer = 0, seed_1::Integer = seed, seed_2::Integer = seed, seed_3::Integer = seed)

export index_of, arg_true, arg_where, search_sorted, repeat_by, hash_values

@wrap_expr_method gather(expr::Expr, idx::Count; null_on_oob::Bool = false) polars_expr_gather "Take values by index. `idx` is an expression, or an integer vector promoted via [`lit`](@ref).\n\n`null_on_oob` sets the behaviour when an index is out of bounds: `true` gives `missing`, `false` (the default) raises a [`PolarsError`](@ref) when the result is collected.\n\n!!! note \"Indices are 0-based\"\n    `idx` is 0-based, and negative indices count from the end. This differs from [`Polars.nth`](@ref) and `Selectors.by_index`, which are 1-based: those select a column from a position the caller writes literally, whereas `idx` here is data, and usually comes from [`arg_sort`](@ref), `arg_min` or `arg_max`, which return 0-based positions. Sharing one convention lets `gather(x, arg_sort(y))` compose without an offset."

export gather

@wrap_expr_method gather_every(expr::Expr, n::Integer; offset::Integer = 0) polars_expr_gather_every "Take every `n`th value. `offset` is the starting index, 0-based."

export gather_every

"""
    filter(expr::Polars.Expr, predicate)::Polars.Expr
    expr |> filter(predicate)

Filters `expr`'s own values by `predicate`, both evaluated in the same context -- typically inside
[`agg`](@ref)/[`over`](@ref), e.g. `filter(col("x"), col("x") > 0) |> sum`. `predicate`
accepts anything `_as_expr` does (an `Expr`, a [`Selector`](@ref), or a column-name
`String`/`Symbol`). In the piped form it is an `Expr` or a `Selector`:
`col("x") |> filter(col("x") > 0) |> sum`.

Distinct from `filter` on a `LazyFrame`/`DataFrame`, which filters a whole frame's rows -- this
filters one expression's values without touching the rest of the row.
"""
function Base.filter(expr::ExprLike, predicate)
    predicate = _as_expr(predicate)
    return Expr(API.polars_expr_filter(expr, predicate))
end
# A separate, more specific method for `String`/`SubString{String}` predicates: without it,
# `filter(expr::Expr, ::String)` is ambiguous with `Base.filter(f, s::Union{SubString{String},
# String})` (character-filtering a string) -- both match equally well, since the generic method
# above accepts `predicate::Any`. Mirrors `Base.filter(df::LazyFrame,
# ::Union{SubString{String},String})` in src/select.jl, same reasoning.
Base.filter(expr::ExprLike, predicate::Union{SubString{String}, String}) =
    Expr(API.polars_expr_filter(expr, _as_expr(predicate)))
# In a pipe, `filter(predicate)` is given what to filter, an expression or a frame. The `filter(f)` of Base
# would pass it as the second argument: the values of the predicate, filtered by the column.
Base.filter(predicate::ExprLike) = x -> filter(x, predicate)

"""
    is_sorted(expr::Polars.Expr; rev::Union{Nothing,Bool}=false,
              nulls_last::Union{Nothing,Bool}=false)::Polars.Expr

Check whether the values are in the order that [`sort`](@ref) with the same `rev` and `nulls_last` gives.
If `rev` is `nothing`, either direction is fine, and if `nulls_last` is `nothing`, the nulls can be at
either end.
"""
@wrap_expr_method is_sorted(expr::Expr; rev::Union{Nothing, Bool} = false, nulls_last::Union{Nothing, Bool} = false) polars_expr_is_sorted curried = true
export is_sorted

"""
    sort(expr::Polars.Expr; rev::Bool=false, nulls_last::Bool=false, multithreaded::Bool=true)::Polars.Expr

Sorts `expr`'s own values, as opposed to [`sort_by`](@ref) (sorts by a different key) or `sort` on
a `LazyFrame`/`DataFrame` (sorts whole rows).
"""
function Base.sort(
        expr::ExprLike;
        rev::Bool = false, nulls_last::Bool = false, multithreaded::Bool = true
    )
    # polars rejects `maintain_order = true` here, where equal values can't be told apart anyway.
    out = API.polars_expr_sort(expr, rev, nulls_last, multithreaded, false)
    return Expr(out)
end

"""
    head(expr::Polars.Expr, n::Union{Nothing,Integer}=nothing)::Polars.Expr

Returns the first `n` values of `expr`'s result (default: polars' own default of 10). Distinct
from `head` on a `LazyFrame`/`DataFrame`, which takes the first `n` whole rows.
"""
@wrap_expr_method head(expr::Expr, n::Union{Nothing, Integer} = nothing) polars_expr_head

"""
    tail(expr::Polars.Expr, n::Union{Nothing,Integer}=nothing)::Polars.Expr

Returns the last `n` values of `expr`'s result (default: polars' own default of 10). Distinct from
`tail` on a `LazyFrame`/`DataFrame`, which takes the last `n` whole rows.

!!! note
    Extends `Base.tail` (which otherwise operates on `Tuple`/`NamedTuple`), matching the
    `LazyFrame`/`DataFrame` method in `src/select.jl` -- a plain (non-`Base.`-qualified)
    `function tail(...)` here would instead create a *new*, separate binding that shadows
    `Base.tail` for the rest of the module, breaking `import Base: tail` wherever it runs next.
"""
@wrap_expr_method Base.tail(expr::Expr, n::Union{Nothing, Integer} = nothing) polars_expr_tail

"""
    limit(expr::Polars.Expr, n::Union{Nothing,Integer}=nothing)::Polars.Expr

Alias for [`head`](@ref) (matching upstream, where `Expr.limit` is itself just an alias for
`Expr.head`).
"""
limit(expr::ExprLike, n::Union{Nothing, Integer} = nothing) = head(expr, n)

export limit
# `head`/`tail` are already exported centrally in src/Polars.jl (shared with the
# LazyFrame/DataFrame methods in src/select.jl) -- no separate export needed here.

"""
    slice(expr::Polars.Expr, offset, length)::Polars.Expr

Slices `expr`'s own result: `length` values starting at `offset` (0-based; `offset` may be
negative, counting from the end). `offset`/`length` accept anything `lit` does (an `Expr`, or a
literal value promoted via `convert(Expr, ...)`).
"""
@wrap_expr_method slice(expr::Expr, offset::Expr, length::Expr) polars_expr_slice

export slice

"""
    get(expr::Polars.Expr, index; null_on_oob::Bool=false)::Polars.Expr

The scalar counterpart to [`gather`](@ref) (which takes a vector of indices): returns the single
value of `expr` at `index` (0-based; negative counts from the end). `null_on_oob` sets the
behaviour when `index` is out of bounds: `true` gives `missing`, `false` (the default) raises a
[`PolarsError`](@ref) when the result is collected.

!!! note
    Extends `Base.get` -- already exported by `Base` itself, so no separate `export` is needed
    (or possible) here; see the matching note on [`tail`](@ref) above for why this must be
    `Base.get(...)`, not a plain `function get(...)`.
"""
@wrap_expr_method Base.get(expr::Expr, index::Count; null_on_oob::Bool = false) polars_expr_get

"""
    top_k_by(expr::Polars.Expr, k, by...; rev=false)::Polars.Expr

Returns the `k` rows of `expr` with the largest values of `by` (columns or expressions) -- the
`by`-key counterpart to [`top_k`](@ref), analogous to how [`sort_by`](@ref) relates to `sort`.
`rev` is either a single `Bool` (applied to every `by` expression) or a `Vector{Bool}` the same
length as `by`.
"""
function top_k_by(expr::ExprLike, k, by...; rev = false)
    k = convert(Expr, k)
    by = _expr_vector(by)
    n_by = length(by)
    return Expr(API.polars_expr_top_k_by(expr, k, by, n_by, _descending(rev, n_by)))
end

export top_k_by

"""
    bottom_k_by(expr::Polars.Expr, k, by...; rev=false)::Polars.Expr

Returns the `k` rows of `expr` with the smallest values of `by` (columns or expressions) -- the
complement of [`top_k_by`](@ref).
"""
function bottom_k_by(expr::ExprLike, k, by...; rev = false)
    k = convert(Expr, k)
    by = _expr_vector(by)
    n_by = length(by)
    return Expr(API.polars_expr_bottom_k_by(expr, k, by, n_by, _descending(rev, n_by)))
end

export bottom_k_by

@wrap_expr_method item(expr::Expr; allow_empty::Bool = false) polars_expr_item "The aggregation form of `item`: raises unless `expr` evaluates to exactly one value (per group, or overall). If `allow_empty` is `true`, zero values is also accepted and produces `missing` instead of raising -- more than one value always raises regardless. Distinct from `Polars.item` on a `DataFrame`/`Series` (a `(1,1)`-shape accessor, not an aggregation)."

"""One argument's contribution to an expression list: an `AbstractVector` argument is flattened
one level (so `sort(df, [:a, :b])` means the same as `sort(df, :a, :b)`, matching the `Vector`
form `drop`/`unique`/`drop_nulls` already accept), anything else contributes itself. Only one
level: a genuine list *value* reaches the plan through `lit`, which returns an `Expr` and so is
never a `Vector` here."""
_expr_flatten(x) = (_as_expr(x),)
_expr_flatten(xs::Union{AbstractVector, Tuple}) = (_as_expr(x) for x in xs)
_expr_flatten(x::Series) = (_as_expr(x),)

"""Coerces an iterable of column references (names, `Expr`s, `Selector`s, or `Vector`s of any of
those, flattened one level via [`_expr_flatten`](@ref)) into a `Vector{Expr}` ready to have its
pointers marshalled."""
_expr_vector(args) = Expr[e for arg in args for e in _expr_flatten(arg)]

"""
    coalesce(first::Polars.Expr, rest...)::Polars.Expr

Returns the first non-null value among the arguments, evaluated left to right. Each of `rest` is an
expression, a column name (`String` or `Symbol`), or a plain value to fall back to.

Note: a string is a column name here. Wrap it in [`lit`](@ref) to fall back to the string itself.
"""
function Base.coalesce(first::ExprLike, rest...)
    rest = map(x -> x isa Union{Selector, AbstractString, Symbol} ? _as_expr(x) : x, rest)
    exprs = _choices((first, rest...))
    return Expr(API.polars_expr_coalesce(exprs, length(exprs)))
end

@wrap_expr_method as_struct(exprs...) polars_expr_as_struct "Collects `exprs` (columns or expressions) into a single `Struct`-typed expression, one field per input (named after each input's own output name). The write-side counterpart to [`Structs.field_by_name`](@ref)/[`Structs.field_by_index`](@ref)."

export as_struct

@wrap_expr_method concat_list(exprs...) polars_expr_concat_list "Horizontally concatenates the `List`-typed `exprs` into a single `List` per row (row `i`'s output is every input's row-`i` list, in order, flattened one level). Distinct from [`Lists.join`](@ref Polars.Lists.join) (string-joins one row's own list into a scalar) and [`concat`](@ref) (stacks whole frames, not per-row lists). Errors if `exprs` is empty."

export concat_list

"""
    concat_str(exprs...; separator::AbstractString="", ignore_nulls::Bool=false)::Polars.Expr

Row-wise (horizontal) string concatenation across `exprs` (columns or expressions -- non-string
dtypes are cast to string first), joined by `separator`. If `ignore_nulls` is `false` (default),
any `null` in a row makes that row's whole result `null`; if `true`, `null`s are skipped (treated
as empty) instead. Distinct from [`Strings.join`](@ref Polars.Strings.join) (an aggregation across *all* rows into one
value) and [`Lists.join`](@ref Polars.Lists.join) (joins each row's own list independently) -- this concatenates
sibling columns within each row.
"""
@wrap_expr_method concat_str(
    exprs...; separator::AbstractString = "", ignore_nulls::Bool = false
) polars_expr_concat_str

export concat_str

"""
    format(fmt::AbstractString, args...)::Polars.Expr

Formats `args` into `fmt`, where each `{}` placeholder consumes one argument in order. Each
argument is an `Expr`, or a `String`/`Symbol` naming a column (as in [`col`](@ref)) -- a bare
numeric literal is **not** accepted here, unlike some other functions in this package; wrap it in
[`lit`](@ref) first. The number of `{}` placeholders must equal the number of `args`, or a
`PolarsError` is raised. `fmt` also accepts upstream's `{0}`/`{name}` forms (positional/named
placeholders, matching `args` by index or resolving `name` directly as a column reference) --
but not mixed with bare `{}` in the same call. The row-wise counterpart of `Base.string` over
several columns; see also [`concat_str`](@ref), which joins with a fixed separator instead of a
template.
"""
function format(fmt::AbstractString, args...)
    exprs = _expr_vector(args)
    return Expr(API.polars_expr_format(_str(fmt)..., exprs, length(exprs)))
end

export format

@wrap_expr_method concat_arr(exprs...) polars_expr_concat_arr "Horizontally concatenates `exprs` into a single fixed-size `Array` column, one element per input expression -- the `Array`-dtype counterpart of [`concat_list`](@ref). All inputs must share a dtype. \n\nNote: each value of an `Array` column is read as a `Vector`, like that of a `List` column."

export concat_arr

@wrap_expr_method all_horizontal(exprs...) polars_expr_all_horizontal "Row-wise (horizontal) boolean AND across `exprs`. The output column is named `\"all\"` unless [`alias`](@ref)ed."
@wrap_expr_method any_horizontal(exprs...) polars_expr_any_horizontal "Row-wise (horizontal) boolean OR across `exprs`. The output column is named `\"any\"` unless [`alias`](@ref)ed."
@wrap_expr_method min_horizontal(exprs...) polars_expr_min_horizontal "Row-wise (horizontal) minimum across `exprs`. The output column is named `\"min\"` unless [`alias`](@ref)ed."
@wrap_expr_method max_horizontal(exprs...) polars_expr_max_horizontal "Row-wise (horizontal) maximum across `exprs`. The output column is named `\"max\"` unless [`alias`](@ref)ed."
@wrap_expr_method sum_horizontal(exprs...; ignore_nulls::Bool = true) polars_expr_sum_horizontal "Row-wise (horizontal) sum across `exprs`. If `ignore_nulls` is `true` (default), nulls are treated as `0`; if `false`, any null in a row makes that row's sum `null`.\n\nNote: the values are added up in the type `exprs` have in common, like with `+`. Unlike with [`sum`](@ref), small integer types are not widened and can overflow."
@wrap_expr_method _mean_horizontal(exprs...; ignore_nulls::Bool = true) polars_expr_mean_horizontal "polars' own, which overflows on small integers."

# polars adds the values up in the type they have in common, and only then divides: the mean of two
# UInt8 columns is wrong from a sum of 256 on. Dividing by 1 makes integers Float64s, and leaves floats
# as they are.
"""
    mean_horizontal(exprs...; ignore_nulls::Bool=true)::Polars.Expr

Row-wise (horizontal) mean across `exprs`. If `ignore_nulls` is `true` (default), nulls are excluded from the average; if `false`, any null in a row makes that row's mean `null`.
"""
mean_horizontal(exprs...; ignore_nulls::Bool = true) =
    _mean_horizontal([e / _untyped_literal(1) for e in _expr_vector(exprs)]; ignore_nulls)

export all_horizontal, any_horizontal, min_horizontal, max_horizontal, sum_horizontal, mean_horizontal

"""
    interpolate(expr::Polars.Expr; method::Symbol=:linear)::Polars.Expr

Fills `null`s by interpolating between the surrounding non-null values, using `method`: `:linear`
(default) or `:nearest`. Leading/trailing `null`s (with no non-null value on one side) remain
`null`.
"""
@wrap_expr_method interpolate(expr::Expr; method::Symbol = :linear) polars_expr_interpolate curried = true

export interpolate

"""
    diff(expr::Polars.Expr, n=1; null_behavior::Symbol=:ignore)::Polars.Expr

Computes the first discrete difference between shifted items (`expr[i] - expr[i - n]`).
`null_behavior` is one of `:ignore` (default, pads the first `n` values with `null`) or `:drop`
(drops the first `n` values instead).
"""
@wrap_expr_method Base.diff(expr::Expr, n::Count = 1; null_behavior::Symbol = :ignore) polars_expr_diff

# `to_lowercase`/`to_uppercase` are exported by `@wrap_simple_ops` itself (they're generated in
# this file's block alongside `keep_name`), so they are deliberately absent here.
export col, alias, prefix, suffix, prefix_fields, suffix_fields, lit, cast, when, element, len,
    cast_datetime, cast_duration, cast_decimal, cast_categorical, cast_enum
