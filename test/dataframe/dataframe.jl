# Frame-level behaviour ported from py-polars' tests/unit/dataframe/.

import Arrow

# the columns of a frame, to compare values in one assertion
_cols(df) = NamedTuple(Symbol(n) => collect(df[n]) for n in names(df))
# py-polars: dataframe/test_df.py::test_comparisons, dataframe/test_equals.py::test_equals, ::test_equals_bad_input_type
@testset "DataFrame equality, and elementwise comparison through expressions" begin
    df = DataFrame((; a = [1, 2], b = [3, 4]))
    s = Series("s", [3, 1])
    @test _cols(select(df, col("*") >= s)) == (a = [false, true], b = [true, true])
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
    # dtypes are not compared, and null equals null
    nulls = DataFrame((; foo = [1, 2, missing], bar = [6.0, 7.0, missing], ham = ["a", "b", missing]))
    @test nulls == with_columns(nulls, cast(col("foo"), Int8))
    @test nulls == with_columns(nulls, cast_categorical(col("ham")))
    @test (nulls == nulls) === true
    @test df1 != lazy(df1)
    @test df1 != df1[:foo]
end

# py-polars: dataframe/test_df.py::test_column_selection, ::test_to_series, ::test_to_series_bad_inputs, ::test_iter_columns, ::test_series_iter_over_frame, ::test_dataframe_membership_operator, ::test_mixed_sequence_selection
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
    @test _cols(mixed) == (a = [1, 2], b = [3, 4], literal = ["c", "c"])
end

# py-polars: dataframe/test_getitem.py::test_df_getitem, ::test_df_getitem_extended, ::test_df_getitem_numpy, ::test_df_getitem_5343, ::test_df_getitem_col_single_name, ::test_df_getitem_col_single_index, ::test_df_getitem_col_two_entries, ::test_df_getitem_col_multiple_names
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
    @test_throws MethodError df[[true, false, true], [false, true]]

    ext = DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0], c = ["a", "b", "c"]))
    @test ext[2, 3] == "b"
    @test ext[2, 2] == 2.0
    @test ext[3, 1] == 3
    @test [ext[i, "c"] for i in 1:3] == ["a", "b", "c"]
    @test _cols(select(ext, col(names(ext)[1:2]))) == (a = [1, 2, 3], b = [1.0, 2.0, 3.0])
    @test names(select(ext, names(ext)[[false, true, true]])) == ["b", "c"]

    xy = DataFrame((; x = [1.0], y = [1.0]))
    @test select(xy, "x", "y") == xy
end

# py-polars: dataframe/test_getitem.py::test_df_getitem_col_multiple_indices, ::test_df_getitem_col_range, ::test_df_getitem_col_empty_inputs, ::test_df_getitem_col_invalid_inputs, ::test_df_getitem_col_mixed_inputs, ::test_df_getitem_col_boolean_mask
@testset "selecting columns by position, nothing, and bad keys" begin
    df = DataFrame((; a = [1, 2], b = [3, 4], c = [5, 6], d = [7, 8]))
    # 1-based, unlike py-polars
    for (indices, wanted) in (
            ((1,), ["a"]), ((1, 4), ["a", "d"]), ((2, 3, 4), ["b", "c", "d"]), ((1, 2), ["a", "b"]),
            ((3, 4), ["c", "d"]), ((4, 2), ["d", "b"]),
        )
        out = select(df, Selectors.by_index(indices...))
        @test names(out) == wanted
        @test all(out[n] == df[n] for n in wanted)
    end
    for nothing_selected in (select(df, String[]), select(df, []), select(df, Selectors.by_index()))
        @test size(nothing_selected) == (0, 0)
    end
    # no mask argument: the names are masked instead
    abc = DataFrame((; a = [1, 2], b = [3, 4], c = [5, 6]))
    @test select(abc, names(abc)[[true, false, true]]) == select(abc, "a", "c")
    @test_throws MethodError select(df, [0.0, 1.0])
    @test_throws MethodError select(df, Dict())
    @test_throws MethodError select(df, ["a", 2])
    @test_throws MethodError select(df, [1, "c"])
end

# py-polars: dataframe/test_getitem.py::test_df_getitem, ::test_df_getitem_numpy, ::test_df_getitem_extended, ::test_df_getitem_row_range, ::test_df_getitem_row_range_single_input, ::test_df_getitem_row_empty_list_single_input, ::test_df_getitem_row_invalid_inputs, ::test_df_getitem_row_slice, dataframe/test_df.py::test_select_oob_row_20775
@testset "selecting rows through gather and slice" begin
    df = DataFrame((; a = [1.0, 2.0, 3.0, 4.0], b = [3, 4, 5, 6]))
    rows(indices) = _cols(select(df, gather(col("*"), indices)))
    # `gather` takes 0-based indices, negative ones counting from the end
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
        @test rows(Series("i", T[1, 0, 3, 2, 3, 0])) == (a = [2.0, 1.0, 4.0, 3.0, 4.0, 1.0], b = [4, 3, 6, 5, 6, 3])
        @test size(select(df, gather(col("*"), Series("i", T[])))) == (0, 2)
    end
    for T in (Int8, Int16, Int32, Int64)
        @test rows(Series("i", T[-1, 0, -3, -2, 3, -4])) == (a = [4.0, 1.0, 2.0, 3.0, 4.0, 1.0], b = [6, 3, 4, 5, 6, 3])
    end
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

