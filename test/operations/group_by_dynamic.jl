using TimeZones

@testset "group_by_dynamic" begin
    lf = lazy(hourly_store_df())

    # basic daily bucketing
    r1 = group_by_dynamic(lf, "time"; every = "1d") |>
        x -> agg(x, Polars.sum(col("value"))) |>
        collect
    @test size(r1) == (1, 2)
    @test r1[:time] == [DateTime(2024, 1, 1)]
    @test r1[:value] == [sum(1:24)]

    # extra group-by key
    r2 = group_by_dynamic(lf, "time", ["store"]; every = "12h") |>
        x -> agg(x, Polars.sum(col("value"))) |>
        collect
    by_store_window = Dict((r2[:store][i], r2[:time][i]) => r2[:value][i] for i in eachindex(r2[:store]))
    @test by_store_window[("a", DateTime(2024, 1, 1, 0))] == sum(1:2:12)
    @test by_store_window[("a", DateTime(2024, 1, 1, 12))] == sum(13:2:24)
    @test by_store_window[("b", DateTime(2024, 1, 1, 0))] == sum(2:2:12)
    @test by_store_window[("b", DateTime(2024, 1, 1, 12))] == sum(14:2:24)

    # rolling
    r3 = rolling(lf, "time"; period = "3h") |>
        x -> agg(x, Polars.sum(col("value"))) |>
        collect
    @test size(r3) == (24, 2)
    @test r3[:value] == [sum(max(1, i - 2):i) for i in 1:24]
end

@testset "rolling: the default window ends at the row" begin
    # upstream's own default; "0ns" is a window that starts at the row instead
    lf = lazy(hourly_store_df())
    values(; kwargs...) = collect(collect(agg(rolling(lf, "time"; kwargs...), col("value")))[:value])
    @test values(; period = "2h") == [i == 1 ? [1] : [i - 1, i] for i in 1:24]
    @test values(; period = "2h") == values(; period = "2h", offset = "-2h")
    @test values(; period = "1d2h") == values(; period = "1d2h", offset = "-1d2h")
    @test values(; period = "2h", closed = :both)[3] == [1, 2, 3]
    @test values(; period = "2h", offset = "0ns") == [collect((i + 1):min(i + 2, 24)) for i in 1:24]
end

# Whether `t` is in the window from `lo` to `hi`
_in_window(t, lo, hi, closed) =
    (closed in (:left, :both) ? lo <= t : lo < t) && (closed in (:right, :both) ? t <= hi : t < hi)

@testset "rolling with offset and closed variants" begin
    df = hourly_store_df()
    times, values = collect(df[:time]), collect(df[:value])
    cases = [
        [("-3h", (; closed)) for closed in (:left, :right, :both, :none)]
        [(offset, (; offset)) for offset in ("0ns", "1h", "-1h")]
        [("1h", (; offset = "1h", closed = :both))]
    ]
    offsets = Dict("-3h" => Hour(-3), "0ns" => Hour(0), "1h" => Hour(1), "-1h" => Hour(-1))
    for (offset, kwargs) in cases
        r = collect(agg(rolling(lazy(df), "time"; period = "3h", kwargs...), alias(count(col("value")), "n"), col("value")))
        windows = [
            values[_in_window.(times, t + offsets[offset], t + offsets[offset] + Hour(3), get(kwargs, :closed, :right))]
                for t in times
        ]
        @test names(r) == ["time", "n", "value"]
        @test collect(r[:time]) == times
        @test collect(r[:value]) == windows
        @test collect(r[:n]) == length.(windows)
    end
end

@testset "group_by_dynamic with kwarg variants" begin
    df = hourly_store_df()
    lf = lazy(df)
    times, values = collect(df[:time]), collect(df[:value])
    day = DateTime(2024, 1, 1)
    windowed(; kwargs...) = collect(agg(group_by_dynamic(lf, "time"; kwargs...), col("value")))

    for closed in (:left, :right, :both, :none)
        r = windowed(; every = "6h", closed)
        # only with `:right` is the first row in a window that starts before it
        expected = [lo => values[_in_window.(times, lo, lo + Hour(6), closed)] for lo in day .+ Hour.((closed == :right ? -6 : 0):6:18)]
        @test (collect(r[:time]) .=> collect(r[:value])) == filter(w -> !isempty(last(w)), expected)
    end

    chunks = [values[i:(i + 5)] for i in 1:6:24]
    for (label, first_label) in ((:left, day), (:right, day + Hour(6)), (:data_point, day))
        r = windowed(; every = "6h", label)
        @test collect(r[:time]) == first_label .+ Hour.(0:6:18)
        @test collect(r[:value]) == chunks
    end
    # the first row in the window, not its start
    r = windowed(; every = "5h", label = :data_point, start_by = :window_bound)
    starts = [first(times[lo .<= times .< lo + Hour(5)]) for lo in collect(windowed(; every = "5h")[:time])]
    @test collect(r[:time]) == starts

    r = windowed(; every = "6h", include_boundaries = true)
    @test names(r) == ["_lower_boundary", "_upper_boundary", "time", "value"]
    @test collect(r[:_lower_boundary]) == collect(r[:time]) == day .+ Hour.(0:6:18)
    @test collect(r[:_upper_boundary]) == day .+ Hour.(6:6:24)
    @test names(windowed(; every = "6h", include_boundaries = false)) == ["time", "value"]

    # 2024-01-01 is a Monday
    weekdays = (:monday, :tuesday, :wednesday, :thursday, :friday, :saturday, :sunday)
    for (i, start_by) in enumerate(weekdays)
        r = windowed(; every = "1w", start_by)
        @test collect(r[:time]) == [day - Day(mod(1 - i, 7))]
        @test collect(r[:value]) == [values]
    end
    for start_by in (:window_bound, :data_point)
        r = windowed(; every = "1d", start_by)
        @test (collect(r[:time]), collect(r[:value])) == ([day], [values])
    end
