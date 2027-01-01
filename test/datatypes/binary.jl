@testset "Binary data with nulls" begin
    bytes_data = Union{Vector{UInt8}, Missing}[
        UInt8[1, 2, 3],
        missing,
        UInt8[255, 254],
    ]
    s = Series(:binary_col, bytes_data)

    # `eltype(s)` must include `Missing` whenever the series actually has nulls, or the
    # `AbstractVector` eltype contract is violated: indexing a null slot returns `missing`, which
    # a bare `Vector{UInt8}` eltype wouldn't cover.
    @test eltype(s) == Union{Missing, Vector{UInt8}}
    @test ismissing(s[2])

    no_nulls = Series(:binary_col2, Vector{UInt8}[UInt8[1, 2], UInt8[3]])
    @test eltype(no_nulls) == Vector{UInt8}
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
    @test eltype(s) == Vector{UInt8}
    # `collect(s)`'s eltype matches `eltype(s)` itself -- no `Missing`, since an empty column has
    # trivially zero nulls. The bulk binary reader returns a concretely-typed `T[]` for the n == 0
    # case, same as the numeric bulk path, so no spurious `Missing` leaks in from an
    # empty-comprehension's inferred element type.
    @test eltype(collect(s)) == Vector{UInt8}
end

# py-polars: operations/namespaces/test_binary.py::test_binary_conversions
@testset "Binary cast to String: the schema" begin
    bytes(x) = Vector{UInt8}(x)
    df = DataFrame((; blob = [bytes("abc"), missing, bytes("cde")]))
    r = with_columns(df, alias(cast(col("blob"), String), "decoded_blob"))
    @test Tables.schema(r).types == (Union{Missing, Vector{UInt8}}, Union{Missing, String})
end

@testset "bytes as a value" begin
    df = DataFrame((; b = [b"ab", b"c", missing]))
    @test values_of(df, lit(b"ab")) == [b"ab"]
    @test isequal(values_of(df, col("b") == b"ab"), [true, false, missing])
    @test values_of(df, fill_null(col("b"), b"zz")) == [b"ab", b"c", b"zz"]
    @test isequal(values_of(df, is_in(col("b"), [b"c"])), [false, true, missing])
    @test values_of(df, when(col("b") == b"ab", b"1", b"2")) == [b"1", b"2", b"2"]
    # a vector of numbers is still a column
    @test values_of(df, lit(UInt8[1, 2, 3])) == [1, 2, 3]
end

@testset "the bytes of a column as a value" begin
    df = DataFrame((; b = [b"ab", b"c", missing]))
    bytes = df["b"][1]
    @test values_of(df, col("b") == [bytes]) |> skipmissing |> collect == [true, false]
    @test values_of(filter(df, col("b") == [bytes]), col("b")) == [b"ab"]
    @test isequal(values_of(df, fill_null(col("b"), [bytes])), [b"ab", b"c", b"ab"])
end
