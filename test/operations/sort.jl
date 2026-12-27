@testset "sort" begin
    df = DataFrame((; letters = ["c", "a", "b", missing, "a"], idx = [1, 2, 3, 4, 5]))

    # ascending, nulls first (the default), stable ties keep original relative order
    s1 = sort(df, col("letters"))
    @test isequal(collect(s1[:letters]), [missing, "a", "a", "b", "c"])
    @test s1[:idx] == [4, 2, 5, 3, 1]  # the two "a" rows (idx 2, 5) keep their relative order

    # descending: the nulls still come first
    s2 = sort(df, col("letters"); rev = true)
    @test isequal(collect(s2[:letters]), [missing, "c", "b", "a", "a"])

    for rev in (true, false)
        s3 = sort(df, col("letters"); rev, nulls_last = true)
        @test isequal(collect(s3[:letters]), [sort(["c", "a", "b", "a"]; rev); missing])
        # a frame and an expression put them in the same place
        letters(; options...) = collect(select(df, sort(col("letters"); rev, options...))[:letters])
        @test isequal(letters(), collect(sort(df, "letters"; rev)[:letters]))
        @test isequal(letters(; nulls_last = true), collect(s3[:letters]))
    end

    # multi-column sort with a per-column rev vector
    df2 = DataFrame((; g = ["a", "a", "b", "b"], v = [2, 1, 4, 3]))
    s4 = sort(df2, col("g"), col("v"); rev = [false, true])
    @test s4[:g] == ["a", "a", "b", "b"]
    @test s4[:v] == [2, 1, 4, 3]

    # LazyFrame form agrees with the DataFrame form
    s5 = sort(lazy(df), col("letters")) |> collect
    @test isequal(collect(s5[:letters]), collect(s1[:letters]))

    # stable=false: order among equal sort keys is unspecified
    df3 = DataFrame((; key = [1, 2, 1, 2, 1], val = [10, 20, 30, 40, 50]))
    s_unstable = sort(df3, col("key"); stable = false)
    sorted_vals = s_unstable[:val]
    # All 1's should come before all 2's
    ones_indices = findall(==(1), s_unstable[:key])
    twos_indices = findall(==(2), s_unstable[:key])
    @test isempty(ones_indices) || isempty(twos_indices) || maximum(ones_indices) < minimum(twos_indices)
end

@testset "sort by expression" begin
    df = DataFrame(
        (;
            x = [3, 1, 2],
            y = [30, 10, 20],
        )
    )

    # Sort by computed expression (x * 2)
    s_expr = sort(df, col("x") * 2)
    @test s_expr[:x] == [1, 2, 3]

    # Sort by string length expression
    df_str = DataFrame((; s = ["apple", "pie", "banana"], val = [1, 2, 3]))
    s_len = sort(df_str, Strings.len_chars(col("s")))
    @test s_len[:s] == ["pie", "apple", "banana"]  # lengths: 3, 5, 6
end

@testset "multi-column sort with nulls_last" begin
    df = DataFrame(
        (;
            g = ["a", "a", "b", "b"],
            v = [2, missing, 1, missing],
        )
    )

    # Sort by g ascending, then v ascending with nulls_last=true
    s_nulls_last = sort(df, col("g"), col("v"); nulls_last = true)
    @test s_nulls_last[:g] == ["a", "a", "b", "b"]
    # For group "a": [2, missing] → 2 comes first, missing last
    # For group "b": [1, missing] → 1 comes first, missing last
    @test s_nulls_last[:v][1] == 2
    @test ismissing(s_nulls_last[:v][2])
    @test s_nulls_last[:v][3] == 1
    @test ismissing(s_nulls_last[:v][4])

    # Sort with nulls_last=false
    s_nulls_first = sort(df, col("g"), col("v"); nulls_last = false)
    # For each group, nulls should come first: [missing, 2, missing, 1]
    @test ismissing(s_nulls_first[:v][1])
    @test s_nulls_first[:v][2] == 2
    @test ismissing(s_nulls_first[:v][3])
    @test s_nulls_first[:v][4] == 1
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
    @test err isa ArgumentError
    @test contains(err.msg, "2 expressions")
    @test contains(err.msg, "1 rev")

    # a scalar `rev` is broadcast over every expression and stays valid
    @test names(sort(df, col("g"), col("v"); rev = true)) == ["g", "v"]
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

    # LazyFrame form agrees
    r_lazy = top_k(lazy(df), 3, col("v")) |> collect
    @test isequal(collect(r_lazy[:v]), collect(r_top[:v]))

    # `rev` length is validated the same way `sort` validates it
    @test_throws ArgumentError top_k(df, 2, col("g"), col("v"); rev = [true])

    # distinct from the `Expr`-level `top_k`/`bottom_k` (top/bottom *values* of one column, not
    # whole rows)
    r_expr = select(df, alias(top_k(col("v"), lit(3)), "v"))
    @test Set(collect(r_expr[:v])) == Set([5, 4, 3])
end

