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

    # non-ASCII column name (this package's string-marshalling has a documented history of
    # mishandling non-ASCII names elsewhere -- see CLAUDE.md -- so exercise it here too)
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
