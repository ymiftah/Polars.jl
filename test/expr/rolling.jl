@testset "rolling_std / rolling_var, incl. ddof (py-polars test_rolling_ints)" begin
    df = DataFrame((; a = [1, 2, 3, 2, 1]))

    r = select(df, alias(rolling_var(col("a"), 2), "r"))
    @test r[:r][2] ≈ 0.5

    r = select(df, alias(rolling_std(col("a"), 2; ddof = 0), "r"))
    @test r[:r][2] ≈ 0.5
end

@testset "rolling_std null handling (py-polars test_rolling_std_nulls_min_samples_1_20076)" begin
    df = DataFrame((; a = Union{Int, Missing}[1, 2, missing, 4]))

    r = select(df, alias(rolling_std(col("a"), 3; min_samples = 1), "r"))
    @test approx_or_missing(r[:r], [missing, 0.7071067811865476, 0.7071067811865476, 1.4142135623730951])
end

@testset "min_samples defaults to window_size" begin
    df = DataFrame((; a = collect(1:10)))

    # default min_samples == window_size == 3, so the first 2 rows are null
    r = select(df, alias(rolling_sum(col("a"), 3), "r"))
    @test ismissing(r[:r][1]) && ismissing(r[:r][2]) && r[:r][3] == 6

    # min_samples = 1 relaxes that -- the first row already has a (partial) result
    r = select(df, alias(rolling_sum(col("a"), 3; min_samples = 1), "r"))
    @test r[:r][1] == 1 && r[:r][2] == 3 && r[:r][3] == 6
end

@testset "rolling_median / rolling_quantile (py-polars test_rolling_ints)" begin
    df = DataFrame((; a = Float64[1, 2, 3, 2, 1]))

    # rolling_median is exactly rolling_quantile(0.5, :linear) -- upstream documents this directly
    r_median = select(df, alias(rolling_median(col("a"), 3; min_samples = 1), "r"))
    r_quantile_linear = select(df, alias(rolling_quantile(col("a"), 3, 0.5; min_samples = 1, method = :linear), "r"))
    @test collect(r_median[:r]) == collect(r_quantile_linear[:r])

    @test_throws ErrorException rolling_quantile(col("a"), 3, 0.5; method = :bogus)

    # curried forms for |> pipelines
    r_curried_med = select(df, alias(col("a") |> rolling_median(3; min_samples = 1), "r"))
    @test collect(r_curried_med[:r]) == collect(r_median[:r])

    r_curried_quant = select(df, alias(col("a") |> rolling_quantile(3, 0.9; min_samples = 1), "r"))
    @test isequal(collect(r_curried_quant[:r]), [1.0, 2.0, 3.0, 3.0, 3.0])
end

@testset "center shifts the window (verified live, no upstream fixture in this file)" begin
    df = DataFrame((; a = collect(1.0:6.0)))

    # window_size=3, center=false (default): each result lands on the window's last row
    r = select(df, alias(rolling_min(col("a"), 3), "r"))
    @test isequal(r[:r], [missing, missing, 1.0, 2.0, 3.0, 4.0])

    # center=true: each result is instead labelled at the window's middle row
    r = select(df, alias(rolling_min(col("a"), 3; center = true), "r"))
    @test isequal(r[:r], [missing, 1.0, 2.0, 3.0, 4.0, missing])
end

@testset "rolling_quantile rejects a quantile outside 0 to 1" begin
    # upstream only checks it for some dtypes, and clamps it for others
    for q in (-0.1, 1.1, 50, NaN)
        @test_throws ArgumentError rolling_quantile(col("x"), 3, q)
    end
end

# values of `e` as a vector, for the single-column cases below

