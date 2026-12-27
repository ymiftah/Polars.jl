# read_csv / write_csv. Scanning options that only make sense lazily are in lazyframe/scan_csv.jl.
using CategoricalArrays: CategoricalValue
using TimeZones

"""Writes `text` to a new file and returns its path."""
function csv_file(text)
    path = tempname()
    write(path, text)
    return path
end
read_csv_text(text; kwargs...) = read_csv(csv_file(text); kwargs...)
csv_text(df; kwargs...) = (io = IOBuffer(); write_csv(io, df; kwargs...); String(take!(io)))

"""Checks the names, the element types and the values of `df` against `columns`, a `NamedTuple`."""
function check_columns(df, columns)
    @test names(df) == [String(name) for name in keys(columns)]
    for (name, want) in pairs(columns)
        got = collect(df[name])
        @test Base.nonmissingtype(eltype(got)) == Base.nonmissingtype(eltype(want))
        @test isequal(got, want)
    end
    return nothing
end

@testset "read_csv: dates, datetimes and times" begin
    # py-polars: io/test_csv.py::test_quoted_date
    check_columns(
        read_csv_text("a,b\n\"2022-01-01\",1\n\"2022-01-02\",2\n"; try_parse_dates = true),
        (a = [Date(2022, 1, 1), Date(2022, 1, 2)], b = [1, 2])
    )
    # py-polars: io/test_csv.py::test_date_pattern_with_datetime_override_10826
    for (text, want) in (
            ("col\n2023-01-01\n2023-02-01\n2023-03-01", [DateTime(2023, m, 1) for m in 1:3]),
            (
                "col\n2023-01-01T01:02:03\n2023-02-01\n2023-03-01",
                [DateTime(2023, 1, 1, 1, 2, 3), DateTime(2023, 2, 1), DateTime(2023, 3, 1)],
            ),
        )
        check_columns(read_csv_text(text; schema_overrides = Dict("col" => DateTime)), (col = want,))
    end
    # py-polars: io/test_csv.py::test_csv_overwrite_datetime_dtype
    data = "a\n2020-1-1T00:00:00.123456789\n2020-1-2T00:00:00.987654321\n2020-1-3T00:00:00.132547698\n"
    for try_parse_dates in (true, false)
        df = read_csv_text(data; try_parse_dates, schema_overrides = Dict("a" => DateTime))
        @test collect(df[:a]) == [DateTime(2020, 1, d, 0, 0, 0, ms) for (d, ms) in ((1, 123), (2, 987), (3, 132))]
        @test collect(select(df, Dt.timestamp(col("a"); time_unit = :us))[:a]) .% 1_000_000 == [123456, 987654, 132547]
    end
    # py-polars: io/test_csv.py::test_datetime_parsing
    df = read_csv_text(
        "timestamp,open,high\n2021-01-01 00:00:00,0.00305500,0.00306000\n2021-01-01 00:15:00,0.00298800,0.00300400\n";
        try_parse_dates = true
    )
    check_columns(
        df, (
            timestamp = [DateTime(2021, 1, 1), DateTime(2021, 1, 1, 0, 15)],
            open = [0.003055, 0.002988], high = [0.00306, 0.003004],
        )
    )
    # py-polars: io/test_csv.py::test_datetime_parsing_default_formats
    df = read_csv_text(
        """
        ts_dmy,ts_dmy_f,ts_dmy_p
        01/01/2021 00:00:00,31-01-2021T00:00:00.123,31-01-2021 11:00
        01/01/2021 00:15:00,31-01-2021T00:15:00.123,31-01-2021 01:00
        01/01/2021 00:30:00,31-01-2021T00:30:00.123,31-01-2021 01:15
        01/01/2021 00:45:00,31-01-2021T00:45:00.123,31-01-2021 01:30
        """; try_parse_dates = true
    )
    check_columns(
        df, (
            ts_dmy = [DateTime(2021, 1, 1, 0, m) for m in 0:15:45],
            ts_dmy_f = [DateTime(2021, 1, 31, 0, m, 0, 123) for m in 0:15:45],
            ts_dmy_p = [DateTime(2021, 1, 31, h, m) for (h, m) in ((11, 0), (1, 0), (1, 15), (1, 30))],
        )
    )
    # py-polars: io/test_csv.py::test_fallback_chrono_parser
    days = [Date(2021, 1, 1), Date(2021, 2, 2), Date(2021, 10, 10)]
    check_columns(
        read_csv_text(
            "date_1,date_2\n2021-01-01,2021-1-1\n2021-02-02,2021-2-2\n2021-10-10,2021-10-10\n"; try_parse_dates = true
        ),
        (date_1 = days, date_2 = days)
    )
    # py-polars: io/test_csv.py::test_csv_date_handling
    text = "date\n1745-04-02\n1742-03-21\n1743-06-16\n1730-07-22\n\n1739-03-16\n"
    want = [Date(1745, 4, 2), Date(1742, 3, 21), Date(1743, 6, 16), Date(1730, 7, 22), missing, Date(1739, 3, 16)]
    check_columns(read_csv_text(text; try_parse_dates = true), (date = want,))
    check_columns(read_csv_text(text; schema_overrides = Dict("date" => Date)), (date = want,))
    # py-polars: io/test_csv.py::test_csv_no_date_dtype_because_string
    check_columns(
        read_csv_text("date\n2024-01-01\n2024-01-02\nhello\n"; try_parse_dates = true),
        (date = ["2024-01-01", "2024-01-02", "hello"],)
    )
    # py-polars: io/test_csv.py::test_csv_infer_date_dtype
    check_columns(
        read_csv_text("date\n2024-01-01\n\"2024-01-02\"\n\n2024-01-04\n"; try_parse_dates = true),
        (date = [Date(2024, 1, 1), Date(2024, 1, 2), missing, Date(2024, 1, 4)],)
    )
    # py-polars: io/test_csv.py::test_csv_date_dtype_ignore_errors
    check_columns(
        read_csv_text("date\nhello\n2024-01-02\nworld\n!!\n"; ignore_errors = true, schema_overrides = Dict("date" => Date)),
        (date = [missing, Date(2024, 1, 2), missing, missing],)
    )
    # py-polars: io/test_csv.py::test_ignore_errors_date_parser
    @test_throws PolarsError read_csv_text("int,float,date\n3,3.4,X"; schema_overrides = Dict("date" => Date))
    # py-polars: io/test_csv.py::test_csv_read_time_dtype, ::test_csv_read_time_schema_overrides
    path = csv_file("time\n00:00:00.000000000\n")
    for df in (
            read_csv(path; try_parse_dates = true),
            read_csv(path; schema_overrides = Dict("time" => Time)),
            collect(scan_csv(path; try_parse_dates = true)),
            collect(scan_csv(path; schema_overrides = Dict("time" => Time))),
            collect(scan_csv(path; schema_overrides = Dict("time" => Time)); engine = :streaming),
        )
        check_columns(df, (time = [Time(0)],))
    end
end

@testset "read_csv: a written value read back as the given type" begin
    # py-polars: io/test_csv.py::test_read_csv_cast_unparsable_later
    text = csv_text(DataFrame((; x = [Time(12, 15)])))
    check_columns(read_csv_text(text; schema_overrides = Dict("x" => Time)), (x = [Time(12, 15)],))
end

