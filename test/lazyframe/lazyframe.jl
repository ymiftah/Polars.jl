# Ports of py-polars' lazyframe tests. Each testset cites the upstream tests it ports.

_lf_cols(lf) = Tables.columntable(collect(lf))
_lf_rows(lf) = [Tuple(row) for row in Tables.rowtable(collect(lf))]
_lf_eq(lf, expected) = isequal(_lf_cols(lf), expected)
_lf_types(lf) = [nonmissingtype(T) for T in collect_schema(lf).types]
_lf_plan(lf; kwargs...) = explain(lf; kwargs...)

@testset "LazyFrame explain: clustering of with_columns" begin
    a = lazy(DataFrame((; a = [1, 2])))
    chain = with_columns(
        with_columns(with_columns(a, alias(col("a") * 2, "b")), alias(col("a") * 3, "c")),
        alias(col("a") * 4, "d"),
    )

    # py-polars: lazyframe/test_cwc.py::test_basic_cwc, ::test_disable_cwc
    @test occursin("""[(col("a") * 2).alias("b"), (col("a") * 3).alias("c"), (col("a") * 4).alias("d")]""", _lf_plan(chain))
    unoptimized = _lf_plan(chain; optimized = false)
    for (name, k) in (("b", 2), ("c", 3), ("d", 4))
        @test occursin("""[(col("a") * $k).alias("$name")]""", unoptimized)
    end

    # py-polars: lazyframe/test_cwc.py::test_refuse_with_deps
    deps = with_columns(with_columns(with_columns(a, alias(col("a") * 2, "b")), alias(col("b") * 3, "c")), alias(col("c") * 4, "d"))
    plan = _lf_plan(deps)
    for part in ("""[(col("a") * 2).alias("b")]""", """[(col("b") * 3).alias("c")]""", """[(col("c") * 4).alias("d")]""")
        @test occursin(part, plan)
    end

    # py-polars: lazyframe/test_cwc.py::test_partial_deps
    partial = with_columns(a, alias(col("a") * 2, "b"))
    partial = with_columns(partial, alias(col("a") * 3, "c"), alias(col("b") * 4, "d"), alias(col("a") * 5, "e"))
    partial = with_columns(partial, alias(col("b") * 6, "f"))
    plan = _lf_plan(partial)
    @test occursin("""[(col("b") * 4).alias("d"), (col("b") * 6).alias("f")]""", plan)
    @test occursin("""[(col("a") * 2).alias("b"), (col("a") * 3).alias("c"), (col("a") * 5).alias("e")]""", plan)

    # py-polars: lazyframe/test_cwc.py::test_swap_remove
    swap = with_columns(a, alias(col("a") * 2, "b"))
    swap = with_columns(swap, alias(col("b") * 6, "f"), alias(col("a") * 3, "c"), alias(col("b") * 4, "d"), alias(col("b") * 5, "e"))
    @test _lf_eq(swap, (; a = [1, 2], b = [2, 4], f = [12, 24], c = [3, 6], d = [8, 16], e = [10, 20]))
    plan = _lf_plan(swap)
    @test occursin("""[(col("b") * 6).alias("f"), (col("b") * 4).alias("d"), (col("b") * 5).alias("e")]""", plan)
    @test occursin("""[(col("a") * 2).alias("b"), (col("a") * 3).alias("c")]""", plan)
    @test occursin("simple π", plan)

    # py-polars: lazyframe/test_cwc.py::test_try_remove_simple_project
    q = with_columns(with_columns(a, alias(col("a") * 2, "b")), alias(col("a") * 4, "d"), alias(col("b") * 3, "c"))
    @test _lf_eq(q, (; a = [1, 2], b = [2, 4], d = [4, 8], c = [6, 12]))
    plan = _lf_plan(q)
    @test occursin("""[(col("a") * 2).alias("b"), (col("a") * 4).alias("d")]""", plan)
    @test occursin("""[(col("b") * 3).alias("c")]""", plan)
    @test !occursin("simple π", plan)
    q = with_columns(with_columns(a, alias(col("a") * 2, "b")), alias(col("b") * 3, "c"), alias(col("a") * 4, "d"))
    @test _lf_eq(q, (; a = [1, 2], b = [2, 4], c = [6, 12], d = [4, 8]))
    plan = _lf_plan(q)
    @test occursin("""[(col("a") * 2).alias("b"), (col("a") * 4).alias("d")]""", plan)
    @test occursin("""[(col("b") * 3).alias("c")]""", plan)
    @test occursin("simple π", plan)

    # py-polars: lazyframe/test_cwc.py::test_cwc_with_internal_aliases
    ab = lazy(DataFrame((; a = [1, 2], b = [3, 4])))
    q = with_columns(with_columns(ab, alias(any_horizontal(alias(col("a") == 2, "b")), "c")), alias(col("b") * 3, "d"))
    @test occursin("""[(col("a") == 2).alias("c"), (col("b") * 3).alias("d")]""", _lf_plan(q))
    @test _lf_eq(q, (; a = [1, 2], b = [3, 4], c = [false, true], d = [9, 12]))
end

@testset "LazyFrame with_columns: chains that the optimizer rewrites" begin
    # py-polars: lazyframe/test_cwc.py::test_read_of_pushed_column_16436
    lf = lazy(DataFrame((; x = [1.12, 2.21, 4.2, 3.21], y = [2.11, 3.32, 2.1, 6.12])))
    lf = with_columns(lf, alias(col("y") / col("x"), "z"))
    lf = with_columns(lf, alias(when(is_infinite(col("z")), 0, col("z")), "z"))
    @test _lf_cols(fill_nan(lf, 0)).z ≈ [2.11 / 1.12, 3.32 / 2.21, 2.1 / 4.2, 6.12 / 3.21]

    # py-polars: lazyframe/test_cwc.py::test_multiple_simple_projections_16435
    lf = lazy(DataFrame((; a = [1])))
    lf = with_columns(lf, alias(col("a"), "b"))
    lf = with_columns(lf, alias(col("b"), "c"))
    lf = with_columns(lf, alias(lit(2), "l2a"))
    lf = with_columns(lf, alias(col("l2a"), "l2b"))
    lf = with_columns(lf, alias(lit(3), "m"))
    @test _lf_eq(lf, (; a = [1], b = [1], c = [1], l2a = [2], l2b = [2], m = [3]))

    # py-polars: lazyframe/test_cwc.py::test_reverse_order
    lf = lazy(DataFrame((; a = [1], b = [2])))
    lf = with_columns(lf, alias(col("a"), "a"), alias(col("b"), "b"), alias(col("a") * col("b"), "c"))
    lf = with_columns(lf, alias(col("a"), "x"), alias(col("b"), "y"))
    lf = with_columns(lf, alias(col("a"), "b"), alias(col("b"), "a"))
    @test _lf_eq(lf, (; a = [2], b = [1], c = [2], x = [1], y = [2]))

    start = with_columns(lazy(DataFrame((; x = [true]))), alias(lit(false), "x"))
    # py-polars: lazyframe/test_cwc.py::test_realias_of_unread_column_16530
    q = with_columns(with_columns(start, alias(!col("x"), "y")), alias(lit(false), "y"))
    @test count("WITH_COLUMNS", _lf_plan(q)) == 1
    @test _lf_eq(q, (; x = [false], y = [false]))

    # py-polars: lazyframe/test_cwc.py::test_realias_with_dependencies
    q = with_columns(with_columns(start, alias(!col("x"), "y")), alias(lit(false), "y"), alias(col("y") | true, "z"))
    @test count("WITH_COLUMNS", _lf_plan(q)) == 3
    @test _lf_eq(q, (; x = [false], y = [false], z = [true]))

    # py-polars: lazyframe/test_cwc.py::test_refuse_pushdown_with_aliases
    q = with_columns(with_columns(start, alias(lit(true), "y")), alias(lit(false), "y"), alias(col("y") | true, "z"))
    @test count("WITH_COLUMNS", _lf_plan(q)) == 2
    @test _lf_eq(q, (; x = [false], y = [false], z = [true]))

    # py-polars: lazyframe/test_cwc.py::test_neighbour_live_expr
    q = with_columns(lazy(DataFrame((; x = [true]))), alias(lit(false), "y"))
    q = with_columns(q, alias(lit(false), "x"), alias(col("x") | false, "z"))
    @test count("WITH_COLUMNS", _lf_plan(q)) == 1
    @test _lf_eq(q, (; x = [false], y = [false], z = [true]))

    # py-polars: lazyframe/test_cwc.py::test_cluster_with_columns_collect_all_panic_26092
    lf = lazy(DataFrame(NamedTuple()))
    lf = with_columns(lf, alias(cast(lit(1.0), Float64), "numbers1"))
    lf = with_columns(lf, alias(cast(lit(2.0), Float64), "numbers2"))
    for _ in 1:2
        @test _lf_eq(lf, (; numbers1 = [1.0], numbers2 = [2.0]))
    end

    # py-polars: lazyframe/test_cwc.py::test_cluster_with_columns_use_existing_names_26456
    q = with_columns(lazy(DataFrame((; a = [1, 2, 3]))), alias(lit(1), "b"))
    q = with_columns(q, col("a") + 1, col("b") + col("a"))
    @test _lf_eq(q, (; a = [2, 3, 4], b = [2, 3, 4]))

    # py-polars: lazyframe/test_cwc.py::test_cluster_with_columns_prune_col
    q = with_columns(lazy(DataFrame((; foo = [0.5, 1.7, 3.2], bar = [4.1, 1.5, 9.2]))), alias(col("foo"), "buzz"))
    q = with_columns(q, col("buzz"), col("foo") * 2.0)
    @test count("WITH_COLUMNS", _lf_plan(q)) == 1
    @test _lf_eq(q, (; foo = [1.0, 3.4, 6.4], bar = [4.1, 1.5, 9.2], buzz = [0.5, 1.7, 3.2]))
    q = with_columns(with_columns(lazy(DataFrame((; a = [1]))), col("a")), col("b"))
    @test_throws PolarsError collect(q)
