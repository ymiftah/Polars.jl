# Python Polars: The Definitive Guide, chapter 7: Beginning Expressions

ran("g07-01", Polars.version())

fruit = read_csv("data/fruit.csv")
check("g07-02", fruit)

check("g07-03", select(fruit, col("name"), col("^.*or.*\$"), col("weight") / 1000, "is_round"))

check("g07-04", with_columns(fruit, lit(true) |> alias("is_fruit"), Strings.ends_with(col("name"), "berry") |> alias("is_berry")))

check("g07-05", filter(fruit, (col("weight") > 1000) & col("is_round")))

gap("g07-06", "group_by on a DataFrame (only a LazyFrame has it)"; workaround = "group_by(lazy(df), ...)")
check(
    "g07-06", agg(
        group_by(lazy(fruit), Lists.last(Strings.split(col("origin"), " "))),
        len(),
        mean(col("weight")) |> alias("average_weight"),
    )
)

check("g07-07", sort(fruit, Strings.len_bytes(col("name")); rev = true))

check("g07-08", with_columns(DataFrame((; a = [1, 2, 3], b = [0.4, 0.5, 0.6])), col("*") * 10 |> suffix("_times_10")))
value("g07-09", Polars.Meta.has_multiple_outputs(col("*") * 10 |> suffix("_times_10")), true)

is_orange = (col("color") == "orange") |> alias("is_orange")
check("g07-10", with_columns(fruit, is_orange))
check("g07-11", filter(fruit, is_orange))
check("g07-12", agg(group_by(lazy(fruit), is_orange), len()))

flowers = DataFrame(
    (;
        name = ["Tiger lily", "Blue flag", "African marigold"],
        latin = ["Lilium columbianum", "Iris versicolor", "Tagetes erecta"],
        color = ["orange", "purple", "orange"],
    )
)
check("g07-13", filter(flowers, is_orange))

value("g07-14", names(select(fruit, col("color"))), ["color"])
fails("g07-15") do
    names(select(fruit, col("is_smelly")))
end
value("g07-16", names(select(fruit, col("^.*or.*\$"))), ["color", "origin"])
value("g07-17", names(select(fruit, col("*"))), ["name", "weight", "color", "is_round", "origin"])
value("g07-18", names(select(fruit, Selectors.by_dtype(String))), ["name", "color", "origin"])
value("g07-19", names(select(fruit, Selectors.by_dtype(Bool, Int64))), ["weight", "is_round"])
value("g07-20", names(select(fruit, ["name", "color"])), ["name", "color"])

check("g07-21", select(DataFrame((;)), lit(42)))
check("g07-22", select(DataFrame((;)), lit(42) |> alias("answer")))
check("g07-23", select(DataFrame((;)), lit(42) |> alias("answer")))
check("g07-24", with_columns(fruit, lit("Earth") |> alias("planet")))
fails("g07-25") do
    with_columns(fruit, lit([false, true]) |> alias("row_is_even"))
end
check("g07-26", with_columns(fruit, implode(lit([false, true])) |> alias("row_is_even")))
check("g07-27", DataFrame((; umbrella = fill("Ella", 3), zeros = zeros(3), ones = ones(3))))
fails("g07-28") do
    with_columns(fruit, lit(fill("Earth", 9)) |> alias("planet"))
end

gap("g07-29", "int_ranges: a list of integers per row, from two columns"; workaround = "map_elements over as_struct")
r = select(DataFrame((;)), int_range(0, 5) |> alias("start"), int_range(0, 10; step = 2)^2 |> alias("end"))
r = with_columns(r, map_elements(s -> collect(s.start:(s.end - 1)), as_struct(col("start"), col("end")); return_type = Vector{Int64}) |> alias("int_range"))
check("g07-29", with_columns(r, Lists.lengths(col("int_range")) |> alias("range_length")))

gap("g07-30", "datetime_ranges: a list of datetimes per row, from two columns"; workaround = "map_elements over as_struct")
r = select(DataFrame((;)), date_range(Date(1985, 10, 21), Date(1985, 10, 26)) |> alias("start"), lit(Date(2021, 10, 21)) |> alias("end"))
check("g07-30", with_columns(r, map_elements(s -> collect(DateTime(s.start):Hour(1):DateTime(s.end)), as_struct(col("start"), col("end")); return_type = Vector{DateTime}) |> alias("range")))

df = DataFrame([(; text = "value", var"An integer" = 5040, BOOLEAN = true)])
check("g07-31", df)
check("g07-32", select(df, to_uppercase(col("text")), col("An integer") |> alias("int"), to_lowercase(col("BOOLEAN"))))
skip("g07-33", "docs", "an error about combining two name methods")
gap("g07-34", "name.map: rename columns with a function"; workaround = "rename(df, names(df), f.(names(df)))")
check("g07-34", rename(df, names(df), replace.(lowercase.(names(df)), " " => "_")))

check("g07-35", filter(fruit, lit((fruit["weight"] .> 1000) .& fruit["is_round"])))
check("g07-36", collect(with_columns(filter(lazy(fruit), (col("weight") > 1000) & col("is_round")), Strings.ends_with(col("name"), "berry") |> alias("is_berry"))))
skip("g07-37", "docs", "an error about mixing eager columns into a lazy query")