@testset "slice (frame-level)" begin
    df = DataFrame((; x = collect(1:10)))

    r = slice(df, 2, 3)
    @test collect(r[:x]) == [3, 4, 5]

    # negative offset counts from the end
    r_neg = slice(df, -3, 2)
    @test collect(r_neg[:x]) == [8, 9]

    # a zero-length slice is a valid, empty result rather than an error
    r_zero = slice(df, 0, 0)
    @test size(r_zero) == (0, 1)

    # a length longer than what's available is clamped, not an error
    r_over = slice(df, 8, 100)
    @test collect(r_over[:x]) == [9, 10]

    # LazyFrame form agrees
    r_lazy = slice(lazy(df), 2, 3) |> collect
    @test isequal(collect(r_lazy[:x]), collect(r[:x]))

    # distinct from the `Expr`-level `slice` (slices one expression's own result, not the frame's
    # rows)
    r_expr = select(df, alias(slice(col("x"), 2, 3), "x"))
    @test collect(r_expr[:x]) == [3, 4, 5]
end

@testset "slice gives the rows Julia would, $engine" for engine in (:in_memory, :streaming)
    for n in (0, 1, 7, 100), offset in -9:9, len in (0, 1, 2, 5, 9, 200, typemax(Int))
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

@testset "sort: dates, expressions, literals and several columns" begin
    # py-polars: operations/test_sort.py::test_sort_dates_multiples
    stamps = DateTime(2021, 1, 1) .+ Day.([0, 0, 1, 1, 2])
    df = DataFrame((; date = stamps, values = [5, 4, 3, 2, 1]))
    @test sort(df, ["date", "values"])[:values] == [4, 5, 2, 3, 1]
    @test sort(with_columns(df, cast(col("date"), Date)), ["date", "values"])[:values] == [4, 5, 2, 3, 1]

    # py-polars: operations/test_sort.py::test_sort_by_exprs
    @test sort(DataFrame((; a = [1, 2, -1, -2])), abs(col("a")))[:a] == [1, -1, 2, -2]

    # py-polars: operations/test_sort.py::test_sort_type_coercion_6892
    r = collect(sort(lazy(DataFrame((; a = [2, 1], b = [2, 3]))), fld(col("a"), 2)))
    @test r[:a] == [1, 2]
    @test r[:b] == [3, 2]

    # py-polars: operations/test_sort.py::test_sort_args
    args = DataFrame((; a = [1, 2, missing], b = [6.0, 5.0, 4.0], c = ["a", "c", "b"]))
    for r in (sort(args, "a"), sort(args, ["a", "b"]), sort(args, "a", "b"))
        @test isequal(collect(r[:a]), [missing, 1, 2])
        @test r[:b] == [4.0, 6.0, 5.0]
        @test r[:c] == ["b", "a", "c"]
    end
    r = sort(args, "a"; nulls_last = true)
    @test isequal(collect(r[:a]), [1, 2, missing]) && r[:b] == [6.0, 5.0, 4.0] && r[:c] == ["a", "c", "b"]

    # py-polars: operations/test_sort.py::test_sort_top_k_fast_path
    r = collect(head(sort(lazy(args), "b"), 3))
    @test isequal(collect(r[:a]), [missing, 2, 1])
    @test r[:b] == [4.0, 5.0, 6.0]
    @test r[:c] == ["b", "c", "a"]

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
    @test_throws ArgumentError sort(ab, ["a", "b"]; rev = [true])

    # py-polars: operations/test_sort.py::test_sort_multicolum_null
    @test size(sort(DataFrame((; a = [1], b = [missing])), ["a", "b"])) == (1, 2)

    # py-polars: operations/test_sort.py::test_sort_nested_multi_column
    r = sort(DataFrame((; a = [0, 0], b = [[2], [1]])), ["a", "b"])
    @test r[:a] == [0, 0]
    @test collect(r[:b]) == [[1], [2]]

    # py-polars: operations/test_sort.py::test_sort_row_fmt
    strs = [isodd(i) ? "s$(i % 7)" : "t$(i % 5)" for i in 1:200]
    vals = [(37i) % 101 for i in 1:200]
    for rev in (true, false)
        r = sort(DataFrame((; strs, vals)), ["strs", "vals"]; nulls_last = true, rev)
        @test collect(zip(r[:strs], r[:vals])) == sort(collect(zip(strs, vals)); rev)
    end
end

