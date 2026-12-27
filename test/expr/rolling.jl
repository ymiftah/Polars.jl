@testset "rolling_min / rolling_max / rolling_sum / rolling_mean (py-polars test_rolling_ints)" begin
    df = DataFrame((; a = [1, 2, 3, 2, 1]))

    r = select(df, alias(rolling_min(col("a"), 2), "r"))
    @test isequal(r[:r], [missing, 1, 2, 2, 1])

    r = select(df, alias(rolling_max(col("a"), 2), "r"))
    @test isequal(r[:r], [missing, 2, 3, 3, 2])

    r = select(df, alias(rolling_sum(col("a"), 2), "r"))
    @test isequal(r[:r], [missing, 3, 5, 5, 3])

    r = select(df, alias(rolling_mean(col("a"), 2), "r"))
    @test approx_or_missing(r[:r], [missing, 1.5, 2.5, 2.5, 1.5])
end

@testset "rolling_std / rolling_var, incl. ddof (py-polars test_rolling_ints)" begin
    df = DataFrame((; a = [1, 2, 3, 2, 1]))

    r = select(df, alias(rolling_std(col("a"), 2), "r"))
    @test r[:r][2] ≈ 0.7071067811865476

    r = select(df, alias(rolling_var(col("a"), 2), "r"))
    @test r[:r][2] ≈ 0.5

    r = select(df, alias(rolling_std(col("a"), 2; ddof = 0), "r"))
    @test r[:r][2] ≈ 0.5

    r = select(df, alias(rolling_var(col("a"), 2; ddof = 0), "r"))
    @test r[:r][2] ≈ 0.25
end

@testset "rolling_std null handling (py-polars test_rolling_std_nulls_min_samples_1_20076)" begin
    df = DataFrame((; a = Union{Int, Missing}[1, 2, missing, 4]))

    r = select(df, alias(rolling_std(col("a"), 3; min_samples = 1), "r"))
    @test approx_or_missing(r[:r], [missing, 0.7071067811865476, 0.7071067811865476, 1.4142135623730951])
end

@testset "rolling_var / rolling_std stability on constant input (py-polars test_rolling_var_stability_12905)" begin
    df = DataFrame((; a = fill(36743.6, 10)))

    r = select(df, alias(rolling_var(col("a"), 12; min_samples = 2), "r"))
    @test sum(skipmissing(r[:r])) == 0.0

    r = select(df, alias(rolling_std(col("a"), 12; min_samples = 2), "r"))
    @test sum(skipmissing(r[:r])) == 0.0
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

    r = select(df, alias(rolling_median(col("a"), 4), "r"))
    @test isequal(collect(r[:r]), [missing, missing, missing, 2.0, 2.0])

    r = select(df, alias(rolling_quantile(col("a"), 3, 0.0; method = :nearest), "r"))
    @test isequal(collect(r[:r]), [missing, missing, 1.0, 2.0, 1.0])

    r = select(df, alias(rolling_quantile(col("a"), 3, 0.0; method = :lower), "r"))
    @test isequal(collect(r[:r]), [missing, missing, 1.0, 2.0, 1.0])

    r = select(df, alias(rolling_quantile(col("a"), 3, 0.0; method = :higher), "r"))
    @test isequal(collect(r[:r]), [missing, missing, 1.0, 2.0, 1.0])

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
rolled(df, e) = collect(select(df, alias(e, "r"))["r"])

@testset "rolling aggregations: integer dtypes" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_ints
    for T in (Int8, UInt8, Int16, UInt16, Int32, UInt32, Int64, UInt64)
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
            q = rolled(df, rolling_quantile(col("a"), 3, 0; method))
            @test isequal(q, [missing, missing, 1.0, 2.0, 1.0])
        end
    end
end

@testset "rolling aggregations: floats with NaN and infinity" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_floats, ::test_rolling_infinity
    for T in (Float32, Float64)
        df = select(DataFrame((; val = [1.0, 2.0, 3.0, NaN, 5.0, 6.0, 7.0])), cast(col("val"), T))
        @test isequal(rolled(df, rolling_min(col("val"), 3)), [missing, missing, 1, NaN, NaN, NaN, 5])
        @test isequal(rolled(df, rolling_max(col("val"), 3)), [missing, missing, 3, NaN, NaN, NaN, 7])
        for e in (rolling_median(col("val"), 3), rolling_quantile(col("val"), 3, 0.5))
            r = rolled(df, e)
            @test isequal(r, [missing, missing, 2, 3, 5, 6, 6])
            @test nonmissingtype(eltype(r)) == T
        end
    end
    df = DataFrame((; a = [11.0, 2.0, 9.0, NaN, 8.0]))
    @test isequal(rolled(df, rolling_sum(col("a"), 3)), [missing, missing, 22.0, NaN, NaN])
    df = DataFrame((; a = [-Inf, 5.0, 5.0]))
    @test isequal(rolled(df, rolling_mean(col("a"), 2)), [missing, -Inf, 5.0])