end

@testset "LazyFrame cache" begin
    lf = lazy(DataFrame((; a = [1, 2, 3], b = [3, 4, 5], c = ["x", "y", "z"])))
    added = cache(select(lf, alias(col("a") + col("b"), "a"), col("c")))
    multiplied = cache(select(lf, alias(col("a") * col("b"), "a"), col("c")))

    # py-polars: lazyframe/test_lazyframe.py::test_lazy_cache_same_key
    joined(x, y) = sort(select(innerjoin(x, y, col("c"); suffix = "_mult"), alias(col("a") - col("a_mult"), "a"), col("c")), "c")
    @test _lf_eq(joined(multiplied, added), (; a = [-1, 2, 7], c = ["x", "y", "z"]))

    # py-polars: lazyframe/test_lazyframe.py::test_lazy_cache_hit
    q = joined(added, added)
    @test _lf_eq(q, (; a = [0, 0, 0], c = ["x", "y", "z"]))
    ids(plan) = [m[1] for m in eachmatch(r"CACHE\[id: (.*)\]", plan)]
    found = ids(explain(q))
    @test length(found) == 2 && allequal(found)

    # py-polars: lazyframe/test_lazyframe.py::test_cache_hit_with_proj_and_pred_pushdown
    cached = cache(lf)
    both = concat([cached, cached])
    for (q, expected) in [
            (select(both, "a", "b"), (; a = repeat([1, 2, 3], 2), b = repeat([3, 4, 5], 2))),
            (filter(both, col("a") != 0), (; a = repeat([1, 2, 3], 2), b = repeat([3, 4, 5], 2), c = repeat(["x", "y", "z"], 2))),
        ]
        @test _lf_eq(q, expected)
        found = ids(explain(q))
        @test length(found) == 2 && allequal(found)
    end

    # py-polars: lazyframe/test_lazyframe.py::test_cache_hit_child_removal
    q = cache(sort(lazy(DataFrame((; a = [1, 2, 3]))), "a"))
    q1 = concat([unique(q), unique(q)])
    q2 = concat([unique(q), unique(q; keep = :none)])
    for q in (q1, q2)
        plan = explain(q)
        @test !occursin("SORT", plan)
        found = ids(plan)
        @test length(found) == 2 && allequal(found)
        values = _lf_cols(q).a
        @test sort(values[1:3]) == [1, 2, 3]
        @test sort(values[4:6]) == [1, 2, 3]
    end

    # py-polars: lazyframe/test_lazyframe.py::test_lazy_cache_parallel
    evaluated = Threads.Atomic{Int}(0)
    counted(counter) = map_batches(s -> (Threads.atomic_add!(counter, 1); s), col("a"); return_type = Int64)
    one = lazy(DataFrame((; a = [1])))
    base = cache(select(one, counted(evaluated)))
    q = concat([select(base, col("a") + k) for k in 1:3])
    @test evaluated[] == 0
    @test _lf_cols(q).a == [2, 3, 4]
    @test evaluated[] == 1

    # py-polars: lazyframe/test_lazyframe.py::test_lazy_cache_nested_parallel
    inner, outer = Threads.Atomic{Int}(0), Threads.Atomic{Int}(0)
    lf_inner = cache(select(one, counted(inner)))
    lf_outer = cache(select(select(lf_inner, col("a") + 1), counted(outer)))
    q = concat([select(lf_outer, col("a") + 2), select(lf_outer, col("a") + 3)])
    @test inner[] == 0 && outer[] == 0
    @test _lf_cols(q).a == [4, 5]
    @test inner[] == 1 && outer[] == 1
end

@testset "LazyFrame queries with shared caches give the same result unoptimized" begin
    # py-polars: operations/test_queries.py::test_slice_pushdown_queries
    lf = cache(lazy(DataFrame((; a = 0:99))))
    q = concat([select(slice(lf, 50, 100), col("a") + 200), lf])
    expected = [250:299; 0:99]
    @test _lf_cols(q).a == expected
    @test sort(_lf_cols(unique(q)).a) == sort(expected)
    for maintain_order in (false, true)
        ordered(x) = maintain_order ? x : sort(x)
        grouped = agg(group_by(q, "a"; maintain_order))
        @test ordered(_lf_cols(grouped).a) == ordered(expected)
        first_of = select(agg(group_by(q, "a"; maintain_order), alias(first(col("a")), "b")), alias(col("b"), "a"))
        @test ordered(_lf_cols(first_of).a) == ordered(expected)
    end
end

