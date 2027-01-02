@testset "empty/edge cases" begin
    df = DataFrame((; x = [1, 2, 3], g = ["a", "b", "c"]))

    # filter producing zero rows keeps the column count and allows column access
    empty_df = filter(df, col("x") > 100)
    @test size(empty_df) == (0, 2)
    @test empty_df[:x] == Int[]
    @test empty_df[:g] == String[]

    # selecting zero expressions
    zero_col = select(df, Polars.Expr[])
    @test size(zero_col) == (0, 0)
end

# py-polars: operations/test_empty.py::test_empty_sort_by_args
@testset "sorting by an empty list of columns" begin
    df = DataFrame((; x = [2, 1, 3]))
    for none in (String[], Polars.Expr[])
        @test collect(select(df, sort_by(col("x"), none))[:x]) == [2, 1, 3]
        @test collect(sort(df, none)[:x]) == [2, 1, 3]
    end
end

# py-polars: operations/test_empty.py::test_empty_df_set_operations, ::test_empty_set_intersection, ::test_empty_set_difference, ::test_empty_set_union, ::test_empty_set_symmetric_difference
@testset "set operations on empty lists and frames" begin
    operations = (Lists.set_intersection, Lists.union, Lists.set_difference, Lists.set_symmetric_difference)

    full = UInt32[1, 2, 3]
    none = UInt32[]
    df = DataFrame((; full = [full], empty = [none]))
    for (operation, full_empty, empty_full) in (
            (Lists.set_intersection, none, none), (Lists.set_difference, full, none),
            (Lists.union, full, full), (Lists.set_symmetric_difference, full, full),
        )
        for (a, b, expected) in (("full", "empty", full_empty), ("empty", "full", empty_full))
            out = select(df, alias(operation(col(a), col(b)), "r"))[:r]
            @test collect(out) == [expected] && nonmissingtype(eltype(eltype(out))) == UInt32
        end
    end
end

# py-polars: operations/test_empty.py::test_empty_is_in, ::test_empty_to_empty, ::test_empty_list_15523,
# ::test_empty_input_expansion
@testset "empty lists, empty frames and empty inputs" begin
    @test collect(select(DataFrame((; a = [1, 2, 3])), is_in(col("a"), Int[]))[:a]) == [false, false, false]

    @test size(drop_nulls(DataFrame(NamedTuple()))) == (0, 0)
    @test size(unique(DataFrame(NamedTuple()))) == (0, 0)

    for values in ([["a"], String[]], [String[], ["a"]], [["a"], []], [[], ["a"]])
        s = Series("", values)
        @test nonmissingtype(eltype(eltype(s))) == String
        @test collect(s) == values
    end

    df = DataFrame((; A = [1], B = [2]))
    @test_throws PolarsError with_columns(select(df, "A", "B"), sort_by(col("B"), as_struct(exclude("A", "B"))))
end

# py-polars: 2.0, "Preserve the height of frames without columns"
@testset "frames without columns keep their height" begin
    df = DataFrame(; height = 3)
    @test size(df) == (3, 0)
    @test size(drop(DataFrame((; a = [1, 2, 3])), "a")) == (3, 0)
    @test size(DataFrame(; height = [3])) == (1, 1) # a column of this name
    for f in (reverse, shift, interpolate, unique, x -> fill_null(x, 0), to_dummies, x -> filter(x, lit(true)))
        @test size(f(df), 2) == 0 && size(f(df), 1) == (f === unique ? 1 : 3)
    end
    for f in (sum, max, min, mean, median, std, var, count, null_count, x -> quantile(x, 0.5))
        @test size(f(df)) == (1, 0)
        @test size(collect(f(lazy(df)))) == (1, 0)
    end
    @test size(gather_every(df, 2)) == (2, 0)
    @test size(with_row_index(df)) == (3, 1)
    @test size(concat([df, df])) == (6, 0)
    @test collect(is_duplicated(df)) == [true, true, true]
    @test collect(is_unique(df)) == [false, false, false]
    @test collect(is_unique(head(df, 1))) == [true]
    @test size(with_columns(df, lit(1))) == (3, 1)
    # the plan has no trace of the column that keeps the height
    @test !occursin("HEIGHT", explain(sum(lazy(DataFrame((; a = [1]))))))
end
