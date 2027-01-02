using TimeZones

_one() = DataFrame((; x = [1]))
_col1(expr; df = _one()) = collect(select(df, expr)[1])
_names(expr; df = _one()) = names(select(df, expr))
_utc_us(expr) = _col1(Dt.timestamp(expr))
_in_zone(dt, tz) = Dt.replace_time_zone(lit(dt), tz)
_zdt(tz, dts...) = [ZonedDateTime(d, TimeZone(tz, TimeZones.Class(:ALL))) for d in dts]
# py-polars: functions/as_datatype/test_datetime.py::test_date_datetime
@testset "datetime/date from columns" begin
    df = DataFrame((; year = [2001, 2002, 2003], month = [1, 2, 3], day = [1, 2, 3], hour = [23, 12, 8]))
    out = select(
        df,
        alias(cast(Dt.hour(datetime(col("year"), col("month"), col("day"); hour = col("hour"))), Int64), "h2"),
        alias(cast(Dt.day(date(col("year"), col("month"), col("day"))), Int64), "date"),
    )
    @test out[:date] == [1, 2, 3]
    @test out[:h2] == [23, 12, 8]

    @test _col1(alias(datetime(2024, 1, col("d")), "r"); df = DataFrame((; d = [1, 2]))) ==
        [DateTime(2024, 1, 1), DateTime(2024, 1, 2)]
    @test _col1(datetime(2024, 1, 1; hour = 12, minute = 30)) == [DateTime(2024, 1, 1, 12, 30)]

    # called like the first argument, whereas a date is always called "date"
    @test _names(datetime(col("year"), col("month"), col("day")); df) == ["year"]
    @test _names(date(col("year"), col("month"), col("day")); df) == ["date"]
end

# py-polars: functions/as_datatype/test_datetime.py::test_date_invalid_component
@testset "date: invalid date" begin
    @test_throws PolarsError select(_one(), date(2025, 2, 29))
end

# py-polars: functions/as_datatype/test_datetime.py::test_datetime_time_unit, ::test_datetime_time_zone,
# ::test_datetime_ambiguous_time_zone, ::test_datetime_ambiguous_time_zone_earliest
@testset "datetime time_unit and time_zone" begin
    one = _one()
    # Julia reads every unit as `DateTime`, so look at polars' dtype
    for (time_unit, unit) in ((:ms, "ms"), (:us, "μs"), (:ns, "ns"))
        r = select(one, datetime(2022, 1, 2; time_unit, time_zone = "Europe/Amsterdam"))
        @test occursin("datetime[$unit, Europe/Amsterdam]", Polars.native_repr(r))
    end

    @test _col1(Dt.microsecond(datetime(2020, 1, 1))) == [0]

    amb(; kw...) = datetime(2018, 10, 28; hour = 2, minute = 30, time_zone = "Europe/Brussels", kw...)
    @test_throws PolarsError select(one, amb())
    @test _col1(amb(ambiguous = "earliest")) == [ZonedDateTime(DateTime(2018, 10, 28, 2, 30), tz"Europe/Brussels", 1)]
    @test _col1(amb(ambiguous = "latest")) == [ZonedDateTime(DateTime(2018, 10, 28, 2, 30), tz"Europe/Brussels", 2)]
    # a choice for each row, also if everything else is the same
    choices = DataFrame((; a = ["earliest", "latest", "earliest"], h = [2, 2, 1]))
    at(hour, i) = ZonedDateTime(DateTime(2018, 10, 28, hour, 30), tz"Europe/Brussels", i)
    @test values_of(choices, amb(ambiguous = col("a"))) == [at(2, 1), at(2, 2), at(2, 1)]
    chosen = datetime(2018, 10, 28; hour = "h", minute = 30, time_zone = "Europe/Brussels", ambiguous = col("a"))
    @test values_of(choices, chosen) == [at(2, 1), at(2, 2), ZonedDateTime(2018, 10, 28, 1, 30, tz"Europe/Brussels")]
end

