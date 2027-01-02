"""The names in an argument that takes either one name or a vector of them."""
_name_vector(name::ColId) = [name]
_name_vector(names::AbstractVector{<:ColId}) = names

"""
    _selected_names(df, columns)::Vector{String}

The names of the columns of `df` that `columns` stands for, a collection of names, regular expressions such as
`"^a.*\$"`, types, `col`s, selectors, or vectors of these. A plain name is taken as it is, whether `df` has it
or not. Anything else looks up the names of `df`.
"""
function _selected_names(df::Union{DataFrame, LazyFrame}, columns)
    names = String[]
    for column in columns
        if column isa ColId && column ∉ ("*", :*) && !Selectors._is_pattern(column)
            push!(names, String(column))
        elseif column isa Union{AbstractVector, Tuple} && !(column isa Series)
            append!(names, _selected_names(df, column))
        else
            selected = select(lazy(df), Selectors.as_expr(Selectors._selector(column)))
            append!(names, _column_names(selected))
        end
    end
    return unique!(names)
end
_selected_names(df::Union{DataFrame, LazyFrame}, column::Union{ColId, Type, ExprLike}) = _selected_names(df, (column,))

"""
    _exact_col(name)::Expr

The column of that name, also if it is `*` or looks like a regex (starts with `^`), which `col`
expands. For names that come from a frame.
"""
_exact_col(name) = Selectors.as_expr(Selectors.by_name(String(name)))

"""
    unique(lf::LazyFrame, subset...; keep::Symbol=:any, maintain_order::Bool=false)::LazyFrame
    unique(df::DataFrame, subset...; keep::Symbol=:any, maintain_order::Bool=false)::DataFrame

Drop non-unique rows, considering only `subset` if provided (all columns otherwise): names of columns,
expressions or selectors, or a vector of these. It can also be a keyword.
`keep` selects which duplicate to retain: `:first`, `:last`, `:none` (drop all duplicates), or
`:any` (default — no order guarantee, allows more optimization).

With `maintain_order=true`, the order of kept rows is maintained; with `maintain_order=false` (the
default), the order of the kept rows may change.
"""
Base.unique(df::DataFrame, subset...; kwargs...) = unique(lazy(df), subset...; kwargs...) |> _collect_eager(df)
function Base.unique(lf::LazyFrame, columns...; subset = columns, keep::OptionName = :any, maintain_order::Bool = false)
    subset = _expr_vector(subset === nothing ? () : subset isa Tuple ? subset : (subset,))
    isempty(subset) && return LazyFrame(polars_lazy_frame_unique(lf, _names(String[])..., keep, maintain_order))
    if all(Meta.is_column, subset)
        names = map(Meta.output_name, subset)
        return LazyFrame(polars_lazy_frame_unique(lf, _names(names)..., keep, maintain_order))
    end
    return LazyFrame(polars_lazy_frame_unique_by_exprs(lf, subset, length(subset), keep, maintain_order))
end

"""
    drop(lf::LazyFrame, columns...; strict::Bool=true)::LazyFrame
    drop(df::DataFrame, columns...; strict::Bool=true)::DataFrame

Removes the given columns from the frame: names, selectors, or vectors of these. It's better to only [`select`](@ref) the columns you
need and let projection pushdown optimize away the unneeded columns.

If `strict` is `true` (the default), any given column not in the schema raises a
[`PolarsError`](@ref); otherwise unknown names are silently ignored, matching [`rename`](@ref)'s
own `strict` convention.
"""
drop(df::DataFrame, columns...; strict::Bool = true) = drop(lazy(df), columns...; strict) |> _collect_eager(df)
drop(lf::LazyFrame, columns...; strict::Bool = true) =
    LazyFrame(polars_lazy_frame_drop(lf, _names(_selected_names(lf, columns))..., strict))

using Base: rename # which `Base` doesn't export, but Polars does

"""
    rename(lf::LazyFrame, existing::Vector{String}, new::Vector{String}; strict::Bool=true)::LazyFrame
    rename(df::DataFrame, existing::Vector{String}, new::Vector{String}; strict::Bool=true)::DataFrame

Rename columns in the frame. `existing` and `new` are vectors of the same length containing the
old and corresponding new column names. Renaming happens to all `existing` columns
simultaneously, not iteratively. If `strict` is `true` (the default), every column in `existing`
must be present when `rename` is called; otherwise, only those columns that are actually found
are renamed (others are ignored).

The names can also be given as pairs, `rename(df, "a" => "x", "b" => "y")`, or as a dictionary.
"""
Base.rename(df::DataFrame, existing::Vector{<:ColId}, new::Vector{<:ColId}; strict::Bool = true) =
    Base.rename(lazy(df), existing, new; strict) |> _collect_eager(df)
