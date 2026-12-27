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
    dfm = DataFrame((; y = [2024, missing], m = [1, 2], d = [1, 2]))
    @test isequal(_col1(datetime(col("y"), col("m"), col("d")); df = dfm), [DateTime(2024, 1, 1), missing])

    # the output is always called "datetime" (see the docstring of `datetime`)
    @test _names(datetime(col("year"), col("month"), col("day")); df) == ["datetime"]
end

# py-polars: functions/as_datatype/test_datetime.py::test_date_invalid_component,
# ::test_datetime_invalid_date_component, ::test_datetime_invalid_time_component
@testset "datetime/date invalid components" begin
    one = _one()
    for (y, m, d) in ((2025, 13, 1), (2025, 1, 32), (2025, 2, 29))
        @test_throws PolarsError select(one, date(y, m, d))
        @test_throws PolarsError select(one, datetime(y, m, d))
    end
    @test_throws PolarsError select(one, datetime(2025, 1, 1; hour = 25))
    @test_throws PolarsError select(one, datetime(2025, 1, 1; minute = 60))
    @test_throws PolarsError select(one, datetime(2025, 1, 1; second = 60))
    @test_throws PolarsError select(one, datetime(2025, 1, 1; microsecond = 2_000_000))
end

# py-polars: functions/as_datatype/test_datetime.py::test_datetime_time_unit, ::test_datetime_time_zone,
# ::test_datetime_ambiguous_time_zone, ::test_datetime_ambiguous_time_zone_earliest
@testset "datetime time_unit and time_zone" begin
    one = _one()
    for tu in (:ms, :us, :ns)
        e = datetime(2022, 1, 2; time_unit = tu)
        @test _col1(Dt.year(e)) == [2022]
        @test _col1(Dt.month(e)) == [1]
        @test _col1(Dt.day(e)) == [2]
    end
    for tz in (nothing, "Europe/Amsterdam", "UTC")
        e = datetime(2022, 1, 2; hour = 10, time_zone = tz)
        @test _col1(Dt.year(e)) == [2022]
        @test _col1(Dt.month(e)) == [1]
        @test _col1(Dt.day(e)) == [2]
        @test _col1(Dt.hour(e)) == [10]
    end

    amb(; kw...) = datetime(2018, 10, 28; hour = 2, minute = 30, time_zone = "Europe/Brussels", kw...)
    @test_throws PolarsError select(one, amb())
    @test _col1(amb(ambiguous = "earliest")) == [ZonedDateTime(DateTime(2018, 10, 28, 2, 30), tz"Europe/Brussels", 1)]
    @test _col1(amb(ambiguous = "latest")) == [ZonedDateTime(DateTime(2018, 10, 28, 2, 30), tz"Europe/Brussels", 2)]
end

# py-polars: functions/as_datatype/test_datetime.py::test_datetime_wildcard_expansion,
# ::test_datetime_invalid_time_zone, ::test_datetime_from_empty_column
@testset "datetime wildcard, invalid time zone, empty column" begin
    r = select(DataFrame((; a = [1], b = [2])), keep_name(datetime(col("*"), col("*"), col("*"))))
    @test names(r) == ["a", "b"]
    @test r[:a] == [DateTime(1, 1, 1)]
    @test r[:b] == [DateTime(2, 2, 2)]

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

    @test size(select(empty, alias(datetime(col("year"), 1, 1), "datetime"))) == (0, 1)
    @test size(with_columns(empty, alias(datetime(col("year"), 1, 1), "datetime"))) == (0, 2)
end

# py-polars: functions/as_datatype/test_duration.py::test_empty_duration, ::test_duration_time_units
@testset "duration time units" begin
    empty = DataFrame((; days = Int32[]))
    r = select(empty, duration(days = col("days")))
    @test size(r) == (0, 1)
    @test eltype(r[1]) == Dates.Microsecond

    for (tu, T, v) in ((:ms, Millisecond, 86523004), (:us, Microsecond, 86523004005), (:ns, Nanosecond, 86523004005006))
        e = duration(;
            days = 1, minutes = 2, seconds = 3, milliseconds = 4, microseconds = 5, nanoseconds = 6, time_unit = tu,
        )
        r = select(_one(), alias(e, "duration"))
        @test eltype(r[:duration]) == T
        @test r[:duration] == [T(v)]
    end
    @test _col1(
        Dt.total_nanoseconds(
            duration(;
                days = 1, minutes = 2, seconds = 3, milliseconds = 4, microseconds = 5, nanoseconds = 6,
                time_unit = :ns,
            )
        )
    ) == [86523004005006]

    @test isequal(_col1(duration(days = col("d")); df = DataFrame((; d = [1, missing]))), [Day(1), missing])
