using TimeZones

@testset "lit(::Vector)" begin
    # scalar lit still works (regression check)
    df = DataFrame((; x = [1, 2, 3, 4]))
    @test collect(select(df, alias(col("x") .> lit(2), "gt2"))[:gt2]) == [false, false, true, true]

    # is_in against a flat list literal: the recommended, non-deprecated form wraps the literal
    # in implode() to disambiguate row-wise membership from elementwise broadcast (polars itself
    # emits a deprecation warning for the bare `is_in(col, lit(vector))` form as of this version)
    r1 = filter(df, is_in(col("x"), implode(lit([2, 4]))))
    @test r1[:x] == [2, 4]

    # replace has no such ambiguity -- plain lit(::Vector) is used directly
    df2 = DataFrame((; x = ["a", "b", "c", "d"]))
    r2 = select(df2, alias(Base.replace(col("x"), lit(["a", "c"]), lit(["A", "C"])), "r"))
    @test r2[:r] == ["A", "b", "C", "d"]

    # broader element-type coverage
    df3 = DataFrame((; x = [1.5, 2.5, 3.5]))
    r3 = filter(df3, is_in(col("x"), implode(lit([1.5, 3.5]))))
    @test r3[:x] == [1.5, 3.5]

    df4 = DataFrame((; x = ["a", "b", "c"]))
    r4 = filter(df4, is_in(col("x"), implode(lit(["b", "c"]))))
    @test r4[:x] == ["b", "c"]

    # Union{Missing,T} vectors round-trip through the literal correctly
    r5 = select(DataFrame((; a = [1])), alias(implode(lit(Union{Int, Missing}[1, missing, 3])), "v"))
    @test isequal(collect(only(r5[:v])), [1, missing, 3])
end

# A plain `Vector` literal is a column of values (src/expr/expr.jl, comment above `is_in`), where
# py-polars' `pl.lit(list)` is one list value: that is `implode(lit(v))` here.
# py-polars: expr/test_literal.py::test_literal_scalar_list_18686
# py-polars: functions/test_lit.py::test_lit_list_input, ::test_lit_numpy_array_input
@testset "lit of a vector is a column, implode makes it one list value" begin
    df = DataFrame((; column1 = [1, 2], column2 = ["A", "B"]))
    out = with_columns(
        df, alias(implode(lit(String[])), "lit1"), alias(implode(lit(Missing[])), "lit2")
    )
    @test collect(out[:column1]) == [1, 2]
    @test collect(out[:column2]) == ["A", "B"]
    @test collect(out[:lit1]) == [String[], String[]]
    @test collect(out[:lit2]) == [Missing[], Missing[]]
    @test eltype(out[:lit1]) == Vector{Union{Missing, String}}
    @test eltype(out[:lit2]) == Vector{Missing}

    d = DataFrame((; a = [1, 2]))
    for input in ([[1, 2], [3, 4, 5]], [1, 2, 3])
        r = with_columns(d, implode(lit(input)))
        @test collect(r[:a]) == [1, 2]
        @test isequal(collect(r[:literal]), [input, input])
    end
    @test collect(with_columns(d, Base.first(lit([1, 2, 3])))[:literal]) == [1, 1]
    r = with_columns(d, lit([3, 4]))
    @test collect(r[:literal]) == [3, 4]
    @test eltype(r[:literal]) == Int64
end

# Julia integers keep their type (src/expr/expr.jl, comment above `convert(Expr, ::Int64)`), so
# there is no Int32 for the small ones.
# py-polars: functions/test_lit.py::test_lit_int_return_type, ::test_numpy_lit
# py-polars: expr/test_literal.py::test_literal_integer_20807
@testset "integer and float literals have the type of the Julia value" begin
    one_of(x) = select(DataFrame(NamedTuple()), alias(lit(x), "l"))[:l]
    for x in (
            Int64(typemin(Int32)), Int64(typemin(Int32)) - 1, Int64(typemax(Int32)), 2^31,
            typemax(Int64), UInt64(2)^63, Float32(1.2), 1.2, Int8(1), UInt8(1), Int16(1),
            UInt16(1), Int32(1), UInt32(1), Int64(1), UInt64(1),
        )
        s = one_of(x)
        @test eltype(s) == typeof(x)
        @test collect(s) == [x]
    end
    for i in 0:62
        @test collect(one_of(2^i)) == [2^i]
        @test collect(one_of(-2^i)) == [-2^i]
    end
    @test collect(one_of(UInt64(2)^63)) == [UInt64(2)^63]
    @test collect(one_of(typemin(Int64))) == [typemin(Int64)]
    # no Int128 literal
    @test_throws MethodError lit(Int128(2)^64)
