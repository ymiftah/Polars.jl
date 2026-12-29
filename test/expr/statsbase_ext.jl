import StatsBase

@testset "StatsBase extension" begin
    # upstream test_skew / test_kurtosis fixture
    df = DataFrame((; x = [1.0, 2.0, 3.0, 2.0, 2.0, 3.0, 0.0]))
    val(e) = only(select(df, alias(e, "r"))[:r])

    # StatsBase owns `kurtosis`/`skewness` (they are not re-exports of Statistics'), so these are
    # methods added to StatsBase's own generics -- reaching the same implementation as the
    # Polars-qualified calls
    @test val(StatsBase.kurtosis(col("x"))) == val(Polars.kurtosis(col("x")))
    @test val(StatsBase.skewness(col("x"))) == val(Polars.skew(col("x")))

    # keywords pass through
    @test val(StatsBase.kurtosis(col("x"); fisher = false)) ==
        val(Polars.kurtosis(col("x"); fisher = false))
    @test val(StatsBase.skewness(col("x"); bias = false)) ==
        val(Polars.skew(col("x"); bias = false))

    # `mode` and `sample` are StatsBase's too, and keep their own methods.
    column(e) = collect(select(df, alias(e, "r"))[:r])
    @test column(StatsBase.mode(col("x"); maintain_order = true)) == [2.0]
    @test column(StatsBase.sample(col("x"); n = 3, seed = 1)) == column(Polars.sample(col("x"); n = 3, seed = 1))
    @test StatsBase.mode([1, 2, 2]) == 2
    @test !Base.isexported(Polars, :mode) && !Base.isexported(Polars, :sample)
end

@testset "StatsBase.sample of a DataFrame" begin
    df = DataFrame((; a = collect(0:9)))
    # StatsBase exports `sample`, so with both packages loaded it is the one to call
    @test StatsBase.sample(df, 3; seed = 1) == Polars.sample(df, 3; seed = 1)
    @test StatsBase.sample(df; fraction = 0.5, seed = 2, shuffle = true) == Polars.sample(df; fraction = 0.5, seed = 2, shuffle = true)
    @test size(StatsBase.sample(df)) == (1, 1)
    # the methods of StatsBase for vectors still work
    @test StatsBase.sample([7, 7, 7], 2) == [7, 7]
end
