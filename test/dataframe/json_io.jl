@testset "write_json / read_json round-trip" begin
    df = DataFrame((; category = ["a", "b", "a", "b"], amount = [10, 20, 30, 40]))
    dir = mktempdir()
    path = joinpath(dir, "data.json")

    write_json(path, df)
    @test startswith(strip(read(path, String)), "[")

    df2 = read_json(path)
    @test df2 isa Polars.DataFrame
    @test size(df2) == size(df)
    @test df2[:category] == df[:category]
    @test df2[:amount] == df[:amount]

    # IO method agrees with the path method
    io = IOBuffer()
    write_json(io, df)
    io_path = joinpath(dir, "from_io.json")
    write(io_path, take!(io))
    @test read_json(io_path)[:amount] == df[:amount]
end

@testset "write_json rejects cloud URIs (no cloud sink for plain JSON)" begin
    df = DataFrame((; x = [1, 2, 3]))
    dir = mktempdir()

    err = nothing
    cd(dir) do
        try
            write_json("s3://some-bucket/out.json", df)
        catch e
            err = e
        end
    end
    @test err !== nothing
    @test isempty(readdir(dir))
    @test !isdir(joinpath(dir, "s3:"))
end

@testset "write_ndjson / read_ndjson round-trip" begin
    df = DataFrame((; category = ["a", "b", "a", "b"], amount = [10, 20, 30, 40]))
    dir = mktempdir()
    path = joinpath(dir, "data.jsonl")

    write_ndjson(path, df)
    lines = filter(!isempty, split(read(path, String), '\n'))
    @test length(lines) == 4
    @test all(startswith(l, "{") for l in lines)

    df2 = read_ndjson(path)
    @test size(df2) == size(df)
    @test df2[:category] == df[:category]
    @test df2[:amount] == df[:amount]
end

@testset "read_ndjson: infer_schema_length / ignore_errors" begin
    dir = mktempdir()

    path = joinpath(dir, "infer.jsonl")
    write(path, "{\"a\":1}\n{\"a\":2}\n{\"a\":\"not_a_number\"}\n")
    df_full = read_ndjson(path; infer_schema_length = nothing)
    @test collect(df_full[:a]) == ["1", "2", "not_a_number"]

    ok_path = joinpath(dir, "ok.jsonl")
    write(ok_path, "{\"a\":1}\n{\"a\":2}\n")
    df = read_ndjson(ok_path; ignore_errors = true)
    @test collect(df[:a]) == [1, 2]
end

@testset "write_ndjson rejects cloud URIs instead of silently writing a local file" begin
    df = DataFrame((; x = [1, 2, 3]))
    dir = mktempdir()

    err = nothing
    cd(dir) do
        try
            write_ndjson("s3://some-bucket/out.jsonl", df)
        catch e
            err = e
        end
    end
    @test err !== nothing
    @test occursin("sink_ndjson", sprint(showerror, err))
    @test isempty(readdir(dir))
    @test !isdir(joinpath(dir, "s3:"))

    # a plain local path takes the same entry point and still writes normally
    local_path = joinpath(dir, "out.jsonl")
    write_ndjson(local_path, df)
    @test read_ndjson(local_path)[:x] == df[:x]
end

@testset "read_json has no lazy scan_json counterpart" begin
    @test !isdefined(Polars, :scan_json)
end

