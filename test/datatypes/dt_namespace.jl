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
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_dt_date_and_time,
# ::test_dt_replace_time_zone_none, ::test_local_time_before_epoch
@testset "Dt.date, Dt.time and removing a time zone" begin
    df = DataFrame((; d = [DateTime(2022, 1, 1, 23)]))
    for tz in (nothing, "Asia/Kathmandu")
        zoned = Dt.replace_time_zone(col("d"), tz)
        @test _dt_values(df, Dt.date(zoned)) == [Date(2022, 1, 1)]
        @test _dt_values(df, Dt.time(zoned)) == [Time(23)]
    end
    before = DataFrame((; d = [DateTime(1969, 7, 21, 2, 56, 2, 123)]))
    @test _dt_values(before, Dt.time(col("d"))) == [Time(2, 56, 2, 123)]
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_offset_by_invalid_duration,
# ::test_offset_by_invalid_duration_unary_ops, ::test_offset_by_missing_or_invalid_unit,
# ::test_offset_by_missing_unit_in_expr, ::test_round_invalid_duration
@testset "invalid duration strings raise" begin
    df = DataFrame((; d = [DateTime(2022, 3, 20, 5, 7), DateTime(2022, 3, 20, 5, 7)], by = ["1d", "1d2"]))
    for bad in ("?", "12時30分45秒")
        @test_throws PolarsError select(df, Dt.offset_by(col("d"), lit(bad)))
    end
    @test_throws PolarsError select(df, Dt.offset_by(col("d"), col("by")))
    @test_throws PolarsError select(df, Dt.round(col("d"), lit("P")))
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_dt_datetime_date_time_invalid,
# ::test_epoch_invalid
@testset "Dt.date, Dt.time and Dt.epoch of the wrong dtype raise" begin
    df = DataFrame((; t = [Time(23)], du = [Day(1)]))
    @test_throws PolarsError select(df, Dt.date(col("t")))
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
    for offset in (Dt.base_utc_offset, Dt.dst_offset)
        @test_throws PolarsError select(_dt_one(), offset(naive))
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_truncate_negative,
# ::test_round_negative
@testset "truncate and round to a negative duration raise" begin
    df = DataFrame((; datetime = [DateTime(1895, 5, 7), DateTime(1955, 11, 5)], duration = ["-1m", "1m"]))
    @test_throws PolarsError select(df, Dt.truncate(col("datetime"), lit("-1m")))
    @test_throws PolarsError select(df, Dt.truncate(col("datetime"), col("duration")))
    @test_throws PolarsError select(df, Dt.round(col("datetime"), lit("-1m")))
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
    end
    q = select(lazy(day), Dt.combine(col("ts"), lit(Time(1, 2, 3)); time_unit = :us))
    @test nonmissingtype.(collect_schema(q).types) == (DateTime,)
    @test _dt_values(collect(q), _dt_int(col("ts"))) == [1_577_840_523 * 10^6]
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
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_year_empty_df
@testset "Dt.year of an empty column" begin
    out = select(DataFrame((; date = Date[])), Dt.year(col("date")))
    @test eltype(out[1]) == Int32
    @test isempty(out[1])
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_median, ::test_mean,
# ::test_datetime_mean_with_tu, ::test_datetime_median_with_tu, ::test_date_median_upcast,
# ::test_duration_mean_with_tu, ::test_duration_median_with_tu
@testset "mean and median of temporal columns" begin
    d1, d2, d4 = Date(2022, 1, 1), Date(2022, 1, 2), Date(2022, 1, 4)
    at(d) = DateTime(d)
    ms(n) = Millisecond(Day(n))
    for (values, expected_mean, expected_median) in (
            ([missing, missing], missing, missing),
            ([d1, d2, d4], DateTime(2022, 1, 2, 8), at(d2)),
            (Day.([1, 2, 15]), ms(6), ms(2)),
            (Time.([1, 2, 15]), Time(6), Time(2)),
        )
        out = select(DataFrame((; a = values)), alias(mean(col("a")), "mean"), alias(median(col("a")), "median"))
        @test isequal(collect(out[:mean]), [expected_mean])
        @test isequal(collect(out[:median]), [expected_median])
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_is_leap_year
@testset "Dt.is_leap_year" begin
    df = DataFrame((; a = Date.([1900, 2000, 2023, 2024])))
    @test _dt_values(df, Dt.is_leap_year(col("a"))) == [false, true, false, true]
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
    for value in (Date(1677, 9, 22), Date(2024, 2, 29))
        out = select(_dt_one(), lit(value))
        @test eltype(out[1]) == Date
        @test collect(out[1]) == [value]
        naive = cast(lit(value), DateTime; time_unit = :us)
        @test _dt_eval(naive) == [DateTime(value)]
        @test _dt_eval(Dt.replace_time_zone(naive, "America/New_York")) == [ZonedDateTime(DateTime(value), zone)]
    end
    # an aware Python value is its wall clock labelled with the zone: lit takes no ZonedDateTime
    for value in (DateTime(1677, 9, 22), DateTime(2024, 2, 29))
        @test _dt_eval(cast(lit(value), Date)) == [Date(value)]
        naive = cast(lit(value), DateTime; time_unit = :us)
        @test _dt_eval(naive) == [value]
        @test _dt_eval(Dt.replace_time_zone(naive, "America/New_York")) == [ZonedDateTime(value, zone)]
    end
