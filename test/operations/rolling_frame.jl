# Frame-level `rolling`. There is no `rolling_*_by` and no `Expr.rolling` here, so their upstream
# tests are expressed as `rolling(lf, index) |> agg`.

# the columns of `rolling(df, index, by; kw...)` aggregated with `exprs`
rf_agg(df, index, exprs...; by = [], kw...) = collect(agg(rolling(lazy(df), index, by; kw...), exprs...))
rf_column(r, name) = collect(r[name])
rf_lists(r, name) = [collect(x) for x in r[name]]
rf_days(days...) = [DateTime(2021, 1, d) for d in days]
rf_daily(from, to) = collect(from:Day(1):to)

# the values in the window of each row, found by filtering
function rf_windows(t, values, offset, period, closed)
    lo_ok = closed in (:left, :both) ? (>=) : (>)
    hi_ok = closed in (:right, :both) ? (<=) : (<)
    return [values[[lo_ok(u, ti + offset) && hi_ok(u, ti + offset + period) for u in t]] for ti in t]
end

# what an aggregation gives for the values of one window
rf_stat(::typeof(sum), x) = isempty(x) ? 0 : sum(x)
rf_stat(f::Union{typeof(std), typeof(var)}, x) = length(x) < 2 ? missing : f(x)
rf_stat(f, x) = isempty(x) ? missing : f(x)

@testset "rolling: aggregations of temporal windows, every closed" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_kernels_and_rolling
    # py-polars: operations/rolling/test_rolling.py::test_rolling_rank_kernels_and_rolling
    t = rf_days(1, 2, 4, 5, 7)
    values = collect(0:4)
    df = DataFrame((; dt = t, values))
    v = col("values")
    # nearest quantile, rounding half up
    nearest(x) = sort(x)[floor(Int, 0.2 * (length(x) - 1) + 0.5) + 1]
    for n in 1:3, closed in (:left, :right, :none, :both)
        r = rf_agg(
            df, "dt", alias(Base.sum(v), "sum"), alias(var(v), "var"), alias(mean(v), "mean"),
            alias(std(v), "std"), alias(quantile(v, 0.2), "quantile"),
            alias(Base.last(rank(v; method = :average)), "rank");
            period = "$(n)d", closed,
        )
        windows = rf_windows(t, values, -Day(n), Day(n), closed)
        @test rf_column(r, "sum") == rf_stat.(sum, windows)
        @test approx_or_missing(rf_column(r, "var"), rf_stat.(var, windows))
        @test approx_or_missing(rf_column(r, "mean"), rf_stat.(mean, windows))
        @test approx_or_missing(rf_column(r, "std"), rf_stat.(std, windows))
        @test isequal(rf_column(r, "quantile"), [isempty(w) ? missing : Float64(nearest(w)) for w in windows])
        # the values increase, so the last one ranks highest
        if closed in (:right, :both)
            @test rf_column(r, "rank") == length.(windows)
        end
    end
end

@testset "rolling: negative offsets, partial and full lookbehind" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_negative_offset
    df = DataFrame((; ts = rf_days(1, 2, 3, 4), value = [1, 2, 3, 4]))
    for (offset, closed, expected) in [
            ("-1d", :left, [[1], [1, 2], [2, 3], [3, 4]]),
            ("-1d", :right, [[1, 2], [2, 3], [3, 4], [4]]),
            ("-1d", :both, [[1, 2], [1, 2, 3], [2, 3, 4], [3, 4]]),
            ("-1d", :none, [[1], [2], [3], [4]]),
            ("-2d", :left, [[], [1], [1, 2], [2, 3]]),
            ("-3d", :left, [[], [], [1], [1, 2]]),
            ("-3d", :right, [[], [1], [1, 2], [2, 3]]),
            ("-3d", :both, [[], [1], [1, 2], [1, 2, 3]]),
            ("-2d", :none, [[], [1], [2], [3]]),
            ("-3d", :none, [[], [], [1], [2]]),
        ]
        r = rf_agg(df, "ts", col("value"); period = "2d", offset, closed)
        @test rf_column(r, "ts") == rf_days(1, 2, 3, 4)
        @test rf_lists(r, "value") == expected
    end

    # py-polars: operations/test_rolling.py::test_rolling_negative_offset_3914
    df = DataFrame((; datetime = rf_daily(DateTime(2020, 1, 1), DateTime(2020, 1, 5))))
    @test rf_column(rf_agg(df, "datetime", len(); period = "2d", offset = "-4d"), "len") == [0, 0, 1, 2, 2]
    df = DataFrame((; ints = collect(0:19)))
    r = rf_agg(df, "ints", alias(col("ints"), "matches"); period = "2i", offset = "-5i")
    @test rf_lists(r, "matches") == [[], [], [], [0], ([i, i + 1] for i in 0:15)...]
end

@testset "rolling: offsets around and after the row, across a DST change" begin
    # py-polars: operations/test_rolling.py::test_rolling_negative_offset_crossing_dst
    # py-polars: operations/test_rolling.py::test_rolling_non_negative_offset_9077
    for time_zone in (nothing, "America/Chicago")
        df = select(
            DataFrame((; value = [1, 4, 9, 155])),
            alias(datetime_range(DateTime(2021, 11, 6), DateTime(2021, 11, 9); time_zone), "datetime"),
            col("value"),
        )
        r = rf_agg(df, "datetime", col("value"); period = "2d", offset = "-1d")
        @test rf_lists(r, "value") == [[1, 4], [4, 9], [9, 155], [155]]
        for (offset, closed, expected) in [
                ("0d", :left, [[1, 4], [4, 9], [9, 155], [155]]),
                ("0d", :right, [[4, 9], [9, 155], [155], []]),
                ("0d", :both, [[1, 4, 9], [4, 9, 155], [9, 155], [155]]),
                ("0d", :none, [[4], [9], [155], []]),
                ("1d", :left, [[4, 9], [9, 155], [155], []]),
                ("1d", :right, [[9, 155], [155], [], []]),
                ("1d", :both, [[4, 9, 155], [9, 155], [155], []]),
                ("1d", :none, [[9], [155], [], []]),
            ]
            r = rf_agg(df, "datetime", col("value"); period = "2d", offset, closed)
            @test rf_lists(r, "value") == expected
        end
    end
end

