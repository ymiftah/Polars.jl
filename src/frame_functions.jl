# Functions of whole frames that have no expression: rows and columns as Julia values, comparing frames, chunks in memory, and
# frames that have to fit each other.

"""The values of the rows, each as a `Tuple`."""
function _row_tuples(df::DataFrame)
    columns = Any[collect(df[i]) for i in 1:size(df, 2)]
    return Tuple[Tuple(Any[column[row] for column in columns]) for row in 1:size(df, 1)]
end

"""
    to_dicts(df::DataFrame)::Vector{Dict{String, Any}}

Convert every row to a dictionary of Julia values.

Note: `Tables.rowtable(df)` gives `NamedTuple`s, which keep the order of the columns and are much faster to work with.
"""
function to_dicts(df::DataFrame)
    columns = [name => collect(df[name]) for name in _column_names(df)]
    return [Dict{String, Any}(name => column[row] for (name, column) in columns) for row in 1:size(df, 1)]
end

"""
    rows_by_key(df::DataFrame, key; named::Bool=false, include_key::Bool=false, unique::Bool=false)::Dict

Returns all data as a dictionary of Julia values keyed by some column: `key` is a name, a selector or a vector of these. The rows of
each value are a vector. With several key columns, the keys of the dictionary are `Tuple`s.

- `named`: whether the rows are dictionaries, like those of [`to_dicts`](@ref), instead of `Tuple`s.
- `include_key`: whether the rows have the key columns too.
- `unique`: indicate that the key is unique: there is one row for each value, instead of a vector of them. If there are several
  after all, it is the last one.
"""
function rows_by_key(df::DataFrame, key; named::Bool = false, include_key::Bool = false, unique::Bool = false)
    key = _selected_names(df, key)
    isempty(key) && throw(ArgumentError("rows_by_key needs at least one key column"))
    keys = length(key) == 1 ? collect(df[only(key)]) : _row_tuples(select(df, map(_exact_col, key)))
    rest = include_key ? df : drop(df, key)
    rows = named ? to_dicts(rest) : _row_tuples(rest)
    # Without other columns, there are no rows to count.
    isempty(rows) && (rows = fill(named ? Dict{String, Any}() : (), length(keys)))
    unique && return Dict(zip(keys, rows))
    result = Dict{eltype(keys), Vector{eltype(rows)}}()
    for (key, row) in zip(keys, rows)
        push!(get!(() -> eltype(rows)[], result, key), row)
    end
    return result
end

"""
    to_struct(df::DataFrame, name="")::Series

Convert a `DataFrame` to a [`Series`](@ref) of structs, called `name`.

Note: in a query, it is [`as_struct`](@ref).
"""
to_struct(df::DataFrame, name::ColId = "") = Series(polars_dataframe_to_struct(df, _str(String(name))...))

"""
    insert_column(df::DataFrame, index::Integer, column)::DataFrame

Insert a column at a certain position. `index` counts from 0, and from the end if it is negative: the column goes before the one that is
there, or to the end if `index` is the number of columns. `column` is a [`Series`](@ref), an expression of the columns of `df`, or the
name of one.

Note: `df` stays as it is. In Python, this changes it.

```julia
insert_column(df, 1, Series("b", [1, 2, 3]))
insert_column(df, 0, col("x") * 2 |> alias("y"))
```
"""
function insert_column(df::DataFrame, index::Integer, column::Union{Series, ExprLike, ColId})
    position = _position(df, index, size(df, 2))
    if column isa Series
        columns = Series[df[i] for i in 1:size(df, 2)]
        return DataFrame(insert!(columns, position, column))
    end
    columns = Expr[_exact_col(name) for name in _column_names(df)]
    return select(df, insert!(columns, position, _as_expr(column)))
end
function _position(df, index, last)
    position = (index < 0 ? size(df, 2) + index : index) + 1
    1 <= position <= last + 1 || throw(ArgumentError("column index $index is out of range (the frame has $(size(df, 2)) columns, and functions count from 0)"))
    return position
end

