@testset "unique operations on DataFrame" begin
    df = DataFrame(
        (;
            a = [1, 1, 2, 2, 3],
            b = ["x", "x", "y", "y", "z"],
            val = [10, 20, 30, 40, 50],
        )
    )

    # unique on single column with keep=:first (row order among groups is not guaranteed
    # without `maintain_order=true` -- sort before comparing; see its own testset below)
    r_first = sort(unique(df, ["a"]; keep = :first), col("a"))
    @test size(r_first) == (3, 3)
    @test r_first[:a] == [1, 2, 3]
    @test r_first[:val] == [10, 30, 50]  # first occurrence of each a value

    # unique on single column with keep=:last (row order among groups is not guaranteed
    # without `maintain_order=true` -- sort before comparing; see its own testset below)
    r_last = sort(unique(df, ["a"]; keep = :last), col("a"))
    @test size(r_last) == (3, 3)
    @test r_last[:a] == [1, 2, 3]
    @test r_last[:val] == [20, 40, 50]  # last occurrence of each a value

    # unique on multi-column subset
    r_multi = sort(unique(df, ["a", "b"]; keep = :first), col("a"))
    @test size(r_multi) == (3, 3)  # (1,x), (2,y), (3,z)
    @test r_multi[:a] == [1, 2, 3]
    @test r_multi[:b] == ["x", "y", "z"]
end

@testset "unique: maintain_order preserves original row order" begin
    df = DataFrame((; g = ["b", "a", "b", "a", "c"], val = [1, 2, 3, 4, 5]))

    # without maintain_order, order among kept rows isn't guaranteed
    r_unordered = unique(df, ["g"]; keep = :first)
    @test Set(collect(r_unordered[:g])) == Set(["a", "b", "c"])

    # with maintain_order, kept rows appear in the same relative order as their first occurrence
    r_ordered = unique(df, ["g"]; keep = :first, maintain_order = true)
    @test collect(r_ordered[:g]) == ["b", "a", "c"]
    @test collect(r_ordered[:val]) == [1, 2, 5]

    # Expr.unique: maintain_order preserves first-occurrence order too
    s_unordered = select(df, Base.unique(col("g")) |> alias("u"))
    @test Set(collect(s_unordered[:u])) == Set(["a", "b", "c"])

    s_ordered = select(df, Base.unique(col("g"); maintain_order = true) |> alias("u"))
    @test collect(s_ordered[:u]) == ["b", "a", "c"]
end

# py-polars: operations/unique/test_unique.py::test_unique_i128_24231, ::test_unique_keep_none_24260
@testset "unique rows: Int128, and keep = :none" begin
    # Int128 values have no Julia constructor path, the CSV reader infers the dtype
    path = joinpath(mktempdir(), "i128.csv")
    write(
        path, """
        a
        -170141183460469231731687303715884105728
        -85070591730234615865843651857942052864
        42535295865117307932921825928971026432
        85070591730234615865843651857942052864
        """
    )
    df = read_csv(path)
    @test only(Tables.schema(df).types) <: Union{Missing, Int128}
    @test sort(collect(unique(df)[:a])) == sort(collect(df[:a]))

    r = collect(unique(lazy(DataFrame((; a = [1, 3, 2], b = [4, 4, 6]))), "b"; keep = :none))
    @test (collect(r[:a]), collect(r[:b])) == ([2], [6])
end

# py-polars: operations/unique/test_unique.py::test_unique_with_bad_subset
@testset "unique with an unknown subset column raises" begin
    empty = DataFrame((; ID = Int[], Name = String[]))
    full = DataFrame((; ID = [1, 2, 1, 2], Name = ["foo", "bar", "baz", "baa"]))
    for df in (empty, full), subset in (["id"], ["age", "place"])
        @test_throws PolarsError unique(df, subset)
    end
end

# py-polars: operations/unique/test_unique.py::test_categorical_unique_19409,
# ::test_categorical_updated_revmap_unique_20233
@testset "unique of categorical columns" begin
    df = select(DataFrame((; x = [string(n % 50) for n in 0:126])), cast_categorical(col("x")))
    r = unique(df)
    @test size(r, 1) == 50
    @test only(null_count(r)[:x]) == 0
    @test Set(collect(r[:x])) == Set(collect(df[:x]))

    c(x) = cast_categorical(lit(x))
    s = select(DataFrame((; z = [0])), alias(when(lit(true), c("C"), lit(missing)), "a"))
    s = select(s, alias(when(lit(true), c("D"), lit(missing)), "a"))
    r = select(s, Base.unique(col("a")))
    @test collect(r[:a]) == ["D"]
    @test names(select(r, Selectors.categorical())) == ["a"]
end
