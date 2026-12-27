# Ports of py-polars' operations/namespaces/temporal tests (datetime accessors, rounding, offsets,
# replace, and string parsing).
using TimeZones

_dt_one() = DataFrame((; a = [1]))
# The first column of `exprs` selected from `df`.
_dt_values(df, expr) = collect(select(df, expr)[1])
_dt_eval(expr) = _dt_values(_dt_one(), expr)
# `values` as column "d", in the given resolution and time zone.
_dt_column(values; time_unit = :us, time_zone = nothing) = select(
    DataFrame((; d = values)),
    Dt.replace_time_zone(Dt.cast_time_unit(col("d"); time_unit), time_zone),
)
_dt_int(expr) = cast(expr, Int64)

# py-polars: operations/namespaces/temporal/test_datetime.py::test_dt_to_string,
# ::test_dt_extract_datetime_component
@testset "Dt component extraction and to_string of a Date column" begin
    df = select(DataFrame((; d = Int32[8401, 10000, 20000, 30000])), cast(col("d"), Date))
    iso = ["1993-01-01", "1997-05-19", "2024-10-04", "2052-02-20"]
    @test _dt_values(df, Dt.to_string(col("d"), "%F")) == iso
    @test _dt_values(df, Dt.strftime(col("d"), "%F")) == iso
    for (accessor, T, expected) in (
            (Dt.millennium, Int32, [2, 2, 3, 3]),
            (Dt.century, Int32, [20, 20, 21, 21]),
            (Dt.year, Int32, [1993, 1997, 2024, 2052]),
            (Dt.iso_year, Int32, [1992, 1997, 2024, 2052]),
            (Dt.quarter, Int8, [1, 2, 4, 1]),
            (Dt.month, Int8, [1, 5, 10, 2]),
            (Dt.week, Int8, [53, 21, 40, 8]),
            (Dt.day, Int8, [1, 19, 4, 20]),
            (Dt.weekday, Int8, [5, 1, 5, 2]),
            (Dt.ordinal_day, Int16, [1, 139, 278, 51]),
        )
        out = select(df, accessor(col("d")))
        @test eltype(out[1]) == T
        @test collect(out[1]) == expected
        for tz in ("Asia/Kathmandu", nothing)
            zoned = Dt.replace_time_zone(cast_datetime(col("d")), tz)
            @test _dt_values(df, accessor(zoned)) == expected
        end
    end
end

_dt_strings() = DataFrame((; s = ["2020-01-01 00:00:00.000000000", "2020-02-02 03:20:10.987654321"]))
_dt_parsed() = Strings.to_datetime(col("s"); format = "%Y-%m-%d %H:%M:%S.%9f", time_unit = :ns)

# py-polars: operations/namespaces/temporal/test_datetime.py::test_strptime_extract_times,
# ::test_strptime_epoch, ::test_strptime_fractional_seconds
@testset "Dt time components and epoch of parsed nanosecond strings" begin
    df = _dt_strings()
    for (accessor, T, expected) in (
            (Dt.hour, Int8, [0, 3]), (Dt.minute, Int8, [0, 20]), (Dt.second, Int8, [0, 10]),
            (Dt.millisecond, Int32, [0, 987]), (Dt.microsecond, Int32, [0, 987654]),
            (Dt.nanosecond, Int32, [0, 987654321]),
        )
        out = select(df, accessor(_dt_parsed()))
        @test eltype(out[1]) == T
        @test collect(out[1]) == expected
    end
    for (unit, T, expected) in (
            (:d, Int32, [18262, 18294]), (:s, Int64, [1_577_836_800, 1_580_613_610]),
            (:ms, Int64, [1_577_836_800_000, 1_580_613_610_987]),
        )
        out = select(df, Dt.epoch(_dt_parsed(), unit))
        @test eltype(out[1]) == T
        @test collect(out[1]) == expected
    end
    # no `fractional` keyword on Dt.second: the same value from second + nanosecond
    seconds = Dt.second(_dt_parsed()) + Dt.nanosecond(_dt_parsed()) / 1.0e9
    @test _dt_values(df, seconds) ≈ [0.0, 10.987654321]
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_dt_date_and_time,
# ::test_dt_replace_time_zone_none, ::test_local_time_before_epoch
@testset "Dt.date, Dt.time and removing a time zone" begin
    df = DataFrame((; d = [DateTime(2022, 1, 1, 23)]))
    for tz in (nothing, "Asia/Kathmandu")
        zoned = Dt.replace_time_zone(col("d"), tz)
        @test _dt_values(df, Dt.date(zoned)) == [Date(2022, 1, 1)]
        @test _dt_values(df, Dt.time(zoned)) == [Time(23)]
        for (tu, per_second) in ((:ms, 10^3), (:us, 10^6), (:ns, 10^9))
            naive = Dt.replace_time_zone(Dt.replace_time_zone(Dt.cast_time_unit(col("d"); time_unit = tu), tz), nothing)
            out = select(df, naive)
            @test eltype(out[1]) == DateTime
            @test out[1][1] == DateTime(2022, 1, 1, 23)
            @test _dt_values(df, _dt_int(naive)) == [1_641_078_000 * per_second]
        end
    end
    before = DataFrame((; d = [DateTime(1969, 7, 21, 2, 56, 2, 123)]))
    for tu in (:ms, :us, :ns)
        @test _dt_values(before, Dt.time(Dt.cast_time_unit(col("d"); time_unit = tu))) == [Time(2, 56, 2, 123)]
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_offset_by_invalid_duration,
# ::test_offset_by_invalid_duration_unary_ops, ::test_offset_by_missing_or_invalid_unit,
# ::test_offset_by_missing_unit_in_expr, ::test_round_invalid_duration
@testset "invalid duration strings raise" begin
    df = DataFrame((; d = [DateTime(2022, 3, 20, 5, 7), DateTime(2022, 3, 20, 5, 7)], by = ["1d", "1d2"]))
    for bad in (
            "?", "xx", "P1D", "~10d", "++1d", "+1d+1m+1s", "--1d", "-1d-1m-1s",
            "1", "1mo23d4", "-2d1", "12時30分45秒",
        )
        @test_throws PolarsError select(df, Dt.offset_by(col("d"), lit(bad)))
    end
    @test_throws PolarsError select(df, Dt.offset_by(col("d"), col("by")))
    @test_throws PolarsError select(df, Dt.round(col("d"), lit("P")))
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_dt_datetime_date_time_invalid,
# ::test_epoch_invalid
@testset "Dt.date, Dt.time and Dt.epoch of the wrong dtype raise" begin
    df = DataFrame((; t = [Time(23)], du = [Day(1)], da = [Date(2020, 1, 1)]))
    @test_throws PolarsError select(df, Dt.date(col("t")))
    @test_throws PolarsError select(df, Dt.date(col("du")))
    @test_throws PolarsError select(df, Dt.time(col("du")))
    @test_throws PolarsError select(df, Dt.time(col("da")))
    @test_throws PolarsError select(df, Dt.epoch(col("du")))
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_base_utc_offset,
# ::test_base_utc_offset_lazy_schema, ::test_base_utc_offset_invalid, ::test_dst_offset,
# ::test_dst_offset_lazy_schema, ::test_dst_offset_invalid
@testset "Dt.base_utc_offset and Dt.dst_offset of a datetime_range" begin
    apia = datetime_range(DateTime(2011, 12, 29), DateTime(2012, 1, 1); interval = "2d", time_zone = "Pacific/Apia")
    london = datetime_range(DateTime(2020, 10, 25), DateTime(2020, 10, 26); time_zone = "Europe/London")
    naive = datetime_range(DateTime(2020, 10, 25), DateTime(2020, 10, 26))
    for tu in (:ms, :us, :ns)
        out = _dt_eval(Dt.base_utc_offset(Dt.cast_time_unit(apia; time_unit = tu)))
        @test out == [Millisecond(Hour(-11)), Millisecond(Hour(13))]
        @test eltype(out) == Millisecond
        out = _dt_eval(Dt.dst_offset(Dt.cast_time_unit(london; time_unit = tu)))
        @test out == [Millisecond(Hour(1)), Millisecond(0)]
        @test eltype(out) == Millisecond
    end
    ts = select(_dt_one(), alias(london, "ts"))
    for offset in (Dt.base_utc_offset, Dt.dst_offset)
        schema = collect_schema(with_columns(lazy(ts), alias(offset(col("ts")), "offset")))
        @test nonmissingtype.(schema.types) == (ZonedDateTime, Millisecond)
        @test_throws PolarsError select(_dt_one(), offset(naive))
    end
