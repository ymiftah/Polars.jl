@testset "shift_and_fill: like shift, but vacated positions get a value instead of missing (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; x = [1, 2, 3]))

    r = select(df, alias(shift_and_fill(col("x"), 1, 99), "sh"))
    @test collect(r[:sh]) == [99, 1, 2]
end

@testset "cum_sum, reversed" begin
    df = DataFrame((; x = [1, 2, 4, 10, 20]))

    r_rev = select(df, alias(cum_sum(col("x"); reverse = true), "cs_rev"))
    @test r_rev[:cs_rev] == [37, 36, 34, 30, 20]
end

@testset "cum_count with nulls: nulls don't increment the running count (py-polars test_cum_count_single_arg)" begin
    df = DataFrame((; a = Union{Missing, Int}[5, 5, missing]))
    r = select(df, alias(cum_count(col("a")), "c"), alias(cum_count(col("a"); reverse = true), "cr"))
    @test collect(r[:c]) == [1, 2, 2]
    @test collect(r[:cr]) == [2, 1, 0]
end

@testset "diff" begin
    df = DataFrame((; x = [1, 2, 4, 10, 20]))

    # :drop shortens the result instead of padding with null
    r_drop = select(df, alias(diff(col("x"), lit(1); null_behavior = :drop), "d"))
    @test r_drop[:d] == [1, 2, 6, 10]

    @test_throws ErrorException diff(col("x"), lit(1); null_behavior = :bogus)
end

@testset "rank" begin
    df = DataFrame((; x = [3, 1, 4, 1, 5]))

    r = select(
        df, alias(rank(col("x")), "default"), alias(rank(col("x"); method = :dense), "dense"), alias(rank(col("x"); method = :ordinal), "ordinal"),
        alias(rank(col("x"); method = :min), "min"), alias(rank(col("x"); method = :max), "max"),
        alias(rank(col("x"); method = :average), "average"),
        alias(rank(col("x"); method = :dense, descending = true), "descending")
    )
    @test r[:default] == [3.0, 1.5, 4.0, 1.5, 5.0]
    @test r[:dense] == [2, 1, 3, 1, 4]
    @test r[:ordinal] == [3, 1, 4, 2, 5]
    @test r[:min] == [3, 1, 4, 1, 5]
    @test r[:max] == [3, 2, 4, 2, 5]
    @test r[:average] == [3.0, 1.5, 4.0, 1.5, 5.0]
    @test r[:descending] == [3, 4, 2, 4, 1]

    @test_throws ErrorException rank(col("x"); method = :bogus)
end

@testset "rle / rle_id (API gap batch four, Phase 1; fixture mirrors py-polars' test_rle.py)" begin
    # Upstream's exact fixture (`test_rle`/`test_rle_id` in py-polars' test_rle.py): the value `1`
    # appears on *both sides* of a `null`, proving a null breaks a run rather than merging the two
    # separate runs of `1` into one.
    df = DataFrame((; a = [1, 1, 2, 1, missing, 1, 3, 3]))

    r = select(df, alias(rle(col("a")), "r"))
    struct_vals = collect(r[:r])
    @test [s.len for s in struct_vals] == UInt32[2, 1, 1, 1, 1, 2]
    @test isequal([s.value for s in struct_vals], [1, 2, 1, missing, 1, 3])
    r_id = select(df, alias(rle_id(col("a")), "id"))
    @test r_id[:id] == UInt32[0, 0, 1, 2, 3, 4, 5, 5]

    # test_empty_rle_21787: empty Int64 column -> rle produces an empty result
    df_empty = DataFrame((; a = Int[]))
    r_empty = select(df_empty, alias(rle(col("a")), "r"))
    @test isempty(collect(r_empty[:r]))
end

@testset "rle gives the same runs in both engines, and in groups" begin
    # The streaming engine of polars 0.55 mixed up the two fields, and panicked on some chunks.
    words = ["aa", "aa", "b", "b", "c", "c", "c", "aa", "aa"]
    want = [(; len = l, value = v) for (l, v) in ((2, "aa"), (2, "b"), (3, "c"), (2, "aa"))]
    df = DataFrame((; s = words, g = [1, 1, 1, 1, 1, 2, 2, 2, 2]))
    parts = concat([slice(df, 0, 1), slice(df, 1, 5), slice(df, 6, 3)])
    for engine in (:in_memory, :streaming), frame in (df, parts)
        lf = select(lazy(frame), alias(rle(col("s")), "r"))
        run(q) = collect(collect(q; engine)[:r])
        @test run(lf) == want
        @test Set(run(unique(lf))) == Set(want)
        @test isequal(run(select(lf, shift(col("r"), 1))), [missing; want[1:3]])
        @test run(select(lf, Base.first(col("r")))) == want[1:1]
        grouped = collect(agg(group_by(lazy(frame), "g"; maintain_order = true), alias(rle(col("s")), "r")); engine)
        @test collect(grouped[:r]) == [[want[1], want[2], (; len = 1, value = "c")], [(; len = 2, value = "c"), want[4]]]
    end
    big = DataFrame((; v = (1:200_001) .÷ 7))
    parts = lazy(concat([slice(big, 0, 3), slice(big, 3, 200_001)]))
    for engine in (:in_memory, :streaming)
        @test size(collect(select(parts, rle(col("v"))); engine), 1) == length(unique(big[:v]))
    end
    path = joinpath(mktempdir(), "f")
    sink_parquet(select(lazy(df), alias(rle(col("s")), "r")), path)
    @test collect(read_parquet(path)[:r]) == want
end

