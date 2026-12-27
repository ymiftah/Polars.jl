using TimeZones

# `Series` has few methods of its own: most of py-polars' `Series` methods are expressions here.
_sm_apply(values, f) = select(DataFrame((; a = values)), f(col("a")))[1]
_sm_values(values, f) = collect(_sm_apply(values, f))

@testset "series append and extend" begin
    frame(name, values) = DataFrame([Series(name, values)])

    # py-polars: series/test_append.py::test_append, series/test_extend.py::test_extend
    a, b = [1, 2], rename(frame("b", [8, 9, missing]), "b" => "a")
    out = vstack(frame("a", a), b)
    @test names(out) == ["a"]
    @test isequal(collect(out[:a]), [1, 2, 8, 9, missing])
    @test isequal(vcat(Series("a", a), Series("b", [8, 9, missing])), [1, 2, 8, 9, missing])
    @test_throws PolarsError vstack(frame("a", a), frame("b", [8]))

    # py-polars: series/test_append.py::test_append_self_3915, series/test_extend.py::test_extend_self
    df = frame("a", [1, 2])
    @test collect(vstack(df, df)[:a]) == [1, 2, 1, 2]

    # py-polars: series/test_append.py::test_append_bad_input, series/test_extend.py::test_extend_bad_input
    @test_throws MethodError vstack(df, lazy(df))

    # py-polars: series/test_append.py::test_struct_schema_on_append_extend_3452
    housing1 = [
        (city = "Chicago", address = "100 Main St", price = 250000, nbr_bedrooms = 3),
        (city = "New York", address = "100 First Ave", price = 450000, nbr_bedrooms = 2),
    ]
    housing2 = [
        (address = "303 Mockingbird Lane", city = "Los Angeles", nbr_bedrooms = 2, price = 450000),
        (address = "404 Moldave Dr", city = "Miami Beach", nbr_bedrooms = 1, price = 250000),
    ]
    @test_throws PolarsError vstack(frame("s", housing1), frame("s", housing2))

    # py-polars: series/test_append.py::test_append_mismatching_struct_with_null_22639
    x = frame("s", [(x = "foo", y = "bar")])
    z = frame("s", [(z = "baz",)])
    null = frame("s", [(z = missing,)])
    @test_throws PolarsError vstack(x, z)
    @test_throws PolarsError vstack(x, null)
    @test isequal([v.z for v in vstack(z, null)[:s]], ["baz", missing])

    # py-polars: series/test_append.py::test_append_null_series, series/test_extend.py::test_extend_with_null_series
    out = vstack(frame("a", [1, 2]), frame("a", [missing, missing]))
    @test eltype(out[:a]) == Union{Missing, Int64}
    @test isequal(collect(out[:a]), [1, 2, missing, missing])

    # py-polars: series/test_extend.py::test_extend_sliced_12968
    out = vstack(head(frame("s", ["a", "b"]), 1), frame("s", ["c"]))
    @test collect(out[:s]) == ["a", "c"]
end

@testset "series contains, item" begin
    # py-polars: series/test_contains.py::test_contains, ::test_contains_none
    for (item, data, expected) in (
            (1, [1, 2, 3], true), (4, [1, 2, 3], false), (missing, [1, missing], true),
            (missing, [1, 2], false), (Date(2022, 1, 1), [Date(2022, 1, 1), Date(2023, 1, 1)], true),
        )
        s = Series("", data)
        @test any(isequal(item), s) === expected
        # `in` itself follows Julia: a `missing` item makes it unknown
        @test (item in s) === (ismissing(item) ? missing : expected)
    end

    # py-polars: series/test_item.py::test_series_item
    @test Polars.item(Series("a", [1])) == 1
    # py-polars: series/test_item.py::test_series_item_empty, ::test_series_item_incorrect_shape
    @test_throws ErrorException Polars.item(Series("a", Int64[]))
    @test_throws ErrorException Polars.item(Series("a", [1, 2]))
    # py-polars: series/test_item.py::test_series_item_with_index
    s = Series("a", [1, 2])
    @test (s[1], s[2], s[end], s[end - 1]) == (1, 2, 2, 1)
    # py-polars: series/test_item.py::test_df_item_out_of_bounds
    # py-polars: series/test_series.py::test_series_getitem_out_of_bounds_positive, ::test_series_getitem_out_of_bounds_negative
    for i in (11, -10, 10)
        @test_throws BoundsError s[i]
    end
    # py-polars: series/test_item.py::test_series_item_out_of_range_date
    # no Python `date` limit: the year 10000 is a `Date` like any other
    s = _sm_apply([Date(9999, 12, 31)], e -> Dt.offset_by(e, lit("1d")))
    @test Polars.item(s) == Date(10000, 1, 1)
end

@testset "series describe" begin
    stats(values) = begin
        d = describe(DataFrame([Series("s", values)]))
        Dict(collect(d[1]) .=> collect(d[2]))
    end
    number(d, key) = parse(Float64, d[key])

    # py-polars: series/test_describe.py::test_series_describe_int, ::test_series_describe_float
    for (values, expected) in (
            (
                [1, 2, 3],
                ["count" => 3, "null_count" => 0, "mean" => 2, "std" => 1, "min" => 1, "25%" => 2, "50%" => 2, "75%" => 3, "max" => 3],
            ),
            (
                [1.3, 4.6, 8.9],
                [
                    "count" => 3, "null_count" => 0, "mean" => 4.933333333333334, "std" => 3.8109491381194442,
                    "min" => 1.3, "25%" => 4.6, "50%" => 4.6, "75%" => 8.9, "max" => 8.9,
                ],
            ),
        )
        d = stats(values)
        @test length(d) == 9
        for (key, value) in expected
            @test number(d, key) ≈ value
        end
    end

    # py-polars: series/test_describe.py::test_series_describe_string
    d = stats(["abc", "pqr", "xyz"])
    @test (d["count"], d["null_count"], d["min"], d["max"]) == ("3", "0", "abc", "xyz")
    @test all(k -> ismissing(d[k]), ("mean", "std", "25%", "50%", "75%"))

    # py-polars: series/test_describe.py::test_series_describe_boolean
    d = stats([true, false, missing, true, true])
    @test (d["count"], d["null_count"], d["min"], d["max"]) == ("4", "1", "false", "true")
    # upstream gives 0.75; here the mean is for numeric columns only (see `describe`)
    @test ismissing(d["mean"])

    # py-polars: series/test_describe.py::test_series_describe_date
    d = stats([Date(1999, 12, 31), Date(2011, 3, 11), Date(2021, 1, 18)])
    @test (d["count"], d["null_count"], d["min"], d["max"]) == ("3", "0", "1999-12-31", "2021-01-18")
    # upstream also fills the mean and the percentiles of dates (see `describe`)
    @test all(k -> ismissing(d[k]), ("mean", "25%", "50%", "75%"))

    # py-polars: series/test_describe.py::test_series_describe_empty, ::test_series_describe_null
    # py-polars: series/test_describe.py::test_series_describe_nested_list
    for (values, count, nulls) in (
            (Float64[], 0, 0), ([missing, missing], 0, 2),
            ([[10.0e10, 10.0e15], [10.0e12, 10.0e13], [10.0e10, 10.0e15]], 3, 0),
        )
        d = stats(values)
        @test (number(d, "count"), number(d, "null_count")) == (count, nulls)
        @test all(k -> ismissing(d[k]), ("mean", "std", "min", "25%", "50%", "75%", "max"))
    end
end

