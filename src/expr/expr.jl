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
them: `Selectors.numeric() * 2`, `Selectors.numeric() |> sum`.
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
# As in Python, a plain number has no type of its own: it takes that of the column it is combined with, if it
# fits in there. By itself, an integer is an `Int32` if it fits in one, and an `Int64` otherwise. Numbers of any
# other type than these two keep it, as they don't come about by just writing them.
Base.convert(::Type{Expr}, v::Int64) = Expr(API.polars_expr_literal_untyped_int(v))
Base.convert(::Type{Expr}, v::Float64) = Expr(API.polars_expr_literal_untyped_float(v))

"""An `Int64` literal, for the numbers that polars stores other types as."""
_int64_literal(v::Integer) = Expr(polars_expr_literal_i64(v))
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
Base.convert(::Type{Expr}, v::Union{Int128, UInt128}) =
    Expr(API.polars_expr_literal_128_bits((v >> 64) % UInt64, v % UInt64, v isa Int128))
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
function Base.convert(::Type{Expr}, ::Missing)
    out = polars_expr_literal_null()
    return Expr(out)
end
function Base.convert(::Type{Expr}, s::String)
    return Expr(polars_expr_literal_utf8(_str(s)...))
end
Base.convert(::Type{Expr}, s::AbstractString) = convert(Expr, String(s))
Base.convert(::Type{Expr}, x::Enum) = convert(Expr, string(x)) # as `cast_enum` has it
Base.convert(::Type{Expr}, c::AbstractChar) = convert(Expr, string(c)) # as a column of them is sent
Base.convert(::Type{Expr}, v::AbstractVector) = convert(Expr, DataFrame((; literal = collect(v)))[:literal])
Base.convert(::Type{Expr}, series::Series) = Expr(API.polars_expr_lit_series(series))
# A single value of a type that polars has no literal for: bytes as in `b"ab"`, and a struct.
Base.convert(::Type{Expr}, x::Union{Base.CodeUnits{UInt8}, NamedTuple}) =
    Expr(API.polars_expr_literal_scalar(DataFrame((; literal = [x]))[:literal]))

# Date/Time/DateTime literals: there is no C function for them, so these compose the existing integer-literal + cast primitives instead, from the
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
    return cast(_int64_literal(ns), Dates.Time)
end
function Base.convert(::Type{Expr}, dt::DateTime)
    # Microseconds since 1970-01-01, as in a column of `DateTime`s, and as in py-polars. In nanoseconds, an
    # Int64 goes from 1678 to 2262 only, and polars makes a null of each `Date` outside of that when it
    # compares a column of these with the literal, such as of the 9999-12-31 that stands for "no end".
    us = Dates.Microsecond(dt - DateTime(1970, 01, 01)).value
    return cast_datetime(_int64_literal(us); time_unit = :us, strict = false)
end
Base.convert(::Type{Expr}, p::Dates.Nanosecond) =
    cast_duration(_int64_literal(Dates.value(p)); time_unit = :ns, strict = false)
# In microseconds, as in a column of them, and as in py-polars.
Base.convert(::Type{Expr}, p::Dates.FixedPeriod) =
    cast_duration(_int64_literal(Dates.value(Dates.Microsecond(p))); time_unit = :us, strict = false)

# From its digits, since there is no C function for a literal of this type. For the precision, see `_wiretype`.
function Base.convert(::Type{Expr}, x::DataDecimals.AbstractDecimal)
    x = convert(_wiredecimal(DataDecimals.scale(x)), x)
    return cast_decimal(convert(Expr, string(x)), precision(x), DataDecimals.scale(x); strict = false)
end

function Base.convert(::Type{Expr}, p::Dates.CompoundPeriod)
    total = _total(p, "can't be a value, as months and years differ in length. Add it to a column of dates instead")
    return convert(Expr, Dates.value(total) % 1000 == 0 ? Dates.Microsecond(total) : total)
end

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
_instead_of(::Regex) = ": a pattern is a string with a regular expression of Rust, such as `raw\"\\d+\"` or `\"(?i)abc\"`"
_instead_of(::Function) = ": use `map_batches` or `map_elements` to call it on a column"

"""
    col(name::Union{String,Symbol})::Polars.Expr
    col(names...)::Polars.Expr
    col(names::AbstractVector)::Polars.Expr
    col(dtypes::Type...)::Polars.Expr

Returns an expression referencing a column in a dataframe. The special
column name `"*"` will select all columns in the dataframe.

Several names select multiple columns by name: `col("a", "b") |> sum` sums each of the two.
Types select all columns of these types, as in `col(Float64) |> mean`: see [`Selectors.by_dtype`](@ref).
"""
col(name::AbstractString) = Expr(polars_expr_col(_str(name)...))
col(name::Symbol) = col(String(name))
col(first::ColId, second::ColId, rest::ColId...) = col(ColId[first, second, rest...])
col(names::AbstractVector{<:ColId}) = Expr(polars_expr_cols(_names(names)...))
col(dtype::Type, dtypes::Type...) = Selectors.as_expr(Selectors.by_dtype(dtype, dtypes...))
col(dtypes::AbstractVector{<:Type}) = Selectors.as_expr(Selectors.by_dtype(dtypes))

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

"""The expression of an argument that is a value, or the name of a column that has one for each row."""
_column_or_value(x) = _value(x)
_column_or_value(x::ColId) = _as_expr(x)::Expr
_value(x) = convert(Expr, x)::Expr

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
    "A function with a piped form returns a function when the expression is left out, as `Strings.contains(\"x\")` " *
    "does: write `col(\"a\") |> Strings.contains(\"x\")` or `Strings.contains(col(\"a\"), \"x\")`"
_not_a_column(::Pair) =
    "Name a new column with `alias`, as in `col(\"a\") * 2 |> alias(\"double\")`, or with a keyword, as in " *
    "`with_columns(df; double = col(\"a\") * 2)`"

# What `filter` takes for a condition. `Base` has a method for each kind of collection as the second argument, and other
# packages for theirs, so ours are for these types and no others: they would be ambiguous. Those that aren't conditions
# are here for the error of `_as_expr`.
const _Condition = Union{ExprLike, Symbol, Number, Missing, Nothing, AbstractChar, Function, Type, Pair}
const _STRINGS = (:AbstractString, :(Union{String, SubString{String}}))
const _SEVERAL_CONDITIONS = (:Vector, :BitVector, :(SubArray{<:Any, 1}), :Series, :Tuple)

"""One argument's contribution to an expression list: an `AbstractVector` argument is flattened
one level (so `sort(df, [:a, :b])` means the same as `sort(df, :a, :b)`, matching the `Vector`
form `drop`/`unique`/`drop_nulls` already accept), anything else contributes itself. Only one
level: a genuine list *value* reaches the plan through `lit`, which returns an `Expr` and so is
never a `Vector` here."""
_expr_flatten(as_expr, x) = (as_expr(x),)
_expr_flatten(as_expr, xs::Union{AbstractVector, Tuple}) = (as_expr(x) for x in xs)
_expr_flatten(as_expr, x::Series) = (_as_expr(x),)

"""Coerces an iterable of column references (names, `Expr`s, `Selector`s, or `Vector`s of any of
those, flattened one level via [`_expr_flatten`](@ref)) into a `Vector{Expr}` ready to have its
pointers marshalled. With `_operand` or `_verb_operand` as `as_expr`, there can be values as well."""
_expr_vector(args, as_expr = _as_expr) = Expr[e for arg in args for e in _expr_flatten(as_expr, arg)]

