# Ports of py-polars' operations/test_join_asof.py. `allow_exact_matches` is `allow_eq` here.

_asof_cols(df) = NamedTuple{Tuple(Symbol.(Polars.names(df)))}(Tuple(collect(df[n]) for n in Polars.names(df)))
_asof_same(df, expected::NamedTuple) = isequal(_asof_cols(df), expected)
_asof_at(h, m, s = 0) = DateTime(2020, 1, 1, h, m, s)

# py-polars: operations/test_join_asof.py::test_asof_join_singular_right_11966
@testset "asof join with a single right row" begin
    df = sort(DataFrame((; id = [1, 2, 3], time = [0.9, 2.1, 2.8])), col("time"))
    lookup = sort(DataFrame((; time = [2.0], value = [100])), col("time"))
    out = join_asof(df, lookup, "time"; strategy = :nearest)
    @test _asof_same(out, (; id = [1, 2, 3], time = [0.9, 2.1, 2.8], value = [100, 100, 100]))
end

# py-polars: operations/test_join_asof.py::test_asof_join_inline_cast_6438
@testset "asof join on a cast key" begin
    trades = DataFrame(
        (;
            time = [_asof_at(9, 1), _asof_at(9, 1), _asof_at(9, 3), _asof_at(9, 6)],
            stock = ["A", "B", "B", "C"], trade = [101, 299, 301, 500],
        )
    )
    quotes = with_columns(
        DataFrame(
            (;
                time = [_asof_at(9, 0), _asof_at(9, 2), _asof_at(9, 3), _asof_at(9, 6)],
                stock = ["A", "B", "C", "A"], quote_ = [100, 300, 501, 102],
            )
        ),
        Dt.cast_time_unit(col("time"); time_unit = :ns),
    )
    out = join_asof(trades, quotes, cast_datetime(col("time"); time_unit = :ns); by = "stock")
    @test _asof_same(
        out, (;
            time = trades["time"] |> collect,
            stock = ["A", "B", "B", "C"], trade = [101, 299, 301, 500],
            time_right = [_asof_at(9, 0), missing, _asof_at(9, 2), _asof_at(9, 3)],
            quote_ = [100, missing, 300, 501],
        )
    )
end

# py-polars: operations/test_join_asof.py::test_asof_join_projection_resolution_4606,
#   ::test_join_as_of_by_schema, ::test_asof_join_by_schema
@testset "asof join schema and projection" begin
    a = lazy(DataFrame((; a = [1], b = [2], c = [3])))
    b = lazy(DataFrame((; a = [1], b = [2], d = [4])))
    q = join_asof(a, b, "a"; by = "b")
    @test names(collect(agg(group_by(q, "a"), sum(col("c"))))) == ["a", "c"]
    @test collect(Symbol, collect_schema(q).names) == Symbol.(names(collect(q)))

    q = join_asof(
        lazy(DataFrame((; on1 = [0], by1 = [0]))), lazy(DataFrame((; on1 = [0], by2 = [0]))), "on1";
        by_left = "by1", by_right = "by2",
    )
    @test collect(Symbol, collect_schema(q).names) == Symbol.(names(collect(q))) == [:on1, :by1]
end

# py-polars: operations/test_join_asof.py::test_asof_join_schema_5211, ::test_asof_join_schema_5684
@testset "asof join schema with different key names, and chained" begin
    q = join_asof(
        lazy(DataFrame((; today = [1, 2]))), lazy(DataFrame((; next_friday = [1, 2]))), "today", "next_friday";
        strategy = :forward,
    )
    s = collect_schema(q)
    @test collect(Symbol, s.names) == [:today, :next_friday]
    @test all(T -> nonmissingtype(T) == Int64, s.types)

    a = lazy(DataFrame((; id = [1], a = [1], b = [1])))
    b = lazy(DataFrame((; id = [1, 1, 2], b = [-3, -3, 6])))
    step(x) = drop(join_asof(x, b, "a", "b"; by = "id"), "b")
    q = step(step(a))
    result = collect(q)
    @test _asof_same(collect(select(q, col("*"))), _asof_cols(result))
    s = collect_schema(q)
    @test collect(Symbol, s.names) == [:id, :a, :b_right] == Symbol.(names(result))
    @test all(T -> nonmissingtype(T) == Int64, s.types)
end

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

