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
    for format in ("%Y-%m-%d %H:%M:%S%.f", nothing)
        @test _parse(one, Dt.strftime(Strings.to_datetime(col("a"); format, time_unit = :ns), "%f")) == ["123456789"]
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
@testset "Strings.to_datetime: exact = false, strict, with an offset" begin
    s = ["2022-01-16T00:00+01:00", "2022-01-17T00:00+01:00", "foo2022-01-18T00:00+01:00", "b2022-01-19T00:00+01:00ar"]
    f(; kw...) = Strings.to_datetime(col("a"); format = "%Y-%m-%dT%H:%M%z", kw...)
    @test _parse(s, f(; strict = false, exact = false)) == [_utc(2022, 1, d - 1, 23) for d in 16:19]
    @test_throws PolarsError _parse(s, f())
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
@testset "Strings.to_date / to_datetime: strings that don't match the format" begin
    s = ["2020-January-01 12:34:66"]
    f(; kw...) = Strings.to_datetime(col("a"); format = "%Y-%B-%d %H:%M:%S", kw...)
    @test_throws PolarsError _parse(s, f())
    @test isequal(collect(_parse(s, f(; strict = false))), [missing])
    r = _parse(
        ["2022-08-31 00:00:00.0", "0920-09-18 00:00:00.0"],
        Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M:%S%.f"),
    )
    @test r == [DateTime(2022, 8, 31), DateTime(920, 9, 18)]
    @test_throws PolarsError _parse(["2019-01-01"], Strings.to_date(col("a"); format = "d%"))
end

@testset "Strings.to_time" begin
    df = DataFrame((; t = ["01:02:03", "23:59:59.123456789", missing, "1:2", "bad"], u = ["01h02", "23h59", missing, "7h08", "9h9"]))
    # py-polars: operations/namespaces/string/test_string.py::test_str_to_time, with fractions of a second
    @test isequal(
        collect(select(head(df, 3), col("t") |> Strings.to_time)[:t]),
        [Time(1, 2, 3), Time(23, 59, 59, 123, 456, 789), missing]
    )
    @test isequal(
        collect(select(df, Strings.to_time(col("t"); strict = false))[:t]),
        [Time(1, 2, 3), Time(23, 59, 59, 123, 456, 789), missing, missing, missing]
    )
    @test isequal(
        collect(select(df, col("u") |> Strings.to_time(; format = "%Hh%M"))[:u]),
        [Time(1, 2), Time(23, 59), missing, Time(7, 8), Time(9, 9)]
    )
    @test all(ismissing, select(df, Strings.to_time(col("t"); format = "%Hh%M", strict = false))[:t])
    @test_throws PolarsError select(df, Strings.to_time(col("t")))
    @test_throws PolarsError select(DataFrame((; n = [1])), Strings.to_time(col("n")))
end

@testset "Strings.to_datetime: zone, unit and ambiguous times as in Python" begin
    df = DataFrame(
        (;
            u = ["2024-10-27 02:30", "2024-06-01 12:00", missing],
            m = ["2024-01-01 00:00:00.123", "2024-01-01 00:00:01.500", missing],
        )
    )
    u, m, format = col("u"), col("m"), "%Y-%m-%d %H:%M"
    column(e) = select(df, alias(e, "r"))["r"]
    utc(e) = collect(column(e |> Dt.convert_time_zone("UTC") |> Dt.replace_time_zone(nothing)))
    in_paris(; options...) = Strings.to_datetime(u, format; time_zone = "Europe/Paris", options...)
    @test isequal(utc(in_paris(ambiguous = "earliest")), [DateTime(2024, 10, 27, 0, 30), DateTime(2024, 6, 1, 10), missing])
    @test isequal(utc(in_paris(ambiguous = lit("latest"))), [DateTime(2024, 10, 27, 1, 30), DateTime(2024, 6, 1, 10), missing])
    @test_throws "is ambiguous in time zone" in_paris() |> utc
    # Without a zone, nothing is ambiguous.
    @test isequal(column(Strings.to_datetime(u, format; ambiguous = lit("latest"))), column(Strings.to_datetime(u, format)))
    # The digits of the format decide on the unit, unless there is one.
    unit(e) = isempty(names(select(select(df, alias(e, "r")), Selectors.datetime(:ms)))) ? :us : :ms
    @test unit(Strings.to_datetime(m, "%Y-%m-%d %H:%M:%S%.3f")) == :ms
    @test unit(Strings.to_datetime(m, "%Y-%m-%d %H:%M:%S%.f")) == :us
    @test unit(Strings.to_datetime(m, "%Y-%m-%d %H:%M:%S%.3f"; time_unit = :us)) == :us
    @test unit(Strings.to_datetime(m)) == :us && unit(Strings.to_datetime(m; time_unit = :ms)) == :ms
    seconds = collect(column(Dt.second(Strings.to_datetime(m); fractional = true)))
    @test seconds[1] ≈ 0.123 && seconds[2] == 1.5 && ismissing(seconds[3])
    @test isequal(collect(column(Dt.second(Strings.to_datetime(m)))), [0, 1, missing])
end
