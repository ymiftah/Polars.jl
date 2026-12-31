@testset "sort" begin
    df = DataFrame((; letters = ["c", "a", "b", missing, "a"], idx = [1, 2, 3, 4, 5]))

    # ascending, nulls first (the default), stable ties keep original relative order
    s1 = sort(df, col("letters"))
    @test isequal(collect(s1[:letters]), [missing, "a", "a", "b", "c"])
    @test s1[:idx] == [4, 2, 5, 3, 1]  # the two "a" rows (idx 2, 5) keep their relative order

    # stable=false: order among equal sort keys is unspecified
    df3 = DataFrame((; key = [1, 2, 1, 2, 1], val = [10, 20, 30, 40, 50]))
    s_unstable = sort(df3, col("key"); stable = false)
    # All 1's should come before all 2's
    ones_indices = findall(==(1), s_unstable[:key])
    twos_indices = findall(==(2), s_unstable[:key])
    @test isempty(ones_indices) || isempty(twos_indices) || maximum(ones_indices) < minimum(twos_indices)
end

@testset "sort: a wrong-length `rev` raises ArgumentError" begin
    # Validating a user-supplied argument, so a real exception rather than an `@assert` (which
    # the Julia manual is explicit must not be used for this -- assertions may be disabled).
    df = DataFrame((; g = ["a", "b"], v = [1, 2]))

    @test_throws ArgumentError sort(df, col("g"), col("v"); rev = [true])
    @test_throws ArgumentError sort(df, col("g"); rev = [true, false])
    @test_throws ArgumentError sort(lazy(df), col("g"), col("v"); rev = Bool[])

    err = try
        sort(df, col("g"), col("v"); rev = [true])
    catch e
        e
    end
    @test contains(err.msg, "2 expressions")
    @test contains(err.msg, "1 rev")
end

@testset "sort: a non-Bool `rev` vector is converted, not reinterpreted" begin
    # `rev` reaches Rust as a `Ptr{Bool}`; an `Int` or `Any` vector used to be handed over as its
    # raw bytes, so `[0, 1]` read as all-ascending.
    df = DataFrame((; g = [1, 1, 2, 2], v = [1, 2, 3, 4]))
    expected = [2, 1, 4, 3]
    for rev in ([0, 1], Any[false, true], (false, true))
        @test collect(sort(df, col("g"), col("v"); rev)[:v]) == expected
        @test collect(top_k(df, 4, col("g"), col("v"); rev)[:v]) ==
            collect(top_k(df, 4, col("g"), col("v"); rev = [false, true])[:v])
    end
    @test_throws InexactError sort(df, col("g"), col("v"); rev = [0, 2])
end

@testset "top_k / bottom_k (frame-level)" begin
    df = DataFrame((; g = ["a", "b", "a", "b", "a"], v = [3, 1, 5, 2, 4]))

    r_top = top_k(df, 3, col("v"))
    @test size(r_top) == (3, 2)
    @test collect(r_top[:v]) == [5, 4, 3]

    r_bottom = bottom_k(df, 2, col("v"))
    @test collect(r_bottom[:v]) == [1, 2]

    # multi-key `by`, with a per-key `rev` (same convention as `Base.sort` -- see the module note
    # on `top_k` for why `nulls_last` isn't a parameter here, unlike `sort`)
    r_multi = top_k(df, 2, col("g"), col("v"); rev = [false, true])
    @test collect(r_multi[:g]) == ["b", "b"]
    @test collect(r_multi[:v]) == [1, 2]

    # k larger than the row count returns every row rather than erroring
    r_over = top_k(df, 100, col("v"))
    @test size(r_over) == (5, 2)

    # `rev` length is validated the same way `sort` validates it
    @test_throws ArgumentError top_k(df, 2, col("g"), col("v"); rev = [true])
end