# py-polars: operations/test_join_asof.py::test_join_asof_floats
@testset "asof join on floats" begin
    df1 = DataFrame((; a = [1.0, 2.0, 3.0], b = ["lrow1", "lrow2", "lrow3"]))
    df2 = DataFrame((; a = [0.59, 1.49, 2.89], b = ["rrow1", "rrow2", "rrow3"]))
    # upstream's key is an expression (`set_sorted`), which keeps both key columns
    @test _asof_same(
        join_asof(df1, df2, col("a") + 0.0),
        (; a = [1.0, 2.0, 3.0], b = ["lrow1", "lrow2", "lrow3"], a_right = [0.59, 1.49, 2.89], b_right = ["rrow1", "rrow2", "rrow3"]),
    )
    b = collect(range(0, 5; length = 7))
    df1 = DataFrame((; b, c = [i < 4 ? "x" : "y" for i in 0:6]))
    val = [0.0, 2.5, 2.6, 2.7, 3.4, 4.0, 5.0]
    df2 = with_columns(DataFrame((; val, c = ["x", "x", "x", "y", "y", "y", "y"])), alias(col("val"), "b"))
    @test _asof_same(
        join_asof(df1, df2, "b"; by = "c"),
        (;
            b = [0.0, 0.8333333333333334, 1.6666666666666667, 2.5, 3.3333333333333335, 4.166666666666667, 5.0],
            c = ["x", "x", "x", "x", "y", "y", "y"], val = [0.0, 0.0, 0.0, 2.5, 2.7, 4.0, 5.0],
        ),
    )
end

# py-polars: operations/test_join_asof.py::test_join_asof_tolerance
@testset "asof join with a duration tolerance, per group" begin
    at(s) = _asof_at(9, 0, s)
    trades = DataFrame((; time = at.([1, 1, 3, 6]), stock = ["A", "B", "B", "C"], trade = [101, 299, 301, 500]))
    quotes = DataFrame((; time = at.([0, 2, 4, 6]), stock = ["A", "B", "C", "A"], quote_ = [100, 300, 501, 102]))
    for (tolerance, q) in (("2s", [100, missing, 300, 501]), ("1s", [100, missing, 300, missing]))
        out = join_asof(trades, quotes, "time"; by = "stock", tolerance)
        @test isequal(collect(out["quote_"]), q)
        @test names(out) == ["time", "stock", "trade", "quote_"]
    end
    @test_throws PolarsError join_asof(trades, quotes, "time"; by = "stock", tolerance = "foo")
    @test_throws TypeError join_asof(trades, quotes, "time"; by = "stock", tolerance = [nothing])
end

# py-polars: operations/test_join_asof.py::test_join_asof_tolerance_forward
@testset "forward asof join with a tolerance" begin
    at(s) = _asof_at(9, 0, s)
    quotes = DataFrame((; time = at.([0, 2, 4, 6, 7]), stock = ["A", "B", "C", "A", "D"], quote_ = [100, 300, 501, 102, 10]))
    trades = DataFrame((; time = at.([2, 1, 3, 6, 7]), stock = ["A", "B", "B", "C", "D"], trade = [101, 299, 301, 500, 10]))
    # the left times aren't in the order of `sort`, as upstream's `set_sorted` allows: by group they are
    trades = sort(trades, col("time"))
    for (tolerance, trade) in (
            ("2s", [101, 301, 500, missing, 10]),
            ("1s", [missing, 301, missing, missing, 10]),
            ("0s", [missing, missing, missing, missing, 10]),
        )
        out = join_asof(quotes, trades, "time"; by = "stock", tolerance, strategy = :forward)
        @test _asof_same(out, (; time = collect(quotes["time"]), stock = collect(quotes["stock"]), quote_ = [100, 300, 501, 102, 10], trade))
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_projection
@testset "projection after an asof join" begin
    df1 = DataFrame(
        (;
            df1_date = [20221011, 20221012, 20221013, 20221014, 20221016],
            df1_col1 = ["foo", "bar", "foo", "bar", "foo"], key = ["a", "b", "b", "a", "b"],
        )
    )
    df2 = DataFrame((; df2_date = [20221012, 20221015, 20221018], df2_col1 = ["1", "2", "3"], key = ["a", "b", "b"]))
    for (kw, df2_date) in (
            ((;), [missing, 20221012, 20221012, 20221012, 20221015]),
            ((; by = "key"), [missing, missing, missing, 20221012, 20221015]),
        )
        q = join_asof(lazy(df1), lazy(df2), "df1_date", "df2_date"; kw...)
        out = collect(select(q, col("df2_date"), col("df1_date")))
        @test _asof_same(out, (; df2_date, df1_date = collect(df1["df1_date"])))
    end
end

# py-polars: operations/test_join_asof.py::test_asof_join_by_logical_types, ::test_join_asof_projection_7481
@testset "asof join by a datetime column, and a name clash on the key" begin
    a = DateTime(2022, 1, 1) .+ Hour.(0:2:16)
    x = with_columns(
        DataFrame((; a, b = collect(0.0:8.0), c = repeat(["1", "2", "3"], 3))),
        cast_datetime(col("a"); time_unit = :ns),
    )
    out = join_asof(x, x, col("b") + 0.0; by = ["c", "a"])
    @test _asof_same(out, (; a, b = collect(0.0:8.0), c = repeat(["1", "2", "3"], 3), b_right = collect(0.0:8.0)))

    l = lazy(DataFrame((; a = [1, 2, 2], b = fill("bleft", 3))))
    r = lazy(DataFrame((; a = [2, 2, 2], b = [1, 2, 2])))
    out = collect(select(join_asof(l, r, "a", "b"), col("a"), col("b")))
    @test _asof_same(out, (; a = [1, 2, 2], b = fill("bleft", 3)))