@testset "rolling aggregations: integer dtypes" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_ints
    for T in (Int8, UInt16, Int64)
        df = select(DataFrame((; a = [1, 2, 3, 2, 1])), cast(col("a"), T))
        sum_type = T in (Int8, UInt8, Int16, UInt16) ? Int64 : T
        r = select(
            df,
            alias(rolling_min(col("a"), 2), "min"),
            alias(rolling_max(col("a"), 2), "max"),
            alias(rolling_sum(col("a"), 2), "sum"),
            alias(rolling_mean(col("a"), 2), "mean"),
            alias(rolling_median(col("a"), 4), "median"),
            alias(rolling_std(col("a"), 2), "std"),
            alias(rolling_var(col("a"), 2; ddof = 0), "var0"),
        )
        @test isequal(collect(r["min"]), [missing, 1, 2, 2, 1])
        @test isequal(collect(r["max"]), [missing, 2, 3, 3, 2])
        @test isequal(collect(r["sum"]), [missing, 3, 5, 5, 3])
        @test nonmissingtype.(eltype.((r["min"], r["max"], r["sum"]))) == (T, T, sum_type)
        @test isequal(collect(r["mean"]), [missing, 1.5, 2.5, 2.5, 1.5])
        @test isequal(collect(r["median"]), [missing, missing, missing, 2.0, 2.0])
        @test r["std"][2] ≈ 0.7071067811865476
        @test r["var0"][2] ≈ 0.25
        for method in (:nearest, :lower, :higher)
            q = values_of(df, rolling_quantile(col("a"), 3, 0; method))
            @test isequal(q, [missing, missing, 1.0, 2.0, 1.0])
        end
    end
end

@testset "rolling_min / rolling_max: orderable dtypes, sorted and shuffled" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_extrema
    nn = missing
    base = DataFrame(
        (;
            col1 = collect(0:6), col2 = collect(6:-1:0),
            col1_nulls = [nn; nn; 2:6], col2_nulls = [nn; nn; 4:-1:0],
        )
    )
    columns = ["col1", "col2", "col1_nulls", "col2_nulls"]
    dtypes = Any[
        [x -> cast(x, T) for T in (UInt8, Float32, Dates.Time, Date)];
        x -> cast_duration(x; time_unit = :ms);
        x -> cast_datetime(x; time_unit = :ns, time_zone = "Asia/Kathmandu")
    ]
    # the columns as integers, so that every dtype can be read
    ints(df) = [collect(select(df, cast(col(n), Int64))[n]) for n in columns]
    for to_dtype in dtypes
        df = select(base, [to_dtype(col(n)) for n in columns]...)
        expect(data, f) = begin
            r = select(data, [f(col(n), 3) for n in columns]...)
            @test collect_schema(lazy(r)) == collect_schema(lazy(data))
            ints(r)
        end
        @test isequal(
            expect(df, rolling_min),
            [[nn, nn, 0, 1, 2, 3, 4], [nn, nn, 4, 3, 2, 1, 0], [nn, nn, nn, nn, 2, 3, 4], [nn, nn, nn, nn, 2, 1, 0]],
        )
        @test isequal(
            expect(df, rolling_max),
            [[nn, nn, 2, 3, 4, 5, 6], [nn, nn, 6, 5, 4, 3, 2], [nn, nn, nn, nn, 4, 5, 6], [nn, nn, nn, nn, 4, 3, 2]],
        )

        shuffled = select(df, [shuffle(col(n); seed = 0) for n in columns]...)
        @test isequal(
            expect(shuffled, rolling_min),
            [[nn, nn, 0, 0, 4, 1, 1], [nn, nn, 1, 1, 0, 0, 0], [nn, nn, nn, nn, 4, nn, nn], [nn, nn, nn, nn, 0, nn, nn]],
        )
        @test isequal(
            expect(shuffled, rolling_max),
            [[nn, nn, 5, 5, 6, 6, 6], [nn, nn, 6, 6, 2, 5, 5], [nn, nn, nn, nn, 6, nn, nn], [nn, nn, nn, nn, 2, nn, nn]],
        )
    end
end

