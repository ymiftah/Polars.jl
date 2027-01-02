# read_csv / write_csv. Scanning options that only make sense lazily are in scan_csv.jl.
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

@testset "read_csv: a column read as DateTime" begin
    # py-polars: io/test_csv.py::test_csv_overwrite_datetime_dtype
    data = "a\n2020-1-1T00:00:00.123456789\n2020-1-2T00:00:00.987654321\n2020-1-3T00:00:00.132547698\n"
    df = read_csv_text(data; try_parse_dates = false, schema_overrides = Dict("a" => DateTime))
    @test collect(df[:a]) == [DateTime(2020, 1, d, 0, 0, 0, ms) for (d, ms) in ((1, 123), (2, 987), (3, 132))]
    @test collect(select(df, Dt.timestamp(col("a"); time_unit = :us))[:a]) .% 1_000_000 == [123456, 987654, 132547]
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
end

@testset "read_csv: types and inference" begin
    # py-polars: io/test_csv.py::test_read_csv_i64_overflow_infers_i128_27654
    df = read_csv_text("value,name\n12345678901234567890,abc\n99999999999999999999,abc")
    check_columns(df, (value = Int128[12345678901234567890, 99999999999999999999], name = ["abc", "abc"]))
    # py-polars: io/test_csv.py::test_error_message
    @test_throws PolarsError read_csv_text("target,wind,energy,miso\n1,2,3,4\n1,2,1e5,1\n"; infer_schema_length = 1)
end

@testset "read_csv: null values and empty fields" begin
    # py-polars: io/test_csv.py::test_csv_null_values
    text = "a,b,c\nna,b,c\na,na,c\n"
    df = read_csv_text(text; null_value = "na")
    check_columns(df, (a = [missing, "a"], b = ["b", missing], c = ["c", "c"]))
    @test csv_text(df; null_value = "na") == text
    # py-polars: io/test_csv.py::test_csv_missing_is_empty_string
    text = "\na,b,c,d,e,f,g\nna,,,,na,,\na,na,c,,,,g\n,,,\n,,,na,,,\n"
    M = missing
    for (empty_string_is_null, rows) in (
            (true, [(M, M, M, M, M, M, M), ("a", M, "c", M, M, M, "g"), (M, M, M, M, M, M, M), (M, M, M, M, M, M, M)]),
            (false, [(M, "", "", "", M, "", ""), ("a", M, "c", "", "", "", "g"), ("", "", "", "", "", "", ""), ("", "", "", M, "", "", "")]),
        )
        df = read_csv_text(text; null_value = "na", empty_string_is_null)
        @test names(df) == ["a", "b", "c", "d", "e", "f", "g"]
        for (i, name) in enumerate(names(df))
            @test isequal(collect(df[name]), [row[i] for row in rows])
        end
    end
    # py-polars: io/test_csv.py::test_empty_string_missing_round_trip
    df = DataFrame((; varA = ["A", "", missing], varB = ["B", "", missing]))
    for null_value in (nothing, "NA")
        back = read_csv_text(csv_text(df; null_value); null_value)
        check_columns(back, (varA = ["A", "", missing], varB = ["B", "", missing]))
    end
end

@testset "read_csv: a comment prefix of two characters" begin
    # py-polars: io/test_csv.py::test_csv_multi_char_comment
    check_columns(
        read_csv_text("#a,b\n##c,d\n"; has_header = false, comment_prefix = "##"), (column_0 = ["#a"], column_1 = ["b"])
    )
end

@testset "read_csv: quoting and escapes" begin
    # py-polars: io/test_csv.py::test_csv_quote_char
    x = ["", "0*0", "xyz"]
    written = csv_text(DataFrame((; x)); quote_char = '*')
    @test written == "x\n**\n*0**0*\nxyz\n"
    check_columns(read_csv_text(written; quote_char = '*'), (; x))
    # py-polars: io/test_csv.py::test_csv_invalid_escape_utf8_14960
    @test_throws PolarsError read_csv_text("col1\n\"\"•")
    # py-polars: io/test_csv.py::test_csv_invalid_escape
    @test_throws PolarsError read_csv_text("col1,col2\n\"a,b")
    # py-polars: io/test_csv.py::test_invalid_utf8_in_schema
    lf = scan_csv(csv_file(UInt8[0xef, 0xff, 0xbd, 0x41, 0x2c, 0x42, 0x0a, 0x33, 0x2c, 0xe0, 0x80, 0x80, 0x0a, 0x2d, 0x36, 0x2c, 0x78, 0x33]))
    schema = Polars.collect_schema(lf)
    @test schema.names == (Symbol("\ufffd\ufffd\ufffdA"), :B)
    @test schema.types == (Union{Missing, Int64}, Union{Missing, String})
    @test_throws PolarsError collect(lf)
