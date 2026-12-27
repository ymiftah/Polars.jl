using TimeZones

@testset "constructors: values round-trip with the dtype of their Julia type" begin
    # py-polars: constructors/test_any_value_fallbacks.py::test_fallback_with_dtype_strict, ::test_fallback_without_dtype
    for (T, values) in (
            (Int64, [-1, 0, 100_000, missing]),
            (Float64, [-1.5, 0.0, 10.0, missing]),
            (Bool, [true, false, missing]),
            (Vector{UInt8}, [b"123", b"xyz", missing]),
            (String, ["123", "xyz", missing]),
            (Date, [Date(1970, 1, 1), Date(2020, 12, 31), missing]),
            (Dates.Time, [Dates.Time(0, 0), Dates.Time(23, 59, 59), missing]),
            (DateTime, [DateTime(1970, 1, 1), DateTime(2020, 12, 31, 23, 59, 59), missing]),
            (Millisecond, [Millisecond(Hour(0)), Millisecond(Second(100)), missing]),
        )
        # typed, and as the `Vector{Any}` a list of mixed Python objects would be
        for input in (values, Any[values...])
            s = Series("", input)
            @test eltype(s) == Union{Missing, T}
            @test isequal(collect(s), values)
        end
    end

    s = Series("", [(a = Int8(1), b = "foo"), (a = Int8(-1), b = "bar")])
    @test eltype(s) == @NamedTuple{a::Union{Missing, Int8}, b::Union{Missing, String}}
    @test [(x.a, x.b) for x in s] == [(1, "foo"), (-1, "bar")]

    s = Series("", [(a = 1, b = "foo", c = missing), (a = -1, b = "bar", c = 3.0)])
    @test eltype(s) == @NamedTuple{a::Union{Missing, Int64}, b::Union{Missing, String}, c::Union{Missing, Float64}}
    @test isequal([(x.a, x.b, x.c) for x in s], [(1, "foo", missing), (-1, "bar", 3.0)])

    # Categorical and Decimal have no Julia element type to infer from, so they are casts
    df = DataFrame((; c = ["a", "b", "a", missing], d = ["12.345", "0.789", missing, missing]))
    out = select(df, cast_categorical(col("c")), cast(cast_decimal(col("d"), 10, 3), String))
    @test isequal(collect(out[:c]), ["a", "b", "a", missing])
    @test isequal(collect(out[:d]), ["12.345", "0.789", missing, missing])
end

@testset "constructors: non-strict conversion is a cast with strict = false" begin
    # py-polars: constructors/test_any_value_fallbacks.py::test_fallback_with_dtype_nonstrict
    casted(v, f) = collect(select(DataFrame((; a = v)), f(col("a")))[1])
    to(T) = x -> cast(x, T; strict = false)

    @test casted([false, true], to(Int64)) == [0, 1]
    @test casted([0, -1], to(Int64)) == [0, -1]
    @test casted([0.0, 2.5], to(Int64)) == [0, 2]
    @test casted([Date(1970, 1, 2)], to(Int64)) == [1]
    @test isequal(casted(["5", "xyz"], to(Int64)), [5, missing])

    @test casted([false, true], to(Float64)) == [0.0, 1.0]
    @test casted([0, -1], to(Float64)) == [0.0, -1.0]
    @test casted([0.0, 2.5], to(Float64)) == [0.0, 2.5]
    @test casted([Date(1970, 1, 2)], to(Float64)) == [1.0]
    @test isequal(casted(["5", "xyz"], to(Float64)), [5.0, missing])

    @test casted([0, -1], to(Bool)) == [false, true]
    @test casted([0.0, 2.5], to(Bool)) == [false, true]
    # upstream's constructor gives null for these; the cast has no such conversion
    @test_throws PolarsError casted([Date(1970, 1, 1)], to(Bool))
    @test_throws PolarsError casted(["true"], to(Bool))

    @test casted(["xyz"], to(Vector{UInt8})) == [b"xyz"]

    @test casted([1], to(String)) == ["1"]
    @test casted([2.5], to(String)) == ["2.5"]
    @test casted([Date(1970, 1, 1)], to(String)) == ["1970-01-01"]
    @test casted([true], to(String)) == ["true"]

    @test casted([1], to(Date)) == [Date(1970, 1, 2)]
    @test casted([2.5], to(Date)) == [Date(1970, 1, 3)]
    @test casted([Date(1970, 1, 1)], to(Date)) == [Date(1970, 1, 1)]
    @test casted([DateTime(2000, 1, 1, 12)], to(Date)) == [Date(2000, 1, 1)]

    # nanoseconds, which Python's `time` drops
    @test casted([1], to(Dates.Time)) == [Dates.Time(0, 0, 0, 0, 0, 1)]
    @test casted([2.5], to(Dates.Time)) == [Dates.Time(0, 0, 0, 0, 0, 2)]
    @test casted([Dates.Time(12)], to(Dates.Time)) == [Dates.Time(12)]
    @test casted([DateTime(2000, 1, 1, 12)], to(Dates.Time)) == [Dates.Time(12)]

    micros = x -> casted(x, c -> cast(cast_datetime(c), Int64))
    @test micros([1]) == [1]
    @test micros([2.5]) == [2]
    @test micros([Date(1970, 1, 1)]) == [0]
    @test casted([DateTime(2000, 1, 1, 12)], c -> cast_datetime(c)) == [DateTime(2000, 1, 1, 12)]

    micros = x -> casted(x, c -> cast(cast_duration(c), Int64))
    @test micros([1]) == [1]
    @test micros([2.5]) == [2]
    @test micros([Dates.Time(12)]) == [12 * 3_600_000_000]
    @test micros([Millisecond(Hour(5))]) == [5 * 3_600_000_000]

    for (values, expected) in (
            (["xyz"], "xyz"), ([1], "1"), ([2.5], "2.5"), ([Date(1970, 1, 1)], "1970-01-01"), ([true], "true"),
        )
        @test casted(values, c -> cast_categorical(cast(c, String))) == [expected]
    end

    decimals = x -> casted(x, c -> cast(cast_decimal(c, 5, 3), String))
    @test isequal(decimals(["12", "1.2345", "123456"]), ["12.000", "1.234", missing])
    @test decimals([0, -1]) == ["0.000", "-1.000"]
    @test decimals([0.0, 2.5]) == ["0.000", "2.500"]

    @test isequal(casted([1, 1_000], to(Int8)), [1, missing])
end