# py-polars: dataframe/test_df.py::test_sort, ::test_sort_multi_output_exprs_01
@testset "sort by selectors and regex columns" begin
    df = DataFrame((; a = [2, 1, 3], b = [1, 2, 3]))

    df = DataFrame(
        (;
            dts = [Date(2077, 10, 3), Date(2077, 10, 2), Date(2077, 10, 2)], strs = ["abc", "def", "ghi"],
            vals = [10.5, 20.3, 15.7],
        )
    )
    ascending = (dts = [Date(2077, 10, 2), Date(2077, 10, 2), Date(2077, 10, 3)], strs = ["ghi", "def", "abc"], vals = [15.7, 20.3, 10.5])
    T, N, B = Selectors.temporal(), Selectors.numeric(), Selectors.binary()
    @test _cols(sort(df, col("^(d|v).*\$"))) == ascending
    @test _cols(sort(df, T | N)) == ascending
    @test _cols(sort(df, T, N, B)) == ascending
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
    for (by, rev, multi, multi_rev, z) in (
            (
                ["w", "x", "y", "z"], [false, false, true, true], [Selectors.integer(), Selectors.string()], [false, true],
                ["y", "x", "y", "x", "x", "y", "x", "y"],
            ),
            (
                ["w", "y", "z"], [true, true, false], [col("^(w|y)\$"), col("^z.*\$")], [true, false],
                ["x", "y", "x", "y", "x", "y", "x", "y"],
            ),
            (
                ["z", "w", "x"], [true, false, false], [col("z"), Selectors.numeric()], [true, false],
                ["y", "y", "y", "y", "x", "x", "x", "x"],
            ),
        )
        explicit = sort(df, by...; rev)
        @test collect(explicit[:z]) == z
        @test sort(df, multi...; rev = multi_rev) == explicit
    end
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
    df = DataFrame((; int_nulls = [1, missing, 3], floats = [1.0, 2.0, 3.0]))

    df = DataFrame((; x = [0, 0, 0, 1, 1, 2], y = [9, 9, 8, 7, 6, 6]))
    x, y = col("x"), col("y")
    @test positions(df, x, y; rev = [false, true]) == [0, 1, 2, 3, 4, 5]
end

# py-polars: dataframe/test_df.py::test_assignment, ::test_assign, ::test_replace_column, ::test_insert_column, ::test_with_columns_dict_direct_typeerror, ::test_with_columns_dict_unpacking, ::test_with_columns_generator_alias
@testset "replacing and inserting columns through with_columns/select" begin
    df = DataFrame((; foo = [1, 2, 3], bar = [2, 3, 4]))
    df = with_columns(df, col("foo") |> alias("foo"))
    @test names(df) == ["foo", "bar"]
    df = with_columns(df, when(col("foo") > 1, lit(9), col("foo")) |> alias("foo"))
    @test df[:foo] == [1, 9, 9]
    @test with_columns(DataFrame((; a = [1, 2, 3])), col("a") * 2)[:a] == [2, 4, 6]

    r = with_columns(DataFrame((; x = [1, 2, 3], y = [2, 3, 4])), lit(Series("x", [4, 5, 6])))
    @test _cols(r) == (x = [4, 5, 6], y = [2, 3, 4])

    z = DataFrame((; z = [3, 4, 5]))
    out = select(z, lit(Series("x", [1, 2, 3])), lit(Series("y", [2, 3, 4])), col("z"))
    @test names(out) == ["x", "y", "z"]
    @test _cols(out) == (x = [1, 2, 3], y = [2, 3, 4], z = [3, 4, 5])
    id = DataFrame((; id = ["xx", "yy", "zz"], v1 = [5, 4, 6], v2 = [7, 3, 3]))
    out = select(id, "id", (col("v2") - col("v1")) |> alias("v0"), "v1", "v2", (col("v1") * col("v2")) |> alias("v3"))
    @test names(out) == ["id", "v0", "v1", "v2", "v3"]
    @test out[:v0] == [2, -1, -3]
    @test out[:v3] == [35, 12, 18]
end

# py-polars: dataframe/test_df.py::test_gather_every, ::test_gather_every_agg, ::test_shift, ::test_multiple_columns_drop, ::test_arg_where, ::test_explode, ::test_explode_empty
@testset "gather_every, shift, drop, positions of true values, explode" begin
    df = DataFrame((; a = [1, 2, 3, 4], b = ["w", "x", "y", "z"]))
    @test _cols(select(df, gather_every(col("*"), 2))) == (a = [1, 3], b = ["w", "y"])
    @test _cols(select(df, gather_every(col("*"), 2; offset = 1))) == (a = [2, 4], b = ["x", "z"])
    g = DataFrame((; g = [1, 1, 1, 2, 2, 2], a = ["a", "b", "c", "d", "e", "f"]))
    out = sort(collect(agg(group_by(lazy(g), col("g")), gather_every(col("a"), 2))), "g")
    @test out[:g] == [1, 2]
    @test out[:a] == [["a", "c"], ["d", "f"]]

    shifted = select(DataFrame((; A = ["a", "b", "c"], B = [1, 3, 5])), shift(col("*"), 1))
    @test isequal(_cols(shifted), (A = [missing, "a", "b"], B = [missing, 1, 3]))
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

