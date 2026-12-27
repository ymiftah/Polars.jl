@testset "Strings namespace" begin
    df = DataFrame((; names = ["John", "alice", "BOB"]))

    r = select(
        df, col("names") |> Strings.lowercase |> alias("lower"),
        col("names") |> Strings.len_bytes |> alias("bytes"),
        col("names") |> Strings.len_chars |> alias("chars"),
        Strings.starts_with(col("names"), lit("J")) |> alias("startsJ"),
        Strings.ends_with(col("names"), lit("e")) |> alias("endsE"),
        Strings.contains_literal(col("names"), lit("li")) |> alias("hasli")
    )
    @test r[:lower] == ["john", "alice", "bob"]
    @test r[:bytes] == [4, 5, 3]
    @test r[:chars] == [4, 5, 3]
    @test r[:startsJ] == [true, false, false]
    @test r[:endsE] == [false, true, false]
    @test r[:hasli] == [false, true, false]

    # len_bytes vs len_chars: multi-byte unicode strings distinguish the two
    df2 = DataFrame((; s = ["café", "emoji 🥚"]))
    r2 = select(df2, col("s") |> Strings.len_bytes |> alias("bytes"), col("s") |> Strings.len_chars |> alias("chars"))
    @test r2[:bytes] == [5, 10]
    @test r2[:chars] == [4, 7]

    # already covered elsewhere but included here for a self-contained namespace testset
    upper = select(df, col("names") |> Strings.uppercase)[:names]
    @test upper == ["JOHN", "ALICE", "BOB"]

    # a letter after anything else than a letter is an uppercase one
    titles = DataFrame((; s = ["welcome to my world", "THIS IS A TEST", "they're bill's friends", "e.g. 2nd-hand", "école ÜBER", "", missing]))
    @test isequal(
        collect(select(titles, Strings.titlecase(col("s")))["s"]),
        ["Welcome To My World", "This Is A Test", "They'Re Bill'S Friends", "E.G. 2Nd-Hand", "École Über", "", missing]
    )
end

@testset "Strings namespace expansion" begin
    df = DataFrame((; s = ["  hello world  ", "  foo bar  "]))

    r = select(
        df, alias(Strings.strip_chars(col("s"), lit(" ")), "stripped"),
        alias(Strings.strip_prefix(col("s"), lit("  hello")), "noprefix"),
        alias(Strings.strip_suffix(col("s"), lit("  ")), "nosuffix"),
        alias(Strings.zfill(col("s"), lit(20)), "z"),
        alias(Strings.head(col("s"), lit(5)), "h"),
        alias(Strings.tail(col("s"), lit(5)), "t")
    )
    @test r[:stripped] == ["hello world", "foo bar"]
    @test r[:noprefix] == [" world  ", "  foo bar  "]
    @test r[:nosuffix] == ["  hello world", "  foo bar"]
    @test all(x -> length(x) == 20, r[:z])
    @test r[:h] == ["  hel", "  foo"]
    @test r[:t] == ["rld  ", "bar  "]

    df2 = DataFrame((; s = ["a,b,c", "x,y"]))
    parts = select(df2, Strings.split(col("s"), lit(",")))[:s]
    @test collect(parts[1]) == ["a", "b", "c"]
    @test collect(parts[2]) == ["x", "y"]

    df3 = DataFrame((; s = ["hello123world", "no numbers here", "foo42bar99"]))
    r3 = select(
        df3, alias(Strings.contains(col("s"), lit(raw"\d+")), "has_num"),
        alias(Strings.extract(col("s"), lit(raw"(\d+)"), 1), "first_num"),
        alias(Strings.extract_all(col("s"), lit(raw"\d+")), "all_nums"),
        alias(Strings.count_matches(col("s"), lit(raw"\d+")), "n_matches")
    )
    @test r3[:has_num] == [true, false, true]
    @test isequal(r3[:first_num], ["123", missing, "42"])
    @test collect(r3[:all_nums][1]) == ["123"]
    @test isempty(collect(r3[:all_nums][2]))
    @test collect(r3[:all_nums][3]) == ["42", "99"]
    @test r3[:n_matches] == [1, 0, 2]

    df4 = DataFrame((; s = ["hello world", "foo bar baz"]))
    r4 = select(
        df4, alias(Strings.slice(col("s"), lit(0), lit(5)), "sl"),
        alias(Strings.slice(col("s"), lit(-3), lit(3)), "sl_neg"),
        alias(Strings.replace(col("s"), lit("o"), lit("0")), "repl_first"),
        alias(Strings.replace_all(col("s"), lit("o"), lit("0")), "repl_all"),
        alias(Strings.replace(col("s"), lit("[aeiou]"), lit("_")), "repl_regex")
    )
    @test r4[:sl] == ["hello", "foo b"]
    @test r4[:sl_neg] == ["rld", "baz"]
    @test r4[:repl_first] == ["hell0 world", "f0o bar baz"]
    @test r4[:repl_all] == ["hell0 w0rld", "f00 bar baz"]
    @test r4[:repl_regex] == ["h_llo world", "f_o bar baz"]

    # literal=true treats the pattern as a plain substring, not a regex
    df5 = DataFrame((; s = ["a.b.c"]))
    r5 = select(df5, alias(Strings.replace_all(col("s"), lit("."), lit("-"); literal = true), "r"))
    @test only(r5[:r]) == "a-b-c"
end

# py-polars: operations/namespaces/string/test_string.py::test_str_replace_null_19601
@testset "Strings.replace: null propagation and a column (with a null) as the replacement value" begin
    df = DataFrame((; col1 = Union{Missing, String}["S", "S", "S", missing, "S"]))
    r = select(df, alias(Strings.replace(col("col1"), lit("S"), lit("O")), "n1"))
    @test isequal(collect(r[:n1]), ["O", "O", "O", missing, "O"])

    df2 = DataFrame((; key = ["1", "2"], one = Union{Missing, String}["---", missing]))
    r2 = select(df2, alias(Strings.replace(col("key"), lit("1"), col("one")), "result"))
    @test collect(r2[:result]) == ["---", "2"]
end

# py-polars: operations/namespaces/string/test_pad.py::test_str_zfill_unicode_not_respected
@testset "Strings.zfill: byte-based width (not character count), and null passthrough" begin
    df = DataFrame((; a = Union{Missing, String}["Café", "345", "東京", missing]))
    r = select(df, alias(Strings.zfill(col("a"), lit(6)), "z"))
    @test isequal(collect(r[:z]), ["0Café", "000345", "東京", missing])
end

@testset "Strings.to_date / Strings.to_datetime" begin
    df = DataFrame((; d = ["2024-01-15", "2024-06-30"]))

    r = select(df, alias(Strings.to_date(col("d")), "date"))
    @test collect(r[:date]) == [Date(2024, 1, 1) + Day(14), Date(2024, 6, 30)]
    # composes with the Dt namespace from Milestone B
    @test collect(select(r, alias(Dt.year(col("date")), "y"))[:y]) == [2024, 2024]
    @test collect(select(r, alias(Dt.month(col("date")), "m"))[:m]) == [1, 6]
    @test collect(select(r, alias(Dt.day(col("date")), "d"))[:d]) == [15, 30]

    # explicit format string
    df_fmt = DataFrame((; d = ["15/01/2024", "30/06/2024"]))
    r_fmt = select(df_fmt, alias(Strings.to_date(col("d"); format = "%d/%m/%Y"), "date"))
    @test collect(r_fmt[:date]) == collect(r[:date])

    df2 = DataFrame((; d = ["2024-01-15 09:30:00", "2024-06-30 14:00:00"]))
    r2 = select(df2, alias(Strings.to_datetime(col("d")), "dt"))
    @test collect(r2[:dt]) == [DateTime(2024, 1, 15, 9, 30, 0), DateTime(2024, 6, 30, 14, 0, 0)]

    # time_unit variants parse without error
    for tu in (:ns, :us, :ms)
        r_tu = select(df2, alias(Strings.to_datetime(col("d"); time_unit = tu), "dt"))
        @test r_tu[:dt][1] == DateTime(2024, 1, 15, 9, 30, 0)
    end

    @test_throws ErrorException Strings.to_datetime(col("d"); time_unit = :bogus)

    # strict=false turns unparseable values into null instead of erroring
    df_bad = DataFrame((; d = ["2024-01-15", "not a date"]))
    r_bad = select(df_bad, alias(Strings.to_date(col("d"); strict = false), "date"))
    @test ismissing(r_bad[:date][2])
