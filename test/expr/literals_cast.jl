@testset "literal convert overloads (Base.convert(::Type{Expr}, ...))" begin
    # cases for the Base.convert(::Type{Expr}, ...) methods in src/expr/expr.jl
    df = DataFrame((; a = [1, 2, 3]))

    # lit(v) alone doesn't broadcast to the frame's row count -- it needs a sibling column
    # expression in the same select
    @test collect(select(df, col("a"), lit(Int32(7)) |> alias("k"))[:k]) == fill(Int32(7), 3)
    @test collect(select(df, col("a"), lit(UInt32(7)) |> alias("k"))[:k]) == fill(UInt32(7), 3)
    @test collect(select(df, col("a"), lit(UInt64(7)) |> alias("k"))[:k]) == fill(UInt64(7), 3)
    @test collect(select(df, col("a"), lit(true) |> alias("k"))[:k]) == fill(true, 3)
    @test collect(select(df, col("a"), lit(Float32(1.5)) |> alias("k"))[:k]) == fill(Float32(1.5), 3)
    @test collect(select(df, col("a"), lit(1.5) |> alias("k"))[:k]) == fill(1.5, 3)
    @test collect(select(df, col("a"), lit("hi") |> alias("k"))[:k]) == fill("hi", 3)

    # missing -> null literal: the resulting column has the Null dtype
    r_missing = select(df, col("a"), lit(missing) |> alias("k"))
    @test eltype(r_missing[:k]) == Missing
    @test all(ismissing, collect(r_missing[:k]))

    # Colon -> col("*")
    r_colon = select(df, convert(Polars.Expr, :))
    @test Tables.columnnames(r_colon) == (:a,)

    # Date/Time/DateTime literals (P7 of the gap-closure plan): no dedicated FFI primitive --
    # composed from an integer literal + cast. Each case below round-trips a real VALUE through
    # filter/comparison against a matching column, not just "doesn't error".
    dfd = DataFrame((; d = [Date(2024, 3, 15), Date(2024, 3, 16), Date(2024, 3, 17)]))
    r_date = filter(dfd, col("d") == lit(Date(2024, 3, 15)))
    @test collect(r_date[:d]) == [Date(2024, 3, 15)]

    dft = DataFrame((; t = [Dates.Time(13, 45, 30), Dates.Time(1, 2, 3)]))
    r_time = filter(dft, col("t") == lit(Dates.Time(13, 45, 30)))
    @test collect(r_time[:t]) == [Dates.Time(13, 45, 30)]

    dfdt = DataFrame((; dt = [DateTime(2024, 3, 15, 10, 30, 0), DateTime(2024, 3, 16)]))
    r_dt = filter(dfdt, col("dt") == lit(DateTime(2024, 3, 15, 10, 30, 0)))
    @test collect(r_dt[:dt]) == [DateTime(2024, 3, 15, 10, 30, 0)]

    # col("d") - lit(Date(1970,1,1)) cross-checks the epoch math independently of the round-trips
    # above. Polars represents Date - Date as a Duration in microseconds (not raw epoch days), so
    # the expected epoch-day count is scaled to microseconds before comparing.
    dfcheck = DataFrame((; d = [Date(1900, 1, 1), Date(1970, 1, 1), Date(2024, 3, 15)]))
    r_epoch = select(dfcheck, (col("d") - lit(Date(1970, 1, 1))) |> alias("epoch"))
    expected_days = [
        Dates.value(d - Date(1970, 1, 1)) for d in [Date(1900, 1, 1), Date(1970, 1, 1), Date(2024, 3, 15)]
    ]
    @test collect(r_epoch[:epoch]) == Dates.Microsecond.(Dates.Day.(expected_days))

    # a column of integers that is made one of datetimes
    dfus = DataFrame((; x = [0, 1000, 2000]))
    dfus_dt = select(dfus, cast_datetime(col("x"); time_unit = :us) |> alias("dt"))
    dtval = DateTime(1970, 1, 1, 0, 0, 0, 1) # 1 ms = 1000 us after epoch -> matches row x=1000
    r_cross = filter(dfus_dt, col("dt") == lit(dtval))
    @test collect(r_cross[:dt]) == [dtval]

    # the range of microseconds. Beyond it, an error and not a wrong value
    @test collect(select(dfus, lit(DateTime(9999, 12, 31)))[1])[1] == DateTime(9999, 12, 31)
    @test_throws InexactError lit(typemax(DateTime))

    # Meta.is_literal reports false for these -- a Cast(Literal(...)) tree, not a
    # genuine Literal node -- diverging from py-polars, but cosmetic only (see
    # docs/src/limitations.md)
    @test Polars.Meta.is_literal(lit(Date(2024, 3, 15))) == false