end

@testset "group_by_dynamic/rolling duration strings survive GC pressure" begin
    # `every`/`period`/`offset` are passed to the FFI as raw (pointer, len) pairs, so the ccall
    # site must hold them in `GC.@preserve` -- nothing else roots them past their last "normal"
    # Julia-side use. Build them via `join`/`string` (not literals -- to defeat any accidental
    # string interning) and force collection *between* construction and the ccall to make an
    # unrooted string get freed if it can be.
    lf = lazy(hourly_store_df())

    every = join(["1", "d"])
    period = join(["3", "h"])
    offset = join(["0", "ns"])
    GC.gc(true)

    r1 = group_by_dynamic(lf, "time"; every) |>
        x -> agg(x, Polars.sum(col("value"))) |>
        collect
    @test size(r1) == (1, 2)

    r2 = rolling(lf, "time"; period, offset) |>
        x -> agg(x, Polars.count(col("value"))) |>
        collect
    @test size(r2)[1] > 0
end

@testset "group_by_dynamic abort-safety: negative every, and every/column-kind mismatch" begin
    # a non-positive `every` is a clean PolarsError, not a crash (py-polars test_group_by_dynamic_validation)
    df = DataFrame((; index = [0, 0, 1, 1], group = ["banana", "pear", "banana", "pear"], weight = [2, 3, 5, 7]))
    @test_throws PolarsError agg(
        group_by_dynamic(lazy(df), "index", ["group"]; every = "-1i", period = "2i"), col("weight")
    ) |> collect

    # a parsed-integer duration ("Ni") against a temporal column, and a calendar duration ("Nd")
    # against a plain integer column, are each the wrong convention for that column's kind --
    # both raise cleanly (the same domain-mismatch class `upsample` hits, see batch 10's
    # test/operations/frame_verbs.jl upsample testset) (py-polars test_group_by_dynamic_invalid)
    df_temporal = DataFrame((; values = [1, 4], times = [DateTime(2020, 1, 3), DateTime(2020, 1, 1)]))
    df_temporal_sorted = sort(df_temporal, col("times"))
    @test_throws PolarsError agg(
        group_by_dynamic(lazy(df_temporal_sorted), "times"; every = "3000i"),
        Base.sum(col("values")) |> alias("sum"),
    ) |> collect

    df_indexed = with_row_index(df_temporal)
    @test_throws PolarsError agg(
        group_by_dynamic(lazy(df_indexed), "index"; every = "3000d"),
        Base.sum(col("values")) |> alias("sum"),
    ) |> collect
end

@testset "group_by_dynamic and rolling of a DataFrame" begin
    df = hourly_store_df()
    same(a, b) = isequal(Tables.columntable(a), Tables.columntable(b))
    for (f, options) in ((group_by_dynamic, (; every = "6h", closed = :right)), (rolling, (; period = "3h"))), by in ([], ["store"])
        eager = agg(f(df, "time", by; options...), sum(col("value")))
        @test eager isa DataFrame
        @test same(eager, collect(agg(f(lazy(df), "time", by; options...), sum(col("value")))))
        # the same windows, one at a time
        groups = collect(f(df, "time", by; options...))
        @test [sum(group["value"]) for (_, group) in groups] == collect(eager["value"])
        for name in names(eager)[1:(end - 1)]
            @test [key[Symbol(name)] for (key, _) in groups] == collect(eager[name])
        end
        @test all(names(group) == names(df) for (_, group) in groups)
    end
    # there is one index column, for both kinds of frames
    for frame in (df, lazy(df)), index in (["time", "store"], ["time"], ("time", "store"))
        @test_throws MethodError group_by_dynamic(frame, index; every = "6h")
        @test_throws MethodError rolling(frame, index; period = "3h")
    end
    # a window can be empty
    before = [collect(group["value"]) for (_, group) in rolling(head(df, 4), "time"; period = "2h", closed = :left)]
    @test before == [[], [1], [1, 2], [2, 3]]
    # all windows together have many more rows than the frame
    long = DataFrame((; i = 1:3000, x = 1:3000))
    windows = rolling(long, "i"; period = "500i")
    @test all(((i, (key, group)),) -> key.i == i && group["x"] == max(1, i - 499):i, enumerate(windows))
end

# A column of wall-clock times in `tz` (`nothing` for none), and what reading such a time gives.
_dyn_localize(df, column, tz) =
    tz === nothing ? df : with_columns(df, Dt.replace_time_zone(col(column), tz))
_dyn_at(tz, args...) = tz === nothing ? DateTime(args...) : ZonedDateTime(DateTime(args...), TimeZone(tz))
_dyn_same(df, expected) = isequal(Tables.columntable(df), expected)

