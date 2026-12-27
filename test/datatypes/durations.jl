# `Dt.total_*` Duration-decomposition family -- see `plans/definitive_guide_gap_closure.md`'s
# Phase 5. Every Duration column here is built the same way the existing "Time cast" testset in
# `times.jl` builds a Time column: cast an `Int64` column via
# `cast(col(...), Dates.Nanosecond|Microsecond|Millisecond)`.

@testset "Dt.total_*: nanosecond resolution, both fractional values, negative durations" begin
    # 1s, 1.5s, -1s, -1.5s, 0s -- picked so integer truncation direction (toward zero, not floor)
    # is unambiguous for the negative fractional cases (confirmed live before writing these
    # assertions, not assumed: -1.5s truncates to -1, not -2).
    ns = Int64[1_000_000_000, 1_500_000_000, -1_000_000_000, -1_500_000_000, 0]
    df = select(DataFrame((; n = ns)), cast(col("n"), Dates.Nanosecond) |> alias("d"))

    @test collect(select(df, Dt.total_seconds(col("d")) |> alias("x"))[:x]) == [1, 1, -1, -1, 0]
    @test collect(select(df, Dt.total_seconds(col("d"); fractional = true) |> alias("x"))[:x]) ==
        [1.0, 1.5, -1.0, -1.5, 0.0]

    @test collect(select(df, Dt.total_milliseconds(col("d")) |> alias("x"))[:x]) ==
        [1000, 1500, -1000, -1500, 0]
    @test collect(select(df, Dt.total_microseconds(col("d")) |> alias("x"))[:x]) ==
        [1_000_000, 1_500_000, -1_000_000, -1_500_000, 0]
    @test collect(select(df, Dt.total_nanoseconds(col("d")) |> alias("x"))[:x]) == ns

    # Sub-unit durations truncate to 0 in the coarser units.
    @test collect(select(df, Dt.total_minutes(col("d")) |> alias("x"))[:x]) == [0, 0, 0, 0, 0]
    @test collect(select(df, Dt.total_hours(col("d")) |> alias("x"))[:x]) == [0, 0, 0, 0, 0]
    @test collect(select(df, Dt.total_days(col("d")) |> alias("x"))[:x]) == [0, 0, 0, 0, 0]

    # Curried form, matching the rest of Dt's own convention.
    @test collect(select(df, col("d") |> Dt.total_seconds(fractional = true) |> alias("x"))[:x]) ==
        [1.0, 1.5, -1.0, -1.5, 0.0]
end

@testset "Dt.total_*: millisecond and microsecond source resolution (resolution-correct, not just resolution-dependent)" begin
    ms = Int64[1000, 1500, -500]
    ms_df = select(DataFrame((; n = ms)), cast(col("n"), Dates.Millisecond) |> alias("d"))
    @test eltype(ms_df[:d]) == Dates.Millisecond
    @test collect(select(ms_df, Dt.total_seconds(col("d")) |> alias("x"))[:x]) == [1, 1, 0]
    @test collect(select(ms_df, Dt.total_milliseconds(col("d")) |> alias("x"))[:x]) == ms
    @test collect(select(ms_df, Dt.total_microseconds(col("d")) |> alias("x"))[:x]) ==
        [1_000_000, 1_500_000, -500_000]
    @test collect(select(ms_df, Dt.total_nanoseconds(col("d")) |> alias("x"))[:x]) ==
        [1_000_000_000, 1_500_000_000, -500_000_000]

    us = Int64[1_000_000, 1_500_000, -500_000]
    us_df = select(DataFrame((; n = us)), cast(col("n"), Dates.Microsecond) |> alias("d"))
    @test eltype(us_df[:d]) == Dates.Microsecond
    @test collect(select(us_df, Dt.total_seconds(col("d")) |> alias("x"))[:x]) == [1, 1, 0]
    @test collect(select(us_df, Dt.total_milliseconds(col("d")) |> alias("x"))[:x]) == [1000, 1500, -500]
    @test collect(select(us_df, Dt.total_microseconds(col("d")) |> alias("x"))[:x]) == us
end

@testset "Dt.total_*: empty frame and null Duration entry" begin
    empty_df = select(DataFrame((; n = Int64[])), cast(col("n"), Dates.Nanosecond) |> alias("d"))
    @test isempty(collect(select(empty_df, Dt.total_seconds(col("d")) |> alias("x"))[:x]))

    n = Vector{Union{Missing, Int64}}([1_000_000_000, missing])
    null_df = select(DataFrame((; n = n)), cast(col("n"), Dates.Nanosecond) |> alias("d"))
    out = collect(select(null_df, Dt.total_seconds(col("d")) |> alias("x"))[:x])
    @test isequal(out, [1, missing])