@testset "sort: nulls and NaN, whatever order the input is in" begin
    # py-polars: operations/test_sort.py::test_sort_nans_3740
    nans = DataFrame((; key = [1, 2, 3, 4, 5], val = [0.0, missing, NaN, -Inf, Inf]))
    for df in (nans, sort(nans, "val"), sort(nans, "val"; rev = true))
        @test sort(df, "val")[:key] == [2, 4, 1, 5, 3]
    end

    # py-polars: operations/test_sort.py::test_sort_by_exps_nulls_last
    indexed = with_row_index(DataFrame((; a = [1, 3, -2, missing, 1])))
    for df in (indexed, sort(indexed, "a"), sort(indexed, "a"; rev = true))
        r = sort(df, col("a") * col("a"); nulls_last = true)
        @test r[:index] == [0, 4, 2, 1, 3]
        @test isequal(collect(r[:a]), [1, 1, -2, 3, missing])
    end

    # py-polars: operations/test_sort.py::test_sort_with_null_12139
    df = DataFrame((; bool = [true, false, missing, true, false], float = [1.0, 2.0, 3.0, 4.0, 5.0]))
    presorted = [sort(df, "bool"; rev, nulls_last) for rev in (false, true) for nulls_last in (true, false)]
    for input in [df; presorted], (rev, nulls_last, bools, floats) in [
                (false, false, [missing, false, false, true, true], [3.0, 2.0, 5.0, 1.0, 4.0]),
                (false, true, [false, false, true, true, missing], [2.0, 5.0, 1.0, 4.0, 3.0]),
                (true, true, [true, true, false, false, missing], [1.0, 4.0, 2.0, 5.0, 3.0]),
                (true, false, [missing, true, true, false, false], [3.0, 1.0, 4.0, 2.0, 5.0]),
            ]
        r = sort(input, "bool"; rev, nulls_last, stable = true)
        @test isequal(collect(r[:bool]), bools)
        @test r[:float] == floats
    end

    # py-polars: operations/test_sort.py::test_sort_with_null_12272
    product = select(DataFrame((; a = [1.0, 1.0, 1.0], b = [2.0, -1.0, missing])), alias(col("a") * col("b"), "product"))
    @test isequal(collect(sort(product, "product")[:product]), [missing, -1.0, 2.0])

    # py-polars: operations/test_sort.py::test_sort_series_nulls_last
    for (input, expected) in [
            ([1, missing, 3], [1, 3, missing]),
            ([Date(2024, 1, 1), missing, Date(2024, 1, 3)], [Date(2024, 1, 1), Date(2024, 1, 3), missing]),
            (["a", missing, "c"], ["a", "c", missing]),
        ]
        @test isequal(_sorted(DataFrame((; a = input)), "a"; nulls_last = true), expected)
    end

    # py-polars: operations/test_sort.py::test_sort_descending_nulls_last
    xy = DataFrame((; x = [1, 3, missing, 2, missing], y = [1, 3, 0, 2, 0]))
    inputs = [xy; [sort(xy, "x"; rev, nulls_last) for rev in (false, true) for nulls_last in (true, false)]]
    for input in inputs, rev in (true, false), nulls_last in (true, false)
        present = sort([1, 2, 3]; rev)
        x = nulls_last ? [present; missing; missing] : [missing; missing; present]
        y = nulls_last ? [present; 0; 0] : [0; 0; present]
        for keys in (["x"], ["x", "y"])
            r = sort(input, keys; rev, nulls_last)
            @test isequal(collect(r[:x]), x)
            @test r[:y] == y
        end
    end

    # py-polars: operations/test_sort.py::test_sort_nan_1942
    out = _sorted(DataFrame((; a = fill(NaN, 2^13))), "a")
    @test length(out) == 2^13 && all(isnan, out)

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

    # py-polars: operations/test_sort.py::test_sort_bool_nulls_last
    @test _sorted(DataFrame((; a = [false])), "a"; nulls_last = true) == [false]
    bools = DataFrame((; a = [missing, true, false]))
    words = DataFrame((; a = [missing, "b", "a"]))
    cats = select(words, alias(cast_categorical(col("a")), "a"))
    # py-polars: operations/test_sort.py::test_sort_cat_nulls_last
    one = select(DataFrame((; a = ["a"])), alias(cast_categorical(col("a")), "a"))
    @test _sorted(one, "a"; nulls_last = true) == ["a"]
    for (df, lo, hi) in [(bools, false, true), (cats, "a", "b")]
        for (nulls_last, rev, expected) in [
                (true, false, [lo, hi, missing]), (false, false, [missing, lo, hi]),
                (true, true, [hi, lo, missing]), (false, true, [missing, hi, lo]),
            ]
            @test isequal(_sorted(df, "a"; nulls_last, rev), expected)
        end
    end

    # py-polars: operations/test_sort.py::test_sort_maintain_order_all_nulls_27514
    nulls = with_row_index(select(DataFrame((; a = fill(missing, 4))), cast(col("a"), Int32)))
    for rev in (false, true), nulls_last in (false, true)
        r = collect(sort(lazy(nulls), "a"; rev, nulls_last, stable = true))
        @test r[:index] == 0:3
        @test all(ismissing, collect(r[:a]))
    end
end