@testset "constructors: no dtype or strict keyword, a mixed column takes the common type or raises" begin
    # py-polars: constructors/test_any_value_fallbacks.py::test_fallback_without_dtype_strict_failure
    for values in (
            Any[b"123", "xyz"], Any["123", b"xyz"], Any[Dates.Time(0), 1_000], Any[Hour(0), 1_000],
            Any[(a = 1, b = "foo"), (a = -1, b = Date(2020, 12, 31))],
        )
        @test_throws ArgumentError DataFrame((; a = values))
    end
    # these upcast, where the strict Python constructor raises
    # py-polars: constructors/test_any_value_fallbacks.py::test_fallback_without_dtype_nonstrict_mixed_types
    # py-polars: constructors/test_series.py::test_upcast_primitive_and_strings
    for (values, T, expected) in (
            (Any[true, 2], Int64, [1, 2]),
            (Any[1, 2.0], Float64, [1.0, 2.0]),
            (Any[1.0, 2], Float64, [1.0, 2.0]),
            (Any[1, 1.0, 1], Float64, [1.0, 1.0, 1.0]),
            (Any[true, 1], Int64, [1, 1]),
            (Any[true, 1.0], Float64, [1.0, 1.0]),
            (Any[false, 1], Int64, [0, 1]),
            (
                Any[Date(1970, 1, 1), DateTime(2022, 12, 31)], DateTime,
                [DateTime(1970, 1, 1), DateTime(2022, 12, 31)],
            ),
            (
                Any[DateTime(1970, 1, 1), Date(2020, 12, 31)], DateTime,
                [DateTime(1970, 1, 1), DateTime(2020, 12, 31)],
            ),
        )
        s = Series("", values)
        @test eltype(s) == T
        @test collect(s) == expected
    end
    s = Series("", Any[(a = missing,), (a = 1.0,), (a = 1,)])
    @test eltype(s) == @NamedTuple{a::Union{Missing, Float64}}
    @test isequal([x.a for x in s], [missing, 1.0, 1.0])

    # where the non-strict Python constructor falls back to String or Object
    for values in (
            Any[2.0, "c"], Any[1, 2.0, b"d", Date(2022, 1, 1)], Any[1, 1, "1.0"], Any[1, 1.0, "1.0"],
            Any[false, "1.0"],
        )
        @test_throws ArgumentError Series("", values)
    end
    # py-polars: constructors/test_series.py::test_series_mixed_dtypes_string, ::test_series_mixed_dtypes_object
    @test_throws ArgumentError Series("", Any[[12], "foo", 9])
    @test_throws ArgumentError Series("", Any[[12], b"foo", 9])

    # py-polars: constructors/test_series.py::test_series_mixed_dtypes_list
    s = Series("", [[0.1, 1]])
    @test eltype(s) == Vector{Union{Missing, Float64}}
    @test collect(s) == [[0.1, 1.0]]

    # py-polars: constructors/test_dataframe.py::test_df_mixed_dtypes_string, ::test_df_mixed_dtypes_object
    @test_throws ArgumentError DataFrame((; x = [Any["abc", 12, 34.5]], y = [1]))
    @test_throws ArgumentError DataFrame((; x = [Any[b"abc", 12, 34.5]], y = [1]))

    # py-polars: constructors/test_dataframe.py::test_df_init_nested_mixed_types
    df = DataFrame((; key = [Any[(value = 1,), (value = 1.0,)]]))
    @test eltype(df[:key]) == Vector{Union{Missing, @NamedTuple{value::Union{Missing, Float64}}}}
    @test [x.value for x in only(df[:key])] == [1.0, 1.0]

    # py-polars: constructors/test_constructors.py::test_from_dict_upcast_primitive
    df = DataFrame((; a = Any[1, 2.1, 3], b = Any[4, 5, 6.4]))
    @test eltype.((df[:a], df[:b])) == (Float64, Float64)
    @test collect(df[:a]) == [1.0, 2.1, 3.0]
    @test collect(df[:b]) == [4.0, 5.0, 6.4]
end

@testset "constructors: integers beyond 64 bits" begin
    # py-polars: constructors/test_any_value_fallbacks.py::test_fallback_without_dtype_large_int
    @test_throws ArgumentError Series("", Any[1, big(2)^128, missing])
    # 128-bit integers cannot be made from Julia values (docs/src/limitations.md)
    # py-polars: constructors/test_any_value_fallbacks.py::test_fallback_with_dtype_large_int, ::test_i128_overflow_to_null_26659
    @test_throws PolarsError Series("", Union{Missing, Int128}[1, missing])
    @test_throws PolarsError DataFrame((; a = [typemin(Int128)]))
    # py-polars: constructors/test_constructors.py::test_from_dicts_infer_integer_types
    df = DataFrame(
        [(a = Int64(2)^7 - 1, b = Int64(2)^15 - 1, c = Int64(2)^31 - 1, d = typemax(Int64))]
    )
    @test all(n -> eltype(df[n]) == Int64, names(df))
    @test_throws PolarsError DataFrame([(e = typemax(Int128),)])
    @test_throws PolarsError DataFrame([(f = typemax(UInt128),)])
    @test_throws ArgumentError DataFrame([(too_big = big(2)^128,)])
end

@testset "constructors: categorical literals and float to string" begin
    # py-polars: constructors/test_any_value_fallbacks.py::test_categorical_lit_18874
    df = with_columns(DataFrame((; a = [1, 2, 3])), alias(cast_categorical(lit("foo")), "b"))
    expected = with_columns(
        DataFrame((; a = [1, 2, 3], b = ["foo", "foo", "foo"])), cast_categorical(col("b"))
    )
    @test df == expected
    @test Polars.native_repr(df) == Polars.native_repr(expected)

    # py-polars: constructors/test_any_value_fallbacks.py::test_float_to_string_precision_25257
    df = DataFrame((; a = [0.123, 0.123456789]))
    @test collect(select(df, cast(col("a"), String))[1]) == ["0.123", "0.123456789"]
end

