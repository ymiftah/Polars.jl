# Component-wise temporal constructors: `datetime`/`duration`/`date`/`Base.time`/`from_epoch`.
# Sequence-generating range functions: `int_range`/`int_ranges`/`date_range`/`datetime_range`/
# `time_range` (the `range` Cargo feature). Out of scope: the per-row `date_ranges`/
# `datetime_ranges`/`time_ranges` (list-valued) variants and `linear_space`/`linear_spaces`.

"""
    datetime(year, month, day; hour=0, minute=0, second=0, microsecond=0,
             time_unit::Symbol=:us, time_zone::Union{Nothing,AbstractString}=nothing,
             ambiguous::AbstractString="raise")::Polars.Expr

Constructs a `DateTime` column from component expressions (or plain scalars). Distinct from
[`cast_datetime`](@ref), which reinterprets/casts an existing value rather than building one from
parts. `ambiguous` controls how a local time that occurs twice (a DST fall-back) resolves -- same
values as `Dt.replace_time_zone`'s `ambiguous`.

Note: the output column is named `"datetime"`, not after the first argument.
"""
function datetime(
        year, month, day; hour = 0, minute = 0, second = 0, microsecond = 0,
        time_unit::Symbol = :us, time_zone::Union{Nothing, AbstractString} = nothing,
        ambiguous::AbstractString = "raise"
    )
    year = convert(Expr, year)
    month = convert(Expr, month)
    day = convert(Expr, day)
    hour = convert(Expr, hour)
    minute = convert(Expr, minute)
    second = convert(Expr, second)
    microsecond = convert(Expr, microsecond)
    out = API.polars_expr_datetime(
        year, month, day, hour, minute, second, microsecond, time_unit, _str(time_zone)..., _str(ambiguous)...
    )
    return Expr(out)
end

export datetime

"""
    duration(; weeks=0, days=0, hours=0, minutes=0, seconds=0, milliseconds=0, microseconds=0,
              nanoseconds=nothing, time_unit::Union{Nothing,Symbol}=nothing)::Polars.Expr

Constructs a `Duration` column from component expressions (or plain scalars), each may be
negative. Distinct from [`cast_duration`](@ref), which reinterprets/casts an existing value.

By default, `time_unit` is `:ns` if `nanoseconds` is given, and `:us` otherwise.
"""
function duration(;
        weeks = 0, days = 0, hours = 0, minutes = 0, seconds = 0,
        milliseconds = 0, microseconds = 0, nanoseconds = nothing, time_unit::Union{Nothing, Symbol} = nothing
    )
    time_unit = something(time_unit, nanoseconds === nothing ? :us : :ns)
    nanoseconds = something(nanoseconds, 0)
    weeks = convert(Expr, weeks)
    days = convert(Expr, days)
    hours = convert(Expr, hours)
    minutes = convert(Expr, minutes)
    seconds = convert(Expr, seconds)
    milliseconds = convert(Expr, milliseconds)
    microseconds = convert(Expr, microseconds)
    nanoseconds = convert(Expr, nanoseconds)
    out = API.polars_expr_duration(
        weeks, days, hours, minutes, seconds, milliseconds, microseconds, nanoseconds, time_unit
    )
    return Expr(out)
end

export duration

"""
    date(year, month, day)::Polars.Expr

Constructs a `Date` column from component expressions (or plain scalars). Composes
[`datetime`](@ref) + `Dt.date` (this package has no separate Rust-side `Date` constructor --
neither does upstream py-polars, whose own `pl.date` does the same composition in Python), and
matches upstream's own explicit `.alias("date")` on the result -- `datetime`'s own output name
(currently always `"datetime"`, see its docstring) would otherwise leak through unchanged, since
`Dt.date` (a plain namespaced extraction) does not rename its input.
"""
date(year, month, day) = alias(Dt.date(datetime(year, month, day)), "date")

export date

const _TimeComponent = Union{Expr, Real}

"""
    Base.time(hour, minute=0, second=0, microsecond=0)::Polars.Expr

Constructs a `Dates.Time` column from component expressions (or plain scalars). Extends
`Base.time` (which takes no arguments and returns wall-clock seconds) rather than shadowing it --
same precedent as this package's `Base.get`/`Base.sort`/`Base.tail` extensions in
`src/expr/expr.jl`.

Arguments are constrained to `Expr`/`Real` rather than left untyped: `time` is both a `Base`
function and exported from here, so an `Any`-typed extension would capture *every* two-to-four
argument `time(...)` call in any downstream session, turning what should be a `MethodError` into a
confusing failure inside expression construction. Aliased to `"time"` on the result, matching
upstream's own explicit `.alias("time")` -- see [`date`](@ref)'s docstring for why this is needed
rather than relying on `datetime`'s output name.
"""
Base.time(
    hour::_TimeComponent, minute::_TimeComponent = 0,
    second::_TimeComponent = 0, microsecond::_TimeComponent = 0,
) = alias(Dt.time(datetime(1970, 1, 1; hour, minute, second, microsecond)), "time")