@testset "LazyFrame: with_columns, select and filter" begin
    ldf = lazy(DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0])))

    # py-polars: lazyframe/test_lazyframe.py::test_lazy_misc
    @test _lf_eq(select(with_columns(ldf, alias(lit(1), "foo")), col("a"), col("foo")), (; a = [1, 2, 3], foo = [1, 1, 1]))
    @test _lf_cols(with_columns(ldf, alias(when(col("a") > lit(2), lit(10), lit(1)), "new"))).new == [1, 1, 10]

    # py-polars: lazyframe/test_lazyframe.py::test_apply
    doubled = map_batches(s -> 2 .* collect(s), col("a"); return_type = Int64, elementwise = true)
    new = with_columns(ldf, alias(doubled, "foo"))
    expected = (; a = [1, 2, 3], b = [1.0, 2.0, 3.0], foo = [2, 4, 6])
    @test _lf_eq(new, expected)
    @test _lf_eq(with_columns(ldf, alias(col("a") * 2, "foo")), expected)
    many = lazy(DataFrame((; a = repeat([1, 2, 3], 20), b = repeat([1.0, 2.0, 3.0], 20))))
    mapped = with_columns(many, alias(map_elements(x -> 2x, col("a"); return_type = Int64), "foo"))
    @test _lf_cols(mapped).foo == repeat([2, 4, 6], 20)

    # py-polars: lazyframe/test_lazyframe.py::test_add_eager_column
    @test length(collect_schema(ldf).names) == 2
    out = collect(with_columns(ldf, lit(Series("c", [1, 2, 3]))))
    @test collect(out["c"]) == [1, 2, 3]
    @test names(out) == ["a", "b", "c"]

    # py-polars: lazyframe/test_lazyframe.py::test_set_null
    out = with_columns(ldf, alias(when(col("a") > 1, lit(missing), 100), "foo"))
    @test isequal(_lf_cols(out).foo, [100, missing, missing])

    # py-polars: lazyframe/test_lazyframe.py::test_or
    @test _lf_rows(filter(ldf, (col("a") == 1) | (col("b") > 2))) == [(1, 1.0), (3, 3.0)]

    # py-polars: lazyframe/test_lazyframe.py::test_filter_str
    times = lazy(DataFrame((; time = ["11:11:00", "11:12:00", "11:13:00", "11:14:00"], bools = [true, false, true, false])))
    for predicate in (col("bools"), "bools")
        @test _lf_eq(select(filter(times, predicate), last(col("*"))), (; time = ["11:13:00"], bools = [true]))
    end

    # py-polars: lazyframe/test_lazyframe.py::test_filter_multiple_predicates
    abc = lazy(DataFrame((; a = [1, 1, 1, 2, 2], b = [1, 1, 2, 2, 2], c = [1, 1, 2, 3, 4])))
    expected = (; a = [1, 1, 1], b = [1, 1, 2], c = [1, 1, 2])
    @test _lf_eq(filter(abc, col("a") == 1, col("b") <= 2), expected)
    @test _lf_eq(filter(abc, [col("a") == 1, col("b") <= 2]), expected)
    @test _lf_eq(filter(abc, col("a") == 1, col("b") == 2), (; a = [1], b = [2], c = [2]))
    @test _lf_eq(filter(abc, col("c") < 4, col("a") == 2, col("b") == 2), (; a = [2], b = [2], c = [3]))
    predicates = lazy(DataFrame((; description = ["eq", "gt", "ge"], predicate = ["==", ">", ">="])))
    @test _lf_eq(select(filter(predicates, col("predicate") == "=="), "description"), (; description = ["eq"]))

    # py-polars: lazyframe/test_lazyframe.py::test_filter_seq_iterable_all_true
    ones = lazy(DataFrame((; a = [1, 1, 1], b = [1, 1, 2], c = [3, 1, 2])))
    all_rows = (; a = [1, 1, 1], b = [1, 1, 2], c = [3, 1, 2])
    for predicate in (
            [lit(true)], lit([true, true, true]), [col("c") < 9],
            collect(p for p in (col("a") > 0, col("b") > 0)),
        )
        @test _lf_eq(filter(ones, predicate), all_rows)
    end
    # A plain mask is refused, as the error says.
    @test_throws ArgumentError filter(ones, [true, true, true])

    # py-polars: lazyframe/test_lazyframe.py::test_when_then_flatten
    fb = lazy(DataFrame((; foo = [1, 2, 3], bar = [3, 4, 5])))
    q = select(fb, when(col("foo") > 1 => col("bar"), col("bar") < 3 => 10; otherwise = 30))
    @test _lf_cols(q).bar == [30, 4, 5]

    # py-polars: lazyframe/test_lazyframe.py::test_describe_plan
    one = lazy(DataFrame((; a = [1])))
    @test occursin("DF [\"a\"]", explain(one; optimized = true))
    @test occursin("DF [\"a\"]", explain(one; optimized = false))

    # py-polars: lazyframe/test_lazyframe.py::test_fold_filter
    ab = lazy(DataFrame((; a = [1, 2, 3], b = [0, 1, 2])))
    conditions = [col(c) > 1 for c in collect_schema(ab).names]
    @test _lf_rows(filter(ab, reduce(&, conditions; init = lit(true)))) == [(3, 2)]
    @test _lf_rows(filter(ab, reduce(|, conditions; init = lit(true)))) == [(1, 0), (2, 1), (3, 2)]

    # py-polars: lazyframe/test_lazyframe.py::test_lazy_method
    df = DataFrame((; a = [1, 1, 2, 2, 3, 3], b = [1, 2, 3, 4, 5, 6]))
    @test _lf_eq(lazy(lazy(df)), Tables.columntable(df))

    # py-polars: lazyframe/test_lazyframe.py::test_collect_unexpected_kwargs
    @test_throws MethodError collect(ldf; common_subexpr_elim = false)

    # py-polars: lazyframe/test_lazyframe.py::test_execute
    selected = collect(select(lazy(DataFrame((; a = [1, 2, 3, 4]))), col("a")))
    q = select(lazy(selected), alias(sum(col("a")), "sum"), alias(Polars.len(), "count"))
    @test _lf_eq(q, (; sum = [10], count = [4]))
end