end

_dt_hours(time_unit) = datetime_range(DateTime(2022, 1, 1), DateTime(2022, 1, 2); interval = "30m", time_unit)

# py-polars: operations/namespaces/temporal/test_datetime.py::test_truncate, ::test_round
@testset "Dt.truncate and Dt.round of a half-hourly range, per time unit" begin
    start, stop = DateTime(2022, 1, 1), DateTime(2022, 1, 2)
    for tu in (:ms, :us, :ns), every in ("1h", "1h0m0s")
        out = _dt_eval(Dt.truncate(_dt_hours(tu), lit(every)))
        @test out[1:4] == [start, start, start + Hour(1), start + Hour(1)]
        @test out[(end - 2):end] == [stop - Hour(1), stop - Hour(1), stop]
        out = _dt_eval(Dt.round(_dt_hours(tu), lit(every)))
        @test out[1:4] == [start, start + Hour(1), start + Hour(1), start + Hour(2)]
        @test out[(end - 2):end] == [stop - Hour(1), stop, stop]
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_truncate_negative,
# ::test_round_negative
@testset "truncate and round to a negative duration raise" begin
    df = DataFrame(
        (;
            date = [Date(1895, 5, 7), Date(1955, 11, 5)],
            datetime = [DateTime(1895, 5, 7), DateTime(1955, 11, 5)],
            duration = ["-1m", "1m"],
        )
    )
    for c in ("date", "datetime")
        @test_throws PolarsError select(df, Dt.truncate(col(c), lit("-1m")))
        @test_throws PolarsError select(df, Dt.truncate(col(c), col("duration")))
        @test_throws PolarsError select(df, Dt.round(col(c), lit("-1m")))
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_round_expr
@testset "Dt.round with a column of intervals" begin
    at = DateTime(2022, 4, 3, 13, 30, 32)
    df = DataFrame(
        (;
            date = [DateTime(2022, 11, 14), DateTime(2023, 10, 11), DateTime(2022, 3, 20, 5, 7, 18), at, missing, DateTime(2022, 12, 1)],
            every = ["1y", "1mo", "1m", "1m", "1mo", missing],
        )
    )
    out = select(
        df, alias(Dt.round(col("date"), col("every")), "all_expr"),
        alias(Dt.round(lit(at), col("every")), "date_lit"),
        alias(Dt.round(col("date"), lit("1d")), "every_lit"),
    )
    @test isequal(
        collect(out[:all_expr]),
        [DateTime(2023, 1, 1), DateTime(2023, 10, 1), DateTime(2022, 3, 20, 5, 7), DateTime(2022, 4, 3, 13, 31), missing, missing],
    )
    @test isequal(
        collect(out[:date_lit]),
        [DateTime(2022, 1, 1), DateTime(2022, 4, 1), DateTime(2022, 4, 3, 13, 31), DateTime(2022, 4, 3, 13, 31), DateTime(2022, 4, 1), missing],
    )
    @test isequal(
        collect(out[:every_lit]),
        [DateTime(2022, 11, 14), DateTime(2023, 10, 11), DateTime(2022, 3, 20), DateTime(2022, 4, 4), missing, DateTime(2022, 12, 1)],
    )
    @test _dt_eval(Dt.round(lit(DateTime(2022, 3, 20, 5, 7)), lit("1h"))) == [DateTime(2022, 3, 20, 5)]
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_cast_time_units
@testset "Dt.cast_time_unit rescales the physical values" begin
    df = DataFrame((; d = [DateTime(2001, 1, 1), DateTime(2001, 2, 1, 10, 8, 9)]))
    for (tu, scale) in ((:ms, 1), (:us, 10^3), (:ns, 10^6))
        @test _dt_values(df, _dt_int(Dt.cast_time_unit(col("d"); time_unit = tu))) ==
            [978_307_200_000, 981_022_089_000] .* scale
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_date_time_combine,
# ::test_combine_lazy_schema_datetime, ::test_combine_lazy_schema_date
@testset "Dt.combine with a time zone, and its lazy schema" begin
    df = DataFrame(
        (;
            dtm = [DateTime(2022, 12, 31, 10, 30, 45), DateTime(2023, 7, 5, 23, 59, 59)],
            dt = [Date(2022, 10, 10), Date(2022, 7, 5)],
            tm = [Time(1, 2, 3, 456), Time(7, 8, 9, 101)],
        )
    )
    z = with_columns(df, alias(Dt.replace_time_zone(col("dtm"), "Asia/Kathmandu"), "dtm"))
    out = select(
        z, alias(Dt.combine(col("dtm"), col("tm")), "d1"), alias(Dt.combine(col("dt"), col("tm")), "d2"),
        alias(Dt.combine(col("dt"), lit(Time(4, 5, 6))), "d3"),
    )
    @test collect(out[:d1]) == [
        ZonedDateTime(2022, 12, 31, 1, 2, 3, 456, tz"Asia/Kathmandu"),
        ZonedDateTime(2023, 7, 5, 7, 8, 9, 101, tz"Asia/Kathmandu"),
    ]
    @test collect(out[:d2]) == [DateTime(2022, 10, 10, 1, 2, 3, 456), DateTime(2022, 7, 5, 7, 8, 9, 101)]
    @test collect(out[:d3]) == [DateTime(2022, 10, 10, 4, 5, 6), DateTime(2022, 7, 5, 4, 5, 6)]
    @test Tables.schema(out).types == (ZonedDateTime, DateTime, DateTime)

    ts = DataFrame((; ts = [DateTime(2020, 1, 1)]))
    day = DataFrame((; ts = [Date(2020, 1, 1)]))
    # 2020-01-01T01:02:03 as naive, and as local time in Kathmandu (+05:45), in seconds since 1970
    for (tu, scale) in ((:ms, 10^3), (:us, 10^6), (:ns, 10^9))
        for (tz, T, seconds) in (("Asia/Kathmandu", ZonedDateTime, 1_577_819_823), (nothing, DateTime, 1_577_840_523))
            q = select(lazy(ts), Dt.combine(Dt.replace_time_zone(col("ts"), tz), lit(Time(1, 2, 3)); time_unit = tu))
            @test nonmissingtype.(collect_schema(q).types) == (T,)
            physical = _dt_values(collect(q), _dt_int(col("ts")))
            if tz === nothing
                @test physical == [seconds * scale]
            else
                # Broken (polars 0.55.2, not checked upstream): `combine` takes the UTC date of a
                # time-zone-aware Datetime, so 2020-01-01T00:00 in Kathmandu gives 2019-12-31.
                @test_broken physical == [seconds * scale]
            end
        end
        q = select(lazy(day), Dt.combine(col("ts"), lit(Time(1, 2, 3)); time_unit = tu))
        @test nonmissingtype.(collect_schema(q).types) == (DateTime,)
        @test _dt_values(collect(q), _dt_int(col("ts"))) == [1_577_840_523 * scale]
    end
end

_dt_yearly(tu, tz) = datetime_range(
    DateTime(1990, 1, 1), DateTime(2004, 1, 1); interval = "1y", time_unit = tu, time_zone = tz
)

