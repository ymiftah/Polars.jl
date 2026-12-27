# Offsets are 0-based. `slice` has no default length, so upstream's `None` is written as `typemax(Int)`.

@testset "slice, head, tail and limit" begin
    # py-polars: operations/test_slice.py::test_tail_union
    parts = [lazy(DataFrame((; a = [i, i + 1]))) for i in (1, 3, 5)]
    @test collect(tail(concat(parts), 1))[:a] == [6]

    # py-polars: operations/test_slice.py::test_python_slicing_data_frame
    df = DataFrame((; a = [1, 2, 3], b = ["a", "b", "c"]))
    for (offset, len, a, b) in [
            (1, 10, [2, 3], ["b", "c"]), (1, 2, [2, 3], ["b", "c"]),
            (1, typemax(Int), [2, 3], ["b", "c"]), (-5, 4, [1, 2], ["a", "b"]),
        ]
        r = slice(df, offset, len)
        @test r[:a] == a
        @test r[:b] == b
    end

    # py-polars: operations/test_slice.py::test_python_slicing_series
    s = DataFrame((; a = UInt8.(0:5)))
    for (offset, len, expected) in [
            (2, 3, [2, 3, 4]), (4, 1, [4]), (4, typemax(Int32), [4, 5]), (3, typemax(Int32), [3, 4, 5]),
            (-2, typemax(Int32), [4, 5]), (-7, 4, [0, 1, 2]), (-700, 4, []),
        ]
        @test select(s, slice(col("a"), offset, len))[:a] == expected
    end

    # py-polars: operations/test_slice.py::test_python_slicing_lazy_frame
    ldf = lazy(DataFrame((; a = [1, 2, 3, 4], b = ["a", "b", "c", "d"])))
    for len in (10, 4, typemax(Int))
        r = collect(slice(ldf, 2, len))
        @test r[:a] == [3, 4]
        @test r[:b] == ["c", "d"]
    end

    # py-polars: operations/test_slice.py::test_head_tail_limit
    ten = DataFrame((; a = 0:9, b = 0:9))
    for (r, expected) in [
            (head(ten, 5), 0:4), (limit(ten, 5), 0:4), (tail(ten, 5), 5:9),
            (head(ten, 100), 0:9), (limit(ten, 100), 0:9), (tail(ten, 100), 0:9),
        ]
        @test r[:a] == expected
        @test r[:b] == expected
    end
    # negative `n` is rejected here (see the `head` and `tail` docstrings)
    for f in (head, limit, tail), n in (-7, -12)
        @test_throws ArgumentError f(ten, n)
    end

    # py-polars: operations/test_slice.py::test_slice_nullcount
    for base in ([0, missing], [missing, missing], [0, 0])
        ref = repeat(Union{Missing, Int}[base...], 128)
        r = select(
            DataFrame((; a = ref)),
            alias(null_count(col("a")), "all"),
            alias(null_count(slice(col("a"), 64, typemax(Int32))), "tail"),
            alias(null_count(slice(slice(col("a"), 50, 60), 25, typemax(Int32))), "twice"),
        )
        @test r[:all] == [count(ismissing, ref)]
        @test r[:tail] == [count(ismissing, ref[65:end])]
        @test r[:twice] == [count(ismissing, ref[76:110])]
    end

    # py-polars: operations/test_slice.py::test_slice_negative_offset_none_len_26150
    frame = DataFrame((; c0 = [1, 2, 3], c1 = [6.0, 7.0, 8.0], c2 = ["a", "b", "c"]))
    r = slice(frame, -10, typemax(Int))
    @test r[:c0] == [1, 2, 3] && r[:c1] == [6.0, 7.0, 8.0] && r[:c2] == ["a", "b", "c"]

    # py-polars: operations/test_slice.py::test_n_rows_slice_pushdown_26656
    path = joinpath(mktempdir(), "x.csv")
    write(path, "x\n"^20)
    @test size(collect(head(scan_csv(path; n_rows = 5), 10)), 1) == 5
end