# py-polars: functions/as_datatype/test_datetime.py::test_datetime_invalid_time_zone
@testset "datetime: invalid time zone" begin
    empty = DataFrame((; year = Int32[]))
    @test_throws PolarsError select(empty, datetime(col("year"), 1, 1; time_zone = "foo"))
    @test_throws PolarsError select(DataFrame((; year = [2024])), datetime(col("year"), 1, 1; time_zone = "foo"))
    # non-ASCII arguments must arrive whole
    err = try
        select(_one(), datetime(2024, 1, 1; time_zone = "héllo/Zone"))
        nothing
    catch e
        e
    end
    @test err isa PolarsError
    @test !occursin("incomplete utf-8 byte sequence", sprint(showerror, err))
end

# py-polars: functions/as_datatype/test_duration.py::test_duration_time_units
@testset "duration time units" begin
    for (tu, T, v) in ((:ms, Millisecond, 86523004), (:us, Microsecond, 86523004005), (:ns, Nanosecond, 86523004005006))
        e = duration(;
            days = 1, minutes = 2, seconds = 3, milliseconds = 4, microseconds = 5, nanoseconds = 6, time_unit = tu,
        )
        r = select(_one(), alias(e, "duration"))
        @test eltype(r[:duration]) == T
        @test r[:duration] == [T(v)]
    end
end

# py-polars: functions/as_datatype/test_duration.py::test_datetime_duration_offset
@testset "duration added to datetimes" begin
    df = DataFrame(
        (;
            datetime = [DateTime(1999, 1, 1, 7), DateTime(2022, 1, 2, 14), DateTime(3000, 12, 31, 21)],
            add = [1, 2, -1],
        )
    )
    out = select(
        df,
        alias(col("datetime") + duration(weeks = col("add")), "add_weeks"),
        alias(col("datetime") + duration(days = col("add")), "add_days"),
        alias(col("datetime") + duration(hours = col("add")), "add_hours"),
        alias(col("datetime") + duration(seconds = col("add")), "add_seconds"),
        alias(col("datetime") + duration(microseconds = col("add") * 1000), "add_usecs"),
    )
    @test out[:add_weeks] == [DateTime(1999, 1, 8, 7), DateTime(2022, 1, 16, 14), DateTime(3000, 12, 24, 21)]
    @test out[:add_days] == [DateTime(1999, 1, 2, 7), DateTime(2022, 1, 4, 14), DateTime(3000, 12, 30, 21)]
    @test out[:add_hours] == [DateTime(1999, 1, 1, 8), DateTime(2022, 1, 2, 16), DateTime(3000, 12, 31, 20)]
    @test out[:add_seconds] ==
        [DateTime(1999, 1, 1, 7, 0, 1), DateTime(2022, 1, 2, 14, 0, 2), DateTime(3000, 12, 31, 20, 59, 59)]
    @test out[:add_usecs] ==
        [DateTime(1999, 1, 1, 7, 0, 0, 1), DateTime(2022, 1, 2, 14, 0, 0, 2), DateTime(3000, 12, 31, 20, 59, 59, 999)]
end

# py-polars: functions/as_datatype/test_duration.py::test_duration_subseconds_us,
# ::test_duration_time_unit_ns, ::test_duration_time_unit_us, ::test_duration_time_unit_ms
@testset "duration sub-second components" begin
    for (tu, ms, us, ns) in ((:ms, 11, 0, 0), (:us, 0, 11_007, 0), (:ns, 0, 0, 11_007_003))
        a = duration(; milliseconds = 6, microseconds = 4_005, nanoseconds = 1_002_003, time_unit = tu)
        b = duration(; milliseconds = ms, microseconds = us, nanoseconds = ns, time_unit = tu)
        @test _col1(a) == _col1(b)
        @test _col1(Dt.total_nanoseconds(a)) == [ms * 1_000_000 + us * 1_000 + ns]
    end

    a = duration(milliseconds = 4, microseconds = 3_000)
    @test _col1(a) == _col1(duration(milliseconds = 4, microseconds = 3_000, time_unit = :us)) == [Microsecond(7000)]

    dflt = duration(milliseconds = 4, microseconds = 3_000, nanoseconds = 10)
    @test _col1(Dt.total_nanoseconds(dflt)) == [7_000_010]
end

@testset "date constructor name" begin
    df = DataFrame((; d = [1, 2, 3]))
    r = select(df, date(2024, 1, col("d")))
    @test names(r) == ["date"]
    @test r[:date] == [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3)]
