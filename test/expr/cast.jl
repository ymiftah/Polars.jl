# Ported from py-polars operations/test_cast.py. py-polars casts strictly by default, so upstream's
# default is `strict = true` here.

_cast_values(df, e) = collect(select(df, alias(e, "r"))[:r])
_cast_column(v, dtype; kwargs...) = _cast_values(DataFrame((; a = v)), cast(col("a"), dtype; kwargs...))
# a length-1 frame cast through `select`, and the same value as a literal
function _cast_both(df, literal, dtype; strict)
    a = select(df, alias(cast(col("a"), dtype; strict), "r"))
    b = select(df, alias(cast(literal, dtype; strict), "r"))
    return [(collect(x[:r]), eltype(x[:r])) for x in (a, b)]
end
_plain(v) = (DataFrame((; a = [v])), lit(v))

# py-polars: operations/test_cast.py::test_string_date, ::test_invalid_string_date
@testset "cast String to Date" begin
    @test _cast_column(["2021-01-01"], Date; strict = true) == [Date(2021, 1, 1)]
    @test_throws PolarsError _cast_column(["2021-01-aa"], Date; strict = true)
    @test isequal(_cast_column(["2021-01-aa"], Date), [missing])
end

# py-polars: operations/test_cast.py::test_string_datetime, ::test_invalid_string_datetime
@testset "cast String to DateTime" begin
    strings = ["2021-12-19T00:39:57", "2022-12-19T16:39:57"]
    for unit in (:ns, :us, :ms)
        @test _cast_column(strings, DateTime; time_unit = unit) ==
            [DateTime(2021, 12, 19, 0, 39, 57), DateTime(2022, 12, 19, 16, 39, 57)]
    end
    # py-polars raises; a cast to DateTime is never strict here (docstring of `cast`)
    spaced = ["2021-12-19 00:39:57", "2022-12-19 16:39:57"]
    @test isequal(_cast_column(spaced, DateTime; time_unit = :ns, strict = true), [missing, missing])
end

# py-polars: operations/test_cast.py::test_string_datetime_timezone
@testset "cast String to a time zone aware DateTime" begin
    df = DataFrame((; a = ["1996-12-19T16:39:57 +00:00", "2022-12-19T00:39:57 +00:00"]))
    for (unit, zone, wall) in (
            (:ns, "America/Caracas", [DateTime(1996, 12, 19, 12, 39, 57), DateTime(2022, 12, 18, 20, 39, 57)]),
            (:ms, "America/Santiago", [DateTime(1996, 12, 19, 13, 39, 57), DateTime(2022, 12, 18, 21, 39, 57)]),
            (:us, "UTC", [DateTime(1996, 12, 19, 16, 39, 57), DateTime(2022, 12, 19, 0, 39, 57)]),
        )
        aware = cast(col("a"), DateTime; time_unit = unit, time_zone = zone)
        @test _cast_values(df, Dt.replace_time_zone(aware, nothing)) == wall
    end
end

# py-polars: operations/test_cast.py::test_strict_cast_int, ::test_cast_int
@testset "cast between signed and unsigned integers, strict and not" begin
    df, literal = _plain(Int8(-1))
    @test_throws PolarsError select(df, cast(col("a"), UInt8; strict = true))
    @test_throws PolarsError select(df, cast(literal, UInt8; strict = true))
    for (got, T) in _cast_both(df, literal, UInt8; strict = false)
        @test isequal(got, [missing]) && T == Union{Missing, UInt8}
    end
end

