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
@testset "Strings.zfill: the width is in characters, and null passthrough" begin
    df = DataFrame((; a = Union{Missing, String}["Café", "345", "東京", missing]))
    r = select(df, alias(Strings.zfill(col("a"), lit(6)), "z"))
    @test isequal(collect(r[:z]), ["00Café", "000345", "0000東京", missing])
end

@testset "Strings.to_datetime: an unknown time_unit raises" begin
    @test_throws ErrorException Strings.to_datetime(col("d"); time_unit = :bogus)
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
    # test_pad_start_unicode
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

@testset "Strings.find: invalid regex, curried form" begin
    # invalid regex: strict=true raises, strict=false returns null
    # py-polars: operations/namespaces/string/test_string.py::test_str_find_invalid_regex
    df2 = DataFrame((; txt = ["AbCdEfG"]))
    rx_invalid = "(?i)AB.))"
    @test_throws PolarsError select(df2, alias(Strings.find(col("txt"), lit(rx_invalid); strict = true), "f"))
    r_lenient = select(df2, alias(Strings.find(col("txt"), lit(rx_invalid); strict = false), "f"))
    @test ismissing(only(r_lenient[:f]))

    # curried form for |> pipelines
    df = DataFrame((; city = ["Dubai", "Abu Dhabi", "Al Ain"]))
    r_curried = select(df, alias(col("city") |> Strings.find("(?i)a"), "f"))
    @test isequal(collect(r_curried[:f]), [3, 0, 0])
end

# py-polars: operations/namespaces/string/test_string.py::test_str_to_integer, ::test_str_to_integer_invalid_base,
# ::test_str_to_integer_base_expr, ::test_str_to_integer_base_literal, ::test_str_to_integer_dtype,
# ::test_to_integer_unequal_lengths_22034, ::test_broadcast_self
@testset "Strings.to_integer" begin
    numbers(expr, text; base = fill(10, length(text))) = collect(select(DataFrame((; text, base)), alias(expr, "n"))["n"])
    text = col("text")
    @test numbers(Strings.to_integer(text), ["110", "-1"]) == [110, -1]
    @test numbers(Strings.to_integer(text; base = 2), ["110", "101", "-010"]) == [6, 5, -2]
    hex = ["fa1e", "ff00", "cafe", "invalid", missing]
    @test isequal(numbers(Strings.to_integer(text; base = 16, strict = false), hex), [64030, 65280, 51966, missing, missing])
    @test isequal(numbers(text |> Strings.to_integer(; base = 16, strict = false), hex), [64030, 65280, 51966, missing, missing])
    @test_throws PolarsError numbers(Strings.to_integer(text; base = 16), hex)
    @test_throws PolarsError numbers(text |> Strings.to_integer(; base = 16), hex)
    for strict in (true, false), base in (100, col("base"))
        @test_throws PolarsError numbers(Strings.to_integer(text; base, strict), ["1", "ZZZ", missing]; base = [0, 1, 100])
    end

    base = [2, 16, 10, 8, missing]
    @test isequal(numbers(Strings.to_integer(text; base = col("base")), ["110", "ff00", "234", missing, "130"]; base), [6, 65280, 234, missing, missing])
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
        out = numbers(Strings.to_integer(text; base = col("base"), dtype = T), ["1111111", "7f", "127", missing, "42"]; base)
        @test isequal(out, [127, 127, 127, missing, missing]) && eltype(out) == Union{Missing, T}
    end
    @test_throws PolarsError numbers(Strings.to_integer(text; dtype = Int8), ["128"])
    @test isequal(numbers(Strings.to_integer(text; dtype = Int8, strict = false), ["127", "128"]), [127, missing])
    @test_throws PolarsError numbers(Strings.to_integer(text; base = lit([4, 5, 5, 4])), ["1", "2", "3"])
    @test_throws ArgumentError Strings.to_integer(text; dtype = Bool)
    for T in (Int128, UInt128)
        large = string(typemax(T))
        out = numbers(Strings.to_integer(text; dtype = T), [large, "1", missing])
        @test isequal(out, [typemax(T), 1, missing]) && eltype(out) == Union{Missing, T}
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_string_reverse
@testset "Strings.reverse" begin
    df = DataFrame((; text = [missing, "foo", "bar", "i like pizza&#", missing, "man\u0303ana"]))
    @test isequal(collect(select(df, Strings.reverse(col("text")))["text"]), [missing, "oof", "rab", "#&azzip ekil i", missing, "anan\u0303am"])
end

@testset "Strings.extract_groups: no match gives null fields, not an error" begin
    df_nomatch = DataFrame((; s = ["not-a-date"]))
    r_nomatch = select(df_nomatch, alias(Strings.extract_groups(col("s"), raw"(?<year>\d{4})"), "g"))
    @test ismissing(only(r_nomatch[:g]).year)
end

