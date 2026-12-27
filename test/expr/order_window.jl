@testset "shift / pct_change" begin
    df = DataFrame((; x = [1, 2, 4, 10, 20]))

    r = select(df, alias(shift(col("x"), lit(1)), "sh"), alias(pct_change(col("x"), lit(1)), "pc"))
    @test isequal(r[:sh], [missing, 1, 2, 4, 10])
    @test isequal(r[:pc], [missing, 1.0, 1.0, 1.5, 1.0])
end

@testset "shift_and_fill: like shift, but vacated positions get a value instead of missing (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; x = [1, 2, 3]))

    r = select(df, alias(shift_and_fill(col("x"), 1, 99), "sh"))
    @test collect(r[:sh]) == [99, 1, 2]

    # negative n shifts the other direction
    r_neg = select(df, alias(shift_and_fill(col("x"), -1, 99), "sh"))
    @test collect(r_neg[:sh]) == [2, 3, 99]
end

@testset "cumulative aggregates" begin
    df = DataFrame((; x = [1, 2, 4, 10, 20]))

    r = select(
        df, alias(cum_sum(col("x")), "cs"), alias(cum_prod(col("x")), "cp"),
        alias(cum_min(col("x")), "cmn"), alias(cum_max(col("x")), "cmx"),
        alias(cum_count(col("x")), "cc")
    )
    @test r[:cs] == [1, 3, 7, 17, 37]
    @test r[:cp] == [1, 2, 8, 80, 1600]
    @test r[:cmn] == [1, 1, 1, 1, 1]
    @test r[:cmx] == [1, 2, 4, 10, 20]
    @test r[:cc] == [1, 2, 3, 4, 5]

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

    r = select(df, alias(diff(col("x"), lit(1)), "d"))
    @test isequal(r[:d], [missing, 1, 2, 6, 10])

    # :drop shortens the result instead of padding with null
    r_drop = select(df, alias(diff(col("x"), lit(1); null_behavior = :drop), "d"))
    @test r_drop[:d] == [1, 2, 6, 10]

    @test_throws ErrorException diff(col("x"), lit(1); null_behavior = :bogus)
end

@testset "rank" begin
    df = DataFrame((; x = [3, 1, 4, 1, 5]))

    r = select(
        df, alias(rank(col("x")), "dense"), alias(rank(col("x"); method = :ordinal), "ordinal"),
        alias(rank(col("x"); method = :min), "min"), alias(rank(col("x"); method = :max), "max"),
        alias(rank(col("x"); method = :average), "average"),
        alias(rank(col("x"); descending = true), "descending")
    )
    @test r[:dense] == [2, 1, 3, 1, 4]
    @test r[:ordinal] == [3, 1, 4, 2, 5]
    @test r[:min] == [3, 1, 4, 1, 5]
    @test r[:max] == [3, 2, 4, 2, 5]
    @test r[:average] == [3.0, 1.5, 4.0, 1.5, 5.0]
    @test r[:descending] == [3, 4, 2, 4, 1]

    @test_throws ErrorException rank(col("x"); method = :bogus)
end

@testset "rank on empty/all-null input: nulls stay null, aren't ranked (py-polars test_rank_nulls)" begin
    @test isempty(collect(select(DataFrame((; x = Int[])), alias(rank(col("x")), "r"))[:r]))

    r1 = select(DataFrame((; x = Union{Missing, Int}[missing])), alias(rank(col("x")), "r"))
    @test isequal(collect(r1[:r]), [missing])

    r2 = select(DataFrame((; x = Union{Missing, Int}[missing, missing])), alias(rank(col("x")), "r"))
    @test isequal(collect(r2[:r]), [missing, missing])
end

