@testset "write_json / read_json round-trip" begin
    df = DataFrame((; category = ["a", "b", "a", "b"], amount = [10, 20, 30, 40]))
    dir = mktempdir()
    path = joinpath(dir, "data.json")

    write_json(path, df)
    df2 = read_json(path)
    @test df2[:category] == df[:category]
    @test df2[:amount] == df[:amount]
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

@testset "write_ndjson takes cloud URIs for the cloud, not for a local file" begin
    df = DataFrame((; x = [1, 2, 3]))
    dir = mktempdir()

    cd(dir) do
        # Nobody listens there, so this fails without leaving the machine.
        options = Dict(
            "aws_endpoint_url" => "http://127.0.0.1:9", "aws_allow_http" => "true", "aws_region" => "us-east-1",
            "aws_access_key_id" => "a", "aws_secret_access_key" => "b", "max_retries" => "0",
        )
        @test_throws PolarsError write_ndjson("s3://some-bucket/out.jsonl", df; storage_options = options)
    end
    @test isempty(readdir(dir))
    @test !isdir(joinpath(dir, "s3:"))

    # a plain local path takes the same entry point and still writes normally
    local_path = joinpath(dir, "out.jsonl")
    write_ndjson(local_path, df)
    @test read_ndjson(local_path)[:x] == df[:x]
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

@testset "read_json: compressed input" begin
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

# py-polars: io/test_json.py::test_json_infer_schema_length_11148, ::test_to_from_buffer_arraywise_schema
# py-polars: io/test_json.py::test_to_from_buffer_arraywise_schema_override
@testset "read_json / read_ndjson: infer_schema_length, schema and schema_overrides" begin
    late = join(["""{"col1":1}""", """{"col1":1}""", """{"col1":1,"col2":2}"""], ",")
    path = json_file("[$late]")
    @test_throws "extra field in struct data: col2" read_json(path; infer_schema_length = 2)
    @test names(read_json(path; infer_schema_length = 3)) == ["col1", "col2"]
    @test names(read_json(path; infer_schema_length = nothing)) == ["col1", "col2"]
    @test names(read_json(path)) == ["col1", "col2"]
    @test_throws PolarsError read_json(path; infer_schema_length = 0)

    rows = ["""{"a": 5, "b": "foo", "c": null}""", """{"a": 11.4, "b": null, "c": true, "d": 8}""", """{"a": -25.8, "b": "bar", "c": false}"""]
    @testset "$(nameof(read))" for (read, path) in (read_json => json_file("[" * join(rows, ",") * "]"), read_ndjson => json_file(join(rows, "\n")))
        # the columns of `schema`, in its order, and no others
        df = read(path; schema = ["b" => String, "e" => Int16])
        @test names(df) == ["b", "e"]
        @test isequal(collect(df[:b]), ["foo", missing, "bar"])
        @test eltype(df[:e]) == Union{Missing, Int16}
        @test all(ismissing, df[:e])
        # NDJSON doesn't read a Bool as a number, as polars doesn't either
        df = read(path; schema_overrides = Dict("a" => String, :d => Float64))
        @test sort(names(df)) == ["a", "b", "c", "d"]
        @test collect(df[:a]) == ["5", "11.4", "-25.8"]
        @test isequal(collect(df[:d]), [missing, 8.0, missing])
        err = try
            read(path; schema_overrides = Dict("c" => Complex))
        catch e
            e
        end
        @test err isa ArgumentError && contains(err.msg, "schema_overrides[\"c\"]")
    end
    @test names(read_json(json_file("[]"); schema = ["a" => Int8])) == ["a"]
    df = read_json(json_file("[" * join(rows, ",") * "]"); schema_overrides = Dict("c" => Int64))
    @test isequal(collect(df[:c]), [missing, 1, 0])
end

@testset "read_json of a directory" begin
    @test_throws "is a directory" read_json(mktempdir())
end

@testset "write_ndjson: compression" begin
    df = DataFrame((; a = 1:100, b = fill("x", 100)))
    plain = sprint(write_ndjson, df)
    for (compression, magic) in (:gzip => UInt8[0x1f, 0x8b], "zstd" => UInt8[0x28, 0xb5, 0x2f, 0xfd]), compression_level in (nothing, 5)
        io = IOBuffer()
        write_ndjson(io, df; compression, compression_level)
        bytes = take!(io)
        @test bytes[1:length(magic)] == magic && length(bytes) < length(plain)
        @test read_ndjson(bytes) == df
        path = tempname()
        write_ndjson(path, df; compression, compression_level)
        @test read_ndjson(path) == df
    end
    @test_throws "unknown compression" write_ndjson(IOBuffer(), df; compression = :lz4)
    dir = mktempdir()
    sink_ndjson(df, PartitionByKey(dir; by = "b"); compression = :gzip)
    @test read(joinpath(dir, "b=x", only(readdir(joinpath(dir, "b=x")))))[1:2] == [0x1f, 0x8b]
end

# py-polars: dataframe/test_from_dict.py and functions/test_json_normalize.py
@testset "json_normalize" begin
    data = [
        (id = 1, name = (first = "Cole", last = "Volk"), x = 3),
        (name = (given = "Mark", family = nothing),),
        (id = 2, name = "Faye"),
    ]
    df = json_normalize(data)
    @test isequal(
        columns_of(df), (;
            id = [1, missing, 2], x = [3, missing, missing], var"name.first" = ["Cole", missing, missing],
            var"name.last" = ["Volk", missing, missing], var"name.given" = [missing, "Mark", missing],
            var"name.family" = [missing, missing, missing], name = [missing, missing, "Faye"],
        )
    )
    @test names(json_normalize(data[1]; separator = "/")) == ["id", "x", "name/first", "name/last"]
    deep = Dict("f" => Dict("h" => 1, "w" => Dict("t" => "q\"\\\n\x01é", "l" => Any[1, nothing, 2.5, true])))
    text = "{\"l\": [1, null, 2.5, true], \"t\": \"q\\\"\\\\\\n\\u0001é\"}"
    @test columns_of(json_normalize(deep; max_level = 1)) == (; var"f.h" = [1], var"f.w" = [text])
    @test read_json(IOBuffer("[$text]"))[1, "t"] == "q\"\\\n\x01é"
    @test json_normalize(deep; max_level = 0)[1, "f"] == "{\"h\": 1, \"w\": $text}"
    @test json_normalize(deep; max_level = 0, encoder = x -> "n$(length(x))")[1, "f"] == "n2"
    out = json_normalize(data[1]; schema = ["name.last" => String, "id" => Int8, "zz" => Float64])
    @test isequal(columns_of(out), (; var"name.last" = ["Volk"], id = Int8[1], zz = [missing]))
    @test size(json_normalize([])) == (0, 0)
    @test names(json_normalize([]; schema = ["a" => Int64])) == ["a"]
    @test_throws "each row is a dictionary" json_normalize([1])
end
