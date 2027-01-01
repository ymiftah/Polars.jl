# `Dates.Period`s wherever polars takes a length of time, which py-polars does with `timedelta`.

@testset "a period as polars writes it" begin
    strings = [
        Year(2) => "2y", Quarter(1) => "1q", Month(3) => "3mo", Week(1) => "1w", Day(2) => "2d", Hour(-4) => "-4h",
        Minute(5) => "5m", Second(6) => "6s", Millisecond(7) => "7ms", Microsecond(8) => "8us", Nanosecond(9) => "9ns",
        Year(1) + Month(2) + Day(3) => "1y2mo3d", -(Year(1) + Month(2)) => "-1y2mo", Hour(1) - Minute(30) => "1800000000000ns",
        Dates.CompoundPeriod() => "0ns", "1d12h" => "1d12h", SubString("[1d]", 2, 3) => "1d",
    ]
    for (x, string) in strings
        @test Polars._duration_string(x) == string
    end
    @test_throws "parts of both signs" Polars._duration_string(Month(1) - Day(1))
    @test_throws "such as `Day(2)`" Polars._duration_string(2)
end

@testset "functions that take a length of time" begin
    df = DataFrame((; t = DateTime(2024, 1, 31) .+ Hour.(0:6:42), x = 1:8, d = Date(2024, 1, 28) .+ Day.(0:7)))
    same(a, b) = isequal(map(collect, Tables.columntable(a)), map(collect, Tables.columntable(b)))
    total = sum(col("x"))
    for (period, string) in (Hour(12) => "12h", Day(1) => "1d", Day(1) + Hour(6) => "1d6h")
        for f in (identity, lazy)
            run(gb) = (r = agg(gb, total); r isa DataFrame ? r : collect(r))
            @test same(run(rolling(f(df), "t"; period)), run(rolling(f(df), "t"; period = string)))
            @test same(run(rolling(f(df), "t"; period, offset = Hour(-1))), run(rolling(f(df), "t"; period = string, offset = "-1h")))
            period isa Dates.CompoundPeriod && continue # polars takes a single unit here
            @test same(run(group_by_dynamic(f(df), "t"; every = period)), run(group_by_dynamic(f(df), "t"; every = string)))
            @test same(
                run(group_by_dynamic(f(df), "t"; every = period, period = Hour(1), offset = Hour(2))),
                run(group_by_dynamic(f(df), "t"; every = string, period = "1h", offset = "2h"))
            )
        end
        @test same(upsample(df, "t"; every = period), upsample(df, "t"; every = string))
        @test same(join_asof(df, df, "t"; tolerance = period), join_asof(df, df, "t"; tolerance = string))
        for f in (Dt.truncate, Dt.round, Dt.offset_by)
            f === Dt.offset_by || !(period isa Dates.CompoundPeriod) || continue
            @test same(select(df, f(col("t"), period)), select(df, f(col("t"), string)))
            @test same(select(df, col("t") |> f(period)), select(df, col("t") |> f(string)))
        end
    end
    empty = DataFrame(NamedTuple())
    vals(e) = collect(select(empty, e)[1])
    @test vals(date_range(Date(2024, 1, 1), Date(2024, 3, 1); interval = Month(1))) == Date(2024, 1, 1):Month(1):Date(2024, 3, 1)
    @test vals(datetime_range(DateTime(2024), DateTime(2024, 1, 2); interval = Hour(8))) == DateTime(2024):Hour(8):DateTime(2024, 1, 2)
    @test vals(time_range(Time(1), Time(3); interval = Minute(30))) == Time(1):Minute(30):Time(3)
    # nanoseconds in the interval make a column of nanoseconds, as with a string
    for (interval, unit) in (Nanosecond(5) => "ns", "5ns" => "ns", Hour(1) => "μs")
        r = select(empty, datetime_range(DateTime(2024), DateTime(2024); interval))
        @test occursin("datetime[$unit]", Polars.native_repr(r))
    end

    @test_throws "\"2i\"" rolling(lazy(df), "x"; period = 2)
    @test_throws "\"2i\"" group_by_dynamic(lazy(df), "x"; every = 2)
end

# Julia's own dates are the expected values.
@testset "months and years are added to dates as in Julia" begin
    d = [Date(2024, 1, 31), Date(2024, 2, 29), Date(2023, 12, 31)]
    df = DataFrame((; d, t = DateTime.(d) .+ Hour(5)))
    for p in (Month(1), Month(-1), Quarter(1), Year(1), Month(1) + Day(1), Year(1) - Day(1), Month(1) + Week(1) + Day(2), Dates.CompoundPeriod())
        for name in (:d, :t)
            column = collect(df[name])
            @test collect(select(df, col(name) + p)[1]) == column .+ p
            @test collect(select(df, p + col(name))[1]) == column .+ p
            @test collect(select(df, col(name) - p)[1]) == column .- p
        end
    end
    @test collect(select(df, col("t") + (Hour(1) + Minute(30)))[1]) == collect(df[:t]) .+ Minute(90)
    @test collect(select(df, Selectors.date() + Month(1))[1]) == d .+ Month(1)
    @test Selectors.date() + Dates.CompoundPeriod() isa Polars.Expr
    @test Selectors.date() - Dates.CompoundPeriod() isa Polars.Expr
    @test_throws PolarsError select(DataFrame((; x = ["a"])), col("x") + Month(1))
end

@testset "several units at once, for the column and not one after the other" begin
    df = DataFrame((; d = [Date(2024, 1, 31), missing], t = [DateTime(2024, 1, 31, 12), missing]))
    one_day = Hour(12) + Minute(720)
    for (expr, expected) in (
            col("d") + one_day => Date(2024, 2, 1), col("d") - one_day => Date(2024, 1, 30), one_day + col("d") => Date(2024, 2, 1),
            col("d") + (Month(1) + one_day) => Date(2024, 3, 1), col("t") + (Month(1) + one_day) => DateTime(2024, 3, 1, 12),
            col("d") + (Year(1) + Day(1)) => Date(2025, 2, 1), col("t") - (Day(1) + Second(1)) => DateTime(2024, 1, 30, 11, 59, 59),
        )
        @test isequal(values_of(df, expr), [expected, missing])
    end
end
