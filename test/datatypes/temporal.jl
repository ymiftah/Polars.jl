using TimeZones

_us(df, expr) = values_of(df, Dt.timestamp(expr))
_tz(name) = TimeZone(name, TimeZones.Class(:ALL))
_london(e; kw...) = Dt.replace_time_zone(e, "Europe/London"; kw...)
# a Datetime column of `unit` from the integers in `values`
_datetimes(values; unit = :us, time_zone = nothing) =
    cast_datetime(lit(values); time_unit = unit, time_zone)
_frame(; columns...) = DataFrame((; columns...))

# py-polars: datatypes/test_temporal.py::test_fill_null, ::test_fill_null_temporal
@testset "fill_null with temporal values" begin
    dtm = DateTime(2021, 1, 1)
    df = _frame(A = [dtm, missing])
    @test values_of(df, fill_null(col("A"), dtm)) == [dtm, dtm]
    @test values_of(df, fill_null(col("A"), lit(dtm))) == [dtm, dtm]
    df = _frame(a = [Date(2001, 1, 1), Date(2001, 1, 2), Date(2001, 1, 3), missing])
    for v in (Date(2001, 1, 4), lit(Date(2001, 1, 4)))
        @test values_of(df, fill_null(col("a"), v)) == Date(2001, 1, 1):Day(1):Date(2001, 1, 4)
    end
end

# py-polars: datatypes/test_temporal.py::test_series_add_timedelta, ::test_series_add_datetime
@testset "temporal arithmetic" begin
    expected = [DateTime(2027, 5, 19), DateTime(2054, 10, 4), DateTime(2082, 2, 19)]
    df = _frame(a = [DateTime(2000, 1, 1), DateTime(2027, 5, 19), DateTime(2054, 10, 4)])
    @test values_of(df, col("a") + Day(10_000)) == expected
    df = _frame(a = [Day(10_000), Day(20_000), Day(30_000)])
    @test values_of(df, col("a") + lit(DateTime(2000, 1, 1))) == expected
end

# py-polars: datatypes/test_temporal.py::test_from_pydatetime, ::test_timelike_init,
# ::test_from_dict_tu_consistency, ::test_auto_infer_time_zone, ::test_timedelta_timeunit_init
@testset "temporal columns from Julia values" begin
    values = [DateTime(2021, 1, 1), DateTime(2021, 1, 2), DateTime(2021, 1, 3), DateTime(2021, 1, 4, 12, 12), missing]
    dates = [Date(2021, 1, 1), Date(2021, 1, 2), Date(2021, 1, 3), missing]
    for (v, T) in ((values, DateTime), (dates, Date))
        df = _frame(name = v)
        @test names(df) == ["name"]
        @test eltype(df[:name]) == Union{Missing, T}
        @test isequal(collect(df[:name]), v)
    end
    for v in ([Day(1), Day(2)], [Date(2022, 1, 1), Date(2022, 1, 2)], [DateTime(2022, 1, 1), DateTime(2022, 1, 2)])
        @test collect(_frame(a = v)[:a]) == v
    end

    zdt = ZonedDateTime(2020, 8, 1, 12, tz"Asia/Shanghai")
    a = _frame(dt = [zdt])
    b = DataFrame([(dt = zdt,)])
    @test Tables.schema(a).types == Tables.schema(b).types == (ZonedDateTime,)
    @test _us(a, col("dt")) == _us(b, col("dt"))
    @test a[:dt][1] == zdt
    @test timezone(a[:dt][1]) == tz"Asia/Shanghai"

    td = (7 * 86400 + 45045) * 1_000_000 + 123456
    df = _frame(x = [Microsecond(td)], y = [Microsecond(td)], z = [Microsecond(td)])
    out = with_columns(df, Dt.cast_time_unit(col("x"); time_unit = :ms), Dt.cast_time_unit(col("z"); time_unit = :ns))
    @test out[:x] == [Millisecond(td ÷ 1000)]
    @test eltype(out[:x]) == Millisecond
    @test out[:y] == [Microsecond(td)]
    @test out[:z] == [Nanosecond(td * 1000)]
