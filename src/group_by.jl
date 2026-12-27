"""
    LazyGroupBy()

A groupby over a [`LazyFrame`] whose values can be aggregated using the
[`agg`](@ref) function.
"""
mutable struct LazyGroupBy
    ptr::Ptr{polars_lazy_group_by_t}

    LazyGroupBy(ptr) =
        _own_handle!(polars_lazy_group_by_destroy, new(ptr))
end

Base.unsafe_convert(::Type{Ptr{polars_lazy_group_by_t}}, gb::LazyGroupBy) = _handle_ptr(gb)
Base.deepcopy_internal(gb::LazyGroupBy, ::IdDict) = gb # see handles.jl

"""
    Base.show(io::IO, gb::LazyGroupBy)

Prints a short placeholder; a group-by has no resolved schema of its own to show until
[`agg`](@ref) is called.
"""
Base.show(io::IO, ::LazyGroupBy) = print(io, "LazyGroupBy(...) (call agg(...) to materialize)")

"""
    GroupBy

Returned by [`group_by`](@ref), [`group_by_dynamic`](@ref) and [`rolling`](@ref) of a
[`DataFrame`](@ref), whose groups can be aggregated using the [`agg`](@ref) function, or looped over:

```julia
for (key, group) in group_by(df, "store"; maintain_order = true)
    println(key.store, ": ", size(group, 1), " rows")
end
```

`key` is a `NamedTuple` of the values that the group has in common, and `group` a `DataFrame` of its
rows, with all columns.
"""
struct GroupBy{F}
    df::DataFrame
    by::Vector{Expr}
    # Makes the `LazyGroupBy` of a `LazyFrame` and of what to group it by. For windows, the first of
    # `by` is the index column.
    group::F
end

Base.show(io::IO, ::GroupBy) = print(io, "GroupBy(...) (call agg(...), or loop over its groups)")

Base.IteratorSize(::Type{<:GroupBy}) = Base.SizeUnknown()
Base.eltype(::Type{<:GroupBy}) = Pair{<:NamedTuple, DataFrame}

function Base.iterate(gb::GroupBy)
    # The number of each row is a column next to the keys, not one of the frame, where a key like
    # `Selectors.integer()` would pick it up. The schema has the names without computing the keys.
    key_names = String[String(name) for name in collect_schema(select(lazy(gb.df), gb.by...)).names]
    row = _unused_name(key_names)
    numbered = select(lazy(gb.df), gb.by..., alias(int_range(0, len()), row))
    by = Expr[_plain_col(name) for name in key_names]
    groups = collect(agg(gb.group(numbered, by), _exact_col(row)))
    key_names = filter(!=(row), names(groups)) # also the boundaries of windows, if included
    keys = NamedTuple{Tuple(Symbol.(key_names))}(Tuple(collect(groups[name]) for name in key_names))
    rows = select(groups, _exact_col(row))
    sizes = collect(select(rows, Lists.lengths(_exact_col(row)))[1])
    return iterate(gb, (; keys, rows, sizes, i = 1, block = DataFrame[], block_end = 0))
end
function Base.iterate(gb::GroupBy, state)
    (; keys, rows, sizes, i, block, block_end) = state
    i > length(sizes) && return nothing
    if i > block_end
        block_end = _block_end(sizes, i, max(size(gb.df, 1), 100_000))
        block = Iterators.Stateful(_split(gb.df, slice(rows, i - 1, block_end - i + 1)))
    end
    # A window can be empty, and then has no frame in the block.
    group = sizes[i] == 0 ? head(gb.df, 0) : popfirst!(block)
    return map(column -> column[i], keys) => group, (; keys, rows, sizes, i = i + 1, block, block_end)
end

"""The last group to make in one go with group `i`. Windows can overlap, so that all of them together may
have many more rows than the frame, too many to hold."""
function _block_end(sizes, i, max_rows)
    n = Int(sizes[i])
    while i < length(sizes) && n + sizes[i + 1] <= max_rows
        i += 1
        n += sizes[i]
    end
    return i
end

"""The rows of `df` that each list in the only column of `rows` has the numbers of, without the empty ones."""
function _split(df::DataFrame, rows::DataFrame)
    group = _unused_name(names(df))
    row = _unused_name([names(df); group])
    indices = explode(with_row_index(rename(rows, names(rows), [row]), group), row; empty_as_null = false)
    all_rows = select(df, gather(col("*"), lit(indices[row])))
    return partition_by(hstack(all_rows, [indices[group]]), group; include_key = false)
end

"""`col(name)`, which the index column of windows has to be, unless that would mean something else."""
_plain_col(name) = name == "*" || startswith(name, '^') ? _exact_col(name) : col(name)

_unused_name(names) = Iterators.first(name for name in ("row$i" for i in 0:length(names)) if name ∉ names)