@testset "read_csv: time zones" begin
    # py-polars: io/test_csv.py::test_tz_aware_try_parse_dates
    df = read_csv_text(
        """
        a,b,c,d
        2020-01-01T02:00:00+01:00,2021-04-28T00:00:00+02:00,2021-03-28T00:00:00+01:00,2
        2020-01-01T03:00:00+01:00,2021-04-29T00:00:00+02:00,2021-03-29T00:00:00+02:00,3
        """; try_parse_dates = true
    )
    utc(args...) = ZonedDateTime(DateTime(args...), tz"UTC")
    check_columns(
        df, (
            a = [utc(2020, 1, 1, 1), utc(2020, 1, 1, 2)],
            b = [utc(2021, 4, 27, 22), utc(2021, 4, 28, 22)],
            c = [utc(2021, 3, 27, 23), utc(2021, 3, 28, 22)],
            d = [2, 3],
        )
    )
    # py-polars: io/test_csv.py::test_csv_try_parse_dates_leading_zero_8_digits_22167
    df = read_csv_text(
        "a\n2025-04-06T18:56:42.617736974Z\n2025-04-06T18:57:42.77756192Z\n2025-04-06T18:58:44.56928733Z";
        try_parse_dates = true
    )
    @test collect(df[:a]) == [utc(2025, 4, 6, 18, 56, 42, 617), utc(2025, 4, 6, 18, 57, 42, 777), utc(2025, 4, 6, 18, 58, 44, 569)]
    @test collect(select(df, Dt.timestamp(col("a"); time_unit = :us))[:a]) .% 1_000_000 == [617736, 777561, 569287]
end

@testset "read_csv: types and inference" begin
    # py-polars: io/test_csv.py::test_infer_schema_false
    path = csv_file("a,b,c\n1,2,3\n1,2,3\n")
    for df in (read_csv(path; infer_schema_length = 0), collect(scan_csv(path; infer_schema_length = 0)))
        check_columns(df, (a = ["1", "1"], b = ["2", "2"], c = ["3", "3"]))
    end
    # py-polars: io/test_csv.py::test_csv_int_types
    types = [UInt8, Int8, UInt16, Int16, UInt32, Int32, UInt64, Int64]
    ints = ["u8", "i8", "u16", "i16", "u32", "i32", "u64", "i64"]
    rows = [
        join(zeros(Int, 8), ","),
        join([T <: Signed ? typemin(T) : 0 for T in types], ","),
        join(typemax.(types), ","),
        "01,01,01,01,01,01,01,01",
        "01,-01,01,-01,01,-01,01,-01",
    ]
    df = read_csv_text(
        join([join(ints, ",") * ",i128"; rows .* "," .* ["0", string(typemin(Int128)), string(typemax(Int128)), "01", "-01"]], "\n");
        schema_overrides = Dict(zip(ints, types))
    )
    for (name, T) in zip(ints, types)
        got = collect(df[name])
        @test eltype(got) == T
        @test got == T[0, T <: Signed ? typemin(T) : 0, typemax(T), 1, T <: Signed ? -1 : 1]
    end
    # no override can name Int128, but inference finds it
    @test eltype(df["i128"]) == Int128
    @test collect(df["i128"]) == Int128[0, typemin(Int128), typemax(Int128), 1, -1]
    # py-polars: io/test_csv.py::test_csv_float_parsing
    for (line, want) in (
            ("123.86,+123.86,-123.86", [123.86, 123.86, -123.86]),
            (".987,+.987,-.987", [0.987, 0.987, -0.987]),
            ("5.,+5.,-5.", [5.0, 5.0, -5.0]),
            ("inf,+inf,-inf", [Inf, Inf, -Inf]),
            ("NaN,+NaN,-NaN", [NaN, NaN, NaN]),
            ("1e27,1E65,1e-28,1E-9", [1.0e27, 1.0e65, 1.0e-28, 1.0e-9]),
            ("+1e27,+1E65,+1e-28,+1E-9", [1.0e27, 1.0e65, 1.0e-28, 1.0e-9]),
            ("1e+27,1E+65,1e-28,1E-9", [1.0e27, 1.0e65, 1.0e-28, 1.0e-9]),
            ("+1e+27,+1E+65,+1e-28,+1E-9", [1.0e27, 1.0e65, 1.0e-28, 1.0e-9]),
            ("-1e+27,-1E+65,-1e-28,-1E-9", [-1.0e27, -1.0e65, -1.0e-28, -1.0e-9]),
        )
        df = read_csv_text(line * "\n"; has_header = false)
        @test [eltype(df[name]) for name in names(df)] == fill(Float64, length(want))
        @test isequal([only(collect(df[name])) for name in names(df)], want)
    end
    # py-polars: io/test_csv.py::test_csv_field_schema_inference_with_whitespace
    check_columns(
        read_csv_text("bool,bool-,-bool,float,float-,-float,int,int-,-int\ntrue,true , true,1.2,1.2 , 1.2,1,1 , 1\n"),
        NamedTuple{Tuple(Symbol.(["bool", "bool-", "-bool", "float", "float-", "-float", "int", "int-", "-int"]))}(
            ([true], ["true "], [" true"], [1.2], ["1.2 "], [" 1.2"], [1], ["1 "], [" 1"])
        )
    )
    # py-polars: io/test_csv.py::test_csv_schema_overrides_bool
    for header in ("a, b", "a,b")
        df = read_csv_text("$header\n,false\n,false\n,false"; schema_overrides = Dict("a" => Bool, "b" => Bool))
        @test [eltype(df[name]) for name in names(df)] == [Union{Missing, Bool}, Bool]
    end
    # py-polars: io/test_csv.py::test_read_csv_i64_overflow_infers_i128_27654
    df = read_csv_text("value,name\n12345678901234567890,abc\n99999999999999999999,abc")
    check_columns(df, (value = Int128[12345678901234567890, 99999999999999999999], name = ["abc", "abc"]))
    # py-polars: io/test_csv.py::test_read_csv_mixed_i64_i128_infers_i128_27654
    check_columns(read_csv_text("value\n100\n12345678901234567890"), (value = Int128[100, 12345678901234567890],))
    # py-polars: io/test_csv.py::test_read_csv_mixed_i128_float_infers_float64_27654
    check_columns(read_csv_text("value\n12345678901234567890\n1.5"), (value = [1.2345678901234567e19, 1.5],))
    # py-polars: io/test_csv.py::test_csv_no_new_line_last
    check_columns(read_csv_text("a b\n1 1\n2 2\n3 2.1"; separator = ' '), (a = [1, 2, 3], b = [1.0, 2.0, 2.1]))
    # py-polars: io/test_csv.py::test_error_message
    @test_throws PolarsError read_csv_text("target,wind,energy,miso\n1,2,3,4\n1,2,1e5,1\n"; infer_schema_length = 1)
    # py-polars: io/test_csv.py::test_ignore_try_parse_dates
    df = read_csv_text(
        "a,b,c\n1,i,16200126\n2,j,16250130\n3,k,17220012\n4,l,17290009\n";
        schema_overrides = Dict("a" => String, "b" => String, "c" => String)
    )
    check_columns(
        df, (a = ["1", "2", "3", "4"], b = ["i", "j", "k", "l"], c = ["16200126", "16250130", "17220012", "17290009"])
    )
    # py-polars: io/test_csv.py::test_schema_overrides_dict_with_nonexistent_columns
    for extra in (["c"], ["c", "d"])
        overrides = Dict(name => Int64 for name in ["a"; extra])
        check_columns(read_csv_text("a,b\n1,hi\n"; schema_overrides = overrides), (a = [1], b = ["hi"]))
    end
    # py-polars: io/test_csv.py::test_read_csv_invalid_schema_overrides
    @test_throws TypeError read_csv_text("a,b\n1,foo\n2,bar\n3,baz\n"; schema_overrides = Set([Int64, String]))
    # py-polars: io/test_csv.py::test_read_csv_comments_on_top_with_schema_11667
    check_columns(
        read_csv_text(
            "# This is a comment\nA,B\n1,Hello\n2,World"; comment_prefix = "#",
            schema_overrides = Dict("A" => Int32, "B" => String)
        ),
        (A = Int32[1, 2], B = ["Hello", "World"])
    )
    # py-polars: io/test_csv.py::test_ignore_errors_casting_dtypes
    text = "inventory\n10\n\n400\n90\n"
    overrides = Dict("inventory" => Int8)
    check_columns(
        read_csv_text(text; schema_overrides = overrides, ignore_errors = true), (inventory = Union{Missing, Int8}[10, missing, missing, 90],)
    )
    @test_throws PolarsError read_csv_text(text; schema_overrides = overrides)
