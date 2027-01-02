"""
    explode(lf::LazyFrame, columns...; empty_as_null::Bool=false, keep_nulls::Bool=true)::LazyFrame
    explode(df::DataFrame, columns...; empty_as_null::Bool=false, keep_nulls::Bool=true)::DataFrame

Explode `df` to long format by exploding list-typed `columns` (names, selectors, or vectors of these), turning
each list element into its own row (other columns are repeated to match). `empty_as_null`: an empty list
produces one `null` row when `true`, rather than disappearing (default). `keep_nulls`: a `null` list entry
produces one `null` row when `true` (default), rather than disappearing.

Note: before Polars.jl 0.19, `empty_as_null` was `true` by default, as in Python before 2.0.
"""
explode(df::DataFrame, columns...; kwargs...) = explode(lazy(df), columns...; kwargs...) |> _collect_eager
function explode(lf::LazyFrame, columns...; empty_as_null::Bool = false, keep_nulls::Bool = true)
    names = _selected_names(lf, columns)
    return LazyFrame(polars_lazy_frame_explode(lf, _names(names)..., empty_as_null, keep_nulls))
end

"""
    unpivot(lf::LazyFrame, on=nothing; index=nothing, variable_name=nothing, value_name=nothing)::LazyFrame
    unpivot(df::DataFrame, on=nothing; index=nothing, variable_name=nothing, value_name=nothing)::DataFrame

Unpivot `df` from wide to long format: the `on` columns are melted, the `index` columns are repeated, and the
melted columns become two new columns: `variable_name` (default `"variable"`) with the name of the original
column, and `value_name` (default `"value"`) with its value. All other columns are left out.

- `on`: a name, a selector or a vector of these. All columns that aren't in `index` if it is `nothing`.
- `index`: the same. No columns if it is `nothing`.

```julia
unpivot(df, ["x", "y"]; index = "id")
unpivot(df; index = "id")
```

Note: before Polars.jl 0.13, the columns of `index` came first, and `on` was a keyword.
"""
function unpivot(
        df::Union{DataFrame, LazyFrame}, columns = nothing; on = columns, index = nothing,
        variable_name::Union{Nothing, AbstractString} = nothing, value_name::Union{Nothing, AbstractString} = nothing
    )
    columns === nothing || on === columns ||
        throw(ArgumentError("unpivot takes the columns to melt first, and the others by keyword: `unpivot(df, on; index)`"))
    # As in Python, a `DataFrame` has the rows of a column twice if its name is there twice, and a `LazyFrame` once.
    df isa DataFrame && on isa AbstractVector{<:ColId} && !allunique(on) &&
        return concat([unpivot(df, [name]; index, variable_name, value_name) for name in on]; how = :vertical_relaxed)
    lf = lazy(df)
    index = index === nothing ? String[] : _selected_names(lf, index)
    if on !== nothing
        on = _selected_names(lf, on)
        # Without columns to melt, polars would take all others.
        isempty(on) && return _collect_as(df, _unpivot_nothing(lf, index, variable_name, value_name))
    end
    out = polars_lazy_frame_unpivot(
        lf, _names(index)..., _names(something(on, String[]))..., _str(variable_name)..., _str(value_name)...
    )
    return _collect_as(df, LazyFrame(out))
end
_collect_as(::DataFrame, lf::LazyFrame) = _collect_eager(lf)
_collect_as(::LazyFrame, lf::LazyFrame) = lf

"""What `unpivot` gives for no columns: no rows."""
_unpivot_nothing(lf, index, variable_name, value_name) = select(
    head(lf, 0), map(_exact_col, index), alias(lit(String[]), something(variable_name, "variable")),
    alias(lit(Missing[]), something(value_name, "value"))
)

"""
    unnest(lf::LazyFrame, columns...; separator::Union{Nothing,AbstractString}=nothing)::LazyFrame
    unnest(df::DataFrame, columns...; separator::Union{Nothing,AbstractString}=nothing)::DataFrame

Unnest the given struct-typed `columns` (names, selectors, or vectors of these; all structs if none is given):
the fields of the struct type are inserted as columns, in field order, in place of the original column.
Unnesting a column name that doesn't exist in the frame, or that isn't struct-typed, errors rather than
silently no-op-ing. If `separator` is given, each new field is named `"<column><separator><field>"`; without it
(the default), the bare field name is used as-is, so two unnested fields sharing a name -- or a field name
colliding with an existing column -- errors rather than silently overwriting.
"""
unnest(df::DataFrame, columns...; separator::Union{Nothing, AbstractString} = nothing) =
    unnest(lazy(df), columns...; separator) |> _collect_eager
