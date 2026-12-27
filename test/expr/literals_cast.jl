@testset "nth" begin
    df = DataFrame((; a = [1, 2, 3], b = [10, 20, 30], c = [100, 200, 300]))

    @test Tables.columnnames(select(df, Polars.nth(1))) == (:a,)
    @test Tables.columnnames(select(df, Polars.nth(2))) == (:b,)
    @test Tables.columnnames(select(df, Polars.nth(3))) == (:c,)
    @test Tables.columnnames(select(df, Polars.nth(-1))) == (:c,)
end

@testset "lit" begin
    df = DataFrame((; a = [1, 2, 3]))

    # a bare literal broadcasts to match the frame's row count
    sel = select(df, col("a"), lit(99) |> alias("k"))
    @test sel[:a] == [1, 2, 3]
    @test collect(sel[:k]) == [99, 99, 99]

    wc = with_columns(df, lit(99) |> alias("k"))
    @test collect(wc[:k]) == [99, 99, 99]
end

@testset "literal convert overloads (Base.convert(::Type{Expr}, ...))" begin
    # one case per Base.convert(::Type{Expr}, ...) method in src/expr/expr.jl; the Int64 case is
    # also covered via lit(99) above
    df = DataFrame((; a = [1, 2, 3]))

    # lit(v) alone doesn't broadcast to the frame's row count -- it needs a sibling column
    # expression in the same select (matching the established lit(99) pattern above)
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

    # AbstractVector -> a Series-backed literal (distinct code path: builds a throwaway
    # DataFrame internally via polars_expr_lit_series) -- zero coverage before this
    r_vec = select(df, (col("a") + lit([10, 20, 30])) |> alias("k"))
    @test collect(r_vec[:k]) == [11, 22, 33]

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

    # pre-1970 date: negative epoch days -- signed Int32 arithmetic must not wrap
    d_old = Date(1900, 1, 1)
    @test Dates.value(d_old - Date(1970, 1, 1)) < 0
    dfold = DataFrame((; d = [Date(1900, 1, 1), Date(2024, 1, 1)]))
    r_old = filter(dfold, col("d") == lit(d_old))
    @test collect(r_old[:d]) == [d_old]

    # col("d") - lit(Date(1970,1,1)) cross-checks the epoch math independently of the round-trips
    # above. Polars represents Date - Date as a Duration in microseconds (not raw epoch days), so
    # the expected epoch-day count is scaled to microseconds before comparing.
    dfcheck = DataFrame((; d = [Date(1900, 1, 1), Date(1970, 1, 1), Date(2024, 3, 15)]))
    r_epoch = select(dfcheck, (col("d") - lit(Date(1970, 1, 1))) |> alias("epoch"))
    expected_days = [
        Dates.value(d - Date(1970, 1, 1)) for d in [Date(1900, 1, 1), Date(1970, 1, 1), Date(2024, 3, 15)]
    ]
    @test collect(r_epoch[:epoch]) == Dates.Microsecond.(Dates.Day.(expected_days))

    # a :ns-built DateTime literal compared against a column at a different native resolution
    # (:us) -- polars aligns the units transparently for a comparison (this does NOT extend to
    # `join`, which requires both sides at a matching resolution -- see docs/src/limitations.md)
    dfus = DataFrame((; x = [0, 1000, 2000]))
    dfus_dt = select(dfus, cast_datetime(col("x"); time_unit = :us) |> alias("dt"))
    dtval = DateTime(1970, 1, 1, 0, 0, 0, 1) # 1 ms = 1000 us after epoch -> matches row x=1000
    r_cross = filter(dfus_dt, col("dt") == lit(dtval))
    @test collect(r_cross[:dt]) == [dtval]

    # far-future DateTime literal: built at :ns, so nanoseconds-since-epoch overflows Int64
    # outside ~1678-2262 -- this must error loudly (Dates.jl's own checked Millisecond ->
    # Nanosecond conversion throws InexactError), not silently produce a wrong value
    @test_throws InexactError lit(DateTime(2300, 1, 1))

    # Meta.is_literal (Task 3) reports false for these -- a Cast(Literal(...)) tree, not a
    # genuine Literal node -- diverging from py-polars, but cosmetic only (see
    # docs/src/limitations.md)
    @test Polars.Meta.is_literal(lit(Date(2024, 3, 15))) == false
    @test Polars.Meta.is_literal(lit(1)) == true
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

    # lossy Float -> Int cast truncates towards zero
    dff = DataFrame((; x = [1.7, 2.3, -1.9]))
    truncated = select(dff, col("x") |> cast(Int64))
    @test collect(truncated[:x]) == [1, 2, -1]
end

@testset "cast: non-strict overflow returns missing, not an error or silent wraparound (py-polars test_cast_int)" begin
    # cast() defaults to `strict=false` (CastOptions::NonStrict). Upstream's exact fixture:
    # Int8(-1) overflows UInt8's range -> missing; an in-range value round-trips unaffected.
    df = DataFrame((; x = Int8[-1, 5]))
    r = select(df, alias(cast(col("x"), UInt8), "c"))
    out = collect(r[:c])
    @test ismissing(out[1])
    @test out[2] == 0x05
