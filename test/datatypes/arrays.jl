# Array (fixed-size list) columns, `concat_arr` and `reshape`. An Array column can't be read into Julia,
# so values are compared through an empty List column concatenated with it, which casts it to a List.

ar_empty(depth) = depth == 1 ? Vector{Missing}[] : Vector{Vector{Missing}}[]
function ar_values(df, name = first(names(df)); depth = 1)
    empty = DataFrame(NamedTuple{(Symbol(name),)}((ar_empty(depth),)))
    return collect(concat([empty, select(df, col(name))]; how = :vertical_relaxed)[name])
end
# polars' name of the dtype of the first column
ar_dtype(df) = String(strip(split(split(Polars.native_repr(df), "\n")[5], '┆')[1], ['│', ' ']))
# the rows of polars' rendering, for values that hold Arrays inside another type
ar_rows(df) = [String(strip(l, ['│', ' '])) for l in split(Polars.native_repr(df), "\n")[7:(end - 1)]]
ar_array(values, width) = select(DataFrame((; a = values)), Lists.to_array(col("a"), width))

# py-polars: datatypes/test_array.py::test_cast_list_array, ::test_cast_list_to_array
# py-polars: datatypes/test_array.py::test_create_nested_array, ::test_array_in_list
# py-polars: datatypes/test_array.py::test_array_invalid_physical_type_18920
@testset "Lists.to_array of every inner dtype" begin
    payload = [[1, 2, 3], [4, 2, 3]]
    out = ar_array(payload, 3)
    @test ar_dtype(out) == "array[i64, 3]" && ar_values(out) == payload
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
                "duration[ms]",
            ),
            ([[[1, 2], missing], missing, [[3], missing], [missing, missing]], "list[i64]"),
        )
        out = ar_array(data, 2)
        @test ar_dtype(out) == "array[$inner, 2]"
        @test isequal(ar_values(out), data)
    end

    data = [[[1, 2], [3]], [Int[], [4, missing]], missing]
    out = ar_array(data, 2)
    @test ar_dtype(out) == "array[list[i64], 2]" && isequal(ar_values(out), data)
    data = [[[1, 2], [3, missing]], [[missing, missing], [4, missing]], missing]
    out = select(DataFrame((; a = data)), Lists.to_array(Lists.apply(col("a"), Lists.to_array(element(), 2)), 2))
    @test ar_dtype(out) == "array[i64, (2, 2)]"
    @test isequal(ar_values(out; depth = 2), data)

    df = DataFrame((; a = [[[1, 2], [3, 4]], [[5, 6], [7, 8]]]))
    int8 = Lists.apply(col("a"), Lists.apply(element(), cast(element(), Int8)))
    out = select(df, Lists.apply(int8, Lists.to_array(element(), 2)))
    @test ar_dtype(out) == "list[array[i8, 2]]"

    times = [DateTime(1970, 1, 1, 0, 0, 1), DateTime(1970, 1, 1, 0, 0, 2)]
    a = ar_array([times], 2)
    b = ar_array(Union{Missing, Vector{DateTime}}[missing], 2)
    out = concat([a, b])
    @test ar_dtype(out) == "array[datetime[μs], 2]"
    @test isequal(ar_values(out), [times, missing])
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
    @test ar_dtype(out) == "array[i32, 2]"
    @test ar_values(out) == [[0, 1], [1, 0], [1, 1], [0, 0]]
    @test_throws PolarsError select(int32([[1, 2], [8, 9]]), sign(col("a")))

    for (input, expected, width) in (
            (Vector{Int}[], Vector{Int}[], 1),
            ([[1]], [[1]], 1),
            ([[2], [1]], [[1], [2]], 1),
            ([[2, 1]], [[2, 1]], 2),
            ([[2, 1], [1, 2]], [[1, 2], [2, 1]], 2),
        )
        arr = ar_array(input, width)
        for out in (sort(arr, "a"), select(arr, sort(col("a"))))
            @test ar_dtype(out) == "array[i64, $width]" && ar_values(out) == expected
        end
    end
end