function Base.rename(lf::LazyFrame, existing::Vector{<:ColId}, new::Vector{<:ColId}; strict::Bool = true)
    length(existing) == length(new) || error("existing and new must have the same length")
    existing, existing_lens, n = _names(existing)
    allunique(existing) || throw(ArgumentError("cannot rename a column twice, got $existing"))
    new, new_lens, _ = _names(new)
    return LazyFrame(polars_lazy_frame_rename(lf, existing, existing_lens, new, new_lens, n, strict))
end

Base.rename(df::DataFrame, pairs::Vararg{Pair{<:ColId, <:ColId}}; strict::Bool = true) =
    Base.rename(lazy(df), pairs...; strict) |> _collect_eager(df)
function Base.rename(lf::LazyFrame, pairs::Vararg{Pair{<:ColId, <:ColId}}; strict::Bool = true)
    existing = ColId[k for (k, v) in pairs]
    new = ColId[v for (k, v) in pairs]
    return Base.rename(lf, existing, new; strict = strict)
end

Base.rename(df::Union{DataFrame, LazyFrame}, mapping::AbstractDict; strict::Bool = true) =
    Base.rename(df, ColId[k for k in keys(mapping)], ColId[v for v in values(mapping)]; strict)

"""
    rename(f, lf::LazyFrame)::LazyFrame
    rename(f, df::DataFrame)::DataFrame

Rename columns in the frame, with a function that gets the name of each column as a `String` and returns
the new one:

```julia
rename(uppercase, df)
rename(df) do name
    replace(name, " " => "_")
end
```

Note: the names of a `LazyFrame` are those it has when `rename` is called, which resolves its schema.
"""
function Base.rename(f::Base.Callable, df::Union{DataFrame, LazyFrame})
    existing = _column_names(df)
    new = map(existing) do name
        renamed = f(name)
        renamed isa ColId || throw(
            ArgumentError("the function given to rename must return a name, got `$(repr(renamed))` for \"$name\"")
        )
        String(renamed)
    end
    return Base.rename(df, existing, new)
end

"""
    drop_nulls(lf::LazyFrame, subset...)::LazyFrame
    drop_nulls(df::DataFrame, subset...)::DataFrame

Drop rows containing one or more `null` values, considering only the columns `subset`, which are names,
selectors, or vectors of these (all columns if
not provided). An empty `subset` drops nothing.
"""
drop_nulls(df::DataFrame, columns...; options...) = drop_nulls(lazy(df), columns...; options...) |> _collect_eager(df)
drop_nulls(lf::LazyFrame, columns...; subset = isempty(columns) ? nothing : columns) =
    _drop_missing(polars_lazy_frame_drop_nulls, lf, subset)

function _drop_missing(f::F, lf::LazyFrame, subset) where {F}
    subset isa Tuple || (subset = (subset,))
    subset isa Tuple{Nothing} && return LazyFrame(f(lf, _names(String[])...)) # all columns
    names = _selected_names(lf, subset)
    return isempty(names) ? lf : LazyFrame(f(lf, _names(names)...))
end

"""
    drop_nans(lf::LazyFrame, subset...)::LazyFrame
    drop_nans(df::DataFrame, subset...)::DataFrame

Drop rows containing one or more `NaN` values, considering only the columns `subset`, which are names,
selectors, or vectors of these (all columns with
floating-point numbers if not provided). An empty `subset` drops nothing.

Note: a row with a `missing` stays. Use [`drop_nulls`](@ref) for these.
"""
drop_nans(df::DataFrame, columns...; options...) = drop_nans(lazy(df), columns...; options...) |> _collect_eager(df)
drop_nans(lf::LazyFrame, columns...; subset = isempty(columns) ? nothing : columns) =
    _drop_missing(polars_lazy_frame_drop_nans, lf, subset)

"""
    with_row_index(lf::LazyFrame, name::String="index"; offset::Integer=0)::LazyFrame
    with_row_index(df::DataFrame, name::String="index"; offset::Integer=0)::DataFrame

Add a new column as the first column that counts the rows, named `name`, starting at `offset` (`0`
if not given).

This can have a negative effect on query performance -- it may, for instance, block predicate
pushdown optimization.
"""
with_row_index(df::DataFrame, name::ColId = "index"; offset::Integer = 0) =
    with_row_index(lazy(df), name; offset) |> _collect_eager(df)
with_row_index(lf::LazyFrame, name::ColId = "index"; offset::Integer = 0) =
    LazyFrame(polars_lazy_frame_with_row_index(lf, _str(String(name))..., offset, true))

