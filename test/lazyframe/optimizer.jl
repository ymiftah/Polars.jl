# Results of queries that upstream's optimizer rewrites: common subexpressions and subplans, slice
# pushdown, order observability and sort collapse.

_opt_cols(df::DataFrame) = NamedTuple(Symbol(n) => collect(df[n]) for n in names(df))
_opt_cols(lf::Polars.LazyFrame) = _opt_cols(collect(lf))
_opt_types(df) = [nonmissingtype(eltype(df[n])) for n in names(df)]
_opt_count(plan, needle) = length(findall(needle, plan))
_opt_at(plan, needle) = first(findfirst(needle, plan))

@testset "common subplans: joins and unions" begin
    # py-polars: lazyframe/test_cse.py::test_cse_rename_cross_join_5405
    right = lazy(DataFrame((; A = [1, 2], B = [3, 4], D = [5, 6])))
    left = crossjoin(lazy(DataFrame((; C = [3, 4]))), select(right, col("A")))
    out = collect(leftjoin(left, rename(right, "B" => "C"), ["A", "C"]))
    @test isequal(
        _opt_cols(sort(out, "C", "A")),
        (; C = [3, 3, 4, 4], A = [1, 2, 1, 2], D = [5, missing, missing, 6]),
    )

    # py-polars: lazyframe/test_cse.py::test_union_duplicates
    empty = lazy(DataFrame((;)))
    ids = [m[1] for m in eachmatch(r"CACHE\[id: (.*)\]", explain(concat([empty for _ in 1:10])))]
    @test length(ids) == 10
    @test length(unique(ids)) == 1

    # py-polars: lazyframe/test_cse.py::test_cse_9630
    lf1 = lazy(DataFrame((; key = [1], x = [1])))
    lf2 = lazy(DataFrame((; key = [1], y = [2])))
    joined = innerjoin(lf1, lf2, "key")
    sections = agg(
        group_by(
            concat(
                [
                    select(lf1, col("key"), alias(col("x"), "value")),
                    select(joined, col("key"), alias(col("y"), "value")),
                ]
            ), "key"
        ), col("value")
    )
    q = leftjoin(innerjoin(sections, lf1, "key"), innerjoin(sections, lf2, "key"), "key")
    @test isequal(
        _opt_cols(q), (; key = [1], value = [[1, 2]], x = [1], value_right = [[1, 2]], y = [2])
    )

    # py-polars: lazyframe/test_cse.py::test_cse_schema_6081
    df = lazy(
        DataFrame(
            (; date = [Date(2022, 12, 12), Date(2022, 12, 12), Date(2022, 12, 13)], id = [1, 1, 5], value = [1, 2, 2])
        )
    )
    mins = agg(group_by(df, "date", "id"), alias(min(col("value")), "min_value"))
    out = collect(leftjoin(df, mins, ["date", "id"]))
    @test isequal(
        _opt_cols(sort(out, "date", "value")),
        (;
            date = [Date(2022, 12, 12), Date(2022, 12, 12), Date(2022, 12, 13)], id = [1, 1, 5],
            value = [1, 2, 2], min_value = [1, 1, 2],
        ),
    )

    # py-polars: lazyframe/test_cse.py::test_cse_15536
    data = filter(lazy(DataFrame((; a = collect(0:9)))), col("a") >= 5)
    q = concat(
        [
            filter(data, lit(true) & (col("a") == 6) | (col("a") == 9)),
            filter(data, lit(true) & (col("a") == 7) | (col("a") == 8)),
        ]
    )
    @test _opt_cols(q) == (; a = [6, 9, 7, 8])

    # py-polars: lazyframe/test_cse.py::test_cse_15548
    ldf = lazy(DataFrame((; a = [1, 2, 3])))
    @test _opt_cols(concat([ldf, cache(filter(ldf, col("a") == 1))])) == (; a = [1, 2, 3, 1])

    # py-polars: lazyframe/test_cse.py::test_cse_predicate_self_join
    y = lazy(DataFrame((; a = [1], b = [2], y = [3])))
    xf = select(filter(y, col("y") == 2), col("a"), col("b"))
    q = select(leftjoin(y, xf, ["a", "b"]), col("a"), col("b"))
    @test occursin("CACHE[", explain(q))
    @test isequal(_opt_cols(q), (; a = [1], b = [2]))

    # py-polars: lazyframe/test_cse.py::test_cse_manual_cache_15688
    df = lazy(DataFrame((; a = [1, 2, 3, 1, 2, 3], b = fill(1, 6), id = [1, 1, 1, 2, 2, 2])))
    df1 = semijoin(filter(df, col("id") == 1), filter(df, col("id") == 2), ["a", "b"])
    df2 = cache(semijoin(filter(df, col("id") == 1), df1, ["a", "b"]))
    res = agg(group_by(df2, "b"), sum(col("*")))
    @test _opt_cols(with_columns(cache(res), alias(lit(1), "foo"))) ==
        (; b = [1], a = [6], id = [3], foo = [1])

    # py-polars: lazyframe/test_cse.py::test_cse_drop_nulls_15795
    A = lazy(DataFrame((; X = [1])))
    B = filter(lazy(DataFrame((; X = [1], Y = [0]))), is_not_null(col("Y")))
    C = select(innerjoin(A, B, "X"), col("X"))
    @test _opt_cols(innerjoin(C, select(B, col("X")), "X")) == (; X = [1])

    # py-polars: lazyframe/test_cse.py::test_cse_no_projection_15980
    df = lazy(DataFrame((; x = ["a"], y = [1])))
    df = concat([with_columns(df, col("y") + n) for n in 0:1])
    @test _opt_cols(select(filter(df, col("x") == lit("a")), col("x"))) == (; x = ["a", "a"])

    # py-polars: lazyframe/test_cse.py::test_cse_union_19227
    lf = lazy(DataFrame((; A = [1], B = [2])))
    lf_1 = select(lf, alias(col("A"), "C"), col("B"))
    lf_2 = select(lf, alias(col("A"), "C"), alias(col("B"), "A"))
    cab = [col("C"), col("A"), col("B")]
    direct = select(innerjoin(lf_2, lf, "A"), cab)
    indirect = select(innerjoin(lf_1, direct, ["C", "B"]), cab)
    out = collect(concat([direct, indirect]))
    @test names(out) == ["C", "A", "B"]
    @test all(==(Int64), _opt_types(out))

    # py-polars: lazyframe/test_cse.py::test_cse_cache_leakage_22339
    lf1 = lazy(DataFrame((; x = [true, true])))
    lf2 = lazy(DataFrame((; x = [true, true, true])))
    b = filter(lf1, over(!col("x"), lit(1)))
    c = filter(lf2, over(!col("x"), lit(1)))
    out = collect(concat([innerjoin(lf1, b, "x"), innerjoin(b, c, "x"), innerjoin(lf1, c, "x")]))
    @test names(out) == ["x"]
    @test isempty(out["x"])

    # py-polars: lazyframe/test_cse.py::test_cpse_predicates_25030
    df = lazy(DataFrame((; key = [1, 2, 2], x = [6, 2, 3], y = [0, 1, 4])))
    q1 = filter(agg(group_by(df, "key"), alias(len(), "len")), col("len") > 1)
    q3 = innerjoin(q1, filter(df, col("x") > col("y")), "key")
    q4 = innerjoin(agg(group_by(q3, "key"), alias(len(), "len")), q3, "key")
    out = collect(q4)
    @test _opt_cols(out) == (; key = [2], len = [1], len_right = [2], x = [2], y = [1])
    @test _opt_types(out) == [Int64, UInt32, UInt32, Int64, Int64]

    # py-polars: lazyframe/test_cse.py::test_asof_join_25699
    df = lazy(DataFrame((; a = [10], b = [10])))
    df = with_columns(with_columns(df, col("a")), col("b"))
    @test isequal(_opt_cols(join_asof(df, df, "b")), (; a = [10], b = [10], a_right = [10]))

    # py-polars: lazyframe/test_cse.py::test_cspe_recursive_24744
    df_a = lazy(DataFrame((; x = UInt32[0, 1, 2, 3])))
    function convoluted(left, right)
        left = with_columns(left, alias(col("x"), "index"))
        joined = innerjoin(left, right, "x")
        return drop(innerjoin(left, joined, ["index", "x"]), "index")
    end
    j3 = sort(convoluted(convoluted(convoluted(df_a, df_a), df_a), df_a), "x")
    @test _opt_cols(j3) == (; x = [0, 1, 2, 3])
end

