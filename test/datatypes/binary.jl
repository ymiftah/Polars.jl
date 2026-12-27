@testset "Binary (Vector{UInt8}) type" begin
    bytes_data = Vector{UInt8}[UInt8[1, 2, 3], UInt8[4, 5], UInt8[]]
    s = Series(:bytes, bytes_data)
    @test collect(s)[1] == UInt8[1, 2, 3]
    @test collect(s)[2] == UInt8[4, 5]
    @test collect(s)[3] == UInt8[]
end

@testset "Binary data with nulls" begin
    bytes_data = Union{Vector{UInt8}, Missing}[
        UInt8[1, 2, 3],
        missing,
        UInt8[255, 254],
    ]
    s = Series(:binary_col, bytes_data)
    values = collect(s)
    @test values[1] == UInt8[1, 2, 3]
    @test ismissing(values[2])
    @test values[3] == UInt8[255, 254]

    # `eltype(s)` must include `Missing` whenever the series actually has nulls, or the
    # `AbstractVector` eltype contract is violated: indexing a null slot returns `missing`, which
    # a bare `Vector{UInt8}` eltype wouldn't cover.
    @test eltype(s) == Union{Missing, Vector{UInt8}}
    @test ismissing(s[2])

    no_nulls = Series(:binary_col2, Vector{UInt8}[UInt8[1, 2], UInt8[3]])
    @test eltype(no_nulls) == Vector{UInt8}
end

@testset "Binary DataFrame round-trip through parquet" begin
    df = DataFrame(
        (;
            id = [1, 2, 3],
            data = Union{Vector{UInt8}, Missing}[
                UInt8[0x48, 0x65, 0x6c, 0x6c, 0x6f],  # "Hello"
                missing,
                UInt8[0x57, 0x6f, 0x72, 0x6c, 0x64],  # "World"
            ],
        )
    )

    temp_file = mktempdir() * "/binary_test.parquet"
    write_parquet(temp_file, df)

    df_read = read_parquet(temp_file)
    @test size(df_read) == size(df)
    @test Polars.name(df_read[:id]) == "id"
    @test Polars.name(df_read[:data]) == "data"

    data_read = collect(df_read[:data])
    @test data_read[1] == UInt8[0x48, 0x65, 0x6c, 0x6c, 0x6f]
    @test ismissing(data_read[2])
    @test data_read[3] == UInt8[0x57, 0x6f, 0x72, 0x6c, 0x64]
end

# py-polars: datatypes/test_binary.py::test_binary_filter, ::test_string_to_binary
@testset "Binary literal comparison and String<->Binary cast" begin
    # a bare `Vector{UInt8}` passed to `lit` is ambiguous with a numeric array literal (one row
    # per byte), so it does NOT produce a single-row Binary scalar -- wrapping it in a one-element
    # `Series` first is the correct idiom for a Binary literal, matching how a Binary *column* is
    # itself built from a `Vector{Vector{UInt8}}` (one `Vector{UInt8}` per row)
    df = DataFrame(
        (;
            name = ["a", "b", "c", "d"],
            content = Vector{UInt8}[
                UInt8[0x61, 0x61], UInt8[0x61, 0x61, 0x61, 0x62, 0x62, 0x62],
                UInt8[0x61, 0x61], UInt8[0xc6, 0x69, 0xea],
            ],
        )
    )
    target = Series(:_, [UInt8[0xc6, 0x69, 0xea]])
    r = filter(df, col("content") == target)
    @test collect(r[:name]) == ["d"]

    # String -> Binary -> String round-trips, including an empty string, `missing`, and a
    # non-ASCII-unsafe multi-byte value
    s = Union{String, Missing}["", missing, "\x01\x02"]
    df2 = DataFrame((; data = s))
    to_binary = select(df2, cast(col("data"), Vector{UInt8}) |> alias("b"))
    @test isequal(collect(to_binary[:b]), Union{Missing, Vector{UInt8}}[UInt8[], missing, UInt8[0x01, 0x02]])
    back_to_string = select(to_binary, cast(col("b"), String) |> alias("s"))
    @test isequal(collect(back_to_string[:s]), s)
end

