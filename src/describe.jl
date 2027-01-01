"""
    describe(df; percentiles=[0.25, 0.5, 0.75], interpolation::Symbol=:nearest)::DataFrame

Creates a summary of `df`, a `DataFrame`, a `LazyFrame` or a `Series`, with a row for each statistic: `"count"` (without
nulls), `"null_count"`, `"mean"`, `"std"`, `"min"`, one for each of `percentiles` (such as `"25%"`), and `"max"`. The
first column, `"statistic"`, has their names. A `Series` has its statistics in a column `"value"`.

- `percentiles`: one or more numbers between 0 and 1, or `nothing` for none.
- `interpolation`: how to find a percentile between two values, see `method` of [`quantile`](@ref).

The statistics of numbers and of `Bool`s are `Float64`s, all others are strings. A statistic that a type of column doesn't
have is `missing`, such as the mean of strings, or the smallest value of a list or a Categorical, and left out for a
`Series`.

A `LazyFrame` is run once, for all statistics.

Note: a length of time is written as polars does it, such as `1d 12h`, and not as Python's `1 day, 12:00:00`.
"""
function describe(lf::LazyFrame; percentiles = [0.25, 0.5, 0.75], interpolation::OptionName = :nearest)
    columns, types = _names_and_types(lf)
    isempty(columns) && throw(ArgumentError("cannot describe a frame that has no columns"))
    "statistic" in columns &&
        throw(ArgumentError("cannot describe a frame that has a column named \"statistic\", rename it first"))
    percentiles = sort!(vec(collect(Float64, something(percentiles, Float64[]))))
    all(p -> 0 <= p <= 1, percentiles) || throw(ArgumentError("percentiles must be between 0 and 1"))
    # No Categoricals or Enums, which are `String`s too in Julia.
    text, bytes = (Set(_column_names(select(lf, selector))) for selector in (Selectors.string(), Selectors.binary()))
    statistics = ["count"; "null_count"; "mean"; "std"; "min"; [_percent(p) for p in percentiles]; "max"]

    exprs, sorted = Expr[], Expr[]
    for (name, T) in zip(columns, map(nomissing, types))
        c = _exact_col(name)
        is_number, is_time = T <: Real && T !== Bool, T <: Dates.AbstractTime
        (is_number || is_time) && length(percentiles) > 1 && push!(sorted, sort(c)) # so that each is found at once
        as = is_time ? (e -> _time_text(e, T)) : name in text || name in bytes ? identity : (e -> cast(e, Float64))
        ordered = T === Date ? cast(c, DateTime) : c # polars 0.55 panics for the quantile of dates that are all null
        none = lit(missing; dtype = is_time || name in text || name in bytes ? String : Float64)
        has_extremes = is_number || is_time || T === Bool || name in text || name in bytes
        append!(
            exprs, (
                count(c), null_count(c),
                # The mean of dates has a time.
                is_time ? _time_text(mean(c), T === Date ? DateTime : T) : is_number || T === Bool ? as(mean(c)) : none,
                is_number ? as(std(c)) : none,
                has_extremes ? as(minimum(c)) : none,
                (is_number || is_time ? as(quantile(ordered, p; method = interpolation)) : none for p in percentiles)...,
                has_extremes ? as(maximum(c)) : none,
            )
        )
    end
    sorted_lf = isempty(sorted) ? lf : with_columns(lf, sorted...)
    row = collect(select(sorted_lf, (alias(e, string(i)) for (i, e) in enumerate(exprs))...))
    result = Pair{String, AbstractVector}["statistic" => statistics]
    for (i, name) in enumerate(columns)
        T = nomissing(types[i])
        values = [row[(i - 1) * length(statistics) + j][1] for j in eachindex(statistics)]
        described = T <: Dates.AbstractTime ? _optional(x -> replace(string(x), ".000000" => ""), String, values) :
            T <: AbstractString ? _optional(string, String, values) :
            name in bytes ? _optional(x -> x isa AbstractVector ? _bytes_text(x) : string(x), String, values) : _optional(Float64, Float64, values)
        push!(result, name => described)
    end
    return DataFrame(result)
end
describe(df::DataFrame; options...) = describe(lazy(df); options...)
describe(series::Series; options...) =
    filter(describe(select(DataFrame([series]), alias(col("*"), "value")); options...), is_not_null(col("value")))

"""Bytes as Julia writes them: `b"ab"`."""
_bytes_text(bytes) = "b" * repr(String(copy(bytes)))

_optional(f, ::Type{T}, values) where {T} = Union{Missing, T}[x === missing ? missing : f(x) for x in values]

function _percent(p)
    percent = round(p * 100; sigdigits = 6)
    return string(isinteger(percent) ? Int(percent) : percent, '%')
end

"""A date or time in the format of Python, but always with fractions of a second. `describe` removes those of `0`."""
function _time_text(expr, T)
    T <: Union{Dates.Period, Dates.CompoundPeriod} && return Dt.strftime(expr, "polars")
    return Dt.strftime(expr, T === Date ? "%F" : T === Time ? "%T%.6f" : T === DateTime ? "%F %T%.6f" : "%F %T%.6f%:z")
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
    names = map(names) do name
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
