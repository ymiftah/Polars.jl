@testset "over" begin
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [1, 2, 10, 20, 30]))

    r = collect(with_columns(lazy(df), alias(over(Polars.sum(col("x")), "g"), "group_sum")))
    @test r[:group_sum] == [3, 3, 60, 60, 60]

    # Expr-valued partition columns behave the same as string column names
    r_expr = collect(with_columns(lazy(df), alias(over(Polars.sum(col("x")), col("g")), "group_sum")))
    @test r_expr[:group_sum] == r[:group_sum]

    # multi-column partition
    df2 = DataFrame((; g = ["a", "a", "b", "b"], h = ["x", "y", "x", "y"], v = [1, 2, 3, 40]))
    r2 = collect(with_columns(lazy(df2), alias(over(Polars.sum(col("v")), "g", "h"), "s")))
    @test r2[:s] == [1, 2, 3, 40] # each (g, h) pair is unique here, so the partition sum is itself

    df3 = DataFrame((; g = ["a", "a", "a"], v = [1, 2, 3]))
    r3 = collect(with_columns(lazy(df3), alias(over(Polars.sum(col("v")), "g", "g"), "s")))
    @test r3[:s] == [6, 6, 6] # duplicate partition columns collapse to the same grouping
end

@testset "over curried form" begin
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [1, 2, 10, 20, 30]))

    r = collect(with_columns(lazy(df), alias(Polars.sum(col("x")) |> over("g"), "group_sum")))
    @test r[:group_sum] == [3, 3, 60, 60, 60]

    # agrees with the non-curried form
    r_direct = collect(with_columns(lazy(df), alias(over(Polars.sum(col("x")), "g"), "group_sum")))
    @test r[:group_sum] == r_direct[:group_sum]

    # multi-column partition
    df2 = DataFrame((; g = ["a", "a", "b", "b"], h = ["x", "y", "x", "y"], v = [1, 2, 3, 40]))
    r2 = collect(with_columns(lazy(df2), alias(Polars.sum(col("v")) |> over("g", "h"), "s")))
    @test r2[:s] == [1, 2, 3, 40]

    # a bare Expr argument is not curried -- it resolves to the original over(expr, partition_by...)
    # with zero partition columns, since it's ambiguous with over's own `expr` argument. Zero
    # partition columns (and no order_by) is itself a meaningful window spec (whole frame as one
    # group), so this must still succeed, not error.
    r_bare = over(col("x"))
    @test r_bare isa Polars.Expr
end

@testset "over window options" begin
    df = DataFrame((; g = ["a", "a", "b", "b"], v = [1, 2, 3, 4]))

    # mapping_strategy=:group_to_rows (default) and :join both broadcast a scalar aggregate
    # identically -- the difference only shows for a non-aggregated expr (tested via :join below)
    r_default = with_columns(lazy(df), alias(Base.sum(col("v")) |> over("g"), "s"))
    r_group_to_rows = with_columns(
        lazy(df), alias(Base.sum(col("v")) |> over("g"; mapping_strategy = :group_to_rows), "s")
    )
    r_default_c = collect(r_default)
    r_gtr_c = collect(r_group_to_rows)
    @test r_default_c[:s] == r_gtr_c[:s] == [3, 3, 7, 7]

    # order_by sorts *within* each group before evaluating the windowed expr, without touching
    # the frame's own row order
    df_o = DataFrame((; g = ["a", "a", "b", "b"], t = [2, 1, 4, 3], v = [10, 20, 30, 40]))
    r_ordered = with_columns(lazy(df_o), alias(Base.first(col("v")) |> over("g"; order_by = "t"), "first_by_t"))
    r_ordered_c = collect(r_ordered)
    @test r_ordered_c[:t] == [2, 1, 4, 3] # frame's own row order is untouched
    @test r_ordered_c[:first_by_t] == [20, 20, 40, 40] # smallest-t row per group is first

    r_unordered = with_columns(lazy(df_o), alias(Base.first(col("v")) |> over("g"), "first"))
    @test collect(r_unordered)[:first] == [10, 10, 30, 30] # without order_by, plain row order

    # descending/nulls_last control the order_by sort direction
    r_desc = with_columns(
        lazy(df_o), alias(Base.first(col("v")) |> over("g"; order_by = "t", descending = true), "first_desc")
    )
    @test collect(r_desc)[:first_desc] == [10, 10, 30, 30] # largest-t row per group is first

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
over_lists_or_missing(v) = [ismissing(x) ? x : collect(x) for x in v]