# py-polars: dataframe/test_df.py::test_hstack_list_of_series, ::test_hstack_dataframe, ::test_map_columns
@testset "hstack and columnwise map" begin
    df = DataFrame((; a = [2, 1, 3], b = ["a", "b", "c"]))

    df2 = DataFrame((; c = [2, 1, 3], d = ["a", "b", "c"]))
    expected = (a = [2, 1, 3], b = ["a", "b", "c"], c = [2, 1, 3], d = ["a", "b", "c"])
    @test _cols(concat([df, df2]; how = :horizontal)) == expected

    df = DataFrame((; foo = [1, 2, 3], bar = [6, missing, 8]))
    mul_add(name) = map_batches(s -> collect(s) .* 3 .+ 1, col(name); return_type = Int64)
    out = with_columns(df, mul_add("foo"), mul_add("bar"))
    @test isequal(_cols(out), (foo = [4, 7, 10], bar = [19, missing, 25]))
end

# py-polars: dataframe/test_df.py::test_file_buffer
@testset "CSV bytes read as CSV, and not as parquet" begin
    path = joinpath(mktempdir(), "f")
    write(path, "1,2,3,4,5,6\n7,8,9,10,11,12")
    @test size(read_csv(path; has_header = false)) == (2, 6)
    @test_throws PolarsError read_parquet(path)
end

# py-polars: dataframe/test_df.py::test_df_stats, ::test_df_fold, ::test_fold_filter, ::test_filter_with_all_expansion
@testset "frame statistics, horizontal folds and filters over all columns" begin
    df = DataFrame((; a = [2, 1, 3], b = [1, 2, 3], c = [1.0, 2.0, 3.0]))

    df = DataFrame((; b = [1, 2, missing], c = [1, 2, missing], a = [missing, missing, missing]))
    @test size(filter(df, !all_horizontal(is_null(col("*"))))) == (2, 3)
end

# py-polars: dataframe/test_df.py::test_head_group_by
@testset "head and tail within groups" begin
    df = DataFrame(
        (;
            commodity = [fill("Wheat", 4); fill("Corn", 5)], location = [fill("StPaul", 3); fill("Chicago", 6)],
            seller = ["Bob", "Charlie", "Susan", "Paul", "Ed", "Mary", "Paul", "Charlie", "Norman"],
            price = [1.0, 0.7, 0.8, 0.55, 2.0, 3.0, 2.4, 1.8, 2.1],
        )
    )
    grouped = group_by(lazy(sort(df, "price"; rev = true)), "commodity", "location"; maintain_order = true)
    out = explode(
        collect(agg(grouped, head(col("seller"), 2), head(col("price"), 2))), ["seller", "price"]; empty_as_null = false,
    )
    @test Tables.rowtable(out) == [
        (commodity = "Corn", location = "Chicago", seller = "Mary", price = 3.0),
        (commodity = "Corn", location = "Chicago", seller = "Paul", price = 2.4),
        (commodity = "Wheat", location = "StPaul", seller = "Bob", price = 1.0),
        (commodity = "Wheat", location = "StPaul", seller = "Susan", price = 0.8),
        (commodity = "Wheat", location = "Chicago", seller = "Paul", price = 0.55),
    ]

    df = DataFrame((; letters = ["c", "c", "a", "c", "a", "b"], nrs = 1:6))
    for (f, nrs) in ((tail, [3, 5, 6, 2, 4]), (head, [3, 5, 6, 1, 2]))
        out = sort(collect(explode(agg(group_by(lazy(df), "letters"), f(col("nrs"), 2)), "nrs")), "letters")
        @test _cols(out) == (letters = ["a", "a", "b", "c", "c"], nrs = nrs)
    end
end

# py-polars: dataframe/test_df.py::test_null_count, ::test_is_null_is_not_null, ::test_is_nan_is_not_nan, ::test_is_finite_is_infinite, ::test_is_finite_is_infinite_null_series, ::test_is_nan_null_series, ::test_len
@testset "null, NaN and infinity predicates on frames" begin
    n = null_count(DataFrame((; a = [2, 1, 3], b = ["a", "b", missing])))
    @test Tables.rowtable(n) == [(a = 0, b = 1)]
    df = DataFrame((; nrs = [1, 2, missing]))

    df = DataFrame((; a = [missing, missing, missing]))
    out = select(
        df, is_finite(col("a")) |> alias("finite"), is_infinite(col("a")) |> alias("infinite"),
        is_nan(col("a")) |> alias("nan"),
    )
    @test collect_schema(lazy(out)).types == ntuple(_ -> Union{Missing, Bool}, 3)
    @test all(n -> isequal(collect(out[n]), [missing, missing, missing]), names(out))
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
    out = cast(df, Dict("b" => Float64, "c" => String, "d" => DateTime))

    numeric, temporal = Selectors.as_expr(Selectors.numeric()), Selectors.as_expr(Selectors.temporal())
    out = with_columns(df, cast(numeric, UInt8), cast(temporal, String))
    @test isequal(
        _cols(out),
        (a = [1, 2, 3], b = [4, 5, missing], c = [true, false, true], d = ["2020-01-02", "2021-03-04", "2022-05-06"]),
    )
    @test eltype(out[:a]) == UInt8

    @test isequal(
        _cols(cast(df, String)),
        (
            a = ["1.0", "2.5", "3.0"], b = ["4", "5", missing], c = ["true", "false", "true"],
            d = ["2020-01-02", "2021-03-04", "2022-05-06"],
        ),
    )
end