end

# py-polars: functions/test_lit.py::test_lit_unsupported_type
@testset "lit of a LazyFrame raises" begin
    @test_throws MethodError lit(lazy(DataFrame((; a = [1, 2, 3]))))
end

# py-polars: functions/test_lit.py::test_datetime_ns, ::test_datetime_us, ::test_datetime_ms
# py-polars: functions/test_lit.py::test_np_datetime64_as_date_24521, ::test_list_datetime_11571
# py-polars: functions/test_lit.py::test_lit_string_float, ::test_lit_structs
@testset "temporal, string and struct literals" begin
    one_of(e) = select(DataFrame(NamedTuple()), alias(e, "l"))[:l]
    for value in (
            DateTime(1678, 1, 1), DateTime(1969, 12, 31, 23, 59, 59, 999), DateTime(1970),
            DateTime(2024, 2, 29, 13, 14, 15, 16), DateTime(2262, 1, 1),
        )
        @test collect(one_of(lit(value))) == [value]
        for time_unit in (:ns, :us, :ms)
            @test collect(one_of(cast_datetime(lit(value); time_unit))) == [value]
        end
    end
    @test collect(one_of(lit(Date(2020, 12, 27)))) == [Date(2020, 12, 27)]
    @test eltype(one_of(lit(Date(2020, 12, 27)))) == Date
    @test collect(one_of(lit(Nanosecond(1_000_000_000)))) == [Second(1)]
    @test collect(one_of(lit(Microsecond(1_000_000)))) == [Second(1)]

    s = one_of(cast(lit(3.2), String))
    @test eltype(s) == String
    @test collect(s) == ["3.2"]

    # a struct literal has to be given as a one-element vector
    @test collect(one_of(lit([(foo = 1,)]))) == [(foo = 1,)]
    @test collect(one_of(lit([NamedTuple()]))) == [NamedTuple()]
    @test_throws MethodError lit((foo = 1,))
end

# py-polars: expr/test_literal.py::test_literal_datetime_timezone
# py-polars: expr/test_literal.py::test_literal_datetime_timezone_utc_offset
@testset "time-zone-aware literals, built from a naive one" begin
    naive = DateTime(2020, 1, 1)
    # there is no `ZonedDateTime` literal
    @test_throws MethodError lit(ZonedDateTime(naive, tz"UTC"))
    for tz in ("Asia/Kabul", "Europe/Paris", "UTC")
        value = ZonedDateTime(naive, TimeZone(tz))
        df1 = DataFrame((; dt = [value]))
        df2 = select(DataFrame(NamedTuple()), alias(Dt.replace_time_zone(lit(naive), tz), "dt"))
        @test collect_schema(lazy(df1)).types == collect_schema(lazy(df2)).types
        @test collect(df1[:dt]) == [value]
        @test collect(df2[:dt]) == [value]
        @test timezone(df2[:dt][1]) == TimeZone(tz)
    end

    # A column of values with a fixed offset from UTC can't be made: the offset's name is sent as
    # the column's time zone, which polars can't parse. py-polars converts them to UTC.
    offset = ZonedDateTime(naive, FixedTimeZone("UTC+04:30"))
    @test_broken DataFrame((; dt = [offset]))[:dt][1] ==
        ZonedDateTime(DateTime(2019, 12, 31, 19, 30), tz"UTC")
end

# py-polars: functions/test_lit.py::test_lit_ambiguous_datetimes_11379
@testset "filtering by each value around an ambiguous local time" begin
    utc = [DateTime(2020, 10, 24, 23) + Hour(i) for i in 0:3]
    london(e) = Dt.convert_time_zone(Dt.replace_time_zone(e, "UTC"), "Europe/London")
    df = select(DataFrame((; ts = utc)), london(col("ts")))
    for (i, value) in enumerate(utc)
        @test collect(filter(df, col("ts") >= london(lit(value)))[:ts]) == collect(df[:ts])[i:end]
    end
