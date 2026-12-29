using TimeZones

@testset "Dt.timestamp / Dt.epoch (py-polars test_epoch_matches_timestamp)" begin
    df = DataFrame((; dt = [DateTime(2001, 1, 1), DateTime(2001, 2, 1, 10, 8, 9)]))

    # default time_unit is :us for both
    r_ts_default = select(df, alias(Dt.timestamp(col("dt")), "ts"))
    r_ts_us = select(df, alias(Dt.timestamp(col("dt"); time_unit = :us), "ts"))
    @test collect(r_ts_default[:ts]) == collect(r_ts_us[:ts])

    r_ep_default = select(df, alias(Dt.epoch(col("dt")), "ep"))
    @test collect(r_ep_default[:ep]) == collect(r_ts_us[:ts])

    r_ms = select(df, alias(Dt.timestamp(col("dt"); time_unit = :ms), "ts"))

    # negative (pre-1970) timestamps must floor, not truncate, towards -Inf -- the reason
    # Dt.epoch uses floor_div internally rather than plain division
    df_pre1970 = DataFrame((; dt = [DateTime(1969, 12, 31, 23, 59, 59)]))
    r_pre = select(df_pre1970, alias(Dt.epoch(col("dt"), :s), "s"), alias(Dt.epoch(col("dt"), :d), "d"))
    @test collect(r_pre[:s]) == [-1]
    @test collect(r_pre[:d]) == Int32[-1]

    @test_throws ErrorException Dt.timestamp(col("dt"); time_unit = :bogus)
    @test_throws ErrorException Dt.epoch(col("dt"), :bogus)

    # curried forms for |> pipelines
    r_curried = select(df, alias(col("dt") |> Dt.timestamp(time_unit = :ms), "ts"))
    @test collect(r_curried[:ts]) == collect(r_ms[:ts])
end

# py-polars: operations/namespaces/temporal/test_month_start_end.py
@testset "Dt.month_start / Dt.month_end" begin
    out(f, values) = collect(select(DataFrame((; t = values)), f(col("t")))["t"])
    times = [DateTime(2022, 3, 15, 3), DateTime(2022, 3, 15, 3, 2, 1, 123), DateTime(2022, 3, 1), DateTime(2022, 3, 31), missing]
    starts = [DateTime(2022, 3, 1, 3), DateTime(2022, 3, 1, 3, 2, 1, 123), DateTime(2022, 3, 1), DateTime(2022, 3, 1), missing]
    ends = [DateTime(2022, 3, 31, 3), DateTime(2022, 3, 31, 3, 2, 1, 123), DateTime(2022, 3, 31), DateTime(2022, 3, 31), missing]
    @test isequal(out(Dt.month_start, times), starts) && isequal(out(Dt.month_end, times), ends)
    for time_unit in (:ms, :ns)
        in_unit(f) = t -> f(cast_datetime(t; time_unit))
        @test isequal(out(in_unit(Dt.month_start), times), starts) && isequal(out(in_unit(Dt.month_end), times), ends)
    end
    dates = [Date(2024, 2, 15), Date(2022, 3, 31)]
    @test out(Dt.month_start, dates) == [Date(2024, 2, 1), Date(2022, 3, 1)]
    @test out(Dt.month_end, dates) == [Date(2024, 2, 29), Date(2022, 3, 31)]
    @test_throws PolarsError out(Dt.month_start, [Time(1, 2, 3)])
    @test_throws PolarsError out(Dt.month_end, [Time(1, 2, 3)])

    # ::test_month_end_ambiguous_start_24646, ::test_month_end_non_existent_start_24646
    for (zone, day, last) in (
            (tz"Pacific/Chatham", DateTime(1987, 3, 3, 2, 45), DateTime(1987, 3, 31, 2, 45)),
            (tz"America/Havana", DateTime(1990, 4, 2, 0, 30), DateTime(1990, 4, 30, 0, 30)),
        )
        @test_throws PolarsError out(Dt.month_start, [ZonedDateTime(day, zone)])
        @test out(Dt.month_end, [ZonedDateTime(day, zone)]) == [ZonedDateTime(last, zone)]
    end
end

