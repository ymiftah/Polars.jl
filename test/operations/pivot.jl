using TimeZones

# Upstream infers `index` and `values` from the columns that are left over; here both are given.

# The columns of a frame as `name => values`, for comparing names, order and values at once.
pivoted(df) = [name => collect(df[name]) for name in names(df)]

# py-polars: operations/test_pivot.py::test_pivot, ::test_pivot_no_values
@testset "pivot: column names and several values columns" begin
    df = DataFrame((; foo = ["A", "A", "B", "B", "C"], bar = ["k", "l", "m", "n", "o"], N = [1, 2, 2, 4, 2]))
    values_ = [[1, missing, missing], [2, missing, missing], [missing, 2, missing], [missing, 4, missing], [missing, missing, 2]]
    for (naming, prefix_) in ((:auto, ""), (:combine, "N_"))
        r = pivot(df, "bar", "foo", "N"; column_naming = naming)
        @test isequal(pivoted(r), ["foo" => ["A", "B", "C"]; (prefix_ .* ["k", "l", "m", "n", "o"]) .=> values_])
    end

    two = DataFrame((; foo = df[:foo], bar = df[:bar], N1 = df[:N], N2 = df[:N]))
    for naming in (:auto, :combine)
        r = pivot(two, "bar", "foo", ["N1", "N2"]; column_naming = naming)
        expected = ["foo" => ["A", "B", "C"]; ["N1_" * k for k in ["k", "l", "m", "n", "o"]] .=> values_; ["N2_" * k for k in ["k", "l", "m", "n", "o"]] .=> values_]
        @test isequal(pivoted(r), expected)
    end
end

# py-polars: operations/test_pivot.py::test_pivot_list, ::test_list_pivot
@testset "pivot: list values and list index" begin
    df = DataFrame((; a = [1, 2, 3], b = [[1, 1], [2, 2], [3, 3]]))
    r = pivot(df, "a", "a", "b"; agg = Base.first(element()))
    @test names(r) == ["a", "1", "2", "3"]
    @test collect(r[:a]) == [1, 2, 3]
    @test isequal(collect(r["1"]), [[1, 1], missing, missing])
    @test isequal(collect(r["2"]), [missing, [2, 2], missing])
    @test isequal(collect(r["3"]), [missing, missing, [3, 3]])

    df = DataFrame((; a = [1, 2, 3, 1], b = [[1, 2], [3, 4], [5, 6], [1, 2]], c = ["x", "x", "y", "y"], d = [1, 2, 3, 4]))
    r = pivot(df, "c", ["a", "b"], "d")
    @test names(r) == ["a", "b", "x", "y"]
    @test collect(r[:a]) == [1, 2, 3]
    @test collect(r[:b]) == [[1, 2], [3, 4], [5, 6]]
    @test isequal(collect(r[:x]), [1, 2, missing])
    @test isequal(collect(r[:y]), [4, missing, 3])
end

# py-polars: operations/test_pivot.py::test_pivot_aggregate
@testset "pivot: each aggregate function, with a null value" begin
    df = DataFrame((; a = [1, 1, 2, 2, 3], b = ["a", "a", "b", "b", "b"], c = [2, 4, missing, 8, 10]))
    m = missing
    for (agg_, c1, c2, c3) in [
            (Base.first(element()), [2, m], [m, m], [m, 10]),
            (len(), [2, 0], [0, 2], [0, 1]),
            (Polars.min(element()), [2, m], [m, 8], [m, 10]),
            (Polars.max(element()), [4, m], [m, 8], [m, 10]),
            (Base.sum(element()), [6, 0], [0, 8], [0, 10]),
            (mean(element()), [3.0, m], [m, 8.0], [m, 10.0]),
            (median(element()), [3.0, m], [m, 8.0], [m, 10.0]),
        ]
        r = pivot(df, "a", "b", "c"; agg = agg_)
        @test isequal(pivoted(r), ["b" => ["a", "b"], "1" => c1, "2" => c2, "3" => c3])
    end