# py-polars: dataframe/test_df.py::test_duration_arithmetic, ::test_literal_series, ::test_write_csv
@testset "duration arithmetic, a literal Series, CSV text" begin
    df = DataFrame((; a = [DateTime(2022, 1, 1), DateTime(2022, 1, 2)]))
    d1 = duration(days = 3, microseconds = 987000)
    d2 = duration(days = 6, milliseconds = 987)
    out = with_columns(df, (lit(df[:a]) + d1) |> alias("b"), (col("a") + d2) |> alias("c"))
    @test out[:a] == df[:a]
    @test out[:b] == [DateTime(2022, 1, 4, 0, 0, 0, 987), DateTime(2022, 1, 5, 0, 0, 0, 987)]
    @test out[:c] == [DateTime(2022, 1, 7, 0, 0, 0, 987), DateTime(2022, 1, 8, 0, 0, 0, 987)]

    df = DataFrame(
        (;
            a = Float64.(Float32[21.7, 21.8, 21]), b = Int8[1, 3, 2], c = ["reg1", "reg2", "reg3"],
            d = [DateTime(2022, 8, 16), DateTime(2022, 8, 17), DateTime(2022, 8, 18)],
        )
    )
    df = with_columns(df, Dt.cast_time_unit(col("d"); time_unit = :ns))
    lf = with_columns(lazy(df), lit(Series("e", Int32[2, 1, 3])))
    out = collect(with_columns(lf, cast(col("e"), Float32)))
    @test Tables.schema(out).types == (Float64, Int8, String, DateTime, Float32)
    @test occursin("datetime[ns]", Polars.native_repr(out))
    @test out[:a] ≈ [21.7, 21.8, 21.0] atol = 1.0e-5
    @test out[:d] == [DateTime(2022, 8, 16), DateTime(2022, 8, 17), DateTime(2022, 8, 18)]
    @test out[:e] == [2.0, 1.0, 3.0]

    df = DataFrame((; foo = 1:5, bar = 6:10, ham = ["a", "b", "c", "d", "e"]))
    io = IOBuffer()
    write_csv(io, df)
end

# py-polars: dataframe/test_df.py::test_join_dates, ::test_asof_cross_join, ::test_join_bad_input_type, ::test_join_where, ::test_join_where_bad_input_type, ::test_join_suffixes, ::test_asof_by_multiple_keys, ::test_asof_bad_input_type
@testset "joins: datetime keys, suffixes, inequality predicates, wrong types" begin
    # no `join_where`: a cross join and a filter give the same rows
    east = DataFrame((; id = [100, 101, 102], dur = [120, 140, 160], rev = [12, 14, 16], cores = [2, 8, 4]))
    west = DataFrame((; t_id = [404, 498, 676, 742], time = [90, 130, 150, 170], cost = [9, 13, 15, 16], cores = [4, 2, 1, 4]))
    lf = filter(crossjoin(lazy(east), lazy(west)), [col("dur") < col("time"), col("rev") < col("cost")])
    out = sort(collect(lf), "id", "t_id")
    @test _cols(out) == (
        id = [100, 100, 100, 101, 101], dur = [120, 120, 120, 140, 140], rev = [12, 12, 12, 14, 14],
        cores = [2, 2, 2, 8, 8], t_id = [498, 676, 742, 676, 742], time = [130, 150, 170, 150, 170],
        cost = [13, 15, 16, 15, 16], cores_right = [2, 1, 4, 1, 4],
    )

    a = DataFrame((; A = [1], B = [1]))
    for join in (innerjoin, leftjoin, outerjoin)
        @test join(a, a, "A"; suffix = "_y")[:B_y] == [1]
    end
    @test crossjoin(a, a; suffix = "_y")[:B_y] == [1]
    @test join_asof(a, a, "A"; suffix = "_y")[:B_y] == [1]

    lhs = DataFrame((; a = [-20, -19, 8, 12, 14], by = [1, 1, 2, 2, 2], by2 = [1, 1, 2, 2, 2]))
    rhs = DataFrame((; a = [-19, -15, 3, 5, 13], by = [1, 1, 2, 2, 2], by2 = [1, 1, 2, 2, 2]))
    out = join_asof(lhs, rhs, "a"; by = ["by", "by2"], strategy = :backward)
end

# py-polars: dataframe/test_df.py::test_str_concat, ::test_dot_product, ::test_dot, ::test_add_string
@testset "string concatenation and dot products" begin
    df = DataFrame((; nrs = [1, 2, 3, 4], name = ["ham", "spam", "foo", missing]))
    out = with_columns(df, (lit("Dr. ") + col("name")) |> alias("graduated_name"))
    @test isequal(collect(out[:graduated_name]), ["Dr. ham", "Dr. spam", "Dr. foo", missing])

    df = DataFrame((; a = [1, 2, 3, 4], b = [2, 2, 2, 2]))

    df = DataFrame((; a = ["hi", "there"], b = ["hello", "world"]))
    @test _cols(select(df, col("*") + " hello")) == (a = ["hi hello", "there hello"], b = ["hello hello", "world hello"])
    @test _cols(select(df, keep_name(lit("hello ") + col("*")))) ==
        (a = ["hello hi", "hello there"], b = ["hello hello", "hello world"])
end

