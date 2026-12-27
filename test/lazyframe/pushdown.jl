# Results, and where telling the plan, of queries that upstream's predicate and projection pushdown
# rewrites.

_pd_cols(df::DataFrame) = NamedTuple(Symbol(n) => collect(df[n]) for n in names(df))
_pd_cols(lf::Polars.LazyFrame) = _pd_cols(collect(lf))
_pd_types(df) = [nonmissingtype(eltype(df[n])) for n in names(df)]
_pd_count(plan, needle) = length(findall(needle, plan))
_pd_at(plan, needle) = first(findfirst(needle, plan))
_pd_above_scan(plan) = occursin(r"FILTER.*FROM\n\s*DF"s, plan)

@testset "predicates: values through pushdown" begin
    # py-polars: lazyframe/test_predicates.py::test_predicate_4906
    lf = lazy(DataFrame((; dt = [Date(2022, 9, 1), Date(2022, 9, 10), Date(2022, 9, 20)])))
    q = filter(lf, min_horizontal(col("dt") + lit(Day(1)), lit(Date(2022, 9, 30))) > lit(Date(2022, 9, 10)))
    @test _pd_cols(q) == (; dt = [Date(2022, 9, 10), Date(2022, 9, 20)])

    # py-polars: lazyframe/test_predicates.py::test_predicate_null_block_asof_join
    t(h, m, s = 0) = DateTime(2022, 1, 1, h, m, s)
    left = lazy(DataFrame((; id = [1, 2, 3, 4], timestamp = [t(10, m) for m in 0:3])))
    right = lazy(
        DataFrame(
            (;
                id = [1, 2, 3, 1, 2, 3],
                timestamp = [t(9, 59, 50), t(10, 0, 50), t(10, 1, 50), t(8, 0), t(8, 0), t(8, 0)],
                value = ["a", "b", "c", "a", "b", "c"],
            )
        )
    )
    q = filter(join_asof(left, sort(right, "timestamp"), "timestamp"; by = "id"), is_not_null(col("value")))
    @test _pd_cols(sort(collect(q), "id")) ==
        (; id = [1, 2, 3], timestamp = [t(10, 0), t(10, 1), t(10, 2)], value = ["a", "b", "c"])

    # py-polars: lazyframe/test_predicates.py::test_predicate_strptime_6558
    lf = lazy(DataFrame((; date = ["2022-01-03", "2020-01-04", "2021-02-03", "2019-01-04"])))
    q = filter(
        select(lf, Strings.to_date(col("date"); format = "%F")),
        (Dt.year(col("date")) == 2022) & (Dt.month(col("date")) == 1),
    )
    @test _pd_cols(q) == (; date = [Date(2022, 1, 3)])

    # py-polars: lazyframe/test_predicates.py::test_predicate_arr_first_6573
    lf = lazy(DataFrame((; a = [1, 2, 3, 4, 5, 6], b = [6, 5, 4, 3, 2, 1])))
    q = filter(with_columns(with_columns(lf, implode(col("a"))), Lists.first(col("a"))), col("a") == col("b"))
    @test _pd_cols(q) == (; a = [1], b = [1])

    # py-polars: lazyframe/test_predicates.py::test_fast_path_comparisons
    # sorting sets the sorted flag; fixed values in place of numpy's random ones
    values = [0, 3, 24, 25, 25, 25, 26, 49]
    sorted = sort(lazy(DataFrame((; s = reverse(values)))), "s")
    for op in (>, >=, <, <=)
        @test collect(collect(select(sorted, op(col("s"), 25)))["s"]) == op.(values, 25)
    end

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_block_8661
    lf = lazy(
        DataFrame(
            (; g = [1, 1, 1, 1, 2, 2, 2, 2], t = [1, 2, 3, 4, 4, 3, 2, 1], x = [10, 20, 30, 40, 10, 20, 30, 40])
        )
    )
    q = filter(sort(lf, "g", "t"), over(shift(col("x"), 1) > 20, "g"))
    @test _pd_cols(q) == (; g = [1, 2, 2], t = [4, 2, 3], x = [40, 30, 20])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_cumsum_9566
    lf = lazy(DataFrame((; A = collect(0:9), B = [fill("b", 5); fill("a", 5)])))
    q = filter(sort(lf, "B", "A"), cum_sum(is_in(col("A"), [8, 2])) == 1)
    @test collect(collect(q)["A"]) == [8, 9, 0, 1]

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_join_fill_null_10058
    ids = lazy(DataFrame((; id = [0, 1, 2])))
    filters = lazy(DataFrame((; id = [0, 1], filter = [true, false])))
    q = filter(leftjoin(ids, filters, "id"), fill_null(col("filter"), lit(true)))
    @test sort(collect(collect(q)["id"])) == [0, 2]

    # py-polars: lazyframe/test_predicates.py::test_is_in_join_blocked
    lf1 = lazy(DataFrame((; Groups = ["A", "B", "C", "D", "E", "F"], values0 = [1, 2, 3, 4, 5, 6])))
    lf2 = lazy(DataFrame((; values_22 = [1, 2, missing, 4, 5, 6], values_20 = [1, 2, 3, 4, 5, 6])))
    joined = leftjoin(lf2, lf1, "values_20", "values0"; maintain_order = :right_left)
    q = filter(joined, !is_in(col("Groups"), ["A", "B", "F"]))
    @test isequal(_pd_cols(q), (; values_22 = [missing, 4, 5], values_20 = [3, 4, 5], Groups = ["C", "D", "E"]))

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_boundary_12102
    lf = lazy(DataFrame((; x = [1, 2, 4], y = [1, 2, 4])))
    q = filter(filter(filter(lf, col("y") > 1), col("x") == min(col("x"))), col("y") > 2)
    out = collect(q)
    @test names(out) == ["x", "y"] && isempty(out["x"]) && isempty(out["y"])

    # py-polars: lazyframe/test_predicates.py::test_take_can_block_predicate_pushdown
    lf = lazy(DataFrame((; x = [1, 2, 4], y = [false, true, true])))
    q = filter(filter(filter(lf, col("y")), col("x") == gather(col("x"), 0)), col("y"))
    @test _pd_cols(q) == (; x = [2], y = [true])

    # py-polars: lazyframe/test_predicates.py::test_literal_series_expr_predicate_pushdown
    lf = lazy(DataFrame((; x = [0, 1, 2])))
    q = filter(filter(lf, col("x") > 0), lit([true, true]))
    @test _pd_cols(q) == (; x = [1, 2])
    q = filter(filter(lf, col("x") > 0), is_in(col("x"), [0, 1]))
    @test _pd_above_scan(explain(q))
    @test _pd_cols(q) == (; x = [1])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pd_join_13300
    lf = lazy(DataFrame((; col3 = collect(10:13), new_col = collect(11:14))))
    q = leftjoin(lf, lazy(DataFrame((; col4 = [0, 11, 2, 13]))), "new_col", "col4")
    @test _pd_cols(filter(q, col("new_col") < 12)) == (; col3 = [10], new_col = [11])

    # py-polars: lazyframe/test_predicates.py::test_filter_eq_missing_13861
    lf = lazy(DataFrame((; a = [1, missing, 3], b = ["xx", "yy", missing])))
    q = filter(lf, col("a") == missing)
    out = collect(q)
    @test isempty(out["a"]) && isempty(out["b"])
    @test !occursin(" ==v ", explain(q))
    @test isequal(_pd_cols(filter(collect(lf), is_null(col("a")))), (; a = [missing], b = ["yy"]))

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_block_join
    for (how, expected) in [
            (leftjoin, (; a = [1], a_right = [2])),
            (innerjoin, (; a = [1], a_right = [2])),
        ]
        q = how(lazy(DataFrame((; a = [1]))), lazy(DataFrame((; a = [2], b = [1]))), "a", "b")
        @test isequal(_pd_cols(filter(q, col("a") == 1)), expected)
    end

    # py-polars: lazyframe/test_predicates.py::test_predicate_push_down_with_alias_15442
    q = filter(lazy(DataFrame((; a = [1]))), drop_nulls(alias(col("a"), "x")) > 0)
    @test _pd_cols(q) == (; a = [1])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_scalar_20489
    lf = lazy(DataFrame((; a = [1])))
    out = collect(filter(with_columns(lf, alias(lit([2]), "b")), lit([false])))
    @test names(out) == ["a", "b"] && isempty(out["a"]) && isempty(out["b"])
    @test _pd_types(out) == [Int64, Int64]

    # py-polars: lazyframe/test_predicates.py::test_replace_strict_predicate_merging
    lf = lazy(DataFrame((; x = [true, true, true, false])))
    q = filter(filter(lf, col("x")), replace_strict(col("x"), true, true))
    @test _pd_cols(q) == (; x = [true, true, true])
