cvals(df, e) = collect(select(df, alias(e, "r"))["r"])

# py-polars: functions/as_datatype/test_concat_list.py::test_list_concat, ::test_concat_list_with_lit
# py-polars: functions/as_datatype/test_concat_list.py::test_concat_list_empty_raises, ::test_list_concat_nulls
@testset "concat_list: columns, literals, nulls" begin
    df = DataFrame((; a = [[1, 2]], b = [[3, 4, 5]]))
    for e in (concat_list(["a", "b"]), concat_list([col("a"), col("b")]))
        @test isequal(cvals(df, e), [[1, 2, 3, 4, 5]])
    end

    n = DataFrame((; a = [1, 2, 3]))
    @test isequal(cvals(n, concat_list([col("a"), lit(1)])), [[1, 1], [2, 1], [3, 1]])
    @test isequal(cvals(n, concat_list([lit(1), col("a")])), [[1, 1], [1, 2], [1, 3]])
    @test_throws PolarsError with_columns(n, concat_list(Polars.Expr[]))

    nulls = DataFrame((; a = [["a", "b"], missing, ["c", "d", "e"], missing], t = [["x"], ["y"], missing, missing]))
    @test isequal(cvals(nulls, concat_list(["a", "t"])), [["a", "b", "x"], missing, missing, missing])
end

# py-polars: functions/as_datatype/test_concat_list.py::test_datetime_broadcast_concat_list_23102
@testset "concat_list of a Datetime list literal" begin
    df = DataFrame((; timestamps = [[DateTime(2024, 1, 1)], [DateTime(2024, 1, 2)]]))
    new = DateTime(2024, 2, 1)
    for literal in (implode(lit([new])), lit([[new]]))
        r = with_columns(df, concat_list([col("timestamps"), literal]))
        @test Tables.schema(r).types == (Vector{Union{Missing, DateTime}},)
        @test isequal(collect(r["timestamps"]), [[DateTime(2024, 1, 1), new], [DateTime(2024, 1, 2), new]])
    end
end
