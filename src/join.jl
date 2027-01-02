function _join(
        a::LazyFrame, b::LazyFrame, exprs_a::Vector, exprs_b::Vector, how;
        suffix::Union{Nothing, AbstractString} = nothing,
        coalesce::Union{OptionName, Bool, Nothing} = :join_specific,
        validate::OptionName = :many_to_many,
        nulls_equal::Bool = false,
        maintain_order::OptionName = :none
    )
    # The last two arguments are a slice of the result, for which polars 0.55 always panics.
    coalesce = _coalesce(coalesce)
    exprs_a = _expr_vector(exprs_a)
    exprs_b = _expr_vector(exprs_b)
    out = polars_lazy_frame_join(
        a, b, exprs_a, length(exprs_a), exprs_b, length(exprs_b), how, _str(suffix)..., coalesce, validate,
        nulls_equal, maintain_order, C_NULL, C_NULL
    )
    return LazyFrame(out)
end

"""The enum value of `coalesce`. In Python it is `True`, `False` or `None`."""
_coalesce(coalesce::Bool) = coalesce ? :coalesce_columns : :keep_columns
_coalesce(::Nothing) = :join_specific
_coalesce(coalesce) = coalesce

for (jl_name, how, description) in (
        (:innerjoin, :PolarsJoinTypeInner, "keeping only rows with a matching key in both frames"),
        (
            :leftjoin, :PolarsJoinTypeLeft,
            "keeping every row of `a`, with `missing` in `b`'s columns where there's no match",
        ),
        (
            :rightjoin, :PolarsJoinTypeRight,
            "keeping every row of `b`, with `missing` in `a`'s columns where there's no match",
        ),
        (
            :outerjoin, :PolarsJoinTypeFull,
            "keeping every row of both `a` and `b`, with `missing` filled in on whichever side has no match",
        ),
        (
            :semijoin, :PolarsJoinTypeSemi,
            "keeping only `a`'s rows that have a matching key in `b` (no columns from `b` are added)",
        ),
        (
            :antijoin, :PolarsJoinTypeAnti,
            "keeping only `a`'s rows that have *no* matching key in `b` (no columns from `b` are added)",
        ),
    )
    doc = """
        $jl_name(a, b, on; suffix=nothing, coalesce=:join_specific, validate=:many_to_many, nulls_equal=false)
        $jl_name(a, b, on_a, on_b; kwargs...)

    Joins `a` (left) and `b` (right), $description. `on` (or `on_a`/`on_b`, when the join key is
    named differently in each frame) is a column name/expression, or a `Vector` of them for a
    multi-column join. `a`/`b` can each be a `DataFrame` or a `LazyFrame` (mixing the two is not
    supported -- both must be the same kind). The keys can also be keywords, as in Python: `on`, or `left_on`
    and `right_on`.

    - `suffix`: appended to a right-side column name that collides with a left-side one (upstream
      default: `"_right"`, applied when `suffix` is left `nothing`).
    - `coalesce`: how to handle same-named join-key columns in the output -- `:join_specific`
      or `nothing` (default; coalesces for inner/left/right, keeps both for outer/cross/semi/anti),
      `:coalesce_columns` or `true` (always coalesce into one column), or `:keep_columns` or `false` (always
      keep both).
    - `validate`: raises a `PolarsError` if the key-uniqueness assumption doesn't hold --
      `:many_to_many` (default, no check), `:many_to_one`/`:one_to_many`/`:one_to_one`.
    - `nulls_equal`: whether a `null` key on one side matches a `null` key on the other (default
      `false`, matching upstream).
    - `maintain_order`: which side's row order to preserve in the output -- `:none` (default, no
      guarantee), `:left`, `:right`, `:left_right` (left order first, right as the tiebreak), or
      `:right_left`.
    """
    for F in (:DataFrame, :LazyFrame) # both of them are of the same kind
        @eval begin
            $jl_name(a::$F, b::$F; on = nothing, left_on = nothing, right_on = nothing, kwargs...) =
                $jl_name(a, b, _join_keys($(QuoteNode(jl_name)), on, left_on, right_on)...; kwargs...)
            $jl_name(a::$F, b::$F, expr; kwargs...) = $jl_name(a, b, expr, expr; kwargs...)
        end
    end
    @eval begin
        $jl_name(a::DataFrame, b::DataFrame, exprs_a, exprs_b; kwargs...) =
            $jl_name(lazy(a), lazy(b), exprs_a, exprs_b; kwargs...) |> _collect_eager
        $jl_name(a::LazyFrame, b::LazyFrame, expr_a, expr_b; kwargs...) =
            $jl_name(a, b, [expr_a], [expr_b]; kwargs...)
        $jl_name(a::LazyFrame, b::LazyFrame, exprs_a::Vector, exprs_b::Vector; kwargs...) =
            _join(a, b, exprs_a, exprs_b, API.$how; kwargs...)
        @doc $doc $jl_name
    end