# py-polars: operations/test_cast.py::test_strict_cast_temporal, ::test_cast_temporal
@testset "cast between temporal types and integers, strict and not" begin
    function succeeds(df, literal, To, expected, T = typeof(expected))
        for strict in (true, false), (got, eltype_) in _cast_both(df, literal, To; strict)
            @test got == [expected] && eltype_ == T
        end
        return
    end
    function fails(df, literal, To)
        @test_throws PolarsError select(df, cast(col("a"), To; strict = true))
        @test_throws PolarsError select(df, cast(literal, To; strict = true))
        for (got, _) in _cast_both(df, literal, To; strict = false)
            @test isequal(got, [missing])
        end
        return
    end
    # a DateTime column and literal of a given time unit, from the number of those units
    datetime(n, unit) = (
        select(DataFrame((; a = [n])), cast(col("a"), DateTime; time_unit = unit)),
        cast(lit(n), DateTime; time_unit = unit),
    )
    for (got, T) in _cast_both(_plain(Date(1970, 1, 1))..., DateTime; strict = true)
        @test got == [DateTime(1970, 1, 1)] && T == DateTime
    end
    for (unit, per_ms) in ((:ms, 1), (:us, 10^3), (:ns, 10^6))
        succeeds(datetime(0, unit)..., Date, Date(1970, 1, 1))
        succeeds(datetime(Dates.value(DateTime(2000, 1, 1, 1) - DateTime(1970)) * per_ms, unit)..., Dates.Time, Dates.Time(1))
    end
    for (P, To, expected) in (
            (Millisecond, Int32, Int32(1000)), (Microsecond, Int64, 10^6), (Nanosecond, Int64, 10^9),
        )
        succeeds(select(DataFrame((; a = [Second(1)])), cast(col("a"), P)), cast(lit(Second(1)), P), To, expected)
        succeeds(_plain(Dates.Time(1))..., P, P(Hour(1)), P)
    end
    succeeds(_plain(Int8(100))..., Date, Date(1970, 4, 11))
    fails(_plain(typemax(Int64))..., Date)
end

# py-polars: operations/test_cast.py::test_cast_categorical_name_retention
@testset "cast of a Categorical keeps the name" begin
    categorical = select(DataFrame((; a = ["1"])), cast_categorical(col("a")))
    for e in (cast(col("a"), String), cast_categorical(col("a")))
        out = select(categorical, e)
        @test Tables.columnnames(out) == (:a,) && collect(out[:a]) == ["1"]
    end
end

# py-polars: operations/test_cast.py::test_cast_date_to_time, ::test_cast_time_to_date, ::test_err_on_time_datetime_cast, ::test_err_on_invalid_time_zone_cast
@testset "casts between types that don't convert" begin
    dates = DataFrame((; a = [Date(1970, 1, 1), Date(2000, 12, 31)]))
    times = DataFrame((; a = [Dates.Time(10), Dates.Time(11, 30, 59)]))
    @test_throws PolarsError select(dates, cast(col("a"), Dates.Time))
    @test_throws PolarsError select(times, cast(col("a"), Date))
    @test_throws PolarsError select(times, cast(col("a"), DateTime))
    @test_throws PolarsError select(DataFrame((; a = [DateTime(2021, 1, 1)])), cast(col("a"), DateTime; time_zone = "qwerty"))
end

# py-polars: operations/test_cast.py::test_cast_integer_to_decimal, ::test_invalid_cast_float_to_decimal
@testset "cast to and from Decimal" begin
    @test _cast_values(DataFrame((; a = [1, 2, 3])), cast(cast_decimal(col("a"), 10, 2), String)) == ["1.00", "2.00", "3.00"]
    # broken: py-polars raises, `cast_decimal` has no `strict` keyword and gives missing
    for v in (Inf, NaN)
        df = DataFrame((; a = [v]))
        @test isequal(_cast_values(df, cast(cast_decimal(col("a"), 10, 2), String)), [missing])
        @test_broken try
            select(df, cast_decimal(col("a"), 10, 2))
            false
        catch e
            e isa PolarsError
        end
    end
end

# py-polars: operations/test_cast.py::test_list_uint8_to_bytes
@testset "cast List(UInt8) to Binary" begin
    # `Vector{Vector{UInt8}}` would be read as Binary already, so build the List with `implode`
    empty_list = select(DataFrame((; a = UInt8[])), implode(col("a")))
    @test _cast_values(empty_list, cast(col("a"), Vector{UInt8})) == [UInt8[]]
    lists = DataFrame((; g = [1, 1, 2, 2], a = UInt8[1, 2, 3, 4]))
    lists = sort(collect(agg(group_by(lazy(lists), "g"), col("a"))), "g")
    @test _cast_values(lists, cast(col("a"), Vector{UInt8})) == [[0x01, 0x02], [0x03, 0x04]]
end

# py-polars: operations/test_cast.py::test_invalid_bool_to_cat
@testset "a Bool can't be cast to Categorical" begin
    for v in (true, false)
        @test_throws PolarsError select(DataFrame((; a = [v])), cast_categorical(col("a")))
    end
end