end

@testset "cast" begin
    df = DataFrame((; x = [1, 2, 3]))

    to_float = select(df, col("x") |> cast(Float64))
    @test eltype(to_float[:x]) == Float64
    @test collect(to_float[:x]) == [1.0, 2.0, 3.0]

    to_string = select(df, col("x") |> cast(String))
    @test eltype(to_string[:x]) == String
    @test collect(to_string[:x]) == ["1", "2", "3"]

    to_bool = select(df, col("x") |> cast(Bool))
    @test collect(to_bool[:x]) == [true, true, true]
end

@testset "cast to every remaining supported dtype" begin
    df = DataFrame((; x = [1, 2, 3]))

    for T in (UInt8, UInt16, UInt32, UInt64, Int8, Int16, Int32, Float32)
        r = select(df, col("x") |> cast(T))
        @test eltype(r[:x]) == T
        @test collect(r[:x]) == T[1, 2, 3]
    end

    # Missing target dtype: casts every value to null, which only a non-strict cast may do
    @test_throws PolarsError select(df, col("x") |> cast(Missing))
    r_null = select(df, col("x") |> cast(Missing; strict = false))
    @test all(ismissing, collect(r_null[:x]))

    # unsupported target dtype errors
    @test_throws ErrorException cast(Complex{Float64})(col("x"))
end

@testset "cast to parameterized dtypes (DateTime/Duration/Decimal)" begin
    df = DataFrame((; x = [1000, 2000, 3000]))

    # DateTime: naive (default)
    to_dt = select(df, col("x") |> cast(DateTime; time_unit = :ms))
    @test eltype(to_dt[:x]) == DateTime
    @test collect(to_dt[:x]) == [
        DateTime(1970, 1, 1, 0, 0, 1), DateTime(1970, 1, 1, 0, 0, 2), DateTime(1970, 1, 1, 0, 0, 3),
    ]

    @test_throws ErrorException cast(col("x"), DateTime; time_unit = :bogus)

    # Duration: via cast(expr, Dates.Millisecond/Microsecond/Nanosecond) and via cast_duration
    to_dur_ms = select(df, col("x") |> cast(Dates.Millisecond))
    @test eltype(to_dur_ms[:x]) == Dates.Millisecond
    @test collect(to_dur_ms[:x]) == Dates.Millisecond.([1000, 2000, 3000])

    to_dur_us = select(df, col("x") |> cast(Dates.Microsecond))
    @test collect(to_dur_us[:x]) == Dates.Microsecond.([1000, 2000, 3000])

    to_dur_ns = select(df, col("x") |> cast(Dates.Nanosecond))
    @test collect(to_dur_ns[:x]) == Dates.Nanosecond.([1000, 2000, 3000])

    to_dur_curried = select(df, col("x") |> cast_duration(time_unit = :ms))
    @test collect(to_dur_curried[:x]) == collect(to_dur_ms[:x])

    # Decimal: no Julia read path yet, but the cast itself (and a round trip via write) must not
    # crash -- see cast_decimal's docstring
    to_dec_curried = select(df, col("x") |> cast_decimal(10, 2))
    @test size(to_dec_curried) == (3, 1)
end

@testset "Null-dtype DataFrame show/print" begin
    # The full PrettyTables render (MIME"text/plain") routes through the same scalar
    # Series getindex as collect() -- a regression guard beyond the collect()-only cases above.
    df = DataFrame((; a = [1, 2, 3]))
    r = select(df, col("a"), lit(missing) |> alias("k"))
    show_str = repr("text/plain", r)
    @test contains(show_str, "missing")