_operand(x) = _column_or_value(x)
_operand(x::Union{AbstractChar, Function, Pair}) = _as_expr(x) # which has an error for each of them
_verb_operand(x) = _operand(x)
_verb_operand(x::Bool) = _as_expr(x) # a mistake: that of `"a" == 1` for `col("a") == 1`

"""
    nth(n::Integer...; strict::Bool=true)::Polars.Expr
    nth(ns::AbstractVector{<:Integer}; strict::Bool=true)::Polars.Expr

Returns an expression referencing the nth column in a dataframe, or several of them.
`n` counts from 0: `nth(0)` is the first column. Negative numbers reference columns starting from the
end: `nth(-1)` is the last one. If `strict` is `false`, one that the dataframe doesn't have is left out instead of an
error.

Note: brackets count from 1, as everywhere in Julia, so `df[:, 1]` is the column of `nth(0)`. Before
Polars.jl 0.11, `nth` counted from 1 as well.
"""
nth(n::Integer; strict::Bool = true) = strict ? Expr(polars_expr_nth(n)) : nth([n]; strict)
nth(n::Integer, m::Integer, others::Integer...; strict::Bool = true) = nth([n, m, others...]; strict)
nth(ns::AbstractVector{<:Integer}; strict::Bool = true) = convert(Expr, Selectors.by_index(ns; strict))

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

"""
    len(expr::Polars.Expr)::Polars.Expr

The number of values of `expr`, with the null ones. See [`Polars.count`](@ref) for those that aren't null.
"""
len(expr::ExprLike) = count(is_null(expr))

@wrap_expr_method alias(expr::Expr, s::AbstractString) polars_expr_alias "Renames the result of this expression to a new name." curried = true
alias(expr::ExprLike, name::Symbol) = alias(expr, String(name))
alias(name::Symbol) = alias(String(name))
@wrap_expr_method prefix(expr::Expr, s::AbstractString) polars_expr_prefix "Adds a prefix to the name of the resulting expression." curried = true
@wrap_expr_method suffix(expr::Expr, s::AbstractString) polars_expr_suffix "Adds a suffix to the name of the resulting expression." curried = true
@wrap_expr_method prefix_fields(expr::Expr, s::AbstractString) polars_expr_prefix_fields "Adds a prefix to every *field name* of a Struct-typed expression (contrast [`prefix`](@ref), which renames the expression's own output name, not its fields)." curried = true
@wrap_expr_method suffix_fields(expr::Expr, s::AbstractString) polars_expr_suffix_fields "Adds a suffix to every *field name* of a Struct-typed expression (contrast [`suffix`](@ref), which renames the expression's own output name, not its fields)." curried = true

"""
    replace_name(expr::Polars.Expr, pattern::AbstractString, value::AbstractString; literal::Bool=false)::Polars.Expr

Replace matching string pattern in the root column name with a new value. `pattern` is a regex, whose groups `value` can refer
to as `\$1` or `\${name}`. With `literal`, it is the text itself. This is `name.replace` of polars.

```julia
select(df, col("*") |> replace_name("_usd\$", ""))
```
"""
replace_name(expr::ExprLike, pattern::AbstractString, value::AbstractString; literal::Bool = false) =
    Expr(API.polars_expr_name_replace(expr, _str(pattern)..., _str(value)..., literal))
@curry replace_name(pattern::AbstractString, value::AbstractString; literal::Bool = false)
export replace_name

"""
    strip_name_prefix(expr::Polars.Expr, prefix::AbstractString)::Polars.Expr

Remove a prefix from the root column name of the expression, once. Names that don't start with it are unchanged. This is
`name.strip_prefix` of polars. That of the values is [`Strings.strip_prefix`](@ref Polars.Strings.strip_prefix).
"""
@wrap_expr_method strip_name_prefix(expr::Expr, prefix::AbstractString) polars_expr_name_strip_prefix curried = true

"""
    strip_name_suffix(expr::Polars.Expr, suffix::AbstractString)::Polars.Expr

Remove a suffix from the root column name of the expression, once. Names that don't end with it are unchanged. This is
`name.strip_suffix` of polars. That of the values is [`Strings.strip_suffix`](@ref Polars.Strings.strip_suffix).
"""
@wrap_expr_method strip_name_suffix(expr::Expr, suffix::AbstractString) polars_expr_name_strip_suffix curried = true
export strip_name_prefix, strip_name_suffix

