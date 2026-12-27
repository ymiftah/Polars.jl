@testset "std / var" begin
    df = DataFrame((; x = [1.0, 2.0, 3.0]))

    r = select(df, Polars.std(col("x")) |> alias("s"), Polars.var(col("x")) |> alias("v"))
    @test only(r[:s]) == 1.0
    @test only(r[:v]) == 1.0

    r0 = select(df, Polars.std(col("x"); ddof = 0) |> alias("s0"), Polars.var(col("x"); ddof = 0) |> alias("v0"))
    @test only(r0[:s0]) ≈ sqrt(2 / 3)
    @test only(r0[:v0]) ≈ 2 / 3

    # a single-element group has undefined variance at the default ddof=1
    df_single = DataFrame((; x = [5.0]))
    r_single = select(df_single, Polars.std(col("x")) |> alias("s"))
    @test ismissing(only(r_single[:s]))
end

@testset "quantile" begin
    df = DataFrame((; x = [1.0, 2.0, 3.0, 4.0]))

    @test only(select(df, Polars.quantile(col("x"), 0.4; method = :nearest))[:x]) == 2.0
    @test only(select(df, Polars.quantile(col("x"), 0.4; method = :lower))[:x]) == 2.0
    @test only(select(df, Polars.quantile(col("x"), 0.4; method = :higher))[:x]) == 3.0
    @test only(select(df, Polars.quantile(col("x"), 0.4; method = :midpoint))[:x]) == 2.5
    @test only(select(df, Polars.quantile(col("x"), 0.4; method = :linear))[:x]) ≈ 2.2
    @test only(select(df, Polars.quantile(col("x"), 0.4; method = :equiprobable))[:x]) == 2.0

    # default method is :nearest
    @test only(select(df, Polars.quantile(col("x"), 0.5))[:x]) ==
        only(select(df, Polars.quantile(col("x"), 0.5; method = :nearest))[:x])

    @test_throws ErrorException Polars.quantile(col("x"), 0.5; method = :bogus)
end

@testset "std / var / max / min / median / quantile against fruits_cars_df (py-polars test_std/test_var/test_max/test_min/test_median/test_quantile)" begin
    # upstream's own fixture is literally `fruits_cars_df()`'s `A` column ([1,2,3,4,5]) -- reused
    # rather than reinvented, pinning upstream's exact numeric answers as a regression floor.
    df = fruits_cars_df()

    @test only(select(df, alias(Polars.std(col("A")), "s"))[:s]) ≈ 1.5811388300841898
    @test only(select(df, alias(Polars.var(col("A")), "v"))[:v]) ≈ 2.5
    @test only(select(df, alias(Polars.max(col("A")), "m"))[:m]) == 5
    @test only(select(df, alias(Polars.min(col("A")), "m"))[:m]) == 1
    @test only(select(df, alias(median(col("A")), "m"))[:m]) == 3.0

    for (q, m, expected) in (
            (0.25, :nearest, 2), (0.24, :lower, 1), (0.26, :higher, 3),
            (0.24, :midpoint, 1.5), (0.24, :linear, 1.96),
        )
        @test only(select(df, alias(Polars.quantile(col("A"), q; method = m), "q"))[:q]) ≈ expected
    end
end

@testset "cov / cor" begin
    # upstream test_corr
    df = DataFrame((; a = [1, 2, 4], b = [-1, 23, 8]))
    r = select(df, Polars.cor(col("a"), col("b")) |> alias("c"))
    @test only(r[:c]) ≈ 0.18898223650461357

    # upstream test_correlation_cast_supertype -- mixed Int/Float must work
    df_mixed = DataFrame((; a = [1, 8, 3], b = [4.0, 5.0, 2.0]))
    r_mixed = select(df_mixed, Polars.cor(col("a"), col("b")) |> alias("c"))
    @test only(r_mixed[:c]) ≈ 0.5447047794019219

    # upstream test_corr_nan -- zero variance gives NaN, not an error or null
    df_const = DataFrame((; a = [1.0, 1.0], b = [1.0, 2.0]))
    r_const = select(df_const, Polars.cor(col("a"), col("b")) |> alias("c"))
    @test isnan(only(r_const[:c]))

    # upstream test_corr_cov_lit_produces_zero_nan_26633 -- constant literal against a column
    df_lit = DataFrame((; a = [1, 2, 3]))
    r_lit = select(df_lit, Polars.cov(lit(1), col("a")) |> alias("c"))
    @test only(r_lit[:c]) ≈ 0.0

    # ddof=0 (population) is smaller in magnitude than ddof=1 (sample) for the same data
    df_ddof = DataFrame((; a = [1.0, 2.0, 4.0], b = [-1.0, 23.0, 8.0]))
    r1 = select(df_ddof, Polars.cov(col("a"), col("b"); ddof = 1) |> alias("c"))
    r0 = select(df_ddof, Polars.cov(col("a"), col("b"); ddof = 0) |> alias("c"))
    @test abs(only(r0[:c])) < abs(only(r1[:c]))