"""
    concat(frames; how::Symbol=:vertical)
    concat(frame, frames...; how::Symbol=:vertical)

Concatenate multiple frames: a vector or another collection of `DataFrame`s, or of `LazyFrame`s. `how`
selects the mode:
- `:vertical` (default): stack rows, matching columns by position -- every frame must have
  identical column names/order.
- `:vertical_relaxed`: like `:vertical`, but matching columns are cast to their common supertype
  instead of requiring identical dtypes.
- `:diagonal`: stack rows, matching columns by *name* -- frames may have different columns
  (missing ones are filled with `missing`).
- `:diagonal_relaxed`: `:diagonal` with the same supertype relaxation as `:vertical_relaxed`.
- `:horizontal`: stack columns side by side. The frames need the same number of rows.
- `:horizontal_extend`: the same, but shorter frames are filled up with `missing`.
- `:align`, `:align_full`, `:align_inner`, `:align_left`, `:align_right`: combines frames horizontally,
  auto-determining the common key columns and aligning rows with a join on them, of the kind that the
  name says (`:align` is the same as `:align_full`). The common columns are coalesced, and the rows
  sorted by them. Another column that several frames have, but not all, is an error.

Several `Series` give one `Series` with the name of the first. They need the same type, and `how` has to be
`:vertical`.
"""
function concat(frames; how::OptionName = :vertical)
    frames = [frame for frame in frames]
    isempty(frames) && throw(ArgumentError("concat needs at least one frame"))
    for F in (DataFrame, LazyFrame, Series)
        all(frame -> frame isa F, frames) && return concat(convert(Vector{F}, frames); how)
    end
    throw(ArgumentError("concat takes only `DataFrame`s, only `LazyFrame`s or only `Series`, not $(join(unique(map(_type_name, frames)), ", ", " and "))"))
end
concat(frame::Union{DataFrame, LazyFrame, Series}, frames::Union{DataFrame, LazyFrame, Series}...; how::OptionName = :vertical) =
    concat([frame, frames...]; how)
function concat(series::Vector{Series}; how::OptionName = :vertical)
    Symbol(how) === :vertical || throw(ArgumentError("concat: several `Series` can only have `how = :vertical`"))
    return concat([_from_series([name(first(series))], Series[s]) for s in series])[1]
end
_type_name(x) = nameof(typeof(x))
function concat(frames::Vector{DataFrame}; how::OptionName = :vertical)
    how = Symbol(how)
    how in _ALIGN && return _collect_eager(_concat_aligned(map(lazy, frames), how))
    # As in `vstack`, any frame can follow one without columns.
    if how in (:vertical, :vertical_relaxed)
        start = findfirst(frame -> size(frame, 2) > 0, frames)
        start === nothing || (frames = frames[start:end])
    end
    return _collect_eager(concat(map(lazy, frames); how))
end
function concat(frames::Vector{LazyFrame}; how::OptionName = :vertical)
    how = Symbol(how)
    how in _ALIGN && return _concat_aligned(frames, how)
    return LazyFrame(
        how in (:horizontal, :horizontal_extend) ?
            polars_lazy_frame_concat_horizontal(frames, length(frames), how === :horizontal) :
            polars_lazy_frame_concat(frames, length(frames), how)
    )
end

# `[df1; df2]` and `[df1 df2]` would be a vector and a matrix of frames.
"""
    vcat(df::DataFrame, dfs::DataFrame...)::DataFrame
    vcat(lf::LazyFrame, lfs::LazyFrame...)::LazyFrame

The rows of all frames, one below the other, as [`concat`](@ref) does it. `[df1; df2]` is the same.
"""
Base.vcat(df::DataFrame, dfs::DataFrame...) = concat(DataFrame[df, dfs...])
Base.vcat(lf::LazyFrame, lfs::LazyFrame...) = concat(LazyFrame[lf, lfs...])

"""
    hcat(df::DataFrame, dfs::DataFrame...)::DataFrame

The columns of all frames, side by side, as [`hstack`](@ref) does it. `[df1 df2]` is the same.
"""
Base.hcat(df::DataFrame, dfs::DataFrame...) = foldl(hstack, dfs; init = df)

const _ALIGN = (:align, :align_full, :align_inner, :align_left, :align_right)

