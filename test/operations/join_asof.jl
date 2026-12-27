# Ports of py-polars' operations/test_join_asof.py. `allow_exact_matches` is `allow_eq` here.

_asof_cols(df) = NamedTuple{Tuple(Symbol.(Polars.names(df)))}(Tuple(collect(df[n]) for n in Polars.names(df)))
_asof_same(df, expected::NamedTuple) = isequal(_asof_cols(df), expected)

# py-polars: operations/test_join_asof.py::test_join_asof_mismatched_dtypes
@testset "asof join key dtype mismatch raises" begin
    df1 = DataFrame((; a = [1, 2, 3], b = ["a", "b", "c"]))
    df2 = DataFrame((; a = [1.0, 2.0, 3.0], c = ["d", "e", "f"]))
    @test_throws PolarsError join_asof(df1, df2, "a"; strategy = :forward)

    frame(T) = DataFrame(
        (;
            time = Date(2018, 1, 1) .+ Day.(0:7), group = T[1, 1, 1, 1, 2, 2, 2, 2],
            value = [0, 0, missing, missing, 2, missing, 1, missing],
        )
    )
    @test_throws PolarsError join_asof(frame(Int32), frame(Int64), "time"; by = "group", strategy = :forward)
end

# py-polars: operations/test_join_asof.py::test_join_asof_by_argument_parsing
@testset "asof join by several columns" begin
    df1 = DataFrame((; n = [10, 20, 30, 40, 50, 60], id1 = [0, 0, 3, 3, 5, 5], id2 = [1, 2, 1, 2, 1, 2], x = ["a", "b", "c", "d", "e", "f"]))
    df2 = sort(
        DataFrame((; n = [25, 8, 5, 23, 15, 35], id1 = [0, 0, 3, 3, 5, 5], id2 = [1, 2, 1, 2, 1, 2], y = ["A", "B", "C", "D", "E", "F"])),
        col("n"),
    )
    by_list = join_asof(df1, df2, "n"; by = ["id1", "id2"])
    @test isequal(collect(by_list["y"]), [missing, "B", "C", "D", "E", "F"])
    by_lr = join_asof(df1, df2, "n"; by_left = ["id1", "id2"], by_right = ["id1", "id2"])
    @test _asof_same(by_lr, _asof_cols(by_list))
end

# py-polars: operations/test_join_asof.py::test_raise_invalid_by_arg_13020
@testset "invalid asof join arguments" begin
    dates = DataFrame((; asOfDate = [Date(2020, 1, 1)]))
    events = DataFrame((; endityId = [Date(2020, 1, 1)], eventDate = ["A"]))
    @test_throws PolarsError join_asof(dates, events, "asOfDate", "eventDate"; by_right = ["entityId"])
end

# py-polars: operations/test_join_asof.py::test_join_asof_not_sorted
@testset "asof join on unsorted keys" begin
    df = DataFrame((; a = [1, 1, 1, 2, 2, 2], b = [2, 1, 3, 1, 2, 3]))
    @test_throws PolarsError join_asof(df, df, "b")
    # with `by` the order isn't checked (polars prints a warning)
    @test size(join_asof(df, df, "b"; by = "a")) == (6, 2)
    @test size(join_asof(df, df, "b"; check_sortedness = false)) == (6, 3)
end

# py-polars: operations/test_join_asof.py::test_join_asof_not_sorted_streaming_27457,
#   ::test_join_asof_not_sorted_streaming_grouped_27457
# Upstream makes the morsels small with `POLARS_IDEAL_MORSEL_SIZE`, which polars reads once per process.
# With `by`, the streaming engine computes a result here (docs/src/limitations.md).
@testset "streaming asof join on unsorted keys" begin
    df = DataFrame((; a = [1, 2, 3, 1]))
    l, r = lazy(df), lazy(sort(df, col("a")))
    @test_throws PolarsError collect(join_asof(l, r, "a"); engine = :streaming)
    g(lf) = with_row_index(rename(lf, "a" => "group"), "a")
    out = collect(join_asof(g(l), g(r), "a"; by = "group"); engine = :streaming)
    @test size(out) == (4, 2)
end

# py-polars: operations/test_join_asof.py::test_join_asof_nosuffix_dup_col_23834
@testset "asof join with an empty suffix raises on a duplicate name" begin
    a = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    b = DataFrame((; b = [1, 2, 3], c = [9, 10, 11]))
    @test_throws PolarsError join_asof(a, b, "a", "b"; suffix = "")
end