end

# py-polars: operations/test_join_asof.py::test_asof_join_sorted_by_group
@testset "asof join of frames sorted by group" begin
    keys_ = ["a", "a", "a", "b", "b", "b"]
    df1 = sort(
        DataFrame((; key = keys_, asof_key = [2.0, 1.0, 3.0, 1.0, 2.0, 3.0], a = [102, 101, 103, 104, 105, 106])),
        [col("key"), col("asof_key")],
    )
    df2 = sort(
        DataFrame((; key = keys_, asof_key = [0.9, 1.9, 2.9, 0.9, 1.9, 2.9], b = [201, 202, 203, 204, 205, 206])),
        [col("key"), col("asof_key")],
    )
    @test _asof_same(
        join_asof(df1, df2, "asof_key"; by = "key"),
        (; key = keys_, asof_key = [1.0, 2.0, 3.0, 1.0, 2.0, 3.0], a = [101, 102, 103, 104, 105, 106], b = [201, 202, 203, 204, 205, 206]),
    )
end

# py-polars: operations/test_join_asof.py::test_asof_join_nearest
@testset "nearest asof join" begin
    df1 = DataFrame((; asof_key = [-1, 1, 2, 4, 6], a = [1, 2, 3, 4, 5]))
    df2 = DataFrame((; asof_key = [-1, 2, 4, 5], b = [1, 2, 3, 4]))
    @test _asof_same(
        join_asof(df1, df2, "asof_key"; strategy = :nearest),
        (; asof_key = [-1, 1, 2, 4, 6], a = [1, 2, 3, 4, 5], b = [1, 2, 2, 3, 4]),
    )
    # the last right row matches several left rows
    df1 = DataFrame((; asof_key = [9, 9, 10, 10, 10], a = [1, 2, 3, 4, 5]))
    df2 = DataFrame((; asof_key = [1, 2, 3, 10], b = [1, 2, 3, 4]))
    @test _asof_same(
        join_asof(df1, df2, "asof_key"; strategy = :nearest),
        (; asof_key = [9, 9, 10, 10, 10], a = [1, 2, 3, 4, 5], b = [4, 4, 4, 4, 4]),
    )
end

# py-polars: operations/test_join_asof.py::test_asof_join_nearest_reference
# Every pair of 81 frames of up to 8 rows against a brute-force join, as upstream.
@testset "nearest asof join against a reference" begin
    frames = Vector{Int32}[]
    state = 0
    draw() = (state = mod(75 * state + 74, 65537); state % 11)
    for n_a in 0:2, n_b in 0:2, n_c in 0:2, n_d in 0:2
        a, b, c, d = draw(), draw(), draw(), draw()
        push!(frames, sort!(Int32[fill(a, n_a); fill(b, n_b); fill(c, n_c); fill(d, n_d)]))
    end
    function reference(left, right, allow)
        return map(left) do k
            best = nothing
            for (j, r) in enumerate(right)
                allow || r != k || continue
                (best === nothing || abs(k - r) <= abs(k - right[best])) && (best = j)
            end
            best === nothing ? missing : Int32(best)
        end
    end
    dfs = [DataFrame((; key = k, value = Int32.(eachindex(k)))) for k in frames]
    for allow_eq in (true, false)
        bad = 0
        for (i, l) in enumerate(frames), (j, r) in enumerate(frames)
            out = join_asof(dfs[i], dfs[j], "key"; strategy = :nearest, allow_eq)
            ok = isequal(collect(out["key"]), l) && isequal(collect(out["value_right"]), reference(l, r, allow_eq))
            bad += !ok
        end
        @test bad == 0
    end
end

