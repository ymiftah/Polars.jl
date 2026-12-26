# Guide chapter 12: textual, temporal and nested data types
using TimeZones, CategoricalArrays
value("g12-01", string(Polars.version()), string(Polars.version()))
corpus = DataFrame((; raw_text = ["  Data Science is amazing ", "Data_analysis > Data entry", " Python&Polars; Fast"]))
check("g12-02", corpus)
corpus = with_columns(corpus, col("raw_text") |> Strings.strip_chars(lit(missing)) |> Strings.lowercase |> Strings.replace_all("_", " ") |> alias("processed_text"))
check("g12-03", corpus)
check(
    "g12-04", with_columns(
        corpus,
        Strings.slice(col("processed_text"), 0, 5) |> alias("first_5_chars"),
        Lists.get(Strings.split(col("processed_text"), " "), 0) |> alias("first_word"),
        Lists.get(Strings.split(col("processed_text"), " "), 1) |> alias("second_word")
    )
)
check(
    "g12-05", with_columns(
        corpus,
        Strings.len_chars(col("processed_text")) |> alias("len_chars"),
        Strings.len_bytes(col("processed_text")) |> alias("len_bytes"),
        Strings.count_matches(col("processed_text"), "a") |> alias("count_a")
    )
)
posts = DataFrame((; post = ["Loving #python and #polars!", "A boomer post without a hashtag"]))
check("g12-06", with_columns(posts, Strings.extract_all(col("post"), raw"#(\w+)") |> alias("hashtags")))
cats = with_columns(DataFrame((; name = ["Persian cat", "Siamese Cat", "Lynx", "Lynx"])), cast_categorical(col("name")) |> alias("name"))
check("g12-07", with_columns(cats, to_physical(col("name")) |> alias("name_physical")))
more_cats = select(DataFrame((; name = ["Maine Coon Cat", "Lynx", "Lynx", "Siamese Cat"])), cast_categorical(col("name")))
check("g12-08", with_columns(more_cats, to_physical(col("name")) |> alias("name_physical")))
check("g12-09", innerjoin(cats, more_cats, "name"))
ran(
    "g12-10", begin
        global left = with_columns(DataFrame((; categorical_column = ["value3", "value2", "value1"], other = ["a", "b", "c"])), cast_categorical(col("categorical_column")))
        global right = with_columns(DataFrame((; categorical_column = ["value2", "value3", "value4"], other = ["d", "e", "f"])), cast_categorical(col("categorical_column")))
    end; note = "no StringCache in Polars.jl; not needed by the engine now"
)
check("g12-11", innerjoin(left, right, "categorical_column"))
skip("g12-12", "docs", "enable_string_cache: no-op in current Polars; Polars.jl has no such function")
gap("g12-13", "cat.get_categories (no .cat namespace)"; workaround = "unique(col) cast to String (only the values present in the column)")
check("g12-13", select(right, unique(col("categorical_column"); maintain_order = true) |> cast(String)); note = "workaround")
sorting_comparison_df = with_columns(select(cats, col("name") |> alias("cat_lexical")), to_physical(col("cat_lexical")) |> alias("cat_physical"))
check("g12-14", sorting_comparison_df)
skip("g12-15", "docs", "commented out: physical ordering is deprecated")
check("g12-16", sort(with_columns(sorting_comparison_df, cast_categorical(col("cat_lexical"))), "cat_lexical"))
gap("g12-17", "Enum dtype: cannot define or cast to an Enum"; workaround = "Categorical (no fixed set of categories, no order of definition)")
ran("g12-17", cast_categorical(col("x")))
check("g12-18", read_csv("data/all_stocks.csv"; try_parse_dates = true))
dates = with_columns(DataFrame((; date_str = ["2023-12-31", "2024-02-29"])), Strings.to_date(col("date_str"); format = "%Y-%m-%d") |> alias("date"))
check("g12-19", dates)
check("g12-20", with_columns(dates, Dt.strftime(col("date"), "%d-%m-%Y") |> alias("formatted_date")))
check("g12-21", select(DataFrame((;)), date_range(Date(2024, 10, 28), Date(2024, 12, 1); interval = "1w") |> alias("monday")))
tz = DataFrame((; utc_mixed_offset = ["2021-03-27T00:00:00+0100", "2021-03-28T00:00:00+0100", "2021-03-29T00:00:00+0200", "2021-03-30T00:00:00+0200"]))
r = with_columns(tz, Strings.to_datetime(col("utc_mixed_offset"); format = "%Y-%m-%dT%H:%M:%S%z") |> alias("parsed"))
check("g12-22", with_columns(r, Dt.convert_time_zone(col("parsed"), "Europe/Amsterdam") |> alias("converted")))
println(with_columns(r, Dt.convert_time_zone(col("parsed"), "Europe/Amsterdam") |> alias("converted")))
bools = DataFrame((; values = [[true, true], [false, false, true], [false]]))
check("g12-23", with_columns(bools, Lists.all(col("values")) |> alias("all_true"), Lists.any(col("values")) |> alias("any_true")))
groups = DataFrame((; ages = [[18, 21], [30, 40, 50], [42, 69]]))
r = with_columns(groups, Lists.apply(col("ages"), element() > 40) |> alias("over_forty"))
check("g12-24", with_columns(r, Lists.all(col("over_forty")) |> alias("all_over_forty")))
check("g12-25", with_columns(groups, Lists.sort(col("ages"); descending = true) |> alias("ages_sorted_descending")))
check("g12-26", explode(groups, ["ages"]))
check("g12-27", select(groups, flatten(col("ages")) |> alias("ages")))
events = DataFrame((; location = ["Paris", "Amsterdam", "Barcelona"], temperatures = [[23, 27, 21, 22, 24, 23, 22], [17, 19, 15, 22, 18, 20, 21], [30, 32, 28, 29, 34, 33, 31]]))
gap("g12-28", "Array dtype: Lists.to_array makes one, but the frame cannot be read, shown or compared in Julia"; workaround = "keep it a List")
check("g12-28", events; note = "List instead of Array")
try
    global a = with_columns(events, Lists.to_array(col("temperatures"), 7) |> alias("temperatures"))
    println(a)
catch e
    println("to_array: ", first(sprint(showerror, e), 300))
end
gap("g12-29", ".arr namespace (arr.median, arr.max, arr.arg_max)"; workaround = "the same on a List column")
check("g12-29", with_columns(events, Lists.median(col("temperatures")) |> alias("median"), Lists.max(col("temperatures")) |> alias("max"), Lists.arg_max(col("temperatures")) |> alias("warmest_dow")))
orders = DataFrame((; customer_id = [2781, 6139, 5392], order_details = [(amount = 250.0, date = Date(2024, 1, 3), items = 5), (amount = 150.0, date = Date(2024, 1, 5), items = 1), (amount = 100.0, date = Date(2024, 1, 2), items = 3)]))
check("g12-30", orders)
check("g12-31", select(orders, Structs.field_by_name(col("order_details"), "amount")))
order_details_df = unnest(orders, ["order_details"])
check("g12-32", order_details_df)
check("g12-33", select(order_details_df, "amount", "date", "items", as_struct(col("amount"), col("date"), col("items")) |> alias("order_details")))
basket = DataFrame((; fruit = ["cherry", "apple", "banana", "banana", "apple", "banana"]))
check("g12-34", basket)
check("g12-35", select(basket, value_counts(col("fruit"); sort = true)))
check("g12-36", select(basket, Structs.field_by_name(value_counts(col("fruit"); sort = true), "*")))