@testset "series equality" begin
    # py-polars: series/test_equals.py::test_equals, ::test_series_equals_strict_deprecated
    s1 = Series("a", [1.0, 2.0, missing])
    s2 = Series("a", [1, 2, missing])
    @test isequal(s1, s2)
    @test ismissing(s1 == s2)
    @test eltype(s1) != eltype(s2)
    ts = DataFrame((; dtm = [ZonedDateTime(2222, 2, 22, 22, 22, 22, tz"UTC")]))
    df = select(
        ts, alias(Dt.convert_time_zone(col("dtm"), "Europe/London"), "s3"),
        alias(Dt.convert_time_zone(col("dtm"), "Asia/Tokyo"), "s4"),
    )
    # Python's `equals` is false for two zones; here the columns have different dtypes. The year
    # 2222 is beyond what can be read in a zone with daylight saving time (docs/src/limitations.md)
    @test occursin("Europe/London", Polars.native_repr(df))
    @test occursin("Asia/Tokyo", Polars.native_repr(df))
    out = select(df, Dt.convert_time_zone(col("s3"), "Asia/Tokyo") == col("s4"))
    @test collect(out[1]) == [true]

    # py-polars: series/test_equals.py::test_series_equals_check_names
    @test Series("foo", [1, 2, 3]) == Series("bar", [1, 2, 3])
    @test DataFrame([Series("foo", [1])]) != DataFrame([Series("bar", [1])])

    # py-polars: series/test_equals.py::test_eq_list_cmp_list, ::test_eq_array_cmp_list
    # py-polars: series/test_equals.py::test_eq_list_cmp_int, ::test_eq_array_cmp_int
    lists = [[1], [1, 2]]
    @test _sm_values(lists, a -> a == implode(lit([1, 2]))) == [false, true]
    @test_throws PolarsError _sm_apply(lists, a -> a == 1)
    arrays = [[1, 3], [1, 2]]
    as_array(a) = Lists.to_array(a, 2)
    @test _sm_values(arrays, a -> as_array(a) == implode(lit([1, 2]))) == [false, true]
    @test_throws PolarsError _sm_apply(arrays, a -> as_array(a) == 1)

    # py-polars: series/test_equals.py::test_eq_list
    @test _sm_values([1, 1], a -> a == lit([1, 2])) == [true, false]
    @test _sm_values([1, 1], a -> a == 1) == [true, true]

    # py-polars: series/test_equals.py::test_eq_lists_arrays
    L = Union{Missing, Vector{Union{Missing, Int64}}}
    other = L[missing, [1, missing], [1, 1]]
    for (left, eq, ne) in (
                (L[missing, missing, missing], [missing, missing, missing], [missing, missing, missing]),
                (L[[1, missing], [1, missing], [1, missing]], [missing, true, false], [missing, false, true]),
                (L[missing, [1, 1], [1, 1]], [missing, false, true], [missing, true, false]),
            ), shape in (identity, e -> Lists.to_array(e, 2)), swap in (false, true)
        df = DataFrame((; l = left, r = other))
        l, r = shape(col("l")), shape(col("r"))
        swap && ((l, r) = (r, l))
        out = select(df, alias(l == r, "eq"), alias(l != r, "ne"))
        @test isequal(collect(out[:eq]), eq)
        @test isequal(collect(out[:ne]), ne)
    end

    # py-polars: series/test_equals.py::test_eq_missing_lists_arrays_19153
    # there is no `eq_missing`: it is `==` with the missing results decided by `is_null`
    for (left, eq) in (
                (L[missing, missing, missing], [true, false, false]),
                (L[[1, missing], [1, missing], [1, missing]], [false, true, false]),
                (L[missing, [1, 1], [1, 1]], [true, false, true]),
            ), shape in (identity, e -> Lists.to_array(e, 2)), swap in (false, true)
        df = DataFrame((; l = left, r = other))
        l, r = shape(col("l")), shape(col("r"))
        swap && ((l, r) = (r, l))
        eq_missing = coalesce(l == r, is_null(l) & is_null(r))
        out = select(df, alias(eq_missing, "eq"), alias(!eq_missing, "ne"))
        @test collect(out[:eq]) == eq
        @test collect(out[:ne]) == .!eq
    end

    # py-polars: series/test_equals.py::test_equals_nested_null_categorical_14875
    df = select(
        DataFrame((; a = [[(cat = missing,)]])),
        Lists.apply(
            col("a"),
            Structs.with_fields(element(), alias(cast_categorical(Structs.field_by_name(element(), "cat")), "cat")),
        ),
    )
    @test isequal(df[:a], df[:a])
end

@testset "series indexing" begin
    # py-polars: series/test_getitem.py::test_series_getitem
    data = [10, 11, missing, 13, 14]
    s = Series("a", data)
    for r in (1:5, 2:4, 4:5, 3:2, 5:-1:1, 5:-2:1, 1:2:5)
        @test isequal(collect(s[r]), data[r])
    end

    # py-polars: series/test_getitem.py::test_series_getitem_range
    s = Series("", [1, 2, 3, 4])
    for (r, expected) in ((1:2, [1, 2]), (2:4, [2, 3, 4]), (4:-2:1, [4, 2]))
        @test collect(s[r]) == expected
    end

    # py-polars: series/test_getitem.py::test_series_getitem_boolean_mask
    # a mask is ordinary Julia indexing, where Python raises
    @test Series("", [1, 2, 3])[[true, false, true]] == [1, 3]

    # py-polars: series/test_getitem.py::test_series_getitem_empty_inputs
    s = Series("a", ["x", "y", "z"])
    for input in (Int[], 1:0, Series("", Int64[]), UInt32[])
        @test isempty(s[input])
        @test eltype(s[input]) == String
    end
    @test_throws ArgumentError s[()]

    # py-polars: series/test_getitem.py::test_series_getitem_multiple_indices
    for indices in ([1, 3], Series("", [1, 3]), UInt8[1, 3])
        @test collect(s[indices]) == ["x", "z"]
    end

    # py-polars: series/test_getitem.py::test_series_getitem_numpy
    s = Series("", [9, 8, 7])
    @test collect(s[[1, 3]]) == [9, 7]
    @test s[[end, end - 2]] == [7, 9]
    @test_throws BoundsError s[[-1, -3]]

    # py-polars: series/test_getitem.py::test_series_getitem_col_invalid_inputs
    s = Series("", [1, 2, 3])
    @test_throws BoundsError s[[0.0, 1.0]]
    for input in ("foobar", 1.5, Series("", [[1, 2], [3, 4]]), nothing)
        @test_throws ArgumentError s[input]
    end

    # py-polars: series/test_series.py::test_get
    a = Series("a", [1, 2, 3])
    @test a[1] == 1
    @test collect(a[1:2]) == [1, 2]
    @test collect(a[1:1]) == [1]
    @test a[1:2:3] == [1, 3]
    @test isempty(a[1:0])
    for T in (UInt8, UInt16, UInt32, UInt64, Int8, Int16, Int32, Int64)
        @test a[Series("", T[3, 1, 2, 1])] == [3, 1, 2, 1]
        @test a[T[3, 1, 2, 1]] == [3, 1, 2, 1]
        @test isempty(a[T[]])
    end

    # py-polars: series/test_series.py::test_indexing
    for (values, i, expected) in (
            ([1, 2, missing], 2, 2), ([1, 2, missing], 3, missing), ([true, false], 1, true),
            ([true, false], 2, false), (["a", missing], 1, "a"), (["a", missing], 2, missing),
            ([0.1, missing], 1, 0.1), ([0.1, missing], 2, missing),
        )
        @test Series("a", values)[i] === expected
    end

    # py-polars: series/test_series.py::test_range
    s1 = Series("a", [1, 2, 3, 2, 2, 3, 0])
    @test collect(s1[3:5]) == [3, 2, 2]
    ranges = [-2:0, 0:2, 2:2:6]
    s2 = Series("b", [collect(Int8, r) for r in ranges])
    @test eltype(s2) == Vector{Union{Missing, Int8}}
    @test collect(s2) == [[-2, -1, 0], [0, 1, 2], [2, 4, 6]]
    @test Polars.name(s2) == "b"
    s3 = Series("c", [ranges for _ in 1:3])
    @test eltype(s3) == Vector{Union{Missing, Vector{Union{Missing, Int64}}}}
    @test collect(s3) == [[[-2, -1, 0], [0, 1, 2], [2, 4, 6]] for _ in 1:3]
end

