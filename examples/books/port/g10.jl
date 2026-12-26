# Guide, chapter 10: Selecting and Creating Columns
const S = Polars.Selectors
show_table(df) = (show(stdout, MIME"text/plain"(), df); println())

ran("g10-01", Polars.version())
starwars = read_parquet("data/starwars.parquet")
rebels = filter(drop(starwars, ["films"]), is_in(col("name"), ["Luke Skywalker", "Leia Organa", "Han Solo"]))
show_table(select(rebels, S.by_index(1:6...)))
show_table(select(rebels, S.by_index(7:11...)))
show_table(select(rebels, S.by_index(12:length(names(rebels))...)))
ran("g10-02")
check("g10-03", select(rebels, "name", col("homeworld"), col("^.*_color\$"), (col("height") / 100) |> alias("height_m")))
ran("g10-04")
# cs.by_name with a regex is an error in py-polars 1.43; the selector for a regex is matches
fails("g10-05") do
    select(rebels, S.by_name("^.*_color\$"))
end
check("g10-05", select(rebels, "name", S.by_name("homeworld"), S.matches("^.*_color\$"), (col("height") / 100) |> alias("height_m")))
check("g10-06", select(rebels, S.starts_with("birth_")))
check("g10-07", select(rebels, S.ends_with("_color")))
check("g10-08", select(rebels, S.contains("_")))
check("g10-09", select(rebels, S.matches("^[a-z]{4}\$")))
check("g10-10", agg(group_by(lazy(rebels), "hair_color"), mean(S.as_expr(S.numeric()))))
check("g10-11", select(rebels, S.string()))
check("g10-12", select(rebels, S.temporal()))
gap("g10-13", "Selectors.by_dtype of a nested dtype (List(String))"; workaround = "Selectors.list() (any inner dtype)")
check("g10-13", select(rebels, S.list()))
check("g10-14", select(rebels, S.by_index(1:3:999...; strict = false)))
check("g10-15", select(rebels, "name", S.by_index(-2, -1)))
fails("g10-16") do
    select(rebels, S.by_index(21))
end
check("g10-17", select(rebels, S.by_index(21, 22; strict = false)))
check("g10-18", select(rebels, S.by_name("hair_color") | S.numeric()))

df = DataFrame((; d = [1], i = [true], s = [true], c = [true], o = [1.0]))
show_table(df)
x = S.by_name("d", "i", "s")
y = S.boolean()
nosel(a) = S.all() - a
gap("g10-19", "selectors: expand_selector, and the ~ operator"; workaround = "names(select(df, s)) and Selectors.all() - s")
got = [names(select(df, s)) for s in (x, y, x | y, x & y, x - y, xor(x, y), nosel(x), x - x)]
value("g10-19", got, [["d", "i", "s"], ["i", "s", "c"], ["d", "i", "s", "c"], ["i", "s"], ["d"], ["d", "c"], ["c", "o"], String[]])
check("g10-20", select(df, x - x))
first_ = S.by_name("c", "i")
show_table(select(df, first_, nosel(first_)))
println(first_)
gap("g10-21", "the ~ operator on a selector"; workaround = "Selectors.all() - s")
ran("g10-21")
gap("g10-22", "selectors first() and last()"; workaround = "Selectors.by_index(-1)")
last_ = S.by_index(-1)
r = select(df, last_, nosel(last_))
value("g10-22", names(r), ["o", "d", "i", "s", "c"])

bmi = (col("mass") / ((col("height") / 100)^2)) |> alias("bmi")
check("g10-23", with_columns(rebels, bmi))
df = DataFrame((; a = [1, 2, 3]))
check("g10-24", with_columns(df, col("a") * 2))
check("g10-25", with_columns(df, (col("a") * 2) |> alias("a2")))
check(
    "g10-26", with_columns(
        rebels, bmi,
        cast(Dt.total_days(date(1983, 5, 25) - col("birth_date")) / 365, UInt8) |> alias("age_destroy")
    )
)
bmi_cat = Polars.cut(col("bmi"), [18.5, 25]; labels = ["Underweight", "Normal", "Overweight"]) |> alias("bmi_cat")
fails("g10-27") do
    with_columns(rebels, bmi, bmi_cat)
end
check("g10-28", with_columns(with_columns(rebels, bmi), bmi_cat))
skip("g10-29", "python", "SyntaxError: positional argument after keyword argument")
check("g10-30", top_k(drop_nulls(select(starwars, "name", bmi, "species")), 5, col("bmi")))
check("g10-31", with_columns(df, lit(1) |> alias("ones")))
check("g10-32", select(df, col("*"), lit(1) |> alias("ones")))
check("g10-33", drop(rebels, ["name", "screen_time"]; strict = false))
check("g10-34", select(rebels, S.all() - S.by_name("name", "screen_time")))
check("g10-35", select(rebels, exclude("name", "screen_time")))
renamed = rename(rebels, "homeworld" => "planet", "mass" => "weight")
gap("g10-36", "rename with a function"; workaround = "rename(df, names(df), f.(names(df)))")
renamed = rename(renamed, names(renamed), [String(chopsuffix(n, "_color")) for n in names(renamed)])
check("g10-36", select(renamed, "name", "planet", "weight", "hair", "skin", "eye"))
rebel_names = select(rebels, "name")
rebel_colors = select(rebels, S.ends_with("_color"))
rebel_quotes = Series("quote", ["You know, sometimes I amaze myself.", "That doesn't sound too hard.", "I have a bad feeling about this."])
gap("g10-37", "hstack of a DataFrame onto a DataFrame (only a Vector of Series)"; workaround = "hstack(df, [other[n] for n in names(other)])")
check("g10-37", hstack(hstack(rebel_names, [rebel_colors[n] for n in names(rebel_colors)]), [rebel_quotes]))
check("g10-38", with_row_index(rebels, "rebel_id"; offset = 1))