end

@testset "spearman_rank_corr" begin
    # y = x^3 is monotonic but nonlinear: spearman is exactly 1.0, pearson is not
    df = DataFrame((; x = [1.0, 2.0, 3.0, 4.0], y = [1.0, 8.0, 27.0, 64.0]))
    r_spearman = select(df, spearman_rank_corr(col("x"), col("y")) |> alias("s"))
    r_pearson = select(df, Polars.cor(col("x"), col("y")) |> alias("p"))
    @test only(r_spearman[:s]) ≈ 1.0
    @test only(r_pearson[:p]) < 1.0

    # propagate_nans: true makes any NaN produce NaN; false (the default) ranks NaN above every
    # finite value instead, so a NaN at the largest position preserves the perfect rank correlation
    dn = DataFrame((; x = [1.0, 2.0, 3.0, NaN], y = [1.0, 8.0, 27.0, NaN]))
    @test isnan(only(select(dn, spearman_rank_corr(col("x"), col("y"); propagate_nans = true) |> alias("s"))[:s]))
    @test only(select(dn, spearman_rank_corr(col("x"), col("y")) |> alias("s"))[:s]) ≈ 1.0
end

@testset "skew (py-polars test_skew)" begin
    df = DataFrame((; a = [1, 2, 3, 2, 2, 3, 0]))

    @test only(select(df, alias(skew(col("a")), "s"))[:s]) ≈ -0.5953924651018018
    @test only(select(df, alias(skew(col("a"); bias = true), "s"))[:s]) ≈ -0.5953924651018018
    @test only(select(df, alias(skew(col("a"); bias = false), "s"))[:s]) ≈ -0.7717168360221258
end

@testset "kurtosis (py-polars test_kurtosis / test_kurtosis_same_vals)" begin
    df = DataFrame((; a = [1, 2, 3, 2, 2, 3, 0]))

    @test only(select(df, alias(Polars.kurtosis(col("a")), "k"))[:k]) ≈ -0.6406250000000004
    @test only(select(df, alias(Polars.kurtosis(col("a"); fisher = true, bias = true), "k"))[:k]) ≈ -0.6406250000000004

    # non-default fisher/bias combinations -- exercised, not just the default
    kf = only(select(df, alias(Polars.kurtosis(col("a"); fisher = false), "k"))[:k])
    kb = only(select(df, alias(Polars.kurtosis(col("a"); bias = false), "k"))[:k])
    @test kf ≈ only(select(df, alias(Polars.kurtosis(col("a")), "k"))[:k]) + 3.0
    @test kb != only(select(df, alias(Polars.kurtosis(col("a")), "k"))[:k])

    # constant input gives NaN, not an error
    df_const = DataFrame((; a = fill(1.0042855193121334, 11)))
    @test isnan(only(select(df_const, alias(Polars.kurtosis(col("a")), "k"))[:k]))
end

# py-polars: functions/test_cum_count.py::test_cum_count_single_arg, ::test_cum_count_multi_arg,
# ::test_cum_count_multi_arg_reverse
@testset "cum_count over one and several columns, forwards and reversed" begin
    single = DataFrame((; a = [5, 5, missing]))
    for (reverse, expected) in ((false, [1, 2, 2]), (true, [2, 1, 0]))
        r = select(single, cum_count(col("a"); reverse))
        @test names(r) == ["a"]
        @test collect(r[:a]) == expected
        @test nonmissingtype(eltype(r[:a])) == UInt32
    end

    df = DataFrame(
        (; a = [5, 5, 5], b = [missing, 5, 5], c = [5, missing, 5], d = [5, 5, missing], e = fill(missing, 3))
    )
    for (reverse, expected) in (
            (false, ([1, 2, 3], [0, 1, 2], [1, 1, 2], [1, 2, 2], [0, 0, 0])),
            (true, ([3, 2, 1], [2, 2, 1], [2, 1, 1], [2, 1, 0], [0, 0, 0])),
        )
        r = select(df, cum_count(col("a", "b", "c", "d", "e"); reverse))
        @test names(r) == ["a", "b", "c", "d", "e"]
        @test Tuple(collect(r[Symbol(n)]) for n in names(r)) == expected
        @test all(T -> nonmissingtype(T) == UInt32, Tables.schema(r).types)
    end
end