@testset "write_json / write_ndjson of a frame in parts" begin
    json(write_, df) = (io = IOBuffer(); write_(io, df); String(take!(io)))
    df = DataFrame((; a = 1:6))
    # an empty chunk in the middle, where polars 0.55 stopped
    parts = concat([filter(df, col("a") < 3), filter(df, col("a") > 10), filter(df, col("a") > 4)])
    @test json(write_ndjson, parts) == "{\"a\":1}\n{\"a\":2}\n{\"a\":5}\n{\"a\":6}\n"
    @test json(write_json, parts) == "[{\"a\":1},{\"a\":2},{\"a\":5},{\"a\":6}]"
    @test json(write_ndjson, filter(df, col("a") > 10)) == ""

    # lists that don't begin at the start of their buffer, where it mixed up the nulls
    rows = [[(; x = 1)], [(; x = 2), missing], missing, [missing, (; x = 5)], [(; x = 6)]]
    lines = ["[{\"x\":1}]", "[{\"x\":2},null]", "null", "[null,{\"x\":5}]", "[{\"x\":6}]"]
    for offset in 0:4
        part = slice(DataFrame((; l = rows)), offset, 5)
        @test split(chomp(json(write_ndjson, part)), "\n") == "{\"l\":" .* lines[(offset + 1):5] .* "}"
        @test json(write_json, part) == "[" * join("{\"l\":" .* lines[(offset + 1):5] .* "}", ",") * "]"
    end
end

"""Writes `text` to a new file and returns its path."""
function json_file(text)
    path = tempname()
    write(path, text)
    return path
end
json_text(write_, df) = (io = IOBuffer(); write_(io, df); String(take!(io)))

@testset "write_json / write_ndjson: what each type is written as" begin
    # py-polars: io/test_json.py::test_write_json_example
    df = DataFrame((; a = [1, 2, 3], b = ["a", "b", missing]))
    out = json_text(write_json, df)
    @test out == "[{\"a\":1,\"b\":\"a\"},{\"a\":2,\"b\":\"b\"},{\"a\":3,\"b\":null}]"
    back = read_json(json_file(out))
    @test names(back) == ["a", "b"]
    @test Polars.schema(back).types == (Int64, Union{Missing, String})
    @test isequal([collect(back[:a]), collect(back[:b])], [[1, 2, 3], ["a", "b", missing]])
    # py-polars: io/test_json.py::test_write_ndjson
    out = json_text(write_ndjson, df)
    @test out == "{\"a\":1,\"b\":\"a\"}\n{\"a\":2,\"b\":\"b\"}\n{\"a\":3,\"b\":null}\n"
    back = read_ndjson(json_file(out))
    @test Polars.schema(back).types == (Int64, Union{Missing, String})
    @test isequal([collect(back[:a]), collect(back[:b])], [[1, 2, 3], ["a", "b", missing]])
    # py-polars: io/test_json.py::test_write_json_roundtrip
    columns = (
        i = [1, missing, typemin(Int64)], f = [1.5, -0.0, missing], b = [true, missing, false],
        s = ["", "a\"\n\\é", missing], l = [[1, 2], Int[], missing],
    )
    back = read_json(json_file(json_text(write_json, DataFrame(columns))))
    @test names(back) == ["i", "f", "b", "s", "l"]
    for (name, want) in pairs(columns)
        @test isequal(collect(back[name]), want)
    end
    # py-polars: io/test_json.py::test_write_json_floats
    df = DataFrame((; a = [1.5, Inf, -Inf, NaN, missing], b = Float32[1.5, Inf, -Inf, NaN, 0.0]))
    back = read_json(json_file(json_text(write_json, df)))
    @test isequal(collect(back[:a]), [1.5, missing, missing, missing, missing])
    @test isequal(collect(back[:b]), [1.5, missing, missing, missing, 0.0])
    # py-polars: io/test_json.py::test_write_json_categoricals
    df = select(DataFrame((; column = ["test1", "test2", "test3", "test4"])), cast_categorical(col("column")))
    @test json_text(write_json, df) == "[{\"column\":\"test1\"},{\"column\":\"test2\"},{\"column\":\"test3\"},{\"column\":\"test4\"}]"
    # py-polars: io/test_json.py::test_write_json_duration
    df = DataFrame((; a = Millisecond.([91762939, 91762890, 6020836])))
    @test json_text(write_json, df) == "[{\"a\":\"PT91762.939S\"},{\"a\":\"PT91762.89S\"},{\"a\":\"PT6020.836S\"}]"
    # py-polars: io/test_json.py::test_write_json_time
    df = DataFrame((; a = Time.(Nanosecond.([7291 * 10^9 + 54321, 54321 * 10^9 + 12345, 86399 * 10^9]))))
    @test json_text(write_json, df) ==
        "[{\"a\":\"02:01:31.000054321\"},{\"a\":\"15:05:21.000012345\"},{\"a\":\"23:59:59\"}]"
    # py-polars: io/test_json.py::test_write_json_decimal
    df = select(DataFrame((; a = [1.0, 2.0, missing])), cast_decimal(col("a"), 38, 2))
    @test json_text(write_json, df) == "[{\"a\":\"1.00\"},{\"a\":\"2.00\"},{\"a\":null}]"
    # py-polars: io/test_json.py::test_write_json_list_of_arrays
    df = select(
        DataFrame((; a = [[Float32[1, 2, 3], Float32[4, 5, 6]], [Float32[7, 8, 9]]])),
        Lists.apply(col("a"), Lists.to_array(element(), 3))
    )
    @test json_text(write_json, df) == "[{\"a\":[[1.0,2.0,3.0],[4.0,5.0,6.0]]},{\"a\":[[7.0,8.0,9.0]]}]"
    # py-polars: io/test_json.py::test_write_json_array_with_nulls, ::test_write_ndjson_array_with_nulls
    for values in (
            [missing, [0, 1]], [[0, 1], missing, [3, 3]], [[0, 1], missing, missing, [7, 7]], [missing, missing],
        )
        a = Union{Missing, Vector{Int8}}[ismissing(x) ? x : Int8.(x) for x in values]
        df = select(DataFrame((; a)), Lists.to_array(col("a"), 2))
        rows = ["{\"a\":" * (ismissing(x) ? "null" : "[$(x[1]),$(x[2])]") * "}" for x in values]
        @test json_text(write_json, df) == "[" * join(rows, ",") * "]"
        @test json_text(write_ndjson, df) == join(rows .* "\n")
    end
    # py-polars: io/test_json.py::test_ndjson_sliced_list_serialization
    df = DataFrame((; col1 = [0, 2], col2 = [[3, 4, 5], [6, 7, 8]]))
    @test json_text(write_ndjson, slice(df, 1, 1)) == "{\"col1\":2,\"col2\":[6,7,8]}\n"
    # py-polars: io/test_json.py::test_zfs_json_roundtrip
    for n in (1, 2, 13)
        df = DataFrame((; a = fill((;), n)))
        out = json_text(write_json, df)
        @test out == "[" * join(fill("{\"a\":{}}", n), ",") * "]"
        back = read_json(json_file(out))
        @test Polars.schema(back).types == (@NamedTuple{},)
        @test collect(back[:a]) == fill((;), n)
    end