@testset "series round trip" begin
    # py-polars: series/test_to_list.py::test_to_list
    for values in (
            [1, missing, 3], Int8[1, 2], UInt64[typemax(UInt64)], Float32[1.5, -2], ["a", missing, "é"],
            [true, missing], [b"ab", b""], [Date(2000, 1, 1), missing], [Dates.Time(1, 2, 3)],
            [DateTime(2000, 1, 1, 1)], [Millisecond(5), missing], [[1, 2], Int[], missing],
            [(a = 1, b = "x"), (a = 2, b = "y")], [missing, missing], Int64[], Vector{Date}[],
        )
        s = Series("s", values)
        back = Series("s", collect(s))
        @test eltype(back) == eltype(s)
        @test isequal(collect(back), collect(s))
    end

    # py-polars: series/test_series.py::test_series_to_list
    @test collect(Series("a", 0:19))::Vector{Int64} == 0:19
    a = Series("a", [1, missing, 2])
    @test count(ismissing, a) == 1
    @test isequal(collect(a), [1, missing, 2])

    # py-polars: series/test_series.py::test_create_list_series
    a = [[1, 2], missing, [missing, 3]]
    @test isequal(collect(Series("", a)), a)

    # py-polars: series/test_series.py::test_from_sequences
    for values in (
            [[1], [missing, 3]], [["foo"], [missing, "bar"]], [[true], [missing, false]], [[1.0], [missing, 3.0]],
        )
        @test isequal(collect(Series("a", values)), values)
    end

    # py-polars: series/test_series.py::test_iter
    s = Series("", [1, 2, 3])
    value, state = iterate(s)
    @test value == 1
    value, state = iterate(s, state)
    @test value == 2
    @test first(iterate(s, state)) == 3
    @test sum(s) == 6

    # py-polars: series/test_series.py::test_iter_nested_list
    s = Series("s", [[1, 2], [3, 4]])
    @test collect(s) == [[1, 2], [3, 4]]
    @test collect(Iterators.reverse(s)) == [[3, 4], [1, 2]]
    # py-polars: series/test_series.py::test_iter_nested_struct
    s = Series("s", [(a = 1, b = 2), (a = 3, b = 4)])
    @test [(x.a, x.b) for x in s] == [(1, 2), (3, 4)]
    @test [(x.a, x.b) for x in Iterators.reverse(s)] == [(3, 4), (1, 2)]

    # py-polars: series/test_series.py::test_shape
    @test size(Series("", [1, 2, 3])) == (3,)
end

@testset "series construction" begin
    # py-polars: series/test_series.py::test_init_inputs
    @test eltype(Series("", [1, 2])) == Int64
    @test eltype(Series("a", [missing, missing, missing])) == Missing
    @test eltype(Series("", [true, false])) == Bool
    @test eltype(Series("", ["foo", "bar"])) == String
    @test collect(Series("a", [[1, 2], [3, 4]])) == [[1, 2], [3, 4]]
    @test collect(Series("a", [collect(0:1), collect(0:2)])) == [[0, 1], [0, 1, 2]]
    s = _sm_apply([10000, 20000, 30000], a -> cast(a, Dates.Time))
    @test eltype(s) == Dates.Time
    out = select(
        DataFrame((; a = [Float32[1, 2], Float32[3, NaN]])),
        Lists.to_array(Lists.apply(col("a"), fill_nan(element(), missing)), 2),
    )
    @test occursin("array[f32, 2]", Polars.native_repr(out))
    @test isequal(collect(explode(out, "a")[:a]), [1.0f0, 2.0f0, 3.0f0, missing])
    out = select(DataFrame((; a = [["foo", "bar"], ["foo2", "bar2"]])), Lists.to_array(col("a"), 2))
    @test occursin("array[str, 2]", Polars.native_repr(out))
    dates = [Date(2023, 1, 1), Date(2023, 1, 2)]
    s = _sm_apply(dates, a -> cast_datetime(a))
    @test collect(s) == DateTime.(dates)
    @test occursin("datetime[μs]", Polars.native_repr(DataFrame([s])))
    zone = "America/Argentina/Rio_Gallegos"
    s = _sm_apply(dates, a -> Dt.replace_time_zone(cast_datetime(a; time_unit = :ms), zone))
    @test collect(s) == [ZonedDateTime(DateTime(d), TimeZone(zone)) for d in dates]
    @test occursin("datetime[ms,", Polars.native_repr(DataFrame([s])))
    @test_throws MethodError Series([1, 2, 3], [1, 2, 3])
    @test_throws ArgumentError Series("a", (1, 2, 3))
    @test_throws MethodError Series(Dict("a" => [1, 2, 3]))
    @test_throws ArgumentError Series("bigint", [big(2)^128])

    # py-polars: series/test_series.py::test_init_structured_objects
    teas = [
        (exporter = "Sri Lanka", importer = "USA", product = "Ceylon", tonnes = 10),
        (exporter = "India", importer = "UK", product = "Darjeeling", tonnes = 25),
        (exporter = "China", importer = "UK", product = "Keemum", tonnes = 40),
    ]
    s = Series("t", teas)
    @test eltype(s) == @NamedTuple{
        exporter::Union{Missing, String}, importer::Union{Missing, String},
        product::Union{Missing, String}, tonnes::Union{Missing, Int64},
    }
    @test [(t.exporter, t.importer, t.product, t.tonnes) for t in s] == Tuple.(teas)
    @test DataFrame([s]) == DataFrame((; t = teas))

    # py-polars: series/test_series.py::test_to_frame
    for (name, expected) in (("", ""), ("s", "s"))
        s = Series(name, [1, 2])
        df = DataFrame([s])
        @test names(df) == [name == "" ? "column_0" : expected]
        @test collect(df[1]) == [1, 2]
        out = rename(df, names(df)[1] => "xyz")
        @test names(out) == ["xyz"] && collect(out[1]) == [1, 2]
    end
    @test names(rename(DataFrame([Series("s", [1, 2])]), "s" => "")) == [""]

    # py-polars: series/test_series.py::test_unknown_dtype
    for value in (
            100, 8.5, "서울특별시", Date(2024, 3, 1), DateTime(2024, 3, 1, 1, 2, 3), Dates.Time(23, 59, 59),
            Millisecond(Hour(7)) + Millisecond(Second(123)),
        )
        s = Series("", Any[value])
        @test eltype(s) == typeof(value)
        @test collect(s) == [value]
    end

    # py-polars: series/test_series.py::test_init_nested_tuple
    @test collect(Series("s", [1, 2, 3])) == [1, 2, 3]
    for (values, T) in (([[1, 2, 3]], UInt8), ([[1, 2, 3], [1, 2, 3]], Int32))
        s = _sm_apply(values, a -> Lists.apply(a, cast(element(), T)))
        out = DataFrame([s])
        @test occursin("list[$(T == UInt8 ? "u8" : "i32")]", Polars.native_repr(out))
        @test collect(explode(out, "a")[1]) == reduce(vcat, values)
    end

    # py-polars: series/test_series.py::test_init_categorical
    for values in ([missing], ["foo", "bar"], [missing, "foo", "bar"])
        s = _sm_apply(values, a -> cast_categorical(cast(a, String)))
        @test isequal(collect(s), values)
        @test occursin("cat", Polars.native_repr(DataFrame([s])))
    end

    # py-polars: series/test_series.py::test_construction_large_nested_u64_17231
    s = Series("", [(f0 = [UInt64(9223372036854775808)],)])
    @test [x.f0 for x in s] == [[9223372036854775808]]

    # py-polars: series/test_series.py::test_empty
    for s in (Series("a", Int8[]), Series("a", Int32[]))
        @test isempty(s)
    end
    @test eltype(Series("a", Int8[])) == Int8
    s = Series("name", Missing[])
    @test eltype(s) == Missing && isempty(s)
    @test_throws ArgumentError Series("name", [])
    @test Series("", Int32[]) == Series("", Int64[])
    @test_throws MethodError !Series("", Missing[])

    # py-polars: series/test_series.py::test_nested_list_types_preserved
    for (T, dtype) in (
            (Float32, "list[f32]"), (Int32, "list[i32]"), (Bool, "list[bool]"), (Vector{String}, "list[list[str]]"),
            (@NamedTuple{a::Int64, b::Bool}, "list[struct[2]]"),
        )
        s = Series("", [T[] for _ in 1:5])
        @test length(s) == 5 && all(isempty, s)
        @test occursin(dtype, Polars.native_repr(DataFrame([s])))
    end
    # a `Vector{UInt8}` is Binary, not a list
    @test eltype(Series("", [UInt8[] for _ in 1:5])) == Vector{UInt8}

    # py-polars: series/test_series.py::test_series_dtype_is
    @test eltype(Series("s", [1, 2, 3])) <: Signed
    @test eltype(_sm_apply([1, 2, 3], a -> a * 0.99)) <: AbstractFloat
    @test eltype(Series("s", UInt8[1, 2, 3])) <: Unsigned
    @test !(nonmissingtype(eltype(Series("bool", [true, missing, false]))) <: Int64)
    @test eltype(Series("s", ["testing..."])) == String
    out = select(DataFrame((; a = String[])), cast_decimal(col("a"), 20, 15))
    @test size(out) == (0, 1)
    @test occursin("decimal[20,15]", Polars.native_repr(out))
    s = _sm_apply(DateTime[], a -> cast_datetime(a; time_unit = :ms, time_zone = "UTC"))
    @test eltype(s) == ZonedDateTime

    # py-polars: series/test_series.py::test_repr
    # a Julia vector's display, not the polars table: the name and dtype code are not shown
    shown = sprint(show, MIME("text/plain"), Series("ints", [1001, 2002, 3003]))
    @test occursin("3-element Series{Int64}", shown)
    @test all(x -> occursin(x, shown), ("1001", "2002", "3003"))