end

# py-polars: functions/as_datatype/test_time.py::test_time
@testset "time constructor" begin
    r = select(_one(), Polars.time(9, 30))
    @test names(r) == ["time"]
    @test r[:time] == [Time(9, 30)]
    # `time` itself is Julia's, and ours only with an expression, in any place.
    @test time() isa Float64
    @test _col1(time(lit(9), 30)) == _col1(time(9, lit(30))) == _col1(time(9, 30, lit(0))) == _col1(time(9, 30, 0, lit(0))) == [Time(9, 30)]
    @test_throws "write `Polars.time(9, 30)`" time(9, 30)

    df = DataFrame((; hour = [7, 14, 21], min = [10, 20, 30], sec = [15, 30, 45], micro = [123456, 555555, 987654]))
    t = time(col("hour"), col("min"), col("sec"), col("micro"))
    out = select(
        df,
        alias(cast(Dt.hour(t), Int64), "h2"),
        alias(cast(Dt.minute(t), Int64), "m2"),
        alias(cast(Dt.second(t), Int64), "s2"),
        alias(cast(Dt.microsecond(t), Int64), "ms2"),
    )
    @test out[:h2] == [7, 14, 21]
    @test out[:m2] == [10, 20, 30]
    @test out[:s2] == [15, 30, 45]
    @test out[:ms2] == [123456, 555555, 987654]
end

@testset "from_epoch (py-polars lazyframe/test_lazyframe.py::test_from_epoch, test_from_epoch_str; series/test_series.py::test_from_epoch_expr, test_from_epoch_seq_input)" begin
    df = DataFrame((; e = [0, 86400, 172800]))

    r = select(df, alias(from_epoch(col("e")), "r"))  # :s default
    @test r[:r] == [DateTime(1970, 1, 1), DateTime(1970, 1, 2), DateTime(1970, 1, 3)]

    # :d interprets the raw integer as a day count, not a rescaled second count -- a distinct
    # fixture from the :s case above.
    dfd = DataFrame((; e = [0, 2, 4]))
    r2 = select(dfd, alias(from_epoch(col("e"), :d), "r"))
    @test r2[:r] == [Date(1970, 1, 1), Date(1970, 1, 3), Date(1970, 1, 5)]

    r3 = select(df, alias(from_epoch(col("e"), :ms), "r"))
    @test r3[:r] == DateTime(1970, 1, 1) .+ Dates.Millisecond.([0, 86400, 172800])

    @test_throws ErrorException from_epoch(col("e"), :bogus)

    # test_from_epoch (lazyframe): upstream's own exact fixture, every time_unit against a single
    # instant (2006-05-17 15:34:04)
    dfe = DataFrame(
        (;
            timestamp_d = [13285],
            timestamp_s = [1147880044],
            timestamp_ms = [1147880044 * 1_000],
            timestamp_us = [1147880044 * 1_000_000],
            timestamp_ns = [1147880044 * 1_000_000_000],
        )
    )
    re = select(
        dfe,
        alias(from_epoch(col("timestamp_d"), :d), "d"),
        alias(from_epoch(col("timestamp_s"), :s), "s"),
        alias(from_epoch(col("timestamp_ms"), :ms), "ms"),
        alias(from_epoch(col("timestamp_us"), :us), "us"),
        alias(from_epoch(col("timestamp_ns"), :ns), "ns"),
    )
    exp = DateTime(2006, 5, 17, 15, 34, 4)
    @test re[:d] == [Date(2006, 5, 17)]
    @test re[:s] == [exp]
    @test re[:ms] == [exp]
    @test re[:us] == [exp]
    @test re[:ns] == [exp]

    # test_from_epoch_seq_input's fixture, ported to the Expr-level entry point
    r_seq = select(DataFrame((; x = [1147880044])), alias(from_epoch(col("x")), "r"))
    @test r_seq[:r] == [exp]

    # null propagation and empty input
    dfm = DataFrame((; x = Union{Int, Missing}[1147880044, missing]))
    rm = select(dfm, alias(from_epoch(col("x"), :s), "r"))
    @test isequal(collect(rm[:r]), [exp, missing])

    dfempty = DataFrame((; x = Int[]))
    @test size(select(dfempty, alias(from_epoch(col("x"), :s), "r"))) == (0, 1)

    # test_from_epoch (docstring fixture): fractional-second float input at time_unit="s" must
    # keep full microsecond precision (upstream scales x1_000_000 and lands on Datetime(:us)) --
    # this was a genuine bug (fixed in src/expr/ranges.jl): the old implementation scaled x1_000
    # to Datetime(:ms), silently truncating sub-millisecond precision. Checked via `Dt.microsecond`
    # rather than round-tripping through Julia's own `DateTime` (millisecond resolution only, so it
    # cannot itself distinguish the two).
    dff = DataFrame((; ts = [-609066.723456, 1066445333.8888, 3405071999.987654]))
    r_us_component = select(dff, alias(cast(Dt.microsecond(from_epoch(col("ts"), :s)), Int64), "us"))
    @test r_us_component[:us] == [276544, 888800, 987654]

    # test_from_epoch_str: a String column raises cleanly on the scaled (:s/:ms) paths (the
    # multiplication itself fails before ever reaching the cast) rather than silently returning
    # `missing` -- this was the same bug: before the fix, :ms went straight to a lenient
    # string-to-datetime cast, which nulls unparseable input instead of raising.
    dfstr = DataFrame((; x = ["1147880044000"]))
    @test_throws PolarsError select(dfstr, alias(from_epoch(col("x"), :ms), "r"))
    @test_throws PolarsError select(dfstr, alias(from_epoch(col("x"), :s), "r"))
