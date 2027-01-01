# Frame-level behaviour ported from py-polars' tests/unit/dataframe/.

import Arrow

# the columns of a frame, to compare values in one assertion
# py-polars: dataframe/test_df.py::test_comparisons, dataframe/test_equals.py::test_equals, ::test_equals_bad_input_type
@testset "DataFrame equality, and elementwise comparison through expressions" begin
    df = DataFrame((; a = [1, 2], b = [3, 4]))
    s = Series("s", [3, 1])
    @test columns_of(select(df, col("*") >= s)) == (a = [false, true], b = [true, true])
    # `==` of two frames is one Bool, as for any Julia container
    @test df != DataFrame((; a = [1, 2], b = [2, 3]))
    @test df != DataFrame((; a = [1, 2], c = [3, 4]))
    @test df != DataFrame((; b = [3, 4], a = [1, 2]))
    @test df != DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    @test df != DataFrame((; a = [1, 2], b = ["x", "y"]))
    @test_throws MethodError df < df

    df1 = DataFrame((; foo = [1, 2, 3], bar = [6.0, 7.0, 8.0], ham = ["a", "b", "c"]))
    @test df1 == df1
    @test df1 != DataFrame((; foo = [3, 2, 1], bar = [8.0, 7.0, 6.0], ham = ["c", "b", "a"]))
    @test df1 != DataFrame((; a = [1, 2, 3], b = [6.0, 7.0, 8.0], c = ["a", "b", "c"]))
    # as `equals` of Python: null equals null and NaN equals NaN, and the types of numbers can differ
    nulls = DataFrame((; foo = [1, 2, missing], bar = [6.0, 7.0, missing], ham = ["a", "b", missing]))
    @test nulls == with_columns(nulls, cast(col("foo"), Int8))
    @test nulls == with_columns(nulls, cast_categorical(col("ham")))
    @test (nulls == nulls) === true
    frame(values) = DataFrame((; a = values))
    @test frame([1]) == frame([1.0]) && frame([NaN, missing]) == frame([NaN, missing]) && frame([0.0]) == frame([-0.0])
    @test frame([1, missing]) != frame([1, 2]) && frame([NaN, missing]) != frame([NaN, NaN])
    # what differs by less than Julia can show, and columns without values
    @test frame([Microsecond(1)]) != frame([Microsecond(2)]) && frame([Microsecond(1)]) == frame([Microsecond(1)])
    at = select(frame([1]), cast_datetime(col("a")))
    @test at != select(frame([2]), cast_datetime(col("a")))
    @test at != select(at, Dt.replace_time_zone(col("a"), "UTC"))
    @test frame(Int[]) != frame(String[]) && frame(Int[]) == frame(Int[])
    @test DataFrame() == DataFrame() && DataFrame() != df1
    @test (df1 == df1) isa Bool && isequal(df1, df1)
    @test df1 != lazy(df1)
    @test df1 != df1[:foo]
end

# py-polars: dataframe/test_df.py::test_column_selection, ::test_to_series, ::test_to_series_bad_inputs, ::test_iter_columns, ::test_series_iter_over_frame, ::test_mixed_sequence_selection
@testset "columns by name and position" begin
    df = DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0], c = ["a", "b", "c"]))
    @test [collect(df[i]) for i in (1, 2, 3)] == [[1, 2, 3], [1.0, 2.0, 3.0], ["a", "b", "c"]]
    @test [Polars.name(df[i]) for i in (1, 2, 3)] == ["a", "b", "c"]
    for i in (4, 6, 0, -100)
        @test_throws BoundsError df[i]
    end

    columns = Tables.columns(df)
    @test [collect(Tables.getcolumn(columns, n)) for n in reverse(Tables.columnnames(columns))] ==
        [["a", "b", "c"], [1.0, 2.0, 3.0], [1, 2, 3]]

    mixed = select(DataFrame((; a = [1, 2], b = [3, 4])), ["a", col("b"), lit("c")])
    @test names(mixed) == ["a", "b", "literal"]
    @test columns_of(mixed) == (a = [1, 2], b = [3, 4], literal = ["c", "c"])
end

# py-polars: dataframe/test_getitem.py::test_df_getitem, ::test_df_getitem_extended, ::test_df_getitem_numpy, ::test_df_getitem_col_single_name, ::test_df_getitem_col_single_index, ::test_df_getitem_col_two_entries
@testset "indexing: one element, one column, several columns" begin
    df = DataFrame((; a = [1.0, 2.0, 3.0, 4.0], b = [3, 4, 5, 6]))
    @test df["a"] == [1.0, 2.0, 3.0, 4.0]
    @test df[3, 2] == 5
    @test df[3, 1] == 3.0
    @test df[1, :b] == 3
    @test_throws BoundsError df[3, 3]
    @test_throws BoundsError df[3, 0]
    @test df[:, "a"] == [1.0, 2.0, 3.0, 4.0]
    @test df[:, 2] == [3, 4, 5, 6]
    @test df[1:2, "a"] == [1.0, 2.0]
    @test df[[1, 3], :b] == [3, 5]

    ext = DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0], c = ["a", "b", "c"]))
    @test ext[2, 3] == "b"
    @test ext[2, 2] == 2.0
    @test ext[3, 1] == 3
    @test [ext[i, "c"] for i in 1:3] == ["a", "b", "c"]
    @test columns_of(select(ext, col(names(ext)[1:2]))) == (a = [1, 2, 3], b = [1.0, 2.0, 3.0])
    @test names(select(ext, names(ext)[[false, true, true]])) == ["b", "c"]

    xy = DataFrame((; x = [1.0], y = [1.0]))
    @test select(xy, "x", "y") == xy
