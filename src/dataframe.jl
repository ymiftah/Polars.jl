mutable struct DataFrame
    ptr::Ptr{polars_dataframe_t}
    # Lazily-populated column-name cache -- `nothing` until the first `_column_names` call. Safe
    # to cache for a handle's whole lifetime: no C entry point renames, adds, or drops a column of
    # an existing `polars_dataframe_t` in place (every such verb goes through `LazyFrame` and
    # yields a *new* frame), so a handle's column names never change once it exists.
    column_names::Union{Nothing, Vector{String}}

    DataFrame(ptr::Ptr{polars_dataframe_t}) =
        _own_handle!(polars_dataframe_destroy, new(ptr, nothing))
end

"""
    DataFrame(table)
    DataFrame(; a = [1, 2], b = ["x", "y"])
    DataFrame("a" => [1, 2], "b" => ["x", "y"])
    DataFrame(series::Series)
    DataFrame(columns::Union{AbstractMatrix, Vector{<:AbstractVector}}, names = ["column_0", "column_1", ...])

A wrapper around an immutable polars dataframe object, built from any
[Tables.jl](https://tables.juliadata.org) table, from columns by name, from a `Series`, or from the
columns of a matrix or in a vector. Columns of different lengths raise an error, and a single value is repeated to the length of
the other columns.

A table can also be a vector of dictionaries or `NamedTuple`s, one for each row. The frame has a column for
every field of any of them, with `missing` where a row lacks it. The names of a `Dict`, which has no order, are
sorted. Those of an `OrderedDict` or a `NamedTuple` keep their order.

A `DateTime` or a length of time such as `Day` is stored at microsecond resolution. A `Tuple`, a plain struct
or a dictionary with names as keys becomes a struct, with fields `"1"`, `"2"`, ... for a `Tuple`. A
`CategoricalArray` of strings becomes a Categorical column, whereas any other pooled column is stored as its
values.

All of these take three more keywords:

- `schema`: the names of the columns, their types, or both: `["a", "b"]`, `["a" => Int64, "b" => String]`,
  `(a = Int64, b = String)` or a dictionary. A type of `nothing` leaves it as it is. Columns with these names are put
  in this order. Otherwise a vector gives the columns new names, while a `NamedTuple` and a dictionary have to match
  them. For a vector of rows, `schema` chooses the fields, with `missing` in one that no row has. A `Dict` has no order,
  so it leaves the columns in theirs. The columns of another `DataFrame`, or in a vector, always get the names in this
  order, whatever they were called.
- `schema_overrides`: the types of some columns, as in `["a" => Float32]`.
- `strict`: whether a value that doesn't fit the type is an error (default), or becomes `missing`. With `false`, a
  column can also have values without a common type, such as `[1, "x"]`, which are stored as text if it has no type in
  `schema`.

`DataFrame(; schema = ["a" => Int64, "b" => String])` is a frame without rows, and so is `DataFrame(; schema = ["a", "b"])`,
whose columns are of nulls. Next to other columns as keywords, `schema` is an option if it has types, and a column if
it doesn't.

Note: the values are converted to the types as [`cast`](@ref) does it, and text to dates and times as
[`Strings.to_date`](@ref) does. In Python, some of these conversions need `strict=False`, such as that of the text `"1"`
to a number. A number that isn't whole is an error for a column of integers, as there.

Note: a `Vector` of plain numbers is shared with the `DataFrame` rather than copied, so do not
modify it afterwards. Pass a `copy` of it if you need to.
"""
DataFrame(@nospecialize(table); options...) = _with_schema(_from_table(table; _strict(options)...), table; options...)
DataFrame(::Nothing; options...) = DataFrame((;); options...)
_strict(options) = haskey(options, :strict) ? (; strict = options[:strict]) : (;)
function _from_table(@nospecialize(table); strict::Bool = true)
    table = WireTable(table; strict)
    names, columns = getfield(table, :names), getfield(table, :columns)
    own = findall(column -> column isa Series, columns)
    isempty(own) && return _import_table(table)
    # A `Series` is polars data already. Sending its values through Julia would be slow, and lose what
    # Julia has no type for: the unit of a Datetime, a Categorical.
    rest = setdiff(eachindex(columns), own)
    if !isempty(rest)
        columns = copy(columns)
        others = _import_table(WireTable(names[rest], columns[rest]))
        columns[rest] = [others[i] for i in eachindex(rest)]
    end
    return _from_series(String.(names), Series[column for column in columns])
