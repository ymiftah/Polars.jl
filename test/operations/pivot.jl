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

# py-polars: operations/test_pivot.py::test_pivot_aggregate
@testset "pivot: first, len and sum of each cell, with a null value" begin
    df = DataFrame((; a = [1, 1, 2, 2, 3], b = ["a", "a", "b", "b", "b"], c = [2, 4, missing, 8, 10]))
    m = missing
    for (agg_, c1, c2, c3) in [
            (Base.first(element()), [2, m], [m, m], [m, 10]),
            (len(), [2, 0], [0, 2], [0, 1]),
            (Base.sum(element()), [6, 0], [0, 8], [0, 10]),
        ]
        r = pivot(df, "a", "b", "c"; agg = agg_)
        @test isequal(pivoted(r), ["b" => ["a", "b"], "1" => c1, "2" => c2, "3" => c3])
    end
end

# py-polars: operations/test_pivot.py::test_pivot_categorical_index
@testset "pivot: categorical columns" begin
    df = DataFrame((; A = ["Fire", "Water", "Water", "Fire"], B = ["Car", "Car", "Car", "Ship"], C = fill("Paper", 4)))
    df = with_columns(df, cast_categorical(col("A")), cast_categorical(col("B")), cast_categorical(col("C")))
    index = ["A", "C"]
    r = pivot(df, "B", index, "B"; agg = len(), maintain_order = false)
    @test names(r) == [index; "Car"; "Ship"]
    @test names(select(r, Selectors.categorical())) == index
    r = sort(r, cast(col("A"), String))
    @test collect(r[:A]) == ["Fire", "Water"]
    @test collect(r[:Car]) == [1, 2]
    @test collect(r[:Ship]) == [1, 0]
    @test eltype(r[:Car]) == UInt32
end

# py-polars: operations/test_pivot.py::test_pivot_multiple_values_column_names_5116
@testset "pivot: without agg, two values for a cell are an error" begin
    df = DataFrame((; x1 = 1:8, x2 = 8:-1:1, c1 = repeat(["A", "B"], 4), c2 = repeat(["C", "C", "D", "D"], 2)))
    @test_throws PolarsError pivot(df, "c2", "c1", ["x1", "x2"]; separator = "|")
    r = pivot(df, "c2", "c1", ["x1", "x2"]; separator = "|", agg = Base.first(element()))
    @test pivoted(r) == ["c1" => ["A", "B"], "x1|C" => [1, 2], "x1|D" => [3, 4], "x2|C" => [8, 7], "x2|D" => [6, 5]]
end

# py-polars: operations/test_pivot.py::test_pivot_duplicate_names_7731, ::test_pivot_null_on_values_27272
@testset "pivot: names made from several on columns, and nulls" begin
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

    df = DataFrame((; id = ["a", "a", "b"], cat = ["X", missing, missing], val = [1, 2, 3]))
    r = pivot(df, "cat", "id", "val"; agg = Base.sum(element()))
    @test pivoted(r) == ["id" => ["a", "b"], "X" => [1, 0], "null" => [2, 3]]
    r = pivot(df, "cat", "id", "val"; agg = Base.first(element()))
    @test isequal(pivoted(r), ["id" => ["a", "b"], "X" => [1, missing], "null" => [2, 3]])
end

# py-polars: operations/test_pivot.py::test_pivot_name_already_exists, ::test_duplicate_column_names_which_should_raise_14305, ::test_pivot_invalid, ::test_pivot_agg_column_ref_invalid_22479, ::test_pivot_unsupported_agg_raises_25860
@testset "pivot: errors" begin
    df = DataFrame([Series("a", ["a", "b"]), Series("b", ["b", "a"]), Series("{\"a\",\"b\"}", [1, 2])])
    @test_throws PolarsError pivot(df, ["a", "b"], "{\"a\",\"b\"}", "a"; agg = Base.first(element()))
    @test_throws PolarsError pivot(DataFrame((; a = [1, 3, 2], c = ["a", "a", "a"], d = [7, 8, 9])), "c", "a", "d")
    @test_throws ArgumentError pivot(DataFrame((; a = [1, 2], b = [2, 3], c = [3, 4])), "a") # neither index nor values
    df = DataFrame((; a = ["x", "x", "x"], b = [1, 1, 1], c = [7, 8, 9], d = [0, 2, 1]))
    @test_throws PolarsError pivot(df, "a", "b", "c"; agg = sort_by(element(), col("d")))
    df = DataFrame((; index = [0, 0], data = ["foo", "bar"]))
    @test_throws PolarsError pivot(df, "index", "index", "data"; agg = Base.sum(element()))