# py-polars: dataframe/test_df.py::test_unique_unit_rows, ::test_unique_on_sorted, ::test_unique, ::test_panic, ::test_horizontal_agg, ::test_slicing
@testset "unique variants, horizontal aggregation, filtering strings" begin
    df = DataFrame((; a = [1], b = Union{Float32, Missing}[missing]))
    @test isequal(_cols(unique(df, "a")), (a = [1], b = [missing]))
    @test all(c -> Polars.item(select(df, n_unique(col(c)))) == 1, ["a", "b"])

    df = DataFrame((; a = [1, 1, 3], b = [1, 2, 3]))
    for subset in (["a"], names(select(df, Selectors.starts_with("x", "a"))))
        @test _cols(unique(df, subset; keep = :last, maintain_order = true)) == (a = [1, 3], b = [2, 3])
    end

    df = DataFrame((; a = [1, 2, 2, 2], b = [3, 4, 4, 4], c = [5, 6, 7, 7]))
    for (subset, keep, mask) in (
            (String[], :first, [true, true, true, false]), (["a"], :first, [true, true, false, false]),
            (["a", "b"], :first, [true, true, false, false]), (["a", "b"], :last, [true, false, false, true]),
            (["a", "b"], :none, [true, false, false, false]),
        )
        out = sort(unique(df, subset; keep, maintain_order = true), col("a"), col("b"), col("c"))
        @test out == filter(df, lit(mask))
    end

    a = DataFrame((; col1 = [fill("a", 500); fill("b", 500)]))
    @test size(filter(a, col("col1") != "b")) == (500, 1)

    df = DataFrame((; a = [1, missing, 3], b = [1, 2, 3]))
    ab = (col("a"), col("b"))
    @test select(df, sum_horizontal(ab...))[1] == [2, 2, 6]
    @test isequal(collect(select(df, sum_horizontal(ab...; ignore_nulls = false))[1]), [2, missing, 6])
    @test isequal(collect(select(df, mean_horizontal(ab...; ignore_nulls = false))[1]), [1.0, missing, 3.0])

    df = DataFrame(
        (;
            d = repeat(["u", "u", "d", "c", "c", "d", "d"], 20),
            v1 = repeat([missing, "help", missing, missing, missing, missing, missing], 20),
        )
    )
    @test size(select(filter(df, col("d") != "d"), unique(col("v1")))) == (2, 1)
end

# py-polars: dataframe/test_df.py::test_group_by_cat_list, ::test_group_by_agg_n_unique_floats, ::test_group_by_agg_n_unique_empty_group_idx_path, ::test_group_by_agg_n_unique_empty_group_slice_path
@testset "group_by: categorical lists and n_unique" begin
    df = DataFrame((; str_column = ["a", "b", "b", "a", "b"], int_column = [1, 1, 2, 2, 3]))
    df = with_columns(df, cast_categorical(col("str_column")) |> alias("cat_column"))
    g = collect(agg(group_by(lazy(df), "int_column"; maintain_order = true), col("cat_column")))
    out = select(explode(g, "cat_column"; empty_as_null = false), "cat_column")
    @test occursin("\n│ cat ", Polars.native_repr(out))
    @test out[1, 1] == "a"

    df = DataFrame((; a = [1, 1, 3], b = [1.0, 2.0, 2.0]))
    for T in (Float32, Float64)
        out = collect(agg(group_by(lazy(df), "a"; maintain_order = true), n_unique(cast(col("b"), T))))
        @test out[:b] == [2, 1]
    end

    for (filt, counts) in (([true, true, true, false, false, false], [3, 0]), (fill(false, 6), [0, 0]))
        df = DataFrame((; key = [1, 1, 1, 2, 2, 2], value = 1:6, filt))
        out = collect(
            agg(group_by(lazy(df), "key"; maintain_order = true), n_unique(filter(col("value"), "filt")) |> alias("n_unique")),
        )
        @test _cols(out) == (key = [1, 2], n_unique = counts)
        @test eltype(out[:n_unique]) == UInt32
    end
end

# py-polars: dataframe/test_df.py::test_select_by_dtype, ::test_first_last_nth_expressions, ::test_selection_misc
@testset "selecting by dtype and position, literals" begin
    k = kitchen_sink_df()
    ints = select(k, as_struct(Selectors.integer()) |> alias("ints"))
    @test isequal(collect(ints[:ints]), [(int = 1,), (int = 2,), (int = 3,), (int = missing,)])

    fc = select(fruits_cars_df(), "A", "fruits", "B", "cars")
    # `nth` is 1-based; there is no `first()`/`last()` column expression
    @test [only(names(select(fc, nth(i)))) for i in (1, -1, 2, -2)] == ["A", "cars", "fruits", "B"]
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
@testset "multi-column expressions against single and multiple columns" begin
    df = DataFrame((; a = [1, 2, 3, 4], b = [5, 6, 7, 8], c = [9, 10, 11, 12], foo = UInt8[13, 14, 15, 16]))
    abc, rest, regex = col("a", "b", "c"), Selectors.as_expr(exclude("foo")), col("^\\w\$")
    out = select(df, suffix(abc, "_list"), suffix(rest, "_wild"), suffix(regex, "_regex"))
    @test names(out) == [n * s for s in ("_list", "_wild", "_regex") for n in ("a", "b", "c")]
    times_foo = (a = [13, 28, 45, 64], b = [65, 84, 105, 128], c = [117, 140, 165, 192])
    squares = (a = [1, 4, 9, 16], b = [25, 36, 49, 64], c = [81, 100, 121, 144])
    for multi in (abc, rest, regex)
        @test _cols(select(df, multi * col("foo"))) == times_foo
        @test _cols(select(df, multi * multi)) == squares
    end

    integers = Selectors.as_expr(Selectors.integer())
    out = select(
        df, as_struct(regex) |> alias("re"), as_struct(suffix(mod(integers, 2), "_is_odd")) |> alias("odd"),
        as_struct(suffix(max(col("*")), "_max")) |> alias("maxes"),
    )
    maxes = (a_max = 4, b_max = 8, c_max = 12, foo_max = 16)
    @test Tables.rowtable(head(out, 2)) == [
        (re = (a = 1, b = 5, c = 9), odd = (a_is_odd = 1, b_is_odd = 1, c_is_odd = 1, foo_is_odd = 1), maxes = maxes),
        (re = (a = 2, b = 6, c = 10), odd = (a_is_odd = 0, b_is_odd = 0, c_is_odd = 0, foo_is_odd = 0), maxes = maxes),
    ]