end

# py-polars: functions/as_datatype/test_duration.py::test_datetime_duration_offset,
# ::test_date_duration_offset, ::test_add_duration_3786
@testset "duration added to datetimes and dates" begin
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

    dfd = DataFrame((; date = [Date(10, 1, 1), Date(2000, 7, 5), Date(9990, 12, 31)], offset = [365, 7, -31]))
    out = select(
        dfd,
        alias(col("date") + duration(days = col("offset")), "add_days"),
        alias(col("date") - duration(days = col("offset")), "sub_days"),
        alias(col("date") + duration(weeks = col("offset")), "add_weeks"),
        alias(col("date") - duration(weeks = col("offset")), "sub_weeks"),
    )
    @test out[:add_days] == [Date(11, 1, 1), Date(2000, 7, 12), Date(9990, 11, 30)]
    @test out[:sub_days] == [Date(9, 1, 1), Date(2000, 6, 28), Date(9991, 1, 31)]
    @test out[:add_weeks] == [Date(16, 12, 30), Date(2000, 8, 23), Date(9990, 5, 28)]
    @test out[:sub_weeks] == [Date(3, 1, 3), Date(2000, 5, 17), Date(9991, 8, 5)]

    df = DataFrame((; datetime = [DateTime(2022, 1, 1), DateTime(2022, 1, 2)], add = [1, 2]))
    out = collect(
        with_columns(
            slice(lazy(df), 0, 1),
            alias(col("datetime") + duration(weeks = col("add")), "add_weeks"),
            alias(col("datetime") + duration(days = col("add")), "add_days"),
            alias(col("datetime") + duration(seconds = col("add")), "add_seconds"),
            alias(col("datetime") + duration(milliseconds = col("add")), "add_milliseconds"),
            alias(col("datetime") + duration(hours = col("add")), "add_hours"),
        )
    )
    @test out[:datetime] == [DateTime(2022, 1, 1)]
    @test out[:add] == [1]
    @test out[:add_weeks] == [DateTime(2022, 1, 8)]
    @test out[:add_days] == [DateTime(2022, 1, 2)]
    @test out[:add_seconds] == [DateTime(2022, 1, 1, 0, 0, 1)]
    @test out[:add_milliseconds] == [DateTime(2022, 1, 1, 0, 0, 0, 1)]
    @test out[:add_hours] == [DateTime(2022, 1, 1, 1)]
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
    @test _col1(duration(milliseconds = 4)) == [Microsecond(4000)]
    @test eltype(_col1(duration(milliseconds = 4))) == Microsecond

    # broken: py-polars picks `time_unit = "ns"` when `nanoseconds` is given and no unit is; `duration`
    # defaults to `:us` and drops the 10ns.
    dflt = duration(milliseconds = 4, microseconds = 3_000, nanoseconds = 10)
    @test_broken _col1(Dt.total_nanoseconds(dflt)) == [7_000_010]
end

# py-polars: functions/as_datatype/test_duration.py::test_duration_wildcard_expansion,
# ::test_duration_from_i128_23050
@testset "duration wildcard and Int128 input" begin
    r = select(DataFrame((; a = [1], b = [2])), keep_name(duration(hours = col("*"))))
    @test names(r) == ["a", "b"]
    @test r[:a] == [Dates.Second(3600)]
    @test r[:b] == [Dates.Second(7200)]

    # an Int128 column can only come from a file
    path = joinpath(mktempdir(), "a.csv")
    write(path, "a,b\n99999999999999999999,99999999999999999999\n1478262,532440\n84879,309209\n")
    i128 = collect(slice(scan_csv(path), 1, 2))
    @test eltype(i128[:a]) <: Union{Missing, Int128}
    @test _col1(duration(microseconds = col("a") + col("b")); df = i128) ==
        _col1(duration(seconds = col("s"), microseconds = col("u")); df = DataFrame((; s = [2, 0], u = [10702, 394088])))