end

# py-polars: operations/test_pivot.py::test_pivot_categorical_3968, ::test_pivot_categorical_index
@testset "pivot: categorical columns" begin
    df = DataFrame((; foo = repeat(["one", "two"], inner = 3), bar = repeat(["A", "B", "C"], 2), baz = 1:6))
    r = with_columns(df, cast_categorical(cast(col("baz"), String)))
    @test names(select(r, Selectors.categorical())) == ["baz"]
    @test collect(r[:baz]) == ["1", "2", "3", "4", "5", "6"]
    @test collect(r[:foo]) == collect(df[:foo])
    @test collect(r[:bar]) == collect(df[:bar])

    df = DataFrame((; A = ["Fire", "Water", "Water", "Fire"], B = ["Car", "Car", "Car", "Ship"], C = fill("Paper", 4)))
    df = with_columns(df, cast_categorical(col("A")), cast_categorical(col("B")), cast_categorical(col("C")))
    for maintain_order in (false, true), index in (["A"], ["A", "C"])
        r = pivot(df, "B", index, "B"; agg = len(), maintain_order)
        @test names(r) == [index; "Car"; "Ship"]
        @test names(select(r, Selectors.categorical())) == index
        maintain_order || (r = sort(r, cast(col("A"), String)))
        @test collect(r[:A]) == ["Fire", "Water"]
        @test collect(r[:Car]) == [1, 2]
        @test collect(r[:Ship]) == [1, 0]
        @test eltype(r[:Car]) == UInt32
    end
end

# py-polars: operations/test_pivot.py::test_pivot_multiple_values_column_names_5116, ::test_aggregate_function_default
@testset "pivot: without agg, two values for a cell are an error" begin
    df = DataFrame((; x1 = 1:8, x2 = 8:-1:1, c1 = repeat(["A", "B"], 4), c2 = repeat(["C", "C", "D", "D"], 2)))
    @test_throws PolarsError pivot(df, "c2", "c1", ["x1", "x2"]; separator = "|")
    r = pivot(df, "c2", "c1", ["x1", "x2"]; separator = "|", agg = Base.first(element()))
    @test pivoted(r) == ["c1" => ["A", "B"], "x1|C" => [1, 2], "x1|D" => [3, 4], "x2|C" => [8, 7], "x2|D" => [6, 5]]

    df = DataFrame((; a = [1, 2], b = ["foo", "foo"], c = ["x", "x"]))
    @test_throws PolarsError pivot(df, "c", "b", "a")
end