end

function _join_keys(name, on, left_on, right_on)
    if on !== nothing
        left_on === right_on === nothing && return (on, on)
        throw(ArgumentError("$name: give `on`, or `left_on` and `right_on`, not both"))
    end
    left_on === nothing || right_on === nothing || return (left_on, right_on)
    throw(ArgumentError("$name needs the columns to join on: `$name(a, b, \"key\")`, or `$name(a, b, \"key_a\", \"key_b\")` if their names differ"))
end

"""
    crossjoin(a::LazyFrame, b::LazyFrame; suffix=nothing, maintain_order=:none)::LazyFrame
    crossjoin(a::DataFrame, b::DataFrame; suffix=nothing, maintain_order=:none)::DataFrame

Returns the Cartesian product of the rows of `a` and `b` (`nrow(a) * nrow(b)` rows, no join
keys involved). `suffix` is appended to a right-side column name that collides with a left-side
one (upstream default: `"_right"`, applied when `suffix` is left `nothing`). `maintain_order`
selects which side's row order to preserve -- `:none` (default), `:left`, `:right`,
`:left_right`, or `:right_left` -- see [`innerjoin`](@ref).
"""
crossjoin(a::DataFrame, b::DataFrame; kwargs...) = crossjoin(lazy(a), lazy(b); kwargs...) |> _collect_eager
crossjoin(
    a::LazyFrame, b::LazyFrame; suffix::Union{Nothing, AbstractString} = nothing,
    maintain_order::OptionName = :none
) = _join(a, b, Expr[], Expr[], API.PolarsJoinTypeCross; suffix, maintain_order)

