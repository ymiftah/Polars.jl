@testset "Dt.millisecond / Dt.microsecond / Dt.nanosecond: genuine sub-millisecond precision (py-polars test_temporal.py's nanosecond fixture)" begin
    # `Dates.DateTime` literals only carry millisecond precision, so the round-number fixture
    # above (123ms -> 123_000us -> 123_000_000ns) can't distinguish a correct scaling
    # implementation from one that's merely consistent at multiples of 1000. Upstream's own
    # fixture uses genuine microsecond-level values (555555, 986754, 123456), so this builds the
    # same precision here via an Int64-nanoseconds-since-epoch `cast_datetime(...; time_unit=:ns)`
    # instead, bypassing `DateTime`'s ms cap -- `datetime(2000, 1, 1, 1, 1, 1, 555555)` from
    # upstream's `test_data`, at whole-second boundaries so the microsecond count *is* the entire
    # sub-second part (matching upstream's `v.microsecond` semantics exactly, not an addition to
    # a nonzero millisecond).
    whole_seconds = [
        DateTime(2000, 1, 1, 1, 1, 1), DateTime(2024, 3, 15, 14, 30, 45),
    ]
    sub_second_us = [555555, 986754] # upstream's own values (test_temporal.py ~line 320)
    epoch = DateTime(1970, 1, 1)
    ns_since_epoch = [
        Dates.value(s - epoch) * 1_000_000 + us * 1000 for
            (s, us) in zip(whole_seconds, sub_second_us)
    ]
    df = DataFrame((; ns = ns_since_epoch))
    r = select(df, alias(cast_datetime(col("ns"); time_unit = :ns), "dtm"))
    r2 = select(
        r, alias(Dt.millisecond(col("dtm")), "ms"), alias(Dt.microsecond(col("dtm")), "us"),
        alias(Dt.nanosecond(col("dtm")), "ns")
    )
    @test collect(r2[:us]) == sub_second_us
    @test collect(r2[:ms]) == [us ÷ 1000 for us in sub_second_us] # upstream: v.microsecond // 1000
    @test collect(r2[:ns]) == [us * 1000 for us in sub_second_us] # upstream: v.microsecond * 1000
end

@testset "Dt.timestamp / Dt.epoch (py-polars test_epoch_matches_timestamp)" begin
    df = DataFrame((; dt = [DateTime(2001, 1, 1), DateTime(2001, 2, 1, 10, 8, 9)]))

    for time_unit in (:ns, :us, :ms)
        r_ts = select(df, alias(Dt.timestamp(col("dt"); time_unit), "ts"))
        r_ep = select(df, alias(Dt.epoch(col("dt"), time_unit), "ep"))
        @test collect(r_ts[:ts]) == collect(r_ep[:ep])
    end

    # default time_unit is :us for both
    r_ts_default = select(df, alias(Dt.timestamp(col("dt")), "ts"))
    r_ts_us = select(df, alias(Dt.timestamp(col("dt"); time_unit = :us), "ts"))
    @test collect(r_ts_default[:ts]) == collect(r_ts_us[:ts])

    r_ep_default = select(df, alias(Dt.epoch(col("dt")), "ep"))
    @test collect(r_ep_default[:ep]) == collect(r_ts_us[:ts])

    # epoch(:s) == timestamp(:ms) floor-divided by 1000; epoch(:d) additionally casts to Int32
    r_s = select(df, alias(Dt.epoch(col("dt"), :s), "ep"))
    r_ms = select(df, alias(Dt.timestamp(col("dt"); time_unit = :ms), "ts"))
    @test collect(r_s[:ep]) == collect(r_ms[:ts]) .÷ 1000

    r_d = select(df, alias(Dt.epoch(col("dt"), :d), "ep"))
    @test collect(r_d[:ep]) == Int32.(collect(r_ms[:ts]) .÷ (1000 * 3600 * 24))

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

    # null propagation
    ks = kitchen_sink_df()
    r_null = select(ks, alias(Dt.timestamp(col("datetime")), "ts"), alias(Dt.epoch(col("datetime")), "ep"))
    @test ismissing(collect(r_null[:ts])[3])
    @test ismissing(collect(r_null[:ep])[3])
end

@testset "Dt.month_start / Dt.month_end unavailable in this build (needs the month_start/month_end Cargo features)" begin
    df = DataFrame((; d = [Date(2024, 3, 15)]))
    @test_throws ErrorException Dt.month_start(col("d"))
    @test_throws ErrorException Dt.month_end(col("d"))
end

