@testset "scan_ndjson / read_ndjson" begin
    df = DataFrame((; category = ["a", "b", "a", "b"], amount = [10, 20, 30, 40]))
    dir = mktempdir()
    path = joinpath(dir, "data.jsonl")
    write_ndjson(path, df)

    lf = scan_ndjson(path)
    @test lf isa Polars.LazyFrame

    all_rows = collect(lf)
    @test size(all_rows) == (4, 2)
    @test all_rows[:category] == df[:category]
    @test all_rows[:amount] == df[:amount]

    result = lf |>
        x -> group_by(x, "category") |>
        x -> agg(x, Polars.sum(col("amount"))) |>
        collect

    by_category = Dict(zip(result[:category], result[:amount]))
    @test by_category["a"] == 40
    @test by_category["b"] == 60
end

@testset "scan_ndjson options" begin
    dir = mktempdir()

    @testset "n_rows / row_index_name / row_index_offset" begin
        path = joinpath(dir, "basic.jsonl")
        write_ndjson(path, DataFrame((; a = [1, 2, 3])))
        @test size(read_ndjson(path; n_rows = 2)) == (2, 1)
        idx = read_ndjson(path; row_index_name = "idx", row_index_offset = 10)
        @test Tables.columnnames(idx)[1] == :idx
        @test Vector(idx[:idx]) == [10, 11, 12]
    end

    @testset "infer_schema_length" begin
        path = joinpath(dir, "infer.jsonl")
        write(path, "{\"a\":1}\n{\"a\":2}\n{\"a\":\"not_a_number\"}\n")
        df_full = read_ndjson(path; infer_schema_length = nothing)
        @test collect(df_full[:a]) == ["1", "2", "not_a_number"]
    end

    @testset "ignore_errors" begin
        path = joinpath(dir, "type_errors.jsonl")
        write(path, "{\"a\":1}\n{\"a\":2}\n")
        df = read_ndjson(path; ignore_errors = true)
        @test collect(df[:a]) == [1, 2]
    end

    @testset "low_memory / rechunk accepted without error" begin
        path = joinpath(dir, "flags.jsonl")
        write_ndjson(path, DataFrame((; a = [1, 2, 3])))
        df = read_ndjson(path; low_memory = true, rechunk = true)
        @test collect(df[:a]) == [1, 2, 3]
    end

    @testset "include_file_paths" begin
        path = joinpath(dir, "withpath.jsonl")
        write_ndjson(path, DataFrame((; a = [1, 2])))
        df = read_ndjson(path; include_file_paths = "src")
        @test all(occursin("withpath.jsonl", s) for s in collect(df[:src]))
    end
end

# The rows of foods1.ndjson and foods2.ndjson of py-polars' tests, as `category,calories,fats_g,sugars_g`.
const NDJSON_FOODS1 =
    "vegetables,45,0.5,2;seafood,150,5,0;meat,100,5,0;fruit,60,0,11;seafood,140,5,1;meat,120,10,1;" *
    "vegetables,20,0,2;fruit,30,0,5;seafood,130,5,0;fruit,50,4.5,0;meat,110,7,0;vegetables,25,0,2;fruit,30,0,3;" *
    "vegetables,22,0,3;vegetables,25,0,4;seafood,100,5,0;seafood,200,10,0;seafood,200,7,2;fruit,60,0,11;" *
    "meat,110,7,0;vegetables,25,0,3;seafood,200,7,2;seafood,130,1.5,0;fruit,130,0,25;meat,100,7,0;" *
    "vegetables,30,0,5;fruit,50,0,11"
const NDJSON_FOODS2 =
    "meat,101,8,0;vegetables,44,0.3,3;seafood,129,4,1;fruit,49,4.4,0;meat,95,4,0;vegetables,24,0,1;fruit,123,0,24;" *
    "fruit,59,0,9;fruit,27,0,2;vegetables,21,0,3;fruit,61,0,12;vegetables,26,0,4;seafood,146,6,2;vegetables,23,0,2;" *
    "fruit,51,1,13;meat,111,8,2;seafood,104,4,1;meat,123,12,0;seafood,201,8,4;vegetables,35,1,7;vegetables,21,1,3;" *
    "seafood,133,1.6,1;meat,110,5,0;seafood,192,6,0;seafood,142,4,0;fruit,31,0,4;seafood,194,12,1"

