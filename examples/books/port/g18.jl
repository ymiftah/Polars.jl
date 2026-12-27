# Guide chapter 18: Polars internals
using Tables
value("g18-01", string(Polars.version()), string(Polars.version()))
taxis = scan_parquet("data/taxi/yellow_tripdata_*.parquet")
gap("g18-02", "LazyFrame.show_graph"; workaround = "explain(lf), text instead of a graph")
ran("g18-02", println(explain(select(taxis, col("trip_distance")))))
gap("g18-03", "LazyFrame.show_graph"; workaround = "explain(lf)")
ran("g18-03", println(explain(filter(taxis, col("trip_distance") > 10))))
check("g18-04", collect(head(taxis, 2)))
values_ = lazy(DataFrame((; value = [10, 20, 30, 40, 50, 60])))
common_subplan = with_columns(values_, col("value") * 2)
branch1 = select(common_subplan, (col("value") * 4) |> alias("value2"))
branch2 = select(common_subplan, (col("value") * 2) |> alias("value3"))
try
    concat([branch1, branch2])
catch e
    println("vertical concat of different names: ", first(sprint(showerror, e), 120))
end
combined = concat([branch1, branch2]; how = :diagonal)
gap("g18-05", "LazyFrame.show_graph(optimized=False)"; workaround = "explain(lf; optimized=false)")
ran("g18-05", println(explain(combined; optimized = false)))
gap("g18-06", "LazyFrame.show_graph"; workaround = "explain(lf)")
ran("g18-06", println(explain(combined)))
bmi = lazy(DataFrame((; weight_kg = [70, 80, 60, 90], length_cm = [175, 180, 160, 190])))
ran("g18-07")
per_cm = (col("weight_kg") / col("length_cm")) |> alias("weight_per_cm")
bmi = bmi |> lf -> with_columns(lf, per_cm) |> lf -> with_columns(lf, lit(0) |> alias("weight_kg_average")) |> lf -> with_columns(lf, (col("length_cm") / 100) |> alias("length_m")) |> lf -> with_columns(lf, mean(col("weight_kg")) |> alias("weight_kg_average"))
ran("g18-08", println(explain(bmi)))
ran("g18-09", with_columns(bmi, per_cm, mean(col("weight_kg")) |> alias("weight_kg_average"), (col("length_cm") / 100) |> alias("length_m")))
expr1 = col("name"); expr2 = lit("constant")
println("is_column: ", Polars.Meta.is_column(expr1), " ", Polars.Meta.is_column(expr2))
println("shown: ", expr1, " | ", expr2)
ran("g18-10")
println("is_literal: ", Polars.Meta.is_literal(expr1), " ", Polars.Meta.is_literal(expr2))
ran("g18-11")
expr1 = col("age") * 2; expr2 = col("name") |> alias("username")
println(expr1, " output name: ", Polars.Meta.output_name(expr1)); println(expr2, " output name: ", Polars.Meta.output_name(expr2))
ran("g18-12")
expr = (col("age") * 2) |> alias("double_age")
ran("g18-13", println(Polars.Meta.show_graph(expr)); note = "text only, no drawing")
println(Polars.Meta.tree_format(expr))
value("g18-14", Polars.Meta.output_name(Polars.Meta.undo_aliases(col("original_name") |> alias("new_name"))), "original_name")
value("g18-15", Polars.Meta.root_names(col("origin") |> alias("destination")), ["origin"])
q = sort(
    agg(
        group_by(select(filter(scan_parquet("data/taxi/yellow_tripdata_*.parquet"), col("trip_distance") > 10), col("VendorID"), col("trip_distance"), col("total_amount")), "VendorID"),
        sum(col("trip_distance")) |> alias("total_distance"), sum(col("total_amount")) |> alias("total_amount")
    ), "total_distance"; rev = true
)
gap("g18-16", "LazyFrame.show_graph"; workaround = "explain(lf)")
ran("g18-16", println(explain(q)))
gap("g18-17", "LazyFrame.profile (timings per node)"; workaround = "@time collect(lf); POLARS_VERBOSE=1")
result = collect(q)
ran("g18-17")
check("g18-18", result)
gap("g18-19", "the profile table of LazyFrame.profile")
gap("g18-20", "LazyFrame.profile(show_plot=True)")
# testing helpers
gap("g18-21", "polars.testing: assert_frame_equal / assert_series_equal / *_not_equal"; workaround = "Julia's Test with column-wise == / isapprox")
floats = DataFrame((; a = [1.0, 2.0, 3.0, 4.0]))
different_floats = DataFrame((; a = [1.001, 2.0, 3.0, 4.0]))
ran("g18-22")
frames_equal(a, b; kw...) = names(a) == names(b) && size(a) == size(b) && Tables.schema(a).types == Tables.schema(b).types &&
    all(n -> eltype(a[n]) <: AbstractFloat ? all(isapprox.(a[n], b[n]; kw...)) : isequal(collect(a[n]), collect(b[n])), names(a))
fails("g18-23") do
    frames_equal(floats, different_floats) || error("not equal (hand-written check)")
end
gap("g18-24", "assert_frame_equal(rel_tol=)"; workaround = "isapprox per column")
value("g18-24", frames_equal(floats, different_floats; rtol = 0.01), true)
println("floats == floats copy: ", floats == DataFrame((; a = [1.0, 2.0, 3.0, 4.0])), "  isequal: ", isequal(floats, DataFrame((; a = [1.0, 2.0, 3.0, 4.0]))), "  self: ", floats == floats)
println("series ==: ", floats[:a] == different_floats[:a], " ", floats[:a] == floats[:a])
result = cast(DataFrame((; a = [1, 3], b = [2, 4])), Int8)
gap("g18-25", "from_repr, assert_frame_equal"; workaround = "build the expected frame from Int8 vectors")
expected = DataFrame((; a = Int8[1, 3], b = Int8[2, 4]))
value("g18-25", frames_equal(result, expected), true)
function twice()
    t = scan_parquet("data/taxi/yellow_tripdata_*.parquet")
    v0 = collect(filter(t, col("VendorID") == 0)); v1 = collect(filter(t, col("VendorID") == 1))
    return size(v0), size(v1)
end
s1 = @timed twice(); println("twice collect: ", s1.value, " ", s1.time); ran("g18-26")
function once()
    t = scan_parquet("data/taxi/yellow_tripdata_*.parquet")
    v = collect(filter(t, is_in(col("VendorID"), [0, 1])))
    return size(filter(v, col("VendorID") == 0)), size(filter(v, col("VendorID") == 1))
end
s2 = @timed once(); println("once: ", s2.value, " ", s2.time); ran("g18-27")
# internals: things the text mentions
for f in (:rechunk, :n_chunks, :estimated_size, :profile, :show_graph, :collect_all, :set_sorted, :shrink_to_fit, :flags)
    println(f, ": ", isdefined(Polars, f))
end
println("collect_schema: ", collect_schema(q))
println("streaming: ", size(collect(q; engine = :streaming)))
try
    println(explain(q; engine = :streaming))
catch e
    println("explain(engine=): ", first(sprint(showerror, e), 100))
end