end

# py-polars: dataframe/test_getitem.py::test_df_getitem_col_empty_inputs
@testset "selecting nothing" begin
    df = DataFrame((; a = [1, 2], b = [3, 4]))
    for nothing_selected in (select(df, String[]), select(df, []), select(df, Selectors.by_index()))
        @test size(nothing_selected) == (0, 0)
    end
end

# py-polars: dataframe/test_getitem.py::test_df_getitem, ::test_df_getitem_numpy, ::test_df_getitem_extended, ::test_df_getitem_row_empty_list_single_input, ::test_df_getitem_row_invalid_inputs, dataframe/test_df.py::test_select_oob_row_20775
@testset "selecting rows through gather" begin
    df = DataFrame((; a = [1.0, 2.0, 3.0, 4.0], b = [3, 4, 5, 6]))
    rows(indices) = columns_of(select(df, gather(col("*"), indices)))
    # `gather` takes 0-based indices, negative ones counting from the end
    for T in (Int8, UInt64)
        @test rows(Series("i", T[1, 0, 3, 2, 3, 0])) == (a = [2.0, 1.0, 4.0, 3.0, 4.0, 1.0], b = [4, 3, 6, 5, 6, 3])
        @test size(select(df, gather(col("*"), Series("i", T[])))) == (0, 2)
    end
    @test rows(Series("i", Int8[-1, 0, -3, -2, 3, -4])) == (a = [4.0, 1.0, 2.0, 3.0, 4.0, 1.0], b = [6, 3, 4, 5, 6, 3])
    @test rows([1, -4, -1, 2, 1]) == (a = [2.0, 1.0, 4.0, 3.0, 2.0], b = [4, 3, 6, 5, 4])
    @test rows([3, 1]) == (a = [4.0, 2.0], b = [6, 4])
    @test rows(Int[]) == (a = Float64[], b = Int[])
    @test rows(0) == (a = [1.0], b = [3])
    @test_throws PolarsError select(df, gather(col("*"), [0.0, 1.0]))
    @test_throws PolarsError select(df, gather(col("*"), [99]))
end

# py-polars: dataframe/test_df.py::test_select_oob_element_20775_too_large
@testset "element access out of bounds" begin
    df = DataFrame((; a = [1, 2, 3]))
    for i in (4, 100, 0, -3)
        @test_throws BoundsError df[i, "a"]
    end
end

# py-polars: dataframe/test_df.py::test_sort_multi_output_exprs_01
@testset "sort by selectors and regex columns" begin
    df = DataFrame(
        (;
            dts = [Date(2077, 10, 3), Date(2077, 10, 2), Date(2077, 10, 2)], strs = ["abc", "def", "ghi"],
            vals = [10.5, 20.3, 15.7],
        )
    )
    ascending = (dts = [Date(2077, 10, 2), Date(2077, 10, 2), Date(2077, 10, 3)], strs = ["ghi", "def", "abc"], vals = [15.7, 20.3, 10.5])
    T, N, B = Selectors.temporal(), Selectors.numeric(), Selectors.binary()
    @test columns_of(sort(df, col("^(d|v).*\$"))) == ascending
    @test columns_of(sort(df, T | N)) == ascending
    @test columns_of(sort(df, T, N, B)) == ascending
    @test sort(df, col("^(d|v).*\$"); rev = [true]) == df
    @test sort(df, T | N; rev = [true]) == df
    @test sort(df, T, N; rev = [true, true]) == df
    @test_throws ArgumentError sort(df, T; rev = [true, false])
    @test sort(df, col("^xxx\$")) == df
end

# py-polars: dataframe/test_df.py::test_sort_multi_output_exprs_02
@testset "sort: multi-column expressions equal the explicit names" begin
    df = DataFrame(
        (;
            w = [100, 100, 100, 100, 200, 200, 200, 200], x = [888, 888, 444, 444, 888, 888, 444, 888],
            y = ["b", "b", "a", "a", "b", "b", "a", "a"], z = ["x", "y", "x", "y", "x", "y", "x", "y"],
        )
    )
    explicit = sort(df, "w", "y", "z"; rev = [true, true, false])
    @test collect(explicit[:z]) == ["x", "y", "x", "y", "x", "y", "x", "y"]
    @test sort(df, col("^(w|y)\$"), col("^z.*\$"); rev = [true, false]) == explicit
end

# py-polars: dataframe/test_df.py::test_sort_maintain_order, ::test_sort_maintain_order_descending_repeated_nulls, ::test_multiple_column_sort
@testset "sort: stability, null placement, several keys" begin
    lf = lazy(DataFrame((; A = fill(1, 4), B = ["A", "B", "C", "D"])))
    @test collect(collect(slice(sort(lf, "A"; stable = true), 0, 3))[:B]) == ["A", "B", "C"]
    @test collect(slice(collect(sort(lf, "A")), 0, 3)[:B]) == ["A", "B", "C"]

    lf = lazy(DataFrame((; A = [missing, -1, 1, 1, missing], B = 1:5)))
    for (nulls_last, A, B) in (
            (false, [missing, missing, 1, 1, -1], [1, 5, 3, 4, 2]),
            (true, [1, 1, -1, missing, missing], [3, 4, 2, 1, 5]),
        )
        out = collect(sort(lf, "A"; rev = true, stable = true, nulls_last))
        @test isequal(collect(out[:A]), A)
        @test collect(out[:B]) == B
    end

    df = DataFrame((; a = ["foo", "bar", "2"], b = [2, 2, 3], c = [1.0, 2.0, 3.0]))
    out = sort(df, [col("b"), reverse(col("c"))])
    @test out[:c] == [2.0, 1.0, 3.0]
    @test out[:b] == [2, 2, 3]