end

@testset "predicates: what a filter may be" begin
    df = DataFrame((; colx = ["aa", "bb", "cc", "dd"]))
    # py-polars: lazyframe/test_predicates.py::test_invalid_filter_predicates
    # a string is a column name
    @test_throws PolarsError filter(df, "x")
    for predicate in [0, [2, 3], Dict("x" => 1), Series("", [1, 2, 3]), nothing]
        @test_throws MethodError filter(df, predicate)
    end

    # py-polars: lazyframe/test_predicates.py::test_fast_path_boolean_filter_predicates
    out = filter(df, lit(false))
    @test names(out) == ["colx"] && isempty(out["colx"])
    @test _pd_cols(filter(df, lit(true))) == (; colx = ["aa", "bb", "cc", "dd"])
    @test_throws ArgumentError filter(df, false)

    # py-polars: lazyframe/test_predicates.py::test_predicate_filtering_against_nulls
    df = DataFrame((; num = [1, 2, missing, 4]))
    for predicate in (col("num") > 2, is_in(col("num"), [3, 4, 5]))
        @test _pd_cols(filter(df, predicate)) == (; num = [4])
    end
end

@testset "predicates: pushed past projections, windows and group_by" begin
    lf = lazy(DataFrame((; str = ["A", "B", "A", "B", "C"], group = [1, 1, 2, 1, 2])))
    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_group_by_keys
    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_group_by_aliased_keys
    for (key, name) in [(col("group"), "group"), (alias(col("group"), "grp"), "grp")]
        q = filter(agg(group_by(lf, key), alias(len(), "str_list")), col(name) == 1)
        @test !startswith(explain(q), "FILTER")
        @test startswith(explain(q; optimized = false), "FILTER")
        @test _pd_cols(q) == NamedTuple{(Symbol(name), :str_list)}(([1], [3]))
    end

    # py-polars: lazyframe/test_predicates.py::test_no_predicate_push_down_with_cast_and_alias_11883
    q = select(lazy(DataFrame((; a = [1, 2, 3]))), alias(cast(col("a"), Int64), "b"))
    q = filter(filter(q, col("b") == 1), (col("b") >= 1) & (col("b") < 1))
    @test !_pd_above_scan(explain(q))
    @test isempty(collect(q)["b"])

    # py-polars: lazyframe/test_predicates.py::test_multi_alias_pushdown
    lf = lazy(DataFrame((; a = [1], b = [1])))
    q = filter(with_columns(lf, alias(col("a"), "m"), alias(col("b"), "n")), (col("m") + col("n")) < 2)
    plan = explain(q)
    @test _pd_count(plan, "FILTER") == 1 && _pd_above_scan(plan)
    @test isempty(collect(q)["a"])
    q = select(lf, filter(col("a"), col("a") == missing))
    @test !occursin(" ==v ", explain(q))
    @test isempty(collect(q)["a"])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_with_window_projections_12637
    lf = lazy(DataFrame((; key = [1], key_2 = [1], key_3 = [1], value = [1], value_2 = [1], value_3 = [1])))
    key, key_2 = col("key"), col("key_2")
    windows(by2, by3) = with_columns(
        lf, alias(over(col("value") * 2, by2...), "value_2"), alias(over(col("value") * 2, by3...), "value_3"),
    )
    both(q) = filter(filter(q, key == 5), key_2 == 5)
    key_first = r"FILTER col\(\"key\"\) == 5\s*FROM\n\s*DF"
    plan = explain(filter(windows((key,), (key,)), key == 5))
    @test occursin(key_first, plan) && _pd_count(plan, "FILTER") == 1
    plan = explain(both(windows((key, key_2), (key, key_2))))
    @test _pd_above_scan(plan) && _pd_count(plan, "FILTER") == 1
    for (by2, by3) in [
            ((key, key_2), (key, col("key_3"))), ((key, key_2 + 1), (key, key_2)),
        ]
        plan = explain(both(windows(by2, by3)))
        @test occursin(key_first, plan) && _pd_count(plan, "FILTER") == 2
    end
    # a key that depends on its group blocks the pushdown
    plan = explain(both(windows((key, sum(key_2)), (key, key_2))))
    @test _pd_count(plan, "FILTER") == 1 && !_pd_above_scan(plan)
    one = with_columns(lf, alias(over(col("value") * 2, key), "value_2"))
    plan = explain(filter(one, over(len(), key) == 1))
    @test _pd_count(plan, "FILTER") == 1 && !_pd_above_scan(plan)
    q = filter(filter(lf, over(len(), key) == 1), key == 1)
    plan = explain(q)
    @test _pd_count(plan, "FILTER") == 2
    @test occursin(r"FILTER len\(\).over\(\[col\(\"key\"\)\]\) == 1\s*FROM\n\s*FILTER", plan)
    @test occursin(r"FILTER col\(\"key\"\) == 1\s*FROM\n\s*DF", plan)
    @test _pd_cols(q) == (; key = [1], key_2 = [1], key_3 = [1], value = [1], value_2 = [1], value_3 = [1])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_with_overwritten_window_key_28428
    lf = lazy(DataFrame((; group = ["a", "a", "b", "b"], value = [10, 1, 100, -20], row_id = [0, 1, 2, 3])))
    q = with_columns(lf, alias(over(sum(col("value")), "group"), "group_sum"), alias(lit("x"), "group"))
    q = select(filter(q, col("group") == lit("x")), "row_id", "group", "value", "group_sum")
    @test _pd_cols(q) ==
        (; row_id = [0, 1, 2, 3], group = fill("x", 4), value = [10, 1, 100, -20], group_sum = [11, 11, 80, 80])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_lazy_rename_22373
    base = lazy(DataFrame((; a = [1], b = [2], c = [3])))
    for (old, new, cols, on, expected) in [
            (["a", "b"], ["A", "a"], ["A", "c"], "A", (; A = [1], c = [3])),
            (["b", "a"], ["a", "A"], ["A", "c"], "A", (; A = [1], c = [3])),
            (["a", "b"], ["b", "a"], ["a", "b", "c"], "b", (; a = [2], b = [1], c = [3])),
            (["a", "b"], ["b", "a"], ["b", "c"], "b", (; b = [1], c = [3])),
            (["b", "a"], ["a", "b"], ["a", "b", "c"], "b", (; a = [2], b = [1], c = [3])),
        ]
        q = filter(select(rename(base, old, new), cols...), col(on) == 1)
        @test _pd_cols(q) == expected
        plan = explain(q)
        @test _pd_at(plan, "FILTER") > _pd_at(plan, "SELECT")
    end

    # py-polars: lazyframe/test_predicates.py::test_duplicate_filter_removal_23243
    q = filter(lazy(DataFrame((; x = [1, 2, 3]))), col("x") == 2, col("x") == 2)
    @test first(split(explain(q), '\n')) == "FILTER col(\"x\") == 2"
    @test _pd_cols(q) == (; x = [2])

    # py-polars: lazyframe/test_predicates.py::test_no_predicate_pushdown_on_modified_groupby_keys_21439
    lf = lazy(DataFrame((; a = [1, 2, 3], b = [1, 2, 3])))
    for maintain_order in (true, false)
        q = filter(agg(group_by(select(lf, col("a")), col("a") + 1; maintain_order)), col("a") <= 3)
        out = collect(q)
        @test (maintain_order ? identity : sort)(collect(out["a"])) == [2, 3]
        keys_ = [alias(col("a") + 1, "b"), alias(col("b"), "a")]
        q = select(filter(agg(group_by(lf, keys_...; maintain_order = true)), col("b") <= 2), col("b"))
        @test _pd_cols(q) == (; b = [2])
    end

    # py-polars: lazyframe/test_predicates.py::test_no_predicate_pushdown_on_modified_groupby_keys_21439b
    df = DataFrame((; time = collect(DateTime(2021, 1, 1):Minute(15):DateTime(2021, 1, 2))))
    hourly(x) = filter(agg(group_by(x, Dt.hour(col("time")))), is_between(col("time"), 0, 10))
    eager = filter(collect(agg(group_by(lazy(df), Dt.hour(col("time"))))), is_between(col("time"), 0, 10))
    for out in (eager, collect(hourly(lazy(df))), hourly(df))
        @test sort(collect(out["time"])) == 0:10
    end

    # py-polars: lazyframe/test_predicates.py::test_no_predicate_pushdown_unpivot
    lf = lazy(DataFrame((; a = [5, 2, 8, 2], b = [99, 33, 77, 44])))
    for (index, predicate) in [("a", col("a") == 2), (["b", "a"], col("b") != 33)]
        plan = explain(filter(unpivot(lf, index; on = "b"), predicate))
        @test _pd_at(plan, "FILTER") > _pd_at(plan, "UNPIVOT")
    end

    # py-polars: lazyframe/test_predicates.py::test_pred_pd_before_proj_pd_26611
    a = lazy(DataFrame((; x = [1, 2, 3], y = [4, 5, 6])))
    q = select(filter(innerjoin(a, lazy(DataFrame((; x = [1, 2, 3]))), "x"), col("y") > 0), col("x"))
    @test startswith(explain(q), "INNER JOIN")
    @test sort(collect(collect(q)["x"])) == [1, 2, 3]
    q = agg(group_by(filter(a, col("y") > 0), "x"))
    @test startswith(explain(q), "AGGREGATE")
    @test sort(collect(collect(q)["x"])) == [1, 2, 3]

    # py-polars: lazyframe/test_predicates.py::test_projection_pushed_past_join_26693
    a = lazy(DataFrame((; x = [1, 2, 3], y = [1, 2, 3])))
    q = agg(group_by(innerjoin(filter(a, col("y") > 0), a, "x"), "x"))
    plan = explain(q)
    @test _pd_at(plan, "simple π") > _pd_at(plan, "INNER JOIN")
    @test sort(collect(collect(q)["x"])) == [1, 2, 3]