"""
    lit(x; dtype=nothing)::Polars.Expr

Transforms a literal value as an expression which will broadcast when used with other
expressions. With `dtype`, a Julia type, it is of that type.

A number that you just write, an `Int64` or a `Float64`, has no type of its own: it takes that of the column it is
combined with, as in Python. So `col("x") + 1` leaves an `Int8` column an `Int8` one. By itself, an integer is an
`Int32`, or an `Int64` if it doesn't fit in there. For a certain type, use `dtype`, or a value of any other type,
such as `Int16(1)`.

Note: a vector is a column of its values, and a [`Series`](@ref) one that keeps its name. Only the bytes `b"ab"` are a
single value, and a `NamedTuple` is a struct. For the bytes that a column gives, a `Vector{UInt8}`, put them into a vector:
`col("data") == [bytes]`.
"""
lit(v; dtype = nothing) = dtype === nothing ? convert(Expr, v) : cast(convert(Expr, v), dtype)
lit(v, dtype) = lit(v; dtype)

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

    gen_impl_expr!(polars_expr_erf, Expr::erf, "Error function of each value of `expr`.")
    gen_impl_expr!(polars_expr_erfc, Expr::erfc, "Complementary error function of each value of `expr`: `1 - erf(x)`, also exact where that is near 0.")

    gen_impl_expr!(polars_expr_rle, Expr::rle, "Run-length-encodes `expr`: collapses each run of consecutive identical values into one row, a `Struct{len, value}` (see [Struct](@ref expr-struct)) holding the run's length and the repeated value. Consecutive `null`s form a run like any other value.")
    gen_impl_expr!(polars_expr_rle_id, Expr::rle_id, "Maps each value of `expr` to a 0-indexed run ID: rows in the same run of consecutive identical values share an ID, which increments at each run boundary. Unlike [`rle`](@ref), the column keeps its length -- one output row per input row.")

    gen_impl_expr!(polars_expr_n_unique, Expr::n_unique, "Counts the number of distinct values in `expr` (`null` counts as one distinct value), one result per group (or a single overall count outside a `group_by`).")
    gen_impl_expr!(polars_expr_is_duplicated, Expr::is_duplicated, "Row-wise boolean flag: `true` for every occurrence of a value that appears more than once in `expr`. See [`is_unique`](@ref) for the complementary flag.")
    gen_impl_expr!(polars_expr_is_unique, Expr::is_unique, "Row-wise boolean flag: `true` for every value that appears exactly once in `expr`. See [`is_duplicated`](@ref) for the complementary flag.")
    gen_impl_expr!(polars_expr_is_first_distinct, Expr::is_first_distinct, "Row-wise boolean flag: `true` only for the first occurrence of each distinct value in `expr`. See [`is_last_distinct`](@ref) for the complementary flag.")
    gen_impl_expr!(polars_expr_is_last_distinct, Expr::is_last_distinct, "Row-wise boolean flag: `true` only for the last occurrence of each distinct value in `expr`. See [`is_first_distinct`](@ref) for the complementary flag.")
    gen_impl_expr!(polars_expr_count, Expr::count, "Counts the number of non-null values in `expr`, one result per group (or a single overall count outside a `group_by`). See [`null_count`](@ref) for the complementary count.")

    gen_impl_expr!(polars_expr_not, Expr::not, "Logical negation of a boolean expression: `true`↔`false`, and `null` stays `null` (matches polars' three-valued logic). Also written `!expr` or `~expr`.")
    gen_impl_expr!(polars_expr_is_finite, Expr::is_finite, "Row-wise boolean flag: `true` where the (float) value is finite (neither `±Inf` nor `NaN`); `null` stays `null`.")
    gen_impl_expr!(polars_expr_is_infinite, Expr::is_infinite, "Row-wise boolean flag: `true` where the (float) value is `Inf` or `-Inf`; `null` stays `null`.")
    gen_impl_expr!(polars_expr_is_nan, Expr::is_nan, "Row-wise boolean flag: `true` where the (float) value is `NaN`; `null` stays `null` (a `null` is not `NaN`).")
    gen_impl_expr!(polars_expr_is_null, Expr::is_null, "Row-wise boolean flag: `true` where the value is `null`.")
    gen_impl_expr!(polars_expr_is_not_null, Expr::is_not_null, "Row-wise boolean flag: `true` where the value is not `null`.")
    gen_impl_expr!(polars_expr_null_count, Expr::null_count, "Counts the number of `null` values in `expr`, one result per group (or a single overall count outside a `group_by`). See [`count`](@ref) for the complementary count.")
    gen_impl_expr!(polars_expr_drop_nans, Expr::drop_nans, "Removes `NaN` values from `expr`, shortening the column. Compare the frame-level `drop_nans` (see [DataFrame](@ref)), which drops whole rows instead of individual values.")
    gen_impl_expr!(polars_expr_drop_nulls, Expr::drop_nulls, "Removes `null` values from `expr`, shortening the column -- the expression-level counterpart to the frame-level `drop_nulls` (see [DataFrame](@ref)), which drops whole rows instead of individual values.")

    gen_impl_expr!(polars_expr_reverse, Expr::reverse, "Reverses the row order of `expr`'s values.")

    gen_impl_expr!(polars_expr_arg_unique, Expr::arg_unique, "The row indices of the first occurrence of each distinct value of `expr`, counting from 0, in order of first appearance.")
    gen_impl_expr!(polars_expr_to_physical, Expr::to_physical, "The physical (storage) representation of `expr` -- e.g. a `Date` becomes its `Int32` days-since-epoch, a `Categorical` its `UInt32` index. Leaves already-physical dtypes unchanged.")
    gen_impl_expr!(polars_expr_lower_bound, Expr::lower_bound, "A single-row column holding the smallest value `expr`'s dtype can represent.")
    gen_impl_expr!(polars_expr_upper_bound, Expr::upper_bound, "A single-row column holding the largest value `expr`'s dtype can represent.")

    gen_impl_expr_binary!(polars_expr_eq, Expr::eq, "Elementwise equality between `a` and `b` -- the named-function form of `a == b` (see [Named binary functions](@ref)). Comparing against `null` gives `null`, not `false` (three-valued logic)."; curried = true)
    gen_impl_expr_binary!(polars_expr_gt, Expr::gt, "Elementwise `a > b` -- the named-function form of `a > b`."; curried = true)
    gen_impl_expr_binary!(polars_expr_or, Expr::or, "Elementwise logical OR between two boolean expressions -- the named-function form of `a | b`."; curried = true)
    gen_impl_expr_binary!(polars_expr_xor, Expr::xor, "Elementwise logical XOR between two boolean expressions -- the named-function form of `a ⊻ b`.")
    gen_impl_expr_binary!(polars_expr_and, Expr::and, "Elementwise logical AND between two boolean expressions -- the named-function form of `a & b`."; curried = true)

    gen_impl_expr_binary!(polars_expr_pow, Expr::pow, "Elementwise `a ^ b` -- the named-function form of the `^` operator."; curried = true)
    gen_impl_expr_binary!(polars_expr_add, Expr::add, "Elementwise `a + b` -- the named-function form of the `+` operator."; curried = true)
    gen_impl_expr_binary!(polars_expr_sub, Expr::sub, "Elementwise `a - b` -- the named-function form of the `-` operator."; curried = true)
    gen_impl_expr_binary!(polars_expr_mul, Expr::mul, "Elementwise `a * b` -- the named-function form of the `*` operator."; curried = true)
    # The divisions are in operators.jl.

    gen_impl_expr_binary!(polars_expr_fill_null, Expr::fill_null, "Replaces every `null` value in `a` with the corresponding value of `b`.\n\n!!! note \"Has a curried form\"\n    `fill_null(value)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
    gen_impl_expr_binary!(polars_expr_fill_nan, Expr::fill_nan, "Replaces every `NaN` value in `a` with the corresponding value of `b`.\n\n!!! note \"Has a curried form\"\n    `fill_nan(value)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)

    gen_impl_expr_binary!(polars_expr_arctan2, Expr::arctan2, "Two-argument inverse tangent: `arctan2(y, x)` is the angle in radians between the positive x-axis and the point `(x, y)`, using both signs to pick the correct quadrant. Note the `y`-then-`x` argument order, matching upstream polars and C's `atan2`."; curried = true)
    gen_impl_expr_binary!(polars_expr_dot, Expr::dot, "The dot product of two columns: the sum of their elementwise product, as a single row.")
end

"""
    first(expr::Polars.Expr; ignore_nulls::Bool=false)::Polars.Expr

Returns the first value of `expr` within its group, by row order (not sorted order). With `ignore_nulls`, it is the
first one that isn't null.
"""
Base.first(expr::ExprLike; ignore_nulls::Bool = false) =
    Expr(API.polars_expr_first(ignore_nulls ? drop_nulls(expr) : expr))

"""
    last(expr::Polars.Expr; ignore_nulls::Bool=false)::Polars.Expr

Returns the last value of `expr` within its group, by row order (not sorted order). With `ignore_nulls`, it is the
last one that isn't null.
"""
Base.last(expr::ExprLike; ignore_nulls::Bool = false) =
    Expr(API.polars_expr_last(ignore_nulls ? drop_nulls(expr) : expr))

# See `ColumnOrValue` in `src/macros.jl`.
for f in (:dot, :arctan2)
    @eval $f(a::ExprLike, b::ColId) = $f(a, _as_expr(b))
end
for f in (:sub, :mul, :pow, :and, :or) # as their operators
    @eval $f(a::ExprLike, b::ColId) = $f(a, _as_expr(b))
end
# `dot` is a function of LinearAlgebra, so its piped form is only for our own types.
dot(b::ExprLike) = Base.Fix2(dot, b)
Base.xor(a::ExprLike, b::ColId) = xor(a, _as_expr(b))
arctan2(a::Union{ColId, Real}, b::ExprLike) = arctan2(_column_or_value(a), b)
arctan2(a::ColId, b::Union{ColId, Real}) = arctan2(_as_expr(a), _column_or_value(b))

"""
    shift(expr::Polars.Expr, n=1; fill_value=nothing)::Polars.Expr
    shift(n=1; fill_value=nothing)
    shift(series::Series, n=1; fill_value=nothing)::Series

Shift the values by `n` rows, down or, if `n` is negative, up. The rows this vacates are `missing`, or
`fill_value` if there is one. `n` can also be an expression or the name of a column with a single value, and
`fill_value` an expression with one.

Note: with `|>`, `n` can't be an expression. What comes first in `shift(col("n"))` is the column to shift.
"""
shift(expr::ExprLike, n = 1; fill_value = nothing) = fill_value === nothing ?
    Expr(API.polars_expr_shift(expr, _column_or_value(n))) : shift_and_fill(expr, n, fill_value)
@curry shift(n = 1; fill_value = nothing)

"""
    pct_change(expr::Polars.Expr, n=1)::Polars.Expr
    pct_change(n=1)
    pct_change(series::Series, n=1)::Series

Computes the percentage change (as a fraction) between each value and the one `n` rows before it.
"""
@wrap_expr_method pct_change(expr::Expr, n::ColumnOrValue = 1) polars_expr_pct_change curried = true
export shift, pct_change

"""
    entropy(expr::Polars.Expr; base::Real=ℯ, normalize::Bool=true)::Polars.Expr
    entropy(; base::Real=ℯ, normalize::Bool=true)

The Shannon entropy of `expr`'s value distribution, as a single row. `base` is the logarithm base
(`ℯ` for nats, `2` for bits); `normalize=true` normalizes the counts into probabilities first.

!!! note "Has a curried form"
    The keyword-only method above, for `|>` pipelines.
"""
@wrap_expr_method entropy(expr::Expr; base::Real = ℯ, normalize::Bool = true) polars_expr_entropy curried = true

@wrap_expr_method append(expr::Expr, other::ColumnOrValue; upcast::Bool = true) polars_expr_append "Append expressions: the values of `expr`, and then those of `other`. With `upcast` (default), both get a type that holds the values of the other. Without it, they have to be of the same type." curried = true

@wrap_expr_method is_empty(expr::Expr; ignore_nulls::Bool = false) polars_expr_is_empty "Returns whether the column is empty: a single `true` or `false`. If `ignore_nulls` is `true`, a column with nothing but nulls is empty too." curried = true

export append, is_empty

"""
    extend_constant(expr::Polars.Expr, value, n)::Polars.Expr

Appends `n` copies of `value` to the end of `expr`. `value` and `n` may be expressions or plain
scalars; `value` may be `missing`, which appends nulls.
"""
@wrap_expr_method extend_constant(expr::Expr, value::Expr, n::ColumnOrValue) polars_expr_extend_constant curried = true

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
Base.reshape(expr::ExprLike, dims::Tuple{Integer, Vararg{Integer}}) = reshape(expr, dims...)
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
more optimization but does not guarantee any particular order.
"""
Base.unique(expr::ExprLike; maintain_order::Bool = false) =
    Expr(maintain_order ? API.polars_expr_unique_stable(expr) : API.polars_expr_unique(expr))

"""
    implode(expr::Polars.Expr; maintain_order::Bool=true)::Polars.Expr

Collects every value of `expr` in the current context (or per group, inside `agg`) into a single `List` value
(see [List](@ref expr-list)). With `maintain_order = false`, the values can come in any order, which can be faster.
"""
implode(expr::ExprLike; maintain_order::Bool = true) =
    Expr((maintain_order ? API.polars_expr_implode : API.polars_expr_implode_in_any_order)(expr))
@curry implode(; maintain_order::Bool = true)
export implode

@wrap_expr_method flatten(expr::Expr; empty_as_null::Bool = false, keep_nulls::Bool = true) polars_expr_flatten "Explodes a `List`-typed `expr` back into one row per element -- the expression-level inverse of [`implode`](@ref). `empty_as_null`: an empty list produces one `null` row when `true`, rather than disappearing (default). `keep_nulls`: a `null` list entry produces one `null` row when `true` (default), rather than disappearing." curried = true
export flatten

"""
    explode(expr::Polars.Expr; empty_as_null::Bool=false, keep_nulls::Bool=true)::Polars.Expr

The same as [`flatten`](@ref).
"""
explode(expr::ExprLike; empty_as_null::Bool = false, keep_nulls::Bool = true) = flatten(expr; empty_as_null, keep_nulls)
@curry explode(; empty_as_null::Bool = false, keep_nulls::Bool = true)

"""
    all(expr::Polars.Expr; ignore_nulls::Bool=true)::Polars.Expr

Whether every value of `expr` is `true`, one result per group (or a single overall value outside
a `group_by`). If `ignore_nulls` is `false`, three-valued (Kleene) logic applies: a `null` present
with no `false` value makes the result `null`. See [`any`](@ref) for the
complementary reduction, and [`all_horizontal`](@ref)/[`any_horizontal`](@ref) for the versions across
several expressions, row by row.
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

Base.log(base::Union{Real, ColId}, x::ExprLike) = log(_column_or_value(base), x)

"""
    log(expr::Polars.Expr; base=ℯ)::Polars.Expr

Compute the logarithm of `expr` to the given `base`, which is a number, an expression or the name of a column.
"""
Base.log(expr::ExprLike; base = ℯ) = log(_column_or_value(base), expr)

"""
    x_log_y(x::Polars.Expr, y; base::Real=ℯ)::Polars.Expr
    x_log_y(y; base::Real=ℯ)::Base.Callable

Compute `x * log(y)` to the given `base`. It is 0 where `x` is 0, unless `y` is `NaN`. `y` is a number, an expression, or the name of a column.
"""
x_log_y(x::ExprLike, y; base::Real = ℯ) = Expr(API.polars_expr_x_log_y(x, _column_or_value(y), base))
@curry x_log_y(y; base::Real = ℯ)
export x_log_y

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

"""
    is_in(expr::Polars.Expr, values; nulls_equal::Bool=false)::Polars.Expr
    is_in(values; nulls_equal::Bool=false)::Base.Callable

Row-wise boolean flag: `true` where the value of `expr` appears in `values`, a `Vector`, `Set` or [`Series`](@ref) of values,
or an expression, the name of a column or a `Series` of lists, one for each row.

A `null` in `expr` stays `null`. With `nulls_equal`, it is a value like any other: `true` if there is a `null` in `values`,
and `false` if not.
"""
function is_in(expr::ExprLike, values; nulls_equal::Bool = false)
    f = nulls_equal ? API.polars_expr_is_in_nulls_equal : API.polars_expr_is_in
    return Expr(f(expr, _list_of(values)))
end
is_in(values; nulls_equal::Bool = false) = expr -> is_in(expr, values; nulls_equal)

"""Whether a series has a list for each row, and not a value."""
_has_lists(series::Series) = startswith(series.fmt, r"\+[lLw]")

# A vector is a single list. `convert(Expr, ::AbstractVector)` has a row for each value instead.
_list_of(values::AbstractVector) = implode(convert(Expr, values))
_list_of(values::Series) = _has_lists(values) ? convert(Expr, values) : implode(convert(Expr, values))
_list_of(values::AbstractSet) = _list_of(collect(values))
_list_of(values::ColId) = _as_expr(values)
_list_of(values) = convert(Expr, values)
export is_in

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
function fill_null(expr::ExprLike; strategy::Union{Nothing, OptionName} = nothing, limit::Union{Nothing, Integer} = nothing)
    if strategy === nothing
        limit === nothing || throw(ArgumentError("fill_null: `limit` is for a `strategy`, and there is none"))
        return x -> fill_null(x, expr) # `col("x") |> fill_null(col("y"))`
    end
    return Expr(API.polars_expr_fill_null_with_strategy(expr, strategy, Nullable(limit)))
end
@curry fill_null(; strategy::OptionName, limit::Union{Nothing, Integer} = nothing)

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
forward_fill(expr::ExprLike, limit::Integer) = forward_fill(expr; limit)
forward_fill(limit::Integer) = forward_fill(; limit)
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
backward_fill(expr::ExprLike, limit::Integer) = backward_fill(expr; limit)
backward_fill(limit::Integer) = backward_fill(; limit)
@curry backward_fill(; limit::Union{Nothing, Integer} = nothing)

export forward_fill, backward_fill

@wrap_expr_method shift_and_fill(expr::Expr, n::ColumnOrValue, fill_value::Expr) polars_expr_shift_and_fill "Like [`shift`](@ref), but the positions vacated by the shift are filled with `fill_value` instead of `missing`." curried = true
export shift_and_fill

"""
    round(expr::Polars.Expr, decimals::Integer=0; mode::Symbol=:half_to_even)::Polars.Expr

Rounds to `decimals` decimal places, which can also be given as `decimals` or `digits`, breaking ties according to `mode`: one of
`:half_to_even` (default, banker's rounding), `:half_away_from_zero`, `:to_zero`.
"""
Base.round(expr::ExprLike, places::Integer = 0; digits::Integer = places, decimals::Integer = digits, mode::OptionName = :half_to_even) =
    Expr(API.polars_expr_round(expr, decimals, mode))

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
@wrap_expr_method is_close(expr::Expr, other::ColumnOrValue; abs_tol::Real = 0.0, rel_tol::Real = 1.0e-9, nans_equal::Bool = false) polars_expr_is_close curried = true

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

"""
    asin(expr::Polars.Expr)::Polars.Expr

The names that Julia has for [`arcsin`](@ref) and the like: `asin`, `acos`, `atan`, `asinh`, `acosh`, `atanh`.
"""
Base.asin(expr::ExprLike) = arcsin(expr)
Base.acos(expr::ExprLike) = arccos(expr)
Base.atan(expr::ExprLike) = arctan(expr)
Base.asinh(expr::ExprLike) = arcsinh(expr)
Base.acosh(expr::ExprLike) = arccosh(expr)
Base.atanh(expr::ExprLike) = arctanh(expr)

export round_sig_figs, is_close

"""
    clip(expr::Polars.Expr, lower_bound=nothing, upper_bound=nothing)::Polars.Expr
    clip(expr::Polars.Expr; lower_bound=nothing, upper_bound=nothing)::Polars.Expr

Set the values outside of the given boundaries to the boundary value. Without one of them, or with `nothing`,
there is no limit on that side. Each is a value, an expression or the name of a column.

With `|>`, it is `clip(lower_bound, upper_bound)`, or `clip(; lower_bound, upper_bound)` with one or both.
"""
Base.clamp(expr::ExprLike, low, high) = clip(expr, low, high)
clip(expr::ExprLike; lower_bound = nothing, upper_bound = nothing) = _clip(expr, lower_bound, upper_bound)
clip(expr::ExprLike, lower_bound) = _clip(expr, lower_bound, nothing)
clip(expr::ExprLike, lower_bound, upper_bound) = _clip(expr, lower_bound, upper_bound)
clip(lower_bound, upper_bound) = expr -> _clip(expr, lower_bound, upper_bound)
@curry clip(; lower_bound = nothing, upper_bound = nothing)

_clip(expr, ::Nothing, ::Nothing) = convert(Expr, expr)
_clip(expr, lower_bound, ::Nothing) = clip_min(expr, lower_bound)
_clip(expr, ::Nothing, upper_bound) = clip_max(expr, upper_bound)
_clip(expr, lower_bound, upper_bound) =
    Expr(API.polars_expr_clip(expr, _column_or_value(lower_bound), _column_or_value(upper_bound)))
export clip

@wrap_expr_method clip_min(expr::Expr, min::ColumnOrValue) polars_expr_clip_min "Clips values below `min` up to `min` (values `>= min`, and any `missing`, pass through unchanged). The single-sided counterpart to [`clip`](@ref); see [`clip_max`](@ref) for the upper-bound-only form." curried = true

@wrap_expr_method clip_max(expr::Expr, max::ColumnOrValue) polars_expr_clip_max "Clips values above `max` down to `max` (values `<= max`, and any `missing`, pass through unchanged). The single-sided counterpart to [`clip`](@ref); see [`clip_min`](@ref) for the lower-bound-only form." curried = true

export clip_min, clip_max

"""
    is_between(expr::Polars.Expr, lower_bound, upper_bound; closed::Symbol=:both)::Polars.Expr

Check if the values are between `lower_bound` and `upper_bound`, each of which is a value, an expression or the
name of a column. Returns a `Boolean` expression.

`closed` controls which sides of the interval are inclusive: `:both` (default), `:left`, `:right`,
or `:none`.

If `lower_bound` is greater than `upper_bound`, the result is `false` everywhere, since no value
can satisfy the condition.

Note: a string is the name of a column. Use [`lit`](@ref) for the string itself:
`col("name") |> is_between(lit("a"), lit("f"))`.
"""
@wrap_expr_method is_between(
    expr::Expr, lower_bound::ColumnOrValue, upper_bound::ColumnOrValue; closed::OptionName = :both
) polars_expr_is_between curried = true
is_between(expr::ExprLike, lower_bound, upper_bound, closed::OptionName) = is_between(expr, lower_bound, upper_bound; closed)
# If `lower_bound` is an expression, this is a call with `closed` as the upper bound.
is_between(lower_bound::Union{Real, ColId, Dates.TimeType, Dates.Period}, upper_bound, closed::OptionName) =
    is_between(lower_bound, upper_bound; closed)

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
Base.replace(expr::ExprLike, old, new) = Expr(API.polars_expr_replace(expr, _replaced(old), _replaced(new)))
Base.replace(expr::ExprLike, pair::Pair, pairs::Pair...) = replace(expr, _old_new((pair, pairs...))...)
Base.replace(expr::ExprLike, mapping::AbstractDict) =
    isempty(mapping) ? convert(Expr, expr) : replace(expr, _old_new(mapping)...)

"""The keys and the values of pairs or of a dictionary, each with the element type that they have in common."""
function _old_new(pairs)
    isempty(pairs) && throw(ArgumentError("replace_strict needs at least one value to replace"))
    any(pair -> any(x -> x isa ExprLike, pair), pairs) && throw(
        ArgumentError(
            "the pairs of `replace` are values, not expressions. Use " *
                "`when(expr == 1 => col(\"a\"); otherwise = expr)` to take the new ones from a column"
        )
    )
    return [first(pair) for pair in pairs], [last(pair) for pair in pairs]
end
_replaced(x; options...) = lit(x; options...)
# Of lists, polars takes a column to have one for each row.
_replaced(x::AbstractVector{<:Union{Missing, AbstractVector}}; options...) = implode(lit(x; options...))

"""
    replace_strict(expr::Polars.Expr, old, new; default=nothing, return_dtype=nothing)::Polars.Expr
    replace_strict(expr::Polars.Expr, old_new::Pair...; default=nothing, return_dtype=nothing)::Polars.Expr
    replace_strict(expr::Polars.Expr, mapping::AbstractDict; default=nothing, return_dtype=nothing)::Polars.Expr

Like [`replace`](@ref), but values not found in `old` take the value `default`. If that is not given,
finding one raises an error when the query runs; pass `default = missing` to make them `null`. `return_dtype` is
the type of the result, a Julia type.
"""
function replace_strict(expr::ExprLike, old, new; default = nothing, return_dtype = nothing)
    old, new = _replaced(old), _replaced(new; dtype = return_dtype)
    default = default === nothing ? C_NULL : lit(default; dtype = return_dtype)
    return Expr(API.polars_expr_replace_strict(expr, old, new, default))
end

@curry replace_strict(old, new; default = nothing, return_dtype = nothing)
replace_strict(expr::ExprLike, pair::Pair, pairs::Pair...; options...) =
    replace_strict(expr, _old_new((pair, pairs...))...; options...)
replace_strict(expr::ExprLike, mapping::AbstractDict; options...) = replace_strict(expr, _old_new(mapping)...; options...)
replace_strict(pair::Pair, pairs::Pair...; options...) = expr -> replace_strict(expr, pair, pairs...; options...)
replace_strict(mapping::AbstractDict; options...) = expr -> replace_strict(expr, mapping; options...)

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
  `descending`, or `rev`, and `nulls_last` control that ordering.

Without any `partition_by`, the whole frame is one group.
"""
function over(
        expr::ExprLike, partitions...;
        partition_by = nothing,
        mapping_strategy::OptionName = :group_to_rows,
        order_by = nothing,
        rev::Bool = false,
        descending::Bool = rev,
        nulls_last::Bool = false
    )
    partition_by === nothing || isempty(partitions) ||
        throw(ArgumentError("over: give `partition_by` with its name or without it, not both"))
    partition_by = _expr_vector(partition_by === nothing ? partitions : (partition_by,))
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
    sort_by(expr::Polars.Expr, by...; rev=false, nulls_last=false, maintain_order::Bool=false)::Polars.Expr

Sorts the values of `expr` according to `by` (columns or expressions), rather than by `expr`'s
own values -- typically used inside [`over`](@ref)/[`agg`](@ref) for "most recent row per group",
"top N per group", etc. `rev`, which can also be called `descending`, and `nulls_last` are either a single
`Bool` (applied to every `by` expression) or a `Vector{Bool}` the same length as `by`.
"""
function sort_by(expr::ExprLike, by...; rev = false, descending = rev, nulls_last = false, maintain_order::Bool = false)
    by = _expr_vector(by)
    n_by = length(by)
    descending = _flags(descending, n_by)
    return Expr(API.polars_expr_sort_by_nulls_last(expr, by, n_by, descending, _flags(nulls_last, n_by, "nulls_last"), maintain_order))
end

"""
    sort_by(by...; rev=false, nulls_last=false, maintain_order::Bool=false)::Base.Callable

Curried form of [`sort_by`](@ref) for use with `|>` — e.g. `col("x") |> sort_by("y"; rev=true)`.
Only accepts column names (`String`s, `Symbol`s, or `Vector`s of them), not `Expr` by-keys (an `Expr` argument is ambiguous
with `sort_by`'s own `expr` argument and always resolves to that instead); for expression-valued
by-keys, call `sort_by(expr, by...; kwargs...)` directly.
"""
sort_by(by::Vararg{Union{ColId, Vector{<:ColId}}}; options...) = expr -> sort_by(expr, by...; options...)

export sort_by

"""
    arg_sort(expr::Polars.Expr; rev::Bool=false, nulls_last::Bool=false)::Polars.Expr

Returns the index values that would sort `expr`, counting from 0. `rev` can also be called `descending`.
"""
arg_sort(expr::ExprLike; rev::Bool = false, descending::Bool = rev, nulls_last::Bool = false) =
    Expr(API.polars_expr_arg_sort(expr, descending, nulls_last))
arg_sort(; options...) = expr -> arg_sort(expr; options...)

export arg_sort

"""
    arg_sort_by(exprs...; rev=false, nulls_last=false, maintain_order::Bool=false,
                multithreaded::Bool=true)::Polars.Expr

Return the row indices that would sort the columns, counting from 0: by the first of `exprs`, which are
expressions or names of columns, rows with the same value by the second, and so on.

- `rev`, `nulls_last`: whether to sort from the largest to the smallest value, and to put nulls at the end. Each
  is a `Bool`, or a vector of them with one for each of `exprs`. `rev` can also be called `descending`.
- `maintain_order`: whether rows that are equal in all `exprs` stay in their order.
- `multithreaded`: whether to sort with several threads.

```julia
select(df, col("name") |> gather(arg_sort_by("age", "name"; rev = [true, false])))
```
"""
function arg_sort_by(exprs...; rev = false, descending = rev, nulls_last = false, maintain_order::Bool = false, multithreaded::Bool = true)
    by = _expr_vector(exprs)
    n = length(by)
    return Expr(API.polars_expr_arg_sort_by(by, n, _flags(descending, n), _flags(nulls_last, n, "nulls_last"), maintain_order, multithreaded))
end

export arg_sort_by

@wrap_expr_method max_by(expr::Expr, by::ColumnOrValue) polars_expr_max_by "Get maximum value, ordered by another expression: the value of `expr` in the row where `by`, an expression or the name of a column, is largest. `null`s and `NaN`s in `by` are ignored.\n\n```julia\nagg(group_by(df, \"city\"), col(\"day\") |> max_by(\"temperature\") |> alias(\"hottest\"))\n```" curried = true
@wrap_expr_method min_by(expr::Expr, by::ColumnOrValue) polars_expr_min_by "Get minimum value, ordered by another expression: the value of `expr` in the row where `by`, an expression or the name of a column, is smallest. `null`s and `NaN`s in `by` are ignored." curried = true

export max_by, min_by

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
    typemin(Int64) <= x <= typemax(Int64) ? convert(Expr, Int64(x)) : convert(Expr, x)
_index_of_element(x::Bool) = convert(Expr, x)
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
    arg_where(condition)::Polars.Expr

Get the indices where `condition`, an expression or the name of a column, evaluates `true`, 0-based. The same as
[`arg_true`](@ref).
"""
arg_where(condition::Union{ExprLike, ColId}) = arg_true(_as_expr(condition))

"""
    search_sorted(expr::Polars.Expr, element; side::Symbol=:any, descending::Bool=false)::Polars.Expr

Find indices where elements should be inserted to maintain order: for each value of `element`, an index
of `expr`, 0-based, at which it could be inserted with `expr` staying sorted. `expr` has to be
sorted already.

- `element`: a plain value, a vector of them, or an expression.
- `side`: `:any` (default) returns any of the suitable indices, `:left` the leftmost of them, and `:right`
  the rightmost.
- `descending`, or `rev`: whether `expr` is sorted in descending order.
"""
function search_sorted(expr::ExprLike, element; side::OptionName = :any, rev::Bool = false, descending::Bool = rev)
    return Expr(API.polars_expr_search_sorted(expr, convert(Expr, element), side, descending))
end

search_sorted(expr::ExprLike, element, side::OptionName; options...) = search_sorted(expr, element; side, options...)
search_sorted(element; options...) = expr -> search_sorted(expr, element; options...)

"""
    repeat_by(expr::Polars.Expr, by)::Polars.Expr

Repeat the column `n` times, where `n` is determined by the values in `by`. This yields an `Expr` of
dtype `List`: each value becomes a list of `n` copies of it. `by` is a number, the name of a column or an
expression.
"""
repeat_by(expr::ExprLike, by) = Expr(API.polars_expr_repeat_by(expr, _as_expr(by)))
repeat_by(expr::ExprLike, by::Union{Real, Missing}) = repeat_by(expr, convert(Expr, by))

"""
    repeat_by(by)::Base.Callable

Curried form of [`repeat_by`](@ref) for use with `|>`. `by` is a number or the name of a column.
"""
repeat_by(by::Union{Integer, ColId, Missing}) = expr -> repeat_by(expr, by)

"""
    hash_values(expr::Polars.Expr; seed::Integer=0)::Polars.Expr

Compute the hash of every element, as a `UInt64`. Another `seed` makes another hash function.

Note: this is `Expr.hash` of polars. `Base.hash` is the hash of the expression itself.

The hashes are not guaranteed to be the same in another version of polars.
"""
hash_values(expr::ExprLike; seed::Integer = 0) = Expr(API.polars_expr_hash_with_seed(expr, seed))

@curry hash_values(; seed::Integer = 0)

export index_of, arg_true, arg_where, search_sorted, repeat_by, hash_values

@wrap_expr_method gather(expr::Expr, idx::ColumnOrValue; null_on_oob::Bool = false) polars_expr_gather "Take values by index. `idx` is an expression, or an integer vector promoted via [`lit`](@ref).\n\n`null_on_oob` sets the behaviour when an index is out of bounds: `true` gives `missing`, `false` (the default) raises a [`PolarsError`](@ref) when the result is collected.\n\n!!! note \"Indices are 0-based\"\n    `idx` is 0-based, and negative indices count from the end. So are the positions that [`arg_sort`](@ref), `arg_min` and `arg_max` return, which makes `x |> gather(y |> arg_sort)` work." curried = true

export gather

@wrap_expr_method gather_every(expr::Expr, n::Integer; offset::Integer = 0) polars_expr_gather_every "Take every `n`th value. `offset` is the starting index, 0-based." curried = true
gather_every(expr::ExprLike, n::Integer, offset::Integer) = gather_every(expr, n; offset)
gather_every(n::Integer, offset::Integer) = gather_every(n; offset)

export gather_every

"""
    filter(expr::Polars.Expr, predicates...)::Polars.Expr
    expr |> filter(predicate)

Filters `expr`'s own values by `predicates`, evaluated in the same context, and keeps those for which all of
them are `true` -- typically inside [`agg`](@ref)/[`over`](@ref), e.g. `col("x") |> filter(col("x") > 0) |> sum`.
Each predicate is an `Expr`, a [`Selector`](@ref) or the name of a column. They can also be a vector or a tuple.

Note: with `|>`, there is a single predicate, which can't be the name of a column, or a vector of them. Write
`filter(a & b)` or `filter([a, b])` for several. What comes first in `filter(a, b)` is what to filter.

Distinct from `filter` on a `LazyFrame`/`DataFrame`, which filters a whole frame's rows -- this
filters one expression's values without touching the rest of the row.
"""
Base.filter(expr::ExprLike, predicate::_Condition) = Expr(API.polars_expr_filter(expr, _as_expr(predicate)))
for T in _STRINGS
    @eval Base.filter(expr::ExprLike, predicate::$T) = filter(expr, col(predicate))
end
for T in _SEVERAL_CONDITIONS
    @eval Base.filter(expr::ExprLike, predicates::$T) = filter(expr, _all_of(predicates))
end
Base.filter(expr::ExprLike, first, second, rest...) = filter(expr, Any[first, second, rest...])
# In a pipe, `filter(predicate)` is given what to filter, an expression or a frame. The `filter(f)` of Base
# would pass it as the second argument: the values of the predicate, filtered by the column.
Base.filter(predicate::Union{ExprLike, AbstractVector{<:ExprLike}, Tuple{ExprLike, Vararg{ExprLike}}}) = x -> filter(x, predicate)

"""
    is_sorted(expr::Polars.Expr; rev::Union{Nothing,Bool}=false,
              nulls_last::Union{Nothing,Bool}=false)::Polars.Expr

Check whether the values are in the order that [`sort`](@ref) with the same `rev` and `nulls_last` gives.
If `rev`, which can also be called `descending`, is `nothing`, either direction is fine, and if `nulls_last` is
`nothing`, the nulls can be at either end.
"""
function is_sorted(
        expr::ExprLike; rev::Union{Nothing, Bool} = false, descending::Union{Nothing, Bool} = rev,
        nulls_last::Union{Nothing, Bool} = false
    )
    return Expr(API.polars_expr_is_sorted(expr, Nullable(descending), Nullable(nulls_last)))
end
is_sorted(; options...) = expr -> is_sorted(expr; options...)
export is_sorted

"""
    sort(expr::Polars.Expr; rev::Bool=false, nulls_last::Bool=false, multithreaded::Bool=true)::Polars.Expr

`rev` can also be called `descending`. Sorts `expr`'s own values, as opposed to [`sort_by`](@ref) (sorts by a different key) or `sort` on
a `LazyFrame`/`DataFrame` (sorts whole rows).
"""
function Base.sort(
        expr::ExprLike;
        rev::Bool = false, descending::Bool = rev, nulls_last::Bool = false, multithreaded::Bool = true
    )
    # polars rejects `maintain_order = true` here, where equal values can't be told apart anyway.
    out = API.polars_expr_sort(expr, descending, nulls_last, multithreaded, false)
    return Expr(out)
end

"""
    head(expr::Polars.Expr, n::Union{Nothing,Integer}=nothing)::Polars.Expr

Returns the first `n` values of `expr`'s result (default: polars' own default of 10). Distinct
from `head` on a `LazyFrame`/`DataFrame`, which takes the first `n` whole rows.
"""
@wrap_expr_method head(expr::Expr, n::Union{Nothing, Integer} = nothing) polars_expr_head curried = true

"""
    tail(expr::Polars.Expr, n::Union{Nothing,Integer}=nothing)::Polars.Expr

Returns the last `n` values of `expr`'s result (default: polars' own default of 10). Distinct from
`tail` on a `LazyFrame`/`DataFrame`, which takes the last `n` whole rows.
"""
@wrap_expr_method tail(expr::Expr, n::Union{Nothing, Integer} = nothing) polars_expr_tail curried = true

"""
    limit(expr::Polars.Expr, n::Union{Nothing,Integer}=nothing)::Polars.Expr