unnest(lf::LazyFrame; separator::Union{Nothing, AbstractString} = nothing) = unnest(lf, Selectors.struct_(); separator)
unnest(lf::LazyFrame, columns...; separator::Union{Nothing, AbstractString} = nothing) =
    LazyFrame(polars_lazy_frame_unnest(lf, _names(_selected_names(lf, columns))..., _str(separator)...))

"""
    pivot(df::DataFrame, on, index=nothing, values=nothing; on_columns=nothing, agg=nothing,
          maintain_order::Bool=true, sort_columns::Bool=false, separator::AbstractString="_",
          column_naming::Symbol=:auto)::DataFrame
    pivot(lf::LazyFrame, on, index=nothing, values=nothing; on_columns, maintain_order::Bool=false, ...)::LazyFrame

Create a spreadsheet-style pivot table as a DataFrame: one new column for each distinct value of `on`, and one row
for each group of `index`.

- `on`, `index`, `values`: names, selectors, or vectors of these, which can be keywords as well. Without one of
  `index` and `values`, it is all other columns, and one of them is needed.
- `on_columns`: the values of `on` to make columns for, in that order: a vector, a `Series` or a `DataFrame`.
  The ones that `df` has if it is `nothing`, in the order in which they come. A `LazyFrame` needs them, since the
  columns of a query are known before it runs.
- `agg`: how to aggregate the values of each group: one of `:min`, `:max`, `:first`, `:last`, `:sum`, `:mean`,
  `:median`, `:len` and `:item`, or an expression of [`element`](@ref), which stands for the values, such as
  `(element() |> sum) / 2`. Without it, several values for the same `index` and `on` are an error.
- `maintain_order`: keep the order in which the values of `index` come.
- `sort_columns`: sort the new columns by name, without `on_columns`.
- `separator`, `column_naming`: the columns have the name of the value of `on`. With several `values`, or
  `column_naming = :combine`, it is the name of the column of `values`, `separator`, and that value.

```julia
pivot(df, "product"; index = "store", values = "sales", agg = :sum)
```
"""
function pivot(
        df::DataFrame, on, index = nothing, values = nothing; on_columns = nothing, sort_columns::Bool = false,
        maintain_order::Bool = true, options...
    )
    on = _selected_names(df, on)
    if on_columns === nothing
        # The order of these is that of the columns, so it can't vary from run to run, whatever `maintain_order` is.
        on_columns = unique(select(df, map(_exact_col, on)); maintain_order = true)
        sort_columns && (on_columns = sort(on_columns, map(_exact_col, on)))
    end
    return _collect_eager(pivot(lazy(df), on, index, values; on_columns, maintain_order, options...))
end
function pivot(
        lf::LazyFrame, on, positional_index = nothing, positional_values = nothing; on_columns,
        index = positional_index, values = positional_values, agg::Union{Nothing, Symbol, AbstractString, Expr} = nothing,
        maintain_order::Bool = false, separator::AbstractString = "_", column_naming::OptionName = :auto
    )
    index === nothing && values === nothing &&
        throw(ArgumentError("pivot needs `index` or `values`, as in `pivot(df, on; index = \"id\", values = \"x\")`"))
    on = _selected_names(lf, on)
    index === nothing || (index = _selected_names(lf, index))
    values === nothing || (values = _selected_names(lf, values))
    if index === nothing || values === nothing
        others = setdiff(_column_names(lf), on, something(index, values))
        index, values = something(index, others), something(values, others)
    end
    on_columns = on_columns isa DataFrame ? on_columns :
        on_columns isa Series ? DataFrame(on_columns) : DataFrame((; on = collect(on_columns)))
    out = polars_lazy_frame_pivot(
        lf, _names(on)..., on_columns, _names(index)..., _names(values)..., _pivot_agg(agg), maintain_order,
        _str(separator)..., column_naming
    )
    return LazyFrame(out)
end

pivot(df::Union{DataFrame, LazyFrame}; on, options...) = pivot(df, on; options...)

_pivot_agg(agg::Expr) = agg
_pivot_agg(::Nothing) = item(element(); allow_empty = true)
function _pivot_agg(name::Union{Symbol, AbstractString})
    functions = (; min, max, first, last, sum, mean, median, len, item)
    haskey(functions, Symbol(name)) ||
        throw(ArgumentError("pivot: unknown `agg = $(repr(name))`, expected an expression or one of $(keys(functions))"))
    return functions[Symbol(name)](element())
end