# py-polars: operations/test_pivot.py::test_pivot_duplicate_names_7731, ::test_pivot_duplicate_names_11663, ::test_pivot_multiple_columns_12407, ::test_pivot_struct_13120, ::test_pivot_null_on_values_27272
@testset "pivot: names made from several on columns, structs and nulls" begin
    df = DataFrame((; a = [1, 4], b = [1.5, 2.5], c = ["x", "x"], d = [7, 8], e = ["x", "y"]))
    for maintain_order in (false, true)
        r = pivot(df, ["c", "e"], ["b"], ["a", "d"]; agg = Base.first(element()), maintain_order)
        maintain_order || (r = sort(r, "b"))
        @test isequal(
            pivoted(r),
            [
                "b" => [1.5, 2.5], "a_{\"x\",\"x\"}" => [1, missing], "a_{\"x\",\"y\"}" => [missing, 4],
                "d_{\"x\",\"x\"}" => [7, missing], "d_{\"x\",\"y\"}" => [missing, 8],
            ],
        )
    end

    df = DataFrame((; a = [1, 2], b = [1, 2], c = ["x", "x"], d = ["x", "y"]))
    r = pivot(df, ["c", "d"], "b", "a")
    @test isequal(pivoted(r), ["b" => [1, 2], "{\"x\",\"x\"}" => [1, missing], "{\"x\",\"y\"}" => [missing, 2]])

    df = DataFrame((; a = ["beep", "bop"], b = ["a", "b"], c = ["s", "f"], d = [7, 8], e = ["x", "y"]))
    r = pivot(df, ["c", "e"], "b", ["a"]; agg = len())
    @test pivoted(r) == ["b" => ["a", "b"], "{\"s\",\"x\"}" => [1, 0], "{\"f\",\"y\"}" => [0, 1]]

    df = DataFrame((; index = [1, 2, 3, 1, 2, 3], item_type = repeat(["a", "b"], inner = 3), item_id = repeat([123, 456], inner = 3), values = 4:9))
    df = drop(with_columns(df, alias(as_struct(col("item_type"), col("item_id")), "columns")), "item_type", "item_id")
    r = pivot(df, "columns", "index", "values")
    @test pivoted(r) == ["index" => [1, 2, 3], "{\"a\",123}" => [4, 5, 6], "{\"b\",456}" => [7, 8, 9]]

    df = DataFrame((; id = ["a", "a", "b"], cat = ["X", missing, missing], val = [1, 2, 3]))
    r = pivot(df, "cat", "id", "val"; agg = Base.sum(element()))
    @test pivoted(r) == ["id" => ["a", "b"], "X" => [1, 0], "null" => [2, 3]]
    r = pivot(df, "cat", "id", "val"; agg = Base.first(element()))
    @test isequal(pivoted(r), ["id" => ["a", "b"], "X" => [1, missing], "null" => [2, 3]])
    df = DataFrame((; id = ["a", "a", "b"], c1 = ["X", missing, missing], c2 = ["p", "p", "p"], val = [1, 2, 3]))
    r = pivot(df, ["c1", "c2"], "id", "val"; agg = Base.sum(element()))
    @test pivoted(r) == ["id" => ["a", "b"], "{\"X\",\"p\"}" => [1, 0], "null" => [2, 3]]
end

# py-polars: operations/test_pivot.py::test_pivot_index_struct_14101, ::test_multi_index_containing_struct, ::test_pivot_nested_struct_17065, ::test_pivot_struct
@testset "pivot: struct index and struct values" begin
    df = DataFrame((; a = [1, 2, 1], b = [(a = 1,), (a = 1,), (a = 2,)], c = ["x", "y", "y"], d = [1, 1, 3]))
    r = pivot(df, "c", "b", "a")
    @test names(r) == ["b", "x", "y"]
    @test collect(r[:b]) == [(a = 1,), (a = 2,)]
    @test isequal(collect(r[:x]), [1, missing])
    @test collect(r[:y]) == [2, 1]
    r = pivot(df, "c", ["b", "d"], "a")
    @test names(r) == ["b", "d", "x", "y"]
    @test collect(r[:b]) == [(a = 1,), (a = 2,)]
    @test collect(r[:d]) == [1, 3]
    @test isequal(collect(r[:x]), [1, missing])
    @test collect(r[:y]) == [2, 1]

    nested(a, c) = (a = a, b = (c = c,))
    df = DataFrame((; foo = ["one", "two", "one", "two"], bar = ["x", "x", "y", "y"], baz = [nested(1, 2), nested(3, 4), nested(5, 6), nested(7, 8)]))
    r = pivot(df, "bar", "foo", "baz")
    @test names(r) == ["foo", "x", "y"]
    @test collect(r[:x]) == [nested(1, 2), nested(3, 4)]
    @test collect(r[:y]) == [nested(5, 6), nested(7, 8)]

    df = DataFrame((; id = ["a", "a", "b", "c", "c", "c"], week = ["1", "2", "3", "4", "3", "1"], num1 = [1, 3, 5, 4, 3, 6], num2 = [4, 5, 3, 4, 6, 6]))
    df = with_columns(df, alias(as_struct(col("num1"), col("num2")), "nums"))
    r = pivot(df, "week", "id", "nums"; agg = Base.first(element()))
    @test names(r) == ["id", "1", "2", "3", "4"]
    s(a, b) = (num1 = a, num2 = b)
    @test isequal(collect(r["1"]), [s(1, 4), missing, s(6, 6)])
    @test isequal(collect(r["2"]), [s(3, 5), missing, missing])
    @test isequal(collect(r["3"]), [missing, s(5, 3), s(3, 6)])
    @test isequal(collect(r["4"]), [missing, missing, s(4, 4)])