end

@testset "series cumulative, rounding and math" begin
    apply, values = _sm_apply, _sm_values

    # py-polars: series/test_series.py::test_cum_agg, ::test_cum_agg_with_nulls
    for (f, plain, nulls) in (
            (cum_sum, [1, 3, 6, 8], [missing, 2, missing, 9, 17, missing]),
            (cum_min, [1, 1, 1, 1], [missing, 2, missing, 2, 2, missing]),
            (cum_max, [1, 2, 3, 3], [missing, 2, missing, 7, 8, missing]),
            (cum_prod, [1, 2, 6, 12], [missing, 2, missing, 14, 112, missing]),
        )
        @test values([1, 2, 3, 2], f) == plain
        @test isequal(values([missing, 2, missing, 7, 8, missing], f), nulls)
    end
    # py-polars: series/test_series.py::test_cum_agg_with_infs
    @test values([Inf, 0.0, 1.0], cum_min) == [Inf, 0.0, 0.0]
    @test values([-Inf, 0.0, 1.0], cum_max) == [-Inf, 0.0, 1.0]
    # py-polars: series/test_series.py::test_cum_min_max_bool
    bools = [missing, true, true, missing, false, missing, true, false, false, missing]
    for f in (cum_min, cum_max), reverse in (false, true)
        @test isequal(
            values(bools, a -> cast(f(a; reverse), Int32)), values(bools, a -> f(cast(a, Int32); reverse))
        )
    end

    # py-polars: series/test_series.py::test_round, ::test_round_int
    @test values([1.003, 2.003], a -> round(a, 2)) == [1.0, 2.0]
    @test values([1.003, 2.003], round) == [1.0, 2.0]
    @test values([1, 2, 3], round) == [1, 2, 3]
    # py-polars: series/test_series.py::test_truncate, ::test_truncate_negative, ::test_truncate_int
    # py-polars: series/test_series.py::test_truncate_special_values
    trunc_to(d) = a -> round(a, d; mode = :to_zero)
    @test values([1.003, 2.003], trunc_to(2)) == [1.0, 2.0]
    @test values([1.003, 2.003], trunc_to(0)) == [1.0, 2.0]
    @test values([-1.78, -2.56, -3.99], trunc_to(1)) == [-1.7, -2.5, -3.9]
    @test values([-1.78, -2.56, -3.99], trunc_to(0)) == [-1.0, -2.0, -3.0]
    @test values([1, 2, 3], trunc_to(0)) == [1, 2, 3]
    @test isequal(values([1.5, NaN, 2.5], trunc_to(1)), [1.5, NaN, 2.5])
    @test values([Inf, -Inf, 1.234], trunc_to(2)) == [Inf, -Inf, 1.23]
    @test isequal(values([1.234, missing, 3.456], trunc_to(1)), [1.2, missing, 3.4])
    @test isempty(values(Float64[], trunc_to(2)))
    # py-polars: series/test_series.py::test_ceil
    @test values([1.8, 1.2, 3.0], ceil) == [2.0, 2.0, 3.0]

    # py-polars: series/test_series.py::test_diff, ::test_diff_negative
    d = [1, 2, 3, 2, 2, 3, 0]
    @test isequal(values(d, diff), [missing, 1, 1, -1, 0, 1, -3])
    @test values(d, a -> diff(a; null_behavior = :drop)) == [1, 1, -1, 0, 1, -3]
    @test isequal(values(d, a -> diff(a, -1)), [-1, -1, 1, 0, -1, 3, missing])
    @test values(d, a -> diff(a, -1; null_behavior = :drop)) == [-1, -1, 1, 0, -1, 3]
    # py-polars: series/test_series.py::test_skew, ::test_kurtosis
    @test only(values(d, skew)) ≈ -0.5953924651018018
    @test only(values(d, a -> skew(a; bias = false))) ≈ -0.7717168360221258
    @test only(values(d, Polars.kurtosis)) ≈ -0.6406250000000004
    # py-polars: series/test_series.py::test_sqrt, ::test_cbrt
    @test values([1, 2], sqrt) ≈ [1.0, sqrt(2)]
    @test values([1, 2], cbrt) ≈ [1.0, cbrt(2)]
    # py-polars: series/test_series.py::test_exp
    @test isequal(values([0.1, 0.01, missing], exp), [1.1051709180756477, 1.010050167084168, missing])
    @test isempty(values(Float64[], exp))

    # py-polars: series/test_series.py::test_trigonometric
    x = [0.0, pi, missing, NaN]
    inside(g, ok) = v -> ok(v) ? g(v) : NaN
    for (f, g) in (
            (sin, sin), (cos, cos), (tan, tan), (sinh, sinh), (cosh, cosh), (tanh, tanh),
            (arcsin, inside(asin, v -> abs(v) <= 1)), (arccos, inside(acos, v -> abs(v) <= 1)), (arctan, atan),
            (arcsinh, asinh), (arccosh, inside(acosh, v -> v >= 1)), (arctanh, inside(atanh, v -> abs(v) <= 1)),
        )
        expected = [ismissing(v) ? missing : isnan(v) ? NaN : g(v) for v in x]
        @test approx_or_missing(values(x, f), expected; rtol = 1.0e-12)
    end
    # py-polars: series/test_series.py::test_trigonometric_cot
    out = values(x, cot)
    @test out[1] == Inf && isapprox(out[2], -8.1656e15; rtol = 1.0e-4)
    @test ismissing(out[3]) && isnan(out[4])
    # py-polars: series/test_series.py::test_trigonometric_invalid_input
    @test_throws PolarsError apply(["1", "2", "3"], sin)
    @test_throws PolarsError apply([Date(1990, 2, 28), Date(2022, 7, 26)], cosh)

    # py-polars: series/test_series.py::test_sign
    @test isequal(values([-9, 0, 0, 4, missing], sign), [-1, 0, 0, 1, missing])
    @test isequal(values([-9.0, -0.0, 0.0, 4.0, NaN, missing], sign), [-1.0, -0.0, 0.0, 1.0, NaN, missing])
    for scale in [0, 1, 2, 3, 7, 16, 20, 30]
        decimals(a) = cast(a, String)
        ints = [1, -1, 10, -10]
        @test values(ints, a -> decimals(cast_decimal(sign(a), 38, scale))) ==
            values(ints, a -> decimals(sign(cast_decimal(a, 38, scale))))
        strings = ["1.00", "20.00", "-1", "0", "-7"]
        @test values(strings, a -> decimals(sign(cast_decimal(a, 38, scale)))) ==
            values(["1", "1", "-1", "0", "-1"], a -> decimals(cast_decimal(a, 38, scale)))
    end
    @test_throws PolarsError apply([Date(1950, 2, 1), Date(1970, 1, 1), missing], sign)

    # py-polars: series/test_series.py::test_product_ints
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
        for (input, expected) in (([1, 2, 3], 6), ([1, 2, missing], 2), ([missing, 2, 3], 6))
            @test only(values(input, a -> prod(cast(a, T)))) == expected
        end
    end
    # py-polars: series/test_series.py::test_product_floats
    for T in (Float16, Float32, Float64)
        @test only(values(T[], prod)) == 1
        @test only(values(Union{Missing, T}[missing, missing], prod)) == 1
        @test isnan(only(values(Union{Missing, T}[3, missing, NaN], prod)))
    end

    # py-polars: series/test_series.py::test_mean_overflow
    @test only(values(fill(Int16(255), 1 << 17), mean)) == 255.0
    # py-polars: series/test_series.py::test_clip
    @test isequal(values([-50, 5, missing, 50], a -> clip(a, 1, 10)), [1, 5, missing, 10])
    # py-polars: series/test_series.py::test_dot
    df = DataFrame((; a = [1, 2, 3], b = [4.0, 5.0, 6.0]))
    @test only(select(df, dot(col("a"), col("b")))[1]) == 32
    @test only(select(df, dot(col("a"), lit([4, 5, 6])))[1]) == 32
    @test only(select(df, dot(lit([1, 2, 3]), col("b")))[1]) == 32
    @test_throws PolarsError select(df, dot(col("a"), lit([4, 5, 6, 7, 8])))
    # py-polars: series/test_series.py::test_float_methods_on_ints
    ints = Union{Missing, Int32}[1, missing]
    for (f, expected) in (
            (is_finite, true), (is_infinite, false), (is_nan, false), (a -> !is_nan(a), true),
        )
        @test isequal(values(ints, f), [expected, missing])
    end
    # py-polars: series/test_series.py::test_is_finite_is_infinite
    @test values([1.0, 2.0, Inf], is_finite) == [true, true, false]
    @test values([1.0, 2.0, Inf], is_infinite) == [false, false, true]
    # py-polars: series/test_series.py::test_is_null_is_not_null
    @test values([1.0, 2.0, 3.0, missing], is_null) == [false, false, false, true]
    @test values([1.0, 2.0, 3.0, missing], is_not_null) == [true, true, true, false]
    # py-polars: series/test_series.py::test_is_nan_is_not_nan
    for T in (Float32, Float64)
        u = Union{Missing, T}[1, NaN, missing]
        @test isequal(values(u, is_nan), [false, true, missing])
        @test isequal(values(u, a -> !is_nan(a)), [true, false, missing])
        out = apply(u, a -> fill_nan(a, T(2)))
        @test nonmissingtype(eltype(out)) == T
        @test isequal(collect(out), [1, 2, missing])
        @test isequal(values(u, drop_nans), [1, missing])
    end
    # py-polars: series/test_series.py::test_fill_nan
    n = [1.0, NaN, 2.0, NaN, 3.0]
    @test isequal(values(n, a -> fill_nan(a, missing)), [1.0, missing, 2.0, missing, 3.0])
    @test values(n, a -> fill_nan(a, 0)) == [1.0, 0.0, 2.0, 0.0, 3.0]