end

@testset "predicates: fallible expressions" begin
    # polars reads this each time it optimizes a plan
    keeping_errors(f) = withenv(f, "POLARS_PUSHDOWN_OPT_MAINTAIN_ERRORS" => "1")
    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_pushes_past_fallible
    marked = with_columns(lazy(DataFrame((; a = [[1]]))), alias(lit(1), "MARKER"))
    second = Lists.get(col("a"), 1; null_on_oob = false)
    for base in [
            with_columns(marked, alias(second, "b")),
            filter(marked, cast(second, Bool)),
            select(marked, col("a"), col("MARKER"), alias(second, "b")),
        ]
        @test_throws PolarsError collect(base)
        q = filter(base, Lists.lengths(col("a")) > 1)
        plan = explain(q)
        @test _pd_at(plan, "list.len") > _pd_at(plan, "MARKER")
        out = collect(q)
        @test names(out) == collect_schema(q).names |> collect .|> string
        @test all(n -> isempty(out[n]), names(out))
        keeping_errors(() -> @test_throws PolarsError collect(q))
    end

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_fallible_exprs_22284
    lf = with_columns(lazy(DataFrame((; a = ["xyz", "123", "456", "789"]))), alias(lit(1), "MARKER"))
    q = filter(filter(lf, Strings.contains(col("a"), "^\\d{3}\$")), cast(col("a"), Int64; strict = true) >= 123)
    plan = explain(q)
    @test _pd_at(plan, "FILTER col(\"a\").strict_cast(Int64) >= 123") < _pd_at(plan, "MARKER") <
        _pd_at(plan, "FILTER col(\"a\").str.contains([\"^\\d{3}\$\"])")
    @test _pd_cols(q) == (; a = ["123", "456", "789"], MARKER = [1, 1, 1])
    lf = lazy(DataFrame((; str_date = ["2025-01-01", "20250101"], data_source = ["system_1", "system_2"])))
    parsed = Strings.to_datetime(col("str_date"); format = "%Y-%m-%d", strict = true)
    system_1 = col("data_source") == lit("system_1")
    q = filter(filter(lf, system_1), parsed == lit(DateTime(2025, 1, 1)))
    @test _pd_cols(q) == (; str_date = ["2025-01-01"], data_source = ["system_1"])
    q = filter(with_columns(lf, parsed), system_1)
    @test _pd_cols(q) == (; str_date = [DateTime(2025, 1, 1)], data_source = ["system_1"])
    keeping_errors(() -> @test_throws PolarsError collect(q))

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_single_fallible
    lf = with_columns(lazy(DataFrame((; a = [0, 1]))), alias(lit(1), "MARKER"))
    q = filter(lf, cast(col("a"), Bool; strict = true))
    plan = explain(q)
    @test _pd_at(plan, "FILTER col(\"a\").strict_cast(Boolean)") > _pd_at(plan, "MARKER")
    @test _pd_cols(q) == (; a = [1], MARKER = [1])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_split_pushable
    lf = with_columns(lazy(DataFrame((; a = [1, 999]))), alias(lit(1), "MARKER"))
    a = col("a")
    q = filter(lf, a == 1, cast(a, Int8; strict = true) == 1)
    plan = explain(q)
    @test _pd_at(plan, "FILTER col(\"a\").strict_cast(Int8) == 1") < _pd_at(plan, "MARKER") <
        _pd_at(plan, "FILTER col(\"a\") == 1")
    @test _pd_cols(q) == (; a = [1], MARKER = [1])
    keeping_errors(() -> @test_throws PolarsError collect(q))
    q = filter(lf, cast(a, UInt16; strict = true) == 1, sort(a) == 1)
    plan = explain(q)
    @test _pd_at(plan, "FILTER (col(\"a\").strict_cast(UInt16) == 1) & (col(\"a\").sort(asc) == 1)") <
        _pd_at(plan, "MARKER")
    @test _pd_cols(q) == (; a = [1], MARKER = [1])
    keeping_errors(() -> @test _pd_cols(q) == (; a = [1], MARKER = [1]))
    other = lazy(collect(drop(lf, "MARKER")))
    joined = innerjoin(lf, other, "a"; coalesce = :keep_columns, maintain_order = :left_right)
    q = filter(joined, col("a_right") == 1)
    @test !startswith(explain(q), "FILTER")
    @test _pd_cols(q) == (; a = [1], MARKER = [1], a_right = [1])
    fallible = cast(col("a_right"), Int16; strict = true) == 1
    q = filter(joined, fallible)
    @test startswith(explain(q), "FILTER")
    @test _pd_cols(q) == (; a = [1], MARKER = [1], a_right = [1])
    q = filter(select(joined, "a", "a_right", "MARKER"), fallible)
    @test startswith(explain(q), "FILTER")
    @test _pd_cols(q) == (; a = [1], a_right = [1], MARKER = [1])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_fallible_literal_in_filter_expr
    lf = lazy(DataFrame((; column = ["2025-01-01"], column_date = [DateTime(2025, 1, 1)], integer = [1])))
    lf = with_columns(lf, alias(lit(1), "MARKER"))
    dummy = lit(1) == lit(1)
    text = lit("2025-01-01")
    for predicate in [
            col("column_date") == Strings.to_datetime(text; format = "%Y-%m-%d", strict = true),
            col("column_date") == Strings.to_datetime(text),
            col("integer") == cast(lit("1"), Int64; strict = true),
        ]
        q = filter(lf, predicate, dummy)
        plan = explain(q)
        @test _pd_at(plan, "FILTER") > _pd_at(plan, "MARKER")
        @test length(collect(q)["integer"]) == 1
    end

    # py-polars: lazyframe/test_predicates.py::test_predicate_does_not_split_barrier_expr
    q = filter(with_row_index(lazy(DataFrame((; a = [1, 2, 3])))), col("a") > 1, sort(col("a")) == 3)
    @test startswith(explain(q), "FILTER (col(\"a\") > 1) & (col(\"a\").sort(asc) == 3)")
    @test _pd_cols(q) == (; index = [2], a = [3])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pass
    lf = with_columns(lazy(DataFrame((; a = [1, 2, 3]))), alias(col("a"), "MARKER"))
    q = filter(lf, map_elements(x -> x > 2, col("a"); return_type = Bool))
    plan = explain(q)
    @test _pd_at(plan, "FILTER") > _pd_at(plan, "MARKER")
    @test _pd_cols(q) == (; a = [3], MARKER = [3])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_auto_disable_strict
    lf = lazy(DataFrame((; column = ["2025-01-01"], column_date = [DateTime(2025, 1, 1)], integer = [1])))
    lf = lazy(collect(with_columns(lf, cast(col("column_date"), DateTime; time_unit = :ns))))
    lf = with_columns(lf, alias(lit(1), "MARKER"))
    midnight = lit(DateTime(2025, 1, 1))
    for strict in (true, false)
        q = filter(lf, cast(col("column_date"), DateTime; time_unit = :us, strict) == midnight, col("integer") == 1)
        plan = explain(q)
        @test _pd_at(plan, "FILTER") > _pd_at(plan, "MARKER")
        @test length(collect(q)["integer"]) == 1
    end

    # py-polars: lazyframe/test_predicates.py::test_filter_contradiction_fallible_error_handling
    narrowed = cast(col("a"), Int8; strict = true)
    q = filter(lazy(DataFrame((; a = [1000]))), (narrowed > 0) & (narrowed <= 0))
    @test isempty(collect(q)["a"])
    keeping_errors(() -> @test_throws PolarsError collect(q))
