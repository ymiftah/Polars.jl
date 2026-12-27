using TimeZones

# A column of `values` parsed by `expr`, which reads it as `col("a")`.
_parse(values, expr) = select(DataFrame((; a = values)), alias(expr, "a"))[:a]
# The integers a Datetime expression stores, in its time unit.
_physical(values, expr) = collect(_parse(values, cast(expr, Int64)))
_utc(args...) = ZonedDateTime(DateTime(args...), tz"UTC")

# py-polars: operations/namespaces/test_strptime.py::test_str_strptime, ::test_date_parse_omit_day
@testset "Strings.to_date / to_datetime with a format" begin
    a = col("a")
    r = _parse(["2020-01-01", "2020-02-02"], Strings.to_date(a; format = "%Y-%m-%d"))
    @test eltype(r) == Date && r == [Date(2020, 1, 1), Date(2020, 2, 2)]
    r = _parse(["2020-01-01 00:00:00", "2020-02-02 03:20:10"], Strings.to_datetime(a; format = "%Y-%m-%d %H:%M:%S"))
    @test eltype(r) == DateTime && r == [DateTime(2020, 1, 1), DateTime(2020, 2, 2, 3, 20, 10)]

    @test _parse(["2022-01"], Strings.to_date(a; format = "%Y-%m")) == [Date(2022, 1, 1)]
    @test _parse(["2022-01"], Strings.to_datetime(a; format = "%Y-%m")) == [DateTime(2022, 1, 1)]
end

# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_precision
# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_precision_with_time_unit
@testset "Strings.to_datetime: time units and sub-second digits" begin
    s = ["2022-09-12 21:54:36.789321456", "2022-09-13 12:34:56.987456321"]
    ds = _parse(s, Strings.to_datetime(col("a")))
    @test _parse(s, cast(Strings.to_datetime(col("a")), Date)) == [Date(2022, 9, 12), Date(2022, 9, 13)]
    @test _physical(s, Strings.to_datetime(col("a"))) == _physical(s, Strings.to_datetime(col("a"); time_unit = :us))
    @test ds == [DateTime(2022, 9, 12, 21, 54, 36, 789), DateTime(2022, 9, 13, 12, 34, 56, 987)]

    for (time_unit, suffix, nanos) in [
            (:ms, "%.3f", [789000000, 987000000]),
            (:us, "%.6f", [789321000, 987456000]),
            (:ns, "%.9f", [789321456, 987456321]),
        ]
        exact = Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M:%S$suffix", time_unit)
        if time_unit == :ns
            @test _parse(s, Dt.nanosecond(exact)) == nanos
        else
            @test_throws PolarsError _parse(s, exact)
        end
        any_digits = Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M:%S%.f", time_unit)
        @test _parse(s, Dt.nanosecond(any_digits)) == nanos
    end

    one = ["2020-01-01 00:00:00.123456789"]
    for (time_unit, digits) in [(:ms, "123000000"), (:us, "123456000"), (:ns, "123456789")],
            format in ("%Y-%m-%d %H:%M:%S%.f", nothing)
        @test _parse(one, Dt.strftime(Strings.to_datetime(col("a"); format, time_unit), "%f")) == [digits]
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_timezone_aware_strptime
# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_tz_aware_strptime
# py-polars: operations/namespaces/test_strptime.py::test_crossing_dst, ::test_crossing_dst_tz_aware
@testset "Strings.to_datetime with a UTC offset in the format" begin
    for (tz, minutes) in [("+01:00", 60), ("-01:30", -90)]
        r = _parse(
            ["2021-12-05 06:00:00$tz", "2021-12-05 07:00:00$tz", "2021-12-05 08:00:00$tz"],
            Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M:%S%z"),
        )
        @test r == [_utc(2021, 12, 5, h) - Minute(minutes) for h in 6:8]
    end
    for (ts, format, expected) in [
            ("2020-01-01T00:00:00Z", "%+", _utc(2020, 1, 1)),
            ("2020-01-01T00:00:00+01:00", "%Y-%m-%dT%H:%M:%S%z", _utc(2019, 12, 31, 23)),
            ("2020-01-01T00:00:00+01:00", "%Y-%m-%dT%H:%M:%S%:z", _utc(2019, 12, 31, 23)),
            ("2020-01-01T00:00:00+01:00", "%Y-%m-%dT%H:%M:%S%#z", _utc(2019, 12, 31, 23)),
        ]
        @test _parse([ts], Strings.to_datetime(col("a"); format)) == [expected]
    end
    for format in ("%+", "%Y-%m-%dT%H:%M:%S%z")
        r = _parse(
            ["2021-03-27T23:59:59+01:00", "2021-03-28T23:59:59+02:00"],
            Strings.to_datetime(col("a"); format),
        )
        @test eltype(r) == ZonedDateTime
        @test r == [_utc(2021, 3, 27, 22, 59, 59), _utc(2021, 3, 28, 21, 59, 59)]
        @test all(==(tz"UTC"), timezone.(r))
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_infer_tz_aware_time_unit, ::test_infer_tz_aware_with_utc
# py-polars: operations/namespaces/test_strptime.py::test_str_to_datetime_infer_tz_aware
# py-polars: operations/namespaces/test_strptime.py::test_parsing_offset_aware_with_utc_dtype
# py-polars: operations/namespaces/test_strptime.py::test_eager_inference_on_expr
@testset "Strings.to_datetime of strings with a UTC offset: time units, zones, no format" begin
    s = ["2020-01-02T04:00:00+02:00"]
    for (time_unit, per_second) in [(:ms, 10^3), (:us, 10^6), (:ns, 10^9)]
        expr = Strings.to_datetime(col("a"); format = "%+", time_unit)
        r = _parse(s, expr)
        @test r == [_utc(2020, 1, 2, 2)] && timezone(only(r)) == tz"UTC"
        @test _physical(s, expr) == [datetime2unix(DateTime(2020, 1, 2, 2)) * per_second]
    end
    r = only(_parse(s, Dt.convert_time_zone(Strings.to_datetime(col("a"); format = "%+"), "Europe/Vienna")))
    @test timezone(r) == tz"Europe/Vienna" && DateTime(r) == DateTime(2020, 1, 2, 3)

    @test _parse(["2020-01-01T00:00:00+00:00"], Strings.to_datetime(col("a"); format = "%Y-%m-%dT%H:%M:%S%z")) ==
        [_utc(2020, 1, 1)]

    # without a format, a time zone in the data is an error, as for a py-polars expression
    for n in (1, 5)
        @test_throws PolarsError _parse(fill("2025-04-06T18:57:42.77123Z", n), Strings.to_datetime(col("a")))
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_to_date_non_exact_strptime
# py-polars: operations/namespaces/test_strptime.py::test_non_exact_short_elements_10223
@testset "Strings.to_date: exact = false, strict" begin
    s = ["2022-01-16", "2022-01-17", "foo2022-01-18", "b2022-01-19ar"]
    f(; kw...) = Strings.to_date(col("a"); format = "%Y-%m-%d", kw...)
    @test isequal(
        collect(_parse(s, f(; strict = false, exact = true))),
        [Date(2022, 1, 16), Date(2022, 1, 17), missing, missing],
    )
    @test _parse(s, f(; strict = false, exact = false)) == [Date(2022, 1, d) for d in 16:19]
    @test_throws PolarsError _parse(s, f())

    for value in ("a", "ab"), parse in (Strings.to_date, Strings.to_datetime)
        @test_throws PolarsError _parse(["2019-01-01", value], parse(col("a"); exact = false))
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_non_exact_strptime
@testset "Strings.to_datetime: exact = false, strict, with and without an offset" begin
    for (offset, format, T, day) in [
            ("+01:00", "%Y-%m-%dT%H:%M%z", ZonedDateTime, d -> _utc(2022, 1, d - 1, 23)),
            ("", "%Y-%m-%dT%H:%M", DateTime, d -> DateTime(2022, 1, d)),
        ]
        s = [
            "2022-01-16T00:00$offset", "2022-01-17T00:00$offset",
            "foo2022-01-18T00:00$offset", "b2022-01-19T00:00$(offset)ar",
        ]
        f(; kw...) = Strings.to_datetime(col("a"); format, kw...)
        r = _parse(s, f(; strict = false, exact = true))
        @test nonmissingtype(eltype(r)) == T
        @test isequal(collect(r), [day(16), day(17), missing, missing])
        r = _parse(s, f(; strict = false, exact = false))
        @test nonmissingtype(eltype(r)) == T
        @test r == day.(16:19)
        @test_throws PolarsError _parse(s, f())
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_to_date_all_inferred_date_patterns
# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_infer_missing_digit_in_time_16092
# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_dates_datetimes
# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_patterns_single
@testset "Strings.to_date / to_datetime: inferred patterns" begin
    for (s, expected) in [
            ("01-02-2024", Date(2024, 2, 1)), ("01.02.2024", Date(2024, 2, 1)),
            ("01/02/2024", Date(2024, 2, 1)), ("2024-02-01", Date(2024, 2, 1)),
            ("2024/02/01", Date(2024, 2, 1)), ("31-12-2024", Date(2024, 12, 31)),
            ("31.12.2024", Date(2024, 12, 31)), ("31/12/2024", Date(2024, 12, 31)),
            ("2024-12-31", Date(2024, 12, 31)), ("2024/12/31", Date(2024, 12, 31)),
        ]
        @test _parse([s], Strings.to_date(col("a"))) == [expected]
    end
    nine = DateTime(2024, 12, 4, 9, 8)
    for (s, expected) in [
            ("2024-12-04 09:08:00", nine), ("2024-12-4 9:8:0", nine),
            ("2024/12/04 9:8", nine), ("4/12/2024 9:8", nine),
            ("09-05-2019", DateTime(2019, 5, 9)), ("2018-09-05", DateTime(2018, 9, 5)),
            ("2018-09-05T04:05:01", DateTime(2018, 9, 5, 4, 5, 1)),
            ("2018-09-05T04:24:01.9", DateTime(2018, 9, 5, 4, 24, 1, 900)),
            ("2018-09-05T04:24:02.11", DateTime(2018, 9, 5, 4, 24, 2, 110)),
            ("2018-09-05T14:24:02.123", DateTime(2018, 9, 5, 14, 24, 2, 123)),
            ("2019-04-18T02:45:55.555000000", DateTime(2019, 4, 18, 2, 45, 55, 555)),
            ("2019-04-18T22:45:55.555123", DateTime(2019, 4, 18, 22, 45, 55, 555)),
        ]
        @test _parse([s], Strings.to_datetime(col("a"))) == [expected]
    end
    @test _parse(["2019-04-18T22:45:55.555123"], Dt.microsecond(Strings.to_datetime(col("a")))) == [555123]
    @test _parse(["2021-04-22", "2022-01-04 00:00:00"], Strings.to_datetime(col("a"))) ==
        [DateTime(2021, 4, 22), DateTime(2022, 1, 4)]
    # offset-aware patterns need a format here
    for s in (
            "2018-09-05T04:05:01+01:00", "2018-09-05T04:24:01.9+01:00",
            "2019-04-18T22:45:55.555123+01:00", "20190418T224555.555123+01:00", "20190418T224555.555123Z",
        )
        @test_throws PolarsError _parse([s], Strings.to_datetime(col("a")))
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_datetime_strptime_patterns_consistent
# py-polars: operations/namespaces/test_strptime.py::test_datetime_strptime_patterns_inconsistent
@testset "Strings.to_datetime infers one pattern for the column" begin
    s = [
        "2018-09-05", "2018-09-05T04:05:01", "2018-09-05T04:24:01.9", "2018-09-05T04:24:02.11",
        "2018-09-05T14:24:02.123", "2018-09-05T14:24:02.123Z", "2019-04-18T02:45:55.555000000",
        "2019-04-18T22:45:55.555123",
    ]
    r = collect(_parse(s, Strings.to_datetime(col("a"); strict = false)))
    @test ismissing.(r) == [i == 6 for i in 1:8]
    r = collect(_parse(["09-05-2019"; s], Strings.to_datetime(col("a"); strict = false)))
    @test ismissing.(r) == [i != 1 for i in 1:9]
    @test r[1] == DateTime(2019, 5, 9)