"""
    upsample(df::DataFrame, time_column::String; by=String[], every,
             stable::Bool=true)::DataFrame

Upsamples `df` to a regular `every`-spaced grid along `time_column` (a duration string like
`"1h"`, or a `Dates.Period` like `Hour(1)`; `time_column` must already be sorted within each `by` group). Newly-inserted rows
have `missing` in every column except `time_column`/`by`. If `by` is given, upsampling happens
independently per group. If `stable` is `true` (default), the original row order is maintained
when `by` is given (at some extra cost); if `false`, order is not guaranteed.
"""
function upsample(
        df::DataFrame, time_column::ColId; by::Union{ColId, AbstractVector{<:ColId}} = String[],
        group_by::Union{ColId, AbstractVector{<:ColId}} = by, every::DurationLike, stable::Bool = true, maintain_order::Bool = stable
    )
    out = polars_dataframe_upsample(df, _names(_name_vector(group_by))..., _str(String(time_column))..., _str(_duration_string(every))..., maintain_order)
    return DataFrame(out)
end

"""
    transpose(df::DataFrame; include_header::Bool=false, header_name::AbstractString="column",
              column_names=nothing)::DataFrame

Transposes `df`: each of its rows becomes a new column (named `"column_0"`, `"column_1"`, ... by
default), casting across `df`'s original column dtypes to a common supertype first. `df` must have
at least one row and one column — an empty `df` errors rather than silently producing an empty
result.

- `include_header`: whether the first column of the result has the names of the columns of `df`, under the name
  `header_name`.
- `column_names`: the names of the new columns: a vector with one for each row of `df`, or another iterator with at least
  as many, or the name of a column of `df` that has them, which isn't transposed then.

Note: `include_header` and `header_name` can also be given as one, `keep_names_as = "column"`, and `column_names` is also
called `new_col_names`. There is no method for a `LazyFrame`, since transposing needs the whole frame.

```julia
transpose(DataFrame((; id = ["a", "b"], x = [1, 2], y = [3, 4])); include_header = true, column_names = "id")
```
"""
function Base.transpose(
        df::DataFrame; include_header::Bool = false, header_name::AbstractString = "column",
        keep_names_as::Union{Nothing, AbstractString} = include_header ? header_name : nothing,
        new_col_names = nothing, column_names = new_col_names
    )
    if column_names isa ColId
        names = collect(df[column_names])
        names isa Vector{String} || throw(ArgumentError("transpose: the column $(repr(column_names)) has to have a text for the name of each new column"))
        df = drop(df, _exact_col(column_names))
    elseif column_names === nothing || column_names isa AbstractVector
        names = something(column_names, String[])
    else
        names = collect(Iterators.take(column_names, size(df, 1)))
    end
    return DataFrame(polars_dataframe_transpose(df, _str(keep_names_as)..., _names(names)...))
end

"""
    to_dummies(df::DataFrame, columns=nothing; separator::AbstractString="_", drop_first::Bool=false,
               drop_nulls::Bool=false)::DataFrame

Create dummy variables: each of `columns` is replaced by one column of 0 and 1 for each of its values,
called `"<column><separator><value>"`, which has a 1 in the rows with that value.

- `columns`: a name, a selector, or a vector of these. All columns if it is `nothing`.
- `separator`: what goes between the name of the column and the value.
- `drop_first`: leave out the column of the first value of each, so that the others are independent.
- `drop_nulls`: make no column for `null`, which is otherwise called `"<column><separator>null"`.

```julia
to_dummies(DataFrame((; foo = [1, 2], bar = ["a", "b"])), "bar")
```
"""
function to_dummies(
        df::DataFrame, columns = nothing;
        separator::AbstractString = "_", drop_first::Bool = false, drop_nulls::Bool = false
    )
    size(df, 2) == 0 && columns === nothing && return df
    selected = columns === nothing ? String[] : _selected_names(df, columns)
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
function unstack(df::DataFrame; step::Integer, how::OptionName = :vertical, columns = nothing, fill_values = missing)
    step > 0 || throw(ArgumentError("step must be positive, got $step"))
    how = Symbol(how)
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
        df = drop(sort(with_columns(df, alias(int_range(0, n_cols * n_rows) % n_cols, order)), _exact_col(order); stable = true), order)
    end
    slices = Expr[
        alias(slice(_exact_col(name), i * n_rows, n_rows), string(name, '_', lpad(i, ndigits(n_cols), '0')))
            for name in column_names for i in 0:(n_cols - 1)
    ]
    return select(df, slices)
end

export unstack