@testset "over: partition by several columns" begin
    # py-polars: operations/test_window.py::test_over_args
    df = DataFrame((; a = ["a", "a", "b"], b = [1, 2, 3], c = [3, 2, 1]))
    @test over_one(df, over(max(col("c")), "a")) == [3, 3, 1]
    @test over_one(df, over(max(col("c")), ["a", "b"])) == [3, 2, 1]
    @test over_one(df, over(max(col("c")), "a", "b")) == [3, 2, 1]
end

@testset "over: aggregations" begin
    # py-polars: operations/test_window.py::test_std
    for T in (Float32, Float64, Int32)
        df = DataFrame((; groups = ["a", "a", "b", "b"], values = T[1, 2, 3, 4]))
        @test over_one(df, over(std(col("values")), "groups"))[1] ≈ 0.7071067690849304 rtol = 1.0e-5
        @test over_one(df, over(var(col("values")), "groups"))[1] ≈ 0.5
        @test over_one(df, over(mean(col("values")), "groups"))[1] ≈ 1.5
    end

    # py-polars: operations/test_window.py::test_issue_2529
    df = DataFrame((; cat = [0, 0, 1, 1], val1 = [0, 1, 1, 2], val2 = [0, 1, 1, 2]))
    standardize(v) = (col(v) - over(mean(col(v)), "cat")) / over(std(col(v)), "cat")
    out1, out2 = over_values(df, alias(standardize("val1"), "out1"), alias(standardize("val2"), "out2"))
    @test out1 == out2
    @test out1 ≈ [-1, 1, -1, 1] ./ sqrt(2)

    # py-polars: operations/test_window.py::test_quantile_as_window
    df = DataFrame((; group = [0, 0, 1, 1], value = [0, 1, 0, 2]))
    @test over_one(df, over(quantile(col("value"), 0.9), "group")) == [1.0, 1.0, 2.0, 2.0]

    # py-polars: operations/test_window.py::test_len_window
    @test over_one(DataFrame((; a = [1, 1, 2])), over(len(), "a")) == [2, 2, 1]

    # py-polars: operations/test_window.py::test_window_cached_keys_sorted_update_4183
    df = sort(DataFrame((; id = ["0", "0", "1"], date = [1, 2, 3])), col("id"), col("date"))
    r = select(
        df, alias(over(Base.count(col("date")), col("id")), "count"),
        alias(over(rank(col("date"); method = :ordinal), col("id")), "rank"),
    )
    @test r["count"] == [2, 2, 1] && r["rank"] == [1, 2, 1]
    @test eltype(r["count"]) == UInt32 && eltype(r["rank"]) == UInt32

    # py-polars: operations/test_over.py::test_count_over_aggregated_list_respects_inner_nulls_27031
    df = DataFrame((; g = [1, 1, 1], x = [1, 2, missing]))
    @test over_one(df, over(Base.count(cum_sum(col("x"))), "g")) == [2, 2, 2]

    # py-polars: operations/test_window.py::test_window_filtered_aggregation
    df = DataFrame((; group = ["A", "A", "B", "B"], field1 = [2, 4, 6, 8], flag = [1, 0, 1, 1]))
    @test over_one(df, over(mean(filter(col("field1"), col("flag") == 1)), "group")) == [2.0, 2.0, 7.0, 7.0]

    # py-polars: operations/test_window.py::test_window_filtered_false_15483
    df = DataFrame((; group = ["A", "A"], value = [1, 2]))
    r = select(df, over(arg_max(filter(col("value"), col("group") != "A")), "group"))
    @test isequal(collect(r["value"]), [missing, missing])
    @test nonmissingtype(eltype(r["value"])) == UInt32

    # py-polars: operations/test_window.py::test_window_21692
    df = DataFrame((; a = [1, 2, 3, 1, 2, 3], b = [4, 3, 0, 1, 2, 0], c = repeat(["first", "second"]; inner = 3)))
    keep = col("b") > 0
    corr = over_one(df, over(cor(filter(col("a"), keep), filter(col("b"), keep)), "c"))
    @test corr ≈ [-1.0, -1.0, -1.0, 1.0, 1.0, 1.0]

    # py-polars: operations/test_window.py::test_window_chunked_std_17102
    df = vstack(DataFrame((; A = [1, 1], B = [1.0, 2.0])), DataFrame((; A = [2, 2], B = [1.0, 2.0])))
    @test over_one(df, over(std(col("B")), "A")) == fill(0.7071067811865476, 4)

    # py-polars: operations/test_window.py::test_window_13173
    df = DataFrame((; color = ["yellow", "yellow"], color2 = [missing, "light"], val = ["2", "3"]))
    @test over_one(df, over(min(col("val")), ["color", "color2"])) == ["2", "3"]

    # py-polars: operations/test_window.py::test_window_17308
    df = DataFrame((; A = [1, 2], B = [3, 4], grp = ["A", "B"]))
    @test over_values(df, Base.sum(col("A")), over(Base.sum(col("B")), "grp")) == [[3, 3], [3, 4]]

    # py-polars: operations/test_window.py::test_window_10417
    q = with_columns(
        lazy(DataFrame((; a = [1], b = [1.2], c = [2.1]))),
        col("b") - over(mean(col("b")), "a"), col("c") - over(mean(col("c")), "a"),
    )
    r = collect(q)
    @test r["a"] == [1] && r["b"] == [0.0] && r["c"] == [0.0]

    # py-polars: operations/test_window.py::test_window_and_cse_10152
    q = with_columns(
        lazy(DataFrame((; a = [0.0], b = [0.0]))),
        alias(over(Base.diff(col("a")), "a") / col("a"), "a"),
        alias(over(Base.diff(col("b")), "a") / col("a"), "b"),
        alias(over(Base.diff(col("a")), "a"), "c"),
    )
    r = collect(q)
    @test names(r) == ["a", "b", "c"]
    @test all(ismissing, [only(r[n]) for n in names(r)])
