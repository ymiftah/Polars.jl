using TimeZones

_column(df, expr) = collect(select(df, expr)[1])
_us(df, expr) = _column(df, Dt.timestamp(expr))
_tz(name) = TimeZone(name, TimeZones.Class(:ALL))
_london(e; kw...) = Dt.replace_time_zone(e, "Europe/London"; kw...)
# a Datetime column of `unit` from the integers in `values`
_datetimes(values; unit = :us, time_zone = nothing) =
    cast_datetime(lit(values); time_unit = unit, time_zone)
_frame(; columns...) = DataFrame((; columns...))
_range(a, b, interval; kw...) = select(_frame(x = [1]), alias(datetime_range(a, b; interval, kw...), "dt"))

# py-polars: datatypes/test_temporal.py::test_fill_null, ::test_fill_null_temporal
@testset "fill_null with temporal values" begin
    dtm = DateTime(2021, 1, 1)
    df = _frame(A = [dtm, missing])
    @test _column(df, fill_null(col("A"), dtm)) == [dtm, dtm]
    @test _column(df, fill_null(col("A"), lit(dtm))) == [dtm, dtm]
    df = _frame(a = [Date(2001, 1, 1), Date(2001, 1, 2), Date(2001, 1, 3), missing])
    for v in (Date(2001, 1, 4), lit(Date(2001, 1, 4)))
        @test _column(df, fill_null(col("a"), v)) == Date(2001, 1, 1):Day(1):Date(2001, 1, 4)
    end

    # one column per dtype and time unit, filled frame-wide by one value of each kind
    base = 1_700_000_000_123_456
    n = [base, missing]
    raw = _frame(a = n, b = n, c = n, d = n, e = [1, missing], f = [2, missing], g = n, h = n, i = n, j = n)
    df = select(
        raw,
        cast_datetime(col("a")), cast_datetime(floor_div(col("b"), lit(1000)); time_unit = :ms),
        cast_datetime(col("c")), cast_datetime(col("d") * 1000; time_unit = :ns),
        cast(col("e"), Date), cast(col("f") * 1_000_000_000, Time),
        cast_duration(col("g")), cast_duration(floor_div(col("h"), lit(1000)); time_unit = :ms),
        cast_duration(col("i")), cast_duration(col("j") * 1000; time_unit = :ns),
    )
    td = (7 * 86400 + 45045) * 1_000_000 + 123456
    lf = lazy(df)
    # upstream fills µs and ns columns with ...999999µs, which a `DateTime` can't hold
    for v in (DateTime(2023, 12, 31, 23, 59, 59, 999), Microsecond(td), Date(2023, 12, 31), Time(23, 59, 59))
        lf = fill_null(lf, v)
    end
    out = collect(lf)
    ms = 1_704_067_199_999
    expected = (
        a = ms * 1000, b = ms, c = ms * 1000, d = ms * 1_000_000, e = 19722, f = 86_399_000_000_000,
        g = td, h = td ÷ 1000, i = td, j = td * 1000,
    )
    for (name, v) in pairs(expected)
        @test _column(out, cast(col(String(name)), Int64))[2] == v
    end
    @test eltype(out[:g]) == Microsecond
    @test eltype(out[:h]) == Millisecond
    @test eltype(out[:j]) == Nanosecond
end

# py-polars: datatypes/test_temporal.py::test_filter_date, ::test_filter_time, ::test_duration_filter
@testset "filtering temporal columns" begin
    df = select(
        _frame(date = ["2020-01-02", "2020-01-03", "2020-01-04"], index = [1, 2, 3]),
        Strings.to_date(col("date"); format = "%Y-%m-%d"), col("index"),
    )
    @test df[:date] == Date(2020, 1, 2):Day(1):Date(2020, 1, 4)
    kept(e) = collect(filter(df, e)[:index])
    for T in (DateTime, Date)
        @test kept(col("date") <= lit(T(2019, 1, 3))) == []
        @test kept(col("date") < lit(T(2020, 1, 4))) == [1, 2]
        @test kept(col("date") < lit(T(2020, 1, 5))) == [1, 2, 3]
    end

    times = [Time(8), Time(9), Time(10)]
    df = _frame(t = times)
    @test collect(filter(df, col("t") <= lit(Time(7)))[:t]) == []
    @test collect(filter(df, col("t") < lit(Time(11)))[:t]) == times
    @test collect(filter(df, col("t") < lit(Time(10)))[:t]) == times[1:2]

    df = with_columns(
        _frame(start_date = fill(Date(2022, 1, 1), 3), end_date = [Date(2022, 1, 7), Date(2022, 2, 20), Date(2023, 1, 1)]),
        alias(col("end_date") - col("start_date"), "time_passed"),
    )
    out = filter(df, col("time_passed") < Day(30))
    @test out[:end_date] == [Date(2022, 1, 7)]
    @test out[:time_passed] == [Day(6)]
    out = filter(df, col("time_passed") >= Day(30))
    @test out[:end_date] == [Date(2022, 2, 20), Date(2023, 1, 1)]
    @test out[:time_passed] == [Day(50), Day(365)]
end

# py-polars: datatypes/test_temporal.py::test_series_add_timedelta, ::test_series_add_datetime,
# ::test_diff_datetime, ::test_date_timedelta, ::test_tz_datetime_duration_arithm_5221,
# ::test_cast_time_to_duration
@testset "temporal arithmetic" begin
    expected = [DateTime(2027, 5, 19), DateTime(2054, 10, 4), DateTime(2082, 2, 19)]
    df = _frame(a = [DateTime(2000, 1, 1), DateTime(2027, 5, 19), DateTime(2054, 10, 4)])
    @test _column(df, col("a") + Day(10_000)) == expected
    df = _frame(a = [Day(10_000), Day(20_000), Day(30_000)])
    @test _column(df, col("a") + lit(DateTime(2000, 1, 1))) == expected

    df = _frame(timestamp = [Date(2021, 2, 1), Date(2021, 3, 1), Date(2850, 4, 1)], char = ["a", "a", "b"])
    out = _column(df, over(diff(col("timestamp")), col("char"); mapping_strategy = :join))
    @test isequal(out[1], out[2])
    @test isequal(out[1], [missing, Day(28)])

    df = _frame(date = [Date(2001, 1, 1), Date(2001, 1, 2), Date(2001, 1, 3)])
    out = with_columns(df, alias(col("date") + Day(1), "plus"), alias(col("date") - Day(1), "minus"))
    @test out[:plus] == Date(2001, 1, 2):Day(1):Date(2001, 1, 4)
    @test out[:minus] == Date(2000, 12, 31):Day(1):Date(2001, 1, 2)

    df = _frame(run_datetime = [ZonedDateTime(2022, 1, 1, tz"UTC"), ZonedDateTime(2022, 1, 2, tz"UTC")])
    out = with_columns(df, col("run_datetime") + duration(days = 1))
    @test out[:run_datetime] == [ZonedDateTime(2022, 1, 2, tz"UTC"), ZonedDateTime(2022, 1, 3, tz"UTC")]

    @test _column(_frame(a = [Time(0, 0, 2)]), cast_duration(col("a"))) == [Second(2)]