end

@testset "Strings.contains strict parameter" begin
    df = DataFrame((; s = ["hello", "world", "testing"]))

    # Valid regex with strict=true (default, should error on invalid regex)
    r_valid = select(df, alias(Strings.contains(col("s"), lit("he")), "match"))
    @test r_valid[:match] == [true, false, false]

    # Invalid regex with strict=true should raise an error
    @test_throws PolarsError select(df, alias(Strings.contains(col("s"), lit("[invalid")), "match"))

    # Invalid regex with strict=false should return missing instead of erroring
    r_strict_false = select(df, alias(Strings.contains(col("s"), lit("[invalid"); strict = false), "match"))
    @test all(ismissing, collect(r_strict_false[:match]))
end

# py-polars: operations/namespaces/string/test_pad.py::test_str_pad_start, ::test_str_pad_end
# py-polars: operations/namespaces/string/test_pad.py::test_str_pad_start_expr, ::test_str_pad_end_expr
# py-polars: operations/namespaces/string/test_pad.py::test_pad_end_unicode, ::test_pad_start_unicode
@testset "Strings.pad_start / Strings.pad_end" begin
    df = DataFrame((; a = ["foo", "longer_foo", "longest_fooooooo", "hi"]))

    r_start = select(df, alias(Strings.pad_start(col("a"), 10), "padded"))
    @test collect(r_start[:padded]) == ["       foo", "longer_foo", "longest_fooooooo", "        hi"]

    r_end = select(df, alias(Strings.pad_end(col("a"), 10), "padded"))
    @test collect(r_end[:padded]) == ["foo       ", "longer_foo", "longest_fooooooo", "hi        "]
    for f in (Strings.pad_start, Strings.pad_end)
        lens = select(df, Strings.len_bytes(f(col("a"), 10)))[:a]
        @test eltype(lens) == UInt32 && lens == [10, 10, 16, 10]
    end

    # a custom fill_char, and null passthrough
    df2 = DataFrame((; a = Union{Missing, String}["a", "bbbbbb", "cc", "d", missing]))
    r2_start = select(df2, alias(Strings.pad_start(col("a"), 4), "p"))
    @test isequal(collect(r2_start[:p]), ["   a", "bbbbbb", "  cc", "   d", missing])
    r2_end = select(df2, alias(Strings.pad_end(col("a"), 4), "p"))
    @test isequal(collect(r2_end[:p]), ["a   ", "bbbbbb", "cc  ", "d   ", missing])

    # non-ASCII fill_char, char-count (not byte-count) width -- py-polars test_pad_end_unicode /
    # test_pad_start_unicode (this repo has a documented history of non-ASCII string bugs, see
    # CLAUDE.md's ncodeunits note, so this matters more here than it looks upstream)
    df3 = DataFrame((; a = Union{Missing, String}["Café", "345", "東京", missing]))
    r3_end = select(df3, alias(Strings.pad_end(col("a"), 6; fill_char = '日'), "p"))
    @test isequal(collect(r3_end[:p]), ["Café日日", "345日日日", "東京日日日日", missing])
    r3_start = select(df3, alias(Strings.pad_start(col("a"), 6; fill_char = '日'), "p"))
    @test isequal(collect(r3_start[:p]), ["日日Café", "日日日345", "日日日日東京", missing])

    # curried forms for |> pipelines
    r_curried_start = select(df, alias(col("a") |> Strings.pad_start(10), "p"))
    @test collect(r_curried_start[:p]) == collect(r_start[:padded])
    r_curried_end = select(df, alias(col("a") |> Strings.pad_end(10), "p"))
    @test collect(r_curried_end[:p]) == collect(r_end[:padded])

    # `length` also accepts a column expression, not just an integer literal (py-polars
    # test_str_pad_start_expr: `int | IntoExprColumn`) -- a per-row target length
    df4 = DataFrame((; a = Union{Missing, String}["a", "bbbbbb", "cc", "d", missing], b = Union{Missing, Int64}[1, 2, missing, 4, 4]))
    r4 = select(df4, alias(Strings.pad_start(col("a"), col("b")), "p"))
    @test isequal(collect(r4[:p]), ["a", "bbbbbb", missing, "   d", missing])
    r4_end = select(df4, alias(Strings.pad_end(col("a"), col("b")), "p"))
    @test isequal(collect(r4_end[:p]), ["a", "bbbbbb", missing, "d   ", missing])
    @test isequal(collect(select(df4, Strings.pad_start(col("a"), lit(4)))[:a]), ["   a", "bbbbbb", "  cc", "   d", missing])
    @test isequal(collect(select(df4, Strings.pad_end(col("a"), lit(4)))[:a]), ["a   ", "bbbbbb", "cc  ", "d   ", missing])
end

@testset "Strings.find with a column of patterns, invalid regex, curried form" begin
    city = Union{Missing, String}[
        "Dubai", "Abu Dhabi", "Sharjah", "Al Ain", "Ajman", "Ras Al Khaimah", "Fujairah",
        "Umm Al Quwain", missing,
    ]
    pat = Union{Missing, String}["b[ai]", "b[ai]", "[ai]n", "[ai]n", "[ai]n", "a.+a", "a.+a", "a.+a", missing]
    df = DataFrame((; city = city, pat = pat))

    r_regex = select(df, alias(Strings.find(col("city"), lit("(?i)a")), "f"))
    @test isequal(collect(r_regex[:f]), Union{Missing, UInt32}[3, 0, 2, 0, 0, 1, 3, 4, missing])

    r_col_pat = select(df, alias(Strings.find(col("city"), col("pat")), "f"))
    @test isequal(collect(r_col_pat[:f]), [2, 7, missing, 4, 3, 1, 3, missing, missing])

    # invalid regex: strict=true raises, strict=false returns null
    # py-polars: operations/namespaces/string/test_string.py::test_str_find_invalid_regex
    df2 = DataFrame((; txt = ["AbCdEfG"]))
    rx_invalid = "(?i)AB.))"
    @test_throws PolarsError select(df2, alias(Strings.find(col("txt"), lit(rx_invalid); strict = true), "f"))
    r_lenient = select(df2, alias(Strings.find(col("txt"), lit(rx_invalid); strict = false), "f"))
    @test ismissing(only(r_lenient[:f]))

    # curried form for |> pipelines
    r_curried = select(df, alias(col("city") |> Strings.find("(?i)a"), "f"))
    @test isequal(collect(r_curried[:f]), collect(r_regex[:f]))
end

@testset "Strings.to_integer / Strings.reverse unavailable in this build (each needs its own Cargo feature)" begin
    df = DataFrame((; s = ["ab", "cd"]))
    @test_throws "string_to_integer" Strings.to_integer(col("s"))
    @test_throws "string_reverse" Strings.reverse(col("s"))
    # `base` and `strict` can't be tried without the feature: they raise the same error
    @test_throws "string_to_integer" Strings.to_integer(col("s"); base = 2, strict = false)
end

