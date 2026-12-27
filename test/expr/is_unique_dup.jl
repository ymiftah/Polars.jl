@testset "is_duplicated / is_unique" begin
    df = DataFrame((; x = [1, 2, 2, 3, 3, 3]))

    r = select(df, alias(is_duplicated(col("x")), "dup"), alias(is_unique(col("x")), "uniq"))
    @test r[:dup] == [false, true, true, true, true, true]
    @test r[:uniq] == [true, false, false, false, false, false]

    # inspecting duplicates before deciding how to handle them (complements frame-level unique)
    dup_rows = filter(df, is_duplicated(col("x")))
    @test dup_rows[:x] == [2, 2, 3, 3, 3]
end

@testset "is_first_distinct / is_last_distinct (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; x = [1, 1, 2, 2, 3]))

    r = select(df, alias(is_first_distinct(col("x")), "first"), alias(is_last_distinct(col("x")), "last"))
    @test collect(r[:first]) == [true, false, true, false, true]
    @test collect(r[:last]) == [false, true, false, true, true]

    # a value with a single occurrence is both first and last
    df_single = DataFrame((; x = [1, 2, 1]))
    r_single = select(df_single, alias(is_first_distinct(col("x")), "first"), alias(is_last_distinct(col("x")), "last"))
    @test collect(r_single[:first]) == [true, true, false]
    @test collect(r_single[:last]) == [false, true, true]
end

@testset "is_unique / is_duplicated / n_unique on empty and all-null input (py-polars test_is_unique_null / test_is_duplicated_null / test_n_unique_null)" begin
    df_empty = DataFrame((; x = Union{Missing, Int}[]))
    @test isempty(collect(select(df_empty, alias(is_unique(col("x")), "u"))[:u]))
    @test isempty(collect(select(df_empty, alias(is_duplicated(col("x")), "d"))[:d]))
    @test only(select(df_empty, alias(n_unique(col("x")), "n"))[:n]) == 0

    df_one_null = DataFrame((; x = Union{Missing, Int}[missing]))
    @test collect(select(df_one_null, alias(is_unique(col("x")), "u"))[:u]) == [true]
    @test collect(select(df_one_null, alias(is_duplicated(col("x")), "d"))[:d]) == [false]
    @test only(select(df_one_null, alias(n_unique(col("x")), "n"))[:n]) == 1

    df_all_null = DataFrame((; x = Union{Missing, Int}[missing, missing, missing]))
    @test collect(select(df_all_null, alias(is_unique(col("x")), "u"))[:u]) == [false, false, false]
    @test collect(select(df_all_null, alias(is_duplicated(col("x")), "d"))[:d]) == [true, true, true]
    @test only(select(df_all_null, alias(n_unique(col("x")), "n"))[:n]) == 1
end

# py-polars: operations/test_is_first_last_distinct.py::test_is_first_distinct,
# ::test_is_first_distinct_bool_bit_chunk_index_calc, ::test_is_first_distinct_struct
@testset "is_first_distinct of integers, 64 Bools and a struct" begin
    r = select(DataFrame((; a = [4, 1, 4])), is_first_distinct(col("a")))
    @test collect(r[:a]) == [true, true, false]

    m = missing
    for (a, expected) in (
            (vcat(true, fill(false, 63)), [0, 1]), (vcat(false, fill(true, 63)), [0, 1]),
            (vcat([true, true, false, false], fill(m, 60)), [0, 2, 4]),
            (vcat([false, false, m, m], fill(true, 60)), [0, 2, 4]),
        )
        r = filter(DataFrame((; a, i = 0:63)), is_first_distinct(col("a")))
        @test collect(r[:i]) == expected
    end

    df = DataFrame((; a = [1, 2, 3, 2, m, 2, 1], b = [0, 2, 3, 2, m, 2, 0]))
    r = select(df, alias(is_first_distinct(as_struct(col("a"), col("b"))), "a"))
    @test collect(r[:a]) == [true, true, true, false, true, false, false]
end