@testset "rolling: any period and offset against filtering" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_parametric
    t = [DateTime(2000, 1, 1) + Hour(h) for h in [0, 0, 1, 5, 24, 25, 25, 49, 100, 240]]
    values = [5, -3, 100, 0, -100, 7, 7, 1, 42, -9]
    df = DataFrame((; ts = t, value = values))
    for time_unit in (:ms, :us, :ns)
        data = with_columns(df, cast_datetime(col("ts"); time_unit))
        for (period, p) in (("1h", Hour(1)), ("1d2h", Hour(26)), ("10d", Day(10))),
                (offset, o) in (("-1d", Day(-1)), ("-3h", Hour(-3)), ("0ns", Hour(0)), ("2d", Day(2))),
                closed in (:left, :right, :both, :none)
            r = rf_agg(data, "ts", col("value"); period, offset, closed)
            @test rf_lists(r, "value") == rf_windows(t, values, o, p, closed)
        end
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_aggs
    for window in (1, 3, 26), closed in (:left, :right, :both, :none)
        v = col("value")
        r = rf_agg(
            df, "ts", alias(min(v), "min"), alias(max(v), "max"), alias(mean(v), "mean"),
            alias(Base.sum(v), "sum"), alias(std(v), "std"), alias(var(v), "var"), alias(median(v), "median");
            period = "$(window)h", closed,
        )
        windows = rf_windows(t, values, -Hour(window), Hour(window), closed)
        for f in (minimum, maximum, mean, sum, std, var, median)
            name = f === minimum ? "min" : f === maximum ? "max" : string(f)
            @test approx_or_missing(rf_column(r, name), rf_stat.(f, windows))
        end
    end
end

@testset "rolling: skew and kurtosis of the windows" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_skew, ::test_rolling_kurtosis
    df = DataFrame((; i = collect(0:6), a = [1, 2, 3, 3, 2, 10, 8]))
    a = col("a")
    r = rf_agg(
        df, "i", alias(skew(a), "skew"), alias(skew(a; bias = false), "unbiased"),
        alias(Polars.kurtosis(a), "fisher"), alias(Polars.kurtosis(a; fisher = false), "pearson");
        period = "4i",
    )
    full(name) = rf_column(r, name)[4:end]
    @test full("skew") ≈ [-0.49338220021815865, 0.0, 1.097025449363867, 0.09770939201338157] atol = 1.0e-10
    @test full("unbiased") ≈ [-0.8545630383279711, 0.0, 1.9001038154942962, 0.16923763134384154] atol = 1.0e-10
    @test full("fisher") ≈ [-1.371900826446281, -1.9999999999999991, -0.7055324211778693, -1.7878967572797346]
    @test full("pearson") ≈ [1.628099173553719, 1.0000000000000009, 2.2944675788221307, 1.2121032427202654]

    # py-polars: operations/rolling/test_rolling.py::test_rolling_skew_lagging_null_5179
    a = [missing, 3, 4, 1, missing, missing, missing, missing, 3, missing, 5, 4, 7, 2, 1, missing]
    r = rf_agg(DataFrame((; i = collect(0:15), a)), "i", alias(fill_nan(skew(col("a")), lit(-1.0)), "skew"); period = "3i")
    @test approx_or_missing(
        rf_column(r, "skew"),
        [
            missing, -1.0, 0.0, -0.3818017741606059, 0.0, -1.0, missing, missing, -1.0, -1.0, 0.0, 0.0,
            0.38180177416060695, 0.23906314692954517, 0.6309038567106234, 0.0,
        ];
        atol = 1.0e-10,
    )

    # py-polars: operations/rolling/test_rolling.py::test_rolling_skew_window_offset
    r = rf_agg(DataFrame((; i = collect(0:19), a = collect(0:19) .^ 2)), "i", skew(col("a")); period = "20i")
    @test rf_column(r, "a")[end] ≈ 0.6612545648596286
end

@testset "rolling: covariance and correlation of the windows" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_cov_corr
    both = (alias(cov(col("x"), col("y")), "cov"), alias(cor(col("x"), col("y")), "corr"))
    df = DataFrame((; i = collect(0:4), x = [3, 3, 3, 5, 8], y = [3, 4, 4, 4, 8]))
    r = rf_agg(df, "i", both...; period = "3i")
    @test rf_column(r, "cov")[3:end] ≈ [0.0, 0.0, 5.333333333333336]
    @test approx_or_missing(rf_column(r, "corr")[3:end], [NaN, NaN, 0.9176629354822473])

    # py-polars: operations/rolling/test_rolling.py::test_rolling_cov_corr_nulls
    a = [1.0, 1.06, 1.07, 0.93, 0.78, 0.85]
    lag = [missing, 1.0, 1.06, 1.07, 0.93, 0.78]
    for first_row in (2, 1)
        df = DataFrame((; i = collect(first_row:6), x = a[first_row:end], y = lag[first_row:end]))
        r = rf_agg(df, "i", both...; period = "10i")
        @test rf_column(r, "cov")[end] ≈ 0.009445 atol = 1.0e-7
        @test rf_column(r, "corr")[end] ≈ 0.62204709 atol = 1.0e-7
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_cov_no_panic_26741
    # py-polars: operations/rolling/test_rolling.py::test_rolling_corr_no_panic_26741
    # py-polars: operations/rolling/test_rolling.py::test_rolling_cov_corr_float32_26741
    base = DataFrame((; i = [1, 2, 3], x = [1.0, 2.0, 3.0], y = [1, 2, 3]))
    for (X, Y) in ((Float64, Int8), (Float32, Int8), (Float32, Float32))
        df = select(base, col("i"), cast(col("x"), X), cast(col("y"), Y))
        r = rf_agg(df, "i", both...; period = "2i")
        @test rf_column(r, "cov")[2:3] ≈ [0.5, 0.5]
        @test rf_column(r, "corr")[2:3] ≈ [1.0, 1.0]
        @test nonmissingtype.(eltype.((r["cov"], r["corr"]))) == (X, X)
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_corr_ddof_invariant_27013
    df = DataFrame((; i = collect(1:5), x = [1.0, 2, 3, 4, 5], y = [10.0, 20, 30, 40, 50]))
    @test rf_column(rf_agg(df, "i", cor(col("x"), col("y")); period = "5i"), "x")[end] ≈ 1.0
end

@testset "rolling: min and max of temporal windows" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_empty_window_9406
    d = [DateTime(2019, 1, x) for x in (16, 17, 18, 22, 23)]
    df = DataFrame((; d, x = [1.1, 1.2, 1.3, 1.15, 1.25]))
    for time_unit in (:ms, :us, :ns)
        data = with_columns(df, cast_datetime(col("d"); time_unit))
        for (f, expected) in (
                (max, [missing, 1.1, 1.2, missing, 1.15]),
                (min, [missing, 1.1, 1.1, missing, 1.15]),
            )
            r = rf_agg(data, "d", f(col("x")); period = "3d", closed = :left)
            @test isequal(rf_column(r, "x"), expected)
        end
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_duplicates
    df = DataFrame((; ts = fill(DateTime(2000), 2), value = [0, 1]))
    @test rf_column(rf_agg(df, "ts", max(col("value")); period = "1d"), "value") == [1, 1]

    # py-polars: operations/rolling/test_rolling.py::test_incorrect_nulls_16246
    df = vstack(
        DataFrame((; a = [DateTime(2020)], b = [1])),
        DataFrame((; a = [DateTime(2021)], b = [1])),
    )
    @test isequal(rf_column(rf_agg(df, "a", max(col("b")); period = "1d"), "b"), [1, 1])
end

