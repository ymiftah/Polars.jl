@testset "collect_schema" begin
    df = DataFrame((; x = collect(1:5), y = ["a", "b", "c", "d", "e"]))
    lf = lazy(df)

    sch = collect_schema(lf)
    @test sch.names == (:x, :y)
    @test sch.types == (Union{Missing, Int64}, Union{Missing, String})

    sch2 = collect_schema(with_columns(lf, (col("x") * 2) |> alias("z")))
    @test sch2.names == (:x, :y, :z)
    @test sch2.types[3] == Union{Missing, Int64}

    @test_throws Exception collect_schema(filter(lf, col("nonexistent") > 0))
end

@testset "schema mismatch across concat" begin
    df_a = DataFrame((; x = [1, 2], y = [10, 20]))

    # column-name mismatch: concat() and collect_schema() both succeed silently, reporting
    # only the first frame's schema -- the error only surfaces at collect() time
    df_b_name_mismatch = DataFrame((; x = [3, 4], z = [30, 40]))
    lf_name_mismatch = concat([lazy(df_a), lazy(df_b_name_mismatch)])
    sch = collect_schema(lf_name_mismatch)
    @test sch.names == (:x, :y)  # first frame's schema, mismatch not detected here
    @test_throws Exception collect(lf_name_mismatch)

    # dtype mismatch on a shared column name: collect_schema() throws immediately
    df_b_dtype_mismatch = DataFrame((; x = ["a", "b"], y = [30, 40]))
    lf_dtype_mismatch = concat([lazy(df_a), lazy(df_b_dtype_mismatch)])
    @test_throws Exception collect_schema(lf_dtype_mismatch)
end

@testset "collect engine=:streaming" begin
    df = DataFrame((; x = collect(1:10), g = repeat(["a", "b"], 5)))
    lf = lazy(df) |> x -> filter(x, col("x") > 2) |> x -> with_columns(x, (col("x") * 2) |> alias("y"))

    default_result = collect(lf; engine = :default)
    in_memory_result = collect(lf; engine = :in_memory)
    streaming_result = collect(lf; engine = :streaming)
    implicit_result = collect(lf)

    for r in (in_memory_result, streaming_result, implicit_result)
        @test default_result[:x] == r[:x]
        @test default_result[:y] == r[:y]
        @test default_result[:g] == r[:g]
    end

    @test_throws Exception collect(lf; engine = :bogus)
end

@testset "with_row_index name collision surfaces at collect_schema (py-polars test_collect_schema_with_row_index_duplicate)" begin
    # a real column already named "index" collides with with_row_index's default name
    lf_existing = lazy(DataFrame((; index = Int[])))
    @test_throws PolarsError collect_schema(with_row_index(lf_existing))

    # ...and so does calling with_row_index twice on the same (default-named) frame
    lf_twice = lazy(DataFrame(NamedTuple()))
    @test_throws PolarsError collect_schema(with_row_index(with_row_index(lf_twice)))
end

@testset "unpivot name collision surfaces at collect_schema" begin
    # py-polars: lazyframe/test_collect_schema.py::test_collect_schema_unpivot_duplicate
    for name in (:variable, :value)
        lf = lazy(DataFrame(NamedTuple{(name, :a)}((Int[], Int[]))))
        @test_throws PolarsError collect_schema(unpivot(lf, String[]; on = "a"))
    end
end
