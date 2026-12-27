@testset "sort_by" begin
    df = DataFrame((; g = ["a", "a", "b", "b"], x = [3, 1, 4, 2], y = [10, 20, 30, 40]))

    # per-group sort: not expressible via frame-level sort, since each group needs its own order
    r = collect(agg(group_by(lazy(df), "g"), alias(sort_by(col("x"), col("y"); rev = true), "sorted_x")))
    r = sort(r, col("g"))
    @test r[:g] == ["a", "b"]
    @test collect(r[:sorted_x][1]) == [1, 3]
    @test collect(r[:sorted_x][2]) == [2, 4]

    # multiple by-columns and per-column rev: sort x by (y ascending, then z descending)
    df2 = DataFrame((; x = [1, 2, 3, 4], y = [2, 1, 2, 1], z = [3, 5, 1, 2]))
    r2 = select(df2, alias(sort_by(col("x"), col("y"), col("z"); rev = [false, true]), "s"))
    @test r2[:s] == [2, 4, 1, 3]
end

@testset "sort_by curried form" begin
    df = DataFrame((; g = ["a", "a", "b", "b"], x = [3, 1, 4, 2], y = [10, 20, 30, 40]))

    r = collect(agg(group_by(lazy(df), "g"), alias(col("x") |> sort_by("y"; rev = true), "sorted_x")))
    r = sort(r, col("g"))
    @test collect(r[:sorted_x][1]) == [1, 3]
    @test collect(r[:sorted_x][2]) == [2, 4]

    # multi-column curried form, agrees with the non-curried form
    df2 = DataFrame((; x = [1, 2, 3, 4], y = [2, 1, 2, 1], z = [3, 5, 1, 2]))
    r2 = select(df2, alias(col("x") |> sort_by("y", "z"; rev = [false, true]), "s"))
    r2_direct = select(df2, alias(sort_by(col("x"), col("y"), col("z"); rev = [false, true]), "s"))
    @test r2[:s] == r2_direct[:s]

    # a bare Expr argument is not curried -- it resolves to the original sort_by(expr, by...)
    # with zero by-keys, since it's ambiguous with sort_by's own `expr` argument
    r_bare = sort_by(col("x"))
    @test r_bare isa Polars.Expr
end

@testset "arg_sort" begin
    df = DataFrame((; x = [3, 1, 4, 2]))

    r = select(df, alias(arg_sort(col("x")), "idx"))
    @test r[:idx] == [1, 3, 0, 2]

    r_desc = select(df, alias(arg_sort(col("x"); descending = true), "idx"))
    @test r_desc[:idx] == [2, 0, 3, 1]
end

@testset "arg_sort nulls_last (py-polars test_arg_sort_nulls)" begin
    df = DataFrame((; a = Union{Missing, Float64}[1.0, 2.0, 3.0, missing, missing]))

    r_last = select(df, alias(arg_sort(col("a"); nulls_last = true), "i"))
    @test collect(r_last[:i]) == [0, 1, 2, 3, 4]

    r_first = select(df, alias(arg_sort(col("a"); nulls_last = false), "i"))
    @test collect(r_first[:i]) == [3, 4, 0, 1, 2]

    # the frame-level sort agrees
    @test isequal(collect(Base.sort(df, "a"; nulls_last = false)[:a]), [missing, missing, 1.0, 2.0, 3.0])
    @test isequal(collect(Base.sort(df, "a"; nulls_last = true)[:a]), [1.0, 2.0, 3.0, missing, missing])
end

@testset "top_k" begin
    df = DataFrame((; x = [3, 1, 4, 2, 9]))

    r = select(df, alias(top_k(col("x"), lit(2)), "t"))
    @test sort(r[:t]) == [4, 9]

    r_int = select(df, alias(top_k(col("x"), 3), "t"))
    @test sort(r_int[:t]) == [3, 4, 9]
end

@testset "top_k: empty input, and nulls sort last / are excluded by valid_count (py-polars test_top_k_empty, test_top_k_nulls)" begin
    df_empty = DataFrame((; test = Float64[]))
    @test isempty(collect(select(df_empty, alias(top_k(col("test"), 2), "test"))[:test]))

    df = DataFrame((; x = Union{Missing, Int}[3, 1, missing, 4, missing, 2]))
    valid_count = 4 # 6 total - 2 nulls

    r_valid = select(df, alias(top_k(col("x"), valid_count), "t"))
    @test sort(collect(r_valid[:t])) == [1, 2, 3, 4]

    r_full = select(df, alias(top_k(col("x"), 6), "t"))
    full = collect(r_full[:t])
    @test count(ismissing, full) == 2
    @test sort(filter(!ismissing, full)) == [1, 2, 3, 4]