@testset "Dt.to_string: a Time, a non-ASCII format, the curried form and a format of the wrong kind" begin
    dt_df = DataFrame((; dt = [DateTime(2024, 1, 15, 9, 30, 45)]))
    d_df = DataFrame((; d = [Date(2024, 1, 15), Date(2024, 6, 30)]))
    t_df = DataFrame((; t = [Time(10, 30, 15)]))

    r_t = select(t_df, alias(Dt.to_string(col("t"), "%H:%M:%S"), "s"))
    @test r_t[:s][1] == "10:30:15"

    # a non-ASCII format string exercises the `ncodeunits`-not-`length` string-marshalling
    # convention: the literal characters in the format string pass through untouched, on both
    # sides of a chrono specifier
    r_unicode = select(d_df, alias(Dt.to_string(col("d"), "jour: %d héllo"), "s"))
    @test r_unicode[:s] == ["jour: 15 héllo", "jour: 30 héllo"]

    # curried pipe form
    r_curry = select(d_df, alias(col("d") |> Dt.to_string("%Y/%m/%d"), "s"))
    @test r_curry[:s] == ["2024/01/15", "2024/06/30"]

    # formatting a timezone-naive Datetime with a tz-dependent chrono specifier (`%z`) raises cleanly
    @test_throws PolarsError select(dt_df, alias(Dt.to_string(col("dt"), "%z"), "s"))
end

@testset "Dt.datetime (py-polars test_dt_datetime_deprecated)" begin
    # Deprecated upstream in favor of `replace_time_zone(expr, nothing)`, which it is exactly
    # equivalent to: strips a time-zone label back to naive, keeping the *wall-clock* value.
    df = DataFrame((; d = [DateTime(2022, 1, 1, 23)]))
    tz_col = Dt.replace_time_zone(col("d"), "Asia/Kathmandu")
    r = select(df, alias(Dt.datetime(tz_col), "stripped"))
    @test collect(r[:stripped]) == [DateTime(2022, 1, 1, 23)]
    @test eltype(collect(r[:stripped])) == DateTime # naive again, not a ZonedDateTime

    # on an already-naive column it's an identity op
    r_naive = select(df, alias(Dt.datetime(col("d")), "same"))
    @test collect(r_naive[:same]) == df[:d]
end

@testset "Dt.cast_time_unit / Dt.with_time_unit (Group 4 gap closure)" begin
    # `cast_time_unit` rescales the underlying integer; `with_time_unit` only relabels it. A
    # `Vector{DateTime}`-built column is `:us`, so relabeling as `:ms` without rescaling reads the
    # raw microsecond count back out as if it were a millisecond count -- 1000x too large.
    df = DataFrame((; d = [DateTime(2024, 1, 15, 10, 0, 0, 123)]))

    r_ts_ms = select(df, alias(Dt.timestamp(col("d"); time_unit = :ms), "ts"))
    r_cast = select(
        df, alias(Dt.timestamp(Dt.cast_time_unit(col("d"); time_unit = :ms); time_unit = :ms), "ts")
    )
    @test collect(r_cast[:ts]) == collect(r_ts_ms[:ts])

    r_with = select(
        df, alias(Dt.timestamp(Dt.with_time_unit(col("d"); time_unit = :ms); time_unit = :ms), "ts")
    )
    r_ts_us = select(df, alias(Dt.timestamp(col("d"); time_unit = :us), "ts"))
    @test collect(r_with[:ts]) == collect(r_ts_us[:ts]) # relabeled raw us count read back as if ms

    @test_throws ErrorException Dt.cast_time_unit(col("d"); time_unit = :bogus)
    @test_throws ErrorException Dt.with_time_unit(col("d"); time_unit = :bogus)

    # curried forms
    r_cast_curried = select(df, alias(col("d") |> Dt.cast_time_unit(time_unit = :ms), "d"))
    r_cast_direct = select(df, alias(Dt.cast_time_unit(col("d"); time_unit = :ms), "d"))
    @test collect(r_cast_curried[:d]) == collect(r_cast_direct[:d])
end

