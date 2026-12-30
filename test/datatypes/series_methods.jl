using TimeZones

# `Series` has few methods of its own: most of py-polars' `Series` methods are expressions here.
_sm_apply(values, f) = select(DataFrame((; a = values)), f(col("a")))[1]
_sm_values(values, f) = collect(_sm_apply(values, f))

@testset "series append and extend" begin
    frame(name, values) = DataFrame([Series(name, values)])

    # py-polars: series/test_append.py::test_append, series/test_extend.py::test_extend
    @test_throws PolarsError vstack(frame("a", [1, 2]), frame("b", [8]))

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
    # py-polars: series/test_extend.py::test_extend_sliced_12968
    out = vstack(head(frame("s", ["a", "b"]), 1), frame("s", ["c"]))
    @test collect(out[:s]) == ["a", "c"]
end

@testset "series item and end indexing" begin
    # py-polars: series/test_item.py::test_series_item_with_index
    s = Series("a", [1, 2])
    @test (s[1], s[2], s[end], s[end - 1]) == (1, 2, 2, 1)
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
    number(d, key) = d[key]

    # py-polars: series/test_describe.py::test_series_describe_null
    d = stats([missing, missing])
    @test (number(d, "count"), number(d, "null_count")) == (0, 2)
    @test all(k -> ismissing(d[k]), ("mean", "std", "min", "25%", "50%", "75%", "max"))
end

@testset "series equality" begin
    # py-polars: series/test_equals.py::test_equals, ::test_series_equals_strict_deprecated
    s1 = Series("a", [1.0, 2.0, missing])
    s2 = Series("a", [1, 2, missing])
    @test isequal(s1, s2)
    @test ismissing(s1 == s2)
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
    @test DataFrame([Series("foo", [1])]) != DataFrame([Series("bar", [1])])

    # py-polars: series/test_equals.py::test_eq_list
    @test _sm_values([1, 1], a -> a == lit([1, 2])) == [true, false]
    @test _sm_values([1, 1], a -> a == 1) == [true, true]

    # py-polars: series/test_equals.py::test_equals_nested_null_categorical_14875
    df = select(
        DataFrame((; a = [[(cat = missing,)]])),
        Lists.apply(
            col("a"),
            Structs.with_fields(element(), alias(cast_categorical(Structs.field_by_name(element(), "cat")), "cat")),
        ),
    )
    @test isequal(collect(df[:a]), [[(cat = missing,)]])
end

@testset "series indexed by a Series of positions" begin
    # py-polars: series/test_series.py::test_get
    a = Series("a", [1, 2, 3])
    for T in (Int8, Int16, Int32, Int64)
        @test a[Series("", T[3, 1, 2, 1])] == [3, 1, 2, 1]
    end
    # Unsigned ones, which Python takes, are positions that count from 0, see dataframe/indexing.jl.
    for T in (UInt8, UInt16, UInt32, UInt64)
        @test_throws "count from 0" a[Series("", T[3, 1, 2, 1])]
    end
end

@testset "series round trip" begin
    # py-polars: series/test_series.py::test_series_to_list
    @test collect(Series("a", 0:19))::Vector{Int64} == 0:19

    # py-polars: series/test_series.py::test_from_sequences
    for values in (
            [[1], [missing, 3]], [["foo"], [missing, "bar"]], [[true], [missing, false]], [[1.0], [missing, 3.0]],
        )
        @test isequal(collect(Series("a", values)), values)
    end

end