# py-polars: operations/test_is_first_last_distinct.py::test_is_first_last_distinct_list,
# ::test_is_first_last_distinct_list_inner_nested
@testset "is_first_distinct / is_last_distinct of list columns" begin
    m = missing
    for a in (
            [[1, 2], [3], [1, 2], [4, m], [4, m], Int[], Int[]],
            [[true, m], [true], [true, m], [false], [false], Bool[], Bool[]],
            [[b"1", b"2"], [b"3"], [b"1", b"2"], [b"4", m], [b"4", m], [], []],
            [["a", "b"], ["&"], ["a", "b"], ["...", m], ["...", m], String[], String[]],
            [
                [Date(2000, 10, 1), Date(2001, 1, 30)], [Date(1949, 10, 1)], [Date(2000, 10, 1), Date(2001, 1, 30)],
                [Date(1998, 7, 1), m], [Date(1998, 7, 1), m], Date[], Date[],
            ],
        )
        q = select(
            lazy(DataFrame((; a))), alias(is_first_distinct(col("a")), "first"), alias(is_last_distinct(col("a")), "last")
        )
        r = collect(q)
        @test collect(r[:first]) == [true, true, false, true, false, true, false]
        @test collect(r[:last]) == [false, true, true, false, true, false, true]
    end

    nested = lazy(DataFrame((; a = [[[1, 2]], [[1, 2]]])))
    for f in (is_first_distinct, is_last_distinct)
        q = select(nested, f(col("a")))
        @test_throws PolarsError collect(q)
    end
end

# py-polars: operations/test_is_first_last_distinct.py::test_is_first_distinct_various,
# ::test_is_last_distinct, ::test_is_first_last_distinct_all_null
@testset "is_first_distinct / is_last_distinct with missing values, per dtype" begin
    m = missing
    flags(a) = select(DataFrame((; a)), alias(is_first_distinct(col("a")), "f"), alias(is_last_distinct(col("a")), "l"))
    usual_first = [true, false, true, true, false, true, false]
    usual_last = [false, true, false, true, true, false, true]
    s(x, y) = (; x, y)
    for (a, first_flags, last_flags) in (
            ([1, 1, m, 2, m, 3, 3], usual_first, usual_last),
            (["x", "x", m, "y", m, "z", "z"], usual_first, usual_last),
            (
                [true, true, m, false, m, false, false], [true, false, true, true, false, false, false],
                [false, true, false, false, true, false, true],
            ),
            ([s(1, 2), s(1, 2), m, s(2, 1), m, s(3, 2), s(3, 2)], usual_first, usual_last),
            ([[1, 2], [1, 2], m, [2, 3], m, [3, 4], [3, 4]], usual_first, usual_last),
        )
        r = flags(a)
        @test collect(r[:f]) == first_flags
        @test collect(r[:l]) == last_flags
    end
    for T in (Int32, String, Bool, Vector{Int32})
        r = flags(Union{Missing, T}[m, m, m])
        @test collect(r[:f]) == [true, false, false]
        @test collect(r[:l]) == [false, false, true]
    end
end

_flags(a, f) = collect(select(DataFrame((; a)), f(col("a")))[:a])
# three rows of three columns, as one Array column
_array_column(rows) = select(
    DataFrame((; x = first.(rows), y = getindex.(rows, 2), z = last.(rows))),
    alias(concat_arr(col("x"), col("y"), col("z")), "a"),
)

# py-polars: operations/unique/test_is_unique.py::test_is_unique_series, ::test_is_unique, ::test_is_unique2,
# ::test_is_unique_null, ::test_is_duplicated_series, ::test_is_duplicated_df, ::test_is_duplicated_lf,
# ::test_is_duplicated_null
@testset "is_unique / is_duplicated: values, rows of a frame, empty and missing" begin
    m = missing
    @test _flags([1, 2, 2, 3], is_unique) == [true, false, false, true]
    @test _flags([1, 2, 2, 3], is_duplicated) == [false, true, true, false]
    @test _flags(["a", "b", "c", "a"], is_duplicated) == [true, false, false, true]
    @test _flags(["a", "b", "c", "a"], is_unique) == [false, true, true, false]
    @test _flags([4, 1, 4], is_unique) == [false, true, false]
    r = collect(select(lazy(DataFrame((; a = [4, 1, 4]))), is_duplicated(col("a"))))
    @test collect(r[:a]) == [true, false, true]

    df = DataFrame((; foo = [1, 2, 2], bar = [6, 7, 7]))
    row = as_struct(col("*"))
    @test collect(select(df, is_unique(row))[:foo]) == [true, false, false]
    @test collect(select(df, is_duplicated(row))[:foo]) == [false, true, true]
    u = unique(df; maintain_order = true)
    @test (collect(u[:foo]), collect(u[:bar])) == ([1, 2], [6, 7])
    @test size(u, 1) == 2

    for (a, unique_flags, duplicated_flags) in
        ((Missing[], Bool[], Bool[]), ([m], [true], [false]), ([m, m, m], [false, false, false], [true, true, true]))
        @test _flags(a, is_unique) == unique_flags
        @test _flags(a, is_duplicated) == duplicated_flags
    end