@testset "LazyFrame: group_by, windows and aggregations" begin
    # py-polars: lazyframe/test_lazyframe.py::test_implode
    ldf = lazy(DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0])))
    q = agg(
        group_by(ldf, alias(col("a"), "grp"); maintain_order = true),
        suffix(implode(col("a")), "_imp"), suffix(implode(col("b")), "_imp"),
    )
    @test _lf_eq(q, (; grp = [1, 2, 3], a_imp = [[1], [2], [3]], b_imp = [[1.0], [2.0], [3.0]]))

    # py-polars: lazyframe/test_lazyframe.py::test_agg
    @test _lf_rows(min(ldf)) == [(1, 1.0)]

    # py-polars: lazyframe/test_lazyframe.py::test_count_suffix_10783
    nested = [["a", "c", "b"], ["a", "b", "c"], ["a", "d", "c"], ["c", "a", "b"]]
    df = DataFrame((; a = nested, b = nested))
    key = Lists.join(Lists.sort(col("a")), lit(""))
    out = with_columns(df, suffix(over(Polars.len(), key), "_suffix"))
    @test collect(out["len_suffix"]) == [3, 3, 1, 3]

    fruits = lazy(
        DataFrame(
            (;
                A = [1, 2, 3, 4, 5], fruits = ["banana", "banana", "apple", "apple", "banana"],
                B = [5, 4, 3, 2, 1], cars = ["beetle", "audi", "beetle", "beetle", "beetle"],
            )
        )
    )
    # py-polars: lazyframe/test_lazyframe.py::test_apply_custom_function
    group_length(name) = alias(map_elements(length, implode(col("cars")); return_type = Int64), name)
    q = agg(group_by(fruits, "fruits"), group_length("custom_1"), group_length("custom_2"), alias(count(col("cars")), "cars_count"))
    q = sort(q, "custom_1"; rev = true)
    @test _lf_eq(q, (; fruits = ["banana", "apple"], custom_1 = [3, 2], custom_2 = [3, 2], cars_count = [3, 2]))

    # py-polars: lazyframe/test_lazyframe.py::test_window_function
    @test length(collect_schema(fruits).names) == 4
    q = with_columns(
        fruits,
        alias(over(sum(col("A")), "fruits"), "fruit_sum_A"),
        alias(over(first(col("B")), "fruits"), "fruit_first_B"),
        alias(over(max(col("B")), "cars"), "cars_max_B"),
    )
    @test length(collect_schema(q).names) == 7
    result = _lf_cols(q)
    @test result.cars_max_B == [5, 4, 5, 5, 5]
    @test result.fruit_sum_A == [8, 8, 7, 7, 8]
    @test result.fruit_first_B == [5, 5, 3, 3, 5]
    @test _lf_cols(select(fruits, alias(over(first(col("B")), "fruits", "cars"), "B_first"))).B_first == [5, 4, 3, 3, 5]

    # py-polars: lazyframe/test_lazyframe.py::test_arr_namespace
    joined(x) = over(x, "fruits"; mapping_strategy = :join)
    q = select(
        fruits, col("fruits"),
        alias(Lists.min(joined(col("B"))), "min1"), alias(joined(min(col("B"))), "min2"),
        alias(Lists.max(joined(col("B"))), "max1"), alias(joined(max(col("B"))), "max2"),
        alias(Lists.sum(joined(col("B"))), "sum1"), alias(joined(sum(col("B"))), "sum2"),
        alias(Lists.mean(joined(col("B"))), "mean1"), alias(joined(mean(col("B"))), "mean2"),
    )
    result = _lf_cols(q)
    banana = result.fruits .== "banana"
    for (names_, low, high) in (((:min1, :min2), 2, 1), ((:max1, :max2), 3, 5), ((:sum1, :sum2), 5, 10), ((:mean1, :mean2), 2.5, 10 / 3))
        for name in names_
            @test result[name] == ifelse.(banana, high, low)
        end
    end

    # py-polars: lazyframe/test_lazyframe.py::test_group_by
    g = lazy(DataFrame((; a = [1.0, missing, 3.0, 4.0], b = [5.0, 2.5, -3.0, 2.0], grp = ["a", "a", "b", "b"])))
    for key in ("grp", col("grp"))
        @test _lf_eq(sort(agg(group_by(g, key), mean(col("a"))), "grp"), (; grp = ["a", "b"], a = [1.0, 3.5]))
    end
    q = sort(agg(group_by(g, "grp"), mean(col("a")), mean(col("b"))), "grp")
    @test _lf_eq(q, (; grp = ["a", "b"], a = [1.0, 3.5], b = [3.75, -0.5]))

    # py-polars: lazyframe/test_lazyframe.py::test_custom_group_by
    c = lazy(DataFrame((; a = [1, 2, 1, 1], b = ["a", "b", "c", "c"])))
    q = agg(group_by(c, "b"; maintain_order = true), map_elements(x -> sum(x), implode(col("a")); return_type = Int64))
    @test _lf_rows(q) == [("a", 1), ("b", 2), ("c", 2)]

    # py-polars: lazyframe/test_lazyframe.py::test_argminmax
    am = lazy(DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 1, 2, 2, 2])))
    exprs = (alias(arg_min(col("a")), "min"), alias(arg_max(col("a")), "max"))
    @test _lf_eq(select(am, exprs...), (; min = [0], max = [4]))
    @test _lf_eq(agg(group_by(am, "b"; maintain_order = true), exprs...), (; b = [1, 2], min = [0, 0], max = [1, 2]))

    # py-polars: lazyframe/test_lazyframe.py::test_quantile_filtered_agg
    qf = lazy(DataFrame((; group = repeat([0, 1]; inner = 4), value = repeat([1, 2, 3, 4], 2))))
    q = agg(group_by(qf, "group"), quantile(filter(col("value"), col("value") < 2), 0.5))
    @test _lf_cols(q).value == [1.0, 1.0]

    # py-polars: lazyframe/test_lazyframe.py::test_predicate_count_vstack
    l1 = lazy(DataFrame((; k = ["x", "y"], v = [3, 2])))
    l2 = lazy(DataFrame((; k = ["x", "y"], v = [5, 7])))
    @test _lf_cols(filter(concat([l1, l2]), over(Polars.len(), "k") == 2)).v == [3, 2, 5, 7]

    # py-polars: lazyframe/test_lazyframe.py::test_head_group_by
    prices = lazy(
        DataFrame(
            (;
                commodity = [fill("Wheat", 4); fill("Corn", 5)],
                location = [fill("StPaul", 3); fill("Chicago", 6)],
                seller = ["Bob", "Charlie", "Susan", "Paul", "Ed", "Mary", "Paul", "Charlie", "Norman"],
                price = [1.0, 0.7, 0.8, 0.55, 2.0, 3.0, 2.4, 1.8, 2.1],
            )
        )
    )
    q = agg(
        group_by(sort(prices, "price"; rev = true), "commodity", "location"; maintain_order = true),
        keep_name(head(Polars.Selectors.as_expr(exclude("commodity", "location")), 2)),
    )
    q = explode(q, ["seller", "price"]; empty_as_null = false)
    @test _lf_rows(q) == [
        ("Corn", "Chicago", "Mary", 3.0), ("Corn", "Chicago", "Paul", 2.4), ("Wheat", "StPaul", "Bob", 1.0),
        ("Wheat", "StPaul", "Susan", 0.8), ("Wheat", "Chicago", "Paul", 0.55),
    ]
    letters = lazy(DataFrame((; letters = ["c", "c", "a", "c", "a", "b"], nrs = 1:6)))
    for (pick, nrs) in ((tail, [3, 5, 6, 2, 4]), (head, [3, 5, 6, 1, 2]))
        q = sort(explode(agg(group_by(letters, "letters"), pick(col("nrs"), 2)), "nrs"), "letters")
        @test _lf_eq(q, (; letters = ["a", "a", "b", "c", "c"], nrs))
    end

    # py-polars: lazyframe/test_lazyframe.py::test_group_lengths
    gl = lazy(DataFrame((; group = ["A", "A", "A", "B", "B", "B", "B"], id = ["1", "1", "2", "3", "4", "3", "5"])))
    q = agg(group_by(gl, "group"; maintain_order = true), alias(count(unique(col("id"))), "unique_len"))
    @test _lf_eq(q, (; group = ["A", "B"], unique_len = [2, 3]))
end