"""
    replace_column(df::DataFrame, index::Integer, column::Series)::DataFrame

Replace the column at a position, which counts from 0, and from the end if it is negative.

Note: `df` stays as it is. In Python, this changes it. To replace a column of the same name, use [`with_columns`](@ref).
"""
function replace_column(df::DataFrame, index::Integer, column::Series)
    columns = Series[df[i] for i in 1:size(df, 2)]
    columns[_position(df, index, size(df, 2) - 1)] = column
    return DataFrame(columns)
end

"""
    clear(df::DataFrame, n::Integer=0)::DataFrame
    clear(lf::LazyFrame, n::Integer=0)::LazyFrame
    clear(series::Series, n::Integer=0)::Series

Create an empty (`n = 0`) or `n`-row null-filled copy: the columns and their types, without the values.
"""
function clear(df::Union{DataFrame, LazyFrame}, n::Integer = 0)
    n >= 0 || throw(ArgumentError("`n` should be greater than or equal to 0, got $n"))
    empty = head(df, 0)
    return n == 0 ? empty : select(empty, Selectors.all() |> extend_constant(missing, n))
end
clear(series::Series, n::Integer = 0) = clear(DataFrame(series), n)[1]

"""
    is_empty(df::DataFrame)::Bool

Returns `true` if the `DataFrame` contains no rows.
"""
is_empty(df::DataFrame) = size(df, 1) == 0

"""
    equals(df::DataFrame, other::DataFrame; null_equal::Bool=true)::Bool
    equals(series::Series, other::Series; check_dtypes::Bool=false, check_names::Bool=false, null_equal::Bool=true)::Bool

Check whether two frames or series are equal: whether they have the same values in the same order, and for a `DataFrame` the same names.

- `null_equal`: consider null values as equal. With `false`, nothing with a null is equal to anything.
- `check_dtypes`: require data types to match.
- `check_names`: require names to match.

Note: `df == other` is the same for frames. For series, `==` is that of any vector, which gives `missing` if there are missing values.
"""
function equals(df::DataFrame, other::DataFrame; null_equal::Bool = true)
    null_equal && return df == other
    return size(df) == size(other) && _column_names(df) == _column_names(other) &&
        all(i -> equals(df[i], other[i]; null_equal), 1:size(df, 2))
end
equals(series::Series, other::Series; check_dtypes::Bool = false, check_names::Bool = false, null_equal::Bool = true) =
    polars_series_equals(series, other, check_dtypes, check_names, null_equal)

"""
    hash_rows(df::DataFrame, seed::Integer=0)::Series

Hash and combine the rows in this `DataFrame`: a [`Series`](@ref) of `UInt64`.

Note: polars doesn't guarantee that the hashes stay the same from one version to the next.
"""
# libpolars 0.18 has the first function only. Remove it once 0.19 is released.
hash_rows(df::DataFrame, seed::Integer = 0) =
    Series(seed == 0 ? polars_dataframe_hash_rows(df, 0, 0, 0, 0) : polars_dataframe_hash_rows_with_seed(df, seed))

"""
    rechunk(df::DataFrame)::DataFrame

Rechunk the data into a contiguous allocation, which will make all subsequent operations have optimal and predictable performance.
This changes how the values are kept in memory, not the values.
"""
rechunk(df::DataFrame) = DataFrame(polars_dataframe_rechunk(df))

"""
    chunk_lengths(series::Series)::Vector{Int}

Get the length of each individual chunk, which are the parts that the values are in.
"""
function chunk_lengths(series::Series)
    n = Int(polars_series_chunk_lengths(series, C_NULL, 0))
    lengths = Vector{Csize_t}(undef, n)
    polars_series_chunk_lengths(series, lengths, n)
    return Vector{Int}(lengths)
end

"""
    n_chunks(series::Series)::Int
    n_chunks(df::DataFrame; strategy::Symbol=:first)

Get the number of chunks that the values are in. For a `DataFrame`, it is that of its first column, or a vector with that of each
column if `strategy` is `:all`.
"""
n_chunks(series::Series) = Int(polars_series_chunk_lengths(series, C_NULL, 0))
function n_chunks(df::DataFrame; strategy::OptionName = :first)
    Symbol(strategy) in (:first, :all) || throw(ArgumentError("`strategy` must be :first or :all, got $(repr(strategy))"))
    Symbol(strategy) === :all && return Int[n_chunks(df[i]) for i in 1:size(df, 2)]
    return size(df, 2) == 0 ? 0 : n_chunks(df[1])