end

# py-polars: functions/range/test_int_range.py::test_int_range, ::test_int_range_eager
@testset "int_range" begin
    @test _col1(int_range(0, 3)) == [0, 1, 2]
    @test _names(int_range(0, 3)) == ["literal"]

    @test _col1(int_range(0, 10; step = 2)) == [0, 2, 4, 6, 8]
    u16 = _col1(int_range(0, 3; dtype = UInt16))
    @test u16 == [0, 1, 2]
    @test eltype(u16) == UInt16
    @test_throws PolarsError select(_one(), int_range(0, 3; step = 0))
end

# py-polars: functions/range/test_int_range.py::test_int_range_non_integer_dtype, ::test_int_range_non_int_dtype
@testset "int_range errors" begin
    @test_throws PolarsError select(_one(), int_range(0, 3; dtype = String))
end

# py-polars: functions/range/test_date_range.py::test_date_range, ::test_date_range_eager,
# ::test_date_range_datetime_input
@testset "date_range" begin
    @test _col1(date_range(Date(2022, 1, 1), Date(2022, 3, 1); interval = "1mo")) ==
        [Date(2022, 1, 1), Date(2022, 2, 1), Date(2022, 3, 1)]
    three = [Date(2022, 1, 1), Date(2022, 1, 2), Date(2022, 1, 3)]
    @test _col1(date_range(Date(2022, 1, 1), Date(2022, 1, 3))) == three
    @test _col1(date_range(DateTime(2022, 1, 1, 12), DateTime(2022, 1, 3); interval = "1d")) == three
end

# py-polars: functions/range/test_date_range.py::test_date_range_start_end_interval_forwards,
# ::test_date_range_start_later_than_end, ::test_date_range_24h_interval_raises
@testset "date_range closed, empty results and errors" begin
    a, b = Date(2025, 1, 1), Date(2025, 1, 10)
    for (closed, days) in ((:left, [1, 4, 7]), (:right, [4, 7, 10]), (:none, [4, 7]), (:both, [1, 4, 7, 10]))
        @test _col1(date_range(a, b; interval = "3d", closed)) == Date.(2025, 1, days)
    end
    for (x, y, kw) in ((b, a, (; interval = "3d")), (Date(2000, 3, 20), Date(2000, 3, 5), (;)))
        r = _col1(date_range(x, y; kw...))
        @test isempty(r)
        @test eltype(r) == Date
    end

    @test_throws PolarsError date_range(Date(2022, 1, 1), Date(2022, 1, 3); interval = "24h")
end