@testset "Dt.combine: curried form and time_unit (py-polars test_date_time_combine)" begin
    df = DataFrame((; dtm = [DateTime(2022, 12, 31, 10, 30, 45)], tm = [Time(1, 2, 3, 456)]))
    r = select(df, alias(Dt.combine(col("dtm"), col("tm")), "d1"))

    r_curried = select(df, alias(col("dtm") |> Dt.combine(col("tm")), "d1"))
    @test collect(r_curried[:d1]) == collect(r[:d1])
    r_ns = select(df, alias(Dt.combine(col("dtm"), col("tm"); time_unit = :ns), "d1"))
    @test collect(r_ns[:d1]) == collect(r[:d1])
end

@testset "Dt.combine on a Time-typed column raises cleanly (py-polars test_combine_unsupported_types)" begin
    df = DataFrame((; t = [Time(1, 2)]))
    @test_throws PolarsError collect(select(df, alias(Dt.combine(col("t"), lit(Time(3, 4))), "x")))
end

@testset "Dt.replace invalid components raise cleanly (py-polars test_replace_date_invalid_components / test_replace_datetime_invalid_date_components / test_replace_datetime_invalid_time_components)" begin
    # a load-bearing check per CLAUDE.md/pypolars-test-parity: these are process-abort hazards,
    # not routine input validation, until proven otherwise -- each must raise `PolarsError`
    # cleanly rather than crash the process.
    df_date = DataFrame((; a = [Date(2025, 1, 1)]))
    @test_throws PolarsError collect(select(df_date, alias(Dt.replace(col("a"); month = 13), "x")))
    @test_throws PolarsError collect(select(df_date, alias(Dt.replace(col("a"); day = 32), "x")))

    df_dt = DataFrame((; a = [DateTime(2025, 1, 1)]))
    @test_throws PolarsError collect(select(df_dt, alias(Dt.replace(col("a"); month = 13), "x")))
    @test_throws PolarsError collect(select(df_dt, alias(Dt.replace(col("a"); day = 32), "x")))
    @test_throws PolarsError collect(select(df_dt, alias(Dt.replace(col("a"); hour = 25), "x")))
    @test_throws PolarsError collect(select(df_dt, alias(Dt.replace(col("a"); minute = 61), "x")))
    @test_throws PolarsError collect(select(df_dt, alias(Dt.replace(col("a"); second = 61), "x")))
    @test_throws PolarsError collect(select(df_dt, alias(Dt.replace(col("a"); microsecond = 2_000_000), "x")))
end

@testset "Dt.replace: a replaced year outside the :ns range raises rather than crashing" begin
    # Not in upstream, whose own equivalent fixture runs at `:us` resolution, well inside range.
    # Replacing to a year far outside `:ns`'s ~1678-2262 window hits an internal `unwrap()` panic in polars-time's own `replace`
    # kernel -- caught by `guard_error`'s `catch_unwind` as a clean `PolarsError`, not a process
    # abort, which is the FFI panic-safety contract this test exists to pin down.
    df = DataFrame((; a = [DateTime(2001, 2, 2)]))
    in_ns = Dt.cast_time_unit(col("a"); time_unit = :ns)
    @test_throws PolarsError select(df, alias(Dt.replace(in_ns; year = 9), "x"))
    @test select(df, alias(Dt.replace(col("a"); year = 9), "x"))[:x][1] == DateTime(9, 2, 2)
end

@testset "Reading a Datetime rounds down to a millisecond, never into the next day" begin
    # 2023-12-31T23:59:59.9996, 1969-12-31T23:59:59.9996, exactly 1970, and 1.0006 s before it
    df = DataFrame((; n = [1_704_067_199_999_600, -400, 0, -1_000_600, missing]))
    expected = [
        DateTime(2023, 12, 31, 23, 59, 59, 999), DateTime(1969, 12, 31, 23, 59, 59, 999),
        DateTime(1970), DateTime(1969, 12, 31, 23, 59, 58, 999), missing,
    ]
    for (unit, scale) in ((:us, 1), (:ns, 1000))
        t = select(df, alias(cast_datetime(col("n") * scale; time_unit = unit), "t"))
        @test isequal(collect(t[:t]), expected)
        @test isequal([t[:t][i] for i in 1:5], expected)
        @test isequal(collect(select(t, Dt.year(col("t")))[1]), [2023, 1969, 1970, 1969, missing])
        @test isequal(collect(select(t, implode(col("t")))[1])[1], expected)
    end
end