"""A new directory with `foods1.ndjson` and `foods2.ndjson`."""
function ndjson_foods_dir()
    dir = mktempdir()
    for (name, rows) in (("foods1", NDJSON_FOODS1), ("foods2", NDJSON_FOODS2))
        open(joinpath(dir, "$name.ndjson"), "w") do io
            for row in split(rows, ';')
                category, calories, fats, sugars = split(row, ',')
                fats = parse(Float64, fats)
                println(io, "{\"category\":\"$category\",\"calories\":$calories,\"fats_g\":$fats,\"sugars_g\":$sugars}")
            end
        end
    end
    return dir
end

"""Writes `text` to a new file and returns its path."""
function ndjson_file(text)
    path = tempname()
    write(path, text)
    return path
end

@testset "scan_ndjson: foods files" begin
    dir = ndjson_foods_dir()
    one, both = joinpath(dir, "foods1.ndjson"), joinpath(dir, "foods*.ndjson")
    vegetables = col("category") == "vegetables"
    # py-polars: io/test_lazy_json.py::test_scan_ndjson
    lf = scan_ndjson(one; row_index_name = "row_index")
    @test collect(collect(lf)["row_index"]) == 0:26
    @test collect(collect(filter(lf, vegetables))["row_index"]) == [0, 6, 11, 13, 14, 20, 25]
    df = collect(filter(with_row_index(lf, "foo"; offset = 10), vegetables))
    @test collect(df["foo"]) == [10, 16, 21, 23, 24, 30, 35]
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_infer_0
    @test_throws PolarsError scan_ndjson(one; infer_schema_length = 0)
    # py-polars: io/test_lazy_json.py::test_projection_pushdown_ndjson
    plan = explain(select(scan_ndjson(one), "calories"))
    @test occursin("PROJECT 1/4 COLUMNS", plan)
    @test !occursin("simple π", plan)
    # py-polars: io/test_lazy_json.py::test_predicate_pushdown_ndjson
    lf = filter(scan_ndjson(one), col("calories") > 80)
    plan = explain(lf)
    @test !occursin("FILTER", plan)
    @test occursin("SELECTION: col(\"calories\") > 80", plan)
    all_calories = collect(collect(scan_ndjson(one))["calories"])
    @test collect(collect(lf)["calories"]) == filter(>(80), all_calories)
    # py-polars: io/test_lazy_json.py::test_glob_n_rows
    df = collect(scan_ndjson(both; n_rows = 40))
    @test size(df) == (40, 4)
    @test [collect(df[name])[[1, 40]] for name in names(df)] ==
        [["vegetables", "seafood"], [45, 146], [0.5, 6.0], [2, 2]]
    # py-polars: io/test_lazy_json.py::test_ndjson_list_arg
    df = collect(scan_ndjson(both))
    @test size(df) == (54, 4)
    @test [collect(df[name])[1] for name in names(df)] == ["vegetables", 45, 0.5, 2]
    @test [collect(df[name])[end] for name in names(df)] == ["seafood", 194, 12.0, 1]
    # py-polars: io/test_lazy_json.py::test_glob_single_scan
    plan = explain(scan_ndjson(both; n_rows = 40))
    @test count("SCAN", plan) == 1
    @test !occursin("UNION", plan)
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_slicing
    for offset in (nothing, 0, 20)
        lf = scan_ndjson(one)
        offset === nothing || (lf = with_row_index(lf; offset))
        whole = collect(lf)
        values(df) = [collect(df[name]) for name in names(df)]
        same(f) = values(collect(f(lf))) == values(f(whole))
        @test same(x -> head(x, 5))
        @test same(x -> tail(x, 5))
        @test same(x -> head(x, 0))
        @test same(x -> tail(x, 0))
        for (start, length) in ((-999, 3), (999, 3), (-999, 0), (999, 0), (-999, 999), (-3, 999))
            @test same(x -> slice(x, start, length))
        end
        @test collect(collect(tail(lf, 5))["calories"]) == all_calories[23:27]
    end
