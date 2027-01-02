@testset "std / var" begin
    df = DataFrame((; x = [1.0, 2.0, 3.0]))

    r0 = select(df, Polars.std(col("x"); ddof = 0) |> alias("s0"), Polars.var(col("x"); ddof = 0) |> alias("v0"))
    @test only(r0[:s0]) ≈ sqrt(2 / 3)
    @test only(r0[:v0]) ≈ 2 / 3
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

@testset "std / var / quantile against fruits_cars_df (py-polars test_std/test_var/test_quantile)" begin
    # upstream's own fixture is literally `fruits_cars_df()`'s `A` column ([1,2,3,4,5]) -- reused
    # rather than reinvented, pinning upstream's exact numeric answers as a regression floor.
    df = fruits_cars_df()

    @test only(select(df, alias(Polars.std(col("A")), "s"))[:s]) ≈ 1.5811388300841898
    @test only(select(df, alias(Polars.var(col("A")), "v"))[:v]) ≈ 2.5

    for (q, m, expected) in (
            (0.25, :nearest, 2), (0.24, :lower, 1), (0.26, :higher, 3),
            (0.24, :midpoint, 1.5), (0.24, :linear, 1.96),
        )
        @test only(select(df, alias(Polars.quantile(col("A"), q; method = m), "q"))[:q]) ≈ expected
    end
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

# py-polars: functions/test_functions.py::test_spearman_propagate_nans_with_all_nulls_does_not_panic
@testset "spearman_rank_corr of all-null columns, with and without propagating NaN" begin
    nulls = select(DataFrame((; z = [0])), alias(cast(lit(missing), Float64), "x"), alias(cast(lit(missing), Float64), "y"))
    for propagate_nans in (true, false)
        @test ismissing(only(select(nulls, spearman_rank_corr(col("x"), col("y"); propagate_nans))[:x]))
    end
end

# py-polars: functions/test_functions.py::test_corr_spearman_float_dtype_26335
@testset "cor / spearman_rank_corr keep the Float32 dtype" begin
    df = DataFrame((; a = Float32[1, 8, 3], b = Float32[4, 5, 2]))
    for (f, expected) in ((Polars.cor, 0.5447047794019219), (spearman_rank_corr, 0.5))
        r = collect(select(lazy(df), f(col("a"), col("b"))))
        @test nonmissingtype(eltype(r[:a])) == Float32
        @test only(r[:a]) ≈ Float32(expected) rtol = 1.0e-3
    end
end

# py-polars: functions/test_functions.py::test_var_std_lit_23156
@testset "frame std / var of a literal column" begin
    for n in (0, 2), f in (Polars.var, Polars.std)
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
@testset "skew / kurtosis agree between the engines" begin
    df = DataFrame((; a = [missing, 4.0, 1, 9, missing, 30]))
    for bias in (false, true),
            e in (
                skew(col("a"); bias), Polars.kurtosis(col("a"); bias, fisher = true),
                Polars.kurtosis(col("a"); bias, fisher = false),
            )
        q = select(lazy(df), e)
        in_memory = only(collect(q; engine = :in_memory)[:a])
        streaming = only(collect(q; engine = :streaming)[:a])
        @test isequal(in_memory, streaming) || isapprox(in_memory, streaming; rtol = 1.0e-5, nans = true)
    end
end

# Expected values from py-polars 1.43.2.
@testset "mode, approx_n_unique, unique_counts" begin
    df = DataFrame(
        (;
            a = [1, 2, 2, 3, 3, missing, missing], s = ["x", "y", "y", missing, "x", "z", "z"],
            f = [1.0, NaN, NaN, 2.0, missing, 2.0, 1.5], g = ["p", "p", "p", "q", "q", "q", "q"],
        )
    )
    run(e) = values_of(df, e)
    by_group(e) = agg(group_by(df, "g"; maintain_order = true), alias(e, "r"))[:r]

    # py-polars: operations/test_statistics.py::test_mode, with a null and a NaN among the most frequent
    @test isequal(run(Polars.mode(col("a"); maintain_order = true)), [2, 3, missing])
    @test isequal(sort(run(col("a") |> Polars.mode)), [2, 3, missing])
    @test run(col("s") |> Polars.mode(; maintain_order = true)) == ["x", "y", "z"]
    @test isequal(run(Polars.mode(col("f"); maintain_order = true)), [NaN, 2.0])
    @test isequal(by_group(Polars.mode(col("a"); maintain_order = true)), [[2], [3, missing]])
    @test isempty(select(head(df, 0), Polars.mode(col("a")))[:a])

    @test run(col("a") |> approx_n_unique) == [4]
    @test run(approx_n_unique(col("f"))) == [5]
    @test by_group(approx_n_unique(col("s"))) == [2, 3]
    @test select(DataFrame((; a = Int[])), approx_n_unique(col("a")))[:a] == [0]

    # py-polars: operations/unique/test_unique_counts.py::test_unique_counts
    @test run(col("a") |> unique_counts) == [1, 2, 2, 2]
    @test run(unique_counts(col("s"))) == [2, 2, 1, 2]
    @test run(unique_counts(col("f"))) == [1, 2, 2, 1, 1]
    @test by_group(unique_counts(col("a"))) == [[1, 2], [2, 2]]
    @test isempty(select(head(df, 0), unique_counts(col("a")))[:a])