end

@testset "read_csv: null values and empty fields" begin
    # py-polars: io/test_csv.py::test_csv_null_values
    text = "a,b,c\nna,b,c\na,na,c\n"
    df = read_csv_text(text; null_value = "na")
    check_columns(df, (a = [missing, "a"], b = ["b", missing], c = ["c", "c"]))
    @test csv_text(df; null_value = "na") == text
    @test_throws PolarsError read_csv_text("")
    # py-polars: io/test_csv.py::test_csv_missing_is_empty_string
    check_columns(
        read_csv_text("\na,b,c\nna,,c\n,b,\n"; missing_is_null = false),
        (a = ["na", ""], b = ["", "b"], c = ["c", ""])
    )
    text = "\na,b,c,d,e,f,g\nna,,,,na,,\na,na,c,,,,g\n,,,\n,,,na,,,\n"
    M = missing
    for (missing_is_null, rows) in (
            (true, [(M, M, M, M, M, M, M), ("a", M, "c", M, M, M, "g"), (M, M, M, M, M, M, M), (M, M, M, M, M, M, M)]),
            (false, [(M, "", "", "", M, "", ""), ("a", M, "c", "", "", "", "g"), ("", "", "", "", "", "", ""), ("", "", "", M, "", "", "")]),
        )
        df = read_csv_text(text; null_value = "na", missing_is_null)
        @test names(df) == ["a", "b", "c", "d", "e", "f", "g"]
        for (i, name) in enumerate(names(df))
            @test isequal(collect(df[name]), [row[i] for row in rows])
        end
    end
    # py-polars: io/test_csv.py::test_empty_string_missing_round_trip
    df = DataFrame((; varA = ["A", "", missing], varB = ["B", "", missing]))
    for null_value in (nothing, "NA", "NULL", "\\N")
        back = read_csv_text(csv_text(df; null_value); null_value)
        check_columns(back, (varA = ["A", "", missing], varB = ["B", "", missing]))
    end
    # py-polars: io/test_csv.py::test_csv_multiple_null_values
    df = DataFrame((; a = [1, 2, missing, 4], b = ["2022-01-01", "__NA__", "", "NA"]))
    check_columns(
        read_csv_text(csv_text(df); null_value = "NA"),
        (a = [1, 2, missing, 4], b = ["2022-01-01", "__NA__", "", missing])
    )
    # py-polars: io/test_csv.py::test_escaped_null_values
    df = read_csv_text(
        "\"a\",\"b\",\"c\"\n\"a\",\"n/a\",\"NA\"\n\"None\",\"2\",\"3.0\"\n";
        null_value = "n/a", schema_overrides = Dict("a" => String, "b" => Int64)
    )
    check_columns(df, (a = ["a", "None"], b = [missing, 2], c = ["NA", "3.0"]))
    # py-polars: io/test_csv.py::test_skip_new_line_embedded_lines
    text = "a,b,c,d,e\\n\n1,2,3,\"\\n Test\",\\n\n4,5,6,\"Test A\",\\n\n7,8,,\"Test B \\n\",\\n"
    for (missing_is_null, value) in ((false, ""), (true, missing))
        df = read_csv_text(text; skip_rows_after_header = 1, infer_schema_length = 0, missing_is_null)
        check_columns(
            df, NamedTuple{(:a, :b, :c, :d, Symbol("e\\n"))}(
                (["4", "7"], ["5", "8"], ["6", value], ["Test A", "Test B \\n"], ["\\n", "\\n"])
            )
        )
    end
    # py-polars: io/test_csv.py::test_skip_rows_different_field_len
    for (missing_is_null, value) in ((false, ""), (true, missing))
        df = read_csv_text("a,b\n1,A\n2,\n3,B\n4,\n"; skip_rows_after_header = 2, missing_is_null)
        check_columns(df, (a = [3, 4], b = ["B", value]))
    end
    # py-polars: io/test_csv.py::test_csv_quoted_missing
    df = read_csv_text(
        "\"col1\"|\"col2\"|\"col3\"|\"col4\"\n\"0\"|\"Free text with a line\nbreak\"|\"123\"|\"456\"\n" *
            "\"1\"|\"Free text without a linebreak\"|\"\"|\"789\"\n\"0\"|\"Free text with \ntwo \nlinebreaks\"|\"101112\"|\"131415\"";
        separator = '|', schema_overrides = Dict("col3" => Int32)
    )
    check_columns(
        df, (
            col1 = [0, 1, 0],
            col2 = ["Free text with a line\nbreak", "Free text without a linebreak", "Free text with \ntwo \nlinebreaks"],
            col3 = Union{Missing, Int32}[123, missing, 101112],
            col4 = [456, 789, 131415],
        )
    )
end