@testset "series construction" begin
    # py-polars: series/test_series.py::test_init_inputs
    dates = [Date(2023, 1, 1), Date(2023, 1, 2)]
    s = _sm_apply(dates, a -> cast_datetime(a))
    @test collect(s) == DateTime.(dates)
    @test occursin("datetime[μs]", Polars.native_repr(DataFrame([s])))
    zone = "America/Argentina/Rio_Gallegos"
    s = _sm_apply(dates, a -> Dt.replace_time_zone(cast_datetime(a; time_unit = :ms), zone))
    @test collect(s) == [ZonedDateTime(DateTime(d), TimeZone(zone)) for d in dates]
    @test occursin("datetime[ms,", Polars.native_repr(DataFrame([s])))

    # py-polars: series/test_series.py::test_to_frame
    for (name, expected) in (("", ""), ("s", "s"))
        s = Series(name, [1, 2])
        df = DataFrame([s])
        @test names(df) == [name == "" ? "column_0" : expected]
        @test collect(df[1]) == [1, 2]
    end
    @test names(rename(DataFrame([Series("s", [1, 2])]), "s" => "")) == [""]

    # py-polars: series/test_series.py::test_construction_large_nested_u64_17231
    s = Series("", [(f0 = [UInt64(9223372036854775808)],)])
    @test [x.f0 for x in s] == [[9223372036854775808]]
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
    s = _sm_apply(DateTime[], a -> cast_datetime(a; time_unit = :ms, time_zone = "UTC"))
    @test eltype(s) == ZonedDateTime
end

@testset "series cumulative, rounding and math" begin
    apply, values = _sm_apply, _sm_values

    # py-polars: series/test_series.py::test_cum_min_max_bool
    bools = [missing, true, true, missing, false, missing, true, false, false, missing]
    for f in (cum_min, cum_max), reverse in (false, true)
        @test isequal(
            values(bools, a -> cast(f(a; reverse), Int32)), values(bools, a -> f(cast(a, Int32); reverse))
        )
    end

    # py-polars: series/test_series.py::test_truncate, ::test_truncate_negative, ::test_truncate_int
    # py-polars: series/test_series.py::test_truncate_special_values
    trunc_to(d) = a -> round(a, d; mode = :to_zero)
    @test values([-1.78, -2.56, -3.99], trunc_to(1)) == [-1.7, -2.5, -3.9]

    # py-polars: series/test_series.py::test_diff, ::test_diff_negative
    d = [1, 2, 3, 2, 2, 3, 0]
    @test isequal(values(d, a -> diff(a, -1)), [-1, -1, 1, 0, -1, 3, missing])
    @test values(d, a -> diff(a, -1; null_behavior = :drop)) == [-1, -1, 1, 0, -1, 3]
    # py-polars: series/test_series.py::test_skew, ::test_kurtosis
    @test only(values(d, Polars.kurtosis)) ≈ -0.6406250000000004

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

    # py-polars: series/test_series.py::test_product_ints
    @test only(values([1, 2, missing], a -> prod(cast(a, Int8)))) == 2
    # py-polars: series/test_series.py::test_product_floats
    @test only(values(Float16[], prod)) == 1
    @test only(values(Union{Missing, Float16}[missing, missing], prod)) == 1
    @test isnan(only(values(Union{Missing, Float16}[3, missing, NaN], prod)))

    # py-polars: series/test_series.py::test_is_nan_is_not_nan
    u = Union{Missing, Float32}[1, NaN, missing]
    @test isequal(values(u, is_nan), [false, true, missing])
    @test isequal(values(u, a -> !is_nan(a)), [true, false, missing])
    out = apply(u, a -> fill_nan(a, 2.0f0))
    @test nonmissingtype(eltype(out)) == Float32
    @test isequal(collect(out), [1, 2, missing])
    @test isequal(values(u, drop_nans), [1, missing])
end