@testset "rolling aggregations of temporal columns" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_quantile_temporals
    # py-polars: operations/rolling/test_rolling.py::test_rolling_mean_median_temporals
    df = with_columns(
        DataFrame(
            (;
                date = [Date(2025, 1, x) for x in 1:5],
                datetime = [DateTime(2025, 1, x) for x in 1:5],
                duration = [Hour(x) for x in 1:5],
                time = [Dates.Time(x) for x in 1:5],
                zoned = [DateTime(2025, 1, x) for x in 1:5],
            )
        ),
        cast_duration(col("duration"); time_unit = :ms),
        alias(Dt.replace_time_zone(cast_datetime(col("zoned"); time_unit = :ms), "Asia/Tokyo"), "zoned"),
    )
    midpoints = [DateTime(2025, 1, 2, 12), DateTime(2025, 1, 3, 12)]
    # Tokyo is UTC+9
    zoned = [Dates.value(x - Hour(9) - DateTime(1970)) for x in midpoints]
    for f in (
            x -> rolling_quantile(x, 4, 0.5; method = :linear),
            x -> rolling_mean(x, 4),
            x -> rolling_median(x, 4),
        )
        q = select(lazy(df), [f(col(n)) for n in ["date", "datetime", "duration", "time", "zoned"]]...)
        schema = collect_schema(q)
        @test nonmissingtype.(schema.types[1:4]) == (DateTime, DateTime, Millisecond, Dates.Time)
        r = collect(select(q, col("date"), col("datetime"), col("duration"), col("time"), cast(col("zoned"), Int64)))
        after_nulls(x) = [missing; missing; missing; x]
        @test isequal(collect(r["date"]), after_nulls(midpoints))
        @test isequal(collect(r["datetime"]), after_nulls(midpoints))
        @test isequal(collect(r["duration"]), after_nulls([Minute(150), Minute(210)]))
        @test isequal(collect(r["time"]), after_nulls([Dates.Time(2, 30), Dates.Time(3, 30)]))
        @test isequal(collect(r["zoned"]), after_nulls(zoned))
    end
end

@testset "rolling aggregations: window_size 0 and negative" begin
    # py-polars: operations/test_rolling.py::test_rolling_window_size_zero_23434
    df = DataFrame((; a = [1.0, 2.0, 3.0]))
    @test values_of(df, rolling_sum(col("a"), 0)) == [0.0, 0.0, 0.0]
    for f in (rolling_mean, rolling_min, rolling_max, rolling_std, rolling_var, rolling_median)
        r = values_of(df, f(col("a"), 0))
        @test isequal(r, fill(missing, 3))
        @test nonmissingtype(eltype(r)) == Float64
    end

    # py-polars: operations/rolling/test_rolling.py::test_window_size_validation
    @test_throws InexactError rolling_min(col("a"), -3)
end

@testset "rolling aggregations of unsupported dtypes" begin
    # py-polars: operations/test_rolling.py::test_rolling_unsupported_22065
    decimal = select(DataFrame((; a = ["1.0"])), cast_decimal(col("a"), 10, 2))
    for df in (
            DataFrame((; a = [Int[]])), decimal, DataFrame((; a = [missing])),
            DataFrame((; a = Missing[])), DataFrame((; a = [[missing]])),
        )
        @test_throws PolarsError select(df, rolling_sum(col("a"), 10))
        @test_throws PolarsError select(df, rolling_min(col("a"), 1))
    end
end

# py-polars docs: Expr.rolling_median, Expr.rolling_quantile, Expr.rolling_std, Expr.rolling_sum
@testset "rolling: center" begin
    df = DataFrame((; a = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]))
    a = col("a")
    for (e, expected) in (
            (rolling_median(a, 3; center = true), [missing, 2.0, 3.0, 4.0, 5.0, missing]),
            (rolling_std(a, 3; center = true), [missing, 1.0, 1.0, 1.0, 1.0, missing]),
            (rolling_sum(a, 3; center = true), [missing, 6.0, 9.0, 12.0, 15.0, missing]),
            (rolling_mean(a, 3; center = true), [missing, 2.0, 3.0, 4.0, 5.0, missing]),
            (rolling_max(a, 3; center = true), [missing, 3.0, 4.0, 5.0, 6.0, missing]),
            (rolling_var(a, 3; center = true), [missing, 1.0, 1.0, 1.0, 1.0, missing]),
            (rolling_var(a, 3), [missing, missing, 1.0, 1.0, 1.0, 1.0]),
            # an even window has one more row before the label than after it
            (rolling_quantile(a, 4, 0.2; center = true), [missing, missing, 2.0, 3.0, 4.0, missing]),
        )
        @test isequal(values_of(df, e), expected)
    end
