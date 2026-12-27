# Partitioned files, and sorting a table that doesn't fit into memory
include("bench.jl")
using Dates, Test
import Polars: Dt
items = scan_parquet("tpch/lineitem.parquet")
day, order, line, price = col.(["l_shipdate", "l_orderkey", "l_linenumber", "l_extendedprice"])
foreach(dir -> rm(dir; force = true, recursive = true), ("by_year", "sorted"))

step("Write a folder for each year") do
    sink_parquet(with_columns(items, Dt.year(day) |> alias("year")), PartitionByKey("by_year"; by = "year", include_key = false))
    length(readdir("by_year"))
end
years = scan_parquet("by_year/**/*.parquet"; hive_partitioning = true)
in_1995 = step(() -> value(select(filter(years, col("year") == 1995), len())), "Read one of them")
@test in_1995 == value(select(filter(items, Dt.year(day) == 1995), len()))

# `sort` keeps the whole table in memory, in Python too: 60 million of these rows don't fit into 15 GB. A part at a time does.
mkpath("sorted")
step("Sort each year into a file") do
    for year in readdir("by_year")
        sink_parquet(sort(scan_parquet("by_year/$year/*.parquet"), day, order, line), "sorted/$year.parquet")
    end
    length(readdir("sorted"))
end
sorted = scan_parquet("sorted/*.parquet") # in the order of the names
before(x) = shift(x, 1)
unsorted = (day < before(day)) | ((day == before(day)) & (order < before(order)))
@test value(select(sorted, sum(unsorted))) == 0
@test value(select(sorted, len())) == value(select(items, len()))
@test value(select(sorted, sum(price))) ≈ value(select(items, sum(price)))