@testset "rolling: rank of the last value over a timezone-aware index" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_crossing_dst
    v = col("value")
    base = select(
        DataFrame((; value = collect(1:6))),
        alias(datetime_range(DateTime(2021, 11, 5), DateTime(2021, 11, 10); time_zone = "UTC"), "ts"), v,
    )
    for time_zone in (nothing, "America/Chicago")
        df = with_columns(base, Dt.replace_time_zone(col("ts"), time_zone))
        r = rf_agg(
            df, "ts", alias(mean(v), "mean"), alias(Base.sum(v), "sum"), alias(min(v), "min"),
            alias(max(v), "max"), alias(std(v), "std"), alias(var(v), "var"),
            alias(Base.last(rank(v; method = :average)), "rank"); period = "1d",
        )
        for name in ("mean", "sum", "min", "max")
            @test rf_column(r, name) == 1:6
        end
        @test all(ismissing, rf_column(r, "std")) && all(ismissing, rf_column(r, "var"))
        @test rf_column(r, "rank") == fill(1.0, 6)
        @test nonmissingtype.(eltype.((r["mean"], r["sum"], r["std"]))) == (Float64, Int64, Float64)
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_with_dst
    df = select(
        DataFrame((; a = [DateTime(2020, 10, 26), DateTime(2020, 10, 26, 1)], b = [2, 1])),
        Dt.replace_time_zone(col("a"), "Europe/London"), col("b"),
    )
    @test rf_column(rf_agg(df, "a", Base.sum(col("b")); period = "1d"), "b") == [2, 3]
end

@testset "rolling: integer and date indices" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_by_date
    df = DataFrame((; dt = [Date(2020, 1, d) for d in 1:3], val = [1, 2, 3]))
    @test rf_column(rf_agg(df, "dt", Base.sum(col("val")); period = "2d"), "val") == [1, 3, 5]

    # py-polars: operations/rolling/test_rolling.py::test_rolling_by_integer
    # py-polars: operations/rolling/test_rolling.py::test_rolling_sum_by_integer
    df = DataFrame((; index = collect(0:2), val = [1, 2, 3]))
    for T in (Int64, Int32, UInt64, UInt32)
        r = rf_agg(with_columns(df, cast(col("index"), T)), "index", Base.sum(col("val")); period = "2i")
        @test rf_column(r, "val") == [1, 3, 5]
    end
    for T in (Int8, UInt8, Int16, UInt16, Int32, UInt32, Int64, UInt64)
        q = agg(rolling(lazy(with_columns(df, cast(col("val"), T))), "index"; period = "2i"), Base.sum(col("val")))
        r = collect(q)
        @test rf_column(r, "val") == [1, 3, 5]
        @test nonmissingtype(eltype(r["val"])) == (T in (Int8, UInt8, Int16, UInt16) ? Int64 : T)
        @test collect_schema(q) == collect_schema(lazy(r))
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_nanoseconds_11003
    stamps = ["2020-01-01T00:00:00.000000000", "2020-01-01T00:00:00.000000100", "2020-01-01T00:00:00.000000200"]
    df = select(
        DataFrame((; dt = stamps, val = [1, 2, 3])),
        Strings.to_datetime(col("dt"); time_unit = :ns), col("val"),
    )
    @test rf_column(rf_agg(df, "dt", Base.sum(col("val")); period = "500ns"), "val") == [1, 3, 6]
    @test rf_column(rf_agg(df, "dt", Base.sum(col("val")); period = "100ns"), "val") == [1, 2, 3]

    # py-polars: operations/test_rolling.py::test_rolling_15225
    df = DataFrame((; a = [1, 2, 3], b = [Date(2020, 1, d) for d in 1:3], c = [1, 1, 2]))
    @test rf_column(rf_agg(df, "b", Base.sum(col("a")); period = "2d"), "a") == [1, 3, 5]
    r = rf_agg(df, "b", Base.sum(col("a")); by = ["c"], period = "2d")
    @test rf_column(r, "c") == [1, 1, 2]
    @test rf_column(r, "a") == [1, 3, 3]
end

@testset "rolling: invalid index dtypes, periods and unsorted input" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_by_invalid
    df = select(DataFrame((; a = [1, 2, 3], b = [4, 5, 6])), cast(col("a"), Int16), col("b"))
    @test_throws PolarsError rf_agg(df, "a", col("b"); period = "2i")

    # py-polars: operations/rolling/test_rolling.py::test_rolling_by_non_temporal_window_size
    df = DataFrame((; a = [4, 5, 6], b = [Date(2020, 1, d) for d in 1:3]))
    @test_throws PolarsError rf_agg(df, "b", col("a"); period = "2i", closed = :left)

    # py-polars: operations/rolling/test_rolling.py::test_rolling_invalid
    df = DataFrame((; times = [DateTime(2020, 1, 1), DateTime(2020, 1, 3)], values = [4, 1]))
    @test_throws PolarsError rf_agg(df, "times", Base.sum(col("values")); period = "3000i")
    @test_throws PolarsError rf_agg(with_row_index(df), "index", Base.sum(col("values")); period = "3000d")

    # py-polars: operations/rolling/test_rolling.py::test_rolling_negative_period
    df = DataFrame((; ts = [DateTime(2020)], value = [1]))
    @test_throws PolarsError rf_agg(df, "ts", col("value"); period = "-1d", offset = "-1d")
    @test_throws PolarsError agg(rolling(df, "ts"; period = "-1d", offset = "-1d"), col("value"))

    # py-polars: operations/test_rolling.py::test_rolling_dynamic_sortedness_check
    df = DataFrame((; idx = [1, 2, -1, 2, 1, 1], group = [1, 1, 1, 2, 2, 1]))
    @test_throws PolarsError rf_agg(df, "idx", alias(col("idx"), "idx1"); by = ["group"], period = "2i")
    @test_throws PolarsError rf_agg(df, "idx", alias(col("idx"), "idx1"); period = "2i")

    # py-polars: operations/rolling/test_rolling.py::test_rolling_streaming_ensures_sorted_27231
    df = DataFrame((; index = [1, 4, 2, 3], values = [1, 2, 3, 4]))
    q = agg(rolling(lazy(df), "index"; period = "2i"), col("values"))
    @test_throws PolarsError collect(q; engine = :streaming)
end

@testset "rolling: unsorted input after sorting" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_aggregations_unsorted_raise_10991
    df = DataFrame((; dt = [DateTime(2020, 1, d) for d in (3, 1, 2)], val = [1, 2, 3]))
    q = rolling(sort(with_row_index(lazy(df)), "dt"), "dt"; period = "2d")
    r = collect(sort(agg(q, Base.last(col("index")), Base.sum(col("val"))), "index"))
    @test rf_column(r, "val") == [4, 2, 5]

    # py-polars: operations/rolling/test_rolling.py::test_rolling_aggregations_with_over_11225
    df = DataFrame((; date = [Date(2001, 1, d) for d in 1:5], group = ["A", "A", "B", "B", "B"], index = collect(0:4)))
    r = rf_agg(df, "date", mean(col("index")); by = ["group"], period = "2d", closed = :left)
    @test isequal(rf_column(r, "index"), [missing, 0.0, missing, 2.0, 2.5])
end