@testset "sort: already sorted input, joins and limits" begin
    # py-polars: operations/test_sort.py::test_series_sort_idempotent
    # py-polars: operations/test_sort.py::test_df_sort_idempotent
    frame = DataFrame(
        (;
            i = [3, missing, 1, 3, 2], f = [NaN, 1.0, missing, -Inf, 1.0], s = ["b", "a", "", missing, "a"],
            b = [true, missing, false, true, false], l = [[2], [1, 2], missing, Int[], [1]],
        )
    )
    for name in names(frame)
        once = select(frame, sort(col(name)))
        @test size(once, 1) == 5
        @test isequal(collect(select(once, sort(col(name)))[name]), collect(once[name]))
    end
    once = sort(frame, names(frame))
    twice = sort(once, names(frame))
    @test size(once) == size(frame)
    @test all(name -> isequal(collect(once[name]), collect(twice[name])), names(frame))

    # py-polars: operations/test_sort.py::test_sorted_join_and_dtypes
    for T in (Int8, Int16, Int32, Int64)
        a = with_row_index(sort(DataFrame((; a = T[-5, -2, 3, 3, 9, 10])), "a"))
        b = sort(DataFrame((; a = T[-2, -3, 3, 10])), "a")
        r = sort(innerjoin(a, b, "a"), "index")
        @test r[:index] == [1, 2, 3, 5]
        @test r[:a] == T[-2, 3, 3, 10]
        @test Tables.schema(r).types == (UInt32, T)
        r = sort(leftjoin(a, b, "a"), "index")
        @test r[:index] == 0:5
        @test r[:a] == T[-5, -2, 3, 3, 9, 10]
        @test Tables.schema(r).types == (UInt32, T)
    end

    # py-polars: operations/test_sort.py::test_sorted_fast_paths
    s = select(DataFrame((; a = [1, 2, 3])), sort(col("a")))
    @test _sorted(s, "a"; rev = true) == [3, 2, 1]
    @test _sorted(s, "a") == [1, 2, 3]
    s = select(DataFrame((; a = [missing, 1, 2, 3])), sort(col("a")))
    rev_ = select(s, sort(col("a"); rev = true))
    @test isequal(collect(rev_[:a]), [missing, 3, 2, 1])
    @test isequal(_sorted(rev_, "a"; rev = true), [missing, 3, 2, 1])
    @test isequal(_sorted(rev_, "a"), [missing, 1, 2, 3])

    # py-polars: operations/test_sort.py::test_sort_slice_fast_path_5245
    lf = lazy(DataFrame((; foo = ["f", "c", "b", "a"], bar = [1, 2, 3, 4])))
    for input in (lf, sort(lf, "foo"), sort(lf, "foo"; rev = true))
        @test collect(select(limit(sort(input, "foo"), 1), col("foo")))[:foo] == ["a"]
    end

    # py-polars: operations/test_sort.py::test_limit_larger_than_sort
    one = lazy(DataFrame((; a = [1])))
    for input in (one, sort(one, "a"), sort(one, "a"; rev = true))
        @test collect(limit(sort(input, "a"), 30))[:a] == [1]
    end

    # py-polars: operations/test_sort.py::test_sort_chunked_no_nulls
    half = DataFrame((; values = [3.0, 2.0]))
    chunked = concat([half, half])
    for (input, expected) in [
            (chunked, [1, 3, 0, 2]), (sort(chunked, "values"), [0, 1, 2, 3]),
            (sort(chunked, "values"; rev = true), [2, 3, 0, 1]),
        ]
        @test with_columns(input, arg_sort(col("values")))[:values] == expected
    end

    # py-polars: operations/test_sort.py::test_sorted_slice_after_function_20712
    q = with_columns(lazy(DataFrame((; a = fill("A", 10)))), alias(Strings.extract(col("a"), "(.*)", 1), "b"))
    r = collect(head(sort(q, "b"), 2))
    @test r[:a] == ["A", "A"]
    @test r[:b] == ["A", "A"]

    # py-polars: operations/test_sort.py::test_sorted_join_query_5406
    times = ["08:00", "08:00", "08:01", "07:59", "08:02", "08:02"]
    df = DataFrame((; Datetime = DateTime.("2022-11-02T" .* times), Group = ["A", "A", "A", "B", "B", "B"], Value = [1, 2, 1, 1, 2, 1]))
    df1 = sort(with_row_index(df, "RowId"), ["Datetime", "RowId"])
    best = collect(agg(group_by(lazy(df1), "Datetime", "Group"), first(sort_by(col("*"), "Value"; rev = true))))
    out = leftjoin(df1, sort(best, ["Datetime", "RowId"]), "RowId")
    @test isequal(sort(collect(out[:Value_right])), [1, 1, 2, 2, missing, missing])

    # py-polars: operations/test_sort.py::test_sort_maintain_order_nested_keys_28586
    k = [i % 2 for i in 0:99]
    nested = DataFrame((; k, r = collect(0:99)))
    for key in (concat_list([col("k")]), Lists.to_array(concat_list([col("k"), lit(0)]), 2), as_struct([col("k")]))
        df = select(nested, alias(key, "key"), col("r"))
        @test select(sort(df, "key"; stable = true), col("r"))[:r] == select(sort(df, ["key", "r"]), col("r"))[:r] ==
            [0:2:98; 1:2:99]
    end

    # py-polars: operations/test_sort.py::test_sort_scalar_broadcast_in_memory_28387
    r = collect(select(lazy(DataFrame((; a = [1, 2, 3]))), col("a"), alias(sort(lit(9)), "s")))
    @test r[:a] == [1, 2, 3]
    @test r[:s] == [9, 9, 9]
end

