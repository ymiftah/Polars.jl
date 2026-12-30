# Julia functions on every row, and large columns in Julia
include("bench.jl")
using Test
import Polars: Strings
items = scan_parquet("tpch/lineitem.parquet")
price, discount, comment = col.(["l_extendedprice", "l_discount", "l_comment"])

total = step(() -> value(select(items, sum(price * (1 - discount)))), "Expression")
batches = map_batches((p, d) -> p .* (1 .- d), [price, discount]; return_type = Float64, elementwise = true)
@test step(() -> value(select(items, sum(batches))), "map_batches, the same") ≈ total
raised = step(() -> value(select(items, sum(map_elements(p -> 1.1p, price; return_type = Float64)))), "map_elements on numbers")
@test raised ≈ 1.1 * value(select(items, sum(price)))
characters = step(() -> value(select(items, sum(map_elements(length, comment; return_type = Int64)))), "map_elements on text")
@test characters == value(select(items, sum(Strings.len_chars(comment))))

df = step(() -> collect(select(items, price, "l_shipdate", "l_returnflag")), "Read three columns");
step(() -> length(collect(df["l_shipdate"])), "Dates to a Vector")
step(() -> length(collect(df["l_returnflag"])), "Text to a Vector")
# Reading a column one value at a time is much slower than making a Vector of it first.
one_by_one = step(() -> sum(identity, df["l_extendedprice"]), "Sum of a column, one value at a time")
@test step(() -> sum(collect(df["l_extendedprice"])), "Sum of a column, as a Vector") ≈ one_by_one
@test step(() -> sum(df["l_extendedprice"]), "Sum of a column, by Polars") ≈ one_by_one