@testset "read_csv: header, lines and skipping" begin
    # py-polars: io/test_csv.py::test_empty_line_with_single_column
    check_columns(read_csv_text("a\n\nb\n"; has_header = false, comment_prefix = "#"), (column_1 = ["a", missing, "b"],))
    # py-polars: io/test_csv.py::test_empty_line_with_multiple_columns
    check_columns(
        read_csv_text("a,b\n\nc,d\n"; has_header = false, comment_prefix = "#"),
        (column_1 = ["a", missing, "c"], column_2 = ["b", missing, "d"])
    )
    # py-polars: io/test_csv.py::test_preserve_whitespace_at_line_start
    check_columns(read_csv_text("   a\n  b  \n    c\nd"; has_header = false), (column_1 = ["   a", "  b  ", "    c", "d"],))
    # py-polars: io/test_csv.py::test_csv_multi_char_comment
    check_columns(
        read_csv_text("#a,b\n##c,d\n"; has_header = false, comment_prefix = "##"), (column_1 = ["#a"], column_2 = ["b"])
    )
    for (skip_rows, text) in (
            (1, "<filemeta>\n#!skip\n#!skip\nCol1\tCol2\n"),
            (0, "\n#!skip\n#!skip\nCol1\tCol2"),
            (0, "#!skip\nCol1\tCol2\n#!skip\n"),
            (0, "#!skip\nCol1\tCol2"),
        )
        check_columns(
            read_csv_text(text; separator = '\t', comment_prefix = "#!", skip_rows), (Col1 = String[], Col2 = String[])
        )
    end
    # py-polars: io/test_csv.py::test_csv_invalid_quoted_comment_line
    check_columns(
        read_csv_text("#\"Comment\nColA\tColB\n1\t2"; separator = '\t', comment_prefix = "#"), (ColA = [1], ColB = [2])
    )
    # py-polars: io/test_csv.py::test_csv_schema_offset
    text = "metadata\nline\ncol1,col2,col3\nalpha,beta,gamma\n1,2.0,\"A\"\n3,4.0,\"B\"\n5,6.0,\"C\"\n"
    values = ([1, 3, 5], [2.0, 4.0, 6.0], ["A", "B", "C"])
    check_columns(read_csv_text(text; skip_rows = 3), NamedTuple{(:alpha, :beta, :gamma)}(values))
    check_columns(read_csv_text(text; skip_rows = 2, skip_rows_after_header = 1), NamedTuple{(:col1, :col2, :col3)}(values))
    # the two cases on foods1.csv are in lazyframe/scan_csv.jl
    # py-polars: io/test_csv.py::test_skip_rows_after_header_pyarrow
    check_columns(read_csv_text("foo,bar\n1,2\n3,4\n5,6\n"; skip_rows_after_header = 1), (foo = [3, 5], bar = [4, 6]))
    # py-polars: io/test_csv.py::test_csv_whitespace_separator_at_start_do_not_skip
    df = read_csv_text("\t\t\t\t0\t1"; separator = '\t', has_header = false)
    @test names(df) == ["column_$i" for i in 1:6]
    @test isequal([only(collect(df[name])) for name in names(df)], [missing, missing, missing, missing, 0, 1])
    # py-polars: io/test_csv.py::test_csv_whitespace_separator_at_end_do_not_skip
    df = read_csv_text("0\t1\t\t\t\t"; separator = '\t', has_header = false)
    @test isequal([only(collect(df[name])) for name in names(df)], [0, 1, missing, missing, missing, missing])
    # py-polars: io/test_csv.py::test_duplicated_columns
    check_columns(read_csv_text("a,a\n1,2\n"), (a = [1], a_duplicated_0 = [2]))
    # py-polars: io/test_csv.py::test_read_csv_name_deduplication_conflict_28310
    for text in ("a,a,a_duplicated_0\n1,2,3\n", "a,a_duplicated_0,a\n1,2,3\n")
        lf = scan_csv(csv_file(text))
        @test_throws PolarsError collect(lf)
    end
    # py-polars: io/test_csv.py::test_csv_statistics_offset
    @test size(read_csv_text(join(0:4999, "\n"); n_rows = 5000)) == (4999, 1)
    # py-polars: io/test_csv.py::test_read_csv_chunked
    df = read_csv_text("1\n"^10_000; row_index_name = "count")
    @test collect(df["count"]) == 0:9998
    # py-polars: io/test_csv.py::test_csv_multiline_splits
    field = join(["\""; ["xx,"^(i % 5) for i in 1:5000]; "\""], "\n")
    df = read_csv_text("field1,field2,$field\n"^4; has_header = false)
    @test size(df) == (4, 3)
    @test collect(df["column_3"]) == fill(field[2:(end - 1)], 4)
    # py-polars: io/test_csv.py::test_read_csv_n_rows_outside_heuristic
    text = ",,,?????????\n"^1000 * "?"^49 * ",,,\n" * ",,,?????????\n"^1048
    df = read_csv_text(text; n_rows = 2048, has_header = false)
    @test size(df) == (2048, 4)
    @test count(!ismissing, collect(df["column_1"])) == 1
    # py-polars: io/test_csv.py::test_csv_double_new_line
    check_columns(
        read_csv_text("a,b,c\n\n"; has_header = false),
        (column_1 = ["a", missing], column_2 = ["b", missing], column_3 = ["c", missing])
    )
    # py-polars: io/test_csv.py::test_csv_quoted_newlines_skip_rows_19535
    check_columns(read_csv_text("\"a\nb\"\n0\n"; has_header = false, skip_rows = 1), (column_1 = [0],))
    # py-polars: io/test_csv.py::test_trailing_separator_8240
    path = csv_file("A|B|")
    for df in (read_csv(path; separator = '|', has_header = false), collect(scan_csv(path; separator = '|', has_header = false)))
        check_columns(df, (column_1 = ["A"], column_2 = ["B"], column_3 = Union{Missing, String}[missing]))
    end
    # py-polars: io/test_csv.py::test_skip_crlf
    path = csv_file("\r\n\r\nline before <3a>\r\nA,B\r\n1,2")
    for df in (read_csv(path; skip_rows = 1), collect(scan_csv(path; skip_rows = 1)))
        check_columns(df, (A = [1], B = [2]))
    end
    # py-polars: io/test_csv.py::test_csv_skip_rows_with_interleaved_comments_25840
    path = csv_file("// x//\na,b\n//a, b\n,\nu\n2")
    for df in (
            read_csv(path; comment_prefix = "//", skip_rows = 2), collect(scan_csv(path; comment_prefix = "//", skip_rows = 2)),
        )
        check_columns(df, (u = [2],))
    end
    # py-polars: io/test_csv.py::test_csv_comment_after_header_25841
    for read in (read_csv, path -> collect(scan_csv(path; comment_prefix = "//")))
        path = csv_file("RowA,RowB,RowC\n// Comment line\na,b,c")
        df = read === read_csv ? read_csv(path; comment_prefix = "//") : read(path)
        check_columns(df, (RowA = ["a"], RowB = ["b"], RowC = ["c"]))
    end
    check_columns(read_csv_text("A,B\n# Comment 1\n# Comment 2\n1,2\n3,4"; comment_prefix = "#"), (A = [1, 3], B = [2, 4]))
end

@testset "read_csv: empty input, BOM and tiny files" begin
    # py-polars: io/test_csv.py::test_empty_bytes, ::test_read_empty_csv, ::test_empty_csv_no_raise, ::test_empty_csv_raise, ::test_empty_csv
    path = csv_file("")
    for has_header in (true, false)
        @test_throws PolarsError read_csv(path; has_header)
        @test_throws PolarsError collect(scan_csv(path; has_header))
    end
    # py-polars: io/test_csv.py::test_csv_9929
    @test_throws PolarsError read_csv_text("nrs\n1\n2\n3\n"; skip_rows = 10^6)
    # py-polars: io/test_csv.py::test_only_empty_quote_string, ::test_only_header_with_newline, ::test_single_char_input_25908
    for (text, name) in (("\"\"", ""), ("xx\n", "xx"), ("x", "x"))
        path = csv_file(text)
        for df in (read_csv(path), collect(scan_csv(path)))
            @test names(df) == [name]
            @test eltype(df[name]) == String && isempty(collect(df[name]))
        end
    end
    # py-polars: io/test_csv.py::test_utf8_bom
    @test_throws PolarsError read_csv_text("\ufeff")
    for (text, columns) in (("A", (A = String[],)), ("A\n1\n2\n3", (A = [1, 2, 3],)))
        path = csv_file("\ufeff" * text)
        check_columns(read_csv(path), columns)
        check_columns(collect(scan_csv(path)), columns)
    end
    # py-polars: io/test_csv.py::test_invalid_utf8_bom
    path = csv_file(UInt8[0xef, 0xaa, 0xbd, 0x41, 0x0a, 0x33])
    for df in (read_csv(path), collect(scan_csv(path)))
        check_columns(df, NamedTuple{(Symbol("\ufabdA"),)}(([3],)))
    end
    # py-polars: io/test_csv.py::test_header_only_column_selection_17173
    check_columns(collect(select(scan_csv(csv_file("A,B")), "B")), (B = String[],))
    # py-polars: io/test_csv.py::test_projection_applied_on_file_with_no_rows_16606
    path = csv_file("a,b,c,d\n")
    check_columns(collect(select(scan_csv(path), "a", "b")), (a = String[], b = String[]))
    check_columns(select(read_csv(path), "a", "b"), (a = String[], b = String[]))
    # py-polars: io/test_csv.py::test_read_csv_single_column
    path = csv_file("a,b,c\n1,2,3\n4,5,6\n")
    check_columns(collect(select(scan_csv(path), "b")), (b = [2, 5],))
    # py-polars: io/test_csv.py::test_read_csv_columns_argument
    path = csv_file("a,b,c\n1,2,3\n1,2,3\n")
    for (columns, want) in ((["a", "b"], (a = [1, 1], b = [2, 2])), (["a", "c"], (a = [1, 1], c = [3, 3])), (["b"], (b = [2, 2],)))
        check_columns(collect(select(scan_csv(path), columns...)), want)
    end
