# Component-wise temporal constructors: `datetime`/`duration`/`date`/`time`/`from_epoch`.
# Sequence-generating range functions: `int_range`/`int_ranges`/`date_range`/`datetime_range`/
# `time_range`, those with a range in each row (`date_ranges`, ...), and `linear_space`/`linear_spaces`.

"""
    datetime(year, month, day; hour=0, minute=0, second=0, microsecond=0,
             time_unit::Symbol=:us, time_zone::Union{Nothing,AbstractString}=nothing,
             ambiguous="raise")::Polars.Expr
    datetime(year, month, day, hour, minute=0, second=0, microsecond=0; ...)::Polars.Expr

Constructs a `DateTime` column from its components, each of which is a number, an expression or the name of a
column. Distinct from [`cast_datetime`](@ref), which reinterprets/casts an existing value rather than building one from
parts. `ambiguous` controls how a local time that occurs twice (a DST fall-back) resolves -- same
values as `Dt.replace_time_zone`'s `ambiguous`, or an expression for them.

The output column has the name of `year`, which is `"literal"` for a plain number. If all of them are numbers, it is called `"datetime"`.
"""
function datetime(
        year, month, day; hour = 0, minute = 0, second = 0, microsecond = 0,
        time_unit::OptionName = :us, time_zone::Union{Nothing, AbstractString} = nothing,
        ambiguous::Union{AbstractString, ExprLike} = "raise"
    )
    year = _column_or_value(year)
    month = _column_or_value(month)
    day = _column_or_value(day)
    hour = _column_or_value(hour)
    minute = _column_or_value(minute)
    second = _column_or_value(second)
    microsecond = _column_or_value(microsecond)
    parts = (year, month, day, hour, minute, second, microsecond)
    return Expr(
        ambiguous isa ExprLike ?
            API.polars_expr_datetime_with_ambiguous(parts..., time_unit, _str(time_zone)..., ambiguous) :
            API.polars_expr_datetime(parts..., time_unit, _str(time_zone)..., _str(ambiguous)...)
    )
end
datetime(year, month, day, hour, minute = 0, second = 0, microsecond = 0; options...) =
    datetime(year, month, day; hour, minute, second, microsecond, options...)

export datetime

"""
    duration(; weeks=0, days=0, hours=0, minutes=0, seconds=0, milliseconds=0, microseconds=0,
              nanoseconds=nothing, time_unit::Union{Nothing,Symbol}=nothing)::Polars.Expr

Constructs a `Duration` column from its components, each of which is a number, an expression or the name of a
column, and may be negative. Distinct from [`cast_duration`](@ref), which reinterprets/casts an existing value.

By default, `time_unit` is `:ns` if `nanoseconds` is given, and `:us` otherwise.
"""
function duration(;
        weeks = 0, days = 0, hours = 0, minutes = 0, seconds = 0,
        milliseconds = 0, microseconds = 0, nanoseconds = nothing, time_unit::Union{Nothing, OptionName} = nothing
    )
    time_unit = something(time_unit, nanoseconds === nothing ? :us : :ns)
    nanoseconds = something(nanoseconds, 0)
    weeks = _column_or_value(weeks)
    days = _column_or_value(days)
    hours = _column_or_value(hours)
    minutes = _column_or_value(minutes)
    seconds = _column_or_value(seconds)
    milliseconds = _column_or_value(milliseconds)
    microseconds = _column_or_value(microseconds)
    nanoseconds = _column_or_value(nanoseconds)
    out = API.polars_expr_duration(
        weeks, days, hours, minutes, seconds, milliseconds, microseconds, nanoseconds, time_unit
    )
    return Expr(out)
end

export duration

"""
    date(year, month, day)::Polars.Expr

Constructs a `Date` column from its components, each of which is a number, an expression or the name of a
column.

Note: the output column is named `"date"`, not after the first argument.
"""
date(year, month, day) = alias(Dt.date(datetime(year, month, day)), "date")

export date

const _TimeComponent = Union{ExprLike, ColId, Real}

