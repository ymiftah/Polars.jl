"""
    describe(df::DataFrame; percentiles::AbstractVector{<:Real}=[0.25, 0.5, 0.75])::DataFrame

Computes summary statistics for each column of `df`, returning one row per statistic
(`"count"`, `"null_count"`, `"mean"`, `"std"`, `"min"`, one row per value in `percentiles`
(named e.g. `"25%"`), `"max"`) and one column per column of `df`, plus a leading `"statistic"`
column.

Every value is returned as a string. `mean`/`std`/percentile rows are `missing` for non-numeric
columns (only `count`/`null_count`/`min`/`max` apply there); `min`/`max` are themselves `missing`
for columns whose dtype has no natural ordering (e.g. `List`/`Struct`) and `Categorical` ones. A `df` without
columns, or with one named `"statistic"`, is an error.
"""
function describe(df::DataFrame; percentiles::AbstractVector{<:Real} = [0.25, 0.5, 0.75])
    names_, types = names(df), last(_names_and_types(df))
    "statistic" in names_ && throw(
        ArgumentError("cannot describe a frame that has a column named \"statistic\", rename it first")
    )
    isempty(names_) && throw(ArgumentError("cannot describe a frame that has no columns"))
    # Categoricals are `String`s in Julia, but have no order that says anything about the values.
    categoricals = names(select(df, Selectors.categorical()))
    types_ = map(names_, types) do name, T
        name in categoricals ? Any : nomissing(T)
    end

    is_numeric(T) = T <: Real && T != Bool
    is_orderable(T) = T <: Real || T <: AbstractString || T <: Dates.AbstractTime

    function extremum(f, name, T)
        is_orderable(T) || return nothing
        # polars can't cast a Duration to a String
        return T <: Dates.Period ? Dt.strftime(f(_exact_col(name)), "polars") : f(_exact_col(name))
    end

    function stat_row(stat_name, statfn)
        exprs = map(names_, types_) do name, T
            e = statfn(name, T)
            alias(cast(e === nothing ? lit(missing) : e, String), name)
        end
        return select(df, exprs...)
    end

    rows = DataFrame[]
    stat_names = String[]

    push!(stat_names, "count")
    push!(rows, stat_row("count", (name, T) -> Polars.count(_exact_col(name))))

    push!(stat_names, "null_count")
    push!(rows, stat_row("null_count", (name, T) -> null_count(_exact_col(name))))

    push!(stat_names, "mean")
    push!(rows, stat_row("mean", (name, T) -> is_numeric(T) ? Polars.mean(_exact_col(name)) : nothing))

    push!(stat_names, "std")
    push!(rows, stat_row("std", (name, T) -> is_numeric(T) ? Polars.std(_exact_col(name)) : nothing))

    push!(stat_names, "min")
    push!(rows, stat_row("min", (name, T) -> extremum(Polars.min, name, T)))

    for q in percentiles
        pct = round(q * 100, digits = 10)  # clear float noise (e.g. 0.999*100 != 99.9 exactly)
        stat_name = string(pct == round(pct) ? string(Int(round(pct))) : string(pct), "%")
        push!(stat_names, stat_name)
        push!(rows, stat_row(stat_name, (name, T) -> is_numeric(T) ? quantile(_exact_col(name), q) : nothing))
    end

    push!(stat_names, "max")
    push!(rows, stat_row("max", (name, T) -> extremum(Polars.max, name, T)))

    stats_df = concat(rows)
    table = merge((; statistic = stat_names), map(collect, Tables.columntable(stats_df)))
    return DataFrame(table)
end

"""
    glimpse(df::DataFrame; max_items_per_column::Integer=10, max_colname_length::Integer=50)
    glimpse(io::IO, df::DataFrame; ...)

Print a dense preview of the `DataFrame`.

The formatting shows one line per column so that wide dataframes display cleanly. Each line shows the
column name, the data type, and the first few values.

- `max_items_per_column`: maximum number of items to show per column.
- `max_colname_length`: maximum length of the displayed column names; values that exceed this value are
  truncated with a trailing ellipsis.

Note: prints to `stdout`, or to `io`, and returns `nothing`. For the text as a `String`, use
`sprint(glimpse, df)`.

Note: types and values are written as Julia shows them (`Int64`, `"a"`, `missing`), not as Python does
(`i64`, `'a'`, `null`).
"""
glimpse(df::DataFrame; options...) = glimpse(stdout, df; options...)
function glimpse(io::IO, df::DataFrame; max_items_per_column::Integer = 10, max_colname_length::Integer = 50)
    max_items_per_column >= 0 || throw(ArgumentError("max_items_per_column must not be negative"))
    max_colname_length >= 1 || throw(ArgumentError("max_colname_length must be at least 1"))
    names, types = _names_and_types(df)
    names = map(String.(names)) do name
        length(name) > max_colname_length ? first(name, max_colname_length - 1) * "…" : name
    end
    types = ["<$(nomissing(T))>" for T in types]
    table = _TextTable(head(df, max_items_per_column))
    println(io, "Rows: ", size(df, 1))
    println(io, "Columns: ", size(df, 2))
    name_width = maximum(textwidth, names; init = 0)
    type_width = maximum(textwidth, types; init = 0)
    for (i, (name, type)) in enumerate(zip(names, types))
        print(io, "\$ ", rpad(name, name_width), ' ', lpad(type, type_width))
        for (j, value) in enumerate(Tables.getcolumn(table, i))
            print(io, j == 1 ? " " : ", ")
            _glimpse_value(IOContext(io, :compact => true), value)
        end
        println(io)
    end
    return nothing
end

# Text in quotes, and the other single values as `print` writes them: a date as 2020-01-01.
_glimpse_value(io::IO, value) = print(io, value)
_glimpse_value(io::IO, value::Union{AbstractString, AbstractVector, NamedTuple}) = _print_cell(io, value)

export glimpse