end

@testset "series operators" begin
    apply, values = _sm_apply, _sm_values

    # py-polars: series/test_series.py::test_bitwise_ops
    df = DataFrame((; a = [true, false, true], b = [false, true, true]))
    a, b = col("a"), col("b")
    for (e, expected) in (
            (a & b, [false, false, true]), (a | b, [true, true, true]), (a ⊻ b, [true, true, false]),
            (!a, [false, true, false]), (true & a, [true, false, true]), (true | a, [true, true, true]),
            (true ⊻ a, [false, true, false]),
        )
        @test collect(select(df, e)[1]) == expected
    end
    # py-polars: series/test_series.py::test_bitwise_floats_invert
    @test_throws PolarsError apply([2.0, 3.0, 0.0], !)
    # py-polars: series/test_series.py::test_bitwise
    df = DataFrame((; a = [1, 2, 3], b = [3, 4, 5]))
    out = select(df, alias(a & b, "and"), alias(a | b, "or"), alias(a ⊻ b, "xor"))
    @test collect(out["and"]) == [1, 0, 1]
    @test collect(out["or"]) == [3, 6, 7]
    @test collect(out["xor"]) == [2, 6, 6]
    @test_throws TypeError a && b
    @test_throws TypeError a || b

    # py-polars: series/test_series.py::test_equality
    for (f, expected) in (
            (x -> x == x, 2), (x -> x != x, 0), (x -> x >= x, 2), (x -> x <= x, 2), (x -> x > x, 0),
            (x -> x < x, 0),
        )
        @test count(values([1, 2], f)) == expected
    end
    @test sum(Series("a", [1, 2])) == 3
    @test values(["ham", "foo", "bar"], x -> x == "ham") == [true, false, false]
    @test values([[1], [1, 2], [2, 3]], x -> x == implode(lit([1]))) == [true, false, false]

    # py-polars: series/test_series.py::test_agg
    @test only(values([1, 2], mean)) == 1.5
    @test only(values([1, 2], min)) == 1
    @test only(values([1, 2], max)) == 2
    # py-polars: series/test_series.py::test_date_agg
    dates = [Date(2022, 8, 2), Date(2096, 8, 1), Date(9009, 9, 9)]
    @test only(values(dates, min)) == Date(2022, 8, 2)
    @test only(values(dates, max)) == Date(9009, 9, 9)
    # py-polars: series/test_series.py::test_categorical_agg
    for (input, lo, hi) in (
            (["c", "b", "a"], "a", "c"), ([missing, "a", "c", "b"], "a", "c"), (String[], missing, missing),
        )
        @test isequal(only(values(input, x -> min(cast_categorical(x)))), lo)
        @test isequal(only(values(input, x -> max(cast_categorical(x)))), hi)
    end
    # py-polars: series/test_series.py::test_str_series_min_max_10674
    strings = ["a", missing, "c", missing, "e"]
    @test only(values(strings, min)) == "a"
    @test only(values(strings, max)) == "e"
    @test only(values(strings, x -> min(sort(x)))) == "a"
    @test only(values(strings, x -> max(sort(x; rev = true)))) == "e"
    # py-polars: series/test_series.py::test_min_max_agg_on_str
    @test only(values(["b", "a", "x"], min)) == "a"
    @test only(values(["b", "a", "x"], max)) == "x"
    # py-polars: series/test_series.py::test_min_max_full_nan_15058
    @test isnan(only(values([NaN, NaN], min))) && isnan(only(values([NaN, NaN], max)))

    # py-polars: series/test_series.py::test_add_string
    words = ["hello", "weird"]
    @test values(words, x -> x + " world") == ["hello world", "weird world"]
    out = select(DataFrame((; a = words)), "pfx:" + col("a"))
    @test names(out) == ["literal"]
    @test collect(out[1]) == ["pfx:hello", "pfx:weird"]

    # py-polars: series/test_series.py::test_floor_divide
    @test values([1, 2, 3], x -> fld(x, 2)) == [0, 1, 1]
    @test values([1, 2, 3], x -> x ÷ 2) == [0, 1, 1]
    # py-polars: series/test_series.py::test_true_divide
    @test values([1, 2], x -> x / 2) == [0.5, 1.0]
    out = select(DataFrame((; a = [1, 2])), 2 / col("a"))
    @test names(out) == ["literal"] && collect(out[1]) == [2.0, 1.0]
    big_ints = apply([3000000000, 2, 3], x -> x / 1)
    @test eltype(big_ints) == Float64 && collect(big_ints) == [3000000000, 2, 3]

    # py-polars: series/test_series.py::test_comparisons_int_series_to_float, ::test_comparisons_float_series_to_int
    for (input, one, two, three, four) in (
            ([1, 2, 3, 4], 1.0, 2.0, 3.0, 4.0), ([1.0, 2.0, 3.0, 4.0], 1, 2, 3, 4),
        )
        for (f, expected) in (
                (x -> x - one, [0, 1, 2, 3]), (x -> x + one, [2, 3, 4, 5]), (x -> x * two, [2, 4, 6, 8]),
                (x -> x / two, [0.5, 1.0, 1.5, 2.0]), (x -> x % two, [1, 0, 1, 0]), (x -> four % x, [0, 0, 1, 0]),
                (x -> fld(x, two), [0, 1, 1, 2]), (x -> x < three, [1, 1, 0, 0]), (x -> x <= three, [1, 1, 1, 0]),
                (x -> x > three, [0, 0, 0, 1]), (x -> x >= three, [0, 0, 1, 1]), (x -> x == three, [0, 0, 1, 0]),
                (x -> x - true, [0, 1, 2, 3]),
            )
            @test values(input, f) == expected
        end
    end
    # py-polars: series/test_series.py::test_comparisons_int_series_to_float_scalar
    @test values([1, 2, 3, 4], x -> x < 1.5) == [true, false, false, false]
    @test values([1, 2, 3, 4], x -> x > 1.5) == [false, true, true, true]
    # py-polars: series/test_series.py::test_comparisons_uint128_series_to_scalar
    # 128-bit integers cannot be made from Julia values (docs/src/limitations.md)
    @test_throws PolarsError DataFrame((; a = UInt128[UInt128(1) << 100]))
    # py-polars: series/test_series.py::test_comparisons_datetime_series_to_date_scalar
    days = [Date(2023, 1, 1), Date(2023, 1, 2), Date(2023, 1, 3)]
    noon = DateTime(2023, 1, 1, 12)
    @test values(days, x -> x < noon) == [true, false, false]
    @test values(days, x -> x > noon) == [false, true, true]
    # py-polars: series/test_series.py::test_comparisons_bool_series_to_int
    for (t, f) in ((true, false), (false, true))
        @test values([true, false], x -> x == t) == values([true, false], x -> x != f) == [t, f]
    end
    @test values([true, false], x -> x / 1) == [1.0, 0.0]
    # Python refuses the rest; Julia, like polars expressions, counts a Bool as 0 or 1
    @test values([true, false], x -> x - 1) == [0, -1]
    @test values([true, false], x -> x > 0) == [true, false]
    # py-polars: series/test_series.py::test_temporal_comparison
    for (input, other, expected) in (
            ([Date(1999, 12, 31), Date(2021, 1, 31)], Date(2021, 1, 31), [false, true]),
            ([DateTime(2021, 1, 1, 12), DateTime(2021, 1, 2, 12)], DateTime(2021, 1, 1, 12), [true, false]),
            ([Millisecond(Day(1)), Millisecond(Day(2))], Day(1), [true, false]),
        )
        @test values(input, x -> x == other) == expected
    end

    # py-polars: series/test_series.py::test_null_comparisons
    df = DataFrame((; s = [missing, "str", "a"]))
    out = select(df, alias(shift(col("s"), 1) == col("s"), "eq"), alias(shift(col("s"), 1) != col("s"), "ne"))
    @test count(ismissing, out[:eq]) == 2
    @test count(ismissing, out[:ne]) == 2
    # py-polars: series/test_series.py::test_series_cmp_fast_paths
    for (T, other) in ((Int32, [1, 2]), (String, ["a", "b"]), (Bool, [true, false]), (Bool, [false, false]))
        df = DataFrame((; a = Union{Missing, T}[missing]))
        out = select(df, alias(col("a") != lit(other), "ne"), alias(col("a") == lit(other), "eq"))
        @test isequal(collect(out[:ne]), [missing, missing])
        @test isequal(collect(out[:eq]), [missing, missing])
    end
    # py-polars: series/test_series.py::test_comp_series_with_str_13123
    s = ["1", "2", missing]
    @test isequal(values(s, x -> x != "1"), [false, true, missing])
    @test isequal(values(s, x -> x == "1"), [true, false, missing])
    # `eq_missing`/`ne_missing` with a non-null value, spelled with `coalesce`
    @test values(s, x -> coalesce(x == "1", false)) == [true, false, false]
    @test values(s, x -> coalesce(x != "1", true)) == [false, true, true]
    # py-polars: series/test_equals.py::test_eq_missing_expr, ::test_ne_missing_expr
    @test values([1, missing], x -> coalesce(x == lit(1), false)) == [true, false]
    @test values([1, missing], x -> coalesce(x != lit(1), true)) == [false, true]

    # py-polars: series/test_series.py::test_comparisons_structs_raise
    # Python guards the `Series` operator; the expression compares, and only a struct can be equal
    structs = [(x = 1,), (x = 2,), (x = 3,)]
    for other in ("", " ", 5)
        @test values(structs, x -> x == other) == [false, false, false]
    end
    @test values(structs, x -> x == as_struct(alias(lit(1), "x"))) == [true, false, false]

    # py-polars: series/test_series.py::test_multiply_series_by_timedelta_26205, ::test_multiply_timedelta_by_series_26205
    # py-polars: series/test_series.py::test_multiply_int_series_by_timedelta_26205
    for input in ([1.0, 2.0, 3.0], [1, 2, 3]), f in (x -> x * Second(5), x -> Second(5) * x)
        @test values(input, f) == [Second(5), Second(10), Second(15)]
    end

    # py-polars: series/test_series.py::test_duration_arithmetic
    df = DataFrame((; s = [DateTime(2022, 1, 1, 10, 20, 30), DateTime(2022, 1, 2, 20, 40, 50)]))
    for d in (duration(; days = 5, microseconds = 123456), lit(Microsecond(Day(5)) + Microsecond(123456)))
        out = select(df, alias(col("s") + d, "x"), alias(d + col("s"), "y"))
        @test out[:x] == out[:y]
        micros = collect(select(out, Dt.timestamp(col("x")))[1])
        @test micros == [1641464430123456, 1641588050123456]
    end

    # py-polars: series/test_series.py::test_series_temporal_arithmetic_raises_19135
    for T in (Date, DateTime, Dates.Time, Microsecond), op in (+, -)
        df = DataFrame((; a = T[], b = Int32[]))
        @test_throws PolarsError select(df, op(col("a"), col("b")))
    end

    # py-polars: series/test_series.py::test_symmetry_for_max_in_names
    for (input, f) in (
            ([1], identity), ([1.0], identity), ([1], a -> cast_duration(a; time_unit = :ns)),
            ([1], a -> cast_datetime(a; time_unit = :ns)),
        )
        df = DataFrame((; a = input))
        for e in (f(col("a")) - max(f(col("a"))), max(f(col("a"))) - f(col("a")))
            @test names(select(df, e)) == ["a"]
        end
    end