end

# Expected values from py-polars 1.43.2 unless a comment says otherwise.
@testset "rolling_*_by: each function, `closed`, `min_samples`" begin
    df = DataFrame(
        (;
            d = [Date(2020, 1, 1), Date(2020, 1, 2), Date(2020, 1, 3), Date(2020, 1, 4), Date(2020, 1, 6)],
            x = [2, 1, 2, 4, 2],
        )
    )
    run(e) = values_of(df, e)
    x = col("x")

    # py-polars: operations/rolling/test_rolling.py::test_rolling_by_date, ::test_rolling_kernels_and_rolling
    @test run(rolling_sum_by(x, "d", "2d")) == [2, 3, 3, 6, 2]
    @test run(rolling_mean_by(x, "d", "2d")) == [2.0, 1.5, 1.5, 3.0, 2.0]
    @test run(rolling_min_by(x, "d", "2d")) == [2, 1, 1, 2, 2]
    @test run(rolling_max_by(x, "d", "2d")) == [2, 2, 2, 4, 2]
    @test run(rolling_median_by(x, "d", "3d")) == [2.0, 1.5, 2.0, 2.0, 3.0]
    @test isequal(run(rolling_var_by(x, "d", "2d")), [missing, 0.5, 0.5, 2.0, missing])
    @test isequal(run(rolling_std_by(x, "d", "2d")), [missing, sqrt(0.5), sqrt(0.5), sqrt(2.0), missing])
    @test run(rolling_var_by(x, "d", "2d"; ddof = 0)) == [0.0, 0.25, 0.25, 1.0, 0.0]
    @test run(rolling_std_by(x, "d", "2d"; ddof = 0)) == [0.0, 0.5, 0.5, 1.0, 0.0]

    # The sum of an empty window is 0, for which Python has `min_samples = 0`, and everything else null.
    @test run(rolling_sum_by(x, "d", "2d"; closed = :left)) == [0, 2, 3, 3, 4]
    @test run(rolling_sum_by(x, "d", "2d"; closed = :both)) == [2, 3, 5, 7, 6]
    @test run(rolling_sum_by(x, "d", "2d"; closed = :none)) == [0, 2, 1, 2, 0]
    @test isequal(run(rolling_sum_by(x, "d", "2d"; closed = :none, min_samples = 1)), [missing, 2, 1, 2, missing])
    @test isequal(run(rolling_min_by(x, "d", "2d"; closed = :none)), [missing, 2, 1, 2, missing])
    @test isequal(run(rolling_sum_by(x, "d", "2d"; min_samples = 2)), [missing, 3, 3, 6, missing])
    @test isequal(run(rolling_mean_by(x, "d", "2d"; min_samples = 2, closed = :both)), [missing, 1.5, 5 / 3, 7 / 3, 3.0])

    # The forms of `by` and `window_size`, and the curried form.
    @test run(rolling_sum_by(x, col("d"), Day(2))) == [2, 3, 3, 6, 2]
    @test run(x |> rolling_sum_by(:d, Day(1) + Hour(24); closed = :both)) == [2, 3, 5, 7, 6]
    @test run(x |> rolling_var_by("d", "2d"; ddof = 0)) == [0.0, 0.25, 0.25, 1.0, 0.0]
    @test collect(select(df, Selectors.by_name("x") |> rolling_max_by("d", "2d"))[:x]) == [2, 2, 2, 4, 2]

    @test_throws ErrorException rolling_sum_by(x, "d", "2d"; closed = :bogus)
    @test_throws ArgumentError rolling_sum_by(x, 3, "2d")
    @test_throws PolarsError run(rolling_sum_by(x, "d", "2 days"))
    @test_throws PolarsError run(rolling_sum_by(x, "d", "-2d"))
    # py-polars: ::test_rolling_by_invalid, ::test_rolling_by_non_temporal_window_size
    @test_throws PolarsError run(rolling_min_by(x, "d", "2i"))
    @test_throws PolarsError run(rolling_min_by(x, cast(x, Int16), "2i"))
    @test_throws PolarsError run(rolling_sum_by(cast(x, String), "d", "2d"))