# py-polars: operations/test_join_asof.py::test_asof_join_nearest_with_tolerance
# A `timedelta` tolerance (case 8) is written as the number of microseconds, as there is no `Period` form.
@testset "nearest asof join with a tolerance" begin
    n = [1, 2, 3, 4, 5]
    function b_of(left, right, tolerance)
        df1 = DataFrame((; asof_key = left, a = n))
        df2 = DataFrame((; asof_key = right, b = n))
        out = join_asof(df1, df2, "asof_key"; strategy = :nearest, tolerance)
        @assert names(out) == ["asof_key", "a", "b"]
        return collect(out["b"])
    end
    none = fill(missing, 5)
    @test isequal(b_of(n, [7, 8, 9, 10, 11], 1), none)
    @test isequal(b_of([7, 8, 9, 10, 11], n, 1), none)
    @test isequal(b_of(n, [6, 7, 8, 9, 10], 1), [missing, missing, missing, missing, 1])
    @test isequal(b_of(n, [-4, -3, -2, -1, 0], 1), [5, missing, missing, missing, missing])
    right = [0.0, 2.0, 2.4, 3.4, 10.0]
    @test isequal(b_of(Float64.(n), right, 1), [2, 2, 4, 4, missing])
    @test isequal(b_of(Float64.(n), right, 0), [missing, 2, missing, missing, missing])
    left = [DateTime(2023, 1, d) for d in (1, 2, 3, 4, 6)]
    right = [DateTime(2022, 1, 1), DateTime(2022, 1, 2), DateTime(2022, 1, 3), DateTime(2023, 1, 2, 21, 30), DateTime(2023, 1, 7)]
    for tolerance in ("1d4h", 28 * 3600 * 1_000_000)
        @test isequal(b_of(left, right, tolerance), [missing, 4, 4, 4, 5])
    end

    df1 = DataFrame((; asof_key_left = [10.00001, 20.0, 30.0]))
    df2 = DataFrame((; asof_key_right = [10.00001, 20.0001, 29.0]))
    out = join_asof(df1, df2, "asof_key_left", "asof_key_right"; strategy = :nearest, tolerance = 0.5)
    @test _asof_same(out, (; asof_key_left = [10.00001, 20.0, 30.0], asof_key_right = [10.00001, 20.0001, missing]))
end

# py-polars: operations/test_join_asof.py::test_asof_join_nearest_by
@testset "nearest asof join by group" begin
    df1 = sort(DataFrame((; asof_key = [9, 9, 10, 10, 10], group = [1, 1, 1, 2, 2], a = [1, 2, 3, 2, 5])), [col("group"), col("asof_key")])
    df2 = sort(DataFrame((; asof_key = [-1, 1, 1, 10], group = [1, 1, 2, 2], b = [1, 2, 3, 4])), [col("group"), col("asof_key")])
    @test _asof_same(
        join_asof(df1, df2, "asof_key"; by = "group", strategy = :nearest),
        (; asof_key = [9, 9, 10, 10, 10], group = [1, 1, 1, 2, 2], a = [1, 2, 3, 2, 5], b = [2, 2, 2, 4, 4]),
    )

    a = DataFrame((; code = [676, 35, 676, 676, 676], time = [364360, 364370, 364380, 365400, 367440]))
    b = DataFrame(
        (; code = [676, 676, 35, 676, 676], time = [364000, 365000, 365000, 366000, 367000], price = [1.0, 2.0, 50.0, 3.0, missing]),
    )
    # `time` is only sorted within each `code`
    @test _asof_same(
        join_asof(a, b, "time"; by = "code", strategy = :nearest),
        (; code = [676, 35, 676, 676, 676], time = [364360, 364370, 364380, 365400, 367440], price = [1.0, 50.0, 1.0, 2.0, missing]),
    )

    df1 = DataFrame((; a = [1, 1, 1], asof_key_left = [10.00001, 20.0, 30.0]))
    df2 = DataFrame((; a = [1, 1, 1], asof_key_right = [10.00001, 20.0001, 29.0]))
    out = join_asof(df1, df2, "asof_key_left", "asof_key_right"; by = "a", strategy = :nearest)
    @test _asof_same(out, (; a = [1, 1, 1], asof_key_left = [10.00001, 20.0, 30.0], asof_key_right = [10.00001, 20.0001, 29.0]))
end

# py-polars: operations/test_join_asof.py::test_asof_join_nearest_by_with_tolerance
@testset "nearest asof join by group with a tolerance" begin
    group = repeat(1:6; inner = 5)
    a = repeat(1:5, 6)
    left_key = Float32[1, 2, 3, 4, 5, 7, 8, 9, 10, 11, 1, 2, 3, 4, 5, 1, 2, 3, 4, 5, 1, 2, 3, 4, 5, 1, 2, 3, 4, 5]
    right_key = Float32[7, 8, 9, 10, 11, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 5, -3, -2, -1, 0, 0, 2, 2.4, 3.4, 10, -3, 3, 8, 9, 10]
    N = nothing
    b = replace(
        Union{Nothing, Int}[
            N, N, N, N, N, N, N, N, N, N, N, N, N, N, 1, 5, N, N, 1, 1, 2, 2, 4, 4, N, N, 2, 2, 2, N,
        ], nothing => missing,
    )
    df1 = sort(DataFrame((; group, asof_key = left_key, a)), [col("group"), col("asof_key")])
    df2 = sort(DataFrame((; group, asof_key = right_key, b = a)), [col("group"), col("asof_key")])
    out = sort(join_asof(df1, df2, "asof_key"; by = "group", strategy = :nearest, tolerance = 1.0), [col("group"), col("a")])
    @test _asof_same(out, (; group, asof_key = left_key, a, b))

    df1 = DataFrame((; a = [1, 1, 1], asof_key_left = [10.00001, 20.0, 30.0]))
    df2 = DataFrame((; a = [1, 1, 1], asof_key_right = [10.00001, 20.0001, 29.0]))
    out = join_asof(df1, df2, "asof_key_left", "asof_key_right"; by = "a", strategy = :nearest, tolerance = 0.5)
    @test _asof_same(out, (; a = [1, 1, 1], asof_key_left = [10.00001, 20.0, 30.0], asof_key_right = [10.00001, 20.0001, missing]))