@testset "common subplans: caches and predicates" begin
    # py-polars: lazyframe/test_cse.py::test_multiplex_predicate_pushdown
    dir = mktempdir()
    sink_parquet(lazy(DataFrame((; a = [1, 1, 2, 2], b = [1, 2, 3, 4]))), PartitionByKey(dir; by = "a"))
    scan = select(filter(scan_parquet(dir; hive_partitioning = true), col("a") == 1), col("b"))
    @test occursin("SELECTION: col(\"a\") == 1", explain(concat([scan, scan])))
    @test _opt_cols(concat([scan, scan])) == (; b = [1, 2, 1, 2])

    # py-polars: lazyframe/test_cse.py::test_cse_preferred_over_slice
    path = write_temp_csv(DataFrame((; a = collect(1:20))))
    ldf = scan_csv(path)
    q = innerjoin(slice(ldf, 0, 5), slice(ldf, 6, 5), "a")
    @test occursin("CACHE[id:", explain(q))
    @test isempty(collect(q)["a"])

    # py-polars: lazyframe/test_cse.py::test_cspe_projection_between_filter_and_cache_26916
    cols = (;
        VendorID = [1, 1, 2, 2, 2], total_amount = [10.0, 20.0, 30.0, 40.0, 50.0],
        passenger_count = [1, 2, 1, 3, 2],
    )
    lf = lazy(DataFrame(cols))
    g1 = agg(group_by(lf, "VendorID"), mean(col("total_amount")))
    g2 = agg(group_by(lf, "VendorID"), mean(col("passenger_count")))
    q = filter(innerjoin(g1, g2, "VendorID"), col("VendorID") == 1)
    @test _opt_cols(q) == (; VendorID = [1], total_amount = [15.0], passenger_count = [1.5])

    # py-polars: lazyframe/test_cse.py::test_cspe_projection_between_filter_and_cache_drop_filter_column
    lf = lazy(DataFrame((; cols..., var"true" = fill(true, 5))))
    g1 = agg(group_by(filter(lf, col("true")), "VendorID"), mean(col("total_amount")))
    g2 = agg(group_by(lf, "VendorID"), mean(col("passenger_count")))
    q = innerjoin(g1, g2, "VendorID")
    plan = explain(q)
    @test _opt_at(plan, "LEFT PLAN ON") < _opt_at(plan, "simple π 2/2 [\"VendorID\", \"total_amount\"]") <
        _opt_at(plan, "RIGHT PLAN ON")
    @test _opt_cols(sort(q, "VendorID")) ==
        (; VendorID = [1, 2], total_amount = [15.0, 40.0], passenger_count = [1.5, 2.0])

    # py-polars: lazyframe/test_cse.py::test_cspe_create_nested_caches
    # Upstream's nested case needs POLARS_ALLOW_NESTED_CSPE, which polars only reads when it is loaded.
    lf = lazy(DataFrame((; a = [0, 1, 2])))
    lf1 = select(lf, col("a") + 1)
    lf2 = concat([lf1, lf1])
    q = concat([lf2, lf2, lazy(DataFrame((; a = [0, 1, 2])))])
    lines = [strip(l) for l in split(explain(q), '\n') if occursin("CACHE", l)]
    @test length(lines) == 2 && allequal(lines)
    @test _opt_cols(q) == (; a = [repeat([1, 2, 3], 4); 0; 1; 2])

    # py-polars: lazyframe/test_cse.py::test_cse_is_in_large_haystack_27556
    lf = lazy(DataFrame((; i = [0, 1, 2])))
    padding = fill(99, 1003)
    for haystack in (identity, v -> implode(lit(v)))
        q = concat(
            [
                filter(lf, is_in(col("i"), haystack([padding; 0]))),
                filter(lf, is_in(col("i"), haystack([padding; 1]))),
            ]
        )
        @test _opt_cols(q) == (; i = [0, 1])
    end

    # py-polars: lazyframe/test_cse.py::test_cse_projection_pushdown_27569
    lf = lazy(DataFrame((; a = [1], b = [1])))
    q = concat(
        [filter(select(lf, exprs...), lit(true)) for exprs in ([col("a")], [col("b")], [col("a"), col("b")])];
        how = :diagonal,
    )
    @test isequal(_opt_cols(q), (; a = [1, missing, 1], b = [missing, 1, 1]))

    # py-polars: lazyframe/test_cse.py::test_cse_existing_predicate_at_scan_27748
    path = write_temp_csv(DataFrame((; x = [true, false], y0 = [false, false], y1 = [true, true])))
    base = with_columns(scan_csv(path), alias(!col("x"), "x_not"))
    q = concat([filter(base, col("x_not") & col(y)) for y in ("y0", "y0", "y1")])
    plan = explain(q)
    @test _opt_count(plan, "SELECTION: col(\"y0\")") == 1
    @test _opt_count(plan, "SELECTION: col(\"y1\")") == 1
    @test _opt_count(plan, "CACHE[") == 2
    @test _opt_cols(q) == (; x = [false], y0 = [false], y1 = [true], x_not = [true])

    # py-polars: lazyframe/test_cse.py::test_projection_pushdown_cache_node_inputs_point_to_same_node_28279
    base = lazy(
        DataFrame(
            (; symbol = repeat(["s1", "s2"], 3), price = Float64.(0:5), function_code = [iseven(i) ? 83 : 66 for i in 0:5])
        )
    )
    orders = filter(base, col("function_code") == 66)
    doubled = col("price") * 2
    A = agg(
        group_by(orders, "symbol"), alias(sum(doubled), "a_total"),
        alias(sum(filter(doubled, col("price") > 3)), "a_0"),
    )
    B = agg(group_by(orders, "symbol"), alias(count(col("price")), "b_count"))
    q = select(outerjoin(A, B, "symbol"), col("symbol"), alias(col("a_0") / col("a_total"), "r1"))
    out = collect(q)
    @test collect(out["symbol"]) == ["s2"]
    @test only(out["r1"]) ≈ 10 / 18

    # py-polars: lazyframe/test_cse.py::test_projection_pushdown_cache_node_inputs_point_to_same_node_28367
    df = lazy(DataFrame((; x = [1, 2])))
    q1 = with_columns(df, alias(col("x"), "y"))
    q2 = with_columns(q1, alias(coalesce(min(col("x")), min(col("x"))), "z"))
    q4 = filter(innerjoin(innerjoin(q1, select(q2, col("x"), col("z")), "x"), q1, "x"), is_not_null(col("z")))
    @test _opt_cols(select(q4, min(col("x")))) == (; x = [1])

    # py-polars: lazyframe/test_cse.py::test_csee_height_mismatch_28364
    path = joinpath(mktempdir(), "h.arrow")
    sink_ipc(lazy(DataFrame((; x = [1, 2]))), path; record_batch_size = 1)
    df = scan_ipc(path)
    q1 = with_columns(df, alias(coalesce(min(col("x")), min(col("x"))), "z"))
    @test _opt_cols(sort(collect(innerjoin(df, q1, "x")), "x")) == (; x = [1, 2], z = [1, 1])

    # The plans keep, lose or half-push the shared subplan; the rows must be the same as when each
    # branch is collected on its own.
    base = lazy(DataFrame((; foo = [1, 2, 3, 4, 5], bar = [6, 7, 8, 9, 10])))
    common = with_columns(base, col("foo") * 2)
    on_foo = [filter(common, col("foo") * 2 > 4), filter(common, col("foo") * 2 < 8)]
    on_bar = [filter(common, col("bar") * 2 > 4), filter(common, col("bar") * 2 < 8)]
    # py-polars: lazyframe/test_cse.py::test_cspe_with_non_pushable_filters_19479
    q = concat(on_foo)
    @test _opt_count(explain(q), "CACHE[id:") == 2
    @test _opt_cols(q) == (; foo = [4, 6, 8, 10, 2], bar = [7, 8, 9, 10, 6])
    # py-polars: lazyframe/test_cse.py::test_cspe_with_pushable_filters_19479
    q = concat(on_bar)
    @test !occursin("CACHE[id:", explain(q))
    @test _opt_cols(q) == (; foo = [2, 4, 6, 8, 10], bar = [6, 7, 8, 9, 10])
    # py-polars: lazyframe/test_cse.py::test_cspe_with_mixed_filters_19479
    q = concat([on_foo; on_bar])
    @test _opt_count(explain(q), "CACHE[id:") == 4
    @test _opt_cols(q) == (;
        foo = [4, 6, 8, 10, 2, 2, 4, 6, 8, 10], bar = [7, 8, 9, 10, 6, 6, 7, 8, 9, 10],
    )
    # py-polars: lazyframe/test_cse.py::test_cspe_with_pushable_filters_scan_19479
    scan = scan_parquet(write_temp_parquet(DataFrame((; foo = [1, 2, 3, 4, 5], bar = [6, 7, 8, 9, 10]))))
    q = concat([filter(scan, col("foo") > 4), filter(scan, col("foo") < 8)])
    @test !occursin("CACHE[id:", explain(q))
    @test _opt_cols(q) == (; foo = [5, 1, 2, 3, 4, 5], bar = [10, 6, 7, 8, 9, 10])
end