"""The frames joined on the columns that all of them have, as `concat` of Python does it."""
function _concat_aligned(frames::Vector{LazyFrame}, how::Symbol)
    isempty(frames) && throw(ArgumentError("concat needs at least one frame"))
    length(frames) == 1 && return only(frames)
    names = [_column_names(frame) for frame in frames]
    all_names = unique(Base.reduce(vcat, names))
    common = filter(name -> all(frame -> name in frame, names), all_names)
    isempty(common) && throw(ArgumentError("`how = :$how` requires at least one column that all frames have"))
    for name in all_names
        n = count(frame -> name in frame, names)
        1 < n < length(frames) && throw(
            ArgumentError(
                "`how = :$how` joins on the columns that all frames have, but \"$name\" is in $n of " *
                    "$(length(frames)): rename it, or join the frames yourself"
            )
        )
    end
    on = Expr[_plain_col(name) for name in common]
    join_frames = how === :align_inner ? innerjoin : how === :align_left ? leftjoin :
        how === :align_right ? rightjoin : outerjoin
    joined(a, b) = join_frames(a, b, on, on; maintain_order = :right_left, coalesce = :coalesce_columns)
    # A full or an inner join gives the same whatever the order, so these are joined as a balanced tree.
    out = how in (:align_left, :align_right) ? Base.reduce(joined, frames) : _reduce_balanced(joined, frames)
    return select(sort(out, on; stable = true), map(_exact_col, all_names))
end

_reduce_balanced(f, values) = length(values) == 1 ? only(values) :
    f(_reduce_balanced(f, values[1:cld(end, 2)]), _reduce_balanced(f, values[(cld(end, 2) + 1):end]))

"""
    hstack(df::DataFrame, columns::Vector{<:Series})::DataFrame
    hstack(df::DataFrame, other::DataFrame)::DataFrame

Add multiple [`Series`](@ref) to `df`, or the columns of another frame. The added series are required
to have the same length.
"""
hstack(df::DataFrame, columns::Vector{<:Series}) =
    DataFrame(polars_dataframe_hstack(df, columns, length(columns)))
hstack(df::DataFrame, other::DataFrame) = hstack(df, Series[other[name] for name in names(other)])

"""
    vstack(df::DataFrame, other::DataFrame)::DataFrame

Concatenate `other` to `df` vertically and return as a newly allocated [`DataFrame`](@ref).
"""
vstack(df::DataFrame, other::DataFrame) = DataFrame(polars_dataframe_vstack(df, other))

"""
    fill_null(df::LazyFrame, value)::LazyFrame
    fill_null(df::DataFrame, value)::DataFrame
    fill_null(df::Union{DataFrame,LazyFrame}; value)
    fill_null(df::Union{DataFrame,LazyFrame}; strategy::Symbol, limit::Union{Nothing,Integer}=nothing)

Fill `null` values in `df` with `value`: a plain value, an `Expr`, or a `Symbol` naming a column.

Note: a plain value only fills the columns that can hold such a value: a number the numeric ones, a
string the String and Categorical ones, `true` the Bool ones, a `Date` the Date ones, and so on, and
each of them the columns of dtype Null. An `Expr` fills every column, which changes the ones of
another dtype to one that fits both.

Note: distinct from the `Expr`-level [`fill_null`](@ref) (fills nulls within one expression, for
use inside [`select`](@ref)/[`with_columns`](@ref)) and from
[`forward_fill`](@ref)/[`backward_fill`](@ref) (strategy-based, not a fixed replacement value).

Note: a string `value` is a literal, not a column name -- pass `col(name)` or a `Symbol` to fill
from another column.
"""
function fill_null(df::LazyFrame, value)
    columns = _fillable(value)
    if columns === nothing
        # A `Symbol` names a column to fill from, and so does a `Selector` of one column.
        value = value isa Union{Symbol, Selector} ? _as_expr(value) : convert(Expr, value)
        return _apply(API.polars_lazy_frame_fill_null, df, value)
    end
    value isa AbstractString && (value = lit(value))
    return with_columns(df, fill_null(Selectors.as_expr(columns | Selectors.by_dtype(Missing)), value))
end
fill_null(df::DataFrame, value) = fill_null(lazy(df), value) |> _collect_eager(df)
function fill_null(
        df::Union{DataFrame, LazyFrame}; value = nothing, strategy::Union{Nothing, OptionName} = nothing,
        limit::Union{Nothing, Integer} = nothing
    )
    (value === nothing) == (strategy === nothing) &&
        throw(ArgumentError("fill_null needs either a `value` or a `strategy`, as in `fill_null(df, 0)` or `fill_null(df; strategy = :forward)`"))
    strategy === nothing || return select(df, fill_null(col("*"); strategy, limit))
    limit === nothing || throw(ArgumentError("fill_null: `limit` is for a `strategy`, and not for a value"))
    return fill_null(df, value)
end

"""The columns of a frame that `fill_null` fills with a plain value like this one, or `nothing` if it
is not restricted to some."""
_fillable(::Any) = nothing
_fillable(::Real) = Selectors.numeric()
_fillable(::Bool) = Selectors.boolean()
_fillable(::AbstractString) = Selectors.string() | Selectors.categorical()
_fillable(::Dates.Date) = Selectors.date()
_fillable(::Dates.Time) = Selectors.time()
_fillable(::Dates.DateTime) = Selectors.datetime()
_fillable(::Dates.Period) = Selectors.duration()