@testset "Strings.join: aggregating join-with-separator across all rows (see plans/parity/gap_closure_scope.md Group C, batch-7-strings.md)" begin
    df = DataFrame((; s = ["a", "b", "c"]))
    r = select(df, alias(Strings.join(col("s"), "-"), "j"))
    @test only(r[:j]) == "a-b-c"

    # ignore_nulls=true (default): nulls are skipped
    df_null = DataFrame((; s = Union{Missing, String}["a", missing, "c"]))
    r_ignore = select(df_null, alias(Strings.join(col("s"), "-"), "j"))
    @test only(r_ignore[:j]) == "a-c"

    # ignore_nulls=false: any null poisons the whole result
    r_poison = select(df_null, alias(Strings.join(col("s"), "-"; ignore_nulls = false), "j"))
    @test ismissing(only(r_poison[:j]))

    # empty input -> empty string, not missing/error
    r_empty = select(DataFrame((; s = String[])), alias(Strings.join(col("s"), "-"), "j"))
    @test only(r_empty[:j]) == ""

    # per-group aggregation, not just whole-column
    df_g = DataFrame((; g = ["x", "x", "y"], s = ["a", "b", "c"]))
    r_g = collect(agg(group_by(lazy(df_g), "g"), alias(Strings.join(col("s"), "-"), "j")))
    by_group = Dict(zip(r_g[:g], r_g[:j]))
    @test by_group == Dict("x" => "a-b", "y" => "c")
end

@testset "Strings.extract_groups: named-capture regex into a Struct (see plans/parity/gap_closure_scope.md Group C, batch-7-strings.md)" begin
    df = DataFrame((; s = ["2024-01-15"]))
    r = select(df, alias(Strings.extract_groups(col("s"), raw"(?<year>\d+)-(?<month>\d+)-(?<day>\d+)"), "g"))
    val = only(r[:g])
    @test val.year == "2024"
    @test val.month == "01"
    @test val.day == "15"

    # no match -> every field missing, not an error
    df_nomatch = DataFrame((; s = ["not-a-date"]))
    r_nomatch = select(df_nomatch, alias(Strings.extract_groups(col("s"), raw"(?<year>\d{4})"), "g"))
    @test ismissing(only(r_nomatch[:g]).year)
end

@testset "Strings.escape_regex: escapes regex metacharacters so the result matches itself literally" begin
    # py-polars: operations/namespaces/string/test_string.py::test_escape_regex
    # a literal backslash is escaped as well as the parens and `+`
    df = DataFrame((; text = Union{String, Missing}["abc", "def", missing, "abc(\\w+)"]))
    r = select(df, alias(Strings.escape_regex(col("text")), "escaped"))
    @test isequal(collect(r[:escaped]), ["abc", "def", missing, "abc\\(\\\\w\\+\\)"])

    # the escaped pattern matches its own source string literally
    df2 = DataFrame((; s = ["a.b", "c*d"]))
    r_contains = select(df2, alias(Strings.contains(col("s"), Strings.escape_regex(col("s"))), "c"))
    @test r_contains[:c] == [true, true]

    # a string with no metacharacters is left unchanged
    df_plain = DataFrame((; s = ["hello"]))
    r_plain = select(df_plain, alias(Strings.escape_regex(col("s")), "esc"))
    @test only(r_plain[:esc]) == "hello"

    # wrong-dtype raises cleanly rather than aborting the process (Step 5)
    df_int = DataFrame((; a = [1, 2, 3]))
    @test_throws PolarsError collect(select(lazy(df_int), alias(Strings.escape_regex(col("a")), "e")))
end

# A column of `values` named `r`, computed from `df`.
_eval_str(df, expr) = collect(select(df, alias(expr, "r"))["r"])
# Lists of strings as plain vectors, so that `isequal` compares them.
_str_lists(x) = [ismissing(y) ? missing : collect(y) for y in x]
_str_fields(df, name) = (u = Polars.unnest(df, name); [n => collect(u[n]) for n in Polars.names(u)])

# py-polars: datatypes/test_string.py::test_series_init_string, ::test_utf8_alias_lit
@testset "String dtype: Series construction and casting a literal to String" begin
    @test eltype(Series(:a, ["a", "b"])) == String
    r = select(DataFrame((; x = [1])), alias(cast(lit(5), String), "a"))[:a]
    @test eltype(r) == String && r == ["5"]
end

# py-polars: operations/namespaces/string/test_string.py::test_str_slice, ::test_str_slice_expr
@testset "Strings.slice: literal and column offsets and lengths" begin
    df = DataFrame((; a = ["foobar", "barfoo"]))
    @test _eval_str(df, Strings.slice(col("a"), -3, missing)) == ["bar", "foo"]
    @test _eval_str(df, Strings.slice(col("a"), 2, 4)) == ["obar", "rfoo"]

    df = DataFrame(
        (;
            a = ["foobar", missing, "barfoo", "abcd", ""],
            offset = [1, 3, missing, -3, 2],
            length = [3, 4, 2, missing, 2],
        )
    )
    a, o, n = col("a"), col("offset"), col("length")
    for (expr, expected) in [
            (Strings.slice(a, o, n), ["oob", missing, missing, "bcd", ""]),
            (Strings.slice(a, o, 2), ["oo", missing, missing, "bc", ""]),
            (Strings.slice(a, 0, n), ["foo", missing, "ba", "abcd", ""]),
            (Strings.slice(a, o, missing), ["oobar", missing, missing, "bcd", ""]),
            (Strings.slice(a, -3, 3), ["bar", missing, "foo", "bcd", ""]),
            (Strings.slice(lit("qwert"), o, n), ["wer", "rt", missing, "ert", "er"]),
        ]
        @test isequal(_eval_str(df, expr), expected)
    end
    @test_throws PolarsError select(df, Strings.slice(a, 0, -1))
end