@testset "series operators" begin
    apply, values = _sm_apply, _sm_values

    a, b = col("a"), col("b")
    # py-polars: series/test_series.py::test_bitwise
    df = DataFrame((; a = [1, 2, 3], b = [3, 4, 5]))
    out = select(df, alias(a & b, "and"), alias(a | b, "or"), alias(a ⊻ b, "xor"))
    @test collect(out["and"]) == [1, 0, 1]
    @test collect(out["or"]) == [3, 6, 7]
    @test collect(out["xor"]) == [2, 6, 6]

    # py-polars: series/test_series.py::test_add_string
    words = ["hello", "weird"]
    out = select(DataFrame((; a = words)), "pfx:" + col("a"))
    @test names(out) == ["literal"]
    @test collect(out[1]) == ["pfx:hello", "pfx:weird"]

    # py-polars: series/test_series.py::test_true_divide
    out = select(DataFrame((; a = [1, 2])), 2 / col("a"))
    @test names(out) == ["literal"] && collect(out[1]) == [2.0, 1.0]
    big_ints = apply([3000000000, 2, 3], x -> x / 1)
    @test eltype(big_ints) == Float64 && collect(big_ints) == [3000000000, 2, 3]

    # py-polars: series/test_series.py::test_comparisons_int_series_to_float
    for (f, expected) in (
            (x -> x - 1.0, [0, 1, 2, 3]), (x -> x + 1.0, [2, 3, 4, 5]), (x -> x * 2.0, [2, 4, 6, 8]),
            (x -> x / 2.0, [0.5, 1.0, 1.5, 2.0]), (x -> x % 2.0, [1, 0, 1, 0]), (x -> 4.0 % x, [0, 0, 1, 0]),
            (x -> fld(x, 2.0), [0, 1, 1, 2]), (x -> x < 3.0, [1, 1, 0, 0]), (x -> x <= 3.0, [1, 1, 1, 0]),
            (x -> x > 3.0, [0, 0, 0, 1]), (x -> x >= 3.0, [0, 0, 1, 1]), (x -> x == 3.0, [0, 0, 1, 0]),
            (x -> x - true, [0, 1, 2, 3]),
        )
        @test values([1, 2, 3, 4], f) == expected
    end
    # py-polars: series/test_series.py::test_comparisons_datetime_series_to_date_scalar
    days = [Date(2023, 1, 1), Date(2023, 1, 2), Date(2023, 1, 3)]
    noon = DateTime(2023, 1, 1, 12)
    @test values(days, x -> x < noon) == [true, false, false]
    @test values(days, x -> x > noon) == [false, true, true]
    # py-polars: series/test_series.py::test_temporal_comparison
    for (input, other, expected) in (
            ([Date(1999, 12, 31), Date(2021, 1, 31)], Date(2021, 1, 31), [false, true]),
            ([DateTime(2021, 1, 1, 12), DateTime(2021, 1, 2, 12)], DateTime(2021, 1, 1, 12), [true, false]),
            ([Millisecond(Day(1)), Millisecond(Day(2))], Day(1), [true, false]),
        )
        @test values(input, x -> x == other) == expected
    end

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
    df = DataFrame((; a = Date[], b = Int32[]))
    @test_throws PolarsError select(df, col("a") + col("b"))
end

@testset "series casts and temporal conversions" begin
    apply, values = _sm_apply, _sm_values

    # py-polars: series/test_series.py::test_cast
    for T in (Float32, Float64, Int32, UInt32, DateTime, Date)
        @test eltype(apply(collect(0:19), a -> cast(a, T))) == T
    end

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

    # py-polars: series/test_series.py::test_is_between
    n = [1, 2, missing, 4, 5]
    @test isequal(
        values(n, a -> is_between(a, lit(2) / 2, lit(4) * 2; closed = :both)), [true, true, missing, true, true]
    )
    # py-polars: series/test_series.py::test_is_between_datetime
    stamps = [DateTime(2020, 1, 1, 10), DateTime(2020, 1, 1, 20)]
    @test values(stamps, a -> is_between(a, DateTime(2020, 1, 1, 12), DateTime(2020, 1, 1, 23))) == [false, true]
end

