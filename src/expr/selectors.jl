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
can be used in place of an expression or of the names of columns: passed to a function on frames
(`select`, `with_columns`, `sort`, `drop`, `unique`, ...), or computed with, which is done for every
selected column, as in `numeric() * 2` or `numeric() - (numeric() |> mean)`.

`|`, `&`, `-`, `⊻` and `~` combine two selectors into another one. To apply one of these to the values
instead, use [`as_expr`](@ref Selectors.as_expr): `(integer() |> as_expr) - (integer() |> as_expr)`.

| Function | Selects |
|---|---|
| `all()` | every column |
| `numeric()`, `integer()`, `unsigned_integer()`, `signed_integer()`, `float()` | numeric dtype families |
| `string()`, `boolean()`, `binary()` | `String`/`Bool`/`Vector{UInt8}` columns |
| `date()`, `time()`, `datetime()`, `duration()` | temporal dtypes (`datetime`/`duration` match any time unit/zone) |
| `temporal()` | any of the above temporal dtypes |
| `categorical()`, `enum()`, `decimal()` | Categorical/Enum/Decimal columns |
| `struct_()`, `list()`, `array()`, `map()`, `nested()` | nested dtypes (all match any inner type) |
| `by_dtype(dtypes...)` | explicit Julia dtype(s), e.g. `by_dtype(Int64, String)` |
| `by_name(names...; strict=true)` | explicit column names |
| `by_index(indices...; strict=true)` | explicit column positions, counting from 0 |
| `first()`, `last()` | the first or the last column |
| `alpha()`, `alphanumeric()`, `digit()` | column names of letters, digits, or both |
| `matches(pattern)` | column names matching a regex |
| `as_expr(selector)` | not a selector: the expression for the columns `selector` selects |
| `starts_with(prefixes...)`, `ends_with(suffixes...)`, `contains(substrings...)` | column names by literal substring (regex-escaped internally, not user-facing regex) |
"""
module Selectors

    import ..Polars
    using ..Polars: API, ColId, Expr, Selector, _DType, _dtype_series, _str, _names, _plain_value_type_code, Nullable
    using DataDecimals: Decimal
    using Dates: DateTime, Period, Nanosecond, Microsecond, Millisecond

    _wrap(ptr) = Selector(Expr(ptr))

    """
        as_expr(selector::Polars.Selector)::Polars.Expr

    Materialize the `selector` as a normal expression. This ensures that the operators `|`, `&`, `⊻`, `~`
    and `-` are applied on the data and not on the selector sets: `~(boolean() |> as_expr)` negates the
    values of the boolean columns, while `~boolean()` selects all other columns.
    """
    as_expr(selector::Selector) = selector.expr

    """
        is_selector(x)::Bool

    Indicate whether the given object is a selector.
    """
    is_selector(x) = x isa Selector

    """
        expand_selector(frame, selector)::Vector{String}

    Expand `selector` to the names of the columns of `frame`, a [`DataFrame`](@ref Polars.DataFrame) or a
    [`LazyFrame`](@ref Polars.LazyFrame), that it stands for. It can also be anything else that stands for columns, such as a name.
    """
    expand_selector(frame, selector) = Polars._selected_names(frame, selector)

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
        enum()::Selector

    Selects Enum-dtype columns.
    """
    enum() = _dtype_simple(API.PolarsDtypeSelectorKindEnum)

    """
        decimal()::Selector

    Selects Decimal-dtype columns (any precision/scale).
    """
    decimal() = _dtype_simple(API.PolarsDtypeSelectorKindDecimal)

    """
        nested()::Selector

    Selects columns of any nested dtype (List, Array, Struct or Map).
    """
    nested() = _dtype_simple(API.PolarsDtypeSelectorKindNested)

    """
        struct_()::Selector

    Selects Struct-dtype columns (any field set). Trailing underscore because `struct` is a reserved
    word in Julia.
    """
    struct_() = _dtype_simple(API.PolarsDtypeSelectorKindStruct)

    """
        map()::Selector

    Select all map columns.
    """
    map() = _wrap(API.polars_expr_selector_map())

    """
        datetime(time_unit=nothing, time_zone=("*", nothing))::Selector

    Selects Datetime columns, by default with any time unit and with or without a time zone.

    `time_unit` is one of `:ms`, `:us` and `:ns`, or several of them. `time_zone` is the name of a time zone,
    `"*"` for any time zone, `nothing` for columns without one, or several of these.
    """
    function datetime(unit = nothing, zone = _ANY_ZONE; time_unit = unit, time_zone = zone)
        time_unit === nothing && time_zone == _ANY_ZONE && return _dtype_simple(API.PolarsDtypeSelectorKindDatetime)
        zones = time_zone isa Union{Nothing, AbstractString} ? (time_zone,) : time_zone
        names = String[zone for zone in zones if zone !== nothing]
        return _wrap(API.polars_expr_selector_datetime(_units(time_unit)..., _names(names)..., nothing in zones))
    end

    const _ANY_ZONE = ("*", nothing)

    """Whether nanoseconds, microseconds and milliseconds are among the `units`, all of them if it is `nothing`."""
    function _units(units)
        units === nothing && return (true, true, true)
        units = Base.map(Symbol, units isa Union{Symbol, AbstractString} ? [units] : collect(units))
        for unit in units
            unit in (:ns, :us, :ms) || throw(ArgumentError("unknown time unit $unit, expected one of :ns, :us and :ms"))
        end
        return (:ns in units, :us in units, :ms in units)
    end


    """
        duration(time_unit=nothing)::Selector

    Selects Duration columns, by default with any time unit. `time_unit` is one of `:ms`, `:us` and `:ns`, or
    several of them.
    """
    function duration(unit = nothing; time_unit = unit)
        time_unit === nothing && return _dtype_simple(API.PolarsDtypeSelectorKindDuration)
        return _wrap(API.polars_expr_selector_duration(_units(time_unit)...))
    end


    """
        list(inner=nothing)::Selector

    Selects List columns. With a selector of data types as `inner`, only those whose elements it selects, as
    in `list(Selectors.integer())`.
    """
    list(::Nothing = nothing) = _dtype_simple(API.PolarsDtypeSelectorKindList)
    list(inner::Selector) = _nested_of(inner, false, nothing)
    _nested_of(inner, is_array, width) =
        _wrap(API.polars_expr_selector_nested_of(something(inner, C_NULL), is_array, Nullable(width)))


    """
        array(inner=nothing; width=nothing)::Selector

    Selects Array columns, whose lists all have the same length. With a selector of data types as `inner`,
    only those whose elements it selects, and with a `width`, only those with lists of that length.
    """
    function array(inner::Union{Nothing, Selector} = nothing; width::Union{Nothing, Integer} = nothing)
        inner === width === nothing && return _dtype_simple(API.PolarsDtypeSelectorKindArray)
        return _nested_of(inner, true, width)
    end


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
        by_dtype(dtypes...)::Selector
        by_dtype(dtypes::AbstractVector)::Selector

    Selects all columns with the given dtypes, which are Julia types, such as `by_dtype(Int64, Float64)`.

    A type without its parameters stands for all of them: `DateTime` for columns of any time unit and time
    zone, `Dates.Period` for lengths of time of any unit, `Decimal`, `Vector` for lists and `NamedTuple` for
    structs. With them, as in `Vector{Int64}` or `Decimal{38, 2}`, only these match. `Microsecond` is a
    length of time with that unit.

    `by_dtype()` selects no columns.
    """
    by_dtype(dtypes...) = reduce(|, Base.map(_dtype_selector, dtypes); init = empty())
    by_dtype(dtypes::AbstractVector) = by_dtype(dtypes...)

    function _dtype_selector(dtype)
        code = _plain_value_type_code(dtype)
        code === nothing || return _dtype_one(code)
        dtype === DateTime && return datetime()
        dtype === Period && return duration()
        dtype === Decimal && return decimal()
        dtype in (Vector, AbstractVector) && return list()
        dtype === NamedTuple && return struct_()
        dtype === Dict && return map()
        dtype isa _DType || throw(ArgumentError("Selectors.by_dtype: expected a type, not `$(repr(dtype))`"))
        series = _dtype_series(dtype, "dtype"; option = "dtype")
        return _wrap(API.polars_expr_selector_dtypes_of([series], 1))
    end

    """
        by_name(names...; require_all::Bool=true)::Selector

    Selects the given column names explicitly. If `require_all` (default), which can also be called `strict`,
    selecting a name absent from the frame raises a `PolarsError` at `select`/`with_columns`/... time; if not, a
    missing name is silently skipped. `by_name()` (no names) is a valid selector that matches zero columns.
    """
    by_name(names::AbstractVector{<:ColId}; require_all::Bool = true, strict::Bool = require_all) =
        _wrap(API.polars_expr_selector_by_name(_names(names)..., strict))
    by_name(names::ColId...; options...) = by_name(collect(ColId, names); options...)

    """
        by_index(indices::Integer...; require_all::Bool=true)::Selector

    Selects columns by position, counting from 0 as [`Polars.nth`](@ref) does: `by_index(0)` is the first
    column. Negative indices count from the end: `by_index(-1)` is the last one. If `require_all` (default), which can
    also be called `strict`, an out-of-range index raises a `PolarsError`; if not, it is silently skipped.

    Note: brackets count from 1, as everywhere in Julia, so `df[:, 1:3]` has the columns of
    `by_index(0:2...)`. Before Polars.jl 0.11, `by_index` counted from 1 as well.
    """
    function by_index(indices::Vector{<:Integer}; require_all::Bool = true, strict::Bool = require_all)
        indices = convert(Vector{Int64}, indices)
        return _wrap(API.polars_expr_selector_by_index(indices, length(indices), strict))
    end
    by_index(indices::AbstractVector{<:Integer}; options...) = by_index(collect(Int, indices); options...)
    by_index(indices::Integer...; options...) = by_index(collect(Int, indices); options...)

    """
        first(; strict::Bool=true)::Selector

    Selects the first column in the current scope. If `strict` (default), a frame without columns is an error.
    """
    first(; strict::Bool = true) = by_index(0; strict)

    """
        last(; strict::Bool=true)::Selector

    Selects the last column in the current scope. If `strict` (default), a frame without columns is an error.
    """
    last(; strict::Bool = true) = by_index(-1; strict)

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
        alpha(; ascii_only::Bool=false, ignore_spaces::Bool=false)::Selector

    Selects all columns with alphabetic names (e.g. only letters). With `ascii_only`, these are only the letters
    `a` to `z` and `A` to `Z`. With `ignore_spaces`, the names can have spaces too. As in Python, `ascii_only` can also
    be given without its name.
    """
    alpha(ascii::Bool = false; ascii_only::Bool = ascii, ignore_spaces::Bool = false) =
        matches("^[$(ascii_only ? "a-zA-Z" : "\\p{Alphabetic}")$(ignore_spaces ? " " : "")]+\$")

    """
        alphanumeric(; ascii_only::Bool=false, ignore_spaces::Bool=false)::Selector

    Selects all columns with alphanumeric names (e.g. only letters and the digits 0-9). See [`alpha`](@ref) for
    `ascii_only` and `ignore_spaces`.
    """
    alphanumeric(ascii::Bool = false; ascii_only::Bool = ascii, ignore_spaces::Bool = false) =
        matches("^[$(ascii_only ? "a-zA-Z0-9" : "\\p{Alphabetic}\\d")$(ignore_spaces ? " " : "")]+\$")

    """
        digit(; ascii_only::Bool=false)::Selector

    Selects all columns having names consisting only of digits: 0 to 9 with `ascii_only`, and those of any script
    otherwise.
    """
    digit(ascii::Bool = false; ascii_only::Bool = ascii) = matches(ascii_only ? "^[0-9]+\$" : "^\\d+\$")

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
    starts_with(prefixes::AbstractVector{<:AbstractString}) = starts_with(prefixes...)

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
    ends_with(suffixes::AbstractVector{<:AbstractString}) = ends_with(suffixes...)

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
    contains(substrings::AbstractVector{<:AbstractString}) = contains(substrings...)

    """
        exclude(columns...)::Selector

    Select all columns except those matching the given columns, dtypes, or selectors: names, regular
    expressions that start with `^` and end with `\$`, Julia types as in [`by_dtype`](@ref), other
    selectors, or vectors of these.

    ```julia
    select(df, Selectors.exclude(Selectors.numeric(), "name", Date))
    ```
    """
    exclude(columns...) = all() - _selector(columns; strict = false, star = false)

    """
    The selector for what the caller gives as columns: names, patterns, types, selectors, `col`s, or a
    collection of these. Any other expression is an error of polars. `star` is whether `"*"` is all columns, or the
    one with this name.
    """
    _selector(x::Selector; options...) = x
    _selector(x::ColId; strict = true, star = true) =
        star && x in ("*", :*) ? all() : _is_pattern(x) ? matches(String(x)) : by_name(x; strict)
    _selector(x::Type; options...) = by_dtype(x)
    _selector(x::Expr; strict = true, options...) =
        API.polars_expr_meta_is_column(x) ? by_name(Polars.Meta.output_name(x); strict) : Selector(x) | empty()
    _selector(xs::Union{Tuple, AbstractVector}; options...) =
        reduce(|, (_selector(x; options...) for x in xs); init = empty())
    _selector(x; options...) =
        throw(ArgumentError("expected columns, given by their names, types or a selector, not a value of type `$(typeof(x))`"))

    """Whether polars takes a name for a regular expression."""
    _is_pattern(name::ColId) = (text = String(name)::String; startswith(text, '^') && endswith(text, '$'))

    export is_selector, expand_selector, numeric, integer, unsigned_integer, signed_integer, boolean, binary,
        temporal, categorical, date, datetime, duration, decimal, struct_, list, array, nested,
        by_dtype, by_name, by_index, matches, starts_with, ends_with, alpha, alphanumeric, digit
    # `exclude` isn't either, as `Polars` exports a function of that name.
    # `all`/`float`/`string`/`time`/`contains`/`empty`/`first`/`last`/`map` are deliberately *not* exported -- each
    # collides with an exported `Base` binding, so `using Polars.Selectors` would otherwise clash with those
    # (same reasoning as `Lists`' `get`/`contains`/`head`, `Strings`' none, `Dt`'s none -- this
    # namespace collides the most since it mirrors so much of `Base`'s own vocabulary). Qualified
    # use (`Selectors.all()`, etc.) always works regardless.

end # module Selectors

"""
    exclude(columns...)::Selector
    exclude(expr, columns...)::Selector

Represent all columns except for the given columns: names, regular expressions that start with `^` and end
with `\$`, or Julia types as in [`Selectors.by_dtype`](@ref). A name that the frame doesn't have is ignored.

If the first argument is an expression or a selector of several columns, these are the columns to exclude
some from: `exclude(Selectors.numeric(), "id")`.

Note: to exclude the columns of a selector from all of them, use [`Selectors.exclude`](@ref) or `~selector`.
"""
exclude(columns::Union{ColId, Type, AbstractVector}...) = Selectors.exclude(columns...)
function exclude(expr::ExprLike, columns...)
    isempty(columns) && throw(
        ArgumentError("`exclude(expr, columns...)` leaves `columns` out of `expr`. For all columns but those of a selector, use `Selectors.exclude`")
    )
    return Selectors._selector(expr) - Selectors._selector(columns; strict = false)
end
export exclude, Selectors
