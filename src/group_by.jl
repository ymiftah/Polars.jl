"""
    LazyGroupBy()

A groupby over a [`LazyFrame`] whose values can be aggregated using the
[`agg`](@ref) function.
"""
mutable struct LazyGroupBy
    ptr::Ptr{polars_lazy_group_by_t}
    const of_windows::Bool

    LazyGroupBy(ptr; of_windows = false) =
        _own_handle!(polars_lazy_group_by_destroy, new(ptr, of_windows))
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
    # The conditions on the groups.
    having::Vector{Expr}
end
GroupBy(df, by, group) = GroupBy(df, by, group, Expr[])

_lazy(gb::GroupBy) = having(gb.group(lazy(gb.df), gb.by)::LazyGroupBy, gb.having)

Base.show(io::IO, ::GroupBy) = print(io, "GroupBy(...) (call agg(...), or loop over its groups)")

Base.IteratorSize(::Type{<:GroupBy}) = Base.SizeUnknown()
Base.eltype(::Type{<:GroupBy}) = Pair{<:NamedTuple, DataFrame}

function Base.iterate(gb::GroupBy)
    # The number of each row is a column next to the keys, not one of the frame, where a key like
    # `Selectors.integer()` would pick it up. The schema has the names without computing the keys.
    key_names = String.(_column_names(select(lazy(gb.df), gb.by...)))
    row = _unused_name(key_names)
    numbered = select(lazy(gb.df), gb.by..., alias(int_range(0, len()), row))
    by = Expr[_plain_col(name) for name in key_names]
    all_groups = _collect_eager(agg(gb.group(numbered, by)::LazyGroupBy, _exact_col(row)))
    key_names = filter(!=(row), names(all_groups)) # also the boundaries of windows, if included
    # The conditions need the other columns, which `numbered` doesn't have.
    groups = isempty(gb.having) ? all_groups :
        semijoin(all_groups, agg(gb), key_names; nulls_equal = true, maintain_order = :left)
    keys = NamedTuple{Tuple(Symbol.(key_names))}(Tuple(collect(groups[name]) for name in key_names))
    rows = select(groups, _exact_col(row))
    sizes = collect(_select_column(rows, Lists.lengths(_exact_col(row))))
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
_plain_col(name::AbstractString) = name == "*" || startswith(name, '^') ? _exact_col(name) : col(name)

_unused_name(names) = Iterators.first(name for name in ("row$i" for i in 0:length(names)) if name ∉ names)

"""
    group_by(df::LazyFrame, exprs...; maintain_order::Bool=false, named_exprs...)::LazyGroupBy
    group_by(df::DataFrame, exprs...; maintain_order::Bool=false, named_exprs...)::GroupBy

Performs a "group-by" on a frame, producing a [`LazyGroupBy`](@ref) or a [`GroupBy`](@ref), which can
subsequently be aggregated with [`agg`](@ref). Takes a list of expressions to group on.

`maintain_order`: preserve each group's row order, and the order groups first appear in, through
`agg`'s output (default `false`, which allows more optimizations).

A keyword gives its name to an expression, as in [`select`](@ref): `group_by(df; year = col("date") |> Dt.year)`.
"""
group_by(df::DataFrame, exprs...; maintain_order::Bool = false, named_exprs...) =
    GroupBy(df, _expr_vector((exprs..., _named_exprs(named_exprs))), (lf, by) -> _group_by(lf, by, maintain_order))
group_by(df::LazyFrame, exprs...; maintain_order::Bool = false, named_exprs...) =
    _group_by(df, (exprs..., _named_exprs(named_exprs)), maintain_order)
function _group_by(df::LazyFrame, exprs, maintain_order)
    exprs = _expr_vector(exprs)
    return LazyGroupBy(polars_lazy_frame_group_by(df, exprs, length(exprs), maintain_order))
end

"""
    having(gb::LazyGroupBy, exprs...)::LazyGroupBy
    having(gb::GroupBy, exprs...)::GroupBy

Filter groups with a list of predicates after aggregation: only the groups where all of `exprs` are `true` are
kept. Each of them has one value for each group. Using this is equivalent to adding the predicates to the
aggregation and filtering afterwards.

```julia
@chain df begin
    group_by("store")
    having((col("sales") |> sum) > 1000)
    agg(col("sales") |> mean)
end
```
"""
having(gb::LazyGroupBy, exprs...) = foldl(_having, _expr_vector(exprs); init = gb)
having(gb::GroupBy, exprs...) = GroupBy(gb.df, gb.by, gb.group, [gb.having; _expr_vector(exprs)])

_having(gb::LazyGroupBy, predicate::Expr) =
    LazyGroupBy(polars_lazy_group_by_having(gb, predicate); gb.of_windows)