# py-polars: operations/namespaces/string/test_string.py::test_str_slice_multibyte
@testset "Strings.slice counts characters" begin
    ref, npad = "你好世界", 20
    df = DataFrame((; a = [ref]))
    padded = collect("_"^npad * ref * "_"^npad)
    for start in -5:5, len in 0:5
        offset = start >= 0 ? npad + start : npad + start + length(ref)
        expected = strip(String(padded[(offset + 1):(offset + len)]), '_')
        @test _eval_str(df, Strings.slice(col("a"), start, len)) == [expected]
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_slice_sorted_flag
@testset "Strings.head / tail / slice of a sorted column: min, max and re-sorting" begin
    for rev in (false, true)
        df = sort(DataFrame((; a = ["xb", "ya", "zc"])), "a"; rev)
        kept = rev ? ["z", "y", "x"] : ["x", "y", "z"]
        rest = rev ? ["c", "a", "b"] : ["b", "a", "c"]
        for (expr, expected) in [
                (Strings.head(col("a"), 1), kept),
                (Strings.slice(col("a"), 0, 1), kept),
                (Strings.slice(col("a"), 1, missing), rest),
                (Strings.tail(col("a"), 1), rest),
            ]
            r = select(df, alias(expr, "a"))
            @test r[:a] == expected
            @test _eval_str(r, min(col("a"))) == [minimum(expected)]
            @test _eval_str(r, max(col("a"))) == [maximum(expected)]
            @test sort(r, "a")[:a] == sort(expected)
        end
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_head, ::test_str_head_codepoints
# py-polars: operations/namespaces/string/test_string.py::test_str_tail, ::test_str_tail_codepoints
@testset "Strings.head / Strings.tail: n around the length, empty, null and multi-byte strings" begin
    df = DataFrame((; a = ["012345", "", missing]))
    for (n, h, t) in [
            (0, "", ""), (2, "01", "45"), (-2, "0123", "2345"),
            (100, "012345", "012345"), (-100, "", ""),
        ]
        @test isequal(_eval_str(df, Strings.head(col("a"), n)), [h, "", missing])
        @test isequal(_eval_str(df, Strings.tail(col("a"), n)), [t, "", missing])
    end
    df = DataFrame((; a = ["你好世界"]))
    for (n, h, t) in [
            (0, "", ""), (2, "你好", "世界"), (999, "你好世界", "你好世界"),
            (-1, "你好世", "好世界"), (-2, "你好", "世界"), (-999, "", ""),
        ]
        @test _eval_str(df, Strings.head(col("a"), n)) == [h]
        @test _eval_str(df, Strings.tail(col("a"), n)) == [t]
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_head_expr, ::test_str_tail_expr
@testset "Strings.head / Strings.tail: n from a column, literal strings" begin
    s = "012345"
    df = DataFrame((; a = [s, s, s, s, s, s, "", missing], n = [0, 2, -2, 100, -100, missing, 3, -2]))
    same(x) = [x, x, x, x, x, x, "", missing]
    for (f, by_n, pos2, neg2, by_n_lit) in [
            (
                Strings.head, ["", "01", "0123", "012345", "", missing, "", missing], "01", "0123",
                ["", "01", "0123", "012345", "", missing, "012", "0123"],
            ),
            (
                Strings.tail, ["", "45", "2345", "012345", "", missing, "", missing], "45", "2345",
                ["", "45", "2345", "012345", "", missing, "345", "2345"],
            ),
        ]
        r(expr) = _eval_str(df, expr)
        @test isequal(r(f(col("a"), col("n"))), by_n)
        @test isequal(r(f(col("a"), 2)), same(pos2))
        @test isequal(r(f(col("a"), -2)), same(neg2))
        @test isequal(r(f(col("a"), 100)), same(s))
        @test isequal(r(f(col("a"), -100)), same(""))
        @test isequal(r(f(col("a"), 0)), same(""))
        @test isequal(r(f(col("a"), lit(2))), same(pos2))
        @test isequal(r(f(lit(s), col("n"))), by_n_lit)
        @test select(df, col("n"), alias(f(lit(s), 2), "r"))[:r] == fill(pos2, 8)
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_len_bytes, ::test_str_len_chars
@testset "Strings.len_bytes / Strings.len_chars: null and dtype" begin
    df = DataFrame((; a = ["Café", missing, "345", "東京"]))
    for (f, expected) in [(Strings.len_bytes, [5, missing, 3, 6]), (Strings.len_chars, [4, missing, 3, 2])]
        r = select(df, f(col("a")))[:a]
        @test eltype(r) == Union{Missing, UInt32}
        @test isequal(collect(r), expected)
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_contains_wrong_length, ::test_str_slice_wrong_length
# py-polars: operations/namespaces/string/test_string.py::test_str_head_wrong_length, ::test_str_tail_wrong_length
# py-polars: operations/namespaces/string/test_string.py::test_str_find_wrong_length
# py-polars: operations/namespaces/string/test_string.py::test_str_strip_chars_wrong_length
# py-polars: operations/namespaces/string/test_string.py::test_str_strip_chars_start_wrong_length
# py-polars: operations/namespaces/string/test_string.py::test_str_strip_chars_end_wrong_length
# py-polars: operations/namespaces/string/test_string.py::test_str_strip_prefix_wrong_length
# py-polars: operations/namespaces/string/test_string.py::test_str_strip_suffix_wrong_length
# py-polars: operations/namespaces/string/test_string.py::test_str_split_unequal_length_22018
# py-polars: operations/namespaces/string/test_pad.py::test_str_zfill_wrong_length
@testset "Strings: an argument column of another length raises" begin
    df = DataFrame((; num = ["-10", "-1", "0"]))
    pats = lit(Series(:p, ["a", "b"]))
    lens = lit(Series(:p, [1, 2]))
    x = col("num")
    for expr in (
            Strings.contains(x, pats), Strings.find(x, pats),
            Strings.slice(x, lens, missing), Strings.head(x, lens), Strings.tail(x, lens),
            Strings.zfill(x, lens), Strings.strip_chars(x, pats), Strings.strip_chars_start(x, pats),
            Strings.strip_chars_end(x, pats), Strings.strip_prefix(x, pats),
            Strings.strip_suffix(x, pats), Strings.split(x, lit(Series(:p, ["-", "/"]))),
        )
        @test_throws PolarsError select(df, expr)
    end
    two = DataFrame((; a = ["a-c", "x-y"]))
    @test_throws PolarsError select(two, Strings.split(col("a"), lit(Series(:p, ["-", "/", "+"]))))
end

# py-polars: operations/namespaces/string/test_string.py::test_count_match_literal
@testset "Strings.count_matches: literal patterns, also from a column" begin
    df = DataFrame(
        (;
            a = ["12 dbc 3xy", "cat\\w", "1zy3\\d\\d", missing],
            p = [raw"\w", raw"\w", raw"\d", raw"\d"],
        )
    )
    r = select(df, Strings.count_matches(col("a"), raw"\d"; literal = true))[:a]
    @test eltype(r) == Union{Missing, UInt32}
    @test isequal(collect(r), [0, 0, 2, missing])
    @test isequal(_eval_str(df, Strings.count_matches(col("a"), col("p"); literal = true)), [0, 1, 2, missing])
end

# py-polars: operations/namespaces/string/test_string.py::test_count_matches_many
@testset "Strings.count_matches: a pattern per row, broadcast patterns" begin
    df = DataFrame(
        (; foo = ["123 bla 45 asd", "xyz 678 910t", missing, "boo"], bar = [raw"\d", "[a-z]", raw"\d", missing])
    )
    r = select(df, Strings.count_matches(col("foo"), col("bar")))[:foo]
    @test eltype(r) == Union{Missing, UInt32}
    @test isequal(collect(r), [5, 4, missing, missing])
    q = select(
        lazy(df),
        alias(Strings.count_matches(col("foo"), first(col("bar"))), "count"),
        alias(Strings.count_matches(col("foo"), last(col("bar"))), "count_null"),
    )
    @test collect_schema(q).types == (Union{Missing, UInt32}, Union{Missing, UInt32})
    broad = collect(q)
    @test isequal(collect(broad[:count]), [5, 6, missing, 0])
    @test all(ismissing, collect(broad[:count_null])) && length(broad[:count_null]) == 4
end

# py-polars: operations/namespaces/string/test_string.py::test_extract_all_count
@testset "Strings.extract_all and count_matches: no match and null" begin
    df = DataFrame((; foo = ["123 bla 45 asd", "xaz 678 910t", "boo", missing]))
    r = select(
        df, alias(Strings.extract_all(col("foo"), "a"), "extract"),
        alias(Strings.count_matches(col("foo"), "a"), "count"),
    )
    @test isequal(_str_lists(r[:extract]), [["a", "a"], ["a"], String[], missing])
    @test isequal(collect(r[:count]), [2, 1, 0, missing])
    @test nonmissingtype(eltype(r[:extract])) <: AbstractVector
    @test eltype(r[:count]) == Union{Missing, UInt32}
end

# py-polars: operations/namespaces/string/test_string.py::test_extract_all_many
@testset "Strings.extract_all: a pattern per row, broadcast patterns" begin
    df = DataFrame(
        (;
            foo = ["ab", "abc", "abcd", "foo", missing, "boo"],
            re = ["a", "bc", "a.c", "a", "a", missing],
        )
    )
    @test isequal(
        _str_lists(_eval_str(df, Strings.extract_all(col("foo"), col("re")))),
        [["a"], ["bc"], ["abc"], String[], missing, missing],
    )
    broad = select(
        df, alias(Strings.extract_all(col("foo"), first(col("re"))), "a"),
        alias(Strings.extract_all(col("foo"), last(col("re"))), "null"),
    )
    @test isequal(_str_lists(broad[:a]), [["a"], ["a"], ["a"], String[], missing, String[]])
    @test all(ismissing, collect(broad[:null])) && length(broad[:null]) == 6
    @test nonmissingtype(eltype(broad[:null])) <: AbstractVector
end

