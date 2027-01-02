# read_ipc / write_ipc, ported from py-polars' io/test_ipc.py. Arrow.jl stands in for pyarrow.
import Arrow

_ipc_path() = joinpath(mktempdir(), "f.ipc")
_ipc_roundtrip(df; kw...) = (p = _ipc_path(); write_ipc(p, df; kw...); read_ipc(p))
_ipc_same(a, b) = a == b && isequal(collect_schema(lazy(a)), collect_schema(lazy(b)))

# py-polars: io/test_ipc.py::test_ipc_roundtrip_nostream_parametric, ::test_from_to_buffer, ::test_from_to_file, ::test_compressed_simple
@testset "write_ipc / read_ipc round-trip" begin
    # a fixed frame in place of the hypothesis strategy
    df = kitchen_sink_df()
    @test _ipc_same(_ipc_roundtrip(df; compression = :uncompressed), df)

    io = IOBuffer()
    write_ipc(io, df; compression = :uncompressed)
    p = _ipc_path()
    write(p, take!(io))
    @test _ipc_same(read_ipc(p), df)
end

# py-polars: io/test_ipc.py::test_ipc_roundtrip_pyarrow_parametric
@testset "IPC files exchanged with Arrow.jl" begin
    data = (; a = Union{Missing, Int64}[1, missing, 3], s = ["x", "yy", ""], f = [1.5, -0.0, 2.0], d = [Date(2020), Date(2021), Date(2022)])
    p = _ipc_path()
    write_ipc(p, DataFrame(data); compression = :lz4)
    table = Arrow.Table(p)
    @test all(isequal(collect(getproperty(table, n)), getproperty(data, n)) for n in keys(data))
    Arrow.write(p, data; file = true, compress = :lz4)
    @test _ipc_same(read_ipc(p), DataFrame(data))
end

# py-polars: io/test_ipc.py::test_ipc_schema, ::test_ipc_schema_from_file
@testset "schema of an IPC file" begin
    # without read_ipc_schema, the scan's schema is the file's. Int128 and Enum columns can't be made.
    df = DataFrame(
        (;
            i64 = [1, 2], u8 = UInt8[1, 2], f32 = Float32[1, 2], f64 = [1.0, 2.0],
            str = ["a", missing], bool = [true, false], date = [Date(2020), missing],
            datetime = [DateTime(2020), missing], time = [Time(1), missing],
        )
    )
    types = [Int64, UInt8, Float32, Float64, String, Bool, Date, DateTime, Time]
    p = _ipc_path()
    write_ipc(p, with_columns(df, cast_categorical(col("str")) |> alias("cat")); compression = :zstd)
    schema = collect_schema(scan_ipc(p))
    @test schema.names == (Tables.columnnames(df)..., :cat)
    @test nonmissingtype.(collect(schema.types)) == [types; String]
    @test size(select(read_ipc(p), Selectors.categorical()), 2) == 1
end

# py-polars: io/test_ipc.py::test_ipc_decimal_15920
@testset "IPC of decimals" begin
    values_ = [
        "10.1", "11.2", "12.3", "13.4", "14.5", "15.6", "16.7", "17.8", "18.9", "19.0",
        "20.1", "21.2", "22.3", "23.4", "24.5", "25.6", "26.7", "27.8", "28.9", "29.0",
        "30.1", "31.2", "32.3", "33.4", "34.5", "35.6", "36.7", "37.8", "38.9", "39.0",
    ]
    strings = DataFrame((; x = [values_; fill(missing, 50)]))
    df = select(strings, cast_decimal(col("x"), 18, 2))
    out = _ipc_roundtrip(df)
    @test isequal(collect_schema(lazy(out)), collect_schema(lazy(df)))
    # decimals can't be collected into Julia; compare them as they are written out
    @test sprint(write_ndjson, out) == sprint(write_ndjson, df)
end

# py-polars: io/test_ipc.py::test_ipc_chunked_roundtrip, ::test_memmap_ipc_chunked_structs
@testset "IPC of chunked structs" begin
    for size_ in (0, 2)
        a = DataFrame((; a = NamedTuple{(:x,), Tuple{Int8}}[(; x = Int8(1)) for _ in 1:size_]))
        c = concat([a, a])
        out = _ipc_roundtrip(c)
        @test size(out) == (2size_, 1)
        @test collect(out[:a]) == fill((; x = 1), 2size_)
        @test isequal(collect_schema(lazy(out)), collect_schema(lazy(c)))
    end
end

@testset "columns of Arrow extension types" begin
    # They are read as the type that they are stored as, whether you ask for the column or not.
    path = joinpath(mktempdir(), "a.arrow")
    ids = [Base.UUID(1), Base.UUID(2)]
    Arrow.write(path, (; n = [1, 2], symbol = [:x, :y], id = ids, char = ['a', 'b'], lists = [[:x], [:y, :x]]); file = true)
    names_ = ["n", "symbol", "id", "char", "lists"]
    @test names(read_ipc(path)) == collect(string.(collect_schema(scan_ipc(path)).names)) == names_
    df = read_ipc(path; columns = ["n", "symbol", "char"])
    @test df["n"] == [1, 2] && df["symbol"] == ["x", "y"]
    for engine in (:in_memory, :streaming)
        @test collect(select(scan_ipc(path), "n"); engine) == DataFrame((; n = [1, 2]))
        @test isequal(collect(scan_ipc(path); engine), read_ipc(path))
    end
    @test isequal(read_ipc(read(path)), read_ipc(path))
    copy = joinpath(mktempdir(), "a.parquet")
    sink_parquet(scan_ipc(path), copy)
    @test isequal(read_parquet(copy), read_ipc(path))
end

# py-polars: io/test_ipc.py::test_from_to_buffer and others, with stream=True
@testset "IPC streams" begin
    df = DataFrame((; a = [1, 2, 3], b = ["x", "y", missing], c = [1.5, 2.5, 3.5]))
    for compression in (:uncompressed, "lz4", :zstd)
        io = IOBuffer()
        write_ipc_stream(io, df; compression)
        @test same_frame(read_ipc_stream(seekstart(io)), df)
    end
    mktempdir() do dir
        path = joinpath(dir, "f.arrows")
        write_ipc_stream(df, path)
        @test same_frame(read_ipc_stream(path), df)
        @test isequal(Arrow.Table(path).b, ["x", "y", missing])
        @test names(read_ipc_stream(path; columns = ["c", "a"])) == ["c", "a"]
        @test names(read_ipc_stream(path; columns = [2, 0])) == ["c", "a"]
        out = read_ipc_stream(path; columns = 1, row_index_name = "i", row_index_offset = 3, n_rows = 2)
        @test isequal(columns_of(out), (; i = [3, 4], b = ["x", "y"]))
        @test_throws PolarsError read_ipc_stream(path; columns = ["nope"])
        write_ipc(path, df)
        @test_throws PolarsError read_ipc_stream(path)
        @test read_ipc_schema(path).names == (:a, :b, :c)
    end
    @test_throws PolarsError read_ipc_stream(b"nonsense" |> collect)
end