end

# py-polars: datatypes/test_temporal.py::test_int_to_python_datetime, ::test_int_to_python_timedelta,
# ::test_to_list, ::test_rows, ::test_to_dicts, ::test_tz_aware_get_idx_5010
@testset "integers to temporal values" begin
    df = with_columns(
        _frame(a = [100_000_000, 200_000_000]),
        alias(cast(col("a"), DateTime), "b"),
        alias(cast(col("a"), DateTime; time_unit = :ms), "c"),
        alias(cast(col("a"), DateTime; time_unit = :us), "d"),
        alias(cast(col("a"), DateTime; time_unit = :ns), "e"),
    )
    @test df[:b] == df[:d] == [DateTime(1970, 1, 1, 0, 1, 40), DateTime(1970, 1, 1, 0, 3, 20)]
    @test df[:c] == [DateTime(1970, 1, 2, 3, 46, 40), DateTime(1970, 1, 3, 7, 33, 20)]
    @test df[:e] == [DateTime(1970, 1, 1, 0, 0, 0, 100), DateTime(1970, 1, 1, 0, 0, 0, 200)]
    @test _us(df, col("c")) == [100_000_000_000, 200_000_000_000]
    @test _us(df, col("d")) == [100_000_000, 200_000_000]
    @test _us(df, col("e")) == [100_000, 200_000]

    df = with_columns(
        _frame(a = [100_001, 200_002]),
        alias(cast(col("a"), Microsecond), "b"),
        alias(cast_duration(col("a"); time_unit = :ms), "c"),
        alias(cast_duration(col("a"); time_unit = :us), "d"),
        alias(cast_duration(col("a"); time_unit = :ns), "e"),
    )
    @test df[:b] == df[:d] == [Microsecond(100_001), Microsecond(200_002)]
    @test df[:c] == [Millisecond(100_001), Millisecond(200_002)]
    @test df[:e] == [Nanosecond(100_001), Nanosecond(200_002)]
    for name in ("c", "d", "e")
        @test values_of(df, cast(col(name), Int64)) == [100_001, 200_002]
    end

    now_ = DateTime(2026, 3, 4, 5, 6, 7, 891)
    df = with_columns(
        _frame(a = [now_], b = [Date(now_)], c = [Time(now_)], d = [Second(129_600)]),
        cast(col("a"), DateTime; time_unit = :ns), cast_duration(col("d"); time_unit = :ns),
    )
    @test df[:a] == [now_]
    @test df[:b] == [Date(now_)]
    @test df[:c] == [Time(now_)]
    @test df[:d] == [Second(129_600)]
    @test eltype(df[:d]) == Nanosecond

    when = 1_641_009_600 # 2022-01-01 12:00 in Shanghai
    z = values_of(_frame(a = [when]), cast_datetime(col("a") * 1_000_000; time_zone = "Asia/Shanghai"))[1]
    @test z == ZonedDateTime(2022, 1, 1, 12, tz"Asia/Shanghai")
    @test TimeZones.zdt2unix(Int, z) == when
end

# py-polars: datatypes/test_temporal.py::test_date_comp, ::test_datetime_comp_tz_aware,
# ::test_datetime_comp_tz_aware_invalid
@testset "comparing temporal values" begin
    for (one, two) in (
            (Date(2001, 1, 1), Date(2001, 1, 2)), (DateTime(2001, 1, 1), DateTime(2001, 1, 2)),
            (Time(20, 10), Time(20, 10, 1)),
        )
        df = _frame(a = [one, two])
        @test values_of(df, col("a") == one) == [true, false]
        @test values_of(df, col("a") < two) == [true, false]
    end

    kath = "Asia/Kathmandu"
    df = select(_frame(a = [DateTime(2020, 1, 1), DateTime(2020, 1, 2)]), Dt.replace_time_zone(col("a"), kath))
    @test values_of(df, col("a") > Dt.replace_time_zone(lit(DateTime(2020, 1, 1)), kath)) == [false, true]
    @test_throws PolarsError select(df, col("a") > DateTime(2020, 1, 1))