@testset "LazyFrame: expression results" begin
    ldf = lazy(DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0])))
    one_column(lf) = only(values(_lf_cols(lf)))

    # py-polars: lazyframe/test_lazyframe.py::test_gather_every
    wxyz = lazy(DataFrame((; a = [1, 2, 3, 4], b = ["w", "x", "y", "z"])))
    @test _lf_eq(select(wxyz, gather_every(col("*"), 2)), (; a = [1, 3], b = ["w", "y"]))
    @test _lf_eq(select(wxyz, gather_every(col("*"), 2; offset = 1)), (; a = [2, 4], b = ["x", "z"]))

    # py-polars: lazyframe/test_lazyframe.py::test_arg_unique
    @test one_column(select(lazy(DataFrame((; a = [4, 1, 4]))), arg_unique(col("a")))) == UInt32[0, 1]
    @test _lf_types(select(lazy(DataFrame((; a = [4, 1, 4]))), arg_unique(col("a")))) == [UInt32]

    # py-polars: lazyframe/test_lazyframe.py::test_arg_sort
    @test one_column(select(lazy(DataFrame((; a = [4, 1, 3]))), arg_sort(col("a")))) == [1, 2, 0]

    # py-polars: lazyframe/test_lazyframe.py::test_is_null_is_not_null
    nrs = lazy(DataFrame((; nrs = [1, 2, missing])))
    q = select(nrs, alias(is_null(col("nrs")), "is_null"), alias(is_not_null(col("nrs")), "not_null"))
    @test _lf_eq(q, (; is_null = [false, false, true], not_null = [true, true, false]))

    # py-polars: lazyframe/test_lazyframe.py::test_is_nan_is_not_nan
    q = select(lazy(DataFrame((; nrs = [1, 2, NaN]))), alias(is_nan(col("nrs")), "is_nan"), alias(!is_nan(col("nrs")), "not_nan"))
    @test _lf_eq(q, (; is_nan = [false, false, true], not_nan = [true, true, false]))

    # py-polars: lazyframe/test_lazyframe.py::test_is_finite_is_infinite
    q = select(lazy(DataFrame((; nrs = [1, 2, Inf]))), alias(is_infinite(col("nrs")), "is_inf"), alias(is_finite(col("nrs")), "not_inf"))
    @test _lf_eq(q, (; is_inf = [false, false, true], not_inf = [true, true, false]))

    # py-polars: lazyframe/test_lazyframe.py::test_len
    @test one_column(select(ldf, count(col("a")))) == [3]

    # py-polars: lazyframe/test_lazyframe.py::test_cum_agg
    @testset "cum_agg: $T" for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float16, Float32, Float64)
        lf = lazy(DataFrame((; a = T[1, 2, 3, 2])))
        @test _lf_types(lf) == [T]
        small = T in (Int8, Int16, UInt8, UInt16)
        for (f, expected, out_type) in (
                (cum_min, [1, 1, 1, 1], T), (cum_max, [1, 2, 3, 3], T),
                (cum_sum, [1, 3, 6, 8], small ? Int64 : T),
                (cum_prod, [1, 2, 6, 12], small || T in (Int32, UInt32) ? Int64 : T),
            )
            q = select(lf, f(col("a")))
            @test one_column(q) == expected
            @test _lf_types(q) == [out_type]
        end
    end

    # py-polars: lazyframe/test_lazyframe.py::test_ceil, ::test_floor
    for (f, expected) in ((ceil, [2.0, 2.0, 3.0]), (floor, [1.0, 1.0, 3.0]))
        @test one_column(select(lazy(DataFrame((; a = [1.8, 1.2, 3.0]))), f(col("a")))) == expected
        q = select(ldf, f(col("a")))
        @test one_column(q) == [1, 2, 3]
        @test _lf_types(q) == [Int64]
    end

    # py-polars: lazyframe/test_lazyframe.py::test_round, ::test_truncate, ::test_round_mode
    rounded(T, n, expr) = only(one_column(select(lazy(DataFrame((; value = [T(n)]))), expr(col("value")))))
    @testset "round: $T" for T in (Float16, Float32, Float64)
        # Upstream compares with a relative tolerance of 1e-5. These are the values for a `Float64`.
        exact = Dict(1234.00000254495 => 1234.0000025449, 1835.665 => 1835.66, -1835.665 => -1835.66)
        for (n, ndigits, expected) in [
                (1.005, 2, 1.0), (1234.00000254495, 10, 1234.000002545), (1835.665, 2, 1835.67),
                (-1835.665, 2, -1835.67), (2.49, 0, 2.0), (123.45678, 2, 123.46), (1254, 2, 1254.0),
                (1254, 0, 1254.0), (123.55, 0, 124.0), (123.55, 1, 123.6), (-1.23456789, 6, -1.234568),
                (1.0e-5, 5, 0.00001), (1.0e-20, 20, 1.0e-20), (1.0e20, 2, 1.0e20),
            ]
            @test isequal(rounded(T, n, x -> round(x, ndigits)), T(T === Float64 ? get(exact, n, expected) : expected))
        end
        for (n, ndigits, expected) in [
                (1.005, 2, 1.0), (1835.665, 2, 1835.66), (-1835.665, 2, -1835.66), (2.49, 0, 2.0),
                (123.45678, 2, 123.45), (1254, 2, 1254.0), (1254, 0, 1254.0), (123.55, 0, 123.0),
                (123.55, 1, 123.5), (1.0e20, 2, 1.0e20),
            ]
            @test isequal(rounded(T, n, x -> round(x, ndigits; mode = :to_zero)), T(expected))
        end
        for (n, ndigits, even, away) in [
                (0.5, 0, 0.0, 1.0), (1.5, 0, 2.0, 2.0), (2.5, 0, 2.0, 3.0), (-0.5, 0, -0.0, -1.0),
                (-1.5, 0, -2.0, -2.0), (2.25, 1, 2.2, 2.3), (2.75, 1, 2.8, 2.8), (-2.25, 1, -2.2, -2.3),
            ]
            @test rounded(T, n, x -> round(x, ndigits; mode = :half_to_even)) == T(even)
            @test rounded(T, n, x -> round(x, ndigits; mode = :half_away_from_zero)) == T(away)
        end
    end

    # py-polars: lazyframe/test_lazyframe.py::test_dot
    @test one_column(select(lazy(DataFrame((; a = [1.8, 1.2, 3.0], b = [3.2, 1, 2]))), dot(col("a"), col("b")))) == [12.96]

    # py-polars: lazyframe/test_lazyframe.py::test_sort
    @test one_column(select(lazy(DataFrame((; a = [1, 2, 3, 2]))), sort(col("a")))) == [1, 2, 2, 3]

    # py-polars: lazyframe/test_lazyframe.py::test_lazy_columns
    @test collect_schema(select(lazy(DataFrame((; a = [1], b = [1], c = [1]))), "a", "c")).names == (:a, :c)

    # py-polars: lazyframe/test_lazyframe.py::test_interpolate
    gap = DataFrame((; a = [1, missing, 3]))
    @test collect(select(gap, interpolate(col("a")))["a"]) == [1, 2, 3]
    @test one_column(select(lazy(gap), interpolate(col("*")))) == [1, 2, 3]

    # py-polars: lazyframe/test_lazyframe.py::test_fill_nan
    nans = DataFrame((; a = [1.0, NaN, 3.0]))
    @test collect(fill_nan(nans, 2.0)["a"]) == [1.0, 2.0, 3.0]
    @test one_column(fill_nan(lazy(nans), 2.0)) == [1.0, 2.0, 3.0]
    @test isequal(one_column(fill_nan(lazy(nans), missing)), [1.0, missing, 3.0])
    @test one_column(select(lazy(nans), fill_nan(col("a"), 2))) == [1.0, 2.0, 3.0]
    steps = lazy(DataFrame((; a = [missing, 1, missing, missing, missing, -8, missing, missing, 10])))
    @test isequal(
        one_column(select(steps, interpolate(col("a"); method = :nearest))),
        [missing, 1, 1, -8, -8, -8, -8, 10, 10],
    )

    # py-polars: lazyframe/test_lazyframe.py::test_fill_null, ::test_backward_fill
    holes = lazy(DataFrame((; a = [1.0, missing, 3.0])))
    @test one_column(select(holes, fill_null(col("a"); strategy = :min))) == [1.0, 1.0, 3.0]
    @test one_column(fill_null(holes, 2)) == [1.0, 2.0, 3.0]
    @test_throws UndefKeywordError fill_null(col("a"))
    q = select(holes, fill_null(col("a"); strategy = :backward))
    @test one_column(q) == [1.0, 3.0, 3.0]
    @test _lf_types(q) == [Float64]

    # py-polars: lazyframe/test_lazyframe.py::test_rolling
    A = lazy(DataFrame((; A = [1, 2, 3, 4, 5])))
    q = select(
        A,
        alias(rolling_min(col("A"), 3; min_samples = 1), "1"), alias(rolling_min(col("A"), 3), "1b"),
        alias(rolling_mean(col("A"), 3; min_samples = 1), "2"), alias(rolling_mean(col("A"), 3), "2b"),
        alias(rolling_max(col("A"), 3; min_samples = 1), "3"), alias(rolling_max(col("A"), 3), "3b"),
        alias(rolling_sum(col("A"), 3; min_samples = 1), "4"), alias(rolling_sum(col("A"), 3), "4b"),
        alias(round(rolling_std(col("A"), 3), 1), "std"), alias(round(rolling_var(col("A"), 3), 1), "var"),
    )
    n = missing
    expected = [
        [1, 1, 1, 2, 3], [n, n, 1, 2, 3], [1.0, 1.5, 2.0, 3.0, 4.0], [n, n, 2.0, 3.0, 4.0],
        [1, 2, 3, 4, 5], [n, n, 3, 4, 5], [1, 3, 6, 9, 12], [n, n, 6, 9, 12],
        [n, n, 1.0, 1.0, 1.0], [n, n, 1.0, 1.0, 1.0],
    ]
    @test isequal(collect(values(_lf_cols(q))), expected)
    result = _lf_cols(
        select(
            A, alias(round(rolling_std(col("A"), 3; min_samples = 1), 4), "std"),
            alias(round(rolling_var(col("A"), 3; min_samples = 1), 1), "var"),
        )
    )
    @test ismissing(result.std[1]) && ismissing(result.var[1])

    # py-polars: lazyframe/test_lazyframe.py::test_arithmetic
    a = col("a")
    q = select(
        ldf,
        alias(mod(a, 2), "1"), alias(mod(2, a), "2"), alias(fld(1, a), "3"), alias(1 * a, "4"),
        alias(1 + a, "5"), alias(1 - a, "6"), alias(fld(a, 2), "7"), alias(a * 2, "8"),
        alias(a + 2, "9"), alias(a - 2, "10"), alias(-a, "11"),
    )
    @test collect(values(_lf_cols(q))) == [
        [1, 0, 1], [0, 0, 2], [1, 0, 0], [1, 2, 3], [2, 3, 4], [0, -1, -2],
        [0, 1, 1], [2, 4, 6], [3, 4, 5], [-1, 0, 1], [-1, -2, -3],
    ]

    # py-polars: lazyframe/test_lazyframe.py::test_float_floor_divide
    @test one_column(with_columns(lazy(DataFrame((; x = [10.4]))), fld(col("x"), 0.5))) == [20.0]
end

