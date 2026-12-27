# Display behaviour ported from py-polars' dataframe/test_show.py and operations/test_display.py.
# Our `show` has its own table format, so the same inputs are checked for the same behaviour.

# what the REPL prints in a terminal of `size`
_shown(x; size = (24, 80)) = sprint(show, MIME("text/plain"), x; context = (:limit => true, :displaysize => size))

# py-polars: dataframe/test_show.py::test_df_show_default, ::test_df_show_positive_limit, ::test_df_show_negative_limit, ::test_df_show_no_limit
@testset "show the first rows of a frame" begin
    df = DataFrame((; foo = 1:7, bar = ["a", "b", "c", "d", "e", "f", "g"]))
    for (frame, rows) in ((head(df), 5), (head(df, 3), 3), (slice(df, 0, size(df, 1) - 5), 2), (df, 7))
        text = _shown(frame)
        @test startswith(text, "$(rows)×2 DataFrame")
        @test occursin("Int64", text) && occursin("String", text)
        for i in 1:7
            @test occursin(Regex("\\b$i +$(df[i, :bar])\\b"), text) == (i <= rows)
        end
        @test !occursin("omitted", text)
    end
    @test_throws ArgumentError head(df, -5)
end

# py-polars: dataframe/test_show.py::test_df_show_tbl_cols, operations/test_display.py::test_format_ascii_table_truncation
@testset "rows and columns that do not fit are omitted" begin
    wide = DataFrame(NamedTuple(Symbol("c", i) => [i] for i in 0:9))
    text = _shown(wide; size = (24, 40))
    @test startswith(text, "1×10 DataFrame")
    @test occursin("c0", text) && !occursin("c9", text)
    @test occursin("columns omitted", text)
    text = _shown(wide; size = (24, 200))
    @test all(i -> occursin("c$i", text), 0:9)
    @test !occursin("omitted", text)

    tall = DataFrame((; A = 0:99))
    text = _shown(tall; size = (12, 80))
    @test occursin("⋮", text) && occursin("rows omitted", text)
    @test occursin(r"\n +0\n", text) && !occursin(r"\n +50\n", text)
    text = _shown(DataFrame((; A = 0:1)); size = (12, 80))
    @test !occursin("⋮", text) && !occursin("omitted", text)
    @test occursin(r"\n +0\n +1\n", text)
end

# py-polars: operations/test_display.py::test_fmt_series
@testset "show a Series: long strings, accents, many values" begin
    for value in ("Somelongstringto eeat wit me oundaf", "😀😁😂😃😄😅😆😇😈😉😊😋😌😎😏😐😑😒😓")
        text = _shown(Series("foo", [value]); size = (24, 30))
        @test startswith(text, "1-element Series{String}:")
        @test !occursin(value, text) && occursin("⋯", text) && occursin(first(value, 3), text)
    end
    @test occursin("\"yzäöüäöüäöüäö\"", _shown(Series("foo", ["yzäöüäöüäöüäö"])))
    text = _shown(Series("foo", collect(0:99)); size = (15, 80))
    @test startswith(text, "100-element Series{Int64}:")
    @test occursin("\n  0\n", text) && occursin("\n  ⋮\n", text) && endswith(text, "\n 99")
    @test !occursin(" 50\n", text)
end

# py-polars: operations/test_display.py::test_fmt_series_string_truncate_default
@testset "strings that fit the terminal are shown whole" begin
    values = [join('a':'z') * n for n in ("123", "1234", "12345")]
    text = _shown(Series("foo", values))
    @test all(v -> occursin("\"$v\"", text), values)
end