@testset "common subexpressions" begin
    # py-polars: lazyframe/test_cse.py::test_cse_with_struct_expr_11116
    df = lazy(DataFrame((; s = [(a = 1, b = 4)], c = [3])))
    field(name) = Structs.field_by_name(col("s"), name)
    out = collect(
        with_columns(
            df, alias(field("a"), "s_a"), alias(field("b"), "s_b"),
            alias((field("a") <= col("c")) & (field("b") > col("c")), "c_between_a_and_b"),
        )
    )
    @test names(out) == ["s", "c", "s_a", "s_b", "c_between_a_and_b"]
    @test isequal(collect(out["s"]), [(a = 1, b = 4)])
    @test (collect(out["s_a"]), collect(out["s_b"]), collect(out["c_between_a_and_b"])) == ([1], [4], [true])

    # py-polars: lazyframe/test_cse.py::test_schema_row_index_cse
    path = joinpath(mktempdir(), "a.csv")
    write(path, "A,B\nGr1,A\nGr1,B")
    df_a = with_row_index(scan_csv(path), "Idx")
    for maintain_order in (false, true)
        joined = innerjoin(df_a, df_a, "B"; maintain_order = maintain_order ? :left : :none)
        out = collect(agg(group_by(joined, "A"; maintain_order), col("*")))
        if !maintain_order
            lists = filter(!=("A"), names(out))
            sorted = sort(explode(out, lists; empty_as_null = false), "Idx")
            out = select(agg(group_by(lazy(sorted), "A"; maintain_order = true), col("*")), names(out)...) |> collect
        end
        @test isequal(
            _opt_cols(out),
            (; A = ["Gr1"], Idx = [[0, 1]], B = [["A", "B"]], Idx_right = [[0, 1]], A_right = [["Gr1", "Gr1"]]),
        )
        @test nonmissingtype(eltype(out["Idx"][1])) == UInt32
    end

    # py-polars: lazyframe/test_cse.py::test_cse_expr_selection_context
    q = lazy(DataFrame((; a = [1, 2, 3, 4], b = [1, 2, 3, 4], c = [1, 2, 3, 4])))
    derived = sum(col("a") * col("b"))
    derived2 = derived * derived
    exprs = [
        alias(derived, "d1"), alias(derived * sum(col("c")) - 1, "foo"), alias(derived2, "d2"),
        alias(derived2 * 10, "d3"),
    ]
    cse_names(plan) = length(unique(m.match for m in eachmatch(r"__POLARS_CSER_0x[0-9a-f]+", plan)))
    @test cse_names(explain(select(q, exprs))) == 2
    @test _opt_cols(select(q, exprs)) == (; d1 = [30], foo = [299], d2 = [900], d3 = [9000])
    @test cse_names(explain(with_columns(q, exprs))) == 2
    @test _opt_cols(with_columns(q, exprs)) == (;
        a = [1, 2, 3, 4], b = [1, 2, 3, 4], c = [1, 2, 3, 4], d1 = fill(30, 4), foo = fill(299, 4),
        d2 = fill(900, 4), d3 = fill(9000, 4),
    )

    # py-polars: lazyframe/test_cse.py::test_windows_cse_excluded
    lf = lazy(DataFrame((; a = ["a", "a", "a", "c", "c", "c", "b"], c = [1, 3, 1, 2, 3, 4, 0])))
    q = select(lf, alias(diff(col("c"), 1), "c_diff"), alias(over(diff(col("c"), 1), "a"), "c_diff_by_a"))
    @test isequal(
        _opt_cols(q),
        (; c_diff = [missing, 2, -2, 1, 1, 1, -4], c_diff_by_a = [missing, 2, -2, missing, 1, 1, missing]),
    )

    # py-polars: lazyframe/test_cse.py::test_cse_group_by_10215
    lf = lazy(DataFrame((; a = [1], b = [1])))
    a, b = col("a"), col("b")
    q = agg(
        group_by(lf, "b"), alias(sum(a) * sum(a), "x"), alias(sum(b) * sum(b), "y"),
        alias(sum(a) * sum(a), "x2"), alias(sum(a + 2) * sum(a), "x3"), alias(sum(a + 2) * sum(b), "x4"),
        sum(a + 2) * sum(b),
    )
    @test occursin("__POLARS_CSER", explain(q))
    @test _opt_cols(q) == (; b = [1], x = [1], y = [1], x2 = [1], x3 = [3], x4 = [3], a = [3])

    # py-polars: lazyframe/test_cse.py::test_cse_mixed_window_functions
    lf = lazy(DataFrame((; a = [1], b = [1], c = [1])))
    b, c = col("b"), col("c")
    q = select(
        lf, col("a"), b, c, alias(rank(b), "rank"), alias(rank(b), "d_rank"),
        alias(over(first(b), "a"), "b_first"), alias(over(last(b), "a"), "b_last"),
        alias(over(Polars.item(b), "a"), "b_item"), alias(shift(b, 1), "b_lag_1"), alias(shift(b, 1), "b_lead_1"),
        alias(cum_sum(c), "c_cumsum"), alias(over(cum_sum(c), "a"), "c_cumsum_by_a"),
        alias(diff(c), "c_diff"), alias(over(diff(c), "a"), "c_diff_by_a"),
    )
    @test isequal(
        _opt_cols(q),
        (;
            a = [1], b = [1], c = [1], rank = [1.0], d_rank = [1.0], b_first = [1], b_last = [1],
            b_item = [1], b_lag_1 = [missing], b_lead_1 = [missing], c_cumsum = [1],
            c_cumsum_by_a = [1], c_diff = [missing], c_diff_by_a = [missing],
        ),
    )

    # py-polars: lazyframe/test_cse.py::test_cse_10401
    q = with_columns(lazy(DataFrame((; clicks = [1.0, NaN, missing]))), fill_nan(fill_null(col("*"), 0), 0))
    @test occursin("col(\"clicks\").fill_null([0.0]).alias(\"__POLARS_CSER", explain(q))
    @test isequal(_opt_cols(q), (; clicks = [1.0, 0.0, 0.0]))

    # py-polars: lazyframe/test_cse.py::test_cse_10441
    lf = lazy(DataFrame((; a = [1, 2, 3], b = [3, 2, 1])))
    a, b = col("a"), col("b")
    @test _opt_cols(select(lf, sum(a) + sum(a) + sum(b))) == (; a = [18])

    # py-polars: lazyframe/test_cse.py::test_cse_10452
    q = select(lf, sum(b) + over(sum(a), b) + sum(b))
    @test occursin("__POLARS_CSE", explain(q))
    @test _opt_cols(q) == (; b = [13, 14, 15])

    # py-polars: lazyframe/test_cse.py::test_cse_group_by_ternary_10490
    lf = lazy(DataFrame((; a = [1, 1, 2, 2], b = [1, 2, 3, 4], c = [2, 3, 4, 5])))
    exprs = [alias(when(all(is_null(col(n))), lit(missing), lit(Int32(1))), n) for n in ["b", "c"]]
    out = collect(
        agg(
            group_by(lf, "a"), exprs..., alias(sum(a) * sum(a), "x"), alias(sum(b) * sum(b), "y"),
            alias(sum(a) * sum(a), "x2"), alias(sum(a + 2) * sum(a), "x3"), alias(sum(a + 2) * sum(b), "x4"),
        )
    )
    @test _opt_cols(sort(out, "a")) ==
        (; a = [1, 2], b = [1, 1], c = [1, 1], x = [4, 16], y = [9, 49], x2 = [4, 16], x3 = [12, 32], x4 = [18, 56])
    @test nonmissingtype(eltype(out["b"])) == Int32

    # py-polars: lazyframe/test_cse.py::test_cse_quantile_10815
    # fixed values in place of numpy's seeded random ones
    lf = lazy(DataFrame((; a = [4.0, 1.0, 3.0, 2.0], b = [10.0, 30.0, 20.0, 40.0])))
    q = select(
        lf, (suffix(quantile(col(n), 0.75; method = :midpoint), "_3") for n in ["a", "b"])...,
        (suffix(quantile(col(n), 0.25; method = :midpoint), "_1") for n in ["a", "b"])...,
    )
    @test !occursin("__POLARS_CSE", explain(q))
    @test _opt_cols(q) == (; a_3 = [3.5], b_3 = [35.0], a_1 = [1.5], b_1 = [15.0])

    # py-polars: lazyframe/test_cse.py::test_cse_nan_10824
    v = col("a") / col("b")
    out = collect(select(lazy(DataFrame((; a = [1.0], b = [1.0]))), when(v > 0, lit(NaN), v)))
    @test isequal(_opt_cols(out), (; literal = [NaN]))

    # py-polars: lazyframe/test_cse.py::test_cse_10901
    lf = lazy(DataFrame((; a = collect(0:5))))
    ra, rb = rolling_sum(col("a"), 2), rolling_sum(col("a"), 3)
    q = with_columns(lf, alias(ra, "ax1"), alias(ra * 2, "ax2"), alias(rb, "bx1"), alias(rb * 2, "bx2"))
    @test isequal(
        _opt_cols(q),
        (;
            a = collect(0:5), ax1 = [missing, 1, 3, 5, 7, 9], ax2 = [missing, 2, 6, 10, 14, 18],
            bx1 = [missing, missing, 3, 6, 9, 12], bx2 = [missing, missing, 6, 12, 18, 24],
        ),
    )

    # py-polars: lazyframe/test_cse.py::test_cse_count_in_group_by
    lf = lazy(DataFrame((; a = [1, 1, 2], b = [1, 2, 3], c = [40, 51, 12])))
    q = agg(group_by(lf, "a"), slice(col("*"), 0, len() - 1))
    @test !occursin("POLARS_CSER", explain(q))
    out = sort(collect(q), "a")
    @test names(out) == ["a", "b", "c"]
    @test collect(out["b"]) == [[1], []]
    @test collect(out["c"]) == [[40], []]

    # py-polars: lazyframe/test_cse.py::test_cse_slice_11594
    lf = lazy(DataFrame((; a = [1, 2, 1, 2, 1, 2])))
    for (offset, second) in [(1, [2, 1, 2, 1, 2]), (0, [1, 2, 1, 2, 1])]
        q = select(lf, alias(slice(col("a"), 1, len() - 1), "1"), alias(slice(col("a"), offset, len() - 1), "2"))
        @test occursin("__POLARS_CSE", explain(q))
        @test _opt_cols(q) == (; var"1" = [2, 1, 2, 1, 2], var"2" = second)
    end

    # py-polars: lazyframe/test_cse.py::test_cse_is_in_11489
    lf = lazy(DataFrame((; cond = [1, 2, 3, 2, 1], x = [1.0, 0.2, 3.0, 4.0, 0.5])))
    any_cond = alias(
        when(is_in(col("cond"), [2, 3]) => lit(true), is_in(col("cond"), [1]) => lit(false); otherwise = lit(missing)),
        "any_cond",
    )
    val = alias(when(any_cond => lit(1.0), !any_cond => lit(0.0); otherwise = lit(missing)), "val")
    @test isequal(
        _opt_cols(select(lf, col("cond"), any_cond, val)),
        (; cond = [1, 2, 3, 2, 1], any_cond = [false, true, true, true, false], val = [0.0, 1.0, 1.0, 1.0, 0.0]),
    )

    # py-polars: lazyframe/test_cse.py::test_cse_11958
    lf = lazy(DataFrame((; a = [1, 2, 3, 4, 5])))
    losses = map(1:4) do lag
        d = col("a") - shift(col("a"), lag)
        alias(when(d >= 0, d * 10, lit(missing)), "diff$lag")
    end
    q = select(lf, losses)
    @test occursin("__POLARS_CSE", explain(q))
    @test isequal(
        _opt_cols(q),
        (;
            diff1 = [missing, 10, 10, 10, 10], diff2 = [missing, missing, 20, 20, 20],
            diff3 = [missing, missing, missing, 30, 30], diff4 = [missing, missing, missing, missing, 40],
        ),
    )

    # py-polars: lazyframe/test_cse.py::test_cse_and_schema_update_projection_pd
    lf = with_row_index(lazy(DataFrame((; a = [1, 2], b = [99, 99]))))
    q = select(lf, when((col("b") < 10) => 0.1 * col("b"), (col("b") < 100) => 0.2 * col("b"); otherwise = lit(missing)))
    out = collect(q)
    @test names(out) == ["literal"] || names(out) == ["b"]
    @test collect(out[1]) ≈ [19.8, 19.8]
    @test length(unique(m.match for m in eachmatch(r"__POLARS_CSER_0x[0-9a-f]+", explain(q)))) == 1

    # py-polars: lazyframe/test_cse.py::test_cse_series_collision_16138
    lf = lazy(DataFrame((; fund_currency = ["CLP", "CLP"], asset_currency = ["EUR", "USA"])))
    in_both(asset, fund) = is_in(col("asset_currency"), [asset]) & is_in(col("fund_currency"), [fund])
    q = with_columns(
        lf,
        alias(coalesce(in_both("EUR", "CLP"), in_both("EUR", "USD"), in_both("CLP", "CLP"), in_both("USD", "USD")), "currency_factor"),
    )
    @test _opt_cols(q) ==
        (; fund_currency = ["CLP", "CLP"], asset_currency = ["EUR", "USA"], currency_factor = [true, false])
    @test length(unique(m.match for m in eachmatch(r"__POLARS_CSER_0x[0-9a-f]+", explain(q)))) == 3

    # py-polars: lazyframe/test_cse.py::test_nested_cache_no_panic_16553
    out = collect(select(lazy(DataFrame((;))), alias(implode(lit([[[1]]])), "a")))
    @test collect(out["a"]) == [[[[1]]]]

    # py-polars: lazyframe/test_cse.py::test_hash_empty_series_16577
    out = collect(select(lazy(DataFrame((;))), lit(Missing[])))
    @test size(out) == (0, 1)
    @test eltype(out[1]) == Missing

    # py-polars: lazyframe/test_cse.py::test_cse_non_scalar_length_mismatch_17732
    lf = lazy(DataFrame((; a = collect(Int32(0):Int32(29)))))
    out = collect(with_columns(lf, alias(min(head(col("a"), 5)), "b"), alias(max(head(col("a"), 5)), "c")))
    @test _opt_cols(out) == (; a = collect(0:29), b = fill(0, 30), c = fill(4, 30))
    @test all(==(Int32), _opt_types(out))

    # py-polars: lazyframe/test_cse.py::test_cse_chunks_18124
    df = DataFrame((; ts_diff = fill(Second(60), 2), ts_diff_after = fill(Second(120), 2)))
    q = with_columns(
        lazy(concat([df, df])), alias(col("ts_diff") > duration(; seconds = 0), "ts_diff_sign"),
        alias(col("ts_diff_after") > duration(; seconds = 0), "ts_diff_after_sign"),
    )
    out = collect(filter(q, col("ts_diff") > 1))
    @test size(out) == (4, 4)
    @test all(out["ts_diff_sign"]) && all(out["ts_diff_after_sign"])

    # py-polars: lazyframe/test_cse.py::test_eager_cse_during_struct_expansion_18411
    df = DataFrame((; foo = [0, 0, 0, 1, 1]))
    vc = value_counts(col("foo"))
    expr = replace(col("foo"), Structs.field_by_index(vc, 0), Structs.field_by_index(vc, 1))
    for _ in 1:2
        @test collect(select(df, expr)["foo"]) == [3, 3, 3, 2, 2]
    end

    # py-polars: lazyframe/test_cse.py::test_cse_as_struct_19253
    lf = lazy(DataFrame((; x = [1, 2], y = [4, 5])))
    q = with_columns(
        lf, alias(as_struct(col("x") - mean(col("y"))), "q1"),
        alias(as_struct(col("x") - over(mean(col("y")), "y")), "q2"),
    )
    @test isequal(
        _opt_cols(q),
        (; x = [1, 2], y = [4, 5], q1 = [(x = -3.5,), (x = -2.5,)], q2 = [(x = -3.0,), (x = -3.0,)]),
    )

    # py-polars: lazyframe/test_cse.py::test_cse_as_struct_value_counts_20927
    lf = lazy(DataFrame((; x = [i for i in 1:5 for _ in 1:i])))
    out = collect(unnest(select(lf, value_counts(as_struct(col("x")))), "x"))
    out = sort(out, "count")
    @test isequal(_opt_cols(out), (; x = [(x = i,) for i in 1:5], count = [1, 2, 3, 4, 5]))

    # py-polars: lazyframe/test_cse.py::test_cse_21115
    e = exp(col("*"))
    out = collect(with_columns(lazy(DataFrame((; x = [1], y = [5]))), e + min_horizontal(e)))
    @test only(out["x"]) ≈ 5.43656365691809
    @test only(out["y"]) ≈ 151.13144093103566

    # py-polars: lazyframe/test_cse.py::test_csee_python_function
    expr = map_elements(x -> 2x + 1, col("a"); return_type = Int64)
    q = with_columns(lazy(DataFrame((; a = [10], b = [10]))), alias(expr * 10, "a"), alias(expr * 100, "b"))
    @test occursin("__POLARS_CSER", explain(q))
    @test _opt_cols(q) == (; a = [210], b = [2100])

    # py-polars: lazyframe/test_cse.py::test_cse_map_batches_distinct_functions
    src = lazy(DataFrame((; a = [1, 2, 3], b = [4, 5, 6])))
    x = select(src, alias(map_batches(s -> s, col("a"); return_type = Int64), "x"))
    y = select(src, alias(map_batches(s -> s, col("b"); return_type = Int64), "y"))
    @test _opt_cols(concat([x, y]; how = :horizontal)) == (; x = [1, 2, 3], y = [4, 5, 6])

    # py-polars: lazyframe/test_cse.py::test_csee_streaming
    lf = lazy(DataFrame((; a = [10], b = [10])))
    for (expr, expected, cse) in [(col("a") * col("b"), (; a = [1000], b = [10000]), true), (sum(col("a")), (; a = [100], b = [1000]), false)]
        q = with_columns(lf, alias(expr * 10, "a"), alias(expr * 100, "b"))
        @test _opt_cols(collect(q; engine = :streaming)) == expected
        cse && @test occursin("__POLARS_CSER", explain(q))
    end

    # py-polars: lazyframe/test_cse.py::test_cse_single_scalar_does_not_broadcast_28407
    e = abs(lit(Int32(5)))
    out = collect(select(lazy(DataFrame((; a = [1, 2, 3]))), alias(e + e, "o")))
    @test _opt_cols(out) == (; o = [10])
    @test nonmissingtype(eltype(out["o"])) == Int32