end

# py-polars: dataframe/test_df.py::test_arg_sort_by
@testset "arg sort by several columns (sort_by on a row number)" begin
    positions(df, by...; kwargs...) =
        collect(select(df, sort_by(int_range(0, len()), by...; kwargs...))[1])
    df = DataFrame((; x = [0, 0, 0, 1, 1, 2], y = [9, 9, 8, 7, 6, 6]))
    x, y = col("x"), col("y")
    @test positions(df, x, y; rev = [false, true]) == [0, 1, 2, 3, 4, 5]
end

# py-polars: dataframe/test_df.py::test_replace_column, ::test_insert_column
@testset "a literal Series replaces and inserts columns" begin
    r = with_columns(DataFrame((; x = [1, 2, 3], y = [2, 3, 4])), lit(Series("x", [4, 5, 6])))
    @test columns_of(r) == (x = [4, 5, 6], y = [2, 3, 4])

    z = DataFrame((; z = [3, 4, 5]))
    out = select(z, lit(Series("x", [1, 2, 3])), lit(Series("y", [2, 3, 4])), col("z"))
    @test names(out) == ["x", "y", "z"]
    @test columns_of(out) == (x = [1, 2, 3], y = [2, 3, 4], z = [3, 4, 5])
end

# py-polars: dataframe/test_df.py::test_gather_every, ::test_shift
@testset "gather_every and shift" begin
    df = DataFrame((; a = [1, 2, 3, 4], b = ["w", "x", "y", "z"]))
    @test columns_of(select(df, gather_every(col("*"), 2))) == (a = [1, 3], b = ["w", "y"])
    @test columns_of(select(df, gather_every(col("*"), 2; offset = 1))) == (a = [2, 4], b = ["x", "z"])

    shifted = select(DataFrame((; A = ["a", "b", "c"], B = [1, 3, 5])), shift(col("*"), 1))
    @test isequal(columns_of(shifted), (A = [missing, "a", "b"], B = [missing, 1, 3]))
end

# py-polars: dataframe/test_df.py::test_take_misc
@testset "gather over windows" begin
    fc = fruits_cars_df()
    @test_throws PolarsError select(
        sort(fc, "fruits"), over(Polars.implode(gather(reverse(col("B")), [1, 2])), "fruits"), "fruits",
    )
    @test isequal(collect(select(fc, gather(col("fruits"), [0, missing]))[:fruits]), ["banana", missing])
    for index in ([0, 1], Series("i", [0, 1]))
        out = select(sort(fc, "fruits"), over(gather(reverse(col("B")), index), "fruits"; mapping_strategy = :join), "fruits")
        @test out[1, "B"] == [2, 3]
        @test out[5, "B"] == [1, 4]
    end
    out = select(sort(fc, "fruits"), over(get(reverse(col("B")), lit(1)), "fruits"), "fruits")
    @test out[1, "B"] == 3
    @test out[5, "B"] == 4
end

# py-polars: dataframe/test_df.py::test_hstack_dataframe, ::test_map_columns
@testset "horizontal concat and columnwise map" begin
    df = DataFrame((; a = [2, 1, 3], b = ["a", "b", "c"]))

    df2 = DataFrame((; c = [2, 1, 3], d = ["a", "b", "c"]))
    expected = (a = [2, 1, 3], b = ["a", "b", "c"], c = [2, 1, 3], d = ["a", "b", "c"])
    @test columns_of(concat([df, df2]; how = :horizontal)) == expected

    df = DataFrame((; foo = [1, 2, 3], bar = [6, missing, 8]))
    mul_add(name) = map_batches(s -> collect(s) .* 3 .+ 1, col(name); return_type = Int64)
    out = with_columns(df, mul_add("foo"), mul_add("bar"))
    @test isequal(columns_of(out), (foo = [4, 7, 10], bar = [19, missing, 25]))
end

# py-polars: dataframe/test_df.py::test_file_buffer
@testset "CSV bytes read as CSV, and not as parquet" begin
    path = joinpath(mktempdir(), "f")
    write(path, "1,2,3,4,5,6\n7,8,9,10,11,12")
    @test size(read_csv(path; has_header = false)) == (2, 6)
    @test_throws PolarsError read_parquet(path)
end

# py-polars: dataframe/test_df.py::test_filter_with_all_expansion
@testset "filtering over all columns" begin
    df = DataFrame((; b = [1, 2, missing], c = [1, 2, missing], a = [missing, missing, missing]))
    @test size(filter(df, !all_horizontal(is_null(col("*"))))) == (2, 3)
end

# py-polars: dataframe/test_df.py::test_head_group_by
@testset "head and tail within groups" begin
    df = DataFrame((; letters = ["c", "c", "a", "c", "a", "b"], nrs = 1:6))
    for (f, nrs) in ((tail, [3, 5, 6, 2, 4]), (head, [3, 5, 6, 1, 2]))
        out = sort(collect(explode(agg(group_by(lazy(df), "letters"), f(col("nrs"), 2)), "nrs")), "letters")
        @test columns_of(out) == (letters = ["a", "a", "b", "c", "c"], nrs = nrs)
    end
end