end

@testset "bottom_k: the complement of top_k (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; x = [3, 1, 4, 1, 5]))

    r = select(df, alias(bottom_k(col("x"), lit(2)), "b"))
    @test sort(collect(r[:b])) == [1, 1]

    r_int = select(df, alias(bottom_k(col("x"), 3), "b"))
    @test sort(collect(r_int[:b])) == [1, 1, 3]

    # curried form, matches the non-curried result
    r_curried = select(df, alias(col("x") |> bottom_k(2), "b"))
    @test sort(collect(r_curried[:b])) == sort(collect(r[:b]))

    # nulls: same convention as top_k -- when k covers the whole column, nulls are included
    df_null = DataFrame((; x = Union{Missing, Int}[3, missing, 1, missing]))
    r_null = select(df_null, alias(bottom_k(col("x"), 4), "b"))
    out = collect(r_null[:b])
    @test count(ismissing, out) == 2
    @test sort(filter(!ismissing, out)) == [1, 3]
end

@testset "gather" begin
    df = DataFrame((; a = [1, 2, 3, 4]))

    # upstream test_gather.py:11 -- negative indices count from the end; 0-based (see docstring)
    r = select(df, gather(col("a"), lit([0, -1])) |> alias("g"))
    @test r[:g] == [1, 4]

    # null_on_oob = true -> missing instead of raising
    r_null = select(df, gather(col("a"), lit([0, 99]); null_on_oob = true) |> alias("g"))
    @test isequal(collect(r_null[:g]), [1, missing])

    # null_on_oob = false (default) -> a catchable PolarsError, not a process abort -- the
    # highest-value check in this testset (see CLAUDE.md's `polars_series_get` history)
    @test_throws PolarsError collect(select(lazy(df), gather(col("a"), lit([99])) |> alias("g")))
end

@testset "gather_every" begin
    df = DataFrame((; a = collect(1:10)))

    r = select(df, gather_every(col("a"), 3) |> alias("g"))
    @test r[:g] == [1, 4, 7, 10]

    r_offset = select(df, gather_every(col("a"), 3; offset = 1) |> alias("g"))
    @test r_offset[:g] == [2, 5, 8]
end

@testset "value_counts" begin
    df = DataFrame((; g = ["a", "a", "b", "b", "b"]))

    r = collect(select(lazy(df), alias(value_counts(col("g"); sort = true), "vc")))
    s = r[:vc]
    vals = [s[i] for i in 1:length(s)]
    @test vals == [(g = "b", count = UInt32(3)), (g = "a", count = UInt32(2))]

    r_norm = collect(select(lazy(df), alias(value_counts(col("g"); sort = true, normalize = true), "vc")))
    s_norm = r_norm[:vc]
    vals_norm = [s_norm[i] for i in 1:length(s_norm)]
    @test vals_norm[1].g == "b"
    @test vals_norm[1].count ≈ 0.6
    @test vals_norm[2].g == "a"
    @test vals_norm[2].count ≈ 0.4

    r_named = collect(select(lazy(df), alias(value_counts(col("g"); name = "n"), "vc")))
    @test :n in propertynames(r_named[:vc][1])
end

@testset "value_counts: name collision raises cleanly, and exact sort tie-break order (py-polars test_value_counts_duplicate_name / test_value_counts_expr)" begin
    # counting a column literally named "count" without overriding `name` would produce a
    # duplicate field name in the output Struct -- must raise a clean PolarsError, not corrupt
    # the result or abort the process (Step 5 -- process-abort check, see CLAUDE.md)
    df_collide = DataFrame((; count = [1, 0, 1]))
    @test_throws PolarsError select(df_collide, alias(value_counts(col("count")), "vc"))

    r_custom = select(df_collide, alias(value_counts(col("count"); name = "n"), "vc"))
    @test :n in propertynames(collect(r_custom[:vc])[1])

    # exact tie-break order when sort=true and two values tie on count: upstream's own fixture
    df_ties = DataFrame((; id = ["a", "b", "b", "c", "c", "c", "d", "d"]))
    r_ties = collect(select(lazy(df_ties), alias(value_counts(col("id"); sort = true), "vc")))
    s_ties = r_ties[:vc]
    @test [(v.id, v.count) for v in s_ties] ==
        [("c", UInt32(3)), ("b", UInt32(2)), ("d", UInt32(2)), ("a", UInt32(1))]
