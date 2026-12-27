# py-polars/tests/unit/operations/test_ewm.py

@testset "ewm_mean: alpha/com parameterization, adjust true/false (py-polars test_ewm_mean)" begin
    df = DataFrame((; x = [2, 5, 3]))

    r = select(df, alias(ewm_mean(col("x"); alpha = 0.5, adjust = true), "r"))
    @test r[:r] ≈ [2.0, 4.0, 3.4285714285714284]

    # ignore_nulls makes no difference on null-free input
    r2 = select(df, alias(ewm_mean(col("x"); alpha = 0.5, adjust = true, ignore_nulls = false), "r"))
    @test r2[:r] ≈ r[:r]

    r_com = select(df, alias(ewm_mean(col("x"); com = 2.0, adjust = true), "r"))
    @test r_com[:r] ≈ [2.0, 3.8, 3.421053] atol = 1.0e-6

    r_noadjust = select(df, alias(ewm_mean(col("x"); alpha = 0.5, adjust = false), "r"))
    @test r_noadjust[:r] ≈ [2.0, 3.5, 3.25]
end

@testset "ewm_mean: min_samples (py-polars test_ewm_mean)" begin
    df = DataFrame((; x = [2, 3, 5, 7, 4]))

    r2 = select(df, alias(ewm_mean(col("x"); alpha = 0.5, min_samples = 2), "r"))
    @test approx_or_missing(r2[:r], [missing, 2.6666666666666665, 4.0, 5.6, 4.774193548387097])

    r3 = select(df, alias(ewm_mean(col("x"); alpha = 0.5, min_samples = 3), "r"))
    @test approx_or_missing(r3[:r], [missing, missing, 4.0, 5.6, 4.774193548387097])
end

@testset "ewm_mean: null propagation, ignore_nulls true/false (py-polars test_ewm_mean)" begin
    df = DataFrame((; x = Union{Float64, Missing}[missing, 1.0, 5.0, 7.0, missing, 2.0, 5.0, 4.0]))

    r_ignore = select(df, alias(ewm_mean(col("x"); alpha = 0.5, ignore_nulls = true), "r"))
    @test approx_or_missing(
        r_ignore[:r],
        [
            missing, 1.0, 3.6666666666666665, 5.571428571428571, missing,
            3.6666666666666665, 4.354838709677419, 4.174603174603175,
        ]
    )

    r_noignore = select(df, alias(ewm_mean(col("x"); alpha = 0.5, ignore_nulls = false), "r"))
    @test approx_or_missing(
        r_noignore[:r],
        [
            missing, 1.0, 3.666666666666667, 5.571428571428571, missing,
            3.08695652173913, 4.2, 4.092436974789916,
        ]
    )

    r_noadjust_ignore = select(df, alias(ewm_mean(col("x"); alpha = 0.5, adjust = false, ignore_nulls = true), "r"))
    @test approx_or_missing(r_noadjust_ignore[:r], [missing, 1.0, 3.0, 5.0, missing, 3.5, 4.25, 4.125])

    r_noadjust_noignore = select(df, alias(ewm_mean(col("x"); alpha = 0.5, adjust = false, ignore_nulls = false), "r"))
    @test approx_or_missing(r_noadjust_noignore[:r], [missing, 1.0, 3.0, 5.0, missing, 3.0, 4.0, 4.0])
end

@testset "ewm_mean: leading nulls, min_samples interaction (py-polars test_ewm_mean_leading_nulls / test_ewm_mean_min_samples)" begin
    for min_samples in (1, 2, 3)
        df = DataFrame((; x = [1, 2, 3, 4]))
        r = select(df, alias(ewm_mean(col("x"); com = 3, min_samples, ignore_nulls = false), "r"))
        @test count(ismissing, r[:r]) == min_samples - 1
    end

    df_leading = DataFrame((; x = Union{Float64, Missing}[missing, 1.0, 1.0, 1.0]))
    r1 = select(df_leading, alias(ewm_mean(col("x"); alpha = 0.5, min_samples = 1, ignore_nulls = true), "r"))
    @test isequal(r1[:r], [missing, 1.0, 1.0, 1.0])

    r2 = select(df_leading, alias(ewm_mean(col("x"); alpha = 0.5, min_samples = 2, ignore_nulls = true), "r"))
    @test isequal(r2[:r], [missing, missing, 1.0, 1.0])

    df_gaps = DataFrame((; x = Union{Float64, Missing}[1.0, missing, 2.0, missing, 3.0]))
    r3 = select(df_gaps, alias(ewm_mean(col("x"); alpha = 0.5, min_samples = 1, ignore_nulls = true), "r"))
    @test approx_or_missing(r3[:r], [1.0, missing, 1.6666666666666665, missing, 2.4285714285714284])

    r4 = select(df_gaps, alias(ewm_mean(col("x"); alpha = 0.5, min_samples = 2, ignore_nulls = true), "r"))
    @test approx_or_missing(r4[:r], [missing, missing, 1.6666666666666665, missing, 2.4285714285714284])