# py-polars: dataframe/test_df.py::test_null_count
@testset "null_count of a frame" begin
    n = null_count(DataFrame((; a = [2, 1, 3], b = ["a", "b", missing])))
    @test Tables.rowtable(n) == [(a = 0, b = 1)]
end

# py-polars: dataframe/test_df.py::test_cast_frame
@testset "cast a frame by name, selector and as a whole" begin
    df = DataFrame(
        (;
            a = [1.0, 2.5, 3.0], b = [4, 5, missing], c = [true, false, true],
            d = [Date(2020, 1, 2), Date(2021, 3, 4), Date(2022, 5, 6)],
        )
    )
    out = cast(df, Dict("b" => Float32, "c" => String, "d" => DateTime))
    @test Tables.schema(out).types == (Float64, Union{Missing, Float32}, String, DateTime)

    numeric, temporal = Selectors.as_expr(Selectors.numeric()), Selectors.as_expr(Selectors.temporal())
    out = with_columns(df, cast(numeric, UInt8), cast(temporal, String))
    @test isequal(
        columns_of(out),
        (a = [1, 2, 3], b = [4, 5, missing], c = [true, false, true], d = ["2020-01-02", "2021-03-04", "2022-05-06"]),
    )
    @test eltype(out[:a]) == UInt8

    @test isequal(
        columns_of(cast(df, String)),
        (
            a = ["1.0", "2.5", "3.0"], b = ["4", "5", missing], c = ["true", "false", "true"],
            d = ["2020-01-02", "2021-03-04", "2022-05-06"],
        ),
    )
end

# py-polars: dataframe/test_df.py::test_duration_arithmetic
@testset "duration arithmetic on a literal Series and a column" begin
    df = DataFrame((; a = [DateTime(2022, 1, 1), DateTime(2022, 1, 2)]))
    d1 = duration(days = 3, microseconds = 987000)
    d2 = duration(days = 6, milliseconds = 987)
    out = with_columns(df, (lit(df[:a]) + d1) |> alias("b"), (col("a") + d2) |> alias("c"))
    @test out[:a] == df[:a]
    @test out[:b] == [DateTime(2022, 1, 4, 0, 0, 0, 987), DateTime(2022, 1, 5, 0, 0, 0, 987)]
    @test out[:c] == [DateTime(2022, 1, 7, 0, 0, 0, 987), DateTime(2022, 1, 8, 0, 0, 0, 987)]
end

# py-polars: dataframe/test_df.py::test_join_suffixes
@testset "joins: suffixes" begin
    a = DataFrame((; A = [1], B = [1]))
    for join in (innerjoin, leftjoin, outerjoin)
        @test join(a, a, "A"; suffix = "_y")[:B_y] == [1]
    end
    @test crossjoin(a, a; suffix = "_y")[:B_y] == [1]
    @test join_asof(a, a, "A"; suffix = "_y")[:B_y] == [1]
end

# py-polars: dataframe/test_df.py::test_add_string
@testset "adding a string to every column" begin
    df = DataFrame((; a = ["hi", "there"], b = ["hello", "world"]))
    @test columns_of(select(df, col("*") + " hello")) == (a = ["hi hello", "there hello"], b = ["hello hello", "world hello"])
    @test columns_of(select(df, keep_name(lit("hello ") + col("*")))) ==
        (a = ["hello hi", "hello there"], b = ["hello hello", "hello world"])
end

# py-polars: dataframe/test_df.py::test_unique, ::test_horizontal_agg
@testset "unique over all columns or keeping none, horizontal aggregation ignoring nulls" begin
    df = DataFrame((; a = [1, 2, 2, 2], b = [3, 4, 4, 4], c = [5, 6, 7, 7]))
    for (subset, keep, mask) in (
            (String[], :first, [true, true, true, false]), (["a", "b"], :none, [true, false, false, false]),
        )
        out = sort(unique(df, subset; keep, maintain_order = true), col("a"), col("b"), col("c"))
        @test out == filter(df, lit(mask))
    end

    df = DataFrame((; a = [1, missing, 3], b = [1, 2, 3]))
    ab = (col("a"), col("b"))
    @test select(df, sum_horizontal(ab...))[1] == [2, 2, 6]
    @test isequal(collect(select(df, sum_horizontal(ab...; ignore_nulls = false))[1]), [2, missing, 6])
    @test isequal(collect(select(df, mean_horizontal(ab...; ignore_nulls = false))[1]), [1.0, missing, 3.0])
end

# py-polars: dataframe/test_df.py::test_group_by_cat_list
@testset "group_by: categorical lists" begin
    df = DataFrame((; str_column = ["a", "b", "b", "a", "b"], int_column = [1, 1, 2, 2, 3]))
    df = with_columns(df, cast_categorical(col("str_column")) |> alias("cat_column"))
    g = collect(agg(group_by(lazy(df), "int_column"; maintain_order = true), col("cat_column")))
    out = select(explode(g, "cat_column"; empty_as_null = false), "cat_column")
    @test occursin("\n│ cat ", Polars.native_repr(out))
    @test out[1, 1] == "a"
end

# py-polars: dataframe/test_df.py::test_select_by_dtype, ::test_first_last_nth_expressions, ::test_selection_misc
@testset "selecting by dtype and position, literals" begin
    k = kitchen_sink_df()
    ints = select(k, as_struct(Selectors.integer()) |> alias("ints"))
    @test isequal(collect(ints[:ints]), [(int = 1,), (int = 2,), (int = 3,), (int = missing,)])

    fc = select(fruits_cars_df(), "A", "fruits", "B", "cars")
    # there is no `first()`/`last()` column expression
    @test [only(names(select(fc, nth(i)))) for i in (0, -1, 1, -2)] == ["A", "cars", "fruits", "B"]
    df = DataFrame((; x = ["abc"]))
    for zero in (lit(0), lit([0]))
        @test select(df, zero)[:literal] == [0]
    end
    for x in ("x", ["x"], col("x"))
        @test Tables.rowtable(select(df, x)) == [(x = "abc",)]
    end
    @test Tables.rowtable(with_columns(df, ["x", lit(0)])) == [(x = "abc", literal = 0)]