end

# py-polars: operations/test_join_asof.py::test_asof_join_nearest_by_date
@testset "nearest asof join by group on dates" begin
    d(x, m = 1) = Date(x == 2019 ? 2019 : 2020, x == 2019 ? 12 : 1, m)
    by = [col("group"), col("asof_key")]
    key = [Date(2019, 12, 30), Date(2020, 1, 1), Date(2020, 1, 2), Date(2020, 1, 6), Date(2020, 1, 1)]
    df1 = sort(DataFrame((; asof_key = key, group = [1, 1, 1, 2, 2], a = [1, 2, 3, 2, 5])), by)
    df2 = sort(
        DataFrame(
            (;
                asof_key = [Date(2020, 1, 1), Date(2020, 1, 2), Date(2020, 1, 5), Date(2020, 1, 1)],
                group = [1, 1, 2, 2], b = [1, 2, 3, 4],
            )
        ), by,
    )
    expected = sort(DataFrame((; asof_key = key, group = [1, 1, 1, 2, 2], a = [1, 2, 3, 2, 5], b = [1, 1, 2, 3, 4])), by)
    @test _asof_same(join_asof(df1, df2, "asof_key"; by = "group", strategy = :nearest), _asof_cols(expected))
end

# py-polars: operations/test_join_asof.py::test_asof_join_string
# Upstream marks the unsorted columns as sorted; there is no `set_sorted`, so the check is turned off.
@testset "asof join on strings with missing values" begin
    x = [missing, "a", "b", "c", missing, "d", missing]
    left = DataFrame((; x))
    right = DataFrame((; x = ["apple", missing, "chutney"], y = [0, 1, 2]))
    for (strategy, y) in (
            (:forward, [missing, 0, 2, 2, missing, missing, missing]),
            (:backward, [missing, missing, 0, 0, missing, 2, missing]),
        )
        out = join_asof(left, right, "x"; strategy, check_sortedness = false)
        @test _asof_same(out, (; x, y))
    end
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
    # tuples aren't column lists here
    @test_throws TypeError join_asof(df1, df2, "n"; by = ("id1", "id2"))
    @test_throws TypeError join_asof(df1, df2, "n"; by_left = ("id1", "id2"), by_right = ("id1", "id2"))
end

# py-polars: operations/test_join_asof.py::test_join_asof_invalid_args, ::test_raise_invalid_by_arg_13020
@testset "invalid asof join arguments" begin
    df1 = DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))
    df2 = DataFrame((; a = [1, 2, 3], c = [1, 2, 3]))
    @test_throws MethodError join_asof(df1, df2, ["a"])
    @test_throws MethodError join_asof(df1, df2, ["a"], "a")
    @test_throws MethodError join_asof(df1, df2, "a", ["a"])

    dates = DataFrame((; asOfDate = [Date(2020, 1, 1)]))
    events = DataFrame((; endityId = [Date(2020, 1, 1)], eventDate = ["A"]))
    @test_throws PolarsError join_asof(dates, events, "asOfDate", "eventDate"; by_right = ["entityId"])
end

# py-polars: operations/test_join_asof.py::test_join_asof_no_exact_matches
@testset "asof join without exact matches, with a tolerance" begin
    ms(x) = DateTime(2016, 5, 25, 13, 30, 0, x)
    trades = DataFrame(
        (;
            time = ms.([23, 38, 48, 48, 48]), ticker = ["MSFT", "MSFT", "GOOG", "GOOG", "AAPL"],
            price = [51.95, 51.95, 720.77, 720.92, 98.0], quantity = [75, 155, 100, 100, 100],
        )
    )
    quotes = DataFrame(
        (;
            time = ms.([23, 23, 30, 41, 48, 49, 72, 75]),
            ticker = ["GOOG", "MSFT", "MSFT", "MSFT", "GOOG", "AAPL", "GOOG", "MSFT"],
            bid = [720.5, 51.95, 51.97, 51.99, 720.5, 97.99, 720.5, 52.01],
            ask = [720.93, 51.96, 51.98, 52.0, 720.93, 98.01, 720.88, 52.03],
        )
    )
    out = join_asof(trades, quotes, "time"; by = "ticker", tolerance = "10ms", allow_eq = false)
    @test _asof_same(
        out, merge(
            _asof_cols(trades),
            (; bid = [missing, 51.97, missing, missing, missing], ask = [missing, 51.98, missing, missing, missing]),
        )
    )