end

@testset "ewm_std / ewm_var: relationship and value (py-polars test_ewm_std_var)" begin
    df = DataFrame((; a = [2, 5, 3]))

    r_var = select(df, alias(ewm_var(col("a"); alpha = 0.5, ignore_nulls = false), "v"))
    r_std = select(df, alias(ewm_std(col("a"); alpha = 0.5, ignore_nulls = false), "s"))
    # first element is null, not 0.0 -- the unbiased (sample) variance of one observation is
    # undefined (polars-compute 0.55: cov.rs no longer special-cases non_null_count == 1 to 0.0)
    @test approx_or_missing(r_var[:v], [missing, 4.5, 1.9285714285714284])
    @test approx_or_missing(r_std[:s] .^ 2, r_var[:v])
end

@testset "ewm_std / ewm_var: with nulls, ignore_nulls true/false (py-polars test_ewm_std_var_with_nulls)" begin
    df = DataFrame((; a = Union{Float64, Missing}[2, 5, missing, 3]))

    r_var_ignore = select(df, alias(ewm_var(col("a"); alpha = 0.5, ignore_nulls = true), "v"))
    r_std_ignore = select(df, alias(ewm_std(col("a"); alpha = 0.5, ignore_nulls = true), "s"))
    @test approx_or_missing(r_var_ignore[:v], [missing, 4.5, missing, 1.9285714285714284])
    @test approx_or_missing(r_std_ignore[:s] .^ 2, r_var_ignore[:v])

    r_var_noignore = select(df, alias(ewm_var(col("a"); alpha = 0.5, ignore_nulls = false), "v"))
    r_std_noignore = select(df, alias(ewm_std(col("a"); alpha = 0.5, ignore_nulls = false), "s"))
    @test approx_or_missing(r_var_noignore[:v], [missing, 4.5, missing, 1.7307692307692313])
    @test approx_or_missing(r_std_noignore[:s] .^ 2, r_var_noignore[:v])
end

@testset "ewm parameter validation (py-polars test_ewm_param_validation)" begin
    df = DataFrame((; x = collect(0:9)))

    # exactly one of com/span/half_life/alpha
    @test_throws ErrorException ewm_std(col("x"); com = 0.5, alpha = 0.5)
    @test_throws ErrorException ewm_mean(col("x"); span = 1.5, half_life = 0.75)
    @test_throws ErrorException ewm_var(col("x"); alpha = 0.5, span = 1.5)
    @test_throws ErrorException ewm_mean(col("x"))

    # domain validation
    @test_throws ErrorException ewm_std(col("x"); com = -0.5)
    @test_throws ErrorException ewm_mean(col("x"); span = 0.5)
    @test_throws ErrorException ewm_var(col("x"); half_life = 0)

    for bad_alpha in (-0.5, -0.0000001, 0.0, 1.0000001, 1.5)
        @test_throws ErrorException ewm_std(col("x"); alpha = bad_alpha)
    end
end

@testset "ewm_mean curried form" begin
    df = DataFrame((; x = [2, 5, 3]))
    r_direct = select(df, alias(ewm_mean(col("x"); alpha = 0.5), "r"))
    r_curried = select(df, alias(col("x") |> ewm_mean(; alpha = 0.5), "r"))
    @test r_direct[:r] == r_curried[:r]
end

ewm_of(x, f; kwargs...) = collect(select(DataFrame((; x)), alias(f(col("x"); kwargs...), "r"))["r"])