export having

"""
    agg(gb::LazyGroupBy, exprs...; named_exprs...)::LazyFrame
    agg(gb::GroupBy, exprs...; named_exprs...)::DataFrame

Group by and aggregate. Select a column with [`col`](@ref) and choose an aggregation. To
aggregate all columns use `col("*")`.

A keyword gives its name to an aggregation: `agg(group_by(df, "g"); total = col("x") |> sum)` is the
same as `agg(group_by(df, "g"), col("x") |> sum |> alias("total"))`. As a keyword, a string or a
`Symbol` is the name of a column, and any other value is a literal.
"""
agg(gb::GroupBy, exprs...; named_exprs...) =
    agg(_lazy(gb), exprs...; named_exprs...) |> _collect_eager(gb.df)
agg(gb::LazyGroupBy, exprs...; named_exprs...) = _agg(gb, Any[exprs..., _named_exprs(named_exprs)])
function _agg(gb::LazyGroupBy, exprs::Vector)
    exprs = _expr_vector(exprs, _verb_operand)
    return LazyFrame(polars_lazy_group_by_agg(gb, exprs, length(exprs)))
end

const _AnyGroupBy = Union{GroupBy, LazyGroupBy}

for (f, name, what) in (
        (:(Base.sum), "sum", "the sum of the values"),
        (:(Statistics.mean), "mean", "the mean of the values"),
        (:(Statistics.median), "median", "the median of the values"),
        (:(Base.min), "min", "the minimal value"),
        (:(Base.max), "max", "the maximal value"),
        (:n_unique, "n_unique", "the number of unique values"),
    )
    doc = """
        $name(gb::LazyGroupBy)::LazyFrame
        $name(gb::GroupBy)::DataFrame

    Aggregate the groups into Series: every column that isn't a key of the groups becomes $what of
    each group. The same as `agg(gb, col("*") |> $name)`.
    """
    @eval @doc $doc $f(gb::_AnyGroupBy) = agg(gb, $f(col("*")))
end

# Not for a `GroupBy`, which one can loop over: its `first` is the first group.
for (f, name) in ((:(Base.first), "first"), (:(Base.last), "last"))
    doc = """
        $name(gb::LazyGroupBy)::LazyFrame

    Aggregate the groups into Series: every column that isn't a key of the groups becomes the $name value
    of each group. The same as `agg(gb, col("*") |> $name)`.

    Note: only for lazy groups. The groups of a `DataFrame` are a collection that one can loop over, so
    `first` of them is the first group, as for every collection: write `agg(gb, col("*") |> $name)`.
    """
    @eval @doc $doc $f(gb::LazyGroupBy) = agg(gb, $f(col("*")))
end

"""
    quantile(gb::LazyGroupBy, q; method::Symbol=:nearest)::LazyFrame
    quantile(gb::GroupBy, q; method::Symbol=:nearest)::DataFrame

Aggregate the groups into Series: every column that isn't a key of the groups becomes its `q`-th quantile
in each group. `q` and `method` are those of [`quantile`](@ref) of an expression.

Note: `method` is what Python calls `interpolation`.
"""
Statistics.quantile(gb::_AnyGroupBy, q; method::OptionName = :nearest) = agg(gb, quantile(col("*"), q; method))

"""
    all(gb::LazyGroupBy)::LazyFrame
    all(gb::GroupBy)::DataFrame

Aggregate the groups into Series: every column that isn't a key of the groups becomes a list of its
values in each group. The same as `agg(gb, col("*"))`.
"""
Base.all(gb::_AnyGroupBy) = agg(gb, col("*"))

"""
    len(gb::LazyGroupBy; name::AbstractString="len")::LazyFrame
    len(gb::GroupBy; name::AbstractString="len")::DataFrame

Return the number of rows in each group, in a column called `name`. Rows with `null` values count too.
"""
len(gb::_AnyGroupBy; name::AbstractString = "len") = agg(gb, alias(len(), name))

"""
    count(gb::LazyGroupBy)::LazyFrame
    count(gb::GroupBy)::DataFrame

Return the number of rows in each group, in a column called `count`. Rows with `null` values count too.

Note: this is [`len`](@ref) under another name, as in Python, and so differs from `count` of a frame or
an expression, which leave `null` values out. For those, use `agg(gb, col("*") |> count)`.
"""
Base.count(gb::_AnyGroupBy) = len(gb; name = "count")

"""
    head(gb::LazyGroupBy, n::Integer=5)::LazyFrame
    head(gb::GroupBy, n::Integer=5)::DataFrame

Return first `n` rows of each group.
"""
head(gb::GroupBy, n::Integer = 5) = head(_lazy(gb), n) |> _collect_eager(gb.df)
head(gb::LazyGroupBy, n::Integer = 5) =
    LazyFrame(polars_lazy_group_by_head(_no_windows(gb, "head"), _row_count("head", gb, n)))