end

@testset "predicates: slices are not crossed" begin
    a(v) = lazy(DataFrame((; a = v)))
    ten = () -> concat([a(collect(0:4)), a(collect(5:9))])

    # py-polars: lazyframe/test_predicates.py::test_predicate_slice_pushdown_list_gather_17492
    lf = lazy(DataFrame((; val = [[1], [1, 1]], len = [1, 2])))
    at_1(; kwargs...) = Lists.get(col("val"), 1; kwargs...)
    q = filter(filter(lf, col("len") == 2), at_1() == 1)
    @test _pd_cols(q) == _pd_cols(slice(lf, 1, 1)) == (; val = [[1, 1]], len = [2])
    @test _pd_above_scan(explain(filter(filter(lf, col("len") == 2), at_1(; null_on_oob = true) == 1)))
    q = slice(with_columns(lf, alias(at_1(), "b")), 1, 1)
    @test _pd_cols(q) == (; val = [[1, 1]], len = [2], b = [1])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_sort_slice_26803
    lf = lazy(DataFrame((; rank = [1, 2, 3, 4, 5], score = [10, 4, 6, 2, 8])))
    rank_ = col("rank")
    for (q, rows) in [
            (filter(head(sort(lf, "rank"), 3), rank_ > 2), [3]),
            (filter(tail(sort(lf, "rank"), 3), rank_ < 4), [3]),
            (filter(head(sort(lf, "rank"; rev = true), 3), rank_ < 4), [3]),
            (filter(top_k(lf, 3, "rank"), rank_ < 5), [3, 4]),
            (filter(bottom_k(lf, 3, "rank"), rank_ > 1), [2, 3]),
        ]
        out = sort(collect(q), "rank")
        @test _pd_cols(out) == (; rank = rows, score = [10, 4, 6, 2, 8][rows])
    end

    # py-polars: lazyframe/test_predicates.py::test_predicate_slice_pushdown_26816
    q = head(filter(with_columns(a(collect(0:5)), alias(sum_horizontal(col("*"), col("*")), "s")), col("a") > 1), 3)
    plan = explain(q)
    @test _pd_at(plan, "WITH_COLUMNS") < _pd_at(plan, "SLICE") < _pd_at(plan, "FILTER")
    @test _pd_cols(q) == (; a = [2, 3, 4], s = [4, 6, 8])

    # py-polars: lazyframe/test_predicates.py::test_repeated_slice_pushdown_26815
    q = tail(slice(ten(), 3, 5), 3)
    plan = explain(q)
    @test _pd_at(plan, "SLICED UNION[maintain_order: true]: (3, 5)") > _pd_at(plan, "SLICE[offset: -3, len: 3]")
    @test _pd_cols(q) == (; a = [5, 6, 7])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_block_at_embedded_slice_union_26824
    q = filter(head(ten(), 3), col("a") > 1)
    plan = explain(q)
    @test _pd_at(plan, "FILTER") < _pd_at(plan, "SLICED UNION")
    @test _pd_cols(q) == (; a = [2])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_block_at_embedded_slice_distinct_26824
    q = filter(head(unique(a([0, 1, 1]); maintain_order = true), 1), col("a") >= 1)
    plan = explain(q)
    @test _pd_at(plan, "FILTER") < _pd_at(plan, "UNIQUE")
    @test isempty(collect(q)["a"])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_block_at_embedded_slice_join_26824
    left = lazy(DataFrame((; a = [0, 1, 2], b = [0, 1, 2])))
    right = lazy(DataFrame((; a = [0, 1, 2, 3, 4], b = [9, 8, 7, 6, 5])))
    q = filter(slice(outerjoin(left, right, "a"; maintain_order = :left_right), 1, 2), col("b") >= 1)
    plan = explain(q)
    @test _pd_at(plan, "FILTER") < _pd_at(plan, "JOIN")
    @test _pd_cols(q) == (; a = [1, 2], b = [1, 2], a_right = [1, 2], b_right = [8, 7])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_block_at_embedded_slice_groupby_26824
    q = head(agg(group_by(left, "a"; maintain_order = true), len()), 2)
    q = filter(q, col("a") >= 1)
    plan = explain(q)
    @test _pd_at(plan, "FILTER") < _pd_at(plan, "AGGREGATE")
    out = collect(q)
    @test _pd_cols(out) == (; a = [1], len = [1])
    @test _pd_types(out)[2] == UInt32
end