@testset "rolling: windows with too few values" begin
    # there is no `min_samples`, so it is spelled out
    # py-polars: operations/rolling/test_rolling.py::test_rolling_min_samples
    atleast(n, e) = when(Base.count(col("value")) >= n, e, lit(missing))
    for (days, closed, expected) in [
            ((1, 2, 3), :right, [missing, 3, 5]),
            ((1, 2, 3), :left, [missing, missing, 3]),
            ((1, 2, 3), :both, [missing, 3, 6]),
            ((1, 2, 3), :none, [missing, missing, missing]),
            ((1, 2, 4), :right, [missing, 3, missing]),
            ((1, 3, 4), :right, [missing, missing, 5]),
            ((1, 3, 5), :right, [missing, missing, missing]),
        ]
        df = DataFrame((; date = [Date(2020, 1, d) for d in days], value = [1, 2, 3]))
        r = rf_agg(df, "date", alias(atleast(2, Base.sum(col("value"))), "sum"); period = "2d", closed)
        @test isequal(rf_column(r, "sum"), expected)
    end

    # py-polars: operations/test_rolling.py::test_rolling_by_temporal_null_min_samples_27661
    df = DataFrame((; timestamp = [DateTime(2026, 1, 9, 5, 23, s) for s in 37:39], value = [303, 498, missing]))
    r = rf_agg(df, "timestamp", alias(atleast(2, mean(col("value"))), "mean"); period = "2s")
    @test isequal(rf_column(r, "mean"), collect(select(df, rolling_mean(col("value"), 2))["value"]))
end

@testset "rolling: calendar months" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_by_1mo_saturating_12216
    date = [Date(2020, 6, 29), Date(2020, 6, 30), Date(2020, 7, 30), Date(2020, 7, 31), Date(2020, 8, 1)]
    df = DataFrame((; date, val = collect(1:5)))
    r = rf_agg(df, "date", alias(col("val"), "vals"); period = "1mo")
    @test rf_column(r, "date") == date
    @test rf_lists(r, "vals") == [[1], [1, 2], [3], [3, 4], [3, 4, 5]]
    r = rf_agg(df, "date", alias(col("val"), "vals"); period = "1mo", closed = :both)
    @test rf_lists(r, "vals") == [[1], [1, 2], [2, 3], [2, 3, 4], [3, 4, 5]]
end

@testset "rolling: an expression as index" begin
    # py-polars: operations/rolling/test_rolling.py::test_index_expr_with_literal
    df = DataFrame((; a = [1, 2, 3], b = ["a", "b", "c"]))
    r = rf_agg(df, 5 * col("a"), col("b"); period = "2i")
    @test names(r) == ["literal", "b"]
    @test rf_column(r, "literal") == [5, 10, 15]
    @test rf_lists(r, "b") == [["a"], ["b"], ["c"]]

    # py-polars: operations/rolling/test_rolling.py::test_index_expr_output_name_12244
    r = rf_agg(df, int_range(0, len()), col("a"); period = "2i")
    @test names(r) == ["literal", "a"]
    @test rf_column(r, "literal") == [0, 1, 2]
    @test rf_lists(r, "a") == [[1], [1, 2], [2, 3]]

    # py-polars: operations/test_rolling.py::test_rolling_on_expressions
    df = with_row_index(DataFrame((; a = [missing, 1, 2, 3])))
    by_name = rf_agg(df, "index", mean(col("a")); period = "3i")
    by_expr = rf_agg(df, int_range(0, len()), mean(col("a")); period = "3i")
    @test isequal(rf_column(by_name, "a"), [missing, 1.0, 1.5, 2.0])
    @test isequal(rf_column(by_expr, "a"), [missing, 1.0, 1.5, 2.0])
end

@testset "rolling: diff and shift inside a window" begin
    # py-polars: operations/rolling/test_rolling.py::test_overlapping_groups_4628
    df = DataFrame((; index = collect(1:6), val = [10, 20, 40, 70, 110, 160]))
    r = rf_agg(
        df, "index", alias(Base.diff(col("val")), "diff"), alias(col("val") - shift(col("val"), 1), "shift"); period = "3i"
    )
    expected = [[missing], [missing, 10], [missing, 10, 20], [missing, 20, 30], [missing, 30, 40], [missing, 40, 50]]
    @test isequal(rf_lists(r, "diff"), expected)
    @test isequal(rf_lists(r, "shift"), expected)
end

@testset "rolling: slice, head and tail of the result" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_slice_pushdown
    df = DataFrame((; a = [1, 2, 3], b = ["a", "a", "b"], c = [1, 3, 5]))
    q = agg(
        rolling(sort(lazy(df), "a"), "a", ["b"]; period = "2i"),
        alias(Base.sum(col("c") - shift_and_fill(col("c"), 1, 0)), "c"),
    )
    r = collect(head(q, 2))
    @test rf_column(r, "b") == ["a", "a"]
    @test rf_column(r, "a") == [1, 2]
    @test rf_column(r, "c") == [1, 3]

    # py-polars: operations/test_rolling.py::test_rolling_with_slice
    q = agg(rolling(with_row_index(lazy(DataFrame((; a = [0, 5, 2, 1, 3])))), "index"; period = "2i"), Base.sum(col("a")))
    for (part, rows) in (
            (head(q, 2), 1:2), (slice(q, 1, 3), 2:4), (tail(q, 2), 4:5),
            (slice(q, 5, 1), 1:0), (slice(q, 5, 0), 1:0), (slice(q, 2, 1), 3:3),
        )
        r = collect(part)
        @test rf_column(r, "index") == (0:4)[rows]
        @test rf_column(r, "a") == [0, 5, 7, 3, 4][rows]
    end
end