# py-polars: operations/test_display.py::test_fmt_float, ::test_fmt_float_full, ::test_duration_smallest_units, ::test_date_list_fmt, ::test_fmt_series_cat_list
@testset "show a Series: floats, durations, lists" begin
    text = _shown(Series("foo", [7.966e-5, 7.9e-5, 8.4666e-5, 8.00007966]))
    @test split(text, '\n')[2:end] == [" 7.966e-5", " 7.9e-5", " 8.4666e-5", " 8.00007966"]
    @test occursin("\n 1.230498095872587", _shown(Series("x", [1.2304980958725870923])))

    df = DataFrame((; x = collect(0:5)))
    for (unit, word) in ((:us, "microsecond"), (:ms, "millisecond"), (:ns, "nanosecond"))
        text = _shown(select(df, cast_duration(col("x"); time_unit = unit))["x"])
        @test occursin("\n 0 $(word)s\n 1 $word\n 2 $(word)s", text)
        @test occursin("\n 5 $(word)s", text)
    end

    df = DataFrame((; mydate = ["2020-01-01", "2020-01-02", "2020-01-05", "2020-01-05"], index = [1, 2, 5, 5]))
    df = with_columns(df, Strings.to_date(col("mydate"); format = "%Y-%m-%d") |> alias("mydate"))
    lists = collect(agg(group_by(lazy(df), "index"; maintain_order = true), col("mydate")))[:mydate]
    @test split(_shown(lists; size = (24, 100)), '\n')[2:end] ==
        [" [Date(\"2020-01-01\")]", " [Date(\"2020-01-02\")]", " [Date(\"2020-01-05\"), Date(\"2020-01-05\")]"]

    cats = DataFrame((; x = [["a", "b"], ["b", "a"], ["b"]]))
    s = select(cats, Lists.apply(col("x"), cast_categorical(element())))["x"]
    @test split(_shown(s), '\n')[2:end] == [" [\"a\", \"b\"]", " [\"b\", \"a\"]", " [\"b\"]"]
end

# py-polars: dataframe/test_show.py::test_df_show_fmt_table_cell_list_len
@testset "a list cell of a frame shows its elements" begin
    text = _shown(DataFrame((; nums = [collect(0:9)])))
    @test startswith(text, "1×1 DataFrame")
    @test occursin("[0, 1, 2, 3, 4, 5, 6, 7, 8, 9]", text)
    df = DataFrame((; s = [(a = [1, missing], b = "x"), missing], l = [[(c = 1,)], []], n = [collect(1:1000), Int[]]))
    text = _shown(df; size = (24, 200))
    @test occursin("(a = [1, missing], b = \"x\")", text)
    @test occursin("[(c = 1,)]", text)
    @test occursin("[1, 2, 3, 4, 5, 6, 7, 8, 9, 10,…", text)
    @test occursin("[]", text)
end

# py-polars: operations/test_display.py::test_fmt_decimal_max_scale
@testset "a Decimal of the widest scale prints, cut at the cell width" begin
    df = select(
        DataFrame((; s = ["0.14282911023321884847623576259639164703"])),
        Polars.cast_decimal(col("s"), 38, 38),
    )
    @test occursin("0.14282911023321884847623576259…", _shown(df; size = (24, 200)))
    # a Decimal column can't be read into Julia
    @test_throws ErrorException df["s"]
end

# py-polars: operations/test_display.py::test_simple_project_format
@testset "explain abbreviates the columns of a projection" begin
    function plan(columns, new)
        lf = lazy(DataFrame(NamedTuple(Symbol(c) => [1] for c in columns)))
        lf = with_columns(lf, col("a") |> alias("b"))
        return explain(with_columns(lf, col("b") |> alias(new[1]), col("a") |> alias(new[2])))
    end
    for (columns, new, expected) in (
            (["a"], ("c", "d"), "simple π 4/4 [\"a\", \"b\", \"c\", \"d\"]"),
            (["a_very_very_long_string", "a"], ("c", "d"), "simple π 5/5 [\"a_very_very_long_string\", \"a\", ... 3 other columns]"),
            (
                ["an_even_longer_very_very_long_string", "a"], ("c", "d"),
                "simple π 5/5 [\"an_even_longer_very_very_long_string\", ... 4 other columns]",
            ),
            (["a"], ("c", "a_very_long_string_at_the_end"), "simple π 4/4 [\"a\", \"b\", \"c\", ... 1 other column]"),
            (["a"], ("a_very_long_string_in_the_middle", "d"), "simple π 4/4 [\"a\", \"b\", ... 2 other columns]"),
        )
        @test occursin(expected, plan(columns, new))
    end
end

# py-polars: operations/test_display.py::test_fmt_list_12188, ::test_format_25625
@testset "failed cast of a list-sized column; format without arguments" begin
    df = DataFrame((; x = collect(250:259)))
    @test_throws PolarsError with_columns(df, cast(col("x"), UInt8; strict = true) |> alias("u8"))
    # `cast` is not strict by default here
    out = with_columns(df, cast(col("x"), UInt8) |> alias("u8"))
    @test isequal(collect(out[:u8]), [250:255; fill(missing, 4)])

    for (template, expected) in (("", ""), ("x A + ", "x A + "), ("x A + {{and here }}", "x A + {and here }"))
        out = select(DataFrame((;)), Polars.format(template))
        @test names(out) == ["literal"]
        @test collect(out[:literal]) == [expected]
    end
end