@testset "LazyFrame: head, tail, joins and correlations" begin
    fruits = fruits_cars_df()
    all_cols = Tables.columntable(fruits)
    rows(r) = map(column -> column[r], all_cols)
    # py-polars: lazyframe/test_lazyframe.py::test_limit, ::test_head, ::test_tail, ::test_last, ::test_first
    @test _lf_eq(Polars.limit(lazy(fruits), 1), rows(1:1))
    @test _lf_eq(head(lazy(fruits), 2), rows(1:2))
    @test _lf_eq(tail(lazy(fruits), 2), rows(4:5))
    @test _lf_eq(tail(lazy(fruits), 1), rows(5:5))
    @test _lf_eq(head(lazy(fruits), 1), rows(1:1))
    @test _lf_eq(select(lazy(fruits), last(col("*"))), rows(5:5))
    @test _lf_eq(select(lazy(fruits), first(col("*"))), rows(1:1))

    # py-polars: lazyframe/test_lazyframe.py::test_join_suffix
    left = DataFrame((; a = ["a", "b", "a", "z"], b = [1, 2, 3, 4], c = [6, 5, 4, 3]))
    right = DataFrame((; a = ["b", "c", "b", "a"], b = [0, 3, 9, 6], c = [1, 0, 2, 1]))
    expected_names = ["a", "b", "c", "b_bar", "c_bar"]
    @test names(innerjoin(left, right, col("a"); suffix = "_bar")) == expected_names
    @test names(collect(innerjoin(lazy(left), lazy(right), col("a"); suffix = "_bar"))) == expected_names

    eras = lazy(DataFrame((; era = [1, 1, 1, 2, 2, 2], prediction = [2, 4, 5, 190, 1, 4], target = [1, 3, 2, 1, 43, 3])))
    by_era(expr) = _lf_cols(agg(group_by(eras, "era"; maintain_order = true), alias(expr, "c"))).c
    # py-polars: lazyframe/test_lazyframe.py::test_spearman_corr, ::test_pearson_corr
    @test by_era(spearman_rank_corr(col("prediction"), col("target"))) ≈ [0.5, -1.0]
    @test by_era(cor(col("prediction"), col("target"))) ≈ [0.6546536707079772, -5.477514993831792e-1]

    # py-polars: lazyframe/test_lazyframe.py::test_spearman_corr_ties
    ties = DataFrame((; a = [1, 1, 1, 2, 3, 7, 4], b = [4, 3, 2, 2, 4, 3, 1]))
    a, b = col("a"), col("b")
    out = select(
        lazy(ties), alias(spearman_rank_corr(a, b), "a1"),
        alias(cor(rank(a; method = :min), rank(b; method = :min)), "a2"), alias(cor(rank(a; method = :average), rank(b; method = :average)), "a3"),
    )
    @test only.(collect(values(_lf_cols(out)))) ≈ [-0.19048482943986483, -0.17223653586587362, -0.19048482943986483]
    # `rank` defaults to `:dense` here, where upstream's defaults to `:average`.
    @test only(_lf_cols(select(lazy(ties), alias(cor(rank(a), rank(b)), "dense"))).dense) ≈ -0.19833220700547943

    # py-polars: lazyframe/test_lazyframe.py::test_null_count
    @test _lf_rows(null_count(lazy(DataFrame((; a = [1, 2, missing, 2], b = [missing, 3, missing, 3]))))) == [(1, 2)]

    # py-polars: lazyframe/test_lazyframe.py::test_lazy_concat
    sink = kitchen_sink_df()
    out = concat([lazy(sink), lazy(sink)])
    @test size(collect(out)) == (8, 6)
    @test _lf_eq(out, Tables.columntable(vstack(sink, sink)))
    @test isequal(_lf_cols(out).int, [1, 2, 3, missing, 1, 2, 3, missing])

    # py-polars: lazyframe/test_lazyframe.py::test_self_join
    staff = lazy(DataFrame((; employee_id = [100, 101, 102], employee_name = ["James", "Alice", "Bob"], manager_id = [missing, 100, 101])))
    out = leftjoin(staff, staff, col("manager_id"), col("employee_id"))
    out = select(out, col("employee_id"), col("employee_name"), alias(col("employee_name_right"), "manager_name"))
    @test _lf_eq(sort(out, "employee_id"), (; employee_id = [100, 101, 102], employee_name = ["James", "Alice", "Bob"], manager_name = [missing, "James", "Alice"]))

    # py-polars: lazyframe/test_lazyframe.py::test_update_schema_after_projection_pd_t4157
    empty = lazy(DataFrame((; c0 = Int[], c1 = Int[], c2 = Int[])))
    out = collect(select(drop(rename(empty, "c2" => "c2_"), "c2_"), col("c0")))
    @test names(out) == ["c0"]

    # py-polars: lazyframe/test_lazyframe.py::test_type_coercion_unknown_4190
    q = with_columns(lazy(DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))), col("a") & fill_null(col("a"), true))
    @test _lf_rows(q) == [(1, 1), (2, 2), (3, 3)]

    # py-polars: lazyframe/test_lazyframe.py::test_unique_length_multiple_columns
    u = lazy(DataFrame((; a = [1, 1, 1, 2, 3], b = [100, 100, 200, 100, 300])))
    @test only(_lf_cols(select(unique(u), alias(Polars.len(), "n"))).n) == 4

    # py-polars: lazyframe/test_lazyframe.py::test_asof_cross_join
    l = lazy(DataFrame((; a = [-10, 5, 10], left_val = ["a", "b", "c"])))
    r = lazy(DataFrame((; a = [1, 2, 3, 6, 7], right_val = [1, 2, 3, 6, 7])))
    @test _lf_eq(join_asof(l, r, col("a")), (; a = [-10, 5, 10], left_val = ["a", "b", "c"], right_val = [missing, 3, 7]))

    # py-polars: lazyframe/test_lazyframe.py::test_join_bad_input_type
    x = lazy(DataFrame((; a = [1, 2, 3])))
    @test_throws MethodError innerjoin(x, collect(x), col("a"))
    @test_throws MethodError innerjoin(x, Series("a", [1, 2, 3]), col("a"))

    # py-polars: lazyframe/test_lazyframe.py::test_quadratic_behavior_4736
    letters = ['a':'z'; 'A':'Z']
    wide = lazy(DataFrame(NamedTuple{Tuple(Symbol.(letters))}(ntuple(i -> [i], 52))))
    total = select(wide, reduce(+, [col(c) for c in string.(collect_schema(wide).names)]))
    @test only(_lf_cols(total).a) == sum(1:52)
end

