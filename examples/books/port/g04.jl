# Guide, chapter 4: Data Structures and Data Types

ran("g04-01", Polars.version())
sales_series = Series("sales", [150.0, 300.0, 250.0])
check("g04-02", sales_series)
sales_df = DataFrame((; sales = sales_series, customer_id = [24, 25, 26]))
check("g04-03", sales_df)
lazy_df = with_columns(scan_csv("data/fruit.csv"), (col("weight") > 200) |> alias("is_heavy"))
gap("g04-04", "LazyFrame.show_graph (plan as a graph)"; workaround = "explain(lf) gives the plan as text")
println(explain(lazy_df))

gap("g04-05", "Array dtype (fixed size list): cannot create, cast to, or read one"; workaround = "a List column (other dtype)")
coordinates = DataFrame((; point_2d = [[1, 3], [2, 5]], point_3d = [[1, 7, 3], [8, 1, 0]]))
check("g04-05", coordinates)

check("g04-06", DataFrame((; temperature = [[72.5, 75.0, 77.3], [68.0, 70.2]], wind_speed = [[15, 20], [10, 12, 14, 16]])))

rating_series = Series("ratings", [(Movie = "Cars", Theatre = "NE", Avg_Rating = 4.5), (Movie = "Toy Story", Theatre = "ME", Avg_Rating = 4.9)])
check("g04-07", rating_series)

missing_df = DataFrame((; value = [missing, 2, 3, 4, missing, missing, 7, 8, 9, missing]))
check("g04-08", missing_df)
check("g04-09", with_columns(missing_df, fill_null(col("value"), -1) |> alias("filled_with_single")))
check(
    "g04-10", with_columns(
        missing_df,
        [fill_null(col("value"); strategy = s) |> alias(string(s)) for s in (:forward, :backward, :min, :max, :mean, :zero, :one)]...
    )
)
check("g04-11", with_columns(missing_df, fill_null(col("value"), mean(col("value"))) |> alias("expression_mean")))
check("g04-12", select(missing_df, interpolate(col("*"))))

string_df = DataFrame((; id = ["10000", "20000", "30000"]))
println(string_df)
gap("g04-13", "estimated_size of a DataFrame or Series")
int_df = select(string_df, cast(col("id"), UInt16))
println(int_df)
gap("g04-14", "estimated_size of a DataFrame or Series")

data_types_df = DataFrame((; id = [10000, 20000, 30000], value = [1.0, 2.0, 3.0], value2 = ["1", "2", "3"]))
check("g04-15", cast(data_types_df, UInt16))
check("g04-16", cast(data_types_df, Dict("id" => UInt16, "value" => Float32, "value2" => UInt8)))
gap("g04-17", "cast a frame by a mapping from dtype to dtype"; workaround = "cast(Selectors.as_expr(Selectors.by_dtype(T)), U) expressions")
check(
    "g04-17", with_columns(
        data_types_df,
        cast(Selectors.as_expr(Selectors.by_dtype(Float64)), Float32), cast(Selectors.as_expr(Selectors.by_dtype(String)), UInt8)
    )
)
gap("g04-18", "cast a frame by a mapping from selector to dtype"; workaround = "cast(Selectors.as_expr(Selectors.numeric()), UInt16) expression")
check("g04-18", with_columns(data_types_df, cast(Selectors.as_expr(Selectors.numeric()), UInt16)))