# py-polars: operations/test_group_by_dynamic.py::test_group_by_dynamic, ::test_dynamic_group_by_timezone_awareness,
# ::test_group_by_dynamic_startby_5599
@testset "group_by_dynamic: quarters, time zones and start_by" begin
    df = DataFrame(
        (;
            dt = [
                DateTime(2021, 12, 31), DateTime(2022, 1, 1, 0, 0, 1), DateTime(2022, 3, 31, 0, 0, 1),
                DateTime(2022, 4, 1, 0, 0, 1),
            ],
        )
    )
    r = agg(group_by_dynamic(sort(df, "dt"), "dt"; every = "1q"), alias(count(col("dt")), "num_points"))
    r = sort(r, "dt")
    @test _dyn_same(r, (dt = [DateTime(2021, 10, 1), DateTime(2022, 1, 1), DateTime(2022, 4, 1)], num_points = [1, 2, 1]))
    @test nonmissingtype.(collect(Tables.schema(r).types)) == [DateTime, UInt32]

    df = DataFrame((; datetime = collect(DateTime(2020, 1, 1):Day(1):DateTime(2020, 1, 10)), value = 1:10))
    df = with_columns(df, Dt.replace_time_zone(cast_datetime(col("datetime"); time_unit = :ns), "UTC"))
    r = agg(
        group_by_dynamic(
            df, "datetime"; every = "3d", offset = "-1d", closed = :right, include_boundaries = true,
            label = :data_point
        ),
        last(col("value"))
    )
    utc(month_day...) = _dyn_at("UTC", 2020, month_day...)
    @test names(r) == ["_lower_boundary", "_upper_boundary", "datetime", "value"]
    @test nonmissingtype.(collect(Tables.schema(r).types)) == [ZonedDateTime, ZonedDateTime, ZonedDateTime, Int64]
    @test collect(r["datetime"]) == utc.(1, [1, 3, 6, 9])
    @test collect(r["_upper_boundary"]) == utc.(1, [2, 5, 8, 11])
    @test collect(r["value"]) == [2, 5, 8, 10]
    # the physical integers show that all three are still in nanoseconds
    stored = select(r, cast(col("_lower_boundary", "_upper_boundary", "datetime"), Int64))
    @test collect(stored["datetime"]) == [Dates.value(DateTime(2020, 1, d) - DateTime(1970)) * 10^6 for d in (1, 3, 6, 9)]
    @test collect(stored["_upper_boundary"]) == [Dates.value(DateTime(2020, 1, d) - DateTime(1970)) * 10^6 for d in (2, 5, 8, 11)]

    for tz in (nothing, "UTC", "Asia/Kathmandu")
        at(args...) = _dyn_at(tz, args...)
        range(start, stop, interval) = _dyn_localize(
            select(DataFrame((; x = [0])), alias(datetime_range(start, stop; interval), "date")), "date", tz
        )
        df = range(DateTime(2022, 12, 16), DateTime(2022, 12, 16, 3), "30m")
        r = agg(
            group_by_dynamic(df, "date"; every = "31m", include_boundaries = true, label = :data_point, start_by = :data_point),
            len()
        )
        t(h, m) = at(2022, 12, 16, h, m)
        @test _dyn_same(
            r, (
                _lower_boundary = [t(0, 0), t(0, 31), t(1, 2), t(1, 33), t(2, 4), t(2, 35)],
                _upper_boundary = [t(0, 31), t(1, 2), t(1, 33), t(2, 4), t(2, 35), t(3, 6)],
                date = [t(0, 0), t(1, 0), t(1, 30), t(2, 0), t(2, 30), t(3, 0)],
                len = [2, 1, 1, 1, 1, 1],
            )
        )

        df = range(DateTime(2022, 1, 1), DateTime(2022, 1, 12, 7), "12h")
        df = with_columns(df, alias(Dt.weekday(col("date")), "day"))
        day(d) = at(2022, 1, d)
        for (start_by, lower, upper, lens, data_day) in (
                (:monday, [3, 10], [6, 13], [6, 5], [1, 1]),
                (:saturday, [1, 8], [4, 11], [6, 6], [6, 6]),
            )
            gb = group_by_dynamic(
                df, "date"; every = "1w", period = "3d", include_boundaries = true, start_by, label = :data_point
            )
            r = agg(gb, len(), alias(first(col("day")), "data_day"))
            @test _dyn_same(
                r, (_lower_boundary = day.(lower), _upper_boundary = day.(upper), date = day.(lower), len = lens, data_day = data_day)
            )
        end
    end
end