@testset "sort_by: directions, nulls, structs and logical types" begin
    by_a(df, by...; kw...) = select(df, sort_by(col("a"), by...; kw...))[:a]

    # py-polars: operations/test_sort.py::test_sort_by
    base = DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 1, 1, 2, 2], c = [2, 3, 1, 2, 1]))
    for (df, last_) in [
            (base, [1, 2, 3, 4, 5]), (sort(base, "b"; rev = true), [1, 2, 3, 4, 5]),
            (sort(base, "b", "c"), [3, 1, 2, 5, 4]),
        ]
        for keys in (["b", "c"], [col("b"), "c"])
            @test by_a(df, keys) == [3, 1, 2, 5, 4]
            @test by_a(df, keys; rev = false) == [3, 1, 2, 5, 4]
            @test by_a(df, keys; rev = true) == [4, 5, 2, 1, 3]
            @test by_a(df, keys; rev = [true, false]) == [5, 4, 3, 1, 2]
        end
        @test by_a(df, "b", "c") == [3, 1, 2, 5, 4]
        @test by_a(df, "b"; rev = [false], maintain_order = true) == last_
    end

    # py-polars: operations/test_sort.py::test_expr_sort_by_nulls_last
    ab = DataFrame((; a = [1, 2, missing, missing, 5], b = [missing, 1, 1, 2, missing]))
    for df in (
            ab, sort(ab, "a"), sort(ab, "a"; rev = true), sort(ab, "a"; nulls_last = true),
        )
        r = select(df, sort_by(col("*"), "a"; nulls_last = true))
        @test isequal(collect(r[:a]), [1, 2, 5, missing, missing])
        @test isequal(r[:b][1:3], [missing, 1, missing])
        @test sort(r[:b][4:5]) == [1, 2]
        for r in (select(df, sort_by(col("*"), "a"; nulls_last = false)), select(df, sort_by(col("*"), "a")))
            @test isequal(collect(r[:a]), [missing, missing, 1, 2, 5])
            @test isequal(r[:b][3:5], [missing, 1, missing])
            @test sort(r[:b][1:2]) == [1, 2]
        end
    end

    # py-polars: operations/test_sort.py::test_sort_by_logical
    dates = DataFrame(
        (;
            start = [Date(2020, 5, 6), Date(2020, 5, 13), Date(2020, 5, 10)],
            stop = [Date(2020, 12, 31), Date(2020, 12, 31), Date(2021, 1, 1)],
            num = [0, 1, 2],
        )
    )
    @test select(dates, sort_by(col("num"), "start", "stop"))[:num] == [0, 2, 1]
    named = DataFrame(
        (;
            dt1 = Date.(2022, [2, 3, 4], 1), dt2 = Date.(2022, [2, 3, 4], 2),
            name = ["a", "b", "a"], num = [3, 4, 1],
        )
    )
    r = sort(collect(agg(group_by(lazy(named), "name"), sort_by(col("num"), "dt1", "dt2"))), "name")
    @test r[:name] == ["a", "b"]
    @test collect(r[:num]) == [[3, 1], [4]]

    # py-polars: operations/test_sort.py::test_sort_by_struct
    st = with_row_index(select(DataFrame((; a = [300, 20, 55])), alias(as_struct([col("a")]), "st")))
    for df in (st, sort(st, "st"), sort(st, "st"; rev = true))
        r = sort(df, "st")
        @test r[:index] == [1, 2, 0]
        @test collect(r[:st]) == [(; a = 20), (; a = 55), (; a = 300)]
    end

    # py-polars: operations/test_sort.py::test_sort_by_descending
    two = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    for rev in (true, [true, true])
        @test by_a(two, ["a", "b"]; rev) == [3, 2, 1]
    end
    @test_throws ArgumentError by_a(two, ["a", "b"]; rev = [true])

    # py-polars: operations/test_sort.py::test_sort_by_in_over_5499
    groups = DataFrame((; group = [1, 1, 1, 2, 2, 2], idx = collect(0:5), a = [1, 3, 2, 3, 1, 2]))
    r = select(
        groups,
        alias(over(sort_by(col("idx"), "a"), "group"), "sorted_1"),
        alias(over(sort_by(shift(col("idx"), 1), "a"), "group"), "sorted_2"),
    )
    @test r[:sorted_1] == [0, 2, 1, 4, 5, 3]
    @test isequal(collect(r[:sorted_2]), [missing, 1, 0, 3, 4, missing])

    # py-polars: operations/test_sort.py::test_sort_by_11653
    w = DataFrame((; id = [0, 0, 0, 0, 0, 1], weights = ones(6), other = [0.8, 0.4, 0.5, 0.6, 0.7, 0.8]))
    share = sum(sort_by(col("weights") / sum(col("weights")), "other"))
    r = sort(collect(agg(group_by(lazy(w), "id"), alias(share, "sort_by"))), "id")
    @test r[:id] == [0, 1]
    @test r[:sort_by] == [1.0, 1.0]

    # py-polars: operations/test_sort.py::test_sort_by_nulls_last_agg_map_batches
    g = DataFrame((; g = ["a", "a", "a", "b", "b", "b"], val = [10, 20, 30, 40, 50, 60], order = [missing, 2.0, 1.0, 3.0, missing, 1.0]))
    mapped = map_batches(identity, col("val"); return_type = Int64)
    for (nulls_last, expected) in [(true, [[30, 20, 10], [60, 40, 50]]), (false, [[10, 30, 20], [50, 60, 40]])]
        r = collect(agg(group_by(lazy(g), "g"; maintain_order = true), sort_by(mapped, "order"; nulls_last)))
        @test collect(r[:val]) == expected
    end

    # py-polars: operations/test_sort.py::test_sort_by_empty_list_eval_25433
    lists = DataFrame((; a = [[2, 1, 3], Int[]]))
    r = select(lists, Lists.apply(col("a"), sort_by(element(), element())))
    @test collect(r[:a]) == [[1, 2, 3], Int[]]

    # py-polars: operations/test_sort.py::test_sort_by_multiple_length_mismatch_27759
    m = DataFrame((; a = [0, 0], b = ["foo", "blah"], c = [false, true], d = [0, 0], e = [0, 0]))
    @test_throws PolarsError collect(agg(group_by(lazy(m), "a"), sort_by(filter(col("b"), col("c")), "d", "e")))
end

