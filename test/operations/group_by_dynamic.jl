using TimeZones

@testset "rolling: the default window ends at the row" begin
    # upstream's own default; "0ns" is a window that starts at the row instead
    lf = lazy(hourly_store_df())
    values(; kwargs...) = collect(collect(agg(rolling(lf, "time"; kwargs...), col("value")))[:value])
    @test values(; period = "2h") == [i == 1 ? [1] : [i - 1, i] for i in 1:24]
    @test values(; period = "1d2h") == values(; period = "1d2h", offset = "-1d2h")
    @test values(; period = "2h", closed = :both)[3] == [1, 2, 3]
    @test values(; period = "2h", offset = "0ns") == [collect((i + 1):min(i + 2, 24)) for i in 1:24]
end

# Whether `t` is in the window from `lo` to `hi`
_in_window(t, lo, hi, closed) =
    (closed in (:left, :both) ? lo <= t : lo < t) && (closed in (:right, :both) ? t <= hi : t < hi)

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
    for frame in (df, lazy(df))
        @test_throws "expected a column" group_by_dynamic(frame, ["time"]; every = "6h")
        @test_throws "expected a column" rolling(frame, ["time"]; period = "3h")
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

# py-polars: operations/test_group_by_dynamic.py::test_dynamic_group_by_timezone_awareness
@testset "group_by_dynamic: boundaries of a time zone aware nanosecond index" begin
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
end

# py-polars: operations/test_group_by_dynamic.py::test_group_by_dynamic_by_monday_and_offset_5444,
# ::test_rolling_dynamic_sortedness_check
@testset "group_by_dynamic: weekly windows by key, and unsorted input" begin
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

    df = DataFrame((; idx = [1, 2, -1, 2, 1, 1], group = [1, 1, 1, 2, 2, 1]))
    for by in (["group"], [])
        gb = group_by_dynamic(df, "idx", by; every = "2i")
        @test_throws PolarsError agg(gb, alias(col("idx"), "idx1"))
    end
end

# py-polars: operations/test_group_by_dynamic.py::test_group_by_dynamic_agg_input_types,
# ::test_group_by_dynamic_15225, ::test_earliest_point_included_when_offset_is_set_15241
@testset "group_by_dynamic: aggregation inputs, a date index and an offset" begin
    lf = lazy(DataFrame((; index_column = [0, 1, 2, 3], b = [1, 3, 1, 2])))
    gb = group_by_dynamic(lf, "index_column"; every = "2i", closed = :right)
    for input in ([sum(col("b"))], sum(col("b")))
        @test _dyn_same(collect(agg(gb, input)), (index_column = [-2, 0, 2], b = [1, 4, 2]))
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
end

# py-polars: operations/test_group_by_dynamic.py::test_group_by_iterate_index_column_name_25137
@testset "group_by_dynamic and rolling iterate over an integer column" begin
    df = DataFrame((; g = [10, 20, 30], index = [0, 1, 2]))
    for column in ("g", "index")
        @test length(collect(group_by(df, column))) == 3
        @test length(collect(group_by_dynamic(df, column; every = "1i"))) == 3
        @test length(collect(rolling(df, column; period = "1i"))) == 3
    end
end
