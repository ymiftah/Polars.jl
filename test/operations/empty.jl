@testset "empty/edge cases" begin
    df = DataFrame((; x = [1, 2, 3], g = ["a", "b", "c"]))

    # filter producing zero rows keeps the column count and allows column access
    empty_df = filter(df, col("x") > 100)
    @test size(empty_df) == (0, 2)
    @test empty_df[:x] == Int[]
    @test empty_df[:g] == String[]

    # group_by over zero rows
    gb_empty = group_by(lazy(empty_df), "g") |> x -> agg(x, Polars.sum(col("x"))) |> collect
    @test size(gb_empty) == (0, 2)

    # selecting zero expressions
    zero_col = select(df, Polars.Expr[])
    @test size(zero_col) == (0, 0)
end

# py-polars: operations/test_empty.py::test_empty_str_concat_lit, ::test_empty_cross_join, ::test_empty_string_replace
@testset "empty frames: string concatenation, cross join, replace" begin
    out = with_columns(DataFrame((; a = String[], b = String[])), lit("asd") + col("a"))
    @test Tables.schema(out).names == (:a, :b, :literal)
    @test Tables.schema(out).types == (String, String, String)

    out = collect(crossjoin(lazy(DataFrame((; a = Int32[]))), lazy(DataFrame((; b = Int32[])))))
    @test Tables.schema(out).names == (:a, :b) && Tables.schema(out).types == (Int32, Int32)

    for pattern in ("a", "ab"), literal in (true, false)
        replaced = select(DataFrame((; a = String[])), Strings.replace(col("a"), pattern, "b"; literal))[:a]
        @test eltype(replaced) == String && isempty(collect(replaced))
    end
end

# py-polars: operations/test_empty.py::test_empty_window_function, ::test_empty_count_window, ::test_empty_9137, ::test_empty_shift_over_16676, ::test_empty_sort_by_args
@testset "empty frames: window functions and group_by" begin
    empty = DataFrame((; KEY = String[], VAL = Float64[]))
    ratio = over(col("VAL") / sum(col("VAL")), "KEY")
    for out in (select(empty, ratio), collect(select(lazy(empty), ratio)))
        @test Tables.schema(out).names == (:VAL,) && Tables.schema(out).types == (Float64,)
        @test size(out) == (0, 1)
    end

    ids = DataFrame((; ID = String[], DESC = String[], dataset = String[]))
    out = select(ids, over(Polars.count(col("ID")), "ID", "DESC"))
    @test size(out) == (0, 1)
    @test Tables.schema(out).names == (:ID,) && Tables.schema(out).types == (UInt32,)

    df = DataFrame((; id = Float32[], value = Float32[]))
    out = collect(agg(group_by(lazy(df), "id"), mean(col("value")^2)))
    @test size(out) == (0, 2) && Tables.schema(out).types == (Float32, Float32)

    nulls = DataFrame((; a = Missing[], b = Missing[]))
    @test size(with_columns(nulls, over(shift_and_fill(col("a"), 1, 0), "b"))) == (0, 2)

    df = DataFrame((; x = [2, 1, 3]))
    for none in (String[], Polars.Expr[])
        @test collect(select(df, sort_by(col("x"), none))[:x]) == [2, 1, 3]
        @test collect(sort(df, none)[:x]) == [2, 1, 3]
    end
end

# py-polars: operations/test_empty.py::test_empty_df_set_operations, ::test_empty_set_intersection, ::test_empty_set_difference, ::test_empty_set_union, ::test_empty_set_symmetric_difference
@testset "set operations on empty lists and frames" begin
    operations = (Lists.set_intersection, Lists.union, Lists.set_difference, Lists.set_symmetric_difference)
    for T in (String, Vector{UInt8}, UInt32), operation in operations
        df = DataFrame((; list1 = Vector{T}[], list2 = Vector{T}[]))
        @test size(select(df, operation(col("list1"), col("list2")))) == (0, 1)
    end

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

# py-polars: operations/test_empty.py::test_empty_list_namespace_output_9585, ::test_empty_is_in, ::test_empty_to_empty, ::test_empty_list_cat_16405, ::test_empty_list_concat_16924, ::test_empty_list_15523, ::test_empty_input_expansion
@testset "empty lists, empty frames and empty inputs" begin
    df = DataFrame((; A = Union{Missing, Vector{String}}[missing]))
    for e in (
            Lists.sort(col("A")), Lists.unique(col("A")), Lists.head(col("A"), 5),
            Lists.tail(col("A"), 5), Lists.shift(col("A"), 1), Lists.reverse(col("A")),
        )
        out = select(df, e)
        @test Tables.schema(out).types == Tables.schema(df).types
        @test isequal(collect(out[:A]), [missing])
    end

    @test collect(select(DataFrame((; a = [1, 2, 3])), is_in(col("a"), Int[]))[:a]) == [false, false, false]

    @test size(drop_nulls(DataFrame(NamedTuple()))) == (0, 0)
    @test size(unique(DataFrame(NamedTuple()))) == (0, 0)

    cats = select(DataFrame((; cat = Vector{String}[])), Lists.apply(col("cat"), cast_categorical(element())))
    @test isempty(collect(select(cats, col("cat") == col("cat"))[:cat]))

    df = DataFrame((; a = Int16[], b = Vector{String}[]))
    out = with_columns(df, concat_list(col("b"), cast(col("a"), String)))
    @test size(out) == (0, 2) && nonmissingtype(eltype(eltype(out[:b]))) == String

    for values in ([["a"], String[]], [String[], ["a"]], [["a"], []], [[], ["a"]])
        s = Series("", values)
        @test nonmissingtype(eltype(eltype(s))) == String
        @test collect(s) == values
    end

    df = DataFrame((; A = [1], B = [2]))
    @test_throws PolarsError with_columns(select(df, "A", "B"), sort_by(col("B"), as_struct(exclude("A", "B"))))
end