end

"""
    fold(f, df::DataFrame)::Series

Apply a horizontal reduction on a `DataFrame`: `f(f(column1, column2), column3)` and so on, where the columns are [`Series`](@ref).

```julia
fold((a, b) -> a .+ b, df)
```

Note: [`sum_horizontal`](@ref), [`max_horizontal`](@ref) and other expressions are much faster where they can do the same.
"""
function fold(f, df::DataFrame)
    size(df, 2) == 0 && throw(ArgumentError("fold needs at least one column"))
    result = foldl(f, (df[i] for i in 1:size(df, 2)))
    return result isa Series ? result : Series(first(_column_names(df)), result)
end

max_horizontal(df::DataFrame) = _select_column(df, max_horizontal(Selectors.all()) |> alias("max"))
min_horizontal(df::DataFrame) = _select_column(df, min_horizontal(Selectors.all()) |> alias("min"))
sum_horizontal(df::DataFrame; options...) = _select_column(df, sum_horizontal(Selectors.all(); options...) |> alias("sum"))
mean_horizontal(df::DataFrame; options...) = _select_column(df, mean_horizontal(Selectors.all(); options...) |> alias("mean"))

export rechunk, to_dicts, rows_by_key, to_struct, insert_column, replace_column, clear, equals, hash_rows, chunk_lengths, n_chunks

"""
    align_frames(frames...; on, how::Symbol=:full, select=nothing, descending=false)::Vector
    align_frames(frames::AbstractVector; on, kwargs...)::Vector

Align a sequence of frames using common values from one or more columns as a key: `on`, a name or a vector of names.

Frames that do not contain the given key values have rows injected (with nulls filling the non-key columns), and each resulting frame is
sorted by the key. You get as many frames as you give, in the same order, and all of them have the same number of rows.

- `how`: the kind of join that finds the key values: `:full` for those of all frames, `:left` for those of the first one, which is faster
  and enough if it has them all, `:inner` for those that all frames have, or `:right`.
- `select`: the columns of the resulting frames, as one or several arguments of [`Polars.select`](@ref).
- `descending`: sort the keys in descending order: a `Bool`, or a vector with one for each column of `on`.

```julia
jan, feb = align_frames(jan, feb; on = "day")
```
"""
align_frames(frames::Union{DataFrame, LazyFrame}...; options...) = align_frames(collect(frames); options...)
function align_frames(frames::AbstractVector; on, how::OptionName = :full, select = nothing, descending = false)
    isempty(frames) && return frames
    all(frame -> frame isa DataFrame, frames) || all(frame -> frame isa LazyFrame, frames) ||
        throw(ArgumentError("align_frames takes only `DataFrame`s or only `LazyFrame`s"))
    joins = (full = outerjoin, left = leftjoin, inner = innerjoin, right = rightjoin)
    join_frames = get(() -> throw(ArgumentError("`how` must be :full, :left, :inner or :right, got $(repr(how))")), joins, Symbol(how))
    lazy_frames = map(lazy, frames)
    names = map(_column_names, lazy_frames)
    on = String[key isa ColId ? String(key) : Meta.output_name(key) for key in (on isa AbstractVector ? on : [on])]
    keys = map(_plain_col, on)
    # The columns of each frame get names of their own.
    own(i, name) = name in on ? name : "$name:$i"
    renamed(i) = Polars.select(lazy_frames[i], [_exact_col(name) |> alias(own(i, name)) for name in names[i]])
    joined = foldl(2:length(frames); init = renamed(1)) do all_frames, i
        join_frames(all_frames, renamed(i), keys, keys; nulls_equal = true, coalesce = true, maintain_order = :right_left)
    end
    joined = cache(sort(joined, keys; rev = descending, stable = true)::LazyFrame)
    aligned = map(eachindex(frames)) do i
        frame = Polars.select(joined, [_exact_col(own(i, name)) |> alias(name) for name in names[i]])
        select === nothing ? frame : Polars.select(frame, select)
    end
    return frames[1] isa DataFrame ? collect_all(aligned) : aligned