"""
    group_by(df::LazyFrame, exprs...; maintain_order::Bool=false)::LazyGroupBy
    group_by(df::DataFrame, exprs...; maintain_order::Bool=false)::GroupBy

Performs a "group-by" on a frame, producing a [`LazyGroupBy`](@ref) or a [`GroupBy`](@ref), which can
subsequently be aggregated with [`agg`](@ref). Takes a list of expressions to group on.

`maintain_order`: preserve each group's row order, and the order groups first appear in, through
`agg`'s output (default `false`, which allows more optimizations).
"""
group_by(df::DataFrame, exprs...; maintain_order::Bool = false) =
    GroupBy(df, _expr_vector(exprs), (lf, by) -> groupby(lf, by; maintain_order))
group_by(df::LazyFrame, exprs...; maintain_order::Bool = false) =
    groupby(df, collect(exprs)::Vector; maintain_order)
function groupby(df::LazyFrame, exprs::Vector; maintain_order::Bool = false)
    exprs = _expr_vector(exprs)
    GC.@preserve exprs begin
        exprs_ptrs = Ptr{polars_expr_t}[_handle_ptr(expr) for expr in exprs]
        out = polars_lazy_frame_group_by(df, exprs_ptrs, length(exprs_ptrs), maintain_order)
    end
    return LazyGroupBy(out)
end

"""
    agg(gb::LazyGroupBy, exprs...)::LazyFrame
    agg(gb::GroupBy, exprs...)::DataFrame

Group by and aggregate. Select a column with [`col`](@ref) and choose an aggregation. To
aggregate all columns use `col("*")`.
"""
agg(gb::GroupBy, exprs...) = collect(agg(gb.group(lazy(gb.df), gb.by), exprs...))
agg(gb::LazyGroupBy, exprs...) = agg(gb, collect(exprs)::Vector)
function agg(gb::LazyGroupBy, exprs::Vector)
    exprs = _expr_vector(exprs)
    GC.@preserve exprs begin
        exprs_ptrs = Ptr{polars_expr_t}[_handle_ptr(expr) for expr in exprs]
        out = polars_lazy_group_by_agg(gb, exprs_ptrs, length(exprs_ptrs))
    end
    return LazyFrame(out)
end

"""
    group_by_dynamic(df::LazyFrame, index_column, group_by::Vector=[];
                     every, period=nothing, offset="0ns",
                     closed::Symbol=:left, label::Symbol=:left,
                     include_boundaries::Bool=false, start_by::Symbol=:window_bound)::LazyGroupBy
    group_by_dynamic(df::DataFrame, index_column, group_by::Vector=[]; every, ...)::GroupBy

Group based on a time value (or index value). Time windows are calculated and rows are assigned to
windows; unlike an ordinary group-by, a row can be a member of multiple groups. Returns a
[`LazyGroupBy`](@ref) or [`GroupBy`](@ref) object for aggregation with [`agg`](@ref).

- `index_column`: time-indexed column (as `String` or `Expr`), e.g. `"timestamp"`
- `group_by`: optional extra grouping keys (as `String`s or `Expr`s), e.g. `["store"]`
- `every`: time window size (string, e.g. `"1d"`, `"2h"`)
- `period`: repeat interval (defaults to `every`); string like `"1d"`
- `offset`: time offset for window boundaries; string like `"0ns"` or `"1h"`
- `closed`: window closure `:left` (default), `:right`, `:both`, or `:none`
- `label`: which timestamp to label the window `:left` (default), `:right`, or `:data_point`
- `include_boundaries`: whether to label boundaries (default `false`)
- `start_by`: where to start the first window `:window_bound` (default), `:data_point`, or day-of-week `:monday`...`:sunday`
"""
group_by_dynamic(df::DataFrame, index_column, group_by::Vector = []; options...) =
    GroupBy(df, [_as_expr(index_column); _expr_vector(group_by)], (lf, by) -> group_by_dynamic(lf, by[1], by[2:end]; options...))
function group_by_dynamic(
        df::LazyFrame,
        index_column,
        group_by::Vector = [];
        every,
        period = nothing,
        offset = "0ns",
        closed::Symbol = :left,
        label::Symbol = :left,
        include_boundaries::Bool = false,
        start_by::Symbol = :window_bound,
    )
    index_expr = _as_expr(index_column)
    group_by = _expr_vector(group_by)
    period = something(period, every)

    label_cenum = label === :left ? API.PolarsLabelLeft :
        label === :right ? API.PolarsLabelRight :
        label === :data_point ? API.PolarsLabelDataPoint :
        error("invalid label $label, expected :left, :right, or :data_point")

    closed_cenum = _closed_window_enum(closed)

    start_by_cenum = start_by === :window_bound ? API.PolarsStartByWindowBound :
        start_by === :data_point ? API.PolarsStartByDataPoint :
        start_by === :monday ? API.PolarsStartByMonday :
        start_by === :tuesday ? API.PolarsStartByTuesday :
        start_by === :wednesday ? API.PolarsStartByWednesday :
        start_by === :thursday ? API.PolarsStartByThursday :
        start_by === :friday ? API.PolarsStartByFriday :
        start_by === :saturday ? API.PolarsStartBySaturday :
        start_by === :sunday ? API.PolarsStartBySunday :
        error("invalid start_by $start_by")

    # `every`/`period`/`offset` are passed as raw (pointer, len) pairs below (not through a
    # `String`-accepting ccall wrapper that would `cconvert` them itself), so they must be listed
    # here too -- otherwise nothing roots them past their last "normal" use and the GC is free to
    # collect them before the ccall actually runs.
    GC.@preserve index_expr group_by every period offset begin
        group_by_ptrs = Ptr{polars_expr_t}[_handle_ptr(expr) for expr in group_by]
        out = Ref{Ptr{polars_lazy_group_by_t}}()
        err = polars_lazy_frame_group_by_dynamic(
            df,
            index_expr,
            group_by_ptrs,
            length(group_by_ptrs),
            pointer(every),
            ncodeunits(every),
            pointer(period),
            ncodeunits(period),
            pointer(offset),
            ncodeunits(offset),
            label_cenum,
            include_boundaries,
            closed_cenum,
            start_by_cenum,
            out,
        )
        polars_error(err)
    end
    return LazyGroupBy(out[])