end

# py-polars: operations/namespaces/temporal/test_datetime.py::test_literal_from_time,
# ::test_literal_from_timedelta
@testset "literals from a Time or a Period" begin
    for value in (Time(0), Time(23, 59, 59, 999, 999))
        out = select(_dt_one(), lit(value))
        @test eltype(out[1]) == Time
        @test collect(out[1]) == [value]
    end
    for value in (Millisecond(Day(-99999)), Millisecond(Day(99999)))
        # a Period literal is in nanoseconds where it fits (py-polars: microseconds)
        out = select(_dt_one(), lit(value))
        @test eltype(out[1]) == Nanosecond
        @test collect(out[1]) == [value]
    end
    value = Millisecond(Day(99999))
    for (tu, P) in ((:ms, Millisecond), (:us, Microsecond), (:ns, Nanosecond))
        out = select(_dt_one(), cast_duration(lit(value); time_unit = tu))
        @test eltype(out[1]) == P
        @test collect(out[1]) == [value]
    end
end

# py-polars: operations/namespaces/temporal/test_offset_by.py::test_datetime_offset_by
@testset "Dt.offset_by on Datetime columns, per zone" begin
    inputs = [DateTime(2020, 1, 1), DateTime(2020, 1, 2)]
    outputs = inputs .+ Day(1)
    for tz in ("Europe/London", "Asia/Kathmandu", nothing)
        x = _dt_column(inputs; time_zone = tz)
        expected = tz === nothing ? outputs : ZonedDateTime.(outputs, TimeZone(tz))
        @test _dt_values(x, Dt.offset_by(col("d"), lit("1d"))) == expected
    end
end

# py-polars: operations/namespaces/temporal/test_offset_by.py::test_offset_by_unequal_length_22018
@testset "offset_by with mismatched lengths raises" begin
    x = DataFrame((; a = fill(DateTime(2088, 8, 8, 8, 8, 8, 8), 2)))
    @test_throws PolarsError select(x, Dt.offset_by(col("a"), lit(["0y", "1y", "2y"])))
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
    # tzdata only keeps this name as a link
    df = DataFrame((; d = [DateTime(2025, 1, 1)]))
    @test collect(select(df, zoned("d"))[:d]) ==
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

# py-polars: operations/namespaces/temporal/test_replace.py::test_replace_preserve_tu_and_tz
@testset "Dt.replace keeps the time unit and zone" begin
    values = [DateTime(2024, 1, 1), DateTime(2024, 1, 2)]
    for (tu, per_ms, tz) in ((:ms, 1, "Africa/Nairobi"), (:ns, 10^6, nothing))
        x = _dt_column(values; time_unit = tu, time_zone = tz)
        out = select(x, Dt.replace(col("d"); year = 2000))
        wall = [DateTime(2000, 1, 1), DateTime(2000, 1, 2)]
        @test collect(out[1]) == (tz === nothing ? wall : ZonedDateTime.(wall, TimeZone(tz)))
        offset = tz === nothing ? Hour(0) : Hour(-3)
        @test _dt_values(out, _dt_int(col("d"))) == [Dates.value(w + offset - DateTime(1970)) * per_ms for w in wall]
    end
end

# py-polars: operations/namespaces/temporal/test_replace.py::test_replace_unequal_length_22018
@testset "Dt.replace with mismatched lengths raises" begin
    x = DataFrame((; a = fill(DateTime(2088, 8, 8), 2)))
    @test_throws PolarsError select(x, Dt.replace(col("a"); year = lit([2000, 2001, 2002])))
end

# py-polars: operations/namespaces/temporal/test_round.py::test_round_datetime_simple,
# ::test_round_datetime_w_expression, test_truncate.py::test_truncate_datetime_simple,
# ::test_truncate_datetime_w_expression
@testset "Dt.round and Dt.truncate by a literal and a column" begin
    x = _dt_column([DateTime(2020, 1, 2, 6)])
    for f in (Dt.round, Dt.truncate)
        @test _dt_values(x, f(col("d"), lit("1mo"))) == [DateTime(2020, 1, 1)]
        @test _dt_values(x, f(col("d"), lit("1d"))) == [DateTime(2020, 1, 2)]
    end
    for (f, second_value, expected) in (
            (Dt.round, DateTime(2020, 1, 20, 21), DateTime(2020, 1, 21)),
            (Dt.truncate, DateTime(2020, 1, 3, 7), DateTime(2020, 1, 3)),
        )
        df = DataFrame((; a = [DateTime(2020, 1, 2, 6), second_value], b = ["1mo", "1d"]))
        @test _dt_values(df, f(col("a"), col("b"))) == [DateTime(2020, 1, 1), expected]
    end
end
