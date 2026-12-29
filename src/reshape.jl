"""
    explode(lf::LazyFrame, columns::Vector{String}; empty_as_null::Bool=true, keep_nulls::Bool=true)::LazyFrame
    explode(df::DataFrame, columns::Vector{String}; empty_as_null::Bool=true, keep_nulls::Bool=true)::DataFrame
    explode(df, column, columns...; empty_as_null::Bool=true, keep_nulls::Bool=true)

Explode `df` to long format by exploding list-typed `columns`, turning each list element into its
own row (other columns are repeated to match). `empty_as_null`: an empty list produces one `null`
row when `true` (default), rather than disappearing. `keep_nulls`: a `null` list entry produces
one `null` row when `true` (default), rather than disappearing.
"""
explode(df::Union{DataFrame, LazyFrame}, column::ColId, columns::ColId...; kwargs...) =
    explode(df, ColId[column, columns...]; kwargs...)
explode(df::DataFrame, columns::Vector{<:ColId}; kwargs...) = explode(lazy(df), columns; kwargs...) |> collect
function explode(
        lf::LazyFrame, columns::Vector{<:ColId};
        empty_as_null::Bool = true, keep_nulls::Bool = true
    )
    return LazyFrame(polars_lazy_frame_explode(lf, _names(columns)..., empty_as_null, keep_nulls))
end

"""
    unpivot(lf::LazyFrame, index::Vector{String}; on::Vector{String}=String[],
            variable_name=nothing, value_name=nothing)::LazyFrame
    unpivot(df::DataFrame, index::Vector{String}; on::Vector{String}=String[],
            variable_name=nothing, value_name=nothing)::DataFrame

Unpivot `df` from wide to long format: `on` columns (all non-`index` columns if not provided) are
melted, `index` columns are repeated, and the melted columns become two new columns —
`variable_name` (default `"variable"`) holding the original column name, and `value_name`
(default `"value"`) holding its value. `index` and `on` may each also be a single column name.

Note: an empty `on` is the same as none, so it melts all non-`index` columns.
"""
function unpivot(
        df::DataFrame, index::Union{ColId, Vector{<:ColId}};
        on::Union{ColId, Vector{<:ColId}} = String[], variable_name::Union{Nothing, AbstractString} = nothing,
        value_name::Union{Nothing, AbstractString} = nothing
    )
    return unpivot(lazy(df), index; on, variable_name, value_name) |> collect
end
function unpivot(
        lf::LazyFrame, index::Union{ColId, Vector{<:ColId}};
        on::Union{ColId, Vector{<:ColId}} = String[], variable_name::Union{Nothing, AbstractString} = nothing,
        value_name::Union{Nothing, AbstractString} = nothing
    )
    out = polars_lazy_frame_unpivot(
        lf, _names(_name_vector(index))..., _names(_name_vector(on))..., _str(variable_name)...,
        _str(value_name)...
    )
    return LazyFrame(out)
end

"""
    unnest(lf::LazyFrame, columns::Vector{String}; separator::Union{Nothing,AbstractString}=nothing)::LazyFrame
    unnest(df::DataFrame, columns::Vector{String}; separator::Union{Nothing,AbstractString}=nothing)::DataFrame
    unnest(df, column, columns...; separator::Union{Nothing,AbstractString}=nothing)

Unnest the given struct-typed `columns`: the fields of the struct type are inserted as columns, in
field order, in place of the original column. Unnesting a column name that doesn't exist in the
frame, or that isn't struct-typed, errors rather than silently no-op-ing. If `separator` is given,
each new field is named `"<column><separator><field>"`; without it (the default), the bare field
name is used as-is, so two unnested fields sharing a name -- or a field name colliding with an
existing column -- errors rather than silently overwriting.
"""
unnest(
    df::Union{DataFrame, LazyFrame}, column::ColId, columns::ColId...;
    separator::Union{Nothing, AbstractString} = nothing
) = unnest(df, ColId[column, columns...]; separator)
function unnest(
        df::DataFrame, columns::Vector{<:ColId};
        separator::Union{Nothing, AbstractString} = nothing
    )
    return unnest(lazy(df), columns; separator) |> collect
end
function unnest(
        lf::LazyFrame, columns::Vector{<:ColId};
        separator::Union{Nothing, AbstractString} = nothing
    )
    return LazyFrame(polars_lazy_frame_unnest(lf, _names(columns)..., _str(separator)...))