@testset "constructors: from a NamedTuple of columns" begin
    # py-polars: constructors/test_constructors.py::test_init_dict
    @test size(DataFrame((;))) == (0, 0)
    df = DataFrame((; a = Missing[], b = Missing[]))
    @test size(df) == (0, 2)
    @test eltype(df[:a]) == eltype(df[:b]) == Missing
    # `[]` has no element type to infer from, where Python gives a Null column
    @test_throws ArgumentError DataFrame((; a = [], b = []))
    df = DataFrame((; a = Date[], b = String[]))
    @test size(df) == (0, 2)
    @test (eltype(df[:a]), eltype(df[:b])) == (Date, String)
    df = DataFrame((; a = [Missing[]], b = [Missing[]]))
    @test eltype(df[:a]) == eltype(df[:b]) == Vector{Missing}
    @test size(df) == (1, 2)
    @test isempty(only(df[:a])) && isempty(only(df[:b]))
    df = DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0]))
    @test size(df) == (3, 2)
    @test names(df) == ["a", "b"]
    @test (eltype(df[:a]), eltype(df[:b])) == (Int64, Float64)
    df = DataFrame((; a = Int8[1, 2, 3], b = Float32[1, 2, 3]))
    @test (eltype(df[:a]), eltype(df[:b])) == (Int8, Float32)
    dates = [Date(2022, 12, 31), Date(2022, 12, 31)]
    datetimes = [DateTime(2022, 12, 31, 23, 59, 59), DateTime(2022, 12, 31, 23, 59, 59)]
    for df in (
            DataFrame((; dt = dates, dtm = datetimes)),
            with_columns(
                DataFrame((; dt = [19357, 19357], dtm = [1672531199000000, 1672531199000000])),
                cast(col("dt"), Date), cast_datetime(col("dtm")),
            ),
        )
        @test (eltype(df[:dt]), eltype(df[:dtm])) == (Date, DateTime)
        @test collect(df[:dt]) == dates && collect(df[:dtm]) == datetimes
        @test occursin("datetime[μs]", Polars.native_repr(df))
    end
    df = rename(DataFrame((; a = [1, 2, 3], b = [4, 5, 6])), "a" => "c", "b" => "d")
    @test names(df) == ["c", "d"]
    df = with_columns(df, cast(col("d"), Int8))
    @test (eltype(df[:c]), eltype(df[:d])) == (Int64, Int8)
    for empty_value in (missing, "", NamedTuple[], (;))
        rows = [(field = (sub_field = empty_value, sub_field_2 = 2),)]
        ismissing(empty_value) || empty_value == "" || continue
        @test isequal(DataFrame(rows)[:field][1].sub_field, empty_value)
    end

    # py-polars: constructors/test_constructors.py::test_error_string_dtypes
    # there is no dtype-by-name: a string is not a type
    df = DataFrame((; x = [1, 2]))
    @test_throws ErrorException cast(col("x"), Symbol)
    @test_throws ErrorException cast(col("x"), "f32")

    # py-polars: constructors/test_constructors.py::test_init_py_dtype
    for T in (Int64, Vector{UInt8}, Float64, String, Date, Dates.Time, DateTime, Microsecond, Bool)
        for values in (Union{Missing, T}[missing], T[])
            @test nonmissingtype(eltype(Series("s", values))) == (T == Microsecond ? Microsecond : T)
            @test nonmissingtype(eltype(DataFrame((; col = values))[:col])) == T
        end
    end

    # py-polars: constructors/test_constructors.py::test_init_py_dtype_misc_float
    @test eltype(Series("s", Float64[100])) == Float64
    df = DataFrame((; x = Float64[100.0], y = Float64[200], z = Union{Missing, Float64}[missing]))
    @test all(n -> nonmissingtype(eltype(df[n])) == Float64, names(df))
    @test isequal([df[:x][1], df[:y][1], df[:z][1]], [100.0, 200.0, missing])

    # py-polars: constructors/test_constructors.py::test_series_init_with_python_type_7737
    for T in (Int64, Float64, Bool, String)
        @test eltype(Series("", T[])) == T
    end

    # py-polars: constructors/test_constructors.py::test_df_init_dict_raise_on_expression_input
    @test_throws ArgumentError DataFrame((; a = col("a")))
    # an error, though an internal one
    @test_throws Exception DataFrame((; a = col("a"), b = [3, 4, 5]))
    @test_throws ArgumentError DataFrame((; a = [col("a")]))

    # py-polars: constructors/test_constructors.py::test_init_with_explicit_binary_schema
    df = DataFrame((; a = [b"hello", b"world"]))
    @test eltype(df[:a]) == Vector{UInt8}
    @test collect(df[:a]) == [b"hello", b"world"]
    s = Series("a", [b"hello", b"world"])
    @test eltype(s) == Vector{UInt8}
    @test collect(s) == [b"hello", b"world"]
end

@testset "constructors: values that are not vectors" begin
    # py-polars: constructors/test_dataframe.py::test_df_init_from_generator_dict_view
    d = Dict(0 => "x", 1 => "y", 2 => "z")
    # columns are vectors here, so an iterator has to be collected
    @test_throws "`collect`" DataFrame((; keys = keys(d), vals = values(d)))
    @test names(DataFrame((; keys = collect(keys(d)), vals = collect(values(d))))) == ["keys", "vals"]
    # py-polars: constructors/test_dataframe.py::test_df_init_from_generator_reversed_dict_view
    @test_throws ArgumentError DataFrame((; rev_vals = Iterators.reverse(["x", "y", "z"])))
    df = DataFrame((; rev_vals = collect(Iterators.reverse(["x", "y", "z"]))))
    @test collect(df[:rev_vals]) == ["z", "y", "x"]

    # py-polars: constructors/test_dataframe.py::test_bytes_scalar_broadcast_27620
    # no scalar broadcasting in the constructor; literals do it afterwards
    @test_throws "`fill`" DataFrame((; a = "foo", c = [10, 20, 30]))
    @test_throws ArgumentError DataFrame((; a = col("a"), c = [10, 20, 30]))
    # a literal alone is one row, so broadcast it next to an existing column
    df = select(
        with_columns(
            DataFrame((; c = [10, 20, 30])),
            alias(cast(lit("foo"), Vector{UInt8}), "a"), alias(lit("foo"), "b"),
        ), col("a"), col("b"), col("c"),
    )
    @test names(df) == ["a", "b", "c"]
    @test collect(df[:a]) == fill(b"foo", 3)
    @test collect(df[:b]) == fill("foo", 3)
    @test collect(df[:c]) == [10, 20, 30]
end