end

# py-polars: operations/test_pivot.py::test_pivot_name_already_exists, ::test_duplicate_column_names_which_should_raise_14305, ::test_pivot_invalid, ::test_pivot_agg_column_ref_invalid_22479, ::test_pivot_unsupported_agg_raises_25860
@testset "pivot: errors" begin
    df = DataFrame([Series("a", ["a", "b"]), Series("b", ["b", "a"]), Series("{\"a\",\"b\"}", [1, 2])])
    @test_throws PolarsError pivot(df, ["a", "b"], "{\"a\",\"b\"}", "a"; agg = Base.first(element()))
    @test_throws PolarsError pivot(DataFrame((; a = [1, 3, 2], c = ["a", "a", "a"], d = [7, 8, 9])), "c", "a", "d")
    @test_throws MethodError pivot(DataFrame((; a = [1, 2], b = [2, 3], c = [3, 4])), "a")
    df = DataFrame((; a = ["x", "x", "x"], b = [1, 1, 1], c = [7, 8, 9], d = [0, 2, 1]))
    @test_throws PolarsError pivot(df, "a", "b", "c"; agg = sort_by(element(), col("d")))
    df = DataFrame((; index = [0, 0], data = ["foo", "bar"]))
    @test_throws PolarsError pivot(df, "index", "index", "data"; agg = Base.sum(element()))
end

# py-polars: operations/test_pivot.py::test_pivot_floats, ::test_pivot_reinterpret_5907, ::test_pivot_string_17081, ::test_pivot_empty_index_dtypes
@testset "pivot: float on values, and dtypes of index and values" begin
    df = DataFrame((; article = repeat(["a", "b"], inner = 3), weight = [1.0, 1.0, 4.4, 1.0, 8.8, 1.0], quantity = [1.0, 5.0, 1.0, 1.0, 1.0, 7.5], price = 1.0:6.0))
    @test_throws PolarsError pivot(df, "quantity", "weight", "price")
    r = pivot(df, "quantity", "weight", "price"; agg = Base.first(element()))
    @test isequal(pivoted(r), ["weight" => [1.0, 4.4, 8.8], "1.0" => [1.0, 3.0, 5.0], "5.0" => [2.0, missing, missing], "7.5" => [6.0, missing, missing]])
    r = pivot(df, "quantity", ["article", "weight"], "price")
    @test isequal(
        pivoted(r),
        [
            "article" => ["a", "a", "b", "b"], "weight" => [1.0, 4.4, 1.0, 8.8], "1.0" => [1.0, 3.0, 4.0, 5.0],
            "5.0" => [2.0, missing, missing, missing], "7.5" => [missing, missing, 6.0, missing],
        ],
    )

    df = DataFrame((; A = Int32[3, -2, 3, -2], B = ["x", "x", "y", "y"], C = [100, 50, 500, -80]))
    r = pivot(df, ["B"], ["A"], ["C"]; agg = Base.sum(element()))
    @test pivoted(r) == ["A" => [3, -2], "x" => [100, 50], "y" => [500, -80]]

    df = DataFrame((; a = ["1", "2", "3"], b = ["4", "5", "6"], c = ["7", "8", "9"]))
    r = pivot(df, "b", "a", "c"; agg = Polars.min(element()))
    @test isequal(pivoted(r), ["a" => ["1", "2", "3"], "4" => ["7", missing, missing], "5" => [missing, "8", missing], "6" => [missing, missing, "9"]])

    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
        r = pivot(DataFrame((; index = T[], on = Missing[], values = Missing[])), "on", "index", "values")
        @test names(r) == ["index"]
        @test size(r) == (0, 1)
        @test eltype(r[:index]) == T
    end