end

@testset "read_csv: a zlib stream" begin
    hex = "789c4bd449d249e632d449d431d433e03202f28c80b4b14eb28e319006006634061b"
    check_columns(read_csv(csv_file(hex2bytes(hex))), (a = [1, 2, 3], b = ["a", "b", "c"], c = [1.0, 2.0, 3.0]))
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
    path = tempname()
    open(path, "w") do io
        redirect_stdout(() -> write_csv(stdout, df), io)
    end
    @test read(path, String) == want
end

@testset "write_csv: temporal formats" begin
    # py-polars: io/test_csv.py::test_datetime_format, ::test_datetime_format_tz_aware
    naive = DataFrame((; dt = [DateTime(2022, 1, 2)]))
    aware = select(naive, Dt.replace_time_zone(col("dt"), "UTC"))
    for (format, want) in ((nothing, "2022-01-02T00:00:00.000000"), ("%F %T%.3f", "2022-01-02 00:00:00.000"))
        @test csv_text(naive; datetime_format = format) == "dt\n$want\n"
        aware_format = format === nothing ? nothing : format * "%z"
        @test csv_text(aware; datetime_format = aware_format) == "dt\n$(want)+0000\n"
    end
    # py-polars: io/test_csv.py::test_date_format
    df = DataFrame((; dt = [Date(2022, 1, 2)]))
    for (format, want) in ((nothing, "2022-01-02"), ("%m\$%d", "01\$02"))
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
    df = DataFrame((; col = [1.0, 2.2, 3.33]))
    for (precision, want) in ((nothing, "1.0\n2.2\n3.33"), (0, "1\n2\n3"), (2, "1.00\n2.20\n3.33"))
        @test csv_text(df; float_precision = precision) == "col\n$want\n"
    end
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
    df = DataFrame((; a = [123.75], b = [60.0], c = [9]))
    for (decimal_comma, want) in ((false, "123.75,60.0,9\n"), (true, "\"123,75\",\"60,0\",9\n"))
        @test csv_text(df; include_header = false, decimal_comma) == want
        path = tempname()
        sink_csv(df, path; include_header = false, decimal_comma)
        @test read(path, String) == want
    end
end

@testset "read_csv: categoricals" begin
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
    # `Missing` alone isn't a categorical. polars has no column of nulls for a CSV file.
    @test_throws PolarsError read_csv_text("x,y\n,1\n"; schema_overrides = Dict("x" => Missing))
end

