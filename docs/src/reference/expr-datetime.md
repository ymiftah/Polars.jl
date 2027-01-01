# [Datetime](@id expr-datetime)

The `Dt` namespace (matching Python Polars' `Expr.dt`) provides calendar component extraction, rounding, formatting, duration decomposition, and time-zone operations on `Date`, `DateTime`, `Time`, and `Duration` columns.

```@setup dt
using Polars, Chain, Dates
```

## Component extraction

```@docs
Polars.Dt.year
Polars.Dt.month
Polars.Dt.quarter
Polars.Dt.week
Polars.Dt.day
Polars.Dt.hour
Polars.Dt.minute
Polars.Dt.second
Polars.Dt.millisecond
Polars.Dt.microsecond
Polars.Dt.nanosecond
Polars.Dt.weekday
Polars.Dt.ordinal_day
Polars.Dt.date
Polars.Dt.time
Polars.Dt.datetime
Polars.Dt.epoch
Polars.Dt.timestamp
Polars.Dt.iso_year
Polars.Dt.is_leap_year
Polars.Dt.century
Polars.Dt.millennium
```

```@example dt
df = DataFrame((; ts = DateTime(2024, 3, 15, 14, 30, 45) .+ Hour.(0:2)))
select(
    df,
    col("ts"),
    col("ts") |> Dt.year |> alias("year"),
    col("ts") |> Dt.month |> alias("month"),
    col("ts") |> Dt.day |> alias("day"),
    col("ts") |> Dt.weekday |> alias("weekday"),
)
```

```@example dt
select(
    df,
    col("ts") |> Dt.date |> alias("date"),
    col("ts") |> Dt.time |> alias("time"),
    col("ts") |> Dt.iso_year |> alias("iso_year"),
    col("ts") |> Dt.is_leap_year |> alias("is_leap_year"),
)
```

## Rounding and formatting

```@docs
Polars.Dt.truncate
Polars.Dt.round
Polars.Dt.offset_by
Polars.Dt.month_start
Polars.Dt.month_end
Polars.Dt.days_in_month
Polars.Dt.strftime
Polars.Dt.to_string
```

Duration intervals are Polars duration strings (`"1d"`, `"4h"`, `"30m"`, `"5s"`) or `Dates` periods (`Day(1)`, `Hour(4)`). `Dt.to_string` is an alias for `Dt.strftime`.

```@example dt
select(
    df,
    col("ts") |> Dt.truncate("1h") |> alias("trunc"),
    col("ts") |> Dt.round("1h") |> alias("rounded"),
    col("ts") |> Dt.offset_by("+1d") |> alias("plus_1d"),
    col("ts") |> Dt.month_end |> alias("month_end"),
    col("ts") |> Dt.strftime("%Y-%m-%d") |> alias("formatted"),
)
```

Periods can also be added and subtracted with `+` and `-`. Adding months or years gives the last day of the month where the day does not exist, as in Julia:

```@example dt
select(
    df,
    col("ts") + Month(1) |> alias("next_month"),
    col("ts") - Hour(2) |> alias("earlier"),
)
```

## Combining and replacing components

```@docs
Polars.Dt.combine
Polars.Dt.replace
```

```@example dt
select(
    DataFrame((; d = [Date(2024, 3, 15)])),
    col("d") |> Dt.combine(Time(9, 30)) |> alias("combined"),
)
```

```@example dt
select(
    df,
    col("ts") |> Dt.replace(; year = 2000, hour = 0) |> alias("replaced"),
)
```

## Business days

```@docs
Polars.Dt.is_business_day
Polars.Dt.add_business_days
business_day_count
```

```@example dt
@chain DataFrame((; order = Date.(2024, 12, [23, 24, 27]))) begin
    with_columns(due = col("order") |> Dt.add_business_days(3; holidays = Date.(2024, 12, 25:26)))
    with_columns(work_days = business_day_count("order", "due"))
end
```

## Time unit

```@docs
Polars.Dt.cast_time_unit
Polars.Dt.with_time_unit
```

`Dt.cast_time_unit` rescales underlying values to the target unit (`:ns`, `:us`, `:ms`), whereas `Dt.with_time_unit` relabels the unit without rescaling.

## Duration components

```@docs
Polars.Dt.total_days
Polars.Dt.total_hours
Polars.Dt.total_minutes
Polars.Dt.total_seconds
Polars.Dt.total_milliseconds
Polars.Dt.total_microseconds
Polars.Dt.total_nanoseconds
```

Each `total_*` function truncates toward zero as `Int64` by default; pass `fractional = true` for an exact `Float64`.

```@example dt
df_dur = select(
    DataFrame((; ns = Int64[90_061_500_000_000, -3_600_000_000_000])),
    col("ns") |> cast(Dates.Nanosecond) |> alias("d"),
)
select(
    df_dur,
    col("d"),
    col("d") |> Dt.total_hours |> alias("hours"),
    col("d") |> Dt.total_seconds |> alias("seconds"),
    col("d") |> Dt.total_seconds(; fractional = true) |> alias("seconds_frac"),
)
```

## Time zones

```@docs
Polars.Dt.replace_time_zone
Polars.Dt.convert_time_zone
Polars.Dt.base_utc_offset
Polars.Dt.dst_offset
```

```julia
using Polars, Dates, TimeZones

df = DataFrame((; ts = DateTime(2024, 3, 15, 12, 0, 0) .+ Hour.(0:2)))
select(
    df,
    col("ts") |> Dt.replace_time_zone("UTC") |> Dt.convert_time_zone("America/New_York") |> alias("ts_ny"),
    col("ts") |> Dt.replace_time_zone("Europe/London") |> Dt.dst_offset |> alias("dst"),
)
```

!!! note
    Building and executing queries on time-zone-aware columns requires no extra dependencies. Materializing or displaying their values in Julia (as `ZonedDateTime`) requires loading [TimeZones.jl](https://github.com/JuliaTime/TimeZones.jl) (`using TimeZones`).

## Curried forms

`truncate`, `round`, `offset_by`, `strftime`, `to_string`, `timestamp`, all `total_*` functions, `replace_time_zone`, `convert_time_zone`, `combine`, `replace`, `cast_time_unit`, `with_time_unit`, `add_business_days`, `is_business_day`, `epoch`, and `second(; fractional = true)` all provide curried forms for `|>` pipelines (see [Curried forms for pipe-based composition](@ref)). Unary accessors (`year`, `month`, `weekday`, ...) work with `|>` directly.