end

@testset "read_csv: quoting and escapes" begin
    # py-polars: io/test_csv.py::test_read_csv_buffer_ownership
    check_columns(
        read_csv_text("\U1F600,5.55,333\n\U1F606,-5.0,666"; has_header = false),
        (column_1 = ["😀", "😆"], column_2 = [5.55, -5.0], column_3 = [333, 666])
    )
    # py-polars: io/test_csv.py::test_csv_quote_char
    text = "linenum,last_name,first_name\n1,Jagger,Mick\n2,O\"Brian,\"Mary\"\n3,Richards,Keith\n4,L\"Etoile,Bennet\n" *
        "5,Watts,Charlie\n6,Smith,D\"Shawn\n7,\"Wyman\",Bill\n8,Woods,Ron\n9,J\"o\"ne\"s,Brian\n"
    check_columns(
        read_csv_text(text; quote_char = nothing), (
            linenum = collect(1:9),
            last_name = ["Jagger", "O\"Brian", "Richards", "L\"Etoile", "Watts", "Smith", "\"Wyman\"", "Woods", "J\"o\"ne\"s"],
            first_name = ["Mick", "\"Mary\"", "Keith", "Bennet", "Charlie", "D\"Shawn", "Bill", "Ron", "Brian"],
        )
    )
    x = ["", "0*0", "xyz"]
    written = csv_text(DataFrame((; x)); quote_char = '*')
    @test written == "x\n**\n*0**0*\nxyz\n"
    check_columns(read_csv_text(written; quote_char = '*'), (; x))
    # py-polars: io/test_csv.py::test_csv_empty_quotes_char_1622
    check_columns(
        read_csv_text("a,b,c,d\nA1,B1,C1,1\nA2,B2,C2,2\n"; quote_char = nothing),
        (a = ["A1", "A2"], b = ["B1", "B2"], c = ["C1", "C2"], d = [1, 2])
    )
    # py-polars: io/test_csv.py::test_quoting_round_trip, ::test_csv_string_escaping, ::test_csv_write_escape_newlines
    for a in (
            ["tab,separated,field", "newline\nseparated\nfield", "quote\"separated\"field"],
            ["Free trip to A,B", "Special rate \"1.79\""],
            ["n\nn"],
        )
        check_columns(read_csv_text(csv_text(DataFrame((; a)))), (; a))
    end
    # py-polars: io/test_csv.py::test_csv_invalid_escape_utf8_14960
    @test_throws PolarsError read_csv_text("col1\n\"\"•")
    # py-polars: io/test_csv.py::test_csv_invalid_escape
    @test_throws PolarsError read_csv_text("col1,col2\n\"a,b")
    # py-polars: io/test_csv.py::test_invalid_csv_raise
    @test_throws PolarsError read_csv_text(
        "\"WellCompletionCWI\",\"FacilityID\",\"ProductionMonth\",\"ReportedHoursProdInj\",\"ProdAccountingProductType\"," *
            "\"ReportedVolume\",\"VolumetricActivityType\"\n" *
            "\"SK0000608V001\",\"SK BT B1H3780\",\"202001\",\"\",\"GAS\",\"1.700\",\"PROD\"\n" *
            "\"SK0127960V000\",\"SK BT 0018977\",\"202001\",\"\",\"GAS\",\"45.500\",\"PROD\"\n" *
            "\"SK0127960V000\",\"SK BT 0018977\",\""
    )
    # py-polars: io/test_csv.py::test_csv_malformed_quote_in_unenclosed_field_22395
    malformed = "a,b,x\"y\na,x\"y,c\nx\"y,b,c\n"
    for text in (malformed, malformed * "k,l,m\n"^10)
        path = csv_file(text)
        @test_throws PolarsError read_csv(path; has_header = false)
        @test_throws PolarsError collect(scan_csv(path; has_header = false))
    end
    check_columns(
        read_csv_text(malformed; has_header = false, ignore_errors = true),
        (column_1 = ["a", "a", "x\"y"], column_2 = ["b", "x\"y", "b"], column_3 = ["x\"y", "c", "c"])
    )
    # py-polars: io/test_csv.py::test_invalid_utf8_in_schema
    lf = scan_csv(csv_file(UInt8[0xef, 0xff, 0xbd, 0x41, 0x2c, 0x42, 0x0a, 0x33, 0x2c, 0xe0, 0x80, 0x80, 0x0a, 0x2d, 0x36, 0x2c, 0x78, 0x33]))
    schema = Polars.collect_schema(lf)
    @test schema.names == (Symbol("\ufffd\ufffd\ufffdA"), :B)
    @test schema.types == (Union{Missing, Int64}, Union{Missing, String})
    @test_throws PolarsError collect(lf)
end

@testset "read_csv: ragged lines" begin
    # py-polars: io/test_csv.py::test_csv_ragged_lines
    for text in ("A\nB,ragged\nC", "A\nB\nC,ragged")
        check_columns(read_csv_text(text; truncate_ragged_lines = true), (A = ["B", "C"],))
        @test_throws PolarsError read_csv_text(text)
    end
    # py-polars: io/test_csv.py::test_csv_ragged_lines_20062
    text = "A,B,C,D,E,F,G,H,I,J,K,L,M,N,O,P,Q,R,S,T,U,V\n,\"B\",,,,,,,,,A,,,,,,,,\n" *
        "a,a,a,a,a,a,a,a,a,a,a,a,a,a,a,a,a,a,a,0.0,1.0,2.0,3.0\n"
    df = read_csv_text(text; truncate_ragged_lines = true)
    @test names(df) == string.('A':'V')
    for name in string.('A':'S')
        first_value = name == "B" ? "B" : name == "K" ? "A" : missing
        @test isequal(collect(df[name]), [first_value, "a"])
    end
    for (name, value) in (("T", 0.0), ("U", 1.0), ("V", 2.0))
        @test isequal(collect(df[name]), [missing, value])
    end
    # py-polars: io/test_csv.py::test_csv_no_header_ragged_lines_1505
    df = read_csv_text("a,b,c\na,b,c,d,e,f\ng,h,i,j,k"; has_header = false)
    M = missing
    for (i, want) in enumerate((["a", "a", "g"], ["b", "b", "h"], ["c", "c", "i"], [M, "d", "j"], [M, "e", "k"], [M, "f", M]))
        @test isequal(collect(df["column_$i"]), want)
    end
    @test size(df) == (3, 6)
    # py-polars: io/test_csv.py::test_stop_split_fields_simd_23651
    header = "C,NEMP.WORLD,DAILY,AEMO,PUBLIC,2025/05/29,04:05:04,0000000465336084,,0000000465336084\n" *
        "I,DISPATCH,CASESOLUTION,1,SETTLEMENTDATE,RUNNO,INTERVENTION,CASESUBTYPE,SOLUTIONSTATUS,SPDVERSION," *
        "NONPHYSICALLOSSES,TOTALOBJECTIVE,TOTALAREAGENVIOLATION,TOTALINTERCONNECTORVIOLATION,TOTALGENERICVIOLATION," *
        "TOTALRAMPRATEVIOLATION,TOTALUNITMWCAPACITYVIOLATION,TOTAL5MINVIOLATION,TOTALREGVIOLATION,TOTAL6SECVIOLATION," *
        "TOTAL60SECVIOLATION,TOTALASPROFILEVIOLATION,TOTALFASTSTARTVIOLATION,TOTALENERGYOFFERVIOLATION,LASTCHANGED\n"
    line = "D,DISPATCH,CASESOLUTION,1,\"2025/05/28 04:05:00\",1,0,,0,,0,-60421745.3380,0,0,0,0,0,,,,,0,0,0,\"2025/05/28 04:00:04\"\n"
    df = read_csv_text(
        header * line^4 * "D,DISPATCH,CASESOLUTION,1,"; truncate_ragged_lines = true, has_header = false,
        infer_schema_length = nothing
    )
    @test size(df) == (7, 25)
    @test isequal(collect(df["column_5"])[2:7], ["SETTLEMENTDATE"; fill("2025/05/28 04:05:00", 4); missing])
