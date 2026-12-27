# Ported from py-polars operations/test_is_in.py. `is_in` has no `nulls_equal` keyword (py-polars'
# default is `false`); a `true` case is written as `Lists.contains(..; nulls_equal = true)`.

_in_values(df, e) = collect(select(df, alias(e, "r"))[:r])
_is_in(df, set) = _in_values(df, is_in(col("a"), set))
_is_in_nulls_equal(df, set) = _in_values(df, Lists.contains(implode(lit(set)), col("a"); nulls_equal = true))
_categorical(v) = select(DataFrame((; a = v)), cast_categorical(col("a")))

# py-polars: operations/test_is_in.py::test_struct_logical_is_in
@testset "is_in of structs with a Date field" begin
    days(a, b) = collect(a:Day(1):b)
    df = DataFrame(
        (;
            x = days(Date(2022, 1, 1), Date(2022, 1, 7)), y = [0, 4, 6, 2, 3, 4, 5],
            x2 = days(Date(2022, 1, 3), Date(2022, 1, 9)), y2 = [6, 2, 3, 4, 5, 0, 1],
        )
    )
    others = implode(as_struct(alias(col("x2"), "x"), alias(col("y2"), "y")))
    @test _in_values(df, is_in(as_struct(col("x"), col("y")), others)) == [false, false, true, true, true, true, true]
end

# py-polars: operations/test_is_in.py::test_struct_logical_is_in_nonullpropagate
@testset "is_in of structs with null rows" begin
    frame(x, y) = select(
        DataFrame((; x = Union{Missing, Date}[x...], y = Union{Missing, Int}[y...])),
        alias(as_struct(col("x"), col("y")), "a"),
    )
    s1 = frame([Date(2022, 1, 1), Date(2022, 1, 2), Date(2022, 1, 3), missing], [0, 4, 6, missing])
    s2 = frame([Date(2022, 2, 1), Date(2022, 1, 2), Date(2022, 2, 3), missing], [6, 4, 3, missing])
    repeat_first(df) = concat([df, head(df, 1)])
    null_appended(df) = select(df, extend_constant(col("a"), missing, 1))
    for (left, right, expected, nulls_equal) in (
            (repeat_first(s1), null_appended(s2), [false, true, false, true, false], [false, true, false, true, false]),
            (null_appended(s1), repeat_first(s2), [false, true, false, true, missing], [false, true, false, true, false]),
            (null_appended(s1), null_appended(s2), [false, true, false, true, missing], [false, true, false, true, true]),
        )
        set = implode(lit(right["a"]))
        @test isequal(_in_values(left, is_in(col("a"), set)), expected)
        @test _in_values(left, Lists.contains(set, col("a"); nulls_equal = true)) == nulls_equal
    end
end

# py-polars: operations/test_is_in.py::test_is_in_bool, ::test_is_in_bool_11216, ::test_is_in_boolean, ::test_null_propagate_all_paths, ::test_null_propagate_all_paths_cat
@testset "is_in with nulls on either side" begin
    b = DataFrame((; a = [true, false, missing]))
    @test isequal(_is_in(b, [true, missing]), [true, false, missing])
    @test _is_in_nulls_equal(b, [true, missing]) == [true, false, true]
    @test _is_in(DataFrame((; a = [false])), [false, missing]) == [true]
    for (values, set, expected, nulls_equal) in (
            ([true, false], [true, false], [true, true], [true, true]),
            ([true, missing], [false, false], [false, missing], [false, false]),
            ([true, false], [true, missing], [true, false], [true, false]),
            ([true, false, missing], [true, missing], [true, false, missing], [true, false, true]),
        )
        df = DataFrame((; a = values))
        @test isequal(_is_in(df, set), expected)
        @test _is_in_nulls_equal(df, set) == nulls_equal
    end

    for (values, set, frame) in (
                ([1, 2, 3], [1, 3, 8], v -> DataFrame((; a = v))),
                (["1", "2", "3"], ["1", "3", "8"], v -> DataFrame((; a = v))),
                (["1", "2", "3"], ["1", "3", "8"], _categorical),
            ), left_null in (false, true), right_null in (false, true)
        null_last(v) = [v[1:2]; missing]
        df = frame(left_null ? null_last(values) : values)
        rhs = right_null ? null_last(set) : set
        last_value = left_null ? missing : true
        @test isequal(_is_in(df, rhs), [true, false, last_value])
        @test _is_in_nulls_equal(df, rhs) == [true, false, left_null ? right_null : true]
    end