@testset "predicates: simplification" begin
    # py-polars: lazyframe/test_predicates.py::test_predicate_reduction
    q = filter(lazy(DataFrame((; a = [1], b = [2]))), col("a") > 1, col("b") > 1)
    @test !occursin("cast", explain(q))
    @test isempty(collect(q)["a"])

    lf = lazy(DataFrame((; a = [1, 2, 3], b = [4, 5, 6], c = [7, 8, 9])))
    a, b, c = col("a"), col("b"), col("c")
    # py-polars: lazyframe/test_predicates.py::test_or_factoring_hoists_shared_conjunct
    q = filter(lf, ((a > 1) & (b > 4)) | ((a > 1) & (c > 7)))
    plan = explain(q)
    @test _pd_count(plan, "col(\"a\") > 1") == 1
    @test occursin("col(\"b\") > 4", plan) && occursin("col(\"c\") > 7", plan)
    @test _pd_cols(q) == (; a = [2, 3], b = [5, 6], c = [8, 9])

    # py-polars: lazyframe/test_predicates.py::test_cse_skips_inherently_nondeterministic_subexpressions
    lists = lazy(DataFrame((; x = [[1, 2, 3]])))
    draw = Lists.sample_n(col("x"), 1)
    q = select(lists, alias(draw, "a"), alias(Lists.sample_n(col("x"), 1), "b"))
    plan = explain(q)
    @test _pd_count(plan, "list.sample") == 2 && !occursin("__POLARS_CSER_", plan)

    # py-polars: lazyframe/test_predicates.py::test_all_any_cleanup_at_single_predicate_case
    q = drop_nulls(select(lazy(DataFrame((; a = [1], b = [2]))), "a"))
    plan = explain(q)
    @test !occursin("horizontal", plan) && !occursin("all", plan)
    @test _pd_cols(q) == (; a = [1])

    # py-polars: lazyframe/test_predicates.py::test_hconcat_predicate
    lf1 = lazy(DataFrame((; a1 = collect(0:4), a2 = collect(5:9))))
    lf2 = lazy(DataFrame((; b1 = collect(0:4), b2 = collect(5:9))))
    q = concat([filter(lf1, col("a1") < 4), filter(lf2, col("b1") > 0)]; how = :horizontal)
    @test _pd_cols(filter(q, col("b2") < 9)) == (; a1 = [0, 1, 2], a2 = [5, 6, 7], b1 = [1, 2, 3], b2 = [6, 7, 8])

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_struct_unnest_19632
    ab = lazy(DataFrame((; a = [1], b = [2])))
    for (nested, expected) in [
            (lazy(DataFrame((; a = [(a = 1, b = 2)]))), (; a = [1], b = [2])),
            (select(ab, as_struct(col("*"))), (; a = [1], b = [2])),
            (select(ab, value_counts(col("a"))), (; a = [1], count = [1])),
        ]
        q = filter(unnest(nested, "a"), col("a") == 1)
        plan = explain(q)
        @test _pd_at(plan, "FILTER") < _pd_at(plan, "UNNEST")
        @test _pd_cols(q) == expected
    end

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_join_19772
    predicates = [
        col("v") == 7, col("v") != 99, col("v") > 0, col("v") < 999, is_in(col("v"), [7]),
        cast(col("v"), Bool), col("b"),
    ]
    keys_only = lazy(DataFrame((; k = [1, 2])))
    valued = lazy(DataFrame((; k = [1], v = [7], b = [true])))
    for predicate in predicates, aliased in (true, false), how in (:left, :right)
        p = aliased ? alias(predicate, ":V") : predicate
        q = how === :left ? leftjoin(keys_only, valued, "k") : rightjoin(valued, keys_only, "k")
        expected = how === :left ? (; k = [1], v = [7], b = [true]) : (; v = [7], b = [true], k = [1])
        @test isequal(_pd_cols(filter(q, p)), expected)
    end

    # py-polars: lazyframe/test_predicates.py::test_filter_contradiction_collapses
    lf = lazy(DataFrame((; a = [1, 2, 3], b = [3, 2, 1], flag = [true, false, true])))
    a, b, flag = col("a"), col("b"), col("flag")
    collapsing = [
        [a > 1, !(a > 1)], [a == 2, a != 2], [is_in(a, Int[])], [lit(false)], [a < 2, a >= 3],
        [is_between(a, 2, 3), is_between(a, 0, 1)], [a == 5, a > 10], [a >= 3, a <= 3, a != 3],
        [is_in(a, [1, 2]), is_in(a, [3, 4])], [is_in(a, [1, 2]), a != 1, a != 2], [flag & !flag],
        [(a > b) & (a < b)], [a == 2, !is_in(a, [1, 2])], [is_in(a, [2]), !is_in(a, [2])],
        [is_null(a), a > 1], [is_null(a), !is_in(a, [5])], [is_null(a), is_not_null(a)],
        [(a == b) & is_null(a)], [(a != b) & is_null(b)],
    ]
    for predicates in collapsing
        q = foldl(filter, predicates; init = lf)
        @test !occursin("FILTER", explain(q))
        @test isempty(collect(q)["a"])
    end
    q = filter(lf, (a >= b) & (a <= b))
    @test _pd_cols(select(q, "a", "b")) == (; a = [2], b = [2])
    for predicates in [[is_in(a, [1, 2, 3]), a >= 2], [is_not_null(a), a > 1]]
        q = foldl(filter, predicates; init = lf)
        @test occursin("FILTER", explain(q))
        @test _pd_cols(select(q, "a")) == (; a = [2, 3])
    end
    @test occursin("FILTER", explain(filter(lf, is_null(a))))

    # py-polars: lazyframe/test_predicates.py::test_filter_range_tightening
    lf = lazy(DataFrame((; a = [1, 2, 3, 4, 5])))
    a = col("a")
    for (redundant, minimal, rows) in [
            ([a >= 1, a >= 3], a >= 3, [3, 4, 5]),
            ([a >= 3, a > 3], a > 3, [4, 5]),
            ([a >= 1, a <= 4, a >= 2], (a >= 2) & (a <= 4), [2, 3, 4]),
            ([a == 3, a >= 1], a == 3, [3]),
            ([a >= 3, a != 3], a > 3, [4, 5]),
            ([a <= 3, a != 9], a <= 3, [1, 2, 3]),
            ([!(a > 3)], a <= 3, [1, 2, 3]),
            ([!(a >= 3)], a < 3, [1, 2]),
        ]
        q = foldl(filter, redundant; init = lf)
        @test explain(q) == explain(filter(lf, minimal))
        @test _pd_cols(q) == (; a = rows)
    end
    nulls = lazy(DataFrame((; a = [missing, 1])))
    q = filter(nulls, !is_in(col("a"), lit([Int[]])))
    @test occursin("FILTER", explain(q))
    @test _pd_cols(q) == (; a = [1])
    # Upstream bug: in a filter, `is_in` of an empty haystack is folded to `false`, so negated it
    # keeps the null row, although the mask itself is `missing` there. A Julia vector haystack is
    # such a literal; upstream's test uses the list literal above, which is not folded.
    @test isequal(collect(collect(select(nulls, !is_in(col("a"), Int[])))["a"]), [missing, true])
    @test_broken isequal(collect(collect(filter(nulls, !is_in(col("a"), Int[])))["a"]), [1])

    # py-polars: lazyframe/test_predicates.py::test_filter_cross_column_equality_propagation
    lf = lazy(DataFrame((; a = [5, 5, 1], b = [5, 6, 1])))
    a, b, c = col("a"), col("b"), col("c")
    q = filter(lf, (a == b) & (a == 5))
    @test occursin("col(\"b\") == 5", explain(q))
    @test _pd_cols(q) == (; a = [5], b = [5])
    q = filter(lazy(DataFrame((; a = [7, 7], b = [7, 8], c = [7, 7]))), (a == b) & (b == c) & (a == 7))
    plan = explain(q)
    @test occursin("col(\"b\") == 7", plan) && occursin("col(\"c\") == 7", plan)
    @test _pd_cols(q) == (; a = [7], b = [7], c = [7])
    q = filter(lazy(DataFrame((; a = [2, 3, 0], b = [2, 5, 0]))), (a == b) & (a > 1))
    @test occursin("col(\"b\") > 1", explain(q))
    @test _pd_cols(q) == (; a = [2], b = [2])
    for predicate in [a == b, (a == b) & is_in(a, [1, 5]), (a == b) & !is_in(a, [9])]
        q = filter(lf, predicate)
        @test occursin("FILTER", explain(q))
        @test _pd_cols(q) == (; a = [5, 1], b = [5, 1])
    end
    for predicate in [
            (a == b) & (a == 5) & (b == 6), (a == b) & (a == 5) & (b != 5), (a == b) & (a > 5) & (b < 3),
        ]
        q = filter(lf, predicate)
        @test !occursin("FILTER", explain(q))
        @test isempty(collect(q)["a"])
    end

    # py-polars: lazyframe/test_predicates.py::test_filter_constraint_nested_scalar_no_panic
    lf = lazy(DataFrame((; a = [[1, 2], [3]], b = [1, 2])))
    is12 = col("a") == implode(lit([1, 2]))
    for predicate in [is12 & is12, is12 & (col("a") != implode(lit([3])))]
        @test _pd_cols(filter(lf, predicate)) == (; a = [[1, 2]], b = [1])
    end

    # py-polars: lazyframe/test_predicates.py::test_predicate_pushdown_after_collect_schema_26882
    left = lazy(DataFrame((; id = [1, 2, 3, 4], status = ["A", "B", "A", "A"])))
    right = lazy(DataFrame((; id = [1, 2, 3, 4], category = [1, 2, 1, 2])))
    build() = filter(innerjoin(left, right, "id"), (col("status") == lit("A")) & (col("category") == 1))
    expected = explain(build())
    cached = build()
    collect_schema(cached)
    @test explain(cached) == expected
    @test !occursin("FILTER", expected[1:(_pd_at(expected, "INNER JOIN") - 1)])
    @test _pd_cols(sort(collect(cached), "id")) == (; id = [1, 3], status = ["A", "A"], category = [1, 1])

    # py-polars: lazyframe/test_predicates.py::test_predicate_simplification_stable_28267
    value = col("value")
    q = filter(
        lazy(DataFrame((; value = [2, 3, 3, missing]))),
        is_between(value, 1, 2) & !is_between(value, 2, 3),
    )
    plan = explain(q)
    @test _pd_at(plan, "is_between") > _pd_at(plan, "&")
    @test isempty(collect(q)["value"])