end

@testset "Duration sort/join (polars-ops gather over Duration)" begin
    # Direct Duration-column template of `times.jl`'s own "Time sort/join (polars-ops gather over
    # Time)" testset -- both exercise polars-ops' `take_chunked_unchecked`, which has a
    # `#[cfg(feature = "dtype-duration")]`-gated `Duration` arm falling through to
    # `_ => unreachable!()` (a process abort, not a catchable error) if that feature were ever
    # off. `dtype-duration` reaches polars-ops transitively as part of `dtype-slim`, itself part
    # of the `polars` crate's own `default` features -- confirmed via
    # `cargo tree -e features -i polars-ops` and the actual build fingerprints, not just the
    # declared `features = [...]` list (contrast `dtype-time`, which reaches polars-ops only
    # because c-polars/Cargo.toml names it). Kept as an explicit guard regardless.
    ns = Int64[500, 100, 300, 200]
    df = select(DataFrame((; n = ns, i = collect(1:4))), cast(col("n"), Dates.Nanosecond) |> alias("d"), col("i"))
    durations = collect(df[:d])

    @test collect(sort(df, "d")[:d]) == sort(durations)
    @test collect(sort(df, "d"; rev = true)[:d]) == sort(durations; rev = true)

    a = select(
        DataFrame((; n = Int64[100, 200], v = [10, 20])),
        cast(col("n"), Dates.Nanosecond) |> alias("d"), col("v")
    )
    b = select(
        DataFrame((; n = Int64[200, 100], w = ["x", "y"])),
        cast(col("n"), Dates.Nanosecond) |> alias("d"), col("w")
    )
    j = sort(innerjoin(a, b, "d"), "d")
    @test collect(j[:d]) == [Dates.Nanosecond(100), Dates.Nanosecond(200)]
    @test collect(j[:w]) == ["y", "x"]
end

@testset "Duration columns can be constructed, not just read" begin
    df = DataFrame((; d = [Millisecond(5), Millisecond(7)]))
    @test collect(df[:d]) == [Millisecond(5), Millisecond(7)]

    dfn = DataFrame((; d = Union{Nanosecond, Missing}[Nanosecond(1), missing, Nanosecond(3)]))
    @test isequal(collect(dfn[:d]), [Nanosecond(1), missing, Nanosecond(3)])

    # The round-trip that motivated this: a Duration produced by polars, rebuilt from its own
    # columns. Every other dtype already round-trips; this one raised a MethodError.
    src = DataFrame((; a = [DateTime(2024, 1, 2)], b = [DateTime(2024, 1, 1)]))
    dur = select(src, (col("a") - col("b")) |> alias("d"))
    rebuilt = DataFrame(Tables.columntable(dur))
    @test collect(rebuilt[:d]) == collect(dur[:d])

    # Polars has no coarser unit than the millisecond.
    @test collect(DataFrame((; d = [Second(2)]))[:d]) == [Millisecond(2000)]
    @test collect(DataFrame((; d = [Day(1)]))[:d]) == [Millisecond(86_400_000)]

    # A Period without a fixed length is an error that names it, not a struct column.
    @test_throws "Dates.Month" DataFrame((; d = [Month(1)]))
end

@testset "Periods that don't fit raise instead of wrapping around" begin
    fits = [Second(typemax(Int64) ÷ 1000), missing]
    @test isequal(collect(DataFrame((; a = fits))[:a]), fits)
    for p in (Second(10^16), Minute(10^15), Hour(-10^13), Day(10^12), Week(10^12))
        @test_throws InexactError DataFrame((; a = [p]))
        @test_throws InexactError DataFrame((; a = [[p]]))
    end
end

# A Duration column of `values` counted in `time_unit`.
_durations(values, time_unit = :us) =
    select(DataFrame((; n = values)), alias(cast_duration(col("n"); time_unit), "td"))

# py-polars: datatypes/test_duration.py::test_duration_cum_sum
@testset "cum_sum of a Duration column" begin
    df = select(_durations([86_400_000_000, 172_800_000_000]), alias(col("td"), "A"))
    @test eltype(df[:A]) == Microsecond
    @test collect(select(df, cum_sum(col("A")))[:A]) == [Microsecond(Day(1)), Microsecond(Day(3))]
