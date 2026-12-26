# Polars cookbook, chapter 9: Time Series Analysis

ran("c09-01", Polars.version())
lf = scan_csv("../data/toronto_weather.csv")
ran("c09-02")
check("c09-03", collect(head(lf)))
lf = with_columns(lf, col("temperature") - 273.15)
ran("c09-04")
check("c09-05", collect(head(lf)))

lf_date_parsed = scan_csv("../data/toronto_weather.csv"; try_parse_dates = true)
check("c09-06", collect(head(lf_date_parsed)))
ran("c09-07", collect_schema(lf_date_parsed))
println(collect_schema(lf_date_parsed))

lf = with_columns(lf, Strings.to_datetime(col("datetime")))
check("c09-08", collect(head(lf)))

check(
    "c09-09", collect(
        head(
            select(
                lf, "datetime",
                Dt.year(col("datetime")) |> alias("year"),
                Dt.month(col("datetime")) |> alias("month"),
                Dt.day(col("datetime")) |> alias("day"),
                Dt.time(col("datetime")) |> alias("time")
            )
        )
    )
)

filtered_lf = filter(lf, is_between(Dt.date(col("datetime")), DateTime(2017, 1, 1), DateTime(2017, 12, 31)) & (Dt.hour(col("datetime")) < 12))
check("c09-10", collect(head(filtered_lf)))

check(
    "c09-11", collect(
        head(
            select(
                filtered_lf,
                Lists.lengths(implode(unique(Dt.year(col("datetime"))))) |> alias("year_cnt"),
                Lists.lengths(implode(unique(Dt.hour(col("datetime"))))) |> alias("hour_cnt")
            )
        )
    )
)

tz = select(
    lf, "datetime",
    Dt.replace_time_zone(col("datetime"), "America/Toronto") |> alias("replaced_time_zone_toronto"),
    Dt.convert_time_zone(col("datetime"), "America/Toronto") |> alias("converted_time_zone_toronto")
)
check("c09-12", collect(head(tz)))

check(
    "c09-13", collect(
        head(
            select(
                lf, "datetime",
                (col("datetime") - duration(weeks = 5)) |> alias("minus_5weeks"),
                (col("datetime") + duration(milliseconds = 5)) |> alias("plus_5ms")
            )
        )
    )
)

check("c09-14", collect(head(select(lf, "datetime", "temperature", rolling_mean(col("temperature"), 3) |> alias("3hr_rollign_avg")))))

daily = agg(
    group_by(select(lf, Dt.date(col("datetime")) |> alias("date"), col("temperature")), col("date"); maintain_order = true),
    mean(col("temperature")) |> alias("daily_avg_temp")
)
check("c09-15", collect(head(daily)))

t = col("daily_avg_temp")
check(
    "c09-16", collect(
        head(
            select(
                daily, "date", "daily_avg_temp",
                rolling_mean(t, 3) |> alias("3day_rolling_avg"),
                rolling_min(t, 3) |> alias("3day_rolling_min"),
                rolling_max(t, 3) |> alias("3day_rolling_max")
            )
        )
    )
)

# c09-17: `mean(x).rolling(index_column=...)`, the expression form of rolling windows, and set_sorted
base = select(
    daily, "date", "daily_avg_temp",
    rolling_mean(t, 3) |> alias("3day_rolling_avg"),
    rolling_mean(t, 3; min_samples = 1) |> alias("3day_rolling_avg2")
)
gap("c09-17", "Expr.rolling(index_column, period) (window by time inside an expression); set_sorted"; workaround = "rolling(lf, \"date\"; period = \"3d\") + agg, joined back")
r3 = agg(rolling(daily, "date"; period = "3d"), mean(t) |> alias("3day_rolling_avg3"))
check("c09-17", head(collect(leftjoin(base, r3, "date"; maintain_order = :left)), 10))