end

@testset "date constructor name" begin
    df = DataFrame((; d = [1, 2, 3]))
    r = select(df, date(2024, 1, col("d")))
    @test names(r) == ["date"]
    @test r[:date] == [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3)]
end

# py-polars: functions/as_datatype/test_time.py::test_time
@testset "time constructor" begin
    r = select(_one(), time(9, 30))
    @test names(r) == ["time"]
    @test r[:time] == [Time(9, 30)]
    # `Base.time()` still works
    @test time() isa Float64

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

# py-polars: functions/range/test_int_range.py::test_int_range, ::test_int_range_alias,
# ::test_int_range_decreasing, ::test_int_range_expr, ::test_int_range_eager, ::test_int_range_lazy,
# ::test_int_range_schema, ::test_int_range_index_type_negative
@testset "int_range" begin
    @test _col1(int_range(0, 3)) == [0, 1, 2]
    @test _names(int_range(0, 3)) == ["literal"]

    # `arange` upstream
    r = collect(filter(lazy(DataFrame((; a = [1, 1, 1]))), col("a") >= int_range(0, 3)))
    @test r[:a] == [1, 1]
    @test _col1(int_range(0, 10; step = 2)) == [0, 2, 4, 6, 8]

    @test _col1(int_range(10, 1; step = -2)) == [10, 8, 6, 4, 2]
    @test _col1(int_range(10, -1; step = -1)) == collect(10:-1:0)

    r = select(DataFrame((; a = ["foobar", "barfoo"])), int_range(0, count(col("a")) * 10))
    @test size(r) == (20, 1)
    @test r[1][end] == 19

    @test collect(select(lazy(_one()), alias(int_range(8, 0; step = -2), "n")))[:n] == [8, 6, 4, 2]

    q = select(lazy(DataFrame((; x = Int[]))), alias(int_range(-3, 3), "int"))
    @test collect_schema(q).types == (Union{Missing, Int64},)
    @test eltype(collect(q)[:int]) == Int64

    r = select(_one(), int_range(alias(cast(lit(3), UInt32), "start"), -1; step = -1))
    @test names(r) == ["start"]
    @test r[:start] == [3, 2, 1, 0]

    u16 = _col1(int_range(0, 3; dtype = UInt16))
    @test u16 == [0, 1, 2]
    @test eltype(u16) == UInt16
    @test_throws PolarsError select(_one(), int_range(0, 3; step = 0))
end

# py-polars: functions/range/test_int_range.py::test_int_ranges_empty, ::test_int_range_input_shape_empty,
# ::test_int_range_input_shape_multiple_values
@testset "int_range empty results and non-scalar bounds" begin
    for (a, b, s) in ((0, -5, 1), (5, 0, 1), (0, 5, -1))
        r = _col1(int_range(a, b; step = s))
        @test isempty(r)
        @test eltype(r) == Int64
    end

    none = filter(col("x"), col("x") > 5)
    for (a, b) in ((none, 5), (5, none), (none, none))
        @test_throws PolarsError select(_one(), int_range(a, b))
    end
    two = DataFrame((; a = [10, 15]))
    for (a, b) in ((col("a"), 5), (5, col("a")), (col("a"), col("a")))
        @test_throws PolarsError select(two, int_range(a, b))
    end
end

# py-polars: functions/range/test_int_range.py::test_int_range_null_input,
# ::test_int_range_invalid_conversion, ::test_int_range_non_integer_dtype,
# ::test_int_range_non_int_dtype
@testset "int_range errors" begin
    one = _one()
    @test_throws PolarsError select(one, int_range(3, missing; step = -1, dtype = UInt32))
    @test_throws PolarsError select(one, int_range(3, -1; step = -1, dtype = UInt32))
    @test_throws PolarsError select(one, int_range(3, -1; step = -1, dtype = Float64))
    @test_throws PolarsError select(one, int_range(0, 3; dtype = String))
end