end

@testset "hist" begin
    df = DataFrame((; a = [1, 3, 8, 8, 2, 1, 3]))
    run(e) = values_of(df, e)
    fields(e) = unnest(select(df, alias(e, "r")), "r")
    a = col("a")

    # py-polars: operations/test_hist.py::test_hist, the frame of the docstring of `Expr.hist`
    @test run(hist(a; bins = [1, 2, 3])) == [3, 2]
    @test run(a |> hist(; bins = [0.5, 2.5, 9.0])) == [3, 4]
    @test run(hist(a; bins = lit([1, 2, 3]))) == [3, 2]
    @test run(hist(a; bins = 1:3)) == [3, 2]
    @test run(a |> hist) == [2, 1, 2, 0, 0, 0, 0, 0, 0, 2]
    @test run(hist(a; bin_count = 4)) == [3, 2, 0, 2]

    both = fields(hist(a; bin_count = 4, include_category = true, include_breakpoint = true))
    @test names(both) == ["breakpoint", "category", "count"]
    @test both[:breakpoint] == [2.75, 4.5, 6.25, 8.0]
    @test both[:category] == ["[1.0, 2.75]", "(2.75, 4.5]", "(4.5, 6.25]", "(6.25, 8.0]"]
    @test both[:count] == [3, 2, 0, 2]
    @test names(fields(hist(a; bins = [1, 2, 3], include_category = true))) == ["category", "count"]
    @test fields(a |> hist(; bins = [1, 2, 3], include_breakpoint = true))[:breakpoint] == [2.0, 3.0]

    # Nulls and NaN are in no bin. Fewer than two edges make no bin.
    floats = DataFrame((; a = [1.0, missing, NaN, 2.0, 3.0]))
    @test select(floats, hist(col("a"); bins = [0, 2, 4]))[:a] == [2, 1]
    @test isempty(run(hist(a; bins = [1])))
    @test isempty(run(hist(a; bins = Int[])))
    @test select(head(df, 0), hist(a; bin_count = 2))[:a] == [0, 0]
    groups = DataFrame((; g = [1, 1, 1, 2, 2, 2], v = [1, 3, 1, 2, 1, 3]))
    @test agg(group_by(groups, "g"; maintain_order = true), hist(col("v"); bins = [0, 1, 3]))[:v] == [[2, 1], [1, 2]]

    # py-polars: ::test_hist_bin_and_bin_count, ::test_hist_non_monotonic, and a column that isn't numeric
    @test_throws PolarsError run(hist(a; bins = [1, 2, 3], bin_count = 4))
    @test_throws PolarsError run(hist(a; bins = [3, 2, 1]))
    @test_throws PolarsError select(DataFrame((; s = ["a"])), hist(col("s"); bin_count = 2))
    @test_throws InexactError hist(a; bin_count = -1)
end

@testset "rank of a Series" begin # and not the rank of a matrix, for which there is a function in LinearAlgebra
    df = DataFrame((; x = [3, 1, missing, 1]))
    for options in ((;), (; method = :dense), (; method = "ordinal", rev = true))
        @test isequal(rank(df["x"]; options...), select(df, rank(col("x"); options...))["x"])
    end
    @test isequal(collect(rank(df["x"])), [3.0, 1.5, missing, 1.5])
    @test with_columns(df; r = rank(df["x"]))["r"] |> skipmissing |> collect == [3.0, 1.5, 1.5]
end

@testset "approx_quantile" begin
    df = DataFrame((; x = [0.0, 2.0, 0.0, 1.0, 1.0, missing], i = [0, 1, 2, 3, -4, missing], s = ["a", "b", "c", "d", "e", missing]))
    f(expr) = values_of(df, expr)
    @test f(col("x") |> approx_quantile([0, 0.5, 1])) == [[0, 1, 2]]
    @test f(col("s") |> approx_quantile(0.5)) == ["c"]
    @test f(approx_quantile(col("i"), 0.25; method = "kll", error = 0.1)) == [0]
    @test_throws PolarsError f(approx_quantile(col("i"), 0.25; method = "ddsketch"))
    @test_throws PolarsError f(approx_quantile(col("x"), 0.5; error = 2))
    @test_throws PolarsError f(approx_quantile(col("x"), 1.5))
end