end

# py-polars: datatypes/test_temporal.py::test_datetime_consistency
@testset "microseconds survive literals, casts and time zones" begin
    us = 1_657_017_045_123_455
    df = select(_frame(date = [us]), cast_datetime(col("date")))
    literal = _datetimes(us)
    @test _us(df, literal) == [us]
    @test _us(filter(df, col("date") == literal), col("date")) == [us]

    chi = tz"America/Chicago"
    z = [
        ZonedDateTime(DateTime(2021, 11, 7), chi), ZonedDateTime(DateTime(2021, 11, 7, 1), chi, 1),
        ZonedDateTime(DateTime(2021, 11, 7, 1), chi, 2), ZonedDateTime(DateTime(2021, 11, 7, 2), chi),
    ]
    @test values_of(_frame(dtm = z), Dt.convert_time_zone(col("dtm"), "America/Chicago")) == z
end

# py-polars: datatypes/test_temporal.py::test_temporal_dtypes_map_elements
@testset "map_elements to temporal types" begin
    df = select(
        _frame(timestamp = [1284286794000, missing, 1234567890000]),
        cast_datetime(col("timestamp"); time_unit = :ms),
    )
    constant = DateTime(2010, 9, 12)
    part(T) = x -> ismissing(x) ? missing : T(x)
    for skip_nulls in (true, false)
        out = with_columns(
            df,
            alias(map_elements(_ -> constant, col("timestamp"); skip_nulls, return_type = DateTime), "const_dtm"),
            alias(map_elements(part(Date), col("timestamp"); skip_nulls, return_type = Date), "date"),
            alias(map_elements(part(Time), col("timestamp"); skip_nulls, return_type = Time), "time"),
        )
        @test isequal(collect(out[:const_dtm]), [constant, skip_nulls ? missing : constant, constant])
        @test isequal(collect(out[:date]), [Date(2010, 9, 12), missing, Date(2009, 2, 13)])
        @test isequal(collect(out[:time]), [Time(10, 19, 54), missing, Time(23, 31, 30)])
    end
end

# py-polars: datatypes/test_temporal.py::test_datetime_instance_selection, ::test_series_is_temporal
@testset "selecting temporal columns" begin
    units = (:ns, :us, :ms)
    one = _frame(x = [1])
    df = select(
        one,
        (alias(datetime_range(DateTime(2020, 1, 1), DateTime(2020, 5, 1); interval = "1mo", time_unit = u), String(u)) for u in units)...,
    )
    @test names(select(df, Selectors.datetime())) == ["ns", "us", "ms"]
    @test names(select(with_columns(df, lit(1) |> alias("i")), Selectors.all() - Selectors.datetime())) == ["i"]

    null = _frame(i = Union{Missing, Int}[missing])
    df = select(
        null,
        alias(cast(col("i"), Date), "date"), alias(cast(col("i"), Time), "time"),
        alias(cast_datetime(col("i")), "datetime"), alias(cast_duration(col("i")), "duration"),
        alias(cast_datetime(col("i"); time_zone = "UTC"), "utc"),
        alias(cast_datetime(col("i"); time_unit = :ns, time_zone = "Europe/Amsterdam"), "ams"),
        col("i"),
    )
    @test names(select(df, Selectors.temporal())) == ["date", "time", "datetime", "duration", "utc", "ams"]
end

# py-polars: datatypes/test_temporal.py::test_logical_nested_take
@testset "sort carries nested temporal values" begin
    df = _frame(
        ix = [2, 1],
        del = [[Day(10)], [Day(10)]],
        str = [[(a = Time(10),)], [(a = Time(10),)]],
    )
    out = sort(df, col("ix"))
    @test collect(out[:ix]) == [1, 2]
    @test collect(out[:del]) == [[Day(10)], [Day(10)]]
    @test collect(out[:str]) == [[(a = Time(10),)], [(a = Time(10),)]]