end

# py-polars: operations/test_is_in.py::test_is_in_empty_list_4559, ::test_is_in_empty_list_4639, ::test_is_in_null, ::test_is_in_null_series
@testset "is_in with an empty or all-null side" begin
    a = DataFrame((; a = ["a"]))
    @test _is_in(a, String[]) == [false]
    @test _is_in_nulls_equal(a, String[]) == [false]

    ints = DataFrame((; a = [1, missing]))
    out = with_columns(ints, alias(is_in(col("a"), Int[]), "a_in_list"))
    @test isequal(collect(out[:a]), [1, missing])
    @test isequal(collect(out[:a_in_list]), [false, missing])

    nulls = DataFrame((; a = [missing, missing]))
    @test isequal(_is_in(nulls, [1, 2]), [missing, missing])
    @test _is_in_nulls_equal(nulls, [1, 2]) == [false, false]
    @test isequal(_is_in(nulls, [missing, missing]), [missing, missing])
    @test _is_in_nulls_equal(nulls, [missing, missing]) == [true, true]

    s = DataFrame((; a = ["a", "b", missing]))
    @test isequal(_is_in(s, [missing]), [false, false, missing])
    @test _is_in_nulls_equal(s, [missing]) == [false, false, true]
end

# py-polars: operations/test_is_in.py::test_is_in_struct, ::test_is_in_null_prop
@testset "is_in of structs, and of null values" begin
    s(a, b) = (; a, b)
    df = DataFrame(
        (; struct_elem = [s(1, 11), s(1, 90)], struct_list = [[s(1, 11), s(2, 12), s(3, 13)], [s(3, 3)]])
    )
    out = filter(df, is_in(col("struct_elem"), col("struct_list")))
    @test collect(out[:struct_elem]) == [s(1, 11)]
    @test collect(out[:struct_list]) == [[s(1, 11), s(2, 12), s(3, 13)]]

    @test isequal(_is_in(DataFrame((; a = Union{Missing, Float32}[missing])), [42]), [missing])
    for T in (Float32, Bool)
        structs = DataFrame((; a = Union{Missing, @NamedTuple{a::Union{Missing, T}}}[(a = missing,), missing], b = [42, 42]))
        set = implode(as_struct(alias(cast(col("b"), T), "a")))
        @test isequal(_is_in(structs, set), [false, missing])
    end
end

# py-polars: operations/test_is_in.py::test_is_in_9070, ::test_is_in_large_uint64_21966
@testset "is_in compares numbers of different types exactly" begin
    frame(v) = DataFrame((; a = v))
    @test _is_in(frame([1]), [1.99]) == [false]
    big = UInt64(2)^53
    @test _is_in(frame(UInt64[58830407606777880]), UInt64[58830407606777883]) == [false]
    @test _is_in(frame(UInt64[58830407606777880]), UInt64[58830407606777880]) == [true]
    @test _is_in(frame([big, big + 1, big + 2]), [big]) == [true, false, false]
    @test _is_in(frame([big, big + 1, big + 2]), [big + 1]) == [false, true, false]
    v = 2^53 + 1000
    for (left, right) in ((UInt64, Int64), (Int64, UInt64))
        @test _is_in(frame([left(v)]), [right(v)]) == [true]
        @test _is_in(frame([left(v)]), [right(v + 1)]) == [false]
    end
    @test _is_in(frame(UInt64[100]), [-1, 100, 200]) == [true]
    @test _is_in(frame(UInt64[100]), [-1, 99, 200]) == [false]
    @test _is_in(frame(UInt32[100, 200]), Int32[100, 300]) == [true, false]
    @test _is_in(frame(Int16[100, 200]), UInt16[100, 300]) == [true, false]
    @test _is_in(frame([typemax(UInt64)]), [typemax(UInt64)]) == [true]
    @test _is_in(frame([typemax(UInt64)]), [typemax(UInt64) - 1]) == [false]
end