end

# py-polars: datatypes/test_temporal.py::test_from_pydatetime, ::test_timelike_init,
# ::test_timedelta_from, ::test_from_dict_tu_consistency, ::test_auto_infer_time_zone,
# ::test_timedelta_timeunit_init, ::test_agg_logical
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

    a = _frame(A = [1, 2], B = [Second(4633), Second(50)])
    b = DataFrame([(A = 1, B = Second(4633)), (A = 2, B = Second(50))])
    @test collect(a[:A]) == collect(b[:A]) == [1, 2]
    @test collect(a[:B]) == collect(b[:B]) == [Second(4633), Second(50)]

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

    df = _frame(a = [Date(2001, 1, 1), Date(2002, 1, 1)])
    @test _column(df, max(col("a"))) == [Date(2002, 1, 1)]
    @test _column(df, min(col("a"))) == [Date(2001, 1, 1)]
end

# py-polars: datatypes/test_temporal.py::test_int_to_python_datetime, ::test_int_to_python_timedelta,
# ::test_to_list, ::test_rows, ::test_to_dicts, ::test_from_time_arrow,
# ::test_temporal_downcast_construction_19309, ::test_tz_aware_get_idx_5010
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
    for (f, k) in ((Dt.total_milliseconds, 1), (Dt.total_microseconds, 1000), (Dt.total_nanoseconds, 1_000_000))
        @test _column(df, f(cast_duration(col("a")))) == [100_000, 200_000] .* k
    end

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
        @test _column(df, cast(col(name), Int64)) == [100_001, 200_002]
    end

    days = [123543, 283478, 1243]
    df = _frame(d = days, t = days .* 1_000_000)
    @test _column(df, cast(col("d"), Date))[1] == Date(2308, 4, 2)
    @test _column(df, cast(col("t"), DateTime))[1] == DateTime(1970, 1, 2, 10, 19, 3)
    @test _column(df, Dt.with_time_unit(cast(col("t"), DateTime); time_unit = :ns))[1] ==
        DateTime(1970, 1, 1, 0, 2, 3, 543)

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

    @test _column(_frame(times = [10, 20, 30]), cast(col("times") * 1_000_000_000, Time)) ==
        [Time(0, 0, 10), Time(0, 0, 20), Time(0, 0, 30)]

    # µs to ms rounds down, also before 1970
    df = _frame(a = [-31_535_999_999_999, -1, 0, 1])
    e = Dt.cast_time_unit(cast_datetime(col("a")); time_unit = :ms)
    @test _column(df, cast(e, Int64)) == [-31_536_000_000, -1, 0, 0]
    @test _column(df, e) ==
        [DateTime(1969, 1, 1), DateTime(1969, 12, 31, 23, 59, 59, 999), DateTime(1970, 1, 1), DateTime(1970, 1, 1)]

    when = 1_641_009_600 # 2022-01-01 12:00 in Shanghai
    z = _column(_frame(a = [when]), cast_datetime(col("a") * 1_000_000; time_zone = "Asia/Shanghai"))[1]
    @test z == ZonedDateTime(2022, 1, 1, 12, tz"Asia/Shanghai")
    @test TimeZones.zdt2unix(Int, z) == when
end

# py-polars: datatypes/test_temporal.py::test_date_comp, ::test_datetime_comp_tz_aware,
# ::test_datetime_comp_tz_aware_invalid
@testset "comparing temporal values" begin
    for (one, two) in (
            (Date(2001, 1, 1), Date(2001, 1, 2)), (DateTime(2001, 1, 1), DateTime(2001, 1, 2)),
            (Time(20, 10), Time(20, 10, 1)), (Date(201, 1, 1), Date(201, 1, 2)), (Date(5001, 1, 1), Date(5001, 1, 2)),
        )
        df = _frame(a = [one, two])
        @test _column(df, col("a") == one) == [true, false]
        @test _column(df, col("a") == two) == [false, true]
        @test _column(df, col("a") != one) == [false, true]
        @test _column(df, col("a") > one) == [false, true]
        @test _column(df, col("a") >= one) == [true, true]
        @test _column(df, col("a") < one) == [false, false]
        @test _column(df, col("a") <= one) == [true, false]
    end

    kath = "Asia/Kathmandu"
    df = select(_frame(a = [DateTime(2020, 1, 1), DateTime(2020, 1, 2)]), Dt.replace_time_zone(col("a"), kath))
    @test _column(df, col("a") > Dt.replace_time_zone(lit(DateTime(2020, 1, 1)), kath)) == [false, true]
    @test_throws PolarsError select(df, col("a") > DateTime(2020, 1, 1))
end

# py-polars: datatypes/test_temporal.py::test_datetime_consistency
@testset "microseconds survive literals, casts and time zones" begin
    us = 1_657_017_045_123_455
    df = select(_frame(date = [us]), cast_datetime(col("date")))
    literal = _datetimes(us)
    @test _us(df, literal) == [us]
    @test _us(filter(df, col("date") == literal), col("date")) == [us]
    out = select(
        df, col("date"), alias(literal, "dt"),
        alias(cast(literal, DateTime; time_unit = :ms), "dt_ms"),
        alias(cast(literal, DateTime; time_unit = :us), "dt_us"),
        alias(cast(literal, DateTime; time_unit = :ns), "dt_ns"),
    )
    for (name, v) in (("date", us), ("dt", us), ("dt_ms", us ÷ 1000), ("dt_us", us), ("dt_ns", us * 1000))
        @test _column(out, cast(col(name), Int64)) == [v]
    end

    strings = ["2000-01-01 01:01:01.555555", "2514-05-30 01:53:04.986754", "3099-12-31 23:59:59.123456", "9999-12-31 23:59:59.999999"]
    ns = [555555000, 986754000, 123456000, 999999000]
    df = select(_frame(dtm = strings), Strings.to_datetime(col("dtm"); format = "%Y-%m-%d %H:%M:%S%.f"))
    @test _column(df, Dt.nanosecond(col("dtm"))) == ns
    zoned = select(df, Dt.replace_time_zone(col("dtm"), "Asia/Kathmandu"))
    @test _column(zoned, Dt.nanosecond(col("dtm"))) == ns
    @test zoned[:dtm][4] == ZonedDateTime(9999, 12, 31, 23, 59, 59, 999, tz"Asia/Kathmandu")

    chi = tz"America/Chicago"
    z = [
        ZonedDateTime(DateTime(2021, 11, 7), chi), ZonedDateTime(DateTime(2021, 11, 7, 1), chi, 1),
        ZonedDateTime(DateTime(2021, 11, 7, 1), chi, 2), ZonedDateTime(DateTime(2021, 11, 7, 2), chi),
    ]
    @test _column(_frame(dtm = z), Dt.convert_time_zone(col("dtm"), "America/Chicago")) == z