end

@testset "over: broadcasting literals and nulls" begin
    # py-polars: operations/test_window.py::test_lit_window_broadcast
    @test over_one(DataFrame((; a = [1, 1, 2])), over(lit(0), "a")) == [0, 0, 0]

    # py-polars: dataframe/test_window.py::test_single_row_literal_ambiguity_8481
    df = DataFrame((; store_id = [1], cost_price = [2.0]))
    inverse = 1.0 / col("cost_price")
    r = with_columns(df, alias(over(inverse / Base.sum(inverse), "store_id"), "result"))
    @test r["store_id"] == [1] && r["cost_price"] == [2.0] && r["result"] == [1.0]

    # py-polars: operations/test_window.py::test_window_5868
    df = DataFrame((; value = [missing, 2], id = [missing, 1]))
    @test isequal(over_one(df, over(max(col("value")), "id")), [missing, 2])
    df = DataFrame((; a = [missing, 1, 2, 3, 3, 3, 4, 4]))
    total = over(Base.sum(col("a")), "a")
    @test over_one(df, total) == [0, 1, 2, 9, 9, 9, 8, 8]
    @test over_one(sort(df, col("a")), total) == [0, 1, 2, 9, 9, 9, 8, 8]
    @test over_one(drop_nulls(df), total) == [1, 2, 9, 9, 9, 8, 8]
    @test over_one(sort(drop_nulls(df), col("a")), total) == [1, 2, 9, 9, 9, 8, 8]

    # py-polars: operations/test_window.py::test_window_agg_list_null_15437
    @test isequal(over_lists(over_one(DataFrame((; a = [missing])), over(concat_list(col("a")), lit(1)))), [[missing]])

    # py-polars: operations/test_window.py::test_no_panic_on_nan_3067
    df = DataFrame((; group = repeat(["a", "b"]; inner = 3), total = [1.0, 2, 3, 4, 5, NaN]))
    @test isequal(over_one(df, over(shift(col("total"), 1), "group")), [missing, 1.0, 2.0, missing, 4.0, 5.0])

    # py-polars: operations/test_window.py::test_window_range_no_rows
    number = alias(over(int_range(0, len()), "x"), "int")
    r = with_columns(DataFrame((; x = [5, 5, 4, 4, 2, 2])), number)
    @test r["int"] == [0, 1, 0, 1, 0, 1]
    r = with_columns(DataFrame((; x = Float32[])), number)
    @test names(r) == ["x", "int"] && isempty(r["int"])
    @test collect_schema(lazy(r)).types == (Union{Missing, Float32}, Union{Missing, Int64})

    # py-polars: operations/test_window.py::test_over_literal_cum_sum_26800
    df = DataFrame((; g = [10, 10, 10, 20, 20, 10], one = fill(1, 6)))
    for e in (cum_sum(lit(1)), cum_sum(Base.first(col("one"))))
        r = with_columns(df, alias(over(e, "g"), "cum_sum"))
        @test collect(r["cum_sum"]) == fill(1, 6)
        @test nonmissingtype(eltype(r["cum_sum"])) == Int64
    end
