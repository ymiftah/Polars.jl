# Time series

Polars has native support for dates, times, datetimes, durations, and time zones, along with dedicated operations for calendar extraction, resampling, rolling time windows, and gap filling.

```@setup time-series
using Polars, Chain, Dates
```

## Parsing dates and datetimes

Parse string columns into `Date` or `DateTime` columns using `Strings.to_date` and `Strings.to_datetime`:

```@example time-series
raw = DataFrame((;
    date_str = ["2024-01-01", "2024-01-02", "2024-01-03"],
    ts_str = ["2024-01-01 09:15:00", "2024-01-02 14:30:00", "2024-01-03 18:45:00"],
))

select(
    raw,
    col("date_str") |> Strings.to_date(; format = "%Y-%m-%d") |> alias("date"),
    col("ts_str") |> Strings.to_datetime(; format = "%Y-%m-%d %H:%M:%S") |> alias("ts"),
)
```

When reading CSV files, pass `try_parse_dates = true` to `read_csv` or `scan_csv` to parse date/datetime columns automatically.

## Extracting calendar components with `Dt`

The `Dt` namespace extracts calendar fields, truncates or rounds timestamps, shifts by duration strings, and formats dates back to strings:

```@example time-series
events = DataFrame((;
    ts = [
        DateTime(2024, 1, 1, 9, 15),
        DateTime(2024, 1, 1, 14, 45),
        DateTime(2024, 1, 2, 10, 30),
        DateTime(2024, 1, 3, 16, 20),
        DateTime(2024, 1, 6, 11, 0),
    ],
    store = ["A", "A", "A", "A", "A"],
    sales = [10.0, 25.0, 15.0, 30.0, 40.0],
))

select(
    events,
    col("ts"),
    col("ts") |> Dt.year |> alias("year"),
    col("ts") |> Dt.weekday |> alias("weekday"), # 1 = Monday, 7 = Sunday
    col("ts") |> Dt.truncate("1d") |> alias("day"),
    col("ts") |> Dt.strftime("%Y-%m-%d %H:%M") |> alias("formatted"),
)
```

Calendar expressions compose directly with `group_by`—for instance, comparing weekday versus weekend sales:

```@example time-series
@chain events begin
    lazy
    with_columns(((col("ts") |> Dt.weekday) >= 6) |> alias("is_weekend"))
    group_by("is_weekend"; maintain_order = true)
    agg(col("sales") |> sum |> alias("total_sales"))
    collect
end
```

## Computing with dates

The difference of two dates is a length of time, and a period of Julia can be added to a column, also `Month(1)` or `Year(1)`. `Dt.offset_by` takes a length of time as text, or from another column. `Dt.add_business_days` and [`business_day_count`](@ref) leave out weekends, and `holidays` if you name them:

```@example time-series
invoices = DataFrame((; sent = [Date(2024, 1, 31), Date(2024, 3, 28)], paid = [Date(2024, 2, 5), Date(2024, 4, 3)]))
select(
    invoices,
    (col("paid") - col("sent")) |> Dt.total_days |> alias("days"),
    business_day_count("sent", "paid") |> alias("business days"),
    (col("sent") + Day(14)) |> alias("due"),
    (col("sent") + Month(1)) |> alias("a month later"),
    col("sent") |> Dt.offset_by("1mo2d") |> alias("and two days"),
    col("sent") |> Dt.add_business_days(3) |> alias("reminder"),
)
```

## Dynamic grouping (`group_by_dynamic`)

`group_by_dynamic` groups rows into fixed calendar or duration windows over a **sorted** temporal column. Duration strings use units such as `"1d"`, `"4h"`, `"30m"`, and `"1mo"`:

```@example time-series
daily = @chain events begin
    lazy
    group_by_dynamic("ts"; every = "1d")
    agg(
        col("sales") |> sum |> alias("daily_sales"),
        len() |> alias("n_events"),
    )
    collect
end
```

To group dynamically *within* additional categorical keys (such as per store), pass them as the second positional argument:

```julia
@chain orders begin
    lazy
    group_by_dynamic("ts", ["store"]; every = "1d")
    agg(col("sales") |> sum |> alias("daily_sales"))
    collect
end
```

## Rolling time windows (`rolling`)

Unlike `group_by_dynamic` (which creates fixed buckets), `rolling` creates a time window anchored at *each* row's timestamp—useful for trailing moving averages over irregular timestamps:

```@example time-series
@chain daily begin
    lazy
    rolling("ts"; period = "3d")
    agg(col("daily_sales") |> mean |> alias("rolling_3d_avg"))
    collect
end
```

## Upsampling and filling gaps

`upsample` inserts missing timestamps to produce a regular time grid, filling data columns with `missing`. Combine it with `interpolate` or `forward_fill` to fill the gaps:

```@example time-series
sparse = DataFrame((;
    ts = DateTime(2024, 1, 1, 0) .+ Hour.([0, 2, 3]),
    value = [10.0, 20.0, 30.0],
))

@chain sparse begin
    upsample("ts"; every = "1h")
    with_columns(
        col("value") |> interpolate |> alias("linear"),
        col("value") |> forward_fill |> alias("ffill"),
    )
end
```

`interpolate` goes by the number of rows between two values. For timestamps with gaps of different lengths, `interpolate_by("ts")` goes by the time between them.

For grouped series, pass `by = ["store"]` to `upsample` so each group is upsampled on its own grid independently.

## Time zones

Use `Dt.replace_time_zone` to attach or remove a time zone label on wall-clock timestamps, and `Dt.convert_time_zone` to convert an existing time-zone-aware column to another IANA zone:

```julia
using Polars, Dates, TimeZones

df = DataFrame((; ts = DateTime(2024, 3, 15, 12, 0) .+ Hour.(0:2)))

select(
    df,
    col("ts") |> Dt.replace_time_zone("UTC") |> Dt.convert_time_zone("America/New_York") |> alias("ts_ny"),
)
```

!!! note "Materializing time-zone-aware columns"
    Queries on time-zone-aware columns run without extra dependencies. To read or display their values in Julia (as `ZonedDateTime`), load [TimeZones.jl](https://github.com/JuliaTime/TimeZones.jl) with `using TimeZones`.