@testset "Strings.escape_regex: escapes regex metacharacters, raises on another dtype" begin
    # py-polars: operations/namespaces/string/test_string.py::test_escape_regex
    # a literal backslash is escaped as well as the parens and `+`
    df = DataFrame((; text = Union{String, Missing}["abc", "def", missing, "abc(\\w+)"]))
    r = select(df, alias(Strings.escape_regex(col("text")), "escaped"))
    @test isequal(collect(r[:escaped]), ["abc", "def", missing, "abc\\(\\\\w\\+\\)"])

    # wrong-dtype raises cleanly rather than aborting the process
    df_int = DataFrame((; a = [1, 2, 3]))
    @test_throws PolarsError collect(select(lazy(df_int), alias(Strings.escape_regex(col("a")), "e")))
end

# A column of `values` named `r`, computed from `df`.
# Lists of strings as plain vectors, so that `isequal` compares them.
_str_lists(x) = [ismissing(y) ? missing : collect(y) for y in x]
_str_fields(df, name) = (u = Polars.unnest(df, name); [n => collect(u[n]) for n in Polars.names(u)])
# py-polars: operations/namespaces/string/test_string.py::test_str_slice, ::test_str_slice_expr
@testset "Strings.slice: literal and column offsets and lengths" begin
    df = DataFrame((; a = ["foobar", "barfoo"]))
    @test values_of(df, Strings.slice(col("a"), -3, missing)) == ["bar", "foo"]
    @test values_of(df, Strings.slice(col("a"), 2, 4)) == ["obar", "rfoo"]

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
        @test isequal(values_of(df, expr), expected)
    end
    @test_throws PolarsError select(df, Strings.slice(a, 0, -1))
end

# py-polars: operations/namespaces/string/test_string.py::test_str_slice_multibyte
@testset "Strings.slice counts characters" begin
    df = DataFrame((; a = ["你好世界"]))
    for (start, len, expected) in [(1, 3, "好世界"), (-2, 2, "世界"), (0, 2, "你好")]
        @test values_of(df, Strings.slice(col("a"), start, len)) == [expected]
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_head, ::test_str_head_codepoints
# py-polars: operations/namespaces/string/test_string.py::test_str_tail, ::test_str_tail_codepoints
@testset "Strings.head / Strings.tail: n around the length, empty, null and multi-byte strings" begin
    df = DataFrame((; a = ["你好世界", "", missing]))
    for (n, h, t) in [(0, "", ""), (2, "你好", "世界"), (-2, "你好", "世界"), (100, "你好世界", "你好世界")]
        @test isequal(values_of(df, Strings.head(col("a"), n)), [h, "", missing])
        @test isequal(values_of(df, Strings.tail(col("a"), n)), [t, "", missing])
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
        r(expr) = values_of(df, expr)
        @test isequal(r(f(col("a"), col("n"))), by_n)
        @test isequal(r(f(col("a"), 2)), same(pos2))
        @test isequal(r(f(col("a"), -2)), same(neg2))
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
    @test isequal(values_of(df, Strings.count_matches(col("a"), col("p"); literal = true)), [0, 1, 2, missing])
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
        _str_lists(values_of(df, Strings.extract_all(col("foo"), col("re")))),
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
    @test values_of(s, Strings.contains(col("s"), "mes")) == [true, false, false]

    txt = DataFrame((; s = ["123", "456", "789"]))
    @test isequal(
        values_of(txt, Strings.contains(col("s"), "(not_valid_regex"; strict = false)),
        [missing, missing, missing],
    )
    @test_throws PolarsError select(txt, Strings.contains(col("s"), "(not_valid_regex"))
    @test values_of(txt, Strings.contains(col("s"), "1"; strict = false)) == [true, false, false]

    df = DataFrame((; text = ["some * * text", "(with) special\n * chars", "**etc...?\$"]))
    for (pattern, literal, expected) in [
            (raw"^\(", false, [false, true, false]),
            (raw"^\(", true, [false, false, false]),
            ("?\$", true, [false, false, true]),
        ]
        f = literal ? Strings.contains_literal : Strings.contains
        @test values_of(df, f(col("text"), pattern)) == expected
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
        values_of(df, Strings.contains(col("text"), col("pattern"); strict = false)),
        [true, true, false, missing, missing, missing],
    )
    @test isequal(
        values_of(df, Strings.contains_literal(col("text"), col("pattern"))),
        [false, true, false, missing, missing, false],
    )
    @test_throws PolarsError select(df, Strings.contains(col("text"), col("pattern")))
end