end

# py-polars: datatypes/test_temporal.py::test_replace_time_zone, ::test_replace_time_zone_non_existent_null,
# ::test_invalid_non_existent, ::test_replace_time_zone_from_to
@testset "replace_time_zone" begin
    out = with_columns(_frame(a = [DateTime(2022, 9, 25, 14)]), alias(Dt.replace_time_zone(col("a"), "America/New_York"), "b"))
    @test out[:a] == [DateTime(2022, 9, 25, 14)]
    @test out[:b] == [ZonedDateTime(2022, 9, 25, 14, tz"America/New_York")]

    df = select(_frame(a = ["2021-03-28 02:30", "2021-03-28 03:30"]), Strings.to_datetime(col("a")))
    @test isequal(
        values_of(df, Dt.replace_time_zone(col("a"), "Europe/Warsaw"; non_existent = :null)),
        [missing, ZonedDateTime(2021, 3, 28, 3, 30, tz"Europe/Warsaw")],
    )
    @test_throws ErrorException Dt.replace_time_zone(col("a"), "Europe/Warsaw"; non_existent = :cabbage)

    midnight = DateTime(2020, 1, 1)
    df = select(_frame(a = ["2020-01-01"]), Strings.to_datetime(col("a"); time_unit = :us))
    for from in ("Asia/Seoul", nothing), to in ("America/Barbados", nothing)
        v = values_of(df, Dt.replace_time_zone(Dt.replace_time_zone(col("a"), from), to))
        @test v == [to === nothing ? midnight : ZonedDateTime(midnight, TimeZone(to))]
    end
end

# py-polars: datatypes/test_temporal.py::test_replace_time_zone_ambiguous_with_ambiguous,
# ::test_replace_time_zone_ambiguous_raises
@testset "replace_time_zone of an ambiguous time" begin
    df = select(_frame(a = ["2018-10-28 02:30:00"]), Strings.to_datetime(col("a")))
    local_ = DateTime(2018, 10, 28, 2, 30)
    for (ambiguous, i) in (("earliest", 1), ("latest", 2))
        @test values_of(df, Dt.replace_time_zone(col("a"), "Europe/Brussels"; ambiguous)) ==
            [ZonedDateTime(local_, tz"Europe/Brussels", i)]
    end
    @test_throws PolarsError select(df, Dt.replace_time_zone(col("a"), "Europe/Brussels"))
end

# py-polars: datatypes/test_temporal.py::test_replace_time_zone_ambiguous_null,
# ::test_invalid_ambiguous_value_in_expression, ::test_single_ambiguous_null,
# ::test_ambiguous_expressions
@testset "ambiguous given per row" begin
    one_am = DateTime(2020, 10, 25, 1)
    london = tz"Europe/London"
    both = [ZonedDateTime(one_am, london, 1), ZonedDateTime(one_am, london, 2)]
    df = _frame(a = [one_am, one_am, one_am, missing], b = ["earliest", "latest", "null", "raise"])
    @test all(ismissing, values_of(df, _london(col("a"); ambiguous = "null")))

    @test isequal(values_of(df, _london(col("a"); ambiguous = col("b"))), [both; missing; missing])
    bad = _frame(a = [one_am, one_am], b = ["earliest", "cabbage"])
    @test_throws PolarsError select(bad, _london(col("a"); ambiguous = col("b")))
    null = _frame(ts = [DateTime(2020, 10, 2, 1, 1)], ambiguous = Union{String, Missing}[missing])
    @test isequal(values_of(null, _london(col("ts"); ambiguous = col("ambiguous"))), [missing])

    two = _frame(ts = ["2020-10-25 01:00", "2020-10-25 01:00"], ambiguous = ["earliest", "latest"])
    parsed = Strings.to_datetime(col("ts"); format = "%Y-%m-%d %H:%M")
    @test values_of(two, _london(parsed; ambiguous = col("ambiguous"))) == both
    naive = _frame(ts = [one_am, one_am], ambiguous = ["earliest", "latest"])
    @test values_of(naive, Dt.truncate(_london(col("ts"); ambiguous = col("ambiguous")), "1h")) == both
    @test values_of(naive, _london(col("ts"); ambiguous = col("ambiguous"))) == both
    parts = _frame(year = [2020, 2020], ambiguous = ["earliest", "latest"])
    @test values_of(
        parts, datetime(col("year"), 10, 25; hour = 1, time_zone = "Europe/London", ambiguous = col("ambiguous"))
    ) == both