# py-polars: functions/range/test_datetime_range.py::test_datetime_range,
# ::test_datetime_range_output_ns_due_to_interval, ::test_datetime_range_with_nanoseconds_overflow_15735
@testset "datetime_range" begin
    @test _col1(datetime_range(Date(2022, 1, 1), Date(2022, 1, 2); interval = "1h30m")) ==
        collect(DateTime(2022, 1, 1):Minute(90):DateTime(2022, 1, 2))

    # `time_unit` is `:ns` by default for an interval in "ns"
    dflt = datetime_range(DateTime(2022, 1, 1), DateTime(2022, 1, 1, 0, 1); interval = "987456321ns")
    @test _col1(cast(dflt, String))[end] == "2022-01-01 00:00:59.247379260"
end

# py-polars: functions/range/test_datetime_range.py::test_datetime_range_precision
@testset "datetime_range precision" begin
    start = 959651584986759 # 2000-05-30T01:53:04.986759
    a = cast_datetime(lit(start); time_unit = :us)
    b = cast_datetime(lit(start + 86_400_000_000); time_unit = :us)
    for (kw, frac) in (((; time_unit = :ms), 986000), ((; time_unit = :us), 986759), ((; time_unit = :ns), 986759), ((;), 986759))
        us = _utc_us(datetime_range(a, b; kw...))
        expected = start - 986759 + frac
        @test us == [expected, expected + 86_400_000_000]
    end
end

# py-polars: functions/range/test_datetime_range.py::test_datetime_range_invalid_time_zone
@testset "datetime_range errors" begin
    @test_throws PolarsError datetime_range(DateTime(2021, 12, 16), DateTime(2021, 12, 16, 3); interval = "1X")
    @test_throws PolarsError datetime_range(DateTime(2001, 1, 1), DateTime(2001, 1, 3); time_zone = "foo")
end

# py-polars: functions/range/test_datetime_range.py::test_datetime_range_lazy_time_zones,
# ::test_timezone_aware_datetime_range
@testset "datetime_range with zoned bounds" begin
    kath = "Asia/Kathmandu"
    a, b = _in_zone(DateTime(2020, 1, 1), kath), _in_zone(DateTime(2020, 1, 2), kath)
    r = _col1(datetime_range(a, b; interval = "678d", time_zone = "Pacific/Tarawa"))
    @test r == _zdt("Pacific/Tarawa", DateTime(2020, 1, 1, 6, 15))

    sh = "Asia/Shanghai"
    low = _in_zone(DateTime(2022, 10, 17, 10), sh)
    r = _col1(datetime_range(low, _in_zone(DateTime(2022, 11, 17, 10), sh); interval = "5d"))
    @test r == _zdt(sh, (DateTime(2022, 10, 17, 10) .+ Day.(0:5:30))...)
    @test all(==(TimeZone(sh)), timezone.(r))
end

# py-polars: functions/range/test_datetime_range.py::test_tzaware_datetime_range_crossing_dst_hourly
@testset "datetime_range across a DST change" begin
    chi = tz"America/Chicago"
    r = _col1(datetime_range(DateTime(2021, 11, 7), DateTime(2021, 11, 7, 2); interval = "1h", time_zone = "America/Chicago"))
    @test r == [
        ZonedDateTime(DateTime(2021, 11, 7), chi), ZonedDateTime(DateTime(2021, 11, 7, 1), chi, 1),
        ZonedDateTime(DateTime(2021, 11, 7, 1), chi, 2), ZonedDateTime(DateTime(2021, 11, 7, 2), chi),
    ]
end

# py-polars: functions/range/test_datetime_range.py::test_datetime_range_start_end_interval_forwards,
# ::test_datetime_range_expr_scalar, ::test_datetime_range_fast_slow_paths
@testset "datetime_range with a time unit and time zone" begin
    a, b = Date(2025, 1, 1), Date(2025, 1, 10)
    dfa = DataFrame((; a = [Date(2025, 1, 3), Date(2025, 1, 1)]))
    kath = tz"Asia/Kathmandu"
    expected(days) = ZonedDateTime.(DateTime.(2025, 1, days), kath)
    kw = (; time_unit = :ms, time_zone = "Asia/Kathmandu")
    for (closed, days) in ((:left, [1, 4, 7]), (:right, [4, 7, 10]), (:none, [4, 7]), (:both, [1, 4, 7, 10]))
        @test _col1(datetime_range(a, b; interval = "3d", closed, kw...)) == expected(days)
    end
    @test isempty(_col1(datetime_range(b, a; interval = "3d", kw...)))
    @test _col1(datetime_range(min(col("a")), max(col("a")); interval = "1d", kw...); df = dfa) == expected(1:3)