# py-polars: operations/test_group_by_dynamic.py::test_group_by_dynamic_by_monday_and_offset_5444,
# ::test_group_by_dynamic_label, ::test_group_by_dynamic_label_with_by, ::test_group_by_dynamic_slice_pushdown,
# ::test_rolling_kernels_group_by_dynamic_7548, ::test_rolling_dynamic_sortedness_check, ::test_no_sorted_no_error
@testset "group_by_dynamic: labels, group keys and sortedness" begin
    df = DataFrame(
        (;
            date = ["2022-11-01", "2022-11-02", "2022-11-05", "2022-11-08", "2022-11-08", "2022-11-09", "2022-11-10"],
            label = ["a", "b", "a", "a", "b", "a", "b"], value = 1:7,
        )
    )
    df = with_columns(df, Strings.to_date(col("date"); format = "%Y-%m-%d"))
    weekly(frame) = agg(group_by_dynamic(frame, "date", ["label"]; every = "1w", offset = "1d", start_by = :monday), sum(col("value")))
    r = weekly(df)
    dates = [Date(2022, 11, 1), Date(2022, 11, 8), Date(2022, 11, 1), Date(2022, 11, 8)]
    @test _dyn_same(r, (label = ["a", "a", "b", "b"], date = dates, value = [4, 10, 2, 12]))
    empty = weekly(filter(df, col("date") == Date(1, 1, 1)))
    @test size(empty) == (0, 3)
    @test Tables.schema(empty) == Tables.schema(r)

    days(ds) = [DateTime(2020, 1, d) for d in ds]
    df = DataFrame(
        (;
            ts = [DateTime(2020, 1, 1, 1), DateTime(2020, 1, 1, 2), DateTime(2020, 1, 2, 3), DateTime(2020, 1, 2, 4)],
            n = 1:4, group = ["a", "a", "b", "b"],
        )
    )
    for (label, expected) in (
            (:left, days([1, 2])), (:right, days([2, 3])),
            (:data_point, [DateTime(2020, 1, 1, 1), DateTime(2020, 1, 2, 3)]),
        )
        r = agg(group_by_dynamic(sort(df, "ts"), "ts", ["group"]; every = "1d", label), col("n"))
        @test collect(r["ts"]) == expected
    end
    stamps = [DateTime(2020, 1, 1, 1), DateTime(2020, 1, 2, 2), DateTime(2020, 1, 3, 3)]
    df = DataFrame((; ts = stamps, n = 1:3))
    for (label, expected) in ((:left, days([1, 2, 3])), (:right, days([2, 3, 4])), (:data_point, stamps))
        r = agg(group_by_dynamic(df, "ts"; every = "1d", label), col("n"))
        @test collect(r["ts"]) == expected
    end

    lf = sort(lazy(DataFrame((; a = [1, 2, 3], b = ["a", "a", "b"], c = [1, 3, 5]))), "a")
    q = agg(
        group_by_dynamic(lf, "a", ["b"]; every = "2i"),
        alias(sum(col("c") - shift_and_fill(col("c"), 1, 0)), "c")
    )
    @test _dyn_same(collect(head(q, 2)), (b = ["a", "a"], a = [0, 2], c = [1, 3]))

    df = DataFrame((; time = 0:3, value = 0:3))
    r = agg(
        group_by_dynamic(df, "time"; every = "1i", period = "3i"), col("value"),
        alias(min(col("value")), "min_value"), alias(max(col("value")), "max_value"), alias(sum(col("value")), "sum_value")
    )
    @test _dyn_same(
        r, (
            time = [0, 1, 2, 3], value = [[0, 1, 2], [1, 2, 3], [2, 3], [3]], min_value = [0, 1, 2, 3],
            max_value = [2, 3, 3, 3], sum_value = [3, 6, 5, 3],
        )
    )

    df = DataFrame((; idx = [1, 2, -1, 2, 1, 1], group = [1, 1, 1, 2, 2, 1]))
    for by in (["group"], [])
        gb = group_by_dynamic(df, "idx", by; every = "2i")
        @test_throws PolarsError agg(gb, alias(col("idx"), "idx1"))
    end

    df = DataFrame((; dt = [DateTime(2001, 1, 1), DateTime(2001, 1, 2)]))
    r = agg(group_by_dynamic(df, "dt"; every = "1h"), alias(len(), "count"))
    @test _dyn_same(r, (dt = [DateTime(2001, 1, 1), DateTime(2001, 1, 2)], count = [1, 1]))
    @test nonmissingtype(Tables.schema(r).types[2]) == UInt32
end

# py-polars: operations/test_group_by_dynamic.py::test_group_by_dynamic_elementwise_following_mean_agg_6904,
# ::test_group_by_dynamic_lazy, ::test_truncate_negative_offset, ::test_default_negative_every_offset_dynamic_group_by,
# ::test_group_by_dynamic_iter,
# operations/test_group_by.py::test_group_by_dynamic_overlapping_groups_flat_apply_multiple_5038
@testset "group_by_dynamic: with and without a time zone" begin
    for tz in (nothing, "UTC", "Asia/Kathmandu")
        at(args...) = _dyn_at(tz, args...)

        df = DataFrame((; a = [DateTime(2021, 1, 1) + Second(2^i) for i in 0:4], b = Float64.(0:4)))
        df = _dyn_localize(df, "a", tz)
        r = collect(agg(group_by_dynamic(lazy(df), "a"; every = "10s", period = "100s"), alias(sin(mean(col("b"))), "c")))
        @test collect(r["a"]) == [at(2021, 1, 1), at(2021, 1, 1, 0, 0, 10)]
        @test collect(r["c"]) ≈ [0.9092974268256817, -0.7568024953079282]

        df = DataFrame((; a = [DateTime(2021, 1, 1) + Second(2^i) for i in 0:9], b = Float64.(0:9)))
        df = _dyn_localize(df, "a", tz)
        r = collect(agg(group_by_dynamic(lazy(df), "a"; every = "10s", period = "100s"), alias(sqrt(var(col("b"))), "corr")))
        @test sum(skipmissing(collect(r["corr"]))) ≈ 6.988674024215477

        df = DataFrame((; time = collect(DateTime(2021, 12, 16):Minute(30):DateTime(2021, 12, 16, 2)), n = 0:4))
        lf = lazy(_dyn_localize(df, "time", tz))
        r = collect(
            agg(
                group_by_dynamic(lf, "time"; every = "1h", closed = :right),
                alias(min(col("time")), "time_min"), alias(max(col("time")), "time_max")
            )
        )
        t(h, m = 0) = at(2021, 12, 16, h, m)
        @test _dyn_same(
            sort(r, "time"), (
                time = [at(2021, 12, 15, 23), t(0), t(1)], time_min = [t(0), t(0, 30), t(1, 30)],
                time_max = [t(0), t(1), t(2)],
            )
        )

        events = [DateTime(2021, 4, 11), DateTime(2021, 4, 29), DateTime(2021, 5, 29)]
        df = _dyn_localize(DataFrame((; event_date = events, adm1_code = [1, 2, 1])), "event_date", tz)
        r = agg(
            group_by_dynamic(df, "event_date"; every = "1mo", period = "2mo", offset = "-1mo", include_boundaries = true),
            col("adm1_code")
        )
        @test collect(r["event_date"]) == [at(2021, m, 1) for m in (3, 4, 5)]
        df = DataFrame(
            (;
                event_date = events, adm1_code = [1, 2, 1], five_type = ["a", "b", "a"], actor = fill("a", 3),
                admin = fill("a", 3), fatalities = [10, 20, 30],
            )
        )
        r = agg(
            group_by_dynamic(_dyn_localize(df, "event_date", tz), "event_date", ["admin", "five_type", "actor"]; every = "1mo"),
            Base.unique(col("adm1_code")), sum(col("fatalities") > 0)
        )
        @test collect(r["event_date"]) == [at(2021, m, 1) for m in (4, 5, 4)]

        dts = [DateTime(2020, 1, 1), DateTime(2020, 1, 2), DateTime(2020, 2, 1), DateTime(2020, 3, 1)]
        df = _dyn_localize(DataFrame((; dt = dts, idx = 0:3)), "dt", tz)
        r = agg(group_by_dynamic(df, "dt"; every = "1mo", closed = :right), col("idx"))
        @test _dyn_same(r, (dt = [at(2019, 12, 1), at(2020, 1, 1), at(2020, 2, 1)], idx = [[0], [1, 2], [3]]))

        stamps = [DateTime(2020, 1, 1, 10), DateTime(2020, 1, 1, 10, 50), DateTime(2020, 1, 1, 11, 10)]
        df = _dyn_localize(DataFrame((; datetime = stamps, a = [1, 2, 2], b = [4, 5, 6])), "datetime", tz)
        hour(h) = at(2020, 1, 1, h)
        shapes(gb) = [key => size(group) for (key, group) in gb]
        @test shapes(group_by_dynamic(df, "datetime"; every = "1h", closed = :left)) ==
            [(datetime = hour(10),) => (2, 3), (datetime = hour(11),) => (1, 3)]
        @test shapes(group_by_dynamic(df, "datetime", ["a"]; every = "1h", closed = :left)) == [
            (a = 1, datetime = hour(10)) => (1, 3), (a = 2, datetime = hour(10)) => (1, 3),
            (a = 2, datetime = hour(11)) => (1, 3),
        ]
    end

    idx_frame(T) = select(
        DataFrame((; idx = 0:5, A = ["A", "A", "B", "B", "B", "C"])), cast(col("idx"), T), col("A")
    )
    for T in (Int32, Int64)
        r = agg(group_by_dynamic(idx_frame(T), "idx"; every = "2i", period = "3i", include_boundaries = true), col("A"))
        @test size(r) == (3, 4)
        @test collect.(collect(r["A"])) == [["A", "A", "B"], ["B", "B", "B"], ["B", "C"]]
    end