@testset "arg_sort, and arg_sort_by as a sorted row index" begin
    # upstream's `arg_sort_by(by...)` is the row numbers sorted by `by`
    arg_sort_by(by...; kw...) = sort_by(int_range(0, len()), by...; maintain_order = true, kw...)

    # py-polars: operations/test_sort.py::test_arg_sort_nulls
    values = DataFrame((; a = [1.0, 2.0, 3.0, missing, missing]))
    for (input, last_, first_) in [
            (values, [0, 1, 2, 3, 4], [3, 4, 0, 1, 2]),
            (select(values, sort(col("a"); nulls_last = true)), [0, 1, 2, 3, 4], [3, 4, 0, 1, 2]),
            (select(values, sort(col("a"))), [2, 3, 4, 0, 1], [0, 1, 2, 3, 4]),
        ]
        @test select(input, arg_sort(col("a"); nulls_last = true))[:a] == last_
        @test select(input, arg_sort(col("a"); nulls_last = false))[:a] == first_
        @test isequal(collect(sort(input, "a"; nulls_last = false)[:a]), [missing, missing, 1.0, 2.0, 3.0])
        @test isequal(collect(sort(input, "a"; nulls_last = true)[:a]), [1.0, 2.0, 3.0, missing, missing])
    end

    # py-polars: operations/test_sort.py::test_arg_sort_by_nulls
    z = [0, 2, 1, 3, 4]
    df = DataFrame((; x = fill(missing, 5), y = fill(missing, 5), z))
    @test select(df, alias(arg_sort_by("x", "y", "z"), "x"))[:x] == z

    # py-polars: operations/test_sort.py::test_expr_arg_sort_nulls_last
    abc = DataFrame((; a = [1, 2, missing, missing, 5], b = [1, 2, missing, 1, missing], c = [2, 3, 1, 2, 1]))
    for (nulls_last, expected) in [(true, [0, 1, 4, 3, 2]), (false, [2, 3, 0, 1, 4])]
        @test select(abc, alias(arg_sort_by("a", "b"; nulls_last), "i"))[:i] == expected
    end

    # py-polars: operations/test_sort.py::test_arg_sort_window_functions
    ages = DataFrame((; Id = [1, 1, 2, 2, 3, 3], Age = [1, 2, 3, 4, 5, 6]))
    for df in (ages, sort(ages, "Id"), sort(ages, "Id"; rev = true))
        r = select(df, alias(over(arg_sort(col("Age")), "Id"), "arg_sort"), alias(over(arg_sort_by("Age"), "Id"), "arg_sort_by"))
        @test r[:arg_sort] == r[:arg_sort_by] == [0, 1, 0, 1, 0, 1]
    end

    # py-polars: operations/test_sort.py::test_arg_sort_by_descending
    two = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    for rev in (true, [true, true])
        @test select(two, alias(arg_sort_by("a", "b"; rev), "a"))[:a] == [2, 1, 0]
    end
    @test_throws ArgumentError arg_sort_by("a", "b"; rev = [true])

    # py-polars: operations/test_sort.py::test_sort_by_unequal_lengths_7207
    @test select(DataFrame((; a = [0, 1, 1, 0])), alias(arg_sort_by("a", lit(1)), "a"))[:a] == [0, 3, 1, 2]

    # py-polars: operations/test_sort.py::test_arg_sort_struct
    s = DataFrame((; a = [100, 300, 100, 200, 200, 100, 300, 200, 400, 400], b = [5, 5, 6, 7, 8, 1, 1, 2, 2, 3]))
    @test select(s, arg_sort(as_struct([col("a"), col("b")])))[:a] == [5, 0, 2, 7, 3, 4, 6, 1, 8, 9]

    # py-polars: operations/test_sort.py::test_arg_sort_rank_nans
    nan = DataFrame((; val = [1.0, NaN]))
    for df in (nan, sort(nan, "val"))
        r = select(df, alias(rank(col("val"); method = :average), "rank"), alias(arg_sort(col("val")), "arg_sort"))
        @test r[:rank] == [1.0, 2.0]
        @test r[:arg_sort] == [0, 1]
    end

    # py-polars: operations/test_sort.py::test_sorted_arg_sort_fast_paths
    plain = DataFrame((; Idx = collect(0:6), Val = collect(0:6)))
    holes = DataFrame((; Idx = collect(0:6), Val = [0, 1, missing, 3, missing, 5, 6]))
    for (df, expected) in [
            (plain, ([[0, 1, 2, 3, 4, 5, 6]], [[6, 5, 4, 3, 2, 1, 0]], [[0, 1, 2, 3, 4, 5, 6]], [[6, 5, 4, 3, 2, 1, 0]])),
            (
                holes, (
                    [[0, 1, 3, 5, 6, 2, 4], [0, 1, 3, 5, 6, 4, 2]], [[6, 5, 3, 1, 0, 2, 4], [6, 5, 3, 1, 0, 4, 2]],
                    [[2, 4, 0, 1, 3, 5, 6], [4, 2, 0, 1, 3, 5, 6]], [[2, 4, 6, 5, 3, 1, 0], [4, 2, 6, 5, 3, 1, 0]],
                ),
            ),
        ]
        ways = [(false, true), (true, true), (false, false), (true, false)]
        for (presort_rev, presort_last) in ways
            input = sort(df, "Val"; rev = presort_rev, nulls_last = presort_last)
            for ((rev, nulls_last), allowed) in zip(ways, expected)
                @test collect(sort(input, "Val"; rev, nulls_last)[:Idx]) in allowed
                order = arg_sort(col("Val"); descending = rev, nulls_last)
                @test collect(select(input, gather(col("Idx"), order))[:Idx]) in allowed
            end
        end
    end