# py-polars: operations/namespaces/temporal/test_datetime.py::test_iso_year, ::test_is_leap_year
@testset "Dt.iso_year and Dt.is_leap_year of yearly ranges" begin
    iso = [1990, 1991, 1992, 1992, 1993, 1994, 1996, 1997, 1998, 1998, 1999, 2001, 2002, 2003, 2004]
    leap = [y % 4 == 0 for y in 1990:2004]
    ranges = Any[_dt_yearly(tu, tz) for tu in (:ns, :us, :ms) for tz in (nothing, "CET")]
    push!(ranges, date_range(Date(1990, 1, 1), Date(2004, 1, 1); interval = "1y"))
    for r in ranges
        @test _dt_eval(Dt.iso_year(r)) == iso
        @test _dt_eval(Dt.is_leap_year(r)) == leap
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_offset_by,
# ::test_offset_by_crossing_dst, ::test_negative_offset_by_err_msg_8464,
# ::test_offset_by_truncate_sorted_flag, ::test_offset_by_saturating_8217_8474
@testset "Dt.offset_by: years, months, DST and month ends" begin
    df = select(_dt_one(), alias(datetime_range(DateTime(2000, 1, 1), DateTime(2020, 1, 1); interval = "1y"), "d"))
    out = select(df, alias(Dt.offset_by(col("d"), lit("1y")), "p"), alias(Dt.offset_by(col("d"), lit("-1y2mo")), "m"))
    @test all(==(1), _dt_values(out, Dt.day(col("p"))))
    @test all(==(1), _dt_values(out, Dt.day(col("m"))))
    @test collect(out[:m]) == [DateTime(y, 11, 1) for y in 1998:2018]

    dst = DataFrame((; d = [DateTime(2021, 11, 7)]))
    @test _dt_values(dst, Dt.offset_by(Dt.replace_time_zone(col("d"), "America/Chicago"), lit("1d"))) ==
        [ZonedDateTime(2021, 11, 8, tz"America/Chicago")]
    @test _dt_values(dst, Dt.offset_by(col("d"), lit("1d"))) == [DateTime(2021, 11, 8)]

    @test _dt_eval(Dt.offset_by(lit(DateTime(2022, 3, 30)), lit("-1mo"))) == [DateTime(2022, 2, 28)]

    two = DataFrame((; d = [DateTime(2001, 1, 1), DateTime(2001, 1, 2)]))
    @test _dt_values(two, Dt.offset_by(col("d"), lit("1d"))) == [DateTime(2001, 1, 2), DateTime(2001, 1, 3)]

    for (by, from, expected) in (
            ("1mo", Date(2018, 1, 31), Date(2018, 2, 28)),
            ("1y", Date(2024, 2, 29), Date(2025, 2, 28)),
            ("1y1mo", Date(2024, 1, 30), Date(2025, 2, 28)),
        )
        @test _dt_eval(Dt.offset_by(lit(from), lit(by))) == [expected]
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_offset_by_broadcasting
@testset "Dt.offset_by broadcasting either side" begin
    offsets = DataFrame((; offset = ["1d", "10d", "3d", missing]))
    at = lit(DateTime(2020, 10, 25))
    days = [Date(2020, 10, 26), Date(2020, 11, 4), Date(2020, 10, 28)]
    for e in (at, Dt.cast_time_unit(at; time_unit = :ms))
        @test isequal(_dt_values(offsets, Dt.offset_by(e, col("offset"))), [DateTime.(days); missing])
    end
    @test isequal(
        _dt_values(offsets, Dt.offset_by(Dt.replace_time_zone(at, "Europe/London"), col("offset"))),
        [ZonedDateTime.(DateTime.(days), tz"Europe/London"); missing],
    )
    @test isequal(_dt_values(offsets, Dt.offset_by(Dt.date(at), col("offset"))), [days; missing])
    @test isequal(
        _dt_values(offsets, Dt.offset_by(cast(lit(missing), DateTime), col("offset"))), fill(missing, 4)
    )

    df = DataFrame((; dt = [DateTime(2020, 10, 25), DateTime(2021, 1, 2), missing]))
    @test isequal(_dt_values(df, Dt.offset_by(col("dt"), lit("1mo3d"))), [DateTime(2020, 11, 28), DateTime(2021, 2, 5), missing])
    @test isequal(
        _dt_values(df, Dt.offset_by(Dt.cast_time_unit(col("dt"); time_unit = :ms), lit("1y1mo"))),
        [DateTime(2021, 11, 25), DateTime(2022, 2, 2), missing],
    )
    @test isequal(
        _dt_values(df, Dt.offset_by(Dt.replace_time_zone(col("dt"), "Europe/London"), lit("3d"))),
        [ZonedDateTime(2020, 10, 28, tz"Europe/London"), ZonedDateTime(2021, 1, 5, tz"Europe/London"), missing],
    )
    @test isequal(
        _dt_values(df, Dt.offset_by(Dt.date(col("dt")), lit("1y1mo1d"))),
        [Date(2021, 11, 26), Date(2022, 2, 3), missing],
    )
    @test _dt_values(df, Dt.offset_by(lit(DateTime(2021, 11, 26)), lit("1mo1d"))) == [DateTime(2021, 12, 27)]
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_offset_by_expressions
@testset "Dt.offset_by with a column of offsets" begin
    df = DataFrame(
        (;
            a = [DateTime(2020, 10, 25), DateTime(2021, 1, 2), missing, DateTime(2021, 1, 4), missing],
            b = ["1d", "10d", "3d", missing, missing],
        )
    )
    df = sort(df, "a")
    exprs = [
        alias(Dt.offset_by(col("a"), col("b")), "c"),
        alias(Dt.offset_by(Dt.cast_time_unit(col("a"); time_unit = :ms), col("b")), "d"),
        alias(Dt.offset_by(Dt.replace_time_zone(col("a"), "Europe/London"), col("b")), "e"),
        alias(Dt.offset_by(Dt.date(col("a")), col("b")), "f"),
    ]
    naive = [missing, missing, DateTime(2020, 10, 26), DateTime(2021, 1, 12), missing]
    expected = (;
        c = naive, d = naive,
        e = [x === missing ? missing : ZonedDateTime(x, tz"Europe/London") for x in naive],
        f = [x === missing ? missing : Date(x) for x in naive],
    )
    out = select(df, exprs...)
    for name in keys(expected)
        @test isequal(collect(out[name]), expected[name])
    end
    for i in 1:5
        row = select(slice(df, i - 1, 1), exprs...)
        for name in keys(expected)
            @test isequal(collect(row[name]), expected[name][i:i])
        end
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_year_empty_df, ::test_weekday
@testset "Dt.year of an empty column, Dt.weekday per time unit" begin
    out = select(DataFrame((; date = Date[])), Dt.year(col("date")))
    @test eltype(out[1]) == Int32
    @test isempty(out[1])
    friday = DataFrame((; d = [DateTime(2023, 2, 17)]))
    for tu in (:ms, :us, :ns)
        @test _dt_values(friday, Dt.weekday(Dt.cast_time_unit(col("d"); time_unit = tu))) == [5]
    end
    @test _dt_values(friday, Dt.weekday(cast(col("d"), Date))) == [5]
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_median, ::test_mean,
# ::test_datetime_mean_with_tu, ::test_datetime_median_with_tu, ::test_date_median_upcast,
# ::test_duration_mean_with_tu, ::test_duration_median_with_tu
@testset "mean and median of temporal columns" begin
    d1, d2, d4, far = Date(2022, 1, 1), Date(2022, 1, 2), Date(2022, 1, 4), Date(2024, 5, 15)
    at(d) = DateTime(d)
    ms(n) = Millisecond(Day(n))
    for (values, expected_mean, expected_median) in (
            (Missing[], missing, missing),
            ([missing, missing], missing, missing),
            ([d1], at(d1), at(d1)),
            ([d1, d2, d4], DateTime(2022, 1, 2, 8), at(d2)),
            ([d1, d2, far], DateTime(2022, 10, 16, 16), at(d2)),
            ([at(d1)], at(d1), at(d1)),
            (at.([d1, d2, Date(2022, 1, 3)]), at(d2), at(d2)),
            (at.([d1, d2, far]), DateTime(2022, 10, 16, 16), at(d2)),
            ([Day(1)], ms(1), ms(1)),
            (Day.([1, 2, 3]), ms(2), ms(2)),
            (Day.([1, 2, 15]), ms(6), ms(2)),
            ([Time(1)], Time(1), Time(1)),
            (Time.([1, 2, 3]), Time(2), Time(2)),
            (Time.([1, 2, 15]), Time(6), Time(2)),
        )
        out = select(DataFrame((; a = values)), alias(mean(col("a")), "mean"), alias(median(col("a")), "median"))
        @test isequal(collect(out[:mean]), [expected_mean])
        @test isequal(collect(out[:median]), [expected_median])
    end
    # upstream's `dtype = Duration` is overridden by the datetime values themselves
    for tu in (:ms, :us, :ns)
        for (values, avg, med) in (
                (Union{Missing, DateTime}[missing], missing, missing),
                (at.([d1, d2, far]), DateTime(2022, 10, 16, 16), at(d2)),
            )
            e = Dt.cast_time_unit(col("a"); time_unit = tu)
            df = DataFrame((; a = values))
            @test isequal(_dt_values(df, mean(e)), [avg])
            @test isequal(_dt_values(df, median(e)), [med])
        end
        for (values, avg, med) in (
                (Union{Missing, Int64}[missing], missing, missing),
                (86_400 .* [1, 2, 15], Second(Day(6)), Second(Day(2))),
            )
            scale = (ms = 10^3, us = 10^6, ns = 10^9)[tu]
            e = cast_duration(col("a") * scale; time_unit = tu)
            df = DataFrame((; a = values))
            @test isequal(_dt_values(df, mean(e)), [avg])
            @test isequal(_dt_values(df, median(e)), [med])
        end
    end
    median_date = select(DataFrame((; a = [d1, d2, far])), median(col("a")))
    @test eltype(median_date[:a]) == DateTime
    @test collect(median_date[:a]) == [at(d2)]
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_agg_mean_expr,
# ::test_agg_median_expr
@testset "mean and median of every temporal column at once" begin
    base = DataFrame((; a = [1, 2, 4]))
    day = 86_400
    seconds = cast(col("a"), Int64)
    jan(n) = DateTime(2023, 1, n)
    df = select(
        base,
        alias(cast(col("a") + 19357, Date), "date"), # 2023-01-01 is day 19358
        [
            alias(cast_datetime((col("a") + 19357) * (day * s); time_unit = u), "datetime_$u")
                for (u, s) in ((:ms, 10^3), (:us, 10^6), (:ns, 10^9))
        ]...,
        [
            alias(cast_duration(seconds * (day * s); time_unit = u), "duration_$u")
                for (u, s) in ((:ms, 10^3), (:us, 10^6), (:ns, 10^9))
        ]...,
        alias(cast(seconds * 3_600_000_000_000, Time), "time"),
    )
    for (agg, datetime_expected, seconds_expected, time_expected) in (
            (mean, DateTime(2023, 1, 2, 8), 2 * day + 8 * 3600, Time(2, 20)),
            (median, jan(2), 2 * day, Time(2)),
        )
        out = select(df, agg(col("*")))
        @test out[:date][1] == datetime_expected
        @test out[:time][1] == time_expected
        for (u, s, P) in ((:ms, 10^3, Millisecond), (:us, 10^6, Microsecond), (:ns, 10^9, Nanosecond))
            @test out["datetime_$u"][1] == datetime_expected
            @test _dt_values(out, _dt_int(col("datetime_$u"))) ==
                [Dates.value(datetime_expected - DateTime(1970)) ÷ 1000 * s]
            @test eltype(out["duration_$u"]) == P
            @test out["duration_$u"][1] == P(seconds_expected * s)
        end
        @test _dt_values(out, _dt_int(col("date"))) ==
            [Dates.value(datetime_expected - DateTime(1970)) * 1000]
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_series_duration_timeunits
@testset "Dt.total_milliseconds/microseconds/nanoseconds of each Duration unit" begin
    values = [0, 1, -1, 1_234_567, -7_654_321]
    for (tu, scale) in ((:ns, 1), (:us, 10^3), (:ms, 10^6))
        df = DataFrame((; a = values))
        d = cast_duration(col("a"); time_unit = tu)
        nanos = values .* scale
        @test _dt_values(df, Dt.total_nanoseconds(d)) == nanos
        @test _dt_values(df, Dt.total_microseconds(d)) == nanos .÷ 1000
        @test _dt_values(df, Dt.total_milliseconds(d)) == nanos .÷ 1_000_000
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_duration_extract_times
@testset "Dt.total_* of the difference of two Datetimes" begin
    df = DataFrame((; a = [DateTime(2022, 1, 2)], b = [DateTime(2022, 1, 1)]))
    for (total, expected) in (
            (Dt.total_days, 1), (Dt.total_hours, 24), (Dt.total_minutes, 1440), (Dt.total_seconds, 86400),
            (Dt.total_milliseconds, 86400 * 10^3), (Dt.total_microseconds, 86400 * 10^6),
            (Dt.total_nanoseconds, 86400 * 10^9),
        )
        @test _dt_values(df, total(col("a") - col("b"))) == [expected]
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_literal_from_date,
# ::test_literal_from_datetime
@testset "literals from a Date or DateTime with a given dtype" begin
    zone = tz"America/New_York"
    for value in (Date(1677, 9, 22), Date(1970, 1, 1), Date(2024, 2, 29))
        out = select(_dt_one(), lit(value))
        @test eltype(out[1]) == Date
        @test collect(out[1]) == [value]
        for tu in (:ms, :us, :ns)
            naive = cast(lit(value), DateTime; time_unit = tu)
            @test _dt_eval(naive) == [DateTime(value)]
            @test _dt_eval(Dt.replace_time_zone(naive, "America/New_York")) == [ZonedDateTime(DateTime(value), zone)]
        end
    end
    # an aware Python value is its wall clock labelled with the zone: lit takes no ZonedDateTime
    for value in (DateTime(1677, 9, 22), DateTime(1970, 1, 1), DateTime(2024, 2, 29))
        @test _dt_eval(cast(lit(value), Date)) == [Date(value)]
        for tu in (:ms, :us, :ns)
            naive = cast(lit(value), DateTime; time_unit = tu)
            @test _dt_eval(naive) == [value]
            @test _dt_eval(Dt.replace_time_zone(naive, "America/New_York")) == [ZonedDateTime(value, zone)]
        end
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_literal_from_time,
# ::test_literal_from_timedelta
@testset "literals from a Time or a Period" begin
    for value in (Time(0), Time(1), Time(16, 43, 0, 0, 500), Time(23, 59, 59, 999, 999))
        out = select(_dt_one(), lit(value))
        @test eltype(out[1]) == Time
        @test collect(out[1]) == [value]
    end
    for value in (Millisecond(0), Millisecond(Hour(1)), Millisecond(Day(-99999)), Millisecond(Day(99999)))
        # a Period literal is in nanoseconds where it fits (py-polars: microseconds)
        out = select(_dt_one(), lit(value))
        @test eltype(out[1]) == Nanosecond
        @test collect(out[1]) == [value]
        for (tu, P) in ((:ms, Millisecond), (:us, Microsecond), (:ns, Nanosecond))
            out = select(_dt_one(), cast_duration(lit(value); time_unit = tu))
            @test eltype(out[1]) == P
            @test collect(out[1]) == [value]
        end
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_out_of_range_date_year_11991,
# ::test_dt_extract_present_out_of_range_27862
@testset "components of out-of-range dates and datetimes are null" begin
    df = DataFrame((; d = Int32[-96_465_659]))
    d = cast(col("d"), Date)
    @test isequal(_dt_values(df, Dt.year(d)), [missing])
    @test isequal(_dt_values(df, Dt.is_leap_year(d)), [missing])

    raw = DataFrame((; a = [9_000_000_000_000_000_000]))
    for tz in (nothing, "UTC"), part in (Dt.day, Dt.month, Dt.year, Dt.hour, Dt.minute, Dt.second)
        x = select(raw, cast(col("a"), DateTime; time_zone = tz))
        @test !(Missing <: eltype(x[:a])) # the value is present, not null
        @test isequal(_dt_values(x, part(col("a"))), [missing])
    end
