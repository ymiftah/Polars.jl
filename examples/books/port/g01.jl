# Python Polars: The Definitive Guide, chapter 1: Introducing Polars (an ETL showcase with 2.66 million bike trips)

ran("g01-01", Polars.version())
skip("g01-02", "docs", "builds the book's Rust plugin; two Julia functions replace it below")
skip("g01-03", "docs", "restarts the notebook")
ran("g01-04")
skip("g01-05", "docs", "installs unzip")
skip("g01-06", "docs", "downloads the file")
skip("g01-07", "docs", "shell commands")

# Station ids look like numbers in the first rows, and are text further down.
options = (; try_parse_dates = true, schema_overrides = Dict("start_station_id" => String, "end_station_id" => String))
t = time()
trips = sort(read_csv("data/citibike/202403-citibike-tripdata.csv"; options...), "started_at")
println("read_csv: ", round(time() - t; digits = 2), " s")
value("g01-08", size(trips, 1), 2663295)

gap("g01-09", "df[:, 1:4]: some columns by position"; workaround = "select(df, Selectors.by_index(0:3))")
foreach(r -> println(devnull, select(trips, Selectors.by_index(collect(r .- 1)))), (1:4, 5:8, 9:13))
ran("g01-09")
skip("g01-10", "docs", "shell command")

neighborhoods = read_json("data/citibike/nyc-neighborhoods.geojson")
neighborhoods = explode(select(neighborhoods, "features"), "features")
neighborhoods = select(unnest(unnest(neighborhoods, "features"), "properties"), "neighborhood", "borough", "geometry")
neighborhoods = with_columns(unnest(neighborhoods, "geometry"), Lists.first(col("coordinates")) |> alias("polygon"))
neighborhoods = sort(filter(select(neighborhoods, "neighborhood", "borough", "polygon"), col("borough") != "Staten Island"), "neighborhood")
check("g01-11", neighborhoods)

neighborhoods_coords = explode(with_row_index(neighborhoods, "id"), "polygon")
neighborhoods_coords = with_columns(neighborhoods_coords, Lists.first(col("polygon")) |> alias("lon"), Lists.last(col("polygon")) |> alias("lat"))
check("g01-12", drop(neighborhoods_coords, "polygon"))

stations = agg(
    group_by(trips, col("start_station_name") |> alias("station")),
    median(col("start_lng")) |> alias("lon"), median(col("start_lat")) |> alias("lat"),
)
stations = drop_nulls(sort(stations, "station"))
check("g01-13", stations)
skip("g01-14", "plotting", "map of the stations")

trips = select(
    trips,
    cast_categorical(Lists.get(Strings.split(col("rideable_type"), "_"), 0)) |> alias("bike_type"),
    cast_categorical(col("member_casual")) |> alias("rider_type"),
    col("started_at") |> alias("datetime_start"), col("ended_at") |> alias("datetime_end"),
    col("start_station_name") |> alias("station_start"), col("end_station_name") |> alias("station_end"),
    col("start_lng") |> alias("lon_start"), col("start_lat") |> alias("lat_start"),
    col("end_lng") |> alias("lon_end"), col("end_lat") |> alias("lat_end"),
)
trips = with_columns(trips, (col("datetime_end") - col("datetime_start")) |> alias("duration"))
value("g01-15", names(trips), ["bike_type", "rider_type", "datetime_start", "datetime_end", "station_start", "station_end", "lon_start", "lat_start", "lon_end", "lat_end", "duration"])

trips = filter(drop_nulls(trips), col("datetime_start") >= Date(2024, 3, 1), col("datetime_end") < Date(2024, 4, 1))
trips = filter(trips, !((col("station_start") == col("station_end")) & (Dt.total_seconds(col("duration")) < 5 * 60)))
value("g01-16", size(trips, 1), 2638969)

# The book has a plugin in Rust for these two. Here they are functions in Julia.
function haversine(lon1, lat1, lon2, lat2)
    a = sind((lat2 - lat1) / 2)^2 + cosd(lat1) * cosd(lat2) * sind((lon2 - lon1) / 2)^2
    return 2 * 6371008.8 * asin(sqrt(a))