end

# py-polars: dataframe/test_df.py::test_selection_regex_and_multicol
@testset "suffixes of multi-column expressions" begin
    df = DataFrame((; a = [1, 2, 3, 4], b = [5, 6, 7, 8], c = [9, 10, 11, 12], foo = UInt8[13, 14, 15, 16]))
    abc, rest, regex = col("a", "b", "c"), Selectors.as_expr(exclude("foo")), col("^\\w\$")
    out = select(df, suffix(abc, "_list"), suffix(rest, "_wild"), suffix(regex, "_regex"))
    @test names(out) == [n * s for s in ("_list", "_wild", "_regex") for n in ("a", "b", "c")]
end

# py-polars: dataframe/test_df.py::test_with_row_index_bad_offset, ::test_with_row_index_bad_offset_lazy
@testset "with_row_index: bad offsets, eager and lazy" begin
    df = DataFrame((; a = [1, 1, 3], b = [1.0, 2.0, 2.0]))
    for frame in (df, lazy(df))
        @test_throws PolarsError with_row_index(frame; offset = -1)
        @test_throws PolarsError with_row_index(frame; offset = 2^32)
        @test_throws InexactError with_row_index(frame; offset = big(2)^64)
    end
end

# py-polars: dataframe/test_df.py::test_group_by_order_dispatch
@testset "group_by keeps the order of first appearance" begin
    df = DataFrame((; x = ["b", "a", "b"], y = 0:2))
    kept = collect(agg(group_by(lazy(df), "x"; maintain_order = true), alias(Polars.len(), "")))
    sorted = sort(collect(agg(group_by(lazy(df), "x"), alias(Polars.len(), ""))), "x"; rev = true)
    for out in (kept, sorted)
        @test names(out) == ["x", ""]
        @test out[:x] == ["b", "a"]
        @test out[""] == [2, 1]
        @test eltype(out[""]) == UInt32
    end
end

# py-polars: dataframe/test_df.py::test_schema, ::test_special_char_colname_init
@testset "schemas and odd names" begin
    df = DataFrame((; foo = [1, 2, 3], bar = [6.0, 7.0, 8.0], ham = ["a", "b", "c"]))
    @test Tables.schema(df) == Tables.Schema((:foo, :bar, :ham), (Int64, Float64, String))

    punctuation = collect("!\"#\$%&'()*+,-./:;<=>?@[\\]^_`{|}~")
    df = DataFrame(NamedTuple(Symbol(c) => Int8[] for c in punctuation))
    @test names(df) == string.(punctuation)
    @test size(df) == (0, length(punctuation))
    @test isempty(Tables.rowtable(df))
end

# py-polars: dataframe/test_df.py::test_forward_fill, ::test_backward_fill
@testset "forward and backward fill" begin
    cat = select(DataFrame((; cat = ["a", missing])), forward_fill(cast_categorical(col("cat"))))
    @test occursin("\n│ cat ", Polars.native_repr(cat))
    @test cat[:cat] == ["a", "a"]

    for (values, forward, backward) in (
            ([1.0, missing, 3.0], [1.0, 1.0, 3.0], [1.0, 3.0, 3.0]),
            ([missing, 1, missing], [missing, 1, 1], [1, 1, missing]),
        )
        df = DataFrame((; a = values))
        @test isequal(collect(select(df, forward_fill(col("a")))[1]), forward)
        @test isequal(collect(select(df, backward_fill(col("a")))[1]), backward)
    end
end

# py-polars: dataframe/test_df.py::test_product
@testset "product of a whole frame" begin
    df = DataFrame(
        (;
            int = UInt16[1, 2, 3], flt = Float32[-1, 12, 9], bool_0 = [true, false, true], bool_1 = [true, true, true],
            str = ["a", "b", "c"],
        )
    )
    @test isequal(columns_of(prod(df)), (int = [6], flt = [-108.0], bool_0 = [0], bool_1 = [1], str = [missing]))
end

# py-polars: dataframe/test_df.py::test_is_between_data_types, ::test_group_by_slice_expression_args
@testset "is_between over dtypes, slices per group" begin
    between(df, args...; kwargs...) = collect(select(df, is_between(args...; kwargs...))[1])

    df = DataFrame(
        (;
            flt = [1.4, 1.2, 2.5], int = [2, 3, 4], str = ["xyz", "str", "abc"],
            date = [Date(2020, 1, 1), Date(2020, 2, 2), Date(2020, 3, 3)],
            datetime = [DateTime(2020, 1, 1), DateTime(2020, 1, 1, 10), DateTime(2020, 1, 1, 12)],
            tm = [Time(10, 30), Time(0, 45), Time(15, 15)],
        )
    )
    @test between(df, col("date"), Date(2019, 1, 1), Date(2020, 2, 5)) == [true, true, false]
    @test between(df, col("datetime"), DateTime(2020, 1, 1, 5), DateTime(2020, 1, 1, 11)) == [false, true, false]
    @test between(df, col("str"), lit("str"), lit("zzz"); closed = :left) == [true, true, false]
    @test between(df, col("tm"), Time(0, 45), Time(10, 30); closed = :right) == [true, false, false]

    df = DataFrame((; groups = [fill("a", 10); fill("b", 20)], vals = 0:29))
    sliced = slice(col("vals"), cast(Polars.len() * 0.1, Int64), fld(Polars.len(), 5))
    out = collect(explode(agg(group_by(lazy(df), "groups"; maintain_order = true), sliced), "vals"))
    @test columns_of(out) == (groups = ["a", "a", "b", "b", "b", "b"], vals = [1, 2, 12, 13, 14, 15])