@testset "read_csv: null_values" begin
    # py-polars: io/test_csv.py::test_csv_null_values
    text = "a,b,c\nna,b,c\na,na,c\n"
    df = read_csv_text(text; null_values = "na")
    check_columns(df, (a = [missing, "a"], b = ["b", missing], c = ["c", "c"]))
    @test isequal(df, read_csv_text(text; null_value = "na"))
    check_columns(
        read_csv_text("a,b,c\nna,b,c\na,n/a,c\n"; null_values = ["na", "n/a"]),
        (a = [missing, "a"], b = ["b", missing], c = ["c", "c"])
    )
    df = read_csv_text("a,b,c\nna,b,c\na,\\N,c\n,b,\n"; null_values = Dict("a" => "na", "b" => "\\N"))
    check_columns(df, (a = [missing, "a", missing], b = ["b", missing, "b"], c = ["c", "c", missing]))
    # only for its own column
    df = read_csv_text("a,b\nna,na\n"; null_values = Dict(:a => "na"))
    check_columns(df, (a = Union{Missing, String}[missing], b = ["na"]))
    # py-polars: io/test_csv.py::test_csv_multiple_null_values
    df = read_csv_text("a,b\n1,2022-01-01\n2,__NA__\n,\n4,NA\n"; null_values = ["__NA__", "NA"])
    check_columns(df, (a = [1, 2, missing, 4], b = ["2022-01-01", missing, missing, missing]))
    # py-polars: io/test_csv.py::test_escaped_null_values
    df = read_csv_text(
        "\"a\",\"b\",\"c\"\n\"a\",\"n/a\",\"NA\"\n\"None\",\"2\",\"3.0\"\n";
        null_values = Dict("a" => "None", "b" => "n/a", "c" => "NA"),
        schema_overrides = Dict("a" => String, "b" => Int, "c" => Float64)
    )
    check_columns(df, (a = ["a", missing], b = [missing, 2], c = [missing, 3.0]))
    @test isequal(read_csv_text("a\nx\n"; null_values = String[]), read_csv_text("a\nx\n"))
    for null_values in (("na", "x"), Any["na", SubString("x")])
        @test isequal(collect(read_csv_text("a\nna\nx\ny\n"; null_values)["a"]), [missing, missing, "y"])
    end
    @test_throws ArgumentError read_csv_text("a\n1\n"; null_value = "x", null_values = "y")
    for null_values in (1, [1], ("a", 1), Dict("a" => ["x", "y"]), Dict("a" => 1))
        @test_throws ArgumentError read_csv_text("a\n1\n"; null_values)
    end
end

@testset "read_csv: schema" begin
    # py-polars: io/test_csv.py::test_provide_schema
    df = read_csv_text("A\nB,ragged\nC"; has_header = false, schema = ["A" => String, "B" => String, "C" => String], missing_columns = :insert)
    check_columns(df, (A = ["A", "B", "C"], B = [missing, "ragged", missing], C = Union{Missing, String}[missing, missing, missing]))
    # py-polars: io/test_csv.py::test_provided_schema_mismatch_raise, ::test_provided_schema_mismatch_truncate
    @test_throws PolarsError read_csv_text("A,B\n1,2"; schema = ["A" => Int])
    check_columns(read_csv_text("A,B\n1,2"; schema = ["A" => Int], extra_columns = :ignore), (A = [1],))
    three = ["a" => Int, "b" => Int, "c" => Int]
    for (text, has_header) in (("a,b\n1,2\n", true), ("1,2\n", false))
        @test_throws "missing_columns = :insert" read_csv_text(text; has_header, schema = three)
        check_columns(read_csv_text(text; has_header, schema = three, missing_columns = :insert), (a = [1], b = [2], c = Union{Missing, Int}[missing]))
    end
    # The columns are found by their names, if there is a header.
    swapped = ["b" => String, "a" => Int]
    check_columns(read_csv_text("a,b\n1,2\n"; schema = swapped), (b = ["2"], a = [1]))
    check_columns(read_csv_text("1,2\n"; schema = swapped, has_header = false), (b = ["1"], a = [2]))
    @test_throws "extra_columns = :ignore" read_csv_text("a,b\n1,2\n"; schema = ["b" => Int])
    check_columns(read_csv_text("a,b\n1,2\n"; schema = ["b" => Int], extra_columns = "ignore"), (b = [2],))
    # A `Dict` has no order, and its names would end up at other columns.
    @test_throws ArgumentError read_csv_text("a,b\n1,2\n"; schema = Dict("a" => String, "b" => String))
    check_columns(read_csv_text("a\n1\n"; schema = Dict("a" => String)), (a = ["1"],))
    # the types and names are taken as they are
    lf = scan_csv(csv_file("a,b\n1,2\n"); schema = [:x => Float64, :y => String], has_header = false, skip_rows = 1)
    @test collect(collect(lf)["x"]) == [1.0] && collect(collect(lf)["y"]) == ["2"]
    @test names(collect(lf)) == ["x", "y"]
    # py-polars: io/test_csv.py::test_infer_schema_false
    df = read_csv_text("a,b,c\n1,2,3\n1,2,3\n"; infer_schema = false)
    check_columns(df, (a = ["1", "1"], b = ["2", "2"], c = ["3", "3"]))
end