end

# py-polars: operations/namespaces/temporal/test_offset_by.py::test_date_offset_by
@testset "Dt.offset_by on a Date column" begin
    df = DataFrame((; d = [Date(2020, 1, 1), Date(2020, 1, 2)]))
    for (by, expected) in (
            ("1d", [Date(2020, 1, 2), Date(2020, 1, 3)]),
            ("-1d", [Date(2019, 12, 31), Date(2020, 1, 1)]),
            ("3d", [Date(2020, 1, 4), Date(2020, 1, 5)]),
            ("72h", [Date(2020, 1, 4), Date(2020, 1, 5)]),
            ("+2d24h", [Date(2020, 1, 4), Date(2020, 1, 5)]),
            ("-2mo", [Date(2019, 11, 1), Date(2019, 11, 2)]),
        )
        @test _dt_values(df, Dt.offset_by(col("d"), lit(by))) == expected
    end
end

# py-polars: operations/namespaces/temporal/test_offset_by.py::test_datetime_offset_by
@testset "Dt.offset_by on Datetime columns, per time unit and zone" begin
    inputs = [DateTime(2020, 1, 1), DateTime(2020, 1, 2)]
    cases = (
        ("1d", inputs .+ Day(1)), ("-1d", inputs .- Day(1)), ("3d", inputs .+ Day(3)),
        ("72h", inputs .+ Day(3)), ("2d24h", inputs .+ Day(3)), ("7m", inputs .+ Minute(7)),
        ("-3m", inputs .- Minute(3)), ("2mo", inputs .+ Month(2)),
    )
    for tu in (:ms, :us, :ns), tz in ("Europe/London", "Asia/Kathmandu", nothing)
        x = _dt_column(inputs; time_unit = tu, time_zone = tz)
        for (by, outputs) in cases
            expected = tz === nothing ? outputs : ZonedDateTime.(outputs, TimeZone(tz))
            @test _dt_values(x, Dt.offset_by(col("d"), lit(by))) == expected
        end
    end