end

# py-polars: dataframe/test_df.py::test_len_compute, ::test_filter_sequence, ::test_filter_multiple_predicates, ::test_union_with_aliases_4770, ::test_negative_slice_12642
@testset "column lengths after filter, masks, several predicates" begin
    df = with_columns(kitchen_sink_df(), as_struct(col("int"), col("str")) |> alias("struct"))
    for (frame, rows) in ((filter(df, col("int") == 1), 1), (select(df, gather(col("*"), [1, 2])), 2))
        @test all(n -> length(frame[n]) == rows, names(frame))
    end

    a = DataFrame((; a = [1, 2, 3]))
    @test filter(a, lit([true, false, true]))[:a] == [1, 3]
    @test filter(a, lit(BitVector([true, false, true])))[:a] == [1, 3]
    # a bare mask is not an expression
    @test_throws ArgumentError filter(a, [true, false, true])

    df = DataFrame((; a = [1, 1, 1, 2, 2], b = [1, 1, 2, 2, 2], c = [1, 1, 2, 3, 4]))
    expected = (a = [1, 1, 1], b = [1, 1, 2], c = [1, 1, 2])
    @test columns_of(filter(df, col("a") == 1, col("b") <= 2)) == expected
    @test columns_of(filter(df, [col("a") == 1, col("b") <= 2])) == expected
    @test columns_of(filter(df, col("a") == 1, col("b") == 2)) == (a = [1], b = [2], c = [2])
    @test columns_of(filter(df, col("c") < 4, col("a") == 2, col("b") == 2)) == (a = [2], b = [2], c = [3])
    @test columns_of(filter(df, lit([true, false, false, false, true]))) == (a = [1, 2], b = [1, 2], c = [1, 4])
    masks = (lit([true, true, false, true, false]), lit([true, false, true, true, false]))
    @test columns_of(filter(df, masks...)) == (a = [1, 2], b = [1, 2], c = [1, 3])

    lf = lazy(DataFrame((; a = [1, missing], b = [3, 4])))
    both = concat([select(lf, col("a") |> alias("x")), select(lf, col("b") |> alias("x"))])
    @test collect(filter(both, is_not_null(col("x"))))[:x] == [1, 3, 4]

    x = DataFrame((; x = 0:4))
    @test slice(x, -2, 1)[:x] == [3]
    @test head(tail(x, 2), 1)[:x] == [3]
end

# py-polars: dataframe/test_df.py::test_floordiv_truediv
@testset "floor and true division of whole frames" begin
    df = DataFrame((; x = [0, -1, -2, -3], y = [-0.0, -3.0, 5.0, -7.0], z = [10, 3, -5, 7]))
    for n in (3, -3.0)
        floored = select(df, fld(col("*"), n))
        divided = select(df, col("*") / n)
        for c in names(df)
            @test collect(floored[c]) == fld.(collect(df[c]), n)
            # polars divides by a literal by multiplying with its inverse
            @test collect(divided[c]) ≈ collect(df[c]) ./ n
        end
    end

    other = hstack(df, [Series("x2", [2, -2, 2, 3]), Series("y2", [4, 4, -4, 8]), Series("z2", [0.5, 2.0, -2.0, -3.0])])
    for op in (fld, /), c in ("x", "y", "z")
        @test select(other, op(col(c), col(c * "2")))[1] == op.(collect(other[c]), collect(other[c * "2"]))
    end
end

# py-polars: dataframe/test_df.py::test_format_empty_df, ::test_deadlocks_3409
@testset "format of no rows, functions inside lists" begin
    e = DataFrame((; val1 = String[], val2 = String[]))
    e = select(e, cast_categorical(col("val1")), cast_categorical(col("val2")))
    out = select(e, Polars.format("{}:{}", col("val1"), col("val2")) |> alias("cat"))
    @test size(out) == (0, 1)
    @test Tables.schema(out).types == (String,)

    lists = DataFrame((; col1 = [[1, 2, 3]]))
    out = with_columns(lists, Lists.apply(col("col1"), map_elements(identity, element(); return_type = Int64)))
    @test out[:col1] == [[1, 2, 3]]
end

# py-polars: dataframe/test_df.py::test_ceil, ::test_floor, ::test_floor_divide, ::test_round
@testset "ceil, floor, floor division, round" begin
    floats, ints = DataFrame((; a = [1.8, 1.2, 3.0])), DataFrame((; a = [1, 2, 3]))
    @test select(floats, ceil(col("a")))[:a] == [2.0, 2.0, 3.0]
    @test select(floats, floor(col("a")))[:a] == [1.0, 1.0, 3.0]
    for f in (ceil, floor)
        out = select(ints, f(col("a")))
        @test out[:a] == [1, 2, 3]
        @test eltype(out[:a]) == Int64
    end
    @test select(DataFrame((; x = [10.4])), fld(col("x"), 0.5))[1, 1] == fld(10.4, 0.5)
    @test select(floats, round(col("a"), 0))[:a] == [2.0, 1.0, 3.0]