end

@testset "over: list columns" begin
    # py-polars: operations/test_window.py::test_window_functions_list_types
    df = DataFrame((; col_int = [1, 1, 2, 2], col_list = [[1], [1], [2], [2]]))
    @test isequal(over_lists_or_missing(over_one(df, shift(col("col_list"), 1))), [missing, [1], [1], [2]])
    @test over_lists(over_one(df, shift_and_fill(col("col_list"), 1, implode(lit(Int64[]))))) == [[], [1], [1], [2]]

    # py-polars: operations/test_over.py::test_implode_explode_over_22188
    df = DataFrame((; x = repeat([1, 2, 3], 3), y = repeat([2, 3, 4]; inner = 3)))
    ones_ = flatten(implode(lit([1, 1, 1])); empty_as_null = false)
    @test over_one(df, over(col("x") * ones_, col("y"))) == repeat([1, 2, 3], 3)

    # py-polars: operations/test_window.py::test_window_implode_explode
    squares = col("x") * flatten(implode(col("x")); empty_as_null = false)
    @test over_one(df, over(squares, col("y"))) == repeat([1, 4, 9], 3)

    # py-polars: operations/test_over.py::test_implode_in_over_22188
    df = DataFrame((; x = [[1], [2], [3]], y = [2, 3, 4]))
    @test over_lists(over_one(df, over(Lists.union(col("x"), implode(lit([1]))), col("y")))) == [[1], [2, 1], [3, 1]]

    # py-polars: operations/test_over.py::test_over_explode_22770
    df = DataFrame((; x = [[1.0], [2.0]], idx = [1, 2]))
    e = over(flatten(col("x"); empty_as_null = false), "idx"; mapping_strategy = :join)
    plain = over_lists(over_one(df, Lists.diff(col("x"))))
    @test isequal(plain, [[missing], [missing]])
    @test isequal(over_lists(over_one(df, Lists.diff(e))), plain)

    # py-polars: operations/test_over.py::test_implode_explode_list_over_24616
    for x in ([1, 2, 3], [[11, 12], [21], [31]])
        exploded = flatten(implode(col("x")); empty_as_null = false)
        same(r) = collect(r["x"]) == x
        df = DataFrame((; x))
        @test same(collect(select(lazy(df), over(exploded, lit(1)))))
        @test same(collect(select(lazy(df), over(col("x"), lit(1)))))
        df = DataFrame((; g = [10, 10, 20], x))
        @test same(collect(with_columns(lazy(df), over(exploded, "g"))))
        @test same(collect(with_columns(lazy(df), over(col("x"), "g"))))
    end
end

@testset "over: replace_strict" begin
    # py-polars: operations/test_over.py::test_over_replace_strict_22870
    df = DataFrame((; cat = ["a", "b", "a", "a", "b"], a = ["a", "b", "c", "d", "e"], b = [102, 100, 101, 109, 110]))
    for replaced in (
            replace_strict(col("cat"), lit(["a", "b", "c"]), lit([102, 100, 101]); default = -1),
            replace_strict(col("cat"), col("a"), col("b"); default = -1),
        )
        q = select(lazy(df), alias(replaced, "val"), alias(over(replaced, "cat"), "val_over"))
        r = collect(q)
        @test r["val"] == r["val_over"] == [102, 100, 102, 102, 100]
    end