end
DataFrame(df::DataFrame; options...) = _with_schema(collect(lazy(df)), df; options...)
# For Tables.jl, a vector of pairs is a table with the columns `first` and `second`.
DataFrame(columns::AbstractVector{<:Pair{<:ColId, <:AbstractVector}}; options...) = DataFrame(columns...; options...)
# The same, where the type of the vector doesn't say it, such as that of `["a" => [1], "b" => ["x"]]`.
function DataFrame(columns::Union{Vector{<:Pair}, Vector{Any}}; options...)
    !isempty(columns) && all(pair -> pair isa Pair{<:ColId, <:AbstractVector}, columns) && return DataFrame(columns...; options...)
    return @invoke DataFrame(columns::Any; options...)
end
DataFrame(column::Pair{<:ColId}, columns::Pair{<:ColId}...; options...) =
    _with_schema(_from_columns((column, columns...); _strict(options)...), columns; options...)
function DataFrame(; columns...)
    columns = values(columns)
    # These can be the names of columns too: they are options if they have types, or if there are no other columns.
    alone = keys(columns) ⊆ (:schema, :schema_overrides, :strict)
    options = filter(name -> _has_types(columns[name]), keys(columns) ∩ (:schema, :schema_overrides))
    if haskey(columns, :schema) && _has_names(columns.schema) && (alone || !isempty(options))
        options = options ∪ (:schema,)
    end
    isempty(options) && return DataFrame(columns)
    haskey(columns, :strict) && columns.strict isa Bool && (options = options ∪ (:strict,))
    options = Tuple(options)
    return DataFrame(Base.structdiff(columns, NamedTuple{options}); columns[options]...)
end
DataFrame(series::Series; options...) = DataFrame(Series[series]; options...)
DataFrame(values::AbstractMatrix, names = nothing; options...) =
    DataFrame([identity.(column) for column in eachcol(values)], names; options...)
DataFrame(column::AbstractVector{<:SingleValue}, names = nothing; options...) = DataFrame([column], names; options...)
DataFrame(columns::AbstractVector{<:AbstractVector}, ::Nothing = nothing; options...) =
    DataFrame(columns, ["column_$(i - 1)" for i in eachindex(columns)]; options...)
function DataFrame(columns::AbstractVector{<:AbstractVector}, names::AbstractVector{<:ColId}; options...)
    length(names) == length(columns) || throw(ArgumentError("DataFrame: $(length(names)) names for $(length(columns)) columns"))
    df = _from_columns([name => column for (name, column) in zip(names, columns)]; _strict(options)...)
    return _with_schema(df, columns; options...)
end
function _from_columns(columns; strict::Bool = true)
    names = [Symbol(first(column)) for column in columns]
    allunique(names) || throw(ArgumentError("DataFrame: several columns have the same name, in $names"))
    return _from_table(NamedTuple{Tuple(names)}(map(last, Tuple(columns))); strict)
end

_has_names(schema) = schema isa AbstractVector{<:ColId} && !isempty(schema)
_has_types(schema) = false
_has_types(schema::Union{NamedTuple, AbstractDict}) = !isempty(schema) && all(_is_type, values(schema))
_has_types(schema::AbstractVector{<:Pair}) = !isempty(schema) && all(pair -> _is_type(last(pair)), schema)
_is_type(x) = x === nothing || x isa Type

"""The names and types of a `schema`, in order. The type of a column that is only named is `nothing`."""
_schema_pairs(schema::Union{NamedTuple, AbstractDict}) = Pair{String, Any}[String(name) => T for (name, T) in pairs(schema)]
_schema_pairs(schema::Union{AbstractVector, Tuple}) = Pair{String, Any}[_schema_pair(x) for x in schema]
_schema_pairs(schema) = _schema_error(schema)
_schema_pair(name::ColId) = String(name) => nothing
_schema_pair(pair::Pair{<:ColId}) = String(first(pair)) => last(pair)
_schema_pair(x) = _schema_error(x)
_schema_error(x) = throw(
    ArgumentError(
        "DataFrame: `schema` has the names of the columns, their types, or both, as in `[\"a\", \"b\"]` or " *
            "`[\"a\" => Int64, \"b\" => String]`, not a value of type `$(typeof(x))`"
    )
)