gap("c09-18", "set_sorted"; workaround = "rolling works on sorted data without it")
check(
    "c09-18", head(
        collect(
            agg(
                rolling(daily, "date"; period = "3d"),
                t,
                mean(t) |> alias("3day_rolling_avg"),
                min(t) |> alias("3day_rolling_min"),
                max(t) |> alias("3day_rolling_max")
            )
        ), 10
    )
)

ran("c09-19", collect(select(daily, "date", "daily_avg_temp", rolling_mean(t, 60) |> alias("60day_rolling_avg")))) # plot data

gap("c09-20", "rolling_map (a user function on a rolling window)"; workaround = "map_batches that builds the windows in Julia")
get_range(nums) = maximum(nums) - minimum(nums)
rolling_apply(f, w) = s -> Series(name_of(s), Union{Missing, Float64}[i < w ? missing : f(s[(i - w + 1):i]) for i in 1:length(s)])
name_of(s) = Polars.name(s)
rm3 = with_columns(daily, map_batches(rolling_apply(get_range, 3), t; return_type = Float64) |> alias("3day_rolling_range"))
check("c09-20", collect(head(rm3)))
ran("c09-21", collect(rm3)) # plot data

weekly = agg(group_by_dynamic(lf, "datetime"; every = "1w"), round(mean(col("humidity")), 1))
check("c09-22", collect(head(weekly, 10)))
ran("c09-23", collect(filter(weekly, is_between(Dt.date(col("datetime")), DateTime(2012, 10, 1), DateTime(2012, 10, 31))))) # plot data

upsampled = select(upsample(collect(lf), "datetime"; every = "30m", stable = true), "datetime", col("humidity"))
check("c09-24", head(upsampled, 10))
filled = with_columns(upsampled, interpolate(col("humidity")))
check("c09-25", head(filled, 10))
ran("c09-26", filter(filled, is_between(Dt.date(col("datetime")), DateTime(2012, 10, 1), DateTime(2012, 10, 31)))) # plot data

gaps_lf = filter(lf, not(is_in(Dt.hour(col("datetime")), [13, 15, 16, 19])))
check("c09-27", head(select(upsample(collect(gaps_lf), "datetime"; every = "1h", stable = true), "datetime", col("humidity")), 10))

start = collect(select(lf, min(col("datetime"))))[:datetime][1]
stop = collect(select(lf, max(col("datetime"))))[:datetime][1]
range_lf = lazy(select(DataFrame((;)), datetime_range(start, stop; interval = "30m") |> alias("datetime")))
check("c09-28", head(collect(select(leftjoin(range_lf, lf, "datetime"; maintain_order = :left), "datetime", col("humidity"))), 10))

ran("c09-29")
lf = scan_csv("../data/historical_temperatures.csv"; try_parse_dates = true)
ran("c09-30")
check("c09-31", collect(head(lf)))
check("c09-32", collect(sort(unique(select(lf, "city")), col("city"))))
gap("c09-33", "GroupBy.head"; workaround = "filter(int_range(0, len()) |> over(\"city\") < 3)")
top3(q) = filter(q, over(int_range(0, len()), "city") < 3)
check("c09-33", collect(select(top3(lf), "city", "datetime", "temperature")); note = "row order of group_by.head is by group")

time_col, entity_col, value_col = collect_schema(lf).names
y = agg(
    group_by_dynamic(lf, time_col, [col(String(entity_col))]; every = "1mo"),
    round(mean(col("temperature")) - 273.15, 1)
)
ran("c09-34")
check("c09-35", collect(top3(y)))
skip("c09-36", "third party", "functime train_test_split")
skip("c09-37", "third party", "functime")
skip("c09-38", "third party", "functime linear_model")
skip("c09-39", "third party", "functime")
skip("c09-40", "third party", "functime")
skip("c09-41", "third party", "functime")
ran("c09-42", collect(y)) # plot data
ran("c09-43", collect(head(y))) # functime ts.* and calendar effects are third party
skip("c09-44", "docs")