end

# py-polars: functions/range/test_time_range.py::test_time_range_eager_explode,
# ::test_time_range_start_equals_end, ::test_time_range_start_equals_end_open
@testset "time_range" begin
    @test _col1(time_range(Time(9), Time(11))) == [Time(9), Time(10), Time(11)]
    t = Time(12)
    @test _col1(time_range(t, t; closed = :both)) == [t]
    for closed in (:left, :right, :none)
        r = _col1(time_range(t, t; closed))
        @test isempty(r)
        @test eltype(r) == Time
    end
end

# py-polars: functions/range/test_time_range.py::test_time_range_invalid_step
@testset "time_range errors" begin
    for interval in ("0ns", "-10m")
        @test_throws PolarsError select(_one(), time_range(Time(11), Time(12); interval))
    end
end

# py-polars: functions/range/test_time_range.py::test_time_range_lit_lazy, ::test_time_range_lit_eager
@testset "time_range sub-second intervals" begin
    step = "5h45m10s333ms"
    @test _col1(time_range(Time(1, 2, 3), Time(23, 59, 59); interval = step, closed = :right)) ==
        [Time(6, 47, 13, 333), Time(12, 32, 23, 666), Time(18, 17, 33, 999)]
end

@testset "int_ranges" begin
    df = DataFrame((; s = [0, 1, 5, missing, 3], e = [3, 1, 2, 4, missing], st = [1, 1, -1, 1, 2]))
    run(e) = values_of(df, e)

    # py-polars: functions/range/test_int_range.py::test_int_ranges, ::test_int_ranges_broadcasting, with a
    # null, an empty range and a negative step
    @test isequal(run(int_ranges("s", "e")), [[0, 1, 2], Int64[], Int64[], missing, missing])
    @test isequal(run(int_ranges(:e)), [[0, 1, 2], [0], [0, 1], [0, 1, 2, 3], missing])
    @test isequal(run(int_ranges(1, col("e"))), [[1, 2], Int64[], [1], [1, 2, 3], missing])
    @test isequal(run(int_ranges("s", 6; step = 2)), [[0, 2, 4], [1, 3, 5], [5], missing, [3, 5]])
    @test isequal(run(int_ranges("s", "e"; step = -1)), [Int64[], Int64[], [5, 4, 3], missing, missing])
    @test isequal(run(int_ranges("s", "e"; step = "st")), [[0, 1, 2], Int64[], [5, 4, 3], missing, missing])
    @test isequal(run(int_ranges(col("s") + 1, col("e") * 2; step = col("st") * col("st"))), [[1, 2, 3, 4, 5], Int64[], Int64[], missing, missing])
    @test run(int_ranges(0, 3; dtype = UInt32)) == [UInt32[0, 1, 2]]
    @test eltype(first(run(int_ranges("s", "e"; dtype = Int8)))) == Union{Missing, Int8}
    # The name is that of `start`, which is a literal if `stop` is alone.
    @test names(select(df, int_ranges("s", "e"), int_ranges("e"))) == ["s", "literal"]
    @test isempty(select(head(df, 0), int_ranges("s", "e"))[:s])
    @test isequal(collect(select(lazy(df), int_ranges("s", "e")); engine = :streaming)[:s][1:2], [[0, 1, 2], Int64[]])

    # py-polars panics on a step of 0. ::test_int_ranges_non_int_dtype, and a column that isn't numeric
    @test_throws ArgumentError int_ranges("s", "e"; step = 0)
    @test_throws PolarsError run(int_ranges("s", "e"; step = col("st") * 0))
    @test_throws PolarsError run(int_ranges("s", "e"; dtype = Float64))
    @test_throws PolarsError select(DataFrame((; s = ["a"])), int_ranges("s", 3))
end