@testset "order/window ops compose with over()" begin
    df = DataFrame((; g = ["a", "a", "a", "b", "b"], x = [1, 2, 4, 10, 20]))

    r = collect(with_columns(lazy(df), alias(over(cum_sum(col("x")), "g"), "cs")))
    @test r[:cs] == [1, 3, 7, 10, 30]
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

    # test_empty_rle_21787: empty Int64 column -> both rle and rle_id produce empty results
    df_empty = DataFrame((; a = Int[]))
    r_empty = select(df_empty, alias(rle(col("a")), "r"))
    @test isempty(collect(r_empty[:r]))
    r_empty_id = select(df_empty, alias(rle_id(col("a")), "id"))
    @test isempty(collect(r_empty_id[:id]))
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
        @test propertynames(only(run(select(lazy(frame), alias(rle(col("s")), "r")) |> x -> head(x, 1)))) == (:len, :value)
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

@testset "diff: duration comparison, scalar `n`" begin
    # py-polars: operations/test_diff.py::test_diff_duration_dtype
    dates = select(DataFrame((; date = ["2022-01-01", "2022-01-02", "2022-01-03", "2022-01-03"])), Strings.to_date(col("date"); format = "%Y-%m-%d"))
    r = select(dates, diff(col("date")) < Day(1))
    @test isequal(collect(r[:date]), [missing, false, false, true])

    # py-polars: operations/test_diff.py::test_diff_scalarity
    df = DataFrame((; a = [1, 2, 3, 2, 2, 3, 0], n = [1, 3, 2, 4, 5, 1, 1]))
    @test_throws PolarsError select(df, diff(col("a"), col("n")))
    for n in (cast(mean(col("n")), Int32), 2)
        @test isequal(collect(select(df, diff(col("a"), n))[:a]), [missing, missing, 2, 0, -1, 1, -2])
    end
end

@testset "pct_change: lag, negative lag, nulls" begin
    # py-polars: operations/test_pct_change.py::test_pct_change
    df = DataFrame((; a = [1, 2, 4, 8, 16, 32, 64]))
    for n in (2, lit(Series("n", [2])))
        r = select(df, pct_change(col("a"), n))
        @test isequal(collect(r[:a]), [missing, missing, 3.0, 3.0, 3.0, 3.0, 3.0])
    end
    r = select(DataFrame((; a = collect(0:4))), pct_change(col("a"), -1))
    @test isequal(collect(r[:a]), [-1.0, -0.5, -0.3333333333333333, -0.25, missing])

    # py-polars: operations/test_pct_change.py::test_pct_change_nulls
    r = select(DataFrame((; a = [10, 11, 12, missing, 12, 24])), pct_change(col("a"), 1))
    @test approx_or_missing(collect(r[:a]), [missing, 0.1, 0.090909, missing, missing, 1.0]; rtol = 1.0e-5)
end

@testset "reverse: frames, columns, binary, empty nested schema" begin
    # py-polars: operations/test_reverse.py::test_reverse_list_22829
    empty = DataFrame((; a = Int64[], b = Vector{Vector{UInt8}}[]))
    @test Tables.schema(reverse(empty)) == Tables.schema(empty)

    # py-polars: operations/test_reverse.py::test_reverse_df
    r = collect(reverse(lazy(DataFrame((; a = [1, 2], b = [3, 4])))))
    @test names(r) == ["a", "b"]
    @test r[:a] == [2, 1]
    @test r[:b] == [4, 3]

    # py-polars: operations/test_reverse.py::test_reverse_series
    @test select(DataFrame((; v = [1, 2, 3, 4, 5])), reverse(col("v")))[:v] == [5, 4, 3, 2, 1]
    r = select(DataFrame((; v = ["a", "b", missing, "y", "x"])), reverse(col("v")))
    @test isequal(collect(r[:v]), ["x", "y", missing, "b", "a"])

    # py-polars: operations/test_reverse.py::test_reverse_binary
    chunked = concat([DataFrame((; v = ["a", "b"])), DataFrame((; v = ["c", "d"]))])
    for df in (DataFrame((; v = ["a", "b", "c", "d"])), chunked)
        r = select(df, reverse(cast(col("v"), Vector{UInt8})))
        @test collect(r[:v]) == [b"d", b"c", b"b", b"a"]
    end