"""`df`, which was made of `data`, with the names and types that the options of `DataFrame` ask for."""
function _with_schema(df::DataFrame, @nospecialize(data); schema = nothing, schema_overrides = nothing, strict::Bool = true)
    schema === nothing && schema_overrides === nothing && return df
    if schema !== nothing
        types = _schema_pairs(schema)
        df = _select_schema(df, data, schema, first.(types))
    else
        types = Pair{String, Any}[]
    end
    schema_overrides === nothing || append!(types, _schema_pairs(schema_overrides))
    # The later ones are the overrides.
    types = Dict(name => T for (name, T) in types if T !== nothing)
    exprs = Expr[_to_type(df, name, own, types[name], strict) for (name, own) in zip(_names_and_types(df)...) if haskey(types, name)]
    return isempty(exprs) ? df : with_columns(df, exprs)
end

"""`df` with the columns `wanted`, see `schema` of `DataFrame`."""
function _select_schema(df, @nospecialize(data), schema, wanted)
    own = names(df)
    allunique(wanted) || throw(ArgumentError("DataFrame: `schema` has the same name several times, in $wanted"))
    if isempty(own)
        return DataFrame(Series[_dtype_series(Missing, name; option = "schema") for name in wanted])
    elseif _is_rows(data)
        # Not in `select`, where there is one row if none of the fields exist.
        added = Expr[lit(missing) |> alias(name) for name in setdiff(wanted, own)]
        isempty(added) || (df = with_columns(df, added))
        return select(df, _exact_col.(wanted))
    end
    own == wanted && return df
    # As in Python, for which the names of these are those of the schema.
    by_position = data isa Union{DataFrame, AbstractVector} && !(schema isa Dict)
    if !by_position && issetequal(own, wanted)
        return schema isa Dict ? df : select(df, Expr[_exact_col(name) for name in wanted])
    end
    by_position || !(schema isa Union{AbstractDict, NamedTuple}) ||
        throw(ArgumentError("DataFrame: `schema` has the names $wanted, and the data $own"))
    length(own) == length(wanted) ||
        throw(ArgumentError("DataFrame: `schema` has $(length(wanted)) names for $(length(own)) columns"))
    return rename(df, own, wanted)
end

"""Whether `data` are rows with names, of which some can lack a field."""
_is_rows(data) = data isa AbstractVector && !isempty(data) && all(row -> row isa Union{NamedTuple, AbstractDict}, data)

"""The column `name` of `df`, whose type is `own`, as the type `T`. Text is read as a date or a time, as in Python."""
function _to_type(df::DataFrame, name, @nospecialize(own), @nospecialize(T), strict)
    T isa Type || _schema_error(T)
    column, target = _exact_col(name), nonmissingtype(T)
    if own === Missing
        # Nulls take any type.
    elseif own <: Union{Missing, AbstractString}
        target === Date && return Strings.to_date(column; strict)
        target === DateTime && return Strings.to_datetime(column; strict)
        target === Dates.Time && return Strings.to_time(column; strict)
        # Without an error for a text like "x", which polars doesn't have for this type.
        !strict && target === Bool &&
            return when(is_in(column, ["true", "false"]), column == "true", missing) |> alias(name)
    elseif strict
        # polars would cut the fractions off.
        fractions = _fractions(column, own, target)
        isempty(fractions) || any(any(collect(select(df, alias(any_whole, "x"))[1])) for any_whole in fractions) &&
            throw(ArgumentError("DataFrame: the column $(repr(name)) has numbers that aren't whole, for the type `$T`. With `strict = false`, they are cut off"))
    end
    dtype = _schema_series(T, name; option = "schema[$(repr(name))]")
    typed(expr) = Expr(polars_expr_cast_to_dtype_of(expr, dtype, strict))
    # As in Python, "1.0" is a number without a fraction.
    return !strict && target <: Integer && own <: Union{Missing, AbstractString} ?
        coalesce(typed(column), typed(cast(column, Float64; strict = false))) : typed(column)
end

