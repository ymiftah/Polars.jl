# What `|`, `&`, `-`, `⊻` and `~` do with `Selector`s, and `module Selectors`, the functions that make them.
# These are used qualified (`Selectors.numeric()`), as `cs.numeric()` is in py-polars, since `string`, `float`,
# `all`, `time` and `contains` are names of `Base` too.
#
# The type itself is defined next to `Expr`, in expr.jl, as every function on expressions takes one.

"""Builds the `Selector` produced by combining `a`/`b` through the raw `f`
(`polars_expr_selector_union`/`_intersect`/`_difference`/`_exclusive_or`), which fail with a
`PolarsError` (not a crash) if either side is not actually a `Selector`-backed `Expr` -- see
`expect_selector` on the Rust side. That can't happen here, where both are real `Selector`s."""
function _combine_selectors(f, a::Selector, b::Selector)
    return Selector(Expr(f(a.expr, b.expr)))
end

"""
    a::Selector | b::Selector

Union: columns matched by either `a` or `b`.
"""
Base.:|(a::Selector, b::Selector) = _combine_selectors(polars_expr_selector_union, a, b)

"""
    a::Selector & b::Selector

Intersection: columns matched by both `a` and `b`.
"""
Base.:&(a::Selector, b::Selector) = _combine_selectors(polars_expr_selector_intersect, a, b)

"""
    a::Selector - b::Selector

Difference: columns matched by `a` but not by `b`. `Selectors.all() - Selectors.numeric()`
selects every non-numeric column.
"""
Base.:-(a::Selector, b::Selector) = _combine_selectors(polars_expr_selector_difference, a, b)

"""
    xor(a::Selector, b::Selector)

Exclusive or: columns matched by exactly one of `a`/`b`. Note this is Julia's `xor`/`⊻`, not `^`
-- `^` always means exponentiation in Julia, unlike Python's `cs.numeric() ^ cs.string()`.
"""
Base.xor(a::Selector, b::Selector) = _combine_selectors(polars_expr_selector_exclusive_or, a, b)

"""
    ~selector
    !selector

Complement: the columns that `selector` does not match. `~Selectors.numeric()` selects every
non-numeric column.
"""
Base.:~(selector::Selector) = Selectors.all() - selector
Base.:!(selector::Selector) = ~selector

# With an expression, these are the logical operators, as for two expressions. But next to a selector, a
# plain column could just as well be meant as one more column to select, or as the only one to keep.
for (op, symbol) in ((:|, "|"), (:&, "&"), (:xor, "⊻"))
    @eval Base.$op(a::Selector, b::Expr) = $op(a.expr, _not_a_column(b, $symbol))
    @eval Base.$op(a::Expr, b::Selector) = $op(_not_a_column(a, $symbol), b.expr)
end

function _not_a_column(expr::Expr, symbol)
    API.polars_expr_meta_is_column(expr) || return expr
    name = repr(Meta.output_name(expr))
    throw(
        ArgumentError(
            "`$symbol` of a selector and `col($name)` is ambiguous: write `Selectors.by_name($name)` to " *
                "combine the two selections, or `Selectors.as_expr(selector)` to compute with the values"
        )
    )
end