end

# py-polars: datatypes/test_temporal.py::test_strptime_with_tz, ::test_strptime_empty,
# ::test_strptime_with_invalid_tz, ::test_strptime_unguessable_format,
# ::test_convert_time_zone_invalid, ::test_convert_time_zone_on_tz_naive,
# ::test_convert_time_zone_lazy_schema, ::test_to_string_invalid_format
@testset "parsing into and converting between time zones" begin
    df = _frame(a = ["2020-01-01 03:00:00"])
    @test values_of(df, Dt.replace_time_zone(Strings.to_datetime(col("a")), "Africa/Monrovia")) ==
        [ZonedDateTime(2020, 1, 1, 3, tz"Africa/Monrovia")]

    empty = _frame(a = Union{String, Missing}[missing])
    out = select(empty, Dt.replace_time_zone(Strings.to_datetime(col("a"); time_unit = :us), "Europe/London"))
    @test eltype(out[:a]) == Union{Missing, ZonedDateTime}
    @test isequal(collect(out[:a]), [missing])

    df = _frame(a = [DateTime(2020, 1, 1)])
    utc = Dt.replace_time_zone(col("a"), "UTC")
    @test_throws PolarsError select(df, Dt.convert_time_zone(utc, "foo"))
    @test_throws PolarsError select(df, Dt.to_string(col("a"), "%z"))
    kathmandu = [ZonedDateTime(2020, 1, 1, 5, 45, tz"Asia/Kathmandu")]
    @test values_of(df, Dt.convert_time_zone(col("a"), "Asia/Kathmandu")) == kathmandu
    @test values_of(df, Dt.convert_time_zone(utc, "Asia/Kathmandu")) == kathmandu
end

# py-polars: datatypes/test_temporal.py::test_truncate_expr
@testset "truncate by a column" begin
    df = _frame(
        date = [DateTime(2022, 11, 14), DateTime(2023, 10, 11), DateTime(2022, 3, 20, 5, 7, 18), DateTime(2022, 4, 3, 13, 30, 32)],
        every = ["1y", "1mo", "1m", "1s"],
    )
    @test values_of(df, Dt.truncate(col("date"), col("every"))) ==
        [DateTime(2022, 1, 1), DateTime(2023, 10, 1), DateTime(2022, 3, 20, 5, 7), DateTime(2022, 4, 3, 13, 30, 32)]
    @test values_of(df, Dt.truncate(col("date"), lit("1mo"))) ==
        [DateTime(2022, 11, 1), DateTime(2023, 10, 1), DateTime(2022, 3, 1), DateTime(2022, 4, 1)]
end