end

@testset "shift / shift_and_fill: offsets, frames, expression arguments" begin
    # py-polars: operations/test_shift.py::test_shift
    df = DataFrame((; a = [1, 2, 3]))
    for (n, expected) in [(1, [missing, 1, 2]), (-1, [2, 3, missing]), (-2, [3, missing, missing])]
        @test isequal(collect(select(df, shift(col("a"), n))[:a]), expected)
    end
    @test select(df, shift_and_fill(col("a"), -1, 10))[:a] == [2, 3, 10]

    # py-polars: operations/test_shift.py::test_shift_frame
    ab = DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, 4, 5]))
    @test isequal(collect(select(ab, shift(col("a"), 1))[:a]), [missing, 1, 2, 3, 4])
    fruits = lazy(fruits_cars_df())
    r = collect(select(fruits, shift(col("*"), 2)))
    @test names(r) == ["fruits", "cars", "A", "B"]
    @test isequal(collect(r[:A]), [missing, missing, 1, 2, 3])
    @test isequal(collect(r[:B]), [missing, missing, 5, 4, 3])
    @test isequal(collect(r[:fruits]), [missing, missing, "banana", "banana", "apple"])
    @test isequal(collect(r[:cars]), [missing, missing, "beetle", "audi", "beetle"])
    r = collect(select(fruits, shift(col("*"), -2)))
    @test all(name -> all(ismissing, collect(r[name])[4:5]), names(r))

    # py-polars: operations/test_shift.py::test_shift_fill_value
    r = with_columns(ab, shift_and_fill(col("a"), -2, mean(col("b"))))
    @test r[:a] == [3.0, 4.0, 5.0, 3.0, 3.0]
    r = select(ab, shift_and_fill(col("*"), 2, std(col("b"))))
    @test r[:a] ≈ [sqrt(2.5), sqrt(2.5), 1.0, 2.0, 3.0]
    @test r[:b] ≈ r[:a]

    # py-polars: operations/test_shift.py::test_shift_expr
    @test isequal(collect(select(ab, shift(col("a"), min(col("b"))))[:a]), [missing, 1, 2, 3, 4])
    @test select(ab, shift_and_fill(col("a"), min(col("b")), max(col("b"))))[:a] == [5, 1, 2, 3, 4]
    r = select(ab, shift(col("*"), lit(3)))
    @test isequal(collect(r[:a]), [missing, missing, missing, 1, 2])
    @test isequal(collect(r[:b]), [missing, missing, missing, 1, 2])
    r = select(ab, shift_and_fill(col("*"), lit(2), max(col("b"))))
    @test r[:a] == r[:b] == [5, 5, 1, 2, 3]

    # py-polars: operations/test_shift.py::test_shift_categorical
    cats = select(DataFrame((; a = ["a", "b"])), alias(cast_categorical(col("a")), "a"))
    r = with_columns(cats, shift_and_fill(col("a"), 1, "c"))
    @test r[:a] == ["c", "a"]
    @test names(select(r, Selectors.categorical())) == ["a"]

    # py-polars: operations/test_shift.py::test_shift_frame_with_fill
    frame = DataFrame((; foo = [1, 2, 3], bar = [6, 7, 8], ham = ["a", "b", "c"]))
    r = select(frame, shift_and_fill(col("*"), 1, 0))
    @test r[:foo] == [0, 1, 2]
    @test r[:bar] == [0, 6, 7]
    @test r[:ham] == ["0", "a", "b"]

    # py-polars: operations/test_shift.py::test_shift_fill_value_group_logicals
    dates = DataFrame(
        (;
            d = [Date(2001, 1, 2), Date(2001, 1, 3), Date(2001, 1, 4), Date(2001, 1, 3), Date(2001, 1, 4)],
            s = ["A", "A", "A", "B", "B"],
        )
    )
    r = select(dates, over(shift_and_fill(col("d"), -1, max(col("d"))), "s"))
    @test only(Tables.schema(r).types) == Date
    @test r[:d] == Date(2001, 1, 1) .+ Day.([2, 3, 3, 3, 3])