end

# py-polars: dataframe/test_df.py::test_with_row_index, ::test_with_row_index_bad_offset, ::test_with_row_index_bad_offset_lazy
@testset "with_row_index: eager and lazy, bad offsets" begin
    df = DataFrame((; a = [1, 1, 3], b = [1.0, 2.0, 2.0]))
    for frame in (df, lazy(df))
        @test_throws PolarsError with_row_index(frame; offset = -1)
        @test_throws PolarsError with_row_index(frame; offset = 2^32)
        @test_throws InexactError with_row_index(frame; offset = big(2)^64)
    end
end

# py-polars: dataframe/test_df.py::test_group_by_order_dispatch, ::test_partitioned_group_by_order
@testset "group_by keeps the order of first appearance" begin
    df = DataFrame((; x = ["b", "a", "b"], y = 0:2))
    for name in ("len", "n", "")
        kept = collect(agg(group_by(lazy(df), "x"; maintain_order = true), alias(Polars.len(), name)))
        sorted = sort(collect(agg(group_by(lazy(df), "x"), alias(Polars.len(), name))), "x"; rev = true)
        for out in (kept, sorted)
            @test names(out) == ["x", name]
            @test out[:x] == ["b", "a"]
            @test out[name] == [2, 1]
            @test eltype(out[name]) == UInt32
        end
    end
    out = collect(agg(group_by(lazy(df), "x"; maintain_order = true), col("*")))
    @test out[:x] == ["b", "a"]
    @test out[:y] == [[0, 2], [1]]

    df = DataFrame((; x = [string(Char(v)) for v in 33:62], y = 0:29))
    out = collect(agg(group_by(lazy(df), "x"; maintain_order = true), Polars.implode(col("*"))))
    @test out[:x] == df[:x]
end

# py-polars: dataframe/test_df.py::test_schema, ::test_schema_equality, ::test_df_schema_unique, ::test_empty_projection, ::test_special_char_colname_init
@testset "schemas, duplicate names, odd names" begin
    df = DataFrame((; foo = [1, 2, 3], bar = [6.0, 7.0, 8.0], ham = ["a", "b", "c"]))
    @test Tables.schema(df) == Tables.Schema((:foo, :bar, :ham), (Int64, Float64, String))

    punctuation = collect("!\"#\$%&'()*+,-./:;<=>?@[\\]^_`{|}~")
    df = DataFrame(NamedTuple(Symbol(c) => Int8[] for c in punctuation))
    @test names(df) == string.(punctuation)
    @test size(df) == (0, length(punctuation))
    @test isempty(Tables.rowtable(df))
end

# py-polars: dataframe/test_df.py::test_fill_null, ::test_fill_null_limits, ::test_fill_nan, ::test_forward_fill, ::test_backward_fill
@testset "fill_null, fill_nan, forward and backward fill" begin
    df = DataFrame((; a = [1, 2], b = [3, missing]))

    apple = ["Apple", "Orange"]
    df = DataFrame(
        (;
            c = [apple, apple, missing, ["Carrot"], missing, missing],
            b = ["Apple", "Orange", missing, "Carrot", missing, missing],
        )
    )
    out = select(df, suffix(forward_fill(col("*")), "_forward"), suffix(backward_fill(col("*")), "_backward"))
    @test out[:c_forward] == [apple, apple, apple, ["Carrot"], ["Carrot"], ["Carrot"]]
    @test out[:b_forward] == ["Apple", "Orange", "Orange", "Carrot", "Carrot", "Carrot"]
    @test isequal(collect(out[:c_backward]), [apple, apple, ["Carrot"], ["Carrot"], missing, missing])
    @test isequal(collect(out[:b_backward]), ["Apple", "Orange", "Carrot", "Carrot", missing, missing])

    cat = select(DataFrame((; cat = ["a", missing])), forward_fill(cast_categorical(col("cat"))))
    @test occursin("\n│ cat ", Polars.native_repr(cat))
    @test cat[:cat] == ["a", "a"]

    df = DataFrame(
        (;
            a = [1, missing, missing, missing, 5, 6, missing, missing, missing, 10],
            b = ["a", missing, missing, missing, "b", "c", missing, missing, missing, "d"],
            c = [true, missing, missing, missing, false, true, missing, missing, missing, false],
        )
    )
    out = select(df, forward_fill(col("*"); limit = 2), suffix(backward_fill(col("*"); limit = 2), "_backward"))

    df = DataFrame((; a = [1, 2], b = [3.0, NaN]))

    for (values, forward, backward) in (
            ([1.0, missing, 3.0], [1.0, 1.0, 3.0], [1.0, 3.0, 3.0]),
            ([missing, 1, missing], [missing, 1, 1], [1, 1, missing]),
        )
        df = DataFrame((; a = values))
        @test isequal(collect(select(df, forward_fill(col("a")))[1]), forward)
        @test isequal(collect(select(df, backward_fill(col("a")))[1]), backward)
    end
end