@testset "constructors: casts of a new frame" begin
    # py-polars: constructors/test_dataframe.py::test_df_init_strict
    df = DataFrame((; a = [1, 2, 3.0]))
    out = select(df, cast(col("a"), Int8))
    @test eltype(out[:a]) == Int8
    @test collect(out[:a]) == [1, 2, 3]

    # py-polars: constructors/test_dataframe.py::test_df_init_from_series_strict
    df = DataFrame([Series("a", [-1, 0, 1])])
    @test_throws PolarsError select(df, cast(col("a"), UInt8; strict = true))
    out = select(df, cast(col("a"), UInt8; strict = false))
    @test eltype(out[:a]) == Union{Missing, UInt8}
    @test isequal(collect(out[:a]), [missing, 0, 1])

    # py-polars: constructors/test_dataframe.py::test_temporal_string_schema_overrides
    df = DataFrame(
        (;
            date = ["2024-01-01", "2025-10-07"],
            datetime = ["2024-01-01 23:59:59", "2024-01-02T13:30:00.123456"],
        )
    )
    # py-polars: constructors/test_series.py::test_temporal_dtype_string_values
    out = select(df, Strings.to_date(col("date")), Strings.to_datetime(col("datetime")))
    @test (eltype(out[:date]), eltype(out[:datetime])) == (Date, DateTime)
    @test collect(out[:date]) == [Date(2024, 1, 1), Date(2025, 10, 7)]
    @test collect(Dt.microsecond(col("datetime")) |> e -> select(out, e)[1]) == [0, 123456]
    @test collect(out[:datetime])[1] == DateTime(2024, 1, 1, 23, 59, 59)
    # the Time column of the upstream case needs a `Strings.to_time`, which is missing
end

@testset "constructors: structured rows" begin
    # py-polars: constructors/test_constructors.py::test_init_structured_objects
    trades = [
        (timestamp = DateTime(2022, 9, 8, 14, 30, 45), ticker = "AAPL", price = 157.5, size = 125),
        (timestamp = DateTime(2022, 9, 9, 10, 15, 12), ticker = "FLSY", price = 10.0, size = 1500),
        (timestamp = DateTime(2022, 9, 7, 15, 30), ticker = "MU", price = 55.5, size = 400),
    ]
    rows(df) = [ntuple(j -> df[j][i], size(df, 2)) for i in 1:size(df, 1)]
    raw = [Tuple(t) for t in trades]
    df = DataFrame(trades)
    @test names(df) == ["timestamp", "ticker", "price", "size"]
    @test eltype.(Tuple(df[n] for n in names(df))) == (DateTime, String, Float64, Int64)
    @test rows(df) == raw
    out = with_columns(df, cast_datetime(col("timestamp"); time_unit = :ms), cast(col("size"), Int32))
    @test eltype(out[:size]) == Int32
    @test occursin("datetime[ms]", Polars.native_repr(out))
    out = select(
        df, alias(cast_datetime(col("timestamp"); time_unit = :ms), "ts"),
        alias(cast_categorical(col("ticker")), "tk"), alias(col("price"), "pc"),
        alias(cast(col("size"), UInt16), "sz"),
    )
    @test names(out) == ["ts", "tk", "pc", "sz"]
    @test eltype(out[:sz]) == UInt16
    @test occursin("cat", Polars.native_repr(out))
    @test rows(out) == raw

    # py-polars: constructors/test_constructors.py::test_init_structured_objects_unhashable
    data = [
        (dt = DateTime(2017, 1, 1), info = Dict("a" => 1, "b" => 2)),
        (dt = DateTime(2017, 1, 2), info = Dict("a" => 2, "b" => 2)),
    ]
    df = DataFrame(data)
    @test eltype(df[:dt]) == DateTime
    # a `Dict` is a list of key/value pairs here, where a Python dict is a struct
    @test eltype(df[:info]) <: AbstractVector
    @test [Dict(p.key => p.value for p in x) for x in df[:info]] == [r.info for r in data]

    # py-polars: constructors/test_constructors.py::test_init_structured_objects_nested
    struct_rows = [
        (x = 100, y = (a = "hello", b = 800, c = (d = DateTime(2023, 4, 12, 10, 30), e = -10.5, f = "world"))),
    ]
    df = DataFrame(struct_rows)
    @test names(df) == ["x", "y"]
    @test eltype(df[:x]) == Int64
    y = df[:y][1]
    @test (y.a, y.b, y.c.d, y.c.e, y.c.f) == ("hello", 800, DateTime(2023, 4, 12, 10, 30), -10.5, "world")
    flat = unnest(unnest(df, "y"), "c")
    flat = with_columns(
        flat, cast(col("x"), Int16), cast(col("b"), Int32), cast_datetime(col("d"); time_unit = :ms),
        cast(col("e"), Float32),
    )
    @test names(flat) == ["x", "a", "b", "d", "e", "f"]
    @test eltype.(Tuple(flat[n] for n in names(flat))) == (Int16, String, Int32, DateTime, Float32, String)
    @test occursin("datetime[ms]", Polars.native_repr(flat))
    @test only(rows(flat)) == (100, "hello", 800, DateTime(2023, 4, 12, 10, 30), -10.5, "world")

    # py-polars: constructors/test_constructors.py::test_dataclasses_initvar_typing
    abc = (x = Date(1999, 12, 31), y = 100.0)
    df = DataFrame([abc])
    @test names(df) == ["x", "y"]
    @test (df[:x][1], df[:y][1]) == Tuple(abc)

    # py-polars: constructors/test_constructors.py::test_collections_namedtuple
    nt = [(id = 1, info = "a"), (id = 2, info = "b"), (id = 3, info = "c")]
    df = DataFrame(nt)
    @test df == DataFrame((; id = [1, 2, 3], info = ["a", "b", "c"]))
    df = DataFrame((; data = nt, misc = ["x", "y", "z"]))
    @test [(d.id, d.info) for d in df[:data]] == [(1, "a"), (2, "b"), (3, "c")]
    @test collect(df[:misc]) == ["x", "y", "z"]
end