Alias for [`head`](@ref) (matching upstream, where `Expr.limit` is itself just an alias for
`Expr.head`).
"""
limit(expr::ExprLike, n::Union{Nothing, Integer} = nothing) = head(expr, n)
@curry limit(n::Integer)

export limit

"""
    slice(expr::Polars.Expr, offset, length=missing)::Polars.Expr
    slice(offset::Integer, length=missing)::Base.Callable

Slices `expr`'s own result: `length` values starting at `offset` (0-based; `offset` may be
negative, counting from the end), or all from there on without a `length`. Both can be numbers or expressions.
"""
@wrap_expr_method slice(expr::Expr, offset::Expr, length::Expr = missing) polars_expr_slice
slice(offset::Integer, length...) = x -> slice(x, offset, length...)

export slice

"""
    get(expr::Polars.Expr, index; null_on_oob::Bool=false)::Polars.Expr

The scalar counterpart to [`gather`](@ref) (which takes a vector of indices): returns the single
value of `expr` at `index` (0-based; negative counts from the end). `null_on_oob` sets the
behaviour when `index` is out of bounds: `true` gives `missing`, `false` (the default) raises a
[`PolarsError`](@ref) when the result is collected.
"""
@wrap_expr_method Base.get(expr::Expr, index::ColumnOrValue; null_on_oob::Bool = false) polars_expr_get

# What the values of `top_k_by` are sorted by, if it comes before `k` as in Python.
const _ByK = Union{ExprLike, ColId, AbstractVector}

"""
    top_k_by(expr::Polars.Expr, k, by...; rev=false)::Polars.Expr
    top_k_by(expr::Polars.Expr, by, k::Integer=5; rev=false)::Polars.Expr
    top_k_by(k::Integer, by...; rev=false)::Base.Callable
    top_k_by(by, k::Integer=5; rev=false)::Base.Callable