@testset "rolling: empty frames, empty windows and empty aggregations" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_empty_21032
    df = DataFrame((; a = DateTime[], b = Int64[]))
    for offset in (nothing, "3d")
        r = rf_agg(df, "a", Base.sum(col("b")); period = "2d", offset)
        @test names(r) == ["a", "b"]
        @test collect_schema(lazy(r)) == collect_schema(lazy(df))
        @test isempty(r["a"])
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_offset_agg_15122
    df = DataFrame((; a = [1, 1, 1, 2, 2, 2], b = [1, 2, 3, 1, 2, 3]))
    for (offset, expected) in (("0i", [[2], [3], [], [2], [3], []]), ("1i", [[3], [], [], [3], [], []]))
        r = rf_agg(df, "b", alias(col("b"), "window"); by = ["a"], period = "1i", offset)
        @test rf_column(r, "a") == df["a"]
        @test rf_column(r, "b") == df["b"]
        @test rf_lists(r, "window") == expected
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_empty_windows_streaming_26732
    q = agg(
        rolling(lazy(DataFrame((; idx = [1, 2, 3], a = [1, 1, 1]))), "idx"; period = "1i", offset = "5i"),
        Base.sum(col("a")),
    )
    r = collect(q; engine = :streaming)
    @test rf_column(r, "idx") == [1, 2, 3]
    @test rf_column(r, "a") == [0, 0, 0]

    # py-polars: operations/rolling/test_rolling.py::test_rolling
    df = DataFrame((; n = repeat(0:10; inner = 2), col1 = repeat(["A", "B"], 11)))
    r = rf_agg(df, "n"; by = ["col1"], period = "1i")
    @test names(r) == ["col1", "n"]
    @test rf_column(r, "col1") == repeat(["A", "B"]; inner = 11)
    @test rf_column(r, "n") == repeat(0:10, 2)

    # py-polars: operations/test_rolling.py::test_rolling_empty_groups_9973
    dates = [Date(2001, 1, 1), Date(2001, 1, 2)]
    df = DataFrame((; id = repeat(["A", "B", "C"]; inner = 2), date = repeat(dates, 3), value = collect(1.0:6.0)))
    r = rf_agg(df, "date", col("value"); by = ["id"], period = "2d", offset = "1d", closed = :left)
    @test rf_column(r, "id") == df["id"]
    @test rf_column(r, "date") == df["date"]
    @test rf_lists(r, "value") == [[2.0], [], [4.0], [], [6.0], []]

    # py-polars: operations/test_rolling.py::test_negative_zero_offset_16168
    df = with_row_index(DataFrame((; foo = [1, 1, 1])))
    for offset in ("0i", "-0i")
        r = rf_agg(df, "foo", col("index"); period = "1i", offset)
        @test rf_column(r, "foo") == [1, 1, 1]
        @test rf_lists(r, "index") == [[], [], []]
        @test nonmissingtype(eltype(eltype(r["index"]))) == UInt32
    end

    # py-polars: operations/test_rolling.py::test_rolling_sorted_empty_groups_16145
    df = DataFrame((; id = [1, 2], time = [DateTime(1989, 12, 1, 12, 3), DateTime(1989, 12, 1, 13, 14)]))
    r = rf_agg(df, "time"; by = ["id"], period = "1d", offset = "0d")
    @test rf_column(r, "id") == [1, 2]
end

@testset "rolling: quantile of windows" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_quantile_with_nulls_22781
    df = DataFrame((; index = collect(0:8), a = [missing, missing, 1.0, missing, missing, 1.0, 1.0, missing, missing]))
    for method in (:nearest, :higher, :lower, :midpoint, :linear, :equiprobable)
        r = rf_agg(df, "index", quantile(col("a"), 0.5; method); period = "2i")
        @test isequal(rf_column(r, "a"), [missing, missing, 1.0, 1.0, missing, 1.0, 1.0, 1.0, missing])
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_quantile_nearest_with_nulls_23932
    df = DataFrame((; index = collect(0:6), a = [missing, missing, 1.0, 2.0, 3.0, missing, missing]))
    r = rf_agg(df, "index", quantile(col("a"), 0.7); period = "3i")
    @test isequal(rf_column(r, "a"), [missing, missing, 1.0, 2.0, 2.0, 3.0, 3.0])

    # py-polars: operations/rolling/test_rolling.py::test_rolling_quantile_nearest_kernel_23392
    df = DataFrame((; dt = rf_days(1, 2, 4, 5, 7), values = collect(0:4)))
    r = rf_agg(df, "dt", quantile(col("values"), 0.7); period = "3d", closed = :both)
    @test rf_column(r, "values") == [0.0, 1.0, 1.0, 2.0, 3.0]

    # py-polars: operations/rolling/test_rolling.py::test_rolling_midpoint_25793
    df = DataFrame((; i = collect(1:4), x = collect(1:4)))
    r = rf_agg(df, "i", quantile(col("x"), 0.5; method = :midpoint); period = "4i")
    @test rf_column(r, "x") == [1.0, 1.5, 2.0, 2.5]
end

@testset "rolling: temporal aggregations" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_agg_quantile_temporal
    # py-polars: operations/rolling/test_rolling.py::test_rolling_agg_mean_median_temporal
    df = with_columns(
        DataFrame(
            (;
                index = collect(1:5), int = collect(1:5), date = [Date(2025, 1, x) for x in 1:5],
                datetime = [DateTime(2025, 1, x) for x in 1:5], duration = [Hour(x) for x in 1:5],
                time = [Dates.Time(x) for x in 1:5], zoned = [DateTime(2025, 1, x) for x in 1:5],
            )
        ),
        cast_duration(col("duration"); time_unit = :ms),
        alias(Dt.replace_time_zone(cast_datetime(col("zoned"); time_unit = :ms), "Asia/Tokyo"), "zoned"),
    )
    columns = ["int", "date", "datetime", "duration", "time", "zoned"]
    stamps = [
        DateTime(2025, 1, 1), DateTime(2025, 1, 1, 12), DateTime(2025, 1, 2), DateTime(2025, 1, 2, 12),
        DateTime(2025, 1, 3, 12),
    ]
    for f in (x -> quantile(x, 0.5; method = :linear), mean, median)
        q = agg(rolling(lazy(df), "index"; period = "4i"), [alias(f(col(n)), n) for n in columns]...)
        @test nonmissingtype.(collect_schema(q).types[1:6]) ==
            (Int64, Float64, DateTime, DateTime, Millisecond, Dates.Time)
        r = collect(select(q, [n == "zoned" ? cast(col(n), Int64) : col(n) for n in columns]...))
        @test rf_column(r, "int") == [1.0, 1.5, 2.0, 2.5, 3.5]
        @test rf_column(r, "date") == stamps
        @test rf_column(r, "datetime") == stamps
        @test rf_column(r, "duration") == Minute.([60, 90, 120, 150, 210])
        @test rf_column(r, "time") ==
            [Dates.Time(1), Dates.Time(1, 30), Dates.Time(2), Dates.Time(2, 30), Dates.Time(3, 30)]
        # Tokyo is UTC+9
        @test rf_column(r, "zoned") == [Dates.value(x - Hour(9) - DateTime(1970)) for x in stamps]
    end
end

@testset "rolling: a slice of varying length per window" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_agg_sum_varying_slice_25434
    slice_sum(df) = rf_column(
        rf_agg(
            with_row_index(df), "index",
            Base.sum(slice(col("a"), Base.first(col("offset")), Base.first(col("len"))));
            period = "$(length(df["a"]))i", offset = "0i", closed = :left,
        ), "a",
    )
    for (a, offset, len, expected) in [
            ([1, 2, 3, 4], [0, 0, 0, 0], [3, 1, 2, 1], [6, 2, 7, 4]),
            ([1, 2, 3, 4, 5, 6], [0, 0, 2, 0, 0, 0], [3, 1, 3, 3, 1, 1], [6, 2, 11, 15, 5, 6]),
            ([1, 2, 3, missing], [0, 0, 0, 0], [3, 1, 2, 1], [6, 2, 3, 0]),
            ([1, 2, 3, 4, 5, missing], [0, 0, 2, 0, 0, 0], [3, 1, 3, 3, 1, 1], [6, 2, 5, 9, 5, 0]),
        ]
        @test slice_sum(DataFrame((; a, offset, len))) == expected
    end

    # py-polars: operations/rolling/test_rolling.py::test_rolling_agg_sum_varying_slice_fuzz
    n = 1000
    offset = [mod(i * 7919, 11) for i in 0:(n - 1)]
    len = [mod(div(i * 104729, 7), 11) for i in 0:(n - 1)]
    for with_nulls in (true, false)
        a = [with_nulls && mod(i * 31, 11) == 0 ? missing : i for i in 0:(n - 1)]
        expected = [sum(skipmissing(a[(i + offset[i]):min(n, i + offset[i] + len[i] - 1)]); init = 0) for i in 1:n]
        @test coalesce.(slice_sum(DataFrame((; a, offset, len))), 0) == expected
    end