@testset "slice gives the rows Julia would, $engine" for engine in (:in_memory, :streaming)
    for n in (0, 7), offset in (-9, -3, 0, 3, 9), len in (0, 2, 9, typemax(Int))
        x = collect(1:n)
        first_row = offset < 0 ? n + offset + 1 : offset + 1
        last_row = min(n, len > n + 20 ? n : first_row + len - 1)
        r = collect(slice(lazy(DataFrame((; x))), offset, len); engine)
        @test names(r) == ["x"]
        @test collect(r[:x]) == x[max(first_row, 1):max(last_row, 0)]
    end

    # when streamed in many parts, polars 0.55 returned everything from the offset on
    path = joinpath(mktempdir(), "f")
    write_ipc(path, DataFrame((; x = 1:300_000)))
    upper = filter(scan_ipc(path), col("x") > 150_000)
    @test collect(collect(slice(upper, -75_000, 2); engine)[:x]) == 225_001:225_002
    @test collect(collect(slice(upper, -100_000, 60_000); engine)[:x]) == 200_001:260_000
    sink_ipc(slice(upper, -75_000, 2), path * "2")
    @test collect(read_ipc(path * "2")[:x]) == 225_001:225_002
end

@testset "sort/top_k/bottom_k accept a vector of columns" begin
    df = DataFrame((; a = [2, 1, 2, 1], b = [1, 2, 3, 4]))

    # A vector of column ids is equivalent to splatting it.
    @test collect(sort(df, [:a, :b])[:b]) == collect(sort(df, :a, :b)[:b])
    @test collect(sort(df, ["a", "b"])[:b]) == [2, 4, 1, 3]
    @test collect(sort(df, [col("a"), col("b")])[:b]) == [2, 4, 1, 3]

    # The per-expression `rev` must line up with the *flattened* count, not the argument count --
    # if it didn't, this would sort by :a only and silently ignore :b.
    @test collect(sort(df, [:a, :b]; rev = [false, true])[:b]) == [4, 2, 3, 1]
    @test_throws ArgumentError sort(df, [:a, :b]; rev = [true])

    # Mixed splat and vector.
    @test collect(sort(df, :a, [:b])[:b]) == [2, 4, 1, 3]

    @test collect(top_k(df, 2, [:b])[:b]) == [4, 3]
    @test collect(bottom_k(df, 2, [:b])[:b]) == [1, 2]
end

# `rev` is upstream's `descending`, and `stable` (true by default) its `maintain_order`.

_sorted(df, column; kw...) = collect(select(df, sort(col(column); kw...))[column])

@testset "sort: expressions, literals and several columns" begin
    # py-polars: operations/test_sort.py::test_sort_by_exprs
    @test sort(DataFrame((; a = [1, 2, -1, -2])), abs(col("a")))[:a] == [1, -1, 2, -2]

    # py-polars: operations/test_sort.py::test_sort_literals
    three = DataFrame((; foo = [1, 2, 3]))
    @test sort(three, lit(Series("s", [3, 2, 1])))[:foo] == [3, 2, 1]
    @test_throws PolarsError sort(three, lit(Series("s", [1, 2])))

    # py-polars: operations/test_sort.py::test_sort_descending
    ab = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    for rev in (true, [true, true])
        r = sort(ab, ["a", "b"]; rev)
        @test r[:a] == [3, 2, 1] && r[:b] == [6, 5, 4]
    end
end

@testset "sort: nulls of a string column" begin
    # py-polars: operations/test_sort.py::test_sort_string_nulls
    strings = DataFrame((; b = ["a", missing, "c", missing, "x", "z", "y", missing]))
    none = [missing, missing, missing]
    for (rev, nulls_last, expected) in [
            (false, false, [none; ["a", "c", "x", "y", "z"]]),
            (true, false, [none; ["z", "y", "x", "c", "a"]]),
            (true, true, [["z", "y", "x", "c", "a"]; none]),
            (false, true, [["a", "c", "x", "y", "z"]; none]),
        ]
        @test isequal(_sorted(strings, "b"; rev, nulls_last), expected)
    end
end