Returns the `k` rows of `expr` with the largest values of `by` (columns or expressions) -- the
`by`-key counterpart to [`top_k`](@ref), analogous to how [`sort_by`](@ref) relates to `sort`.
`rev`, which can also be called `reverse`, is either a single `Bool` (applied to every `by` expression) or a
`Vector{Bool}` the same length as `by`.
"""
top_k_by(expr::ExprLike, k, by...; rev = false, reverse = rev) = _k_by(API.polars_expr_top_k_by, expr, k, by, reverse)
top_k_by(expr::ExprLike, by::_ByK, k::Integer = 5; options...) = top_k_by(expr, k, by; options...)

function _k_by(f::F, expr, k, by, rev) where {F}
    by = _expr_vector(by)
    return Expr(f(expr, _column_or_value(k), by, length(by), _flags(rev, length(by))))
end
top_k_by(k::Integer, by...; options...) = expr -> top_k_by(expr, k, by...; options...)
top_k_by(by::Union{ColId, Vector{<:ColId}}, k::Integer = 5; options...) = top_k_by(k, by; options...)

export top_k_by

"""
    bottom_k_by(expr::Polars.Expr, k, by...; rev=false)::Polars.Expr
    bottom_k_by(expr::Polars.Expr, by, k::Integer=5; rev=false)::Polars.Expr
    bottom_k_by(k::Integer, by...; rev=false)::Base.Callable
    bottom_k_by(by, k::Integer=5; rev=false)::Base.Callable

