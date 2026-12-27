# `Lists.apply` is py-polars' `list.eval`, `Lists.agg` is `list.agg`.

le_vals(df, expr) = collect(select(df, alias(expr, "r"))["r"])
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_gather_every_13410
@testset "Lists.apply with gather_every" begin
    @test le_vals(DataFrame((; a = [[1, 2, 3], [4, 5, 6]])), Lists.apply(col("a"), gather_every(element(), 2))) ==
        [[1, 3], [4, 6]]
end

# py-polars: operations/namespaces/list/test_eval.py::test_list_agg_sum, ::test_list_agg_parametric
# py-polars: operations/namespaces/list/test_eval.py::test_list_agg_nulls_panic_26237
@testset "Lists.agg: sums of list values, nulls and masked rows" begin
    total = Base.sum(element())
    for (data, expected) in (
            ([[0, 1, 2], [1, 3, 5]], [3, 9]),
            (Union{Missing, Vector{Int}}[missing, [1, 3, 5]], [missing, 9]),
        )
        @test isequal(le_vals(DataFrame((; a = data)), Lists.agg(col("a"), total)), expected)
    end
    masked = DataFrame((; a = [[1, 2, 3], [3], [1, 3, 5]], m = [true, false, true]))
    @test isequal(le_vals(masked, Lists.agg(when(col("m"), col("a"), missing), total)), [6, missing, 9])
end