"""Expressions for whether `column` has any number with a fraction where `target` has an integer, also in lists and
structs."""
function _fractions(column, @nospecialize(own), @nospecialize(target))
    own, target = nonmissingtype(own), nonmissingtype(target)
    if own <: Union{AbstractFloat, Decimal} && target <: Integer
        # `trunc` doesn't take a decimal.
        return Expr[any(column != (own <: Decimal ? round(column) : trunc(column)))]
    elseif own <: AbstractVector && target <: AbstractVector
        return _fractions(explode(column), eltype(own), eltype(target))
    elseif own <: NamedTuple && target <: NamedTuple
        return reduce(
            vcat, (
                _fractions(Structs.field_by_name(column, String(field)), fieldtype(own, field), fieldtype(target, field))
                    for field in fieldnames(own) if hasfield(target, field)
            ); init = Expr[]
        )
    end
    return Expr[]
end

"""A frame of these columns under these names, whatever the names of the `Series` themselves."""
function _from_series(names::Vector{String}, columns::Vector{Series})
    if !allunique(map(name, columns))
        columns = Series[_from_series([string(i)], Series[column])[1] for (i, column) in enumerate(columns)]
    end
    df = DataFrame(columns)
    return Base.names(df) == names ? df : rename(df, Base.names(df), names)
end

function _import_table(table::WireTable)
    schema = Ref{API.ArrowSchema}()
    array = Ref{API.ArrowArray}()
    out = GC.@preserve schema array begin
        schema_ptr = Base.unsafe_convert(Ptr{API.ArrowSchema}, schema)
        array_ptr = Base.unsafe_convert(Ptr{API.ArrowArray}, array)
        # A throw in here leaves nothing to release: the structs are filled last.
        _export_table!(schema_ptr, array_ptr, table)
        # The array struct crosses by value, which moves it: Rust owns the copy it gets and releases
        # that one whether or not the import succeeds, so this side must not touch `array` again.
        # The schema is only borrowed, so releasing it stays this side's job.
        try
            API.polars_dataframe_new_from_carrow(schema_ptr, unsafe_load(array_ptr))
        finally
            _release_or_throw(unsafe_load(schema_ptr).release, Ptr{Cvoid}(schema_ptr))
        end
    end
    return DataFrame(out)
end

"""
    DataFrame(series::AbstractVector{<:Series})

Builds a `DataFrame` directly from a vector of `Series`, one per column, in order. Each series is
cloned, not consumed. Column names are each series' own `name`; a series with an empty name is
assigned `"column_i"` (0-based) instead. Duplicate resulting names raise an error.
"""
function DataFrame(series::AbstractVector{<:Series})
    # Indexing the argument may create the series on the fly, so pass the series, not the argument.
    series = collect(Series, series)
    return DataFrame(API.polars_dataframe_new_from_series(series, length(series)))
end

function Base.size(df::DataFrame)
    rows, cols = Ref{Csize_t}(), Ref{Csize_t}()
    API.polars_dataframe_size(df, rows, cols)
    return (Int(rows[]), Int(cols[]))
end
Base.size(df::DataFrame, dim::Integer) = size(df)[dim]

"""
    isempty(df::DataFrame)

Whether `df` has no rows.
"""
Base.isempty(df::DataFrame) = size(df, 1) == 0

"""
    Polars.item(df::DataFrame)
    Polars.item(df::DataFrame, row::Integer, col)

With no extra arguments, returns the sole value of a 1×1 `df`, and errors for any other shape.

With `row` and `col`, returns that single element; `col` accepts either an `Integer` index or a
column name (`String` or `Symbol`), the same as indexing.
"""
function item(df::DataFrame)
    sz = size(df)
    sz == (1, 1) || error("item() requires a DataFrame of shape (1, 1), got shape $sz")
    return df[1, 1]
end
item(df::DataFrame, row::Integer, col) = getindex(df, row, col)

Base.getindex(df::DataFrame, row_index, col_index) = getindex(getindex(df, col_index), row_index)
Base.getindex(df::DataFrame, idx::Int) = Tables.getcolumn(df, idx)
# The string form is the primitive one -- it's what the ccall needs. The `Symbol` method routes
# through it (rather than the reverse) so the common `df["a"]` path allocates one `String`, not a
# `Symbol` plus a second `String` converted back out of it.
function Base.getindex(df::DataFrame, name::AbstractString)
    return Series(polars_dataframe_get(df, _str(name)...))
