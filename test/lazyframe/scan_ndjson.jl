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

        # the default is a hundred rows
        write(path, "{\"a\":1}\n"^100 * "{\"a\":\"x\"}\n")
        @test_throws PolarsError read_ndjson(path)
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

# The rows of foods1.ndjson of py-polars' tests, as `category,calories,fats_g,sugars_g`.
const NDJSON_FOODS1 =
    "vegetables,45,0.5,2;seafood,150,5,0;meat,100,5,0;fruit,60,0,11;seafood,140,5,1;meat,120,10,1;" *
    "vegetables,20,0,2;fruit,30,0,5;seafood,130,5,0;fruit,50,4.5,0;meat,110,7,0;vegetables,25,0,2;fruit,30,0,3;" *
    "vegetables,22,0,3;vegetables,25,0,4;seafood,100,5,0;seafood,200,10,0;seafood,200,7,2;fruit,60,0,11;" *
    "meat,110,7,0;vegetables,25,0,3;seafood,200,7,2;seafood,130,1.5,0;fruit,130,0,25;meat,100,7,0;" *
    "vegetables,30,0,5;fruit,50,0,11"

"""Writes `foods1.ndjson` to a new file and returns its path."""
function ndjson_foods_file()
    path = joinpath(mktempdir(), "foods1.ndjson")
    open(path, "w") do io
        for row in split(NDJSON_FOODS1, ';')
            category, calories, fats, sugars = split(row, ',')
            fats = parse(Float64, fats)
            println(io, "{\"category\":\"$category\",\"calories\":$calories,\"fats_g\":$fats,\"sugars_g\":$sugars}")
        end
    end
    return path
end

"""Writes `text` to a new file and returns its path."""
function ndjson_file(text)
    path = tempname()
    write(path, text)
    return path
end

@testset "scan_ndjson: foods file" begin
    one = ndjson_foods_file()
    vegetables = col("category") == "vegetables"
    # py-polars: io/test_lazy_json.py::test_scan_ndjson
    lf = scan_ndjson(one; row_index_name = "row_index")
    @test collect(collect(lf)["row_index"]) == 0:26
    @test collect(collect(filter(lf, vegetables))["row_index"]) == [0, 6, 11, 13, 14, 20, 25]
    df = collect(filter(with_row_index(lf, "foo"; offset = 10), vegetables))
    @test collect(df["foo"]) == [10, 16, 21, 23, 24, 30, 35]
    # py-polars: io/test_lazy_json.py::test_scan_ndjson_infer_0
    @test_throws PolarsError scan_ndjson(one; infer_schema_length = 0)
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
end

@testset "read_ndjson: an integer above typemax(Int64)" begin
    # py-polars: io/test_json.py::test_ndjson_large_u64_infer_25894
    df = read_ndjson(ndjson_file("{\"id\":14933243513335727983}"))
    @test eltype(df["id"]) == Int128
    @test collect(df["id"]) == [14933243513335727983]
end

@testset "scan_ndjson: storage_options of a local path" begin
    path = joinpath(mktempdir(), "local.jsonl")
    write(path, "{\"a\":1}\n{\"a\":null}\n")
    df = collect(scan_ndjson(path; storage_options = Dict{String, String}()))
    @test isequal(collect(df["a"]), [1, missing])
end