# py-polars: dataframe/test_df.py::test_df_broadcast, ::test_product, ::test_sum_empty_column_names
@testset "broadcasting a list, product, sum of no rows" begin
    df = DataFrame((; a = UInt8[1, 2, 3]))
    out = with_columns(df, first(lit(Series("s", [[1, 2]]))))
    @test names(out) == ["a", "s"]
    @test eltype(out[:a]) == UInt8
    @test out[:s] == [[1, 2], [1, 2], [1, 2]]
    @test nonmissingtype(eltype(out[:s][1])) == Int64

    df = DataFrame(
        (;
            int = UInt16[1, 2, 3], flt = Float32[-1, 12, 9], bool_0 = [true, false, true], bool_1 = [true, true, true],
            str = ["a", "b", "c"],
        )
    )
    @test isequal(_cols(prod(df)), (int = [6], flt = [-108.0], bool_0 = [0], bool_1 = [1], str = [missing]))

    out = sum(DataFrame((; x = Bool[], y = Bool[])))
    @test _cols(out) == (x = [0], y = [0])
    @test Tables.schema(out).types == (UInt32, UInt32)
end

# py-polars: dataframe/test_df.py::test_is_between, ::test_is_between_data_types, ::test_empty_is_in, ::test_group_by_slice_expression_args, ::test_lower_bound_upper_bound
@testset "is_between, empty is_in, slices per group, bounds" begin
    between(df, args...; kwargs...) = collect(select(df, is_between(args...; kwargs...))[1])

    df = DataFrame(
        (;
            flt = [1.4, 1.2, 2.5], int = [2, 3, 4], str = ["xyz", "str", "abc"],
            date = [Date(2020, 1, 1), Date(2020, 2, 2), Date(2020, 3, 3)],
            datetime = [DateTime(2020, 1, 1), DateTime(2020, 1, 1, 10), DateTime(2020, 1, 1, 12)],
            tm = [Time(10, 30), Time(0, 45), Time(15, 15)],
        )
    )
    @test between(df, col("flt"), 1, 2.3) == [true, true, false]
    @test between(df, col("int"), 1.5, 3) == [true, true, false]
    @test between(df, col("date"), Date(2019, 1, 1), Date(2020, 2, 5)) == [true, true, false]
    @test between(df, col("datetime"), DateTime(2020, 1, 1, 5), DateTime(2020, 1, 1, 11)) == [false, true, false]
    @test between(df, col("str"), lit("str"), lit("zzz"); closed = :left) == [true, true, false]
    @test between(df, col("tm"), Time(0, 45), Time(10, 30); closed = :right) == [true, false, false]

    out = filter(DataFrame((; foo = ["a", "b", "c", "d"])), is_in(col("foo"), String[]))

    df = DataFrame((; groups = [fill("a", 10); fill("b", 20)], vals = 0:29))
    sliced = slice(col("vals"), cast(Polars.len() * 0.1, Int64), fld(Polars.len(), 5))
    out = collect(explode(agg(group_by(lazy(df), "groups"; maintain_order = true), sliced), "vals"))
    @test _cols(out) == (groups = ["a", "a", "b", "b", "b", "b"], vals = [1, 2, 12, 13, 14, 15])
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
    @test _cols(filter(df, col("a") == 1, col("b") <= 2)) == expected
    @test _cols(filter(df, [col("a") == 1, col("b") <= 2])) == expected
    @test _cols(filter(df, col("a") == 1, col("b") == 2)) == (a = [1], b = [2], c = [2])
    @test _cols(filter(df, col("c") < 4, col("a") == 2, col("b") == 2)) == (a = [2], b = [2], c = [3])
    @test _cols(filter(df, lit([true, false, false, false, true]))) == (a = [1, 2], b = [1, 2], c = [1, 4])
    masks = (lit([true, true, false, true, false]), lit([true, false, true, true, false]))
    @test _cols(filter(df, masks...)) == (a = [1, 2], b = [1, 2], c = [1, 3])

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
    for frame in (df, slice(df, 0, 0)), n in (3, 3.0, -3, -3.0)
        floored = select(frame, fld(col("*"), n))
        divided = select(frame, col("*") / n)
        for c in names(frame)
            @test collect(floored[c]) == fld.(collect(frame[c]), n)
            # polars divides by a literal by multiplying with its inverse
            @test collect(divided[c]) ≈ collect(frame[c]) ./ n
        end
    end

    other = hstack(df, [Series("x2", [2, -2, 2, 3]), Series("y2", [4, 4, -4, 8]), Series("z2", [0.5, 2.0, -2.0, -3.0])])
    for op in (fld, /), c in ("x", "y", "z")
        @test select(other, op(col(c), col(c * "2")))[1] == op.(collect(other[c]), collect(other[c * "2"]))
    end
end

# py-polars: dataframe/test_df.py::test_iter_slices, ::test_format_empty_df, ::test_deadlocks_3409, ::test_window_deadlock
@testset "batches by slice, format of no rows, functions inside lists" begin
    df = DataFrame((; a = 0:94, b = fill(Date(2023, 1, 1), 95), c = fill("klmnopqrstuvwxyz", 95)))
    @test [size(slice(df, offset, 50), 1) for offset in (0, 50)] == [50, 45]
    @test slice(df, 50, 50) == tail(df, 45)

    e = DataFrame((; val1 = String[], val2 = String[]))
    e = select(e, cast_categorical(col("val1")), cast_categorical(col("val2")))
    out = select(e, Polars.format("{}:{}", col("val1"), col("val2")) |> alias("cat"))
    @test size(out) == (0, 1)
    @test Tables.schema(out).types == (String,)

    lists = DataFrame((; col1 = [[1, 2, 3]]))
    out = with_columns(lists, Lists.apply(col("col1"), map_elements(identity, element(); return_type = Int64)))
    @test out[:col1] == [[1, 2, 3]]

    df = DataFrame(
        (;
            nrs = [1, 2, 3, missing, 5], names = ["foo", "ham", "spam", "egg", missing], random = [0.5, 0.25, 1.0, 2.0, 4.0],
            groups = ["A", "A", "B", "C", "B"],
        )
    )
    out = select(
        df, col("*"), over(sum(col("random")), "groups") |> alias("sum"),
        over(Polars.implode(col("random")), "names") |> alias("list"),
    )
    @test out[:sum] == [0.75, 0.75, 5.0, 2.0, 5.0]
    @test out[:list] == [[0.5], [0.25], [1.0], [2.0], [4.0]]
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