end

"""
    pivot(df::DataFrame, on, index, values; agg=Polars.item(element(); allow_empty=true),
          maintain_order::Bool=true, separator::AbstractString="_", column_naming::Symbol=:auto)::DataFrame

Reshapes `df` from long to wide format: creates one new column per distinct value of `on`
(named after that value, or `"\$(value_col)\$(separator)\$(on_value)"` when there's more than one
`values` column or `column_naming=:combine`), grouping the remaining rows by `index` and
aggregating each group's `values` column via `agg` -- an expression built from [`element`](@ref),
a placeholder for "the values in this group", e.g. `Base.sum(element())`. `on`/`index`/`values`
may each be a single column name or a `Vector` of names.

Without `agg`, several `values` for the same `index` and `on` are an error. Pass
`agg = Base.first(element())` to keep the first one.

!!! note
    Eager-only (no `LazyFrame` method): the distinct `on` values must be computed upfront.

    New columns appear in the order their `on` value is first seen in `df`. `maintain_order`
    controls the order of the `index` rows, not of the columns -- the column order is always
    deterministic.
"""
function pivot(
        df::DataFrame, on, index, values; agg::Expr = item(element(); allow_empty = true),
        maintain_order::Bool = true, separator::AbstractString = "_", column_naming::Symbol = :auto
    )
    on = on isa AbstractVector ? String.(on) : [String(on)]
    index = index isa AbstractVector ? String.(index) : [String(index)]
    values = values isa AbstractVector ? String.(values) : [String(values)]

    lf = lazy(df)
    # `maintain_order = true` unconditionally, *not* `pivot`'s own `maintain_order` keyword: these
    # distinct values become the output's column names, so their order is part of the result
    # schema. An unordered `unique` makes the schema itself vary run to run. `maintain_order`
    # controls the index rows' order, which is a separate question.
    on_columns = collect(Base.unique(select(lf, map(col, on)...); maintain_order = true))

    out = polars_lazy_frame_pivot(
        lf, _names(on)..., on_columns, _names(index)..., _names(values)..., agg, maintain_order,
        _str(separator)..., column_naming
    )
    return collect(LazyFrame(out))
end

"""
    upsample(df::DataFrame, time_column::String; by::Vector{String}=String[], every,
             stable::Bool=true)::DataFrame

Upsamples `df` to a regular `every`-spaced grid along `time_column` (a duration string like
`"1h"`, or a `Dates.Period` like `Hour(1)`; `time_column` must already be sorted within each `by` group). Newly-inserted rows
have `missing` in every column except `time_column`/`by`. If `by` is given, upsampling happens
independently per group. If `stable` is `true` (default), the original row order is maintained
when `by` is given (at some extra cost); if `false`, order is not guaranteed.
"""
function upsample(
        df::DataFrame, time_column::ColId; by::Vector{<:ColId} = String[], every::DurationLike,
        stable::Bool = true
    )
    out = polars_dataframe_upsample(df, _names(by)..., _str(String(time_column))..., _str(_duration_string(every))..., stable)
    return DataFrame(out)
end

"""
    transpose(df::DataFrame; keep_names_as::Union{Nothing,AbstractString}=nothing,
              new_col_names::Union{Nothing,Vector{String}}=nothing)::DataFrame

Transposes `df`: each of its rows becomes a new column (named `"column_0"`, `"column_1"`, ... by
default), casting across `df`'s original column dtypes to a common supertype first. `df` must have
at least one row and one column — an empty `df` errors rather than silently producing an empty
result.

- `keep_names_as`, if given, prepends an extra output column (with this name) holding `df`'s
  original column names.
- `new_col_names`, if given, names the new columns explicitly instead of the `"column_N"` default.
  It must have exactly as many entries as `df` has rows (i.e. as many as the transposed frame will
  have columns) — a wrong-length `new_col_names` errors rather than reading out of bounds or
  silently truncating/padding.

Only these two `new_col_names` modes are supported: omitted, or an explicit name per row. Using an
existing column's *values* as the new names is not available.

!!! note
    Eager-only (no `LazyFrame` method) — transposing needs the whole frame materialized first.
    Extends `Base.transpose`; call it bare (`transpose(df)`), no qualification needed.
"""
function Base.transpose(
        df::DataFrame; keep_names_as::Union{Nothing, AbstractString} = nothing,
        new_col_names::Union{Nothing, Vector{<:ColId}} = nothing
    )
    names = _names(something(new_col_names, String[]))
    return DataFrame(polars_dataframe_transpose(df, _str(keep_names_as)..., names...))