end

@testset "read_csv: skipped rows of compressed and plain files" begin
    big = DataFrame((; idx = 0:999, dt = fill(Date(2025, 12, 31), 1000), txt = fill("hello world", 1000)))
    # py-polars: io/test_csv.py::test_partial_read_compressed_file
    for compression in (:uncompressed, :gzip)
        path = tempname()
        sink_csv(big, path; compression)
        df = read_csv(path; skip_rows = 40, has_header = false, skip_rows_after_header = 20, n_rows = 30)
        @test size(df) == (30, 3)
        @test collect(df["column_1"]) == 59:88
    end
    # py-polars: io/test_csv.py::test_partial_decompression
    data = DataFrame((; a = 1:27, b = "v" .* string.(1:27)))
    for compression in (:gzip, :zstd)
        path = tempname()
        sink_csv(data, path; compression)
        for n_rows in (1, 5, 26)
            df = read_csv(path; n_rows)
            @test collect(df["a"]) == 1:n_rows
            @test collect(df["b"]) == "v" .* string.(1:n_rows)
        end
    end
    # py-polars: io/test_csv.py::test_compressed_csv
    want = (a = [1, 2, 3], b = ["a", "b", "c"], c = [1.0, 2.0, 3.0])
    for compression in (:gzip, :zstd)
        path = tempname()
        sink_csv(DataFrame(want), path; compression)
        check_columns(read_csv(path), want)
        check_columns(read_csv(path; truncate_ragged_lines = true), want)
        check_columns(read_csv(path; schema_overrides = Dict("a" => Int64, "b" => String, "c" => Float64)), want)
        check_columns(collect(scan_csv(path)), want)
        check_columns(collect(select(scan_csv(path), "a", "b")), want[(:a, :b)])
    end
    # zlib streams of the same text, one for each header that the levels 0 to 9 give
    for hex in (
            "7801011e00e1ff612c622c630a312c612c312e300a322c622c322e300a332c632c332e300a6634061b",
            "785e4bd449d249e632d449d431d433e03202f28c80b4b14eb28e319006006634061b",
            "789c4bd449d249e632d449d431d433e03202f28c80b4b14eb28e319006006634061b",
            "78da4bd449d249e632d449d431d433e03202f28c80b4b14eb28e319006006634061b",
        )
        check_columns(read_csv(csv_file(hex2bytes(hex))), want)
    end
    check_columns(read_csv_text("a,b\n1,2\n"), (a = [1], b = [2]))
end

@testset "read_csv: globs and files without a trailing newline" begin
    # py-polars: io/test_csv.py::test_glob_csv
    dir = mktempdir()
    write_csv(joinpath(dir, "small.csv"), DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"])))
    for df in (read_csv(joinpath(dir, "small*.csv")), collect(scan_csv(joinpath(dir, "small*.csv"))))
        check_columns(df, (a = [1, 2, 3], b = ["x", "y", "z"]))
    end
    # py-polars: io/test_csv.py::test_read_filelike_object_12266
    for (text, columns) in (
            ("a,b\n1,2\n1,2\n", (a = [1, 1], b = [2, 2])),
            ("a,b\n1,2\n1,2", (a = [1, 1], b = [2, 2])),
            ("a\n1\n1\n", (a = [1, 1],)),
            ("a\n1\n1", (a = [1, 1],)),
        )
        check_columns(read_csv_text(text), columns)
    end
end

@testset "write_csv: round trips, headers and separators" begin
    # py-polars: io/test_csv.py::test_to_from_buffer, ::test_to_from_file
    columns = (
        bools = [false, true, false], bools_nulls = [missing, true, false], int = [1, 2, 3],
        int_nulls = [1, missing, 3], floats = [1.0, 2.0, 3.0], floats_nulls = [1.0, missing, 3.0],
        strings = ["foo", "bar", "ham"], strings_nulls = ["foo", missing, "ham"],
        date = Date(1970, 1, 1) .+ Day.([1324, 123, 1234]),
        datetime = [DateTime(1970, 1, 1, 0, 0, 13, 241), DateTime(1970, 1, 1, 0, 0, 12, 341), DateTime(1970, 1, 1, 0, 0, 12, 341)],
        time = Time.(Nanosecond.([13241324, 12341256, 12341234])),
        cat = ["foo", "bar", "ham"],
    )
    df = with_columns(DataFrame(columns), cast_categorical(col("cat")))
    path = tempname()
    write_csv(path, df)
    for text in (csv_text(df), read(path, String))
        back = with_columns(read_csv_text(text; try_parse_dates = true), cast_categorical(col("cat")))
        check_columns(back, columns)
        @test Polars.schema(back).types == Polars.schema(df).types
    end
    # py-polars: io/test_csv.py::test_write_csv_separator
    df = DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))
    written = csv_text(df; separator = '\t')
    @test written == "a\tb\n1\t1\n2\t2\n3\t3\n"
    check_columns(read_csv_text(written; separator = '\t'), (a = [1, 2, 3], b = [1, 2, 3]))
    # py-polars: io/test_csv.py::test_write_csv_line_terminator
    written = csv_text(df; line_terminator = "\r\n")
    @test written == "a,b\r\n1,1\r\n2,2\r\n3,3\r\n"
    check_columns(read_csv_text(written), (a = [1, 2, 3], b = [1, 2, 3]))
    # py-polars: io/test_csv.py::test_write_csv_bom
    @test csv_text(df; include_bom = true) == "\ufeffa,b\n1,1\n2,2\n3,3\n"
    # py-polars: io/test_csv.py::test_write_csv_passing_params_18825
    df = DataFrame((; c1 = [1, 2], c2 = [3, 4]))
    @test csv_text(df; separator = '\t', include_header = false) == "1\t3\n2\t4\n"
    # py-polars: io/test_csv.py::test_csv_write_escape_headers
    df = DataFrame(NamedTuple{Tuple(Symbol.(["col,1", "col\"2", "col:3"]))}((["data,1"], ["data\"2"], ["data:3"])))
    @test csv_text(df) == "\"col,1\",\"col\"\"2\",col:3\n\"data,1\",\"data\"\"2\",data:3\n"
    columns = NamedTuple{(Symbol("c,o,l,u,m,n"),)}(([123],))
    check_columns(read_csv_text(csv_text(DataFrame(columns))), columns)
    # py-polars: io/test_csv.py::test_csv_escape_cf_15349
    @test csv_text(DataFrame((; test = ["normal", "with\rcr"]))) == "test\nnormal\n\"with\rcr\"\n"
    # py-polars: io/test_csv.py::test_write_csv_appending_17543
    path = tempname()
    open(path, "w") do io
        write(io, "# test\n")
        write_csv(io, DataFrame((; col = ["value"])))
    end
    @test read(path, String) == "# test\ncol\nvalue\n"
    check_columns(read_csv(path; comment_prefix = "#"), (col = ["value"],))