end

# py-polars: operations/test_pivot.py::test_pivot_temporal_logical_types, ::test_pivot_negative_duration
@testset "pivot: temporal index" begin
    base = DataFrame((; raw = [7, 8, 9, 0, 1, 2, 3, 4], foo = [fill("a", 3); fill("b", 5)], value = zeros(Int, 8)))
    casts = [
        cast(col("raw"), Date), cast(col("raw"), Dates.Time),
        cast_datetime(col("raw"); time_unit = :ms), cast_datetime(col("raw"); time_unit = :us),
        cast_datetime(col("raw"); time_unit = :ns), cast_datetime(col("raw"); time_unit = :ms, time_zone = "Asia/Shanghai"),
        cast_duration(col("raw"); time_unit = :ms), cast_duration(col("raw"); time_unit = :us),
        cast_duration(col("raw"); time_unit = :ns),
    ]
    for idx in casts
        df = select(base, alias(idx, "idx"), col("foo"), col("value"))
        r = pivot(df, "foo", "idx", "value")
        @test names(r) == ["idx", "a", "b"]
        # A Julia `DateTime` has milliseconds only, so compare the integers underneath.
        @test collect(select(r, cast(col("idx"), Int64))[1]) == collect(base[:raw])
        @test collect_schema(lazy(r)).types[1] == collect_schema(lazy(df)).types[1]
        @test isequal(collect(r[:a]), [0, 0, 0, missing, missing, missing, missing, missing])
        @test isequal(collect(r[:b]), [missing, missing, missing, 0, 0, 0, 0, 0])
    end

    dates = DataFrame((; root = [Date(2020, 1, 15), Date(2020, 2, 15)]))
    deltas = DataFrame((; delta = [Day(-2), Day(-1), Day(0), Day(1)]))
    df = with_columns(crossjoin(dates, deltas; maintain_order = :left_right), alias(lit(Series("value", collect(0:7))), "value"))
    r = pivot(df, "root", "delta", "value")
    @test names(r) == ["delta", "2020-01-15", "2020-02-15"]
    @test collect(r[:delta]) == Day.([-2, -1, 0, 1])
    @test collect(r["2020-01-15"]) == [0, 1, 2, 3]
    @test collect(r["2020-02-15"]) == [4, 5, 6, 7]
end

# py-polars: operations/test_pivot.py::test_pivot_agg_null_methods_23408, ::test_pivot_fill_null_type_coercion_26843, ::test_pivot_dup_name_rename_26605
@testset "pivot: aggregates on an empty cell" begin
    df = DataFrame((; idx = [0, 0, 1, 1], on = ["a", "b", "a", "c"], val = ["aa", "bb", "aa", "cc"]))
    r = pivot(df, "on", "idx", "val"; agg = is_null(Base.first(element())))
    @test pivoted(r) == ["idx" => [0, 1], "a" => [false, false], "b" => [false, true], "c" => [true, false]]
    r = pivot(df, "on", "idx", "val"; agg = fill_null(Base.first(element()), "xx"))
    @test pivoted(r) == ["idx" => [0, 1], "a" => ["aa", "aa"], "b" => ["bb", "xx"], "c" => ["xx", "cc"]]

    df = DataFrame((; x = [1, 2], y = [3, 4], z = [5, 6]))
    r = sort(pivot(df, "x", "y", "z"; agg = fill_null(Base.first(element()), 0)), "y")
    @test pivoted(r) == ["y" => [3, 4], "1" => [5, 0], "2" => [0, 6]]

    lf = unpivot(lazy(DataFrame((; variable = Missing[], a = Missing[]))), String[]; on = ["a"], variable_name = "other")
    r = collect(lf)
    @test names(r) == ["other", "value"]
    @test size(r) == (0, 2)
    @test eltype(r[:other]) == String
    @test eltype(r[:value]) == Missing
end