# py-polars: functions/range/test_int_range.py::test_int_range_len_count
@testset "int_range up to a length or count" begin
    lf = lazy(DataFrame((; a = [1, 2, missing, 4, 5, 6])))
    not4 = filter(col("a"), coalesce(col("a") != 4, true)) # `ne_missing` upstream
    # `pl.col.a.len()` counts nulls too
    for (e, n) in (
            (len(), 6), (count(col("a")) + null_count(col("a")), 6), (count(not4) + null_count(not4), 5),
            (count(col("a")), 5), (count(not4), 4),
        )
        r = collect(select(lf, alias(int_range(0, e; dtype = UInt32), "r")))
        @test r[:r] == collect(0:(n - 1))
        @test eltype(r[:r]) == UInt32
    end
end

# py-polars: functions/range/test_date_range.py::test_date_range, ::test_date_range_eager,
# ::test_date_range_name, ::test_date_range_datetime_input, ::test_date_range_expr_scalar,
# ::test_date_range_end_of_month_5441, ::test_long_date_range_12461
@testset "date_range" begin
    @test _col1(date_range(Date(2022, 1, 1), Date(2022, 3, 1); interval = "1mo")) ==
        [Date(2022, 1, 1), Date(2022, 2, 1), Date(2022, 3, 1)]
    three = [Date(2022, 1, 1), Date(2022, 1, 2), Date(2022, 1, 3)]
    @test _col1(date_range(Date(2022, 1, 1), Date(2022, 1, 3))) == three
    @test _col1(date_range(DateTime(2022, 1, 1, 12), DateTime(2022, 1, 3); interval = "1d")) == three

    @test _names(date_range(Date(2022, 1, 1), Date(2022, 1, 3))) == ["literal"]
    left = DataFrame((; left = [Date(2020, 1, 1)]))
    @test _names(date_range(first(col("left")), Date(2020, 1, 3)); df = left) == ["left"]

    dfa = DataFrame((; a = [Date(2025, 1, 3), Date(2025, 1, 1)]))
    @test _col1(date_range(min(col("a")), max(col("a"))); df = dfa) ==
        [Date(2025, 1, 1), Date(2025, 1, 2), Date(2025, 1, 3)]

    @test _col1(date_range(Date(2020, 1, 31), Date(2020, 3, 31); interval = "1mo", closed = :both)) ==
        [Date(2020, 1, 31), Date(2020, 2, 29), Date(2020, 3, 31)]

    long = _col1(date_range(Date(1900, 1, 1), Date(2300, 1, 1)))
    @test (long[1], long[end]) == (Date(1900, 1, 1), Date(2300, 1, 1))
    @test all(==(Day(1)), diff(long))
end

# py-polars: functions/range/test_date_range.py::test_date_range_start_end_interval_forwards,
# ::test_date_range_start_later_than_end, ::test_date_range_input_shape_empty,
# ::test_date_range_input_shape_multiple_values, ::test_date_range_24h_interval_raises,
# ::test_date_range_invalid_time_unit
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

    single = DateTime(2022, 1, 2)
    none = DataFrame((; e = DateTime[]))
    for (x, y) in ((col("e"), single), (single, col("e")), (col("e"), col("e")))
        @test_throws PolarsError select(none, date_range(x, y))
    end
    two = DataFrame((; m = [DateTime(2022, 1, 3), DateTime(2022, 1, 4)]))
    for (x, y) in ((col("m"), single), (single, col("m")), (col("m"), col("m")))
        @test_throws PolarsError select(two, date_range(x, y))
    end

    @test_throws PolarsError date_range(Date(2022, 1, 1), Date(2022, 1, 3); interval = "24h")
    @test_throws PolarsError date_range(Date(2021, 12, 16), Date(2021, 12, 18); interval = "1X")
end

