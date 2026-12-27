# Ports of py-polars' operations/test_queries.py. test_slice_pushdown_queries is in lazyframe.jl.
using TimeZones

_q_cols(df) = Tables.columntable(df isa DataFrame ? df : collect(df))
_q_rows(df) = [Tuple(row) for row in Tables.rowtable(df isa DataFrame ? df : collect(df))]

@testset "queries: group_by" begin
    # py-polars: operations/test_queries.py::test_repeat_expansion_in_group_by
    df = DataFrame((; g = [1, 2, 2, 3, 3, 3]))
    ones_ = alias(cum_sum(int_range(0, Polars.len()) * 0 + 1), "repeat")
    out = _q_cols(agg(group_by(df, "g"; maintain_order = true), ones_))
    @test out == (; g = [1, 2, 3], repeat = [[1], [1, 2], [1, 2, 3]])

    # py-polars: operations/test_queries.py::test_agg_after_head
    df = DataFrame((; a = [1, 1, 1, 2, 2, 3, 3, 3, 3], b = 1:9))
    for maintain_order in (true, false)
        out = agg(group_by(df, "a"; maintain_order), sum(head(col("b"), 3)))
        maintain_order || (out = sort(out, "a"))
        @test _q_cols(out) == (; a = [1, 2, 3], b = [6, 9, 21])
    end

    # py-polars: operations/test_queries.py::test_overflow_uint16_agg_mean
    df = with_columns(DataFrame((; col1 = fill("A", 1025), col3 = fill(64, 1025))), cast(col("col3"), UInt16))
    @test _q_cols(agg(group_by(df, "col1"), mean(col("col3")))) == (; col1 = ["A"], col3 = [64.0])

    # py-polars: operations/test_queries.py::test_binary_on_list_agg_3345
    df = DataFrame((; group = ["A", "A", "A", "B", "B", "B", "B"], id = [1, 2, 1, 4, 5, 4, 6]))
    # `unique_counts` is the count field of `value_counts` (sorted, so that both uses of `share` see the same order).
    share = Structs.field_by_name(value_counts(col("id"); sort = true), "count") / count(col("id"))
    out = _q_cols(agg(group_by(df, "group"; maintain_order = true), alias(sum(log(lit(Float64(ℯ)), share) * -1 * share), "id")))
    @test out.group == ["A", "B"]
    @test out.id ≈ [0.6365141682948128, 1.0397207708399179]

    # py-polars: operations/test_queries.py::test_maintain_order_after_sampling
    df = DataFrame((; type = ["A", "B", "C", "D", "A", "B", "C", "D"], value = [1, 3, 2, 3, 4, 5, 3, 4]))
    @test _q_cols(agg(group_by(df, "type"; maintain_order = true), sum(col("value")))) ==
        (; type = ["A", "B", "C", "D"], value = [5, 8, 5, 7])

    # py-polars: operations/test_queries.py::test_group_by_agg_equals_zero_3535
    df = DataFrame(
        (;
            key = ["aa", "bb", "bb", "cc", "cc"], val1 = Union{Missing, Int16}[10, -10, 10, -99, missing],
            val2 = Union{Missing, Float32}[missing, 0.5, -0.5, 10.5, 0.0],
        )
    )
    out = _q_cols(agg(group_by(df, col("key"); maintain_order = true), sum(col("val1")), sum(col("val2"))))
    @test out == (; key = ["aa", "bb", "cc"], val1 = [10, 0, -99], val2 = [0.0, 0.0, 10.5])

    # py-polars: operations/test_queries.py::test_group_by_followed_by_limit
    lf = lazy(
        DataFrame(
            (; key = ["xx", "yy", "zz", "xx", "zz", "zz"], val1 = [15, 25, 10, 20, 20, 20], val2 = [-33, 20, 44, -2, 16, 71])
        )
    )
    grouped = agg(group_by(lf, "key"; maintain_order = true), sum(col("val1")), sum(col("val2")))
    all_rows = [("xx", 35, -35), ("yy", 25, 20), ("zz", 50, 131)]
    @test sort(_q_rows(grouped)) == all_rows
    @test sort(_q_rows(head(grouped, 2))) == all_rows[1:2]
    @test sort(_q_rows(head(grouped, 10))) == all_rows

    # py-polars: operations/test_queries.py::test_ternary_none_struct
    df = DataFrame((; groups = [1, 2, 3, 4], values = [missing, missing, 1, 2]))
    stats = as_struct([alias(sum(col("values")), "sum"), alias(Polars.len() - null_count(col("values")), "count")])
    out = agg(group_by(df, "groups"; maintain_order = true), alias(when(null_count(col("values")) == 0, stats, missing), "out"))
    @test collect(out["groups"]) == [1, 2, 3, 4]
    @test isequal(collect(out["out"]), [missing, missing, (sum = 1, count = 1), (sum = 2, count = 1)])

    # py-polars: operations/test_queries.py::test_opaque_filter_on_lists_3784
    lf = lazy(DataFrame((; str = ["A", "B", "A", "B", "C"], group = [1, 1, 2, 1, 2])))
    lf = with_columns(lf, cast_categorical(col("str")))
    groups = agg(group_by(lf, "group"), alias(col("str"), "str_list"))
    a_before_b(values) = "A" in values && "B" in values && findfirst(==("A"), values) < findfirst(==("B"), values)
    q = filter(groups, map_elements(a_before_b, col("str_list"); return_type = Bool))
    @test _q_cols(q) == (; group = [1], str_list = [["A", "B", "B"]])
