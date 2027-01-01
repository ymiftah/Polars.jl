# Comparisons and arithmetic. The operators for `sub`, `and` and the like are at the end of `@wrap_simple_ops` in `expr.jl`.

# Derived comparison DSL primitives -- polars' C ABI only wraps `eq`/`lt`/`gt` directly (see
# `@wrap_simple_ops` in `expr.jl`); `<=`/`>=`/`!=` compose them with `not`, which preserves polars' null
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
#   - A comparison with the literal on the left is turned around, as Python does it: `2 < col("x")` is
#     `col("x") > 2`, so that the result is called `x` and not `literal`.
#
# As in Python, a string is a value next to `+` and in a comparison, and the name of a column next to the others,
# which polars doesn't have for strings.
for (op, dsl, operand, turned) in (
        (:(==), :eq, :_value, :(==)), (:!=, :_neq, :_value, :!=),
        (:<, :(Base.lt), :_value, :>), (:<=, :_le, :_value, :>=),
        (:>, :gt, :_value, :<), (:>=, :_ge, :_value, :<=),
        (:+, :add, :_value, nothing), (:-, :sub, :_column_or_value, nothing), (:*, :mul, :_column_or_value, nothing),
        (:/, :_true_div, :_column_or_value, nothing), (:^, :pow, :_column_or_value, nothing),
        (:&, :and, :_column_or_value, nothing), (:|, :or, :_column_or_value, nothing),
    )
    @eval begin
        Base.$op(a::ExprLike, b::ExprLike) = $dsl(convert(Expr, a), convert(Expr, b))
        Base.$op(a::ExprLike, b) = $dsl(convert(Expr, a), $operand(b))
        Base.$op(a::ExprLike, ::Missing) = $dsl(convert(Expr, a), convert(Expr, missing))
    end
    if turned === nothing
        @eval Base.$op(a, b::ExprLike) = $dsl($operand(a), convert(Expr, b))
        @eval Base.$op(::Missing, b::ExprLike) = $dsl(convert(Expr, missing), convert(Expr, b))
    else
        @eval Base.$op(a, b::ExprLike) = $turned(b, a)
        @eval Base.$op(::Missing, b::ExprLike) = $turned(b, missing)
    end
end

# `Base` compares what a `WeakRef` refers to, for its own purposes: that isn't a condition.
Base.:(==)(a::WeakRef, b::ExprLike) = a.value === b
Base.:(==)(a::ExprLike, b::WeakRef) = a === b.value

# Months and years have no fixed length, so they can't be a `Duration` value: polars moves the dates by them.
const _CalendarPeriod = Union{Dates.Month, Dates.Quarter, Dates.Year, Dates.CompoundPeriod}
Base.:+(a::ExprLike, p::_CalendarPeriod) = _move(a, p)
Base.:+(p::_CalendarPeriod, a::ExprLike) = _move(a, p)
Base.:-(a::ExprLike, p::_CalendarPeriod) = _move(a, p, -)
_move(a, p::Dates.FixedPeriod, sign = +) = sign(a, p)
_move(a, p::Dates.Period, sign = +) = Dt.offset_by(a, _duration_string(sign(p)))
# The years and months first, one after the other, as Julia does. The others are a single length of time: of two that are
# each shorter than a day, a `Date` would lose both.
function _move(a, p::Dates.CompoundPeriod, sign = +)
    fixed = Dates.CompoundPeriod(filter(p -> p isa Dates.FixedPeriod, p.periods))
    moved = foldl((a, p) -> _move(a, p, sign), filter(p -> !(p isa Dates.FixedPeriod), p.periods); init = convert(Expr, a))
    return isempty(fixed.periods) ? moved : sign(moved, convert(Expr, fixed))
end

Base.xor(a, b::ExprLike) = xor(_column_or_value(a), convert(Expr, b))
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

Note: an integer divided by zero is `missing`, not an error. A `Decimal` or a `Duration` can only be divided with `/`.
"""
Base.div(a::Expr, b::Expr) =
    # a `Bool` leaves the type as it is, `1` doesn't
    _in_library(:polars_expr_trunc_div) ? Expr(API.polars_expr_trunc_div(a, b)) : fld(a, b) + _rounded_away(a, b)

"""
    rem(a::Polars.Expr, b)::Polars.Expr
    rem(a, b::Polars.Expr)::Polars.Expr

Remainder of `div(a, b)`, see [`div`](@ref): it has the sign of `a`. Also spelled `a % b`.

Note: the `%` of Python is [`mod`](@ref), which gives the same if no value is negative. The remainder of an integer and
zero is `missing`, not an error.
"""
Base.rem(a::Expr, b::Expr) =
    _in_library(:polars_expr_trunc_rem) ? Expr(API.polars_expr_trunc_rem(a, b)) : when(_rounded_away(a, b), mod(a, b) - b, mod(a, b))

# TODO: only for the library of 0.16.0. Delete it with `_in_library` once `Artifacts.toml` has 0.17.0.
"""Whether rounding `a / b` down took it further from zero: it is negative and not a whole number."""
function _rounded_away(a::Expr, b::Expr)
    m = mod(a, b) # has the sign of `b`
    return (m != 0) & ((m < 0) != (a < 0))
end

for f in (:fld, :mod, :div, :rem)
    @eval Base.$f(a::ExprLike, b) = $f(convert(Expr, a), _column_or_value(b))
    @eval Base.$f(a, b::ExprLike) = $f(_column_or_value(a), convert(Expr, b))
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