@testset "read_csv: decimal_comma, eol_char, skip_lines" begin
    # py-polars: io/test_csv.py::test_read_csv_float_type_decimal_comma
    df = read_csv_text("a;b\n12,239;1,233\n13,908;87,32"; decimal_comma = true, separator = ';')
    check_columns(df, (a = [12.239, 13.908], b = [1.233, 87.32]))
    # py-polars: io/test_csv.py::test_read_csv_decimal_type_decimal_comma_24414
    df = read_csv_text("a,b\n\"12,239\",\"1,233\"\n\"13,908\",\"87,32\""; decimal_comma = true)
    check_columns(df, (a = [12.239, 13.908], b = [1.233, 87.32]))
    # what `write_csv` writes
    df = DataFrame((; x = [1.5, -2.25, missing]))
    path = tempname()
    write_csv(path, df; decimal_comma = true, separator = ';')
    @test isequal(read_csv(path; decimal_comma = true, separator = ';'), df)
    # py-polars: io/test_csv.py::test_different_eol_char
    df = read_csv_text("a,1,10;b,2,20;c,3,30"; eol_char = ';', has_header = false)
    check_columns(df, (column_0 = ["a", "b", "c"], column_1 = [1, 2, 3], column_2 = [10, 20, 30]))
    # py-polars: io/test_csv.py::test_csv_skip_lines
    text = "Header line \"1\" -> quote count 2\nHeader line \"2\"\" -> quote count 3\n" *
        "Header line \"3\" -> quote count 2 => Total 7 quotes ERROR\n" *
        "column_01, column_02, column_03\n123.12, 21, 99.9\n65.84, 75, 64.7\n"
    df = read_csv_text(text; skip_lines = 3)
    @test names(df) == ["column_01", " column_02", " column_03"]
    @test collect(df["column_01"]) == [123.12, 65.84] && collect(df[" column_02"]) == [" 21", " 75"]
    # py-polars: io/test_csv.py::test_skip_lines_and_rows_raise, ::test_skip_more_lines_than_empty_25852
    @test_throws PolarsError read_csv_text("A,1,2,3"; skip_lines = 1, skip_rows = 2)
    @test_throws PolarsError read_csv_text("A,B\n1,x\n2,y\n3,z\n"; skip_lines = 5)
    # py-polars: io/test_csv.py::test_empty_csv, ::test_empty_csv_raise
    @test size(read_csv_text(""; raise_if_empty = false)) == (0, 0)
    @test_throws PolarsError read_csv_text("")
end

