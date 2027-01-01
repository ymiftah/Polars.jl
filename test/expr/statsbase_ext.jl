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
    column(e) = values_of(df, e)
    @test column(StatsBase.mode(col("x"); maintain_order = true)) == [2.0]
    @test column(StatsBase.sample(col("x"); n = 3, seed = 1)) == column(Polars.sample(col("x"); n = 3, seed = 1))
    @test StatsBase.mode([1, 2, 2]) == 2
    # A selector is as good as an expression.
    x = Selectors.by_name("x")
    @test column(StatsBase.mode(x)) == [2.0] && val(StatsBase.kurtosis(x)) == val(Polars.kurtosis(x)) && val(StatsBase.skewness(x)) == val(Polars.skew(x))
    @test column(StatsBase.sample(x; n = 3, seed = 1)) == column(StatsBase.sample(x, 3; seed = 1)) == column(Polars.sample(x; n = 3, seed = 1))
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

@testset "names shared with other packages" begin
    # The same function, so that both packages can be loaded with `using`.
    for (owner, names) in (
            :DataAPI => (:innerjoin, :leftjoin, :rightjoin, :outerjoin, :semijoin, :antijoin, :crossjoin, :describe),
            :LinearAlgebra => (:dot,), :Random => (:shuffle,),
        )
        for name in names
            @test Base.isexported(Polars, name)
            @test nameof(parentmodule(getglobal(Polars, name))) === owner
        end
    end
    @test StatsBase.describe === describe
    # What isn't ours is left to the others.
    @test dot([1, 2], [3, 4]) == 11 && sort(shuffle([2, 1])) == [1, 2]
    @test_throws MethodError innerjoin([1], [2], "a")
end