_no_windows(gb::LazyGroupBy, f) = gb.of_windows ?
    throw(ArgumentError("`$f` is for the groups of `group_by`. For those of windows, write `agg(windows, col(\"*\") |> $f(n))`")) : gb

"""
    tail(gb::LazyGroupBy, n::Integer=5)::LazyFrame
    tail(gb::GroupBy, n::Integer=5)::DataFrame

Return last `n` rows of each group.
"""
tail(gb::GroupBy, n::Integer = 5) = tail(_lazy(gb), n) |> _collect_eager(gb.df)
tail(gb::LazyGroupBy, n::Integer = 5) =
    LazyFrame(polars_lazy_group_by_tail(_no_windows(gb, "tail"), _row_count("tail", gb, n)))

"""
    map_groups(f, gb::GroupBy)::DataFrame
    map_groups(f, gb::LazyGroupBy; schema=nothing)::LazyFrame

Apply a function over the groups as a new DataFrame: `f` gets the rows of each group as a `DataFrame`
and returns a `DataFrame`. The results are stacked on each other, so they need the same columns.

It is not recommended that you use this, as materializing the `DataFrame` of every group is very
expensive. An expression in [`agg`](@ref), or one with [`over`](@ref), is much faster where it can do
the same.

```julia
map_groups(group_by(df, "store"; maintain_order = true)) do group
    head(sort(group, "price"; rev = true), 2)
end
```

Note: the groups come in the order of `maintain_order` of [`group_by`](@ref). A frame without rows has
no groups, which is an error, as nothing says which columns `f` would return.

For the groups of a `LazyFrame`, polars has to know the columns that `f` returns before it calls it: `schema` has their names and
types, as for [`DataFrame`](@ref). Without it, they are those of the `LazyFrame`. See also the notes of [`map_batches`](@ref).
"""
function map_groups(f, gb::GroupBy)
    results = DataFrame[]
    for (_, group) in gb
        result = f(group)
        result isa DataFrame || throw(
            ArgumentError("the function given to map_groups must return a DataFrame, got a $(typeof(result))")
        )
        push!(results, result)
    end
    isempty(results) && throw(ArgumentError("cannot map_groups on a DataFrame without rows"))
    return concat(results)
end
map_groups(gb::GroupBy, f::Base.Callable) = map_groups(f, gb) # as in `gb.map_groups(f)`
function map_groups(f, gb::LazyGroupBy; schema = nothing)
    schema = something(_schema_frame(schema, "schema"), C_NULL)
    return _give_to_rust(f, _frame_callback()) do call, release, user
        LazyFrame(polars_lazy_group_by_map_groups(gb, call, release, user, schema))
    end
end
map_groups(gb::LazyGroupBy, f::Base.Callable; options...) = map_groups(f, gb; options...)

"""
    group_by_dynamic(df::LazyFrame, index_column, group_by=[];
                     every, period=nothing, offset="0ns",
                     closed::Symbol=:left, label::Symbol=:left,
                     include_boundaries::Bool=false, start_by::Symbol=:window_bound)::LazyGroupBy
    group_by_dynamic(df::DataFrame, index_column, group_by=[]; every, ...)::GroupBy

Group based on a time value (or index value). Time windows are calculated and rows are assigned to
windows; unlike an ordinary group-by, a row can be a member of multiple groups. Returns a
[`LazyGroupBy`](@ref) or [`GroupBy`](@ref) object for aggregation with [`agg`](@ref).

- `index_column`: time-indexed column (as `String` or `Expr`), e.g. `"timestamp"`
- `group_by`: optional extra grouping keys: a column (as `String` or `Expr`) or a vector of these, e.g. `"store"`
- `every`: time window size, as a string or a `Dates.Period`, e.g. `"2h"` or `Hour(2)`
- `period`: repeat interval (defaults to `every`), given the same way
- `offset`: time offset for window boundaries, given the same way
- `closed`: window closure `:left` (default), `:right`, `:both`, or `:none`
- `label`: which timestamp to label the window `:left` (default), `:right`, or `:data_point`
- `include_boundaries`: whether to label boundaries (default `false`)
- `start_by`: where to start the first window `:window_bound` (default), `:data_point`, or day-of-week `:monday`...`:sunday`
"""
group_by_dynamic(df::DataFrame, index_column, group_by_ = []; group_by = group_by_, options...) =
    GroupBy(df, [_as_expr(index_column); _expr_vector((group_by,))], (lf, by) -> group_by_dynamic(lf, by[1], by[2:end]; options...))