end

# py-polars: operations/unique/test_is_unique.py::test_is_unique_struct, ::test_is_unique_list,
# ::test_is_unique_array
@testset "is_unique / is_duplicated of struct, list and array columns" begin
    m = missing
    structs = [(a = 1, b = 1), (a = 2, b = 1), (a = 1, b = 1)]
    @test _flags(structs, is_unique) == [false, true, false]
    @test _flags(structs, is_duplicated) == [true, false, true]

    for (a, expected) in (
            ([[0, 1], [0, 1]], [false, false]), ([[1, 2], [3, 4], [1, 2]], [false, true, false]),
            ([[1, 2], [3, 4], [5, 6]], [true, true, true]), ([[1, 2], [1, 2], [1, 2]], [false, false, false]),
            ([[1, 2], m, [1, 2], m], [false, false, false, false]), ([Int[], Int[], [1]], [false, false, true]),
            ([[[1, 2]], [[1, 2]], [[3, 4]]], [false, false, true]),
        )
        @test _flags(a, is_unique) == expected
        @test _flags(a, is_duplicated) == .!expected
    end

    for (rows, expected) in (
            ([[1, 2, 3], [4, 5, 6], [1, 2, 3]], [false, true, false]),
            ([[1, 2, 3], [4, 5, 6], [7, 8, 9]], [true, true, true]),
            ([[1, 2, 3], [1, 2, 3], [1, 2, 3]], [false, false, false]),
        )
        r = select(_array_column(rows), alias(is_unique(col("a")), "u"), alias(is_duplicated(col("a")), "d"))
        @test collect(r[:u]) == expected
        @test collect(r[:d]) == .!expected
    end
end

# py-polars: operations/unique/test_n_unique.py::test_n_unique, ::test_n_unique_subsets, ::test_n_unique_null,
# ::test_n_unique_categorical, ::test_n_unique_list_of_struct_20341, ::test_n_unique_array
@testset "n_unique per dtype and over column subsets" begin
    m = missing
    count_of(a) = only(select(DataFrame((; a)), n_unique(col("a")))[:a])
    @test count_of([11, 11, 11, 22, 22, 33, m, m, m]) == 4
    @test [count_of(a) for a in (Missing[], [m], [m, m])] == [0, 1, 1]

    # there is no frame-level n_unique: it is the height of the unique rows
    df = DataFrame(
        (;
            a = [1, 1, 2, 3, 4, 5], b = [0.5, 0.5, 1.0, 2.0, 3.0, 3.0],
            c = [true, true, true, false, true, true],
        )
    )
    @test size(unique(df), 1) == 5
    @test size(unique(select(df, "b", "c")), 1) == 4
    @test size(unique(select(df, col("c"))), 1) == 2
    keys = select(df, fld(col("a"), 2), col("c") | (col("b") >= 2))
    @test size(unique(keys), 1) == 3

    for (values, expected) in ((String[], 0), (["a", "b", "b", "c"], 3), (["a", "b", "b", m], 3))
        df = DataFrame((; a = Union{Missing, String}[values...]))
        @test only(select(df, n_unique(cast_categorical(col("a"))))[:a]) == expected
    end

    a = [[(a = 1, b = 2), (a = 10, b = 20)], [(a = 1, b = 2), (a = 10, b = 20)], [(a = 3, b = 4)]]
    @test size(unique(DataFrame((; a))), 1) == 2
    @test count_of(a) == 2

    arr = select(DataFrame((; x = [1, 2, 3, 3], y = [2, 3, 4, 4])), alias(concat_arr(col("x"), col("y")), "arr"))
    @test size(unique(arr), 1) == 3
    @test only(select(arr, n_unique(col("arr")))[:arr]) == 3
end
