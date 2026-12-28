# `explode` (frames), `flatten` (py-polars' `Expr.explode` / `list.explode`) and `implode`.

ex_cols(df) = [collect(df[n]) for n in names(df)]
# polars' names of the dtypes of the columns
ex_dtypes(df) = [String(strip(s)) for s in split(strip(split(Polars.native_repr(df), "\n")[5], '│'), '┆')]
ex_flat(values; kw...) = collect(select(DataFrame((; a = values)), flatten(col("a"); kw...))["a"])

# py-polars: operations/test_explode.py::test_explode_multiple, ::test_explode_empty_df_3402
# py-polars: operations/test_explode.py::test_explode_empty_df_3460, ::test_explode_params
# py-polars: operations/test_explode.py::test_explode_invalid_element_count, ::test_undefined_col_15852
@testset "explode: empty and missing lists, several columns" begin
    df = DataFrame((; a = [[1, 2], [3, 4]], b = [[5, 6], [7, 8]]))
    for out in (
            explode(df, ["a", "b"]; empty_as_null = false), explode(df, "a", "b"; empty_as_null = false),
            explode(df, names(df); empty_as_null = false),
        )
        @test names(out) == ["a", "b"] && ex_cols(out) == [[1, 2, 3, 4], [5, 6, 7, 8]]
    end

    for input in (Vector{Int32}[], [Int32[]])
        out = explode(DataFrame((; a = input)), "a"; empty_as_null = true)
        @test ex_dtypes(out) == ["i32"]
        @test isequal(collect(out["a"]), fill(missing, length(input)))
    end
    df = DataFrame((; a = [[1], Int[]]))
    for out in (explode(df, "a"), explode(df, ["a"]), collect(explode(lazy(df), "a")), collect(explode(lazy(df), ["a"])))
        @test isequal(collect(out["a"]), [1, missing])
    end

    df = DataFrame((; a = Union{Missing, Vector{Int}}[[1, 2, 3], missing, [4, 5, 6], []], b = [1, 2, 3, 4]))
    for (empty_as_null, keep_nulls, a, b) in (
            (true, true, [1, 2, 3, missing, 4, 5, 6, missing], [1, 1, 1, 2, 3, 3, 3, 4]),
            (false, true, [1, 2, 3, missing, 4, 5, 6], [1, 1, 1, 2, 3, 3, 3]),
            (true, false, [1, 2, 3, 4, 5, 6, missing], [1, 1, 1, 3, 3, 3, 4]),
            (false, false, [1, 2, 3, 4, 5, 6], [1, 1, 1, 3, 3, 3]),
        )
        @test isequal(ex_cols(explode(df, "a"; empty_as_null, keep_nulls)), [a, b])
    end

    df = with_row_index(
        DataFrame((; col1 = [["X", "Y", "Z"], ["F", "G"], ["P"]], col2 = [["A", "B", "C"], ["C"], ["D", "E"]]))
    )
    @test_throws PolarsError explode(df, ["col1", "col2"]; empty_as_null = false)

    lf = lazy(DataFrame((; foo = [1])))
    @test_throws PolarsError collect(innerjoin(explode(lf, ["bar"]; empty_as_null = false), lf, "foo"))
end

# py-polars: operations/test_explode.py::test_explode_array
# py-polars: operations/namespaces/array/test_array.py::test_array_explode
@testset "explode of Array columns" begin
    df = select(DataFrame((; a = [[1, 2], [2, 3]], b = [1, 2])), Lists.to_array(col("a"), 2), col("b"))
    out = collect(explode(lazy(df), "a"; empty_as_null = false))
    @test ex_cols(out) == [[1, 2, 2, 3], [1, 1, 2, 2]]

    # `arr.explode` of py-polars is the same operation
    fixed = select(DataFrame((; a = [[1, 2, 3]])), Lists.to_array(col("a"), 3))
    @test collect(select(fixed, flatten(col("a")))["a"]) == [1, 2, 3]
end

# py-polars: operations/test_explode.py::test_explode_basic
@testset "flatten: empty_as_null and keep_nulls" begin
    V = Union{Missing, Vector{Union{Missing, Int}}}
    @test ex_flat(V[[1, 2, 3]]) == [1, 2, 3]
    @test isequal(ex_flat(V[[1, 2, 3], missing]), [1, 2, 3, missing])
    @test isequal(ex_flat(V[[1, 2, 3], []]), [1, 2, 3, missing])
    @test ex_flat(V[[1, 2, 3]]; empty_as_null = false, keep_nulls = false) == [1, 2, 3]
    @test ex_flat(V[[1, 2, 3], missing]; keep_nulls = false) == [1, 2, 3]
    @test isequal(ex_flat(V[[1, 2, 3], [missing]]; keep_nulls = false), [1, 2, 3, missing])
    @test ex_flat(V[[1, 2, 3], []]; empty_as_null = false) == [1, 2, 3]
    @test isequal(ex_flat(V[[1, 2, 3], [missing]]; empty_as_null = false), [1, 2, 3, missing])
end