@testset "slice pushdown" begin
    # py-polars: operations/test_slice.py::test_hstack_slice_pushdown
    lf = lazy(DataFrame((; column_0 = [0], column_1 = [1])))
    @test !startswith(explain(slice(with_columns(lf, col("column_0") * 1000), 0, 5)), "SLICE")

    # py-polars: operations/test_slice.py::test_hconcat_slice_pushdown
    frames = [lazy(DataFrame(NamedTuple{(Symbol("column_", i),)}((collect(i:(i + 9)),)))) for i in 0:2]
    q = slice(concat(frames; how = :horizontal), 2, 3)
    @test !startswith(explain(q), "SLICE")
    r = collect(q)
    for i in 0:2
        @test r["column_$i"] == (i + 2):(i + 4)
    end

    a = lazy(DataFrame((; x = [1, 2, 3, 4, 5])))
    b = lazy(DataFrame((; y = [10, 20, 30])))
    # py-polars: operations/test_slice.py::test_hconcat_tail_unequal_heights_27552
    # `:horizontal` pads the shorter frame, like upstream's `horizontal_extend`
    for r in (collect(tail(concat([a, b]; how = :horizontal), 2)), tail(concat([collect(a), collect(b)]; how = :horizontal), 2))
        @test r[:x] == [4, 5]
        @test isequal(collect(r[:y]), [missing, missing])
    end
    # py-polars: operations/test_slice.py::test_slice_pushdown_literal_projection_14349
    base = lazy(select(DataFrame((; x = [1])), alias(lit(Series("a", collect(0:9))), "a")))
    tens = lit(Series("b", collect(10:19)))
    for q in (with_columns(base, alias(tens, "b")), select(base, col("a"), alias(tens, "b")))
        r = collect(head(q, 5))
        @test r[:a] == 0:4
        @test r[:b] == 10:14
    end
    nothing_ = lazy(DataFrame((;)))
    for q in (select(nothing_, alias(lit(1), "x")), with_columns(nothing_, alias(lit(1), "x")), select(base, alias(lit(1), "x")))
        @test size(collect(head(q, 1)), 1) == 1
    end
    for q in (
            select(base, col("a"), alias(lit(1), "x")),
            with_columns(base, alias(lit(1), "x")),
            with_columns(base, col("a") + 1),
            with_columns(base, alias(lit(1), "b"), alias(lit(2), "c")),
        )
        q = head(q, 1)
        @test !occursin("SLICE", explain(q))
        @test size(collect(q), 1) == 1
    end
    q = head(with_columns(base, alias(lit(1), "a"), alias(lit(2), "b")), 1)
    plan = explain(q)
    @test first(findfirst("SLICE", plan)) < first(findfirst("WITH_COLUMNS", plan))
    @test size(collect(q), 1) == 1

    # py-polars: operations/test_slice.py::test_double_sort_slice_pushdown_15779
    q = sort(head(sort(lazy(DataFrame((; foo = [1, 2]))), "foo"), 0), "foo")
    @test size(collect(q)) == (0, 1)

    # py-polars: operations/test_slice.py::test_slice_pushdown_simple_projection_18288
    q = with_columns(lazy(DataFrame((; col = ["0", "notanumber"]))), cast(col("col"), Int64))
    r = collect(head(with_columns(q, col("col"), lit(missing)), 1))
    @test r[:col] == [0]
    @test isequal(collect(r[:literal]), [missing])

    # py-polars: operations/test_slice.py::test_slice_after_sort_with_nulls_20079
    s = lazy(DataFrame((; a = [missing, 1.2, missing])))
    for (nulls_last, expected) in [(true, [1.2, missing, missing]), (false, [missing, missing, 1.2])]
        @test isequal(collect(collect(slice(sort(s, "a"; nulls_last), 0, 10))[:a]), expected)
    end

    # py-polars: operations/test_slice.py::test_slice_pushdown_panic_20216
    q = lazy(DataFrame((; A = ["1/1"])))
    q = with_columns(q, Strings.split(col("A"), "/"))
    q = with_columns(q, when(!is_null(col("A")), Lists.get(col("A"), 0), lit(missing)))
    @test collect(slice(q, 0, 1))[:A] == ["1"]
    @test collect(q)[:A] == ["1"]

    # py-polars: operations/test_slice.py::test_slice_empty_morsel_input
    empty = lazy(DataFrame((; a = Float64[])))
    for offset in (999, -999)
        r = collect(slice(slice(empty, offset, 3), offset, 3))
        @test size(r) == (0, 1)
        @test only(Tables.schema(r).types) == Float64
    end

    # py-polars: operations/test_slice.py::test_slice_pushdown_pushes_past_fallible
    lists = lazy(DataFrame((; a = [[1]])))
    barrier = alias(sort(col("a")), "BARRIER")
    fallible = alias(Lists.get(col("a"), 1; null_on_oob = false), "b")
    for q in (select(lists, col("a"), barrier), with_columns(lists, barrier))
        q = with_columns(with_columns(q, alias(lit(1), "MARKER")), fallible)
        @test_throws PolarsError collect(q)
        plan = explain(head(q, 1))
        @test first(findfirst("BARRIER", plan)) > first(findfirst("SLICE", plan)) > first(findfirst("MARKER", plan))
        @test_throws PolarsError collect(head(q, 1))
        r = collect(head(q, 0))
        @test size(r) == (0, 4)
        @test names(r) == collect(String.(collect_schema(head(q, 0)).names))
    end