end
function contains_point(polygon, point)
    x, y = point; inside = false; j = lastindex(polygon)
    for i in eachindex(polygon)
        (xi, yi), (xj, yj) = polygon[i], polygon[j]
        if (yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi
            inside = !inside
        end
        j = i
    end
    return inside
end

t = time()
trips = with_columns(trips, map_batches((a, b, c, d) -> haversine.(a, b, c, d), [col("lon_start"), col("lat_start"), col("lon_end"), col("lat_end")]; return_type = Float64, elementwise = true) / 1000 |> alias("distance"))
println("haversine of 2.6 million rows: ", round(time() - t; digits = 2), " s")
check("g01-17", select(trips, "lon_start", "lon_end", "lat_start", "lat_end", "distance", "duration"))

t = time()
in_neighborhood = map_elements(s -> contains_point(s.polygon, (s.lon, s.lat)), as_struct(col("lon"), col("lat"), col("polygon")); return_type = Bool)
stations = with_columns(crossjoin(stations, neighborhoods), in_neighborhood |> alias("in_neighborhood"))
stations = select(unique(filter(stations, col("in_neighborhood")), "station"), "station", "borough", "neighborhood")
println("2143 stations in 258 polygons: ", round(time() - t; digits = 2), " s")
check("g01-18", stations)

trips = innerjoin(trips, select(stations, col("*") |> suffix("_start")), "station_start")
trips = innerjoin(trips, select(stations, col("*") |> suffix("_end")), "station_end")
trips = select(
    trips, "bike_type", "rider_type", "datetime_start", "datetime_end", "duration", "station_start", "station_end", "neighborhood_start",
    "neighborhood_end", "borough_start", "borough_end", "lat_start", "lon_start", "lat_end", "lon_end", "distance",
)
ran("g01-19")
foreach(r -> println(devnull, select(trips, Selectors.by_index(collect(r .- 1)))), (1:4, 5:7, 8:11, 12:16))
ran("g01-20")

trips_per_day = agg(group_by_dynamic(sort(trips, "datetime_start"), "datetime_start", ["borough_start"]; every = "1d"), len() |> alias("num_trips"))
check("g01-21", trips_per_day; note = "the join gives the rows in another order, so sorted first")
skip("g01-22", "plotting", "trips per day")

by_day = group_by(sort(trips, "datetime_start"), cast(Dt.date(col("datetime_start")), String) |> alias("date"))
rm("out"; force = true, recursive = true); mkdir("out")
for (key, df) in by_day
    write_parquet("out/trips-$(key.date).parquet", df)
end
ran("g01-23")
value("g01-24", length(readdir("out")), 31)
value("g01-25", size(read_parquet("out/*.parquet"), 1), 2638767)

# The same again, as one lazy query
t = time()
trips = scan_csv("data/citibike/202403-citibike-tripdata.csv"; options...)
trips = select(
    trips, Lists.get(Strings.split(col("rideable_type"), "_"), 0) |> alias("bike_type"), col("member_casual") |> alias("rider_type"),
    col("started_at") |> alias("datetime_start"), col("ended_at") |> alias("datetime_end"),
    col("start_station_name") |> alias("station_start"), col("end_station_name") |> alias("station_end"),
    col("start_lng") |> alias("lon_start"), col("start_lat") |> alias("lat_start"),
    col("end_lng") |> alias("lon_end"), col("end_lat") |> alias("lat_end"),
)
trips = drop_nulls(with_columns(trips, (col("datetime_end") - col("datetime_start")) |> alias("duration")))
trips = filter(trips, !((col("station_start") == col("station_end")) & (Dt.total_seconds(col("duration")) < 5 * 60)))
trips = collect(with_columns(trips, map_batches((a, b, c, d) -> haversine.(a, b, c, d), [col("lon_start"), col("lat_start"), col("lon_end"), col("lat_end")]; return_type = Float64, elementwise = true) / 1000 |> alias("distance")))
stations = agg(group_by(lazy(trips), col("station_start") |> alias("station")), median(col("lat_start")) |> alias("lat"), median(col("lon_start")) |> alias("lon"))
stations = filter(crossjoin(drop_nulls(stations), lazy(neighborhoods)), in_neighborhood)
stations = collect(select(unique(stations, "station"), "station", "borough", "neighborhood"))
trips = innerjoin(trips, select(stations, col("*") |> suffix("_start")), "station_start")
trips = innerjoin(trips, select(stations, col("*") |> suffix("_end")), "station_end")
println("the lazy version: ", round(time() - t; digits = 2), " s")
value("g01-26", size(trips, 1), 2638975)