end

# py-polars: datatypes/test_temporal.py::test_explode_date
@testset "explode temporal lists after group_by" begin
    for d in (Date(2021, 12, 1), DateTime(2021, 12, 1))
        df = _frame(a = fill(d, 4), b = ["a", "b", "a", "b"], c = [1.0, 2.0, 1.5, 2.5])
        out = agg(group_by(lazy(df), col("b"); maintain_order = true), col("a"), pct_change(col("c"), lit(1)))
        out = collect(explode(out, ["a", "c"]))
        @test collect(out[:b]) == ["a", "a", "b", "b"]
        @test collect(out[:a]) == fill(d, 4)
        @test isequal(collect(out[:c]), [missing, 0.5, missing, 0.25])
    end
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

# py-polars: datatypes/test_temporal.py::test_duration_aggregations, ::test_sum_duration
@testset "duration aggregations" begin
    df = _frame(
        group = ["A", "B", "A", "B"],
        start = DateTime.(2022, 1, 1:4),
        stop = DateTime.(2022, 1, [2, 4, 6, 6]),
    )
    df = with_columns(df, alias(col("stop") - col("start"), "duration"))
    d = col("duration")
    out = agg(
        group_by(df, col("group"); maintain_order = true),
        alias(mean(d), "mean"), alias(sum(d), "sum"), alias(min(d), "min"), alias(max(d), "max"),
        alias(quantile(d, 0.1), "quantile"), alias(median(d), "median"), alias(d, "list"),
    )
    @test collect(out[:group]) == ["A", "B"]
    for (name, days) in (("mean", [2, 2]), ("sum", [4, 4]), ("min", [1, 2]), ("max", [3, 2]), ("quantile", [1, 2]), ("median", [2, 2]))
        @test collect(out[name]) == Day.(days)
    end
    @test collect(out[:list]) == [Day.([1, 3]), Day.([2, 2])]

    df = _frame(name = ["Jen", "Mike", "Jen"], duration = Second.([60, 30, 60]))
    out = select(df, sum(col("duration")), alias(sum(Dt.total_seconds(col("duration"))), "sec"))
    @test out[:duration] == [Second(150)]
    @test out[:sec] == [150]
end

# py-polars: datatypes/test_temporal.py::test_datetime_units, ::test_datetime_instance_selection,
# ::test_series_is_temporal
@testset "selecting temporal columns" begin
    units = (:ns, :us, :ms)
    one = _frame(x = [1])
    df = select(
        one,
        (alias(datetime_range(DateTime(2020, 1, 1), DateTime(2020, 5, 1); interval = "1mo", time_unit = u), String(u)) for u in units)...,
    )
    @test names(select(df, Selectors.datetime())) == ["ns", "us", "ms"]
    @test names(select(with_columns(df, lit(1) |> alias("i")), Selectors.all() - Selectors.datetime())) == ["i"]

    values = DateTime.(2022, 12, 31, [1, 4, 7], [2, 5, 8], [3, 6, 9])
    df = with_columns(
        _frame(ns = values[1:1], us = values[2:2], ms = values[3:3]),
        Dt.cast_time_unit(col("ns"); time_unit = :ns), Dt.cast_time_unit(col("ms"); time_unit = :ms),
    )
    for (u, v) in zip(units, values)
        @test size(filter(df, col(String(u)) == v), 1) == 1
    end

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

# py-polars: datatypes/test_temporal.py::test_supertype_timezones_4174
@testset "shift_and_fill a zoned column" begin
    df = _range(DateTime(2020, 3, 1), DateTime(2020, 5, 1), "1mo")
    df = with_columns(df, suffix(Dt.replace_time_zone(col("dt"), "Europe/London"), "_London"))
    out = with_columns(df, shift_and_fill(col("dt_London"), lit(1), first(col("dt_London"))))
    @test out[:dt_London] == ZonedDateTime.(DateTime.(2020, [3, 3, 4], 1), tz"Europe/London")
end

# py-polars: datatypes/test_temporal.py::test_date_arr_concat
@testset "concat_list of dates" begin
    two = [Date(2000, 1, 1), Date(2000, 1, 1)]
    for d in ([Date(2000, 1, 1)], [[Date(2000, 1, 1)]])
        @test _column(_frame(d = d), concat_list([col("d"), col("d")])) == [two]
    end
end

# py-polars: datatypes/test_temporal.py::test_logical_nested_take
@testset "sort carries nested temporal values" begin
    df = _frame(
        ix = [2, 1],
        dt = [[DateTime(2001, 1, 1)], [DateTime(2001, 1, 2)]],
        d = [[Date(2001, 1, 1)], [Date(2001, 1, 1)]],
        t = [[Time(10)], [Time(10)]],
        del = [[Day(10)], [Day(10)]],
        str = [[(a = Time(10),)], [(a = Time(10),)]],
    )
    out = sort(df, col("ix"))
    @test collect(out[:ix]) == [1, 2]
    @test collect(out[:dt]) == [[DateTime(2001, 1, 2)], [DateTime(2001, 1, 1)]]
    @test collect(out[:d]) == [[Date(2001, 1, 1)], [Date(2001, 1, 1)]]
    @test collect(out[:t]) == [[Time(10)], [Time(10)]]
    @test collect(out[:del]) == [[Day(10)], [Day(10)]]
    @test collect(out[:str]) == [[(a = Time(10),)], [(a = Time(10),)]]
end

# py-polars: datatypes/test_temporal.py::test_datetime_string_casts
@testset "Datetime to String per time unit" begin
    df = select(
        _frame(x = [1661855445123], y = [1661855445123456], z = [1661855445123456789]),
        cast_datetime(col("x"); time_unit = :ms), cast_datetime(col("y")), cast_datetime(col("z"); time_unit = :ns),
    )
    full = ["2022-08-30 10:30:45.123", "2022-08-30 10:30:45.123456", "2022-08-30 10:30:45.123456789"]
    @test _column(df, Dt.to_string(col("x"), "%F %T")) == ["2022-08-30 10:30:45"]
    for (name, s) in zip(("x", "y", "z"), full)
        @test _column(df, cast(col(name), String)) == [s]
        @test _column(df, Dt.to_string(col(name), "iso")) == [s]
        @test _column(df, Dt.to_string(col(name), "iso:strict")) == [replace(s, " " => "T")]
    end
end