# py-polars: operations/test_is_in.py::test_is_in_float_list_10764, ::test_is_in_df, ::test_is_in_float, ::test_is_in_int_range, ::test_is_in_date_range, ::test_is_in_with_wildcard_13809
@testset "is_in: list column, floats, ranges, wildcard" begin
    df = DataFrame((; lst = [[1.0, 2.0, 3.0, 4.0, 5.0], [3.14, 5.28]], n = [3.0, 2.0]))
    @test _in_values(df, is_in(col("n"), col("lst"))) == [true, false]
    @test _is_in(DataFrame((; a = [1, 2, 3])), [1, 2]) == [true, true, false]
    for T in (Float32, Float64)
        @test _is_in(DataFrame((; a = T[NaN, 0])), T[-0.0, -NaN]) == [true, true]
    end
    one_row = DataFrame((; z = [1]))
    @test _in_values(one_row, is_in(int_range(0, 3), [1, 2])) == [false, true, true]
    days = date_range(Date(2023, 1, 1), Date(2023, 1, 3))
    @test _in_values(one_row, is_in(days, [Date(2023, 1, 2), Date(2023, 1, 3)])) == [false, true, true]
    out = select(DataFrame((; A = ["B"])), is_in(col("*"), ["C"]))
    @test Tables.columnnames(out) == (:A,) && collect(out[:A]) == [false]
end

# py-polars: operations/test_is_in.py::test_is_in_series, ::test_is_in_invalid_shape, ::test_is_in_list_rhs, ::test_is_in_collection
@testset "is_in: the forms of the right side" begin
    s = DataFrame((; a = ["a", "b", "c"]))
    @test _is_in(s, ["a", "b"]) == [true, true, false]
    @test _is_in(s, String[]) == [false, false, false]
    @test _is_in(s, ["x", "y", "z"]) == [false, false, false]
    df = DataFrame((; a = [1.0, 2.0], b = [1, 4], c = ["e", "d"]))
    @test _in_values(df, is_in(col("a"), col("b"))) == [true, false]
    @test _in_values(df, is_in(col("b"), Int[])) == [false, false]
    @test_throws PolarsError select(df, is_in(col("b"), ["x", "x"]))
    a = DataFrame((; a = [1, 2]))
    b = DataFrame((; b = [1, 3]))
    @test _in_values(b, is_in(col("b"), implode(lit(a[:a])))) == [true, false]
    @test collect(a[:a]) == [1, 2]

    @test_throws PolarsError select(DataFrame((; a = [1, 2, 3])), is_in(col("a"), [Int[], Int[]]))

    lists = DataFrame(
        (; a = [1, 2, 3, 4, 5], b = Union{Missing, Vector{Union{Missing, Int}}}[[1], [2, 9], [missing], missing, missing])
    )
    @test isequal(_in_values(lists, is_in(col("a"), col("b"))), [true, true, false, missing, missing])

    people = DataFrame((; lbl = ["aa", "bb", "cc", "dd", "ee"], val = [0, 1, 2, 3, 4]))
    for values in ([3, 2, 1], Set([3, 2, 1]), Series("x", [3, 2, 1]))
        @test collect(filter(people, is_in(col("val"), values))[:lbl]) == ["bb", "cc", "dd"]
        @test collect(filter(people, col("val") |> is_in(values))[:lbl]) == ["bb", "cc", "dd"]
    end
end

# py-polars: operations/test_is_in.py::test_is_in_boolean_list, ::test_is_in_expr_list_series, ::test_is_in_expr_list_series_nonullpropagate
@testset "is_in of a column in a list column" begin
    bools = DataFrame(
        (;
            a = [true, false, missing, missing, missing],
            b = [[true, false], [true, true], [missing, true], [false, true], [true, true]],
        )
    )
    expected = [true, false, missing, missing, missing]
    @test isequal(_in_values(bools, is_in(col("a"), col("b"))), expected)
    @test isequal(_in_values(with_columns(bools, Lists.to_array(col("b"), 2)), is_in(col("a"), col("b"))), expected)
    @test _in_values(bools, Lists.contains(col("b"), col("a"); nulls_equal = true)) == [true, false, true, false, false]

    for (a, b, matches) in (
            ([1, 2], [[1.0, 2.5], [3.0, 4.0]], [true, false]),
            ([2.5, 3.0], [[1, 2], [3, 4]], [false, true]),
            ([missing, missing], [[1, 2], [3, 4]], [missing, missing]),
        )
        @test isequal(_in_values(DataFrame((; a, b)), is_in(col("a"), col("b"))), matches)
    end
    for a in (["1", "2"], [Date(2024, 1, 1), missing])
        df = DataFrame((; a, b = [[1, 2], [3, 4]]))
        @test_throws PolarsError select(df, is_in(col("a"), col("b")))
    end
    for (a, b, matches) in (
            ([1, missing], [[1.0, 2.5, 4.0], [3.0, 4.0, 5.0]], [true, false]),
            ([1, missing], [[0.0, 2.5, missing], [3.0, 4.0, missing]], [false, true]),
            ([missing, missing], [[1, 2], [3, 4]], [false, false]),
            ([missing, missing], [[1, 2], [3, missing]], [false, true]),
        )
        @test _in_values(DataFrame((; a, b)), Lists.contains(col("b"), col("a"); nulls_equal = true)) == matches
    end