end

@testset "sort(expr): sorts expr's own values, not by a different key" begin
    df = DataFrame((; x = [3, 1, 4, 1, 5]))

    r = select(df, alias(sort(col("x")), "s"))
    @test collect(r[:s]) == [1, 1, 3, 4, 5]

    r_rev = select(df, alias(sort(col("x"); rev = true), "s"))
    @test collect(r_rev[:s]) == [5, 4, 3, 1, 1]

    # per-group sort of the expression's own values (distinct from frame-level sort)
    df2 = DataFrame((; g = ["a", "a", "b", "b"], x = [3, 1, 4, 2]))
    r2 = collect(agg(group_by(lazy(df2), "g"), alias(sort(col("x")), "sorted_x")))
    r2 = Base.sort(r2, col("g"))
    @test collect(r2[:sorted_x][1]) == [1, 3]
    @test collect(r2[:sorted_x][2]) == [2, 4]
end

@testset "sort(expr) nulls_last" begin
    df = DataFrame((; a = Union{Missing, Float64}[3.0, missing, 1.0, missing, 2.0]))

    r_last = select(df, alias(sort(col("a"); nulls_last = true), "s"))
    @test isequal(collect(r_last[:s]), [1.0, 2.0, 3.0, missing, missing])

    r_first = select(df, alias(sort(col("a"); nulls_last = false), "s"))
    @test isequal(collect(r_first[:s]), [missing, missing, 1.0, 2.0, 3.0])
end

@testset "top_k_by / bottom_k_by: the k rows with the largest/smallest by-key" begin
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [3, 1, 10, 20, 5]))

    r_top = collect(agg(group_by(lazy(df), "g"), alias(top_k_by(col("x"), 1, col("x")), "top1")))
    r_top = Base.sort(r_top, col("g"))
    @test collect(r_top[:top1][1]) == [3]
    @test collect(r_top[:top1][2]) == [20]

    r_bottom = collect(agg(group_by(lazy(df), "g"), alias(bottom_k_by(col("x"), 1, col("x")), "bottom1")))
    r_bottom = Base.sort(r_bottom, col("g"))
    @test collect(r_bottom[:bottom1][1]) == [1]
    @test collect(r_bottom[:bottom1][2]) == [5]

    # multi-key with per-key rev
    df2 = DataFrame((; x = [1, 2, 3, 4], y = [2, 1, 2, 1], z = [3, 5, 1, 2]))
    r2 = select(df2, alias(top_k_by(col("x"), 4, col("y"), col("z"); rev = [false, true]), "t"))
    r2_bottom = select(df2, alias(bottom_k_by(col("x"), 4, col("y"), col("z"); rev = [false, true]), "b"))
    @test sort(collect(r2[:t])) == sort(collect(r2_bottom[:b])) == [1, 2, 3, 4]
end

@testset "top_k_by / bottom_k_by: a wrong-length `rev` raises ArgumentError" begin
    df = DataFrame((; x = [1, 2, 3], y = [3, 2, 1], z = [1, 1, 1]))

    @test_throws ArgumentError select(df, top_k_by(col("x"), 2, col("y"), col("z"); rev = [true]))
    @test_throws ArgumentError select(df, bottom_k_by(col("x"), 2, col("y"), col("z"); rev = [true]))
end

