# py-polars/tests/unit/operations/test_ewm.py

@testset "ewm_mean: values for alpha = 0.5 (py-polars test_ewm_mean)" begin
    df = DataFrame((; x = [2, 5, 3]))

    r = select(df, alias(ewm_mean(col("x"); alpha = 0.5, adjust = true), "r"))
    @test r[:r] ≈ [2.0, 4.0, 3.4285714285714284]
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

# The same numbers as in Python, where `ignore_nulls` is `False` too.
@testset "ewm: the defaults" begin
    x = [1.0, missing, 4.0, 2.0]
    for f in (ewm_mean, ewm_std, ewm_var)
        @test isequal(ewm_of(x, f; alpha = 0.5), ewm_of(x, f; alpha = 0.5, adjust = true, min_samples = 1, ignore_nulls = false))
        @test !isequal(ewm_of(x, f; alpha = 0.5), ewm_of(x, f; alpha = 0.5, ignore_nulls = true))
    end
    @test approx_or_missing(ewm_of(x, ewm_mean; alpha = 0.5), [1, missing, 3.4, 2.5384615384615383])
end

@testset "ewm_mean: min_samples counts non-null values" begin
    # py-polars: operations/test_ewm.py::test_ewm_mean_min_samples
    x = [1.0, missing, missing, missing]
    @test isequal(ewm_of(x, ewm_mean; alpha = 0.5, min_samples = 1), [1.0, missing, missing, missing])
    @test isequal(ewm_of(x, ewm_mean; alpha = 0.5, min_samples = 2), fill(missing, 4))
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

@testset "ewm: the decays and each option against the pandas definition" begin
    # py-polars: operations/test_ewm.py::test_ewm_methods
    x = [missing, 3.0, -1.0e4, missing, missing, 2.5, 100.0, -7.25, 0.0, missing, 42.0, 1.0]
    decay, alpha = (span = 4.0,), 0.4
    base = (; adjust = true, ignore_nulls = false, min_samples = 2)
    # the base options, then each one flipped by itself
    variants = (base, (; base..., adjust = false), (; base..., ignore_nulls = true), (; base..., min_samples = 5))

    for options in variants
        means, vars = ewm_reference(x, alpha; options..., bias = false)
        @test approx_or_missing(ewm_of(x, ewm_mean; decay..., options...), means; rtol = 1.0e-7)
        @test approx_or_missing(ewm_of(x, ewm_var; decay..., options..., bias = false), vars; rtol = 1.0e-7)
        @test approx_or_missing(ewm_of(x, ewm_std; decay..., options..., bias = false), sqrt.(vars); rtol = 1.0e-7)
    end
    vars = ewm_reference(x, alpha; base..., bias = true)[2]
    @test approx_or_missing(ewm_of(x, ewm_var; decay..., base..., bias = true), vars; rtol = 1.0e-7)
    @test approx_or_missing(ewm_of(x, ewm_std; decay..., base..., bias = true), sqrt.(vars); rtol = 1.0e-7)

    for (other, a) in (((com = 0.0,), 1.0), ((com = 9.0,), 0.1), ((half_life = 2.0,), 1 - exp(-log(2) / 2)))
        means = ewm_reference(x, a; base..., bias = true)[1]
        @test approx_or_missing(ewm_of(x, ewm_mean; other..., base...), means; rtol = 1.0e-7)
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

@testset "ewm_sum" begin
    df = DataFrame((; a = [1.0, 4.0, 2.0, 2.0, missing, 7.0], b = [2, 1, missing, 4, 5, 3]))
    of(expr) = collect(select(df, expr)[1])
    @test isequal(of(ewm_sum(col("a"); alpha = 0.5)), [1, 4.5, 4.25, 4.125, missing, 8.03125])
    @test isequal(of(col("b") |> ewm_sum(; com = 1)), [2, 2, missing, 4.5, 7.25, 6.625])
    @test approx_or_missing(
        of(ewm_sum(col("a"); half_life = 2, ignore_nulls = true, min_samples = 2)),
        [missing, 4.707107, 5.328427, 5.767767, missing, 11.078427]; atol = 1.0e-6,
    )
    @test_throws "exactly one of" ewm_sum(col("a"))
end

@testset "ewm_mean_by / ewm_sum_by" begin
    df = DataFrame(
        (;
            t = DateTime.(2024, 1, [1, 2, 3, 5, 8, 9]), i = [1, 2, 3, 5, 8, 9],
            a = [1.0, 4.0, 2.0, 2.0, missing, 7.0], b = [2, 1, missing, 4, 5, 3], s = ["a", "b", "c", "d", "e", "f"],
        )
    )
    of(expr; df = df) = collect(select(df, expr)[1])
    means = [1, 1.87868, 1.914214, 1.957107, missing, 5.739277]
    @test approx_or_missing(of(ewm_mean_by(col("a"), "t"; half_life = "2d")), means; atol = 1.0e-5)
    @test isequal(of(ewm_mean_by(col("a"), "t"; half_life = Day(2))), of(col("a") |> ewm_mean_by("t"; half_life = "2d")))
    @test approx_or_missing(of(ewm_mean_by(col("a"), "i"; half_life = "2i")), means; atol = 1.0e-5)
    @test approx_or_missing(of(ewm_mean_by(col("a"), cast(col("t"), Date); half_life = "2d")), means; atol = 1.0e-5)
    # The order of the rows doesn't matter.
    @test isequal(of(ewm_mean_by(col("a"), "t"; half_life = "2d"); df = reverse(df)), reverse(of(ewm_mean_by(col("a"), "t"; half_life = "2d"))))
    # An integer column, and a null among the times.
    @test approx_or_missing(of(ewm_mean_by(col("a"), "b"; half_life = "1i")), [2.5, 4, missing, 3.375, missing, 4.75])

    @test approx_or_missing(of(ewm_sum_by(col("a"), "t"; half_life = "2d")), [1, 4.707107, 5.328427, 4.664214, missing, 8.166053]; atol = 1.0e-5)
    @test isequal(of(col("b") |> ewm_sum_by("i"; half_life = "1i")), [2, 2, missing, 4.25, 5.53125, 5.765625])
    @test isempty(of(ewm_mean_by(col("a"), "t"; half_life = "1d"); df = head(df, 0)))

    # A month has no fixed length.
    for half_life in ("1mo", "-1d")
        @test_throws PolarsError of(ewm_mean_by(col("a"), "t"; half_life))
    end
    @test_throws PolarsError of(ewm_mean_by(col("a"), "s"; half_life = "1d"))
end