end

# py-polars: operations/test_is_in.py::test_cat_is_in_series, ::test_cat_is_in_series_non_existent, ::test_cat_is_in_with_lit_str, ::test_cat_is_in_with_lit_str_non_existent, ::test_cat_is_in_with_lit_str_cache_setup, ::test_cat_is_in_from_str
@testset "is_in of a Categorical" begin
    s = _categorical(["a", "b", "c", missing])
    for (values, expected) in (
                (["b", "c"], [false, true, true]), (["a", "d", "e"], [true, false, false]),
                (["b"], [false, true, false]), (["d"], [false, false, false]),
            ), set in (implode(lit(_categorical(values)[:a])), implode(lit(values)))
        @test isequal(_in_values(s, is_in(col("a"), set)), [expected; missing])
        @test _in_values(s, Lists.contains(set, col("a"); nulls_equal = true)) == [expected; false]
    end
    _categorical(["c", "b", "a"])
    for v in ("a", "b", "c")
        @test _is_in(_categorical([v]), [v]) == [true]
    end
    set = implode(lit(_categorical(["c", "c", "b"])[:a]))
    @test _in_values(DataFrame((; a = ["a", "d", "b"])), is_in(col("a"), set)) == [false, false, true]
end

# py-polars: operations/test_is_in.py::test_cat_list_is_in_from_cat, ::test_cat_list_is_in_from_cat_single, ::test_cat_list_is_in_from_str, ::test_cat_list_is_in_from_single_str
@testset "Lists.contains on lists of Categorical" begin
    S = Vector{Union{Missing, String}}
    df = select(
        DataFrame(
            (;
                li = [S(["a", "b"]), S(["a", "b"]), S(["a", missing]), S(["a", "c"]), S(["a"])],
                x = ["c", "a", missing, missing, "d"],
            )
        ),
        Lists.apply(col("li"), cast_categorical(element())), col("x"),
    )
    expected = [false, true, true, false, false]
    for needle in (cast_categorical(col("x")), col("x"))
        @test _in_values(df, Lists.contains(col("li"), needle)) == expected
    end

    lists = select(
        DataFrame((; li = Union{Missing, S}[S(["a", "b"]), S(["a", "c"]), S(["a", missing]), missing, S(["b"])])),
        Lists.apply(col("li"), cast_categorical(element())),
    )
    for (val, expected) in (
            ("b", [true, false, false, missing, true]),
            (missing, [false, false, true, missing, false]),
            ("e", [false, false, false, missing, false]),
        )
        str = cast(lit(val), String)
        for needle in (cast_categorical(str), str)
            @test isequal(_in_values(lists, Lists.contains(col("li"), needle)), expected)
        end
    end
end

# py-polars: operations/test_is_in.py::test_is_in_decimal
@testset "is_in of a Decimal" begin
    decimals(v) = select(DataFrame((; a = v)), cast_decimal(col("a"), 2, 1))
    df = decimals(["0.0", "0.2", "0.1"])
    @test _is_in(df, [0.0, 0.1]) == [true, false, true]
    @test _in_values(df, is_in(col("a"), implode(cast_decimal(lit(["0.0", "0.1"]), 2, 1)))) == [true, false, true]
    @test _is_in(df, [1, 0, 2]) == [true, false, false]
    nulls = decimals(["0.0", "0.2", missing])
    @test isequal(_is_in(nulls, [0.0, 0.1, missing]), [true, false, missing])
    @test _is_in_nulls_equal(nulls, [0.0, 0.1, missing]) == [true, false, true]
    @test isequal(_is_in(nulls, [0.0, 0.1]), [true, false, missing])
    @test _is_in_nulls_equal(nulls, [0.0, 0.1]) == [true, false, false]
end