end

# `lit(10)` is an Int64 (src/expr/expr.jl, comment above `convert(Expr, ::Int64)`), where
# py-polars' untyped literal takes the type of the other side, or is an Int32 by itself.
# py-polars: expr/test_literal.py::test_floordiv_mod
@testset "floor division and mod of literals" begin
    for (n, d, q, m) in (
            (10, 3, 3, 1), (10, 2, 5, 0), (1, 2, 0, 1), (0, 10, 0, 0), (1, 0, missing, missing),
        )
        for (N, D) in (
                (Int8, Int8), (UInt8, UInt8), (Int64, Int64), (Int8, Int64), (UInt8, Int64),
                (Int64, Int8), (Int64, UInt8),
            )
            r = select(
                DataFrame(NamedTuple()),
                alias(fld(lit(N(n)), lit(D(d))), "q"), alias(mod(lit(N(n)), lit(D(d))), "m"),
            )
            @test isequal(collect(r[:q]), [q])
            @test isequal(collect(r[:m]), [m])
            @test nonmissingtype(eltype(r[:q])) == promote_type(N, D)
            @test nonmissingtype(eltype(r[:m])) == promote_type(N, D)
        end
    end
end

# py-polars: operations/test_scalar.py::test_invalid_broadcast
@testset "a filtered column of one row is not broadcast" begin
    df = DataFrame((; a = [100, 103], group = [0, 1]))
    @test_throws PolarsError select(df, filter(col("group"), col("group") == 0), "a")
end

# No Enum dtype, and an Array dtype can't be read, so those two cases are left out.
# py-polars: operations/test_scalar.py::test_null_literals
@testset "dtype of null literals" begin
    df = DataFrame((; a = [1, 2]))
    null = lit(missing)
    int = cast(null, Int32)
    for (e, T) in (
            (null, Missing), (int, Union{Missing, Int32}), (cast(null, String), Union{Missing, String}),
            (cast(null, Vector{UInt8}), Union{Missing, Vector{UInt8}}),
            (implode(int), Union{Missing, Vector{Union{Missing, Int32}}}),
            (as_struct(alias(int, "a")), Union{Missing, @NamedTuple{a::Union{Missing, Int32}}}),
            (implode(implode(int)), Union{Missing, Vector{Union{Missing, Vector{Union{Missing, Int32}}}}}),
        )
        schema = collect_schema(with_columns(lazy(df), alias(e, "b")))
        @test schema.types == (Union{Missing, Int64}, T)
    end
end

# py-polars: operations/test_scalar.py::test_scalar_19957, ::test_scalar_len_20046
# py-polars: operations/test_scalar.py::test_scalar_identification_function_expr_in_binary
# py-polars: operations/test_scalar.py::test_split_scalar_21581
@testset "scalar columns" begin
    with_bar = with_columns(DataFrame((; foo = fill(1, 5))), alias(lit(1), "bar"))
    r = select(with_bar, gather_every(col("*"), 2))
    @test collect(r[:foo]) == [1, 1, 1]
    @test collect(r[:bar]) == [1, 1, 1]

    q = select(select(lazy(DataFrame((; a = [1, 2, 3]))), col("a"), lit(1)), len())
    @test collect(q)[1][1] == 3
    q = select(lazy(DataFrame((; a = [0, 1, 2]))), Base.first(col("a")), alias(col("a"), "b"))
    @test collect(select(q, len()))[1][1] == 3

    r = with_columns(DataFrame((; x = [1, 2, 3])), alias(null_count(col("x")) > 0, "o"))
    @test collect(r[:x]) == [1, 2, 3]
    @test collect(r[:o]) == [false, false, false]

    df = DataFrame((; a = [1.0, 2.0, 3.0]))
    df = with_columns(df, alias(shift(col("a"), -1), "next_a"), alias(lit(true), "lit"))
    r = with_columns(filter(df, col("next_a") != 99.0), alias(lit(false), "lit"))
    @test collect(r[:a]) == [1.0, 2.0]
    @test collect(r[:next_a]) == [2.0, 3.0]
    @test collect(r[:lit]) == [false, false]
end