end

# py-polars: operations/namespaces/test_strptime.py::test_parse_negative_dates
# py-polars: operations/namespaces/test_strptime.py::test_short_formats
# py-polars: operations/namespaces/test_strptime.py::test_strptime_abbrev_month, ::test_full_month_name
# py-polars: operations/namespaces/test_strptime.py::test_single_digit_month, ::test_invalid_date_parsing_4898
# py-polars: operations/namespaces/test_strptime.py::test_strptime_subseconds_datetime
@testset "Strings.to_date / to_datetime: negative years, month names, short strings" begin
    for (s, format, time) in [
            ("-0031-04-24 22:13:20", "%Y-%m-%d %H:%M:%S", (22, 13, 20)),
            ("-0031-04-24", "%Y-%m-%d", (0, 0, 0)),
        ]
        parsed = Strings.to_datetime(col("a"); format, time_unit = :ms)
        parts = [only(_parse([s], f(parsed))) for f in (Dt.year, Dt.month, Dt.day, Dt.hour, Dt.minute, Dt.second)]
        @test parts == [-31, 4, 24, time...]
    end
    for (format, expected) in [("%Y", [missing, Date(2020, 1, 1)]), ("%bar", [missing, missing])]
        @test isequal(collect(_parse(["20202020", "2020"], Strings.to_date(col("a"); format, strict = false))), expected)
    end
    for (s, format, expected) in [
            ("Jul/2020", "%b/%Y", Date(2020, 7, 1)), ("Jan/2020", "%b/%Y", Date(2020, 1, 1)),
            ("02/Apr/2020", "%d/%b/%Y", Date(2020, 4, 2)), ("Dec/2020", "%b/%Y", DateTime(2020, 12, 1)),
            ("Nov/2020", "%b/%Y", DateTime(2020, 11, 1)), ("02/Feb/2020", "%d/%b/%Y", DateTime(2020, 2, 2)),
            ("2022-December-01", "%Y-%B-%d", DateTime(2022, 12, 1)),
            ("2022-1-1", "%Y-%m-%d", DateTime(2022, 1, 1)), ("2022-1-1", "%Y-%m-%d", Date(2022, 1, 1)),
        ]
        f = expected isa Date ? Strings.to_date : Strings.to_datetime
        r = _parse([s], f(col("a"); format))
        @test eltype(r) == typeof(expected) && r == [expected]
    end
    @test isequal(
        collect(_parse(["2022-09-18", "2022-09-50"], Strings.to_date(col("a"); format = "%Y-%m-%d", strict = false))),
        [Date(2022, 9, 18), missing],
    )
    @test _parse(["2023-02-05T05:10:10.074000"], Strings.to_datetime(col("a"); format = "%Y-%m-%dT%H:%M:%S%.f")) ==
        [DateTime(2023, 2, 5, 5, 10, 10, 74)]