end

@testset "read_ndjson / scan_ndjson: strings and blank lines" begin
    # py-polars: io/test_lazy_json.py::test_scan_with_projection
    text = raw"""
    {"text": "\\\"hello", "id": 1}
    {"text": "\n{\n\t\t\\\"inner\\\": \\\"json\n}\n", "id": 10}
    {"id": 0, "text":"\\\"","date":"2013-08-03 15:17:23"}
    {"id": 1, "text":"\\\"123\\\"","date":"2009-05-19 21:07:53"}
    {"id": 2, "text":"/....","date":"2009-05-19 21:07:53"}
    {"id": 3, "text":"\n\n..","date":"2"}
    {"id": 4, "text":"\\\"'/\n...","date":"2009-05-19 21:07:53"}
    {"id": 5, "text":".h\\\"h1hh\\21hi1e2emm...","date":"2009-05-19 21:07:53"}
    {"id": 6, "text":"xxxx....","date":"2009-05-19 21:07:53"}
    {"id": 7, "text":".\\\"quoted text\\\".","date":"2009-05-19 21:07:53"}
    """
    df = collect(select(scan_ndjson(ndjson_file(text)), "id", "text"))
    @test collect(df["id"]) == [1, 10, 0, 1, 2, 3, 4, 5, 6, 7]
    @test collect(df["text"]) == [
        "\"hello", "\n{\n\t\t\"inner\": \"json\n}\n", "\"", "\"123\"", "/....", "\n\n..", "\"'/\n...",
        ".h\"h1hh\\21hi1e2emm...", "xxxx....", ".\"quoted text\".",
    ]
    # py-polars: io/test_lazy_json.py::test_json_no_unicode_truncate
    df = read_ndjson(ndjson_file(raw"""{"field": "\ufffd1234"}"""))
    @test collect(df["field"]) == ["\ufffd1234"]
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_empty_lines_in_middle
    df = collect(scan_ndjson(ndjson_file("{\"a\": 1}\n              \n{\"a\": 2}              \n              \n{\"a\": 3}\n")))
    @test names(df) == ["a"]
    @test collect(df["a"]) == [1, 2, 3]
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_parse_string
    df = collect(scan_ndjson(ndjson_file("{\"a\": \"123\"}\n")))
    @test collect(df["a"]) == ["123"]
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_nested_as_string
    # the type String comes from the first row here, not from a `schema` keyword
    rows = [
        "{\"x\": 1}", "[1, 2, 3]", "{\"y\": null}", "[{\"k\": \"abc\"}, {\"j\": \"123\"}, {\"l\": 7, \"m\": 8}]",
    ]
    text = "{\"a\": \"\"}\n" * join("{\"a\": " .* rows .* "}\n")
    df = read_ndjson(ndjson_file(text); infer_schema_length = 1)
    @test collect(df["a"]) == ["", rows...]
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_nested_as_string_escape_chars
    text = "{\"a\": \"\"}\n" * raw"""{"a": {"x": "\\\"\r\n"}}""" * "\n"
    df = read_ndjson(ndjson_file(text); infer_schema_length = 1)
    @test collect(df["a"]) == ["", raw"""{"x": "\\\"\r\n"}"""]
end