end

@testset "rolling_*_by: an integer column, a `by` that isn't sorted or has nulls, groups" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_by_integer
    idf = DataFrame((; i = [1, 2, 3, 5, 8], v = [1, 2, 3, 4, 5]))
    @test collect(select(idf, rolling_sum_by(col("v"), "i", "2i"))[:v]) == [1, 3, 5, 4, 5]
    @test_throws PolarsError select(idf, rolling_sum_by(col("v"), "i", "2d"))

    df = DataFrame((; t = [Date(2020, 1, 3), Date(2020, 1, 1), Date(2020, 1, 2)], x = [4, 1, 2]))
    @test collect(select(df, rolling_sum_by(col("x"), "t", "2d"))[:x]) == [6, 1, 3]

    # py-polars 1.43.2 panics here. polars 0.55.2 gives a null for the row.
    with_null = DataFrame((; t = [Date(2020, 1, 1), missing, Date(2020, 1, 2)], x = [1, 2, 4]))
    @test isequal(collect(select(with_null, rolling_sum_by(col("x"), "t", "2d"))[:x]), [1, missing, 5])

    g = DataFrame(
        (;
            g = ["a", "b", "a", "b", "a"], x = [1, 2, 3, 4, 5],
            t = [Date(2020, 1, 1), Date(2020, 1, 1), Date(2020, 1, 2), Date(2020, 1, 3), Date(2020, 1, 3)],
        )
    )
    e = col("x") |> rolling_sum_by("t", "2d") |> alias("s")
    @test with_columns(g, over(e, "g"))[:s] == [1, 2, 4, 4, 8]
    @test agg(group_by(g, "g"; maintain_order = true), e)[:s] == [[1, 4, 8], [2, 4]]
    @test collect(select(lazy(g), e); engine = :streaming)[:s] == [3, 3, 6, 12, 12]
    @test isempty(select(head(g, 0), e)[:s])
end

@testset "rolling_quantile_by" begin
    df = DataFrame(
        (;
            dt = [
                DateTime(2020, 1, 1, 13, 45, 48), DateTime(2020, 1, 1, 16, 42, 13), DateTime(2020, 1, 1, 16, 45, 9),
                DateTime(2020, 1, 2, 18, 12, 48), DateTime(2020, 1, 3, 19, 45, 32), DateTime(2020, 1, 8, 23, 16, 43),
            ],
            a = [3, 7, 5, 9, 2, 1],
        )
    )
    run(e) = values_of(df, e)
    a = col("a")

    # py-polars: operations/rolling/test_rolling.py::test_rolling_kernels_and_rolling (quantile 0.2 there)
    @test run(rolling_quantile_by(a, "dt", "2d", 0.3)) == [3.0, 3.0, 5.0, 5.0, 2.0, 1.0]
    @test run(rolling_quantile_by(a, "dt", "2d", 0.3; method = :lower)) == [3.0, 3.0, 3.0, 3.0, 2.0, 1.0]
    @test run(rolling_quantile_by(a, "dt", "2d", 0.3; method = :higher)) == [3.0, 7.0, 5.0, 5.0, 9.0, 1.0]
    @test run(rolling_quantile_by(a, "dt", "2d", 0.3; method = :midpoint)) == [3.0, 5.0, 4.0, 4.0, 5.5, 1.0]
    @test run(rolling_quantile_by(a, "dt", "2d", 0.3; method = :linear)) ≈ [3.0, 4.2, 4.2, 4.8, 4.1, 1.0]
    @test run(rolling_quantile_by(a, "dt", "2d", 0.3; method = :equiprobable)) == [3.0, 3.0, 3.0, 5.0, 2.0, 1.0]
    @test isequal(
        run(a |> rolling_quantile_by("dt", Day(2), 0.3; min_samples = 3, closed = :left)),
        [missing, missing, missing, 5.0, missing, missing]
    )
    @test run(rolling_median_by(a, "dt", "2d")) == run(rolling_quantile_by(a, "dt", "2d", 0.5; method = :linear))
    @test_throws ArgumentError rolling_quantile_by(a, "dt", "2d", 1.5)
    @test_throws ErrorException rolling_quantile_by(a, "dt", "2d", 0.5; method = :bogus)