end

@testset "rolling_min / rolling_max: every orderable dtype, sorted and shuffled" begin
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
        [x -> cast(x, T) for T in (UInt8, Int64, Float32, Float64, Dates.Time, Date)];
        [x -> cast_duration(x; time_unit) for time_unit in (:ms, :us, :ns)];
        [x -> cast_datetime(x; time_unit) for time_unit in (:ms, :us, :ns)];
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

@testset "rolling_var: numerical stability and nulls" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_var_numerical_stability_5197
    r = rolled(DataFrame((; a = [fill(1.2, 4); fill(3.3, 7)])), rolling_var(col("a"), 5))
    @test all(ismissing, r[1:4])
    @test r[5:end] ≈ [0.882, 1.323, 1.323, 0.882, 0.0, 0.0, 0.0]

    # py-polars: operations/test_rolling.py::test_rolling_var_zero_weight
    r = rolled(DataFrame((; a = [1.0, missing, 1.0, 2.0])), rolling_var(col("a"), 2))
    @test isequal(r, [missing, missing, missing, 0.5])
end

@testset "rolling_sum / rolling_mean: no drift after large values" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_sum_stability_11146
    value = [
        0.0, 290.57, 107.0, 172.0, 124.25, 304.0, 379.5, 347.35, 1516.41, 386.12, 226.5, 294.62,
        125.5, 0, 0, 0, 0, 0, 0, 0, 0,
    ]
    @test rolled(DataFrame((; value)), rolling_mean(col("value"), 8; min_samples = 1))[end] == 0.0

    # py-polars: operations/test_rolling.py::test_rolling_mean_f32_22936
    a = Float32[
        4.17571609e-5, 4.27760388e-5, 5.72538265e-5, 5.85808011e-5, 5.80585256e-5, 5.66820236e-5,
        5.63966605e-5, 5.97858889e-5, 5.84967784e-5, 9.24392344e4, 5.20393951e-5, 5.19272326e-5,
        4.18911623e-5, 4.23079109e-5, 4.28866042e-5, 4.07778753e-5, 4.04103557e-5, 4.25533253e-5,
        5.24330462e-5, 6.08061091e-5, 5.93549412e-5, 5.767127e-5, 6.5756416e-5, 6.6209097e-5,
        6.46697372e-5, 6.40037397e-5, 6.1819148e-5, 6.33935779e-5, 6.1331637e-5, 5.9184058e-5,
        5.8523874e-5, 5.38484855e-5, 5.27409211e-5, 5.15455504e-5, 5.23890667e-5, 5.40723668e-5,
        5.63136491e-5, 5.61193119e-5, 5.61807392e-5, 5.93001459e-5, 6.08127375e-5, 6.04183369e-5,
        6.24700697e-5, 6.20444407e-5, 5.98985389e-5, 6.08591145e-5, 5.87234099e-5, 5.9224174e-5,
        5.97595426e-5, 5.95900237e-5, 5.63832436e-5,
    ]
    r = rolled(DataFrame((; a)), rolling_mean(col("a"), 5; min_samples = 1, center = true))
    @test nonmissingtype(eltype(r)) == Float32
    @test r[(end - 9):end] ≈ Float32[
        6.1009144701529294e-5, 6.1128826928325e-5, 6.113809649832547e-5, 6.079911327105947e-5,
        6.014993414282799e-5, 5.9692956710932776e-5, 5.9631252952385694e-5, 5.873607733519748e-5,
        5.873924237675965e-5, 5.857759970240295e-5,
    ]
end

@testset "rolling_sum: non-finite values leave the window again" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_sum_non_finite_23115
    for pool in ([0.0, NaN, Inf, -Inf, 42.0, -3.0], [0.0, NaN, Inf, -Inf, 42.0, -3.0, missing])
        # a fixed pseudo-random sequence over `pool`
        data = [pool[mod(div(i * 7919, 13) + i * i, length(pool)) + 1] for i in 1:1000]
        naive = map(1:1000) do i
            window = data[max(1, i - 3):i]
            count(!ismissing, window) >= 2 ? sum(skipmissing(window)) : missing
        end
        r = rolled(DataFrame((; a = data)), rolling_sum(col("a"), 4; min_samples = 2))
        @test isequal(r, naive)
    end