# py-polars: datatypes/test_temporal.py::test_temporal_to_string_iso_default,
# ::test_temporal_to_string_error
@testset "to_string through temporal selectors" begin
    df = _frame(
        td = [-86442 * 1_000_000, (14 * 24 - 10) * 3600 * 1_000_000 + 1001, 0],
        tm = [3_723_456_789_000, 86_349_000_101_000, 0],
        dt = [Date(1999, 3, 1), Date(2020, 5, 3), Date(2077, 7, 5)],
        dtm = [DateTime(1980, 8, 10, 0, 10, 20), DateTime(2010, 10, 20, 8, 25, 35), DateTime(2040, 12, 30, 16, 40, 50)],
    )
    df = with_columns(df, cast_duration(col("td")), cast(col("tm"), Time))
    df = with_columns(df, alias(Dt.replace_time_zone(col("dtm"), "Asia/Kathmandu"), "dtm_tz"))
    temporal = Selectors.as_expr(Selectors.temporal())
    out = select(
        df,
        alias(Dt.to_string(col("td"), "polars"), "td_pl"),
        suffix(Dt.to_string(temporal, "iso"), ":iso"),
        suffix(Dt.to_string(Selectors.as_expr(Selectors.datetime()), "iso:strict"), ":iso:strict"),
    )
    local_ = ["1980-08-10 00:10:20.000000", "2010-10-20 08:25:35.000000", "2040-12-30 16:40:50.000000"]
    zoned = local_ .* ["+05:30", "+05:45", "+05:45"]
    expected = [
        "td_pl" => ["-1d -42s", "13d 14h 1001µs", "0µs"],
        "td:iso" => ["-P1DT42S", "P13DT14H0.001001S", "PT0S"],
        "tm:iso" => ["01:02:03.456789", "23:59:09.000101", "00:00:00"],
        "dt:iso" => ["1999-03-01", "2020-05-03", "2077-07-05"],
        "dtm:iso" => local_,
        "dtm_tz:iso" => zoned,
        "dtm:iso:strict" => replace.(local_, " " => "T"),
        "dtm_tz:iso:strict" => replace.(zoned, " " => "T"),
    ]
    @test names(out) == first.(expected)
    for (name, v) in expected
        @test collect(out[name]) == v
    end

    df = _frame(td = [Day(1)], dt = [Date(2024, 11, 25)])
    @test_throws PolarsError select(df, Dt.to_string(temporal, "polars"))
end