end

@testset "rolling of an expression" begin
    df = DataFrame(
        (;
            d = [Date(2020, 1, 1), Date(2020, 1, 2), Date(2020, 1, 3), Date(2020, 1, 4), Date(2020, 1, 6)],
            x = [2, 1, 2, 4, 2],
        )
    )
    run(e) = values_of(df, e)
    total = sum(col("x"))

    @test run(rolling(total, "d"; period = "2d")) == [2, 3, 3, 6, 2]
    @test run(total |> rolling(:d; period = Day(2), closed = :left)) == [0, 2, 3, 3, 4]
    @test run(rolling(total, col("d"); period = "2d", closed = :both)) == [2, 3, 5, 7, 6]
    @test run(rolling(total, "d"; period = "2d", closed = :none)) == [0, 2, 1, 2, 0]
    # The window starts at the row, and leaves it out.
    @test run(rolling(total, "d"; period = "2d", offset = "0d")) == [3, 6, 4, 2, 0]
    @test run(rolling(total, "d"; period = Day(2), offset = Day(-1), closed = :both)) == [3, 5, 7, 6, 2]
    # py-polars: operations/test_rolling.py::test_rolling_non_aggregation_24012
    @test run(rolling(col("x"), "d"; period = "2d")) == [[2], [2, 1], [1, 2], [2, 4], [2]]
    # The same as `rolling` of the frame.
    @test run(rolling(total, "d"; period = "3d")) == agg(rolling(df, "d"; period = "3d"), total)[:x]

    # py-polars: operations/test_rolling.py::test_rolling_in_group_by
    g = DataFrame((; b = [1, 1, 2], a = [1, 2, 3], i = [0, 1, 2]))
    e = col("a") |> sum |> rolling("i"; period = "2i")
    @test select(g, e)[:a] == [1, 3, 5]
    @test agg(group_by(g, "b"; maintain_order = true), e)[:a] == [[1, 3], [3]]
    @test with_columns(g, over(e, "b"))[:a] == [1, 3, 3]
    @test collect(select(lazy(g), e); engine = :streaming)[:a] == [1, 3, 5]

    @test_throws UndefKeywordError rolling(total, "d")
    @test_throws PolarsError run(rolling(total, "d"; period = "-2d"))
    @test_throws PolarsError select(sort(df, "x"), rolling(total, "d"; period = "2d"))
end

# Values with a null and a NaN, for the functions below.
_rolled() = DataFrame(
    (;
        i = [1, 2, 3, 5, 8, 9], a = [1.0, 4.0, 2.0, 2.0, missing, 7.0], b = [2, 1, missing, 4, 5, 3],
        n = [1.0, NaN, 2.0, 3.0, 1.0, 4.0], s = ["a", "b", "c", "d", "e", "f"],
    )
)

@testset "rolling_corr / rolling_cov" begin
    df = _rolled()
    of(expr; df = df) = collect(select(df, expr)[1])
    # A row needs `min_samples` pairs without a null.
    @test all(ismissing, of(rolling_corr("a", "b", 3)))
    @test approx_or_missing(of(rolling_corr("a", "b"; window_size = 3, min_samples = 2)), [missing, -1, -1, -1, missing, -1])
    @test approx_or_missing(of(rolling_corr("a", "b", 4; min_samples = 2)), [missing, -1, -1, -0.5, -1, -1])
    @test approx_or_missing(of(rolling_corr(col("a"), col("n"), 3; min_samples = 2)), [missing, NaN, NaN, NaN, NaN, 1])
    @test approx_or_missing(of(rolling_cov("i", "i", 3)), [missing, missing, 1, 7 / 3, 19 / 3, 13 / 3])
    @test approx_or_missing(
        of(rolling_cov("a", "b", 4; min_samples = 2, ddof = 0)), [missing, -0.75, -0.75, -7 / 9, -1.5, -1.25]
    )
    @test isempty(of(rolling_cov("a", "b", 3); df = head(df, 0)))

    @test_throws "window_size" rolling_corr("a", "b")
    @test_throws PolarsError of(rolling_cov("a", "b", 2; min_samples = 3))