end

# py-polars: operations/test_group_by_dynamic.py::test_groupy_by_dynamic_median_10695,
# ::test_group_by_dynamic_when_conversion_crosses_dates_7274, ::test_group_by_dynamic_crossing_dst,
# ::test_group_by_dynamic_startby_monday_crossing_dst, ::test_group_by_dynamic_startby_monday_dst_8737,
# ::test_group_by_dynamic_monthly_crossing_dst, ::test_group_by_dynamic_2d_9333
@testset "group_by_dynamic: daylight saving and date boundaries" begin
    stamps = collect(DateTime(2023, 8, 22, 15, 44, 30):Second(20):DateTime(2023, 8, 22, 15, 48, 50))
    df = DataFrame((; timestamp = stamps, foo = [2; ones(Int, 13)]))
    r = agg(group_by_dynamic(df, "timestamp"; every = "60s", period = "3m"), median(col("foo")))
    @test _dyn_same(r, (timestamp = [DateTime(2023, 8, 22, 15, m) for m in 44:48], foo = ones(5)))

    df = DataFrame((; timestamp = ["1970-01-01 00:00:00+01:00", "1970-01-01 01:00:00+01:00"], value = [1, 1]))
    parsed = Strings.to_datetime(col("timestamp"); format = "%Y-%m-%d %H:%M:%S%:z")
    df = with_columns(df, Dt.convert_time_zone(parsed, "Africa/Lagos"))
    df = with_columns(df, alias(Dt.convert_time_zone(col("timestamp"), "UTC"), "timestamp_utc"))
    r = agg(group_by_dynamic(df, "timestamp"; every = "1d", closed = :left), count(col("value")))
    @test _dyn_same(r, (timestamp = [_dyn_at("Africa/Lagos", 1970, 1, 1)], value = [2]))
    r = agg(group_by_dynamic(df, "timestamp_utc"; every = "1d", closed = :left), count(col("value")))
    @test _dyn_same(r, (timestamp_utc = [_dyn_at("UTC", 1969, 12, 31), _dyn_at("UTC", 1970, 1, 1)], value = [1, 1]))
    @test nonmissingtype(Tables.schema(r).types[2]) == UInt32

    chicago = "America/Chicago"
    function range(start, stop, interval)
        times = alias(datetime_range(start, stop; interval, time_zone = chicago), "time")
        df = select(DataFrame((; x = [0])), times)
        return hstack(df, [Series("value", collect(0:(size(df, 1) - 1)))])
    end
    for (every, stop) in (("1h", DateTime(2021, 11, 7, 2)), ("1d", DateTime(2021, 11, 9)), ("1w", DateTime(2021, 11, 21)))
        df = range(DateTime(2021, 11, 7), stop, every)
        r = agg(group_by_dynamic(df, "time"; every, start_by = :data_point), mean(col("value")))
        @test collect(r["time"]) == collect(df["time"])
        @test collect(r["value"]) == collect(df["value"])
        @test nonmissingtype(Tables.schema(r).types[2]) == Float64
    end

    df = range(DateTime(2021, 11, 7), DateTime(2021, 11, 14), "1d")
    for (start_by, first_day, values) in (
            (:monday, 1, [0.0, 4.0]), (:tuesday, 2, [0.5, 4.5]), (:wednesday, 3, [1.0, 5.0]),
            (:thursday, 4, [1.5, 5.5]), (:friday, 5, [2.0, 6.0]), (:saturday, 6, [2.5, 6.5]), (:sunday, 7, [3.0, 7.0]),
        )
        r = agg(group_by_dynamic(df, "time"; every = "1w", start_by), mean(col("value")))
        @test _dyn_same(r, (time = [_dyn_at(chicago, 2021, 11, d) for d in (first_day, first_day + 7)], value = values))
    end

    df = range(DateTime(2021, 11, 6, 20), DateTime(2021, 11, 7, 20), "1d")
    r = agg(group_by_dynamic(df, "time"; every = "1w", start_by = :monday), mean(col("value")))
    @test _dyn_same(r, (time = [_dyn_at(chicago, 2021, 11, 1)], value = [0.5]))

    df = range(DateTime(2021, 11, 1), DateTime(2021, 12, 1), "1mo")
    r = agg(group_by_dynamic(df, "time"; every = "1mo"), mean(col("value")))
    @test _dyn_same(r, (time = [_dyn_at(chicago, 2021, 11, 1), _dyn_at(chicago, 2021, 12, 1)], value = [0.0, 1.0]))

    df = DataFrame((; ts = [DateTime(2000, 1, 1, 3)], values = [10.0]))
    r = agg(group_by_dynamic(df, "ts"; every = "2d"), col("values"))
    @test _dyn_same(r, (ts = [DateTime(1999, 12, 31)], values = [[10.0]]))