"""
    time(hour, minute=0, second=0, microsecond=0)::Polars.Expr
    Polars.time(hour, minute=0, second=0, microsecond=0)::Polars.Expr

Constructs a `Dates.Time` column from its components, each of which is a number, an expression or the name of a
column.

Note: the output column is named `"time"`, not after the first argument.

Note: `time` is a function of Julia, the time of the clock. It takes components if one of them is an expression, as in
`time(col("h"), 30)`. Without any, write `Polars.time("h", 30)`, or `lit(Time(9, 30))` for a single time.
"""
time(
    hour::_TimeComponent, minute::_TimeComponent = 0,
    second::_TimeComponent = 0, microsecond::_TimeComponent = 0,
) = alias(Dt.time(datetime(1970, 1, 1; hour, minute, second, microsecond)), "time")

# One method for each place that the first expression can have, as the others would take calls that have nothing to do with us.
const _NoExpr = Union{ColId, Real}
Base.time(hour::ExprLike, others::_TimeComponent...) = time(hour, others...)
Base.time(hour::_NoExpr, minute::ExprLike, others::_TimeComponent...) = time(hour, minute, others...)
Base.time(hour::_NoExpr, minute::_NoExpr, second::ExprLike, others::_TimeComponent...) = time(hour, minute, second, others...)
Base.time(hour::_NoExpr, minute::_NoExpr, second::_NoExpr, microsecond::ExprLike) = time(hour, minute, second, microsecond)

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
function from_epoch(expr::ExprLike, time_unit::OptionName = :s)
    time_unit = Symbol(time_unit)
    if time_unit in (:ns, :us)
        return cast_datetime(expr; time_unit)
    elseif time_unit == :s
        return cast_datetime(expr * _int64_literal(1_000_000); time_unit = :us)
    elseif time_unit == :ms
        return cast_datetime(expr * _int64_literal(1_000); time_unit = :us)
    elseif time_unit == :d
        return cast(expr, Date)
    else
        error("unknown time_unit $time_unit, expected one of (:ns, :us, :ms, :s, :d)")
    end
end
from_epoch(column::Union{AbstractString, Symbol}, time_unit::OptionName = :s) = from_epoch(_as_expr(column), time_unit)

export from_epoch

"""
    int_range(start, stop; step::Integer=1, dtype::Type=Int64)::Polars.Expr
    int_range(stop; step::Integer=1, dtype::Type=Int64)::Polars.Expr

Generate a range of integers. `start` and `stop` are numbers, or expressions or names of columns with a single
value; `stop` is exclusive (named `end` upstream -- `end` is a reserved word in Julia). With `stop` alone, `start`
is 0. `dtype` sets the result's integer element type.

See [`int_ranges`](@ref) for a range in each row.
"""
function int_range(start, stop; step::Integer = 1, dtype::Type = Int64)
    start = _column_or_value(start)
    stop = _column_or_value(stop)
    value_type = _plain_value_type_code(dtype)
    # Its bounds are `Int64`s all the same.
    dtype in (Int128, UInt128) && return cast(int_range(start, stop; step), dtype)
    value_type === nothing && error("could not use $dtype as an int_range dtype")
    return Expr(API.polars_expr_int_range(start, stop, step, value_type))
end
int_range(stop; options...) = int_range(0, stop; options...)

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
    return Expr(API.polars_expr_int_ranges(_column_or_value(start), _column_or_value(stop), _column_or_value(step), value_type))
end
int_ranges(stop; options...) = int_ranges(0, stop; options...)

export int_ranges

"""
    date_range(start, stop, interval="1d"; closed::Symbol=:both)::Polars.Expr

Create a column of type `Date` with a sequential range of dates from `start` to `stop` (inclusive
or exclusive per `closed`), separated by `interval`, such as `"1d"` or `Day(1)`, which can also be a keyword.
`start` and `stop` are `Date`s, or expressions or names of columns with a single one; `stop` is named `end` upstream
-- `end` is a reserved word in Julia.

See [`date_ranges`](@ref) for a range in each row.

```julia
select(DataFrame(), date_range(Date(2024, 1, 1), Date(2024, 1, 31), Week(1)))
```
"""
date_range(start, stop, every::DurationLike = "1d"; interval::DurationLike = every, closed::OptionName = :both) =
    _range(API.polars_expr_date_range, start, stop, interval, closed)