end

# py-polars: operations/namespaces/temporal/test_offset_by.py::test_offset_by_unique_29_feb_19608
@testset "offsetting by a year folds 29 February onto 28 February" begin
    hours8 = datetime_range(
        DateTime(2020, 2, 28), DateTime(2020, 3, 1);
        closed = :left, time_unit = :ms, interval = "8h", time_zone = "UTC",
    )
    df = with_columns(select(_dt_one(), alias(hours8, "t")), alias(int_range(0, len()), "x"))
    shifted = with_columns(df, Dt.offset_by(col("t"), lit("-1y")))
    out = sort(unique(shifted, ["t"]; keep = :first), "t")
    @test collect(out[:t]) == [ZonedDateTime(2019, 2, 28, h, tz"UTC") for h in (0, 8, 16)]
    @test collect(out[:x]) == [0, 1, 2]
end

# py-polars: operations/namespaces/temporal/test_offset_by.py::test_month_then_day_21283
@testset "Dt.offset_by applies months before days and hours" begin
    df = DataFrame((; d = [DateTime(2024, 5, 15, 8)]))
    utc = Dt.replace_time_zone(col("d"), "UTC")
    for (e, zone, hour) in ((Dt.convert_time_zone(utc, "Europe/Vienna"), tz"Europe/Vienna", 11), (utc, tz"UTC", 9))
        @test _dt_values(df, Dt.offset_by(e, lit("2y1mo1q1h"))) == [ZonedDateTime(2026, 9, 15, hour, zone)]
        @test _dt_values(df, Dt.offset_by(e, lit("2y1mo1q1h1d"))) == [ZonedDateTime(2026, 9, 16, hour, zone)]
    end
end

# py-polars: operations/namespaces/temporal/test_offset_by.py::test_offset_by_unequal_length_22018,
# test_round.py::test_round_unequal_length_22018, test_truncate.py::test_truncate_unequal_length_22018
@testset "offset_by, round and truncate with mismatched lengths raise" begin
    x = DataFrame((; a = fill(DateTime(2088, 8, 8, 8, 8, 8, 8), 2)))
    @test_throws PolarsError select(x, Dt.offset_by(col("a"), lit(["0y", "1y", "2y"])))
    r = datetime_range(DateTime(2001, 1, 1), DateTime(2001, 1, 1, 1); interval = "10m")
    for e in (r, Dt.date(r))
        @test_throws PolarsError select(_dt_one(), Dt.round(e, lit(["30m", "20m"])))
    end
    for e in (col("a"), Dt.date(col("a")))
        @test_throws PolarsError select(x, Dt.truncate(e, lit(["1y", "1y", "1y"])))
    end
end

# py-polars: operations/namespaces/temporal/test_offset_by.py::test_offset_by_rfc_5545_boundaries,
# ::test_offset_by_rfc_5545_boundaries_non_existest
@testset "Dt.offset_by onto ambiguous and non-existent times" begin
    zoned(c; kw...) = Dt.replace_time_zone(col(c), "Europe/Amsterdam"; kw...)
    utc_int(df, e) = _dt_values(df, Dt.timestamp(e))
    for (start, by, ambiguous) in (
            (DateTime(2025, 10, 25, 2), "1d", "earliest"), (DateTime(2025, 10, 27, 2), "-1d", "latest"),
            (DateTime(2025, 10, 19, 2), "1w", "earliest"), (DateTime(2025, 11, 2, 2), "-1w", "latest"),
            (DateTime(2024, 10, 26, 2), "1y", "earliest"), (DateTime(2026, 10, 26, 2), "-1y", "latest"),
            (DateTime(2025, 9, 26, 2), "1mo", "earliest"), (DateTime(2025, 11, 26, 2), "-1mo", "latest"),
        )
        df = DataFrame((; d = [start], e = [DateTime(2025, 10, 26, 2)]))
        @test utc_int(df, Dt.offset_by(zoned("d"), lit(by))) == utc_int(df, zoned("e"; ambiguous))
    end
    for (start, by, expected) in (
            (DateTime(2025, 3, 29, 2, 30), "1d", DateTime(2025, 3, 30, 1, 30)),
            (DateTime(2025, 3, 31, 2, 30), "-1d", DateTime(2025, 3, 30, 3, 30)),
            (DateTime(2025, 1, 30, 2, 30), "2mo", DateTime(2025, 3, 30, 1, 30)),
            (DateTime(2025, 4, 30, 2, 30), "-1mo", DateTime(2025, 3, 30, 3, 30)),
        )
        df = DataFrame((; d = [start], e = [expected]))
        @test utc_int(df, Dt.offset_by(zoned("d"), lit(by))) == utc_int(df, zoned("e"))
    end
    # Broken: polars knows "Europe/Amsterdam", but the TimeZones extension builds it with
    # `TimeZone(name)`, which refuses the names tzdata only keeps as links.
    df = DataFrame((; d = [DateTime(2025, 1, 1)]))
    @test_broken collect(select(df, zoned("d"))[:d]) ==
        [ZonedDateTime(2025, 1, 1, TimeZone("Europe/Amsterdam", TimeZones.Class(:ALL)))]
end

# Replacement values that differ per row, one `missing` in each column.
_dt_components() = (;
    year = [missing, 2, 3, 4, 5, 6, 7, 8], month = [1, missing, 3, 4, 5, 6, 7, 8],
    day = [1, 2, missing, 4, 5, 6, 7, 8], hour = [1, 2, 3, missing, 5, 6, 7, 8],
    minute = [1, 2, 3, 4, missing, 6, 7, 8], second = [1, 2, 3, 4, 5, missing, 7, 8],
    microsecond = [1, 2, 3, 4, 5, 6, missing, 8],
)

# py-polars: operations/namespaces/temporal/test_replace.py::test_replace_expr_datetime,
# ::test_replace_expr_date, ::test_replace_broadcast_self
@testset "Dt.replace with columns of components, years 1 to 9" begin
    parts = _dt_components()
    kw = (; (k => col(String(k)) for k in keys(parts))...)
    # read through timestamp, as a DateTime would drop the microseconds
    micros(d, us) = Dates.value(d - DateTime(1970)) * 1000 + us
    expected = [
        micros(DateTime(2088, 1, 1, 1, 1, 1), 1), micros(DateTime(2, 8, 2, 2, 2, 2), 2),
        micros(DateTime(3, 3, 8, 3, 3, 3), 3), micros(DateTime(4, 4, 4, 8, 4, 4), 4),
        micros(DateTime(5, 5, 5, 5, 8, 5), 5), micros(DateTime(6, 6, 6, 6, 6, 8), 6),
    ]
    at = DateTime(2088, 8, 8, 8, 8, 8)
    at8 = cast_datetime(lit(micros(at, 8)))
    df = DataFrame(merge((; n = [fill(micros(at, 8), 7); missing]), parts))
    out = select(df, Dt.timestamp(Dt.replace(cast_datetime(col("n")); kw...)))
    @test isequal(collect(out[1]), [expected; micros(DateTime(7, 7, 7, 7, 7, 7), 8); missing])
    # a single datetime broadcast against the columns
    out = select(DataFrame(parts), Dt.timestamp(Dt.replace(at8; kw...)))
    @test collect(out[1]) == [expected; micros(DateTime(7, 7, 7, 7, 7, 7), 8); micros(DateTime(8, 8, 8, 8, 8, 8), 8)]

    d = DataFrame(
        (;
            dates = [Date(2088, 8, 8), Date(2088, 8, 8), Date(2088, 8, 8), missing],
            year = [missing, 2, 3, 4], month = [1, missing, 3, 4], day = [1, 2, missing, 4],
        )
    )
    out = select(d, Dt.replace(col("dates"); year = col("year"), month = col("month"), day = col("day")))
    @test isequal(collect(out[1]), [Date(2088, 1, 1), Date(2, 8, 2), Date(3, 3, 8), missing])