end

@testset "read_json: inference, empty and compressed input" begin
    # py-polars: io/test_json.py::test_json_infer_schema_length_11148, ::test_read_json_struct_schema
    # the default infers from 100 rows
    short = "[{\"col1\": 1},{\"col1\": 1},{\"col1\": 1, \"col2\": 2}]"
    df = read_json(json_file(short))
    @test names(df) == ["col1", "col2"]
    @test isequal([collect(df[:col1]), collect(df[:col2])], [[1, 1, 1], [missing, missing, 2]])
    path = json_file("[" * "{\"a\": 1},"^100 * "{\"a\": 2, \"b\": 2}]")
    @test_throws PolarsError read_json(path)
    # py-polars: io/test_json.py::test_read_json_raise_on_data_type_mismatch
    path = json_file("[" * "{\"a\": null},"^100 * "{\"a\": 1}]")
    @test_throws PolarsError read_json(path)
    # py-polars: io/test_json.py::test_json_null_infer
    df = read_json(json_file("\n    [\n      {\n        \"a\": 1,\n        \"b\": null\n      }\n    ]\n    "))
    @test Polars.schema(df).types == (Int64, Missing)
    # py-polars: io/test_json.py::test_json_supertype_infer
    df = read_json(json_file("[\n{\"c\":[{\"b\": [], \"a\": \"1\"}]},\n{\"c\":[{\"b\":[]}]},\n{\"c\":[{\"b\":[\"1\"], \"a\": \"1\"}]}]\n"))
    @test isequal(
        collect(df[:c]),
        [[(b = String[], a = "1")], [(b = String[], a = missing)], [(b = ["1"], a = "1")]]
    )
    # py-polars: io/test_json.py::test_json_deserialize_9687
    values = (volume = 0.0, open = 1263.0, close = 1263.0, high = 1263.0, low = 1263.0)
    text = "{" * join(["\"$k\": [$v, $v, $v]" for (k, v) in pairs(values)], ", ") * "}"
    df = read_json(json_file(text))
    @test names(df) == ["volume", "open", "close", "high", "low"]
    for (name, v) in pairs(values)
        @test collect(df[name]) == [[v, v, v]]
    end
    # py-polars: io/test_json.py::test_empty_json, ::test_empty_list_json
    for text in ("{}", "[]")
        @test size(read_json(json_file(text))) == (0, 0)
    end
    df = read_json(json_file("{\"j\":{}}"))
    @test Polars.schema(df).types == (@NamedTuple{},)
    @test collect(df[:j]) == [(;)]
    # py-polars: io/test_json.py::test_read_json_utf_8_sig_encoding
    df = read_json(json_file("\ufeff[{\"a\": [1, 2], \"b\": [1, 2]}]"))
    @test names(df) == ["a", "b"]
    @test [collect(df[:a]), collect(df[:b])] == [[[1, 2]], [[1, 2]]]
    # py-polars: io/test_json.py::test_compressed_json
    function check_people(path)
        df = read_json(path)
        @test names(df) == ["id", "name", "trusted"]
        @test collect(df[:id]) == [1, 2, 3]
        @test collect(df[:name]) == ["Alice", "Bob", "Carol"]
        @test collect(df[:trusted]) == [true, true, false]
    end
    people = "[{\"id\": 1, \"name\": \"Alice\", \"trusted\": true}, {\"id\": 2, \"name\": \"Bob\", \"trusted\": true}, " *
        "{\"id\": 3, \"name\": \"Carol\", \"trusted\": false}]"
    check_people(json_file(people))
    # a one-cell CSV without quotes or header is a compressed file of the text itself
    for compression in (:gzip, :zstd)
        path = tempname()
        sink_csv(DataFrame((; j = [people])), path; compression, include_header = false, quote_style = :never)
        check_people(path)
    end
    # the same text as a zlib stream
    zlib = "789c8bae56ca4c51b25230d45150ca4bcc4d0532951c733293539580022545a5c525a92069202bb5" *
        "564701aad80849b1537e123ea5c6484a9d138bf2735015a725e614a7d6c60200372d27c9" *
        ""
    check_people(json_file(hex2bytes(zlib)))
end

@testset "read_json / read_ndjson: bad input raises" begin
    for text in ("[{\"a\": 1,", "not json", "", String(UInt8[0x5b, 0x7b, 0x22, 0x61, 0x22, 0x3a, 0x22, 0xff, 0x22, 0x7d, 0x5d]))
        path = json_file(text)
        @test_throws PolarsError read_json(path)
    end
    for text in ("{\"a\": 1,\n", "", String(UInt8[0x7b, 0x22, 0x61, 0x22, 0x3a, 0x22, 0xff, 0x22, 0x7d]))
        path = json_file(text)
        @test_throws PolarsError read_ndjson(path)
    end
    path = joinpath(mktempdir(), "nope.json")
    @test_throws PolarsError read_json(path)
end

@testset "Structs.json_encode of categorical fields" begin
    # py-polars: io/test_json.py::test_json_encode_categorical
    df = select(DataFrame((; a = ["foo", "bar"])), cast_categorical(col("a")))
    @test collect(select(df, alias(Structs.json_encode(as_struct(col("a"))), "c"))["c"]) == ["{\"a\":\"foo\"}", "{\"a\":\"bar\"}"]
end