@testset "constructors: from records" begin
    rows(df) = [ntuple(j -> df[j][i], size(df, 2)) for i in 1:size(df, 1)]

    # py-polars: constructors/test_constructors.py::test_init_records
    dicts = [(a = 1, b = 2), (b = 1, a = 2), (a = 1, b = 2)]
    df = DataFrame(dicts)
    @test df == DataFrame((; a = [1, 2, 1], b = [2, 1, 2]))
    df = DataFrame([Dict("a" => 1, "b" => 2), Dict("b" => 1, "a" => 2)])
    @test collect(df[:a]) == [1, 2] && collect(df[:b]) == [2, 1]
    df = rename(DataFrame([(a = 1, b = 2, c = 3)]), "a" => "x", "b" => "y", "c" => "z")
    @test names(df) == ["x", "y", "z"]
    df = DataFrame([(a = 1, b = 2, c = 3)])
    @test names(select(df, col("c"), col("b"), col("a"))) == ["c", "b", "a"]
    for name in ("c", "b", "a")
        out = select(df, col(name))
        @test names(out) == [name]
        @test collect(out[name]) == [df[name][1]]
    end

    # py-polars: constructors/test_constructors.py::test_init_records_schema_order
    # `dictrowtable` collects the keys of every row, `DataFrame` alone takes the first row's
    data = Dict{Symbol, Int}[
        Dict(:c => 3, :b => 2, :a => 1), Dict(:b => 2, :d => 4), Dict{Symbol, Int}(),
        Dict(:a => 1, :b => 2, :c => 3), Dict(:d => 4, :b => 2, :a => 1), Dict(:c => 3, :b => 2),
    ]
    df = DataFrame(Tables.dictrowtable(data))
    @test sort(names(df)) == ["a", "b", "c", "d"]
    for (key, value) in (:a => 1, :b => 2, :c => 3, :d => 4)
        @test isequal(collect(df[String(key)]), [get(row, key, missing) for row in data])
    end

    # py-polars: constructors/test_constructors.py::test_from_dicts_missing_columns
    df = DataFrame(Tables.dictrowtable([Dict(:a => 1), Dict(:b => 2)]))
    @test isequal(collect(df[:a]), [1, missing])
    @test isequal(collect(df[:b]), [missing, 2])
    df = select(DataFrame([(a = 1, b = 2)]), col("a"))
    @test names(df) == ["a"] && collect(df[:a]) == [1]

    # py-polars: constructors/test_constructors.py::test_from_dicts_schema_columns_do_not_match
    df = select(DataFrame([(a = 1, b = 2)]), alias(cast(lit(missing), Int64), "x"))
    @test names(df) == ["x"] && isequal(collect(df[:x]), [missing])

    # py-polars: constructors/test_constructors.py::test_from_dicts_schema
    df = with_columns(
        DataFrame([(a = 1, b = 4), (a = 2, b = 5), (a = 3, b = 6)]),
        alias(cast(lit(missing), Int32), "c"),
    )
    @test eltype.((df[:a], df[:b])) == (Int64, Int64)
    @test nonmissingtype(eltype(df[:c])) == Int32
    @test collect(df[:a]) == [1, 2, 3] && collect(df[:b]) == [4, 5, 6]
    @test all(ismissing, df[:c])
    df = DataFrame((; colx = String[], coly = Int32[]))
    @test (eltype(df[:colx]), eltype(df[:coly])) == (String, Int32)

    # py-polars: constructors/test_constructors.py::test_from_rows_dtype
    df = DataFrame(vcat(fill((foo = missing, bar = missing), 50), [(foo = "1.23", bar = missing)]))
    @test nonmissingtype(eltype(df[:foo])) == String
    @test eltype(df[:bar]) == Missing
    @test (count(ismissing, df[:foo]), count(ismissing, df[:bar])) == (50, 51)

    # py-polars: constructors/test_dataframe.py::test_df_init_rows_overrides_non_existing
    df = select(DataFrame([(a = 1,)]), cast(col("a"), Int8))
    @test names(df) == ["a"] && eltype(df[:a]) == Int8
    df = with_columns(DataFrame([(a = 3, b = 1.0)]), cast(col("a"), Int8))
    @test (eltype(df[:a]), eltype(df[:b])) == (Int8, Float64)

    # py-polars: constructors/test_constructors.py::test_init_from_list_shape_6968
    for column in ([1, 2, 3], [missing, 2, 3])
        df = DataFrame([Series("column_0", column), Series("column_1", [missing, missing, missing])])
        @test size(df) == (3, 2)
    end
end