export time

"""
    from_epoch(column, time_unit::Symbol=:s)::Polars.Expr

Interprets `column` (the name or an expression of a numeric column) as a count of `time_unit`s since the Unix epoch and
constructs the corresponding `Date`/`DateTime` column -- the inverse of `Dt.epoch`. Mirrors
upstream `pl.from_epoch`'s own scaling exactly (`py-polars/src/polars/functions/lazy.py`): `:ns`/
`:us` are a direct physical cast to `Datetime` at that same resolution; `:s`/`:ms` are scaled up
to *microseconds* first (`:s` x1_000_000, `:ms` x1_000) and always land on `Datetime(:us)` --
**not** a direct physical cast to `Datetime(:ms)`, which would silently truncate a fractional-
second/sub-millisecond input; `:d` casts to `Date`, whose physical representation is already
days-since-epoch.
"""
function from_epoch(expr::ExprLike, time_unit::Symbol = :s)
    if time_unit in (:ns, :us)
        return cast_datetime(expr; time_unit)
    elseif time_unit == :s
        return cast_datetime(expr * convert(Expr, 1_000_000); time_unit = :us)
    elseif time_unit == :ms
        return cast_datetime(expr * convert(Expr, 1_000); time_unit = :us)
    elseif time_unit == :d
        return cast(expr, Date)
    else
        error("unknown time_unit $time_unit, expected one of (:ns, :us, :ms, :s, :d)")
    end
end
from_epoch(column::Union{AbstractString, Symbol}, time_unit::Symbol = :s) = from_epoch(_as_expr(column), time_unit)

export from_epoch

"""
    int_range(start, stop; step::Integer=1, dtype::Type=Int64)::Polars.Expr

Generate a range of integers. `start`/`stop` may be expressions or plain scalars; `stop` is
exclusive (named `end` upstream -- `end` is a reserved word in Julia). `dtype` sets the result's
integer element type.

See [`int_ranges`](@ref) for a range in each row.
"""
function int_range(start, stop; step::Integer = 1, dtype::Type = Int64)
    start = convert(Expr, start)
    stop = convert(Expr, stop)
    value_type = _plain_value_type_code(dtype)
    value_type === nothing && error("could not use $dtype as an int_range dtype")
    return Expr(API.polars_expr_int_range(start, stop, step, value_type))
end

export int_range

"""
    int_ranges(start, stop; step=1, dtype::Type=Int64)::Polars.Expr
    int_ranges(stop; step=1, dtype::Type=Int64)::Polars.Expr

Generate a range of integers for each row of the input columns: a `List` column, whose value in each row
is the integers from `start` to `stop`, which is exclusive (named `end` upstream). `start`, `stop` and
`step` are each a number, the name of a column or an expression. With `stop` alone, `start` is 0. `dtype`
sets the integer type of the elements.

```julia
with_columns(df, int_ranges("start", "stop") |> alias("ranges"))
```
"""
function int_ranges(start, stop; step = 1, dtype::Type = Int64)
    value_type = _plain_value_type_code(dtype)
    value_type === nothing && error("could not use $dtype as an int_ranges dtype")
    step isa Number && iszero(step) && throw(ArgumentError("`step` of `int_ranges` can't be 0"))
    return Expr(API.polars_expr_int_ranges(_range_bound(start), _range_bound(stop), _range_bound(step), value_type))
end
int_ranges(stop; options...) = int_ranges(0, stop; options...)

"""A bound of the ranges of each row: a string is the name of a column, as nothing else makes sense."""
_range_bound(x::ColId) = col(String(x))
_range_bound(x) = convert(Expr, x)

export int_ranges

"""
    date_range(start, stop; interval="1d", closed::Symbol=:both)::Polars.Expr

Create a column of type `Date` with a sequential range of dates from `start` to `stop` (inclusive
or exclusive per `closed`), separated by `interval`, such as `"1h"` or `Hour(1)`. `start`/`stop` may be expressions or plain
scalars (e.g. `Date`s); `stop` is named `end` upstream -- `end` is a reserved word in Julia.

Note: only the `start`/`stop`/`interval` argument combination is wrapped -- the `num_samples`-driven
combination (`start` and `num_samples` without `stop`, etc.) and the per-row `date_ranges`
(list-valued) variant are not exposed by this package.
"""
function date_range(start, stop; interval::DurationLike = "1d", closed::Symbol = :both)
    start = convert(Expr, start)
    stop = convert(Expr, stop)
    return Expr(API.polars_expr_date_range(start, stop, _str(_duration_string(interval))..., closed))