end

@testset "projection pushdown: values" begin
    # py-polars: lazyframe/test_projections.py::test_projection_on_semi_join_4789
    lfa = lazy(DataFrame((; a = [1], p = [1])))
    ab = semijoin(lfa, lazy(DataFrame((; seq = [1], p = [1]))), "p")
    grouped = select(agg(group_by(ab, "a"), alias(col("a"), "seq")), "a", "seq")
    @test _pd_cols(innerjoin(ab, grouped, "a")) == (; a = [1], p = [1], seq = [[1]])

    # py-polars: lazyframe/test_projections.py::test_unpivot_projection_pd_block_4997
    lf = lazy(with_row_index(DataFrame((; col1 = ["a"], col2 = ["b"]))))
    q = agg(group_by(unpivot(lf, "index"), "index"), alias(col("variable"), "result"))
    @test _pd_cols(q) == (; index = [0], result = [["col1", "col2"]])

    # py-polars: lazyframe/test_projections.py::test_double_projection_pushdown
    empty = lazy(DataFrame((; c0 = Missing[], c1 = Missing[], c2 = Missing[])))
    @test occursin("2/3 COLUMNS", explain(select(select(empty, "c0", "c1", "c2"), "c0", "c1")))
    # py-polars: lazyframe/test_projections.py::test_group_by_projection_pushdown
    q = agg(group_by(empty, "c0"), alias(sum(col("c1")), "sum(c1)"), alias(mean(col("c2")), "mean(c2)"))
    @test occursin("2/3 COLUMNS", explain(select(q, "sum(c1)")))

    # py-polars: lazyframe/test_projections.py::test_unnest_projection_pushdown
    lf = lazy(DataFrame((; var"x|y|z" = [1, 2], var"a|b|c" = [2, 3])))
    q = unpivot(lf, String[])
    q = unnest(with_columns(q, Strings.split_exact(col("variable"), "|", 2)), "variable")
    q = select(
        q, alias(cast_categorical(col("field_1")), "row"), alias(cast_categorical(col("field_2")), "col"),
        col("value"),
    )
    q = sort(q, cast(col("row"), String), cast(col("col"), String))
    @test _pd_cols(q) == (; row = ["b", "b", "y", "y"], col = ["c", "c", "z", "z"], value = [2, 3, 1, 2])

    # py-polars: lazyframe/test_projections.py::test_hconcat_projection_pushdown
    lf1 = lazy(DataFrame((; a = [0, 1, 2], b = [3, 4, 5])))
    lf2 = lazy(DataFrame((; c = [6, 7, 8], d = [9, 10, 11])))
    q = select(concat([lf1, lf2]; how = :horizontal), "a", "d")
    @test _pd_count(explain(q), "1/2 COLUMNS") == 2
    @test _pd_cols(q) == (; a = [0, 1, 2], d = [9, 10, 11])

    # py-polars: lazyframe/test_projections.py::test_hconcat_projection_pushdown_length_maintained
    lf1 = lazy(DataFrame((; a = [0, 1], b = [2, 3])))
    lf2 = lazy(DataFrame((; c = [4, 5, 6, 7], d = [8, 9, 10, 11])))
    q = select(concat([lf1, lf2]; how = :horizontal), "a")
    @test occursin("1/2 COLUMNS", explain(q))
    @test isequal(_pd_cols(q), (; a = [0, 1, missing, missing]))

    # py-polars: lazyframe/test_projections.py::test_unnest_columns_available
    genres = [
        "Action|Adventure|Fantasy|Sci-Fi", "Action|Adventure|Thriller", "Action|Adventure|Drama|Romance",
    ]
    lf = lazy(
        DataFrame((; title = ["Avatar", "spectre", "King Kong"], content_rating = fill("PG-13", 3), genres))
    )
    q = with_columns(lf, Lists.to_struct(Strings.split(col("genres"), "|"), ["genre$i" for i in 1:4]))
    @test isequal(
        _pd_cols(unnest(q, "genres")),
        (;
            title = ["Avatar", "spectre", "King Kong"], content_rating = fill("PG-13", 3),
            genre1 = fill("Action", 3), genre2 = fill("Adventure", 3), genre3 = ["Fantasy", "Thriller", "Drama"],
            genre4 = ["Sci-Fi", missing, "Romance"],
        ),
    )

    # py-polars: lazyframe/test_projections.py::test_double_projection_union
    lf1 = lazy(DataFrame((; a = [1, 2, 3, 4], b = [2, 3, 4, 5], c = [1, 1, 2, 2], d = [1, 2, 2, 1])))
    lf2 = lazy(DataFrame((; a = [5, 6, 7, 8], b = [6, 7, 8, 9], c = [1, 2, 1, 3])))
    q = agg(group_by(concat([select(lf1, "a", "b", "c"), lf2]), "c"; maintain_order = true), col("a"))
    @test _pd_cols(q) == (; c = [1, 2, 3], a = [[1, 2, 5, 7], [3, 4, 6], [8]])

    # py-polars: lazyframe/test_projections.py::test_asof_join_projection_
    x = collect(range(0, 5; length = 7))
    lf1 = lazy(DataFrame((; m = x, a = x, b = x, c = string.(x), d = x)))
    val = [0.0, 2.5, 2.6, 2.7, 3.4, 4.0, 5.0]
    lf2 = lazy(DataFrame((; group = [0, 2, 3, 0, 1, 2, 3], val, c = ["x", "x", "x", "y", "y", "y", "y"], b = val)))
    joined = join_asof(lf1, lf2, "b"; by = "c", strategy = :backward)
    dirty = select(lf1, "m", "a", "b", "c", "d", alias(lit(0), "group"), alias(lit(0.1), "val"))
    out = sort(collect(select(concat([joined, dirty]), "b", "a")), "b")
    @test _pd_cols(out) == (; b = repeat(x; inner = 2), a = repeat(x; inner = 2))

    # py-polars: lazyframe/test_projections.py::test_distinct_projection_pd_7578
    lf = lazy(DataFrame((; foo = ["0", "1", "2", "1", "2"], bar = ["a", "a", "a", "b", "b"])))
    out = sort(collect(agg(group_by(unique(lf), "bar"), len())), "bar")
    @test _pd_cols(out) == (; bar = ["a", "b"], len = [3, 2])
    @test _pd_types(out)[2] == UInt32

    # py-polars: lazyframe/test_projections.py::test_join_suffix_collision_9562
    df = lazy(DataFrame((; foo = [1, 2, 3], bar = [6.0, 7.0, 8.0], ham = ["a", "b", "c"])))
    other = lazy(DataFrame((; apple = ["x", "y", "z"], ham = ["a", "b", "d"])))
    q = select(innerjoin(df, other, "ham"; suffix = "m", maintain_order = :right), "ham")
    @test _pd_cols(q) == (; ham = ["a", "b"])

    # py-polars: lazyframe/test_projections.py::test_projection_join_names_9955
    batting = lazy(DataFrame((; playerID = ["abercda01"], yearID = [1871], lgID = ["NA"])))
    awards = lazy(DataFrame((; playerID = ["bondto01"], yearID = [1877], lgID = ["NL"])))
    right = select(filter(awards, col("lgID") == lit("NL")), "playerID")
    q = innerjoin(batting, right, col("playerID"), col("playerID"))
    out = collect(select(q, string.(collect_schema(batting).names)...))
    @test names(out) == ["playerID", "yearID", "lgID"]
    @test _pd_types(out) == [String, Int64, String]

    # py-polars: lazyframe/test_projections.py::test_projection_rename_10595
    lf = lazy(DataFrame((; a = Float32[], b = Float32[])))
    for q in [
            rename(select(lf, "a", "b"), ["b", "a"], ["a", "b"]),
            rename(select(lf, "a", "b"), ["c", "b", "d", "a"], ["d", "a", "c", "b"]; strict = false),
        ]
        out = collect(select(q, "a"))
        @test names(out) == ["a"] && _pd_types(out) == [Float32]
    end

    # py-polars: lazyframe/test_projections.py::test_projection_count_11841
    q = select(select(lazy(DataFrame((; x = [1]))), alias(len(), "records")), alias(lit(1), "x"), col("*"))
    @test _pd_cols(q) == (; x = [1], records = [1])

    # py-polars: lazyframe/test_projections.py::test_schema_full_outer_join_projection_pd_13287
    lf = lazy(DataFrame((; a = [1, 1], b = [2, 3])))
    lf2 = lazy(DataFrame((; a = [1, 1], c = [2, 3])))
    q = outerjoin(lf, lf2, "a", "c"; maintain_order = :right_left)
    q = select(with_columns(q, fill_null(col("a"), col("c"))), "a")
    @test _pd_cols(q) == (; a = [2, 3, 1, 1])

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_full_outer_join_duplicates
    df = lazy(DataFrame((; a = [1, 2, 3], b = [10, 20, 30])))
    q = select(with_columns(outerjoin(df, df, "a"; maintain_order = :right), alias(lit(0), "c")), "a", "c")
    @test _pd_cols(q) == (; a = [1, 2, 3], c = [0, 0, 0])

    # py-polars: lazyframe/test_projections.py::test_projection_drop_with_series_lit_14382
    b_old = DataFrame((; b = [1, 6, 8, 7]))["b"]
    df2 = lazy(DataFrame((; a = [1, 2, 4, 4], b = [true, true, true, false])))
    q = select(df2, "a", "b", alias(lit("b"), "b_name"), alias(lit(b_old), "b_old"))
    q = drop(filter(q, !col("b")), "b")
    @test _pd_cols(q) == (; a = [4], b_name = ["b"], b_old = [7])

    # py-polars: lazyframe/test_projections.py::test_cached_schema_15651
    q = filter(with_row_index(lazy(DataFrame((; col1 = [1], col2 = [2], col3 = [3])))), !is_null(col("col1")))
    collect(select(q, len()))
    @test string.(collect(collect_schema(q).names)) == names(collect(q)) == ["index", "col1", "col2", "col3"]

    # py-polars: lazyframe/test_projections.py::test_double_projection_pushdown_15895
    q = select(lazy(DataFrame((; A = [0], B = [1]))), alias(col("A"), "C"), alias(col("B"), "A"))
    @test _pd_cols(agg(group_by(q, lit(1)), col("*"))) == (; literal = [1], C = [[0]], A = [[1]])