@testset "diff: scalar `n`" begin
    # py-polars: operations/test_diff.py::test_diff_scalarity
    df = DataFrame((; a = [1, 2, 3, 2, 2, 3, 0], n = [1, 3, 2, 4, 5, 1, 1]))
    @test_throws PolarsError select(df, diff(col("a"), col("n")))
    for n in (cast(mean(col("n")), Int32), 2)
        @test isequal(collect(select(df, diff(col("a"), n))[:a]), [missing, missing, 2, 0, -1, 1, -2])
    end
end

@testset "pct_change: lag as a number or an expression" begin
    # py-polars: operations/test_pct_change.py::test_pct_change
    df = DataFrame((; a = [1, 2, 4, 8, 16, 32, 64]))
    for n in (2, lit(Series("n", [2])))
        r = select(df, pct_change(col("a"), n))
        @test isequal(collect(r[:a]), [missing, missing, 3.0, 3.0, 3.0, 3.0, 3.0])
    end
end

@testset "reverse: columns, empty nested schema" begin
    # py-polars: operations/test_reverse.py::test_reverse_list_22829
    empty = DataFrame((; a = Int64[], b = Vector{Vector{UInt8}}[]))
    @test Tables.schema(reverse(empty)) == Tables.schema(empty)

    # py-polars: operations/test_reverse.py::test_reverse_series
    @test select(DataFrame((; v = [1, 2, 3, 4, 5])), reverse(col("v")))[:v] == [5, 4, 3, 2, 1]
end

@testset "shift / shift_and_fill: offsets and expression arguments" begin
    # py-polars: operations/test_shift.py::test_shift
    df = DataFrame((; a = [1, 2, 3]))
    for (n, expected) in [(1, [missing, 1, 2]), (-1, [2, 3, missing]), (-2, [3, missing, missing])]
        @test isequal(collect(select(df, shift(col("a"), n))[:a]), expected)
    end
    @test select(df, shift_and_fill(col("a"), -1, 10))[:a] == [2, 3, 10]

    # py-polars: operations/test_shift.py::test_shift_expr
    ab = DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, 4, 5]))
    @test isequal(collect(select(ab, shift(col("a"), min(col("b"))))[:a]), [missing, 1, 2, 3, 4])
    @test select(ab, shift_and_fill(col("a"), min(col("b")), max(col("b"))))[:a] == [5, 1, 2, 3, 4]
end

@testset "shift: null and non-scalar arguments" begin
    # py-polars: operations/test_shift.py::test_shift_n_null
    df = DataFrame((; a = Int32[1, 2, 3]))
    for e in (shift(col("a"), missing), shift_and_fill(col("a"), missing, Int32(1)))
        r = select(df, e)
        @test isequal(collect(r[:a]), [missing, missing, missing])
        @test only(Tables.schema(r).types) == Union{Missing, Int32}
    end
    # a plain integer as fill value leaves the column's type as it is
    @test only(Tables.schema(select(df, shift_and_fill(col("a"), missing, 1))).types) == Union{Missing, Int32}
    @test only(Tables.schema(select(df, shift_and_fill(col("a"), 1, 0))).types) == Int32

    # py-polars: operations/test_shift.py::test_shift_n_nonscalar
    ab = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    @test_throws PolarsError select(ab, shift_and_fill(col("a"), col("b"), 1))
end

@testset "rank: methods, dtypes, nulls" begin
    # py-polars: operations/test_rank.py::test_rank_df
    df = DataFrame((; a = [1, 1, 2, 2, 3]))
    for (method, expected, T) in [(:average, [1.5, 1.5, 3.5, 3.5, 5.0], Float64), (:max, [2, 2, 4, 4, 5], UInt32)]
        r = select(df, rank(col("a"); method))
        @test r[:a] == expected
        @test only(Tables.schema(r).types) == T
    end

    # py-polars: operations/test_rank.py::test_rank_string_null_11252
    r = select(DataFrame((; a = [missing, "", "z", missing, "a"])), rank(col("a"); method = :average))
    @test isequal(collect(r[:a]), [missing, 1.0, 3.0, missing, 2.0])
end

@testset "interpolate: output dtype per method" begin
    # py-polars: operations/test_interpolate.py::test_interpolate_linear, ::test_interpolate_nearest
    base = DataFrame((; a = [1, missing, 2, missing, 3]))
    for T in (Int32, Float32)
        df = select(base, cast(col("a"), T))
        F = T == Float32 ? Float32 : Float64
        for (method, expected, E) in [(:linear, [1, 1.5, 2, 2.5, 3], F), (:nearest, [1, 2, 2, 3, 3], T)]
            lf = select(lazy(df), interpolate(col("a"); method))
            @test nonmissingtype(only(collect_schema(lf).types)) == E
            r = collect(lf)
            @test collect(r[:a]) == expected
            @test nonmissingtype(only(Tables.schema(r).types)) == E
        end
    end
end

# py-polars docs: Expr.cum_prod, Expr.cum_min, Expr.cum_max
@testset "cum_prod / cum_min / cum_max: forward and reverse" begin
    for (f, a, forward, backward) in (
            (cum_prod, [1, 2, 3, 4], [1, 2, 6, 24], [24, 24, 12, 4]),
            (cum_min, [3, 1, 2], [3, 1, 1], [1, 1, 2]),
            (cum_max, [1, 3, 2], [1, 3, 3], [3, 3, 2]),
        )
        df = DataFrame((; a))
        @test collect(select(df, f(col("a")))["a"]) == forward
        @test collect(select(df, f(col("a"); reverse = true))["a"]) == backward
    end
end