end

# py-polars: operations/namespaces/test_strptime.py::test_date_parse_omit_day_month
@testset "Strings.to_date of a year and a month name" begin
    dates = [Date(2022, m, 1) for m in 1:12]
    full = ["2022 " * monthname(d) for d in dates]
    abbrev = ["2022 " * monthabbr(d) for d in dates]
    for (s, format) in [(full, "%Y %B"), (abbrev, "%Y %b"), (abbrev, "%Y %B")]
        @test _parse(s, Strings.to_date(col("a"); format)) == dates
    end
    for format in ("%Y %B", "%Y %b")
        @test _parse(dates, Strings.to_date(Dt.strftime(col("a"), format); format)) == dates
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_strptime_invalid_timezone
# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_ambiguous_or_non_existent
# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_ambiguous_earliest
# py-polars: operations/namespaces/test_strptime.py::test_strptime_ambiguous_earliest
# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_naive_format_and_time_zone
@testset "Strings.to_datetime, then Dt.replace_time_zone: ambiguous and non-existent times" begin
    aware = Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M:%S%z")
    @test_throws PolarsError _parse(["2020-01-01 00:00:00+01:00"], Dt.replace_time_zone(aware, "foo"))

    parsed = Strings.to_datetime(col("a"))
    @test_throws PolarsError _parse(["2021-11-07 01:00"], Dt.replace_time_zone(parsed, "America/Chicago"))
    for ambiguous in ("raise", "null")
        @test_throws PolarsError _parse(["2021-03-28 02:30"], Dt.replace_time_zone(parsed, "Europe/Warsaw"; ambiguous))
    end

    s, london = ["2020-10-25 01:00"], tz"Europe/London"
    for exact in (true, false)
        zoned(; kw...) = Dt.replace_time_zone(Strings.to_datetime(col("a"); exact), "Europe/London"; kw...)
        for (ambiguous, occurrence) in [("earliest", 1), ("latest", 2)]
            r = only(_parse(s, zoned(; ambiguous)))
            @test r == ZonedDateTime(DateTime(2020, 10, 25, 1), london, occurrence) && timezone(r) == london
        end
        @test_throws PolarsError _parse(s, zoned())
    end

    kathmandu = tz"Asia/Kathmandu"
    for format in ("%Y-%m-%d", nothing)
        r = only(_parse(["2020-01-01"], Dt.replace_time_zone(Strings.to_datetime(col("a"); format), "Asia/Kathmandu")))
        @test r == ZonedDateTime(DateTime(2020, 1, 1), kathmandu) && timezone(r) == kathmandu
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_strptime_incomplete_formats
# py-polars: operations/namespaces/test_strptime.py::test_strptime_complete_formats
@testset "Strings.to_datetime: incomplete and complete formats" begin
    for (s, format) in [
            ("2023-05-04|7", "%Y-%m-%d|%H"), ("2023-05-04|7", "%Y-%m-%d|%k"),
            ("2023-05-04|10", "%Y-%m-%d|%M"), ("2023-05-04|10", "%Y-%m-%d|%S"),
            ("2000-Jan-01 01 00 01", "%Y-%b-%d %I %M %S"), ("2000-Jan-01 01 00 01", "%Y-%b-%d %l %M %S"),
        ]
        @test_throws PolarsError _parse([s], Strings.to_datetime(col("a"); format))
    end
    one = DateTime(2000, 1, 1, 1, 0, 1)
    for (s, format, expected) in [
            ("2023-05-04|7:3", "%Y-%m-%d|%H:%M", DateTime(2023, 5, 4, 7, 3)),
            ("2023-05-04|10:03", "%Y-%m-%d|%H:%M", DateTime(2023, 5, 4, 10, 3)),
            [
                ("2000-Jan-01 01 00 01 am", "%Y-%b-%d $hour %M %S %P", one)
                    for hour in ("%I", "%_I", "%l")
            ]...,
            [
                ("2000-Jan-01 01 00 01 AM", "%Y-%b-%d $hour %M %S %p", one)
                    for hour in ("%I", "%_I", "%l")
            ]...,
        ]
        @test _parse([s], Strings.to_datetime(col("a"); format)) == [expected]
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_all_nulls_
# py-polars: operations/namespaces/test_strptime.py::test_strptime_empty_input_22214
@testset "Strings.to_date / to_datetime: only nulls, empty column" begin
    nulls = Union{Missing, String}[missing, missing]
    for (expr, T) in [
            (Strings.to_date(col("a")), Date), (Strings.to_date(col("a"); exact = false), Date),
            (Strings.to_datetime(col("a")), DateTime), (Strings.to_datetime(col("a"); exact = false), DateTime),
        ]
        r = _parse(nulls, expr)
        @test eltype(r) == Union{Missing, T}
        @test length(r) == 2 && all(ismissing, collect(r))
    end
    r = _parse(String[], Strings.to_date(col("a"); format = "%Y-%m-%d"))
    @test eltype(r) == Date && isempty(r)
    r = _parse(String[], Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M%#z"))
    @test eltype(r) == ZonedDateTime && isempty(r)
end

# py-polars: operations/namespaces/test_strptime.py::test_to_datetime_out_of_range_13401
# py-polars: operations/namespaces/test_strptime.py::test_out_of_ns_range_no_tu_specified_13592
# py-polars: operations/namespaces/test_strptime.py::test_wrong_format_percent
# py-polars: operations/namespaces/test_strptime.py::test_polars_parser_fooled_by_trailing_nonsense_22167
# py-polars: operations/namespaces/test_strptime.py::test_matching_strings_but_different_format_22495
@testset "Strings.to_date / to_datetime: strings that don't match the format" begin
    s = ["2020-January-01 12:34:66"]
    for time_unit in (:ms, :us, :ns)
        f(; kw...) = Strings.to_datetime(col("a"); format = "%Y-%B-%d %H:%M:%S", time_unit, kw...)
        @test_throws PolarsError _parse(s, f())
        @test isequal(collect(_parse(s, f(; strict = false))), [missing])
    end
    r = _parse(
        ["2022-08-31 00:00:00.0", "0920-09-18 00:00:00.0"],
        Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M:%S%.f"),
    )
    @test r == [DateTime(2022, 8, 31), DateTime(920, 9, 18)]
    @test_throws PolarsError _parse(["2019-01-01"], Strings.to_date(col("a"); format = "d%"))

    for (s, format) in [
            ("2025-04-06T18:57:42.77756192Z", "%Y-%m-%dT%H:%M:%S.%9fcabbagebananapotato"),
            ("2025-04-06T18:57:42.77756192Z", "%Y-%m-%dT%H:%M:%S.%9f#z"),
            ("2025-04-06T18:57:42.77Z", "%Y-%m-%dT%H:%M:%S.%3f#z"),
            ("2025-04-06T18:57:42.77123Z", "%Y-%m-%dT%H:%M:%S.%6f#z"),
            ("2025-04-06T18:57:42.777561920", "%Y-%m-%dT%H:%M:%S.%9fZ"),
        ]
        @test_throws PolarsError _parse([s], Strings.to_datetime(col("a"); format))
    end

    for value in (
            "31/12/2022", "banana", "12-345-678", "12-345-67", "12-345-6789", "123*45*678",
            "123x45x678", "123x45x678x",
        )
        @test isequal(collect(_parse([value], Strings.to_date(col("a"); format = "%Y-%m-%d", strict = false))), [missing])
    end
end

# py-polars: operations/namespaces/test_strptime.py::test_strptime_in_group_by
# py-polars: operations/namespaces/test_strptime.py::test_strptime_inexact_datetime_date_only_26713
@testset "Strings.to_date in agg; to_datetime of dates with exact = false" begin
    df = DataFrame((; g = [1, 2], a = ["AAA", "2025-01-01"]))
    parsed = min(Strings.to_date(filter(col("a"), col("a") != "AAA"); format = "%Y-%m-%d"))
    for maintain_order in (false, true)
        r = sort(collect(agg(group_by(lazy(df), "g"; maintain_order), parsed)), "g")
        @test nonmissingtype(eltype(r[:a])) == Date
        @test r[:g] == [1, 2] && isequal(collect(r[:a]), [missing, Date(2025, 1, 1)])
    end

    s = ["2024-01-01", "2025-06-03"]
    f(; kw...) = Strings.to_datetime(col("a"); format = "%Y-%m-%d", time_unit = :ns, kw...)
    @test _parse(s, f(; exact = false, strict = false)) == [DateTime(2024, 1, 1), DateTime(2025, 6, 3)]
    @test _parse(s, f()) == [DateTime(2024, 1, 1), DateTime(2025, 6, 3)]
    @test _physical(s, f(; exact = false)) == _physical(s, f())
end