function group_by_dynamic(
        df::LazyFrame,
        index_column,
        group_by_ = [];
        group_by = group_by_,
        every,
        period = nothing,
        offset = "0ns",
        closed::OptionName = :left,
        label::OptionName = :left,
        include_boundaries::Bool = false,
        start_by::OptionName = :window_bound,
    )
    index_expr = _as_expr(index_column)
    group_by = _expr_vector((group_by,))
    every, offset = _duration_string(every), _duration_string(offset)
    period = period === nothing ? every : _duration_string(period)
    out = polars_lazy_frame_group_by_dynamic(
        df, index_expr, group_by, length(group_by), _str(every)..., _str(period)..., _str(offset)...,
        label, include_boundaries, closed, start_by
    )
    return LazyGroupBy(out; of_windows = true)
end

"""
    rolling(df::LazyFrame, index_column, group_by=[];
            period, offset=nothing, closed::Symbol=:right)::LazyGroupBy
    rolling(df::DataFrame, index_column, group_by=[]; period, ...)::GroupBy

Create rolling groups based on a time column (also works for integer index columns). Unlike
[`group_by_dynamic`](@ref), the windows are determined by the individual values and are not of
constant intervals; for constant intervals use `group_by_dynamic`. Returns a [`LazyGroupBy`](@ref) or
[`GroupBy`](@ref) object for aggregation with [`agg`](@ref).

- `index_column`: time-indexed column (as `String` or `Expr`), e.g. `"timestamp"`
- `group_by`: optional extra grouping keys: a column (as `String` or `Expr`) or a vector of these, e.g. `"store"`
- `period`: rolling window size, as a string or a `Dates.Period`, e.g. `"7d"` or `Day(7)`, or `"2i"` for
  an integer index column
- `offset`: where each window starts, relative to the row's own value, e.g. `"0ns"` or
  `Day(-1)`. The default is minus `period`: the window ends at the row, i.e. it is `(t - period, t]` for
  a row at `t`. With `"0ns"` it is `(t, t + period]` instead, which leaves the row itself out.
- `closed`: window closure `:left`, `:right` (default), `:both`, or `:none`
"""
rolling(df::DataFrame, index_column, group_by_ = []; group_by = group_by_, options...) =
    GroupBy(df, [_as_expr(index_column); _expr_vector((group_by,))], (lf, by) -> rolling(lf, by[1], by[2:end]; options...))
function rolling(
        df::LazyFrame,
        index_column,
        group_by_ = [];
        group_by = group_by_,
        period,
        offset = nothing,
        closed::OptionName = :right,
    )
    index_expr = _as_expr(index_column)
    group_by = _expr_vector((group_by,))
    period = _duration_string(period)
    offset = _window_offset(offset, period)
    out = polars_lazy_frame_rolling(
        df, index_expr, group_by, length(group_by), _str(period)..., _str(offset)..., closed
    )
    return LazyGroupBy(out; of_windows = true)
end

"""
    partition_by(df::DataFrame, columns...; include_key::Bool=true, maintain_order::Bool=true, as_dict::Bool=false)::Vector{DataFrame}
    partition_by(df::DataFrame; by, kwargs...)::Vector{DataFrame}

Split into multiple DataFrames partitioned by groups: one for each distinct combination of values in
`columns`, which are names, selectors, or vectors of these.

- `include_key`: whether the results have the `columns` themselves too.
- `maintain_order`: return the groups in the order they first appear in. Otherwise the order can be
  different every time.
- `as_dict`: return a dictionary, whose keys are `Tuple`s of the values of `columns`, as in `parts[("a",)]`.

To get the values of `columns` along with each part, you can also loop over a [`group_by`](@ref).
"""
function partition_by(
        df::DataFrame, columns...; by = (), include_key::Bool = true, maintain_order::Bool = true, as_dict::Bool = false
    )
    columns = _selected_names(df, (by, columns...))
    isempty(columns) && throw(ArgumentError("partition_by needs at least one column"))
    out, n = Ref{Ptr{Ptr{polars_dataframe_t}}}(), Ref{Csize_t}()
    as_dict && !maintain_order && !include_key &&
        throw(ArgumentError("partition_by needs `maintain_order` or `include_key` for `as_dict`, to find the values of each part"))
    polars_error(polars_dataframe_partition_by(df, _names(columns)..., maintain_order, include_key, out, n))
    parts = _take_frames(out[], n[])
    as_dict || return parts
    keys = include_key ? [Tuple(part[name][1] for name in columns) for part in parts] :
        _row_tuples(unique(select(df, map(_exact_col, columns)); maintain_order = true))
    return Dict{Tuple, DataFrame}(zip(keys, parts))
end