end

@testset "rolling_median: against a naive median" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_median
    for n in 10:24, k in (3, 5, 7)
        a = [mod(i * i * 7 + 3i, 20) for i in 1:n]
        naive = [i < k ? missing : median(a[(i - k + 1):i]) for i in 1:n]
        @test isequal(rolled(DataFrame((; a)), rolling_median(col("a"), k)), naive)
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_median_23480
    df = DataFrame((; a = [fill(missing, 17); 3262645.8; 856191.4; 1635379.0; 34707156.0]))
    expected = [fill(missing, 19); 1635379.0; (3262645.8 + 1635379.0) / 2]
    for window in (15, 17)
        @test isequal(rolled(df, rolling_median(col("a"), window; min_samples = 3)), expected)
    end
end

@testset "rolling_quantile: nearest interpolation" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_quantile_nearest_23392
    sorted = DataFrame((; a = collect(0:10)))
    shuffled = DataFrame((; a = [7, 2, 10, 0, 5, 9, 1, 8, 3, 6, 4]))
    qs = 0.0:0.02:0.98
    exprs = [alias(rolling_quantile(col("a"), 11, q; method = :nearest), "q$i") for (i, q) in enumerate(qs)]
    for df in (sorted, shuffled)
        r = select(df, exprs...)
        @test all(enumerate(qs)) do (i, q)
            isequal(collect(r["q$i"]), [fill(missing, 10); round(q * 10.0)])
        end
    end
    r = select(sorted, [alias(quantile(col("a"), q; method = :nearest), "q$i") for (i, q) in enumerate(qs)]...)
    @test [only(r["q$i"]) for i in eachindex(qs)] == round.(qs .* 10)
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
    @test rolled(df, rolling_sum(col("a"), 0)) == [0.0, 0.0, 0.0]
    for f in (rolling_mean, rolling_min, rolling_max, rolling_std, rolling_var, rolling_median)
        r = rolled(df, f(col("a"), 0))
        @test isequal(r, fill(missing, 3))
        @test nonmissingtype(eltype(r)) == Float64
    end

    # py-polars: operations/rolling/test_rolling.py::test_window_size_validation
    @test_throws InexactError rolling_min(col("a"), -3)
end

@testset "rolling_max with nulls in the window" begin
    # py-polars: operations/test_rolling.py::test_rolling_max_23066
    df = DataFrame((; data = [3.0, missing, 14.0, 40.0, 5.0, 10.0, 0.0, 0.0, 30.0, missing]))
    r = rolled(df, rolling_max(col("data"), 4; min_samples = 4))
    @test isequal(r, [missing, missing, missing, missing, missing, 40.0, 40.0, 10.0, 30.0, missing])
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

@testset "rolling_sum of booleans inside a list" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_eval_boolean_list
    for (bools, window, expected) in [
            ([true, false, true], 2, [missing, 1, 1]),
            (
                [true, false, true, true, false, false, false, true, true], 4,
                [missing, missing, missing, 3, 2, 2, 1, 1, 2],
            ),
        ]
        r = select(DataFrame((; bools = [bools])), Lists.apply(col("bools"), rolling_sum(Polars.element(), window)))
        @test isequal(collect(only(r["bools"])), expected)
    end
end

# py-polars docs: Expr.rolling_median, Expr.rolling_quantile, Expr.rolling_std, Expr.rolling_sum
@testset "rolling median, quantile, std and sum: center" begin
    df = DataFrame((; a = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]))
    a = col("a")
    for (e, expected) in (
            (rolling_median(a, 3; center = true), [missing, 2.0, 3.0, 4.0, 5.0, missing]),
            (rolling_std(a, 3; center = true), [missing, 1.0, 1.0, 1.0, 1.0, missing]),
            (rolling_sum(a, 3; center = true), [missing, 6.0, 9.0, 12.0, 15.0, missing]),
            # an even window has one more row before the label than after it
            (rolling_quantile(a, 4, 0.2; center = true), [missing, missing, 2.0, 3.0, 4.0, missing]),
        )
        @test isequal(rolled(df, e), expected)
    end
end