# py-polars: operations/namespaces/string/test_string.py::test_str_find
@testset "Strings.find: literal and regex patterns, scalar and column" begin
    df = DataFrame(
        (;
            city = ["Dubai", "Abu Dhabi", "Sharjah", "Al Ain", "Ajman", "Ras Al Khaimah", "Fujairah", "Umm Al Quwain", missing],
            population = Union{Missing, Int32}[3564931, 1807000, 1405000, 846747, 490035, 191753, 118933, 59098, missing],
            pat = ["b[ai]", "b[ai]", "[ai]n", "[ai]n", "[ai]n", "a.+a", "a.+a", "a.+a", missing],
            lit = ["ai", " ", "s", "", "ma", "Kha", missing, "wa", "n/a"],
        )
    )
    city = col("city")
    for (expr, expected) in [
            (Strings.find(city, "(?i)a"), [3, 0, 2, 0, 0, 1, 3, 4, missing]),
            (Strings.find(city, "a"), [3, 6, 2, missing, 3, 1, 3, 10, missing]),
            (
                Strings.find(cast(col("population"), String), "00"),
                [missing, 4, 4, missing, 2, missing, missing, missing, missing],
            ),
            (Strings.find(city, col("lit")), [3, 3, missing, 0, 2, 7, missing, 9, missing]),
            # no `literal` keyword: a literal search is a search for the escaped pattern
            (Strings.find(city, Strings.escape_regex(col("lit"))), [3, 3, missing, 0, 2, 7, missing, 9, missing]),
            (Strings.find(city, col("pat")), [2, 7, missing, 4, 3, 1, 3, missing, missing]),
        ]
        r = select(df, alias(expr, "r"))[:r]
        @test nonmissingtype(eltype(r)) == UInt32
        @test isequal(collect(r), expected)
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_str_replace_str_replace_all
# py-polars: operations/namespaces/string/test_string.py::test_str_replace_n_single, ::test_str_replace_n_same_length
# py-polars: operations/namespaces/string/test_string.py::test_string_replace_with_nulls_10124
@testset "Strings.replace / replace_all / replace_n: the first n matches" begin
    s = DataFrame((; s = ["hello", "world", "test", "rooted"]))
    @test values_of(s, Strings.replace(col("s"), "o", "0")) == ["hell0", "w0rld", "test", "r0oted"]
    @test values_of(s, Strings.replace_all(col("s"), "o", "0")) == ["hell0", "w0rld", "test", "r00ted"]

    for (input, pat, value, expected) in [
            (["aba", "abaa"], "a", "b", ["bbb", "bbba"]),
            (["abfeab", "foobarabfooabab"], "ab", "AB", ["ABfeAB", "foobarABfooABab"]),
        ]
        df = DataFrame((; s = input))
        for literal in (false, true)
            @test values_of(df, Strings.replace_n(col("s"), pat, value, 2; literal)) == expected
        end
    end

    df = DataFrame((; col1 = ["S", "S", "S", missing, "S", "S", "S", "S"]))
    @test isequal(
        values_of(df, Strings.replace_n(col("col1"), "S", "O", 2)),
        ["O", "O", "O", missing, "O", "O", "O", "O"],
    )
end

# py-polars: operations/namespaces/string/test_string.py::test_str_replace_n_zero_23570
@testset "Strings.replace_n with n = 0 replaces nothing" begin
    a = ["abc "^20 * "abc", "abc abc abc", "abc ghi"]
    df = DataFrame((; a, b = ["jkl", "pqr", "xyz"]))
    @test values_of(df, Strings.replace_n(col("a"), "abc", "XYZ", 0)) == a
    @test values_of(df, Strings.replace_n(col("a"), "abc", col("b"), 0)) == a
end

# py-polars: operations/namespaces/string/test_string.py::test_replace
@testset "Strings.replace: regex and literal patterns, capture groups" begin
    one, two = "* * text", "(with) special\n * chars **etc...?\$"
    df = DataFrame((; text = [one, two]))
    for (pattern, value, literal, expected) in [
            (raw"\*", "-", false, ["- * text", "(with) special\n - chars **etc...?\$"]),
            ("*", "-", true, ["- * text", "(with) special\n - chars **etc...?\$"]),
            (raw"\((with)\) special", raw":$1:", false, [one, ":with:\n * chars **etc...?\$"]),
        ]
        @test values_of(df, Strings.replace(col("text"), pattern, value; literal)) == expected
    end
    dot = DataFrame((; a = ["."]))
    @test values_of(dot, Strings.replace(col("a"), ".", raw"$0"; literal = true)) == [raw"$0"]
end