# py-polars: datatypes/test_temporal.py::test_misc_precision_any_value_conversion
@testset "temporal values read back exactly" begin
    stamps = (
        (:us, DateTime(2514, 5, 30, 1, 53, 4, 986)), (:ms, DateTime(2243, 1, 1, 0, 0, 0, 1)),
        (:ns, DateTime(2256, 1, 1, 0, 0, 0, 1)),
    )
    frames = [(select(_frame(a = [dt]), Dt.cast_time_unit(col("a"); time_unit = tu)), dt) for (tu, dt) in stamps]
    read_zoned(df, zone) = select(df, Dt.replace_time_zone(col("a"), zone))[:a][1]
    for (df, dt) in frames
        @test df[:a] == [dt]
        for zone in ("UTC", "Asia/Kathmandu")
            @test read_zoned(df, zone) == ZonedDateTime(dt, TimeZone(zone))
        end
    end
    # TimeZones.jl calls these names "legacy"
    for zone in ("Pacific/Samoa", "Etc/UTC")
        @test read_zoned(frames[1][1], zone) == ZonedDateTime(stamps[1][2], _tz(zone))
    end
    # broken: TimeZones.jl's tables end in 2037, so zones with DST can't be read after that
    for zone in ("America/New_York", "Europe/Lisbon", "Pacific/Norfolk", "Europe/Amsterdam")
        @test_broken read_zoned(frames[1][1], zone) isa ZonedDateTime
    end
end

# py-polars: datatypes/test_temporal.py::test_convert_pandas_timezone_info_fixed_offset, ::test_read_utc_times_parquet, ::test_timezone,
# ::test_timezone_ignore_error, ::test_microseconds_accuracy
@testset "zoned values from other sources" begin
    # polars has no fixed offsets
    fixed = ZonedDateTime(2020, 1, 1, tz"UTC-05:00")
    @test _frame(date = [fixed])[:date] == [fixed]
    @test timezone(_frame(date = [fixed])[:date][1]) == tz"UTC"

    path = joinpath(mktempdir(), "utc.parquet")
    hours = ZonedDateTime.(DateTime(2022, 1, 1):Hour(1):DateTime(2022, 1, 1, 10), tz"UTC")
    write_parquet(path, _frame(Timestamp = hours))
    @test read_parquet(path)[:Timestamp] == hours

    # a naive and a zoned column of the same instants hold the same integers
    df = select(
        _frame(a = [1000, 2000]),
        alias(cast_datetime(col("a"); time_unit = :ms), "naive"),
        alias(cast_datetime(col("a"); time_unit = :ms, time_zone = "America/New_York"), "zoned"),
    )
    @test eltype(df[:naive]) == DateTime
    @test eltype(df[:zoned]) == ZonedDateTime
    @test values_of(df, cast(col("naive"), Int64)) == values_of(df, cast(col("zoned"), Int64)) == [1000, 2000]

    @test_throws PolarsError select(_frame(a = [DateTime(2025, 1, 1)]), cast_datetime(col("a"); time_zone = "non-existent"))

    us = [19_880_899_200_123_456, 26_192_246_400_456_789] # 2600-01-01 and 2800-01-01
    @test _us(_frame(t = us), cast_datetime(col("t"))) == us
    @test values_of(_frame(t = us), cast_datetime(col("t"))) == DateTime.([2600, 2800], 1, 1, 0, 0, 0, [123, 456])
end

@testset "date_diff" begin
    df = DataFrame((; a = [Date(2024, 1, 31), Date(2024, 3, 1), missing], b = [Date(2024, 2, 29), Date(2023, 2, 28), Date(2024, 1, 1)]))
    f(expr) = values_of(df, expr)
    for (unit, days) in (:day => [29, -367], :week => [4, -52], :month => [1, -13], "quarter" => [0, -4], :year => [0, -1])
        @test isequal(f(date_diff("a", "b", unit)), [days; missing])
    end
    @test f(date_diff(Date(2020, 1, 1), "b", :year)) == [4, 3, 4]
    times = DataFrame((; a = [DateTime(2024, 1, 1, 23), DateTime(2024, 1, 2)], b = [DateTime(2024, 1, 2, 1), DateTime(2024, 1, 1)]))
    @test values_of(times, date_diff(col("a"), "b", :day)) == [1, -1] # the days between the dates, whatever the time
    @test_throws "unknown" f(date_diff("a", "b", :decade))
end
