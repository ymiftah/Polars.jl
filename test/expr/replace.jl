# py-polars takes a `dict` or a list for `old`/`new`; here they are vectors.
# py-polars: operations/test_replace.py::test_replace_str_to_str
@testset "replace: strings" begin
    old = ["CA", "DE", "FR", missing]
    new = ["Canada", "Germany", "France", "Not specified"]
    df = DataFrame((; c = ["FR", missing, "ES", "DE"]))
    expected = ["France", "Not specified", "ES", "Germany"]
    @test collect(select(df, replace(col("c"), lit(old), lit(new)))[:c]) == expected
end

# py-polars: operations/test_replace.py::test_replace_old_new, ::test_replace_old_new_many_to_one
# py-polars: operations/test_replace.py::test_replace_old_new_mismatched_lengths
# py-polars: operations/test_replace.py::test_replace_fast_path_one_to_one
# py-polars: operations/test_replace.py::test_replace_fast_path_one_null_to_one
# py-polars: operations/test_replace.py::test_replace_fast_path_many_with_null_to_one
# py-polars: operations/test_replace.py::test_replace_fast_path_many_to_one
@testset "replace: one value, many to one" begin
    run(values, old, new) = collect(collect(select(lazy(DataFrame((; a = values))), replace(col("a"), old, new)))[:a])
    @test run([1, 2, 2, 3], 2, 9) == [1, 9, 9, 3]
    @test run([1, 2, 2, 3], [2, 3], 9) == [1, 9, 9, 9]
    @test run([1, missing], missing, 100) == [1, 100]
    @test_throws PolarsError run([1, 2, 2, 3, 4], [2, 3, 4], [8, 9])
    @test run([1, 2, 3, 2, 3], [1, 2], [100, 100]) == [100, 100, 3, 100, 3]
end

# py-polars: operations/test_replace_strict.py::test_replace_strict_incomplete_mapping
# py-polars: operations/test_replace_strict.py::test_replace_strict_incomplete_mapping_null_raises
# py-polars: operations/test_replace_strict.py::test_replace_strict_mapping_null_not_specified
# py-polars: operations/test_replace_strict.py::test_replace_strict_mapping_null_specified
# py-polars: operations/test_replace_strict.py::test_replace_strict_mapping_null_with_default
@testset "replace_strict: nulls" begin
    run(values, args...; kw...) = collect(
        collect(select(lazy(DataFrame((; a = values))), replace_strict(col("a"), args...; kw...)))[:a]
    )
    @test_throws PolarsError run([1, 2, 2, 3], [2, 3], [200, 300])
    a = [1, 2, 2, missing, missing]
    @test isequal(run(a, [1, 2], [10, 20]), [10, 20, 20, missing, missing])
    @test run(a, [1, 2, missing], [10, 20, 0]) == [10, 20, 20, 0, 0]
    @test run(a, 1, 10; default = 0) == [10, 0, 0, 0, 0]
end

# py-polars: operations/test_replace_strict.py::test_replace_strict_fast_path_many_to_one_default
@testset "replace_strict: many to one with a default" begin
    lf = lazy(DataFrame((; a = [1, 2, 2, 3])))
    r = collect(select(lf, replace_strict(col("a"), [2, 3], 100; default = -1)))
    @test collect(r[:a]) == [-1, 100, 100, 100]
    @test eltype(r[:a]) == Int32
end

# py-polars: operations/test_replace_strict.py::test_replace_strict_str_to_str_default_self
# py-polars: operations/test_replace_strict.py::test_replace_strict_str_to_str_default_null
@testset "replace_strict: strings with a default" begin
    old = ["CA", "DE", "FR", missing]
    new = ["Canada", "Germany", "France", "Not specified"]
    df = DataFrame((; c = ["FR", missing, "ES", "DE"]))
    run(df, default) = collect(select(df, replace_strict(col("c"), old, new; default))[:c])
    @test run(df, col("c")) == ["France", "Not specified", "ES", "Germany"]
    @test isequal(run(df, missing), ["France", "Not specified", missing, "Germany"])
end

# py-polars: operations/test_replace.py::test_replace_mapping, ::test_replace_empty_mapping,
# operations/test_replace_strict.py::test_replace_strict_mapping
@testset "replace with pairs or a dictionary" begin
    df = DataFrame((; g = ["x", "y", missing, "x"], n = [1, 2, 3, 1]))
    values(e) = values_of(df, e)
    for mapping in (("x" => "X", "y" => "Y"), (Dict("x" => "X", "y" => "Y"),))
        @test isequal(values(replace(col("g"), mapping...)), ["X", "Y", missing, "X"])
        @test values(replace_strict(col("g"), mapping...; default = "?")) == ["X", "Y", "?", "X"]
        @test values(col("g") |> replace_strict(mapping...; default = "?")) == ["X", "Y", "?", "X"]
    end
    @test isequal(values(replace(col("g"), "x" => missing, missing => "none")), [missing, "y", "none", missing])
    @test values(replace(Selectors.by_name("n"), 1 => 10)) == [10, 2, 3, 10]
    @test values(replace(col("n"), Dict{Int, Int}())) == [1, 2, 3, 1]
    @test values(replace_strict(col("n"), 1 => "one", 2 => "two", 3 => "three")) == ["one", "two", "three", "one"]
    @test_throws PolarsError values(replace_strict(col("n"), Dict(1 => "one")))
    @test_throws ArgumentError replace_strict(col("n"), Dict{Int, Int}())
end

@testset "replace_strict: lists, structs and bytes" begin
    # the results of Python
    df = DataFrame((; g = ["a", "b", "a"], l = [[1, 2], [3], missing]))
    @test values_of(df, replace_strict(col("g"), "a" => [1, 2], "b" => [3])) == [[1, 2], [3], [1, 2]]
    @test values_of(df, replace_strict(col("g"), ["a", "b"], [[1, 2], [3]])) == [[1, 2], [3], [1, 2]]
    @test values_of(df, replace_strict(col("l"), [1, 2] => 1, [3] => 2; default = 0)) == [1, 2, 0]
    @test isequal(values_of(df, replace_strict(col("l"), [[1, 2], [3]], [[9], [8]]; default = missing)), [[9], [8], missing])
    @test values_of(df, replace_strict(col("g"), "a" => (p = 1,), "b" => (p = 2,))) == [(p = 1,), (p = 2,), (p = 1,)]
    @test values_of(df, replace_strict(col("g"), "a" => b"x", "b" => b"y")) == [b"x", b"y", b"x"]
    @test isequal(values_of(df, Polars.replace(col("l"), [1, 2] => [9])), [[9], [3], missing])
end