end
Base.getindex(df::DataFrame, s::Symbol) = getindex(df, String(s))

struct _NoDefault end
# Sentinel rather than a `default = nothing` default value: `nothing` is itself a valid `default`
# upstream (`df.get_column("x", default=None)` returns `None`, not an error), so it can't double as
# "no default was given".
const _NO_DEFAULT = _NoDefault()

"""
    get_column(df::DataFrame, name::Union{AbstractString,Symbol})::Series
    get_column(df::DataFrame, name::Union{AbstractString,Symbol}; default)

Returns the column named `name` as a [`Series`](@ref), equivalent to `df[name]`.

A nonexistent column raises a [`PolarsError`](@ref) naming the column. If `default` is given, it is
returned instead of raising. `default = nothing` counts as a value and returns `nothing`; it is not
the same as omitting the keyword.
"""
function get_column(df::DataFrame, name::Union{AbstractString, Symbol}; default = _NO_DEFAULT)
    try
        return df[name]
    catch e
        (e isa PolarsError && default !== _NO_DEFAULT) || rethrow()
        return default
    end
end

Base.unsafe_convert(::Type{Ptr{polars_dataframe_t}}, df::DataFrame) = _handle_ptr(df)
Base.deepcopy_internal(df::DataFrame, ::IdDict) = df # see handles.jl
Base.copy(df::DataFrame) = df # nothing changes a frame
Base.Matrix(df::DataFrame) = size(df, 2) == 0 ? Matrix{Any}(undef, 0, 0) : Tables.matrix(df)
Base.summary(df::DataFrame) = join(size(df), '×') * " DataFrame"

"""
    Base.collect(df::DataFrame)

Always raises: a `DataFrame` is already materialized, so there is nothing to collect. Without
this method the call falls through to `Base`'s generic iteration path and reports a `MethodError`
about `length`, which names neither the problem nor the fix.

To get a `Vector` of one column use `collect(df[name])`; to run a query use
`collect(lazy(df))`; to iterate the columns use `(df[name] for name in names(df))`.
"""
Base.collect(df::DataFrame) = throw(
    ArgumentError(
        "a DataFrame is already materialized -- there is nothing to collect. Use " *
            "`collect(df[name])` for one column as a Vector, `df[name] for name in names(df)` to iterate " *
            "the columns, or `collect(lazy(df))` to run a query."
    )
)

"""
    native_repr(df::DataFrame)::String

Renders `df` using polars' own Rust `Display` formatting (the same text `print(df)` produces in
py-polars), rather than this package's default `PrettyTables.jl`-based `Base.show`. Useful
for comparing against upstream output or when you specifically want the canonical polars text
form.
"""
function native_repr(df::DataFrame)
    return String(_written_bytes((user, callback) -> API.polars_dataframe_show(df, user, callback)))
end

function _pretty_tables_highlighter_func(data, i::Integer, j::Integer)
    try
        cell = data[i, j]
        return ismissing(cell) ||
            cell === nothing
    catch e
        if isa(e, UndefRefError)
            return true
        else
            rethrow(e)
        end
    end
end

# Compact 2-arg form (e.g. `repr(df)`, a `DataFrame` nested inside another container's own display) --
# unlike the full PrettyTables render below, this never grows with the number of rows/columns, so a
# `Vector{DataFrame}` or similar doesn't turn into a wall of tables, matching Julia's own two-tier
# convention for `AbstractArray`.
Base.show(io::IO, df::DataFrame) = print(io, Base.summary(df))
# But `println(df)` is how a script shows a table.
Base.print(io::IO, df::DataFrame) = show(io, MIME"text/plain"(), df)

"""Stands in for a column that cannot be read into Julia (see `_column_type`) when `df` is shown: the
text polars casts each value to, if it can."""
struct _TextColumn <: AbstractVector{Any}
    df::DataFrame
    name::Symbol
end
Base.size(column::_TextColumn) = (size(column.df, 1),)
function Base.getindex(column::_TextColumn, i::Int)
    checkbounds(column, i)
    text = cast(_as_expr(Selectors.by_name(String(column.name))), String)
    return try
        select(slice(column.df, i - 1, 1), text)[1][1]
    catch e
        e isa PolarsError || rethrow()
        "(not readable)"
    end
end

