# Frame-level `rolling`. There is no `rolling_*_by` and no `Expr.rolling` here, so their upstream
# tests are expressed as `rolling(lf, index) |> agg`.

# the columns of `rolling(df, index, by; kw...)` aggregated with `exprs`
rf_agg(df, index, exprs...; by = [], kw...) = collect(agg(rolling(lazy(df), index, by; kw...), exprs...))
rf_column(r, name) = collect(r[name])
rf_lists(r, name) = [collect(x) for x in r[name]]

# the values in the window of each row, found by filtering
function rf_windows(t, values, offset, period, closed)
    lo_ok = closed in (:left, :both) ? (>=) : (>)
    hi_ok = closed in (:right, :both) ? (<=) : (<)
    return [values[[lo_ok(u, ti + offset) && hi_ok(u, ti + offset + period) for u in t]] for ti in t]
end

@testset "rolling: any period and offset against filtering" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_parametric
    t = [DateTime(2000, 1, 1) + Hour(h) for h in [0, 0, 1, 5, 24, 25, 25, 49, 100, 240]]
    values = [5, -3, 100, 0, -100, 7, 7, 1, 42, -9]
    df = DataFrame((; ts = t, value = values))
    data = with_columns(df, cast_datetime(col("ts"); time_unit = :ns))
    period, p = "1d2h", Hour(26)
    for (offset, o) in (("-1d", Day(-1)), ("0ns", Hour(0)), ("2d", Day(2))), closed in (:left, :right, :both, :none)
        r = rf_agg(data, "ts", col("value"); period, offset, closed)
        @test rf_lists(r, "value") == rf_windows(t, values, o, p, closed)
    end
end

@testset "rolling: integer and date indices" begin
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

@testset "rolling: an expression as index" begin
    # py-polars: operations/rolling/test_rolling.py::test_index_expr_with_literal
    df = DataFrame((; a = [1, 2, 3], b = ["a", "b", "c"]))
    r = rf_agg(df, 5 * col("a"), col("b"); period = "2i")
    @test names(r) == ["literal", "b"]
    @test rf_column(r, "literal") == [5, 10, 15]
    @test rf_lists(r, "b") == [["a"], ["b"], ["c"]]
end

@testset "rolling: empty frames and empty groups" begin
    # py-polars: operations/rolling/test_rolling.py::test_rolling_empty_21032
    df = DataFrame((; a = DateTime[], b = Int64[]))
    for offset in (nothing, "3d")
        r = rf_agg(df, "a", Base.sum(col("b")); period = "2d", offset)
        @test names(r) == ["a", "b"]
        @test collect_schema(lazy(r)) == collect_schema(lazy(df))
        @test isempty(r["a"])
    end

    # py-polars: operations/test_rolling.py::test_rolling_sorted_empty_groups_16145
    df = DataFrame((; id = [1, 2], time = [DateTime(1989, 12, 1, 12, 3), DateTime(1989, 12, 1, 13, 14)]))
    r = rf_agg(df, "time"; by = ["id"], period = "1d", offset = "0d")
    @test rf_column(r, "id") == [1, 2]
end

@testset "rolling: several windows over one frame" begin
    # py-polars: operations/test_rolling.py::test_rolling_positive_offset_window_26717
    idx = [1, 2, 3, 4, 5, 6, 11, 12, 13, 21]
    df = DataFrame((; idx, a = fill(1, 10), g = fill(0, 10)))
    for offset in (-1, 2)
        expected = length.(rf_windows(idx, idx, offset, 2, :right))
        for by in ([], ["g"])
            r = rf_agg(df, "idx", Base.sum(col("a")); by, period = "2i", offset = "$(offset)i")
            @test rf_column(r, "a") == expected
        end
    end
end

@testset "rolling: a function called over overlapping windows" begin
    # py-polars: operations/test_rolling.py::test_rolling_group_by_overlapping_groups
    # a function called once per group, over groups which overlap
    seven = DataFrame((; a = [41, 60, 37, 51, 52, 39, 40]))
    identity_udf = map_elements(identity, col("a"); return_type = Int64)
    r = rf_agg(with_row_index(seven), "index", alias(Base.sum(identity_udf), "a"); period = "5i")
    @test rf_column(r, "a") == collect(select(seven, rolling_sum(col("a"), 5; min_samples = 1))["a"])

    # py-polars: operations/test_rolling.py::test_rolling_group_by_overlapping_groups_21859_b
    df = DataFrame((; index = [0, 1, 2], a = [20, 30, 40]))
    r = rf_agg(df, "index", alias(Base.sum(identity_udf), "a1"), alias(Base.sum(identity_udf), "a2"); period = "3i")
    @test rf_column(r, "a1") == rf_column(r, "a2") == [20, 50, 90]
end