# py-polars: datatypes/test_temporal.py::test_tz_aware_to_string, ::test_tz_aware_with_timezone_directive,
# ::test_iso_year, ::test_local_time_zone_name
@testset "formatting and parsing zone names" begin
    df = _range(DateTime(2022, 11, 1), DateTime(2022, 11, 4), "24h")
    df = select(df, Dt.replace_time_zone(col("dt"), "America/New_York"))
    out = with_columns(df, alias(Dt.to_string(col("dt"), "%c"), "fmt"))
    @test out[:dt] == ZonedDateTime.(DateTime.(2022, 11, 1:4), tz"America/New_York")
    @test collect(out[:fmt]) ==
        ["Tue Nov  1 00:00:00 2022", "Wed Nov  2 00:00:00 2022", "Thu Nov  3 00:00:00 2022", "Fri Nov  4 00:00:00 2022"]

    df = select(_frame(a = ["2020-01-01 03:00:00"]), Strings.to_datetime(col("a")))
    for (directive, expected) in (("%z", "+1100"), ("%Z", "+11"))
        @test _column(df, Dt.to_string(Dt.replace_time_zone(col("a"), "Pacific/Pohnpei"), directive)) == [expected]
    end

    @test _column(_frame(a = [DateTime(2022, 1, 1, 7, 8, 40)]), Dt.iso_year(col("a"))) == [2021]
    @test _column(_frame(a = [Date(2022, 1, 1)]), Dt.iso_year(col("a"))) == [2021]

    df = _frame(a = ["2020-01-01 03:00ACST"])
    @test _column(df, Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M%Z")) == [DateTime(2020, 1, 1, 3)]
end

# py-polars: datatypes/test_temporal.py::test_replace_time_zone, ::test_replace_time_zone_non_existent_null,
# ::test_invalid_non_existent, ::test_replace_time_zone_from_to, ::test_replace_time_zone_from_naive,
# ::test_unlocalize
@testset "replace_time_zone" begin
    out = with_columns(_frame(a = [DateTime(2022, 9, 25, 14)]), alias(Dt.replace_time_zone(col("a"), "America/New_York"), "b"))
    @test out[:a] == [DateTime(2022, 9, 25, 14)]
    @test out[:b] == [ZonedDateTime(2022, 9, 25, 14, tz"America/New_York")]

    df = select(_frame(a = ["2021-03-28 02:30", "2021-03-28 03:30"]), Strings.to_datetime(col("a")))
    @test isequal(
        _column(df, Dt.replace_time_zone(col("a"), "Europe/Warsaw"; non_existent = :null)),
        [missing, ZonedDateTime(2021, 3, 28, 3, 30, tz"Europe/Warsaw")],
    )
    @test_throws ErrorException Dt.replace_time_zone(col("a"), "Europe/Warsaw"; non_existent = :cabbage)

    midnight = DateTime(2020, 1, 1)
    for tu in (:ms, :us, :ns)
        df = select(_frame(a = ["2020-01-01"]), Strings.to_datetime(col("a"); time_unit = tu))
        for from in ("Asia/Seoul", nothing), to in ("America/Barbados", nothing)
            v = _column(df, Dt.replace_time_zone(Dt.replace_time_zone(col("a"), from), to))
            @test v == [to === nothing ? midnight : ZonedDateTime(midnight, TimeZone(to))]
        end
    end

    df = select(_frame(date = ["2022-01-01", "2022-01-02"]), Strings.to_date(col("date"); format = "%Y-%m-%d"))
    @test _column(df, Dt.replace_time_zone(cast(col("date"), DateTime), "America/New_York")) ==
        ZonedDateTime.(DateTime.(2022, 1, 1:2), tz"America/New_York")

    df = _frame(a = [DateTime(2020, 1, 1, 3)])
    brussels = Dt.convert_time_zone(Dt.replace_time_zone(col("a"), "UTC"), "Europe/Brussels")
    @test _column(df, Dt.replace_time_zone(brussels, nothing)) == [DateTime(2020, 1, 1, 4)]
end

# py-polars: datatypes/test_temporal.py::test_replace_time_zone_ambiguous_with_ambiguous,
# ::test_replace_time_zone_ambiguous_raises
@testset "replace_time_zone of an ambiguous time" begin
    df = select(_frame(a = ["2018-10-28 02:30:00"]), Strings.to_datetime(col("a")))
    local_ = DateTime(2018, 10, 28, 2, 30)
    for (ambiguous, i) in (("earliest", 1), ("latest", 2))
        @test _column(df, Dt.replace_time_zone(col("a"), "Europe/Brussels"; ambiguous)) ==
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
    @test all(ismissing, _column(df, _london(col("a"); ambiguous = "null")))

    # broken: `Dt.replace_time_zone` takes only a String as `ambiguous`; upstream also takes an
    # expression, which the polars function underneath does too.
    @test_broken isequal(_column(df, _london(col("a"); ambiguous = col("b"))), [both; missing; missing])
    bad = _frame(a = [one_am, one_am], b = ["earliest", "cabbage"])
    @test_broken try
        select(bad, _london(col("a"); ambiguous = col("b")))
        false
    catch e
        e isa PolarsError
    end
    null = _frame(ts = [DateTime(2020, 10, 2, 1, 1)], ambiguous = Union{String, Missing}[missing])
    @test_broken isequal(_column(null, _london(col("ts"); ambiguous = col("ambiguous"))), [missing])

    two = _frame(ts = ["2020-10-25 01:00", "2020-10-25 01:00"], ambiguous = ["earliest", "latest"])
    parsed = Strings.to_datetime(col("ts"); format = "%Y-%m-%d %H:%M")
    @test_broken _column(two, _london(parsed; ambiguous = col("ambiguous"))) == both
    naive = _frame(ts = [one_am, one_am], ambiguous = ["earliest", "latest"])
    @test_broken _column(naive, Dt.truncate(_london(col("ts"); ambiguous = col("ambiguous")), "1h")) == both
    @test_broken _column(naive, _london(col("ts"); ambiguous = col("ambiguous"))) == both
    # `datetime`'s `ambiguous` is a String too
    parts = _frame(year = [2020, 2020], ambiguous = ["earliest", "latest"])
    @test_broken _column(
        parts, datetime(col("year"), 10, 25; hour = 1, time_zone = "Europe/London", ambiguous = col("ambiguous"))
    ) == both
end

# py-polars: datatypes/test_temporal.py::test_replace_time_zone_sortedness_series,
# ::test_replace_time_zone_sortedness_expressions
@testset "replace_time_zone and sortedness" begin
    values = [1603584000000001, 1603584060000000, 1603587600000000]
    for (from, ambiguous) in (
            ("Europe/London", "earliest"), ("UTC", "earliest"), ("UTC", "raise"),
            (nothing, "earliest"), (nothing, "raise"),
        )
        df = select(_frame(ts = values), cast_datetime(col("ts"); time_zone = from))
        df = sort(df, col("ts"))
        out = select(df, Dt.replace_time_zone(col("ts"), "UTC"; ambiguous))
        # from London the two 01:00 hours fold back onto each other
        expected = from == "Europe/London" ? [1603587600000001, 1603587660000000, 1603587600000000] : values
        @test _us(out, col("ts")) == expected
        # a result wrongly marked as sorted would not be reordered here
        @test _us(sort(out, col("ts")), col("ts")) == sort(expected)
    end
end

# py-polars: datatypes/test_temporal.py::test_strptime_with_tz, ::test_strptime_empty,
# ::test_strptime_with_invalid_tz, ::test_strptime_unguessable_format,
# ::test_convert_time_zone_invalid, ::test_convert_time_zone_on_tz_naive,
# ::test_convert_time_zone_lazy_schema, ::test_to_string_invalid_format
@testset "parsing into and converting between time zones" begin
    df = _frame(a = ["2020-01-01 03:00:00"])
    @test _column(df, Dt.replace_time_zone(Strings.to_datetime(col("a")), "Africa/Monrovia")) ==
        [ZonedDateTime(2020, 1, 1, 3, tz"Africa/Monrovia")]

    empty = _frame(a = Union{String, Missing}[missing])
    for (tu, tz, T) in ((:us, "Europe/London", ZonedDateTime), (:ms, nothing, DateTime), (:ns, "Africa/Lagos", ZonedDateTime))
        out = select(empty, Dt.replace_time_zone(Strings.to_datetime(col("a"); time_unit = tu), tz))
        @test eltype(out[:a]) == Union{Missing, T}
        @test isequal(collect(out[:a]), [missing])
    end

    @test_throws PolarsError select(df, Dt.replace_time_zone(Strings.to_datetime(col("a")), "foo"))
    offset = _frame(a = ["2020-01-01 03:00:00+01:00"])
    @test_throws PolarsError select(
        offset, Dt.convert_time_zone(Strings.to_datetime(col("a"); format = "%Y-%m-%d %H:%M:%S%z"), "foo")
    )
    @test_throws PolarsError select(_frame(a = ["foobar"]), Strings.to_datetime(col("a")))

    df = _frame(a = [DateTime(2020, 1, 1)])
    utc = Dt.replace_time_zone(col("a"), "UTC")
    @test_throws PolarsError select(df, Dt.convert_time_zone(utc, "foo"))
    @test_throws PolarsError select(df, Dt.to_string(col("a"), "%z"))
    kathmandu = [ZonedDateTime(2020, 1, 1, 5, 45, tz"Asia/Kathmandu")]
    @test _column(df, Dt.convert_time_zone(col("a"), "Asia/Kathmandu")) == kathmandu
    @test _column(df, Dt.convert_time_zone(utc, "Asia/Kathmandu")) == kathmandu

    zoned = select(df, alias(utc, "ts_us"), alias(Dt.cast_time_unit(utc; time_unit = :ms), "ts_ms"))
    out = with_columns(
        lazy(zoned),
        alias(Dt.convert_time_zone(col("ts_us"), "America/New_York"), "ts_us_ny"),
        alias(Dt.convert_time_zone(col("ts_ms"), "America/New_York"), "ts_us_kt"),
    )
    @test collect_schema(out).types == ntuple(_ -> Union{Missing, ZonedDateTime}, 4)
    out = collect(out)
    for (name, tz, per_second) in (
            ("ts_us", "UTC", 10^6), ("ts_ms", "UTC", 10^3),
            ("ts_us_ny", "America/New_York", 10^6), ("ts_us_kt", "America/New_York", 10^3),
        )
        @test timezone(out[name][1]) == TimeZone(tz)
        @test _column(out, cast(col(name), Int64)) == [1_577_836_800 * per_second]
    end
end

# py-polars: datatypes/test_temporal.py::test_tz_aware_truncate, ::test_tz_aware_filter_lit,
# ::test_tz_aware_day_weekday, ::test_truncate_non_existent_14957
@testset "truncate, filter and components of zoned columns" begin
    ny = tz"America/New_York"
    df = _range(DateTime(2022, 11, 1), DateTime(2022, 11, 4), "12h")
    df = select(df, Dt.replace_time_zone(col("dt"), "America/New_York"))
    out = with_columns(df, alias(Dt.truncate(col("dt"), "1d"), "trunced"))
    @test out[:dt] == ZonedDateTime.(DateTime(2022, 11, 1):Hour(12):DateTime(2022, 11, 4), ny)
    @test out[:trunced] == ZonedDateTime.(DateTime.(2022, 11, [1, 1, 2, 2, 3, 3, 4]), ny)

    lf = lazy(select(_range(DateTime(2021, 12, 31, 23), DateTime(2022, 1, 1, 6), "1h"), alias(col("dt"), "naive")))
    lf = with_columns(lf, alias(Dt.replace_time_zone(col("naive"), "UTC"), "UTC"))
    lf = with_columns(lf, alias(Dt.convert_time_zone(col("UTC"), "America/Chicago"), "CST"))
    lf = with_columns(lf, alias(Dt.truncate(col("CST"), "1d"), "CST truncated"))
    out = collect(lf)
    hours = collect(DateTime(2021, 12, 31, 23):Hour(1):DateTime(2022, 1, 1, 6))
    chi = tz"America/Chicago"
    @test out[:naive] == hours
    @test out[:UTC] == ZonedDateTime.(hours, tz"UTC")
    @test out[:CST] == ZonedDateTime.(hours .- Hour(6), chi)
    @test out["CST truncated"] ==
        [fill(ZonedDateTime(DateTime(2021, 12, 31), chi), 7); ZonedDateTime(DateTime(2022, 1, 1), chi)]

    df = select(_range(DateTime(1970, 1, 1), DateTime(1970, 1, 1, 7), "1h"), alias(col("dt"), "date"))
    df = with_columns(df, alias(Dt.replace_time_zone(col("date"), "America/New_York"), "nyc"))
    six = Dt.replace_time_zone(lit(DateTime(1970, 1, 1, 6)), "America/New_York")
    out = filter(df, col("nyc") < six)
    hours = collect(DateTime(1970, 1, 1):Hour(1):DateTime(1970, 1, 1, 5))
    @test out[:date] == hours
    @test out[:nyc] == ZonedDateTime.(hours, ny)

    df = _range(DateTime(2001, 1, 1), DateTime(2001, 1, 9), "3d"; time_zone = "UTC")
    df = with_columns(
        df, alias(Dt.convert_time_zone(col("dt"), "Asia/Tokyo"), "tk"),
        alias(Dt.convert_time_zone(col("dt"), "America/New_York"), "ny"),
    )
    for (name, day, weekday) in (("dt", [1, 4, 7], [1, 4, 7]), ("tk", [1, 4, 7], [1, 4, 7]), ("ny", [31, 3, 6], [7, 3, 6]))
        @test _column(df, Dt.day(col(name))) == day
        @test _column(df, Dt.weekday(col(name))) == weekday
    end

    df = _frame(a = [DateTime(2020, 3, 29, 2, 1)])
    @test _column(df, Dt.truncate(_london(col("a")), "46m")) == [ZonedDateTime(2020, 3, 29, 2, 42, tz"Europe/London")]
end

# py-polars: datatypes/test_temporal.py::test_truncate_broadcast_left, ::test_truncate_expr,
# ::test_truncate_propagate_null
@testset "truncate by a column" begin
    out = select(
        _frame(every = [missing, "1y", "1mo", "1d", "1h"]),
        alias(Dt.truncate(lit(Date(2024, 4, 19)), col("every")), "date"),
        alias(Dt.truncate(lit(DateTime(2024, 4, 19, 10, 30, 20)), col("every")), "datetime"),
    )
    @test isequal(collect(out[:date]), [missing, Date(2024, 1, 1), Date(2024, 4, 1), Date(2024, 4, 19), Date(2024, 4, 19)])
    @test isequal(
        collect(out[:datetime]),
        [missing, DateTime(2024, 1, 1), DateTime(2024, 4, 1), DateTime(2024, 4, 19), DateTime(2024, 4, 19, 10)],
    )

    df = _frame(
        date = [DateTime(2022, 11, 14), DateTime(2023, 10, 11), DateTime(2022, 3, 20, 5, 7, 18), DateTime(2022, 4, 3, 13, 30, 32)],
        every = ["1y", "1mo", "1m", "1s"],
    )
    @test _column(df, Dt.truncate(col("date"), col("every"))) ==
        [DateTime(2022, 1, 1), DateTime(2023, 10, 1), DateTime(2022, 3, 20, 5, 7), DateTime(2022, 4, 3, 13, 30, 32)]
    @test _column(df, Dt.truncate(col("date"), lit("1mo"))) ==
        [DateTime(2022, 11, 1), DateTime(2023, 10, 1), DateTime(2022, 3, 1), DateTime(2022, 4, 1)]

    # around the end of London's summer time; how to resolve the ambiguous hour is inferred
    df = _range(Date(2020, 10, 25), DateTime(2020, 10, 25, 2), "30m"; time_zone = "Europe/London")
    df = select(df, alias(Dt.offset_by(col("dt"), "15m"), "date"))
    df = with_columns(df, alias(lit(["30m", "15m", "30m", "15m", "30m", "15m", "30m"]), "every"))
    seconds = 1603580400 .+ 1800 .* (0:6)
    @test _us(df, Dt.truncate(col("date"), lit("30m"))) == seconds .* 10^6
    @test _us(df, Dt.truncate(col("date"), col("every"))) == (seconds .+ [0, 900, 0, 900, 0, 900, 0]) .* 10^6

    df = _frame(date = [missing, DateTime(2022, 11, 14), DateTime(2022, 3, 20, 5, 7, 18)], every = ["1y", missing, "1m"])
    @test isequal(_column(df, Dt.truncate(col("date"), col("every"))), [missing, missing, DateTime(2022, 3, 20, 5, 7)])
    @test all(ismissing, _column(df, Dt.truncate(col("date"), cast(lit(missing), String))))
end

# py-polars: datatypes/test_temporal.py::test_truncate_by_calendar_weeks,
# ::test_truncate_by_multiple_weeks, ::test_truncate_by_multiple_weeks_diffs,
# ::test_truncate_ambiguous, ::test_truncate_ambiguous2
@testset "truncate to weeks and across a DST change" begin
    df = _range(DateTime(2022, 11, 14), DateTime(2022, 11, 20), "1d")
    @test _column(df, Dt.truncate(col("dt"), "1w")) == fill(DateTime(2022, 11, 14), 7)
    df = select(_frame(date = ["1768-03-01", "2023-01-01"]), Strings.to_date(col("date"); format = "%Y-%m-%d"))
    @test _column(df, Dt.truncate(col("date"), "1w")) == [Date(1768, 2, 29), Date(2022, 12, 26)]

    df = _frame(date = [Date(2022, 4, 20), Date(2022, 11, 28)])
    for (every, expected) in (
            ("2w", [Date(2022, 4, 18), Date(2022, 11, 28)]), ("3w", [Date(2022, 4, 11), Date(2022, 11, 28)]),
            ("4w", [Date(2022, 4, 18), Date(2022, 11, 28)]), ("5w", [Date(2022, 3, 28), Date(2022, 11, 28)]),
            ("17w", [Date(2022, 2, 21), Date(2022, 10, 17)]),
        )
        @test _column(df, Dt.truncate(col("date"), every)) == expected
    end

    df = select(_frame(x = [1]), alias(date_range(Date(2020, 1, 1), Date(2020, 2, 1)), "ts"))
    for (every, days) in (("1w", 7), ("2w", 14), ("3w", 21))
        d = unique(drop_nulls(diff(Dt.truncate(col("ts"), every))); maintain_order = true)
        @test _column(df, d) == [Day(0), Day(days)]
    end

    df = _range(Date(2020, 10, 25), DateTime(2020, 10, 25, 2), "30m"; time_zone = "Europe/London")
    seconds = 1603580400 .+ 1800 .* (0:6)
    @test _us(df, col("dt")) == seconds .* 10^6
    shifted = Dt.offset_by(col("dt"), "15m")
    @test _us(df, Dt.truncate(shifted, "30m")) == seconds .* 10^6
    strings = [
        "2020-10-25T00:00:00+0100", "2020-10-25T00:30:00+0100", "2020-10-25T01:00:00+0100",
        "2020-10-25T01:30:00+0100", "2020-10-25T01:00:00+0000", "2020-10-25T01:30:00+0000",
        "2020-10-25T02:00:00+0000",
    ]
    parsed = select(
        _frame(s = strings),
        Dt.convert_time_zone(Strings.to_datetime(col("s"); format = "%Y-%m-%dT%H:%M:%S%z"), "Europe/London"),
    )
    @test parsed[:s] == select(df, Dt.truncate(shifted, "30m"))[:dt]
end

# py-polars: datatypes/test_temporal.py::test_datetime_cum_agg_schema
@testset "cum_min/cum_max of datetimes" begin
    stamps = DateTime.(2023, 1, 1:3)
    lf = with_columns(
        lazy(_frame(timestamp = stamps)),
        alias(cum_min(col("timestamp")), "cum_min"), alias(cum_max(col("timestamp")), "cum_max"),
    )
    lf = with_columns(
        lf, alias(col("cum_min") + duration(hours = 24), "cum_min+24"),
        alias(col("cum_max") + duration(hours = 24), "cum_max+24"),
    )
    out = collect(lf)
    @test out[:cum_min] == fill(stamps[1], 3)
    @test out[:cum_max] == stamps
    @test out["cum_min+24"] == fill(stamps[1] + Day(1), 3)
    @test out["cum_max+24"] == stamps .+ Day(1)
end

# py-polars: datatypes/test_temporal.py::test_asof_join, ::test_asof_join_tolerance_grouper,
# ::test_asof_join_by_forward, ::test_rolling_mean_3020
@testset "asof join and rolling on temporal keys" begin
    frame(ms, ticker, bid) = select(
        _frame(dates = "2016-05-25 13:30:00." .* ms, ticker = ticker, bid = bid),
        Strings.to_datetime(col("dates"); format = "%F %T%.3f", time_unit = :ms), col("ticker"), col("bid"),
    )
    quotes = frame(
        ["023", "023", "030", "041", "048", "049", "072", "075"],
        ["GOOG", "MSFT", "MSFT", "MSFT", "GOOG", "AAPL", "GOOG", "MSFT"],
        [720.5, 51.95, 51.97, 51.99, 720.5, 97.99, 720.5, 52.01],
    )
    trades = frame(
        ["023", "038", "048", "048", "048"], ["MSFT", "MSFT", "GOOG", "GOOG", "AAPL"],
        [51.95, 51.95, 720.77, 720.92, 98.0],
    )
    bids(a, b; kw...) = collect(join_asof(a, b, col("dates"); kw...)[:bid_right])
    out = join_asof(trades, quotes, col("dates"))
    @test names(out) == ["dates", "ticker", "bid", "ticker_right", "bid_right"]
    @test _column(out, cast(col("dates"), Int64)) == 1464183000000 .+ [23, 38, 48, 48, 48]
    @test bids(trades, quotes; strategy = :forward) == [720.5, 51.99, 720.5, 720.5, 720.5]
    @test isequal(bids(trades, quotes; by = "ticker"), [51.95, 51.97, 720.5, 720.5, missing])
    @test isequal(bids(quotes, trades; by = "ticker"), [missing, 51.95, 51.95, 51.95, 720.92, 98.0, 720.92, 51.95])
    @test isequal(bids(quotes, trades; tolerance = "5ms"), [51.95, 51.95, missing, 51.95, 98.0, 98.0, missing, missing])
    @test isequal(
        bids(quotes, trades; strategy = :forward, tolerance = "5ms"),
        [51.95, 51.95, missing, missing, 720.77, missing, missing, missing],
    )
    @test bids(trades, quotes; strategy = :nearest) == [51.95, 51.99, 720.5, 720.5, 720.5]
    @test bids(quotes, trades; strategy = :nearest) == [51.95, 51.95, 51.95, 51.95, 98.0, 98.0, 98.0, 98.0]
    by_ticker(d) = sort(d, [col("ticker"), col("dates")])
    @test bids(by_ticker(trades), by_ticker(quotes); by = "ticker", strategy = :nearest) == [97.99, 720.5, 720.5, 51.95, 51.99]
    @test bids(by_ticker(quotes), by_ticker(trades); by = "ticker", strategy = :nearest) ==
        [98.0, 720.92, 720.92, 720.92, 51.95, 51.95, 51.95, 51.95]

    a = _frame(date = [Date(2020, 1, 5), Date(2020, 1, 10)], by = [1, 1])
    b = _frame(date = [Date(2020, 1, 5), Date(2020, 1, 6)], by = [1, 1], values = [100, 200])
    out = join_asof(a, b, col("date"); by = "by", tolerance = "3d")
    @test out[:date] == a[:date]
    @test isequal(collect(out[:values]), [100, missing])

    a = _frame(category = fill("a", 5), value_one = [1, 2, 3, 5, 12])
    b = _frame(category = ["a"], value_two = [3])
    out = join_asof(a, b, col("value_one"), col("value_two"); by = "category", strategy = :forward)
    @test collect(out[:value_one]) == [1, 2, 3, 5, 12]
    @test isequal(collect(out[:value_two]), [3, 3, 3, missing, missing])

    df = select(
        _frame(
            Date = ["1998-04-12", "1998-04-19", "1998-04-26", "1998-05-03", "1998-05-10", "1998-05-17", "1998-05-24"],
            val = collect(0:6),
        ),
        Strings.to_date(col("Date")), col("val"),
    )
    for period in ("1w", "7d")
        out = agg(rolling(df, col("Date"); period), alias(mean(col("val")), "val_mean"))
        @test out[:Date] == Date(1998, 4, 12):Week(1):Date(1998, 5, 24)
        @test out[:val_mean] == 0.0:6.0
    end
end

# py-polars: datatypes/test_temporal.py::test_infer_iso8601_datetime, ::test_infer_iso8601_date
@testset "to_datetime/to_date infer ISO 8601 formats" begin
    fill_in(fmt) = replace(
        fmt, "%Y" => "2134", "%m" => "12", "%d" => "13", "%H" => "01", "%M" => "12", "%S" => "34",
        "%3f" => "123", "%6f" => "123456", "%9f" => "123456789",
    )
    for sep in ("T", " "), date_sep in ("/", "-"),
            hms in ("%H:%M:%S", "%H%M%S", "%H:%M", "%H%M", "%H:%M:%S.%9f", "%H:%M:%S.%6f", "%H:%M:%S.%3f", "%H%M%S.%9f", "%H%M%S.%6f", "%H%M%S.%3f", nothing)
        fmt = join(["%Y", "%m", "%d"], date_sep) * (hms === nothing ? "" : sep * hms)
        df = select(_frame(s = [fill_in(fmt)]), Strings.to_datetime(col("s"); time_unit = :ns))
        ns = occursin("%9f", fmt) ? 123456789 : occursin("%6f", fmt) ? 123456000 : occursin("%3f", fmt) ? 123000000 : 0
        time = hms === nothing ? (0, 0, 0) : (1, 12, occursin("%S", fmt) ? 34 : 0)
        out = select(
            df, alias(Dt.year(col("s")), "y"), alias(Dt.month(col("s")), "mo"), alias(Dt.day(col("s")), "d"),
            alias(Dt.hour(col("s")), "h"), alias(Dt.minute(col("s")), "m"), alias(Dt.second(col("s")), "sec"),
            alias(Dt.nanosecond(col("s")), "ns"),
        )
        @test Tuple(out[n][1] for n in names(out)) == (2134, 12, 13, time..., ns)
    end
    for date_sep in ("/", "-")
        df = _frame(s = [join(["2134", "12", "13"], date_sep)])
        @test _column(df, Strings.to_date(col("s"))) == [Date(2134, 12, 13)]
    end
end

# py-polars: datatypes/test_temporal.py::test_year_null_backed_by_out_of_range_15313
@testset "year of a null backed by an out-of-range value" begin
    df = select(_frame(a = [missing, typemax(Int64)]), col("a") - typemax(Int64))
    for T in (DateTime, Date)
        @test isequal(_column(df, Dt.year(cast(col("a"), T))), [missing, 1970])
    end
end

# py-polars: datatypes/test_temporal.py::test_misc_precision_any_value_conversion, ::test_pytime_conversion,
# ::test_weekday_vs_stdlib_datetime, ::test_weekday_vs_stdlib_date
@testset "temporal values read back exactly" begin
    stamps = (
        (:us, DateTime(2514, 5, 30, 1, 53, 4, 986)), (:ms, DateTime(2243, 1, 1, 0, 0, 0, 1)),
        (:ns, DateTime(2256, 1, 1, 0, 0, 0, 1)),
    )
    frames = [(select(_frame(a = [dt]), Dt.cast_time_unit(col("a"); time_unit = tu)), dt) for (tu, dt) in stamps]
    read_zoned(df, zone) = select(df, Dt.replace_time_zone(col("a"), zone))[:a][1]
    for (df, dt) in frames
        @test df[:a] == [dt]
        for zone in ("UTC", "America/Caracas", "Asia/Kathmandu", "Asia/Taipei", "Europe/Istanbul", "Indian/Maldives")
            @test read_zoned(df, zone) == ZonedDateTime(dt, TimeZone(zone))
        end
    end
    # broken: TimeZones.jl calls these names "legacy", and the extension's `TimeZone(name)` refuses them
    for zone in ("Europe/Amsterdam", "Pacific/Samoa", "Etc/UTC")
        @test_broken read_zoned(frames[1][1], zone) == ZonedDateTime(stamps[1][2], _tz(zone))
    end
    # broken: TimeZones.jl's tables end in 2037, so zones with DST can't be read after that
    for zone in ("America/New_York", "Europe/Lisbon", "Pacific/Norfolk")
        @test_broken read_zoned(frames[1][1], zone) isa ZonedDateTime
    end

    times = [Time(0, 20, 30, 0, 1), Time(8, 40, 15, 8, 888), Time(15, 10, 20, 123, 456), Time(23, 59, 59, 999, 999)]
    @test collect(_frame(tm = times)[:tm]) == times

    # fixed examples for upstream's property test
    values = [DateTime(1800, 1, 1), DateTime(1969, 12, 31, 23, 59, 59, 999), DateTime(2024, 2, 29, 12), DateTime(2030, 3, 31, 2, 30)]
    for tu in (:ms, :us, :ns), zone in ("UTC", "Asia/Kathmandu", "Europe/Amsterdam", nothing)
        e = Dt.replace_time_zone(Dt.cast_time_unit(col("a"); time_unit = tu), zone; non_existent = :null, ambiguous = "null")
        out = _column(_frame(a = values), Dt.weekday(e))
        @test all(ismissing(w) || w == dayofweek(v) for (w, v) in zip(out, values))
        @test count(!ismissing, out) >= 3
    end
    dates = [Date(-500, 3, 1), Date(1, 1, 1), Date(1969, 12, 31), Date(2000, 2, 29), Date(9999, 12, 31)]
    @test _column(_frame(a = dates), Dt.weekday(col("a"))) == dayofweek.(dates)
end

# py-polars: datatypes/test_temporal.py::test_convert_pandas_timezone_info,
# ::test_convert_pandas_timezone_info_fixed_offset, ::test_read_utc_times_parquet, ::test_timezone,
# ::test_timezone_ignore_error, ::test_microseconds_accuracy
@testset "zoned values from other sources" begin
    ts = ZonedDateTime(2020, 1, 1, tz"America/New_York")
    v = _frame(date = [ts])[:date][1]
    @test v == ts
    @test timezone(v) == tz"America/New_York"

    # broken: polars turns a fixed offset into UTC; here its name is passed on as a time zone name,
    # which polars refuses
    fixed = ZonedDateTime(2020, 1, 1, tz"UTC-05:00")
    @test_broken _frame(date = [fixed])[:date] == [fixed]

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
    @test _column(df, cast(col("naive"), Int64)) == _column(df, cast(col("zoned"), Int64)) == [1000, 2000]

    @test_throws PolarsError select(_frame(a = [DateTime(2025, 1, 1)]), cast_datetime(col("a"); time_zone = "non-existent"))

    us = [19_880_899_200_123_456, 26_192_246_400_456_789] # 2600-01-01 and 2800-01-01
    @test _us(_frame(t = us), cast_datetime(col("t"))) == us
    @test _column(_frame(t = us), cast_datetime(col("t"))) == DateTime.([2600, 2800], 1, 1, 0, 0, 0, [123, 456])
end