"""Writes `cell` as `show` does, but a list or a struct without its type, which is in the header of the
column and would leave no room for the values."""
_print_cell(io::IO, cell) = show(io, cell)
_print_cell(io::IO, cell::Decimal) = print(io, cell)
function _print_cell(io::IO, cell::AbstractVector)
    print(io, '[')
    # No more than a cell has room for.
    for (i, value) in enumerate(Iterators.take(cell, _CELL_WIDTH))
        i == 1 || print(io, ", ")
        _print_cell(io, value)
    end
    return print(io, ']')
end
function _print_cell(io::IO, cell::NamedTuple)
    isempty(cell) && return print(io, "(;)")
    print(io, '(')
    for (i, name) in enumerate(keys(cell))
        i == 1 || print(io, ", ")
        print(io, name, " = ")
        _print_cell(io, cell[i])
    end
    return print(io, length(cell) == 1 ? ",)" : ")")
end

const _CELL_WIDTH = 32
_shown_cell(cell, row, column) = cell
_shown_cell(cell::Union{AbstractVector, NamedTuple}, row, column) = sprint(_print_cell, cell; context = :compact => true)

"""`df` for PrettyTables, with a `_TextColumn` where a column can't be read. Its type is the same for all
tables, or Julia would compile PrettyTables anew for every one with other columns."""
struct _TextTable <: Tables.AbstractColumns
    schema::Tables.Schema{nothing, nothing}
    columns::Vector{AbstractVector}
end
Tables.schema(table::_TextTable) = getfield(table, :schema)
Tables.columnnames(table::_TextTable) = getfield(table, :schema).names
Tables.getcolumn(table::_TextTable, i::Int) = getfield(table, :columns)[i]
Tables.getcolumn(table::_TextTable, name::Symbol) =
    Tables.getcolumn(table, findfirst(==(name), Tables.columnnames(table))::Int)
Base.getindex(table::_TextTable, row::Integer, column::Integer) = Tables.getcolumn(table, Int(column))[row]

_TextTable(df::DataFrame) = _TextTable(df, _names_and_types(df)...)
function _TextTable(df::DataFrame, names, types)
    columns = AbstractVector[T === Any ? _TextColumn(df, Symbol(name)) : df[name] for (name, T) in zip(names, types)]
    return _TextTable(Tables.Schema(map(_symbol, names), types; stored = true), columns)
end

function Base.show(io::IO, ::MIME"text/plain", df::DataFrame)
    # Copied from the nice PrettyTables setup in DataFrames.jl
    # https://github.com/JuliaData/DataFrames.jl/blob/e341cc7873a08977cc8e4d56f28303883582c920/src/abstractdataframe/show.jl#L253-L279
    # Still needs some tuning/options
    format =
        PrettyTables.TextTableFormat(;
        PrettyTables.@text__no_horizontal_lines,
        PrettyTables.@text__no_vertical_lines,
        ellipsis_line_skip = 3,
        horizontal_line_after_column_labels = true,
        horizontal_line_before_summary_rows = true,
        vertical_line_after_row_label_column = true,
        vertical_line_after_row_number_column = true
    )

    return PrettyTables.pretty_table(
        io, _TextTable(df);
        alignment_anchor_fallback = :r,
        title = Base.summary(df),
        title_alignment = :l,
        column_label_alignment = :l,
        compact_printing = true,
        maximum_data_column_widths = _CELL_WIDTH,
        vertical_crop_mode = :middle,
        formatters = [_shown_cell],
        highlighters = [PrettyTables.TextHighlighter(_pretty_tables_highlighter_func, PrettyTables.Crayon(foreground = :dark_gray))],
        table_format = format,
    )
end