end

"""An `IO` that only knows how to `write`."""
struct ChunkIO <: IO
    chunks::Vector{Vector{UInt8}}
end
Base.unsafe_write(io::ChunkIO, p::Ptr{UInt8}, n::UInt) = (push!(io.chunks, copy(unsafe_wrap(Array, p, n))); Int(n))

@testset "write_csv: to other kinds of IO" begin
    # py-polars: io/test_csv.py::test_custom_writable_object
    io = ChunkIO(Vector{UInt8}[])
    write_csv(io, DataFrame((; a = [10, 20, 30], b = ["x", "y", "z"])))
    @test String(reduce(vcat, io.chunks)) == "a,b\n10,x\n20,y\n30,z\n"
    # py-polars: io/test_csv.py::test_write_csv_stdout_stderr
    df = DataFrame(
        (; numbers = [1, 2, 3], strings = ["test", "csv", "stdout"], dates = Date(2023, 1, 1):Day(1):Date(2023, 1, 3))
    )
    want = "numbers,strings,dates\n1,test,2023-01-01\n2,csv,2023-01-02\n3,stdout,2023-01-03\n"
    for (redirect, stream) in ((redirect_stdout, () -> stdout), (redirect_stderr, () -> stderr))
        path = tempname()
        open(path, "w") do io
            redirect(() -> write_csv(stream(), df), io)
        end
        @test read(path, String) == want
    end
end

@testset "write_csv: temporal formats" begin
    # py-polars: io/test_csv.py::test_datetime_format, ::test_datetime_format_tz_aware
    naive = DataFrame((; dt = [DateTime(2022, 1, 2)]))
    aware = select(naive, Dt.replace_time_zone(col("dt"), "UTC"))
    for (format, want) in (
            (nothing, "2022-01-02T00:00:00.000000"), ("%F %T%.3f", "2022-01-02 00:00:00.000"), ("%Y", "2022"),
            ("%m", "01"), ("%m\$%d", "01\$02"), ("%R", "00:00"),
        )
        @test csv_text(naive; datetime_format = format) == "dt\n$want\n"
        aware_format = format === nothing ? nothing : format * "%z"
        @test csv_text(aware; datetime_format = aware_format) == "dt\n$(want)+0000\n"
    end
    # py-polars: io/test_csv.py::test_datetime_format_inferred_precision
    dt = DateTime(2022, 9, 4, 10, 30, 45, 123)
    df = DataFrame((; x = [dt], y = [dt]))
    digits = Dict(:ns => ".123000000", :us => ".123000", :ms => ".123")
    for (a, b) in ((:ns, :ns), (:ns, :us), (:ns, :ms), (:us, :us), (:us, :ms), (:ms, :us), (:ms, :ms))
        cast_df = select(df, cast_datetime(col("x"); time_unit = a), cast_datetime(col("y"); time_unit = b))
        @test csv_text(cast_df) == "x,y\n2022-09-04T10:30:45$(digits[a]),2022-09-04T10:30:45$(digits[b])\n"
    end
    # py-polars: io/test_csv.py::test_inferred_datetime_format_mixed
    ts = [DateTime(2000, 1, 1), DateTime(2000, 1, 2)]
    df = select(DataFrame((; naive = ts, aware = ts)), col("naive"), Dt.replace_time_zone(col("aware"), "UTC"))
    @test csv_text(df) ==
        "naive,aware\n2000-01-01T00:00:00.000000,2000-01-01T00:00:00.000000+0000\n" *
        "2000-01-02T00:00:00.000000,2000-01-02T00:00:00.000000+0000\n"
    # py-polars: io/test_csv.py::test_csv_write_tz_aware
    df = select(
        DataFrame((; times = [DateTime(2021, 1, 1)])),
        Dt.convert_time_zone(Dt.replace_time_zone(col("times"), "UTC"), "Europe/Zurich")
    )
    @test csv_text(df) == "times\n2021-01-01T01:00:00.000000+0100\n"
    # py-polars: io/test_csv.py::test_date_format
    df = DataFrame((; dt = [Date(2022, 1, 2)]))
    for (format, want) in ((nothing, "2022-01-02"), ("%Y", "2022"), ("%m", "01"), ("%m\$%d", "01\$02"))
        @test csv_text(df; date_format = format) == "dt\n$want\n"
    end
    # py-polars: io/test_csv.py::test_time_format
    df = DataFrame((; dt = [Time(16, 15, 30)]))
    for (format, want) in ((nothing, "16:15:30.000000000"), ("%R", "16:15"))
        @test csv_text(df; time_format = format) == "dt\n$want\n"
    end
end

@testset "write_csv: floats and quote styles" begin
    # py-polars: io/test_csv.py::test_float_precision
    for T in (Float32, Float64)
        df = DataFrame((; col = T[1.0, 2.2, 3.33]))
        for (precision, want) in (
                (nothing, "1.0\n2.2\n3.33"), (0, "1\n2\n3"), (1, "1.0\n2.2\n3.3"), (2, "1.00\n2.20\n3.33"),
                (3, "1.000\n2.200\n3.330"),
            )
            @test csv_text(df; float_precision = precision) == "col\n$want\n"
        end
    end
    # py-polars: io/test_csv.py::test_float_scientific
    x = [3.141592653589793 * m for m in (1.0e-8, 1.0e-3, 1.0e3, 1.0e17)]
    df = with_columns(DataFrame((; colf64 = x)), alias(cast(col("colf64"), Float32), "colf32"))
    header = "colf64,colf32\n"
    @test csv_text(df; float_precision = 0) == header * "0,0\n0,0\n3142,3142\n314159265358979328,314159265516355584\n"
    @test csv_text(df; float_precision = 1) ==
        header * "0.0,0.0\n0.0,0.0\n3141.6,3141.6\n314159265358979328.0,314159265516355584.0\n"
    @test csv_text(df; float_precision = 3) ==
        header * "0.000,0.000\n0.003,0.003\n3141.593,3141.593\n314159265358979328.000,314159265516355584.000\n"
    # py-polars: io/test_csv.py::test_csv_quote_styles
    dtm = DateTime(2077, 7, 5, 3, 1)
    d, t = Date(dtm), Time(dtm)
    df = DataFrame(
        (;
            float = [1.0, 2.0, missing], string = ["a", "a,bc", "\"hello"], int = [1, 2, 3], bool = [true, false, missing],
            date = [d, missing, d], datetime = [missing, dtm, dtm], time = [t, t, missing], decimal = [1.0, 2.0, missing],
        )
    )
    df = with_columns(df, cast_decimal(col("decimal"), 38, 1))
    formats = (datetime_format = "%Y-%m-%dT%H:%M:%S", time_format = "%H:%M:%S")
    @test csv_text(df; quote_style = :always, formats...) ==
        "\"float\",\"string\",\"int\",\"bool\",\"date\",\"datetime\",\"time\",\"decimal\"\n" *
        "\"1.0\",\"a\",\"1\",\"true\",\"2077-07-05\",\"\",\"03:01:00\",\"1.0\"\n" *
        "\"2.0\",\"a,bc\",\"2\",\"false\",\"\",\"2077-07-05T03:01:00\",\"03:01:00\",\"2.0\"\n" *
        "\"\",\"\"\"hello\",\"3\",\"\",\"2077-07-05\",\"2077-07-05T03:01:00\",\"\",\"\"\n"
    @test csv_text(df; quote_style = :necessary, formats...) ==
        "float,string,int,bool,date,datetime,time,decimal\n1.0,a,1,true,2077-07-05,,03:01:00,1.0\n" *
        "2.0,\"a,bc\",2,false,,2077-07-05T03:01:00,03:01:00,2.0\n,\"\"\"hello\",3,,2077-07-05,2077-07-05T03:01:00,,\n"
    @test csv_text(df; quote_style = :never, formats...) ==
        "float,string,int,bool,date,datetime,time,decimal\n1.0,a,1,true,2077-07-05,,03:01:00,1.0\n" *
        "2.0,a,bc,2,false,,2077-07-05T03:01:00,03:01:00,2.0\n,\"hello,3,,2077-07-05,2077-07-05T03:01:00,,\n"
    @test csv_text(df; quote_style = :non_numeric, quote_char = '8', formats...) ==
        "8float8,8string8,8int8,8bool8,8date8,8datetime8,8time8,8decimal8\n" *
        "1.0,8a8,1,8true8,82077-07-058,,803:01:008,1.0\n2.0,8a,bc8,2,8false8,,82077-07-05T03:01:008,803:01:008,2.0\n" *
        ",8\"hello8,3,,82077-07-058,82077-07-05T03:01:008,,\n"