@testset "Empty binary Series" begin
    empty_bytes = Vector{UInt8}[]
    s = Series(:empty_binary, empty_bytes)
    @test size(s) == (0,)
    @test eltype(s) == Vector{UInt8}
    # `collect(s)`'s eltype matches `eltype(s)` itself -- no `Missing`, since an empty column has
    # trivially zero nulls. The bulk binary reader returns a concretely-typed `T[]` for the n == 0
    # case, same as the numeric bulk path, so no spurious `Missing` leaks in from an
    # empty-comprehension's inferred element type.
    @test eltype(collect(s)) == Vector{UInt8}
end

# py-polars: operations/namespaces/test_binary.py::test_binary_conversions
@testset "Binary cast to String, element access" begin
    bytes(x) = Vector{UInt8}(x)
    df = DataFrame((; blob = [bytes("abc"), missing, bytes("cde")]))
    r = with_columns(df, alias(cast(col("blob"), String), "decoded_blob"))
    @test isequal(collect(r[:blob]), [bytes("abc"), missing, bytes("cde")])
    @test isequal(collect(r[:decoded_blob]), ["abc", missing, "cde"])
    @test r[:blob][1] == bytes("abc") && ismissing(r[:blob][2])
    @test Tables.schema(r).types == (Union{Missing, Vector{UInt8}}, Union{Missing, String})
end

# py-polars: operations/namespaces/test_binary.py::test_binary_compounded_literal_aggstate_24460
# py-polars: operations/namespaces/test_binary.py::test_binary_context_nested
@testset "arithmetic on literals and when/then in agg" begin
    df = DataFrame((; g = [10], n = [1]))
    z = alias((lit(1) + lit(2))^lit(3), "z")
    r = collect(agg(group_by(lazy(df), "g"), z))
    @test r[:g] == [10] && r[:z] == [27]

    df = DataFrame((; groups = [1, 1, 2, 2, 3, 3], vals = [1, 13, 3, 87, 1, 6]))
    expr = alias(when(col("vals") == lit(1), sum(col("vals")), lit(90)), "vals")
    for maintain_order in (true, false)
        r = collect(agg(group_by(lazy(df), "groups"; maintain_order), expr))
        maintain_order || (r = sort(r, "groups"))
        @test r[:groups] == [1, 2, 3]
        @test collect.(r[:vals]) == [[14, 90], [90, 90], [7, 90]]
    end
end

# py-polars: operations/namespaces/test_binary.py::test_add_aggstates_in_binary_expr_24504
# py-polars: operations/namespaces/test_binary.py::test_add_aggstates_with_sort_in_binary_expr_24504
@testset "add in agg: literal, column, list and scalar aggregation states" begin
    # (expression, is a scalar per group, its value given the `n`s of one group)
    operands = [
        (lit(7), true, ns -> fill(7, length(ns))),
        (col("n"), false, identity),
        (sort(col("n")), false, sort),
        (int_range(lit(0), len()), false, ns -> collect(0:(length(ns) - 1))),
        (reverse(int_range(lit(0), len())), false, ns -> collect((length(ns) - 1):-1:0)),
        (first(col("n")), true, ns -> fill(ns[1], length(ns))),
    ]
    df = DataFrame((; g = [10, 10, 20], n = [2, 1, 3]))
    for (lhs, lhs_scalar, lvals) in operands, (rhs, rhs_scalar, rvals) in operands,
            n_rows in 0:3, maintain_order in (true, false)
        expr = alias(add(alias(lhs, "lhs"), alias(rhs, "rhs")), "expr")
        q = agg(group_by(lazy(head(df, n_rows)), "g"; maintain_order), expr)
        out = collect(q)
        @test nonmissingtype.(collect_schema(q).types) == nonmissingtype.(Tables.schema(out).types)
        maintain_order || (out = sort(out, "g"))
        groups = [g for g in (10, 20) if g in df[:g][1:n_rows]]
        expected = map(groups) do g
            ns = df[:n][1:n_rows][df[:g][1:n_rows] .== g]
            sums = lvals(ns) .+ rvals(ns)
            lhs_scalar && rhs_scalar ? sums[1] : sums
        end
        @test out[:g] == groups
        @test [x isa Number ? x : collect(x) for x in out[:expr]] == expected
    end
end