"""
    Selectors

Column selectors, used qualified -- `Selectors.numeric()` -- matching `Structs`/`Dt`/`Lists`/`Strings`
and avoiding clobbering `Base.all`/`string`/`float`/`time`/`contains`, which several selector names
would otherwise collide with.

Every function here (except [`as_expr`](@ref Selectors.as_expr)) returns a [`Selector`](@ref), which
can be used in place of an expression: passed to a function on frames (`select`, `with_columns`, `sort`,
...), or computed with, which is done for every selected column, as in `numeric() * 2` or
`numeric() - mean(numeric())`. For a function that takes column names (`drop`, `unique`, ...), pass
`names(select(df, selector))`.

`|`, `&`, `-`, `⊻` and `~` combine two selectors into another one. To apply one of these to the values
instead, use [`as_expr`](@ref Selectors.as_expr): `as_expr(integer()) - as_expr(integer())`.

| Function | Selects |
|---|---|
| `all()` | every column |
| `numeric()`, `integer()`, `unsigned_integer()`, `signed_integer()`, `float()` | numeric dtype families |
| `string()`, `boolean()`, `binary()` | `String`/`Bool`/`Vector{UInt8}` columns |
| `date()`, `time()`, `datetime()`, `duration()` | temporal dtypes (`datetime`/`duration` match any time unit/zone) |
| `temporal()` | any of the above temporal dtypes |
| `categorical()`, `decimal()` | Categorical/Decimal columns |
| `struct_()`, `list()`, `array()`, `nested()` | nested dtypes (`struct_`/`list`/`array` match any inner type) |
| `by_dtype(dtypes...)` | explicit Julia dtype(s), e.g. `by_dtype(Int64, String)` |
| `by_name(names...; strict=true)` | explicit column names |
| `by_index(indices...; strict=true)` | explicit column positions (1-based, see below) |
| `matches(pattern)` | column names matching a regex |
| `as_expr(selector)` | not a selector: the expression for the columns `selector` selects |
| `starts_with(prefixes...)`, `ends_with(suffixes...)`, `contains(substrings...)` | column names by literal substring (regex-escaped internally, not user-facing regex) |

!!! note "`by_index` is 1-based"
    1-based indexing is the convention everywhere else in this package, matching
    [`Polars.nth`](@ref). Negative indices count back from the end (`by_index(-1)` is the last
    column, same as `nth(-1)`).
"""
module Selectors

    using ..Polars: API, Expr, Selector, _str, _names, _plain_value_type_code
    using Dates: DateTime, Nanosecond, Microsecond, Millisecond

    _wrap(ptr) = Selector(Expr(ptr))

    """
        as_expr(selector::Polars.Selector)::Polars.Expr

    Materialize the `selector` as a normal expression. This ensures that the operators `|`, `&`, `⊻`, `~`
    and `-` are applied on the data and not on the selector sets: `~as_expr(boolean())` negates the
    values of the boolean columns, while `~boolean()` selects all other columns.
    """
    as_expr(selector::Selector) = selector.expr

    """
        all()::Selector

    Selects every column (`Selector::Wildcard` upstream) -- the identity element for
    [`Base.:&`](@ref)/[`Base.xor`](@ref), and `all() - s`, or `~s`, is the complement of any other selector `s`.
    """
    all() = _wrap(API.polars_expr_selector_all())

    """
        empty()::Selector

    Selects no columns at all -- the identity element for [`Base.:|`](@ref) (`empty() | s == s`)
    and the annihilator for [`Base.:&`](@ref) (`empty() & s == empty()`).
    """
    empty() = _wrap(API.polars_expr_selector_empty())

    _dtype_simple(kind) = _wrap(API.polars_expr_selector_dtype_simple(kind))

    """
        numeric()::Selector

    Selects columns of any numeric dtype (integer, unsigned integer, or float).
    """
    numeric() = _dtype_simple(API.PolarsDtypeSelectorKindNumeric)

    """
        integer()::Selector

    Selects columns of any integer dtype (signed or unsigned).
    """
    integer() = _dtype_simple(API.PolarsDtypeSelectorKindInteger)

    """
        unsigned_integer()::Selector

    Selects columns of any unsigned integer dtype (`UInt8`/`UInt16`/`UInt32`/`UInt64`).
    """
    unsigned_integer() = _dtype_simple(API.PolarsDtypeSelectorKindUnsignedInteger)

    """
        signed_integer()::Selector

    Selects columns of any signed integer dtype (`Int8`/`Int16`/`Int32`/`Int64`).
    """
    signed_integer() = _dtype_simple(API.PolarsDtypeSelectorKindSignedInteger)

    """
        float()::Selector

    Selects columns of any float dtype (`Float32`/`Float64`).
    """
    float() = _dtype_simple(API.PolarsDtypeSelectorKindFloat)

    """
        temporal()::Selector

    Selects columns of any temporal dtype (Date, Datetime, Duration, or Time).
    """
    temporal() = _dtype_simple(API.PolarsDtypeSelectorKindTemporal)

    """
        categorical()::Selector

    Selects Categorical-dtype columns.
    """
    categorical() = _dtype_simple(API.PolarsDtypeSelectorKindCategorical)

    """
        decimal()::Selector

    Selects Decimal-dtype columns (any precision/scale).
    """
    decimal() = _dtype_simple(API.PolarsDtypeSelectorKindDecimal)

    """
        nested()::Selector

    Selects columns of any nested dtype (List, Array, or Struct).
    """
    nested() = _dtype_simple(API.PolarsDtypeSelectorKindNested)

    """
        struct_()::Selector

    Selects Struct-dtype columns (any field set). Trailing underscore because `struct` is a reserved
    word in Julia.
    """
    struct_() = _dtype_simple(API.PolarsDtypeSelectorKindStruct)

    """
        datetime()::Selector

    Selects Datetime-dtype columns, matching any time unit and any time zone (including naive).
    Matching a *specific* time unit/zone is not exposed in this first cut -- see [`Selectors`](@ref)'s
    scope note.
    """
    datetime() = _dtype_simple(API.PolarsDtypeSelectorKindDatetime)

    """
        duration()::Selector

    Selects Duration-dtype columns, matching any time unit. Matching a *specific* time unit is not
    exposed in this first cut -- see [`Selectors`](@ref)'s scope note.
    """
    duration() = _dtype_simple(API.PolarsDtypeSelectorKindDuration)

    """
        list()::Selector

    Selects List-dtype columns, matching any inner dtype. Composing a selector over the inner dtype is
    not supported -- see
    [`Selectors`](@ref)'s scope note.
    """
    list() = _dtype_simple(API.PolarsDtypeSelectorKindList)

    """
        array()::Selector

    Selects Array (fixed-size list)-dtype columns, matching any inner dtype/width. Composing a
    selector over the inner dtype is not supported -- see [`Selectors`](@ref)'s scope note. There
    is no write-side path for building an Array column directly from Julia data yet; construct one
    via `Lists.to_array` over an existing List column.
    """
    array() = _dtype_simple(API.PolarsDtypeSelectorKindArray)

    """Builds a single-dtype selector directly from an already-resolved `polars_value_type_t` enum
    value (as opposed to [`by_dtype`](@ref), which maps *Julia types* to that enum -- these fixed
    wrappers already know their enum value, so they bypass that mapping rather than round-tripping
    through it)."""
    function _dtype_one(value_type)
        value_types = API.polars_value_type_t[value_type]
        return _wrap(API.polars_expr_selector_dtype_any_of(value_types, length(value_types)))
    end

    """
        string()::Selector

    Selects `String`-dtype columns.
    """
    string() = _dtype_one(API.PolarsValueTypeString)

    """
        boolean()::Selector

    Selects `Bool`-dtype columns.
    """
    boolean() = _dtype_one(API.PolarsValueTypeBoolean)

    """
        binary()::Selector

    Selects Binary (`Vector{UInt8}`)-dtype columns.
    """
    binary() = _dtype_one(API.PolarsValueTypeBinary)

    """
        date()::Selector

    Selects `Date`-dtype columns.
    """
    date() = _dtype_one(API.PolarsValueTypeDate)

    """
        time()::Selector

    Selects `Dates.Time`-dtype columns.
    """
    time() = _dtype_one(API.PolarsValueTypeTime)

    """
    Maps a Julia type to the `polars_value_type_t` C enum code [`by_dtype`](@ref) sends across the
    FFI boundary. Delegates the plain, parameter-free dtypes to `Polars._plain_value_type_code` --
    the same table `cast` uses, kept in one place rather than duplicated here -- and handles the
    two parametrized-in-Rust exceptions itself: `DateTime`/duration `Period` subtypes reach the
    Rust side's own `to_dtype`, which deliberately rejects them, since Datetime/Duration need a
    time unit (and Datetime a time zone) that a bare type code can't carry (use
    [`datetime`](@ref)/[`duration`](@ref) instead) -- surfacing a real `PolarsError` rather than
    failing earlier in Julia with an unrelated kind of error.
    """
    function _by_dtype_value_type(dtype)
        plain = _plain_value_type_code(dtype)
        plain !== nothing && return plain
        return if dtype == DateTime
            API.PolarsValueTypeDatetime
        elseif dtype in (Nanosecond, Microsecond, Millisecond)
            API.PolarsValueTypeDuration
        else
            error("Selectors.by_dtype: unsupported dtype $dtype")
        end
    end

    """
        by_dtype(dtypes...)::Selector

    Selects columns whose dtype is one of `dtypes`, given as Julia types (e.g.
    `by_dtype(Int64, Float64)`, matching the same type spellings [`Polars.cast`](@ref) accepts). `Datetime`,
    duration `Period` subtypes, `Decimal`, `List`, and `Struct` need parameters a plain dtype code
    can't carry, so passing one of those (e.g. `by_dtype(DateTime)`) raises a `PolarsError` -- use
    [`datetime`](@ref)/[`duration`](@ref)/[`decimal`](@ref)/[`list`](@ref)/[`struct_`](@ref) instead.
    `by_dtype()` (no dtypes) is a valid selector that matches zero columns, same as any other
    selector with nothing to match.

    !!! note "A single argument is deliberately *not* also accepted as a collection"
        Unlike some other verbs in this package, there is no second `by_dtype(dtypes::AbstractVector)`
        method: with one, dispatching `by_dtype(dtypes)` on a *single* bare type (the most natural
        call, e.g. `by_dtype(DateTime)`) is ambiguous with dispatching it as a one-element varargs
        call, and Julia resolves that ambiguity by treating the single argument as the iterable itself
        -- silently trying to iterate `DateTime` (a `Type`, not a collection) rather than treating it
        as one dtype. Always call with each dtype as its own argument.
    """
    function by_dtype(dtypes...)
        value_types = API.polars_value_type_t[_by_dtype_value_type(dt) for dt in dtypes]
        return _wrap(API.polars_expr_selector_dtype_any_of(value_types, length(value_types)))
    end

    """
        by_name(names::AbstractString...; strict::Bool=true)::Selector

    Selects the given column names explicitly. If `strict` (default), selecting a name absent from
    the frame raises a `PolarsError` at `select`/`with_columns`/... time; if not, a missing name is
    silently skipped. `by_name()` (no names) is a valid selector that matches zero columns.
    """
    function by_name(names::Vector{String}; strict::Bool = true)
        return _wrap(API.polars_expr_selector_by_name(_names(names)..., strict))
    end
    by_name(names::AbstractString...; strict::Bool = true) =
        by_name(collect(String, names); strict)

    """
        by_index(indices::Integer...; strict::Bool=true)::Selector

    Selects columns by position. **1-based**, matching this package's own [`Polars.nth`](@ref). Negative
    indices count from the end (`by_index(-1)` is the last column, same as `nth(-1)`). If `strict`
    (default), an out-of-range index raises a `PolarsError`; if not, it is silently skipped.

    Note: an index of `0` is an `ArgumentError` whatever `strict` is, since there is no column 0 in
    one-based indexing.
    """
    function by_index(indices::Vector{<:Integer}; strict::Bool = true)
        any(iszero, indices) && throw(
            ArgumentError("by_index is 1-based: indices must be ≥ 1 (or negative to count from the end), got 0")
        )
        zero_based = Int64[i < 0 ? Int64(i) : Int64(i) - 1 for i in indices]
        out = API.polars_expr_selector_by_index(zero_based, length(zero_based), strict)
        return _wrap(out)
    end
    by_index(indices::Integer...; strict::Bool = true) = by_index(collect(Int, indices); strict)

    function _matches_kind(kind, pattern::AbstractString)
        return _wrap(API.polars_expr_selector_matches(kind, _str(pattern)...))
    end

    """
        matches(pattern::AbstractString)::Selector

    Selects column names matching the regex `pattern` (used verbatim, unanchored -- the underlying
    polars regex engine, not Julia's `Regex`/PCRE).
    """
    matches(pattern::AbstractString) = _matches_kind(API.PolarsSelectorMatchKindRegex, pattern)

    """
        starts_with(prefixes::AbstractString...)::Selector

    Selects column names starting with any of `prefixes` (a literal substring match, not a regex --
    any regex metacharacters in `prefixes` are matched literally). At least
    one prefix is required.
    """
    function starts_with(prefixes::AbstractString...)
        isempty(prefixes) &&
            throw(ArgumentError("Selectors.starts_with requires at least one prefix"))
        return reduce(|, _matches_kind(API.PolarsSelectorMatchKindStartsWith, p) for p in prefixes)
    end

    """
        ends_with(suffixes::AbstractString...)::Selector

    Selects column names ending with any of `suffixes` (a literal substring match, not a regex -- any
    regex metacharacters in `suffixes` are matched literally). At least one
    suffix is required.
    """
    function ends_with(suffixes::AbstractString...)
        isempty(suffixes) && throw(ArgumentError("Selectors.ends_with requires at least one suffix"))
        return reduce(|, _matches_kind(API.PolarsSelectorMatchKindEndsWith, p) for p in suffixes)
    end

    """
        contains(substrings::AbstractString...)::Selector

    Selects column names containing any of `substrings` anywhere (a literal substring match, not a
    regex -- any regex metacharacters in `substrings` are matched literally). At least one
    substring is required.
    """
    function contains(substrings::AbstractString...)
        isempty(substrings) &&
            throw(ArgumentError("Selectors.contains requires at least one substring"))
        return reduce(|, _matches_kind(API.PolarsSelectorMatchKindContains, p) for p in substrings)
    end

    export numeric, integer, unsigned_integer, signed_integer, boolean, binary,
        temporal, categorical, date, datetime, duration, decimal, struct_, list, array, nested,
        by_dtype, by_name, by_index, matches, starts_with, ends_with
    # `all`/`float`/`string`/`time`/`contains`/`empty` are deliberately *not* exported -- each
    # collides with an exported `Base` binding (`Base.all`/`Base.float`/`Base.string`/`Base.time`/
    # `Base.contains`/`Base.empty`), so `using Polars.Selectors` would otherwise clash with those
    # (same reasoning as `Lists`' `get`/`contains`/`head`, `Strings`' none, `Dt`'s none -- this
    # namespace collides the most since it mirrors so much of `Base`'s own vocabulary). Qualified
    # use (`Selectors.all()`, etc.) always works regardless.

