function _join(
        a::LazyFrame, b::LazyFrame, exprs_a::Vector, exprs_b::Vector, how;
        suffix::Union{Nothing, AbstractString} = nothing,
        coalesce::Symbol = :join_specific,
        validate::Symbol = :many_to_many,
        nulls_equal::Bool = false,
        maintain_order::Symbol = :none
    )
    # No `slice` keyword: `JoinArgs.slice` panics unconditionally in this polars version
    # ("impl error: slice is not handled", verified live against both the in-memory and
    # `:streaming` engines) -- caught by `guard_error`'s `catch_unwind` rather than aborting the
    # process, but there is no working codepath behind it to expose. The FFI parameter stays
    # (always null here) so a future polars upgrade that fixes this needs only a Julia-side change.
    exprs_a = _expr_vector(exprs_a)
    exprs_b = _expr_vector(exprs_b)
    out = polars_lazy_frame_join(
        a, b, exprs_a, length(exprs_a), exprs_b, length(exprs_b), how, _str(suffix)..., coalesce, validate,
        nulls_equal, maintain_order, C_NULL, C_NULL
    )
    return LazyFrame(out)
end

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
    supported -- both must be the same kind).

    - `suffix`: appended to a right-side column name that collides with a left-side one (upstream
      default: `"_right"`, applied when `suffix` is left `nothing`).
    - `coalesce`: how to handle same-named join-key columns in the output -- `:join_specific`
      (default; coalesces for inner/left/right, keeps both for outer/cross/semi/anti),
      `:coalesce_columns` (always coalesce into one column), or `:keep_columns` (always keep both).
    - `validate`: raises a `PolarsError` if the key-uniqueness assumption doesn't hold --
      `:many_to_many` (default, no check), `:many_to_one`/`:one_to_many`/`:one_to_one`.
    - `nulls_equal`: whether a `null` key on one side matches a `null` key on the other (default
      `false`, matching upstream).
    - `maintain_order`: which side's row order to preserve in the output -- `:none` (default, no
      guarantee), `:left`, `:right`, `:left_right` (left order first, right as the tiebreak), or
      `:right_left`.
    """
    @eval begin
        $jl_name(a::Union{DataFrame, LazyFrame}, b::Union{DataFrame, LazyFrame}, expr; kwargs...) =
            $jl_name(a, b, expr, expr; kwargs...)
        $jl_name(a::DataFrame, b::DataFrame, exprs_a, exprs_b; kwargs...) =
            $jl_name(lazy(a), lazy(b), exprs_a, exprs_b; kwargs...) |> collect
        $jl_name(a::LazyFrame, b::LazyFrame, expr_a, expr_b; kwargs...) =
            $jl_name(a, b, [expr_a], [expr_b]; kwargs...)
        $jl_name(a::LazyFrame, b::LazyFrame, exprs_a::Vector, exprs_b::Vector; kwargs...) =
            _join(a, b, exprs_a, exprs_b, API.$how; kwargs...)
        @doc $doc $jl_name
    end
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
crossjoin(a::DataFrame, b::DataFrame; kwargs...) = crossjoin(lazy(a), lazy(b); kwargs...) |> collect
crossjoin(
    a::LazyFrame, b::LazyFrame; suffix::Union{Nothing, AbstractString} = nothing,
    maintain_order::Symbol = :none
) = _join(a, b, Expr[], Expr[], API.PolarsJoinTypeCross; suffix, maintain_order)

"""
    join_where(a::LazyFrame, b::LazyFrame, predicates...; suffix=nothing)::LazyFrame
    join_where(a::DataFrame, b::DataFrame, predicates...; suffix=nothing)::DataFrame

Perform a join based on one or multiple (in)equality predicates, such as `col("dur") < col("time")`.

This performs an inner join, so only rows where all predicates are true are included in the result,
and a row from either frame may be included multiple times in the result. The row order of the input
frames is not preserved.

- `predicates`: (in)equality conditions to join the two frames on, also as a single vector. To accept the
  rows for which one of several holds, combine them with `|` into one. When a column name occurs in both
  frames, the predicate has to name the one of `b` with the suffix: `col("time") < col("time_right")`.
  The name without the suffix is the column of `a`.
- `suffix`: appended to the name of a column of `b` that `a` has too (upstream default: `"_right"`,
  applied when `suffix` is left `nothing`).

```julia
join_where(east, west, col("dur") < col("time"), col("rev") < col("cost"))
```
"""
join_where(a::DataFrame, b::DataFrame, predicates...; suffix::Union{Nothing, AbstractString} = nothing) =
    join_where(lazy(a), lazy(b), predicates...; suffix) |> collect
function join_where(a::LazyFrame, b::LazyFrame, predicates...; suffix::Union{Nothing, AbstractString} = nothing)
    foreach(predicates) do predicate
        predicate isa AbstractVector ? foreach(_check_join_predicate, predicate) : _check_join_predicate(predicate)
    end
    predicates = _expr_vector(predicates)
    isempty(predicates) && throw(
        ArgumentError("join_where needs at least one predicate, such as `col(\"a\") < col(\"b\")`")
    )
    return LazyFrame(polars_lazy_frame_join_where(a, b, predicates, length(predicates), _str(suffix)...))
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
              tolerance=nothing, allow_eq::Bool=true, check_sortedness::Bool=true,
              suffix=nothing, nulls_equal::Bool=false)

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
- `allow_eq`: whether an exactly-equal key counts as a match (default `true`).
- `check_sortedness`: validate that `on` is sorted within each `by` group before joining (default
  `true`); upstream requires `on` to be sorted regardless, this only controls whether a violation
  is caught with a clear error or produces silently wrong results.
- `suffix`/`nulls_equal`/`maintain_order`: same as the other join verbs, see [`innerjoin`](@ref).
"""
join_asof(a, b, on; kwargs...) = join_asof(a, b, on, on; kwargs...)
join_asof(a::DataFrame, b::DataFrame, on_a, on_b; kwargs...) =
    join_asof(lazy(a), lazy(b), on_a, on_b; kwargs...) |> collect
function join_asof(
        a::LazyFrame, b::LazyFrame, on_a, on_b;
        by::Union{ColId, Vector{<:ColId}} = String[],
        by_left::Union{ColId, Vector{<:ColId}} = String[],
        by_right::Union{ColId, Vector{<:ColId}} = String[],
        strategy::Symbol = :backward,
        tolerance::Union{Nothing, Real, DurationLike} = nothing,
        allow_eq::Bool = true,
        check_sortedness::Bool = true,
        suffix::Union{Nothing, AbstractString} = nothing,
        nulls_equal::Bool = false,
        maintain_order::Symbol = :none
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
    keys = (a, b, on_a, on_b, _names(by_left)..., _names(by_right)...)
    options = (allow_eq, check_sortedness, _str(suffix)..., nulls_equal, maintain_order)
    out = if tolerance isa Real
        polars_lazy_frame_join_asof_with_tolerance(
            keys..., strategy, _str(nothing)..., Nullable(tolerance isa Integer ? tolerance : nothing),
            Nullable(tolerance isa Integer ? nothing : tolerance), options...
        )
    else
        polars_lazy_frame_join_asof(keys..., strategy, _str(tolerance === nothing ? nothing : _duration_string(tolerance))..., options...)
    end
    return LazyFrame(out)
end