"""
    date_ranges(start, stop, interval="1d"; closed::Symbol=:both)::Polars.Expr

Create a column of date ranges: a `List` column, whose value in each row is the range from `start` to `stop`. See
[`date_range`](@ref) for the arguments, which are expressions, names of columns or values.

```julia
with_columns(df, date_ranges("first_day", "last_day") |> alias("days"))
```
"""
date_ranges(start, stop, every::DurationLike = "1d"; interval::DurationLike = every, closed::OptionName = :both) =
    _range(API.polars_expr_date_ranges, start, stop, interval, closed)

_range(f, start, stop, interval, options...) =
    Expr(f(_column_or_value(start), _column_or_value(stop), _str(_duration_string(interval))..., options...))

export date_range, date_ranges

"""
    datetime_range(start, stop, interval="1d"; closed::Symbol=:both,
                   time_unit::Union{Nothing,Symbol}=nothing,
                   time_zone::Union{Nothing,AbstractString}=nothing)::Polars.Expr

Create a column of type `Datetime` with a sequential range of datetimes from `start` to `stop`
(inclusive or exclusive per `closed`), separated by `interval`, such as `"1h"` or `Hour(1)`, which can also be a
keyword, at resolution `time_unit`. `start` and `stop` are `DateTime`s, or expressions or names of columns with a
single one; `stop` is named `end` upstream -- `end` is a reserved word in Julia. By default, `time_unit` is `:ns` if
`interval` has nanoseconds, and otherwise that of `start` and `stop`: `:us` for a `DateTime`.

See [`datetime_ranges`](@ref) for a range in each row.
"""
function datetime_range(
        start, stop, every::DurationLike = "1d"; interval::DurationLike = every, closed::OptionName = :both,
        time_unit::Union{Nothing, OptionName} = nothing, time_zone::Union{Nothing, AbstractString} = nothing
    )
    # Without a column, there is only our own `:us`, and the released library doesn't have the function for one.
    values = !(start isa Union{ExprLike, ColId} || stop isa Union{ExprLike, ColId})
    time_unit = something(time_unit, _datetime_unit(interval), values ? :us : _SAME_UNIT)
    f = time_unit === _SAME_UNIT ? API.polars_expr_datetime_range_in_unit : API.polars_expr_datetime_range
    return _range(f, start, stop, interval, closed, time_unit, _str(time_zone)...)
end

"""The unit of a range by its `interval`, or `nothing` for that of its `start` and `stop`."""
_datetime_unit(interval) = occursin("ns", _duration_string(interval)) ? :ns : nothing
const _SAME_UNIT = API.PolarsTimeUnitInvalid

"""
    datetime_ranges(start, stop, interval="1d"; closed::Symbol=:both,
                    time_unit::Union{Nothing,Symbol}=nothing,
                    time_zone::Union{Nothing,AbstractString}=nothing)::Polars.Expr

Create a column of datetime ranges: a `List` column, whose value in each row is the range from `start` to `stop`.
See [`datetime_range`](@ref) for the arguments, which are expressions, names of columns or values.
"""
datetime_ranges(
    start, stop, every::DurationLike = "1d"; interval::DurationLike = every, closed::OptionName = :both,
    time_unit::Union{Nothing, OptionName} = nothing, time_zone::Union{Nothing, AbstractString} = nothing
) = _range(
    API.polars_expr_datetime_ranges, start, stop, interval, closed,
    something(time_unit, _datetime_unit(interval), _SAME_UNIT), _str(time_zone)...
)

export datetime_range, datetime_ranges

const _DAY_START = Dates.Time(0)
const _DAY_END = Dates.Time(23, 59, 59, 999, 999)

"""
    time_range(start=Time(0), stop=Time(23, 59, 59, 999, 999), interval="1h"; closed::Symbol=:both)::Polars.Expr

Create a column of type `Time` with a sequential range of time values from `start` to `stop`
(inclusive or exclusive per `closed`), separated by `interval`, such as `"1h"` or `Hour(1)`, which can also be a
keyword. `start` and `stop` are `Dates.Time`s, or expressions or names of columns with a single one; `stop` is named
`end` upstream -- `end` is a reserved word in Julia. By default, the range is the whole day.

See [`time_ranges`](@ref) for a range in each row.
"""
time_range(start = _DAY_START, stop = _DAY_END, every::DurationLike = "1h"; interval::DurationLike = every, closed::OptionName = :both) =
    _range(API.polars_expr_time_range, start, stop, _within_a_day(interval), closed)

