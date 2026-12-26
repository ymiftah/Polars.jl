# Guide, chapter 5: Eager and Lazy APIs

ran("g05-01", Polars.version())

# The cells sum every column per vendor; polars 1.x refuses to sum the string column, as py-polars 1.43 does.
fails("g05-02") do
    collect(agg(group_by(scan_parquet("data/taxi/yellow_tripdata_*.parquet"), col("VendorID")), sum(col("*"))))
end
function top_three_vendors()
    trips = scan_parquet("data/taxi/yellow_tripdata_*.parquet")
    sum_per_vendor = agg(group_by(trips, col("VendorID")), sum(Selectors.as_expr(Selectors.numeric())))
    income = select(sum_per_vendor, col("VendorID"), (col("total_amount") / col("trip_distance")) |> alias("income_per_distance"))
    return head(sort(income, col("income_per_distance"); rev = true, nulls_last = false), 3)
end
check("g05-02", collect(top_three_vendors()))

fails("g05-03") do
    names_lf = lazy(DataFrame((; name = ["Alice", "Bob", "Charlie"], age = [25, 30, 35])))
    collect(with_columns(names_lf, Strings.slice(col("age"), 1, 3) |> alias("sliced_age")))
end

check("g05-04", collect(top_three_vendors()))

lf = lazy(DataFrame((; col1 = [1, 2, 3], col2 = [4, 5, 6])))
show(stdout, MIME"text/plain"(), collect(lf)); println()
show(stdout, MIME"text/plain"(), collect(with_columns(lf, col("col1") + 1))); println()
ran("g05-05")

fails("g05-06") do
    big = lazy(DataFrame((; sale_id = [101, 102, 103], amount = [250, 150, 300])))
    meta = DataFrame((; sale_id = [101, 102, 103], category = ["A", "B", "A"]))
    collect(innerjoin(big, meta, "sale_id"))
end
big_sales_data = lazy(DataFrame((; sale_id = [101, 102, 103], amount = [250, 150, 300])))
sales_metadata = DataFrame((; sale_id = [101, 102, 103], category = ["A", "B", "A"]))
check("g05-07", collect(innerjoin(big_sales_data, lazy(sales_metadata), "sale_id")))

lf = lazy(collect(lazy(DataFrame((; col1 = [1, 2, 3], col2 = [4, 5, 6])))))
show(stdout, MIME"text/plain"(), collect(lf)); println()
show(stdout, MIME"text/plain"(), collect(with_columns(lf, col("col1") + 1))); println()
ran("g05-08")
