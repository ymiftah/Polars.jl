# Guide chapter 16: visualizing data (only the data preparation)
using CategoricalArrays
value("g16-01", string(Polars.version()), string(Polars.version()))
trips = read_parquet("data/citibike/*.parquet")
show(stdout, MIME"text/plain"(), select(head(trips, 5), nth(1), nth(2), nth(3), nth(4))); println()
ran("g16-02", trips)
skip("g16-03", "plotting", "import altair")
duration_h = Dt.total_seconds(col("duration")) / 3600
speed_cols = (col("distance"), duration_h, col("bike_type"))
trips_speed = with_columns(select(trips, speed_cols...), (col("distance") / col("duration")) |> alias("speed"))
check("g16-04", trips_speed)
skip("g16-05", "plotting", "MaxRowsError of altair")
trips_speed = with_columns(select(filter(trips, col("station_start") == "W 70 St & Amsterdam Ave"), speed_cols...), (col("distance") / col("duration")) |> alias("speed"))
check("g16-06", trips_speed)
for id in ["g16-07", "g16-08", "g16-09"]
    skip(id, "plotting", "altair")
end
trips_type_counts = collect(agg(group_by(lazy(trips), "rider_type", "bike_type"), len()))
check("g16-10", trips_type_counts)
for id in ["g16-11", "g16-12", "g16-13"]
    skip(id, "plotting", "no data preparation beyond trips_speed[\"distance\"]")
end
distance = trips_speed[:distance]
println("series: ", length(distance))
trips_hour_num_speed = lazy(sort(trips, "datetime_start")) |>
    lf -> group_by_dynamic(lf, "datetime_start"; every = "1h") |>
    g -> agg(g, len() |> alias("num_trips"), median(col("distance") / (Dt.total_seconds(col("duration")) / 3600)) |> alias("speed")) |>
    lf -> filter(lf, col("datetime_start") > date(2024, 3, 26)) |> collect
check("g16-14", trips_hour_num_speed)
for id in ["g16-15", "g16-16", "g16-17"]
    skip(id, "plotting", "hvplot/altair")
end
trips_per_day_hour = collect(agg(group_by_dynamic(lazy(sort(trips, "datetime_start")), "datetime_start"; every = "1h"), len()))
ran("g16-18", trips_per_day_hour)
skip("g16-19", "plotting", "hvplot error")
heat = select(trips_per_day_hour, Dt.day(col("datetime_start")) |> alias("day"), Dt.hour(col("datetime_start")) |> alias("hour"), "len")
ran("g16-20", heat; note = "data for the heatmap: day, hour, len; the drawing is skipped")
for id in ["g16-21", "g16-22", "g16-23", "g16-24", "g16-25", "g16-26"]
    skip(id, "plotting", "hvplot")
end
ran("g16-27", filter(trips_hour_num_speed, col("num_trips") > 9000))
trips_per_hour = collect(with_columns(agg(group_by_dynamic(lazy(sort(trips, "datetime_start")), "datetime_start", ["borough_start"]; every = "1h"), len()), Dt.date(col("datetime_start")) |> alias("date")))
check("g16-28", trips_per_hour)
for id in ["g16-29", "g16-30", "g16-31", "g16-32", "g16-33", "g16-34"]
    skip(id, "plotting", "no data preparation")
end
ran("g16-35", filter(trips_hour_num_speed, col("num_trips") > 9000))
trips_speed = collect(
    sort(
        with_columns(
            filter(
                agg(
                    group_by(lazy(trips), "neighborhood_start", "neighborhood_end"),
                    median(Dt.total_seconds(col("duration"))) / 60,
                    median(col("distance")),
                    first(col("borough_start")),
                    first(col("borough_end")),
                    len()
                ),
                (col("len") > 30) & (col("distance") > 0.2) & (col("neighborhood_start") != col("neighborhood_end"))
            ),
            (col("distance") / col("duration")) |> alias("speed")
        ), "borough_start"
    )
)
check("g16-36", trips_speed)
ran("g16-37", filter(trips_speed, col("borough_start") == col("borough_end")))
r = with_columns(filter(trips_speed, col("borough_start") != col("borough_end")), ("From " + col("borough_start")) |> alias("borough_start"))
ran("g16-38", r)
g = agg(
    group_by(lazy(trips), col("station_start") |> alias("station"), Dt.date(col("datetime_start")) |> alias("date")),
    first(col("borough_start")) |> alias("borough"),
    first(col("neighborhood_start")) |> alias("neighborhood"),
    len() |> alias("num_rides"),
    mean(col("rider_type") == "member") |> alias("percent_member"),
    mean(col("bike_type") == "electric") |> alias("percent_electric")
)
g = agg(
    group_by(sort(g, "date"), "station"),
    first(Selectors.as_expr(Selectors.string())),
    mean(Selectors.as_expr(Selectors.numeric())),
    col("num_rides") |> alias("rides_per_day")
)
g = sort(g, "num_rides"; rev = true)
h = agg(group_by(g, "borough"; maintain_order = true), head(col("*"), 3))
busiest_stations = collect(explode(h, ["station", "neighborhood", "num_rides", "percent_member", "percent_electric", "rides_per_day"]))
check("g16-39", busiest_stations)
for id in ["g16-40", "g16-41", "g16-42"]
    skip(id, "plotting", "great_tables")
end
try
    println(agg(group_by(lazy(trips), "borough_start"), first(Selectors.string())) |> collect |> size)
catch e
    println("first(Selectors.string()): ", first(sprint(showerror, e), 200))
end
