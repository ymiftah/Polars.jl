# Guide, chapter 3: Moving from pandas to Polars

ran("g03-01", Polars.version())
skip("g03-02", "docs", "shell cat")
ran("g03-03")
animals_pl = read_csv("data/animals.csv"; separator = ',', has_header = true)
ran("g03-04", typeof(animals_pl))
skip("g03-05", "third party", "pandas")
check("g03-06", animals_pl)
skip("g03-07", "third party", "pandas")
check("g03-08", get_column(animals_pl, "animal"))
skip("g03-09", "third party", "pandas")
animals_pl = drop(animals_pl, ["habitat", "diet", "features"])
check("g03-10", animals_pl)
for i in 11:14
    skip("g03-" * string(i), "third party", "pandas index / groupby")
end
check("g03-15", agg(group_by(lazy(animals_pl), ["class", "status"]), mean(col("weight"))))
for i in 16:24
    skip("g03-" * string(i), "third party", "pandas")
end
lazy_query = filter(agg(group_by(scan_csv("data/animals.csv"), col("class")), mean(col("weight"))), col("class") == "mammal")
ran("g03-25")
gap("g03-26", "LazyFrame.show_graph (plan as a graph)"; workaround = "explain(lf; optimized=false) gives the plan as text")
println(explain(lazy_query; optimized = false))
gap("g03-27", "LazyFrame.show_graph (plan as a graph)"; workaround = "explain(lf)")
println(explain(lazy_query))
check("g03-28", collect(lazy_query))
skip("g03-29", "third party", "pandas")
check("g03-30", unique(animals_pl, ["class"]))
skip("g03-31", "third party", "pandas")
check("g03-32", drop_nulls(animals_pl, ["weight"]))
skip("g03-33", "third party", "pandas")
# py-polars puts nulls first by default, Polars.jl last
check("g03-34", sort(animals_pl, col("weight"); rev = true, nulls_last = false))
skip("g03-35", "third party", "pandas")
check("g03-36", with_columns(animals_pl, cast(col("lifespan"), Float64)))
skip("g03-37", "third party", "pandas")
check("g03-38", agg(group_by(lazy(animals_pl), "class", "status"), mean(col("weight"))))
# Python converts the pandas frame (weight * 1000); here: any Tables.jl table goes into DataFrame
animals_pl = with_columns(animals_pl, col("weight") * 1000)
# pandas turns the "" status into NaN and the weight into floats; done by hand here
pandas_like = with_columns(animals_pl, cast(col("weight"), Float64), replace(col("status"), "", missing))
check("g03-39", DataFrame(Polars.Tables.columntable(pandas_like)); note = "from a Tables.jl table instead of pandas")
skip("g03-40", "third party", "to_pandas; Polars.jl frames are Tables.jl tables")