end

@testset "rolling: several windows over one frame" begin
    # py-polars: operations/test_rolling.py::test_multiple_rolling_in_single_expression
    df = DataFrame((; timestamp = [DateTime(2024, 1, 12) + Millisecond(10i) for i in 0:14], price = zeros(Int, 15)))
    counts(period) = rf_column(rf_agg(df, "timestamp", Base.count(col("price")); period), "price")
    @test Int.(counts("200ms")) - Int.(counts("100ms")) == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5]

    # py-polars: operations/test_rolling.py::test_rolling_in_group_by
    df = DataFrame((; b = [1, 1, 2], a = [1, 2, 3]))
    @test rf_column(rf_agg(df, int_range(0, len()), Base.sum(col("a")); period = "2i"), "a") == [1, 3, 5]
    r = rf_agg(df, int_range(0, len()), Base.unique(col("a")); period = "2i")
    @test rf_lists(r, "a") == [[1], [1, 2], [2, 3]]

    # py-polars: operations/test_rolling.py::test_rolling_in_over_25280
    df = DataFrame((; dt = [Date(2020, 1, 1), Date(2020, 1, 2)], train_line = ["a", "b"], num_passengers = [3, 7]))
    r = rf_agg(df, "dt", Base.sum(col("num_passengers")); by = ["train_line"], period = "1d")
    @test rf_column(r, "train_line") == ["a", "b"]
    @test rf_column(r, "num_passengers") == [3, 7]

    # py-polars: operations/test_rolling.py::test_rolling_positive_offset_window_26717
    idx = [1, 2, 3, 4, 5, 6, 11, 12, 13, 21]
    df = DataFrame((; idx, a = fill(1, 10), g = fill(0, 10)))
    for period in 1:3, offset in -3:3
        expected = length.(rf_windows(idx, idx, offset, period, :right))
        for by in ([], ["g"])
            r = rf_agg(df, "idx", Base.sum(col("a")); by, period = "$(period)i", offset = "$(offset)i")
            @test rf_column(r, "a") == expected
        end
    end

    # py-polars: operations/test_rolling.py::test_rolling_non_aggregation_24012
    q = agg(rolling(lazy(DataFrame((; idx = [1, 2], value = ["a", "b"]))), "idx"; period = "2i"), col("value"))
    @test collect_schema(q) == collect_schema(lazy(collect(q)))
end

@testset "rolling: loop over the windows of a DataFrame" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_iter
    df = DataFrame((; date = [Date(2020, 1, 1), Date(2020, 1, 2), Date(2020, 1, 5)], a = [1, 2, 2], b = [4, 5, 6]))
    parts(groups) = [(Tuple(key), size(group)) for (key, group) in groups]
    d1, d2, d5 = df["date"]
    @test parts(rolling(df, "date"; period = "2d")) == [((d1,), (1, 3)), ((d2,), (2, 3)), ((d5,), (1, 3))]
    @test parts(rolling(df, "date", ["a"]; period = "2d")) ==
        [((1, d1), (1, 3)), ((2, d2), (1, 3)), ((2, d5), (1, 3))]
end

@testset "rolling: sum, min, max, first and last of a window" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_group_by_extrema
    dtypes = Any[
        [x -> cast(x, T) for T in (UInt8, Int64, Float32, Float64, Dates.Time, Date)];
        [x -> cast_duration(x; time_unit) for time_unit in (:ms, :us, :ns)];
        [x -> cast_datetime(x; time_unit) for time_unit in (:ms, :us, :ns)];
        x -> cast_datetime(x; time_unit = :ns, time_zone = "Asia/Kathmandu")
    ]
    v = col("col1")
    ints(r, name) = collect(select(r, cast(col(name), Int64))[name])
    int_lists(r) = [collect(x) for x in select(r, Lists.apply(col("list"), cast(Polars.element(), Int64)))["list"]]
    for (col1, lists, mins, maxs) in (
            (
                collect(6:-1:0), [[6], [6, 5], [6, 5, 4], [5, 4, 3], [4, 3, 2], [3, 2, 1], [2, 1, 0]],
                [6, 5, 4, 3, 2, 1, 0], [6, 6, 6, 5, 4, 3, 2],
            ),
            (
                collect(0:6), [[0], [0, 1], [0, 1, 2], [1, 2, 3], [2, 3, 4], [3, 4, 5], [4, 5, 6]],
                [0, 0, 0, 1, 2, 3, 4], [0, 1, 2, 3, 4, 5, 6],
            ),
            # upstream's shuffle of 0:6
            (
                [4, 2, 5, 1, 6, 0, 3], [[4], [4, 2], [4, 2, 5], [2, 5, 1], [5, 1, 6], [1, 6, 0], [6, 0, 3]],
                [4, 2, 2, 1, 1, 0, 0], [4, 4, 5, 5, 6, 6, 6],
            ),
        )
        base = DataFrame((; col1, index = collect(0:6)))
        for to_dtype in dtypes
            data = select(base, to_dtype(v), col("index"))
            r = rf_agg(
                data, "index", alias(v, "list"), alias(min(v), "min"), alias(max(v), "max"),
                alias(Base.first(v), "first"), alias(Base.last(v), "last"); period = "3i",
            )
            @test int_lists(r) == lists
            @test ints(r, "min") == mins
            @test ints(r, "max") == maxs
            @test ints(r, "first") == first.(lists)
            @test ints(r, "last") == last.(lists)
            T = collect_schema(lazy(data)).types[1]
            @test all(==(T), collect_schema(lazy(r)).types[3:end])
        end
    end
end