"""
    show(io::IO, ::MIME"text/html", df::DataFrame)

`df` as an HTML table, which is how notebooks show it. Of a frame with more than 10 rows or 75 columns, it has the
first and last ones, unless `io` has the property `:limit => false`.
"""
function Base.show(io::IO, ::MIME"text/html", df::DataFrame)
    n_rows, n_columns = size(df)
    limit = get(io, :limit, true)::Bool
    rows = _shown_positions(n_rows, limit ? 10 : n_rows)
    columns = _shown_positions(n_columns, limit ? 75 : n_columns)
    names, types = _names_and_types(df)
    # Only the rows that are shown are read.
    part = rows == 1:n_rows ? df : df[filter(!=(0), rows), :]
    table = _TextTable(part)

    print(io, "<div><small>", _escape_html(Base.summary(df)), "</small>")
    print(io, "<table class=\"dataframe\" style=\"text-align: right; white-space: pre-wrap;\"><thead><tr>")
    foreach(j -> _html_cell(io, "th", j == 0 ? "…" : names[j]), columns)
    print(io, "</tr><tr>")
    foreach(j -> _html_cell(io, "td", j == 0 ? "…" : _shown_type(types[j])), columns)
    print(io, "</tr></thead><tbody>")
    i = 0
    for row in rows
        print(io, "<tr>")
        row == 0 || (i += 1)
        foreach(j -> _html_cell(io, "td", row == 0 || j == 0 ? "…" : _html_text(table[i, j])), columns)
        print(io, "</tr>")
    end
    return print(io, "</tbody></table></div>")
end

"""The name of a type in the header, where a `?` stands for possible `missing`s, as in the table of a terminal."""
_shown_type(T) = Missing <: T && T !== Missing && T !== Any ? "$(nonmissingtype(T))?" : string(T)

"""The positions from 1 to `n`, without those in the middle if there are more than `limit`, for which it has a 0."""
_shown_positions(n, limit) = n <= limit ? collect(1:n) : [1:cld(limit, 2); 0; (n - fld(limit, 2) + 1):n]

_html_cell(io::IO, tag, text) = print(io, '<', tag, '>', _escape_html(text), "</", tag, '>')
_escape_html(text) = replace(text, '&' => "&amp;", '<' => "&lt;", '>' => "&gt;", '"' => "&quot;")

"""A value as it is in the table of a terminal, with as much of a text as there is room for."""
function _html_text(value)
    if !(value isa AbstractString)
        write = value isa Union{AbstractVector, NamedTuple} ? _print_cell : print
        value = sprint(write, value; context = :compact => true)
    end
    return length(value) > _CELL_WIDTH ? first(value, _CELL_WIDTH - 1) * "…" : value
end

"""
    ==(a::DataFrame, b::DataFrame)::Bool

Structural equality: same column names in the same order, with pairwise-equal column data
(`missing == missing` is treated as `true`, so the result is always a concrete `Bool`).
"""
function Base.:(==)(a::DataFrame, b::DataFrame)
    # Uses `isequal`, not column data's own `==`, to keep `hash`'s semantics consistent and avoid
    # `==`'s missing-propagating three-valued logic turning a whole-dataframe comparison into
    # `missing`. Without this method, structurally-identical `DataFrame`s compare unequal via the
    # default `===` fallback.
    na, nb = names(a), names(b)
    na == nb || return false
    return all(_same_values(collect(a[n]), collect(b[n])) for n in na)
end
# As `isequal`, but `0.0` and `-0.0` are the same, as in Python.
_same_values(a, b) = isequal(a, b)
_same_values(a::AbstractFloat, b::AbstractFloat) = a == b || isequal(a, b)
_same_values(a::AbstractVector, b::AbstractVector) = axes(a) == axes(b) && all(splat(_same_values), zip(a, b))
_same_values(a::NamedTuple, b::NamedTuple) = keys(a) == keys(b) && all(splat(_same_values), zip(a, b))
# Without `-0.0`, which has another hash than `0.0`.
_hashed(x) = x
_hashed(x::AbstractFloat) = iszero(x) ? zero(x) : x
_hashed(x::Union{AbstractVector, NamedTuple}) = map(_hashed, x)
_hashed(x::AbstractVector{<:Union{Missing, Integer, AbstractString, Dates.AbstractTime}}) = x

function Base.hash(df::DataFrame, h::UInt)
    h = hash(:Polars_DataFrame, h)
    for n in names(df)
        h = hash(_hashed(collect(df[n])), hash(n, h))
    end
    return h
end

## Tables.jl interface

import Tables: schema

"""Reads column names straight from the Arrow schema, with no query executed -- the cheap half
of what [`schema`](@ref) below does (it additionally refines nullability from real null counts,
which needs a `select` over the whole frame).

Memoized in `df.column_names` (see the `DataFrame` struct for why that's sound): an unmemoized call
costs a ccall plus a full Arrow schema export and parse, which would make positional column access
(`Tables.getcolumn(df, i)`, and so `df[i]`) O(ncols) *per column*, i.e. O(ncols²) to walk a frame."""
function _column_names(df::DataFrame)
    cached = df.column_names
    cached === nothing || return cached

    resolved, _ = load_dataframe_schema(API.polars_dataframe_schema(df))
    df.column_names = resolved
    return resolved