# py-polars: operations/namespaces/string/test_string.py::test_str_contains
# py-polars: operations/namespaces/string/test_string.py::test_contains
@testset "Strings.contains / contains_literal: strict, literal, special characters" begin
    s = DataFrame((; s = ["messi", "ronaldo", "ibrahimovic"]))
    @test _eval_str(s, Strings.contains(col("s"), "mes")) == [true, false, false]

    txt = DataFrame((; s = ["123", "456", "789"]))
    @test isequal(
        _eval_str(txt, Strings.contains(col("s"), "(not_valid_regex"; strict = false)),
        [missing, missing, missing],
    )
    @test_throws PolarsError select(txt, Strings.contains(col("s"), "(not_valid_regex"))
    @test _eval_str(txt, Strings.contains(col("s"), "1"; strict = false)) == [true, false, false]

    df = DataFrame((; text = ["some * * text", "(with) special\n * chars", "**etc...?\$"]))
    for (pattern, literal, expected) in [
            (raw"\* \*", false, [true, false, false]),
            ("* *", true, [true, false, false]),
            (raw"^\(", false, [false, true, false]),
            (raw"^\(", true, [false, false, false]),
            ("(", true, [false, true, false]),
            ("e", false, [true, true, true]),
            ("e", true, [true, true, true]),
            (raw"^\S+$", false, [false, false, true]),
            (raw"\?\$", false, [false, false, true]),
            ("?\$", true, [false, false, true]),
        ]
        f = literal ? Strings.contains_literal : Strings.contains
        @test _eval_str(df, f(col("text"), pattern)) == expected
        @test size(filter(df, f(col("text"), pattern)), 1) == sum(expected)
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_contains_expr
@testset "Strings.contains / contains_literal: a pattern per row" begin
    df = DataFrame(
        (;
            text = ["some text", "(with) special\n .* chars", "**etc...?\$", missing, "b", "invalid_regex"],
            pattern = ["[me]", ".*", raw"^\(", "a", missing, "*"],
        )
    )
    @test isequal(
        _eval_str(df, Strings.contains(col("text"), col("pattern"); strict = false)),
        [true, true, false, missing, missing, missing],
    )
    @test isequal(
        _eval_str(df, Strings.contains_literal(col("text"), col("pattern"))),
        [false, true, false, missing, missing, false],
    )
    @test_throws PolarsError select(df, Strings.contains(col("text"), col("pattern")))
end

# py-polars: operations/namespaces/string/test_string.py::test_str_find
@testset "Strings.find: literal and regex patterns, scalar and column, strict or not" begin
    df = DataFrame(
        (;
            city = ["Dubai", "Abu Dhabi", "Sharjah", "Al Ain", "Ajman", "Ras Al Khaimah", "Fujairah", "Umm Al Quwain", missing],
            population = Union{Missing, Int32}[3564931, 1807000, 1405000, 846747, 490035, 191753, 118933, 59098, missing],
            pat = ["b[ai]", "b[ai]", "[ai]n", "[ai]n", "[ai]n", "a.+a", "a.+a", "a.+a", missing],
            lit = ["ai", " ", "s", "", "ma", "Kha", missing, "wa", "n/a"],
        )
    )
    city = col("city")
    for strict in (true, false)
        for (expr, expected) in [
                (Strings.find(city, "(?i)a"; strict), [3, 0, 2, 0, 0, 1, 3, 4, missing]),
                (Strings.find(city, "a"; strict), [3, 6, 2, missing, 3, 1, 3, 10, missing]),
                (
                    Strings.find(cast(col("population"), String), "00"; strict),
                    [missing, 4, 4, missing, 2, missing, missing, missing, missing],
                ),
                (Strings.find(city, col("lit"); strict), [3, 3, missing, 0, 2, 7, missing, 9, missing]),
                # no `literal` keyword: a literal search is a search for the escaped pattern
                (Strings.find(city, Strings.escape_regex(col("lit")); strict), [3, 3, missing, 0, 2, 7, missing, 9, missing]),
                (Strings.find(city, col("pat"); strict), [2, 7, missing, 4, 3, 1, 3, missing, missing]),
            ]
            r = select(df, alias(expr, "r"))[:r]
            @test nonmissingtype(eltype(r)) == UInt32
            @test isequal(collect(r), expected)
        end
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_find_escaped_chars
@testset "Strings.find: metacharacters, escaped or not" begin
    df = DataFrame((; txt = ["123.*465", "x(x?)x"]))
    for (pat, literal, regex) in [("(x?)", [missing, 1], [0, 0]), (".*4", [3, missing], [0, missing])]
        @test isequal(_eval_str(df, Strings.find(col("txt"), Strings.escape_regex(lit(pat)))), literal)
        @test isequal(_eval_str(df, Strings.find(col("txt"), pat)), regex)
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_replace_str_replace_all
# py-polars: operations/namespaces/string/test_string.py::test_str_replace_n_single, ::test_str_replace_n_same_length
# py-polars: operations/namespaces/string/test_string.py::test_string_replace_with_nulls_10124
@testset "Strings.replace / replace_all / replace_n: the first n matches" begin
    s = DataFrame((; s = ["hello", "world", "test", "rooted"]))
    @test _eval_str(s, Strings.replace(col("s"), "o", "0")) == ["hell0", "w0rld", "test", "r0oted"]
    @test _eval_str(s, Strings.replace_all(col("s"), "o", "0")) == ["hell0", "w0rld", "test", "r00ted"]

    for (input, pat, value, expected) in [
            (["aba", "abaa"], "a", "b", [["bba", "bbaa"], ["bbb", "bbba"], ["bbb", "bbbb"]]),
            (
                ["abfeab", "foobarabfooabab"], "ab", "AB",
                [["ABfeab", "foobarABfooabab"], ["ABfeAB", "foobarABfooABab"], ["ABfeAB", "foobarABfooABAB"]],
            ),
        ]
        df = DataFrame((; s = input))
        for n in 1:3, literal in (false, true)
            @test _eval_str(df, Strings.replace_n(col("s"), pat, value, n; literal)) == expected[n]
        end
    end

    df = DataFrame((; col1 = ["S", "S", "S", missing, "S", "S", "S", "S"]))
    for n in (1, 3)
        @test isequal(
            _eval_str(df, Strings.replace_n(col("col1"), "S", "O", n)),
            ["O", "O", "O", missing, "O", "O", "O", "O"],
        )
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_replace_n_zero_23570
@testset "Strings.replace_n with n = 0 replaces nothing" begin
    a = ["abc "^20 * "abc", "abc abc abc", "abc ghi"]
    df = DataFrame((; a, b = ["jkl", "pqr", "xyz"]))
    @test _eval_str(df, Strings.replace_n(col("a"), "abc", "XYZ", 0)) == a
    @test _eval_str(df, Strings.replace_n(col("a"), "abc", col("b"), 0)) == a
end

# py-polars: operations/namespaces/string/test_string.py::test_replace
@testset "Strings.replace: regex and literal patterns, capture groups" begin
    one, two = "* * text", "(with) special\n * chars **etc...?\$"
    df = DataFrame((; text = [one, two]))
    for (pattern, value, literal, expected) in [
            (raw"\*", "-", false, ["- * text", "(with) special\n - chars **etc...?\$"]),
            ("*", "-", true, ["- * text", "(with) special\n - chars **etc...?\$"]),
            (raw"^\(", "[", false, [one, "[with) special\n * chars **etc...?\$"]),
            (raw"^\(", "[", true, [one, two]),
            (raw"t$", "an", false, ["* * texan", two]),
            (raw"t$", "an", true, [one, two]),
            ("(with) special", raw"$1", true, [one, "\$1\n * chars **etc...?\$"]),
            (raw"\((with)\) special", raw":$1:", false, [one, ":with:\n * chars **etc...?\$"]),
        ]
        @test _eval_str(df, Strings.replace(col("text"), pattern, value; literal)) == expected
    end
    dot = DataFrame((; a = ["."]))
    @test _eval_str(dot, Strings.replace(col("a"), ".", raw"$0"; literal = true)) == [raw"$0"]
    groups = DataFrame((; a = ["(.)(?)"]))
    @test _eval_str(groups, Strings.replace(col("a"), ".", raw"$1"; literal = true)) == [raw"($1)(?)"]
end