end

export date_range

"""
    datetime_range(start, stop; interval="1d", closed::Symbol=:both,
                   time_unit::Union{Nothing,Symbol}=nothing,
                   time_zone::Union{Nothing,AbstractString}=nothing)::Polars.Expr

Create a column of type `Datetime` with a sequential range of datetimes from `start` to `stop`
(inclusive or exclusive per `closed`), separated by `interval`, such as `"1h"` or `Hour(1)`, at resolution `time_unit`.
`start`/`stop` may be expressions or plain scalars (e.g. `DateTime`s); `stop` is named `end`
upstream -- `end` is a reserved word in Julia. By default, `time_unit` is `:ns` if `interval` has
nanoseconds, and `:us` otherwise.

Note: only the `start`/`stop`/`interval` argument combination is wrapped -- the `num_samples`-driven
combination and the per-row `datetime_ranges` (list-valued) variant are not exposed by this
package.
"""
function datetime_range(
        start, stop; interval::DurationLike = "1d", closed::Symbol = :both,
        time_unit::Union{Nothing, Symbol} = nothing, time_zone::Union{Nothing, AbstractString} = nothing,
    )
    time_unit = something(time_unit, occursin("ns", _duration_string(interval)) ? :ns : :us)
    start = convert(Expr, start)
    stop = convert(Expr, stop)
    out = API.polars_expr_datetime_range(start, stop, _str(_duration_string(interval))..., closed, time_unit, _str(time_zone)...)
    return Expr(out)
end

export datetime_range

"""
    time_range(start, stop; interval="1h", closed::Symbol=:both)::Polars.Expr

Create a column of type `Time` with a sequential range of time values from `start` to `stop`
(inclusive or exclusive per `closed`), separated by `interval`, such as `"1h"` or `Hour(1)`. `start`/`stop` may be expressions or
plain scalars (e.g. `Dates.Time`s); `stop` is named `end` upstream -- `end` is a reserved word in
Julia.

Note: only the singular, row-independent range is wrapped -- the per-row `time_ranges`
(list-valued) variant is not exposed by this package.
"""
function time_range(start, stop; interval::DurationLike = "1h", closed::Symbol = :both)
    start = convert(Expr, start)
    stop = convert(Expr, stop)
    return Expr(API.polars_expr_time_range(start, stop, _str(_duration_string(interval))..., closed))
end

export time_range

"""
    business_day_count(start, stop; week_mask=(true, true, true, true, true, false, false),
                       holidays=Date[])::Polars.Expr

Count the number of business days between `start` and `stop` (not including `stop`). They are `Date`s, or
expressions such as `col("start")`; a string is the name of a column. `stop` is named `end` upstream --
`end` is a reserved word in Julia. If `stop` is before `start`, the result is negative.

- `week_mask`: which days of the week are business days, from Monday to Sunday.
- `holidays`: a vector of `Date`s that are no business days, or an expression with a list of them for each
  row.

See [`Dt.add_business_days`](@ref) and [`Dt.is_business_day`](@ref) for more on business days.
"""
function business_day_count(start, stop; week_mask = _WEEK_MASK, holidays = Date[])
    return Expr(API.polars_expr_business_day_count(_count(start), _count(stop), _week_mask(week_mask), _holidays(holidays)))
end
export business_day_count

const _WEEK_MASK = (true, true, true, true, true, false, false)

"""The C argument of a `week_mask`: 7 `Bool`s."""
function _week_mask(week_mask)
    days = collect(Bool, week_mask)
    length(days) == 7 || throw(ArgumentError("`week_mask` must have 7 values, for Monday to Sunday, got $(length(days))"))
    any(days) || throw(ArgumentError("`week_mask` must have at least one business day"))
    return days
end

"""One list of all holidays, which is what polars wants."""
_holidays(holidays::ExprLike) = convert(Expr, holidays)
function _holidays(holidays)
    applicable(iterate, holidays) && all(day -> day isa Union{Date, DateTime}, holidays) || throw(
        ArgumentError(
            "expected `holidays` as a vector of `Date`s, or as an expression with a list of them for each row, " *
                "such as `col(\"holidays\")`, got $(repr(holidays))"
        )
    )
    return implode(convert(Expr, collect(Date, holidays)))
end