"""
    cast(df::LazyFrame, dtypes::AbstractDict; strict::Bool=true)::LazyFrame
    cast(df::DataFrame, dtypes::AbstractDict; strict::Bool=true)::DataFrame
    cast(df, columns => dtype, more...; strict::Bool=true)

Cast columns to the types that `dtypes` has for them, as [`Polars.cast`](@ref) does it for an `Expr`, leaving
every other column unchanged, resulting in a new frame with updated dtypes. The keys are the names of columns,
[`Selectors`](@ref), or types: `cast(df, Int64 => Float64)` casts all columns of `Int64`. If `strict` is `true` (default), a value that
can't be cast raises a `PolarsError`. If `false`, it becomes `missing`.
"""
cast(df::Union{DataFrame, LazyFrame}, dtypes::AbstractDict; strict::Bool = true) = cast(df, dtypes...; strict)
function cast(df::LazyFrame, dtype::Pair, dtypes::Pair...; strict::Bool = true)
    exprs = Expr[
        cast(_exact_col(name), T; strict) for (columns, T) in (dtype, dtypes...)
            for name in (columns isa ColId ? (columns,) : _selected_names(df, columns))
    ]
    return with_columns(df, exprs...)
end
cast(df::DataFrame, dtypes::Pair...; strict::Bool = true) = cast(lazy(df), dtypes...; strict) |> _collect_eager(df)
cast(df::LazyFrame; strict::Bool = true) = df

"""
    cast(df::LazyFrame, dtype::Type; strict::Bool=true, options...)::LazyFrame
    cast(df::DataFrame, dtype::Type; strict::Bool=true, options...)::DataFrame

Cast all frame columns of `df` to `dtype`, resulting in a new frame. If `strict` is `true` (default), a
value that can't be cast raises a `PolarsError`. If `false`, it becomes `missing`.

The types and the other options, such as `time_unit` for a `DateTime`, are those of [`cast`](@ref) for an expression.
"""
cast(df::LazyFrame, dtype::Type; options...) = with_columns(df, col("*") |> cast(dtype; options...))
cast(df::DataFrame, dtype::Type; options...) = cast(lazy(df), dtype; options...) |> _collect_eager(df)

export fill_null, cast

"""
    Base.sum(df::LazyFrame)::LazyFrame
    Base.sum(df::DataFrame)::DataFrame

Aggregate all the columns of `df` as their sum values. Aggregated columns have the same names as
the original columns.

Boolean columns sum to the count of `true`s; string columns sum to `missing`; integer overflow
silently wraps.
"""
Base.sum(df::Union{DataFrame, LazyFrame}) = _apply(API.polars_lazy_frame_sum, df)

"""
    Base.min(df::LazyFrame)::LazyFrame
    Base.min(df::DataFrame)::DataFrame

Aggregate all the columns of `df` as their minimum values. Aggregated columns have the same names
as the original columns.
"""
Base.min(df::Union{DataFrame, LazyFrame}) = _apply(API.polars_lazy_frame_min, df)

"""
    Base.max(df::LazyFrame)::LazyFrame
    Base.max(df::DataFrame)::DataFrame

Aggregate all the columns of `df` as their maximum values. Aggregated columns have the same names
as the original columns.
"""
Base.max(df::Union{DataFrame, LazyFrame}) = _apply(API.polars_lazy_frame_max, df)

"""
    Statistics.mean(df::LazyFrame)::LazyFrame
    Statistics.mean(df::DataFrame)::DataFrame

Aggregate all the columns of `df` as their mean values. Boolean and integer columns are converted
to `Float64` before computing the mean; string columns have a mean of `missing`.
"""
Statistics.mean(df::Union{DataFrame, LazyFrame}) = _apply(API.polars_lazy_frame_mean, df)

"""
    Statistics.median(df::LazyFrame)::LazyFrame
    Statistics.median(df::DataFrame)::DataFrame

Aggregate all the columns of `df` as their median values. Boolean and integer results are
converted to `Float64` (though they are still susceptible to overflow before this conversion
occurs); string columns sum to `missing`.
"""
Statistics.median(df::Union{DataFrame, LazyFrame}) = _apply(API.polars_lazy_frame_median, df)