end

# py-polars: operations/test_pivot.py::test_pivot_reinterpret_5907, ::test_pivot_empty_index_dtypes
@testset "pivot: dtypes of index and values" begin
    df = DataFrame((; A = Int32[3, -2, 3, -2], B = ["x", "x", "y", "y"], C = [100, 50, 500, -80]))
    r = pivot(df, ["B"], ["A"], ["C"]; agg = Base.sum(element()))
    @test pivoted(r) == ["A" => [3, -2], "x" => [100, 50], "y" => [500, -80]]

    r = pivot(DataFrame((; index = UInt8[], on = Missing[], values = Missing[])), "on", "index", "values")
    @test names(r) == ["index"]
    @test size(r) == (0, 1)
    @test eltype(r[:index]) == UInt8
end

# py-polars: operations/test_pivot.py::test_pivot_temporal_logical_types, ::test_pivot_negative_duration
@testset "pivot: temporal index" begin
    base = DataFrame((; raw = [7, 8, 9, 0, 1, 2, 3, 4], foo = [fill("a", 3); fill("b", 5)], value = zeros(Int, 8)))
    casts = [
        cast(col("raw"), Date), cast_datetime(col("raw"); time_unit = :ms, time_zone = "Asia/Shanghai"),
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

@testset "pivot: arguments as in Python" begin
    df = DataFrame((; day = ["Mon", "Mon", "Tue"], city = ["A", "B", "A"], t = [1, 2, 3], u = [1.5, 2.5, 3.5]))
    expected = DataFrame((; day = ["Mon", "Tue"], A = [1, 3], B = [2, missing]))
    @test isequal(pivot(df, "city", "day", "t"), expected)
    @test isequal(pivot(df, "city"; index = "day", values = "t"), expected)
    @test isequal(pivot(df, :city; index = [:day], values = Selectors.by_name("t")), expected)
    # without `values`, all other columns, and without `index` too
    @test names(pivot(df, "city"; index = "day")) == ["day", "t_A", "t_B", "u_A", "u_B"]
    @test names(pivot(df, "city"; values = "t")) == ["day", "u", "A", "B"]
    @test names(pivot(df, "city"; index = "day", on_columns = ["B", "A", "C"], values = "t")) == ["day", "B", "A", "C"]

    twice = concat([df, df])
    @test_throws PolarsError pivot(twice, "city", "day", "t") # several values in a cell
    for (name, a) in ((:sum, 2), (:mean, 1), (:median, 1), (:min, 1), (:max, 1), (:first, 1), (:last, 1), (:len, 2))
        by_name = pivot(twice, "city"; index = "day", values = "t", agg = name)
        @test by_name["A"][1] == a
    end
    @test pivot(twice, "city"; index = "day", values = "t", agg = sum(element()) * 10)["A"][1] == 20
    @test_throws ArgumentError pivot(twice, "city"; index = "day", values = "t", agg = :nope)

    # A LazyFrame has to know its columns before the query runs.
    lf = pivot(lazy(df), "city"; index = "day", values = "t", on_columns = ["A", "B"])
    @test collect_schema(lf).names |> collect .|> string == ["day", "A", "B"]
    @test isequal(sort(collect(lf), "day"), expected)
    @test_throws UndefKeywordError pivot(lazy(df), "city"; index = "day", values = "t")
end