end

@testset "series casts and temporal conversions" begin
    apply, values = _sm_apply, _sm_values

    # py-polars: series/test_series.py::test_cast
    for T in (Float32, Float64, Int32, UInt32, DateTime, Date)
        @test eltype(apply(collect(0:19), a -> cast(a, T))) == T
    end
    @test_throws PolarsError apply(["1", "2", "3", "4", "foobar"], a -> cast(a, Int64; strict = true))
    # py-polars: series/test_series.py::test_strict_cast
    @test_throws PolarsError apply([2^16], a -> cast(a, Int16; strict = true))
    @test_throws PolarsError collect(select(lazy(DataFrame((; a = [2^16]))), cast(col("a"), Int16; strict = true)))

    # py-polars: series/test_series.py::test_cast_datetime_to_time
    # in microseconds, as `DateTime` literals only hold milliseconds
    days = [DateTime(2022, 9, 7), DateTime(2022, 9, 6, 12), DateTime(2022, 9, 7, 23, 59, 59)]
    micros = [Dates.value(d - DateTime(1970, 1, 1)) * 1000 for d in days]
    push!(micros, micros[end] + 201)
    for unit in (:ns, :us, :ms)
        out = values(micros, a -> cast(Dt.cast_time_unit(cast_datetime(a); time_unit = unit), Dates.Time))
        last_time = unit == :ms ? Dates.Time(23, 59, 59) : Dates.Time(23, 59, 59, 0, 201)
        @test out == [Dates.Time(0), Dates.Time(12), Dates.Time(23, 59, 59), last_time]
    end

    # py-polars: series/test_series.py::test_to_physical
    @test values([1, 2, 3], to_physical) == [1, 2, 3]
    out = apply(fill(Date(2020, 1, 1), 3), to_physical)
    @test eltype(out) == Int32 && collect(out) == fill(18262, 3)
    @test eltype(apply(["cat1"], a -> to_physical(cast_categorical(a)))) == UInt32
    out = apply([["cat1"]], a -> to_physical(Lists.apply(a, cast_categorical(element()))))
    @test occursin("list[u32]", Polars.native_repr(DataFrame([out])))
    # py-polars: series/test_series.py::test_to_physical_rechunked_21285
    L = Union{Missing, Vector{@NamedTuple{f0::Dates.Time, f1::Missing}}}
    one = DataFrame((; a = L[missing]))
    two = concat([one, one])
    for (shape, dtype) in ((identity, "list[struct[2]]"), (e -> Lists.to_array(e, 1), "array[struct[2], 1]"))
        out = select(two, to_physical(shape(col("a"))))
        @test size(out) == (2, 1)
        @test occursin(dtype, Polars.native_repr(out))
    end

    # py-polars: series/test_series.py::test_raise_invalid_is_between
    @test_throws PolarsError select(DataFrame((; a = [1])), is_between(lit(2), lit("11"), lit("33")))
    # py-polars: series/test_series.py::test_is_between
    n = [1, 2, missing, 4, 5]
    for (closed, expected) in (
            (:both, [false, true, missing, true, false]), (:left, [false, true, missing, false, false]),
            (:right, [false, false, missing, true, false]),
        )
        @test isequal(values(n, a -> is_between(a, 2, 4; closed)), expected)
    end
    @test isequal(
        values(n, a -> is_between(a, lit(2) / 2, lit(4) * 2; closed = :both)), [true, true, missing, true, true]
    )
    @test values(["a", "b", "c", "d", "e"], a -> is_between(a, "b", "d")) == [false, true, true, true, false]
    # py-polars: series/test_series.py::test_is_between_datetime
    stamps = [DateTime(2020, 1, 1, 10), DateTime(2020, 1, 1, 20)]
    @test values(stamps, a -> is_between(a, DateTime(2020, 1, 1, 12), DateTime(2020, 1, 1, 23))) == [false, true]