end

# Grouped by "group", in order of appearance.
_opt_by_group(lf, expr) = agg(group_by(lf, "group"; maintain_order = true), expr)

@testset "expression rewrites on null checks" begin
    int = lazy(DataFrame((; group = [0, 0, 0, 1, 2], val = [6, 0, missing, missing, 5])))
    empty = lazy(DataFrame((; val = Int32[])))
    val = col("val")
    check(expected, lf, expr) = begin
        q = _opt_by_group(lf, expr)
        @test isequal(_opt_cols(q), (; group = collect(0:(length(expected) - 1)), val = expected))
        explain(q)
    end
    on_empty(expr, expected) = @test _opt_cols(select(empty, expr)) == (; val = [expected])

    # py-polars: lazyframe/test_optimizations.py::test_is_null_followed_by_all
    lf = lazy(DataFrame((; group = [0, 0, 0, 1], val = [6, 0, missing, missing])))
    plan = check([false, true], lf, all(is_null(val)))
    @test occursin("(col(\"val\").len() == col(\"val\").null_count())", plan)
    plan = explain(_opt_by_group(lf, all(is_null(abs(val)))))
    @test !occursin("null_count", plan) && occursin("is_null", plan)
    on_empty(all(is_null(val)), true)

    # py-polars: lazyframe/test_optimizations.py::test_is_null_followed_by_any
    plan = check([true, true, false], int, any(is_null(val)))
    @test occursin(".has_nulls()", plan)
    @test !occursin("null_count", plan) && !occursin("is_null", plan)
    on_empty(any(is_null(val)), false)

    # py-polars: lazyframe/test_optimizations.py::test_is_not_null_followed_by_all
    lf = lazy(DataFrame((; group = [0, 0, 0, 1], val = [6, 0, 5, missing])))
    check([true, false], lf, all(is_not_null(val)))
    on_empty(all(is_not_null(val)), true)

    # py-polars: lazyframe/test_optimizations.py::test_is_not_null_followed_by_any
    plan = check([true, false, true], int, any(is_not_null(val)))
    @test occursin(".is_empty_ignore_nulls().not()", plan) && !occursin("is_not_null", plan)
    plan = explain(_opt_by_group(int, any(is_not_null(abs(val)))))
    @test !occursin("null_count", plan) && occursin("is_empty_ignore_nulls().not()", plan)
    on_empty(any(is_not_null(val)), false)

    # py-polars: lazyframe/test_optimizations.py::test_is_null_followed_by_sum
    plan = check([1, 1, 0], int, sum(is_null(val)))
    @test occursin("col(\"val\").null_count()", plan) && !occursin("is_null", plan)
    on_empty(sum(is_null(val)), 0)

    # py-polars: lazyframe/test_optimizations.py::test_is_not_null_followed_by_sum
    plan = check([2, 0, 1], int, sum(is_not_null(val)))
    @test occursin("(col(\"val\").len() - col(\"val\").null_count())", plan) && !occursin("is_not_null", plan)
    plan = explain(_opt_by_group(int, sum(is_not_null(abs(val)))))
    @test !occursin("null_count", plan) && occursin("is_not_null", plan)
    on_empty(sum(is_not_null(val)), 0)
    for expr in (sum(is_null(val)), sum(is_not_null(val)))
        @test nonmissingtype(eltype(collect(_opt_by_group(int, expr))["val"])) == UInt32
    end

    # py-polars: lazyframe/test_optimizations.py::test_drop_nulls_followed_by_count
    plan = check([2, 0, 1], int, count(drop_nulls(val)))
    @test occursin("(col(\"val\").len() - col(\"val\").null_count())", plan) && !occursin("drop_nulls", plan)
    plan = explain(_opt_by_group(int, count(drop_nulls(abs(val)))))
    @test !occursin("null_count", plan) && occursin("drop_nulls", plan)
    @test eltype(collect(_opt_by_group(int, count(drop_nulls(val))))["val"]) <: Union{Missing, UInt32}
end

@testset "comparisons of len and null_count with a constant" begin
    # py-polars: lazyframe/test_optimizations.py::test_len_null_count_comparison_optimized
    lf = lazy(DataFrame((; group = [0, 0, 1, 2], val = [6, missing, 5, missing])))
    # `x op n` and its mirror `n op x`, with what polars rewrites them to for a count `x`
    cases = [
        (==, 0, :zero), (<, 1, :zero), (<=, 0, :zero), (!=, 0, :some), (>, 0, :some), (>=, 0, :always),
        (>=, 1, :some), (<, 0, :never), (==, -1, :never), (!=, -1, :always),
    ]
    mirror = Dict((==) => (==), (!=) => (!=), (<) => (>), (>) => (<), (<=) => (>=), (>=) => (<=))
    truth(x, kind) = kind === :zero ? x .== 0 : kind === :some ? x .> 0 : fill(kind === :always, length(x))
    # `<=` can leave an alias between the two calls
    plans = (; zero = r"\.has_nulls\(\)(\.alias\(\"\w+\"\))?\.not\(\)", some = ".has_nulls()", always = "true", never = "false")
    for (op, n, kind) in cases, flipped in (false, true)
        # Expr has no `len`, so the length of each group is `len()`, which polars does not rewrite
        for (x, values, rewritten) in [(len(), [2, 1, 1], false), (null_count(col("val")), [1, 0, 1], true)]
            expr = flipped ? mirror[op](lit(n), x) : op(x, n)
            q = _opt_by_group(lf, alias(expr, "out"))
            @test _opt_cols(q) == (; group = [0, 1, 2], out = truth(values, kind))
            if rewritten
                plan = explain(q)
                @test occursin(plans[kind], plan) && !occursin(".null_count()", plan)
            end
        end
    end
end