@testset "ewm_mean: ignore_nulls makes no difference without nulls" begin
    # py-polars: operations/test_ewm.py::test_ewm_mean
    for ignore_nulls in (true, false)
        @test ewm_of([2, 5, 3], ewm_mean; com = 2.0, ignore_nulls) ≈ [2.0, 3.8, 3.421052631578947]
        @test ewm_of([2, 5, 3], ewm_mean; alpha = 0.5, adjust = false, ignore_nulls) ≈ [2.0, 3.5, 3.25]
        x = [2, 3, 5, 7, 4]
        r = ewm_of(x, ewm_mean; alpha = 0.5, min_samples = 2, ignore_nulls)
        @test approx_or_missing(r, [missing, 2.6666666666666665, 4.0, 5.6, 4.774193548387097])
        r = ewm_of(x, ewm_mean; alpha = 0.5, min_samples = 3, ignore_nulls)
        @test approx_or_missing(r, [missing, missing, 4.0, 5.6, 4.774193548387097])
    end

    # py-polars: operations/test_ewm.py::test_ewm_mean_min_samples
    x = [1.0, missing, missing, missing]
    @test isequal(ewm_of(x, ewm_mean; alpha = 0.5, min_samples = 1), [1.0, missing, missing, missing])
    @test isequal(ewm_of(x, ewm_mean; alpha = 0.5, min_samples = 2), fill(missing, 4))
end

@testset "ewm_std: a column of more than one chunk" begin
    # py-polars: operations/test_ewm.py::test_ewm_with_multiple_chunks
    row(b, c) = DataFrame((; b = [b], c = [c]))
    chunked = vstack(vstack(row(6.0, 1.0), row(5.0, 2.0)), vstack(row(4.0, 3.0), row(3.0, 4.0)))
    diffs = select(chunked, prefix(Base.diff(log(lit(Float64(ℯ)), col(["b", "c"]))), "ld_"))
    r = select(diffs, prefix(ewm_std(col("*"); com = 20, ignore_nulls = false), "ewm_"))
    @test names(r) == ["ewm_ld_b", "ewm_ld_c"]
    # the null from `diff`, and the first value, whose unbiased std is undefined
    for name in names(r)
        @test ismissing.(collect(r[name])) == [true, true, false, false]
    end
end

# pandas' definition of the exponentially weighted mean and variance
function ewm_reference(x, alpha; adjust, ignore_nulls, bias, min_samples)
    means, vars = Any[], Any[]
    values, weights = Float64[], Float64[]
    for v in x
        if !ismissing(v) || !ignore_nulls
            weights .*= 1 - alpha
        end
        if !ismissing(v)
            push!(values, v)
            push!(weights, adjust || isempty(weights) ? 1.0 : alpha)
            adjust || (weights ./= sum(weights))
        end
        if ismissing(v) || length(values) < min_samples
            push!(means, missing)
            push!(vars, missing)
            continue
        end
        total = sum(weights)
        m = sum(weights .* values) / total
        biased = sum(weights .* (values .- m) .^ 2) / total
        push!(means, m)
        push!(vars, bias ? biased : length(values) < 2 ? missing : biased * total^2 / (total^2 - sum(abs2, weights)))
    end
    return means, vars
end

@testset "ewm: every decay and option against the pandas definition" begin
    # py-polars: operations/test_ewm.py::test_ewm_methods
    x = [missing, 3.0, -1.0e4, missing, missing, 2.5, 100.0, -7.25, 0.0, missing, 42.0, 1.0]
    decays = [
        ((com = 0.0,), 1.0), ((com = 9.0,), 0.1), ((span = 4.0,), 0.4), ((half_life = 2.0,), 1 - exp(-log(2) / 2)),
    ]
    for (decay, alpha) in decays, adjust in (true, false), ignore_nulls in (true, false), min_samples in (2, 5)
        options = (; decay..., adjust, ignore_nulls, min_samples)
        for bias in (true, false)
            means, vars = ewm_reference(x, alpha; adjust, ignore_nulls, bias, min_samples)
            # alpha = 1 forgets everything but the last value, whose unbiased variance is 0 / 0
            alpha == 1 && !bias && continue
            @test approx_or_missing(ewm_of(x, ewm_var; options..., bias), vars; rtol = 1.0e-7)
            @test approx_or_missing(ewm_of(x, ewm_std; options..., bias), sqrt.(vars); rtol = 1.0e-7)
        end
        means = ewm_reference(x, alpha; adjust, ignore_nulls, bias = true, min_samples)[1]
        @test approx_or_missing(ewm_of(x, ewm_mean; options...), means; rtol = 1.0e-7)
    end
end

@testset "ewm_std / ewm_var: empty, all-null and string input" begin
    for f in (ewm_std, ewm_var)
        @test isempty(ewm_of(Float64[], f; alpha = 0.5))
        @test all(ismissing, ewm_of(Union{Float64, Missing}[missing, missing], f; alpha = 0.5))
        # a String column is cast, and what isn't a number is null
        @test all(ismissing, ewm_of(["a", "b"], f; alpha = 0.5))
    end
end