@testset "rolling: min_by and max_by" begin
    # there is no `min_by`, so it is the first value in the order of `by`
    by_min(rev = false) = Base.first(sort_by(col("values"), col("by"); rev, nulls_last = true, maintain_order = true))
    run(values, by; period = "3i") =
        rf_column(rf_agg(DataFrame((; idx = collect(1:length(values)), values, by)), "idx", alias(by_min(), "v"); period), "v")
    run_max(values, by; period = "3i") = rf_column(
        rf_agg(DataFrame((; idx = collect(1:length(values)), values, by)), "idx", alias(by_min(true), "v"); period), "v"
    )
    values = [10, 20, 30, 40, 50]

    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_min_by_basic
    @test run(values, [5, 1, 4, 2, 3]) == [10, 20, 20, 20, 40]
    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_max_by_basic
    @test run_max(values, [5, 1, 4, 2, 3]) == [10, 10, 10, 30, 30]
    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_min_by_dynamic_window
    @test run(collect(10:10:70), [7, 3, 6, 1, 5, 2, 4]; period = "5i") == [10, 20, 20, 40, 40, 40, 40]
    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_min_by_with_null_in_by
    @test run(values[1:4], [5, missing, 3, 1]) == [10, 10, 30, 40]
    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_min_by_with_null_in_values
    @test isequal(run([10, missing, 30, 40], [5, 1, 3, 2]), [10, missing, missing, missing])
    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_min_by_duplicate_by_values
    @test run(values, [3, 1, 1, 2, 1]) == [10, 20, 20, 20, 30]
    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_min_by_float_by_column
    @test run(values[1:4], [1.5, 0.5, 2.5, 0.1]) == [10, 20, 20, 40]

    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_min_by_categorical_by_column
    df = DataFrame((; idx = collect(1:5), values, by = ["a", "c", "b", "a", "c"]))
    r = rf_agg(with_columns(df, cast_categorical(col("by"))), "idx", alias(by_min(), "v"); period = "3i")
    @test rf_column(r, "v") == [10, 10, 10, 40, 40]

    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_min_by_enum_by_column
    # `cut` is the way to an Enum: the labels of 3, 1, 2, 1, 3 are "c", "a", "b", "a", "c"
    df = DataFrame((; idx = collect(1:5), values, by = [3, 1, 2, 1, 3]))
    df = with_columns(df, Polars.cut(col("by"), [1, 2]; labels = ["a", "b", "c"]))
    r = rf_agg(df, "idx", alias(by_min(), "v"); period = "3i")
    @test rf_column(r, "v") == [10, 20, 20, 20, 40]

    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_min_by_matches_naive
    # py-polars: operations/rolling/test_rolling_min_by_max_by.py::test_rolling_max_by_matches_naive
    for (n, width, f, find) in ((100, 5, run, argmin), (50, 7, run_max, argmax))
        values = [mod(i * 7919 + 17, 1001) for i in 1:n]
        by = [mod(i * i * 31 + 5i, 23) for i in 1:n]
        naive = [values[max(1, i - width + 1):i][find(by[max(1, i - width + 1):i])] for i in 1:n]
        @test f(values, by; period = "$(width)i") == naive
    end
end

@testset "rolling: the *_by kernels of a Series, integer and temporal index" begin
    values = [6, 9, 2, 5, 8, 1, 4, 7]
    by_int = [0, 0, 1, 1, 2, 2, 3, 3]
    by_time = [DateTime(2025, 1, 1) + Hour(i) for i in 0:7]
    run(index, f, period; v = values) =
        rf_column(rf_agg(DataFrame((; by = index, v)), "by", f(col("v")); period), "v")
    q(p) = x -> quantile(x, p)
    last_rank(x) = Base.last(rank(x; method = :average))

    # py-polars: series/test_rolling.py::test_series_rolling_min_by, ::test_series_rolling_max_by
    # py-polars: series/test_rolling.py::test_series_rolling_sum_by, ::test_series_rolling_mean_by
    # py-polars: series/test_rolling.py::test_series_rolling_median_by, ::test_series_rolling_std_by
    # py-polars: series/test_rolling.py::test_series_rolling_var_by, ::test_series_rolling_quantile_by
    @test run(by_int, min, "2i") == [6, 6, 2, 2, 1, 1, 1, 1]
    @test run(by_int, max, "2i") == [9, 9, 9, 9, 8, 8, 8, 8]
    @test run(by_int, Base.sum, "2i") == [15, 15, 22, 22, 16, 16, 20, 20]
    @test run(by_int, mean, "2i") == [7.5, 7.5, 5.5, 5.5, 4.0, 4.0, 5.0, 5.0]
    @test run(by_int, median, "2i") == [7.5, 7.5, 5.5, 5.5, 3.5, 3.5, 5.5, 5.5]
    @test approx_or_missing(run(by_int, std, "2i"), [2.12, 2.12, 2.88, 2.88, 3.16, 3.16, 3.16, 3.16]; atol = 1.0e-2)
    @test approx_or_missing(run(by_int, var, "2i"), [4.5, 4.5, 8.33, 8.33, 10.0, 10.0, 10.0, 10.0]; atol = 1.0e-2)
    @test run(by_int, q(0.5), "2i") == [9.0, 9.0, 6.0, 6.0, 5.0, 5.0, 7.0, 7.0]

    # py-polars: series/test_rolling.py::test_series_rolling_min_by_temporal, ::test_series_rolling_max_by_temporal
    # py-polars: series/test_rolling.py::test_series_rolling_sum_by_temporal, ::test_series_rolling_mean_by_temporal
    # py-polars: series/test_rolling.py::test_series_rolling_median_by_temporal, ::test_series_rolling_std_by_temporal
    # py-polars: series/test_rolling.py::test_series_rolling_var_by_temporal
    # py-polars: series/test_rolling.py::test_series_rolling_quantile_by_temporal, ::test_series_rolling_rank_by_temporal
    @test run(by_time, min, "2h") == [6, 6, 2, 2, 5, 1, 1, 4]
    @test run(by_time, max, "2h") == [6, 9, 9, 5, 8, 8, 4, 7]
    @test run(by_time, Base.sum, "2h") == [6, 15, 11, 7, 13, 9, 5, 11]
    @test run(by_time, mean, "2h") == [6.0, 7.5, 5.5, 3.5, 6.5, 4.5, 2.5, 5.5]
    @test run(by_time, median, "3h") == [6.0, 7.5, 6.0, 5.0, 5.0, 5.0, 4.0, 4.0]
    @test approx_or_missing(run(by_time, std, "2h"), [missing, 2.12, 4.94, 2.12, 2.12, 4.94, 2.12, 2.12]; atol = 1.0e-2)
    @test approx_or_missing(run(by_time, var, "2h"), [missing, 4.5, 24.5, 4.5, 4.5, 24.5, 4.5, 4.5]; atol = 1.0e-2)
    @test run(by_time, q(0.5), "2h") == [6.0, 9.0, 9.0, 5.0, 8.0, 8.0, 4.0, 7.0]
    @test run(by_time, last_rank, "2h") == [1.0, 2.0, 1.0, 2.0, 2.0, 1.0, 2.0, 2.0]

    # py-polars: series/test_rolling.py::test_series_rolling_by_with_nulls
    # py-polars: series/test_rolling.py::test_series_rolling_quantile_by_with_nulls
    nulled = [missing; missing; missing; values[4:end]]
    n = missing
    for (f, expected) in (
            (mean, [n, n, 5.0, 5.0, 4.67, 4.67, 5.0, 5.0]),
            (Base.sum, [0, 0, 5, 5, 14, 14, 20, 20]),
            (min, [n, n, 5, 5, 1, 1, 1, 1]),
            (max, [n, n, 5, 5, 8, 8, 8, 8]),
            (var, [n, n, n, n, 12.33, 12.33, 10.0, 10.0]),
            (std, [n, n, n, n, 3.51, 3.51, 3.16, 3.16]),
            (q(0.35), [n, n, 5.0, 5.0, 5.0, 5.0, 4.0, 4.0]),
        )
        @test approx_or_missing(run(by_int, f, "2i"; v = nulled), expected; atol = 1.0e-2)
    end
end