end

export align_frames

"""
    match_to_schema(lf::LazyFrame, schema; missing_columns=:raise, missing_struct_fields=:raise, extra_columns=:raise,
                    extra_struct_fields=:raise, integer_cast=:forbid, float_cast=:forbid)::LazyFrame
    match_to_schema(df::DataFrame, schema; kwargs...)::DataFrame

Match or evolve the schema of a frame into a specific schema: the result has the columns of `schema`, which has their names and types as
for [`DataFrame`](@ref), in this order. By default, it is an error if the input schema does not exactly match the target schema.

- `missing_columns`: for a column that the frame lacks, `:raise` an error, `:insert` nulls, or an expression for its values.
- `missing_struct_fields`: for a missing field of a struct, `:raise` or `:insert` nulls.
- `extra_columns`: for a column that `schema` lacks, `:raise` or `:ignore` it, which leaves it out.
- `extra_struct_fields`: for such a field of a struct, `:raise` or `:ignore`.
- `integer_cast`: for a column of smaller integers, `:forbid`, which is an error, or `:upcast` them.
- `float_cast`: the same for a column of `Float32` where `schema` has `Float64`.

Each of these except `extra_columns` can also be a dictionary from names of columns to one of the values.

```julia
match_to_schema(df, ["id" => Int64, "name" => String]; missing_columns = :insert, integer_cast = :upcast)
```
"""
function match_to_schema(
        lf::LazyFrame, schema; missing_columns = :raise, missing_struct_fields = :raise, extra_columns::OptionName = :raise,
        extra_struct_fields = :raise, integer_cast = :forbid, float_cast = :forbid
    )
    target = schema isa Tables.Schema ? [String(name) => T for (name, T) in zip(schema.names, schema.types)] : _schema_pairs(schema)
    target = _schema_frame(target, "schema")
    target === nothing && throw(ArgumentError("match_to_schema needs the names and types of at least one column"))
    columns = _column_names(target)
    # The bits that `polars_lazy_frame_match_to_schema` takes
    policies = (
        (:missing_columns, missing_columns, :insert, :raise, 1), (:missing_struct_fields, missing_struct_fields, :insert, :raise, 2),
        (:extra_struct_fields, extra_struct_fields, :ignore, :raise, 4), (:integer_cast, integer_cast, :upcast, :forbid, 8),
        (:float_cast, float_cast, :upcast, :forbid, 16),
    )
    options = fill(0x00, length(columns))
    defaults = Union{Nothing, Expr}[nothing for _ in columns]
    for (option, value, yes, no, bit) in policies, (i, column) in enumerate(columns)
        x = value isa AbstractDict ? _of_column(value, column, no) : value
        if option === :missing_columns && x isa ExprLike
            defaults[i] = convert(Expr, x)
            continue
        end
        x isa OptionName && Symbol(x) in (yes, no) ||
            throw(ArgumentError("`$option` must be :$yes or :$no$(option === :missing_columns ? ", or an expression" : ""), got $(repr(x))"))
        Symbol(x) === yes && (options[i] |= bit)
    end
    Symbol(extra_columns) in (:raise, :ignore) || throw(ArgumentError("`extra_columns` must be :raise or :ignore, got $(repr(extra_columns))"))
    out = GC.@preserve defaults polars_lazy_frame_match_to_schema(
        lf, target, options, Ptr{polars_expr_t}[x === nothing ? C_NULL : Base.unsafe_convert(Ptr{polars_expr_t}, x) for x in defaults],
        Symbol(extra_columns) === :ignore
    )
    return LazyFrame(out)
end
match_to_schema(df::DataFrame, schema; options...) = _collect_eager(match_to_schema(lazy(df), schema; options...))

"""The value that a dictionary has for a column, whose name can be a `String` or a `Symbol` in it."""
_of_column(values::AbstractDict, column::String, default) = get(() -> get(values, Symbol(column), default), values, column)

export match_to_schema