end

@testset "rolling_rank" begin
    df = _rolled()
    of(expr) = collect(select(df, expr)[1])
    @test isequal(of(rolling_rank(col("a"), 3)), [missing, missing, 2, 1.5, missing, missing])
    for (method, ranks) in (
            :average => [1, 2, 2, 2.5, missing, 3], :min => [1, 2, 2, 2, missing, 3],
            :max => [1, 2, 2, 3, missing, 3], :dense => [1, 2, 2, 2, missing, 2],
        )
        @test isequal(of(rolling_rank(col("a"), 4, method; min_samples = 1)), ranks)
    end
    @test isequal(
        of(col("a") |> rolling_rank(; window_size = 3, method = :min, min_samples = 1, center = true)),
        [1, 3, 1, missing, missing, 1],
    )
    @test of(rolling_rank(col("n"), 3; min_samples = 1)) == [1, 2, 2, 2, 1, 3]
    random() = of(col("a") |> rolling_rank(4, :random; seed = 3, min_samples = 1))
    @test isequal(random(), random()) && random()[4] in (2, 3)

    @test_throws "ordinal" rolling_rank(col("a"), 3, :ordinal)
    @test_throws PolarsError of(rolling_rank(col("s"), 3))
    @test_throws PolarsError of(rolling_rank(col("a"), 2; min_samples = 4))
end

@testset "rolling_rank: a window larger than the column" begin # polars 0.55 takes memory for the whole window
    df = _rolled()
    of(expr) = select(df, expr)[1]
    for window in (10_000_001, 10^9, 4 * 10^9), center in (false, true), method in (:average, :min, :max, :dense)
        huge = of(rolling_rank(col("a"), window, method; min_samples = 1, center))
        same = of(rolling_rank(col("a"), 13, method; min_samples = 1, center)) # twice the column
        @test isequal(huge, same) && eltype(huge) == eltype(same)
        @test all(ismissing, of(rolling_rank(col("a"), window, method; center)))
        @test isequal(select(df, rolling_rank(col("a"), window, method; min_samples = 1, center) |> over("n")), select(df, rolling_rank(col("a"), 13, method; min_samples = 1, center) |> over("n")))
        @test isempty(select(head(df, 0), rolling_rank(col("a"), window, method; min_samples = 1, center))[1])
    end
    @test names(select(df, rolling_rank(col("a"), 10^9))) == ["a"]
    @test_throws PolarsError of(rolling_rank(col("s"), 10^9))
end

@testset "rolling_skew / rolling_kurtosis" begin
    df = _rolled()
    of(expr) = collect(select(df, expr)[1])
    @test approx_or_missing(
        of(col("i") |> rolling_skew(4; bias = false, center = true, min_samples = 3)),
        [missing, 0, 0.752837, 0.863919, -0.323231, -1.293343]; atol = 1.0e-6,
    )
    @test approx_or_missing(of(rolling_skew(col("n"); window_size = 4, min_samples = 2, bias = false)), [missing, missing, NaN, NaN, NaN, 0])
    @test approx_or_missing(of(rolling_kurtosis(col("i"), 4)), [missing, missing, missing, -1.154286, -1.238095, -1.604396]; atol = 1.0e-6)
    @test approx_or_missing(
        of(col("a") |> rolling_kurtosis(; window_size = 4, min_samples = 2, fisher = false)),
        [missing, 1, 1.5, 2.096953, 1.5, 1.5]; atol = 1.0e-6,
    )
    @test approx_or_missing(
        of(rolling_kurtosis(col("i"), 5; bias = false, min_samples = 4)),
        [missing, missing, missing, 0.342857, 0.12987, -2.500867]; atol = 1.0e-6,
    )
    # A window of all the values so far has the statistic of a column.
    @test of(rolling_skew(col("i"), 6))[end] ≈ only(of(skew(col("i"))))
    @test of(rolling_kurtosis(col("i"), 6))[end] ≈ only(of(Polars.kurtosis(col("i"))))
    @test_throws PolarsError of(rolling_skew(col("s"), 3))