end

@testset "queries: sorted group_by" begin
    # py-polars: operations/test_queries.py::test_sorted_group_by_optimization
    df = DataFrame((; a = [3, 0, 4, 1, 1, 3, 2, 0, 4, 4, 2, 3, 0, 1, 2, 2, 4, 3, 0, 1]))
    for rev in (false, true), nulls_last in (false, true), maintain_order in (false, true)
        presorted = with_columns(df, sort(col("a"); rev, nulls_last))
        implicit = agg(group_by(presorted, "a"; maintain_order), alias(Polars.len(), "len"))
        explicit = sort(agg(group_by(df, "a"; maintain_order), alias(Polars.len(), "len")), "a"; rev, nulls_last)
        order(x) = maintain_order ? x : sort(x)
        @test order(_q_rows(implicit)) == order(_q_rows(explicit))
        @test sort(_q_rows(implicit)) == [(a, 4) for a in 0:4]
    end
end

@testset "queries: expressions and frames" begin
    # py-polars: operations/test_queries.py::test_sort_by_bools
    df = DataFrame((; foo = [1, 2, 3], bar = [6.0, 7.0, 8.0], ham = ["a", "b", "c"]))
    out = sort(with_columns(df, alias(mod(col("foo"), 2) == 1, "foo_odd")), ["foo_odd", "foo"])
    @test _q_rows(out) == [(2, 7.0, "b", false), (1, 6.0, "a", true), (3, 8.0, "c", true)]

    # py-polars: operations/test_queries.py::test_median_on_shifted_col_3522
    df = DataFrame((; foo = [DateTime(2022, 5, 5, 12, 31, 34), DateTime(2022, 5, 5, 12, 47, 1), DateTime(2022, 5, 6, 8, 59, 11)]))
    diffs = select(df, Dt.total_seconds(diff(col("foo"))))
    @test collect(select(diffs, median(col("foo")))["foo"]) == [36828.5]

    # py-polars: operations/test_queries.py::test_dtype_concat_3735
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float16, Float32, Float64)
        out = concat([DataFrame((; val = T[1, 2])), DataFrame((; val = T[3, 4]))])
        @test names(out) == ["val"]
        @test collect(out["val"]) == T[1, 2, 3, 4]
        @test nonmissingtype(eltype(out["val"])) == T
    end

    # py-polars: operations/test_queries.py::test_edge_cast_string_duplicates_4259
    df = cast(DataFrame((; a = [99, 54612, 546121], b = [1, 14484, 4484])), String)
    mask = is_duplicated(as_struct([col("a"), col("b")]))
    out = filter(df, lit(select(df, alias(mask, "mask"))["mask"]))
    @test size(out) == (0, 2)

    # py-polars: operations/test_queries.py::test_query_4438
    df = DataFrame((; x = [1, 2, 3, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 1, 1]))
    q = with_columns(lazy(df), alias(rolling_max(col("x"), 3), "rolling_max"))
    q = with_columns(q, fill_null(col("*"); strategy = :backward))
    q = with_columns(q, alias(rolling_max(col("rolling_max"), 3), "rolling_max_2"))
    @test isequal(_q_cols(q).rolling_max_2, [missing, missing, 3, 10, 10, 10, 10, 10, 9, 8, 7, 6, 5, 4, 3])

    # py-polars: operations/test_queries.py::test_query_4538
    df = DataFrame((; value = ["aaa", "bbb"]))
    out = select(df, is_in(Strings.uppercase(col("value")), ["AAA"]))
    @test _q_cols(out).value == [true, false]

    # py-polars: operations/test_queries.py::test_none_comparison_4773
    df = DataFrame((; x = [0, 1, missing, 2], y = [1, 2, missing, 3]))
    @test _q_rows(filter(df, col("x") != col("y"))) == [(0, 1), (1, 2), (2, 3)]

    # py-polars: operations/test_queries.py::test_datetime_supertype_5236
    now_ = DateTime(2024, 3, 5, 12)
    df = with_columns(
        DataFrame((; StartDateTime = [now_, now_], EndDateTime = [now_, now_])),
        Dt.replace_time_zone(col("StartDateTime"), "UTC"), Dt.replace_time_zone(col("EndDateTime"), "UTC"),
    )
    out = filter(df, col("StartDateTime") < max(Dt.truncate(col("EndDateTime"), "1d")) - Day(1))
    @test size(out) == (0, 2)
    @test all(T -> nonmissingtype(T) == ZonedDateTime, Tables.schema(Tables.columns(out)).types)

    # py-polars: operations/test_queries.py::test_shift_drop_nulls_10875
    q = drop_nulls(select(lazy(DataFrame((; a = [1, 2, 3]))), shift(col("*"), 1)))
    @test _q_cols(q).a == [1, 2]

    # py-polars: operations/test_queries.py::test_temporal_downcasts, ::test_temporal_time_casts
    base = select(DataFrame((; a = [-1, 0, 1])), cast(col("a"), DateTime))
    physical(expr) = collect(select(base, cast(expr, Int64))["a"])
    @test physical(col("a")) == [-1, 0, 1]
    for expr in (Dt.date(col("a")), cast(col("a"), Date))
        @test collect(select(base, expr)["a"]) == [Date(1969, 12, 31), Date(1970, 1, 1), Date(1970, 1, 1)]
    end
    ms = cast(col("a"), DateTime; time_unit = :ms)
    @test physical(ms) == [-1, 0, 0]
    @test collect(select(base, ms)["a"]) == [DateTime(1969, 12, 31, 23, 59, 59, 999), DateTime(1970), DateTime(1970)]
    for expr in (Dt.time(col("a")), cast(col("a"), Dates.Time))
        @test collect(select(base, expr)["a"]) ==
            [Time(23, 59, 59, 999, 999), Time(0), Time(0, 0, 0, 0, 1)]
    end
end

@testset "queries: optimized plans give the unoptimized result" begin
    # py-polars: operations/test_queries.py::test_order_queries
    # There are no optimization flags: each result is compared with the values that the plan stands for.
    lf = lazy(DataFrame((; a = 0:99, b = 0:99)))
    plain = [(i, i) for i in 0:99]
    cumulated = [(div(i * (i + 1), 2), i) for i in 0:99]
    bumped = [(i, i + 1) for i in 0:99]
    for q in (cache(agg(group_by(lf, "a", "b"; maintain_order = true))), cache(lf))
        q1 = with_columns(q, cum_sum(col("a")))
        @test _q_rows(concat([q1, q])) == [cumulated; plain]
        @test sort(_q_rows(unique(concat([q1, q])))) == sort(unique([cumulated; plain]))
        q2 = unique(with_columns(q, col("b") + 1), ["a"])
        @test sort(_q_rows(unique(concat([q1, q2])))) == sort(unique([cumulated; bumped]))
    end
end