@testset "constructors: nested data" begin
    # py-polars: constructors/test_constructors.py::test_from_dicts_list_without_dtype
    df = DataFrame([(id = 1, hint = ["some_text_here"]), (id = 2, hint = [missing])])
    @test collect(df[:id]) == [1, 2]
    @test isequal(collect(df[:hint]), [["some_text_here"], [missing]])

    # py-polars: constructors/test_constructors.py::test_from_dicts_list_struct_without_inner_dtype
    df = DataFrame(
        (;
            users = [[(category = "A",), (category = "B",)], [(category = missing,), (category = missing,)]],
            days_of_week = [1, 2],
        )
    )
    @test isequal(
        [[u.category for u in l] for l in df[:users]], [["A", "B"], [missing, missing]]
    )
    @test collect(df[:days_of_week]) == [1, 2]

    # py-polars: constructors/test_constructors.py::test_from_dicts_list_struct_without_inner_dtype_5611
    df = DataFrame([(a = @NamedTuple{b::Int}[],), (a = [(b = 1,)],)])
    @test [[x.b for x in l] for l in df[:a]] == [Int[], [1]]

    # py-polars: constructors/test_constructors.py::test_nested_read_dicts_4143, ::test_nested_read_dicts_4143_2
    for (second_text, second_lists) in ((missing, ([1], [2])), ("text", (Int[], Int[])))
        df = DataFrame(
            [
                (id = 1, hint = [(some_text_here = "text", list_ = [1, 2, 4]) for _ in 1:2]),
                (id = 2, hint = [(some_text_here = second_text, list_ = l) for l in second_lists]),
            ]
        )
        @test eltype(df[:id]) == Int64
        @test nonmissingtype(eltype(df[:hint])) <: AbstractVector
        @test collect(df[:id]) == [1, 2]
        @test isequal(
            [[h.some_text_here for h in hint] for hint in df[:hint]],
            [["text", "text"], [second_text, second_text]],
        )
        @test [[h.list_ for h in hint] for hint in df[:hint]] ==
            [[[1, 2, 4], [1, 2, 4]], collect(second_lists)]
    end

    # py-polars: constructors/test_constructors.py::test_from_records_nullable_structs
    records = [
        (id = 1, items = [(item_id = 100, description = missing)]),
        (id = 1, items = [(item_id = 100, description = "hi")]),
    ]
    df = DataFrame(records)
    @test collect(df[:id]) == [1, 1]
    @test isequal(
        [[(x.item_id, x.description) for x in l] for l in df[:items]],
        [[(100, missing)], [(100, "hi")]],
    )
    Item = @NamedTuple{item_id::UInt32, description::Union{Missing, String}}
    df = DataFrame((; id = UInt16[], items = Vector{Item}[]))
    @test size(df) == (0, 2)
    @test eltype(df[:id]) == UInt16
    @test occursin("list[struct[2]]", Polars.native_repr(df))

    # py-polars: constructors/test_constructors.py::test_from_categorical_in_struct_defined_by_schema
    base = DataFrame((; a = [(value = "foo", counts = UInt32(1)), (value = "bar", counts = UInt32(2))]))
    df = with_columns(
        base,
        Structs.with_fields(
            col("a"), alias(cast_categorical(Structs.field_by_name(col("a"), "value")), "value")
        ),
    )
    for out in (unnest(df, "a"), collect(unnest(lazy(df), "a")))
        @test names(out) == ["value", "counts"]
        @test collect(out[:value]) == ["foo", "bar"]
        @test collect(out[:counts]) == [1, 2]
        @test eltype(out[:counts]) == UInt32
        @test occursin("cat", Polars.native_repr(out))
    end

    # py-polars: constructors/test_constructors.py::test_nested_schema_construction
    Sub = @NamedTuple{internal_id::UInt64, value::UInt32}
    Node = @NamedTuple{name::String, sub_nodes::Vector{Sub}}
    Group = @NamedTuple{parent_node_group_id::Union{Missing, UInt8}, nodes::Vector{Node}}
    df = DataFrame(
        (;
            node_groups = [
                Group[(missing, Node[]), (missing, Node[("", Sub[])])],
            ],
        )
    )
    groups = only(df[:node_groups])
    @test all(g -> ismissing(g.parent_node_group_id), groups)
    @test [[(n.name, length(n.sub_nodes)) for n in g.nodes] for g in groups] == [[], [("", 0)]]

    # py-polars: constructors/test_constructors.py::test_nested_schema_construction2
    Timed = @NamedTuple{name::String, time::UInt32}
    df = DataFrame(
        (; node_groups = [[(nodes = Timed[("a", 0)],)], [(nodes = Timed[],)]])
    )
    @test [[[(n.name, n.time) for n in g.nodes] for g in l] for l in df[:node_groups]] ==
        [[[("a", 0)]], [[]]]

    # py-polars: constructors/test_constructors.py::test_nested_categorical
    out = select(DataFrame((; a = [["a"]])), Lists.apply(col("a"), cast_categorical(element())))
    @test collect(out[:a]) == [["a"]]
    @test occursin("list[cat]", Polars.native_repr(out))

    # py-polars: constructors/test_constructors.py::test_list_null_constructor
    s = Series("a", [[missing], [missing]])
    @test eltype(s) == Vector{Missing}
    @test isequal(collect(s), [[missing], [missing]])
    for values in (
            [Vector{Int8}[], [Int8[], Int8[]], [Int8[33, 112]]],
            [[Int8[], Int8[]], Vector{Int8}[], [Int8[33, 112]]],
        )
        s = Series("colx", values)
        @test occursin("list[list[i8]]", Polars.native_repr(DataFrame([s])))
        @test collect(s) == values
    end

    # py-polars: constructors/test_constructors.py::test_list_null_constructor_schema, constructors/test_series.py::test_list_null_constructor_schema
    # py-polars: constructors/test_dataframe.py::test_list_null_constructor_schema
    @test eltype(Series("", [Missing[]])) == Vector{Missing}
    @test eltype(DataFrame((; a = [Missing[]]))[:a]) == Vector{Missing}
    @test eltype(DataFrame((; a = Vector{Missing}[]))[:a]) == Vector{Missing}

    # py-polars: constructors/test_constructors.py::test_from_dicts_list_large_int_17006
    data = DataFrame((; x = [[typemax(UInt64)]]))
    @test eltype(data[:x]) == Vector{Union{Missing, UInt64}}
    @test collect(data[:x]) == [[typemax(UInt64)]]
    arr = select(data, Lists.to_array(col("x"), 1))
    @test occursin("array[u64, 1]", Polars.native_repr(arr))
    @test collect(explode(arr, "x")[:x]) == [typemax(UInt64)]
    # py-polars: constructors/test_series.py::test_array_large_u64
    s = select(DataFrame([Series("", [[typemax(UInt64)]])]), Lists.to_array(col("*"), 1))
    @test occursin("array[u64, 1]", Polars.native_repr(s))
    @test collect(explode(s, names(s)[1])[1]) == [typemax(UInt64)]
end

@testset "constructors: from frames and series" begin
    # py-polars: constructors/test_constructors.py::test_init_from_frame
    df1 = DataFrame((; id = [0, 1], misc = ["a", "b"], val = [-10, 10]))
    @test DataFrame(df1) == df1
    df2 = rename(DataFrame(df1), "id" => "a", "misc" => "b", "val" => "c")
    @test DataFrame(df2) == df2
    df3 = with_columns(df2, cast(col("c"), Int8))
    @test names(df1) == ["id", "misc", "val"]
    @test names(df3) == ["a", "b", "c"]
    @test eltype.(Tuple(df3[n] for n in names(df3))) == (Int64, String, Int8)
    @test all(i -> collect(df1[i]) == collect(df2[i]) == collect(df3[i]), 1:3)
    @test Polars.name(df1[:val]) == "val"

    # py-polars: constructors/test_constructors.py::test_init_series
    expected = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    a, b = Series("a", [1, 2, 3]), Series("b", [4, 5, 6])
    @test DataFrame([a, b]) == expected
    out = select(DataFrame([a, b]), alias(cast(col("a"), Float64), "x"), alias(cast(col("b"), Float64), "y"))
    @test out == DataFrame((; x = [1.0, 2.0, 3.0], y = [4.0, 5.0, 6.0]))
    @test eltype(out[:x]) == Float64
    out = select(DataFrame([a]), cast(col("a"), UInt32))
    @test eltype(out[:a]) == UInt32 && collect(out[:a]) == [1, 2, 3]
    @test eltype(Series("", [[[2, 2]]])) == Vector{Union{Missing, Vector{Union{Missing, Int64}}}}
    @test occursin(
        "list[list[i64]]", Polars.native_repr(DataFrame([Series("x", Vector{Vector{Int64}}[])]))
    )
    s = Series("x", Vector{Vector{UInt16}}[])
    @test Polars.name(s) == "x" && isempty(collect(s))
    @test occursin("list[list[u16]]", Polars.native_repr(DataFrame([s])))

    # py-polars: constructors/test_constructors.py::test_dataframe_height
    df = DataFrame((; a = [0, 1, 2]))
    @test size(DataFrame(df)) == (3, 1)

    # py-polars: constructors/test_constructors.py::test_init_arrow_dupes
    @test_throws PolarsError DataFrame([Series("col", Int32[1, 2, 3]), Series("col", Int32[4, 5, 6])])
end