end

@testset "series selection" begin
    apply, values = _sm_apply, _sm_values
    frame(v) = DataFrame((; a = v))

    # py-polars: series/test_series.py::test_various
    a = Series("a", [1, 2])
    @test count(ismissing, a) == 0
    @test Polars.name(a) == "a"
    df = rename(DataFrame([a]), "a" => "b")
    @test names(df) == ["b"] && size(df, 1) == 2 && length(df[:b]) == 2
    @test collect(vstack(df, df)[:b]) == [1, 2, 1, 2]
    range20 = collect(0:19)
    @test length(values(range20, a -> head(a, 5))) == 5
    @test length(values(range20, a -> tail(a, 5))) == 5
    @test all(values(range20, a -> head(a, 5) != tail(a, 5)))
    @test values([2, 1, 4], sort) == [1, 2, 4]
    @test values([2, 1, 1, 4, 4, 4], arg_unique) == [0, 1, 3]
    @test values([2, 1, 1, 4, 4, 4], a -> gather(a, [2, 3])) == [1, 4]

    # py-polars: series/test_series.py::test_series_head_tail_limit
    s = collect(0:9)
    @test values(s, a -> head(a, 5)) == 0:4
    @test values(s, a -> Polars.limit(a, 5)) == 0:4
    @test values(s, a -> tail(a, 5)) == 5:9
    for f in (head, Polars.limit, tail)
        @test length(values(s, a -> f(a, 100))) == 10
        # a negative count ("all but n") is not accepted
        @test_throws InexactError apply(s, a -> f(a, -2))
    end

    # py-polars: series/test_series.py::test_limit
    @test values([1, 2, 3], a -> Polars.limit(a, 2)) == [1, 2]

    # py-polars: series/test_series.py::test_filter_ops
    for (f, n) in (
            (a -> a > 1, 18), (a -> a < 1, 1), (a -> a <= 1, 2), (a -> a >= 1, 19), (a -> a == 1, 1),
            (a -> a != 1, 19),
        )
        @test length(values(range20, a -> filter(a, f(a)))) == n
    end
    # py-polars: series/test_series.py::test_filter
    for mask in (lit(Series("", [true, false, true])), lit([true, false, true]))
        @test values([1, 2, 3], a -> filter(a, mask)) == [1, 3]
    end
    @test_throws PolarsError apply([1, 2, 3], a -> filter(a, lit([1, 0, 1])))

    # py-polars: series/test_series.py::test_gather_every
    @test values([1, 2, 3, 4], a -> gather_every(a, 2)) == [1, 3]
    @test values([1, 2, 3, 4], a -> gather_every(a, 2; offset = 1)) == [2, 4]

    # py-polars: series/test_series.py::test_sort
    @test values([2, 1, 3], sort) == [1, 2, 3]
    @test values([2, 1, 3], a -> sort(a; rev = true)) == [3, 2, 1]
    # py-polars: series/test_series.py::test_arg_sort
    # positions count from 0
    out = apply([5, 3, 4, 1, 2], arg_sort)
    @test eltype(out) == UInt32 && collect(out) == [3, 4, 1, 2, 0]
    @test values([5, 3, 4, 1, 2], a -> arg_sort(a; descending = true)) == [0, 2, 1, 4, 3]

    # py-polars: series/test_series.py::test_arg_min_arg_max
    positions(v, f = identity) =
        (only(values(v, a -> Polars.arg_min(f(a)))), only(values(v, a -> Polars.arg_max(f(a)))))
    for (input, expected) in (
            ([5, 3, 4, 1, 2], (3, 0)), ([missing, 5, 1], (2, 1)), ([NaN, 3.0, 5.0], (1, 2)),
            ([missing, NaN, 3.0, 5.0], (2, 3)), ([true, false], (1, 0)), ([true, true], (0, 0)),
            ([false, false], (0, 0)), ([missing, true, false, true], (2, 1)), ([missing, true, true], (1, 1)),
            ([missing, false, false], (1, 1)), (["a", "c", "b"], (0, 1)), ([missing, "a", missing, "b"], (1, 3)),
            ([b"a", b"c", b"b"], (0, 1)), ([missing, b"a", missing, b"b"], (1, 3)),
        )
        @test positions(input) == expected
    end
    decimal(a) = cast_decimal(a, 10, 1)
    @test positions(["1.1", "2.2", "0.5"], decimal) == (2, 1)
    @test positions([missing, "1.1", missing, "2.2"], decimal) == (1, 3)
    @test positions(["c", "b", "a"], cast_categorical) == (2, 0)
    @test positions([missing, "c", "b", missing, "a"], cast_categorical) == (4, 1)
    # py-polars: series/test_series.py::test_arg_min_arg_max_all_nulls_or_empty
    for T in (Int32, Bool, String)
        for input in (Union{Missing, T}[missing, missing], T[])
            @test all(ismissing, positions(input))
            T == String && @test all(ismissing, positions(input, cast_categorical))
        end
    end
    # py-polars: series/test_series.py::test_arg_min_and_arg_max_sorted
    for (input, rev, expected) in (
            ([missing, 1, 2, 3, 4, 5], false, (1, 5)), ([missing, 5, 4, 3, 2, 1], true, (5, 1)),
            ([missing, "a", "b", "c", "d", "e"], false, (1, 5)), ([missing, "e", "d", "c", "b", "a"], true, (5, 1)),
        )
        sorted = sort(frame(input), "a"; rev)
        @test isequal(collect(sorted[:a]), input)
        @test positions(sorted[:a]) == expected
    end

    # py-polars: series/test_series.py::test_first_last
    s1 = frame(Union{Missing, Int32}[missing, missing])
    s2 = frame(Union{Missing, Int32}[missing, 3, 4, missing])
    chunked = concat([s1, s2, s1])
    one(f) = only(collect(select(chunked, f(col("a")))[1]))
    @test ismissing(one(first))
    @test one(a -> first(drop_nulls(a))) == 3
    @test ismissing(one(last))
    @test one(a -> last(drop_nulls(a))) == 4

    # py-polars: series/test_series.py::test_is_sorted_struct_27613
    sorted(v; kw...) = issorted(Series("", v); kw...)
    up = [(x = 1, y = 1), (x = 1, y = 2), (x = 2, y = 0)]
    @test sorted(up) && !sorted(up; rev = true)
    @test sorted(reverse(up); rev = true) && !sorted(reverse(up))
    # Julia's order puts `missing` last
    @test sorted([(x = 1,), (x = 2,), missing])
    @test !sorted([missing, (x = 1,), (x = 2,)])
