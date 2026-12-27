@testset "alias/prefix/suffix" begin
    df = DataFrame((; x = [1, 2, 3]))

    r_alias = select(df, col("x") |> alias("renamed"))
    @test Tables.columnnames(r_alias) == (:renamed,)
    @test r_alias[:renamed] == [1, 2, 3]

    r_prefix = select(df, col("x") |> prefix("pre_"))
    @test Tables.columnnames(r_prefix) == (:pre_x,)

    r_suffix = select(df, col("x") |> suffix("_suf"))
    @test Tables.columnnames(r_suffix) == (:x_suf,)

    # curried forms compose the same way through |>
    r_curried = select(df, col("x") |> alias("renamed") |> prefix("pre_"))
    @test Tables.columnnames(r_curried) == (:pre_renamed,)
end

@testset "to_lowercase/to_uppercase" begin
    df = DataFrame((; x = [1, 2, 3], MixedCase = [1, 2, 3], café = [4, 5, 6]))

    r_lower = select(df, col("MixedCase") |> to_lowercase)
    @test Tables.columnnames(r_lower) == (:mixedcase,)
    @test r_lower[:mixedcase] == [1, 2, 3]

    r_upper = select(df, col("MixedCase") |> to_uppercase)
    @test Tables.columnnames(r_upper) == (:MIXEDCASE,)

    # non-ASCII column name (this package's string-marshalling has a documented history of
    # mishandling non-ASCII names elsewhere -- see CLAUDE.md -- so exercise it here too)
    r_nonascii = select(df, col("café") |> to_uppercase)
    @test Tables.columnnames(r_nonascii) == (:CAFÉ,)

    # --- chained-rename order: verified LIVE, not assumed from the Rust doc comments ---
    #
    # `Expr::name().{prefix,suffix,to_lowercase,to_uppercase}` and `alias` all thread through
    # polars' single `RenameAlias`/`Alias` chain: despite each one's own Rust doc comment saying
    # it acts on "the root column name", what actually happens (confirmed by reading
    # `polars-plan`'s `expr_to_ir.rs` conversion for `Expr::RenameAlias`/`Expr::Alias`, and
    # confirmed live below) is a sequential fold -- each node transforms whatever name the
    # *immediately preceding* node in the chain already produced, not the original `col(...)`
    # name. `keep_name` is the one exception: it walks back through the resolved expression tree
    # to the underlying `Column` node and restores the true original name, undoing every
    # intervening rename regardless of chain position.

    # alias("RENAMED") then to_lowercase: lowercases "RENAMED" (the alias), not root "x" (which
    # is already lowercase and would be indistinguishable from a no-op if that were the target).
    r_alias_then_lower = select(df, col("MixedCase") |> alias("RENAMED") |> to_lowercase)
    @test Tables.columnnames(r_alias_then_lower) == (:renamed,)

    # to_lowercase then prefix: prefixes the *lowercased* name, not the original "MixedCase" root.
    r_lower_then_prefix = select(df, col("MixedCase") |> to_lowercase |> prefix("pre_"))
    @test Tables.columnnames(r_lower_then_prefix) == (:pre_mixedcase,)

    # prefix then to_uppercase: uppercases "pre_x" wholesale (including the added prefix), not
    # just the original root "x" in isolation.
    r_prefix_then_upper = select(df, col("x") |> prefix("pre_") |> to_uppercase)
    @test Tables.columnnames(r_prefix_then_upper) == (:PRE_X,)

    # suffix, then to_lowercase, then suffix again: each op keeps folding onto the running name.
    r_chain = select(df, col("MixedCase") |> suffix("_A") |> to_lowercase |> suffix("_B"))
    @test Tables.columnnames(r_chain) == (:mixedcase_a_B,)

    # to_lowercase then alias then to_uppercase: `alias` hard-overrides the running name (not
    # just adding to it, like prefix/suffix/case do), and the following to_uppercase then folds
    # onto *that* override, not back onto the pre-alias "mixedcase".
    r_lower_alias_upper = select(df, col("MixedCase") |> to_lowercase |> alias("z") |> to_uppercase)
    @test Tables.columnnames(r_lower_alias_upper) == (:Z,)

    # keep_name after to_lowercase: reverts all the way back to the true original root
    # "MixedCase", unlike prefix/suffix/to_lowercase/to_uppercase chained after each other (which
    # never see back past their immediate predecessor).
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

# py-polars: operations/namespaces/test_name.py::test_name_update_all, ::test_name_map_chain_21164,
# ::test_when_then_keep_map_13858, ::test_keep_name_struct_field_23669
@testset "renaming after binary expressions, wildcards, when/then and struct fields" begin
    u = filter(DataFrame((; col1 = UInt32[1], col2 = [1.0], other = UInt64[1])), lit(false))
    # upstream uses `append`; `+` gives the same names and supertypes
    r = select(
        u, col("col2") + col("other"), keep_name(col("col1") + col("other")),
        prefix(col("col1") + col("other"), "prefix_"), suffix(col("col1") + col("other"), "_suffix"),
    )
    @test names(r) == ["col2", "col1", "prefix_col1", "col1_suffix"]
    @test [eltype(r[n]) for n in names(r)] == [Float64, UInt64, UInt64, UInt64]

    every = Selectors.as_expr(Selectors.all())
    r = select(DataFrame((; MyCol = [0, 1, 2])), suffix(to_lowercase(every), "_suffix"))
    @test names(r) == ["mycol_suffix"] && collect(r[:mycol_suffix]) == [0, 1, 2]

    ab = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    r = with_columns(ab, suffix(keep_name(when(lit(true), int_range(0, 3), every)), "_other"))
    @test names(r) == ["a", "b", "a_other", "b_other"]
    @test collect(r[:a_other]) == collect(r[:b_other]) == [0, 1, 2]
    @test collect(r[:a]) == [1, 2, 3] && collect(r[:b]) == [4, 5, 6]

    fb = DataFrame((; foo = [(; x = 1)], bar = [(; x = 2)]))
    r = select(fb, keep_name(Structs.field_by_name(every, "x")))
    @test names(r) == ["foo", "bar"]
    @test collect(r[:foo]) == [1] && collect(r[:bar]) == [2]
end
