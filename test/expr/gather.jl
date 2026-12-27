# `gather` and `get` take 0-based indices, like upstream.

@testset "gather and get: negative and out-of-bounds indices, lists and arrays" begin
    # py-polars: operations/test_gather.py::test_negative_index
    df = DataFrame((; a = [1, 2, 3, 4, 5, 6]))
    @test select(df, gather(col("a"), [0, -1]))[:a] == [1, 6]
    r = sort(collect(agg(group_by(lazy(df), alias(col("a") % 2, "k")), alias(gather(col("a"), [0, -1]), "b"))), "k")
    @test r[:k] == [0, 1]
    @test collect(r[:b]) == [[2, 6], [1, 5]]

    # py-polars: operations/test_gather.py::test_expr_gather_null_on_oob, ::test_series_gather_null_on_oob
    r = select(DataFrame((; a = [1, 2, 3])), gather(col("a"), [0, 1, 10]; null_on_oob = true))
    @test isequal(collect(r[:a]), [1, 2, missing])

    # py-polars: operations/test_gather.py::test_gather_str_col_18099
    r = with_columns(DataFrame((; foo = [1, 2, 3], idx = [0, 0, 1])), gather(col("foo"), col("idx")))
    @test r[:foo] == [1, 1, 2]
    @test r[:idx] == [0, 0, 1]

    # py-polars: operations/test_gather.py::test_get_typed_index_null_on_oob_true
    # py-polars: operations/test_gather.py::test_get_typed_index_null_on_oob_false_raises
    # py-polars: operations/test_gather.py::test_get_typed_index_default_raises_out_of_bounds
    for T in (Int64, UInt64)
        r = select(DataFrame((; value = [1, 2, 10])), get(col("value"), cast(lit(5), T); null_on_oob = true))
        @test isequal(collect(r[:value]), [missing])
        two = DataFrame((; value = [10, 11]))
        @test_throws PolarsError select(two, get(col("value"), cast(lit(5), T); null_on_oob = false))
        @test_throws PolarsError select(two, get(col("value"), cast(lit(5), T)))
    end

    # py-polars: operations/test_gather.py::test_list_get_null_offset_17248
    m = DataFrame((; material = [["PB", "PVC", "CI"], ["CI"], ["CI"]]))
    r = select(m, alias(Lists.get(when(Lists.lengths(col("material")) == 1, col("material"), lit(missing)), 0), "result"))
    @test isequal(collect(r[:result]), [missing, "CI", "CI"])

    # py-polars: operations/test_gather.py::test_list_get_null_oob_17252
    names_ = DataFrame((; name = ["BOB-3", "BOB", missing]))
    split_ = with_columns(names_, Strings.split(col("name"), "-"))
    @test isequal(collect(with_columns(split_, Lists.get(col("name"), 0))[:name]), ["BOB", "BOB", missing])

    with_null = DataFrame((; a = [[1, 2], missing, [1, 2, 3]]))
    no_null = DataFrame((; a = [[1, 2], [1, 2], [1, 2, 3]]))
    short = DataFrame((; a = [[1, 2], [1], [1, 2, 3]]))
    by_column(df, i; options...) = select(with_columns(df, alias(lit(i), "idx")), Lists.get(col("a"), col("idx"); options...))[:a]
    # py-polars: operations/test_gather.py::test_list_get_null_on_oob_false_success
    for (df, expected) in [(with_null, [2, missing, 2]), (no_null, [2, 2, 2])]
        @test isequal(collect(select(df, Lists.get(col("a"), 1; null_on_oob = false))[:a]), expected)
        @test isequal(collect(by_column(df, 1; null_on_oob = true)), expected)
    end
    for df in (with_null, short)
        # py-polars: operations/test_gather.py::test_list_get_null_on_oob_false_failure
        @test_throws PolarsError select(df, Lists.get(col("a"), 2; null_on_oob = false))
        @test_throws PolarsError by_column(df, 2; null_on_oob = false)
        # py-polars: operations/test_gather.py::test_list_get_null_on_oob_true
        @test isequal(collect(select(df, Lists.get(col("a"), 2; null_on_oob = true))[:a]), [missing, missing, 3])
        @test isequal(collect(by_column(df, 2; null_on_oob = true)), [missing, missing, 3])
    end

    # py-polars: operations/test_gather.py::test_gather_list_19243
    lists = with_columns(DataFrame((; a = [[0.1, 0.2, 0.3]])), alias(implode(lit([0])), "c"))
    r = with_columns(lists, alias(Lists.gather(col("a"), col("c"); null_on_oob = true), "gather"))
    @test collect(r[:a]) == [[0.1, 0.2, 0.3]]
    @test collect(r[:c]) == [[0]]
    @test collect(r[:gather]) == [[0.1]]

    # py-polars: operations/test_gather.py::test_gather_array_list_null_19302
    nul = DataFrame((; data = Union{Missing, Vector{Vector{Float32}}}[missing]))
    arrays = select(nul, Lists.apply(col("data"), Lists.to_array(element(), 1)))
    r = select(arrays, Lists.get(col("data"), 0))
    @test select(r, is_null(col("data")))[:data] == [true]

    # py-polars: operations/test_gather.py::test_gather_array
    squares = DataFrame((; a = [[[0, 1], [2, 3]], [[4, 5], [6, 7]], [[8, 9], [10, 11]], [[12, 13], [14, 15]]]))
    squares = select(squares, Lists.to_array(Lists.apply(col("a"), Lists.to_array(element(), 2)), 2))
    values(df) = collect(explode(explode(df, "a"), "a")[:a])
    for idx in ([1, 2], [0, 0], [1, 0], fill(1, 8))
        @test values(select(squares, gather(col("a"), idx))) == reduce(vcat, [collect((4i):(4i + 3)) for i in idx])
    end
    r = select(squares, gather(col("a"), lit(Series("i", [0, 1, missing, 3]))))
    @test select(r, is_null(col("a")))[:a] == [false, false, true, false]

    # py-polars: operations/test_gather.py::test_gather_array_outer_validity_19482
    ones_ = select(DataFrame((; a = [[1], [1]], i = [0, 1])), alias(Lists.to_array(col("a"), 1), "a"), col("i"))
    s = select(ones_, alias(when(col("i") == 0, col("a"), lit(missing)), "a"))
    for r in (s, select(s, gather(col("a"), [0, 1])))
        @test select(r, is_null(col("a")))[:a] == [false, true]
        @test isequal(collect(explode(r, "a")[:a]), [1, missing])
    end
