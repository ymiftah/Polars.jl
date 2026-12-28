# `gather` and `get` take 0-based indices, like upstream.

@testset "gather and get: negative and out-of-bounds indices, lists" begin
    # py-polars: operations/test_gather.py::test_negative_index
    df = DataFrame((; a = [1, 2, 3, 4, 5, 6]))
    @test select(df, gather(col("a"), [0, -1]))[:a] == [1, 6]

    # py-polars: operations/test_gather.py::test_expr_gather_null_on_oob, ::test_series_gather_null_on_oob
    r = select(DataFrame((; a = [1, 2, 3])), gather(col("a"), [0, 1, 10]; null_on_oob = true))
    @test isequal(collect(r[:a]), [1, 2, missing])

    # py-polars: operations/test_gather.py::test_get_typed_index_null_on_oob_true
    # py-polars: operations/test_gather.py::test_get_typed_index_null_on_oob_false_raises
    # py-polars: operations/test_gather.py::test_get_typed_index_default_raises_out_of_bounds
    r = select(DataFrame((; value = [1, 2, 10])), get(col("value"), lit(5); null_on_oob = true))
    @test isequal(collect(r[:value]), [missing])
    two = DataFrame((; value = [10, 11]))
    @test_throws PolarsError select(two, get(col("value"), lit(5); null_on_oob = false))
    @test_throws PolarsError select(two, get(col("value"), lit(5)))

    df = DataFrame((; a = [[1, 2], missing, [1, 2, 3]]))
    by_column(i; options...) = select(with_columns(df, alias(lit(i), "idx")), Lists.get(col("a"), col("idx"); options...))[:a]
    # py-polars: operations/test_gather.py::test_list_get_null_on_oob_false_success
    @test isequal(collect(select(df, Lists.get(col("a"), 1; null_on_oob = false))[:a]), [2, missing, 2])
    @test isequal(collect(by_column(1; null_on_oob = true)), [2, missing, 2])
    # py-polars: operations/test_gather.py::test_list_get_null_on_oob_false_failure
    @test_throws PolarsError select(df, Lists.get(col("a"), 2; null_on_oob = false))
    @test_throws PolarsError by_column(2; null_on_oob = false)
    # py-polars: operations/test_gather.py::test_list_get_null_on_oob_true
    @test isequal(collect(select(df, Lists.get(col("a"), 2; null_on_oob = true))[:a]), [missing, missing, 3])
    @test isequal(collect(by_column(2; null_on_oob = true)), [missing, missing, 3])
end