end

@testset "cast: strict=true raises on overflow instead of returning missing (see plans/parity/gap_closure_scope.md)" begin
    # the `strict` kwarg dispatches to `Expr::strict_cast` rather than `Expr::cast` -- the same
    # overflow that silently becomes `missing` above must instead raise a catchable PolarsError
    # (the whole select raises, since strict casting fails the column as a whole).
    df = DataFrame((; x = Int8[-1, 5]))
    @test_throws PolarsError collect(select(df, alias(cast(col("x"), UInt8; strict = true), "c")))

    # an in-range-only column round-trips fine under strict=true
    df_ok = DataFrame((; x = Int8[5, 6]))
    r = select(df_ok, alias(cast(col("x"), UInt8; strict = true), "c"))
    @test collect(r[:c]) == 0x05:0x06
end

@testset "cast to every remaining supported dtype" begin
    df = DataFrame((; x = [1, 2, 3]))

    for T in (UInt8, UInt16, UInt32, UInt64, Int8, Int16, Int32, Float32)
        r = select(df, col("x") |> cast(T))
        @test eltype(r[:x]) == T
        @test collect(r[:x]) == T[1, 2, 3]
    end

    # Missing target dtype: casts every value to null
    r_null = select(df, col("x") |> cast(Missing))
    @test all(ismissing, collect(r_null[:x]))

    # unsupported target dtype errors
    @test_throws ErrorException cast(Complex{Float64})(col("x"))
end

@testset "cast to parameterized dtypes (DateTime/Duration/Decimal/Categorical)" begin
    df = DataFrame((; x = [1000, 2000, 3000]))

    # DateTime: naive (default) and timezone-aware, each time_unit
    to_dt = select(df, col("x") |> cast(DateTime; time_unit = :ms))
    @test eltype(to_dt[:x]) == DateTime
    @test collect(to_dt[:x]) == [
        DateTime(1970, 1, 1, 0, 0, 1), DateTime(1970, 1, 1, 0, 0, 2), DateTime(1970, 1, 1, 0, 0, 3),
    ]

    to_dt_direct = select(df, cast_datetime(col("x"); time_unit = :ms))
    @test collect(to_dt_direct[:x]) == collect(to_dt[:x])

    to_dt_ns = select(df, col("x") |> cast(DateTime; time_unit = :ns))
    @test eltype(to_dt_ns[:x]) == DateTime

    @test_throws ErrorException cast(col("x"), DateTime; time_unit = :bogus)

    # Duration: via cast(expr, Dates.Millisecond/Microsecond/Nanosecond) and via cast_duration
    to_dur_ms = select(df, col("x") |> cast(Dates.Millisecond))
    @test eltype(to_dur_ms[:x]) == Dates.Millisecond
    @test collect(to_dur_ms[:x]) == Dates.Millisecond.([1000, 2000, 3000])

    to_dur_us = select(df, col("x") |> cast(Dates.Microsecond))
    @test collect(to_dur_us[:x]) == Dates.Microsecond.([1000, 2000, 3000])

    to_dur_ns = select(df, col("x") |> cast(Dates.Nanosecond))
    @test collect(to_dur_ns[:x]) == Dates.Nanosecond.([1000, 2000, 3000])

    to_dur_direct = select(df, cast_duration(col("x"); time_unit = :ms))
    @test collect(to_dur_direct[:x]) == collect(to_dur_ms[:x])

    to_dur_curried = select(df, col("x") |> cast_duration(time_unit = :ms))
    @test collect(to_dur_curried[:x]) == collect(to_dur_ms[:x])

    # Decimal: no Julia read path yet, but the cast itself (and a round trip via write) must not
    # crash -- see cast_decimal's docstring
    to_dec = select(df, cast_decimal(col("x"), 10, 2))
    @test size(to_dec) == (3, 1)
    to_dec_curried = select(df, col("x") |> cast_decimal(10, 2))
    @test size(to_dec_curried) == (3, 1)

    # Categorical: casts, and reads back as String with no extra step
    dfs = DataFrame((; s = ["a", "b", "a", "c"]))
    to_cat = select(dfs, cast_categorical(col("s")))
    @test collect(to_cat[:s]) == ["a", "b", "a", "c"]
end

@testset "Null-dtype DataFrame show/print" begin
    # The full PrettyTables render (MIME"text/plain" -- see P2.5) routes through the same scalar
    # Series getindex as collect() -- a regression guard beyond the collect()-only cases above.
    df = DataFrame((; a = [1, 2, 3]))
    r = select(df, col("a"), lit(missing) |> alias("k"))
    show_str = repr("text/plain", r)
    @test !isempty(show_str)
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
    vals(e) = collect(select(df, alias(e, "r"))[:r])
    @test vals(col("f")^-1) == [0.5, 0.25]
    @test vals(col("f")^2) == [4.0, 16.0]
    @test vals(col("i") % 4) == [3, -3]
    @test vals(rem(col("i"), 4)) == vals(col("i") % lit(4)) == rem.([7, -7], 4)
    @test vals(10 % col("i")) == rem.(10, [7, -7])