@testset "a range in each row: date_ranges, datetime_ranges, time_ranges" begin
    lists(expr; df) = [ismissing(l) ? l : collect(l) for l in select(df, expr)[1]]
    days(ds...) = Date.(2024, 1, collect(ds))
    df = DataFrame(
        (;
            a = [Date(2024, 1, 1), Date(2024, 1, 3), missing, Date(2024, 2, 1)],
            b = [Date(2024, 1, 3), Date(2024, 1, 3), Date(2024, 1, 1), Date(2024, 1, 1)],
        )
    )
    @test isequal(lists(date_ranges("a", "b"); df), [days(1, 2, 3), days(3), missing, Date[]])
    @test lists(date_ranges("b", Date(2024, 1, 10), Day(3); closed = :right); df) == [days(6, 9), days(6, 9), days(4, 7, 10), days(4, 7, 10)]
    @test names(select(df, date_ranges("a", "b"))) == ["a"]

    hours(d, hs...) = [DateTime(2024, 1, d) + Hour(h) for h in hs]
    @test isequal(lists(datetime_ranges("a", "b", "12h"); df), [hours(1, 0, 12, 24, 36, 48), hours(3, 0), missing, DateTime[]])
    paris = lists(datetime_ranges("a", "b", Day(1); closed = :none, time_unit = :ms, time_zone = "Europe/Paris"); df)
    @test isequal(paris, [[ZonedDateTime(2024, 1, 2, tz"Europe/Paris")], ZonedDateTime[], missing, ZonedDateTime[]])

    times = DataFrame((; a = [Time(1), Time(22), missing], b = [Time(3), Time(22), Time(1)]))
    @test isequal(lists(time_ranges("a", "b"); df = times), [Time.([1, 2, 3]), [Time(22)], missing])
    # to the end of the day
    @test isequal(lists(time_ranges("a"; interval = "7h", closed = :left); df = times), [Time.([1, 8, 15, 22]), [Time(22)], missing])

    for interval in ("0d", "12h")
        @test_throws PolarsError select(df, date_ranges("a", "b", interval))
    end
end

@testset "the interval as an argument, and the whole day" begin
    first_day, last_day = Date(2024, 1, 31), Date(2024, 4, 30)
    @test _col1(date_range(first_day, last_day, "1mo")) == _col1(date_range(first_day, last_day; interval = Month(1))) ==
        [Date(2024, 1, 31), Date(2024, 2, 29), Date(2024, 3, 31), Date(2024, 4, 30)]
    @test _col1(datetime_range(DateTime(2024), DateTime(2024, 1, 2), "12h"; closed = :left)) == [DateTime(2024), DateTime(2024, 1, 1, 12)]
    @test _col1(time_range(; interval = "6h")) == Time.([0, 6, 12, 18])
    @test _col1(time_range(Time(22))) == Time.([22, 23])
end

@testset "datetime_range, datetime_ranges: the unit is that of the columns" begin
    days = DataFrame((; a = [DateTime(2024), DateTime(2024, 1, 2)], b = [DateTime(2024, 1, 2), DateTime(2024, 1, 4)]))
    first_last = (minimum(col("a")), maximum(col("b")))
    ticks(df, expr) = collect(select(select(df, alias(expr, "r")), cast(col("r"), Int64))["r"])
    for (unit, day) in ((:ms, 86_400_000), (:us, 86_400_000_000), (:ns, 86_400_000_000_000))
        df = select(days, cast_datetime(col("a"); time_unit = unit), cast_datetime(col("b"); time_unit = unit))
        for time_zone in (nothing, "UTC")
            @test diff(ticks(df, explode(datetime_ranges("a", "b"; time_zone)))) == [day, 0, day, day]
            @test diff(ticks(df, datetime_range(first_last...; time_zone))) == fill(day, 3)
        end
        @test diff(ticks(df, datetime_range(first_last...; time_unit = :ms))) == fill(86_400_000, 3)
        @test diff(ticks(df, datetime_range(first_last..., "24h1ns"))) == fill(86_400_000_000_001, 2)
    end
    ns = select(DataFrame((; a = [10^18 + 1], b = [10^18 + 1001])), cast_datetime(col("*"); time_unit = :ns))
    @test ticks(ns, explode(datetime_ranges("a", "b", "1us"))) == [10^18 + 1, 10^18 + 1001]
    # That of a `DateTime` is `:us`.
    @test diff(ticks(DataFrame((; x = [1])), datetime_range(DateTime(2024), DateTime(2024, 1, 2)))) == [86_400_000_000]