# py-polars: functions/test_cum_count.py::test_cum_count, ::test_series_cum_count
@testset "cum_count per group and of strings" begin
    df = DataFrame((; A = ["a", "a", "a", "b", "b", "a"]))
    r = collect(agg(group_by(lazy(df), "A"; maintain_order = true), alias(cum_count(col("A")), "foo")))
    @test collect.(collect(r[:foo])) == [[1, 2, 3, 4], [1, 2]]

    r = select(DataFrame((; s = ["x", "k", missing, "d"])), cum_count(col("s")))
    @test collect(r[:s]) == [1, 2, 2, 3]
    @test nonmissingtype(eltype(r[:s])) == UInt32
end

# py-polars: functions/test_cumulative_eval.py::test_cumulative_eval_sum, ::test_cumulative_eval_group_by
@testset "running sum (upstream's cumulative_eval(element().sum()), written as cum_sum)" begin
    r = with_columns(DataFrame((; a = [1, 2, 3])), alias(cum_sum(col("a")), "b"))
    @test collect(r[:b]) == [1, 3, 6]

    df = DataFrame((; a = [1, 2, 3, 2, 3, 4, 3], g = [1, 1, 1, 2, 2, 2, 3]))
    r = sort(collect(agg(group_by(lazy(df), "g"), alias(cum_sum(col("a")), "b"))), col("g"))
    @test collect(r[:g]) == [1, 2, 3]
    @test collect.(collect(r[:b])) == [[1, 3, 6], [2, 5, 9], [3]]
end

# py-polars: functions/test_functions.py::test_cov, ::test_corr
@testset "cov / cor / spearman_rank_corr values, of expressions and of Series" begin
    df = DataFrame((; a = [10, 37, -40], b = [70, -10, 35]))
    r = collect(
        select(
            lazy(df), alias(Polars.cov(col("a"), col("b")), "cov"), alias(Polars.cov(col("a"), col("b"); ddof = 2), "cov2"),
            alias(Polars.cor(col("a"), col("b")), "cor"), alias(spearman_rank_corr(col("a"), col("b")), "spearman"),
        )
    )
    @test only(r[:cov]) ≈ -645.8333333333
    @test only(r[:cov2]) ≈ -1291.6666666666
    @test only(r[:cor]) ≈ -0.412199756
    @test only(r[:spearman]) ≈ -0.5
    @test Polars.cov(df[:a], df[:b]) ≈ -645.8333333333
    @test Polars.cor(df[:a], df[:b]) ≈ -0.412199756
end

# py-polars: functions/test_functions.py::test_null_handling_correlation,
# ::test_spearman_propagate_nans_with_all_nulls_does_not_panic
@testset "cor / spearman_rank_corr with missing values and NaN" begin
    df = DataFrame((; a = [1, 2, 3, missing, 4], b = [1, 2, 3, 10, 4]))
    r = select(df, alias(Polars.cor(col("a"), col("b")), "p"), alias(spearman_rank_corr(col("a"), col("b")), "s"))
    @test only(r[:p]) ≈ 1.0
    @test only(r[:s]) ≈ 1.0

    df1 = DataFrame((; a = [missing, 1, 2], b = [missing, 2, 1]))
    @test only(select(df1, spearman_rank_corr(col("a"), col("b")))[:a]) ≈ -1.0
    df2 = DataFrame((; a = [NaN, 1, 2], b = [NaN, 2, 1]))
    @test isnan(only(select(df2, spearman_rank_corr(col("a"), col("b"); propagate_nans = true))[:a]))

    nulls = select(DataFrame((; z = [0])), alias(cast(lit(missing), Float64), "x"), alias(cast(lit(missing), Float64), "y"))
    @test isnan(only(select(nulls, spearman_rank_corr(col("x"), col("y"); propagate_nans = true))[:x]))
end

# py-polars: functions/test_functions.py::test_corr_spearman_float_dtype_26335
@testset "cor / spearman_rank_corr keep the float dtype" begin
    for T in (Float16, Float32, Float64), (f, expected) in ((Polars.cor, 0.5447047794019219), (spearman_rank_corr, 0.5))
        df = DataFrame((; a = T[1, 8, 3], b = T[4, 5, 2], c = ["foo", "foo", "foo"]))
        for r in (
                collect(select(lazy(df), f(col("a"), col("b")))),
                collect(agg(group_by(lazy(df), "c"), f(col("a"), col("b")))),
            )
            @test nonmissingtype(eltype(r[:a])) == T
            @test only(r[:a]) ≈ T(expected) rtol = 1.0e-3
        end
    end
end

# py-polars: functions/test_functions.py::test_var_std_lit_23156
@testset "frame std / var of a literal column" begin
    for n in (0, 1, 2, 3, 99), f in (Polars.var, Polars.std)
        df = select(DataFrame((; x = collect(0:(n - 1)))), col("x"), lit(0))
        out = f(df)
        @test isequal(collect(out[:literal]), [n <= 1 ? missing : 0.0])
        @test nonmissingtype(Tables.schema(out).types[2]) == Float64
    end
