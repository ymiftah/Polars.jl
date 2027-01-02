# Categorical reads back as String, so the dtype is checked through the selector
is_categorical_list(df, name) = size(select(explode(df, name), Selectors.categorical()), 2) > 0

# py-polars: datatypes/test_list.py::test_dtype, ::test_empty_list_construction
# py-polars: datatypes/test_list.py::test_null_list_construction_and_materialization
# py-polars: datatypes/test_list.py::test_list_series_construction_with_dtype_11849_11878
# py-polars: datatypes/test_list.py::test_list_of_series_with_nulls
@testset "List column construction and dtypes" begin
    df = DataFrame(
        (;
            i = [Int8[1, 2, 3]], li = [[Int8[1, 2, 3]]], u = [[typemax(UInt64)]], tm = [[Dates.Time(10, 30, 45)]],
            dt = [[Date(2022, 12, 31)]], dtm = [[DateTime(2022, 12, 31, 1, 2, 3)]],
        )
    )
    types = map(T -> Vector{Union{Missing, T}}, (Int8, Vector{Union{Missing, Int8}}, UInt64, Dates.Time, Date, DateTime))
    @test Tables.schema(df).types == types
    for (name, value) in (
            ("i", [1, 2, 3]), ("li", [[1, 2, 3]]), ("u", [typemax(UInt64)]), ("tm", [Dates.Time(10, 30, 45)]),
            ("dt", [Date(2022, 12, 31)]), ("dtm", [DateTime(2022, 12, 31, 1, 2, 3)]),
        )
        @test isequal(collect(df[name]), [value])
    end

    @test isequal(collect(DataFrame((; a = [Int[]]))["a"]), [Int[]])
    r = DataFrame([(array = Int[], not_array = 1234)])
    @test isequal(collect(r["array"]), [Int[]])
    @test collect(r["not_array"]) == [1234]
    r = DataFrame((; col = Vector{Missing}[]))
    @test size(r) == (0, 1)
    @test Tables.schema(r).types == (Vector{Missing},)

    r = DataFrame((; s = Union{Missing, Vector{Missing}}[missing, Missing[]]))
    @test nonmissingtype(only(Tables.schema(r).types)) == Vector{Missing}
    @test isequal(collect(r["s"]), [missing, Missing[]])

    @test isequal(collect(DataFrame((; a = [[1.0, 2.0], [3.3, 4.9]]))["a"]), [[1.0, 2.0], [3.3, 4.9]])
    g = DataFrame((; groups = [[(x = "A", y = missing)], [(x = "B", y = "C"), (x = "D", y = "E")]]))
    @test isequal(collect(g["groups"]), [[(x = "A", y = missing)], [(x = "B", y = "C"), (x = "D", y = "E")]])

    series = DataFrame((; x = [1, 2, 3]))["x"]
    @test isequal(collect(DataFrame((; a = [series, missing]))["a"]), [[1, 2, 3], missing])
end

# py-polars: datatypes/test_list.py::test_categorical_list, ::test_nested_logical
@testset "Lists of Categorical" begin
    values = [["a", "b"], ["c"], ["a", "d", "d"]]
    s = select(DataFrame((; a = values)), Lists.apply(col("a"), cast_categorical(element())))
    @test is_categorical_list(s, "a")
    @test isequal(collect(s["a"]), values)
    @test values_of(s, flatten(col("a"); empty_as_null = false)) == ["a", "b", "c", "a", "d", "d"]

    nested = select(DataFrame((; col = ["a", "b"])), implode(implode(cast_categorical(col("col")))))
    @test isequal(collect(nested["col"]), [[["a", "b"]]])
end

# py-polars: datatypes/test_list.py::test_list_std, ::test_list_median, ::test_list_agg_temporal
@testset "Lists.std / median / temporal reductions" begin
    d = DataFrame(
        (;
            int = [[1, 2, 3, 4, 5]], float = [[1.0, 2.0, 3.0, 4.0, 5.0]],
            duration = [Microsecond.(1000:1000:5000)],
        )
    )
    for (reduce, value, duration) in (
            (Lists.std, 1.5811388300841898, nothing), (Lists.median, 3.0, Microsecond(3000)),
        )
        r = select(d, reduce(col("int", "float")))
        @test Tables.schema(r).types == (Float64, Float64)
        @test collect(r["int"]) ≈ [value]
        @test collect(r["float"]) ≈ [value]
        if duration === nothing
            @test_throws PolarsError select(d, reduce(col("duration")))
        else
            @test collect(select(d, reduce(col("duration")))["duration"]) == [duration]
        end
    end
end