end

# py-polars: operations/namespaces/temporal/test_replace.py::test_replace_int_datetime,
# ::test_replace_int_date
@testset "Dt.replace with a single integer component" begin
    y1, y2, y3 = DateTime(1, 1, 1, 1, 1, 1), DateTime(2, 2, 2, 2, 2, 2), DateTime(3, 3, 3, 3, 3, 3)
    micros(d, us) = Dates.value(d - DateTime(1970)) * 1000 + us
    df = DataFrame((; n = [micros(y1, 1), micros(y2, 2), micros(y3, 3), missing]))
    a = cast_datetime(col("n"))
    replaced(; kw...) = _dt_values(df, Dt.timestamp(Dt.replace(a; kw...)))
    check(out, a, b, c) = isequal(out, [a, b, c, missing])
    @test check(replaced(), micros(y1, 1), micros(y2, 2), micros(y3, 3))
    for (component, period) in (
            (:year, Year), (:month, Month), (:day, Day), (:hour, Hour), (:minute, Minute), (:second, Second),
        )
        set(d) = d + period(9 - Dates.value(period(d)))
        @test check(replaced(; (component => 9,)...), micros(set(y1), 1), micros(set(y2), 2), micros(set(y3), 3))
    end
    @test check(replaced(; microsecond = 9), micros(y1, 9), micros(y2, 9), micros(y3, 9))

    dates = [Date(1, 1, 1), Date(2, 2, 2), Date(3, 3, 3), missing]
    d = DataFrame((; a = dates))
    @test isequal(_dt_values(d, Dt.replace(col("a"))), dates)
    for (component, expected) in (
            (:year, [Date(9, 1, 1), Date(9, 2, 2), Date(9, 3, 3), missing]),
            (:month, [Date(1, 9, 1), Date(2, 9, 2), Date(3, 9, 3), missing]),
            (:day, [Date(1, 1, 9), Date(2, 2, 9), Date(3, 3, 9), missing]),
        )
        @test isequal(_dt_values(d, Dt.replace(col("a"); (component => 9,)...)), expected)
    end
end

# py-polars: operations/namespaces/temporal/test_replace.py::test_replace_ambiguous
@testset "Dt.replace onto an ambiguous hour" begin
    value = select(_dt_one(), alias(datetime(2020, 10, 25; hour = 5, time_zone = "Europe/London"), "v"))
    for ambiguous in ("earliest", "latest", "null")
        expected = _dt_eval(
            Dt.timestamp(datetime(2020, 10, 25; hour = 1, time_zone = "Europe/London", ambiguous))
        )
        @test isequal(_dt_values(value, Dt.timestamp(Dt.replace(col("v"); hour = 1, ambiguous))), expected)
    end
    @test_throws PolarsError select(value, Dt.replace(col("v"); hour = 1, ambiguous = "raise"))
end

# py-polars: operations/namespaces/temporal/test_replace.py::test_replace_datetime_preserve_ns
@testset "Dt.replace keeps the nanoseconds" begin
    s = "2020-01-01T00:00:00.123456789"
    df = DataFrame((; s = [s, s], year = [2021, missing], microsecond = [50, missing]))
    a = Strings.to_datetime(col("s"); format = "%Y-%m-%dT%H:%M:%S%.f", time_unit = :ns)
    y2020 = 1_577_836_800_123_456_789
    @test _dt_values(df, _dt_int(Dt.replace(a; year = col("year")))) == [1_609_459_200_123_456_789, y2020]
    @test _dt_values(df, _dt_int(Dt.replace(a; microsecond = col("microsecond")))) == [1_577_836_800_000_050_000, y2020]
end

# py-polars: operations/namespaces/temporal/test_replace.py::test_replace_preserve_tu_and_tz
@testset "Dt.replace keeps the time unit and zone" begin
    values = [DateTime(2024, 1, 1), DateTime(2024, 1, 2)]
    for (tu, per_ms) in ((:ms, 1), (:us, 10^3), (:ns, 10^6)), tz in (nothing, "Africa/Nairobi", "America/New_York")
        x = _dt_column(values; time_unit = tu, time_zone = tz)
        out = select(x, Dt.replace(col("d"); year = 2000))
        wall = [DateTime(2000, 1, 1), DateTime(2000, 1, 2)]
        @test collect(out[1]) == (tz === nothing ? wall : ZonedDateTime.(wall, TimeZone(tz)))
        offset = tz === nothing ? Hour(0) : tz == "Africa/Nairobi" ? Hour(-3) : Hour(5)
        @test _dt_values(out, _dt_int(col("d"))) == [Dates.value(w + offset - DateTime(1970)) * per_ms for w in wall]
    end
end

# py-polars: operations/namespaces/temporal/test_replace.py::test_replace_unequal_length_22018,
# ::test_replace_multi_chunk_with_nulls_28432
@testset "Dt.replace: mismatched lengths, and a column of two chunks" begin
    x = DataFrame((; a = fill(DateTime(2088, 8, 8), 2)))
    @test_throws PolarsError select(x, Dt.replace(col("a"); year = lit([2000, 2001, 2002])))
    for (T, value, expected) in (
            (DateTime, DateTime(2024, 1, 1), DateTime(2025, 1, 1)), (Date, Date(2024, 1, 1), Date(2025, 1, 1)),
        )
        chunked = concat([DataFrame((; a = Union{Missing, T}[value])), DataFrame((; a = Union{Missing, T}[missing]))])
        out = select(chunked, Dt.replace(col("a"); year = 2025))
        @test eltype(out[:a]) == Union{Missing, T}
        @test isequal(collect(out[:a]), [expected, missing])
    end
end

# py-polars: operations/namespaces/temporal/test_round.py::test_round_by_day_datetime
@testset "Dt.round to a day" begin
    df = DataFrame((; d = [DateTime(2021, 11, 7, 3)]))
    @test _dt_values(df, Dt.round(col("d"), lit("1d"))) == [DateTime(2021, 11, 7)]
    @test _dt_values(df, Dt.round(Dt.replace_time_zone(col("d"), "Asia/Kathmandu"), lit("1d"))) ==
        [ZonedDateTime(2021, 11, 7, tz"Asia/Kathmandu")]
end

# py-polars: operations/namespaces/temporal/test_round.py::test_round_ambiguous
@testset "Dt.round across the autumn DST change" begin
    range = datetime_range(
        DateTime(2020, 10, 25), DateTime(2020, 10, 25, 2); interval = "30m", time_zone = "Europe/London"
    )
    rounded = Dt.round(Dt.offset_by(range, lit("15m")), lit("30m"))
    strings = [
        "2020-10-25T00:30:00+0100", "2020-10-25T01:00:00+0100", "2020-10-25T01:30:00+0100",
        "2020-10-25T01:00:00+0000", "2020-10-25T01:30:00+0000", "2020-10-25T02:00:00+0000",
        "2020-10-25T02:30:00+0000",
    ]
    parsed = Strings.to_datetime(col("s"); format = "%Y-%m-%dT%H:%M:%S%z")
    expected = _dt_values(DataFrame((; s = strings)), Dt.timestamp(parsed))
    @test _dt_eval(Dt.timestamp(rounded)) == expected
    out = _dt_eval(rounded)
    @test Dates.hour.(out) == [0, 1, 1, 1, 1, 2, 2]
    @test Dates.minute.(out) == [30, 0, 30, 0, 30, 0, 30]
    @test all(x -> timezone(x) == tz"Europe/London", out)
end

# py-polars: operations/namespaces/temporal/test_round.py::test_round_by_week
@testset "Dt.round to 7d and to 1w" begin
    df = DataFrame((; s = ["1998-04-12", "2022-11-28"]))
    d = Strings.to_date(col("s"); format = "%Y-%m-%d")
    @test _dt_values(df, Dt.round(d, lit("7d"))) == [Date(1998, 4, 9), Date(2022, 12, 1)]
    @test _dt_values(df, Dt.round(d, lit("1w"))) == [Date(1998, 4, 13), Date(2022, 11, 28)]
end

_dt_every(a3) = DataFrame((; a = [Date(2020, 1, 1), missing, a3], b = [missing, "1mo", "1mo"]))