end

@testset "time_range, time_ranges: no intervals of days" begin
    for interval in ("1d", "1w", "1mo", "1q", "1y", "1h1d", Day(1), Month(1)), f in (time_range, time_ranges)
        @test_throws ArgumentError f(Time(1), Time(5), interval)
    end
    @test _col1(time_range(Time(1), Time(3), Minute(60))) == Time.(1:3)
end

@testset "linear_space / linear_spaces" begin
    @test _col1(linear_space(0, 1, 5)) == [0, 0.25, 0.5, 0.75, 1] == _col1(linear_space(0, 1; num_samples = 5))
    @test _col1(linear_spaces(0, 1; num_samples = 2)) == [[0, 1]]
    @test_throws "`num_samples` is missing" linear_space(0, 1)
    @test _col1(linear_space(0, 1, 4; closed = :left)) == [0, 0.25, 0.5, 0.75]
    @test _col1(linear_space(0, 1, 4; closed = :right)) == [0.25, 0.5, 0.75, 1]
    @test _col1(linear_space(0, 1, 4; closed = :none)) ≈ [0.2, 0.4, 0.6, 0.8]
    @test _col1(linear_space(3, -1.5, 4)) == [3, 1.5, 0, -1.5]
    @test _col1(linear_space(0, 1, 1)) == [0] && isempty(_col1(linear_space(0, 1, 0)))
    @test eltype(_col1(linear_space(0.0f0, 1.0f0, 3))) == Float32
    @test _col1(linear_space(Date(2024), Date(2024, 1, 2), 3)) == DateTime(2024) .+ Hour.([0, 12, 24])
    @test _col1(linear_space(DateTime(2024), DateTime(2024, 1, 2), 3; closed = :left)) == DateTime(2024) .+ Hour.([0, 8, 16])

    df = DataFrame((; i = [1, 2, 3], b = [2, missing, 5]))
    @test _col1(linear_space(minimum(col("i")), maximum(col("i")), len()); df) == [1, 2, 3]
    @test _names(linear_space(minimum(col("i")), 9, 3); df) == ["i"]
    @test isequal(_col1(linear_spaces("i", "b", 3); df), [[1, 1.5, 2], missing, [3, 4, 5]])
    @test _col1(linear_spaces(0, 6, "i"; closed = :right); df) == [[6], [3, 6], [2, 4, 6]]
    @test _col1(linear_spaces("i", 10, 3; as_array = true); df) == [[1, 5.5, 10], [2, 6, 10], [3, 6.5, 10]]

    @test_throws PolarsError select(_one(), linear_space(0, 1, -1))
    @test_throws PolarsError select(_one(), linear_space(missing, 1, 3))
    @test_throws PolarsError select(df, linear_space("i", "b", 3)) # more than one value
    @test_throws PolarsError select(df, linear_spaces(0, 1, "i"; as_array = true))
end

@testset "repeat, ones, zeros, row_index" begin
    column(expr) = select(DataFrame(), expr |> alias("r"))["r"]
    for (expr, values) in (
            Polars.repeat(3, 2) => Int32[3, 3], Polars.repeat(2^40, 2) => [2^40, 2^40], Polars.repeat("x", 2) => ["x", "x"],
            Polars.repeat(1, 2; dtype = Int8) => Int8[1, 1], Polars.repeat(Date(2024), 1) => [Date(2024)], Polars.repeat(1.5, 0) => Float64[],
            Polars.ones(2) => [1.0, 1.0], Polars.zeros(2, Int32) => Int32[0, 0], Polars.zeros(1, Bool) => [false],
        )
        @test collect(column(expr)) == values
        @test eltype(column(expr)) == eltype(values)
    end
    @test isequal(collect(column(Polars.repeat(missing, 2))), [missing, missing])
    df = DataFrame((; k = ["x", "x", "y"]))
    @test values_of(df, Polars.repeat("z", Polars.len())) == ["z", "z", "z"]
    @test values_of(df, row_index()) == [0, 1, 2]
    @test values_of(df, row_index("n") |> over("k")) == [0, 1, 0]
end
