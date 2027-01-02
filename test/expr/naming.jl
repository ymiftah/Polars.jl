@testset "suffix, and curried alias and prefix" begin
    df = DataFrame((; x = [1, 2, 3]))
    r_suffix = select(df, col("x") |> suffix("_suf"))
    @test Tables.columnnames(r_suffix) == (:x_suf,)

    # curried forms compose the same way through |>
    r_curried = select(df, col("x") |> alias("renamed") |> prefix("pre_"))
    @test Tables.columnnames(r_curried) == (:pre_renamed,)
end

@testset "to_lowercase/to_uppercase" begin
    df = DataFrame((; MixedCase = [1, 2, 3], café = [4, 5, 6]))

    r_lower = select(df, col("MixedCase") |> to_lowercase)
    @test Tables.columnnames(r_lower) == (:mixedcase,)
    @test r_lower[:mixedcase] == [1, 2, 3]

    r_upper = select(df, col("MixedCase") |> to_uppercase)
    @test Tables.columnnames(r_upper) == (:MIXEDCASE,)

    # non-ASCII column name
    r_nonascii = select(df, col("café") |> to_uppercase)
    @test Tables.columnnames(r_nonascii) == (:CAFÉ,)

    # keep_name after to_lowercase reverts to the original root name
    r_lower_then_keep = select(df, col("MixedCase") |> to_lowercase |> keep_name)
    @test Tables.columnnames(r_lower_then_keep) == (:MixedCase,)
end

# py-polars: operations/namespaces/test_name.py::test_name_change_case, ::test_name_prefix_suffix
@testset "case, prefix and suffix over every column" begin
    df = filter(DataFrame((; ColX = Int32[1], ColY = ["a"])), lit(false))
    every = Selectors.as_expr(Selectors.all())
    schema(df) = names(df) .=> [eltype(df[n]) for n in names(df)]
    r = with_columns(df, to_uppercase(every), to_lowercase(every))
    @test schema(r) == ["ColX" => Int32, "ColY" => String, "COLX" => Int32, "COLY" => String, "colx" => Int32, "coly" => String]
    r = with_columns(df, prefix(every, "#"), suffix(every, "!!"))
    @test schema(r) ==
        ["ColX" => Int32, "ColY" => String, "#ColX" => Int32, "#ColY" => String, "ColX!!" => Int32, "ColY!!" => String]
end

# py-polars: operations/namespaces/test_name.py
@testset "map_name, replace_name, map_fields" begin
    df = DataFrame((; aa = [1], ab = [2], s = [(x = 1, y = 2)]))
    f(expr) = names(select(df, expr))
    @test f(col("aa", "ab") |> map_name(uppercase)) == ["AA", "AB"]
    @test f(col("aa") + col("ab") |> alias("z") |> map_name(c -> c * "!")) == ["z!"]
    @test_throws "no luck" f(col("aa") |> map_name(c -> error("no luck")))
    @test f(col("aa", "ab") |> replace_name("^(.)", "\${1}_")) == ["a_a", "a_b"]
    @test f(col("aa") |> replace_name(".", "x"; literal = true)) == ["aa"]
    @test f(col("aa") |> replace_name("a", "x"; literal = true)) == ["xx"]
    @test names(unnest(select(df, col("s") |> map_fields(uppercase)), "s")) == ["X", "Y"]
end