@testset "joins made from cross joins and filters" begin
    a = lazy(DataFrame((; a = [1, 2, 3], b = [2, 2, 2])))
    b = lazy(DataFrame((; x = [7, 1, 2])))
    cross = crossjoin(a, b)
    eager = collect(cross)
    A, B, X = col("a"), col("b"), col("x")

    # py-polars: lazyframe/test_optimizations.py::test_collapse_joins
    for (preds, present, absent) in [
            ([A == X], ["INNER JOIN"], ["FILTER"]),
            ([X == A], ["INNER JOIN"], ["FILTER"]),
            ([X == A, X == B], ["INNER JOIN"], ["FILTER"]),
            ([X + A != 0], ["NESTED LOOP JOIN"], ["FILTER"]),
            ([X >= A], String[], ["CROSS JOIN", "FILTER"]),
            ([X >= A, X <= B], String[], ["CROSS JOIN", "FILTER"]),
        ]
        q = foldl(filter, preds; init = cross)
        plan = explain(q)
        @test all(s -> occursin(s, plan), present) && !any(s -> occursin(s, plan), absent)
        # Upstream makes an IEJOIN of the last two. The library is built without polars' `iejoin`
        # feature, so they stay nested loop joins.
        isempty(present) && @test_broken occursin("IEJOIN", plan)
        @test _opt_cols(sort(collect(q), "a", "x")) == _opt_cols(sort(foldl(filter, preds; init = eager), "a", "x"))
    end

    # py-polars: lazyframe/test_optimizations.py::test_collapse_joins_combinations
    left = lazy(DataFrame((; a = [1, 2, 3], x = [7, 2, 1])))
    right = lazy(DataFrame((; b = [2, 2, 2], x = [7, 1, 3])))
    cross = crossjoin(left, right)
    eager = collect(cross)
    atoms = [
        op(lhs, rhs) for lhs in [A, B, X, lit(1), A + B] for rhs in [A, B, X, lit(1), A * X]
            for op in (==, >=, <)
    ]
    exprs = [atoms; [op(l, r) for op in (&, |) for l in atoms for r in atoms]]
    everything(df) = _opt_cols(sort(df, col("*")))
    @test length(exprs) == 11325
    @test count(e -> everything(collect(filter(cross, e))) != everything(filter(eager, e)), exprs) == 0
end

@testset "order observation around sort, unique and group_by" begin
    # py-polars: lazyframe/test_optimizations.py::test_order_observe_sort_before_unique_22485
    lf = lazy(DataFrame((; order = [3, 2, 1], id = ["A", "A", "B"])))
    srt = sort(lf, "order"; stable = false)
    for q in [
            sort(unique(srt, ["id"]; keep = :last), "order"; stable = false),
            unique(srt, ["id"]; keep = :last, maintain_order = true),
        ]
        plan = explain(q)
        @test occursin("SORT BY", plan[_opt_at(plan, "UNIQUE"):end])
        @test _opt_cols(q) == (; order = [1, 3], id = ["B", "A"])
    end

    # py-polars: lazyframe/test_optimizations.py::test_order_observe_group_by
    q = agg(group_by(lazy(DataFrame((; a = collect(0:4)))), "a"; maintain_order = true), alias(lit(1), "b"))
    @test occursin("AGGREGATE[maintain_order: false]", explain(sort(q, "b"; stable = false)))
    @test occursin("AGGREGATE[maintain_order: true]", explain(sort(q, "b")))

    # py-polars: lazyframe/test_optimizations.py::test_lazy_groupby_maintain_order_after_asof_join_25973
    start = DateTime(2026, 1, 1)
    target = lazy(DataFrame((; targettime = collect(start:Minute(10):(start + Minute(30))), grp = fill(1, 4))))
    times = lazy(DataFrame((; time = collect(start:Second(1):(start + Minute(30))), grp = fill(1, 1801))))
    joined = join_asof(with_row_index(times, "value"), target, "time", "targettime"; strategy = :forward)
    q = agg(group_by(drop_nulls(joined, "targettime"), "targettime"; maintain_order = true), last(col("value")))
    @test occursin("AGGREGATE[maintain_order: true", explain(q))
    out = collect(q)
    @test _opt_cols(out) ==
        (; targettime = collect(start:Minute(10):(start + Minute(30))), value = [0, 600, 1200, 1800])
    @test nonmissingtype(eltype(out["value"])) == UInt32
end

@testset "slice pushdown through frames" begin
    xs(v) = lazy(DataFrame((; x = v)))
    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_within_concat_24734
    q = concat([head(xs([0, 1, 2, 3, 4]), 2), xs(Int64[])])
    @test !occursin("SLICE", explain(q))
    @test _opt_cols(q) == (; x = [0, 1])
    q = slice(concat([select(xs([0, 1, 2, 3, 4]), reverse(col("x"))), xs(Int64[])]), 1, 2)
    plan = explain(q)
    @test _opt_at(plan, "SLICE[offset: 0, len: 3]") > _opt_at(plan, "PLAN 0:")
    @test _opt_cols(q) == (; x = [3, 2])

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_with_cache_arena_take_panic_26905
    lf = xs(collect(0:9))
    q = head(filter(select(concat([lf, lf]), col("*")), col("x") > 3), 2)
    @test _opt_cols(q) == (; x = [4, 5])

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_past_empty_union_28408
    out = collect(slice(filter(concat([xs([1]), xs([1])]), col("x") == 0), 1, 1))
    @test names(out) == ["x"] && isempty(out["x"]) && nonmissingtype(eltype(out["x"])) == Int64

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_shared_join_input_28127
    lf = slice(select(filter(lazy(DataFrame((; a = ["x"]))), lit(true)), col("a")), 0, 1)
    @test _opt_cols(innerjoin(lf, lf, "a")) == (; a = ["x"])

    # py-polars: lazyframe/test_optimizations.py::test_forbid_flatten_sliced_union_27455
    zeros_ = lazy(DataFrame((; a = fill(0, 5))))
    plus(n) = with_columns(zeros_, col("a") + n)
    q = concat([head(concat([plus(1), plus(10)]), 1), head(concat([plus(100), plus(1000)]), 1)])
    @test _opt_cols(q) == (; a = [1, 100])
    q = concat([concat([xs([1]), xs([2])]), slice(concat([xs([3]), xs([4])]), 0, 1)])
    @test _opt_cols(q) == (; x = [1, 2, 3])

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_joins_27199
    path = write_temp_csv(DataFrame((; a = [0, 0])))
    lhs, rhs = scan_csv(path), scan_csv(write_temp_csv(DataFrame((; a = [0, 0]))))
    height(q) = length(collect(q)["a"])
    q = head(leftjoin(lhs, rhs, "a"), 1)
    plan = explain(q)
    @test _opt_at(plan, "SLICE") > _opt_at(plan, "LEFT PLAN")
    @test height(q) == 1
    q = head(rightjoin(rhs, lhs, "a"), 1)
    plan = explain(q)
    @test _opt_at(plan, "SLICE") > _opt_at(plan, "RIGHT PLAN")
    @test height(q) == 1
    q = head(outerjoin(lhs, rhs, "a"), 1)
    @test !occursin("SLICE", explain(q))
    @test height(q) == 1
    for (side, other) in [(:left, :right), (:right, :left)]
        q = head(outerjoin(lhs, rhs, "a"; maintain_order = side), 1)
        plan = explain(q)
        i = _opt_at(plan, "RIGHT PLAN ON")
        parts = (left = plan[1:(i - 1)], right = plan[i:end])
        @test _opt_at(parts[side], "SLICE") > _opt_at(parts[side], side === :left ? "LEFT PLAN" : "RIGHT PLAN")
        @test !occursin("SLICE", parts[other])
        @test height(q) == 1
    end

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_from_expr_to_join_26553
    q = select(leftjoin(lhs, rhs, "a"), last(col("*")))
    plan = explain(q)
    @test _opt_at(plan, "SLICE") > _opt_at(plan, "LEFT PLAN")
    @test _opt_cols(q) == (; a = [0])

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_joins_nonzero_offset_27199
    lhs = scan_csv(write_temp_csv(with_row_index(DataFrame((; a = [0, 1])))))
    rhs = scan_csv(write_temp_csv(with_row_index(DataFrame((; a = [0, 0, 1, 1])))))
    joined = leftjoin(lhs, rhs, "a"; maintain_order = :left)
    for (offset, expected_plan) in [
            (1, "SLICE: Positive { offset: 0, len: 3 }"), (-3, "SLICE: Negative { offset_from_end: 3, len: 3 }"),
        ]
        q = slice(joined, offset, 2)
        @test occursin(expected_plan, explain(q))
        @test _opt_cols(q) == (; index = [0, 1], a = [0, 1], index_right = [1, 2])
    end
end

@testset "slice pushdown from expressions" begin
    path = write_temp_csv(DataFrame((; a = [0, 1, 2, 3, 4], b = [9, 8, 7, 6, 5])))
    lf = scan_csv(path)
    a, b = col("a"), col("b")
    function check(exprs, expected, present, absent = String[])
        q = select(lf, exprs...)
        plan = explain(q)
        @test all(s -> occursin(s, plan), present)
        @test !any(s -> occursin(s, plan), absent)
        @test _opt_cols(q) == expected
    end

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_expr_create_ir_slice_26592
    head_1 = "SLICE: Positive { offset: 0, len: 1 }"
    check(
        [alias(first(min_horizontal(min_horizontal(col("*")), lit(99), a + b + 999)), "a_first")],
        (; a_first = [0]), [head_1], [".slice("],
    )
    check([alias(first(a), "a_first"), alias(first(b), "b_first")], (; a_first = [0], b_first = [9]), [head_1])
    check(
        [alias(first(a), "a_first"), alias(head(a, 1), "a_head1"), alias(sum(head(a, 3)), "a_head3_sum")],
        (; a_first = [0], a_head1 = [0], a_head3_sum = [3]), ["SLICE: Positive { offset: 0, len: 3 }"],
    )
    check(
        [alias(first(a), "a_first"), alias(sum(slice(a, 3, 1)), "a_slice3")],
        (; a_first = [0], a_slice3 = [3]), ["SLICE: Positive { offset: 0, len: 4 }"],
    )
    check([alias(last(a), "a_last")], (; a_last = [4]), ["SLICE: Negative { offset_from_end: 1, len: 1 }"])
    check(
        [alias(last(a), "a_last"), alias(tail(a, 3), "tail_3")],
        (; a_last = [4, 4, 4], tail_3 = [2, 3, 4]), ["SLICE: Negative { offset_from_end: 3, len: 3 }"],
    )
    check(
        [alias(slice(a, -3, missing), "a_off_neg3")], (; a_off_neg3 = [2, 3, 4]),
        ["SLICE: Negative { offset_from_end: 3, len: 3 }"],
    )

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_expr_no_common_26592
    check(
        [alias(first(a), "a_first"), alias(first(sort(b)), "b_sort_first")],
        (; a_first = [0], b_sort_first = [5]), String[], ["SLICE: "],
    )

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_expr_prune_slice_26592
    check(
        [alias(max(slice(a, 1, 1)), "a_1_1"), alias(slice(b, 1, 2), "b_1_2")],
        (; a_1_1 = [1, 1], b_1_2 = [8, 7]),
        ["col(\"b\").alias(\"b_1_2\")", ".slice(offset=0, length=1).max().alias(\"a_1_1\")"],
    )
    check(
        [alias(max(slice(a, -2, 1)), "a_n2_1"), alias(slice(b, -2, 2), "b_n2_2")],
        (; a_n2_1 = [3, 3], b_n2_2 = [6, 5]),
        ["col(\"b\").alias(\"b_n2_2\")", ".slice(offset=-2, length=1).max().alias(\"a_n2_1\")"],
    )

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_expr_create_ir_slice_offset_correction_26592
    check(
        [alias(slice(a, 2, 1), "a_off2"), alias(slice(a, 3, 1), "a_off3")], (; a_off2 = [2], a_off3 = [3]),
        ["SLICE: Positive { offset: 2, len: 2 }"],
    )
    check(
        [alias(slice(a, -2, 1), "a_off2"), alias(slice(a, -3, 1), "a_off3")], (; a_off2 = [3], a_off3 = [2]),
        ["SLICE: Negative { offset_from_end: 3, len: 2 }"],
    )
    check([alias(slice(a, 2, missing), "a_off2")], (; a_off2 = [2, 3, 4]), ["SLICE: Positive { offset: 2, len: "])

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_expr_25473
    lf = lazy(DataFrame((; a = [0, 1, 2, 3, 4])))
    @test _opt_cols(select(lf, slice(a + 1, -4, 2))) == (; a = [2, 3])
    @test _opt_cols(select(lf, slice(a + 1, 1, 2))) == (; a = [2, 3])
    one = slice(when(a == 1, lit("one"), lit("other")), -4, 2)
    @test _opt_cols(select(lf, alias(one, "a"))) == (; a = ["one", "other"])
    @test _opt_cols(select(lf, alias(slice(is_in(a, [1]), -4, 2), "a"))) == (; a = [true, false])
    q = select(lazy(DataFrame((;))), slice(is_in(lit([0, 1, 2, 3, 4]), lit([[3], [1]])), -2, 1))
    @test_throws PolarsError collect(q)

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_expr_height_rules
    lf = lazy(DataFrame((; a = [0, 1, 2, 3, 4])))
    x = lit(Series("x", [0, 1, 2, 3, 4]))
    q = select(lf, head(x + 1 + 2 + 3, 1))
    @test occursin("Series[x].slice(offset=0, length=1)", explain(q))
    @test _opt_cols(q) == (; x = [6])
    q = select(lf, head(x + 1 + lit([9, 9, 9, 9, 9]) + 311 + 312, 1))
    plan = explain(q)
    @test _opt_at(plan, ".slice(offset=0, length=1)") < _opt_at(plan, "311") < _opt_at(plan, "312")
    @test _opt_cols(q) == (; x = [633])
    q = select(lf, slice(a + x, 1, 1))
    plan = explain(q)
    @test _opt_at(plan, ".slice(offset=1, length=1)]") > _opt_at(plan, "Series")
    @test _opt_cols(q) == (; a = [2])
    q = select(lf, slice(a + (a + 1), 1, 1))
    @test !occursin(".slice(", explain(q))
    @test _opt_cols(q) == (; a = [3])

    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_expr_leaf_ae_without_col_input_27820
    lf = lazy(DataFrame((; a = [1, 2, 3])))
    @test _opt_cols(select(lf, first(a), cast(len(), Int64))) == (; a = [1], len = [3])
    @test _opt_cols(select(lf, first(a), first(lit(Series("s", [-1, -2, -3]))))) == (; a = [1], s = [-1])