end

@testset "sort within groups and after reverse" begin
    # py-polars: operations/test_sort.py::test_sort_aggregation_fast_paths
    df = DataFrame(
        (;
            a = [missing, 3, 2, 1], b = [3, 2, 1, missing], c = [3, missing, missing, missing],
            e = [missing, missing, missing, 1], f = [1, 2, 5, 1],
        )
    )
    maxima, minima = [3, 3, 3, 1, 5], [1, 1, 3, 1, 1]
    for rev in (true, false), nulls_last in (true, false)
        ordered = sort(col("*"); rev, nulls_last)
        r = select(df, suffix(max(ordered), "_max"), suffix(min(ordered), "_min"))
        @test names(r) == [string.(names(df), "_max"); string.(names(df), "_min")]
        @test [only(r[n]) for n in names(r)] == [maxima; minima]
    end

    # py-polars: operations/test_sort.py::test_explicit_list_agg_sort_in_group_by
    g = DataFrame((; A = ["a", "a", "a", "b", "b", "a"], B = [1, 2, 3, 4, 5, 6]))
    r = sort(collect(agg(group_by(lazy(g), "A"), sort(col("B"); rev = true))), "A")
    @test r[:A] == ["a", "b"]
    @test collect(r[:B]) == [[6, 3, 2, 1], [5, 4]]

    # py-polars: operations/test_sort.py::test_sort_into_function_into_dynamic_groupby_20715
    stamps = collect(DateTime(2025, 1, 13, 0, 1):Minute(64):DateTime(2025, 1, 17))
    df = DataFrame((; time = reverse(string.(stamps, ".000")), val = collect(0:89), cat = repeat(0:1, 45)))
    lf = with_columns(lazy(df), alias(Strings.to_datetime(col("time"); format = "%Y-%m-%dT%H:%M:%S%.f", strict = false), "time2"))
    windows = group_by_dynamic(sort(lf, "time2"), "time2", ["cat"]; every = "1m")
    @test size(collect(sort(agg(windows, sum(col("val"))), "time2"))) == (90, 3)

    # py-polars: operations/test_sort.py::test_sort_by_dynamic_24057
    w = DataFrame((; time = [0, 6, 12], val = [1, 2, 3], by = [8, 6, 7]))
    rows = int_range(0, len())
    for (expr, expected) in [
            (sort_by(col("val"), "by"), [[2, 1], [2, 3], [3]]),
            (sort_by(rows, "by"), [[1, 0], [0, 1], [0]]),
            (sort_by(col("val"), rows), [[1, 2], [2, 3], [3]]),
            (sort_by(rows, rows), [[0, 1], [0, 1], [0]]),
            (sort_by(first(col("val")), first(col("by"))), [1, 2, 3]),
            (sort_by(cast(lit(7), Int64), lit(3)), [7, 7, 7]),
        ]
        q = agg(group_by_dynamic(lazy(w), "time"; every = "5i", period = "10i"), alias(expr, "sorted"))
        r = collect(q)
        @test r[:time] == [0, 5, 10]
        @test collect(r[:sorted]) == expected
    end

    # py-polars: operations/test_sort.py::test_sort_reverse_head_returns_top_values_not_nulls_27917
    x = DataFrame((; x = [10, missing, 30, 20, missing, 40]))
    @test select(x, head(reverse(sort(col("x"))), 3))[:x] == [40, 30, 20]

    # py-polars: operations/test_sort.py::test_sort_reverse_preserves_null_placement_27917
    for rev in (false, true), nulls_last in (false, true)
        ascending = rev ? [40, 30, 20, 10] : [10, 20, 30, 40]
        sorted = nulls_last ? [ascending; missing; missing] : [missing; missing; ascending]
        r = collect(select(lazy(x), reverse(sort(col("x"); rev, nulls_last))))
        @test isequal(collect(r[:x]), reverse(sorted))
    end

    # py-polars: operations/test_sort.py::test_sort_by_reverse_preserves_null_placement_27917
    v = DataFrame((; v = [10, 20, 30, 40, 50], a = [1, 1, 2, 2, 1], b = [missing, 2, missing, 3, 1]))
    b_key = (10 => missing, 20 => 2, 30 => missing, 40 => 3, 50 => 1)
    a_key = Dict(10 => 1, 20 => 1, 30 => 2, 40 => 2, 50 => 1)
    b_key = Dict(b_key)
    for ra in (false, true), rb in (false, true), nulls_last in (false, true)
        rank_b(i) = ismissing(b_key[i]) ? (nulls_last ? 100 : -100) : (rb ? -b_key[i] : b_key[i])
        order = sort([10, 20, 30, 40, 50]; by = i -> (ra ? -a_key[i] : a_key[i], rank_b(i)))
        r = collect(select(lazy(v), reverse(sort_by(col("v"), "a", "b"; rev = [ra, rb], nulls_last))))
        @test r[:v] == reverse(order)
    end

    # py-polars: operations/test_sort.py::test_sort_by_reverse_preserves_tie_order_with_maintain_order_28386
    ties = DataFrame((; k = [1, 1, 1], v = [10, 20, 30]))
    for rev in (false, true)
        r = collect(select(lazy(ties), reverse(sort_by(col("v"), "k"; rev, maintain_order = true))))
        @test r[:v] == [30, 20, 10]
    end
end