end

# py-polars: operations/test_join_asof.py::test_join_asof_no_exact_matches_parametric,
#   ::test_join_asof_nearest_no_exact_matches_25468
@testset "asof join without exact matches" begin
    for (left, right, expected) in (
            (Int32[], Int32[], Int32[]), (Int32[1], Int32[2], [2]), (Int32[], Int32[1, 2], Int32[]),
            (Int32[1, 2], Int32[], [missing, missing]), (Int32[1, 2], Int32[1, 2], [2, 1]),
            (Int32[1, 1], Int32[1, 1], [missing, missing]),
            (Int32[1, 2, 2, 2, 3], Int32[1, 2, 2, 2, 3], [2, 3, 3, 3, 2]),
        )
        df_left, df_right = DataFrame((; a = left)), DataFrame((; a = right))
        # `coalesce = false` isn't offered; a second name for the key keeps both
        out = join_asof(df_left, select(df_right, alias(col("a"), "b")), "a", "b"; strategy = :nearest, allow_eq = false)
        @test isequal(collect(out["a"]), left) && isequal(collect(out["b"]), expected)
    end
    keys_left = Union{Missing, Int32}[missing, -5, 0, 0, 3, 7, 100]
    keys_right = Union{Missing, Int32}[missing, -5, -5, 0, 4, 7]
    for strategy in (:backward, :forward, :nearest)
        out = join_asof(
            DataFrame((; a = keys_left)), DataFrame((; b = keys_right)), "a", "b";
            strategy, allow_eq = false, check_sortedness = false,
        )
        @test all(p -> !isequal(p[1], p[2]) || ismissing(p[2]), zip(collect(out["a"]), collect(out["b"])))
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_not_sorted
@testset "asof join on unsorted keys" begin
    df = DataFrame((; a = [1, 1, 1, 2, 2, 2], b = [2, 1, 3, 1, 2, 3]))
    @test_throws PolarsError join_asof(df, df, "b")
    # with `by` the order isn't checked (polars prints a warning)
    @test size(join_asof(df, df, "b"; by = "a")) == (6, 2)
    @test size(join_asof(df, df, "b"; check_sortedness = false)) == (6, 3)
    @test size(join_asof(df, df, "b"; by = "a", check_sortedness = false)) == (6, 2)
end

