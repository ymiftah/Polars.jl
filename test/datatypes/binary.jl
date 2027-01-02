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

# py-polars: operations/namespaces/test_binary.py
@testset "Binaries" begin
    df = DataFrame((; b = [b"abcd", missing, UInt8[0xff, 0, 1, 2]], hex = [b"6162", b"zz", missing], n = [1, 0, 3]))
    f(expr) = values_of(df, expr)
    b = col("b")
    @test isequal(f(b |> Binaries.contains(b"bc")), [true, missing, false])
    @test isequal(f(b |> Binaries.contains(UInt8[0xff, 0])), [false, missing, true])
    @test isequal(f(Binaries.contains(b, b)), [true, missing, true])
    @test isequal(f(b |> Binaries.starts_with(b"ab")), [true, missing, false])
    @test isequal(f(b |> Binaries.ends_with(UInt8[2])), [false, missing, true])
    @test isequal(f(b |> Binaries.size), [4, missing, 4])
    @test isequal(f(b |> Binaries.size(:kb)), [4 / 1024, missing, 4 / 1024])
    @test_throws "must be :b" Binaries.size(b, :pb)
    @test isequal(f(b |> Binaries.encode(:hex)), ["61626364", missing, "ff000102"])
    @test isequal(f(b |> Binaries.encode("base64")), ["YWJjZA==", missing, "/wABAg=="])
    @test_throws PolarsError f(col("hex") |> Binaries.decode(:hex))
    @test isequal(f(col("hex") |> Binaries.decode(:hex; strict = false)), [b"ab", missing, missing])
    @test_throws "must be :hex or :base64" Binaries.encode(b, :utf8)
    @test isequal(f(b |> Binaries.reinterpret(Int32)), [0x64636261, missing, 0x020100ff])
    @test isequal(f(b |> Binaries.reinterpret(UInt32; endianness = :big)), [0x61626364, missing, 0xff000102])
    @test isequal(f(b |> Binaries.reinterpret(Int64)), [missing, missing, missing])
    @test isequal(f(b |> Binaries.get(-1)), [0x64, missing, 0x02])
    @test_throws PolarsError f(b |> Binaries.get(9))
    @test isequal(f(b |> Binaries.get(9; null_on_oob = true)), [missing, missing, missing])
    @test isequal(f(b |> Binaries.head(2)), [b"ab", missing, [0xff, 0]])
    @test isequal(f(b |> Binaries.tail("n")), [b"d", missing, [0, 1, 2]])
    @test isequal(f(b |> Binaries.slice(1)), [b"bcd", missing, [0, 1, 2]])
    @test isequal(f(b |> Binaries.slice(-3, 2)), [b"bc", missing, [0, 1]])
    @test_throws PolarsError f(col("n") |> Binaries.size)
end

@testset "Binaries.find and find_many" begin
    df = DataFrame((; b = [Vector{UInt8}("abcabc"), Vector{UInt8}("xx"), missing]))
    f(expr) = values_of(df, expr)
    @test isequal(f(col("b") |> Binaries.find(b"bc")), [1, missing, missing])
    @test isequal(f(col("b") |> Binaries.find(b"")), [0, 0, missing])
    for (options, result) in (
            (;) => [1, 4], (; overlapping = true) => [1, 2, 4, 5], (; ascii_case_insensitive = true) => [1, 4],
        )
        patterns = haskey(options, :ascii_case_insensitive) ? [b"B"] : [b"bca", b"ca", b"bc"]
        haskey(options, :overlapping) && (patterns = [b"bc", b"c"])
        @test isequal(f(col("b") |> Binaries.find_many(patterns; options...)), [result, [], missing])
    end
    @test isequal(f(Binaries.find_many(col("b"), [b"ab", b"abc"]; leftmost = true)), [[0, 3], [], missing])
end
