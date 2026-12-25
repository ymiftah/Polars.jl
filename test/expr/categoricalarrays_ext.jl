using Arrow, CategoricalArrays

@testset "CategoricalArrays extension" begin
    @test Base.get_extension(Polars, :PolarsCategoricalArraysExt) !== nothing

    # upstream test_cut fixture
    df = DataFrame((; a = [-2.0, -1.0, 0.0, 1.0, 2.0]))
    vals(e) = collect(select(df, alias(e, "r"))[:r])

    # `cut` is unexported here, so with CategoricalArrays loaded the bare name is its generic --
    # this method dispatches an Expr back to this package, reaching the same implementation
    @test vals(cut(col("a"), [-1.0, 1.0])) == vals(Polars.cut(col("a"), [-1.0, 1.0]))

    # keywords pass through
    @test vals(cut(col("a"), [-1.0, 1.0]; labels = ["lo", "mid", "hi"])) ==
        vals(Polars.cut(col("a"), [-1.0, 1.0]; labels = ["lo", "mid", "hi"]))
    @test vals(cut(col("a"), [-1.0, 1.0]; left_closed = true)) ==
        vals(Polars.cut(col("a"), [-1.0, 1.0]; left_closed = true))

    # CategoricalArrays' own vector method is unaffected
    @test cut([-2.0, 0.0, 2.0], [-Inf, 0.0, Inf]) isa AbstractVector
end

@testset "a CategoricalArray column is Categorical, any other pooled column is its values" begin
    df = DataFrame((; c = categorical(["b", "a", missing, "b"]), i = categorical([3, 1, 3, 1])))
    @test isequal(collect(df[:c]), ["b", "a", missing, "b"])
    # polars categories are strings, so other ones are stored plainly
    @test collect(df[:i]) == [3, 1, 3, 1]
    @test eltype(df[:i]) == Int64

    # A dictionary-encoded column that isn't categorical by type, as CSV.jl's pooled ones aren't
    pooled = Arrow.Table(take!(Arrow.tobuffer((; p = ["b", "a", "b"]); dictencode = true)))
    dfp = DataFrame((; pooled.p))
    @test collect(dfp[:p]) == ["b", "a", "b"]
    both = DataFrame((; c = categorical(["b", "a", "b"]), pooled.p))
    @test names(select(both, Selectors.categorical())) == ["c"]
end

@testset "a categorical value inside a list, a struct or an untyped column is its value" begin
    c = categorical(["b", "a"])
    @test DataFrame((; x = [c]))[:x][1] == ["b", "a"]
    @test DataFrame((; x = [(v = c[1], n = 1)]))[:x][1] == (v = "b", n = 1)
    @test collect(DataFrame((; x = Any[c[1], c[2]]))[:x]) == ["b", "a"]
    @test isequal(collect(DataFrame((; x = Any[c[1], missing]))[:x]), ["b", missing])
end

@testset "A categorical column without a value in use stays Categorical" begin
    sliced = CategoricalArray(Union{Missing, String}["a", missing])[2:2]
    for v in (categorical(String[]), CategoricalArray(Union{Missing, String}[missing]), sliced, categorical(["a"])[1:0])
        df = DataFrame((; a = v))
        @test isequal(collect(df[:a]), collect(v))
        @test names(select(df, Selectors.categorical())) == ["a"]
    end
end
