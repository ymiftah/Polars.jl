# Cookbook chapter 5: Handling Missing Values
ran("c05-01")
date_col = collect(Date(2023, 1, 1):Day(1):Date(2023, 1, 15))
avg = [-3, missing, 6, -1, NaN, 6, 4, missing, 1, 2, NaN, 7, 9, -2, missing]
df = DataFrame((; date = date_col, avg_temp_celsius = avg))
ran("c05-02")
check("c05-03", head(df))
check("c05-04", null_count(df))
check("c05-05", null_count(select(df, "avg_temp_celsius")))
check("c05-06", null_count(select(df, "date", "avg_temp_celsius")))
t = col("avg_temp_celsius")
check("c05-07", select(df, null_count(t)))
check("c05-08", select(df, sum(is_null(t))))
check("c05-09", select(filter(df, is_null(t)), len()))
value("c05-10", size(filter(df, is_null(t)), 1), 3)
check("c05-11", select(df, sum(is_nan(t))))
check("c05-12", select(filter(df, is_nan(t)), len()))

ran("c05-13")
df = read_csv("../data/temperatures.csv")
ran("c05-14")
check("c05-15", head(df))
check("c05-16", null_count(drop_nulls(df)))
check("c05-17", select(df, null_count(drop_nulls(t))))
check("c05-18", filter(df, is_not_null(t)))
cols_to_drop = [c for c in names(df) if select(df, any(is_null(col(c))))[1, 1]]
value("c05-19", names(drop(df, cols_to_drop)), ["date"])
cols_to_drop = [c for c in names(df) if Polars.item(select(df, any(is_null(col(c)))))]
value("c05-20", names(drop(df, cols_to_drop)), ["date"])
check("c05-21", select(df, sum(is_nan(drop_nans(t)))))
check("c05-22", filter(df, not(is_nan(t))); note = "no is_not_nan: not(is_nan(x))")
cols_to_drop = names(select(df, any(is_nan(Selectors.as_expr(Selectors.float())))))
value("c05-23", names(drop(df, cols_to_drop)), ["date"])
value("c05-24", names(select(df, exclude(cols_to_drop...))), ["date"])
check("c05-25", drop_nulls(fill_nan(df, missing)))

df = read_csv("../data/temperatures.csv")
check("c05-26", head(df))
check("c05-27", select(df, "avg_temp_celsius", fill_null(t, lit("1")) |> alias("avg_temp_nulls_filled")))
check(
    "c05-28", select(
        df, "avg_temp_celsius",
        alias(fill_null(t; strategy = :forward), "forward_filled"),
        alias(fill_null(t; strategy = :backward), "backward_filled"),
        alias(fill_null(t; strategy = :mean), "mean_filled"),
        alias(fill_null(t; strategy = :min), "min_filled"),
        alias(fill_null(t; strategy = :max), "max_filled")
    )
)
check("c05-29", select(df, "avg_temp_celsius", alias(interpolate(t), "interpolated_linear"), alias(interpolate(t; method = :nearest), "interpolated_nearest")))
check("c05-30", select(df, "avg_temp_celsius", alias(fill_null(t, median(t)), "avg_temp_median"), alias(fill_null(t, max(t) - min(t)), "avg_temp_max_minus_min")))
df = DataFrame((; values = [1, 2, missing, missing, missing, 3, 4, missing, 5]))
check("c05-31", df)
v = col("values")
check(
    "c05-32", select(
        df, "values",
        alias(forward_fill(v), "forward_fill"), alias(forward_fill(v; limit = 1), "forward_fill_1"),
        alias(backward_fill(v), "backward_fill"), alias(backward_fill(v; limit = 2), "backward_fill_2")
    )
)