# py-polars: operations/namespaces/temporal/test_round.py::test_round_date,
# test_truncate.py::test_truncate_date
@testset "Dt.round and Dt.truncate of Dates with a column or literal interval" begin
    jan = Date(2020, 1, 1)
    df = _dt_every(Date(2020, 1, 3))
    for (f, a3, rounded) in ((Dt.round, Date(2020, 1, 19), Date(2020, 2, 1)), (Dt.truncate, Date(2020, 1, 3), jan))
        @test isequal(_dt_values(_dt_every(a3), f(col("a"), col("b"))), [missing, missing, rounded])
        @test isequal(_dt_values(df, f(col("a"), lit("1mo"))), [jan, missing, jan])
        out = select(df, f(col("a"), cast(lit(missing), String)))
        @test eltype(out[1]) == Union{Missing, Date}
        @test isequal(collect(out[1]), fill(missing, 3))
        @test isequal(_dt_values(df, f(date(2020, 1, 1), col("b"))), [missing, jan, jan])
        out = select(df, f(cast(lit(missing), Date), col("b")))
        @test eltype(out[1]) == Union{Missing, Date}
        @test isequal(collect(out[1]), fill(missing, 3))
    end
end

# py-polars: operations/namespaces/temporal/test_round.py::test_round_datetime_simple,
# ::test_round_datetime_w_expression, test_truncate.py::test_truncate_datetime_simple,
# ::test_truncate_datetime_w_expression
@testset "Dt.round and Dt.truncate per time unit" begin
    for tu in (:ms, :us, :ns)
        x = _dt_column([DateTime(2020, 1, 2, 6)]; time_unit = tu)
        for f in (Dt.round, Dt.truncate)
            @test _dt_values(x, f(col("d"), lit("1mo"))) == [DateTime(2020, 1, 1)]
            @test _dt_values(x, f(col("d"), lit("1d"))) == [DateTime(2020, 1, 2)]
        end
        for (f, second_value, expected) in (
                (Dt.round, DateTime(2020, 1, 20, 21), DateTime(2020, 1, 21)),
                (Dt.truncate, DateTime(2020, 1, 3, 7), DateTime(2020, 1, 3)),
            )
            df = DataFrame((; a = [DateTime(2020, 1, 2, 6), second_value], b = ["1mo", "1d"]))
            a = Dt.cast_time_unit(col("a"); time_unit = tu)
            @test _dt_values(df, f(a, col("b"))) == [DateTime(2020, 1, 1), expected]
        end
    end
end

# py-polars: operations/namespaces/temporal/test_round.py::test_round_negative_towards_epoch_18239,
# ::test_round_positive_away_from_epoch_18239
@testset "Dt.round of one time unit either side of the epoch" begin
    df = DataFrame((; a = [DateTime(1970)]))
    for (tu, ns) in ((:ms, 2_000_000), (:us, 2_000), (:ns, 2)), (sign, expected) in (("-1", 0), ("1", ns))
        s = Dt.offset_by(Dt.cast_time_unit(col("a"); time_unit = tu), lit("$sign$tu"))
        @test _dt_values(df, Dt.timestamp(Dt.round(s, lit("2$tu")); time_unit = :ns)) == [expected]
        london = Dt.round(Dt.replace_time_zone(s, "Europe/London"), lit("2$tu"))
        @test _dt_values(df, Dt.timestamp(Dt.replace_time_zone(london, nothing); time_unit = :ns)) == [expected]
    end
end

# py-polars: operations/namespaces/temporal/test_round.py::test_round_small, ::test_round_big
@testset "round of a subnormal and of a huge Float64" begin
    small, big = 1.234e-320, 1.234e308
    for mode in (:half_to_even, :half_away_from_zero)
        for (digits, expected) in (
                (0, 0.0), (320, 1.0e-320), (321, 1.2e-320), (322, 1.23e-320), (323, 1.234e-320),
                (324, small), (1000, small),
            )
            @test _dt_values(DataFrame((; a = [small])), round(col("a"), digits; mode)) == [expected]
        end
        for digits in (0, 1, 100)
            @test _dt_values(DataFrame((; a = [big])), round(col("a"), digits; mode)) == [big]
        end
    end
end

# py-polars: operations/namespaces/temporal/test_round.py::test_dt_round_fast_path_vs_slow_path,
# test_truncate.py::test_fast_path_vs_slow_path
@testset "a literal interval and a column of the same interval agree" begin
    dates = [DateTime(1960, 1, 1, 0, 0, 0, 1), DateTime(1969, 12, 31, 23, 59, 59, 999), DateTime(1975, 6, 15, 12, 34, 56, 789)]
    for every in ("1us", "7ms", "1s", "13m", "1h30m", "5h", "1d")
        df = DataFrame((; d = dates, e = fill(every, 3)))
        for f in (Dt.round, Dt.truncate)
            @test _dt_values(df, f(col("d"), lit(every))) == _dt_values(df, f(col("d"), col("e")))
        end
    end
end

# py-polars: operations/namespaces/temporal/test_truncate.py::test_truncate_monthly
@testset "Dt.truncate to n months counts from 1970" begin
    values = [DateTime(1000, 1, 1), DateTime(1969, 12, 31, 23), DateTime(2024, 2, 29, 13), DateTime(3000, 1, 1)]
    for n in (1, 2, 5, 7, 13, 100)
        expected = map(values) do v
            total = (year(v) - 1970) * 12 + month(v) - 1
            total -= mod(total, n)
            DateTime(1970) + Month(total)
        end
        @test _dt_values(DataFrame((; a = values)), Dt.truncate(col("a"), lit("$(n)mo"))) == expected
    end
end

# py-polars: operations/namespaces/temporal/test_truncate.py::test_pre_epoch_truncate_17581,
# ::test_truncate_origin_22590, ::test_truncate_invalid
@testset "Dt.truncate before the epoch and with large multipliers" begin
    df = DataFrame((; a = [DateTime(1980, 1, 1), DateTime(1969, 1, 1, 1)]))
    @test _dt_values(df, Dt.truncate(col("a"), lit("1d"))) == [DateTime(1980, 1, 1), DateTime(1969, 1, 1)]
    for (every, value, expected) in (
                ("2h", DateTime(1970, 1, 2, 3), DateTime(1970, 1, 2, 2)),
                ("5h", DateTime(1983, 3, 1, 4), DateTime(1983, 3, 1, 2)),
                ("3d", DateTime(1970, 1, 1), DateTime(1970, 1, 1)),
                ("7d", DateTime(2001, 1, 4, 5), DateTime(2001, 1, 4)),
                ("11q", DateTime(1, 9, 9, 9), DateTime(1, 1, 1)),
                ("3y", DateTime(1970, 1, 1), DateTime(1970, 1, 1)),
                ("19y", DateTime(9543, 1, 5, 6), DateTime(9532, 1, 1)),
                ("5mo", DateTime(1342, 11, 11, 11), DateTime(1342, 7, 1)),
            ), tz in ("Asia/Kathmandu", nothing)
        truncated = Dt.truncate(Dt.replace_time_zone(col("a"), tz), lit(every))
        @test _dt_values(DataFrame((; a = [value])), Dt.replace_time_zone(truncated, nothing)) == [expected]
    end
    @test_throws PolarsError select(df, Dt.truncate(cast(col("a"), Date), lit("1d1h")))
end

# py-polars: operations/namespaces/temporal/test_truncate.py::test_truncate_invalid_duration
@testset "Dt.truncate to an interval without a unit raises" begin
    df = DataFrame((; t = [Date(2020, 1, 15), Date(2020, 4, 15)], every = ["1mo", "2"]))
    for t in (
            col("t"), cast(col("t"), DateTime),
            cast(col("t"), DateTime; time_unit = :ms, time_zone = "America/New_York"),
        )
        @test_throws PolarsError select(df, Dt.truncate(t, lit("1")))
        @test_throws PolarsError select(df, Dt.truncate(t, col("every")))
    end
end

# py-polars: operations/namespaces/temporal/test_truncate.py::test_truncate_empty_22835,
# ::test_round_empty_22835
@testset "Dt.truncate and Dt.round of an empty frame with a column of intervals" begin
    for f in (Dt.truncate, Dt.round), T in (DateTime, Date)
        df = DataFrame((; t = T[], every = String[]))
        out = with_columns(df, f(col("t"), col("every")))
        @test size(out) == (0, 2)
        @test Tables.schema(out).types == (T, String)
    end
end