end

@testset "shift: null and non-scalar arguments, nested and streaming" begin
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
    @test_throws PolarsError select(ab, shift_and_fill(col("*"), col("b"), 1))
    @test_throws PolarsError select(ab, shift_and_fill(col("a"), col("b"), 1))

    # py-polars: operations/test_shift.py::test_shift_fill_value_nonscalar
    @test_throws PolarsError select(ab, shift_and_fill(col("*"), 1, col("b")))
    @test_throws PolarsError select(ab, shift_and_fill(col("a"), 1, col("b")))

    # py-polars: operations/test_shift.py::test_shift_array_list_eval_24672
    nested = DataFrame((; a = [[[1], [2], [3]]]))
    arrays = select(nested, Lists.apply(col("a"), Lists.to_array(element(), 1)))
    r = select(arrays, Lists.apply(col("a"), shift(element(), 1)))
    @test isequal(collect(explode(explode(r, "a"), "a")[:a]), [missing, 1, 2])

    # py-polars: operations/test_shift.py::test_streaming_shift_25226
    q = lazy(DataFrame((; a = [1, 2, 3, 4])))
    for (n, expected) in [(1, [missing, 1, 2, 3]), (-1, [2, 3, 4, missing])], engine in (:in_memory, :streaming)
        r = collect(with_columns(q, alias(shift(col("a"), n), "b"), alias(min(col("a")), "c")); engine)
        @test r[:a] == [1, 2, 3, 4]
        @test isequal(collect(r[:b]), expected)
        @test r[:c] == [1, 1, 1, 1]
    end

    # py-polars: operations/test_shift.py::test_streaming_shift_with_head_26098
    short = lazy(DataFrame((; a = [1, 2, 3])))
    @test collect(head(select(short, shift(col("a"), -1)), 1); engine = :streaming)[:a] == [2]
end

@testset "rank: methods, dtypes, nulls, within groups" begin
    # py-polars: operations/test_rank.py::test_rank_df
    df = DataFrame((; a = [1, 1, 2, 2, 3]))
    for (method, expected, T) in [(:average, [1.5, 1.5, 3.5, 3.5, 5.0], Float64), (:max, [2, 2, 4, 4, 5], UInt32)]
        r = select(df, rank(col("a"); method))
        @test r[:a] == expected
        @test only(Tables.schema(r).types) == T
    end

    # py-polars: operations/test_rank.py::test_rank_series
    s = DataFrame((; a = [1, 2, 3, 2, 2, 3, 0]))
    for (options, expected, T) in [
            ((method = :dense,), [2, 3, 4, 3, 3, 4, 1], UInt32),
            ((method = :dense, descending = true), [3, 2, 1, 2, 2, 1, 4], UInt32),
            ((method = :average,), [2.0, 4.0, 6.5, 4.0, 4.0, 6.5, 1.0], Float64),
            ((method = :max,), [2, 5, 7, 5, 5, 7, 1], UInt32),
        ]
        r = select(s, rank(col("a"); options...))
        @test r[:a] == expected
        @test only(Tables.schema(r).types) == T
    end

    # py-polars: operations/test_rank.py::test_rank_string_null_11252
    r = select(DataFrame((; a = [missing, "", "z", missing, "a"])), rank(col("a"); method = :average))
    @test isequal(collect(r[:a]), [missing, 1.0, 3.0, missing, 2.0])

    # py-polars: operations/test_rank.py::test_rank_so_4109
    ids = sort(
        DataFrame(
            (;
                id = repeat(1:4; inner = 4),
                rank = [missing, 3, 2, 4, 1, 4, 3, 2, 1, missing, 3, 4, 4, 1, missing, 3],
            )
        ), "id", "rank"
    )
    for maintain_order in (false, true)
        r = collect(
            agg(
                group_by(lazy(ids), "id"; maintain_order),
                alias(col("rank"), "original"),
                alias(rank(col("rank"); method = :dense), "dense"),
                alias(rank(col("rank"); method = :average), "average"),
            )
        )
        maintain_order || (r = sort(r, "id"))
        @test r[:id] == [1, 2, 3, 4]
        @test isequal(collect.(r[:original]), [[missing, 2, 3, 4], [1, 2, 3, 4], [missing, 1, 3, 4], [missing, 1, 3, 4]])
        ranks = [[missing, 1, 2, 3], [1, 2, 3, 4], [missing, 1, 2, 3], [missing, 1, 2, 3]]
        @test isequal(collect.(r[:dense]), ranks)
        @test isequal(collect.(r[:average]), ranks)
    end