Returns the `k` rows of `expr` with the smallest values of `by` (columns or expressions) -- the
complement of [`top_k_by`](@ref).
"""
bottom_k_by(expr::ExprLike, k, by...; rev = false, reverse = rev) = _k_by(API.polars_expr_bottom_k_by, expr, k, by, reverse)
bottom_k_by(expr::ExprLike, by::_ByK, k::Integer = 5; options...) = bottom_k_by(expr, k, by; options...)
bottom_k_by(k::Integer, by...; options...) = expr -> bottom_k_by(expr, k, by...; options...)
bottom_k_by(by::Union{ColId, Vector{<:ColId}}, k::Integer = 5; options...) = bottom_k_by(k, by; options...)

export bottom_k_by

@wrap_expr_method item(expr::Expr; allow_empty::Bool = false) polars_expr_item "The aggregation form of `item`: raises unless `expr` evaluates to exactly one value (per group, or overall). If `allow_empty` is `true`, zero values is also accepted and produces `missing` instead of raising -- more than one value always raises regardless. Distinct from `Polars.item` on a `DataFrame`/`Series` (a `(1,1)`-shape accessor, not an aggregation)." curried = true

"""
    interpolate(expr::Polars.Expr; method::Symbol=:linear)::Polars.Expr

Fills `null`s by interpolating between the surrounding non-null values, using `method`: `:linear`
(default) or `:nearest`. Leading/trailing `null`s (with no non-null value on one side) remain
`null`.
"""
@wrap_expr_method interpolate(expr::Expr; method::OptionName = :linear) polars_expr_interpolate curried = true
interpolate(expr::ExprLike, method::OptionName) = interpolate(expr; method)
interpolate(method::OptionName) = interpolate(; method)

"""
    interpolate_by(expr::Polars.Expr, by)::Polars.Expr