@testset "rolling: keys and counts with group_by" begin
    # py-polars: operations/test_rolling.py::test_rolling
    dates = [
        "2020-01-01 13:45:48", "2020-01-01 16:42:13", "2020-01-01 16:45:09", "2020-01-02 18:12:48",
        "2020-01-03 19:45:32", "2020-01-08 23:16:43",
    ]
    df = with_columns(DataFrame((; dt = dates, a = [3, 7, 5, 9, 2, 1])), Strings.to_datetime(col("dt")))
    a = col("a")
    r = rf_agg(df, "dt", alias(Base.sum(a), "sum"), alias(min(a), "min"), alias(max(a), "max"); period = "2d")
    @test rf_column(r, "sum") == [3, 10, 15, 24, 11, 1]
    @test rf_column(r, "max") == [3, 7, 7, 9, 9, 1]
    @test rf_column(r, "min") == [3, 3, 3, 3, 2, 1]

    # py-polars: operations/test_rolling.py::test_rolling_bool
    df = with_columns(
        DataFrame((; dt = dates, a = [true, false, missing, missing, true, false])), Strings.to_datetime(col("dt"))
    )
    ai = cast(col("a"), Int32)
    r = rf_agg(
        df, "dt", alias(Base.sum(a), "sum"), alias(min(a), "min"), alias(max(a), "max"),
        alias(Base.sum(ai), "sum_ref"), alias(cast(min(ai), Bool), "min_ref"), alias(cast(max(ai), Bool), "max_ref");
        period = "2d",
    )
    @test rf_column(r, "sum") == rf_column(r, "sum_ref") == [1, 1, 1, 1, 1, 0]
    @test rf_column(r, "min") == rf_column(r, "min_ref") == [true, false, false, false, true, false]
    @test rf_column(r, "max") == rf_column(r, "max_ref") == [true, true, true, true, true, false]

    # py-polars: operations/test_rolling.py::test_rolling_agg_input_types
    base = DataFrame((; index_column = collect(0:3), b = [1, 3, 1, 2]))
    for T in (UInt32, UInt64, Int32, Int64)
        data = lazy(with_columns(base, cast(col("index_column"), T)))
        for input in ([Base.sum(col("b"))], Base.sum(col("b")))
            r = collect(agg(rolling(data, "index_column"; period = "2i"), input))
            @test rf_column(r, "index_column") == 0:3
            @test nonmissingtype(eltype(r["index_column"])) == T
            @test rf_column(r, "b") == [1, 4, 4, 3]
        end
    end

    # py-polars: operations/test_rolling.py::test_rolling_group_by_overlapping_groups
    # a function called once per group, over groups which overlap
    seven = DataFrame((; a = [41, 60, 37, 51, 52, 39, 40]))
    identity_udf = map_elements(identity, col("a"); return_type = Int64)
    for T in (UInt32, UInt64, Int32, Int64)
        data = with_columns(with_row_index(seven), cast(col("index"), T))
        r = rf_agg(data, "index", alias(Base.sum(identity_udf), "a"); period = "5i")
        @test rf_column(r, "a") == collect(select(seven, rolling_sum(col("a"), 5; min_samples = 1))["a"])
    end

    # py-polars: operations/test_rolling.py::test_rolling_group_by_overlapping_groups_21859_a
    df = with_row_index(DataFrame((; date = [Date(2023, 1, d) for d in 1:5])))
    running = Base.last(when(col("date") >= col("date"), cum_sum(cast(col("index"), Int64)), lit(missing)))
    r = rf_agg(df, "date", alias(running, "a1"), alias(running, "a2"); period = "1y")
    @test rf_column(r, "a1") == rf_column(r, "a2") == [0, 1, 3, 6, 10]

    # py-polars: operations/test_rolling.py::test_rolling_group_by_overlapping_groups_21859_b
    df = DataFrame((; index = [0, 1, 2], a = [20, 30, 40]))
    r = rf_agg(df, "index", alias(Base.sum(identity_udf), "a1"), alias(Base.sum(identity_udf), "a2"); period = "3i")
    @test rf_column(r, "a1") == rf_column(r, "a2") == [20, 50, 90]

    # py-polars: operations/test_rolling.py::test_rolling_duplicates_11281
    df = DataFrame((; ts = [DateTime(2020, 1, d) for d in (1, 2, 2, 2, 3, 4)], val = [1, 2, 2, 2, 3, 4]))
    r = rf_agg(df, "ts", col("val"); period = "1d", closed = :left)
    @test rf_lists(r, "val") == [[], [1], [1], [1], [2, 2, 2], [3]]

    # py-polars: operations/test_rolling.py::test_rolling_by_
    times = rf_daily(DateTime(2020, 1, 1), DateTime(2020, 1, 5))
    df = crossjoin(DataFrame((; group = [0, 1, 2])), DataFrame((; datetime = times)))
    r = rf_agg(sort(df, "datetime"), "datetime", alias(len(), "count"); by = ["group"], period = "3d")
    @test rf_column(r, "group") == repeat(0:2; inner = 5)
    @test rf_column(r, "datetime") == repeat(times, 3)
    @test rf_column(r, "count") == repeat([1, 2, 3, 3, 3], 3)

    # py-polars: operations/test_rolling.py::test_rolling_group_by_empty_groups_by_take_6330
    df = crossjoin(DataFrame((; Event = ["Rain", "Sun"])), DataFrame((; Date = collect(1:4))))
    r = rf_agg(df, "Date", len(); by = ["Event"], period = "2i", offset = "-2i", closed = :left)
    rows = sort(collect(zip(r["Event"], r["Date"], r["len"])))
    @test rows == [(e, d, n) for e in ("Rain", "Sun") for (d, n) in zip(1:4, (0, 1, 2, 2))]

    # py-polars: operations/test_rolling.py::test_rolling_group_by_by_argument
    df = DataFrame((; times = collect(0:9), groups = [fill(1, 4); fill(2, 6)]))
    r = rf_agg(df, "times", alias(col("times"), "agg_list"); by = ["groups"], period = "5i")
    @test rf_column(r, "groups") == df["groups"]
    @test rf_column(r, "times") == 0:9
    @test rf_lists(r, "agg_list") ==
        [[0], [0, 1], [0, 1, 2], [0, 1, 2, 3], [4], [4, 5], [4, 5, 6], [4, 5, 6, 7], [4, 5, 6, 7, 8], [5, 6, 7, 8, 9]]

    # py-polars: operations/test_rolling.py::test_rolling_by_ordering
    minute(m) = DateTime(2022, 1, 1, 0, m)
    df = DataFrame((; dt = minute.(1:7), key = ["A", "A", "B", "B", "A", "B", "A"], val = fill(1, 7)))
    r = rf_agg(df, "dt", Base.sum(col("val")); by = ["key"], period = "2m", closed = :both, offset = "-1m")
    @test rf_column(r, "key") == ["A", "A", "A", "A", "B", "B", "B"]
    @test rf_column(r, "dt") == minute.([1, 2, 5, 7, 3, 4, 6])
    @test rf_column(r, "val") == [2, 2, 1, 1, 2, 2, 1]
end