end

@testset "slice of a slice" begin
    # py-polars: operations/test_slice.py::test_slice_slice_pushdown
    function reference(a, offset, len)
        offset < 0 && (offset += length(a))
        if offset < 0
            len += offset
            offset = 0
        end
        len = max(len, 0)
        return a[min(offset + 1, end + 1):min(offset + len, end)]
    end
    x = [1, 2, 3, 4]
    lf = lazy(DataFrame((; x)))
    wrong = [
        (i_off, i_len, o_off, o_len) for o_off in -10:9 for o_len in 0:9 for i_off in -10:9 for i_len in 0:9
            if collect(collect(slice(slice(lf, i_off, i_len), o_off, o_len))[:x]) !=
            reference(reference(x, i_off, i_len), o_off, o_len)
    ]
    @test isempty(wrong)
end

@testset "slice, gather, get, head and tail of literals keep the lazy schema" begin
    # py-polars: operations/test_slice.py::test_schema_slice_on_literal_23999
    # py-polars: operations/test_slice.py::test_schema_gather_get_on_literal_24101
    # py-polars: operations/test_slice.py::test_schema_head_tail_on_literal_24102
    df = DataFrame((; g = [10, 10, 10, 20, 20, 30], a = zeros(Int, 6), b = ones(Int, 6), c = [11, 12, 13, 21, 22, 31]))
    literals = [lit(7), implode(lit(7)), implode(implode(lit(7))), lit(Series("s", [7, 8, 9])), col("c")]
    function same_schema(q)
        lazy_schema, schema_ = collect_schema(q), Tables.schema(collect(q))
        return lazy_schema.names == schema_.names && map(nonmissingtype, lazy_schema.types) == map(nonmissingtype, schema_.types)
    end
    indices = (0, lit(0), first(col("a")))
    for grouped in (true, false), l in literals
        query(e) = grouped ? agg(group_by(lazy(df), "g"), e) : select(lazy(df), e)
        for offset in indices, len in (0, lit(0), first(col("b")))
            @test same_schema(query(slice(l, offset, len)))
        end
        for i in indices
            @test same_schema(query(gather(l, i)))
            @test same_schema(query(get(l, i)))
        end
        @test same_schema(query(head(l, 1)))
        @test same_schema(query(Base.tail(l, 1)))
    end
end

@testset "slice within groups" begin
    # py-polars: operations/test_slice.py::test_slice_first_in_agg_18551
    d = DataFrame((; id = [1, 1, 2], name = ["A", "B", "C"], value = [31, 21, 32]))
    by_value = sort_by(col("name"), "value")
    r = collect(
        agg(
            group_by(lazy(d), "id"; maintain_order = true),
            alias(by_value, "sort_by"),
            alias(first(slice(by_value, 0, 1)), "x"),
            alias(first(slice(by_value, 1, 1)), "y"),
        )
    )
    @test r[:id] == [1, 2]
    @test collect(r[:sort_by]) == [["B", "A"], ["C"]]
    @test r[:x] == ["B", "C"]
    @test isequal(collect(r[:y]), ["A", missing])
end