end

@testset "other rewrites" begin
    # py-polars: lazyframe/test_optimizations.py::test_fused_correct_name
    x = col("x")
    q = select(lazy(DataFrame((; x = [1, 2, 3]))), alias(x, "a") * alias(x, "b") + alias(x, "c"))
    @test _opt_cols(q) == (; a = [2, 6, 12])

    # py-polars: lazyframe/test_optimizations.py::test_is_between_pushdown_25499
    path = write_temp_parquet(DataFrame((; a = UInt32[0, 1, 2, 3, 4])))
    expr = is_between(lit(UInt32(3)), lit(UInt32(1)), col("a"))
    out = collect(filter(scan_parquet(path), expr))
    @test _opt_cols(out) == _opt_cols(filter(read_parquet(path), expr)) == (; a = [3, 4])

    # py-polars: lazyframe/test_optimizations.py::test_fast_count_alias_18581
    path = joinpath(mktempdir(), "c.csv")
    write(path, "a,b,c\n1,2,3\n4,5,6")
    out = collect(select(scan_csv(path), alias(len(), "weird_name")))
    @test _opt_cols(out) == (; weird_name = [2])
    @test nonmissingtype(eltype(out["weird_name"])) == UInt32

    # py-polars: lazyframe/test_optimizations.py::test_flatten_alias
    lf = lazy(DataFrame((; a = [1, 2])))
    @test occursin("len().alias(\"bar\")", explain(select(lf, alias(alias(len(), "foo"), "bar"))))

    # py-polars: lazyframe/test_optimizations.py::test_select_all_columns_no_projection
    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    @test occursin("PROJECT */2 COLUMNS", explain(select(lazy(df), col("a"), col("b"))))
    # py-polars: lazyframe/test_optimizations.py::test_scan_select_all_columns_no_projection_csv
    @test occursin("PROJECT */2 COLUMNS", explain(select(scan_csv(write_temp_csv(df)), col("a"), col("b"))))
    # py-polars: lazyframe/test_optimizations.py::test_scan_select_all_columns_no_projection_parquet
    @test occursin("PROJECT */2 COLUMNS", explain(select(scan_parquet(write_temp_parquet(df)), col("a"), col("b"))))

    # py-polars: lazyframe/test_optimizations.py::test_drop_nulls_first_last_optimization_25478
    a = col("a")
    q = select(
        lazy(DataFrame((; a = [missing, 1, missing, 3, missing]))),
        alias(first(drop_nulls(a)), "a"), alias(last(drop_nulls(a)), "b"),
    )
    @test _opt_cols(q) == (; a = [1], b = [3])
    @test _opt_cols(collect(q; engine = :streaming)) == (; a = [1], b = [3])

    # py-polars: lazyframe/test_optimizations.py::test_fast_count_predicate_27168
    path = joinpath(mktempdir(), "p.csv")
    write(path, "a,b\ntrue,1\nfalse,2\n")
    @test collect(select(filter(scan_csv(path), col("a")), len()))["len"][1] == 1

    # py-polars: lazyframe/test_optimizations.py::test_lazyframe_gather_select_len
    lf = lazy(DataFrame((; a = [0, 1, 2, 3, 4], b = fill(true, 5))))
    gathered(null_on_oob) = select(select(lf, gather(col("*"), lit([1, missing, 99]); null_on_oob)), len())
    @test collect(gathered(true))["len"][1] == 3
    @test_throws PolarsError collect(gathered(false))

    # py-polars: lazyframe/test_optimizations.py::test_hconcat_reorder_projection_push_to_inputs
    nulls(n...) = lazy(DataFrame(NamedTuple{n}(map(_ -> Missing[], n))))
    hconcat = concat([nulls(:a, :b), nulls(:c, :d)]; how = :horizontal)
    for (cols, prefix) in [(["b", "a", "d", "c"], "HCONCAT"), (["b", "d", "c"], "HCONCAT"), (["c", "a"], "simple π")]
        q = select(hconcat, cols...)
        @test startswith(explain(q), prefix)
        @test names(collect(q)) == cols
    end

    # py-polars: lazyframe/test_optimizations.py::test_hconcat_projection_pushdown_lazy_schema_27818
    left = lazy(DataFrame((; B = Union{Bool, Missing}[missing], C = Union{String, Missing}[missing])))
    left = select(with_columns(left, cast_categorical(col("C"))), col("C"), col("B"))
    q = select(concat([left, lazy(DataFrame((; D = ["1"])))]; how = :horizontal), col("B"), col("C"))
    path = joinpath(mktempdir(), "h.parquet")
    sink_parquet(q, path)
    out = collect(scan_parquet(path))
    @test isequal(_opt_cols(out), (; B = [missing], C = [missing]))
    @test nonmissingtype(eltype(out["B"])) == Bool
    @test names(select(out, Selectors.categorical())) == ["C"]

    # py-polars: lazyframe/test_optimizations.py::test_projection_pushdown_with_columns_27914
    lf = with_columns(with_row_index(lazy(DataFrame((; x = [1, 2], y = [1, 2])))), col("y"))
    out = collect(agg(group_by(lf, "index"), sum(col("y"))))
    @test _opt_cols(sort(out, "index")) == (; index = [0, 1], y = [1, 2])
    out = collect(select(lf, col("y"), col("index")))
    @test _opt_cols(out) == (; y = [1, 2], index = [0, 1])
    @test nonmissingtype(eltype(out["index"])) == UInt32

    # py-polars: lazyframe/test_optimizations.py::test_projection_pushdown_row_index_reorder_28015
    lf = with_row_index(lazy(DataFrame((; key = [10, 11], value = [1, 2]))))
    q1 = innerjoin(lf, select(lf, col("index")), "index")
    q2 = with_row_index(drop(q1, "index"))
    q3 = innerjoin(q2, select(innerjoin(q2, select(q2, col("key")), "key"), col("index")), "index")
    out = collect(innerjoin(q3, q3, "key"); engine = :streaming)
    @test names(out) == ["index", "key", "value", "index_right", "value_right"]
    @test _opt_cols(sort(out, "index")) ==
        (; index = [0, 1], key = [10, 11], value = [1, 2], index_right = [0, 1], value_right = [1, 2])

    # py-polars: lazyframe/test_optimizations.py::test_predicate_pushdown_with_cse_sink_cross_filter_28287
    left, right = lazy(DataFrame((; x = [1, 2, 3]))), lazy(DataFrame((; y = [10, 20])))
    filtered = filter(crossjoin(left, right), col("x") + col("y") == 22)
    row_sum = alias(col("x") + col("y"), "row_sum")
    lf = concat([filtered, select(filtered, row_sum)]; how = :horizontal)
    lf = drop(unique(lf, ["row_sum"]), "row_sum")
    for engine in (:streaming, :in_memory, :default)
        path = joinpath(mktempdir(), "s.parquet")
        sink_parquet(lf, path)
        @test _opt_cols(read_parquet(path)) == (; x = [2], y = [20])
        @test _opt_cols(collect(lf; engine)) == (; x = [2], y = [20])
    end
end