# py-polars: functions/range/test_datetime_range.py::test_datetime_range,
# ::test_datetime_range_output_ns_due_to_interval, ::test_datetime_range_with_nanoseconds_overflow_15735
@testset "datetime_range" begin
    r = _col1(datetime_range(Date(1985, 1, 1), Date(2015, 7, 1); interval = "1d12h"))
    @test length(r) == 7426
    @test r[[1, 2, 3, end]] ==
        [DateTime(1985, 1, 1), DateTime(1985, 1, 2, 12), DateTime(1985, 1, 4), DateTime(2015, 6, 30, 12)]

    for tu in (:ms, :us, :ns)
        r = _col1(datetime_range(DateTime(2020, 1, 1), Date(2020, 1, 2); interval = "2h", time_unit = tu))
        @test r == DateTime(2020, 1, 1) .+ Hour.(0:2:24)
    end

    @test _col1(datetime_range(Date(2022, 1, 1), Date(2022, 1, 2); interval = "1h30m")) ==
        collect(DateTime(2022, 1, 1):Minute(90):DateTime(2022, 1, 2))

    ns = datetime_range(DateTime(2022, 1, 1), DateTime(2022, 1, 1, 0, 1); interval = "987456321ns", time_unit = :ns)
    r = _col1(ns)
    @test length(r) == 61
    @test _col1(Dt.second(ns))[end] == 59
    @test _col1(cast(ns, String))[end] == "2022-01-01 00:00:59.247379260"
    # broken: py-polars picks `time_unit = "ns"` for an interval in "ns"; `datetime_range` defaults to
    # `:us`, which truncates the interval to 987456µs.
    dflt = datetime_range(DateTime(2022, 1, 1), DateTime(2022, 1, 1, 0, 1); interval = "987456321ns")
    @test_broken _col1(cast(dflt, String))[end] == "2022-01-01 00:00:59.247379260"

    # same cause: an interval of 1ns raises without `time_unit = :ns`
    stop = cast_datetime(lit(1735689600000001); time_unit = :us)
    one_ns = datetime_range(DateTime(2025, 1, 1), stop; interval = "1ns", time_unit = :ns)
    @test length(_col1(one_ns)) == 1001
    @test_broken length(_col1(datetime_range(DateTime(2025, 1, 1), stop; interval = "1ns"))) == 1001

    r = _col1(datetime_range(Date(2000, 1, 1), Date(2300, 1, 1); interval = "24h"))
    @test length(r) == 109574
    @test eltype(r) == DateTime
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

# py-polars: functions/range/test_datetime_range.py::test_datetime_range_invalid_time_unit,
# ::test_datetime_range_interval_too_small, ::test_datetime_range_invalid_time_zone,
# ::test_dt_range_with_nanosecond_interval_19931, ::test_datetime_range_with_unsupported_datetimes
@testset "datetime_range errors" begin
    @test_throws PolarsError datetime_range(DateTime(2021, 12, 16), DateTime(2021, 12, 16, 3); interval = "1X")
    @test_throws PolarsError datetime_range(DateTime(2001, 1, 1), DateTime(2001, 1, 3); time_zone = "foo")
    one = _one()
    @test_throws PolarsError select(
        one, datetime_range(DateTime(2025, 1, 1), DateTime(2025, 1, 5); interval = "1ns", time_unit = :us)
    )
    @test_throws PolarsError select(
        one,
        datetime_range(
            date(2022, 1, 1), date(2022, 1, 1); time_zone = "Asia/Kathmandu", interval = "1ns", time_unit = :ms
        ),
    )
    @test_throws PolarsError select(
        one,
        datetime_range(
            DateTime(2021, 11, 7, 1), DateTime(2021, 11, 7, 2); interval = "1h", time_zone = "America/Chicago"
        ),
    )
    @test_throws PolarsError select(
        one,
        datetime_range(DateTime(2021, 3, 28, 2, 30), DateTime(2021, 3, 28, 4); interval = "1h", time_zone = "Europe/Vienna"),
    )
end