@testset "scan_ndjson: values that don't have the inferred type" begin
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_raises_on_parse_error
    # the types come from the first row here, not from a `schema` keyword
    for (first_value, T, want) in (
            ("true", Bool, [true, missing]), ("1", Int64, [1, missing]), ("1.5", Float64, [1.5, missing]),
            ("null", Missing, [missing, missing]),
        )
        path = ndjson_file("{\"a\": $first_value}\n{\"a\": \"AAAA\"}\n")
        lf = scan_ndjson(path; infer_schema_length = 1)
        @test_throws PolarsError collect(lf)
        df = collect(scan_ndjson(path; infer_schema_length = 1, ignore_errors = true))
        @test nonmissingtype(eltype(df["a"])) == nonmissingtype(T)
        @test isequal(collect(df["a"]), want)
    end
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_raises_on_parse_error_nested
    path = ndjson_file("{\"a\": {\"b\": 1}}\n{\"a\": {\"b\": \"AAAA\"}}\n")
    lf = scan_ndjson(path; infer_schema_length = 1)
    @test_throws PolarsError collect(lf)
    df = collect(scan_ndjson(path; infer_schema_length = 1, ignore_errors = true))
    @test isequal(collect(df["a"]), [(b = 1,), (b = missing,)])
    # py-polars: io/test_json.py::test_ndjson_row_not_an_object_24267
    for row in ("10", "null", "true", "false", "1.5", "[]", "[1, 2]")
        alone = ndjson_file(row)
        @test_throws PolarsError read_ndjson(alone)
        path = ndjson_file("{\"a\": 10}\n" * row)
        @test_throws PolarsError read_ndjson(path; infer_schema_length = 1)
        df = read_ndjson(path; infer_schema_length = 1, ignore_errors = true)
        @test isequal(collect(df["a"]), [10, missing])
    end
    # py-polars: io/test_json.py::test_ndjson_no_cast_int_to_float_19138
    path = ndjson_file("{\"a\": 1}\n{\"a\": 2.7}\n")
    @test_throws PolarsError read_ndjson(path; infer_schema_length = 1)
    df = read_ndjson(path; infer_schema_length = 1, ignore_errors = true)
    @test eltype(df["a"]) == Union{Missing, Int64}
    @test isequal(collect(df["a"]), [1, missing])
    df = read_ndjson(ndjson_file("{\"a\": 2.7}\n{\"a\": 1}\n"); infer_schema_length = 1)
    @test eltype(df["a"]) == Float64
    @test collect(df["a"]) == [2.7, 1.0]
end