# py-polars: operations/namespaces/string/test_string.py::test_replace_all
@testset "Strings.replace_all: regex and literal patterns, capture groups" begin
    one, two = "* * text", "(with) special\n * chars **etc...?\$"
    df = DataFrame((; text = [one, two]))
    for (pattern, value, literal, expected) in [
            (raw"\*", "-", false, ["- - text", "(with) special\n - chars --etc...?\$"]),
            ("*", "-", true, ["- - text", "(with) special\n - chars --etc...?\$"]),
            (raw"\W", "", false, ["text", "withspecialcharsetc"]),
            (raw".?$", "", true, [one, "(with) special\n * chars **etc.."]),
            ("(with) special", raw"$1", true, [one, "\$1\n * chars **etc...?\$"]),
            (raw"\((with)\) special", raw":$1:", false, [one, ":with:\n * chars **etc...?\$"]),
            (
                raw"(\b)[\w\s]{2,}(\b)", raw"$1(blah)$3", false,
                ["* * (blah)", "((blah)) (blah)\n * (blah) **(blah)...?\$"],
            ),
        ]
        @test _eval_str(df, Strings.replace_all(col("text"), pattern, value; literal)) == expected
    end
    @test_throws PolarsError select(df, Strings.replace_all(col("text"), "*", ""))
    q = DataFrame((; a = [raw"(.)(\?)(\?)"]))
    @test _eval_str(q, Strings.replace_all(col("a"), raw"\?", raw"$0"; literal = true)) == [raw"(.)($0)($0)"]
    @test _eval_str(q, Strings.replace_all(col("a"), raw"\?", raw"$0")) == [raw"(.)(\?)(\?)"]
end

# py-polars: operations/namespaces/string/test_string.py::test_replace_all_literal_no_captures
# py-polars: operations/namespaces/string/test_string.py::test_replace_literal_no_captures
@testset "Strings.replace / replace_all: a literal replacement column is not expanded" begin
    one = DataFrame((; text = ["I found <amt> yesterday."], amt = ["\$1"]))
    two = DataFrame(
        (;
            text = ["I found <amt> yesterday.", "I lost <amt> yesterday and this string is longer than 32 characters."],
            amt = ["\$1", "\$2"],
        )
    )
    for f in (Strings.replace, Strings.replace_all)
        expr = f(col("text"), "<amt>", col("amt"); literal = true)
        @test _eval_str(one, expr) == ["I found \$1 yesterday."]
        @test _eval_str(two, expr) ==
            ["I found \$1 yesterday.", "I lost \$2 yesterday and this string is longer than 32 characters."]
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_replace_expressions
@testset "Strings.replace / replace_all: pattern and value expressions" begin
    df = DataFrame((; foo = ["123 bla 45 asd", "xyz 678 910t"], value = ["A", "B"]))
    @test _eval_str(df, Strings.replace(col("foo"), first(col("foo")), col("value"))) == ["A", "xyz 678 910t"]
    @test _eval_str(df, Strings.replace(col("foo"), last(col("foo")), "value")) == ["123 bla 45 asd", "value"]
    df = DataFrame((; foo = ["1 bla 45 asd", "xyz 6t"], pat = [raw"\d", raw"\W"]))
    @test _eval_str(df, Strings.replace_all(col("foo"), first(col("pat")), "value")) ==
        ["value bla valuevalue asd", "xyz valuet"]
end

# py-polars: operations/namespaces/string/test_string.py::test_replace_lit_n_char_13385
@testset "Strings.replace: literal single character with null and empty strings" begin
    for (data, expected) in [
            (["", missing, "a"], ["", missing, "b"]),
            ([missing, missing, "a"], [missing, missing, "b"]),
            (["", "", ""], ["", "", ""]),
            ([missing, missing, missing], [missing, missing, missing]),
            (["a", "", missing], ["b", "", missing]),
        ]
        df = DataFrame((; s = Union{Missing, String}[data...]))
        r = select(df, Strings.replace(col("s"), "a", "b"; literal = true))[:s]
        @test nonmissingtype(eltype(r)) <: String
        @test isequal(collect(r), expected)
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_to_lowercase, ::test_str_to_uppercase
# py-polars: operations/namespaces/string/test_string.py::test_str_case_cyrillic
@testset "Strings.lowercase / uppercase, also of Cyrillic" begin
    for (input, lower, upper) in [
            (["Hello", "WORLD"], ["hello", "world"], ["HELLO", "WORLD"]),
            (["Biтpyк", "Iвaн"], ["biтpyк", "iвaн"], ["BIТPYК", "IВAН"]),
        ]
        df = DataFrame((; s = input))
        @test _eval_str(df, Strings.lowercase(col("s"))) == lower
        @test _eval_str(df, Strings.uppercase(col("s"))) == upper
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_titlecase
@testset "Strings.titlecase: the word boundaries of Python's str.title" begin
    quotes = [
        "'e.t. phone home'", "you talkin' to me?", "i feel the need--the need for speed",
        "to infinity,and BEYOND!", "say 'what' again!i dare you - I\u00a0double-dare you!",
        "What.we.got.here... is#failure#to#communicate", "welcome to my world", "double  space",
        "and\ta\t tab", "by jean-paul sartre, 'esq'", "SOMETIMES/life/gives/you/a/2nd/chance",
    ]
    @test _eval_str(DataFrame((; quotes)), Strings.titlecase(col("quotes"))) == [
        "'E.T. Phone Home'", "You Talkin' To Me?", "I Feel The Need--The Need For Speed",
        "To Infinity,And Beyond!", "Say 'What' Again!I Dare You - I\u00a0Double-Dare You!",
        "What.We.Got.Here... Is#Failure#To#Communicate", "Welcome To My World", "Double  Space",
        "And\tA\t Tab", "By Jean-Paul Sartre, 'Esq'", "Sometimes/Life/Gives/You/A/2Nd/Chance",
    ]
end

# py-polars: operations/namespaces/string/test_string.py::test_str_strip_chars_expr
@testset "Strings.strip_chars*: characters from a column, missing strips whitespace" begin
    df = DataFrame(
        (;
            s = [" hello ", "^^world^^", "&&hi&&", "  polars  ", missing],
            pat = [" ", "^", "&", missing, "anything"],
        )
    )
    for (f, by_column, whitespace) in [
            (
                Strings.strip_chars, ["hello", "world", "hi", "polars", missing],
                ["hello", "^^world^^", "&&hi&&", "polars", missing],
            ),
            (
                Strings.strip_chars_start, ["hello ", "world^^", "hi&&", "polars  ", missing],
                ["hello ", "^^world^^", "&&hi&&", "polars  ", missing],
            ),
            (
                Strings.strip_chars_end, [" hello", "^^world", "&&hi", "  polars", missing],
                [" hello", "^^world^^", "&&hi&&", "  polars", missing],
            ),
        ]
        @test isequal(_eval_str(df, f(col("s"), col("pat"))), by_column)
        @test isequal(_eval_str(df, f(col("s"), missing)), whitespace)
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_strip_chars, ::test_str_strip_chars_start
# py-polars: operations/namespaces/string/test_string.py::test_str_strip_chars_end, ::test_str_strip_whitespace
@testset "Strings.strip_chars*: whitespace and sets of characters" begin
    # (input, function, first strip, then these characters, only these characters)
    for (input, f, ws, chars, then, direct, only_direct) in [
            ([" hello ", "world\t "], Strings.strip_chars, ["hello", "world"], "o", ["hell", "world"], " hwo", ["ell", "rld\t"]),
            ([" hello ", "\t world"], Strings.strip_chars_start, ["hello ", "world"], "h", ["ello ", "world"], "hw ", ["ello ", "\t world"]),
            ([" hello ", "world\t "], Strings.strip_chars_end, [" hello", "world"], "o", [" hell", "world"], "odl \t", [" he", "wor"]),
        ]
        df = DataFrame((; s = input))
        @test _eval_str(df, f(col("s"), missing)) == ws
        @test _eval_str(df, f(f(col("s"), missing), chars)) == then
        @test _eval_str(df, f(col("s"), direct)) == only_direct
    end
    df = DataFrame((; a = ["trailing  ", "  leading", "  both  "]))
    @test _eval_str(df, Strings.strip_chars_end(col("a"), missing)) == ["trailing", "  leading", "  both"]
    @test _eval_str(df, Strings.strip_chars_start(col("a"), missing)) == ["trailing  ", "leading", "both  "]
    @test _eval_str(df, Strings.strip_chars(col("a"), missing)) == ["trailing", "leading", "both"]