"""
    Statistics.std(df::LazyFrame; ddof::Integer=1)::LazyFrame
    Statistics.std(df::DataFrame; ddof::Integer=1)::DataFrame

Aggregate all the columns of `df` as their standard deviation values.

`ddof` is the "Delta Degrees of Freedom"; `N - ddof` is the denominator when computing the
variance, where `N` is the number of rows. In standard statistical practice, `ddof=1` (the
default) provides an unbiased estimator of the variance of a hypothetical infinite population;
`ddof=0` provides a maximum likelihood estimate of the variance for normally distributed
variables. The standard deviation computed here is the square root of the estimated variance, so
even with `ddof=1` it is not an unbiased estimate of the standard deviation per se. Source:
[Numpy](https://numpy.org/doc/stable/reference/generated/numpy.std.html#).
"""
Statistics.std(df::Union{DataFrame, LazyFrame}; ddof::Integer = 1) = _apply(API.polars_lazy_frame_std, df, ddof)

"""
    Statistics.var(df::LazyFrame; ddof::Integer=1)::LazyFrame
    Statistics.var(df::DataFrame; ddof::Integer=1)::DataFrame

Aggregate all the columns of `df` as their variance values.

`ddof` is the "Delta Degrees of Freedom"; `N - ddof` is the denominator when computing the
variance, where `N` is the number of rows. In standard statistical practice, `ddof=1` (the
default) provides an unbiased estimator of the variance of a hypothetical infinite population;
`ddof=0` provides a maximum likelihood estimate of the variance for normally distributed
variables. Source: [Numpy](https://numpy.org/doc/stable/reference/generated/numpy.var.html#).
"""
Statistics.var(df::Union{DataFrame, LazyFrame}; ddof::Integer = 1) = _apply(API.polars_lazy_frame_var, df, ddof)

"""
    Statistics.quantile(df::LazyFrame, q; method::Symbol=:nearest)::LazyFrame
    Statistics.quantile(df::DataFrame, q; method::Symbol=:nearest)::DataFrame

Aggregate all the columns of `df` as their `q`-th quantile values (`q` an `Expr` or a numeric
literal in `[0, 1]`), using the given interpolation `method` (see the per-`Expr`
[`Statistics.quantile`](@ref) for the choices).
"""
Statistics.quantile(df::Union{DataFrame, LazyFrame}, q; method::OptionName = :nearest) =
    _apply(API.polars_lazy_frame_quantile, df, _quantile_expr(q), method)

"""
    Base.prod(df::LazyFrame)::LazyFrame
    Base.prod(df::DataFrame)::DataFrame

The product of the non-null values of every column of `df`, returning a single-row frame with the
same column names.
"""
function Base.prod(df::LazyFrame)
    exprs = Expr[]
    for (name, T) in zip(_names_and_types(df)...)
        e = nomissing(T) <: Real ? Base.prod(_exact_col(name)) : lit(missing)
        push!(exprs, alias(e, name))
    end
    return select(df, exprs...)
end
Base.prod(df::DataFrame) = Base.prod(lazy(df)) |> _collect_eager(df)

"""
    limit(df::LazyFrame, n::Integer=5)::LazyFrame
    limit(df::DataFrame, n::Integer=5)::DataFrame

Limit `df` to the first `n` rows. An alias for [`head`](@ref).
"""
limit(df::LazyFrame, n::Integer = 5) = head(df, n)
limit(df::DataFrame, n::Integer = 5) = head(df, n)

export limit

"""
    Base.reverse(df::LazyFrame)::LazyFrame
    Base.reverse(df::DataFrame)::DataFrame

Reverse `df` from top to bottom.
"""
Base.reverse(df::Union{DataFrame, LazyFrame}) = _apply(API.polars_lazy_frame_reverse, df)

"""
    null_count(df::LazyFrame)::LazyFrame
    null_count(df::DataFrame)::DataFrame

Aggregate all the columns of `df` as the sum of their `null` value count. The per-column
expression form is [`null_count(::Polars.Expr)`](@ref).
"""
null_count(df::Union{DataFrame, LazyFrame}) = _apply(API.polars_lazy_frame_null_count, df)

"""
    Base.count(df::LazyFrame)::LazyFrame
    Base.count(df::DataFrame)::DataFrame

Return the number of non-`null` elements for each column of `df`, as a single-row frame with the
same column names -- the per-column expression form is [`Polars.count`](@ref); the complementary
[`null_count`](@ref) counts the other way.
"""
Base.count(df::Union{DataFrame, LazyFrame}) = _apply(API.polars_lazy_frame_count, df)

"""
    fill_nan(df::LazyFrame, value)::LazyFrame
    fill_nan(df::DataFrame, value)::DataFrame

Fill `NaN` values in `df` with `value` (an expression or a plain scalar). The `null`-replacing
counterpart is [`fill_null`](@ref).
"""
fill_nan(df::Union{DataFrame, LazyFrame}, value) =
    _apply(API.polars_lazy_frame_fill_nan, df, convert(Expr, value))