end

@testset "literals of the less common Julia types" begin
    df = DataFrame((; f = [2.0], u8 = UInt8[1], i16 = Int16[1], s = ["ab"]))
    one(e) = only(collect(select(df, alias(e, "r"))[:r]))
    @test one(col("f") * pi) === 2.0 * pi
    @test one(lit(ℯ)) === Float64(ℯ)
    @test one(log(lit(ℯ), col("f"))) ≈ log(2)
    # the column's own type is kept, as with any other literal of that type
    @test one(col("u8") + UInt8(1)) === UInt8(2)
    @test one(col("i16") + Int16(1)) === Int16(2)
    for x in (Int8(-1), Int16(-1), UInt8(200), UInt16(60_000))
        @test one(lit(x)) === x
    end
    @test one(lit(SubString("éab", 1, 3))) == "éa"
    @test one(col("s") == split("ab cd")[1])
end

@testset "`^` with a literal negative exponent, `%` with a plain number" begin
    df = DataFrame((; f = [2.0, 4.0], i = [7, -7]))
    vals(e) = values_of(df, e)
    @test vals(col("f")^-1) == [0.5, 0.25]
    @test vals(col("f")^2) == [4.0, 16.0]
    @test vals(col("i") % 4) == [3, -3]
    @test vals(rem(col("i"), 4)) == vals(col("i") % lit(4)) == rem.([7, -7], 4)
    @test vals(10 % col("i")) == rem.(10, [7, -7])
end

@testset "Period and Float16 literals" begin
    df = DataFrame((; d = [Second(1), Second(3)], us = [Microsecond(1), Microsecond(2_000_001)]))
    vals(e) = values_of(df, e)
    @test vals(col("d") > Second(2)) == [false, true]
    @test vals(col("us") > Second(2)) == [false, true] # not rounded to the seconds of the literal
    @test vals(col("d") + Minute(1)) == [Second(61), Second(63)]
    @test vals(Hour(1) - col("d")) == [Second(3599), Second(3597)]
    for p in (Week(1), Day(2), Hour(3), Minute(4), Second(-5), Millisecond(6), Microsecond(7), Nanosecond(8))
        @test vals(lit(p))[1] == p
    end
    # All but a `Nanosecond` are in microseconds, as a `timedelta` is. Next to a column in nanoseconds, polars
    # rounds that to microseconds, except in `<` and the like. Use a `Nanosecond` for exact results.
    ns = DataFrame((; n = [Nanosecond(1500), Nanosecond(1000), missing]))
    r(e) = values_of(ns, e)
    @test isequal(r(col("n") == Microsecond(1)), [true, true, missing])
    @test isequal(r(col("n") == Nanosecond(1000)), [false, true, missing])
    @test isequal(r(col("n") > Microsecond(1)), [true, false, missing])
    @test isequal(r(col("n") + Second(1)), [Microsecond(1_000_001), Microsecond(1_000_001), missing])
    @test isequal(r(col("n") + Nanosecond(Second(1))), [Nanosecond(1_000_001_500), Nanosecond(1_000_001_000), missing])
    @test isequal(r(fill_null(col("n"), Second(1))), [Microsecond(1), Microsecond(1), Microsecond(10^6)])
    @test isequal(r(fill_null(col("n"), Nanosecond(10^9))), [Nanosecond(1500), Nanosecond(1000), Nanosecond(10^9)])
    @test vals(lit(Day(200_000)))[1] == Day(200_000) # more than fits in nanoseconds
    @test_throws InexactError lit(Week(typemax(Int64)))
    @test_throws "months and years differ in length" lit(Month(1))
    @test_throws "months and years differ in length" lit(Month(1) + Day(1))
    @test vals(lit(Hour(1) + Minute(30)))[1] == Minute(90)
    @test isempty(vals(lit(Hour(1) - Minute(90)) > Second(0)) |> filter(identity))
    @test collect(select(DataFrame((; f = Float16[1, 2])), col("f") > Float16(1.5))[1]) == [false, true]