end # module Selectors

"""
    exclude(names::AbstractString...)::Selector
    exclude(dtypes::Type...)::Selector
    exclude()::Selector

Selects every column except `names` (by name) or `dtypes` (by dtype, matching
[`Selectors.by_dtype`](@ref)'s own type set) -- the top-level counterpart to
[`Selectors.by_name`](@ref)'s inverse and [`Selectors.by_dtype`](@ref)'s inverse, respectively.
`exclude("a")` is `Selectors.all() - Selectors.by_name("a"; strict=false)`; `exclude(Int64)` is
`Selectors.all() - Selectors.by_dtype(Int64)`. Unlike `Selectors.by_name`, a name in `names`
absent from the frame is silently ignored rather than raising, matching upstream `pl.exclude`'s
"exclude these if present" semantics -- the motivating use case is a name list shared across
frames that don't all have every column. `exclude()` (no arguments) selects every column, the
identity for this family.

!!! note "Mixing a name and a dtype in one call is a `MethodError`, not a `TypeError`"
    Matches upstream, which rejects `pl.exclude("a", pl.Int64)` the same way (there, a
    `TypeError`). Combine two `exclude` calls with [`&`](@ref Base.:&(::Polars.Selector,
    ::Polars.Selector)) instead: `exclude("a") & exclude(Int64)`.
"""
exclude(names::AbstractString...) = Selectors.all() - Selectors.by_name(names...; strict = false)
exclude(dtypes::Type...) = Selectors.all() - Selectors.by_dtype(dtypes...)
exclude() = Selectors.all()
export exclude, Selectors