@testset "sorts removed or kept by order observation" begin
    lf3 = sort(lazy(DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))), "a"; stable = false)
    by(k, expr) = explain(agg(group_by(lf3, k), expr))

    # py-polars: lazyframe/test_order_observability.py::test_order_observability
    for f in (sum, min, max)
        @test !occursin("SORT", by("a", f(col("*"))))
    end
    @test occursin("SORT", by("a", last(col("*"))))
    @test occursin("SORT", by("a", first(col("*"))))
    @test occursin("SORT", by("b", col("a")))

    # py-polars: lazyframe/test_order_observability.py::test_order_observability_group_by_dynamic
    lf = lazy(DataFrame((; REGIONID = [1, 23, 4], INTERVAL_END = [32, 43, 12], POWER = [12, 3, 1])))
    q = agg(
        group_by_dynamic(sort(lf, "REGIONID", "INTERVAL_END"; stable = false), "INTERVAL_END", ["REGIONID"]; every = "1i"),
        sum(col("POWER")),
    )
    q = head(sort(q, "POWER"; stable = false))
    @test _opt_count(explain(q), "SORT") == 2
    @test _opt_cols(q) == (; REGIONID = [4, 23, 1], INTERVAL_END = [12, 43, 32], POWER = [1, 3, 12])

    a(v) = lazy(DataFrame((; a = v)))
    srt(lf) = sort(lf, "a"; stable = false)
    # py-polars: lazyframe/test_order_observability.py::test_remove_double_sort
    @test _opt_count(explain(srt(srt(a([1, 2, 3, 3])))), "SORT") == 1

    # py-polars: lazyframe/test_order_observability.py::test_double_sort_maintain_order_18558
    lf = lazy(DataFrame((; col1 = [1, 2, 2, 4, 5, 6], col2 = [2, 2, 0, 0, 2, missing])))
    q = sort(sort(lf, "col2"; stable = false), "col1")
    @test isequal(_opt_cols(q), (; col1 = [1, 2, 2, 4, 5, 6], col2 = [2, 0, 2, 0, 2, missing]))

    # py-polars: lazyframe/test_order_observability.py::test_sort_on_agg_maintain_order
    lf = lazy(DataFrame((; grp = [10, 10, 10, 30, 30, 30, 20, 20, 20], val = [1, 33, 2, 7, 99, 8, 4, 66, 5])))
    q = agg(group_by(sort(lf, col("val"); stable = false), "grp"), col("val"))
    @test occursin("SORT", explain(q))
    @test _opt_cols(sort(collect(q), "grp")) == (; grp = [10, 20, 30], val = [[1, 2, 33], [4, 5, 66], [7, 8, 99]])

    # py-polars: lazyframe/test_order_observability.py::test_sort_agg_with_nested_windowing_22918
    lf = lazy(DataFrame((; val = [10, 3], id = [1, 0], grp = [0, 0])))
    for (f, result) in [(cum_sum, 16), (cum_prod, 33), (cum_min, 6), (cum_max, 13)]
        q = agg(group_by(sort(lf, "id"; stable = false), "grp"), sum(f(col("val"))))
        @test _opt_cols(q) == (; grp = [0], val = [result])
        @test occursin("SORT", explain(q))
    end

    # py-polars: lazyframe/test_order_observability.py::test_remove_sorts_on_unordered
    lf = a([1, 2, 3])
    @test _opt_count(explain(srt(srt(srt(lf)))), "SORT") == 1
    q = foldl((q, _) -> agg(group_by(srt(q), "a")), 1:3; init = lf)
    @test !occursin("SORT", explain(q))
    @test _opt_cols(sort(collect(q), "a")) == (; a = [1, 2, 3])
    @test !occursin("SORT", explain(innerjoin(srt(lf), lazy(DataFrame((; b = [1, 2, 3]))), lit(1))))
    @test !occursin("SORT", explain(unique(srt(lf))))

    # py-polars: lazyframe/test_order_observability.py::test_union_drops_maintain_order
    lf1 = lazy(DataFrame((; a = [1, 2, 3], b = [3, 4, 5])))
    lf2 = lazy(DataFrame((; a = [2, 3, 4], b = [4, 5, 6])))
    q = agg(group_by(concat([lf1, lf2]), "a"), sum(col("b")))
    @test occursin("UNION[maintain_order: false]", explain(q))
    @test occursin("UNION", explain(q; optimized = false))
    @test _opt_cols(sort(collect(q), "a")) == (; a = [1, 2, 3, 4], b = [3, 8, 10, 6])

    # py-polars: lazyframe/test_order_observability.py::test_sliced_union_keeps_maintain_order_28566
    q = select(slice(concat([a(collect(0:4)), a(collect(5:9))]), 3, 4), sum(col("a")))
    @test occursin("SLICED UNION[maintain_order: true]", explain(q))
    @test _opt_cols(q) == (; a = [18])
end

@testset "order sensitivity of expressions" begin
    observes(q) = occursin("UNIQUE[maintain_order: true", explain(q))
    everything(q) = _opt_cols(sort(collect(q), col("*")))

    # py-polars: lazyframe/test_order_observability.py::test_order_sensitive_exprs_24335
    lf = lazy(DataFrame((; x = [0, 1, 2, 3, 4], y = [3, 4, 0, 1, 2])))
    y = col("y")
    for expr in [
            int_range(0, len()),
            flatten(implode(lit(collect(0:4))); empty_as_null = false), lit(collect(0:4)),
            flatten(lit([[0], [1], [2], [3], [4]]); empty_as_null = false), sort(y),
            sort_by(y, y; maintain_order = true), sort_by(y, y), gather(col("x"), col("x")),
        ]
        q = unique(with_columns(unique(lf; maintain_order = true), alias(expr, "out")))
        plan = explain(q)
        @test _opt_at(plan, "UNIQUE[maintain_order: true") > _opt_at(plan, "WITH_COLUMNS")
        @test everything(q) == (; x = [0, 1, 2, 3, 4], y = [3, 4, 0, 1, 2], out = [0, 1, 2, 3, 4])
    end

    # py-polars: lazyframe/test_order_observability.py::test_order_sensitive_aggregations_parametric
    lf = lazy(DataFrame((; a = [2, 1, 3])))
    c = col("a")
    for (observing, expr, output, T) in [
            (false, min(c), 1, Int64), (false, count(c), 3, UInt32), (false, len(), 3, UInt32),
            (true, prod(c), 6, Int64), (false, any(c == 1), true, Bool),
            (false, null_count(when(c != 1, c, lit(missing))), 1, UInt32), (true, first(c), 2, Int64),
            (true, implode(c), [2, 1, 3], Vector), (true, arg_min(c), 1, UInt32),
        ]
        q = unique(select(unique(lf; maintain_order = true), c, alias(expr, "agg")))
        @test observes(q) == observing
        out = sort(collect(q), "a")
        @test isequal(_opt_cols(out), (; a = [1, 2, 3], agg = fill(output, 3)))
        @test nonmissingtype(eltype(out["agg"])) <: T
    end

    # py-polars: lazyframe/test_order_observability.py::test_order_sensitive_paramateric
    lf1 = lazy(DataFrame((; a = [3, 1, 2])))
    lf3 = lazy(DataFrame((; a = [[1, 2], [3]], b = [[3], [4, 5]])))
    lf4 = lazy(DataFrame((; a = [2, 1, 3], b = [4, 6, 5])))
    lf5 = lazy(DataFrame((; a = [2, missing, 3])))
    b = col("b")
    ext = lit([2, 1, 3, 4])
    flat(e) = flatten(e; empty_as_null = false)
    for (frame, expr, expected, observing) in [
            (lf1, sort(c) * c, [3, 2, 6], true),
            (lf1, c * c, [1, 4, 9], false),
            (lf, gather(ext, filter(c, c > 1) - 1), [1, 3], false),
            (lf, gather(c, [0, 2]), [2, 3], true),
            (lf, c, [2, 1, 3], false),
            (lf, c + 1, [3, 2, 4], false),
            (lf, gather(ext, [0, 2]), [2, 3], false),
            (lf, filter(c, c != 1), [2, 3], false),
            (lf3, flat(c) * flat(b), [3, 8, 15], true),
            (lf4, sort(c) + b, [5, 8], true),
            (lf4, sort(c) + sort(b), [5, 7, 9], false),
            (lf4, c + b, [6, 7, 8], false),
            (lf4, unique(c) * unique(b), nothing, false),
            (lf5, drop_nulls(c), [2, 3], false),
        ]
        q = unique(select(unique(frame; maintain_order = true), alias(expr, "a")))
        @test observes(q) == observing
        expected === nothing && continue
        # [5, 8] is what is left of sort(c) + b = [5, 8, 8] after the last unique
        @test sort(collect(collect(q)["a"])) == sort(expected)
        eager = unique(select(unique(collect(frame); maintain_order = true), alias(expr, "a")))
        @test everything(q) == _opt_cols(sort(eager, "a"))
    end

    # py-polars: lazyframe/test_order_observability.py::test_with_columns_implicit_columns
    lf6 = lazy(DataFrame((; a = [[1], [2]], b = [[3], [4]])))
    q = unique(with_columns(unique(select(lf6, c); maintain_order = true), flat(c)))
    @test !observes(q)
    @test sort(collect(collect(q)["a"])) == [1, 2]
    q = unique(with_columns(unique(lf6; maintain_order = true), flat(c)))
    @test observes(q)
    out = sort(collect(q), "a")
    @test _opt_cols(out) == (; a = [1, 2], b = [[3], [4]])
    q = unique(with_columns(unique(lf6; maintain_order = true), alias(c, "c")))
    @test !observes(q)
    out = collect(q)
    p = sortperm(collect(out["b"]))
    @test (out["a"][p], out["b"][p], out["c"][p]) == ([[1], [2]], [[3], [4]], [[1], [2]])
end

