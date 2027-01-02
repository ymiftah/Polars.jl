# Array (fixed-size list) columns, `concat_arr` and `reshape`.
using TimeZones

# The values of a column, read at once and one by one.
function ar_values(df, name = first(names(df)))
    values = collect(df[name])
    @test isequal([df[name][i] for i in eachindex(df[name])], values)
    return values
end
# the rows of polars' rendering, for values that hold Arrays inside another type
ar_rows(df) = [String(strip(l, ['│', ' '])) for l in split(Polars.native_repr(df), "\n")[7:(end - 1)]]
ar_array(values, width) = select(DataFrame((; a = values)), Lists.to_array(col("a"), width))

# py-polars: datatypes/test_array.py::test_cast_list_array, ::test_cast_list_to_array
# py-polars: datatypes/test_array.py::test_create_nested_array
@testset "Lists.to_array of every inner dtype" begin
    payload = [[1, 2, 3], [4, 2, 3]]
    out = ar_array(payload, 3)
    @test first_dtype(out) == "array[i64, 3]" && ar_values(out) == payload
    @test_throws PolarsError ar_array(payload, 2)

    nulls(a, b, c) = [a, missing, [c, missing], [missing, missing]]
    for (data, inner) in (
            ([[1, 2], missing, [3, missing], [missing, missing]], "i64"),
            (nulls([true, false], false, true), "bool"),
            (nulls(Float32[1, 2], 2.0f0, 3.0f0), "f32"),
            (nulls(["a", "b"], "b", "c"), "str"),
            (
                nulls([DateTime(2021, 1, 1), DateTime(2022, 1, 1, 10, 30)], DateTime(2022), DateTime(2023, 12, 25)),
                "datetime[μs]",
            ),
            (nulls([Date(2021, 1, 1), Date(2022, 1, 15)], Date(2022), Date(2023, 12, 25)), "date"),
            (
                nulls([Millisecond(Day(10)), Millisecond(86_422_000)], Millisecond(1), Millisecond(Day(20))),
                "duration[μs]",
            ),
            ([[[1, 2], missing], missing, [[3], missing], [missing, missing]], "list[i64]"),
        )
        out = ar_array(data, 2)
        @test first_dtype(out) == "array[$inner, 2]"
        @test isequal(ar_values(out), data)
    end

    data = [[[1, 2], [3, missing]], [[missing, missing], [4, missing]], missing]
    out = select(DataFrame((; a = data)), Lists.to_array(Lists.apply(col("a"), Lists.to_array(element(), 2)), 2))
    @test first_dtype(out) == "array[i64, (2, 2)]"
    @test isequal(ar_values(out), data)
end

@testset "Array columns inside others, sliced and shown" begin
    data = [[1, 2], missing, [3, missing], [missing, missing], [5, 6]]
    df = select(DataFrame((; a = data)), Lists.to_array(col("a"), 2))
    @test Polars.schema(df).types == (Union{Missing, Vector{Union{Missing, Int}}},)
    for (offset, n) in ((0, 5), (1, 3), (2, 2), (4, 1), (5, 0))
        @test isequal(ar_values(slice(df, offset, n)), data[(offset + 1):(offset + n)])
    end
    @test isequal(ar_values(filter(df, is_not_null(col("a")))), data[[1, 3, 4, 5]])
    @test isequal(ar_values(concat([slice(df, 1, 2), slice(df, 4, 1)])), data[[2, 3, 5]])
    @test isequal(only(ar_values(select(df, implode(col("a"))))), data)
    @test isequal(ar_values(select(df, as_struct(col("a")))), [(; a) for a in data])
    twice = select(slice(df, 2, 2), concat_arr(col("a"), col("a"))) # of Arrays, one that is as long as both
    @test isequal(ar_values(twice), [[x; x] for x in data[3:4]])
    @test isequal(ar_values(ar_array([Int[], missing, Int[]], 0)), [Int[], missing, Int[]])
    @test ar_values(select(DataFrame((; x = 1:12)), reshape(col("x"), 2, 3, 2)))[2] == [[7, 8], [9, 10], [11, 12]]

    # the two kinds of values that aren't read from the exported buffers
    zoned = ZonedDateTime(2024, 1, 1, tz"Europe/Paris")
    df = select(DataFrame((; c = ["x", "y"], t = [zoned, zoned])), concat_arr(cast_categorical(col("c")), cast_categorical(lit("z"))), concat_arr("t"))
    @test ar_values(df, "c") == [["x", "z"], ["y", "z"]] && ar_values(df, "t") == [[zoned], [zoned]]
    @test ar_values(select(df, as_struct(col("*")))) == [(c = ["x", "z"], t = [zoned]), (c = ["y", "z"], t = [zoned])]

    shown = sprint(show, MIME("text/plain"), ar_array(data, 2))
    @test occursin("[3, missing]", shown)