"""
    join_where(a::LazyFrame, b::LazyFrame, predicates...; how::Symbol=:inner, suffix=nothing)::LazyFrame
    join_where(a::DataFrame, b::DataFrame, predicates...; how::Symbol=:inner, suffix=nothing)::DataFrame

Perform a join based on one or multiple (in)equality predicates, such as `col("dur") < col("time")`.

The result has every pair of rows for which all predicates are true, so a row from either frame may be included multiple
times. The row order of the input frames is not preserved.

- `predicates`: (in)equality conditions to join the two frames on, also as a single vector. To accept the
  rows for which one of several holds, combine them with `|` into one. When a column name occurs in both
  frames, the predicate has to name the one of `b` with the suffix: `col("time") < col("time_right")`.
  The name without the suffix is the column of `a`.
- `how`: the rows without a match are left out with `:inner`. `:left` and `:right` keep those of `a` or of `b`, and `:full`
  those of both, with `missing` in the columns of the other frame.
- `suffix`: appended to the name of a column of `b` that `a` has too (upstream default: `"_right"`,
  applied when `suffix` is left `nothing`).

```julia
join_where(east, west, col("dur") < col("time"), col("rev") < col("cost"))
```
"""
join_where(a::DataFrame, b::DataFrame, predicates...; options...) = join_where(lazy(a), lazy(b), predicates...; options...) |> _collect_eager
function join_where(
        a::LazyFrame, b::LazyFrame, predicates...; how::OptionName = :inner, suffix::Union{Nothing, AbstractString} = nothing
    )
    types = (;
        inner = API.PolarsJoinTypeInner, left = API.PolarsJoinTypeLeft, right = API.PolarsJoinTypeRight, full = API.PolarsJoinTypeFull,
    )
    type = get(types, Symbol(how), nothing)
    type === nothing && throw(ArgumentError("join_where: unknown how $(repr(how)), expected one of $(join(map(repr, keys(types)), ", ", " or "))"))
    foreach(predicates) do predicate
        predicate isa AbstractVector ? foreach(_check_join_predicate, predicate) : _check_join_predicate(predicate)
    end
    predicates = _expr_vector(predicates)
    isempty(predicates) && throw(
        ArgumentError("join_where needs at least one predicate, such as `col(\"a\") < col(\"b\")`")
    )
    # libpolars 0.18 has this function only. Remove it once 0.19 is released.
    Symbol(how) === :inner && return LazyFrame(polars_lazy_frame_join_where(a, b, predicates, length(predicates), _str(suffix)...))
    return LazyFrame(polars_lazy_frame_join_where_with_type(a, b, predicates, length(predicates), type, _str(suffix)...))
end

"""A predicate that is a value is a mistake: `"a" < "b"` with the names of two columns is a `Bool`."""
_check_join_predicate(predicate) = nothing
_check_join_predicate(predicate::Union{Bool, Missing}) = throw(
    ArgumentError(
        "join_where takes predicates that are expressions, such as `col(\"a\") < col(\"b\")`, got `$predicate`"
    )
)

"""
    join_asof(a, b, on; by=String[], by_left=String[], by_right=String[], strategy::Symbol=:backward,
              tolerance=nothing, allow_exact_matches::Bool=true, check_sortedness::Bool=true,
              coalesce=true, suffix=nothing, nulls_equal::Bool=false)

Joins `a` (left) and `b` (right) on the nearest key in `on` (columns/expressions, typically
sorted numeric or temporal), matching each left row to the nearest right row according to
`strategy`: `:backward` (default, the last right row `<=` the left key), `:forward` (the first
right row `>=` the left key), or `:nearest`.

- `by`: grouping column names, or a single one, applied before the asof match, the same on both sides. Use
  `by_left`/`by_right` instead when the grouping column is named differently in each frame;
  polars requires both to be set together, so setting only one is an error.
- `tolerance`: how far the matched right key may be from the left key; unmatched rows beyond the
  tolerance get `missing`. A number in the same unit as the `on` column if that is numeric, or a time
  duration specified as a string, for example `"5m"`, `"2h15m"` or `"1d6h"`, or as a `Dates.Period`, if it is temporal. Note:
  a number for a temporal column counts in the unit that it is stored in: microseconds for one made of
  `DateTime`s, nanoseconds for `Time`s and days for `Date`s.
- `allow_exact_matches`: whether an exactly-equal key counts as a match (default `true`). It can also be called
  `allow_eq`.
- `check_sortedness`: validate that `on` is sorted within each `by` group before joining (default
  `true`); upstream requires `on` to be sorted regardless, this only controls whether a violation
  is caught with a clear error or produces silently wrong results.
- `coalesce`: whether `on` is one column of the result (default), or `false` to keep that of `b` too, with the key that
  matched. Of two names or of expressions, both are kept in any case.
- `suffix`/`nulls_equal`/`maintain_order`: same as the other join verbs, see [`innerjoin`](@ref).
"""
join_asof(a, b, on; kwargs...) = join_asof(a, b, on, on; kwargs...)
join_asof(a, b; on = nothing, left_on = nothing, right_on = nothing, kwargs...) =
    join_asof(a, b, _join_keys(:join_asof, on, left_on, right_on)...; kwargs...)
