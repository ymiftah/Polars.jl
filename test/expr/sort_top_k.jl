@testset "bottom_k: curried form (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; x = [3, 1, 4, 1, 5]))

    r_curried = select(df, alias(col("x") |> bottom_k(2), "b"))
    @test sort(collect(r_curried[:b])) == [1, 1]
end

@testset "gather" begin
    df = DataFrame((; a = [1, 2, 3, 4]))

    # null_on_oob = false (default) -> a catchable PolarsError, not a process abort
    # (see CLAUDE.md's `polars_series_get` history)
    @test_throws PolarsError collect(select(lazy(df), gather(col("a"), lit([99])) |> alias("g")))
end

@testset "sort(expr) nulls_last" begin
    df = DataFrame((; a = Union{Missing, Float64}[3.0, missing, 1.0, missing, 2.0]))

    r_last = select(df, alias(sort(col("a"); nulls_last = true), "s"))
    @test isequal(collect(r_last[:s]), [1.0, 2.0, 3.0, missing, missing])

    r_first = select(df, alias(sort(col("a"); nulls_last = false), "s"))
    @test isequal(collect(r_first[:s]), [missing, missing, 1.0, 2.0, 3.0])
end

@testset "sort_by: a wrong-length `rev` raises ArgumentError" begin
    # Matches `sort`'s own frame-level validation -- see test/operations/sort.jl.
    df = DataFrame((; x = [1, 2, 3], y = [3, 2, 1], z = [1, 1, 1]))

    @test_throws ArgumentError select(df, sort_by(col("x"), col("y"); rev = [true, false, true]))

    err = try
        sort_by(col("x"), col("y"), col("z"); rev = [true])
    catch e
        e
    end
    @test err isa ArgumentError
    @test contains(err.msg, "2 expressions")
    @test contains(err.msg, "1 rev")
end

@testset "`rev` of any element type means the same as in `sort`" begin
    df = DataFrame((; a = [1, 1, 2, 2], b = [1, 2, 3, 4], v = [10, 20, 30, 40]))
    flags = [false, true]
    sorted = collect(sort(df, "a", "b"; rev = flags)[:v])
    for rev in (flags, Int.(flags), Any[flags...], BitVector(flags), Tuple(flags))
        by(f, args...) = collect(select(df, f(col("v"), args..., "a", "b"; rev))[1])
        @test by(sort_by) == sorted
        @test sort(by(bottom_k_by, 2)) == sort(sorted[1:2])
        @test sort(by(top_k_by, 2)) == sort(sorted[3:4])
    end
    for f in (sort_by, (args...; kw...) -> top_k_by(args[1], 1, args[2:end]...; kw...))
        @test_throws ArgumentError f(col("v"), "a", "b"; rev = [true])
        @test_throws InexactError f(col("v"), "a", "b"; rev = [0, 2])
    end
end