"""
    Polars.sample(df::DataFrame, n=nothing; fraction=nothing, with_replacement::Bool=false,
                  shuffle::Union{Nothing,Bool}=nothing, seed::Union{Nothing,Integer}=nothing)::DataFrame

Sample `n` rows from this `DataFrame`, or a `fraction` of them. Without either, one row.

- `n`: number of rows to return, also as a keyword: `Polars.sample(df; n = 3)`.
- `fraction`: fraction of rows to return, rounded down to a whole number of rows. It can be more than 1
  if `with_replacement` is `true`.
- `with_replacement`: allow rows to be sampled more than once.
- `shuffle`: `true` shuffles the sampled rows, `false` keeps them in the order they have in the frame.
  With `nothing` (the default) their order is whatever is fastest, neither that of the frame nor
  fully random.
- `seed`: seed for the random number generator. Without it, the result is another one every time.

Note: `sample` isn't exported, as StatsBase.jl has a function of that name. With StatsBase loaded,
`sample(df; ...)` is this function too.

Note: a negative `fraction` is an error. Python returns no rows for it.
"""
function sample(
        df::DataFrame, n_rows::Union{Nothing, Integer} = nothing;
        n::Union{Nothing, Integer} = n_rows, fraction::Union{Nothing, Real} = nothing,
        with_replacement::Bool = false, shuffle::Union{Nothing, Bool} = nothing,
        seed::Union{Nothing, Integer} = nothing
    )
    if fraction !== nothing
        n === nothing || throw(ArgumentError("cannot specify both `n` and `fraction`"))
        0 <= fraction < Inf || throw(ArgumentError("fraction must be a number that isn't negative, got $fraction"))
        rows = size(df, 1) * Float64(fraction)
        n = rows < typemax(Int) ? trunc(Int, rows) : typemax(Int)
    end
    n = something(n, 1)
    n isa Bool && throw(ArgumentError("n must be a number of rows, got $n"))
    n >= 0 || throw(ArgumentError("n must not be negative, got $n"))
    return DataFrame(polars_dataframe_sample_n(df, n, with_replacement, Nullable(shuffle), Nullable(seed)))
end

"""
    gather_every(lf::LazyFrame, n::Integer; offset::Integer=0)::LazyFrame
    gather_every(df::DataFrame, n::Integer; offset::Integer=0)::DataFrame

Take every `n`th row of the frame and return as a new frame. `offset` is the starting index, 0-based.
"""
gather_every(df::LazyFrame, n::Integer; offset::Integer = 0) = select(df, gather_every(col("*"), n; offset))
gather_every(df::DataFrame, n::Integer; offset::Integer = 0) = size(df, 2) > 0 ? select(df, gather_every(col("*"), n; offset)) :
    drop(gather_every(with_row_index(df), n; offset), "index")

"""
    shift(lf::LazyFrame, n=1; fill_value=nothing)::LazyFrame
    shift(df::DataFrame, n=1; fill_value=nothing)::DataFrame

Shift the values of all columns by `n` rows, down or, if `n` is negative, up. The rows this vacates are `missing`, or
`fill_value` if there is one.
"""
shift(df::Union{DataFrame, LazyFrame}, n = 1; fill_value = nothing) = with_columns(df, shift(col("*"), n; fill_value))

"""
    interpolate(lf::LazyFrame)::LazyFrame
    interpolate(df::DataFrame)::DataFrame

Interpolate intermediate values of all columns. The interpolation method is linear.
"""
interpolate(df::Union{DataFrame, LazyFrame}) = with_columns(df, interpolate(col("*")))

"""
    is_duplicated(df::DataFrame)::Series

Get a mask of all the duplicated rows in the `DataFrame`: `true` for every row that is equal to another
one in all columns.
"""
is_duplicated(df::DataFrame) = size(df, 2) > 0 ? Series(polars_dataframe_is_duplicated(df, false)) :
    Series("", fill(size(df, 1) > 1, size(df, 1))) # all rows are equal

"""
    is_unique(df::DataFrame)::Series

Get a mask of all the unique rows in the `DataFrame`: `true` for every row that no other one is equal
to in all columns.
"""
is_unique(df::DataFrame) = size(df, 2) > 0 ? Series(polars_dataframe_is_duplicated(df, true)) :
    Series("", fill(size(df, 1) == 1, size(df, 1)))