end

@testset "over: first and last, with order_by" begin
    # py-polars: operations/test_over.py::test_first_last_over
    n = missing
    df = DataFrame((; a = repeat([1, 2]; inner = 4), b = Union{Missing, Int32}[1, 2, 3, n, n, 4, 5, 6]))
    for (e, expected) in (
            (Base.first(col("b")), [1, 1, 1, 1, n, n, n, n]),
            (Base.first(drop_nulls(col("b"))), [1, 1, 1, 1, 4, 4, 4, 4]),
            (Base.last(col("b")), [n, n, n, n, 6, 6, 6, 6]),
            (Base.last(drop_nulls(col("b"))), [3, 3, 3, 3, 6, 6, 6, 6]),
        )
        r = select(df, over(e, "a"))
        @test isequal(collect(r["b"]), expected)
        @test nonmissingtype(eltype(r["b"])) == Int32
    end

    # py-polars: operations/test_over.py::test_nulls_last_over_24989
    lf = lazy(DataFrame((; a = [1, 1, 2], b = [4, 5, 6], c = [n, 7, 8], i = [1, n, 2])))
    firsts = suffix(over(Base.first(col(["b", "c"])), "a"; order_by = "i", nulls_last = true), "_first")
    r = collect(sort(with_columns(lf, firsts), "i"))
    for (name, expected) in (
            "a" => [1, 1, 2], "b" => [5, 4, 6], "c" => [7, n, 8], "i" => [n, 1, 2],
            "b_first" => [4, 4, 6], "c_first" => [n, n, 8],
        )
        @test isequal(collect(r[name]), expected)
    end

    # py-polars: operations/test_over.py::test_over_order_by_descending_nulls_agg_context
    df = DataFrame((; g = ["a", "a", "a"], v = [1, 2, 3], d = [1, n, 2]))
    e = over(cum_sum(col("v")), "g"; order_by = "d", descending = true)
    r = collect(agg(group_by(lazy(df), "g"), alias(e, "v")))
    @test collect(only(r["v"])) == [6, 2, 5]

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

    # py-polars: operations/test_window.py::test_order_by_sorted_keys_18943
    df = DataFrame((; g = [1, 1, 1, 1], t = [4, 3, 2, 1], x = [10, 20, 30, 40]))
    e = over(cum_sum(col("x")), "g"; order_by = "t")
    @test over_one(df, e) == [100, 90, 70, 40]
    @test over_one(sort(df, col("g")), e) == [100, 90, 70, 40]
end

@testset "over: mapping strategies keep the row order" begin
    # py-polars: operations/test_window.py::test_window_function_cache
    df = DataFrame((; groups = ["A", "A", "B", "B", "B"], values = collect(0:4)))
    v = col("values")
    list, flat, reversed = over_values(
        df, alias(over(v, "groups"; mapping_strategy = :join), "list"),
        alias(over(v, "groups"; mapping_strategy = :explode), "flat"),
        alias(over(Base.reverse(v), "groups"; mapping_strategy = :explode), "reversed"),
    )
    @test over_lists(list) == [[0, 1], [0, 1], [2, 3, 4], [2, 3, 4], [2, 3, 4]]
    @test flat == [0, 1, 2, 3, 4]
    @test reversed == [1, 0, 4, 3, 2]

    # py-polars: operations/test_window.py::test_window_22006
    df = DataFrame((; a = [1, 1, 2, 2], b = [1, 2, 3, 4]))
    c = alias(over(col("b"), "a"; mapping_strategy = :join), "c")
    full, empty = select(df, c), select(head(df, 0), c)
    @test over_lists(collect(full["c"])) == [[1, 2], [1, 2], [3, 4], [3, 4]]
    @test isempty(empty["c"])
    @test collect_schema(lazy(full)) == collect_schema(lazy(empty))

    # py-polars: operations/test_window.py::test_window_function_implode_contention_8536
    df = DataFrame(
        (;
            policy = ["a", "b", "c", "c", "d", "d", "d", "d", "e", "e"],
            memo = ["LE", "RM", "", "", "", "LE", "", "", "", "RM"],
        )
    )
    memos = over(col("memo"), "policy"; mapping_strategy = :join)
    found = over_one(df, is_in(lit("LE"), memos) | is_in(lit("RM"), memos))
    @test found == [true, true, false, false, true, true, true, true, true, true]

    # py-polars: operations/test_window.py::test_cached_windows_sync_8803
    df = DataFrame((; id = [4, 5, 4, 6, 4, 5], is_valid = [true, false, false, false, false, false]))
    a, b = over_values(
        df, alias(over(is_in(lit(true), implode(col("is_valid"))), "id"), "a"),
        alias(over(Base.sum(col("is_valid")) > 0, "id"), "b"),
    )
    @test a == b == [true, false, true, false, true, false]