end

# py-polars: datatypes/test_array.py::test_array_in_group_by_iter, ::test_array_in_group_by
# py-polars: datatypes/test_array.py::test_array_concat, ::test_sort
# py-polars: datatypes/test_array.py::test_array_invalid_operation
@testset "Array columns in group_by, concat and sort" begin
    u8 = Lists.apply(col("list"), cast(element(), UInt8))
    df = select(DataFrame((; id = [1, 2], list = [[1, 2], [5, 5]])), col("id"), Lists.to_array(u8, 2))
    key, group = first(group_by(df, "id"; maintain_order = true))
    @test key == (id = 1,)
    @test ar_values(group, "list") == [[1, 2]]

    df = select(DataFrame((; a = [[1, 2], [2, 2], [1, 4]], g = [1, 1, 2])), Lists.to_array(col("a"), 2), col("g"))
    out = sort(collect(agg(group_by(lazy(df), "g"), col("a"))), "g")
    @test split(split(Polars.native_repr(out), "\n")[5], '┆')[2] == " list[array[i64, 2]] │"
    @test collect(out["g"]) == [1, 2]
    @test ar_rows(out) == ["1   ┆ [[1, 2], [2, 2]]", "2   ┆ [[1, 4]]"]

    int32(values) = select(
        DataFrame((; a = values)), Lists.to_array(Lists.apply(col("a"), cast(element(), Int32)), 2)
    )
    out = concat([int32([[0, 1], [1, 0]]), int32([[1, 1], [0, 0]])])
    @test first_dtype(out) == "array[i32, 2]"
    @test ar_values(out) == [[0, 1], [1, 0], [1, 1], [0, 0]]
    @test_throws PolarsError select(int32([[1, 2], [8, 9]]), sign(col("a")))

    for (input, expected, width) in (
            (Vector{Int}[], Vector{Int}[], 1),
            ([[2, 1], [1, 2]], [[1, 2], [2, 1]], 2),
        )
        arr = ar_array(input, width)
        for out in (sort(arr, "a"), select(arr, sort(col("a"))))
            @test first_dtype(out) == "array[i64, $width]" && ar_values(out) == expected
        end
    end
end

# py-polars: datatypes/test_array.py::test_array_equal_and_not_equal
@testset "comparisons of Array columns" begin
    pair(l, r) = select(DataFrame((; l, r)), Lists.to_array(col("l"), 2), Lists.to_array(col("r"), 2))
    for (l, r) in (
            ([[1, 2], [3, 5]], [[1, 2], [3, 1]]),
            ([[1, missing], [3, missing]], Vector{Union{Missing, Int}}[[1, missing], [3, 4]]),
        )
        out = select(pair(l, r), alias(col("l") == col("r"), "eq"), alias(col("l") != col("r"), "ne"))
        @test isequal(collect(out["eq"]), [true, false])
        @test isequal(collect(out["ne"]), [false, true])
    end
end

# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr, ::test_concat_arr_broadcast
# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr_expansion_23267
# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr_scalar
@testset "concat_arr: values, broadcasting and dtypes" begin
    a = [1, 3, 5]
    function check(out, dtype, expected)
        @test first_dtype(out) == dtype
        @test isequal(ar_values(out), expected)
        return
    end
    df = DataFrame((; a, b = [2, 4, 6], c = [2, 4, missing]))
    check(select(df, concat_arr(col("a"), col("b"))), "array[i64, 2]", [[1, 2], [3, 4], [5, 6]])
    check(select(df, concat_arr(col("a"), col("c"))), "array[i64, 2]", [[1, 2], [3, 4], [5, missing]])

    s = DataFrame((; a = [1, 2, 3]))
    check(select(s, concat_arr(col("a"), lit(1; dtype = Int64))), "array[i64, 2]", [[1, 1], [2, 1], [3, 1]])
    @test_throws PolarsError select(df, concat_arr(col("a"), lit([1, 1])))

    xy = DataFrame((; x = [1], y = [2]))
    for inputs in (col("*"), Selectors.all())
        out = select(xy, alias(concat_arr(inputs), "z"))
        check(out, "array[i64, 2]", [[1, 2]])
    end