# py-polars: functions/range/test_datetime_range.py::test_datetime_range_lazy_time_zones,
# ::test_timezone_aware_datetime_range
@testset "datetime_range with zoned bounds" begin
    kath = "Asia/Kathmandu"
    a, b = _in_zone(DateTime(2020, 1, 1), kath), _in_zone(DateTime(2020, 1, 2), kath)
    lf = lazy(select(_one(), alias(a, "start"), alias(b, "stop")))
    r = collect(with_columns(lf, datetime_range(a, b; interval = "678d", time_zone = "Pacific/Tarawa")))
    @test names(r) == ["start", "stop", "literal"]
    @test collect(r[:start]) == _zdt(kath, DateTime(2020, 1, 1))
    @test collect(r[:stop]) == _zdt(kath, DateTime(2020, 1, 2))
    @test collect(r[:literal]) == _zdt("Pacific/Tarawa", DateTime(2020, 1, 1, 6, 15))

    sh = "Asia/Shanghai"
    low = _in_zone(DateTime(2022, 10, 17, 10), sh)
    r = _col1(datetime_range(low, _in_zone(DateTime(2022, 11, 17, 10), sh); interval = "5d"))
    @test r == _zdt(sh, (DateTime(2022, 10, 17, 10) .+ Day.(0:5:30))...)
    @test all(==(TimeZone(sh)), timezone.(r))
    @test_throws PolarsError select(
        _one(), datetime_range(low, DateTime(2022, 11, 17, 10); interval = "5d", time_zone = "UTC")
    )
end

# py-polars: functions/range/test_datetime_range.py::test_tzaware_datetime_range_crossing_dst_hourly,
# ::test_tzaware_datetime_range_crossing_dst_daily, ::test_tzaware_datetime_range_crossing_dst_weekly,
# ::test_tzaware_datetime_range_crossing_dst_monthly
@testset "datetime_range across a DST change" begin
    chi = tz"America/Chicago"
    range_chi(stop, interval) =
        _col1(datetime_range(DateTime(2021, 11, 7), stop; interval, time_zone = "America/Chicago"))
    @test range_chi(DateTime(2021, 11, 7, 2), "1h") == [
        ZonedDateTime(DateTime(2021, 11, 7), chi), ZonedDateTime(DateTime(2021, 11, 7, 1), chi, 1),
        ZonedDateTime(DateTime(2021, 11, 7, 1), chi, 2), ZonedDateTime(DateTime(2021, 11, 7, 2), chi),
    ]
    @test range_chi(DateTime(2021, 11, 11), "2d") ==
        ZonedDateTime.(DateTime.(2021, 11, [7, 9, 11]), chi)
    @test range_chi(DateTime(2021, 11, 20), "1w") == ZonedDateTime.(DateTime.(2021, 11, [7, 14]), chi)
    @test range_chi(DateTime(2021, 12, 20), "1mo") == ZonedDateTime.([DateTime(2021, 11, 7), DateTime(2021, 12, 7)], chi)
end

# py-polars: functions/range/test_datetime_range.py::test_datetime_range_end_of_month_5441,
# ::test_datetime_range_specifying_ambiguous_11713
@testset "datetime_range month ends and ambiguous bounds" begin
    jan, feb, mar = DateTime(2020, 1, 31), DateTime(2020, 2, 29), DateTime(2020, 3, 31)
    for (closed, expected) in ((:right, [feb, mar]), (:left, [jan, feb]), (:none, [feb]), (:both, [jan, feb, mar]))
        @test _col1(datetime_range(Date(2020, 1, 31), Date(2020, 3, 31); interval = "1mo", closed)) == expected
    end

    mad = tz"Europe/Madrid"
    two(i) = ZonedDateTime(DateTime(2023, 10, 29, 2), mad, i)
    three = ZonedDateTime(DateTime(2023, 10, 29, 3), mad)
    for (ambiguous, expected) in (("earliest", [two(1), two(2), three]), ("latest", [two(2), three]))
        e = datetime_range(
            Dt.replace_time_zone(datetime(2023, 10, 29; hour = 2), "Europe/Madrid"; ambiguous),
            Dt.replace_time_zone(datetime(2023, 10, 29; hour = 3), "Europe/Madrid");
            interval = "1h",
        )
        @test _names(e) == ["datetime"]
        @test _col1(e) == expected
    end
end