end

@testset "An integer literal next to a UInt64 column is exact" begin
    # Neighbours above 2^53, which are the same Float64
    big1, big2 = UInt64(2)^53, UInt64(2)^53 + 1
    df = DataFrame((; id = [big1, big2, UInt64(5), typemax(UInt64), missing], c = [true, false, true, false, true]))
    vals(e) = values_of(df, e)

    @test isequal(vals(col("id") == Int(big1)), [true, false, false, false, missing])
    @test isequal(vals(col("id") != Int(big2)), [true, false, true, true, missing])
    @test isequal(vals(col("id") > Int(big1)), [false, true, false, true, missing])
    @test isequal(vals(Int(big2) <= col("id")), [false, true, false, true, missing])
    @test isequal(vals(is_between(col("id"), Int(big2), Int(big2))), [false, true, false, false, missing])
    @test size(filter(df, col("id") == Int(big1))) == (1, 2)
    # Next to a negative number, polars compares in Int64, where the largest value is missing.
    @test isequal(vals(col("id") == -1), [false, false, false, missing, missing])
    @test isequal(vals(col("id") > typemin(Int)), [true, true, true, missing, missing])

    # Picking the literal for some of the rows leaves the others as they are.
    @test isequal(vals(fill_null(col("id"), 0)), UInt64[big1, big2, 5, typemax(UInt64), 0])
    @test eltype(vals(fill_null(col("id"), 0))) == UInt64
    @test isequal(vals(col("id") |> fill_null(7)), UInt64[big1, big2, 5, typemax(UInt64), 7])
    @test_throws "conversion from `u64` to `i64` failed" vals(fill_null(col("id"), -1)) # no integer type holds these
    @test isequal(vals(coalesce(col("id"), 0)), UInt64[big1, big2, 5, typemax(UInt64), 0])
    @test isequal(vals(when(col("c"), col("id"), 0)), [big1, 0, 5, 0, missing])
    @test isequal(vals(when(col("c") => 1, col("id") == 5 => 2; otherwise = col("id"))), [1, big2, 1, typemax(UInt64), 1])
end

@testset "The type of an integer literal" begin
    df = DataFrame((; a = Int8[1, 127], u = UInt32[1, 2], f = Float32[1, 2], c = [true, false], n = [missing, Int8(3)]))
    r(e) = values_of(df, e)
    # As in Python, a plain number has the type of the column that it is next to, or the smallest that holds it.
    for (v, by_itself, with_a) in ((1, Int32, Int8), (typemin(Int), Int64, Int64), (typemax(Int), Int64, Int64))
        @test r(lit(v)) == [v]
        @test eltype(r(lit(v))) == by_itself
        @test eltype(r(col("a") * 0 + v)) == with_a
        @test r(when(col("c"), v, 0)) == [v, 0]
        @test eltype(r(when(col("c"), v, 0))) == by_itself
    end
    @test r(col("a") + 1) == Int8[2, -128] # overflows without an error
    @test r(col("u") - 5) == UInt32[2^32 - 4, 2^32 - 3]
    @test eltype(r(col("f") * 2.0)) == Float32
    # A number with a type of its own keeps it.
    for typed in (lit(1; dtype = Int64), cast(lit(1), Int64))
        @test r(col("a") + typed) == [2, 128]
        @test eltype(r(col("a") + typed)) == Int64
    end
    @test r(col("a") + Int16(1)) == Int16[2, 128]
    # A value that stands in for another one doesn't change the column's type, unless it doesn't fit.
    @test r(fill_null(col("n"), 0)) == Int8[0, 3]
    @test eltype(r(fill_null(col("n"), 0))) == Int8
    @test r(fill_null(col("n"), 1000)) == [1000, 3]
    @test r(when(col("c"), col("f"), 0)) == Float32[1, 0]
    @test r(coalesce(col("n"), 2^40)) == [2^40, 3]
end

# py-polars: constructors/test_strictness.py::test_list_constructor_strictness
@testset "a column of lists with different element types is refused" begin
    @test_throws ArgumentError Series("a", [[1], ["two"]])
end