end

# py-polars: operations/test_group_by_dynamic.py::test_group_by_dynamic_lazy_schema, ::test_group_by_dynamic_12414,
# ::test_group_by_dynamic_agg_input_types, ::test_group_by_dynamic_agg_bad_input_types, ::test_group_by_dynamic_15225,
# ::test_earliest_point_included_when_offset_is_set_15241, ::test_group_by_dynamic_get,
# ::test_group_by_dynamic_exclude_index_from_expansion_17075, ::test_group_by_dynamic_overlapping_19704,
# ::test_group_by_dynamic_single_row_22585, ::test_group_by_dynamic_zero_sum_23433,
# ::test_group_by_dynamic_null_mean_22724
@testset "group_by_dynamic: boundaries, date index and nulls" begin
    lf = lazy(DataFrame((; dt = [DateTime(2022, 2, d) for d in 10:12], n = 0:2)))
    for include_boundaries in (true, false)
        q = agg(
            group_by_dynamic(lf, "dt"; every = "2d", closed = :right, include_boundaries),
            alias(min(col("dt")), "dt_min")
        )
        schema, collected = collect_schema(q), Tables.schema(collect(q))
        @test schema.names == collected.names
        @test nonmissingtype.(collect(schema.types)) == nonmissingtype.(collect(collected.types))
    end

    df = DataFrame((; today = [Date(2023, 3, 3), Date(2023, 8, 31), Date(2023, 9, 1), Date(2023, 9, 4)], b = 1:4))
    r = agg(
        group_by_dynamic(df, "today"; every = "6mo", period = "3d", closed = :left, start_by = :data_point, include_boundaries = true),
        alias(sum(col("b") >= min(col("b"))), "gt_min_count")
    )
    @test _dyn_same(
        r, (
            _lower_boundary = [DateTime(2023, 3, 3), DateTime(2023, 9, 3)],
            _upper_boundary = [DateTime(2023, 3, 6), DateTime(2023, 9, 6)],
            today = [Date(2023, 3, 3), Date(2023, 9, 3)], gt_min_count = [1, 1],
        )
    )

    lf = lazy(DataFrame((; index_column = [0, 1, 2, 3], b = [1, 3, 1, 2])))
    gb = group_by_dynamic(lf, "index_column"; every = "2i", closed = :right)
    for input in ([sum(col("b"))], sum(col("b")))
        @test _dyn_same(collect(agg(gb, input)), (index_column = [-2, 0, 2], b = [1, 4, 2]))
    end
    for input in (string, x -> join(x, "b"))
        @test_throws MethodError agg(gb, input)
    end

    df = DataFrame((; a = 1:3, b = [Date(2020, 1, d) for d in 1:3], c = [1, 1, 2]))
    starts = [Date(2020, 1, 1), Date(2020, 1, 3)]
    @test _dyn_same(agg(group_by_dynamic(df, "b"; every = "2d"), sum(col("a"))), (b = starts, a = [3, 3]))
    @test _dyn_same(agg(group_by_dynamic(df, "b", ["c"]; every = "2d"), sum(col("a"))), (c = [1, 2], b = starts, a = [3, 3]))

    df = DataFrame((; t = [DateTime(2024, 3, 22, h) for h in 3:6], v = [1, 10, 100, 1000]))
    df = _dyn_localize(df, "t", "UTC")
    for start_by in (:window_bound, :friday)
        r = agg(group_by_dynamic(df, "t"; every = "1d", offset = "5h", start_by), "v")
        @test _dyn_same(r, (t = [_dyn_at("UTC", 2024, 3, d, 5) for d in (21, 22)], v = [[1, 10], [100, 1000]]))
    end

    df = DataFrame((; time = collect(Date(2021, 1, 1):Day(1):Date(2021, 1, 8)), data = 0:7))
    r = agg(
        group_by_dynamic(df, "time"; every = "2d", period = "3d", start_by = :data_point),
        alias(Base.get(col("data"), 1), "get")
    )
    @test _dyn_same(r, (time = [Date(2021, 1, d) for d in 1:2:7], get = [1, 3, 5, 7]))

    lf = lazy(DataFrame((; time = collect(DateTime(2021, 12, 16):Minute(30):DateTime(2021, 12, 16, 3)), n = 0:6, m = 0:6)))
    r = collect(agg(group_by_dynamic(lf, "time"; every = "1h", closed = :right), last(col("*"))))
    hours = [DateTime(2021, 12, 15, 23); [DateTime(2021, 12, 16, h) for h in 0:2]]
    @test _dyn_same(r, (time = hours, n = [0, 2, 4, 6], m = [0, 2, 4, 6]))

    months = [DateTime(2020, m, 1) for m in 1:3]
    r = agg(
        group_by_dynamic(DataFrame((; a = months, b = 1:3)), "a"; every = "1mo", period = "45d", include_boundaries = true),
        sum(col("b"))
    )
    @test _dyn_same(
        r, (
            _lower_boundary = months,
            _upper_boundary = [DateTime(2020, 2, 15), DateTime(2020, 3, 17), DateTime(2020, 4, 15)],
            a = months, b = [3, 5, 3],
        )
    )

    df = DataFrame((; date = [Date(2025, 1, 1)], group = ["x"]))
    r = agg(group_by_dynamic(df, "date", ["group"]; every = "1y"), len())
    @test _dyn_same(r, (group = ["x"], date = [Date(2025, 1, 1)], len = [1]))

    df = DataFrame((; g = [0, 0, 1, 1, 2, 2, 2, 3, 3], x = [fill(missing, 7); 1; 2]))
    r = agg(group_by_dynamic(df, "g"; every = "1i", period = "2i"), sum(col("x")))
    @test _dyn_same(r, (g = [0, 1, 2, 3], x = [0, 0, 3, 3]))

    df = DataFrame(
        (;
            time = collect(DateTime(2025, 1, 1):Second(1):DateTime(2025, 1, 1, 0, 0, 10)),
            value = [missing, missing, missing, 0, missing, missing, missing, missing, -1, missing, missing],
            empty = fill(missing, 11),
        )
    )
    df = with_columns(df, cast(col("value"), Float32), cast(col("empty"), Float32))
    gb = group_by_dynamic(df, "time"; every = "2s", period = "3s", offset = "-3s")
    r = agg(gb, mean(cast(col("value"), Float32)))
    seconds = [DateTime(2024, 12, 31, 23, 59, 59); [DateTime(2025, 1, 1, 0, 0, s) for s in 1:2:9]]
    @test _dyn_same(r, (time = seconds, value = [missing, 0.0, 0.0, missing, -1.0, missing]))
    @test nonmissingtype(Tables.schema(r).types[2]) == Float32