end

# py-polars: operations/namespaces/string/test_string.py::test_str_strip_prefix_literal, ::test_str_strip_suffix
# py-polars: operations/namespaces/string/test_string.py::test_str_strip_prefix_suffix_expr
@testset "Strings.strip_prefix / strip_suffix: literal, null and column affixes" begin
    none = cast(lit(missing), String)
    for (f, input, affix, expected) in [
            (
                Strings.strip_prefix, ["foo:bar", "foofoo:bar", "bar:bar", "foo", "", missing], "foo",
                [":bar", "foo:bar", "bar:bar", "", "", missing],
            ),
            (
                Strings.strip_suffix, ["foo:bar", "foo:barbar", "foo:foo", "bar", "", missing], "bar",
                ["foo:", "foo:bar", "foo:foo", "", "", missing],
            ),
        ]
        df = DataFrame((; s = input))
        @test isequal(_eval_str(df, f(col("s"), affix)), expected)
        r = select(df, f(col("s"), none))[:s]
        @test nonmissingtype(eltype(r)) == String
        @test length(r) == 6 && all(ismissing, collect(r))
    end

    df = DataFrame(
        (;
            s = ["foo-bar", "foobarbar", "barfoo", "", "anything", missing],
            prefix = ["foo", "foobar", "foo", "", missing, "bar"],
            suffix = ["bar", "barbar", "bar", "", missing, "foo"],
        )
    )
    @test isequal(_eval_str(df, Strings.strip_prefix(col("s"), col("prefix"))), ["-bar", "bar", "barfoo", "", missing, missing])
    @test isequal(_eval_str(df, Strings.strip_suffix(col("s"), col("suffix"))), ["foo-", "foo", "barfoo", "", missing, missing])
end

# py-polars: operations/namespaces/string/test_string.py::test_starts_ends_with
@testset "Strings.starts_with / ends_with: literal, null and column arguments" begin
    df = DataFrame(
        (;
            a = ["hamburger_with_tomatoes", "nuts", "lollypop", missing],
            sub = ["ham", "ts", missing, "anything"],
        )
    )
    none = [missing, missing, missing, missing]
    for (expr, expected) in [
            (Strings.ends_with(col("a"), "pop"), [false, false, true, missing]),
            (Strings.ends_with(col("a"), lit(missing)), none),
            (Strings.ends_with(col("a"), col("sub")), [false, true, missing, missing]),
            (Strings.starts_with(col("a"), "ham"), [true, false, false, missing]),
            (Strings.starts_with(col("a"), lit(missing)), none),
            (Strings.starts_with(col("a"), col("sub")), [true, false, missing, missing]),
        ]
        r = select(df, alias(expr, "r"))[:r]
        @test nonmissingtype(eltype(r)) == Bool
        @test isequal(collect(r), expected)
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_split, ::test_split
@testset "Strings.split: on a literal or the empty string" begin
    a = ["a, b", "a", "ab,c,de"]
    df = DataFrame((; a))
    for x in (col("a"), lit(Series(:a, a)))
        @test _str_lists(_eval_str(df, Strings.split(x, ","))) == [["a", " b"], ["a"], ["ab", "c", "de"]]
    end
    df = DataFrame((; x = ["a_a", missing, "b", "c_c_c", ""]))
    @test isequal(
        _str_lists(_eval_str(df, Strings.split(col("x"), "_"))),
        [["a", "a"], missing, ["b"], ["c", "c", "c"], [""]],
    )
    @test isequal(
        _str_lists(_eval_str(df, Strings.split(col("x"), ""))),
        [["a", "_", "a"], missing, ["b"], ["c", "_", "c", "_", "c"], String[]],
    )
end

# py-polars: operations/namespaces/string/test_string.py::test_split_expr, ::test_str_split_self_broadcast
@testset "Strings.split: a separator per row" begin
    df = DataFrame((; x = ["a_a", missing, "b", "c*c*c", "dddd", ""], by = ["_", "#", "^", "*", "", ""]))
    @test isequal(
        _str_lists(_eval_str(df, Strings.split(col("x"), col("by")))),
        [["a", "a"], missing, ["b"], ["c", "c", "c"], ["d", "d", "d", "d"], String[]],
    )
    one = DataFrame((; a = ["a-/c"]))
    @test _str_lists(_eval_str(one, Strings.split(col("a"), lit(Series(:p, ["-", "/", "+"]))))) ==
        [["a", "/c"], ["a-", "c"], ["a-/c"]]
end

# py-polars: operations/namespaces/string/test_string.py::test_split_exact, ::test_split_exact_expr
@testset "Strings.split_exact: n + 1 fields, null fields, a separator per row" begin
    df = DataFrame((; x = ["a_a", missing, "b", "c_c", ""]))
    for (by, n, fields) in [
            (
                "_", 2, [
                    ["a", missing, "b", "c", ""], ["a", missing, missing, "c", missing],
                    [missing, missing, missing, missing, missing],
                ],
            ),
            ("_", 1, [["a", missing, "b", "c", ""], ["a", missing, missing, "c", missing]]),
            ("", 1, [["a", missing, "b", "c", missing], ["_", missing, missing, "_", missing]]),
        ]
        r = select(df, Strings.split_exact(col("x"), by, n))
        @test nonmissingtype(eltype(r[:x])) <: NamedTuple
        got = _str_fields(r, "x")
        @test first.(got) == ["field_$i" for i in 0:n]
        @test isequal(last.(got), fields)
    end

    df = DataFrame(
        (; x = ["a_a", missing, "b", "c^c^c", "d#d", "eeee", ""], by = ["_", "&", "\$", "^", missing, "", ""])
    )
    got = _str_fields(select(df, Strings.split_exact(col("x"), col("by"), 2)), "x")
    @test first.(got) == ["field_0", "field_1", "field_2"]
    @test isequal(
        last.(got), [
            ["a", missing, "b", "c", missing, "e", missing],
            ["a", missing, missing, "c", missing, "e", missing],
            [missing, missing, missing, "c", missing, "e", missing],
        ]
    )
end

# py-polars: operations/namespaces/string/test_string.py::test_splitn, ::test_splitn_expr
@testset "Strings.splitn: n fields, the rest kept in the last one" begin
    df = DataFrame((; x = ["a_a", missing, "b", "c_c_c", ""]))
    for (by, field_0, field_1) in [
            ("_", ["a", missing, "b", "c", ""], ["a", missing, missing, "c_c", missing]),
            ("", ["a", missing, "b", "c", missing], ["_a", missing, missing, "_c_c", missing]),
        ]
        got = _str_fields(select(df, Strings.splitn(col("x"), by, 2)), "x")
        @test first.(got) == ["field_0", "field_1"]
        @test isequal(last.(got), [field_0, field_1])
    end
    df = DataFrame(
        (; x = ["a_a", missing, "b", "c^c^c", "d#d", "eeee", ""], by = ["_", "&", "\$", "^", missing, "", ""])
    )
    got = _str_fields(select(df, Strings.splitn(col("x"), col("by"), 2)), "x")
    @test isequal(
        last.(got), [
            ["a", missing, "b", "c", missing, "e", missing],
            ["a", missing, missing, "c^c", missing, "eee", missing],
        ]
    )
end