@testset "LazyFrame: cast, schema and types" begin
    one_column(lf) = only(values(_lf_cols(lf)))
    dates = [Date(2020, 1, 2), Date(2021, 3, 4), Date(2022, 5, 6)]
    lf = lazy(DataFrame((; a = [1.0, 2.5, 3.0], b = [4, 5, missing], c = [true, false, true], d = dates)))

    # py-polars: lazyframe/test_lazyframe.py::test_cast_frame
    q = cast(lf, Dict("b" => Float32, "c" => String))
    q = with_columns(q, cast(col("d"), DateTime; time_unit = :ms))
    @test _lf_types(q) == [Float64, Float32, String, DateTime]
    q = with_columns(
        lf, cast(Polars.Selectors.as_expr(Polars.Selectors.float()), UInt8),
        cast(Polars.Selectors.as_expr(Polars.Selectors.integer()), Int32),
        cast(Polars.Selectors.as_expr(Polars.Selectors.temporal()), String),
    )
    @test _lf_types(q) == [UInt8, Int32, Bool, String]
    @test isequal(
        _lf_rows(q),
        [(1, 4, true, "2020-01-02"), (2, 5, false, "2021-03-04"), (3, missing, true, "2022-05-06")],
    )
    strings = (;
        a = ["1.0", "2.5", "3.0"], b = ["4", "5", missing], c = ["true", "false", "true"],
        d = ["2020-01-02", "2021-03-04", "2022-05-06"],
    )
    @test _lf_eq(cast(lf, String), strings)
    big = lazy(DataFrame((; a = [1000, 2000, 3000])))
    @test_throws PolarsError collect(cast(big, UInt8; strict = true))
    # `strict` is false by default here, unlike upstream.
    @test isequal(one_column(cast(big, UInt8)), [missing, missing, missing])

    # py-polars: lazyframe/test_lazyframe.py::test_from_epoch
    seconds = 1147880044
    when_ = DateTime(2006, 5, 17, 15, 34, 4)
    @testset "from_epoch: $T" for T in (Int64, Float64)
        epochs = lazy(
            DataFrame(
                (;
                    timestamp_d = T[13285], timestamp_s = T[seconds], timestamp_ms = T[seconds * 1_000],
                    timestamp_us = T[seconds * 1_000_000], timestamp_ns = T[seconds * 1_000_000_000],
                )
            )
        )
        q = select(epochs, (from_epoch(col("timestamp_$u"), Symbol(u)) for u in ("d", "s", "ms", "us", "ns"))...)
        @test _lf_eq(q, (; timestamp_d = [Date(2006, 5, 17)], timestamp_s = [when_], timestamp_ms = [when_], timestamp_us = [when_], timestamp_ns = [when_]))
        @test _lf_types(q) == [Date, DateTime, DateTime, DateTime, DateTime]
    end
    @test_throws ErrorException from_epoch(col("timestamp_s"), :s2)
    # a column by its name
    for column in ("s", :s)
        @test collect(select(DataFrame((; s = [seconds])), from_epoch(column, :s))[:s]) == [when_]
    end

    # py-polars: lazyframe/test_lazyframe.py::test_from_epoch_27107
    # The physical value shows the unit, and keeps the microseconds that a `DateTime` can't hold.
    for (T, value, unit, physical) in [
            (Int32, 1_721_068_200, :s, 1_721_068_200_000_000), (UInt32, 1_721_068_200, :s, 1_721_068_200_000_000),
            (Int64, 1_721_068_200, :s, 1_721_068_200_000_000), (UInt64, 1_721_068_200, :s, 1_721_068_200_000_000),
            (UInt8, 100, :s, 100_000_000), (UInt16, 32_000, :s, 32_000_000_000),
            (Int8, 100, :s, 100_000_000), (Int16, 32_000, :ms, 32_000_000),
            (Int8, -100, :s, -100_000_000), (Int16, -32_000, :s, -32_000_000_000),
            (Int32, -1_721_068_200, :s, -1_721_068_200_000_000), (Int64, -1_721_068_200, :s, -1_721_068_200_000_000),
            (Int64, 1_721_068_200_456, :ms, 1_721_068_200_456_000), (Int32, 2_000_456, :ms, 2_000_456_000),
            (Int64, -1_721_068_200_456, :ms, -1_721_068_200_456_000),
            (Int64, 1_721_068_200_456_789_000, :ns, 1_721_068_200_456_789_000),
            (Int64, 2_721_068_200_999_999_000, :ns, 2_721_068_200_999_999_000),
            (Int64, -1_721_068_200_456_789_000, :ns, -1_721_068_200_456_789_000),
        ]
        input = select(lazy(DataFrame((; ts = [value]))), cast(col("ts"), T))
        @test _lf_types(input) == [T]
        q = select(input, from_epoch(col("ts"), unit))
        @test _lf_types(q) == [DateTime]
        @test one_column(select(q, cast(col("ts"), Int64))) == [physical]
    end

    # py-polars: lazyframe/test_lazyframe.py::test_from_epoch_str
    text = lazy(DataFrame((; timestamp_ms = [string(seconds * 1_000)], timestamp_us = [string(seconds * 1_000_000)])))
    @test_throws PolarsError collect(select(text, from_epoch(col("timestamp_ms"), :ms)))
    @test_throws PolarsError collect(
        select(text, from_epoch(col("timestamp_ms"), :ms), from_epoch(col("timestamp_us"), :us))
    )

    # py-polars: lazyframe/test_lazyframe.py::test_cum_agg_types
    abc = lazy(DataFrame((; a = [1, 2], b = [true, false], c = [1.3, 2.4])))
    for (q, types) in [
            (select(abc, cum_sum(col("a")), cum_sum(col("b")), cum_sum(col("c"))), [Int64, UInt32, Float64]),
            (select(abc, cum_prod(cast(col("a"), UInt64)), cum_prod(col("b")), cum_prod(col("c"))), [UInt64, Int64, Float64]),
        ]
        @test _lf_types(q) == types
        @test [nonmissingtype(eltype(column)) for column in values(_lf_cols(q))] == types
    end

    # py-polars: lazyframe/test_lazyframe.py::test_compare_schema_between_lazy_and_eager_6904
    for (T, expr, out_type) in (
            (Float32, sqrt(col("x")), Float32), (Float32, col("x")^2, Float32),
            (Int32, col("x")^2, Float64), (Int8, diff(col("x")), Int16),
        )
        df = DataFrame((; x = T[]))
        selected = Polars.Selectors.as_expr(Polars.Selectors.by_dtype(out_type))
        eager = select(select(df, expr), selected)
        lazily = collect(select(select(lazy(df), expr), selected))
        @test size(eager) == size(lazily)
        # An `Int32` squared stays `Int32` and the differences of an `Int8` stay `Int8`, so nothing is selected.
        @test names(lazily) == (T === Float32 ? ["x"] : String[])
    end

    # py-polars: lazyframe/test_lazyframe.py::test_type_coercion_cast_boolean_after_comparison
    ab = lazy(DataFrame((; a = [1], b = [2])))
    casts(expr) = occursin("cast", explain(with_columns(ab, alias(expr, "o"))))
    for op in (==, <, >), expr in (cast(op(col("a"), col("b")), Bool), cast(cast(op(col("a"), col("b")), Bool), Bool))
        @test !casts(expr)
    end
    # `!=`, `<=` and `>=` are built here as `not` of another comparison. With two casts, the plan keeps
    # one of them, where upstream drops both.
    for op in (!=, <=, >=)
        @test !casts(cast(op(col("a"), col("b")), Bool))
        @test_broken !casts(cast(cast(op(col("a"), col("b")), Bool), Bool))
    end
    for op in (&, |, xor)
        @test occursin("cast", explain(with_columns(ab, cast(op(col("a"), col("b")), Bool))))
    end

    # py-polars: lazyframe/test_lazyframe.py::test_lf_properties
    props = lazy(DataFrame((; foo = [1, 2, 3], bar = [6.0, 7.0, 8.0], ham = ["a", "b", "c"])))
    @test collect_schema(props).names == (:foo, :bar, :ham)
    @test _lf_types(props) == [Int64, Float64, String]

    # py-polars: lazyframe/test_lazyframe.py::test_lf_unnest
    structs = lazy(
        DataFrame((; a = [(ab = [1, 2, 3], ac = [3, 4, 5])], b = [(ba = [5, 6, 7], bb = [7, 8, 9])]))
    )
    q = unnest(structs, "a", "b")
    @test _lf_eq(q, (; ab = [[1, 2, 3]], ac = [[3, 4, 5]], ba = [[5, 6, 7]], bb = [[7, 8, 9]]))
    @test _lf_types(q) == fill(Vector{Union{Missing, Int64}}, 4)
end