@testset "constructors: sequences and matrices" begin
    rows(df) = [ntuple(j -> df[j][i], size(df, 2)) for i in 1:size(df, 1)]

    # py-polars: constructors/test_constructors.py::test_init_1d_sequence
    @test size(DataFrame([])) == (0, 0)
    df = DataFrame((; s = ["a", "b", "c"]))
    @test collect(df[:s]) == ["a", "b", "c"]
    df = select(DataFrame((; xx = [missing, true, false])), cast(col("xx"), Int8))
    @test eltype(df[:xx]) == Union{Missing, Int8}
    @test isequal(collect(df[:xx]), [missing, 1, 0])
    out = select(DataFrame((; ts = [DateTime(2020, 1, 1)])), cast_datetime(col("ts"); time_unit = :ms))
    @test occursin("datetime[ms]", Polars.native_repr(out))
    for zone in (tz"UTC", TimeZone("Asia/Kathmandu"))
        ts = ZonedDateTime(2020, 1, 1, zone)
        df = DataFrame((; ts = [ts]))
        @test df[:ts][1] == ts
        @test timezone(df[:ts][1]) == zone
    end
    # a column of a fixed offset is in UTC, as in py-polars
    ts = ZonedDateTime(2020, 1, 1, tz"+01:00")
    out = DataFrame((; ts = [ts]))
    @test out[:ts][1] == ts
    @test timezone(out[:ts][1]) == tz"UTC"

    # py-polars: constructors/test_constructors.py::test_init_seq_of_seq
    df = DataFrame(Tables.table([1 2 3; 4 5 6]; header = [:a, :b, :c]))
    @test df == DataFrame((; a = [1, 4], b = [2, 5], c = [3, 6]))
    df = select(df, cast(col("a"), Int8), cast(col("b"), Int16), cast(col("c"), Int32))
    @test eltype.((df[:a], df[:b], df[:c])) == (Int8, Int16, Int32)
    @test rows(df) == [(1, 2, 3), (4, 5, 6)]
    # tuples of tuples are rows here, columns in Python
    df = DataFrame(((1, 2, 3), (4, 5, 6)))
    @test rows(df) == [(1, 2, 3), (4, 5, 6)]
    df = DataFrame(Tables.table(Float32[1 2; 3 4]; header = [:a, :b]))
    @test (eltype(df[:a]), eltype(df[:b])) == (Float32, Float32)
    @test rows(df) == [(1.0, 2.0), (3.0, 4.0)]

    # py-polars: constructors/test_constructors.py::test_init_only_columns
    df = DataFrame((; a = Missing[], b = Missing[], c = Missing[]))
    @test size(df) == (0, 3)
    @test names(df) == ["a", "b", "c"]
    @test all(n -> eltype(df[n]) == Missing, names(df))
    df = DataFrame((; a = Date[], b = UInt64[], c = Int8[], d = Vector{UInt16}[]))
    @test size(df) == (0, 4)
    @test (eltype(df[:a]), eltype(df[:b]), eltype(df[:c])) == (Date, UInt64, Int8)
    @test occursin("list[u16]", Polars.native_repr(df))
    cleared = head(df, 0)
    @test size(cleared) == size(df)
    @test Polars.native_repr(cleared) == Polars.native_repr(df)

    # py-polars: constructors/test_dataframe.py::test_custom_schema, ::test_df_init_schema_object
    # there is no `schema` argument; typed columns are the way to give one
    df = DataFrame((; bool = Bool[], misc = UInt8[]))
    @test names(df) == ["bool", "misc"]
    @test (eltype(df[:bool]), eltype(df[:misc])) == (Bool, UInt8)

    # py-polars: constructors/test_constructors.py::test_df_schema_sequences
    df = DataFrame((; address = String[], key = Int64[], value = Float32[]))
    @test eltype.((df[:address], df[:key], df[:value])) == (String, Int64, Float32)

    # py-polars: constructors/test_constructors.py::test_init_errors
    @test_throws ArgumentError DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0, 4.0]))
    @test_throws ArgumentError DataFrame(0)
    # py-polars: constructors/test_series.py::test_invalid
    @test_throws MethodError Series(1)
end

@testset "constructors: NaN and null" begin
    # py-polars: constructors/test_constructors.py::test_init_ndarray_nan
    df = DataFrame((; x = [1.0, 2.5, NaN], y = [4.0, NaN, 6.5]))
    @test isequal(collect(df[:x]), [1.0, 2.5, NaN]) && isequal(collect(df[:y]), [4.0, NaN, 6.5])
    out = select(df, fill_nan(col("x"), missing), fill_nan(col("y"), missing))
    @test isequal(collect(out[:x]), [1.0, 2.5, missing]) && isequal(collect(out[:y]), [4.0, missing, 6.5])
    @test isequal(collect(Series("n", [1.0, 2.5, NaN])), [1.0, 2.5, NaN])

    # py-polars: constructors/test_constructors.py::test_null_array_print_format
    df = DataFrame((; a = [missing, missing]))
    @test size(df) == (2, 1)
    @test eltype(df[:a]) == Missing
    @test isequal(collect(df[:a]), [missing, missing])
    @test Polars.native_repr(df) == "shape: (2, 1)\n" *
        "┌──────┐\n" *
        "│ a    │\n" *
        "│ ---  │\n" *
        "│ null │\n" *
        "╞══════╡\n" *
        "│ null │\n" *
        "│ null │\n" *
        "└──────┘"
end

@testset "constructors: matrices and tables in place of numpy and pyarrow" begin
    rows(df) = [ntuple(j -> df[j][i], size(df, 2)) for i in 1:size(df, 1)]

    # py-polars: constructors/test_constructors.py::test_init_ndarray
    @test size(DataFrame(Tables.table(zeros(0, 0)))) == (0, 0)
    df = DataFrame(Tables.table([1 2; 3 4]))
    @test names(df) == ["Column1", "Column2"]
    @test rows(df) == [(1, 2), (3, 4)]
    @test size(DataFrame(Tables.table(ones(Int64, 3, 1)))) == (3, 1)
    df = DataFrame(Tables.table([1 2 3; 4 5 6]; header = [:a, :b, :c]))
    @test df == DataFrame((; a = [1, 4], b = [2, 5], c = [3, 6]))
    for shape in ((4, 4), (4, 8), (8, 4))
        header = [Symbol("c", i) for i in 0:(shape[2] - 1)]
        df = DataFrame(Tables.table(ones(shape); header))
        @test size(df) == shape
        @test DataFrame(Tables.table(Tables.matrix(df); header)) == df
    end
    # a column of fixed-width vectors is a cast from a list
    df = select(DataFrame((; a = [collect(0:4), collect(5:9)])), Lists.to_array(col("a"), 5))
    @test size(df) == (2, 1)
    @test occursin("array[i64, 5]", Polars.native_repr(df))
    @test collect(explode(df, "a")[:a]) == 0:9

    # py-polars: constructors/test_constructors.py::test_init_ndarray_square
    arr = permutedims(reshape(0:3, 2, 2))
    @test rows(DataFrame(Tables.table(arr))) == [(0, 1), (2, 3)]
    df = DataFrame(Tables.table([1 2; 3 4]; header = [:x, :y]))
    @test df == DataFrame((; x = [1, 3], y = [2, 4]))

    # py-polars: constructors/test_constructors.py::test_init_arrow
    source = (a = [1, 2], None = [3, 4])
    df = DataFrame(source)
    @test df == DataFrame((; a = [1, 2], None = [3, 4]))
    @test names(rename(df, "a" => "c", "None" => "d")) == ["c", "d"]
    out = select(df, alias(cast(col("a"), Int32), "c"), alias(cast(col("None"), Float32), "d"))
    @test eltype.((out[:c], out[:d])) == (Int32, Float32)
    @test rows(out) == [(1, 3.0), (2, 4.0)]