# py-polars: functions/range/test_datetime_range.py::test_datetime_range_start_end_interval_forwards,
# ::test_datetime_range_expr_scalar, ::test_datetime_range_fast_slow_paths
@testset "datetime_range over time units and time zones" begin
    a, b = Date(2025, 1, 1), Date(2025, 1, 10)
    dfa = DataFrame((; a = [Date(2025, 1, 3), Date(2025, 1, 1)]))
    kath = tz"Asia/Kathmandu"
    for (tu, tz) in Iterators.product((:ms, :us, :ns), (nothing, "Asia/Kathmandu"))
        expected(days) = tz === nothing ? DateTime.(2025, 1, days) : ZonedDateTime.(DateTime.(2025, 1, days), kath)
        kw = (; time_unit = tu, time_zone = tz)
        for (closed, days) in ((:left, [1, 4, 7]), (:right, [4, 7, 10]), (:none, [4, 7]), (:both, [1, 4, 7, 10]))
            @test _col1(datetime_range(a, b; interval = "3d", closed, kw...)) == expected(days)
        end
        @test isempty(_col1(datetime_range(b, a; interval = "3d", kw...)))
        @test _col1(datetime_range(min(col("a")), max(col("a")); interval = "1d", kw...); df = dfa) == expected(1:3)
    end

    # upstream's property: a zone without DST gives the same wall-clock values as no zone
    for (interval, stop, closed) in (("7s", DateTime(1965, 3, 1, 12, 0, 56), :left), ("3mo", DateTime(1967, 3, 1, 12), :right))
        start = DateTime(1965, 3, 1, 12)
        slow = Dt.replace_time_zone(datetime_range(start, stop; interval, closed, time_zone = "Asia/Kathmandu"), nothing)
        fast = _col1(datetime_range(start, stop; interval, closed))
        @test length(fast) == 8
        @test _col1(slow) == fast
    end
end

# py-polars: functions/range/test_time_range.py::test_time_range_eager_explode,
# ::test_time_range_start_equals_end, ::test_time_range_start_equals_end_open,
# ::test_time_range_start_later_than_end, ::test_time_range_name
@testset "time_range" begin
    @test _col1(time_range(Time(9), Time(11))) == [Time(9), Time(10), Time(11)]
    t = Time(12)
    @test _col1(time_range(t, t; closed = :both)) == [t]
    for closed in (:left, :right, :none)
        r = _col1(time_range(t, t; closed))
        @test isempty(r)
        @test eltype(r) == Time
    end
    @test isempty(_col1(time_range(Time(12), Time(11))))

    @test _names(time_range(Time(10), Time(12))) == ["literal"]
    @test _names(time_range(alias(lit(Time(10)), "s1"), alias(lit(Time(12)), "s2"))) == ["s1"]
end

# py-polars: functions/range/test_time_range.py::test_time_range_input_shape_empty,
# ::test_time_range_input_shape_multiple_values, ::test_time_range_invalid_step
@testset "time_range errors" begin
    two = DataFrame((; t = [Time(11), Time(12)]))
    none = filter(col("t"), lit(false))
    for (a, b) in (
            (none, Time(12)), (Time(12), none), (none, none),
            (col("t"), Time(12)), (Time(12), col("t")), (col("t"), col("t")),
        )
        @test_throws PolarsError select(two, time_range(a, b))
    end
    for interval in ("0ns", "-10m")
        @test_throws PolarsError select(_one(), time_range(Time(11), Time(12); interval))
    end
end

# py-polars: functions/range/test_time_range.py::test_time_range_lit_lazy, ::test_time_range_lit_eager
@testset "time_range sub-second intervals" begin
    step = "5h45m10s333ms"
    @test _col1(time_range(Time(1, 2, 3), Time(23, 59, 59); interval = step, closed = :right)) ==
        [Time(6, 47, 13, 333), Time(12, 32, 23, 666), Time(18, 17, 33, 999)]
    # upstream leaves `start`/`end` out here, which means these two
    last = Time(23, 59, 59, 999, 999, 999)
    @test _col1(time_range(Time(0), last; interval = step)) ==
        [Time(0), Time(5, 45, 10, 333), Time(11, 30, 20, 666), Time(17, 15, 30, 999), Time(23, 0, 41, 332)]
    @test _col1(time_range(Time(23, 59, 59, 999, 980), last; interval = "10000ns")) ==
        [Time(23, 59, 59, 999, 980), Time(23, 59, 59, 999, 990)]
end

@testset "time_range: an hour apart by default" begin
    r = select(DataFrame((; x = [1])), time_range(Time(21), Time(23, 30)) |> alias("t"))
    @test collect(r[:t]) == [Time(21), Time(22), Time(23)]
end