@testset "read_ndjson: schema inference" begin
    # py-polars: io/test_json.py::test_write_ndjson_with_trailing_newline
    df = read_ndjson(ndjson_file("{\"Column1\":\"Value1\"}\n"))
    @test names(df) == ["Column1"]
    @test collect(df["Column1"]) == ["Value1"]
    # py-polars: io/test_json.py::test_read_ndjson_empty_array
    df = read_ndjson(ndjson_file("{\"foo\": {\"bar\": []}}"))
    @test isequal(collect(df["foo"]), [(bar = Missing[],)])
    # py-polars: io/test_json.py::test_ndjson_nested_null
    df = read_ndjson(ndjson_file("{\"foo\":{\"bar\":[{}]}}"))
    @test collect(df["foo"]) == [(bar = [(;)],)]
    # py-polars: io/test_json.py::test_ndjson_nested_string_int
    df = read_ndjson(ndjson_file("{\"Accumulables\":[{\"Value\":32395888},{\"Value\":\"539454\"}]}"))
    @test collect(df["Accumulables"]) == [[(Value = "32395888",), (Value = "539454",)]]
    # py-polars: io/test_json.py::test_ndjson_ignore_errors
    line = "{\"Type\":\"insert\",\"Key\":[1],\"SeqNo\":1,\"Timestamp\":1," *
        "\"Fields\":[{\"Name\":\"added_id\",\"Value\":2},{\"Name\":\"body\",\"Value\":{\"a\": 1}}]}"
    df = read_ndjson(ndjson_file("$line\n    $line"); ignore_errors = true)
    @test names(df) == ["Type", "Key", "SeqNo", "Timestamp", "Fields"]
    fields = [(Name = "added_id", Value = "2"), (Name = "body", Value = "{\"a\": 1}")]
    @test [collect(df[name]) for name in names(df)] ==
        [["insert", "insert"], [[1], [1]], [1, 1], [1, 1], [fields, fields]]
    # py-polars: io/test_json.py::test_ndjson_null_buffer
    text = join(
        "    {\"id\": $i, \"zero_column\": 0, \"empty_array_column\": [], \"empty_object_column\": {}, \"null_column\": null}\n"
            for i in 1:4
    )
    df = read_ndjson(ndjson_file(text))
    @test names(df) == ["id", "zero_column", "empty_array_column", "empty_object_column", "null_column"]
    @test Polars.schema(df).types == (Int64, Int64, Vector{Missing}, @NamedTuple{}, Missing)
    # py-polars: io/test_json.py::test_ndjson_null_inference_13183
    text = """
    {"map": "a", "start_time": 0.795, "end_time": 1.495}
    {"map": "a", "start_time": 1.6239999999999999, "end_time": 2.0540000000000003}
    {"map": "c", "start_time": 2.184, "end_time": 2.645}
    {"map": "a", "start_time": null, "end_time": null}"""
    df = read_ndjson(ndjson_file(text))
    @test collect(df["map"]) == ["a", "a", "c", "a"]
    @test isequal(collect(df["start_time"]), [0.795, 1.6239999999999999, 2.184, missing])
    @test isequal(collect(df["end_time"]), [1.495, 2.0540000000000003, 2.645, missing])
    # py-polars: io/test_json.py::test_ndjson_expected_null_got_object_inference_22807
    df = read_ndjson(ndjson_file("{\"a\":[]}\n"^100 * "{\"a\":[{\"b\":[]}]}\n"); infer_schema_length = nothing)
    @test Polars.schema(df).types == (Vector{Union{Missing, @NamedTuple{b::Union{Missing, Vector{Missing}}}}},)
    @test isequal(collect(df["a"])[[1, 101]], [[], [(b = Missing[],)]])
    # py-polars: io/test_json.py::test_ndjson_22229
    text = "{ \"campaign\": {  \"id\": \"123456\" }, \"metrics\": { \"conversions\": 7}}\n" *
        "{ \"campaign\": {  \"id\": \"654321\" }, \"metrics\": { \"conversions\": 3.5}}"
    df = read_ndjson(ndjson_file(text))
    @test collect(df["campaign"]) == [(id = "123456",), (id = "654321",)]
    @test collect(df["metrics"]) == [(conversions = 7.0,), (conversions = 3.5,)]
    # py-polars: io/test_json.py::test_ndjson_large_u64_infer_25894
    df = read_ndjson(ndjson_file("{\"id\":14933243513335727983}"))
    @test eltype(df["id"]) == Int128
    @test collect(df["id"]) == [14933243513335727983]
    # py-polars: io/test_json.py::test_nested_datetime_ndjson
    # without a `schema` keyword the timestamps stay text, and are parsed afterwards
    text = "{\"start_date\":\"2025-03-14T09:30:27Z\",\"steps\":[{\"id\":1,\"start_date\":\"2025-03-14T09:30:27Z\"}," *
        "{\"id\":2,\"start_date\":\"2025-03-14T09:31:27Z\"}]}"
    df = read_ndjson(ndjson_file(text))
    parsed = select(df, Strings.to_datetime(col("start_date"); format = "%Y-%m-%dT%H:%M:%SZ"))
    @test collect(parsed["start_date"]) == [DateTime(2025, 3, 14, 9, 30, 27)]
    @test collect(df["steps"]) == [[(id = 1, start_date = "2025-03-14T09:30:27Z"), (id = 2, start_date = "2025-03-14T09:31:27Z")]]
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_progressive_infer_schema_length
    n = 60_000
    big = select(DataFrame((; a = 0:(n - 1))), col("a"), alias(cast(col("a"), String), "b"))
    path = tempname()
    sink_ndjson(big, path)
    for infer_schema_length in (1, 2, 100, n - 1, n, n + 1, nothing)
        @test Polars.schema(read_ndjson(path; infer_schema_length)).types == (Int64, String)
    end
end

@testset "scan_ndjson: storage_options of a local path" begin
    path = joinpath(mktempdir(), "local.jsonl")
    write(path, "{\"a\":1}\n{\"a\":null}\n")
    df = collect(scan_ndjson(path; storage_options = Dict{String, String}()))
    @test isequal(collect(df["a"]), [1, missing])
end