end

# py-polars: operations/test_reshape.py::test_reshape, ::test_reshape_invalid_dimension_size
# py-polars: operations/test_reshape.py::test_reshape_invalid_zero_dimension
# py-polars: operations/test_reshape.py::test_reshape_invalid_zero_dimension2
# py-polars: operations/test_reshape.py::test_reshape_invalid_multiple_unknown_dims
# py-polars: operations/test_reshape.py::test_reshape_empty_valid_1d, ::test_reshape_sliced_list_25114
# py-polars: operations/test_reshape.py::test_reshape_list_not_fitting
@testset "reshape: dimensions, empty and sliced input" begin
    df = DataFrame((; a = [1, 2, 3, 4]))
    for (shape, expected) in (
            ((-1, 2), [[1, 2], [3, 4]]), ((2, 2), [[1, 2], [3, 4]]),
            ((-1, 1), [[1], [2], [3], [4]]), ((4, 1), [[1], [2], [3], [4]]),
        )
        out = select(df, reshape(col("a"), shape...))
        @test first_dtype(out) == "array[i64, $(shape[2])]" && ar_values(out) == expected
    end
    for shape in ((4,), (-1,))
        out = select(df, reshape(col("a"), shape...))
        @test first_dtype(out) == "i64" && collect(out["a"]) == [1, 2, 3, 4]
    end

    out = select(df, reshape(lit(Series("a", [1, 2, 3, 4])), -1, 1))
    @test names(out) == ["a"] && ar_rows(out) == ["[1]", "[2]", "[3]", "[4]"]

    @test_throws ArgumentError reshape(col("a"))
    # only the first dimension can be inferred
    for shape in ((2, -1), (4, -1))
        @test_throws PolarsError select(df, reshape(col("a"), shape...))
    end
    for shape in (
            (1, 3), (5, 1), (-1, 5), (3, -1), (-1, 0), (0, -1), (0, 4), (0, 0), (-1, -1), (-1, -2), (-2, -2),
        )
        @test_throws PolarsError select(df, reshape(col("a"), shape...))
    end

    big = lazy(DataFrame((; a = 0:209)))
    for shape in ((3, 5, 7, 2), (-1, 5, 7, 2))
        q = select(big, reshape(col("a"), shape...))
        @test collect_schema(q).names == (:a,)
        out = collect(q)
        @test size(out) == (3, 1) && first_dtype(out) == "array[i64, (5, 7, 2)]"
    end

    empty = DataFrame((; a = Int[]))
    for shape in ((0,), (-1,), (-2,))
        out = select(empty, reshape(col("a"), shape...))
        @test first_dtype(out) == "i64" && isempty(out["a"])
    end

    lists = DataFrame((; values = [[0, 1, 2, 3], [4, 5, 6, 7], [8, 9, 10, 11], [12, 13, 14, 15]]))
    for (offset, expected) in ((0, [0, 1, 2, 3]), (1, [4, 5, 6, 7]))
        out = select(slice(lists, offset, 1), reshape(col("values"), -1))
        @test names(out) == ["values"] && collect(out["values"]) == expected
    end

    twelve = lazy(DataFrame((; a = 0:11)))
    for shape in ((12, 3), (2, 3))
        @test_throws PolarsError collect(select(twelve, reshape(col("a"), shape...)))
    end
end