end

"""
    to_dummies(df::DataFrame, columns=nothing; separator::AbstractString="_", drop_first::Bool=false,
               drop_nulls::Bool=false)::DataFrame

Create dummy variables: each of `columns` is replaced by one column of 0 and 1 for each of its values,
called `"<column><separator><value>"`, which has a 1 in the rows with that value.

- `columns`: a name, a vector of names or a [`Selector`](@ref). All columns if it is `nothing`.
- `separator`: what goes between the name of the column and the value.
- `drop_first`: leave out the column of the first value of each, so that the others are independent.
- `drop_nulls`: make no column for `null`, which is otherwise called `"<column><separator>null"`.

```julia
to_dummies(DataFrame((; foo = [1, 2], bar = ["a", "b"])), "bar")
```
"""
function to_dummies(
        df::DataFrame, columns::Union{Nothing, ColId, AbstractVector{<:ColId}, Selector} = nothing;
        separator::AbstractString = "_", drop_first::Bool = false, drop_nulls::Bool = false
    )
    selected = columns === nothing ? String[] :
        columns isa Selector ? names(select(head(df, 0), columns)) : String.(_name_vector(columns))
    missing_names = setdiff(selected, names(df))
    isempty(missing_names) || throw(ArgumentError("to_dummies: no column called $(join(repr.(missing_names), ", "))"))
    out = polars_dataframe_to_dummies(
        df, _names(selected)..., columns === nothing, _str(separator)..., drop_first, drop_nulls
    )
    return DataFrame(out)
end

export to_dummies

"""
    unstack(df::DataFrame; step::Integer, how::Symbol=:vertical, columns=nothing, fill_values=missing)::DataFrame

Unstack a long table to a wide form without doing an aggregation. This can be much faster than a
[`pivot`](@ref), because it can skip the grouping phase.

- `step`: number of rows in the unstacked frame, or of the new columns for each column with
  `how = :horizontal`.
- `how`: direction of the unstack, `:vertical` (the default) or `:horizontal`: whether the values of a
  column fill the new ones column by column, or row by row.
- `columns`: the columns to include, as in [`select`](@ref): a name, a [`Selector`](@ref), or a vector
  of names. All of them if it is `nothing`.
- `fill_values`: what fills the last new column up if the rows don't divide evenly: one value for all
  columns, or a vector with one for each.

The new columns are called `"<column>_<number>"`, counting from 0.

```julia
unstack(DataFrame((; x = 1:5)); step = 2)   # x_0 = [1, 2], x_1 = [3, 4], x_2 = [5, missing]
```
"""
function unstack(df::DataFrame; step::Integer, how::Symbol = :vertical, columns = nothing, fill_values = missing)
    step > 0 || throw(ArgumentError("step must be positive, got $step"))
    how in (:vertical, :horizontal) ||
        throw(ArgumentError("unknown how $(repr(how)), expected one of (:vertical, :horizontal)"))
    columns === nothing || (df = select(df, columns))
    height, width = size(df)
    height == 0 && throw(ArgumentError("cannot unstack a DataFrame without rows"))
    n_rows, n_cols = how === :vertical ? (step, cld(height, step)) : (cld(height, step), step)
    column_names = names(df)
    n_fill = n_cols * n_rows - height
    if n_fill > 0
        fills = fill_values isa AbstractVector ? fill_values : fill(fill_values, width)
        length(fills) == width ||
            throw(ArgumentError("expected a fill value for each of the $width columns, got $(length(fills))"))
        df = select(df, Expr[extend_constant(_exact_col(name), value, n_fill) for (name, value) in zip(column_names, fills)])
    end
    if how === :horizontal
        order = _unused_name(column_names)
        df = drop(sort(with_columns(df, alias(int_range(0, n_cols * n_rows) % n_cols, order)), _exact_col(order)), order)
    end
    slices = Expr[
        alias(slice(_exact_col(name), i * n_rows, n_rows), string(name, '_', lpad(i, ndigits(n_cols), '0')))
            for name in column_names for i in 0:(n_cols - 1)
    ]
    return select(df, slices)
end

export unstack