# py-polars: datatypes/test_array.py::test_array_equal_and_not_equal, ::test_array_list_supertype
# py-polars: datatypes/test_array.py::test_zero_width_array
@testset "comparisons and arithmetic of Array columns" begin
    pair(l, r) = select(DataFrame((; l, r)), Lists.to_array(col("l"), 2), Lists.to_array(col("r"), 2))
    for (l, r) in (
            ([[1, 2], [3, 5]], [[1, 2], [3, 1]]),
            ([[1, missing], [3, missing]], Vector{Union{Missing, Int}}[[1, missing], [3, 4]]),
        )
        out = select(pair(l, r), alias(col("l") == col("r"), "eq"), alias(col("l") != col("r"), "ne"))
        @test isequal(collect(out["eq"]), [true, false])
        @test isequal(collect(out["ne"]), [false, true])
    end

    df = select(
        DataFrame((; x = [[1, 2], [3, 4]], y = [[1.0, 2.0], [3.0, 4.5]])), Lists.to_array(col("x"), 2), col("y")
    )
    @test collect(select(df, col("x") == col("y"))["x"]) == [true, false]

    int8 = Lists.apply(col("a"), cast(element(), Int8))
    zero_width(values) = select(DataFrame((; a = values)), Lists.to_array(int8, 0))
    V = Union{Missing, Vector{Int}}
    groups = (
        (V[Int[]], V[missing]),
        (V[Int[], Int[]], V[missing, Int[]], V[Int[], missing], V[missing, missing]),
    )
    # upstream only asks that none of these raise; which rows are missing is checked too
    for group in groups, l in group, r in group
        df = concat([zero_width(l), rename(zero_width(r), "a" => "b")]; how = :horizontal)
        null = ismissing.(l) .| ismissing.(r)
        for (op, dtype) in ((+, "i8"), (-, "i8"), (*, "i8"), (/, "f64"), (mod, "i8"), (==, "bool"), (!=, "bool"))
            out = select(df, alias(op(col("a"), col("b")), "c"))
            if dtype == "bool"
                @test isequal(collect(out["c"]), [n ? missing : op === (==) for n in null])
            else
                @test ar_dtype(out) == "array[$dtype, 0]"
                @test ar_rows(out) == [n ? "null" : "[]" for n in null]
            end
        end
    end
end

# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr, ::test_concat_arr_broadcast
# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr_expansion_23267
# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr_logical_types_20917
# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr_scalar
@testset "concat_arr: values, broadcasting and dtypes" begin
    a = [1, 3, 5]
    function check(out, dtype, expected)
        @test ar_dtype(out) == dtype
        @test isequal(ar_values(out), expected)
        return
    end
    df = DataFrame((; a, b = [2, 4, 6], c = [2, 4, missing], n = Union{Missing, Vector{Int}}[missing, missing, missing]))
    check(select(df, concat_arr(col("a"), col("b"))), "array[i64, 2]", [[1, 2], [3, 4], [5, 6]])
    check(select(df, concat_arr(col("a"), col("c"))), "array[i64, 2]", [[1, 2], [3, 4], [5, missing]])
    d = DataFrame((; a, b = Union{Missing, Vector{Union{Missing, Int}}}[[2], [missing], missing]))
    d = select(d, col("a"), Lists.to_array(col("b"), 1))
    check(select(d, concat_arr(col("a"), col("b"))), "array[i64, 2]", [[1, 2], [3, missing], missing])

    nulls = cast(lit(missing), Int64)
    check(select(df, concat_arr(col("a"), nulls)), "array[i64, 2]", [[1, missing], [3, missing], [5, missing]])
    null_array = Lists.to_array(Base.first(col("n")), 2)
    check(select(df, concat_arr(col("a"), null_array)), "array[i64, 3]", [missing, missing, missing])
    array = Lists.to_array(implode(lit([0, missing])), 2)
    check(select(df, concat_arr(col("a"), array)), "array[i64, 3]", [[1, 0, missing], [3, 0, missing], [5, 0, missing]])
    s = DataFrame((; a = [1, 2, 3]))
    check(select(s, concat_arr(alias(lit(1), ""), col("a"))), "array[i64, 2]", [[1, 1], [1, 2], [1, 3]])
    check(select(s, concat_arr(col("a"), lit(1))), "array[i64, 2]", [[1, 1], [2, 1], [3, 1]])
    @test_throws PolarsError select(df, concat_arr(col("a"), lit([1, 1])))

    structs = select(DataFrame((; x = [[1], [3]])), alias(as_struct(Lists.to_array(col("x"), 1)), "s"))
    other = as_struct(alias(Lists.to_array(implode(lit([9])), 1), "x"))
    out = select(structs, concat_arr(col("s"), other))
    @test ar_dtype(out) == "array[struct[1], 2]"
    @test ar_rows(out) == ["[{[1]}, {[9]}]", "[{[3]}, {[9]}]"]

    xy = DataFrame((; x = [1], y = [2]))
    for inputs in (col("*"), Selectors.all())
        out = select(xy, alias(concat_arr(inputs), "z"))
        check(out, "array[i64, 2]", [[1, 2]])
    end

    for (x, y) in ((["A"], ["B"]), (["A", "B"], ["B", "C"]))
        out = select(DataFrame((; x, y)), concat_arr(cast_categorical(col("x")), cast_categorical(col("y"))))
        check(out, "array[cat, 2]", [[p, q] for (p, q) in zip(x, y)])
    end
    d = DataFrame((; x = [["A"], ["B"]], y = [["B"], ["C"]]))
    cats(name) = Lists.apply(col(name), cast_categorical(element()))
    out = select(d, concat_arr(cats("x"), cats("y")))
    @test ar_dtype(out) == "array[list[cat], 2]"
    @test ar_values(out; depth = 2) == [[["A"], ["B"]], [["B"], ["C"]]]

    # a literal Array of binary, broadcast to the frame
    bytes = Lists.to_array(implode(lit([Vector{UInt8}("A")])), 1)
    df = select(DataFrame((; i = 1:10)), col("i"), alias(bytes, "a"))
    out = with_columns(df, alias(concat_arr(col("a"), col("a")), "out"))
    @test size(out) == (10, 3)
    @test collect(explode(select(out, col("out")), "out")["out"]) == fill(b"A", 20)