# py-polars: operations/namespaces/string/test_string.py::test_extract_regex, ::test_extract
# py-polars: operations/namespaces/string/test_string.py::test_extract_binary
@testset "Strings.extract: capture groups, a pattern per row, no match" begin
    url = DataFrame(
        (;
            u = [
                "http://vote.com/ballon_dor?candidate=messi&ref=polars",
                "http://vote.com/ballon_dor?candidat=jorginho&ref=polars",
                "http://vote.com/ballon_dor?candidate=ronaldo&ref=polars",
            ],
        )
    )
    @test isequal(_eval_str(url, Strings.extract(col("u"), raw"candidate=(\w+)", 1)), ["messi", missing, "ronaldo"])

    df = DataFrame(
        (;
            s = ["aron123", "12butler", "charly*", "~david", missing],
            pat = [raw"^([a-zA-Z]+)", raw"^(\d+)", missing, "^(da)", "(.*)"],
        )
    )
    for (expr, expected) in [
            (Strings.extract(col("s"), col("pat"), 1), ["aron", "12", missing, missing, missing]),
            (Strings.extract(col("s"), "^([a-zA-Z]+)", 1), ["aron", missing, "charly", missing, missing]),
            (Strings.extract(lit("aron123"), col("pat"), 1), ["aron", missing, missing, missing, "aron123"]),
        ]
        @test isequal(_eval_str(df, expr), expected)
    end

    names = DataFrame((; foo = ["aron", "butler", "charly", "david"]))
    @test filter(names, Strings.extract(col("foo"), "^(a)", 1) == "a")[:foo] == ["aron"]
end

# py-polars: operations/namespaces/string/test_string.py::test_extract_groups
@testset "Strings.extract_groups: named and numbered groups" begin
    df = DataFrame((; iso_code = ["ISO 80000-1:2009", "ISO/IEC/IEEE 29148:2018"]))
    pattern = raw"(?<authority>^ISO(?:/[A-Z]+)*)\s(?<spec_num>\d+)(?:-(?<part_num>\d+))?(?::(?<revision_year>\d{4}))"
    got = _str_fields(select(df, Strings.extract_groups(col("iso_code"), pattern)), "iso_code")
    @test first.(got) == ["authority", "spec_num", "part_num", "revision_year"]
    @test isequal(
        last.(got),
        [["ISO", "ISO/IEC/IEEE"], ["80000", "29148"], ["1", missing], ["2009", "2018"]],
    )
    for (pattern, field, values) in [
            (raw"\A(ISO\S*).*?(\d+)", "2", ["80000", "29148"]),
            (raw"\A(ISO\S*).*?(?<year>\d+)\z", "year", ["2009", "2018"]),
        ]
        got = _str_fields(select(df, Strings.extract_groups(col("iso_code"), pattern)), "iso_code")
        @test got == ["1" => ["ISO", "ISO/IEC/IEEE"], field => values]
    end
    got = _str_fields(
        select(df, alias(Strings.extract_groups(lit("foobar"), "(?<foo>.{3})|(?<bar>...)"), "literal")),
        "literal",
    )
    @test isequal(got, ["foo" => ["foo"], "bar" => [missing]])
end

# py-polars: operations/namespaces/string/test_string.py::test_extract_groups_empty
# py-polars: operations/namespaces/string/test_string.py::test_string_extract_groups_lazy_schema_10305
@testset "Strings.extract_groups: the schema of a LazyFrame" begin
    df = DataFrame((; iso_code = ["ISO 80000-1:2009", "ISO/IEC/IEEE 29148:2018"]))
    q = select(lazy(df), Strings.extract_groups(col("iso_code"), ""))
    @test collect(q)[:iso_code] == [(;), (;)]
    @test nonmissingtype(only(collect_schema(q).types)) == @NamedTuple{}

    url = DataFrame(
        (;
            url = [
                "http://vote.com/ballon_dor?candidate=messi&ref=python",
                "http://vote.com/ballon_dor?candidate=weghorst&ref=polars",
                "http://vote.com/ballon_dor?error=404&ref=rust",
            ],
        )
    )
    pattern = raw"candidate=(?<candidate>\w+)&ref=(?<ref>\w+)"
    q = Polars.unnest(select(lazy(url), alias(Strings.extract_groups(col("url"), pattern), "captures")), "captures")
    schema = collect_schema(q)
    @test schema.names == (:candidate, :ref)
    @test schema.types == (Union{Missing, String}, Union{Missing, String})
end

# py-polars: operations/namespaces/string/test_concat.py::test_str_join, ::test_str_join2
# py-polars: operations/namespaces/string/test_concat.py::test_str_join_all_null
# py-polars: operations/namespaces/string/test_concat.py::test_str_join_empty_list, ::test_str_join_empty_list2
# py-polars: operations/namespaces/string/test_concat.py::test_str_join_empty_list_agg_context
# py-polars: operations/namespaces/string/test_concat.py::test_str_join_datetime
# py-polars: operations/namespaces/string/test_string.py::test_str_join_returns_scalar
@testset "Strings.join: nulls, empty input, other dtypes, groups" begin
    for (input, delimiter, keep_nulls, ignore) in [
            (["1", missing, "2", missing], "-", missing, "1-2"),
            (["1", missing, "2", missing], "", missing, "12"),
            (["1", "None", "2", "null"], "-", "1-None-2-null", "1-None-2-null"),
            ([1, missing, 2, missing], "", missing, "12"),
            (Union{Missing, String}[missing, missing, missing], "", missing, ""),
            (String[], "", "", ""),
            (
                [DateTime(2020, 1, 1), missing, DateTime(2022, 1, 1)], "|", missing,
                "2020-01-01 00:00:00.000000|2022-01-01 00:00:00.000000",
            ),
        ]
        df = DataFrame((; s = input))
        @test isequal(_eval_str(df, Strings.join(col("s"), delimiter; ignore_nulls = false)), [keep_nulls])
        @test _eval_str(df, Strings.join(col("s"), delimiter)) == [ignore]
    end

    df = DataFrame((; i = [1], v = Union{Missing, String}[missing]))
    r = collect(agg(group_by(lazy(df), "i"), Strings.join(drop_nulls(col("v")), "")))
    @test r[:v] == [""]

    df = DataFrame((; val = ["A", "B", "C", "D"], id = [1, 1, 2, 2]))
    r = collect(agg(group_by(lazy(df), "id"), alias(Strings.join(col("val"), ","), "grouped")))
    @test eltype(r[:grouped]) == String
    @test sort(collect(r[:grouped])) == ["A,B", "C,D"]
end

# py-polars: operations/namespaces/string/test_pad.py::test_str_zfill
@testset "Strings.zfill: signed numbers cast to String" begin
    df = DataFrame((; num = [-10, -1, 0, 1, 10, 100, 1000, 10000, 100000, 1000000, missing]))
    @test isequal(
        _eval_str(df, Strings.zfill(cast(col("num"), String), 5)),
        ["-0010", "-0001", "00000", "00001", "00010", "00100", "01000", "10000", "100000", "1000000", missing],
    )
end

# py-polars: operations/namespaces/string/test_pad.py::test_str_zfill_expr
@testset "Strings.zfill: a width per row" begin
    num = ["-10", "-1", "0", "1", "10", missing, "1", "+1"]
    widths = [3, 4, 3, 2, 5, 3, missing, 3]
    df = DataFrame(
        (;
            num,
            len_u8 = Union{Missing, UInt8}[widths...],
            len_u64 = Union{Missing, UInt64}[widths...],
        )
    )
    padded = ["-010", "-0001", "0000", "001", "000010", missing, missing, "+001"]
    for len in ("len_u8", "len_u64")
        @test isequal(_eval_str(df, Strings.zfill(col("num"), col(len) + 1)), padded)
    end
    @test isequal(
        _eval_str(df, Strings.zfill(lit("10"), col("len_u64"))),
        ["010", "0010", "010", "10", "00010", "010", missing, "010"],
    )
    @test isequal(
        _eval_str(df, Strings.zfill(col("num"), 5)),
        ["-0010", "-0001", "00000", "00001", "00010", missing, "00001", "+0001"],
    )
end

# py-polars: operations/namespaces/string/test_string.py::test_replace_many_mapping_in_list
@testset "replace_strict of the strings within each list" begin
    df = DataFrame((; a = [["a", "b"]]))
    r = select(df, Lists.apply(col("a"), replace_strict(element(), ["a", "b"], [1, 2])))
    @test collect.(r[:a]) == [[1, 2]]
end