end

@testset "over: mapping strategy by expression shape" begin
    # py-polars: operations/test_window.py::test_mapping_strategy_scalar_matrix
    df = DataFrame((; g = [10, 10, 20], x = [1, 2, 3], y = [4, 5, 6]))
    x, y = col("x"), col("y")
    # results of :group_to_rows, :join and :explode; `nothing` raises
    cases = [
        (x, [1, 2, 3], [[1, 2], [1, 2], [3]], [1, 2, 3]),
        (Base.reverse(x), [2, 1, 3], [[2, 1], [2, 1], [3]], [2, 1, 3]),
        (Base.first(x), [1, 1, 3], [1, 1, 3], [1, 3]),
        (implode(x), [[1, 2], [1, 2], [3]], [[1, 2], [1, 2], [3]], [[1, 2], [3]]),
        (Base.first(x) + y, [5, 6, 9], [[5, 6], [5, 6], [9]], [5, 6, 9]),
        (x + Base.first(y), [5, 6, 9], [[5, 6], [5, 6], [9]], [5, 6, 9]),
        (head(x, 1), nothing, [[1], [1], [3]], [1, 3]),
        (gather(x, lit([0, 0])), nothing, [[1, 1], [1, 1], [3, 3]], [1, 1, 3, 3]),
        (Base.reverse(implode(x)), [[1, 2], [1, 2], [3]], [[1, 2], [1, 2], [3]], [[1, 2], [3]]),
    ]
    for (e, expected...) in cases, (mapping_strategy, result) in zip((:group_to_rows, :join, :explode), expected)
        q = select(lazy(df), over(e, col("g"); mapping_strategy))
        if result === nothing
            @test_throws PolarsError collect(q)
        else
            r = collect(q)
            v = collect(only(r[n] for n in names(r)))
            @test (eltype(result) <: Vector ? over_lists(v) : v) == result
            @test collect_schema(q) == collect_schema(lazy(r))
        end
    end

    # py-polars: operations/test_window.py::test_aggregate_gather_over_dtype_24632
    df = DataFrame((; x = [1, 2, 3]))
    for mapping_strategy in (:group_to_rows, :join, :explode), e in (Base.sum(col("x")), implode(col("x")))
        q = select(lazy(df), over(gather(e, lit([0, 0, 0])), lit(1); mapping_strategy))
        @test collect_schema(q) == collect_schema(lazy(collect(q)))
    end

    # py-polars: operations/test_window.py::test_shape_mismatch
    df = DataFrame((; g = [10, 10, 20], x = [1, 2, 3]))
    for e in (head(x, 0), head(x, 1), gather(x, lit(Int64[])), gather(x, lit([0])), gather(x, lit([0, 0])))
        @test_throws PolarsError select(df, over(e, col("g")))
    end

    # py-polars: operations/test_window.py::test_shape_mismatch_group_by_unique_slice
    df = DataFrame((; x = [true, true, false], t = [1, 1, 3]))
    @test_throws PolarsError select(df, over(Base.unique(col("t")), rle_id(col("x"))))
end

