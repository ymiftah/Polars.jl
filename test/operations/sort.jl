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