end

# py-polars: datatypes/test_duration.py::test_duration_to_string
@testset "Dt.to_string of Duration columns (iso and polars formats)" begin
    df = _durations([15608789987654, 64875008884, 260575001000, 3601001001, -42042000, missing])
    r = select(
        df, alias(cast(col("td"), Millisecond), "td_ms"), alias(cast(col("td"), Int64), "td_int"),
        alias(Dt.to_string(col("td"), "iso"), "td_str_iso"),
        alias(Dt.to_string(col("td"), "polars"), "td_str_pl"),
    )
    @test nonmissingtype.(Tables.schema(r).types) == (Millisecond, Int64, String, String)
    @test isequal(
        collect(r[:td_ms]),
        [Millisecond.([15608789987, 64875008, 260575001, 3601001, -42042]); missing],
    )
    @test isequal(
        collect(r[:td_int]), [15608789987654, 64875008884, 260575001000, 3601001001, -42042000, missing]
    )
    @test isequal(
        collect(r[:td_str_iso]),
        ["P180DT15H46M29.987654S", "PT18H1M15.008884S", "P3DT22M55.001S", "PT1H1.001001S", "-PT42.042S", missing],
    )
    @test isequal(
        collect(r[:td_str_pl]),
        ["180d 15h 46m 29s 987654µs", "18h 1m 15s 8884µs", "3d 22m 55s 1ms", "1h 1s 1001µs", "-42s -42ms", missing],
    )

    # individual positive and negative parts, nanosecond resolution
    parts = Dates.value.(
        Nanosecond.(
            [
                Week(1), Day(1), Hour(1), Minute(1), Second(1), Millisecond(1), Microsecond(1), Second(0),
                Microsecond(-1), Millisecond(-1), Second(-1), Minute(-1), Hour(-1), Day(-1), Week(-1),
            ]
        )
    )
    s = select(_durations(parts, :ns), Dt.to_string(col("td"), "iso"))
    @test collect(s[:td]) == [
        "P7D", "P1D", "PT1H", "PT1M", "PT1S", "PT0.001S", "PT0.000001S", "PT0S",
        "-PT0.000001S", "-PT0.001S", "-PT1S", "-PT1M", "-PT1H", "-P1D", "-P7D",
    ]
end

# py-polars: datatypes/test_duration.py::test_duration_std_var, ::test_series_duration_std_var
@testset "std and var of Duration columns" begin
    r = select(_durations([1000, 5000, 3000]), suffix(std(col("td")), "_std"))
    @test eltype(r[:td_std]) == Microsecond
    @test collect(r[:td_std]) == [Microsecond(2000)]
    @test_throws PolarsError select(_durations([1000, 5000, 3000]), var(col("td")))

    days = _durations(86_400_000_000 .* [1, 2, 4])
    @test collect(select(days, std(col("td")))[:td]) == [Microsecond(131_978_180_014)]
    @test_throws PolarsError select(days, var(col("td")))
end

# py-polars: datatypes/test_duration.py::test_series_duration_div_multiply
@testset "Duration times and divided by an integer" begin
    df = select(_durations([3_600_000_000]), col("td"), alias(lit(24), "o"))
    for other in (lit(24), col("o"))
        r = select(df, alias(col("td") * other, "a"), alias(other * col("td"), "b"), alias(col("td") / other, "c"))
        @test collect(r[:a]) == [Microsecond(Day(1))]
        @test collect(r[:b]) == [Microsecond(Day(1))]
        @test collect(r[:c]) == [Microsecond(Second(150))]
    end
end

# py-polars: datatypes/test_duration.py::test_series_duration_units
@testset "duration() from an integer column, per unit" begin
    df = DataFrame((; x = [0, 1, 2, 3]))
    for (unit, P) in (
            (:weeks, Week), (:days, Day), (:hours, Hour), (:minutes, Minute),
            (:milliseconds, Millisecond), (:microseconds, Microsecond),
        )
        r = select(df, alias(duration(; (unit => col("x"),)...), "x"))
        @test eltype(r[:x]) == Microsecond
        @test collect(r[:x]) == [Microsecond(P(i)) for i in 0:3]
    end
end

# py-polars: datatypes/test_duration.py::test_comparison_with_string_raises_9461,
# ::test_duration_invalid_cast_22258
@testset "Duration compared with a String, and duration() of a list" begin
    df = _durations([7_200_000_000])
    @test_throws PolarsError filter(df, col("td") > "1h")
    # upstream passes a Python list; a Julia Vector is a column here, so implode it into a list
    @test_throws PolarsError select(
        DataFrame((; x = [1, 2, 3, 4])), duration(; days = implode(col("x")))
    )