@testset "read_csv: encoding" begin
    # py-polars: io/test_csv.py::test_csv_encoding, ::test_read_csv_encoding
    latin1(text) = UInt8[UInt8(char) for char in text]
    utf16(text; order = htol) = collect(reinterpret(UInt8, order.(transcode(UInt16, text))))
    text = "nom;prix\nété;1\n"
    for encoding in ("latin1", "ISO-8859-1", :latin1, "cp1252", "windows-1252", "iso-8859-15")
        check_columns(read_csv(latin1(text); separator = ';', encoding), (; nom = ["été"], prix = [1]))
    end
    for (encoding, bytes) in (
            "utf-16" => utf16("\ufeff" * text), "utf-16" => utf16("\ufeff" * text; order = hton),
            "utf-16-le" => utf16(text), "UTF_16LE" => utf16("\ufeff" * text), "utf-16-be" => utf16(text; order = hton),
        )
        check_columns(read_csv(bytes; separator = ';', encoding), (; nom = ["été"], prix = [1]))
    end
    # a character that takes two units
    @test read_csv(utf16("a\nx😀\n"); encoding = "utf-16-le")["a"] == ["x😀"]

    @test read_csv(b"a\nx\n"; encoding = "ascii") == read_csv(b"\xef\xbb\xbfa\nx\n"; encoding = "utf-8-sig") == DataFrame((; a = ["x"]))
    @test_throws "byte 3 of the file" read_csv(b"a\n\xe9\n"; encoding = "ascii")
    for encoding in ("utf-16", "utf-16-le", "latin1")
        @test isempty(names(read_csv(UInt8[]; encoding, raise_if_empty = false)))
        @test_throws PolarsError read_csv(UInt8[]; encoding)
    end

    # What the bytes mean in each. The first one is Julia's own table.
    all_of(bytes, encoding) = only(read_csv([b"a\n"; bytes]; encoding)["a"])
    @test all_of(0xa1:0xff, "latin1") == String(Char.(0xa1:0xff))
    @test all_of(0xa1:0xff, "iso-8859-15") ==
        "¡¢£€¥Š§š©ª«¬\u00ad®¯°±²³Žµ¶·ž¹º»ŒœŸ¿ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÐÑÒÓÔÕÖ×ØÙÚÛÜÝÞßàáâãäåæçèéêëìíîïðñòóôõö÷øùúûüýþÿ"
    windows = setdiff(0x80:0x9f, [0x81, 0x8d, 0x8f, 0x90, 0x9d])
    @test all_of(windows, "windows-1252") == "€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ"

    # from a file, and with other options
    path = csv_file(latin1("é,b\nü,\n"))
    @test names(read_csv(path; encoding = "latin1", columns = ["é"])) == ["é"]
    @test read_csv(path; encoding = "latin1") == read_csv(IOBuffer(latin1("é,b\nü,\n")); encoding = "latin1")
    @test read_csv(path; encoding = "utf8-lossy") == read_csv(path; encoding = :utf8_lossy)
    @test_throws PolarsError read_csv(path; encoding = "utf-8")

    @test_throws "unknown encoding \"klingon\"" read_csv(path; encoding = "klingon")
    @test_throws "byte 3 of the file" read_csv(b"a\n\x81\n"; encoding = "cp1252")
    @test_throws "byte order mark" read_csv(utf16("a\n1\n"); encoding = "utf-16")
    @test_throws "isn't valid" read_csv(collect(reinterpret(UInt8, [htol(0x0061), htol(0xd800)])); encoding = "utf-16-le")
    @test_throws "byte 3 of the file" read_csv(b"a\n1"; encoding = "utf-16-le")
    @test_throws "compressed" read_csv(UInt8[0x1f, 0x8b, 1]; encoding = "latin1")
    @test_throws "no local file" read_csv(joinpath(dirname(path), "*.csv"); encoding = "latin1")
    @test_throws ArgumentError read_csv([path, path]; encoding = "latin1")
    @test_throws "use `read_csv`" scan_csv(path; encoding = "latin1")
end

@testset "read_csv: the columns are in the order of `columns`" begin
    data() = IOBuffer("a,b,c\n1,2,3\n")
    for columns in (["c", "a"], [:c, "a"], [2, 0], [-1, "a"])
        @test read_csv(data(); columns) == DataFrame((; c = [3], a = [1]))
    end
    @test names(read_csv(data(); columns = ["^[ac]\$"])) == ["a", "c"]
    @test names(read_csv(data(); columns = [col("c"), col("a") |> alias("x")])) == ["c", "x"]
    @test_throws PolarsError read_csv(data(); columns = ["c", "z"])
end

@testset "read_csv: more rows for the types than fit into memory" begin # polars 0.55 ended the process
    for n in (10^9, typemax(Int))
        @test read_csv(IOBuffer("a\n1\nx\n"); infer_schema_length = n) == DataFrame((; a = ["1", "x"]))
        @test read_csv(IOBuffer("a\n1\n2\n"); infer_schema_length = n) == DataFrame((; a = [1, 2]))
    end
end

@testset "write_csv: float_scientific and compression" begin
    df = DataFrame((; c = [1.5, 1.0e10]))
    text(; options...) = (io = IOBuffer(); write_csv(io, df; options...); String(take!(io)))
    @test text(; float_scientific = true) == "c\n1.5e0\n1e10\n"
    @test text(; float_scientific = false) == "c\n1.5\n10000000000\n"
    @test text(; float_scientific = true, float_precision = 2, quote_style = :always) == "\"c\"\n\"1.50e0\"\n\"1.00e10\"\n"
    path = tempname()
    sink_csv(df, path; float_scientific = true)
    @test read(path, String) == text(; float_scientific = true)
    io = IOBuffer()
    write_csv(io, df; compression = :gzip)
    @test read_csv(take!(io)) == df
end
