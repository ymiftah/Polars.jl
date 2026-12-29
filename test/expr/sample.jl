@testset "sample_n" begin
    df = DataFrame((; x = collect(1:20)))

    r = select(df, alias(sample_n(col("x"), 5; seed = 42), "s"))
    @test length(r[:s]) == 5
    @test allunique(r[:s])  # with_replacement=false by default

    # same seed gives reproducible output
    r2 = select(df, alias(sample_n(col("x"), 5; seed = 42), "s"))
    @test r[:s] == r2[:s]

    # with_replacement allows sampling more than the population size, with duplicates possible
    r_wr = select(df, alias(sample_n(col("x"), 30; with_replacement = true, seed = 1), "s"))
    @test length(r_wr[:s]) == 30

    for seed in 0:4
        @test issorted(select(df, sample_n(col("x"), 15; seed))[:x])
        @test !issorted(select(df, sample_n(col("x"), 15; shuffle = true, seed))[:x])
    end

    # py-polars: operations/test_random.py::test_sample_series
    @test_throws PolarsError select(df, sample_n(col("x"), 30; seed = 0))
end

@testset "sample_frac" begin
    df = DataFrame((; x = collect(1:20)))

    r = select(df, alias(sample_frac(col("x"), 0.5; seed = 42), "s"))
    @test length(r[:s]) == 10
    @test allunique(r[:s])

    r2 = select(df, alias(sample_frac(col("x"), 0.5; seed = 42), "s"))
    @test r[:s] == r2[:s]

    r_wr = select(df, alias(sample_frac(col("x"), 2.0; with_replacement = true, seed = 1), "s"))
    @test length(r_wr[:s]) == 40
end

# py-polars: operations/test_random.py::test_sample_no_shuffle_preserves_order_23557
@testset "sample_frac: shuffle" begin
    df = DataFrame((; a = collect(1:10)))
    kept = collect(select(df, sample_frac(col("a"), 1.0; shuffle = false, seed = 0))["a"])
    shuffled = collect(select(df, sample_frac(col("a"), 1.0; shuffle = true, seed = 0))["a"])
    @test kept == 1:10
    @test shuffled != 1:10 && sort(shuffled) == 1:10
end

@testset "Polars.sample" begin
    df = DataFrame((; a = [1, 3, 8, 8, 2, 1, 3]))
    run(e) = collect(select(df, alias(e, "r"))[:r])
    a = col("a")

    # It is `sample_n` or `sample_frac`, so the values are those of py-polars 1.43.2 with the same seed.
    @test run(Polars.sample(a; n = 3, seed = 1)) == [1, 2, 1] == run(sample_n(a, 3; seed = 1))
    @test run(a |> Polars.sample(; fraction = 0.5, seed = 1)) == [1, 2, 1] == run(sample_frac(a, 0.5; seed = 1))
    @test run(Polars.sample(a; seed = 1)) == [1]
    @test run(Polars.sample(a; fraction = 1.0, seed = 1)) == [1, 3, 8, 8, 2, 1, 3]
    @test run(Polars.sample(a; fraction = 1.0, seed = 1, shuffle = true)) == [2, 8, 1, 3, 3, 1, 8]
    @test length(run(Polars.sample(a; n = 30, with_replacement = true, seed = 1))) == 30
    @test length(run(Polars.sample(a; n = lit(2), seed = 1))) == 2

    # py-polars: operations/test_random.py::test_sample_n_expr, the same error
    @test_throws ArgumentError Polars.sample(a; n = 3, fraction = 0.5)
    @test_throws PolarsError run(Polars.sample(a; n = 30))
    @test_throws PolarsError run(Polars.sample(a; fraction = 1.5))
end