end

# py-polars: operations/test_statistics.py::test_median_quantile_duration, ::test_cov_corr_f32_type, ::test_cov
@testset "median of durations; cov / cor dtypes" begin
    d = DataFrame((; A = [Day(0), Day(1)]))
    @test only(select(d, median(col("A")))[:A]) == Hour(12)
    @test only(select(d, Polars.quantile(col("A"), 0.5; method = :linear))[:A]) == Hour(12)

    df = select(DataFrame((; a = [1, 8, 3], b = [4, 5, 2])), cast(col("a"), Float32), cast(col("b"), Float32))
    r = select(df, alias(Polars.cov(col("a"), col("b")), "cov"), alias(Polars.cor(col("a"), col("b")), "cor"))
    @test nonmissingtype.(Tables.schema(r).types) == (Float32, Float32)

    for e in (Polars.cov(col("A"), col("B")),)
        r = collect(select(lazy(fruits_cars_df()), e))
        @test collect(r[:A]) == [-2.5]
        @test nonmissingtype(eltype(r[:A])) == Float64
    end
end

# py-polars: operations/test_statistics.py::test_std, ::test_var, ::test_max, ::test_min, ::test_median,
# ::test_quantile
@testset "frame-level std / var / max / min / median / quantile" begin
    lf = lazy(fruits_cars_df())
    a(q) = only(collect(q)[:A])
    @test a(Polars.std(lf)) ≈ 1.5811388300841898
    @test a(Polars.var(lf)) ≈ 2.5
    @test a(Polars.max(lf)) == 5
    @test a(Polars.min(lf)) == 1
    @test a(median(lf)) == 3
    for (q, method, expected) in (
            (0.25, :nearest, 2), (0.24, :lower, 1), (0.26, :higher, 3), (0.24, :midpoint, 1.5), (0.24, :linear, 1.96),
        )
        @test a(Polars.quantile(lf, q; method)) == expected
    end
end

# py-polars: operations/test_statistics.py::test_count, operations/test_value_counts.py::test_count
@testset "frame and column count skip missing values" begin
    df = DataFrame(
        (;
            nulls = [missing, missing, missing], one_null_str = ["one", missing, "three"],
            one_null_float = [1.0, 2.0, missing], no_nulls_int = [1, 2, 3],
        )
    )
    for r in (collect(Polars.count(lazy(df))), Polars.count(df))
        @test names(r) == names(df)
        @test [only(r[Symbol(n)]) for n in names(r)] == [0, 2, 2, 3]
        @test all(==(UInt32), nonmissingtype.(Tables.schema(r).types))
    end
    r = select(DataFrame((; a = [missing, 1, missing, 2, 3])), Polars.count(col("a")))
    @test only(r[:a]) == 3
end

# py-polars: operations/test_statistics.py::test_correction_shape_mismatch_22080,
# ::test_corr_cov_lit_produces_zero_nan_26633
@testset "cor of unequal lengths raises; cor / cov with a literal" begin
    q = select(lazy(DataFrame((; z = [1]))), Polars.cor(lit([1, 2]), lit([2, 3, 5])))
    @test_throws PolarsError collect(q)

    df = DataFrame((; a = [1, 3, 2]))
    @test isnan(only(select(df, Polars.cor(lit(1), col("a")))[:literal]))
    @test only(select(df, Polars.cov(lit(1), col("a")))[:literal]) ≈ 0.0 atol = 1.0e-12
end

# py-polars: operations/test_statistics.py::test_skew_streaming_matches_in_memory,
# ::test_kurtosis_streaming_matches_in_memory
@testset "skew / kurtosis agree between the engines, per numeric dtype" begin
    m = missing
    for T in (Int8, Int16, Int32, UInt8, UInt16, UInt32, Float32, Float64, :decimal)
        data = T == :decimal ? ([1, 2, 3, 7, 2], [5]) :
            (T[1, 2, 3, 7, 2], T[5], Union{Missing, T}[m, 4, 1, 9, m, 30])
        for x in data
            df = DataFrame((; a = x))
            T == :decimal && (df = select(df, cast_decimal(col("a"), 38, 2)))
            for bias in (false, true),
                    e in (
                        skew(col("a"); bias), Polars.kurtosis(col("a"); bias, fisher = true),
                        Polars.kurtosis(col("a"); bias, fisher = false),
                    )
                q = select(lazy(df), e)
                in_memory = only(collect(q)[:a])
                streaming = only(collect(q; engine = :streaming)[:a])
                @test isequal(in_memory, streaming) || isapprox(in_memory, streaming; rtol = 1.0e-5, nans = true)
            end
        end
    end
end