@testset "LazyFrame: collect_schema matches the collected schema" begin
    same_schema(q) = collect_schema(q) == collect_schema(lazy(collect(q)))
    one = lazy(DataFrame((; a = [1], b = [1])))

    # py-polars: lazyframe/test_schema.py::test_schema_in_map_elements_returns_scalar
    ldf = lazy(DataFrame((; portfolio = ["A", "A", "B", "B"], amounts = repeat([100.0, -110.0], 2))))
    q = agg(
        group_by(ldf, "portfolio"),
        alias(map_elements(x -> Float64(sum(x)), implode(col("amounts")); return_type = Float64), "irr"),
    )
    @test collect_schema(q).names == (:portfolio, :irr)
    @test _lf_types(q) == [String, Float64]
    @test same_schema(q)

    # py-polars: lazyframe/test_schema.py::test_ir_cache_unique_18198
    lf = lazy(DataFrame((; a = [1])))
    collect_schema(lf)
    @test _lf_eq(concat([lf, lf]), (; a = [1, 1]))

    # py-polars: lazyframe/test_schema.py::test_schema_functions_in_agg_with_literal_arg_19011
    base = with_columns(lazy(DataFrame((; a = [1, 2, 3, missing, 5]))), alias(int_range(0, Polars.len()), "idx"))
    q = agg(rolling(base, "idx"; period = "3i"), alias(fill_null(col("a"), 0), "a_1"), alias(col("a")^2.0, "a_2"))
    @test collect_schema(q).names == (:idx, :a_1, :a_2)
    @test _lf_types(q) == [Int64, Vector{Union{Missing, Int64}}, Vector{Union{Missing, Float64}}]
    @test same_schema(q)

    # py-polars: lazyframe/test_schema.py::test_lazy_explode_in_agg_schema_19562
    ints(depth) = depth == 0 ? Int64 : Vector{Union{Missing, ints(depth - 1)}}
    for depth in (1, 2)
        column = depth == 1 ? [[1]] : [[[1]]]
        lf = lazy(DataFrame((; a = [1], b = column)))
        for (expr, out_depth, expected) in (
                (col("b"), depth + 1, [column]),
                (flatten(col("b")), depth, [column[1]]),
                (flatten(flatten(col("b"))), 1, [[1]]),
            )
            q = agg(group_by(lf, "a"), expr)
            @test _lf_types(q) == [Int64, ints(out_depth)]
            @test _lf_eq(q, (; a = [1], b = expected))
        end
    end

    # py-polars: lazyframe/test_schema.py::test_lazy_nested_function_expr_agg_schema
    k = lazy(DataFrame((; k = [1, 1, 2])))
    q = agg(group_by(k, Polars.nth(1); maintain_order = true), alias(reverse(int_range(0, Polars.len())) < 1, "o"))
    @test _lf_types(q) == [Int64, Vector{Union{Missing, Bool}}]
    @test _lf_eq(q, (; k = [1, 2], o = [[false, true], [true]]))

    # py-polars: lazyframe/test_schema.py::test_lazy_agg_scalar_return_schema
    k = lazy(DataFrame((; k = [1])))
    q = agg(group_by(k, "k"), alias(null_count(col("k")), "o"))
    @test _lf_types(q) == [Int64, UInt32]
    @test _lf_eq(q, (; k = [1], o = [0]))

    # py-polars: lazyframe/test_schema.py::test_lazy_agg_nested_expr_schema
    inner = (shuffle(reverse(col("k"))) + 1) + reverse(shuffle(col("k")))
    q = agg(group_by(k, "k"), alias(sum(reverse(shuffle(inner))) * 0, "o"))
    @test _lf_types(q) == [Int64, Int64]
    @test _lf_eq(q, (; k = [1], o = [0]))

    # py-polars: lazyframe/test_schema.py::test_lazy_agg_lit_explode
    q = agg(group_by(k, "k"), alias(flatten(lit(1)), "o"))
    @test _lf_types(q) == [Int64, ints(1)]
    @test _lf_eq(q, (; k = [1], o = [[1]]))

    # py-polars: lazyframe/test_schema.py::test_lazy_agg_to_scalar_schema_19752
    ops = (
        arg_max, arg_min, count, entropy, first, has_nulls, implode, Polars.kurtosis, last,
        lower_bound, max, mean, median, min, n_unique, nan_max, nan_min, null_count, prod,
        x -> sample_n(x, 1), skew, std, sum, upper_bound, var,
    )
    @testset "agg to scalar: lhs $i" for (i, lhs) in enumerate((col("b"), alias(lit(1), "b")))
        for op in ops, expr in (reverse(lhs), reverse(shuffle(lhs)))
            @test same_schema(agg(group_by(one, "a"), op(expr)))
        end
    end

    # py-polars: lazyframe/test_schema.py::test_lazy_agg_schema_after_elementwise_19984
    for expr in (fill_null(Polars.item(col("b")), 0), fill_null(fill_null(Polars.item(col("b")), 0), 0), Polars.item(col("b")) + 1, 1 + Polars.item(col("b")))
        q = agg(group_by(one, "a"), expr)
        @test _lf_types(q) == [Int64, Int64]
        @test same_schema(q)
    end

    # py-polars: lazyframe/test_schema.py::test_lazy_window_schema
    for expr in (col("b"), sum(col("b")), reverse(col("b"))), strategy in (:explode, :join, :group_to_rows)
        @test same_schema(select(one, over(expr, "a"; mapping_strategy = strategy)))
    end

    # py-polars: lazyframe/test_schema.py::test_lazy_explode_schema
    listed = lazy(DataFrame((; k = [1], x = [[1]])))
    arrayed = select(listed, Lists.to_array(col("x"), 1))
    for q in (select(arrayed, flatten(col("x"))), select(listed, flatten(col("x"))))
        @test collect_schema(q).names == (:x,)
        @test _lf_types(q) == [Int64]
        @test _lf_cols(q).x == [1]
    end
    two = with_columns(lazy(DataFrame((; list = [[1]], array = [[1]]))), Lists.to_array(col("array"), 1))
    q = explode(two, "list", "array")
    @test _lf_types(q) == [Int64, Int64]
    q = explode(two, "list")
    # An `Array` column is `Any` in a schema.
    @test _lf_types(q) == [Int64, Any]

    # py-polars: lazyframe/test_schema.py::test_raise_subnodes_18787
    df = DataFrame((; a = [1], b = [2]))
    s = select(df, as_struct([col("a"), col("b")]))
    @test_throws PolarsError select(s, filter(Structs.field_by_name(Polars.nth(1), "a"), col("foo") == 1))

    # py-polars: lazyframe/test_schema.py::test_scalar_agg_schema_20044
    empty = DataFrame((; a = Int64[], b = String[], c = String[]))
    q = agg(group_by(with_columns(lazy(empty), alias(max(col("a")), "d")), "c"), mean(col("d")))
    @test collect_schema(q).names == (:c, :d)
    @test _lf_types(q) == [String, Float64]
    @test same_schema(q)

    # py-polars: lazyframe/test_schema.py::test_div_collect_schema_matches_23993
    flags = [missing, true, false]
    scalar = lazy(DataFrame((; a = flags, b = fill(128, 3))))
    lists = lazy(DataFrame((; a = [flags], b = [fill(128, 3)])))
    arrays = with_columns(lists, Lists.to_array(col("a"), 3), Lists.to_array(col("b"), 3))
    for lf in (scalar, lists, arrays)
        @test same_schema(select(lf, col("a") / col("b")))
    end
end

@testset "LazyFrame: collect_schema of binary operators" begin
    # py-polars: lazyframe/test_schema.py::test_lazy_collect_schema_matches_computed_schema
    dtypes = (
        Bool, String, Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64,
        Float32, Float64, Date, Dates.Time, DateTime, Dates.Millisecond, Dates.Microsecond, Dates.Nanosecond,
    )
    ops = (>, >=, <, <=, ==, !=, +, -, *, /, fld, mod)
    null(T, name) = alias(cast(lit(missing), T), name)
    mismatches = String[]
    collected = 0
    for T in dtypes, U in dtypes
        df = select(DataFrame((; x = [1])), null(T, "col0"), null(U, "col1"))
        for op in ops
            q = select(lazy(df), op(col("col0"), col("col1")))
            out = try
                collect(q)
            catch err
                err isa PolarsError || rethrow()
                continue
            end
            collected += 1
            collect_schema(q) == collect_schema(lazy(out)) || push!(mismatches, "$op($T, $U)")
        end
    end
    @test collected > 1000
    @test isempty(mismatches)
end

@testset "LazyFrame: aggregations over a window, lazy and eager" begin
    # py-polars: lazyframe/test_lazyframe.py::test_compare_aggregation_between_lazy_and_eager_6904
    x = col("x")
    funcs = (arg_max(x), arg_min(x), max(x), mean(x), median(x), min(x), nan_max(x), nan_min(x), prod(x), quantile(x, 0.5), std(x), sum(x), var(x))
    for T in (UInt8, UInt16, UInt32, UInt64, Int8, Int16, Int32, Int64, Float32, Float64)
        df = DataFrame((; x = T[1, 2, 3, 1, 2, 3], y = repeat(["a", "b"]; inner = 3)))
        for f in funcs
            eager = select(select(df, over(f, "y")), "x")
            dtype = nonmissingtype(eltype(eager["x"]))
            lazily = collect(select(select(lazy(df), over(f, "y")), Polars.Selectors.as_expr(Polars.Selectors.by_dtype(dtype))))
            @test names(lazily) == ["x"]
            @test isequal(collect(lazily["x"]), collect(eager["x"]))
        end
    end
end