end

# The docstring below must stay *immediately* adjacent to the definition for Documenter to locate it
# (this method is spliced into reference documentation).
"""
    Base.names(df::DataFrame)::Vector{String}

Returns the column names of `df`.
"""
Base.names(df::DataFrame) = copy(_column_names(df))

"""
    Tables.schema(df::DataFrame)::Tables.Schema

Implements the Tables.jl interface method: returns a `Tables.Schema` with column names and types,
refined by each column's actual null count (unlike [`collect_schema`](@ref) on a `LazyFrame`, which
hasn't executed the query and so must conservatively report every column as nullable).

Note: the type of a column whose values cannot be read into Julia, such as a `Datetime` with a time zone without TimeZones.jl, is `Any`.
"""
schema(df::DataFrame) = _tables_schema(_names_and_types(df)...)
_tables_schema(names, types) = Tables.Schema(map(_symbol, names), types)

"""What `schema(df)` has, as two vectors. See `load_dataframe_schema`."""
function _names_and_types(df::DataFrame)
    names, types = load_dataframe_schema(API.polars_dataframe_schema(df))

    # Refine types by real null counts -- each `df[name]` is an Arc-refcount clone
    # (`polars_dataframe_get`), and the `Series` constructor already fetches
    # `polars_series_null_count` (a validity-bitmap count, no query engine), so this is a plain
    # per-column metadata read rather than a `select` query over the whole frame.
    for (i, name) in enumerate(names)
        types[i] !== Any && iszero(df[name].null_count) && (types[i] = nomissing(types[i]))
    end
    return names, types
end

Tables.istable(::DataFrame) = true

Tables.columnaccess(::DataFrame) = true
Tables.rowaccess(::DataFrame) = true # enables Pluto.jl viewer

"""
    Tables.rows(df::DataFrame)

Implements the row half of the Tables.jl interface, making good on the promise
`Tables.rowaccess(::DataFrame)` above makes to row-oriented consumers.

Row access over a columnar frame is inherently a materialization: every column is `collect`ed into
a native Julia `Vector` once, and rows are then iterated over that. Prefer `Tables.columns` when
you don't actually need rows.
"""
Tables.rows(df::DataFrame) = Tables.rows(map(collect, Tables.columntable(df)))

"""
    DataFrameColumns

`Tables.columns(df)`'s return value: a thin snapshot holding `df` plus its column names computed
once. Holding the names here keeps positional column iteration (what many Tables.jl consumers do
via `Tables.columns`) O(ncols) overall, rather than the O(ncols²) it would cost if
`Tables.getcolumn(cols, ::Int)` resolved names afresh on every call.
"""
struct DataFrameColumns
    df::DataFrame
    names::Vector{Symbol}
end

Tables.columns(df::DataFrame) = DataFrameColumns(df, map(_symbol, _column_names(df)))
# Idempotent, as the Tables.jl interface requires of anything `columns` hands back -- without it,
# generic Tables.jl machinery that re-normalizes a columns object (`columntable`, `rows`, ...)
# has no `columns` method to call on it.
Tables.columns(cols::DataFrameColumns) = cols

Tables.istable(::DataFrameColumns) = true
Tables.columnaccess(::DataFrameColumns) = true
Tables.columnnames(cols::DataFrameColumns) = Tuple(cols.names)
Tables.getcolumn(cols::DataFrameColumns, col::Symbol) = getindex(cols.df, col)
Tables.getcolumn(cols::DataFrameColumns, idx::Int) = Tables.getcolumn(cols, cols.names[idx])
schema(cols::DataFrameColumns) = schema(cols.df)

# Cheap (schema-only, no query) -- see `_column_names`'s docstring.
Tables.columnnames(df::DataFrame) = Tuple(map(_symbol, _column_names(df)))
Tables.getcolumn(df::DataFrame, col::Symbol) = getindex(df, col)
Tables.getcolumn(df::DataFrame, idx::Int) = df[_column_names(df)[idx]]