Interpolate intermediate values. Nulls at the beginning and end of the series remain null. `by`, an expression or
the name of a column, provides the x-coordinates for interpolation and must not contain nulls. It doesn't have to
be sorted.

```julia
with_columns(df, col("level") |> interpolate_by("time"))
```
"""
@wrap_expr_method interpolate_by(expr::Expr, by::ColumnOrValue) polars_expr_interpolate_by curried = true

export interpolate, interpolate_by

"""
    diff(expr::Polars.Expr, n=1; null_behavior::Symbol=:ignore)::Polars.Expr

Computes the first discrete difference between shifted items (`expr[i] - expr[i - n]`).
`null_behavior` is one of `:ignore` (default, pads the first `n` values with `null`) or `:drop`
(drops the first `n` values instead).
"""
@wrap_expr_method Base.diff(expr::Expr, n::ColumnOrValue = 1; null_behavior::OptionName = :ignore) polars_expr_diff

# `to_lowercase`/`to_uppercase` are exported by `@wrap_simple_ops` itself (they're generated in
# this file's block alongside `keep_name`), so they are deliberately absent here.
export col, alias, prefix, suffix, prefix_fields, suffix_fields, lit, element, len

# The functions of bits that polars calls `bitwise_...`, and `Base` without it for a single number.
@wrap_simple_ops begin
    gen_impl_expr!(polars_expr_bitwise_count_ones, Expr::bitwise_count_ones, "Evaluate the number of set bits. `count_ones` does the same.")
    gen_impl_expr!(polars_expr_bitwise_count_zeros, Expr::bitwise_count_zeros, "Evaluate the number of unset bits. `count_zeros` does the same.")
    gen_impl_expr!(polars_expr_bitwise_leading_ones, Expr::bitwise_leading_ones, "Evaluate the number most-significant set bits before seeing an unset bit. `leading_ones` does the same.")
    gen_impl_expr!(polars_expr_bitwise_leading_zeros, Expr::bitwise_leading_zeros, "Evaluate the number most-significant unset bits before seeing an set bit. `leading_zeros` does the same.")
    gen_impl_expr!(polars_expr_bitwise_trailing_ones, Expr::bitwise_trailing_ones, "Evaluate the number least-significant set bits before seeing an unset bit. `trailing_ones` does the same.")
    gen_impl_expr!(polars_expr_bitwise_trailing_zeros, Expr::bitwise_trailing_zeros, "Evaluate the number least-significant unset bits before seeing an set bit. `trailing_zeros` does the same.")
    gen_impl_expr!(polars_expr_bitwise_and, Expr::bitwise_and, "Perform an aggregation of bitwise ANDs: the bits that are set in all of the values. See `&` for two columns.")
    gen_impl_expr!(polars_expr_bitwise_or, Expr::bitwise_or, "Perform an aggregation of bitwise ORs: the bits that are set in any of the values. See `|` for two columns.")
    gen_impl_expr!(polars_expr_bitwise_xor, Expr::bitwise_xor, "Perform an aggregation of bitwise XORs: the bits that are set in an odd number of the values. See `xor` for two columns.")
end
for f in (:count_ones, :count_zeros, :leading_ones, :leading_zeros, :trailing_ones, :trailing_zeros)
    @eval Base.$f(expr::ExprLike) = $(Symbol(:bitwise_, f))(expr)
end

"""
    reinterpret(expr::Polars.Expr, type::Type)::Polars.Expr
    reinterpret(type::Type, expr::Polars.Expr)::Polars.Expr
    reinterpret(expr::Polars.Expr; signed::Bool)::Polars.Expr