# py-polars: operations/namespaces/array/test_array.py
@testset "Arrays" begin
    ones_only(expr, values, width = length(first(skipmissing(values)))) = ar_values(select(ar_array(values, width), expr))
    a = col("a")

    # ::test_arr_min_max, ::test_arr_mean_median_var_std
    @testset "one number for each row" begin
        nulls = [[3, 4], missing, [missing, 2]]
        for (f, expected) in (
                Arrays.max => [4, missing, 2], Arrays.min => [3, missing, 2],
                Arrays.mean => [3.5, missing, 2], Arrays.median => [3.5, missing, 2],
                Arrays.var => [0.5, missing, missing], Arrays.std => [sqrt(0.5), missing, missing],
                Arrays.lengths => [2, missing, 2], Arrays.arg_max => [1, missing, 1], Arrays.arg_min => [0, missing, 1],
                Arrays.first => [3, missing, missing], Arrays.last => [4, missing, 2], Arrays.n_unique => [2, missing, 2],
            )
            @test isequal(ones_only(f(a), nulls), expected)
        end
        @test ones_only(Arrays.var(a; ddof = 0), [[1, 2], [4, 1]]) == [0.25, 2.25]
        @test ones_only(a |> Arrays.std(; ddof = 0), [[1, 2], [4, 1]]) == [0.5, 1.5]
        @test ones_only(Arrays.n_unique(a), [[1, 1, 2], [3, 3, 3], [missing, missing, missing]]) == [2, 1, 1]

        # ::test_arr_sum
        for (data, expected) in (
                [[1, missing], [missing, 3], [missing, missing]] => [1, 3, 0],
                [Float32[1, 2], Float32[4, 3]] => Float32[3, 7],
                [[true, missing], [missing, false], [true, true]] => [1, 0, 2],
            )
            @test ones_only(Arrays.sum(a), data) == expected
        end

        # ::test_array_any_all
        flags = [[true, true], [false, true], [false, false], [missing, missing], [missing, true], [false, missing], missing]
        @test isequal(ones_only(Arrays.any(a), flags), [true, true, false, false, true, false, missing])
        @test isequal(ones_only(Arrays.all(a), flags), [true, false, false, true, true, false, missing])
        @test isequal(ones_only(Arrays.any(a; ignore_nulls = false), flags), [true, true, false, missing, true, missing, missing])
        @test isequal(ones_only(Arrays.all(a; ignore_nulls = false), flags), [true, false, false, missing, missing, false, missing])

        # ::test_array_lengths_zwa
        @test isequal(ones_only(Arrays.lengths(a), [Int[], missing], 0), [0, missing])
    end

    # ::test_arr_slice, ::test_arr_slice_on_series
    @testset "slice, head and tail" begin
        data = [[1, 2, 3, 4], [10, 2, 1, 2]]
        for as_array in (true, false)
            for (args, expected) in (
                    (0, 1) => [[1], [10]], (1, 2) => [[2, 3], [2, 1]], (-1, 1) => [[4], [2]], (-3, 2) => [[2, 3], [2, 1]],
                    (-5, 2) => [[1], [10]], (1,) => [[2, 3, 4], [2, 1, 2]], (-2,) => [[3, 4], [1, 2]],
                )
                out = select(ar_array(data, 4), Arrays.slice(a, args...; as_array), alias(a |> Arrays.slice(args...; as_array), "b"))
                @test first_dtype(out) == (as_array ? "array[i64, $(length(expected[1]))]" : "list[i64]")
                @test ar_values(out) == ar_values(out, "b") == expected
            end
            for (f, n, expected) in (
                    (Arrays.head, 2, [[1, 2], [10, 2]]), (Arrays.tail, 2, [[3, 4], [1, 2]]),
                    (Arrays.head, 10, data), (Arrays.tail, 10, data),
                )
                @test ones_only(f(a, n; as_array), data) == ones_only(a |> f(n; as_array), data) == expected
            end
        end
        @test ones_only(Arrays.head(a), data) == ones_only(Arrays.tail(a), data) == data # 5 at most
        df = with_columns(ar_array(data, 4), alias(cast(lit([1, 3]), UInt32), "n"))
        @test ar_values(select(df, Arrays.head(a, col("n")))) == [[1], [10, 2, 1]]
        @test ar_values(select(df, Arrays.tail(a, col("n")))) == [[4], [2, 1, 2]]
        @test ar_values(select(df, Arrays.slice(a, col("n"), 1))) == [[2], [2]]
        @test ar_values(select(df, a |> Arrays.slice(col("n")))) == ar_values(select(df, Arrays.slice(a, "n")))
        @test_throws PolarsError select(df, Arrays.head(a, col("n"); as_array = true))
        # polars 0.55 can't make an array of a null, also in Python
        gap = ar_array([[1, 2, 3], missing], 3)
        @test_throws PolarsError select(gap, Arrays.head(a, 2; as_array = true))
        @test isequal(ar_values(select(gap, Lists.to_array(Arrays.head(a, 2), 2))), [[1, 2], missing])
    end

    # ::test_array_sort, ::test_array_reverse, ::test_arr_unique, ::test_array_shift
    @testset "the same items in another order" begin
        data = [[2, missing, 1], [1, 3, 2], missing]
        for (expr, expected) in (
                Arrays.sort(a) => [[missing, 1, 2], [1, 2, 3], missing],
                Arrays.sort(a; descending = true) => [[missing, 2, 1], [3, 2, 1], missing],
                Arrays.sort(a; nulls_last = true) => [[1, 2, missing], [1, 2, 3], missing],
                (a |> Arrays.sort(; descending = true, nulls_last = true)) => [[2, 1, missing], [3, 2, 1], missing],
                Arrays.reverse(a) => [[1, missing, 2], [2, 3, 1], missing],
                Arrays.shift(a, 1) => [[missing, 2, missing], [missing, 1, 3], missing],
                (a |> Arrays.shift(-2)) => [[1, missing, missing], [2, missing, missing], missing],
            )
            out = select(ar_array(data, 3), expr)
            @test first_dtype(out) == "array[i64, 3]"
            @test isequal(ar_values(out), expected)
        end
        df = with_columns(ar_array([[1, 2, 3], missing, [4, 5, 6], [7, 8, 9]], 3), alias(lit([missing, 1, 1, -2]), "n"))
        @test isequal(ar_values(select(df, Arrays.shift(a, col("n")))), [missing, missing, [missing, 4, 5], [9, missing, missing]])
        @test_throws PolarsError select(df, Arrays.shift(a, lit([1, 2])))

        repeated = [[4, 3, 4], [1, 1, 1], missing, [missing, 2, missing]]
        @test isequal(ones_only(Arrays.unique_stable(a), repeated, 3), [[4, 3], [1], missing, [missing, 2]])
        @test isequal(sort.(skipmissing(ones_only(Arrays.unique(a), repeated, 3))), [[3, 4], [1], [2, missing]])
    end

    # ::test_array_get, ::test_array_get_null_on_oob, ::test_array_get_broadcast_26217
    @testset "get" begin
        data = [[1, 2, 3, 4], [5, 6, missing, missing], [7, 8, 9, 10]]
        @test ones_only(Arrays.get(a, 1), data) == [2, 6, 8]
        @test isequal(ones_only(a |> Arrays.get(-2), data), [3, missing, 9])
        @test isequal(ones_only(Arrays.get(a, lit(missing)), data), [missing, missing, missing])
        @test isequal(ones_only(Arrays.get(a, lit([1, -2, 0])), data), [2, missing, 7])
        @test_throws PolarsError ones_only(Arrays.get(a, 100), data)
        @test_throws PolarsError ones_only(Arrays.get(a, lit([1, -2, 100])), data)
        @test isequal(ones_only(Arrays.get(a, 100; null_on_oob = true), data), [missing, missing, missing])
        @test isequal(ones_only(a |> Arrays.get(lit([1, -2, 100]); null_on_oob = true), data), [2, missing, missing])
        dates = [[Date(1999), Date(2000)], [Date(2001, 10, 1), missing], [missing, missing]]
        @test isequal(ones_only(Arrays.get(a, lit([1, -2, 4]); null_on_oob = true), dates), [Date(2000), Date(2001, 10, 1), missing])
    end

    # ::test_arr_contains, ::test_array_count_matches, ::test_array_count_matches_wildcard_expansion
    @testset "contains and count_matches" begin
        data = [[1, 2, missing], [missing, missing, missing], missing]
        @test isequal(ones_only(Arrays.contains(a, 1), data, 3), [true, false, missing])
        @test isequal(ones_only(a |> Arrays.contains(1; nulls_equal = false), data, 3), [true, false, missing])
        @test isequal(ones_only(Arrays.contains(a, lit(missing)), data, 3), [true, true, missing])
        @test isequal(ones_only(Arrays.contains(a, lit(missing); nulls_equal = false), data, 3), [missing, missing, missing])
        for (arrays, item) in (
                [[1, 2], [3, missing], missing] => 1, [["a", "b"], ["c", missing], missing] => "a",
                [[true, false], [false, missing], missing] => true,
            )
            @test isequal(ones_only(Arrays.count_matches(a, item), arrays), [1, 0, missing])
            @test isequal(ones_only(a |> Arrays.count_matches(item), arrays), [1, 0, missing])
        end
        df = select(DataFrame((; a = [[1, 2]], b = [[3, 4]])), Lists.to_array(col("*"), 2))
        df = select(df, Arrays.count_matches(col("*"), 3))
        @test (collect(df["a"]), collect(df["b"])) == ([0], [1])
    end

    # ::test_array_join, ::test_array_join_unequal_lengths_22018
    @testset "join" begin
        data = [["a", missing, "b", missing], missing, [missing, missing, missing, missing], ["c", "d", "e", "f"]]
        df = with_columns(ar_array(data, 4), alias(lit(["-", "&", " ", missing]), "s"))
        out(expr) = ar_values(select(df, expr))
        @test isequal(out(Arrays.join(a, "-")), ["a-b", missing, "", "c-d-e-f"])
        @test isequal(out(Arrays.join(a, col("s"))), ["a-b", missing, "", missing])
        @test isequal(out(a |> Arrays.join("-"; ignore_nulls = false)), [missing, missing, missing, "c-d-e-f"])
        @test_throws PolarsError out(Arrays.join(a, lit([",", "-"])))
        @test_throws PolarsError ones_only(Arrays.join(a, "-"), [[1, 2]])
    end

    # ::test_array_to_struct
    @testset "to_list and to_struct" begin
        df = ar_array([[1, 2, 3], [4, 5, missing]], 3)
        out = select(df, Arrays.to_list(a))
        @test first_dtype(out) == "list[i64]" && isequal(ar_values(out), [[1, 2, 3], [4, 5, missing]])
        @test isequal(ar_values(select(df, Arrays.to_struct(a))), [(field_0 = 1, field_1 = 2, field_2 = 3), (field_0 = 4, field_1 = 5, field_2 = missing)])
        @test names(unnest(select(lazy(df), Arrays.to_struct(a, ["x", "é", "z"])), "a") |> collect) == ["x", "é", "z"]
        @test collect(select(df, flatten(a))["a"])[1:5] == collect(explode(df, "a")["a"])[1:5] == 1:5
    end

    # datatypes/test_array.py::test_array_eval, operations/namespaces/array/test_eval.py
    @testset "apply and agg" begin
        data = [[1, 4], [8, 5], missing]
        out = select(ar_array(data, 2), Arrays.apply(a, element() * 2))
        @test first_dtype(out) == "array[i64, 2]" && isequal(ar_values(out), [[2, 8], [16, 10], missing])
        out = select(ar_array([[1, missing], [8, 5]], 2), Arrays.apply(a, drop_nulls(element()); as_list = true))
        @test first_dtype(out) == "list[i64]" && ar_values(out) == [[1], [8, 5]]
        @test_throws PolarsError ones_only(Arrays.apply(a, drop_nulls(element())), [[1, missing], [8, 5]])
        @test isequal(ones_only(Arrays.agg(a, max(element()) - min(element())), data), [3, 3, missing])
        @test isequal(ones_only(Arrays.agg(a, drop_nulls(element())), [[1, missing], [8, 5]]), [[1], [8, 5]])
    end

    # ::test_schema_non_array
    @testset "columns of another type" begin
        text = lazy(DataFrame((; a = ["a", "b", "c"])))
        for expr in (
                Arrays.contains(a, "z"), Arrays.sum(a), Arrays.to_list(a), Arrays.to_struct(a), Arrays.unique(a), Arrays.all(a),
                Arrays.any(a), Arrays.arg_max(a), Arrays.arg_min(a), Arrays.count_matches(a, "z"), Arrays.first(a), Arrays.get(a, 0),
                Arrays.join(a, ""), Arrays.last(a), Arrays.lengths(a), Arrays.max(a), Arrays.mean(a), Arrays.median(a),
                Arrays.min(a), Arrays.n_unique(a), Arrays.reverse(a), Arrays.shift(a, 1), Arrays.sort(a), Arrays.std(a),
                Arrays.var(a), Arrays.slice(a, 0, 1), Arrays.apply(a, element()), Arrays.agg(a, element()),
            )
            @test_throws PolarsError collect_schema(select(text, expr))
        end
    end
end

@testset "Arrays.dot" begin
    df = DataFrame((; a = [[1.0, 2.0], [3.0, missing], missing], b = [[3.0, 4.0], [5.0, 6.0], [1.0, 1.0]]))
    df = select(df, col("a") |> Lists.to_array(2), col("b") |> Lists.to_array(2))
    @test isequal(values_of(df, col("a") |> Arrays.dot("b")), [11, 15, missing])
    @test values_of(df, Arrays.dot(col("b"), [1.0, 2.0])) == [11, 17, 3]
    @test_throws PolarsError select(df, col("b") |> Arrays.dot([1.0]))
end