end

# py-polars: dataframe/test_df.py::test_get_column_index, ::test_get_column_after_drop_20119, ::test_dataframe_creation_with_different_series_lengths_19795, ::test_transpose_mixed_list_and_non_list_columns_no_panic_26538, ::test_df_sample_reworked_shuffle_23557
@testset "columns after drop, unequal lengths, transpose of lists, seeded sample" begin
    ab = DataFrame((; a = ["A"], b = ["B"], c = ["C"]))
    @test get_column(drop(ab, "a"), "c") == ["C"]
    @test_throws ArgumentError DataFrame((; a = [1, 2], b = [1]))
    @test_throws PolarsError DataFrame([Series("a", [1, 2]), Series("b", [1])])

    mixed = DataFrame((; a = [[1, 2], [3, 4]], b = [[5, 6], [7, 8]], c = ["foo", "bar"], d = [["baz"], ["qux"]]))
    @test_throws PolarsError transpose(mixed)

    x = DataFrame((; x = [1, 2, 3, 4]))
    @test select(x, sample_n(col("x"), 2; shuffle = false, seed = 0))[:x] == [1, 2]
    out = select(x, sample_n(col("x"), 2; shuffle = true, seed = 0))[:x]
    @test length(out) == 2 && issubset(out, 1:4)
end

# py-polars: dataframe/test_df.py::test_init_empty, ::test_init_series_edge_cases, ::test_from_records_u64_12329, ::test_from_records_with_schema_overrides_12032
@testset "construction: empty input, Series list, large unsigned integers" begin
    for empty in (DataFrame((;)), DataFrame(Tables.table(zeros(0, 0))), DataFrame(Series[]), DataFrame([]), DataFrame(), DataFrame(Dict{Any, Any}()))
        @test size(empty) == (0, 0)
        @test names(empty) == String[]
    end

    df = DataFrame([Series("a", [1, 2, 3]), Series("b", [4, 5, 6])])
    @test Tables.schema(df) == Tables.Schema((:a, :b), (Int64, Int64))
    @test columns_of(df) == (a = [1, 2, 3], b = [4, 5, 6])
    @test_throws PolarsError DataFrame([Series("a", [1, 2, 3]), Series("a", [4, 5, 6])])

    records = DataFrame([(id = 1, value = UInt64(9223372036854775807) + 1)])
    @test eltype(records[:value]) == UInt64
    @test records[1, "value"] == 0x8000000000000000

    typed = DataFrame((; a = UInt32[0, 1], b = UInt32[2, 1]))
    @test Tables.schema(typed).types == (UInt32, UInt32)
    @test Tables.rowtable(typed) == [(a = 0, b = 2), (a = 1, b = 1)]
end

# py-polars: dataframe/test_df.py::test_from_generator_or_iterable, ::test_from_rows, ::test_from_rows_of_dicts
@testset "construction from generators and rows" begin
    gen(n) = ((col1 = string(i), col2 = i) for i in 0:(n - 1))
    out = DataFrame(gen(3))
    @test columns_of(out) == (col1 = ["0", "1", "2"], col2 = [0, 1, 2])
    @test size(DataFrame(gen(0)), 1) == 0

    late = DataFrame((c1 = missing, c2 = [string("x", i % 100)]) for i in 0:999)
    @test Tables.schema(late).types == (Missing, Vector{Union{Missing, String}})
    @test isequal(Tables.rowtable(tail(late, 2)), [(c1 = missing, c2 = ["x98"]), (c1 = missing, c2 = ["x99"])])
    mixed = DataFrame((c1 = x,) for x in Any[collect(0:99); 1.1])
    @test Tables.schema(mixed).types == (Float64,)
    @test tail(mixed, 2)[:c1] == [99.0, 1.1]

    tuples = DataFrame([(1, 2, "foo"), (2, 3, "bar")])
    @test Tables.rowtable(tuples) == Tables.rowtable(DataFrame((; var"1" = [1, 2], var"2" = [2, 3], var"3" = ["foo", "bar"])))

    rows = [(a = 1, b = 2), (b = 1, a = 2), (a = 1, b = 2)]
    @test columns_of(DataFrame(rows)) == (a = [1, 2, 1], b = [2, 1, 2])
end

# py-polars: dataframe/test_df.py::test_from_arrow, ::test_from_arrow_struct_column, ::test_list_of_list_of_struct
@testset "from Arrow.jl tables" begin
    nested = (a = [[(x = 1, y = "a"), (x = 2, y = "b")]], s = [(f = 1,)])
    df = DataFrame(Arrow.Table(Arrow.tobuffer(nested)))
    @test isequal(collect(df[:a]), nested.a)
    @test isequal(collect(df[:s]), nested.s)

    lol = [[[(a = 1,)]]]
    df = DataFrame(Arrow.Table(Arrow.tobuffer((; x = lol))))
    @test isequal(collect(df[:x]), lol)
    empty = DataFrame(Arrow.Table(Arrow.tobuffer((; x = empty!(copy(lol))))))
    @test size(empty) == (0, 1)

    batches = Tables.partitioner([(a = [1, 2], b = [3, 4]), (a = [5], b = [6])])
    df = DataFrame(Arrow.Table(Arrow.tobuffer(batches)))
    @test columns_of(df) == (a = [1, 2, 5], b = [3, 4, 6])
end