Reinterpret the underlying bits as another type of the same size: `type`, a number type such as `Float64`, or with
`signed` the signed (`true`) or unsigned (`false`) integer. `type` can also be the keyword `dtype`.
"""
Base.reinterpret(expr::ExprLike, type::Type) = Expr(API.polars_expr_reinterpret(expr, false, _dtype_series(type, "type"; option = "type")))
Base.reinterpret(type::Type, expr::ExprLike) = reinterpret(expr, type)
function Base.reinterpret(expr::ExprLike; signed::Union{Nothing, Bool} = nothing, dtype::Union{Nothing, Type} = nothing)
    (signed === nothing) == (dtype === nothing) && throw(ArgumentError("`reinterpret` needs either `signed` or a type"))
    dtype === nothing || return reinterpret(expr, dtype)
    return Expr(API.polars_expr_reinterpret(expr, signed::Bool, C_NULL))
end

"""
    cumulative_eval(expr::Polars.Expr, evaluation::Polars.Expr; min_samples::Integer=1)::Polars.Expr

Run an expression over a sliding window that increases 1 slot every iteration: `evaluation` on the first value of
`expr`, on its first two values, and so on. [`element`](@ref) stands for these values in `evaluation`, which has to
give a single one. A window with less than `min_samples` values that aren't `null` gives `null`.

Note: this can be really slow, as it can have `O(n^2)` complexity. Don't use it for something that has a function
of its own, such as [`cum_sum`](@ref).

```julia
select(df, col("x") |> cumulative_eval((element() |> first) - (element() |> last)^2))
```
"""
@wrap_expr_method cumulative_eval(expr::Expr, evaluation::Expr; min_samples::Integer = 1) polars_expr_cumulative_eval curried = true

export cumulative_eval