end

@testset "rolling_sum_by of nulls only is 0" begin # as in Python, and as `sum`
    df = DataFrame((; t = [Date(2024), Date(2024, 1, 5)], x = [missing, 1.0]))
    @test values_of(df, col("x") |> rolling_sum_by("t", "2d")) == [0, 1]
    @test isequal(values_of(df, col("x") |> rolling_sum_by("t", "2d"; min_samples = 1)), [missing, 1])
end

# py-polars: operations/rolling/test_rolling.py::test_rolling_mean_weights and others
@testset "rolling_*: weights" begin
    df = DataFrame((; g = [0.5, 0.25, 1.0, 0.1, 0.9], i = [3, 1, missing, 2, 2], n = 1:5))
    f(expr) = values_of(df, expr)
    g = col("g")
    @test approx_or_missing(f(g |> rolling_sum(2; weights = [1, 3])), [missing, 1.25, 3.25, 1.3, 2.8])
    @test approx_or_missing(f(g |> rolling_mean(3; weights = [0.25, 0.5, 0.25])), [missing, missing, 0.5, 0.5875, 0.525])
    @test approx_or_missing(f(g |> rolling_mean(2; weights = [1, 3], min_samples = 1)), [0.5, 0.3125, 0.8125, 0.325, 0.7])
    @test approx_or_missing(f(g |> rolling_min(2; weights = [1, 3])), [missing, 0.5, 0.25, 0.3, 0.1])
    @test approx_or_missing(f(g |> rolling_max(2; weights = [1, 3], center = true)), [missing, 0.75, 3.0, 1.0, 2.7])
    @test approx_or_missing(f(g |> rolling_std(3; weights = [1, 3, 2])), [missing, missing, 0.3359274061791063, 0.4279310692155922, 0.4179978734661485])
    @test approx_or_missing(f(g |> rolling_var(3; weights = [0.2, 0.3, 0.5], ddof = 0)), [missing, missing, 0.113125, 0.1575, 0.1456])
    @test approx_or_missing(f(g |> rolling_median(3; weights = [1, 3, 2])), [missing, missing, 0.625, 0.5, 0.7])
    @test approx_or_missing(f(g |> rolling_quantile(3, 0.3; method = :linear, weights = [1, 3, 2])), [missing, missing, 0.475, 0.3, 0.46])
    @test approx_or_missing(f(col("n") |> rolling_sum(2; weights = [1, 3])), [missing, 7, 11, 15, 19])
    @test_throws PolarsError f(col("i") |> rolling_sum(2; weights = [1, 3])) # not with nulls
    @test_throws ArgumentError f(g |> rolling_mean(3; weights = [1, 3]))
end

@testset "rolling_rank_by" begin
    df = DataFrame((; at = DateTime(2024) .+ Hour.([0, 1, 2, 5, 6]), v = [3, 1, missing, 2, 2], q = [1, 2, 3, 5, 9]))
    f(expr) = values_of(df, expr)
    @test isequal(f(col("v") |> rolling_rank_by("at", "3h")), [1.0, 1.0, missing, 1.0, 1.5])
    @test isequal(f(col("v") |> rolling_rank_by("at", Hour(3), :min; closed = :both)), [1, 1, missing, 1, 1])
    @test isequal(f(col("v") |> rolling_rank_by("q", "3i"; method = :dense, min_samples = 2)), [missing, 1, missing, missing, missing])
    @test_throws Exception f(col("v") |> rolling_rank_by("at", "3h"; method = :nope))
end