end

using TimeZones

@testset "interpolate: numeric, temporal and decimal dtypes, both engines" begin
    # py-polars: operations/test_interpolate.py::test_interpolate_linear, ::test_interpolate_nearest
    # py-polars: operations/test_interpolate.py::test_streaming_interpolate_dtypes
    base = DataFrame((; a = [1, missing, 2, missing, 3]))
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float32, Float64)
        df = select(base, cast(col("a"), T))
        F = T == Float32 ? Float32 : Float64
        for (method, expected, E) in [(:linear, [1, 1.5, 2, 2.5, 3], F), (:nearest, [1, 2, 2, 3, 3], T)]
            lf = select(lazy(df), interpolate(col("a"); method))
            @test nonmissingtype(only(collect_schema(lf).types)) == E
            for engine in (:in_memory, :streaming)
                r = collect(lf; engine)
                @test collect(r[:a]) == expected
                @test nonmissingtype(only(Tables.schema(r).types)) == E
            end
        end
    end

    # py-polars: operations/test_interpolate.py::test_interpolate_temporal_linear
    # py-polars: operations/test_interpolate.py::test_interpolate_temporal_nearest
    days(T) = [T(1), missing, T(2)]
    kathmandu(args...) = ZonedDateTime(DateTime(args...), tz"Asia/Kathmandu")
    cases = [
        (
            [Date(2020, 1, 1), missing, Date(2020, 1, 2)], col("a"), Date,
            [Date(2020, 1, 1), Date(2020, 1, 1), Date(2020, 1, 2)], [Date(2020, 1, 1), Date(2020, 1, 2), Date(2020, 1, 2)],
        ),
        (
            [DateTime(2020, 1, 1), missing, DateTime(2020, 1, 2)], cast_datetime(col("a"); time_unit = :ms), DateTime,
            [DateTime(2020, 1, 1), DateTime(2020, 1, 1, 12), DateTime(2020, 1, 2)], [DateTime(2020, 1, 1), DateTime(2020, 1, 2), DateTime(2020, 1, 2)],
        ),
        (
            [DateTime(2020, 1, 1), missing, DateTime(2020, 1, 2)], Dt.replace_time_zone(col("a"), "Asia/Kathmandu"), ZonedDateTime,
            [kathmandu(2020, 1, 1), kathmandu(2020, 1, 1, 12), kathmandu(2020, 1, 2)], [kathmandu(2020, 1, 1), kathmandu(2020, 1, 2), kathmandu(2020, 1, 2)],
        ),
        (days(Time), col("a"), Time, [Time(1), Time(1, 30), Time(2)], [Time(1), Time(2), Time(2)]),
        (
            [Millisecond(Day(1)), missing, Millisecond(Day(2))], cast_duration(col("a"); time_unit = :ms), Millisecond,
            Millisecond.([Day(1), Hour(36), Day(2)]), Millisecond.([Day(1), Day(2), Day(2)]),
        ),
    ]
    for (input, typed, T, linear, nearest) in cases
        df = select(DataFrame((; a = input)), alias(typed, "a"))
        for (method, expected) in [(:linear, linear), (:nearest, nearest)]
            lf = select(lazy(df), interpolate(col("a"); method))
            @test nonmissingtype(only(collect_schema(lf).types)) == T
            @test collect(collect(lf)[:a]) == expected
        end
    end

    # py-polars: operations/test_interpolate.py::test_interpolate_decimal_22475
    for (input, method, expected) in [
            ([1.0, missing, 3.0], :linear, ["1.00", "2.00", "3.00"]),
            ([1.0, missing, missing, 2.0], :linear, ["1.00", "1.33", "1.66", "2.00"]),
            ([1.0, missing, 3.0], :nearest, ["1.00", "3.00", "3.00"]),
            ([1.0, missing, missing, 2.0], :nearest, ["1.00", "1.00", "2.00", "2.00"]),
        ]
        df = select(DataFrame((; data = input)), cast_decimal(col("data"), 38, 2))
        lf = with_columns(lazy(df), interpolate(col("data"); method))
        r = collect(lf)
        # a decimal can only be read back through a cast
        @test select(r, cast(col("data"), String))[:data] == expected
        @test collect_schema(lf).types == Tables.schema(r).types == (Any,)
        @test length(names(select(r, Selectors.decimal()))) == 1
    end

    # py-polars: operations/test_interpolate.py::test_interpolate_overflow_27184
    a = DataFrame((; a = Union{Missing, Int32}[-2147483410, missing, 229279268, -2147453395]))
    r = select(a, interpolate(col("a"); method = :nearest))
    @test r[:a] == Int32[-2147483410, 229279268, 229279268, -2147453395]
    @test only(Tables.schema(r).types) == Int32

    # py-polars: operations/test_interpolate.py::test_streaming_interpolate_vs_in_memory
    floats = lazy(DataFrame((; a = [missing, 1.0, missing, missing, 4.0, NaN, missing, 6.0, missing])))
    for (method, expected) in [
                (:linear, [missing, 1.0, 2.0, 3.0, 4.0, NaN, NaN, 6.0, missing]),
                (:nearest, [missing, 1.0, 1.0, 4.0, 4.0, NaN, 6.0, 6.0, missing]),
            ], engine in (:in_memory, :streaming)
        r = collect(select(floats, interpolate(col("a"); method)); engine)
        @test isequal(collect(r[:a]), expected)
    end