# py-polars: operations/test_join_asof.py::test_join_asof_not_sorted_streaming_27457,
#   ::test_join_asof_not_sorted_streaming_grouped_27457
# Upstream makes the morsels small with `POLARS_IDEAL_MORSEL_SIZE`, which polars reads once per process.
# With `by`, the streaming engine computes a result here (docs/src/limitations.md).
@testset "streaming asof join on unsorted keys" begin
    for n in 4:9, swap in (false, true)
        df = DataFrame((; a = repeat([1, 2, 3], 10)[1:n]))
        l, r = lazy(df), lazy(sort(df, col("a")))
        swap && ((l, r) = (r, l))
        @test_throws PolarsError collect(join_asof(l, r, "a"); engine = :streaming)
        g(lf) = with_row_index(rename(lf, "a" => "group"), "a")
        out = collect(join_asof(g(l), g(r), "a"; by = "group"); engine = :streaming)
        @test size(out) == (n, 2)
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_streaming_by_set_sorted_28538
# `sort` sets the sorted flag of the groups.
@testset "asof join by a sorted group with missing" begin
    for (nulls_last, groups, v) in ((false, [missing, 0, 1], [missing, 8, 9]), (true, [0, 1, missing], [7, 8, missing]))
        flagged(df) = sort(lazy(df), col("group"); nulls_last)
        left = flagged(DataFrame((; group = groups, time = [1, 1, 1])))
        right = flagged(DataFrame((; group = groups, time = [0, 0, 0], v = [7, 8, 9])))
        @test _asof_same(collect(join_asof(left, right, "time"; by = "group")), (; group = groups, time = [1, 1, 1], v))
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_large_int_21276
# UInt128 columns can't be built.
@testset "asof join on large integers of different types" begin
    large = 1608129000134000123
    # an Int128 column only comes from a file with a value too large for Int64
    function frame(T, values)
        T === Int128 || return DataFrame((; ts = T.(values)))
        path = joinpath(mktempdir(), "a.csv")
        write(path, "ts\n99999999999999999999\n" * join(values, "\n") * "\n")
        return slice(read_csv(path), 1, length(values))
    end
    dtypes = (
        (Int64, Int64), (Int64, UInt64), (Int64, Int128), (UInt64, Int64), (UInt64, UInt64),
        (UInt64, Int128), (Int128, Int64), (Int128, UInt64), (Int128, Int128),
    )
    for pair in dtypes, swap in (false, true), strategy in (:backward, :forward, :nearest)
        lt, rt = swap ? reverse(pair) : pair
        left = frame(lt, [large + 2])
        right = hstack(frame(rt, [large + 1, large + 3]), [DataFrame((; value = [111, 333]))["value"]])
        out = join_asof(left, right, "ts"; strategy)
        @test collect(out["value"]) == [strategy === :backward ? 111 : 333]
        @test collect(out["ts"]) == [large + 2]
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_slice_23583
@testset "head of an asof join" begin
    lhs = lazy(DataFrame((; index = [0], constant = [0], date = [Date(2025, 1, 1)])))
    rhs = lazy(DataFrame((; index = [0, 1], constant = [0, 0], date = [Date(1970, 1, 1), Date(2025, 1, 1)])))
    expected = (; index = [0], constant = [0], date = [Date(2025, 1, 1)], index_right = [1])
    for by in ("constant", String[])
        q = head(join_asof(lhs, rhs, "date"; by, check_sortedness = false), 1)
        q = select(q, col("index"), col("constant"), col("date"), col("index_right"))
        @test _asof_same(collect(q), expected)
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_23751
@testset "asof join by group with an unsigned right key" begin
    a = DataFrame((; index = (1:5) .* 10^10, side = [1, -1, 1, 1, -1]))
    b = DataFrame((; index_right = UInt64.([0, 1, 1, 3, 3, 5]) .* 10^10, side = [-1, 1, -1, 1, 1, -1], value = [0, 10, 20, 30, 40, 50]))
    expected = (;
        index = (1:5) .* 10^10, side = [1, -1, 1, 1, -1], index_right = [1, 1, 3, 3, 5] .* 10^10, value = [10, 20, 40, 40, 50],
    )
    @test _asof_same(join_asof(a, b, "index", "index_right"; by = "side"), expected)
end

# py-polars: operations/test_join_asof.py::test_join_asof_nosuffix_dup_col_23834
@testset "asof join with an empty suffix raises on a duplicate name" begin
    a = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    b = DataFrame((; b = [1, 2, 3], c = [9, 10, 11]))
    @test_throws PolarsError join_asof(a, b, "a", "b"; suffix = "")
end

# py-polars: operations/test_join_asof.py::test_join_asof_planner_schema_24000
@testset "asof join planner schema with different key types" begin
    a = lazy(DataFrame((; index = [10, 20, 30])))
    key = UInt64[10, 20, 30]
    for b in (DataFrame((; value = [10, 20, 30], index_right = key)), DataFrame((; index_right = key, value = [10, 20, 30])))
        q = join_asof(a, lazy(b), "index", "index_right")
        out = collect(q)
        s = collect_schema(q)
        @test Symbol.(names(out)) == collect(Symbol, s.names) == [:index; Symbol.(names(b))]
        @test map(n -> nonmissingtype(eltype(out[n])), names(out)) == collect(map(nonmissingtype, s.types))
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_int_dtypes_24383
@testset "asof join by an integer column of any width" begin
    date = [Date(2025, 12, 31)]
    for T in (UInt8, UInt16, UInt32, UInt64, Int8, Int16, Int32, Int64)
        q = join_asof(
            lazy(DataFrame((; id = T[1], date))), lazy(DataFrame((; id = T[1], date, value = Float32[2.5]))), "date";
            by = "id", check_sortedness = false,
        )
        types = collect(map(nonmissingtype, collect_schema(q).types))
        @test types == [T, Date, Float32]
        @test _asof_same(collect(q), (; id = T[1], date, value = Float32[2.5]))
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_on_cast_expr_24999
@testset "asof join on a Date cast to DateTime" begin
    l = lazy(DataFrame((; x = [Date(2025, 10, 13)], one = [1])))
    r = lazy(DataFrame((; x_right = [DateTime(2025, 10, 10, 2)], one = [1])))
    expected = (; x = [Date(2025, 10, 13)], one = [1], x_right = [DateTime(2025, 10, 10, 2)])
    for (by, e) in ((String[], merge(expected, (; one_right = [1]))), ("one", expected))
        # 100 days in microseconds, as there is no `Period` tolerance
        q = join_asof(l, r, cast_datetime(col("x")), col("x_right"); tolerance = 100 * 86_400 * 1_000_000, by)
        @test _asof_same(collect(q), e)
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_nans
@testset "asof join with NaN keys" begin
    l = lazy(DataFrame((; time = [0.0, 6.0, NaN, NaN], value = [100, 101, 102, 103])))
    r = lazy(DataFrame((; time = [0.0, 5.0, 10.0, 42.0], value = [100, 200, 300, 400])))
    for strategy in (:backward, :nearest)
        out = collect(join_asof(l, r, "time"; strategy))
        @test _asof_same(out, (; time = [0.0, 6.0, NaN, NaN], value = [100, 101, 102, 103], value_right = [100, 200, 400, 400]))
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_group_matches_nogroup
# Fixed inputs instead of hypothesis.
@testset "asof join by one group equals the plain one" begin
    frame(keys_, groups) = with_row_index(
        sort(DataFrame((; key = Union{Missing, Int32}[keys_...], group = Union{Missing, Int32}[groups...])), col("key")),
    )
    cases = (
        (frame([1, 3, 3, 5, 9], [0, missing, 0, 0, 0]), frame([0, 3, 3, 4, 8, 12], [0, 0, missing, 0, missing, 0])),
        (frame([missing, -2, 7], [0, 0, missing]), frame([missing, -2, -2], [missing, 0, 0])),
        (frame([4], [0]), frame(Int[], Int[])),
        (frame(Int[], Int[]), frame([4], [0])),
    )
    for (l, r) in cases, strategy in (:backward, :forward, :nearest), allow_eq in (false, true)
        kw = (; strategy, allow_eq, check_sortedness = false)
        grouped = collect(join_asof(lazy(l), lazy(r), "key"; by = "group", kw...))
        plain = join_asof(l, filter(r, is_not_null(col("group"))), "key"; kw...)
        expected = isequal.(collect(plain["group"]), missing)
        index_right = [g ? missing : i for (g, i) in zip(expected, collect(plain["index_right"]))]
        @test isequal(collect(grouped["index"]), collect(l["index"]))
        @test isequal(collect(grouped["index_right"]), index_right)
    end