end

@testset "projection pushdown: joins" begin
    # py-polars: lazyframe/test_projections.py::test_non_coalesce_join_projection_pushdown_16515
    left, right = lazy(DataFrame((; x = [1]))), lazy(DataFrame((; y = [1])))
    for how in (innerjoin, leftjoin, outerjoin)
        q = select(how(left, right, "x", "y"; coalesce = :keep_columns), "y")
        @test _pd_cols(q) == (; y = [1])
    end

    # py-polars: lazyframe/test_projections.py::test_non_coalesce_multi_key_join_projection_pushdown_16554
    lf1 = lazy(DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, 4, 5])))
    lf2 = lazy(DataFrame((; a = [0, 2, 3, 4, 5], b = [1, 2, 3, 5, 6], c = [7, 5, 3, 5, 7])))
    matched = [(3, 3, 3), (5, 5, 5)]
    left_only = [(a, a, missing) for a in (1, 2, 4)]
    right_only = [(missing, missing, c) for c in (7, 5, 7)]
    for (how, expected) in [
            (innerjoin, matched), (leftjoin, [matched; left_only]),
            (outerjoin, [matched; left_only; right_only]),
        ]
        duplicated = how(with_columns(lf1, alias(col("a"), "a2")), lf2, ["a", "a2"], ["b", "c"]; coalesce = :keep_columns)
        direct = how(lf1, lf2, ["a", "a"], ["b", "c"]; coalesce = :keep_columns)
        for q in (duplicated, direct)
            out = collect(select(q, "a", "b", "c"))
            rows = collect(zip(collect(out["a"]), collect(out["b"]), collect(out["c"])))
            @test isequal(sort(rows), sort(expected))
        end
    end

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_semi_anti_no_selection
    qa = lazy(DataFrame((; a = [1, 2, 3])))
    qb = lazy(DataFrame((; b = [1, 2, 3], c = [1, 2, 3])))
    for how in (semijoin, antijoin)
        @test occursin("1/2 COLUMNS", explain(how(qa, qb, "a", "b")))
    end

    # py-polars: lazyframe/test_projections.py::test_projections_collapse_17781
    frame1 = lazy(DataFrame((; index = [0], data1 = [0], data2 = [0])))
    frame2 = lazy(DataFrame((; index = [0], label1 = [true], label2 = [false], label3 = [false])))
    parts = map((frame1, frame2)) do lf
        use = [c for c in ["index", "data1", "label1", "label2"] if Symbol(c) in collect_schema(lf).names]
        select(select(lf, use...), use...)
    end
    q = leftjoin(parts..., "index")
    @test !occursin("SELECT ", explain(q))
    @test _pd_cols(q) == (; index = [0], data1 = [0], label1 = [true], label2 = [false])

    # py-polars: lazyframe/test_projections.py::test_join_projection_pushdown_drop_non_coalesced
    q = innerjoin(
        lazy(DataFrame((; a = ["L"], b = ["L"], x = ["K"], y = [0]))),
        lazy(DataFrame((; a = ["R"], b = ["R"], x = ["K"], y = [1]))), "x"; coalesce = :keep_columns,
    )
    full = (;
        a = ["L"], b = ["L"], x = ["K"], y = [0], a_right = ["R"], b_right = ["R"], x_right = ["K"], y_right = [1],
    )
    @test _pd_cols(q) == full
    q = drop(q, "b")
    plan = explain(q)
    @test _pd_at(plan, "col(\"b\").alias(\"b_right\")") < _pd_at(plan, "LEFT PLAN") <
        _pd_at(plan, "PROJECT[\"a\", \"x\", \"y\"] 3/4 COLUMNS") < _pd_at(plan, "RIGHT PLAN")
    @test _pd_cols(q) == Base.structdiff(full, NamedTuple{(:b,)})

    # py-polars: lazyframe/test_projections.py::test_join_projection_pushdown_struct_field_as_key_24446
    lhs = lazy(DataFrame((; key = ["A"], struct_val = [(key = "A",)])))
    rhs = lazy(DataFrame((; key = ["A"], val = [1])))
    for left_key in [Structs.field_by_name(col("struct_val"), "key"), lit("") + lit("") + col("key")]
        q = drop(innerjoin(lhs, rhs, left_key, col("key")), "struct_val")
        @test _pd_cols(q) == (; key = ["A"], key_right = ["A"], val = [1])
    end
