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