"""
    n_unique(df::DataFrame; subset=nothing)::Int
    n_unique(df::DataFrame, subset)::Int
    n_unique(series::Series)::Int

Return the number of unique rows, or the number of unique row-subsets. For a `Series`, it is the number of its unique
values.

- `subset`: one or more columns or expressions that define what to count: a name, an expression, a
  [`Selector`](@ref), or a vector of them. All columns if it is `nothing`.

`null` counts as a value of its own. To count the unique values of each column instead, use
`select(df, col("*") |> n_unique)`.

Note: for several columns, this is the number of rows that differ in any of them, however they are chosen. That is so in
Python since polars 2.0. Before, `"*"`, `col("a", "b")` and a selector only counted the values of the first column.
"""
function n_unique(df::DataFrame; subset = nothing)
    counted = subset === nothing ? df : select(df, subset)
    # Without any columns to compare, all rows are the same.
    size(counted, 2) == 0 && return min(size(df, 1), 1)
    expr = size(counted, 2) == 1 ? nth(0) : as_struct(col("*"))
    return Int(select(counted, n_unique(expr))[1][1])
end

n_unique(df::DataFrame, subset) = n_unique(df; subset)
n_unique(series::Series) = n_unique(DataFrame([series]))

"""
    estimated_size(df::DataFrame, unit::Symbol=:b)::Union{Int, Float64}

Returns an estimation of the total (heap) allocated size of the `DataFrame` in bytes, or in `unit`:
`:b`, `:kb`, `:mb`, `:gb` or `:tb`, which count in steps of 1024.

This estimation is the sum of the size of its buffers and validity, including nested arrays. Multiple
arrays may share buffers and bitmaps, so the size of two frames is not the sum of the sizes computed
here. A sliced array reports the size of the whole buffer it is a slice of, so this is an upper bound.
"""
estimated_size(df::DataFrame, unit::OptionName) = estimated_size(df; unit)
function estimated_size(df::DataFrame; unit::OptionName = :b)
    size = Int(polars_dataframe_estimated_size(df))
    scale = _enum_lookup(Symbol(unit), "unit", :b => 1, :kb => 1024, :mb => 1024^2, :gb => 1024^3, :tb => 1024^4)
    return scale == 1 ? size : size / scale
end

export estimated_size

"""
    set_sorted(lf::LazyFrame, column, more_columns...; descending::Bool=false, nulls_last::Bool=false)::LazyFrame
    set_sorted(df::DataFrame, column; descending::Bool=false, nulls_last::Bool=false)::DataFrame

Flag a column as sorted. This can speed up future operations.

- `descending`, or `rev`: whether the column is sorted in descending order.
- `nulls_last`: whether the nulls are at the end.

!!! warning
    This can lead to incorrect results if the data is NOT sorted! Use with care.

Note: a `DataFrame` takes a single column, as in Python: several would suggest that it is sorted by their
values combined, which is not what the flag says.
"""
set_sorted(df::DataFrame, column::ColId; options...) = set_sorted(lazy(df), column; options...) |> _collect_eager(df)
function set_sorted(
        lf::LazyFrame, column::ColId, more_columns::ColId...; rev::Bool = false, descending::Bool = rev, nulls_last::Bool = false
    )
    columns = ColId[column, more_columns...]
    missing_names = setdiff(String.(columns), _column_names(lf))
    isempty(missing_names) || throw(ArgumentError("set_sorted: no column called $(join(repr.(missing_names), ", "))"))
    return LazyFrame(polars_lazy_frame_set_sorted(lf, _names(columns)..., descending, nulls_last))
end

export set_sorted

"""
    cor(df::DataFrame; label::Union{Nothing,AbstractString,Symbol}=nothing)::DataFrame

Return pairwise Pearson product-moment correlation coefficients between columns: a frame with a row and a
column for each column of `df`, in the same order. All columns have to be numeric. `label` is the name of
one more column, with the name of the column of each row.

Note: a row where one of the two columns is `missing` doesn't count for their coefficient.
"""
function Statistics.cor(df::DataFrame; label::Union{Nothing, ColId} = nothing)
    columns = names(df)
    for name in columns
        T = nonmissingtype(eltype(df[name]))
        T <: Real || throw(ArgumentError("`cor` needs numeric columns, but column $(repr(name)) has the type $T"))
    end
    n = length(columns)
    pairs = [(i, j) for j in 1:n for i in 1:j]
    row = select(df, [alias(cor(_exact_col(columns[i]), _exact_col(columns[j])), "$i $j") for (i, j) in pairs])
    out = Matrix{Union{Missing, Float64}}(missing, n, n)
    for (i, j) in pairs
        out[i, j] = out[j, i] = row[1, "$i $j"]
    end
    # Not from a vector of `Series`: that would give a column without a name another one.
    result = Pair{String, AbstractVector}[name => out[:, j] for (j, name) in enumerate(columns)]
    label === nothing || pushfirst!(result, String(label) => columns)
    return isempty(result) ? DataFrame(Series[]) : DataFrame(result)
end