end

@testset "projection pushdown: plans" begin
    # py-polars: lazyframe/test_projections.py::test_projection_empty_frame_len_16904
    q = select(lazy(DataFrame((;))), len())
    @test occursin("*/0 COLUMNS", explain(q))
    out = collect(q)
    @test _pd_cols(out) == (; len = [0])
    @test _pd_types(out) == [UInt32]

    # py-polars: lazyframe/test_projections.py::test_projection_literal_no_alias_17739
    q = select(select(lazy(DataFrame((;))), lit(false)), "literal")
    @test _pd_cols(q) == (; literal = [false])

    # py-polars: lazyframe/test_projections.py::test_with_columns_projection_pushdown
    path = joinpath(mktempdir(), "w.csv")
    write(path, "a,b,c,d,e\n1,1,1,1,1\n")
    lf = drop(scan_csv(path; include_file_paths = "path"), "a", "b")
    q = drop(with_columns(lf, alias(lit(1), "x"), alias(lit(1), "y")), "c", "d")
    plan = strip(explain(q))
    @test startswith(plan, "WITH_COLUMNS:")
    @test occursin("1/6 COLUMNS", plan)
    @test _pd_cols(q) == (; e = [1], path = [path], x = [1], y = [1])

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_height_20221
    q = select(select(lazy(DataFrame((; a = collect(0:4)))), col("a"), alias(first(col("a")), "b")), "b")
    @test _pd_cols(q) == (; b = fill(0, 5))

    # py-polars: lazyframe/test_projections.py::test_select_len_20337
    strs = ["0", "1", "2"]
    q = lazy(DataFrame((; a = strs, b = strs, c = strs, d = collect(0:2))))
    q = agg(group_by(q, col("c")), (alias(col("d") * j, "mult $j") for j in 1:2)...)
    @test collect(select(with_row_index(q, "foo"), len()))["len"][1] == 3

    # py-polars: lazyframe/test_projections.py::test_filter_count_projection_20902
    lineitem = lazy(DataFrame((; l_partkey = [1], l_quantity = [1], l_extendedprice = [1])))
    q = select(filter(lineitem, is_between(col("l_partkey"), 10, 20)), len())
    @test occursin("1/3 COLUMNS", explain(q))
    @test _pd_cols(q) == (; len = [0])

    # py-polars: lazyframe/test_projections.py::test_projection_count_21154
    lf = lazy(DataFrame((; a = [1, 2, 3], b = [4, 5, 6])))
    @test _pd_cols(select(unique(lf, ["a"]), len())) == (; len = [3])

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_row_index_reorder
    dir = mktempdir()
    csv, parquet, ipc = joinpath.(dir, ("data.csv", "data.parquet", "data.ipc"))
    write(csv, "\na,b\n1,2")
    sink_parquet(scan_csv(csv), parquet)
    sink_ipc(scan_csv(csv), ipc)
    for scan in [scan_csv(csv; row_index_name = "index"), scan_parquet(parquet; row_index_name = "index"), scan_ipc(ipc; row_index_name = "index")]
        out = collect(select(scan, col("a"), col("b"), col("index")))
        @test _pd_cols(out) == (; a = [1], b = [2], index = [0])
        @test _pd_types(out) == [Int64, Int64, UInt32]
    end

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_cspe
    lf = cache(lazy(DataFrame((; a = [1], b = [10], c = [100]))))
    q = concat([select(lf, "a"), select(lf, alias(col("b"), "a"))])
    @test occursin("DF [\"a\", \"b\", \"c\"]; PROJECT[\"a\", \"b\"] 2/3 COLUMNS", explain(q))
    @test _pd_cols(q) == (; a = [1, 10])

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_with_columns_27388
    q = select(with_columns(lazy(DataFrame((; a = [1], b = [1]))), alias(col("b"), "a")), "a")
    plan = explain(q)
    @test _pd_at(plan, "PROJECT[\"b\"] 1/2 COLUMNS") > _pd_at(plan, "DF")

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_removes_row_index
    q = drop(with_row_index(lazy(DataFrame((; a = [1])))), "index")
    @test !occursin("ROW INDEX", explain(q))

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_select_len
    lf = lazy(DataFrame((; a = [0, 1, 2])))
    @test occursin("col(\"a\") + 1", explain(select(lf, col("a") + 1)))
    q = select(select(lf, col("a") + 1), len())
    @test !occursin("col(\"a\") + 1", explain(q))
    @test _pd_cols(q) == (; len = [3])
    @test _pd_cols(select(select(lf, lit(1)), len())) == (; len = [1])

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_horizontal_extend_select_len
    q = select(concat([lf, lazy(DataFrame((; b = collect(0:4))))]; how = :horizontal), len())
    plan = explain(q)
    @test _pd_at(plan, "len()") > _pd_at(plan, "HCONCAT")
    out = collect(q)
    @test _pd_cols(out) == (; len = [5])
    @test _pd_types(out) == [UInt32]

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_non_projected_sort_column
    lf = lazy(DataFrame((; a = [0, 1, 2], b = [1, 2, 3])))
    q = drop(unique(sort(lf, "a"; rev = true), ["b"]; maintain_order = true), "a")
    plan = explain(q)
    @test _pd_at(plan, "simple π 1/1 [\"b\"]") > _pd_at(plan, "UNIQUE")
    @test _pd_cols(q) == (; b = [3, 2, 1])

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_filter_len_to_sum
    q = select(filter(tail(lazy(DataFrame((; a = [0, 1, 2]))), 2), col("a") < 2), len())
    @test occursin("col(\"a\") < 2).sum()", explain(q))
    @test _pd_cols(q) == (; len = [1])
    @test _pd_types(collect(q)) == [UInt32]
    # `count` stands for Expr.len, on a column without nulls
    q = select(filter(tail(lf, 2), col("a") < 2), count(col("b")))
    @test _pd_cols(q) == (; b = [1])

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_union_len_pushdown_28657
    part1 = with_columns(lazy(DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))), cast(col("a"), Float64))
    part2 = lazy(DataFrame((; a = [1.0, 2.0, 3.0], b = [4, 5, 6])))
    q = select(filter(concat([part1, part2]), col("b") > 1), len())
    plan = explain(q)
    @test _pd_count(plan, "(col(\"b\") > 1).sum()") == 2
    @test !occursin("len()", plan) && !occursin("WITH_COLUMNS", plan)
    @test _pd_cols(q) == (; len = [5])

    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_select_non_column_height_27807
    q = select(select(lazy(DataFrame((;))), alias(lit([1, 2, 3]), "x"), alias(lit(10), "y")), "y")
    @test _pd_cols(q) == (; y = [10, 10, 10])
end

@testset "len of a sliced and filtered scan" begin
    # py-polars: lazyframe/test_projections.py::test_projection_pushdown_fastcount_27534
    df = DataFrame((; a = collect(0:9)))
    dir = mktempdir()
    csv, parquet, ipc = joinpath.(dir, ("data.csv", "data.parquet", "data.ipc"))
    write_csv(csv, df)
    write_parquet(parquet, df)
    write_ipc(ipc, df)
    slices = [nothing, (0, 5), (-5, 5), (5, 10), (-15, 10), (-5, 10), (-15, 20)]
    for lf in (scan_csv(csv), scan_parquet(parquet), scan_ipc(ipc)), window in slices, odd in (false, true)
        q, expected = lf, collect(0:9)
        if window !== nothing
            offset, n = window
            q = slice(q, offset, n)
            start = offset < 0 ? 10 + offset : offset
            expected = expected[(max(start, 0) + 1):min(start + n, 10)]
        end
        if odd
            q = filter(q, col("a") % 2 == 1)
            expected = filter(isodd, expected)
        end
        @test collect(select(q, len()))["len"][1] == length(expected)
        @test collect(collect(q)["a"]) == expected
    end
end