@testset "sort order of every dtype, alone and as a second key" begin
    # upstream's `elem_order_sign`: nulls inside a list or struct go last exactly when descending
    function order_sign(a, b; rev, nulls_last)
        ismissing(a) && ismissing(b) && return 0
        ismissing(a) && return nulls_last ? 1 : -1
        ismissing(b) && return nulls_last ? -1 : 1
        if a isa Union{AbstractVector, NamedTuple}
            for (x, y) in zip(values(a), values(b))
                o = order_sign(x, y; rev, nulls_last = rev)
                o == 0 || return o
            end
            length(a) == length(b) && return 0
            return (length(a) < length(b)) ⊻ rev ? -1 : 1
        end
        isequal(a, b) && return 0
        return isless(a, b) ⊻ rev ? -1 : 1
    end
    # sorts the two rows `lhs, rhs` both ways: on their own, and after a constant first key
    function check(column, lhs, rhs, make = identity)
        df = select(DataFrame((; v = column, i = [1, 2], k = [0, 0])), alias(make(col("v")), "v"), col("i"), col("k"))
        for rev in (false, true), nulls_last in (false, true)
            expected = order_sign(lhs, rhs; rev, nulls_last) == 1 ? [2, 1] : [1, 2]
            @test select(sort(df, "v"; rev, nulls_last), col("i"))[:i] == expected
            @test select(sort(df, "k", "v"; rev = [false, rev], nulls_last), col("i"))[:i] == expected
        end
    end
    pairs_(lhs, rhs, T, make = identity) =
        foreach((a, b) -> check(Union{Missing, T}[a, b], a, b, make), lhs, rhs)

    # py-polars: operations/test_row_encoding_sort.py::test_order_bool
    pairs_([missing, false, true], [true, false, missing], Bool)
    pairs_([false, false, true, true], [true, false, true, false], Bool)

    # py-polars: operations/test_row_encoding_sort.py::test_order_int, ::test_parametric_int_order
    pairs_([1, 2, 3, -1, 0, 1, missing, missing, typemin(Int32)], [3, 2, 1, 1, 0, -1, missing, 1, typemax(Int32)], Int32)

    # py-polars: operations/test_row_encoding_sort.py::test_order_uint, ::test_parametric_uint_order
    pairs_([1, 2, 3, missing, missing, 0], [3, 2, 1, missing, 1, typemax(UInt32)], UInt32)

    # py-polars: operations/test_row_encoding_sort.py::test_order_str, ::test_parametric_string_order
    strings_l = ["a", "b", "c", "a", "aa", "aaa", "", "a", "aa", missing, missing]
    strings_r = ["c", "b", "a", "aaa", "aa", "a", "aa", "a", "", missing, "a"]
    pairs_(strings_l, strings_r, String)

    # py-polars: operations/test_row_encoding_sort.py::test_order_bin, ::test_parametric_binary_order
    for (a, b) in zip(strings_l, strings_r)
        bytes(s) = ismissing(s) ? s : collect(codeunits(s))
        check(Union{Missing, String}[a, b], bytes(a), bytes(b), c -> cast(c, Vector{UInt8}))
    end

    # py-polars: operations/test_row_encoding_sort.py::test_order_list
    lists_l = [[1, 2, 3], [-1, 0, 1], missing, missing, [missing, 2, 3], Int32[], Int32[], [1]]
    lists_r = [[3, 2, 1], [1, 0, -1], missing, [1, 2, 3], [missing, 2, 1], [missing], [1], [1, 2]]
    pairs_(lists_l, lists_r, Vector{Union{Missing, Int32}})

    # py-polars: operations/test_row_encoding_sort.py::test_order_array
    fixed = c -> Lists.to_array(c, 3)
    pairs_(lists_l[1:5], lists_r[1:5], Vector{Union{Missing, Int32}}, fixed)
    # py-polars: operations/test_row_encoding_sort.py::test_order_masked_array
    pairs_([[missing, 2, 3]], [[missing, 2, 1]], Vector{Union{Missing, Int32}}, fixed)
    # py-polars: operations/test_row_encoding_sort.py::test_order_masked_struct
    check(Vector{Union{Missing, Int32}}[[missing, 2, 3], [missing, 2, 1]], (; l = [missing, 2, 3]), (; l = [missing, 2, 1]), c -> as_struct([fixed(c)]))

    # py-polars: operations/test_row_encoding_sort.py::test_series_sort_parametric
    for (a, b) in [(missing, [missing]), ([missing], [0])]
        check(Union{Missing, Vector{Union{Missing, Int64}}}[a, b], a, b)
    end

    # py-polars: operations/test_row_encoding_sort.py::test_df_sort_parametric
    check(Union{Missing, Int}[0, missing], (; x = 0), (; x = missing), c -> as_struct([alias(c, "x")]))
    rows = [(1, "b"), (missing, "a"), (1, missing), (0, "c"), (1, "a")]
    df = DataFrame((; x = first.(rows), y = last.(rows)))
    for rx in (false, true), ry in (false, true), nulls_last in (false, true)
        lt(p, q) = (o = order_sign(p[1], q[1]; rev = rx, nulls_last); o == 0 ? order_sign(p[2], q[2]; rev = ry, nulls_last) == -1 : o == -1)
        r = sort(df, "x", "y"; rev = [rx, ry], nulls_last)
        @test isequal(collect(zip(r[:x], r[:y])), sort(rows; lt))
    end
end