# py-polars: operations/namespaces/string/test_string.py::test_replace_all
@testset "Strings.replace_all: regex and literal patterns, capture groups" begin
    one, two = "* * text", "(with) special\n * chars **etc...?\$"
    df = DataFrame((; text = [one, two]))
    for (pattern, value, literal, expected) in [
            ("*", "-", true, ["- - text", "(with) special\n - chars --etc...?\$"]),
            (raw"\((with)\) special", raw":$1:", false, [one, ":with:\n * chars **etc...?\$"]),
        ]
        @test values_of(df, Strings.replace_all(col("text"), pattern, value; literal)) == expected
    end
    @test_throws PolarsError select(df, Strings.replace_all(col("text"), "*", ""))
    q = DataFrame((; a = [raw"(.)(\?)(\?)"]))
    @test values_of(q, Strings.replace_all(col("a"), raw"\?", raw"$0"; literal = true)) == [raw"(.)($0)($0)"]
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
        @test values_of(one, expr) == ["I found \$1 yesterday."]
        @test values_of(two, expr) ==
            ["I found \$1 yesterday.", "I lost \$2 yesterday and this string is longer than 32 characters."]
    end
end

# py-polars: operations/namespaces/string/test_string.py::test_replace_expressions
@testset "Strings.replace / replace_all: pattern and value expressions" begin
    df = DataFrame((; foo = ["123 bla 45 asd", "xyz 678 910t"], value = ["A", "B"]))
    @test values_of(df, Strings.replace(col("foo"), first(col("foo")), col("value"))) == ["A", "xyz 678 910t"]
    @test values_of(df, Strings.replace(col("foo"), last(col("foo")), "value")) == ["123 bla 45 asd", "value"]
    df = DataFrame((; foo = ["1 bla 45 asd", "xyz 6t"], pat = [raw"\d", raw"\W"]))
    @test values_of(df, Strings.replace_all(col("foo"), first(col("pat")), "value")) ==
        ["value bla valuevalue asd", "xyz valuet"]
end