join_asof(a::DataFrame, b::DataFrame, on_a, on_b; kwargs...) =
    join_asof(lazy(a), lazy(b), on_a, on_b; kwargs...) |> _collect_eager
function join_asof(
        a::LazyFrame, b::LazyFrame, on_a, on_b;
        by::Union{ColId, Vector{<:ColId}} = String[],
        by_left::Union{ColId, Vector{<:ColId}} = String[],
        by_right::Union{ColId, Vector{<:ColId}} = String[],
        strategy::OptionName = :backward,
        tolerance::Union{Nothing, Real, DurationLike} = nothing,
        allow_eq::Bool = true,
        allow_exact_matches::Bool = allow_eq,
        check_sortedness::Bool = true,
        coalesce::Union{OptionName, Bool, Nothing} = nothing,
        suffix::Union{Nothing, AbstractString} = nothing,
        nulls_equal::Bool = false,
        maintain_order::OptionName = :none
    )
    by, by_left, by_right = _name_vector(by), _name_vector(by_left), _name_vector(by_right)
    if !isempty(by)
        (isempty(by_left) && isempty(by_right)) || throw(
            ArgumentError(
                "give either `by` (the same grouping columns on both sides) or " *
                    "`by_left`/`by_right` (different names per side), not both"
            )
        )
        by_left = by
        by_right = by
    end
    on_a = _as_expr(on_a)
    on_b = _as_expr(on_b)
    tolerance isa Bool && throw(ArgumentError("tolerance must be a number or a duration string, got $tolerance"))
    tolerance isa Integer && tolerance > typemax(Int64) &&
        throw(ArgumentError("tolerance must be at most $(typemax(Int64)), got $tolerance"))
    # As a length of time, an integer or a float.
    duration, int, float = tolerance === nothing ? (nothing, nothing, nothing) :
        tolerance isa Integer ? (nothing, tolerance, nothing) :
        tolerance isa Real ? (nothing, nothing, tolerance) : (_duration_string(tolerance), nothing, nothing)
    return LazyFrame(
        polars_lazy_frame_join_asof_with_coalesce(
            a, b, on_a, on_b, _names(by_left)..., _names(by_right)..., strategy, _str(duration)..., Nullable(int), Nullable(float),
            allow_exact_matches, check_sortedness, _str(suffix)..., nulls_equal, _coalesce(coalesce), maintain_order
        )
    )
end

"""
    merge_sorted(a::LazyFrame, b::LazyFrame, key; maintain_order::Bool=false)::LazyFrame
    merge_sorted(a::DataFrame, b::DataFrame, key; maintain_order::Bool=false)::DataFrame
    merge_sorted(a, b; key, maintain_order::Bool=false)

Take two sorted frames and merge them by the sorted key.

The output of this operation will also be sorted. It is the caller's responsibility that the frames are
sorted in ascending order by `key`, otherwise the order of the output will not make sense. The schemas of
both frames must be equal.

- `key`: the name of the column that the frames are sorted by, or a vector of several.
- `maintain_order`: whether rows of `a` come before rows of `b` with an equal key. Without it, their order
  isn't guaranteed.

Note: rows whose key is `missing` have to come first, which is where [`sort`](@ref) puts them. If they come
last, which the documentation of polars asks for, polars 0.55 puts them between the others.
"""
merge_sorted(a::DataFrame, b::DataFrame; key, maintain_order::Bool = false) = merge_sorted(a, b, key; maintain_order)
merge_sorted(a::LazyFrame, b::LazyFrame; key, maintain_order::Bool = false) = merge_sorted(a, b, key; maintain_order)
merge_sorted(a::DataFrame, b::DataFrame, key; maintain_order::Bool = false) =
    merge_sorted(lazy(a), lazy(b), key; maintain_order) |> _collect_eager