end

@testset "write_csv: decimal_comma" begin
    # py-polars: io/test_csv.py::test_write_csv_float_type_decimal_comma
    cases = (
        (',', :necessary, nothing, false, "123.75,60.0,9\n"),
        (',', :necessary, nothing, true, "\"123,75\",\"60,0\",9\n"),
        (';', :necessary, nothing, true, "123,75;60,0;9\n"),
        (',', :necessary, 0, true, "124,60,9\n"),
        (',', :necessary, 3, true, "\"123,750\",\"60,000\",9\n"),
        (';', :necessary, 0, true, "124;60;9\n"),
        (';', :necessary, 3, true, "123,750;60,000;9\n"),
        (',', :always, nothing, true, "\"123,75\",\"60,0\",\"9\"\n"),
        (',', :non_numeric, nothing, true, "\"123,75\",\"60,0\",9\n"),
        (',', :never, nothing, true, "123,75,60,0,9\n"),
        (';', :always, nothing, true, "\"123,75\";\"60,0\";\"9\"\n"),
        (';', :non_numeric, nothing, true, "123,75;60,0;9\n"),
        (';', :never, nothing, true, "123,75;60,0;9\n"),
    )
    for T in (Float64, Float32), (separator, quote_style, float_precision, decimal_comma, want) in cases
        df = DataFrame((; a = T[123.75], b = T[60], c = [9]))
        options = (; separator, quote_style, float_precision, decimal_comma)
        @test csv_text(df; include_header = false, options...) == want
        path = tempname()
        sink_csv(df, path; include_header = false, options...)
        @test read(path, String) == want
    end
    # py-polars: io/test_csv.py::test_write_csv_decimal_type_decimal_comma
    df = select(
        DataFrame((; a = [123.75], b = [60.0], c = [9.0])),
        cast_decimal(col("a"), 38, 2), cast_decimal(col("b"), 38, 1), cast_decimal(col("c"), 38, 0)
    )
    for (separator, quote_style, decimal_comma, want) in (
            (',', :necessary, false, "123.75,60.0,9\n"),
            (',', :necessary, true, "\"123,75\",\"60,0\",9\n"),
            (';', :necessary, false, "123.75;60.0;9\n"),
            (';', :necessary, true, "123,75;60,0;9\n"),
            (',', :always, true, "\"123,75\",\"60,0\",\"9\"\n"),
            (',', :non_numeric, true, "\"123,75\",\"60,0\",9\n"),
            (',', :never, true, "123,75,60,0,9\n"),
            (';', :always, true, "\"123,75\";\"60,0\";\"9\"\n"),
        )
        @test csv_text(df; include_header = false, separator, quote_style, decimal_comma) == want
    end
    # py-polars: io/test_csv.py::test_write_csv_large_number_autoformat_decimal_comma
    df = DataFrame((; a = [12345678901234567890.12345789], b = [1.0e24]))
    @test csv_text(df; decimal_comma = true, include_header = false) == "\"1,2345678901234567e+19\",\"1e+24\"\n"
end

@testset "CSV categoricals and columns of one value" begin
    Cat = CategoricalValue{String, UInt32}
    categorical_columns(df) = names(select(df, Selectors.categorical()))
    # py-polars: io/test_csv.py::test_csv_categorical_lifetime
    text = "\na,b\n\"needs_escape\",b\n\"\" \"\"needs\" escape\" foo\"\",b\n\"\" \"\"needs\" escape\" foo\"\",\n"
    df = read_csv_text(text; schema_overrides = Dict("a" => Cat, "b" => Union{Missing, Cat}))
    @test categorical_columns(df) == ["a", "b"]
    check_columns(df, (a = ["needs_escape", " \"needs escape foo", " \"needs escape foo"], b = ["b", "b", missing]))
    @test isequal(collect(select(df, alias(col("a") == col("b"), "eq"))["eq"]), [false, false, missing])
    # py-polars: io/test_csv.py::test_csv_categorical_categorical_merge
    text = csv_text(DataFrame((; x = [fill("A", 50); fill("B", 50)])))
    df = read_csv_text(text; schema_overrides = Dict("x" => Cat))
    @test collect(unique(df; maintain_order = true)["x"]) == ["A", "B"]
    # py-polars: io/test_csv.py::test_csv_single_categorical_null
    df = read_csv_text(csv_text(DataFrame((; x = ["A"], y = [missing], z = ["A"]))); schema_overrides = Dict("y" => Cat))
    @test categorical_columns(df) == ["y"]
    check_columns(df, (x = ["A"], y = Union{Missing, String}[missing], z = ["A"]))
    # py-polars: io/test_csv.py::test_csv_scan_categorical
    path = csv_file("x\n" * "A\n"^5000)
    df = collect(scan_csv(path; schema_overrides = Dict("x" => Cat)))
    @test categorical_columns(df) == ["x"]
    @test collect(df["x"]) == fill("A", 5000)
    # py-polars: io/test_csv.py::test_write_csv_categorical_23939
    n = 4 * 1024 + 1
    plain = DataFrame((; b = fill("a", n)))
    @test csv_text(select(plain, cast_categorical(col("b")))) == "b\n" * "a\n"^n
    # py-polars: io/test_csv.py::test_csv_write_scalar_empty_chunk_20273
    df = crossjoin(DataFrame((; a = [10, 11, 12, 12], b = [20, 21, 22, 23])), DataFrame((; c = [99])))
    for (value, want) in ((10, "10,20,99\n"), (11, "11,21,99\n"), (12, "12,22,99\n12,23,99\n"))
        @test csv_text(filter(df, col("a") == value)) == "a,b,c\n" * want
    end
end