@testset "series selection" begin
    apply, values = _sm_apply, _sm_values

    # py-polars: series/test_series.py::test_series_head_tail_limit
    s = collect(0:9)
    @test values(s, a -> Polars.limit(a, 5)) == 0:4
    for f in (head, Polars.limit, tail)
        # a negative count ("all but n") is not accepted
        @test_throws InexactError apply(s, a -> f(a, -2))
    end

    # py-polars: series/test_series.py::test_filter
    for mask in (lit(Series("", [true, false, true])), lit([true, false, true]))
        @test values([1, 2, 3], a -> filter(a, mask)) == [1, 3]
    end
    @test_throws PolarsError apply([1, 2, 3], a -> filter(a, lit([1, 0, 1])))

    # py-polars: series/test_series.py::test_arg_min_arg_max
    positions(v, f = identity) =
        (only(values(v, a -> Polars.arg_min(f(a)))), only(values(v, a -> Polars.arg_max(f(a)))))
    for (input, expected) in (([missing, 5, 1], (2, 1)), ([NaN, 3.0, 5.0], (1, 2)), ([missing, true, false, true], (2, 1)))
        @test positions(input) == expected
    end
    @test positions([missing, "c", "b", missing, "a"], cast_categorical) == (4, 1)
    # py-polars: series/test_series.py::test_arg_min_arg_max_all_nulls_or_empty
    for input in (Union{Missing, String}[missing, missing], String[])
        @test all(ismissing, positions(input))
        @test all(ismissing, positions(input, cast_categorical))
    end
end

@testset "series fill_null and map_elements" begin
    apply, values = _sm_apply, _sm_values

    # py-polars: series/test_series.py::test_fill_null
    for (input, expected) in (
            (["a", missing, "c"], ["a", "", "c"]), ([b"a", missing, b"c"], [b"a", b"", b"c"]),
        )
        @test values(input, a -> fill_null(a; strategy = :zero)) == expected
    end

    # py-polars: series/test_series.py::test_map_elements
    for T in (DateTime, Date)
        @test eltype(apply([2, 2, 3], a -> map_elements(identity, cast(a, T)))) == T
    end
    # py-polars: series/test_series.py::test_apply_list_out
    @test values([3, 2, 2], a -> map_elements(v -> Base.fill(v, v), a)) == [[3, 3, 3], [2, 2], [2, 2]]

    # py-polars: series/test_series.py::test_replace_with_expr_raises_22591
    # no Object dtype: a vector of expressions cannot become a column
    for (old, new) in (([lit(1)], [2]), ([1], [lit(2)]), ([lit(1)], [lit(2)]))
        @test_throws ArgumentError apply([1], a -> replace(a, old, new))
    end

    # py-polars: series/test_series.py::test_to_struct_empty
    out = unnest(select(DataFrame((; y = [Int[], Int[], Int[]])), Lists.to_struct(col("y"), String[])), "y")
    @test size(out, 2) == 0
    @test_broken size(out) == (0, 0)
end

@testset "statistics of decimals" begin
    s = Series("a", [dec"1.10", dec"1.25", dec"1.26"])
    # As in Python, floats, except for those that are one of the values, or their sum.
    @test mean(s) ≈ 1.2033333333333334 && median(s) == 1.25 && std(s) ≈ 0.08962886439832497 && var(s) ≈ 0.008033333333333325
    @test quantile(s, 0.3) ≈ 1.19 # between two of the values, as for any vector, where Python takes the nearest one
    @test sum(s) == dec"3.61" && minimum(s) == dec"1.10"
    # A null makes it `missing`, as for any other vector of Julia.
    @test ismissing(mean(Series("a", [dec"1.10", missing])))
end

@testset "value_counts and n_unique of a Series" begin
    s = Series("v", ["b", "a", "b", missing, "b"])
    counts = value_counts(s; sort = true)
    @test names(counts) == ["v", "count"] && collect(counts["count"]) == [3, 1, 1] && counts["v"][1] == "b"
    @test names(value_counts(s; name = "n")) == ["v", "n"]
    @test sum(value_counts(s; normalize = true)["count"]) ≈ 1
    @test n_unique(s) == 3 && n_unique(Series("v", Int[])) == 0
end

@testset "all values of a Categorical or an Enum at once" begin
    values = ["b", missing, "a", "b"]
    df = select(DataFrame((; s = values)), alias(cast_categorical(col("s")), "c"), alias(cast_enum(col("s"), ["a", "b"]), "e"))
    for name in ("c", "e")
        @test isequal(collect(df[name]), values) && isequal([x for x in df[name]], values)
        @test collect(drop_nulls(df)[name]) isa Vector{String}
        @test collect(head(df, 0)[name]) == String[]
    end
end