end

@testset "series fill_null and map_elements" begin
    apply, values = _sm_apply, _sm_values
    fill(v, strategy) = values(v, a -> fill_null(a; strategy))

    # py-polars: series/test_series.py::test_fill_null
    @test fill([1, 2, missing], :forward) == [1, 2, 2]
    out = apply([1, 2, missing], a -> fill_null(a, 14))
    @test eltype(out) == Int64 && collect(out) == [1, 2, 14]
    a = [0.0, 1.0, missing, 2.0, missing, 3.0]
    @test values(a, x -> fill_null(x, 0)) == [0.0, 1.0, 0.0, 2.0, 0.0, 3.0]
    for (strategy, expected) in (
            (:zero, [0.0, 1.0, 0.0, 2.0, 0.0, 3.0]), (:max, [0.0, 1.0, 3.0, 2.0, 3.0, 3.0]),
            (:min, [0.0, 1.0, 0.0, 2.0, 0.0, 3.0]), (:one, [0.0, 1.0, 1.0, 2.0, 1.0, 3.0]),
            (:forward, [0.0, 1.0, 1.0, 2.0, 2.0, 3.0]), (:backward, [0.0, 1.0, 2.0, 2.0, 3.0, 3.0]),
            (:mean, [0.0, 1.0, 1.5, 2.0, 1.5, 3.0]),
        )
        @test fill(a, strategy) == expected
    end
    @test values(a, forward_fill) == [0.0, 1.0, 1.0, 2.0, 2.0, 3.0]
    @test values(a, backward_fill) == [0.0, 1.0, 2.0, 2.0, 3.0, 3.0]
    for (input, expected) in (
            (
                ["a", missing, "c", missing, "e"],
                (
                    min = ["a", "a", "c", "a", "e"], max = ["a", "e", "c", "e", "e"], zero = ["a", "", "c", "", "e"],
                    forward = ["a", "a", "c", "c", "e"], backward = ["a", "c", "c", "e", "e"],
                ),
            ),
            (
                [b"a", missing, b"c", missing, b"e"],
                (
                    min = [b"a", b"a", b"c", b"a", b"e"], max = [b"a", b"e", b"c", b"e", b"e"],
                    zero = [b"a", b"", b"c", b"", b"e"], forward = [b"a", b"a", b"c", b"c", b"e"],
                    backward = [b"a", b"c", b"c", b"e", b"e"],
                ),
            ),
        )
        for (strategy, out) in pairs(expected)
            @test fill(input, strategy) == out
        end
    end
    df = DataFrame(
        [
            Series("i32", Union{Missing, Int32}[1, 2, missing]), Series("i64", [1, 2, missing]),
            Series("f32", Union{Missing, Float32}[1, 2, missing]), Series("cat", ["a", "b", missing]),
            Series("str", ["a", "b", missing]), Series("bool", [true, true, missing]),
        ]
    )
    df = with_columns(df, cast_categorical(col("cat")))
    out = fill_null(fill_null(fill_null(df, 0), "bar"), false)
    for (name, T, expected) in (
            ("i32", Int32, [1, 2, 0]), ("i64", Int64, [1, 2, 0]), ("f32", Float32, [1.0, 2.0, 0.0]),
            ("cat", String, ["a", "b", "bar"]), ("str", String, ["a", "b", "bar"]), ("bool", Bool, [true, true, false]),
        )
        @test eltype(out[name]) == T
        @test collect(out[name]) == expected
    end
    df = with_columns(
        DataFrame((; a = [1, missing, 2, missing])),
        (alias(cast(col("a"), T), "u$(8 * sizeof(T))") for T in (UInt8, UInt16, UInt32, UInt64))...,
    )
    out = fill_null(df, 3)
    @test eltype.([out[n] for n in names(out)]) == [Int64, UInt8, UInt16, UInt32, UInt64]
    @test all(n -> collect(out[n]) == [1, 3, 2, 3], names(out))

    # py-polars: series/test_series.py::test_map_elements
    @test isequal(values([1, 2, missing], a -> map_elements(x -> x^2, a; return_type = Int64)), [1, 4, missing])
    @test isequal(
        values(["foo", "bar", missing], a -> map_elements(x -> x * "py", a; return_type = String)),
        ["foopy", "barpy", missing],
    )
    mapped = ["foopy", "barpy", missing]
    out = apply(mapped, a -> map_elements(length, a; return_type = Int32))
    @test nonmissingtype(eltype(out)) == Int32
    @test isequal(collect(out), [5, 5, missing])
    @test isequal(values(mapped, a -> map_elements(length, a)), [5, 5, missing])
    for T in (DateTime, Date)
        @test eltype(apply([2, 2, 3], a -> map_elements(identity, cast(a, T)))) == T
    end
    # py-polars: series/test_series.py::test_apply_list_out
    @test values([3, 2, 2], a -> map_elements(v -> Base.fill(v, v), a)) == [[3, 3, 3], [2, 2], [2, 2]]

    # py-polars: series/test_series.py::test_series_sample_reworked_shuffle_23557
    for shuffle in (false, true)
        out = values([1, 2, 3, 4], a -> sample_n(a, 2; shuffle, seed = 0))
        @test length(out) == 2 && out ⊆ 1:4
        shuffle || @test out == [1, 2]
    end

    # py-polars: series/test_series.py::test_replace_with_expr_raises_22591
    # no Object dtype: a vector of expressions cannot become a column
    for (old, new) in (([lit(1)], [2]), ([1], [lit(2)]), ([lit(1)], [lit(2)]))
        @test_throws ArgumentError apply([1], a -> replace(a, old, new))
    end

    # py-polars: series/test_series.py::test_to_struct
    words(a) = Strings.extract_all(a, raw"\d+")
    out = DataFrame([apply(["12 34", "56 78", "90 00"], a -> Lists.to_struct(words(a), ["one", "two"]))])
    out = unnest(out, "a")
    @test names(out) == ["one", "two"]
    @test collect(out[:one]) == ["12", "56", "90"]
    @test collect(out[:two]) == ["34", "78", "00"]
    # py-polars: series/test_series.py::test_to_struct_empty
    out = unnest(select(DataFrame((; y = [Int[], Int[], Int[]])), Lists.to_struct(col("y"), String[])), "y")
    @test size(out, 2) == 0
    @test_broken size(out) == (0, 0)
end