@testset "order sensitivity of keys, filters and with_columns" begin
    c = col("a")
    udf(e; kwargs...) = map_batches(s -> s, e; return_type = Int64, kwargs...)
    listed(e) = flatten(
        map_batches(s -> s, concat_list(e); return_type = Vector{Int64}, elementwise = true);
        empty_as_null = false,
    )
    lf = lazy(DataFrame((; a = [2, 2, 1, 3], b = ["A", "B", "C", "D"])))

    # py-polars: lazyframe/test_order_observability.py::test_group_by_key_sensitivity
    for (expr, values, ordered, ordered_output) in [
            (c, [1, 2, 3], false, false),
            (udf(c), [1, 2, 3], true, false),
            (udf(c; elementwise = true), [1, 2, 3], false, false),
            (listed(c), [1, 2, 3], true, false),
            (sort(c), [1, 2, 3], true, true),
            (sort(c) + c, nothing, true, true),
            (min(c) + c, [2, 3, 4], false, false),
            (first(c) + c, nothing, false, false),
        ]
        q = agg(group_by(unique(lf), alias(expr, "a"); maintain_order = true), col("b"))
        keys_ = collect(collect(q)["a"])
        @test occursin("AGGREGATE[maintain_order: true]", explain(q)) == ordered
        values === nothing || @test (ordered_output ? keys_ : sort(keys_)) == values
    end

    # py-polars: lazyframe/test_order_observability.py::test_group_by_key_sensitivity_ordered_input
    for (expr, observing) in [
            (c, false), (udf(c), true), (udf(c; elementwise = true), false), (listed(c), true),
            (sort(c), true), (sort(c) + c, true), (min(c) + c, false), (first(c) + c, true),
        ]
        q = agg(group_by(unique(lf; maintain_order = true), alias(expr, "a")), max(col("b")))
        @test occursin("UNIQUE[maintain_order: true", explain(q)) == observing
    end

    # py-polars: lazyframe/test_order_observability.py::test_group_by_input_ordering
    ab = lazy(DataFrame((; a = [0, 1, 1])))
    unordered, ordered = unique(ab), unique(ab; maintain_order = true)
    by(input, key, expr; maintain_order = false) = explain(agg(group_by(input, key; maintain_order), expr))
    @test occursin("AGGREGATE[maintain_order: true", by(unordered, sort(c), len(); maintain_order = true))
    @test occursin("UNIQUE[maintain_order: true", by(ordered, sort(c), len()))
    @test occursin("UNIQUE[maintain_order: true", by(ordered, c, alias(first(c), "first")))
    @test occursin("UNIQUE[maintain_order: false", by(ordered, c, alias(max(c), "first")))
    @test occursin("BY [col(\"a\")]", by(unordered, sort(c), len()))
    @test occursin("BY [col(\"a\").sort(asc)]", by(ordered, sort(c), len()))

    # py-polars: lazyframe/test_order_observability.py::test_sort_key_sensitivity
    sorted = sort(lf, col("*"); stable = false)
    for expr in [c, udf(c), udf(c; elementwise = true), listed(c), min(c) + c, first(c) + c]
        out = collect(sort(sorted, expr; stable = false))
        @test collect(out["a"]) == [1, 2, 2, 3]
        @test _opt_cols(sort(out, "a", "b")) == (; a = [1, 2, 2, 3], b = ["C", "A", "B", "D"])
    end
    for expr in [cum_prod(c), cum_prod(c) + c]
        # Upstream bug: sort collapse drops the first sort although the key of the second one depends
        # on the order of the rows, so the key is computed on the unsorted frame. Upstream's test
        # switches the collapse off. Sorting the collected frame gives [1, 2, 2, 3].
        @test_broken collect(collect(sort(sorted, expr; stable = false))["a"]) == [1, 2, 2, 3]
        @test collect(sort(collect(sorted), expr; stable = false)["a"]) == [1, 2, 2, 3]
    end

    # py-polars: lazyframe/test_order_observability.py::test_filter_sensitivity
    for (expr, observing) in [
            (c, false), (udf(c), true), (udf(c; elementwise = true), false), (listed(c), true),
            (cum_prod(c), true), (cum_prod(c) + c, true), (min(c) + c, false), (first(c) + c, true),
        ]
        q = unique(filter(sorted, expr > 0))
        @test occursin("SORT BY", explain(q)) == observing
        @test _opt_cols(sort(collect(q), "a", "b")) == (; a = [1, 2, 2, 3], b = ["C", "A", "B", "D"])
    end

    # py-polars: lazyframe/test_order_observability.py::test_with_columns_sensitivity
    lf = lazy(DataFrame((; a = [2, 4, 1, 3], b = ["A", "C", "B", "D"])))
    b = col("b")
    plus = alias(unique(c + 1), "c")
    for (exprs, observing, unordered_columns) in [
            ([c], true, String[]),
            ([c, b], true, String[]),
            ([unique(c)], true, ["a"]),
            ([min(c)], true, String[]),
            ([prod(c)], true, String[]),
            ([unique(c), b], true, ["a"]),
            ([unique(c), unique(b)], false, ["a", "b"]),
            ([min(c), min(b)], false, String[]),
            ([prod(c), null_count(b)], false, String[]),
            ([unique(b)], true, ["b"]),
            ([unique(c), unique(b), alias(c, "c")], true, ["a", "b"]),
            ([unique(c), unique(b), plus], false, ["a", "b", "c"]),
            ([min(c), min(b), alias(min(c + 1), "c")], false, String[]),
            ([prod(c), null_count(b), alias(prod(c + 1), "c")], false, String[]),
        ]
        q = unique(with_columns(sort(lf, "a"; stable = false), exprs...); maintain_order = true)
        @test occursin("UNIQUE[maintain_order: true", explain(q)) == observing
        out = collect(q)
        eager = unique(with_columns(sort(collect(lf), "a"), exprs...); maintain_order = true)
        @test names(out) == names(eager)
        for n in names(out)
            order = n in unordered_columns ? sort : identity
            @test order(collect(out[n])) == order(collect(eager[n]))
        end
    end

    # py-polars: lazyframe/test_order_observability.py::test_reverse_non_order_observe
    x = col("x")
    base = unique(lazy(DataFrame((; x = [0, 1, 2, 3, 4]))); maintain_order = true)
    for (expr, observing, value) in [(sum(reverse(x)), false, 10), (last(reverse(x)), true, 0)]
        q = select(base, expr)
        @test occursin("UNIQUE[maintain_order: $observing", explain(q))
        @test _opt_cols(q) == (; x = [value])
    end
    q = select(base, alias(lit([0, 1, 2, 3, 4]), "x"), alias(reverse(x), "x_reverse"))
    @test occursin("UNIQUE[maintain_order: true", explain(q))
    @test _opt_cols(q) == (; x = [0, 1, 2, 3, 4], x_reverse = [4, 3, 2, 1, 0])
end

@testset "order simplification" begin
    a = col("a")
    # py-polars: lazyframe/test_order_observability.py::test_order_optimize_cspe_26277
    lf = sort(lazy(DataFrame((; x = [1, 2]))), "x"; stable = false)
    q1 = concat([lf, lf])
    q = with_columns(sort(concat([q1, q1]), "x"; stable = false), col("x"))
    @test _opt_cols(q) == (; x = [1, 1, 1, 1, 2, 2, 2, 2])

    # py-polars: lazyframe/test_order_observability.py::test_order_optimize_simple_projection_bidirectional_propagation
    lf = lazy(DataFrame((; a = [1], b = [1])))
    swapped(mo_group, mo_unique) = unique(
        select(agg(group_by(lf, "a"; maintain_order = mo_group), first(col("b"))), col("b"), a);
        maintain_order = mo_unique,
    )
    @test occursin("AGGREGATE[maintain_order: false]", explain(swapped(true, false)))
    @test occursin("UNIQUE[maintain_order: false", explain(swapped(false, true)))

    # py-polars: lazyframe/test_order_observability.py::test_order_simplify_exprs
    base = lazy(DataFrame((; a = [0, 1, 2, 3, 4])))
    q = with_columns(base, alias(sort(sort(sort(a) + 1); rev = true), "rev"))
    @test occursin("(col(\"a\") + 1).sort(desc).alias", explain(q))
    @test _opt_cols(q) == (; a = [0, 1, 2, 3, 4], rev = [5, 4, 3, 2, 1])
    plan(expr) = explain(select(lf, expr))
    @test occursin("(\"a\").sort(asc)]", plan(sort(sort(a))))
    @test occursin("col(\"a\").unique()", plan(unique(sort(a))))
    @test occursin("col(\"a\").unique()", plan(unique(sort_by(a, "b"))))
    @test occursin("col(\"a\").sort(asc).unique_stable()", plan(unique(sort(a); maintain_order = true)))
end

@testset "sort collapse" begin
    df = DataFrame((; col0 = [2, 1, 2, missing, 1, 2], col1 = [1.0, 3.0, NaN, 2.0, 3.0, missing]))
    indexed = with_row_index(df)
    # py-polars: lazyframe/test_sort_collapse.py::test_sort_node_collapse
    # fixed values in place of hypothesis' frames
    for key1 in ("col0", "col1"), key2 in ("col0", "col1"), mo1 in (false, true), mo2 in (false, true)
        q = select(sort(sort(lazy(indexed), key1; stable = mo1), key2; stable = mo2), col("index"))
        plan = explain(q)
        head_ = mo1 && mo2 ? "SORT BY [maintain_order: true]" : "SORT BY"
        keys_ = !mo2 || key1 == key2 ? "[col(\"$key2\")]" : "[col(\"$key2\"), col(\"$key1\")]"
        @test _opt_count(plan, "SORT BY") == 1
        @test occursin("$head_ $keys_", plan)
        eager = sort(sort(indexed, key1; stable = mo1), key2; stable = mo2)
        if mo1 && mo2
            @test collect(collect(q)["index"]) == collect(eager["index"])
        else
            # ties may come in any order, so compare the keys in the order of the returned rows
            rows = collect(collect(q)["index"]) .+ 1
            @test sort(rows) == 1:6
            @test isequal(collect(indexed[key2])[rows], collect(eager[key2]))
        end
    end

    # py-polars: lazyframe/test_sort_collapse.py::test_sort_node_collapse_multiple
    df = lazy(DataFrame((; a = [3, 2, 1], b = [6, 5, 4])))
    for mo1 in (false, true)
        for q in [
                sort(sort(df, "a", "b"; stable = mo1), "a"),
                sort(sort(df, "a"; stable = mo1), "a", "b"),
            ]
            plan = explain(q)
            @test _opt_count(plan, "SORT BY") == 1
            @test occursin((mo1 ? "SORT BY [maintain_order: true] " : "SORT BY ") * "[col(\"a\"), col(\"b\")]", plan)
            @test _opt_cols(q) == (; a = [1, 2, 3], b = [4, 5, 6])
        end
    end

    # py-polars: lazyframe/test_sort_collapse.py::test_reverse_sortedness_nulls_last_28558
    lf = lazy(DataFrame((; a = [1, 2, 3, missing, missing])))
    q = sort(reverse(sort(lf, "a"; nulls_last = true, stable = false)), "a"; rev = true, nulls_last = true, stable = false)
    @test isequal(_opt_cols(q), (; a = [3, 2, 1, missing, missing]))

    # py-polars: lazyframe/test_sort_collapse.py::test_sort_node_collapse_gather_28491
    a123 = sort(lazy(DataFrame((; a = [1, 2, 3]))), "a"; stable = false)
    for idx_rev in (false, true), rev in (false, true)
        gathered = select(a123, gather(col("a"), sort(lit(UInt32[0, 1, 2]); rev = idx_rev)))
        q = sort(gathered, "a"; rev, stable = false)
        @test _opt_cols(q) == (; a = rev ? [3, 2, 1] : [1, 2, 3])
    end

    # py-polars: lazyframe/test_sort_collapse.py::test_concat_str_numeric_input_clears_sortedness
    for (data, expected) in [([2, 10, 100], ["10", "100", "2"]), ([2.0, 10.0, 100.0], ["10.0", "100.0", "2.0"])]
        lf = lazy(DataFrame((; a = data)))
        frame_level = sort(select(sort(lf, "a"; stable = false), concat_str(col("a"))), "a"; stable = false)
        expr_level = sort(select(lf, concat_str(sort(col("a")))), "a"; stable = false)
        for q in (frame_level, expr_level)
            @test _opt_cols(q) == (; a = expected)
        end
    end
end