end

@testset "gather and get within groups" begin
    grouped(df, key, exprs...) = collect(agg(group_by(lazy(df), key; maintain_order = true), exprs...))

    # py-polars: operations/test_gather.py::test_gather_agg_schema
    d = DataFrame((; group = repeat(["one", "two"]; inner = 3), value = [1, 98, 2, 3, 99, 4]))
    lf = agg(group_by(lazy(d), "group"; maintain_order = true), get(col("value"), 1))
    @test nonmissingtype(collect_schema(lf).types[2]) == Int64
    @test collect(lf)[:value] == [98, 99]

    # py-polars: operations/test_gather.py::test_gather_lit_single_16535
    r = grouped(DataFrame((; x = [1, 2, 2, 1], y = [1, 2, 3, 4])), "x", gather(col("*"), [1]))
    @test names(r) == ["x", "y"]
    @test r[:x] == [1, 2]
    @test collect(r[:y]) == [[4], [3]]

    # py-polars: operations/test_gather.py::test_chunked_gather_phys_repr_17446
    dfa = DataFrame((; replace_unique_id = [0, 1]))
    for typed in (e -> cast(e, Date), e -> cast(e, Time), cast_duration)
        b = with_columns(dfa, alias(typed(lit(missing)), "ds_start_date_right"))
        r = leftjoin(dfa, concat([b, b]), "replace_unique_id")
        @test size(r) == (4, 2)
        @test sort(r[:replace_unique_id]) == [0, 0, 1, 1]
        @test all(ismissing, collect(r[:ds_start_date_right]))
    end

    # py-polars: operations/test_gather.py::test_gather_len_19561
    idxs = lit(Series("i", [1, 2, 2, 3, 3, 3]))
    r = grouped(DataFrame((; foo = fill("baz", 4), bar = collect(0:3))), "foo", alias(count(gather(col("bar"), idxs)), "gather"))
    @test r[:foo] == ["baz"]
    @test r[:gather] == [6]

    # py-polars: operations/test_gather.py::test_gather_agg_group_update_scalar
    s = DataFrame((; gid = [0, 0, 1, 1], x = ["0:0", "0:1", "1:0", "1:1"]))
    r = grouped(s, "gid", alias(first(gather(col("x"), last(col("gid")))), "x_at_gid"))
    @test r[:gid] == [0, 1]
    @test r[:x_at_gid] == ["0:0", "1:1"]

    three = DataFrame((; gid = [0, 0, 1], x = ["0:0", "0:1", "1:0"]))
    # py-polars: operations/test_gather.py::test_gather_agg_group_update_literal
    @test grouped(three, "gid", first(gather(col("x"), 0)))[:x] == ["0:0", "1:0"]
    # py-polars: operations/test_gather.py::test_gather_agg_group_update_negative
    @test grouped(three, "gid", first(gather(col("x"), -1)))[:x] == ["0:1", "1:0"]
    # py-polars: operations/test_gather.py::test_gather_agg_group_update_multiple
    six = DataFrame((; gid = [0, 0, 0, 0, 1, 1], x = ["0:0", "0:1", "0:2", "0:3", "1:0", "1:1"]))
    @test grouped(six, "gid", first(gather(col("x"), [0, 1])))[:x] == ["0:0", "1:0"]

    v = DataFrame((; group = repeat([100, 200]; inner = 3), value = [1, 2, 3, 2, 3, 4]))
    # py-polars: operations/test_gather.py::test_get_agg_group_update_literal_21610
    r = grouped(v, "group", col("value") - get(col("value"), 0))
    @test r[:group] == [100, 200]
    @test collect(r[:value]) == [[0, 1, 2], [0, 1, 2]]
    # py-polars: operations/test_gather.py::test_get_agg_group_update_scalar_21610
    r = grouped(v, "group", col("value") - get(col("value"), first(col("value"))))
    @test collect(r[:value]) == [[-1, 0, 1], [-2, -1, 0]]

    # py-polars: operations/test_gather.py::test_get_dt_truncate_21533
    days = select(DataFrame((; timestamp = collect(DateTime(2016, 1, 1):Day(1):DateTime(2017, 12, 31)))), col("timestamp"))
    days = with_columns(days, alias(Dt.month(col("timestamp")), "month"))
    r = grouped(days, "month", alias(Dt.truncate(get(col("timestamp"), 0), "1m"), "trunc_ts"))
    @test r[:month] == 1:12
    @test r[:trunc_ts] == DateTime.(2016, 1:12, 1)

    # py-polars: operations/test_gather.py::test_gather_group_by_23696
    a = DataFrame((; a = [1, 2, 3, 4], b = [0, 0, 1, 1], c = [0, 0, -1, -1]))
    for maintain_order in (false, true)
        r = collect(
            agg(
                group_by(lazy(a), col("a") % 2; maintain_order),
                alias(get(col("a"), get(col("b"), 0)), "get_first"),
                alias(get(col("a"), get(col("b"), 1)), "get_last"),
                alias(gather(col("a"), col("b")), "normal"),
                alias(gather(col("a"), col("c")), "signed"),
                alias(gather(col("a"), drop_nulls(col("b"))), "drop_nulls"),
                alias(gather(col("a"), drop_nulls(col("c"))), "drop_nulls_signed"),
                alias(gather(col("a"), [0, 1]), "literal"),
                alias(gather(col("a"), [0, -1]), "literal_signed"),
            )
        )
        maintain_order || (r = sort(r, "a"; rev = true))
        @test r[:a] == [1, 0]
        @test r[:get_first] == [1, 2]
        @test r[:get_last] == [3, 4]
        for name in ("normal", "signed", "drop_nulls", "drop_nulls_signed", "literal", "literal_signed")
            @test collect(r[name]) == [[1, 3], [2, 4]]
        end
    end

    # py-polars: operations/test_gather.py::test_gather_invalid_indices_groupby_24182
    @test_throws PolarsError grouped(DataFrame((; x = [1, 2])), lit(true), gather(col("x"), lit("y")))

    # py-polars: operations/test_gather.py::test_gather_group_by_lit
    for maintain_order in (false, true)
        lf = group_by(lazy(DataFrame((; a = [1, 2, 3]))), "a"; maintain_order)
        r = collect(agg(lf, alias(gather(implode(lit(1)), [0, 0, 0]), "literal")))
        maintain_order || (r = sort(r, "a"))
        @test r[:a] == [1, 2, 3]
        @test collect(r[:literal]) == fill(fill([1], 3), 3)
    end

    # py-polars: operations/test_gather.py::test_get_window_with_filtered_empty_groups_23029
    w = DataFrame((; group = [1, 1, 2, 2, 3, 3], value = [10, 20, 30, 40, 50, 60], keep = [false, true, false, false, true, true]))
    kept = filter(col("value"), col("keep"))
    r = with_columns(w, alias(over(get(kept, 0; null_on_oob = true), "group"), "get_first"), alias(over(first(kept), "group"), "first_value"))
    @test isequal(collect(r[:get_first]), [20, 20, missing, missing, 50, 50])
    @test isequal(collect(r[:first_value]), [20, 20, missing, missing, 50, 50])
end