@testset "sort_by: a wrong-length `rev` raises ArgumentError" begin
    # Matches `sort`'s own frame-level validation -- see test/operations/sort.jl.
    df = DataFrame((; x = [1, 2, 3], y = [3, 2, 1], z = [1, 1, 1]))

    @test_throws ArgumentError select(df, sort_by(col("x"), col("y"), col("z"); rev = [true]))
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
    for flags in ([false, true], [true, true], [true, false])
        sorted = collect(sort(df, "a", "b"; rev = flags)[:v])
        for rev in (flags, Int.(flags), Any[flags...], BitVector(flags), Tuple(flags))
            by(f, args...) = collect(select(df, f(col("v"), args..., "a", "b"; rev))[1])
            @test by(sort_by) == sorted
            @test sort(by(bottom_k_by, 2)) == sort(sorted[1:2])
            @test sort(by(top_k_by, 2)) == sort(sorted[3:4])
        end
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
    df = DataFrame((; test = [2, 4, 1, 3], val = [2, 4, 9, 3], bool_val = [false, true, true, false], str_value = ["d", "b", "a", "c"]))
    @test sort(values_(df, top_k(col("test"), 10))) == [1, 2, 3, 4]
    r = select(df, alias(sort(top_k(col("test"), min(col("val")))), "top"), alias(sort(bottom_k(col("test"), min(col("val")))), "bottom"))
    @test r[:top] == [3, 4] && r[:bottom] == [1, 2]
    r = select(df, alias(top_k(col("bool_val"), 2), "top"), alias(bottom_k(col("bool_val"), 2), "bottom"))
    @test r[:top] == [true, true] && r[:bottom] == [false, false]
    @test sort(values_(df, top_k(col("str_value"), 2))) == ["c", "d"]
    @test sort(values_(df, bottom_k(col("str_value"), 2))) == ["a", "b"]
    @test_throws PolarsError select(df, top_k(col("bool_val"), lit(missing)))
    @test_throws PolarsError select(df, top_k(col("test"), lit(Series("s", [1, 2]))))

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
    @test_throws ArgumentError top_k(ab, 1, "a", "b"; rev = [true])

    # py-polars: operations/test_top_k.py::test_top_k_9385
    @test collect(slice(sort(lazy(DataFrame((; b = [true, false]))), "b"), 0, 1))[:b] == [false]

    # py-polars: operations/test_top_k.py::test_top_k_by, ::test_bottom_k_by
    @test sort(values_(s, top_k_by(col("a"), 3, "a"))) == [3, 5, 8]
    @test sort(values_(s, bottom_k_by(col("a"), 4, "a"))) == [1, 2, 3, 5]

    # py-polars: operations/test_top_k.py::test_sort_head_maintain_order
    xy = DataFrame((; x = [2, 0, 8, 0, 0, 0, 7, 0, 9, 0], y = collect(0:9)))
    r = collect(head(sort(lazy(xy), "x"; stable = true), 4))
    @test r[:x] == [0, 0, 0, 0]
    @test r[:y] == [1, 3, 4, 5]

    # py-polars: operations/test_top_k.py::test_top_k_non_elementwise_by_24163
    lf = lazy(DataFrame((; a = collect(1:8))))
    @test sort(collect(top_k(lf, 2, when(len() == 8, col("a"), -col("a"))))[:a]) == [7, 8]

    # py-polars: operations/test_top_k.py::test_top_k_by_non_uniq_name_25072
    r = head(sort(ab, col("a"), col("a")), 2)
    @test r[:a] == [1, 2] && r[:b] == [4, 5]

    # py-polars: operations/test_top_k.py::test_top_k_union_null
    ones_ = lazy(DataFrame((; a = [1, 2, 3])))
    nulls = with_columns(ones_, alias(lit(missing), "a"))
    r = collect(bottom_k(concat([innerjoin(ones_, ones_, "a"), nulls]), 5, "a"); engine = :streaming)
    @test isequal(sort(collect(r[:a])), [1, 2, 3, missing, missing])
    @test nonmissingtype(only(Tables.schema(r).types)) == Int64

    # py-polars: operations/test_top_k.py::test_top_k_dyn_pred_pushdown
    q = head(sort(with_columns(lazy(DataFrame((; x = [1], y = [1]))), col("x") * col("x")), "y"), 3)
    plan = explain(q)
    filtered, computed = match(r"FILTER.*dynamic_predicate", plan), match(r"WITH_COLUMNS", plan)
    @test filtered !== nothing && computed !== nothing && filtered.offset > computed.offset
end