# py-polars: operations/namespaces/temporal/test_to_datetime.py::test_to_datetime_inferable_formats
@testset "Strings.to_datetime infers formats" begin
    times = ["T%H:%M:%S", "T%H%M%S", "T%H:%M", "T%H%M", " %H:%M:%S", " %H%M%S", " %H:%M", " %H%M", ""]
    patterns = [
        replace(date_format, "{}" => sep) * time * fraction * zone
            for sep in ("-", "/", "."), date_format in ("%Y{}%m{}%d", "%d{}%m{}%Y"), time in times,
            fraction in ("%.9f", "%.6f", "%.3f", ""), zone in ("%z", "%:z", "%:::z", "")
            if (endswith(time, "%S") || fraction == "") &&
            ((startswith(date_format, "%Y") && time != "") || zone == "")
    ]
    @test length(patterns) == 306
    example(p) = replace(
        p, "%Y" => "2024", "%m" => "12", "%d" => "13", "%H" => "23", "%M" => "34", "%S" => "45",
        "%.3f" => ".123", "%.6f" => ".123456", "%.9f" => ".123456789", "%z" => "+0100",
        "%:z" => "+01:00", "%:::z" => "+01",
    )
    naive = filter(p -> !occursin("z", p), patterns)
    failed = filter(naive) do p
        out = _dt_values(DataFrame((; s = [example(p)])), Strings.to_datetime(col("s")))
        !(out[1] isa DateTime && Date(out[1]) == Date(2024, 12, 13))
    end
    @test isempty(failed)
    # Without a format or a time zone, an expression cannot parse an offset, as in py-polars. There is
    # no `time_zone` keyword to give the zone.
    zoned = filter(p -> occursin("z", p), patterns)
    @test all(zoned[1:20:end]) do p
        try
            select(DataFrame((; s = [example(p)])), Strings.to_datetime(col("s")))
            false
        catch e
            e isa PolarsError
        end
    end
end

# py-polars: operations/namespaces/temporal/test_to_datetime.py::test_to_datetime
@testset "Strings.to_datetime with unusual formats" begin
    parse_one(s, format) = _dt_values(DataFrame((; s = [s])), Strings.to_datetime(col("s"); format))
    for (input, format, expected) in (
            ("2024 12 13", "%Y %m %d", DateTime(2024, 12, 13)),
            ("Dec 13 2024 23 34", "%b %d %Y %H %M", DateTime(2024, 12, 13, 23, 34)),
            ("348 2024", "%j %Y", DateTime(2024, 12, 13)),
            ("December Friday 13 2024 11 PM 34 45 %", "%B %A %d %Y %I %p %M %S %%", DateTime(2024, 12, 13, 23, 34, 45)),
            ("9999 12 31", "%Y %m %d", DateTime(9999, 12, 31)),
            ("1699 01 01", "%Y %m %d", DateTime(1699, 1, 1)),
            ("2024", "%Y", DateTime(2024, 1, 1)),
            ("2024 13", "%Y %d", DateTime(2024, 1, 13)),
            ("2024 12", "%Y %m", DateTime(2024, 12, 1)),
        )
        @test parse_one(input, format) == [expected]
    end
    for (input, format) in (
            ("2024 12 13 23", "%Y %m %d %H"), ("2024 12 13 34", "%Y %m %d %M"),
            ("2024 12 13 45", "%Y %m %d %S"), ("2024 12 13 11 34", "%Y %m %d %I %M"),
            ("2024 12 13 PM 23 34", "%Y %m %d %p %H %M"),
        )
        @test_throws PolarsError parse_one(input, format)
    end
end

# py-polars: operations/namespaces/temporal/test_to_datetime.py::test_cast_to_time_and_combine
@testset "splitting into Date and Time and combining them again" begin
    values = [DateTime(1699, 1, 1, 1, 2, 3, 4), DateTime(2024, 2, 29, 23, 59, 59, 999), DateTime(9999, 12, 31, 23, 59, 59, 999)]
    for tu in (:ms, :us)
        out = with_columns(
            select(
                _dt_column(values; time_unit = tu), col("d"), alias(Dt.date(col("d")), "dt"),
                alias(cast(col("d"), Time), "tm"),
            ),
            alias(Dt.combine(col("dt"), col("tm")), "dtm"),
        )
        @test collect(out[:dt]) == Date.(values)
        @test collect(out[:tm]) == Time.(values)
        @test collect(out[:dtm]) == values
    end
end

# py-polars: operations/namespaces/temporal/test_to_datetime.py::test_to_datetime_aware_values_aware_dtype,
# ::test_to_datetime_tz_suggestion, ::test_to_datetime_column_input_to_ambiguous,
# ::test_to_datetime_two_digit_year_17213
@testset "Strings.to_datetime of strings with an offset, and two-digit years" begin
    df = DataFrame((; s = ["2020-01-01T01:12:34+01:00"]))
    for exact in (true, false)
        parsed = Strings.to_datetime(col("s"); format = "%Y-%m-%dT%H:%M:%S%z", exact)
        @test _dt_values(df, Dt.convert_time_zone(parsed, "Asia/Kathmandu")) ==
            [ZonedDateTime(2020, 1, 1, 5, 57, 34, tz"Asia/Kathmandu")]
    end
    parsed = Strings.to_datetime(col("s"); format = "%Y-%m-%dT%H:%M:%S%z")
    for bad in ("Europe/Parts", "Europ/londn", "Africa/Kathmandu")
        @test_throws PolarsError select(df, Dt.convert_time_zone(parsed, bad))
    end

    z = DataFrame((; a = ["2020-01-01 01:00Z", "2020-01-01 02:00Z"]))
    @test _dt_values(z, Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M%#z")) ==
        [ZonedDateTime(2020, 1, 1, h, tz"UTC") for h in (1, 2)]

    for (input, format, expected) in (
            ("01-01-69", "%d-%m-%y", Date(2069, 1, 1)), ("01-01-70", "%d-%m-%y", Date(1970, 1, 1)),
            ("01-January-69", "%d-%B-%y", Date(2069, 1, 1)), ("01-January-70", "%d-%B-%y", Date(1970, 1, 1)),
        )
        @test _dt_values(DataFrame((; s = [input])), Strings.to_date(col("s"); format)) == [expected]
    end
end

# py-polars: operations/namespaces/temporal/test_to_datetime.py::test_to_datetime_fallible_predicate_pushdown
@testset "fallible Strings.to_datetime in a filter" begin
    df = DataFrame((; x = ["2020-10-25 01:00", "X"]))
    parsed(; strict = false) = Strings.to_datetime(col("x"); format = "%Y-%m-%d %H:%M", strict)
    london(ambiguous; strict = false) = Dt.replace_time_zone(parsed(; strict), "Europe/London"; ambiguous)
    fail = [london("raise"), london("null"; strict = true), parsed(; strict = true)]
    pass = [london("null"), london("earliest"), london("latest")]
    for e in fail
        @test_throws PolarsError select(df, e)
    end
    instant = DateTime(2020, 10, 25, 1)
    for (e, expected) in zip(
            pass,
            (missing, ZonedDateTime(instant, tz"Europe/London", 1), ZonedDateTime(instant, tz"Europe/London", 2)),
        )
        @test isequal(_dt_values(df, e), [expected, missing])
    end
    # the rows are filtered out before the fallible expression sees them
    nothing_left = filter(lazy(with_columns(df, alias(lit(false), "f"))), col("f"))
    for e in [pass; fail]
        @test size(collect(filter(nothing_left, is_not_null(e)))) == (0, 2)
    end
end

# py-polars: operations/namespaces/temporal/test_to_datetime.py::test_to_date_inexact_overlong_24263,
# ::test_to_date_inexact_unicode_multibyte, ::test_to_datetime_inexact_unicode_multibyte
@testset "Strings.to_date and to_datetime with exact = false" begin
    format = "%d/%m/%Y"
    for values in (["15/03/2024", "2024-02-29 00:00:00"], ["你好15/03/2024你好", "你好"])
        out = _dt_values(DataFrame((; a = values)), Strings.to_date(col("a"); format, strict = false, exact = false))
        @test isequal(out, [Date(2024, 3, 15), missing])
    end
    df = DataFrame((; a = ["你好2020-02-03 12:53:11你好", "你好"]))
    out = _dt_values(df, Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M:%S", strict = false, exact = false))
    @test isequal(out, [DateTime(2020, 2, 3, 12, 53, 11), missing])
end