@testset "a value that polars has no type for says what to do instead" begin
    x = col("x")
    for (value, hint) in (
            nothing => "use `missing` for a null", :a => "use `col(:a)`", 1 // 2 => "such as `Int64` or `Float64`",
            big(2) => "such as `Int64` or `Float64`", sin => "use `map_batches`", Month(1) => "differ in length",
            (1, 2) => "of type `Tuple{Int64, Int64}`",
        )
        for f in (lit, v -> x == v, v -> v != x, v -> fill_null(x, v))
            @test_throws ArgumentError f(value)
            @test_throws hint f(value)
        end
        value isa Symbol || @test_throws hint is_between(x, 0, value) # which takes the name of a column
    end
    df = DataFrame((; x = [1, missing], g = ['a', 'b']))
    @test_throws "use `missing` for a null" fill_null(df, nothing)
    @test names(select(df, 1)) == ["literal"]
    @test_throws "expected a column" sort(df, nothing)

    # a `Char` is a string of one character, as in a column of them
    @test collect(filter(df, col("g") == 'a')[:x]) == [1]
    @test collect(select(df, lit('é'))[1]) == ["é"]
end

@testset "structs as values" begin
    df = DataFrame((; s = [(a = 1, b = "x"), (a = 2, b = "y"), missing]))
    @test isequal(values_of(df, col("s") == (a = 1, b = "x")), [true, false, missing])
    @test values_of(df, fill_null(col("s"), (a = 0, b = ""))) == [(a = 1, b = "x"), (a = 2, b = "y"), (a = 0, b = "")]
    @test values_of(df, lit((a = 1, b = "x"))) == [(a = 1, b = "x")]
end

@testset "Polars.Datetime, for dates with another unit or a time zone" begin
    Datetime = Polars.Datetime
    dtype(T) = first_dtype(DataFrame(; schema = ["t" => T]))
    @test dtype(DateTime) == dtype(Datetime()) == dtype(Datetime(:us)) == "datetime[μs]"
    @test dtype(Datetime(:ms)) == "datetime[ms]" && dtype(Datetime(time_unit = "ns")) == "datetime[ns]"
    @test_throws ArgumentError Datetime(:s)

    df = DataFrame((; t = [DateTime(2024, 7, 1), missing], i = [1, 2]))
    @test first_dtype(DataFrame((; t = df["t"]); schema_overrides = Dict("t" => Datetime(:ns)))) == "datetime[ns]"
    @test first_dtype(select(df, cast(col("t"), Datetime(:ms)))) == "datetime[ms]"
    @test isequal(values_of(df, cast(col("t"), Datetime(:ms))), [DateTime(2024, 7, 1), missing])
    @test values_of(df, cast(col("i"), Datetime(:ms))) == unix2datetime.([0.001, 0.002])
    path = joinpath(mktempdir(), "t.csv")
    write(path, "t\n2024-07-01T10:00:00\n")
    @test first_dtype(read_csv(path; schema_overrides = ["t" => Datetime(:ms)])) == "datetime[ms]"

    units = with_columns(df, cast(col("t"), Datetime(:ms)) |> alias("ms"))
    @test names(select(units, Selectors.by_dtype(Datetime(:ms)))) == ["ms"] && names(select(units, Selectors.by_dtype(Datetime()))) == ["t"]
    later = col("i") |> map_elements(i -> DateTime(2024) + Day(i); return_type = Datetime(:ms))
    @test first_dtype(select(df, later)) == "datetime[ms]" && values_of(df, later) == [DateTime(2024, 1, 2), DateTime(2024, 1, 3)]
end

@testset "a Bool as condition, null as a number of repeats and Int128" begin
    df = DataFrame((; x = [1, 2], s = ["1", "2"]))
    @test values_of(df, when(true, 1)) == [1] && isequal(values_of(df, when(false, 1)), [missing])
    @test values_of(df, when(col("x") == 1, true, false)) == [true, false]
    @test isequal(values_of(df, repeat_by(col("x"), missing)), [missing, missing])
    @test values_of(df, int_range(0, 3; dtype = Int128)) == Int128[0, 1, 2]
end