@testset "top_k / bottom_k: nulls, sorted input and nested or categorical values" begin
    values_(df, e) = collect(select(df, e)[1])

    # py-polars: operations/test_top_k.py::test_top_k_nulls, ::test_bottom_k_nulls
    for x in (
            [3, missing, 1, 4, missing, 2], ["b", missing, "a", "c"], [true, missing, false],
            [NaN, missing, 1.0, -Inf], [[2], missing, [1]], [Date(2020, 1, 2), missing, Date(2020, 1, 1)],
        )
        for input in (DataFrame((; x)), select(DataFrame((; x)), sort(col("x")))), f in (top_k, bottom_k)
            n, valid = length(x), count(!ismissing, x)
            @test !any(ismissing, values_(input, f(col("x"), valid)))
            @test count(ismissing, values_(input, f(col("x"), n))) == n - valid
            out = values_(input, f(col("x"), 2n))
            @test length(out) == n && all(v -> count(isequal(v), out) == count(isequal(v), x), x)
        end
    end

    # py-polars: operations/test_top_k.py::test_sorted_top_k_20719
    abcd = DataFrame((; a = [1, 5, 9, 10], b = [1, 5, 9, 20]))
    for presort in (false, true), (f, rev, a, b) in [
                (top_k, false, [10, 9], [20, 9]), (bottom_k, true, [10, 9], [20, 9]),
                (top_k, true, [1, 5], [1, 5]), (bottom_k, false, [1, 5], [1, 5]),
            ]
        r = f(sort(abcd, "a"; rev = presort), 2, "a"; rev)
        @test r[:a] == a
        @test r[:b] == b
    end

    # py-polars: operations/test_top_k.py::test_sorted_top_k_duplicates
    dups = DataFrame((; a = [1, 2, 2]))
    for presort in (false, true), (f, rev, expected) in [
                (top_k, false, [2, 2]), (bottom_k, true, [2, 2]), (top_k, true, [1, 2]), (bottom_k, false, [1, 2]),
            ]
        @test f(sort(dups, "a"; rev = presort), 2, "a"; rev)[:a] == expected
    end

    # py-polars: operations/test_top_k.py::test_top_k_df
    for extra in (false, true)
        frame(a) = extra ? DataFrame((; a, b = [1, 2, 3, 4, 5])) : DataFrame((; a))
        full = lazy(frame([3, 4, 1, 2, 5]))
        holes = lazy(frame([1, missing, missing, 4, 5]))
        take(lf) = collect(collect(lf)[:a])
        for presort in (identity, lf -> sort(lf, "a"; stable = true), lf -> sort(lf, "a"; rev = true, stable = true))
            df = presort(full)
            @test take(limit(sort(df, "a"; rev = true), 3)) == take(top_k(df, 3, "a")) == [5, 4, 3]
            @test take(limit(sort(df, "a"), 3)) == take(bottom_k(df, 3, "a")) == [1, 2, 3]
            df = presort(holes)
            @test isequal(take(limit(sort(df, "a"; rev = true, nulls_last = true), 4)), [5, 4, 1, missing])
            @test isequal(take(top_k(df, 4, "a")), [5, 4, 1, missing])
            @test isequal(take(limit(sort(df, "a"; nulls_last = true), 4)), [1, 4, 5, missing])
            @test isequal(take(bottom_k(df, 4, "a")), [1, 4, 5, missing])
            @test isequal(take(limit(sort(df, "a"), 4)), [missing, missing, 1, 4])
            @test isequal(take(limit(sort(df, "a"; rev = true), 4)), [missing, missing, 5, 4])
        end
    end

    # py-polars: operations/test_top_k.py::test_top_k_list_dtype
    lists = DataFrame((; a = [[1, 2], [3, 4], Int[], [0]]))
    @test sort(values_(lists, top_k(col("a"), 2))) == [[1, 2], [3, 4]]
    nested = DataFrame((; a = [[[1, 2], [3]], [[4], Int[]], [[0]]]))
    @test sort(values_(nested, top_k(col("a"), 2)); by = first) == [[[1, 2], [3]], [[4], Int[]]]

    # py-polars: operations/test_top_k.py::test_top_k_sorted_21260
    five = DataFrame((; a = [1, 2, 3, 4, 5]))
    for input in (five, select(five, sort(col("a"))), select(five, sort(col("a"); rev = true)))
        @test values_(input, sort(top_k(col("a"), 3))) == [3, 4, 5]
        @test values_(input, sort(bottom_k(col("a"), 3))) == [1, 2, 3]
    end

    # py-polars: operations/test_top_k.py::test_top_k_bottom_k_categorical_lexical_28344
    cats = select(DataFrame((; c = ["9", "1", "5", "3"])), alias(cast_categorical(col("c")), "c"))
    r = select(cats, top_k(col("c"), 2))
    @test sort(r[:c]) == ["5", "9"]
    @test names(select(r, Selectors.categorical())) == ["c"]
    @test sort(values_(cats, bottom_k(col("c"), 2))) == ["1", "3"]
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
    values = DataFrame((; x = [3, missing, 1, 2]))
    for multithreaded in (true, false)
        r = select(values, sort(col("x"); rev = true, nulls_last = true, multithreaded))
        @test isequal(collect(r["x"]), [3, 2, 1, missing])
    end
end