end

@testset "constructors: arrays" begin
    # py-polars: constructors/test_constructors.py::test_array_construction
    for (inner, width, payload) in (
            (Int64, 3, [[1, 2, 3], missing, [4, 2, 3]]),
            (UInt8, 2, [[1, 2], missing, [3, 4]]),
        )
        # a `Vector{UInt8}` is Binary, so a list of UInt8 is a cast of the elements
        df = DataFrame((; a = payload))
        out = select(df, Lists.to_array(Lists.apply(col("a"), cast(element(), inner)), width))
        @test occursin("array[$(inner == UInt8 ? "u8" : "i64"), $width]", Polars.native_repr(out))
        @test isequal(collect(explode(out, "a")[:a]), reduce(vcat, [ismissing(x) ? [missing] : x for x in payload]))
    end
    df = DataFrame((; a = Vector{Float32}[], b = Vector{DateTime}[]))
    out = select(
        df, Lists.to_array(col("a"), 3),
        Lists.to_array(Lists.apply(col("b"), cast_datetime(element(); time_unit = :ms)), 5),
    )
    @test size(out) == (0, 2)
    @test occursin("array[f32, 3]", Polars.native_repr(out))
    @test occursin("array[datetime[ms], 5]", Polars.native_repr(out))
    df = DataFrame((; row_id = ["a", "b"], data = [[1, 2, 3], [2, 3, 4]]))
    out = with_columns(df, Lists.to_array(col("data"), 3))
    @test occursin("array[i64, 3]", Polars.native_repr(out))
    @test collect(out[:row_id]) == ["a", "b"]
    @test collect(explode(out, "data")[:data]) == [1, 2, 3, 2, 3, 4]
end

@testset "constructors: time zones" begin
    # py-polars: constructors/test_constructors.py::test_init_list_of_dicts_with_timezone
    for zone in (tz"UTC", TimeZone("Asia/Tokyo"))
        dt = ZonedDateTime(2023, 1, 1, zone)
        df = DataFrame([(dt = dt,), (dt = dt,)])
        @test collect(df[:dt]) == [dt, dt]
        @test all(x -> timezone(x) == zone, df[:dt])
        @test occursin("datetime[μs, $zone]", Polars.native_repr(df))
    end
    amsterdam = TimeZone("Europe/Amsterdam", TimeZones.Class(:ALL))
    dt = ZonedDateTime(2023, 1, 1, amsterdam)
    df = DataFrame([(dt = dt,), (dt = dt,)])
    @test occursin("datetime[μs, Europe/Amsterdam]", Polars.native_repr(df))
    @test collect(df[:dt]) == [dt, dt]
    @test all(x -> timezone(x) == amsterdam, df[:dt])

    # py-polars: constructors/test_constructors.py::test_init_list_of_nested_dicts_with_timezone
    for zone in (nothing, tz"UTC", TimeZone("Asia/Tokyo"), amsterdam)
        dt = zone === nothing ? DateTime(2021, 1, 1) : ZonedDateTime(2021, 1, 1, zone)
        df = unnest(DataFrame([(timestamp = (content = dt,),)]), "timestamp")
        @test names(df) == ["content"]
        @test df[:content][1] == dt
    end

    # py-polars: constructors/test_series.py::test_series_init_ambiguous_datetime
    out = select(
        DataFrame((; a = [DateTime(2001, 10, 28, 2)])),
        cast_datetime(col("a"); time_zone = "Europe/Belgrade"),
    )
    @test Dates.DateTime(out[:a][1]) == DateTime(2001, 10, 28, 3)
    @test occursin("2001-10-28 03:00:00 CET", Polars.native_repr(out))

    # py-polars: constructors/test_series.py::test_series_init_nonexistent_datetime
    out = select(
        DataFrame((; a = [DateTime(2024, 3, 31, 2, 30)])),
        cast_datetime(col("a"); time_zone = "Europe/Amsterdam"),
    )
    @test occursin("2024-03-31 04:30:00 CEST", Polars.native_repr(out))
end

@testset "constructors: Series specifics" begin
    # py-polars: constructors/test_series.py::test_sequence_of_series_with_dtype
    inner = Series("", [1, 2, 3])
    s = Series("", [collect(inner)])
    @test eltype(s) == Vector{Union{Missing, Int64}}
    @test collect(s) == [[1, 2, 3]]

    # py-polars: constructors/test_series.py::test_large_timedelta
    lo = Millisecond(Day(-999999999))
    hi = Millisecond(Day(999999999)) + Millisecond(86_399_999)
    s = Series("", [lo, hi])
    @test eltype(s) == Millisecond
    @test collect(s) == [lo, hi]
end

struct _SeriesCtorFoo
    value::Int
end

@testset "constructors: other Julia types" begin
    # py-polars: constructors/test_constructors.py::test_u64_lit_5031
    df = with_columns(DataFrame((; foo = [1, 2, 3])), cast(col("foo"), UInt64))
    @test size(filter(df, col("foo") < typemax(UInt64) - 19)) == (3, 1)
    @test collect(df[:foo]) == [1, 2, 3]

    # py-polars: constructors/test_constructors.py::test_init_from_subclassed_types
    words = split("windmolen windmolen")
    s = Series("", words)
    @test eltype(s) == String
    @test collect(s) == ["windmolen", "windmolen"]

    # py-polars: constructors/test_dataframe.py::test_df_object
    # there is no Object dtype: a Julia struct becomes a struct column
    df = DataFrame((; a = [_SeriesCtorFoo(1), _SeriesCtorFoo(2)]))
    @test [x.value for x in df[:a]] == [1, 2]

    # py-polars: constructors/test_series.py::test_preserve_decimal_precision
    out = select(DataFrame((; a = String[])), cast_decimal(col("a"), 38, 1))
    @test occursin("decimal[38,1]", Polars.native_repr(out))
end