# py-polars: dataframe/test_df.py::test_init_datetimes_with_timezone, ::test_init_physical_with_timezone
@testset "time zones set on columns" begin
    df = DataFrame((; d1 = [DateTime(2022, 10, 10, 6)], d2 = [DateTime(2022, 10, 10, 20)]))
    out = select(
        df, Dt.replace_time_zone(col("d1"), "Asia/Tokyo"),
        Dt.replace_time_zone(col("d2"), "America/New_York"),
    )
    text = Polars.native_repr(out)
    @test occursin("datetime[μs, Asia/Tokyo]", text)
    @test occursin("datetime[μs, America/New_York]", text)
    @test occursin("2022-10-10 06:00:00 JST", text)
    @test occursin("2022-10-10 20:00:00 EDT", text)

    utc = DataFrame((; d = [DateTime(2022, 10, 12, 12, 30)]))
    for unit in (:ms, :us, :ns)
        out = select(
            utc, alias(cast_datetime(col("d"); time_unit = unit, time_zone = "Asia/Dubai"), "d1"),
            alias(cast_datetime(col("d"); time_unit = unit, time_zone = "Asia/Tokyo"), "d2"),
        )
        @test columns_of(select(out, cast(col("d1"), Int64), cast(col("d2"), Int64)))[1] ==
            columns_of(select(out, cast(col("d2"), Int64)))[1]
        text = Polars.native_repr(out)
        @test occursin("2022-10-12 16:30:00 +04", text)
        @test occursin("2022-10-12 21:30:00 JST", text)
    end
end

# py-polars: dataframe/test_df.py::test_init_vs_strptime_consistency, ::test_init_vs_strptime_consistency_converts
@testset "parsed offsets convert to a time zone like constructed instants" begin
    df = DataFrame((; s = ["2020-01-01 00:00-08:00"]))
    parsed = Strings.to_datetime(col("s"); format = "%Y-%m-%d %H:%M%:z")
    utc = select(df, parsed)
    @test Polars.item(select(utc, cast(col("s"), Int64))) == 1577865600000000
    @test occursin("2020-01-01 08:00:00 UTC", Polars.native_repr(utc))
    la = select(df, Dt.convert_time_zone(parsed, "America/Los_Angeles"))
    text = Polars.native_repr(la)
    @test occursin("datetime[μs,", text) && occursin("America/Los_Angeles]", text)
    @test occursin("2020-01-01 00:00:00 PST", text)

    naive = DataFrame((; s = [DateTime(2020, 1, 1)]))
    @test naive == select(DataFrame((; s = ["2020-01-01 00:00"])), Strings.to_datetime(col("s"); format = "%Y-%m-%d %H:%M"))
end

# py-polars: dataframe/test_rows.py::test_rows, ::test_iter_rows
@testset "iterating rows" begin
    df = DataFrame((; a = [1, 2], b = [1, 2]))
    @test Tables.rowtable(df) == [(a = 1, b = 1), (a = 2, b = 2)]
    @test [(row.a, row.b) for row in Tables.rows(df)] == [(1, 1), (2, 2)]
    with_null = with_columns(df, lit(missing) |> alias("c"))
    @test Tables.schema(with_null).types == (Int64, Int64, Missing)
    @test isequal(Tables.rowtable(with_null), [(a = 1, b = 1, c = missing), (a = 2, b = 2, c = missing)])

    chunked = concat([DataFrame((; id = [i], x = [string(i)])) for i in 1:3])
    @test Tables.rowtable(chunked) == [(id = i, x = string(i)) for i in 1:3]
    split = select(DataFrame((; s = ["a:b", "c:d"])), Strings.splitn(col("s"), ":", 2) |> alias("s"))
    @test Tables.rowtable(split) == [(s = (field_0 = "a", field_1 = "b"),), (s = (field_0 = "c", field_1 = "d"),)]
end

# py-polars: dataframe/test_repr.py::test_repr
@testset "repr of a frame is the compact form" begin
    @test repr(kitchen_sink_df()) == "4×6 DataFrame"
    @test repr(DataFrame((; a = Int[], b = String[]))) == "0×2 DataFrame"
    @test repr(DataFrame((;))) == "0×0 DataFrame"
end

# py-polars has no `summary`, and its frames are unhashable: both follow from their definitions
@testset "summary, hash, clone and dtype" begin
    make() = DataFrame((; a = [1, missing, 3], b = [NaN, 1.0, missing]))
    @test summary(make()) == "3×2 DataFrame"
    @test summary(filter(make(), lit(false))) == "0×2 DataFrame"
    @test summary(select(make(), Selectors.empty())) == "0×0 DataFrame"

    # equal frames, missing and NaN included, are one key
    @test hash(make()) == hash(make()) != hash(rename(make(), "a" => "z"))
    @test Dict(make() => 1, make() => 2) == Dict(make() => 2)
    @test !haskey(Dict(make() => 1), head(make(), 2))

    # py-polars docs: LazyFrame.clone
    lf = lazy(DataFrame((; a = [missing, 2, 3, 4], b = [0.5, missing, 2.5, 13.0], c = [true, true, false, missing])))
    cloned = Polars.clone(lf)
    @test cloned !== lf
    @test isequal(columns_of(collect(cloned)), columns_of(collect(lf)))
    @test collect_schema(Polars.clone(filter(lf, lit(false)))) == collect_schema(lf)
    @test size(collect(Polars.clone(filter(lf, lit(false))))) == (0, 3)

    @test Polars.dtype(Series("e", Int64[])) == Polars.API.PolarsValueTypeInt64
    @test Polars.dtype(Series("n", [missing, missing])) == Polars.API.PolarsValueTypeNull
end