end

_NS_PER = (
    weeks = 604_800.0e9, days = 86400.0e9, hours = 3600.0e9, minutes = 60.0e9, seconds = 1.0e9,
    milliseconds = 1.0e6, microseconds = 1.0e3, nanoseconds = 1.0,
)

# py-polars: datatypes/test_duration.py::test_duration_float_types_11625
@testset "duration() from a fractional literal" begin
    df = DataFrame((; x = [1]))
    for (tu, scale) in ((:ns, 1), (:us, 1000), (:ms, 1_000_000), (nothing, 1000)),
            unit in (:weeks, :days, :hours, :minutes, :seconds, :milliseconds, :microseconds),
            v in (0.5, 0.0625, 0.00390625, 0.000244140625)

        kw = tu === nothing ? (;) : (; time_unit = tu)
        r = select(df, alias(Dt.total_nanoseconds(duration(; (unit => v,)..., kw...)), "a"))
        # upstream compares Durations in the coarser of the two units, so truncate the expectation
        @test only(r[:a]) == trunc(Int64, v * _NS_PER[unit]) ÷ scale * scale
    end
end

# py-polars: datatypes/test_duration.py::test_duration_float_types_series_11625
@testset "duration() from a numeric column" begin
    for T in (Float32, Float64, Int64), (tu, scale) in ((:ns, 1), (:us, 1000), (:ms, 1_000_000), (nothing, 1000)),
            unit in keys(_NS_PER)

        values = T <: Integer ? T[0, 1, -3, 1000] : T[0, 1.5, -2.25, 1000]
        _NS_PER[unit] < scale && (values = T.(round.(values ./ scale) .* scale))
        kw = tu === nothing ? (;) : (; time_unit = tu)
        r = select(
            DataFrame((; a = values)),
            alias(Dt.total_nanoseconds(duration(; (unit => col("a"),)..., kw...)), "a"),
        )
        @test collect(r[:a]) == [trunc(Int64, Float64(v) * _NS_PER[unit] / scale) * scale for v in values]
    end
end

# py-polars: datatypes/test_duration.py::test_duration_total_units_fractional
@testset "Dt.total_*(fractional = true) of duration() columns and literals" begin
    values = Int64[0, 1, -5, 123_456_789]
    df = DataFrame((; a = values))
    totals = (
        (Dt.total_days, :days), (Dt.total_hours, :hours), (Dt.total_minutes, :minutes),
        (Dt.total_seconds, :seconds), (Dt.total_milliseconds, :milliseconds),
        (Dt.total_microseconds, :microseconds), (Dt.total_nanoseconds, :nanoseconds),
    )
    for (tu, unit) in ((nothing, :microseconds), (:ns, :nanoseconds), (:us, :microseconds), (:ms, :milliseconds)),
            (total, out_unit) in totals

        kw = tu === nothing ? (;) : (; time_unit = tu)
        expected = values .* _NS_PER[unit] ./ _NS_PER[out_unit]
        r = select(df, alias(total(duration(; (unit => col("a"),)..., kw...); fractional = true), "a"))
        @test collect(r[:a]) ≈ expected
        s = select(df, alias(total(duration(; (unit => values[2],)..., kw...); fractional = true), "a"))
        @test collect(s[:a]) ≈ expected[2:2]
    end
end

# py-polars: datatypes/test_duration.py::test_scalar_i64_overflow
@testset "duration() of an integer that doesn't fit Int64" begin
    # 2^64 and -2^63-1 need a 128-bit literal, which lit doesn't build
    @test_throws PolarsError select(DataFrame((; x = [1])), duration(; nanoseconds = UInt64(2)^63))
end

@testset "Dt.total_*(fractional = true): null, empty and wrong dtype" begin
    df = select(DataFrame((; n = [missing, 90_000_000])), alias(cast(col("n"), Dates.Microsecond), "d"))
    for (total, expected) in ((Dt.total_hours, 0.025), (Dt.total_minutes, 1.5))
        e = total(col("d"); fractional = true)
        @test approx_or_missing(collect(select(df, e)["d"]), [missing, expected])
        @test isempty(collect(select(filter(df, lit(false)), e)["d"]))
        @test_throws PolarsError select(DataFrame((; d = [1])), e)
    end
end