merge_sorted(a::LazyFrame, b::LazyFrame, key::Union{ColId, Vector{<:ColId}}; maintain_order::Bool = false) =
    LazyFrame(polars_lazy_frame_merge_sorted(a, b, _names(_name_vector(key))..., maintain_order))

"""
    update(a, b; how::Symbol=:left, include_nulls::Bool=false, maintain_order::Symbol=:left)
    update(a, b, on; kwargs...)
    update(a, b, on_a, on_b; kwargs...)

Update the values in `a` with the values in `b`, which are both a `DataFrame` or both a `LazyFrame`. Only the
columns that `a` has too are used.

`on` is the name of the column to join on, or a vector of several, and `on_a`/`on_b` are these where the
names differ. They can also be keywords, as in Python: `on`, or `left_on` and `right_on`. Without them, the first row of
`b` updates the first row of `a`, and so on.

- `how`: `:left` keeps all rows of `a`, `:inner` those whose key exists in both frames, and `:full` also adds
  the rows of `b` whose key `a` hasn't got.
- `include_nulls`: overwrite values of `a` with nulls of `b`. By default, nulls of `b` are ignored.
- `maintain_order`: which side's row order to preserve, see [`innerjoin`](@ref).

Note: a row of `a` is repeated if several rows of `b` have its key.

```julia
update(prices, changes, "product")
```
"""
update(a::DataFrame, b::DataFrame, on...; kwargs...) = update(lazy(a), lazy(b), on...; kwargs...) |> _collect_eager
update(a::LazyFrame, b::LazyFrame, on; kwargs...) = update(a, b, on, on; kwargs...)
function update(a::LazyFrame, b::LazyFrame; on = nothing, left_on = nothing, right_on = nothing, kwargs...)
    on === left_on === right_on === nothing || return update(a, b, _join_keys(:update, on, left_on, right_on)...; kwargs...)
    row = "__POLARS_ROW_INDEX"
    return drop(update(with_row_index(a, row), with_row_index(b, row), row; kwargs...), row)
end
function update(
        a::LazyFrame, b::LazyFrame, on_a::Union{ColId, Vector{<:ColId}}, on_b::Union{ColId, Vector{<:ColId}};
        how::OptionName = :left, include_nulls::Bool = false, maintain_order::OptionName = :left
    )
    how = Symbol(how)
    join = get((left = leftjoin, inner = innerjoin, full = outerjoin), how, nothing)
    join === nothing && throw(ArgumentError("update: `how` must be :left, :inner or :full, got :$how"))
    on_a, on_b = String.(_name_vector(on_a)), String.(_name_vector(on_b))
    names_a, names_b = (_column_names(frame) for frame in (a, b))
    for (on, names, side) in ((on_a, names_a, "first"), (on_b, names_b, "second")), name in on
        name in names || throw(ArgumentError("update: the $side frame has no column `$name` to join on"))
    end
    # Nothing to update with, and no rows to add.
    how !== :full && issubset(names_b, on_b) && return a

    updated = setdiff(intersect(names_b, names_a), on_b)
    # Tells a null of `b` from a row that `b` hasn't got.
    matched, suffix = "__POLARS_VALIDITY", "__POLARS_RIGHT"
    b = select(b, _exact_col.([on_b; updated])..., (include_nulls ? [alias(lit(true), matched)] : [])...)
    joined = join(a, b, col.(on_a), col.(on_b); suffix, coalesce = :coalesce_columns, maintain_order)
    values = map(updated) do name
        old, new = _exact_col(name), _exact_col(name * suffix)
        alias(include_nulls ? when(is_null(_exact_col(matched)), old, new) : coalesce(new, old), name)
    end
    return drop(with_columns(joined, values), [updated .* suffix; include_nulls ? [matched] : String[]])
end