@testset "over: when/then and filters" begin
    # py-polars: operations/test_window.py::test_nested_aggregation_window_expression
    n = missing
    x = [1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 2, 13, 4, 15, 6, n, n, 19]
    df = DataFrame((; x, y = [fill(0, 9); fill(1, 9)]))
    r = with_columns(df, alias(over(when(col("x") >= quantile(col("x"), 0.1), 1, lit(missing)), "y"), "foo"))
    @test isequal(collect(r["foo"]), [n, 1, 1, 1, 1, 1, 1, 1, 1, 1, n, 1, 1, 1, 1, n, n, 1])
    @test nonmissingtype(eltype(r["foo"])) == Int32

    # py-polars: operations/test_window.py::test_when_then_over_22478
    lf = lazy(DataFrame((; x = [true, true, false, true, true, true, false], t = collect(1:7))))
    duration = when(col("x"), Base.last(col("t")) - Base.first(col("t")), lit(0))
    q = with_columns(lf, alias(over(duration, rle_id(col("x"))), "duration"))
    @test collect_schema(q).types == (Union{Missing, Bool}, Union{Missing, Int64}, Union{Missing, Int64})
    @test collect(q)["duration"] == [1, 1, 0, 2, 2, 2, 0]
    too_long = when(lit(fill(true, 99)), Base.sum(col("key")), lit(missing))
    q = with_columns(lazy(DataFrame((; key = [1, 1, 2, 2, 2]))), alias(over(too_long, "key"), "out"))
    @test_throws PolarsError collect(q)

    # py-polars: operations/test_window.py::test_clear_cache_on_stacked_filters_24806
    predicate = over(col("x") > 1, lit(9))
    r = collect(filter(filter(lazy(DataFrame((; x = [1, 2]))), predicate), predicate))
    @test r["x"] == [2]

    # py-polars: operations/test_window.py::test_windows_not_cached
    lf = lazy(DataFrame((; key = ["a", "a", "b", "b"], val = [2, 2, 1, 3])))
    previous = over(shift(col("val"), 1), "key")
    q = filter(lf, (over(cum_count(col("key")), "key") == 1) | is_not_null(previous) | (col("val") != previous))
    @test all(1:100) do _
        r = collect(q)
        r["key"] == ["a", "a", "b", "b"] && r["val"] == [2, 2, 1, 3]
    end

    # py-polars: operations/test_window.py::test_sorted_window_expression
    df = DataFrame((; a = [3, 1, 4, 1, 5, 9, 2, 6, 5, 3], b = [1, 0, 1, 0, 2, 2, 1, 0, 2, 1]))
    computed = alias(over(col("a") + col("b"), "b"), "computed")
    for r in (sort(with_columns(df, computed), col("b")), with_columns(sort(df, col("b")), computed))
        @test r["computed"] == [1, 1, 6, 4, 5, 3, 4, 7, 11, 7]
    end

    # py-polars: operations/test_window.py::test_cumulative_eval_window_functions
    # there is no `cumulative_eval`: the running maximum is `cum_max`
    df = DataFrame((; group = [0, 0, 0, 1, 1, 1], val = [20, 40, 30, 2, 4, 3]))
    @test over_one(df, over(cum_max(col("val")), "group")) == [20, 40, 40, 2, 4, 4]

    # py-polars: operations/test_window.py::test_nested_window_keys
    df = DataFrame((; x = [1], y = ["two"]))
    for key in (implode(as_struct(col("x"))), as_struct(col("x")))
        @test over_one(df, over(Base.first(col("y")), key)) == ["two"]
    end
end

@testset "over: the same partition key twice" begin
    # py-polars: operations/test_over.py::test_over_duplicate_name_27443
    df = DataFrame((; g = [10, 10, 20], a = [1, 2, 3], s = ["a", "b", "c"]))
    g = col("g")
    plain(v) = collect(v)
    for (e, expected) in (
            (col("a"), [1, 2, 3]), (Base.reverse(col("a")), [2, 1, 3]), (lit(1), [1, 1, 1]),
            (lit("f"), ["f", "f", "f"]), (implode(lit([1])), [[1], [1], [1]]), (mean(col("a")), [1.5, 1.5, 3.0]),
            (Base.first(col("s")), ["a", "a", "c"]), (implode(col("a")), [[1, 2], [1, 2], [3]]),
        )
        for r in (select(df, over(e, g, g)), select(df, over(e, g)))
            v = plain(r[only(names(r))])
            @test (eltype(expected) <: Vector ? over_lists(v) : v) == expected
        end
    end