@testset "Dt.to_string: upstream's current name for Dt.strftime, same underlying binding (py-polars datatypes/test_temporal.py::test_temporal_to_string_iso_default, test_temporal_to_string_error, test_to_string_invalid_format, test_tz_aware_to_string)" begin
    dt_df = DataFrame((; dt = [DateTime(2024, 1, 15, 9, 30, 45)]))
    d_df = DataFrame((; d = [Date(2024, 1, 15), Date(2024, 6, 30)]))
    t_df = DataFrame((; t = [Time(10, 30, 15)]))

    # Datetime
    r_dt = select(dt_df, alias(Dt.to_string(col("dt"), "%Y-%m-%d %H:%M:%S"), "s"))
    @test r_dt[:s][1] == "2024-01-15 09:30:45"

    # Date
    r_d = select(d_df, alias(Dt.to_string(col("d"), "%Y/%m/%d"), "s"))
    @test r_d[:s] == ["2024/01/15", "2024/06/30"]

    # Time
    r_t = select(t_df, alias(Dt.to_string(col("t"), "%H:%M:%S"), "s"))
    @test r_t[:s][1] == "10:30:15"

    # a non-ASCII format string exercises the `ncodeunits`-not-`length` string-marshalling
    # convention: the literal characters in the format string pass through untouched, on both
    # sides of a chrono specifier
    r_unicode = select(d_df, alias(Dt.to_string(col("d"), "jour: %d héllo"), "s"))
    @test r_unicode[:s] == ["jour: 15 héllo", "jour: 30 héllo"]

    # agrees with Dt.strftime, since upstream defines strftime in terms of to_string -- confirmed
    # live against upstream's own Python source (`py-polars/src/polars/expr/datetime.py`):
    # `strftime` literally calls `self._pyexpr.dt_to_string(format)`, the same binding `to_string`
    # calls, so this package's shared `polars_expr_dt_strftime` binding for both is not a
    # simplification, it is exactly upstream's own architecture.
    r_strftime = select(dt_df, alias(Dt.strftime(col("dt"), "%Y-%m-%d %H:%M:%S"), "s"))
    @test r_dt[:s] == r_strftime[:s]

    # curried pipe form
    r_curry = select(d_df, alias(col("d") |> Dt.to_string("%Y/%m/%d"), "s"))
    @test r_curry[:s] == r_d[:s]

    # nulls propagate
    ks = kitchen_sink_df()
    r_null = select(ks, alias(Dt.to_string(col("date"), "%Y-%m-%d"), "s"))
    @test isequal(r_null[:s], ["2024-01-01", "2024-01-02", "2024-01-03", missing])

    # test_temporal_to_string_iso_default: the special sentinel format strings "iso"/"iso:strict"
    # are not chrono format strings -- they're recognized by name inside the same Rust dispatch and
    # pass straight through this package's binding unmodified
    dfdtm = DataFrame((; dtm = [DateTime(1980, 8, 10, 0, 10, 20), DateTime(2010, 10, 20, 8, 25, 35)]))
    r_iso = select(dfdtm, alias(Dt.to_string(col("dtm"), "iso"), "s"))
    r_iso_strict = select(dfdtm, alias(Dt.to_string(col("dtm"), "iso:strict"), "s"))
    @test r_iso[:s][1] == "1980-08-10 00:10:20.000000" # a DateTime column is :us
    @test r_iso_strict[:s][1] == "1980-08-10T00:10:20.000000" # only the date/time separator differs
    @test occursin(" ", r_iso[:s][1]) && !occursin("T", r_iso[:s][1])
    @test occursin("T", r_iso_strict[:s][1])

    r_diso = select(d_df, alias(Dt.to_string(col("d"), "iso"), "s"))
    @test r_diso[:s] == ["2024-01-15", "2024-06-30"]

    # test_temporal_to_string_iso_default's "polars" format string (`td.dt.to_string("polars")`),
    # for a component-built Duration column (this package has no literal `timedelta` constructor,
    # so built via `duration`, this batch's other function under test)
    lfd = select(
        lazy(DataFrame((; x = [1]))),
        alias(
            duration(;
                days = [-1, 13, 0], seconds = [-42, 0, 0], hours = [0, 14, 0], microseconds = [0, 1001, 0],
            ), "td",
        ),
    )
    dfdur = collect(lfd)
    r_pl = select(dfdur, alias(Dt.to_string(col("td"), "polars"), "s"))
    @test r_pl[:s] == ["-1d -42s", "13d 14h 1001µs", "0µs"]
    r_iso_td = select(dfdur, alias(Dt.to_string(col("td"), "iso"), "s"))
    @test r_iso_td[:s] == ["-P1DT42S", "P13DT14H0.001001S", "PT0S"]

    # test_temporal_to_string_error: "polars" is not a valid to_string format for a non-Duration
    # dtype
    @test_throws PolarsError select(d_df, alias(Dt.to_string(col("d"), "polars"), "s"))

    # test_to_string_invalid_format: formatting a timezone-naive Datetime with a tz-dependent
    # chrono specifier (`%z`) raises cleanly
    @test_throws PolarsError select(dt_df, alias(Dt.to_string(col("dt"), "%z"), "s"))

    # this package's `to_string`/`strftime` require an explicit format argument -- there is no
    # zero-argument overload defaulting to `"iso"` the way upstream's `format: str | None = None`
    # does (Step 8 API divergence: not fixed here, a small independent addition)
    @test_throws MethodError Dt.to_string(col("d"))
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

@testset "Dt.combine (py-polars test_date_time_combine)" begin
    df = DataFrame(
        (;
            dtm = [DateTime(2022, 12, 31, 10, 30, 45), DateTime(2023, 7, 5, 23, 59, 59)],
            dt = [Date(2022, 10, 10), Date(2022, 7, 5)],
            tm = [Time(1, 2, 3, 456), Time(7, 8, 9, 101)],
        )
    )
    r = select(
        df, alias(Dt.combine(col("dtm"), col("tm")), "d1"), # time component overwritten by tm
        alias(Dt.combine(col("dt"), col("tm")), "d2"), # date + time combined as-is
        alias(Dt.combine(col("dt"), lit(Time(4, 5, 6))), "d3") # date + a literal time
    )

    # curried form + explicit time_unit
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