@testset "top_k / bottom_k: expressions and frames" begin
    values_(df, e) = collect(select(df, e)[1])

    # py-polars: operations/test_top_k.py::test_top_k
    s = DataFrame((; a = [3, 8, 1, 5, 2]))
    @test sort(values_(s, top_k(col("a"), 3))) == [3, 5, 8]
    @test sort(values_(s, bottom_k(col("a"), 4))) == [1, 2, 3, 5]
    df = DataFrame((; test = [2, 4, 1, 3], val = [2, 4, 9, 3]))
    r = select(df, alias(sort(top_k(col("test"), min(col("val")))), "top"), alias(sort(bottom_k(col("test"), min(col("val")))), "bottom"))
    @test r[:top] == [3, 4] && r[:bottom] == [1, 2]
    rows(r) = collect(zip(r[:a], r[:b]))
    d = DataFrame((; a = [1, 2, 3, 4, 2, 2, missing], b = [missing, 2, 1, 4, 3, 2, missing]))
    @test isequal(sort(rows(top_k(d, 3, "a", "b"))), [(2, 3), (3, 1), (4, 4)])
    @test isequal(sort(rows(top_k(d, 3, "a", "b"; rev = true))), [(1, missing), (2, 2), (2, 2)])
    @test isequal(sort(rows(bottom_k(d, 4, "a", "b"; rev = true))), [(2, 2), (2, 3), (3, 1), (4, 4)])

    d2 = DataFrame((; a = [1, 2, 3, 4, 5, 6], b = [12, 11, 10, 9, 8, 7], c = ["Apple", "Orange", "Apple", "Apple", "Banana", "Banana"]))
    pair(f, rev) = select(d2, suffix(sort(f(col("a", "b"), 2, "a"; rev)), "_by_a"), suffix(sort(f(col("a", "b"), 2, "b"; rev)), "_by_b"))
    for (f, rev, expected) in [
            (top_k_by, false, [[5, 6], [7, 8], [1, 2], [11, 12]]), (top_k_by, true, [[1, 2], [11, 12], [5, 6], [7, 8]]),
            (bottom_k_by, false, [[1, 2], [11, 12], [5, 6], [7, 8]]), (bottom_k_by, true, [[5, 6], [7, 8], [1, 2], [11, 12]]),
        ]
        r = pair(f, rev)
        @test [collect(r[n]) for n in ("a_by_a", "b_by_a", "a_by_b", "b_by_b")] == expected
    end

    for (f, a, b) in [(top_k_by, [4, 3, 2, 6, 5], [9, 10, 11, 7, 8]), (bottom_k_by, [1, 3, 2, 5, 6], [12, 10, 11, 8, 7])]
        r = explode(collect(agg(group_by(lazy(d2), "c"; maintain_order = true), f(col("a", "b"), 2, "a"))), "a", "b")
        @test r[:c] == ["Apple", "Apple", "Orange", "Banana", "Banana"]
        @test r[:a] == a
        @test r[:b] == b
    end

    function two_keys(f, rev)
        r = select(
            d2, suffix(sort(f(col("a", "b", "c"), 2, "c", "a"; rev)), "_ca"),
            suffix(sort(f(col("a", "b", "c"), 2, "c", "b"; rev)), "_cb"),
        )
        return [collect(r[n]) for n in ("a_ca", "b_ca", "c_ca", "a_cb", "b_cb", "c_cb")]
    end
    apple, mixed = ["Apple", "Apple"], ["Banana", "Orange"]
    for (f, rev, expected) in [
            (top_k_by, false, [[2, 6], [7, 11], mixed, [2, 5], [8, 11], mixed]),
            (bottom_k_by, false, [[1, 3], [10, 12], apple, [3, 4], [9, 10], apple]),
            (top_k_by, [true, false], [[3, 4], [9, 10], apple, [1, 3], [10, 12], apple]),
            (bottom_k_by, [true, false], [[2, 5], [8, 11], mixed, [2, 6], [7, 11], mixed]),
            (top_k_by, [false, true], [[2, 5], [8, 11], mixed, [2, 6], [7, 11], mixed]),
        ]
        @test two_keys(f, rev) == expected
    end
    for f in (top_k_by, bottom_k_by)
        @test_throws ArgumentError f(col("*"), 2, "a"; rev = [true, false])
    end

    # py-polars: operations/test_top_k.py::test_top_k_reverse
    ab = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    for rev in (true, [true, true])
        r = top_k(ab, 1, "a", "b"; rev)
        @test r[:a] == [1] && r[:b] == [4]
    end
end

@testset "top_k / bottom_k: nulls" begin
    values_(df, e) = collect(select(df, e)[1])

    # py-polars: operations/test_top_k.py::test_top_k_nulls, ::test_bottom_k_nulls
    x = [3, missing, 1, 4, missing, 2]
    input = DataFrame((; x))
    n, valid = length(x), count(!ismissing, x)
    for f in (top_k, bottom_k)
        @test !any(ismissing, values_(input, f(col("x"), valid)))
        @test count(ismissing, values_(input, f(col("x"), n))) == n - valid
        out = values_(input, f(col("x"), 2n))
        @test length(out) == n && all(v -> count(isequal(v), out) == count(isequal(v), x), x)
    end
end