end

@testset "over: literal or scalar partition keys" begin
    # py-polars: operations/test_window.py::test_over_literal_or_scalar_24756
    df = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"], g = [10, 10, 20], h = [10, 10, 20]))
    keys = [
        [lit(42)], [col("g")], [Base.first(col("g"))], [col("g"), lit(42)], [lit(42), col("g")],
        [col("g"), col("h")], [Base.first(col("g")), col("h")],
    ]
    height(e, key) = (r = select(df, over(e, key...)); (length(r[only(names(r))]), length(names(r))))
    for e in (col("a"), col("b")), key in keys
        @test height(e, key) == (3, 1)
    end
    for e in (Base.first(col("a")), Base.first(col("b"))), (i, key) in enumerate(keys)
        if i in (1, 3)
            # a `select` of nothing but `first` over one literal key gives one row, upstream three. Probably due
            # to a query optimization: the eager `select` of py-polars runs without most of these.
            @test_broken height(e, key) == (3, 1)
        else
            @test height(e, key) == (3, 1)
        end
    end
end

@testset "over: quantile of temporal columns" begin
    # py-polars: operations/test_window.py::test_quantile_as_window_date
    # py-polars: operations/test_window.py::test_quantile_as_window_datetime
    # py-polars: operations/test_window.py::test_quantile_as_window_duration
    # py-polars: operations/test_window.py::test_quantile_as_window_time
    df = DataFrame(
        (;
            group = repeat([1, 2]; inner = 4), date = [Date(2025, 1, x) for x in 1:8],
            datetime = [DateTime(2025, 1, x) for x in 1:8], duration = [Day(x) for x in 1:8],
            time = [Dates.Time(x) for x in 1:8],
        )
    )
    methods = (:nearest, :higher, :lower, :linear)
    quantiles(data) = [alias(over(quantile(data, 0.5; method), "group"), String(method)) for method in methods]
    per_group(x, y) = [fill(x, 4); fill(y, 4)]
    # the four methods, for days `d` and `d + 4` of January
    expected(f) = [per_group(f(d), f(d + 4)) for d in (3, 3, 2, 2.5)]
    day(d) = DateTime(2025, 1, 1) + Millisecond(round(Int, (d - 1) * 86_400_000))

    q = select(lazy(df), quantiles(col("date")))
    @test all(==(Union{Missing, DateTime}), collect_schema(q).types)
    r = collect(q)
    @test [collect(r[String(m)]) for m in methods] == expected(day)

    for time_unit in (:ms, :us, :ns)
        per_ms = Dict(:ms => 1, :us => 1_000, :ns => 1_000_000)[time_unit]
        for time_zone in (nothing, "Asia/Tokyo")
            value = cast_datetime(col("datetime"); time_unit)
            time_zone === nothing || (value = Dt.replace_time_zone(value, time_zone))
            data = select(df, col("group"), alias(value, "value"))
            q = select(lazy(data), quantiles(col("value")))
            @test all(==(collect_schema(lazy(data)).types[2]), collect_schema(q).types)
            r = collect(select(q, [cast(col(String(m)), Int64) for m in methods]...))
            # Tokyo is UTC+9
            utc(d) = day(d) - (time_zone === nothing ? Hour(0) : Hour(9))
            physical(d) = Dates.value(utc(d) - DateTime(1970)) * per_ms
            @test [collect(r[String(m)]) for m in methods] == expected(physical)
        end

        data = select(df, col("group"), alias(cast_duration(col("duration"); time_unit), "value"))
        q = select(lazy(data), quantiles(col("value")))
        @test all(==(collect_schema(lazy(data)).types[2]), collect_schema(q).types)
        r = collect(q)
        @test [collect(r[String(m)]) for m in methods] ==
            expected(d -> Millisecond(round(Int, d * 86_400_000)))
    end

    q = select(lazy(df), quantiles(col("time")))
    @test all(==(Union{Missing, Dates.Time}), collect_schema(q).types)
    r = collect(q)
    @test [collect(r[String(m)]) for m in methods] ==
        expected(h -> Dates.Time(floor(Int, h), h == floor(h) ? 0 : 30))
end
