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
    @test startswith(_shown(head(df, -5)), "2×2 DataFrame")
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
    @test string(df["s"][1]) == "0.14282911023321884847623576259639164703"
end

# py-polars: operations/test_display.py::test_format_25625
@testset "format without arguments" begin
    for (template, expected) in (("", ""), ("x A + ", "x A + "), ("x A + {{and here }}", "x A + {and here }"))
        out = select(DataFrame((;)), Polars.format(template))
        @test names(out) == ["literal"]
        @test collect(out[:literal]) == [expected]
    end
end

@testset "a missing value is shown in gray, unlike the text \"missing\"" begin
    df = DataFrame((; a = [1, missing], b = ["x", "missing"]))
    shown = sprint(show, MIME("text/plain"), df; context = :color => true)
    @test endswith(shown, "\e[90m missing \e[0m missing\n")
end

@testset "print shows the table, and show in a container doesn't" begin
    df = DataFrame((; a = [1, 2]))
    @test string(df) == "$df" == repr(MIME"text/plain"(), df)
    @test contains(sprint(println, df), "Int64")
    @test repr([df, df]) == "DataFrame[2×1 DataFrame, 2×1 DataFrame]"
end

# py-polars: dataframe/test_repr_html.py. The tables are for the same notebooks, but have our names of types.
@testset "HTML, for notebooks" begin
    html(df; context...) = sprint(show, MIME("text/html"), df; context = IOContext(devnull, context...))
    # each row, with its cells
    rows(text) = [[m[1] for m in eachmatch(r"<t[hd]>(.*?)</t[hd]>"s, row[1])] for row in eachmatch(r"<tr>(.*?)</tr>"s, text)]

    df = DataFrame(
        (;
            a = [1, missing], b = ["<x>", "\"y\" & z"], c = [[1, 2], [3]], d = [1.123456789, 2.0],
            e = [Date(2024), missing], f = [(; u = 1, v = "p"), (; u = 2, v = "q")],
        )
    )
    text = html(df)
    @test showable(MIME("text/html"), df)
    @test occursin("<small>2×6 DataFrame</small>", text)
    names_of, types, first_row, second_row = rows(text)
    @test names_of == ["a", "b", "c", "d", "e", "f"]
    @test types[[1, 2, 4, 5]] == ["Int64?", "String", "Float64", "Date?"]
    @test first_row == ["1", "&lt;x&gt;", "[1, 2]", "1.12346", "2024-01-01", "(u = 1, v = &quot;p&quot;)"]
    @test second_row[1:5] == ["missing", "&quot;y&quot; &amp; z", "[3]", "2.0", "missing"]
    # A name can have markup too.
    @test rows(html(rename(df[:, ["a"]], "a" => "<b>")))[1] == ["&lt;b&gt;"]

    # py-polars: ::test_html_tables_max_rows, and more columns than there is room for
    column(df; context...) = [row[1] for row in rows(html(df; context...))[3:end]]
    @test column(DataFrame((; a = 1:10))) == string.(1:10)
    @test column(DataFrame((; a = 1:11))) == ["1", "2", "3", "4", "5", "…", "7", "8", "9", "10", "11"]
    @test column(DataFrame((; a = 1:11)); limit = false) == string.(1:11)
    wide = rows(html(DataFrame(ones(1, 80))))[1]
    @test length(wide) == 76 && wide[37:40] == ["column_36", "column_37", "…", "column_43"]
    # A long text is cut.
    @test rows(html(DataFrame((; a = ["x"^50]))))[3] == ["x"^31 * "…"]

    @test isempty(rows(html(DataFrame()))[1])
    @test length(rows(html(head(df, 0)))) == 2
end