end

@testset "Period and Float16 literals" begin
    df = DataFrame((; d = [Second(1), Second(3)], us = [Microsecond(1), Microsecond(2_000_001)]))
    vals(e) = collect(select(df, alias(e, "r"))[1])
    @test vals(col("d") > Second(2)) == [false, true]
    @test vals(col("us") > Second(2)) == [false, true] # not rounded to the seconds of the literal
    @test vals(col("d") + Minute(1)) == [Second(61), Second(63)]
    @test vals(Hour(1) - col("d")) == [Second(3599), Second(3597)]
    for p in (Week(1), Day(2), Hour(3), Minute(4), Second(-5), Millisecond(6), Microsecond(7), Nanosecond(8))
        @test vals(lit(p))[1] == p
    end
    # Nothing is rounded to the unit of the literal.
    ns = DataFrame((; n = [Nanosecond(1500), Nanosecond(1000), missing]))
    r(e) = collect(select(ns, alias(e, "r"))[1])
    @test isequal(r(col("n") == Microsecond(1)), [false, true, missing])
    @test isequal(r(col("n") > Microsecond(1)), [true, false, missing])
    @test isequal(r(col("n") + Second(1)), [Nanosecond(1_000_001_500), Nanosecond(1_000_001_000), missing])
    @test isequal(r(fill_null(col("n"), Second(1))), [Nanosecond(1500), Nanosecond(1000), Nanosecond(10^9)])
    @test vals(lit(Day(200_000)))[1] == Day(200_000) # more than fits in nanoseconds
    @test_throws InexactError lit(Week(typemax(Int64)))
    @test_throws MethodError lit(Month(1)) # not a fixed length of time
    @test collect(select(DataFrame((; f = Float16[1, 2])), col("f") > Float16(1.5))[1]) == [false, true]
end

@testset "An integer literal next to a UInt64 column is exact" begin
    # Neighbours above 2^53, which are the same Float64
    big1, big2 = UInt64(2)^53, UInt64(2)^53 + 1
    df = DataFrame((; id = [big1, big2, UInt64(5), typemax(UInt64), missing], c = [true, false, true, false, true]))
    vals(e) = collect(select(df, alias(e, "r"))[1])

    @test isequal(vals(col("id") == Int(big1)), [true, false, false, false, missing])
    @test isequal(vals(col("id") != Int(big2)), [true, false, true, true, missing])
    @test isequal(vals(col("id") > Int(big1)), [false, true, false, true, missing])
    @test isequal(vals(Int(big2) <= col("id")), [false, true, false, true, missing])
    @test isequal(vals(is_between(col("id"), Int(big2), Int(big2))), [false, true, false, false, missing])
    @test size(filter(df, col("id") == Int(big1))) == (1, 2)
    @test isequal(vals(col("id") == -1), [false, false, false, false, missing])
    @test isequal(vals(col("id") > typemin(Int)), [true, true, true, true, missing])

    # Picking the literal for some of the rows leaves the others as they are.
    @test isequal(vals(fill_null(col("id"), 0)), UInt64[big1, big2, 5, typemax(UInt64), 0])
    @test eltype(vals(fill_null(col("id"), 0))) == UInt64
    @test isequal(vals(col("id") |> fill_null(7)), UInt64[big1, big2, 5, typemax(UInt64), 7])
    @test isequal(vals(fill_null(col("id"), -1)), [2.0^53, 2.0^53, 5, 2.0^64, -1]) # no integer type holds these
    @test isequal(vals(coalesce(col("id"), 0)), UInt64[big1, big2, 5, typemax(UInt64), 0])
    @test isequal(vals(when(col("c"), col("id"), 0)), [big1, 0, 5, 0, missing])
    @test isequal(vals(when(col("c") => 1, col("id") == 5 => 2; otherwise = col("id"))), [1, big2, 1, typemax(UInt64), 1])
end

@testset "The type of an integer literal" begin
    df = DataFrame((; a = Int8[1, 127], u = UInt32[1, 2], f = Float32[1, 2], c = [true, false], n = [missing, Int8(3)]))
    r(e) = collect(select(df, alias(e, "r"))[1])
    for v in (0, 1, -1, 2^53, -2^53, typemax(Int), typemin(Int))
        @test r(lit(v)) == [v]
        @test eltype(r(lit(v))) == Int64
        # As in Julia, an Int64 widens smaller integers.
        @test eltype(r(col("a") * 0 + v)) == Int64
        @test r(when(col("c"), v, 0)) == [v, 0]
        @test eltype(r(when(col("c"), v, 0))) == Int64
    end
    @test r(col("a") + 1) == [2, 128]
    @test r(col("u") - 5) == [-4, -3]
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