end

# py-polars docs: Expr.cum_prod, Expr.cum_min, Expr.cum_max
@testset "cum_prod / cum_min / cum_max: reverse, empty, null and string input" begin
    for (f, a, forward, backward) in (
            (cum_prod, [1, 2, 3, 4], [1, 2, 6, 24], [24, 24, 12, 4]),
            (cum_min, [3, 1, 2], [3, 1, 1], [1, 1, 2]),
            (cum_max, [1, 3, 2], [1, 3, 3], [3, 3, 2]),
        )
        df = DataFrame((; a))
        @test collect(select(df, f(col("a")))["a"]) == forward
        @test collect(select(df, f(col("a"); reverse = true))["a"]) == backward
        @test isempty(collect(select(filter(df, lit(false)), f(col("a"); reverse = true))["a"]))
        nulls = DataFrame((; a = Union{Int, Missing}[missing, missing]))
        @test all(ismissing, collect(select(nulls, f(col("a"); reverse = true))["a"]))
        @test_throws PolarsError select(DataFrame((; a = ["x"])), f(col("a"); reverse = true))
    end
    df = DataFrame((; a = [missing, 10, missing, 8, 9, missing, 16, missing]))
    @test isequal(collect(select(df, cum_max(col("a")))["a"]), [missing, 10, missing, 10, 10, missing, 16, missing])
    @test isequal(
        collect(select(df, cum_max(col("a"); reverse = true))["a"]), [missing, 16, missing, 16, 16, missing, 16, missing]
    )
end