end

# py-polars: operations/test_join_asof.py::test_join_asof_by_nulls_27165, ::test_join_asof_by_nulls_27165_2
@testset "missing `by` values match nothing" begin
    left = with_row_index(DataFrame((; key = [1.0], group = Int32[0])))
    right = with_row_index(DataFrame((; key = [0.0], group = Union{Missing, Int32}[missing])))
    out = join_asof(left, right, "key"; by = "group", strategy = :nearest)
    @test _asof_same(out, (; index = [0], key = [1.0], group = [0], index_right = [missing]))

    left = DataFrame((; index = [0, 1], key = [missing, 0.0], group = [missing, 0]))
    right = DataFrame((; index = [0, 1, 2, 3], key = [missing, missing, missing, 1.0], group = [missing, missing, missing, 0]))
    kw = (; strategy = :nearest, allow_eq = false)
    grouped = collect(join_asof(lazy(left), lazy(right), "key"; by = "group", kw...))
    plain = collect(join_asof(lazy(left), lazy(right), "key"; kw...))
    @test _asof_same(grouped, _asof_cols(drop(plain, "group_right")))
    @test isequal(collect(grouped["index_right"]), [missing, 3])
end

# py-polars: operations/test_join_asof.py::test_join_asof_maintain_order_left_27526
@testset "streaming asof join keeps the left order" begin
    n_ids, n_ts = 20, 100_000
    dir = mktempdir()
    data, metadata = joinpath(dir, "data.parquet"), joinpath(dir, "meta.parquet")
    write_parquet(data, DataFrame((; id = repeat(0:(n_ids - 1); inner = n_ts), ts = repeat(0:(n_ts - 1), n_ids))))
    write_parquet(metadata, DataFrame((; id = collect(0:(n_ids - 1)), name = ["name_$i" for i in 0:(n_ids - 1)])))
    joined = leftjoin(scan_parquet(data), scan_parquet(metadata), "id"; maintain_order = :left_right)
    q = join_asof(joined, scan_parquet(data), "ts"; by = "id", check_sortedness = false)
    ids = collect(collect(q; engine = :streaming)["id"])
    @test length(ids) == n_ids * n_ts && issorted(ids)
end

# py-polars: operations/test_join_asof.py::test_join_asof_buffer_ordering_27619
@testset "streaming asof join of frames with empty chunks" begin
    base = DataFrame((; a = collect(range(0, 1; length = 10))))
    empty = slice(base, 0, 0)
    for n_frames in 1:19
        left = concat([lazy(base); [lazy(empty) for _ in 1:(n_frames - 1)]])
        right = select(left, col("a") - 0.5)
        q = join_asof(left, right, "a"; check_sortedness = false)
        @test _asof_same(collect(q; engine = :streaming), _asof_cols(collect(q; engine = :in_memory)))
    end
end