end

"""
    rolling(df::LazyFrame, index_column, group_by::Vector=[];
            period, offset=nothing, closed::Symbol=:right)::LazyGroupBy
    rolling(df::DataFrame, index_column, group_by::Vector=[]; period, ...)::GroupBy

Create rolling groups based on a time column (also works for integer index columns). Unlike
[`group_by_dynamic`](@ref), the windows are determined by the individual values and are not of
constant intervals; for constant intervals use `group_by_dynamic`. Returns a [`LazyGroupBy`](@ref) or
[`GroupBy`](@ref) object for aggregation with [`agg`](@ref).

- `index_column`: time-indexed column (as `String` or `Expr`), e.g. `"timestamp"`
- `group_by`: optional extra grouping keys (as `String`s or `Expr`s), e.g. `["store"]`
- `period`: rolling window size (string, e.g. `"7d"`, `"1h"`)
- `offset`: where each window starts, relative to the row's own value; string like `"0ns"` or
  `"-1d"`. The default is minus `period`: the window ends at the row, i.e. it is `(t - period, t]` for
  a row at `t`. With `"0ns"` it is `(t, t + period]` instead, which leaves the row itself out.
- `closed`: window closure `:left`, `:right` (default), `:both`, or `:none`
"""
rolling(df::DataFrame, index_column, group_by::Vector = []; options...) =
    GroupBy(df, [_as_expr(index_column); _expr_vector(group_by)], (lf, by) -> rolling(lf, by[1], by[2:end]; options...))
function rolling(
        df::LazyFrame,
        index_column,
        group_by::Vector = [];
        period,
        offset = nothing,
        closed::Symbol = :right,
    )
    index_expr = _as_expr(index_column)
    group_by = _expr_vector(group_by)
    offset = something(offset, startswith(period, '-') ? String(chopprefix(period, "-")) : "-$period")

    closed_cenum = _closed_window_enum(closed)

    # See the matching comment in `group_by_dynamic` above: `period`/`offset` are passed as raw
    # (pointer, len) pairs, so they must be preserved through the ccall explicitly.
    GC.@preserve index_expr group_by period offset begin
        group_by_ptrs = Ptr{polars_expr_t}[_handle_ptr(expr) for expr in group_by]
        out = Ref{Ptr{polars_lazy_group_by_t}}()
        err = polars_lazy_frame_rolling(
            df,
            index_expr,
            group_by_ptrs,
            length(group_by_ptrs),
            pointer(period),
            ncodeunits(period),
            pointer(offset),
            ncodeunits(offset),
            closed_cenum,
            out,
        )
        polars_error(err)
    end
    return LazyGroupBy(out[])
end

"""
    partition_by(df::DataFrame, columns...; include_key::Bool=true, maintain_order::Bool=true)::Vector{DataFrame}

Split into multiple DataFrames partitioned by groups: one for each distinct combination of values in
`columns`, which are column names.

- `include_key`: whether the results have the `columns` themselves too.
- `maintain_order`: return the groups in the order they first appear in. Otherwise the order can be
  different every time.

To get the values of `columns` along with each part, loop over a [`group_by`](@ref) instead.
"""
partition_by(df::DataFrame, column::ColId, columns::ColId...; options...) =
    partition_by(df, ColId[column, columns...]; options...)
function partition_by(
        df::DataFrame, columns::AbstractVector{<:ColId}; include_key::Bool = true, maintain_order::Bool = true
    )
    isempty(columns) && throw(ArgumentError("partition_by needs at least one column"))
    owned_names, ptrs, lens = _name_ptrs(columns)
    out, n = Ref{Ptr{Ptr{polars_dataframe_t}}}(), Ref{Csize_t}()
    err = GC.@preserve owned_names polars_dataframe_partition_by(
        df, ptrs, lens, length(ptrs), maintain_order, include_key, out, n
    )
    polars_error(err)
    return try
        DataFrame[DataFrame(unsafe_load(out[], i)) for i in 1:n[]]
    finally
        polars_dataframe_array_free(out[], n[])
    end
end