# py-polars: dataframe/test_df.py::test_init_empty, ::test_init_series_edge_cases, ::test_from_large_uint64_misc, ::test_from_records_u64_12329, ::test_from_records_with_schema_overrides_12032
@testset "construction: empty input, Series list, large unsigned integers" begin
    for empty in (DataFrame((;)), DataFrame(Tables.table(zeros(0, 0))), DataFrame(Series[]), DataFrame([]))
        @test size(empty) == (0, 0)
        @test names(empty) == String[]
    end
    @test_throws Exception DataFrame(Dict{Any, Any}())

    df = DataFrame([Series("a", [1, 2, 3]), Series("b", [4, 5, 6])])
    @test Tables.schema(df) == Tables.Schema((:a, :b), (Int64, Int64))
    @test _cols(df) == (a = [1, 2, 3], b = [4, 5, 6])
    @test_throws PolarsError DataFrame([Series("a", [1, 2, 3]), Series("a", [4, 5, 6])])

    large = UInt64[9187643043065364490, 9223671840084328467, 9187643043065364505]
    df = DataFrame((; column_0 = large))

    records = DataFrame([(id = 1, value = UInt64(9223372036854775807) + 1)])
    @test eltype(records[:value]) == UInt64
    @test records[1, "value"] == 0x8000000000000000

    typed = DataFrame((; a = UInt32[0, 1], b = UInt32[2, 1]))
    @test Tables.schema(typed).types == (UInt32, UInt32)
    @test Tables.rowtable(typed) == [(a = 0, b = 2), (a = 1, b = 1)]
end

# py-polars: dataframe/test_df.py::test_from_generator_or_iterable, ::test_from_rows, ::test_from_rows_of_dicts, ::test_from_dicts_with_override
@testset "construction from generators and rows" begin
    gen(n) = ((col1 = string(i), col2 = i) for i in 0:(n - 1))
    out = DataFrame(gen(3))
    @test _cols(out) == (col1 = ["0", "1", "2"], col2 = [0, 1, 2])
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
    @test _cols(DataFrame(rows)) == (a = [1, 2, 1], b = [2, 1, 2])
    # null rows in a list of rows: go through a struct column
    s = Union{Missing, @NamedTuple{a::Int, b::Int}}[missing, missing, (a = 1, b = 2), (a = 2, b = 1), missing]
    out = unnest(filter(DataFrame((; s)), is_not_null(col("s"))), ["s"])
    @test _cols(out) == (a = [1, 2], b = [2, 1])

    strings = DataFrame([(x = "1",), (x = "2",)])
    @test cast(strings, Dict("x" => Int64))[:x] == [1, 2]
end

# py-polars: dataframe/test_df.py::test_from_arrow, ::test_from_arrow_struct_column, ::test_from_arrow_table, ::test_list_of_list_of_struct, ::test_column_names
@testset "from Arrow.jl tables" begin
    tbl = Arrow.Table(Arrow.tobuffer((a = [1, 2], b = Int32[3, 4])))
    df = DataFrame(tbl)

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
    @test _cols(df) == (a = [1, 2, 5], b = [3, 4, 6])
end

# py-polars: dataframe/test_df.py::test_indexing_set, ::test_set, ::test_init_datetimes_with_timezone, ::test_init_physical_with_timezone
@testset "no setindex!; time zones set on columns" begin
    df = DataFrame((; bool = [true, true], str = ["N/A", "N/A"], nr = [1, 2]))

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
        @test _cols(select(out, cast(col("d1"), Int64), cast(col("d2"), Int64)))[1] ==
            _cols(select(out, cast(col("d2"), Int64)))[1]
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

# py-polars: dataframe/test_rows.py::test_row_constructor_schema, ::test_row_constructor_uint64, ::test_physical_row_encoding
@testset "rows to frame: integer types, list-of-date keys" begin
    df = DataFrame(
        (;
            ts = [1, 2, 3], period_bins = [[Date(2020, 1, 1)], [Date(2020, 1, 1)], [Date(2020, 1, 2)]],
            files = ["a", "b", "c"],
        )
    )
    out = collect(agg(group_by(lazy(df), "period_bins"; maintain_order = true), col("ts"), col("files")))
    @test out[:period_bins] == [[Date(2020, 1, 1)], [Date(2020, 1, 2)]]
    @test out[:ts] == [[1, 2], [3]]
    @test out[:files] == [["a", "b"], ["c"]]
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
    @test isequal(_cols(collect(cloned)), _cols(collect(lf)))
    @test collect_schema(Polars.clone(filter(lf, lit(false)))) == collect_schema(lf)
    @test size(collect(Polars.clone(filter(lf, lit(false))))) == (0, 3)

    @test Polars.dtype(Series("e", Int64[])) == Polars.API.PolarsValueTypeInt64
    @test Polars.dtype(Series("n", [missing, missing])) == Polars.API.PolarsValueTypeNull
end