"""
    time_ranges(start=Time(0), stop=Time(23, 59, 59, 999, 999), interval="1h"; closed::Symbol=:both)::Polars.Expr

Create a column of time ranges: a `List` column, whose value in each row is the range from `start` to `stop`. See
[`time_range`](@ref) for the arguments, which are expressions, names of columns or values.
"""
time_ranges(start = _DAY_START, stop = _DAY_END, every::DurationLike = "1h"; interval::DurationLike = every, closed::OptionName = :both) =
    _range(API.polars_expr_time_ranges, start, stop, _within_a_day(interval), closed)

"""The interval of a range of times, which polars would take for 0 if it has days."""
function _within_a_day(interval)
    unit = match(r"\d(y|q|mo|w|d)", _duration_string(interval))
    unit === nothing || throw(ArgumentError("the interval of a range of times has to be in hours or smaller units, and not in \"$(unit[1])\""))
    return interval
end

export time_range, time_ranges

"""
    linear_space(start, stop, num_samples; closed::Symbol=:both)::Polars.Expr

Generate a series of equally-spaced points: `num_samples` of them, which can also be a keyword, from `start` to
`stop`. Each of the three is a value, or an expression or the name of a column with a single one. `start` and `stop`
can be numbers, `Date`s, `DateTime`s or lengths of time.

`closed` is which of `start` and `stop` are among the points: `:both` (default), `:left`, `:right` or `:none`.

```julia
select(DataFrame(), linear_space(0, 1, 5))   # 0.0, 0.25, 0.5, 0.75, 1.0
```

Note: `stop` is named `end` in Python, which is a reserved word in Julia. Its name for the column is that of
`start`, as in Python, or `literal` for a value.
"""
linear_space(start, stop, n = nothing; num_samples = _required(n, "num_samples"), closed::OptionName = :both) =
    Expr(API.polars_expr_linear_space(_column_or_value(start), _column_or_value(stop), _column_or_value(num_samples), closed))

"""
    linear_spaces(start, stop, num_samples; closed::Symbol=:both, as_array::Bool=false)::Polars.Expr

Create a column of linearly-spaced sequences: a `List` column, whose value in each row is the
[`linear_space`](@ref) of `start`, `stop` and `num_samples` there. With `as_array`, it is an `Array` column, and
`num_samples` has to be a number.
"""
linear_spaces(start, stop, n = nothing; num_samples = _required(n, "num_samples"), closed::OptionName = :both, as_array::Bool = false) = Expr(
    API.polars_expr_linear_spaces(
        _column_or_value(start), _column_or_value(stop), _column_or_value(num_samples), closed, as_array
    )
)

_required(x, name) = x
_required(::Nothing, name) = throw(ArgumentError("`$name` is missing"))

export linear_space, linear_spaces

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
    return Expr(API.polars_expr_business_day_count(_column_or_value(start), _column_or_value(stop), _week_mask(week_mask), _holidays(holidays)))
end
export business_day_count

"""
    date_diff(start, stop, unit::Symbol)::Polars.Expr

Count the `unit` boundaries crossed from `start` to `stop`: how often the calendar or clock moves into a new `unit` on the way. So from 2024-01-31 to
2024-02-01 it is 1 month, and from 2024-01-01 to 2024-01-31 it is 0 months. The count is negative if `stop` is before `start`.

- `start`, `stop`: dates, `DateTime`s, times of day, or expressions or names of columns with them. A date next to a `DateTime` is its midnight.
- `unit`: `:year`, `:quarter`, `:month`, `:week` (which starts on Monday), `:day`, `:hour`, `:minute`, `:second`, `:millisecond`, `:microsecond` or
  `:nanosecond`. For times of day, it has to be shorter than a day.

```julia
with_columns(df, date_diff("start", "stop", :month) |> alias("months"))
```
"""
date_diff(start, stop, unit::OptionName) = Expr(API.polars_expr_date_diff(_column_or_value(start), _column_or_value(stop), unit))
export date_diff

const _WEEK_MASK = (true, true, true, true, true, false, false)

"""The C argument of a `week_mask`: 7 `Bool`s."""
function _week_mask(week_mask)
    week_mask isa AbstractString &&
        throw(ArgumentError("`week_mask` is a vector of 7 `Bool`s, for Monday to Sunday, such as $_WEEK_MASK"))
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