end

# py-polars: operations/test_group_by_dynamic.py::test_group_by_dynamic_ternary_cum_sum_with_agg_24566,
# ::test_group_by_dynamic_closed_ternary_cum_sum_with_agg_24566, ::test_group_by_dynamic_with_group_by_iter_24394,
# ::test_group_by_dynamic_sparse_24541, ::test_group_by_dynamic_sparse_count_small_24541,
# ::test_group_by_dynamic_negative_time_25039, ::test_group_by_multiple_chunks_25063,
# ::test_group_by_iterate_index_column_name_25137, ::test_group_by_dynamic_with_slice,
# ::test_group_by_dynamic_very_large_offset, ::test_group_by_dynamic_large_offset,
# ::test_group_by_dynamic_gather_every_lazy_iter_25567, ::test_group_by_having_27364
@testset "group_by_dynamic: integer index windows" begin
    df = with_row_index(DataFrame((; d = [10, 11, 12, 13, 14])))
    e = last(when(col("d") >= col("d"), cum_sum(cast(col("index"), Int64)), missing))
    for (period, closed, expected) in (
            ("3i", :left, [3, 6, 9, 7, 4]), ("1i", :left, [0, 1, 2, 3, 4]), ("1i", :both, [1, 3, 5, 7, 4]),
        )
        r = agg(group_by_dynamic(df, "d"; period, every = "1i", closed), e)
        @test _dyn_same(r, (d = [10, 11, 12, 13, 14], index = expected))
    end

    # upstream only builds the group-by; the groups it can loop over are checked here too
    df = DataFrame((; t = [0, 1, 2, 3], g = [10, 20, 10, 20]))
    groups(gb) = [(key.g, key.t) => collect(group["t"]) for (key, group) in gb]
    @test groups(group_by_dynamic(df, "t", ["g"]; every = "3i", start_by = :data_point)) ==
        [(10, 0) => [0, 2], (20, 1) => [1, 3]]
    @test groups(rolling(df, "t", ["g"]; period = "2i")) ==
        [(10, 0) => [0], (10, 2) => [2], (20, 1) => [1], (20, 3) => [3]]

    n = 10_000
    df = with_row_index(DataFrame((; n_date = [i * i for i in 0:(n - 1)])))
    for every in ("1i", "2i"), period in ("1i", "2i"), closed in (:left, :right, :none, :both)
        r = agg(group_by_dynamic(df, "n_date"; every, period, closed), alias(count(col("index")), "count"))
        if every == "1i" && period == "1i"
            rows, total = closed === :both ? (2n - 2, 2n - 1) : closed === :none ? (0, 0) : (n, n)
            @test size(r) == (rows, 2)
            @test sum(collect(r["count"]); init = 0) == total
        else
            @test names(r) == ["n_date", "count"]
        end
    end

    df = with_row_index(DataFrame((; n_date = [1, 1000, 1001, 2001, 2002, 2003])))
    totals = [6, 6, 11, 0, 11, 11, 16, 6, 2, 4, 6, 0, 6, 6, 8, 4]
    cases = [(every, period, closed) for every in ("1i", "2i") for period in ("1i", "2i") for closed in (:left, :right, :both, :none)]
    for ((every, period, closed), expected) in zip(cases, totals)
        r = agg(
            group_by_dynamic(df, "n_date"; every, period, closed, include_boundaries = true),
            alias(count(col("index")), "count")
        )
        @test sum(collect(r["count"]); init = 0) == expected
    end

    df = DataFrame((; y = [1950, 1960, 1970], m = [1, 1, 1], d = [1, 1, 1], n = [1, 2, 3]))
    df = select(df, alias(date(col("y"), col("m"), col("d")), "date"), col("n"))
    r = agg(group_by_dynamic(df, "date"; every = "1mo"), mean(col("n")))
    @test _dyn_same(select(r, col("n")), (n = [1.0, 2.0, 3.0],))

    df = DataFrame((; date = collect(Date(2020, 1, 1):Day(1):Date(2020, 6, 1))))
    df = with_columns(crossjoin(df, DataFrame((; id = [0, 1]))), alias(lit(1.0), "value"))
    r = agg(group_by_dynamic(df, "date", ["id"]; every = "1d"), sum(col("value")))
    ordered(x) = Tables.columntable(sort(x, ["id", "date"]))
    @test names(r) == ["id", "date", "value"]
    @test ordered(select(df, "id", "date", "value")) == ordered(r)

    df = DataFrame((; g = [10, 20, 30], index = [0, 1, 2]))
    for column in ("g", "index")
        @test length(collect(group_by(df, column))) == 3
        @test length(collect(group_by_dynamic(df, column; every = "1i"))) == 3
        @test length(collect(rolling(df, column; period = "1i"))) == 3
    end

    lf = with_row_index(lazy(DataFrame((; a = [0, 5, 2, 1, 3, 7, 1, 2, 3, 4]))))
    for include_boundaries in (false, true)
        q = agg(group_by_dynamic(lf, cast(col("index"), Int64); every = "2i", include_boundaries), sum(col("a")))
        full = (
            _lower_boundary = [0, 2, 4, 6, 8], _upper_boundary = [2, 4, 6, 8, 10],
            index = [0, 2, 4, 6, 8], a = [5, 3, 10, 3, 7],
        )
        include_boundaries || (full = full[(:index, :a)])
        for (part, rows) in (
                (head(q, 2), 1:2), (Polars.slice(q, 1, 3), 2:4), (Base.tail(q, 2), 4:5),
                (Polars.slice(q, 5, 1), 1:0), (Polars.slice(q, 5, 0), 1:0), (Polars.slice(q, 2, 1), 3:3),
            )
            @test _dyn_same(collect(part), map(column -> column[rows], full))
        end
    end

    df = DataFrame((; ts = [1_000_000_000_000], val = [1]))
    gb = group_by_dynamic(df, "ts"; every = "10i", period = "10i", offset = "1000000000000i")
    @test _dyn_same(select(agg(gb, sum(col("val"))), "val"), (val = [1],))

    for (frame, expected) in (
            (
                DataFrame((; index = [1, 3], value = [[4], [5]])),
                (index = [1, 2, 3], value = [[[4]], [[5]], [[5]]]),
            ),
            (
                DataFrame((; index = [1, 3, 4], value = [[4], [5], [6]])),
                (index = [1, 2, 3, 4], value = [[[4]], [[5]], [[5], [6]], [[6]]]),
            ),
        )
        r = agg(group_by_dynamic(frame, "index"; every = "1i", period = "2i"), gather_every(col("*"), 1))
        @test _dyn_same(r, expected)
    end

    # `having` is a filter on the number of rows
    df = DataFrame((; g = [10, 10, 20], i = [1, 1, 2], a = [1, 2, 3]))
    for (gb, groups_left) in (
            (group_by(df, "g"), 1), (group_by_dynamic(df, "i"; every = "1i"), 1), (rolling(df, "i"; period = "1i"), 2),
        )
        @test size(filter(agg(gb, len()), col("len") == 2), 1) == groups_left
    end
end

# py-polars: operations/test_group_by_dynamic.py::test_group_by_dynamic_large_offset
@testset "group_by_dynamic: number of windows with large offsets" begin
    large = 100
    lf = lazy(DataFrame((; ts = [large], val = [1])))
    values = [1, 2, 3, large - 1, large, large + 1]
    function windows(every, period, offset, closed)
        outside_left(start) = closed in (:left, :both) ? large < start : large <= start
        outside_right(stop) = closed in (:right, :both) ? large > stop : large >= stop
        start = fld(large, every) * every + offset
        while outside_left(start)
            start -= every
        end
        while outside_right(start + period)
            start += every
        end
        n = 0
        while !outside_left(start)
            n += 1
            start += every
        end
        return n
    end
    for closed in (:left, :right, :both, :none)
        cases = [(every, period, offset) for every in values for period in values for offset in [values; 0; -values]]
        actual = map(cases) do (every, period, offset)
            gb = group_by_dynamic(lf, "ts"; every = "$(every)i", period = "$(period)i", offset = "$(offset)i", closed)
            size(collect(agg(gb, sum(col("val")))), 1)
        end
        @test actual == [windows(c..., closed) for c in cases]
    end
end