@testset "sort_by: directions and nulls" begin
    by_a(df, by...; kw...) = select(df, sort_by(col("a"), by...; kw...))[:a]

    # py-polars: operations/test_sort.py::test_sort_by
    base = DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 1, 1, 2, 2], c = [2, 3, 1, 2, 1]))
    keys = ["b", "c"]
    @test by_a(base, keys) == [3, 1, 2, 5, 4]
    @test by_a(base, keys; rev = false) == [3, 1, 2, 5, 4]
    @test by_a(base, keys; rev = true) == [4, 5, 2, 1, 3]
    @test by_a(base, keys; rev = [true, false]) == [5, 4, 3, 1, 2]
    @test by_a(base, "b", "c") == [3, 1, 2, 5, 4]
    @test by_a(base, "b"; rev = [false], maintain_order = true) == [1, 2, 3, 4, 5]

    # py-polars: operations/test_sort.py::test_expr_sort_by_nulls_last
    ab = DataFrame((; a = [1, 2, missing, missing, 5], b = [missing, 1, 1, 2, missing]))
    r = select(ab, sort_by(col("*"), "a"; nulls_last = true))
    @test isequal(collect(r[:a]), [1, 2, 5, missing, missing])
    @test isequal(r[:b][1:3], [missing, 1, missing])
    @test sort(r[:b][4:5]) == [1, 2]
    for r in (select(ab, sort_by(col("*"), "a"; nulls_last = false)), select(ab, sort_by(col("*"), "a")))
        @test isequal(collect(r[:a]), [missing, missing, 1, 2, 5])
        @test isequal(r[:b][3:5], [missing, 1, missing])
        @test sort(r[:b][1:2]) == [1, 2]
    end
end

@testset "sort by two keys, with nulls in both" begin
    # -1, 0 or 1, as the first value comes before, with or after the second
    function order_sign(a, b; rev, nulls_last)
        isequal(a, b) && return 0
        ismissing(a) && return nulls_last ? 1 : -1
        ismissing(b) && return nulls_last ? -1 : 1
        return isless(a, b) ⊻ rev ? -1 : 1
    end

    # py-polars: operations/test_row_encoding_sort.py::test_df_sort_parametric
    rows = [(1, "b"), (missing, "a"), (1, missing), (0, "c"), (1, "a")]
    df = DataFrame((; x = first.(rows), y = last.(rows)))
    for rx in (false, true), ry in (false, true), nulls_last in (false, true)
        lt(p, q) = (o = order_sign(p[1], q[1]; rev = rx, nulls_last); o == 0 ? order_sign(p[2], q[2]; rev = ry, nulls_last) == -1 : o == -1)
        r = sort(df, "x", "y"; rev = [rx, ry], nulls_last)
        @test isequal(collect(zip(r[:x], r[:y])), sort(rows; lt))
    end
end

# From py-polars: dataframe `sort`, expression `sort_by`
@testset "nulls_last for each of the columns" begin
    df = DataFrame((; g = ["b", missing, "a", missing], v = [1, missing, missing, 2], i = 1:4))
    order(x) = collect(x["i"])
    @test order(sort(df, "g", "v"; nulls_last = [true, false])) == [3, 1, 2, 4]
    @test order(sort(df, "g", "v"; nulls_last = [false, true])) == [4, 2, 3, 1]
    @test order(sort(df, "g", "v"; nulls_last = true)) == [3, 1, 4, 2]
    @test order(sort(df, "g", "v"; nulls_last = [true, false], rev = [true, false])) == [1, 3, 2, 4]
    @test order(collect(sort(lazy(df), "g", "v"; nulls_last = [true, true]))) == [3, 1, 4, 2]
    @test_throws ArgumentError sort(df, "g", "v"; nulls_last = [true])
    by(; options...) = collect(select(df, sort_by(col("i"), "g", "v"; options...))["i"])
    @test by(nulls_last = [true, false]) == [3, 1, 2, 4]
    @test by(nulls_last = [false, true], descending = [false, true]) == [4, 2, 3, 1]
    @test_throws ArgumentError by(nulls_last = [true, false, true])
end

@testset "sort, top_k and bottom_k are stable only if asked, as in Python" begin
    lf = lazy(DataFrame((; a = [1, 1, 2], b = [1, 2, 3])))
    is_stable(lf) = contains(explain(lf; optimized = false), "maintain_order: true")
    for f in (sort, (lf, by; options...) -> top_k(lf, 2, by; options...), (lf, by; options...) -> bottom_k(lf, 2, by; options...))
        @test !is_stable(f(lf, "a")) && !is_stable(f(lf, "a"; stable = false)) && is_stable(f(lf, "a"; stable = true))
    end
    @test is_stable(sort(lf, "a"; maintain_order = true))
    n = 100_000
    df = DataFrame((; key = [i % 3 for i in 1:n], row = 1:n))
    @test sort(df, "key"; stable = true)["row"] == [3:3:n; 1:3:n; 2:3:n]
    @test sort(df, "key"; maintain_order = true)["row"] == [3:3:n; 1:3:n; 2:3:n]
    @test sort(sort(df, "key"), "key", "row") == sort(df, "key"; stable = true)
end