end

# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr_validity_combination_zwa
# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr_validity_combination
# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr_zero_fields
@testset "concat_arr: validity and zero width" begin
    for (T, inner) in ((Int64, "i64"), (Missing, "null"))
        V = Union{Missing, Vector{T}}
        W = Union{Missing, Vector{Union{Missing, T}}}
        d = DataFrame((; a = V[T[], T[], missing, missing], c = W[[missing], missing, [missing], missing]))
        d = select(d, Lists.to_array(col("a"), 0), alias(Lists.to_array(col("a"), 0), "b"), Lists.to_array(col("c"), 1))
        out = select(d, concat_arr(col("a"), col("b"), col("c")))
        @test ar_dtype(out) == "array[$inner, 1]"
        @test isequal(ar_values(out), [[missing], missing, missing, missing])

        d = DataFrame((; a = Union{Missing, T}[missing, missing], b = W[[missing], missing]))
        d = select(d, col("a"), Lists.to_array(col("b"), 1))
        out = select(d, concat_arr(col("a"), col("b")))
        @test ar_dtype(out) == "array[$inner, 2]"
        @test isequal(ar_values(out), [[missing, missing], missing])
    end

    df = DataFrame((; a = [[Int[]], Union{Missing, Vector{Int}}[missing]]))
    x = select(df, Lists.to_array(Lists.apply(col("a"), Lists.to_array(element(), 0)), 1))
    out = select(x, concat_arr(col("a"), col("a")))
    @test ar_dtype(out) == "array[i64, (2, 0)]"
    @test ar_rows(out) == ["[[], []]", "[null, null]"]

    df = DataFrame((; a = [[(;)], Union{Missing, @NamedTuple{}}[missing]]))
    out = select(select(df, Lists.to_array(col("a"), 1)), concat_arr(col("a"), col("a")))
    @test ar_dtype(out) == "array[struct[0], 2]"
    @test ar_rows(out) == ["[{}, {}]", "[null, null]"]

    X = @NamedTuple{x::Vector{Int}}
    df = DataFrame((; a = [[(x = Int[],)], [(x = missing,)], Union{Missing, X}[missing]]))
    inner = as_struct(alias(Lists.to_array(Structs.field_by_name(element(), "x"), 0), "x"))
    x = select(df, Lists.to_array(Lists.apply(col("a"), when(is_not_null(element()), inner, missing)), 1))
    out = select(x, concat_arr(col("a"), col("a")))
    @test ar_dtype(out) == "array[struct[1], 2]"
    @test ar_rows(out) == ["[{[]}, {[]}]", "[{null}, {null}]", "[null, null]"]
end

# py-polars: operations/test_reshape.py::test_reshape, ::test_reshape_invalid_dimension_size
# py-polars: operations/test_reshape.py::test_reshape_invalid_zero_dimension
# py-polars: operations/test_reshape.py::test_reshape_invalid_zero_dimension2
# py-polars: operations/test_reshape.py::test_reshape_invalid_multiple_unknown_dims
# py-polars: operations/test_reshape.py::test_reshape_empty_valid_1d, ::test_reshape_empty_invalid_1d
# py-polars: operations/test_reshape.py::test_reshape_empty, ::test_reshape_sliced_list_25114
# py-polars: operations/test_reshape.py::test_reshape_list_not_fitting
@testset "reshape: dimensions, empty and sliced input" begin
    df = DataFrame((; a = [1, 2, 3, 4]))
    for (shape, expected) in (
            ((-1, 2), [[1, 2], [3, 4]]), ((2, 2), [[1, 2], [3, 4]]),
            ((-1, 1), [[1], [2], [3], [4]]), ((4, 1), [[1], [2], [3], [4]]),
        )
        out = select(df, reshape(col("a"), shape...))
        @test ar_dtype(out) == "array[i64, $(shape[2])]" && ar_values(out) == expected
    end
    for shape in ((4,), (-1,))
        out = select(df, reshape(col("a"), shape...))
        @test ar_dtype(out) == "i64" && collect(out["a"]) == [1, 2, 3, 4]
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
        @test size(out) == (3, 1) && ar_dtype(out) == "array[i64, (5, 7, 2)]"
    end

    empty = DataFrame((; a = Int[]))
    for shape in ((0,), (-1,), (-2,))
        out = select(empty, reshape(col("a"), shape...))
        @test ar_dtype(out) == "i64" && isempty(out["a"])
    end
    for n in (1, 2)
        @test_throws PolarsError select(empty, reshape(col("a"), n))
    end
    for shape in (
            (0, 1), (1, 0), (-1, 10, 20, 10), (-1, 1, 0), (10, 1, 0), (10, 0, 1, 0), (10, 0, 1),
            (42, 2, 3, 4, 0, 2, 3, 4), (42, 1, 1, 1, 0),
        )
        out = select(empty, reshape(col("a"), shape...))
        @test size(out) == (max(shape[1], 0), 1)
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
