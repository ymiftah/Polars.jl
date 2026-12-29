@testset "over curried form" begin
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [1, 2, 10, 20, 30]))

    r = collect(with_columns(lazy(df), alias(Polars.sum(col("x")) |> over("g"), "group_sum")))
    @test r[:group_sum] == [3, 3, 60, 60, 60]
end

@testset "over window options" begin
    # order_by sorts *within* each group before evaluating the windowed expr, without touching
    # the frame's own row order
    df_o = DataFrame((; g = ["a", "a", "b", "b"], t = [2, 1, 4, 3], v = [10, 20, 30, 40]))
    r_ordered = with_columns(lazy(df_o), alias(Base.first(col("v")) |> over("g"; order_by = "t"), "first_by_t"))
    r_ordered_c = collect(r_ordered)
    @test r_ordered_c[:t] == [2, 1, 4, 3] # frame's own row order is untouched
    @test r_ordered_c[:first_by_t] == [20, 20, 40, 40] # smallest-t row per group is first

    @test_throws ErrorException over(col("x"); mapping_strategy = :bogus)
end

# py-polars: operations/test_over.py::test_over_no_partition_by, ::test_over_no_partition_by_no_over
# upstream raises for `over()` with nothing at all; here that is the whole frame
@testset "over() with zero partition_by, whole frame as one group (see plans/parity/gap_closure_scope.md A1)" begin
    # An empty partition list is substituted with `lit(1)` before it reaches polars, mirroring
    # upstream's own whole-frame sentinel. That sentinel (`vec![lit(1)]`) only fires on
    # `over_with_options`'s `None` branch, not on `Some(vec![])`, so passing the empty list through
    # would reach polars-core's group-by execution with zero real keys: the `Expr` builds fine and
    # every run fails, regardless of order_by. One-or-more partition_by columns takes neither path
    # (verified separately above).
    df = DataFrame((; a = [1, 1, 2], i = [2, 1, 3]))

    r1 = collect(with_columns(lazy(df), alias(over(cum_sum(col("a"))), "b")))
    @test collect(r1[:b]) == [1, 2, 4]

    # order_by re-sorts the running computation by `i` (ascending: i=1,a=1 -> i=2,a=1 -> i=3,a=2,
    # cumsum 1,2,4) then maps back to original row order [row i=2 -> 2nd, row i=1 -> 1st, row i=3 -> 3rd]
    r2 = collect(with_columns(lazy(df), alias(over(cum_sum(col("a")); order_by = "i"), "b")))
    @test collect(r2[:b]) == [2, 1, 4]
end

# the columns of `select(df, exprs...)` as vectors
over_values(df, exprs...) = (r = select(df, exprs...); [collect(r[n]) for n in names(r)])
over_one(df, expr) = only(over_values(df, expr))
over_lists(v) = [collect(x) for x in v]
@testset "over: partition by several columns" begin
    # py-polars: operations/test_window.py::test_over_args
    df = DataFrame((; a = ["a", "a", "b"], b = [1, 2, 3], c = [3, 2, 1]))
    @test over_one(df, over(max(col("c")), "a")) == [3, 3, 1]
    @test over_one(df, over(max(col("c")), ["a", "b"])) == [3, 2, 1]
    @test over_one(df, over(max(col("c")), "a", "b")) == [3, 2, 1]
end

@testset "over: first and last, with order_by" begin
    first_by_i(; options...) = collect(
        select(DataFrame((; g = [1, 1, 1], i = [2, missing, 1], v = [1, 2, 3])), over(first(col("v")), "g"; order_by = "i", options...))[1]
    )
    @test first_by_i() == [2, 2, 2]
    @test first_by_i(; nulls_last = true) == [3, 3, 3]

    # py-polars: operations/test_over.py::test_nulls_last_over_24989
    n = missing
    lf = lazy(DataFrame((; a = [1, 1, 2], b = [4, 5, 6], c = [n, 7, 8], i = [1, n, 2])))
    firsts = suffix(over(Base.first(col(["b", "c"])), "a"; order_by = "i", nulls_last = true), "_first")
    r = collect(sort(with_columns(lf, firsts), "i"))
    for (name, expected) in (
            "a" => [1, 1, 2], "b" => [5, 4, 6], "c" => [7, n, 8], "i" => [n, 1, 2],
            "b_first" => [4, 4, 6], "c_first" => [n, n, 8],
        )
        @test isequal(collect(r[name]), expected)
    end

    # py-polars: operations/test_window.py::test_window_order_by_8662
    df = DataFrame((; g = repeat([1, 2]; inner = 4), t = [1, 2, 3, 4, 4, 1, 2, 3], x = repeat([10, 20, 30, 40], 2)))
    lag = shift(col("x"), 1)
    lag0, lag1, lag2 = over_values(
        df, alias(over(lag, "g"), "lag0"), alias(over(lag, "g"; order_by = "t"), "lag1"),
        alias(over(lag, "g"; order_by = "t", descending = true), "lag2"),
    )
    @test isequal(lag0, [n, 10, 20, 30, n, 10, 20, 30])
    @test isequal(lag1, [n, 10, 20, 30, 40, n, 20, 30])
    @test isequal(lag2, [20, 30, 40, n, n, 30, 40, 10])
end

@testset "over: mapping strategies" begin
    # py-polars: operations/test_window.py::test_mapping_strategy_scalar_matrix
    df = DataFrame((; g = [10, 10, 20], x = [1, 2, 3]))
    for (mapping_strategy, result) in
        ((:group_to_rows, [1, 2, 3]), (:join, [[1, 2], [1, 2], [3]]), (:explode, [1, 2, 3]))
        q = select(lazy(df), over(col("x"), col("g"); mapping_strategy))
        r = collect(q)
        v = collect(only(r[n] for n in names(r)))
        @test (eltype(result) <: Vector ? over_lists(v) : v) == result
        @test collect_schema(q) == collect_schema(lazy(r))
    end
end

@testset "over: a `first` over one literal key" begin
    # py-polars: operations/test_window.py::test_over_literal_or_scalar_24756
    df = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"], g = [10, 10, 20]))
    height(e, key) = (r = select(df, over(e, key)); (length(r[only(names(r))]), length(names(r))))
    for e in (Base.first(col("a")), Base.first(col("b"))), key in (lit(42), Base.first(col("g")))
        # a `select` of nothing but `first` over one literal key gives one row, upstream three. Probably due
        # to a query optimization: the eager `select` of py-polars runs without most of these.
        @test_broken height(e, key) == (3, 1)
    end
end

# py-polars: operations/test_window.py::test_order_by_sorted_keys_18943, ::test_window_order_by_8662
@testset "over ordered by several columns" begin
    df = DataFrame((; g = ["a", "a", "a", "b"], x = [1, 1, 0, 5], y = [2, 1, 9, 1], v = [1, 2, 3, 4]))
    values(order_by; options...) = collect(select(df, col("v") |> cum_sum |> over("g"; order_by, options...))["v"])
    @test values(["x", "y"]) == values([:x, :y]) == [6, 5, 3, 4]
    @test values((col("x"), -col("y"))) == values(["x"]) == values("x") == [4, 6, 3, 4]
    @test values(["x", "y"]; descending = true) == [1, 3, 6, 4]
end