# py-polars: operations/namespaces/string/test_string.py::test_str_to_lowercase, ::test_str_to_uppercase
# py-polars: operations/namespaces/string/test_string.py::test_str_case_cyrillic
@testset "Strings.lowercase / uppercase, also of Cyrillic" begin
    for (input, lower, upper) in [
            (["Hello", "WORLD"], ["hello", "world"], ["HELLO", "WORLD"]),
            (["Biтpyк", "Iвaн"], ["biтpyк", "iвaн"], ["BIТPYК", "IВAН"]),
        ]
        df = DataFrame((; s = input))
        @test values_of(df, Strings.lowercase(col("s"))) == lower
        @test values_of(df, Strings.uppercase(col("s"))) == upper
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
    @test values_of(DataFrame((; quotes)), Strings.titlecase(col("quotes"))) == [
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
        @test isequal(values_of(df, f(col("s"), col("pat"))), by_column)
        @test isequal(values_of(df, f(col("s"), missing)), whitespace)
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
        @test values_of(df, f(col("s"), missing)) == ws
        @test values_of(df, f(f(col("s"), missing), chars)) == then
        @test values_of(df, f(col("s"), direct)) == only_direct
    end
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
        @test isequal(values_of(df, f(col("s"), affix)), expected)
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
    @test isequal(values_of(df, Strings.strip_prefix(col("s"), col("prefix"))), ["-bar", "bar", "barfoo", "", missing, missing])
    @test isequal(values_of(df, Strings.strip_suffix(col("s"), col("suffix"))), ["foo-", "foo", "barfoo", "", missing, missing])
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
        @test _str_lists(values_of(df, Strings.split(x, ","))) == [["a", " b"], ["a"], ["ab", "c", "de"]]
    end
    df = DataFrame((; x = ["a_a", missing, "b", "c_c_c", ""]))
    @test isequal(
        _str_lists(values_of(df, Strings.split(col("x"), "_"))),
        [["a", "a"], missing, ["b"], ["c", "c", "c"], [""]],
    )
    @test isequal(
        _str_lists(values_of(df, Strings.split(col("x"), ""))),
        [["a", "_", "a"], missing, ["b"], ["c", "_", "c", "_", "c"], String[]],
    )
end

# py-polars: operations/namespaces/string/test_string.py::test_split_expr, ::test_str_split_self_broadcast
@testset "Strings.split: a separator per row" begin
    df = DataFrame((; x = ["a_a", missing, "b", "c*c*c", "dddd", ""], by = ["_", "#", "^", "*", "", ""]))
    @test isequal(
        _str_lists(values_of(df, Strings.split(col("x"), col("by")))),
        [["a", "a"], missing, ["b"], ["c", "c", "c"], ["d", "d", "d", "d"], String[]],
    )
    one = DataFrame((; a = ["a-/c"]))
    @test _str_lists(values_of(one, Strings.split(col("a"), lit(Series(:p, ["-", "/", "+"]))))) ==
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
    @test isequal(values_of(url, Strings.extract(col("u"), raw"candidate=(\w+)", 1)), ["messi", missing, "ronaldo"])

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
        @test isequal(values_of(df, expr), expected)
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
        @test isequal(values_of(df, Strings.join(col("s"), delimiter; ignore_nulls = false)), [keep_nulls])
        @test values_of(df, Strings.join(col("s"), delimiter)) == [ignore]
    end

    df = DataFrame((; i = [1], v = Union{Missing, String}[missing]))
    r = collect(agg(group_by(lazy(df), "i"), Strings.join(drop_nulls(col("v")), "")))
    @test r[:v] == [""]

    df = DataFrame((; val = ["A", "B", "C", "D"], id = [1, 1, 2, 2]))
    r = collect(agg(group_by(lazy(df), "id"), alias(Strings.join(col("val"), ","), "grouped")))
    @test eltype(r[:grouped]) == String
    @test sort(collect(r[:grouped])) == ["A,B", "C,D"]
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
        @test isequal(values_of(df, Strings.zfill(col("num"), col(len) + 1)), padded)
    end
    @test isequal(
        values_of(df, Strings.zfill(lit("10"), col("len_u64"))),
        ["010", "0010", "010", "10", "00010", "010", missing, "010"],
    )
    @test isequal(
        values_of(df, Strings.zfill(col("num"), 5)),
        ["-0010", "-0001", "00000", "00001", "00010", missing, "00001", "+0001"],
    )
end

# py-polars: operations/namespaces/string/test_string.py::test_replace_many_mapping_in_list
@testset "replace_strict of the strings within each list" begin
    df = DataFrame((; a = [["a", "b"]]))
    r = select(df, Lists.apply(col("a"), replace_strict(element(), ["a", "b"], [1, 2])))
    @test collect.(r[:a]) == [[1, 2]]
end

# Expected values from py-polars 1.43.2.
@testset "Strings.json_decode" begin
    df = DataFrame((; j = ["""{"a":1,"b":"x","c":[1,2]}""", """{"a":2}""", missing, """{"b":"é","a":null,"z":5}""", "null"]))
    run(frame, e) = collect(select(frame, alias(e, "r"))[:r])

    # py-polars: operations/namespaces/string/test_string.py::test_json_decode_series, ::test_str_json_decode_nested_struct
    r = run(df, col("j") |> Strings.json_decode(@NamedTuple{a::Int64, b::String, c::Vector{Int64}}))
    @test isequal(r[1], (a = 1, b = "x", c = [1, 2]))
    @test isequal(r[2], (a = 2, b = missing, c = missing))
    @test isequal(r[4], (a = missing, b = "é", c = missing))
    @test ismissing(r[3]) && ismissing(r[5])
    # Fields in another order than the keys, of which some are left out.
    @test isequal(run(df, Strings.json_decode(col("j"), @NamedTuple{b::Union{Missing, String}})), [(b = "x",), (b = missing,), missing, (b = "é",), missing])

    values(strings, T) = run(DataFrame((; j = strings)), Strings.json_decode(col("j"), T))
    @test isequal(values(["[1,2]", "[]", missing, "[null]"], Vector{Int64}), [[1, 2], Int64[], missing, [missing]])
    @test isequal(values(["1", "2", missing, "null"], Int64), [1, 2, missing, missing])
    @test values(["1", "2"], UInt8) isa Vector{UInt8}
    @test values(["1", "2.5"], Float64) == [1.0, 2.5]
    @test values(["\"a\"", "\"é\""], String) == ["a", "é"]
    @test values(["true", "false"], Bool) == [true, false]
    @test values(["\"2020-01-02\""], Date) == [Date(2020, 1, 2)]
    @test values(["\"2020-01-02T03:04:05\""], DateTime) == [DateTime(2020, 1, 2, 3, 4, 5)]
    nested = values(["""{"a":{"b":[{"c":1.5}]}}"""], @NamedTuple{a::@NamedTuple{b::Vector{@NamedTuple{c::Float64}}}})
    @test only(nested).a.b == [(c = 1.5,)]
    @test isempty(run(head(df, 0), Strings.json_decode(col("j"), @NamedTuple{a::Int64})))

    # py-polars: ::test_json_decode_raise_on_data_type_mismatch_13061, ::test_json_decode_primitive_to_list_11053
    @test_throws PolarsError values(["{\"a\":1", "x"], @NamedTuple{a::Int64})
    @test_throws PolarsError values(["\"a\"", "1.5"], Int64)
    @test_throws PolarsError select(DataFrame((; j = [1])), Strings.json_decode(col("j"), Int64))
    @test_throws ArgumentError Strings.json_decode(col("j"), Integer)
    @test_throws ArgumentError Strings.json_decode(col("j"), NamedTuple)
end

@testset "Strings.json_path_match" begin
    df = DataFrame(
        (;
            j = ["""{"a":"1"}""", missing, """{"a":2}""", """{"a":2.1}""", """{"a":true}""", """{"b":1}""", """{"a":{"x":[1,2]}}""", "bad", """{"a":null}"""],
            p = ["\$.a", "\$.a", "\$.a", "\$.a", "\$.a", "\$.b", "\$.a.x[1]", "\$.a", "\$.a"],
        )
    )
    # py-polars: operations/namespaces/string/test_string.py::test_jsonpath_single, ::test_json_path_match
    @test isequal(
        collect(select(df, col("j") |> Strings.json_path_match("\$.a"))[:j]),
        ["1", missing, "2", "2.1", "true", missing, "{\"x\":[1,2]}", missing, missing]
    )
    @test isequal(
        collect(select(df, Strings.json_path_match(col("j"), col("p")))[:j]),
        ["1", missing, "2", "2.1", "true", "1", "2", missing, missing]
    )
    @test_throws PolarsError select(df, Strings.json_path_match(col("j"), "\$["))
    @test_throws PolarsError select(DataFrame((; j = [1])), Strings.json_path_match(col("j"), "\$.a"))
end

@testset "Strings.contains_any" begin
    df = DataFrame((; s = ["Hello there", "hi", missing, "héllo", ""], ps = ["lo", "hi", "x", "é", ""]))
    run(e) = values_of(df, e)
    s = col("s")

    # py-polars: operations/namespaces/string/test_string.py::test_contains_any
    @test isequal(run(s |> Strings.contains_any(["ell", "hi"])), [true, true, missing, false, false])
    @test isequal(run(Strings.contains_any(s, ["HELL", "é"])), [false, false, missing, true, false])
    @test isequal(run(Strings.contains_any(s, ["HELL", "é"]; ascii_case_insensitive = true)), [true, false, missing, true, false])
    # Not for letters outside of ASCII, and no regular expressions.
    @test isequal(run(Strings.contains_any(s, ["É"]; ascii_case_insensitive = true)), [false, false, missing, false, false])
    @test select(DataFrame((; s = ["a.c", "abc"])), Strings.contains_any(col("s"), ["a.c"]))[:s] == [true, false]
    @test isequal(run(Strings.contains_any(s, [SubString("xéx", 2, 2)])), [false, false, missing, true, false])
    @test isequal(run(Strings.contains_any(s, ["ell", missing])), [true, false, missing, false, false])
    @test isequal(run(Strings.contains_any(s, String[])), [false, false, missing, false, false])
    @test isequal(run(Strings.contains_any(s, implode(col("ps")))), [true, true, missing, true, true])
    @test filter(df, s |> Strings.contains_any(["ell", "hi"]))[:ps] == ["lo", "hi"]
    @test isequal(collect(select(lazy(df), Strings.contains_any(s, ["ell"])); engine = :streaming)[:s], [true, false, missing, false, false])

    # A single string is the name of a column.
    @test_throws "ell" select(df, Strings.contains_any(s, "ell"))
    @test_throws PolarsError select(DataFrame((; n = [1])), Strings.contains_any(col("n"), ["a"]))
end

# py-polars: operations/namespaces/string/test_string.py
@testset "Strings.replace_many" begin
    text = DataFrame((; text = ["Tell me what you want"]))
    run(args...; options...) = only(collect(select(text, Strings.replace_many(col("text"), args...; options...))["text"]))
    # ::test_replace_many
    for (patterns, replace_with, ascii_case_insensitive, leftmost, expected) in (
            (["say"], "", false, false, "Tell me what you want"),
            (["me"], ["them"], false, false, "Tell them what you want"),
            (["me", "you"], "it", false, false, "Tell it what it want"),
            (["Me", "you"], "it", false, false, "Tell me what it want"),
            (["me", "you"], ["it"], false, false, "Tell it what it want"),
            (["me", "you"], ["you", "me"], false, false, "Tell you what me want"),
            (["Me", "you"], "it", true, false, "Tell it what it want"),
            (["me", "YOU"], ["you", "me"], true, false, "Tell you what me want"),
            (["Tell me", "Tell"], ["Don't tell", "Text"], false, false, "Text me what you want"),
            (["Tell me", "Tell"], ["Don't tell me", "Text"], false, true, "Don't tell me what you want"),
        )
        @test run(patterns, replace_with; ascii_case_insensitive, leftmost) == expected
        @test only(collect(select(text, col("text") |> Strings.replace_many(patterns, replace_with; ascii_case_insensitive, leftmost))["text"])) == expected
    end
    # ::test_replace_many_mapping
    @test run(Dict{String, String}()) == "Tell me what you want"
    @test run(Dict("me" => "you", "you" => "me")) == run("me" => "you", "you" => "me") == "Tell you what me want"
    @test run(["me" => "you", "YOU" => "me"]; ascii_case_insensitive = true) == "Tell you what me want"
    for f in (Strings.replace_many("me" => "é"), Strings.replace_many(Dict("me" => "é")))
        @test only(collect(select(text, col("text") |> f)["text"])) == "Tell é what you want"
    end
    # `leftmost` needs an order, which a `Dict` doesn't have
    @test run("Tell me" => "A", "Tell" => "B", "Tell me what" => "C"; leftmost = true) == "A what you want"
    @test run(["Tell" => "B", "Tell me" => "A"]; leftmost = true) == "B me what you want"
    @test_throws ArgumentError run(Dict("Tell me" => "A", "Tell" => "B"); leftmost = true)
    # ::test_replace_many_invalid_inputs
    @test_throws PolarsError run(["a"], ["b", "c"])
    @test_throws ArgumentError run([1], [2])
    @test_throws "unable to find column" run("me", "you")
    # plain text, nulls, and patterns from columns, which can't be different in each row
    df = DataFrame((; s = ["a.c abc", missing, "héé"], old = ["a.c", "x", "é"]))
    @test isequal(collect(select(df, Strings.replace_many(col("s"), ["a.c", "é"], ["1", "ee"]))["s"]), ["1 abc", missing, "heeee"])
    df = DataFrame((; s = ["a b", "b"], old = ["a", "b"], new = ["x", "y"], olds = [["a"], ["b"]]))
    @test collect(select(df, Strings.replace_many(col("s"), implode(col("old")), implode(col("new"))))["s"]) == ["x y", "y"]
    @test_throws PolarsError select(df, Strings.replace_many(col("s"), col("olds"), ["z"]))
end

@testset "Strings.extract_many and find_many" begin
    # ::test_extract_many
    df = DataFrame((; values = ["discontent", "foobar", missing]))
    patterns = ["winter", "disco", "onte", "discontent"]
    run(e) = collect(select(df, e)["values"])
    v = col("values")
    @test isequal(run(Strings.extract_many(v, patterns)), [["disco"], [], missing])
    @test isequal(run(v |> Strings.extract_many(patterns; overlapping = true)), [["disco", "onte", "discontent"], [], missing])
    @test isequal(run(Strings.extract_many(v, ["DISCO"])), [[], [], missing])
    @test isequal(run(Strings.extract_many(v, ["DISCO"]; ascii_case_insensitive = true)), [["disco"], [], missing])
    @test isequal(run(Strings.extract_many(v, ["discontent", "disco"]; leftmost = true)), [["discontent"], [], missing])
    @test isequal(run(v |> Strings.find_many(patterns; overlapping = true)), [[0, 4, 0], [], missing])
    @test isequal(run(Strings.find_many(v, ["ONTE"]; ascii_case_insensitive = true)), [[4], [], missing])
    @test isequal(run(Strings.find_many(v, ["content", "tent", "onte"]; leftmost = true)), [[3], [], missing])
    @test isequal(run(Strings.find_many(v, ["content", "tent", "onte"])), [[4], [], missing])
    df = DataFrame((; values = ["discontent", "rhapsody", "éa"], patterns = [["disco", "onte"], ["rhap", "ody"], ["a"]]))
    @test run(Strings.extract_many(v, col("patterns"))) == [["disco"], ["rhap", "ody"], ["a"]]
    # in characters, not in bytes
    @test run(Strings.find_many(v, col("patterns"))) == [[0], [0, 5], [1]]
    # ::test_find_many_raises, ::test_extract_many_raises
    for f in (Strings.find_many, Strings.extract_many)
        @test_throws PolarsError run(f(v, patterns; leftmost = true, overlapping = true))
        @test run(f(v, "patterns")) == run(f(v, col("patterns")))
        @test_throws "unable to find column" run(f(v, "disco"))
    end
end

@testset "Strings.encode and decode" begin
    df = DataFrame((; s = ["foo", "bar", missing], hex = ["666f6f", "626172", missing], base64 = ["Zm9v", "YmFy", missing]))
    # ::test_str_encode, ::test_str_decode
    for encoding in (:hex, :base64)
        @test isequal(collect(select(df, col("s") |> Strings.encode(encoding))["s"]), collect(df[encoding]))
        out = select(df, r = Strings.decode(col(encoding), encoding))
        @test isequal(collect(out["r"]), [codeunits("foo"), codeunits("bar"), missing])
        @test isequal(collect(select(out, cast(col("r"), String))["r"]), collect(df["s"]))
    end
    @test_throws ErrorException Strings.encode(col("s"), :utf8)
    @test_throws ErrorException Strings.decode(col("s"), :utf8)
    # ::test_str_decode_exception
    invalid = DataFrame((; s = ["not a valid", "626172", missing]))
    for encoding in (:hex, :base64)
        @test_throws PolarsError select(invalid, Strings.decode(col("s"), encoding))
    end
    @test isequal(collect(select(invalid, col("s") |> Strings.decode(:hex; strict = false))["s"]), [missing, codeunits("bar"), missing])
    # ::test_decode_strict
    df = DataFrame((; s = ["0IbQvTc3", "0J%2FQldCf0JA%3D", "0J%2FRgNC%2B0YHRgtC%2B"]))
    @test isequal(collect(select(df, Strings.decode(col("s"), :base64; strict = false))["s"]), [UInt8[0xd0, 0x86, 0xd0, 0xbd, 0x37, 0x37], missing, missing])
    @test_throws PolarsError select(df, Strings.decode(col("s"), :base64))
end

@testset "Strings.normalize" begin
    # ::test_string_normalize
    df = DataFrame((; s = ["01²", "ＫＡＤＯＫＡＷＡ", "e\u0301", missing]))
    for (form, expected) in (
            (:NFC, ["01²", "ＫＡＤＯＫＡＷＡ", "\u00e9", missing]), (:NFD, ["01²", "ＫＡＤＯＫＡＷＡ", "e\u0301", missing]),
            (:NFKC, ["012", "KADOKAWA", "\u00e9", missing]), (:NFKD, ["012", "KADOKAWA", "e\u0301", missing]),
        )
        @test isequal(collect(select(df, Strings.normalize(col("s"), form))["s"]), expected)
    end
    @test isequal(collect(select(df, Strings.normalize(col("s")))["s"]), collect(select(df, col("s") |> Strings.normalize(:NFC))["s"]))
    # ::test_string_normalize_wrong_input
    @test_throws ErrorException Strings.normalize(col("s"), :foobar)
end

@testset "Strings.split: inclusive" begin
    df = DataFrame((; s = ["a-b-c", "x", "-", missing], by = ["-", "-", "-", "-"]))
    column(e) = values_of(df, e)
    for by in ("-", col("by"))
        @test isequal(column(Strings.split(col("s"), by; inclusive = true)), [["a-", "b-", "c"], ["x"], ["-"], missing])
    end
    @test isequal(column(col("s") |> Strings.split("-"; inclusive = true)), [["a-", "b-", "c"], ["x"], ["-"], missing])
    @test isequal(column(Strings.split(col("s"), "-")), [["a", "b", "c"], ["x"], ["", ""], missing])
end

@testset "Strings.json_decode: a length of time has the unit of its type" begin
    df = DataFrame((; j = ["{\"us\":1,\"ms\":2}"]))
    decoded = select(df, Strings.json_decode(col("j"), @NamedTuple{us::Microsecond, ms::Millisecond}))
    @test collect(decoded["j"]) == [(us = Microsecond(1), ms = Millisecond(2))]
    @test collect(unnest(decoded, "j")["ms"]) == [Millisecond(2)]
    @test_throws ArgumentError Strings.json_decode(col("j"), Hour) # which polars doesn't have
end

@testset "Strings.to_decimal" begin
    df = DataFrame((; s = ["40.12", "3420.13", "-0.555", "x", missing, "1e3"]))
    out = select(df, col("s") |> Strings.to_decimal(; scale = 2))[1]
    @test eltype(out) == Union{Missing, Decimal{38, 2, Int128}}
    @test isequal(string.(collect(out)), ["40.12", "3420.13", "-0.56", "missing", "missing", "1000.00"])
    @test_throws PolarsError select(df, Strings.to_decimal(col("s"); scale = 39))
end

@testset "Strings: patterns and literal text" begin
    df = DataFrame((; t = ["b1", "Aé-2", missing]))
    f(expr) = values_of(df, expr)
    @test isequal(f(col("t") |> Strings.split("[0-9é]"; literal = false)), [["b", ""], ["A", "-", ""], missing])
    @test isequal(f(col("t") |> Strings.split("[0-9é]"; literal = false, inclusive = true)), [["b1"], ["Aé", "-2"], missing])
    @test_throws PolarsError f(col("t") |> Strings.split("[0-"; literal = false))
    @test isequal(f(col("t") |> Strings.split("[0-"; literal = false, strict = false)), [missing, missing, missing])
    @test isequal(f(col("t") |> Strings.split_exact("-", 1; inclusive = true))[2], (field_0 = "Aé-", field_1 = "2"))
    @test isequal(f(col("t") |> Strings.find("[0-9]")), [1, 3, missing])
    @test isequal(f(col("t") |> Strings.find("[0-9]"; literal = true)), [missing, missing, missing])
    @test isequal(f(col("t") |> Strings.find("-"; literal = true)), [missing, 2, missing])
    @test isequal(f(col("t") |> Strings.find("[0-"; strict = false)), [missing, missing, missing])
    text = "a.b*c[1]\$#&-~ x\\+?(){}^|"
    @test values_of(DataFrame((; t = [text])), col("t") |> Strings.contains("^" * escape_regex(text) * "\$")) == [true]
end

@testset "Strings.from_code_point" begin
    df = DataFrame((; k = [97, 8364, missing], n = [97, -1, 3]))
    @test isequal(values_of(df, col("k") |> Strings.from_code_point), ["a", "€", missing])
    @test_throws PolarsError select(df, col("n") |> Strings.from_code_point)
end