# `stable` and `multithreaded` leave the values alone; only `stable` fixes the order of tied rows
@testset "top_k / bottom_k: stable; sort: multithreaded" begin
    df = DataFrame((; a = [1, 3, 2, 3, 1], b = 1:5))
    for stable in (true, false), frame in (df, lazy(df))
        for (f, rows) in ((top_k, [2, 4]), (bottom_k, [1, 5]))
            r = f(frame, 2, "a"; stable)
            b = collect((r isa DataFrame ? r : collect(r))["b"])
            @test (stable ? b : sort(b)) == rows
        end
    end
    # without `stable`, this frame comes out in another order
    tied = DataFrame((; a = fill(1, 30), b = 1:30))
    for f in (top_k, bottom_k), out in (f(tied, 29, "a"; stable = true), collect(f(lazy(tied), 29, "a"; stable = true)))
        @test collect(out["b"]) == 1:29
    end
    values = DataFrame((; x = [3, missing, 1, 2]))
    for multithreaded in (true, false)
        r = select(values, sort(col("x"); rev = true, nulls_last = true, multithreaded))
        @test isequal(collect(r["x"]), [3, 2, 1, missing])
    end
end

# py-polars: operations/test_is_sorted.py::test_is_sorted
@testset "is_sorted" begin
    run(values; options...) = only(collect(select(DataFrame((; x = values)), is_sorted(col("x"); options...))["x"]))
    @test run([1, 2, 2, 3]) && !run([1, 3, 2]) && !run([3, 2, 1])
    @test run([3, 2, 1]; rev = true) && !run([1, 2]; rev = true)
    @test run([3, 2, 1]; rev = nothing) && run([1, 2, 3]; rev = nothing) && !run([1, 3, 2]; rev = nothing)
    @test run([missing, 1, 2]) && !run([1, 2, missing]) && !run([missing, 1, 2]; nulls_last = true)
    @test run([1, 2, missing]; nulls_last = true) && run([1, 2, missing]; nulls_last = nothing)
    @test !run([1, missing, 2]; nulls_last = nothing)
    @test run(["a", "b"]) && run(Int[]) && run(["é"])
    df = DataFrame((; g = [1, 1, 2, 2], x = [1, 2, 4, 3]))
    @test collect(sort(agg(group_by(df, "g"), col("x") |> is_sorted()), "g")["x"]) == [true, false]
    # whatever `sort` gives is sorted
    values = [3, missing, 1, 2]
    for rev in (false, true), nulls_last in (false, true)
        df = select(DataFrame((; x = values)), sort(col("x"); rev, nulls_last))
        @test only(collect(select(df, is_sorted(col("x"); rev, nulls_last))["x"]))
    end
end

@testset "arg_sort_by" begin
    df = DataFrame((; x = [1, 3, missing, 2, 5], y = [2.0, NaN, 1.0, missing, 0.5], z = [5, 5, 1, 2, 2]))
    order(exprs...; options...) = collect(select(df, arg_sort_by(exprs...; options...))[1])
    @test order("z", "x") == order(["z", "x"]) == [2, 3, 4, 0, 1]
    @test order("z", "x"; rev = [true, false]) == [0, 1, 3, 4, 2]
    # nulls come first, in both directions
    @test order("x"; rev = true) == order("x"; descending = true) == [2, 4, 1, 3, 0]
    @test order("x"; nulls_last = true) == [0, 3, 1, 4, 2]
    @test order("x", "z"; rev = true, nulls_last = [true, false]) == [4, 1, 3, 0, 2]
    @test order("y") == [3, 4, 2, 0, 1]
    @test order(-col("x"); maintain_order = true) == [2, 4, 1, 3, 0]
    # equal rows
    ones = DataFrame((; a = fill(1, 1000), b = 1:1000))
    @test select(ones, arg_sort_by("a"; maintain_order = true))[1] == 0:999
    @test select(ones, arg_sort_by("a"; maintain_order = true, multithreaded = false))[1] == 0:999

    out = select(df, arg_sort_by("z", "x"))
    @test names(out) == ["z"] && eltype(out[1]) == UInt32
    @test select(df, gather(col("z"), arg_sort_by("z")))[1] == [1, 2, 2, 5, 5]
    @test size(select(head(df, 0), arg_sort_by("z", "x"))) == (0, 1)

    @test_throws ArgumentError arg_sort_by("z", "x"; rev = [true])
    @test_throws PolarsError arg_sort_by()
    @test_throws PolarsError select(df, arg_sort_by("nope"))
    @test_throws PolarsError arg_sort_by(col("*"))
end
