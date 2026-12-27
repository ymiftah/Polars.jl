# read_ipc / write_ipc, ported from py-polars' io/test_ipc.py. Arrow.jl stands in for pyarrow.

import Arrow

const _IPC_COMPRESSIONS = (:uncompressed, :lz4, :zstd)
_ipc_path() = joinpath(mktempdir(), "f.ipc")
_ipc_roundtrip(df; kw...) = (p = _ipc_path(); write_ipc(p, df; kw...); read_ipc(p))
_ipc_same(a, b) = a == b && isequal(collect_schema(lazy(a)), collect_schema(lazy(b)))

# py-polars: io/test_ipc.py::test_ipc_roundtrip_nostream_parametric, ::test_from_to_buffer, ::test_from_to_file, ::test_compressed_simple
@testset "write_ipc / read_ipc round-trip" begin
    simple = DataFrame((; a = [1, 2, 3], b = [true, false, true], c = ["a", "b", "c"]))
    # fixed frames in place of the hypothesis strategy
    for df in (simple, kitchen_sink_df(), head(kitchen_sink_df(), 1)), compression in _IPC_COMPRESSIONS
        @test _ipc_same(_ipc_roundtrip(df; compression), df)

        io = IOBuffer()
        write_ipc(io, df; compression)
        p = _ipc_path()
        write(p, take!(io))
        @test _ipc_same(read_ipc(p), df)
    end
end

# py-polars: io/test_ipc.py::test_ipc_roundtrip_pyarrow_parametric
@testset "IPC files exchanged with Arrow.jl" begin
    data = (; a = Union{Missing, Int64}[1, missing, 3], s = ["x", "yy", ""], f = [1.5, -0.0, 2.0], d = [Date(2020), Date(2021), Date(2022)])
    for compression in _IPC_COMPRESSIONS
        p = _ipc_path()
        write_ipc(p, DataFrame(data); compression)
        table = Arrow.Table(p)
        @test all(isequal(collect(getproperty(table, n)), getproperty(data, n)) for n in keys(data))

        Arrow.write(p, data; file = true, compress = compression == :uncompressed ? nothing : compression)
        @test _ipc_same(read_ipc(p), DataFrame(data))
    end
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
    for compression in _IPC_COMPRESSIONS
        p = _ipc_path()
        write_ipc(p, with_columns(df, cast_categorical(col("str")) |> alias("cat")); compression)
        schema = collect_schema(scan_ipc(p))
        @test schema.names == (Tables.columnnames(df)..., :cat)
        @test nonmissingtype.(collect(schema.types)) == [types; String]
        @test size(select(read_ipc(p), Selectors.categorical()), 2) == 1
    end
end

# py-polars: io/test_ipc.py::test_glob_ipc
@testset "read_ipc with a glob" begin
    df = kitchen_sink_df()
    p = joinpath(mktempdir(), "small.ipc")
    write_ipc(p, df)
    g = joinpath(dirname(p), "small*.ipc")
    @test collect(scan_ipc(g)) == df
    @test read_ipc(g) == df
end

# py-polars: io/test_ipc.py::test_binview_ipc_mmap, ::test_ipc_view_gc_14448
@testset "IPC of string views" begin
    df = DataFrame((; foo = ["aa"^10, "bb", missing, "small", "big"^20]))
    @test isequal(collect(_ipc_roundtrip(df)[:foo]), ["aa"^10, "bb", missing, "small", "big"^20])

    strings = [fill("small", 10); fill("looooooong string.......", 750)]
    sliced = slice(DataFrame((; s = strings)), 20, 20)
    @test collect(_ipc_roundtrip(sliced)[:s]) == fill("looooooong string.......", 20)
end

# py-polars: io/test_ipc.py::test_ipc_decimal_15920
@testset "IPC of decimals" begin
    values_ = [
        "10.1", "11.2", "12.3", "13.4", "14.5", "15.6", "16.7", "17.8", "18.9", "19.0",
        "20.1", "21.2", "22.3", "23.4", "24.5", "25.6", "26.7", "27.8", "28.9", "29.0",
        "30.1", "31.2", "32.3", "33.4", "34.5", "35.6", "36.7", "37.8", "38.9", "39.0",
    ]
    strings = DataFrame((; x = [values_; fill(missing, 50)]))
    base = select(strings, cast_decimal(col("x"), 18, 2))
    for df in (base, drop_nulls(base))
        out = _ipc_roundtrip(df)
        @test isequal(collect_schema(lazy(out)), collect_schema(lazy(df)))
        # decimals can't be collected into Julia; compare them as they are written out
        @test sprint(write_ndjson, out) == sprint(write_ndjson, df)
    end
end

# py-polars: io/test_ipc.py::test_ipc_variadic_buffers_categorical_binview_18636, ::test_categorical_lexical_sort_2732
@testset "IPC of categoricals" begin
    for df in (
            with_columns(DataFrame((; Test = ["Value012"], Test2 = ["Value Two 20032"])), cast_categorical(col("Test")) |> alias("Test")),
            with_columns(DataFrame((; a = ["foo", "bar", "baz"], b = [1, 3, 2])), cast_categorical(col("a")) |> alias("a")),
        )
        out = _ipc_roundtrip(df)
        @test out == df
        @test size(select(out, Selectors.categorical()), 2) == 1
    end
end

# py-polars: io/test_ipc.py::test_ipc_chunked_roundtrip, ::test_memmap_ipc_chunked_structs
@testset "IPC of chunked structs" begin
    for size_ in (0, 1, 2, 13)
        a = DataFrame((; a = NamedTuple{(:x,), Tuple{Int8}}[(; x = Int8(1)) for _ in 1:size_]))
        c = concat([a, a])
        out = _ipc_roundtrip(c)
        @test size(out) == (2size_, 1)
        @test collect(out[:a]) == fill((; x = 1), 2size_)
        @test isequal(collect_schema(lazy(out)), collect_schema(lazy(c)))
    end
end

# py-polars: io/test_ipc.py::test_read_ipc_compressed_empty_bitmap_27532
@testset "read_ipc of an empty compressed boolean column" begin
    p = _ipc_path()
    Arrow.write(p, (; bool = Bool[]); file = true, compress = :lz4)
    out = read_ipc(p)
    @test size(out) == (0, 1)
    @test eltype(out[:bool]) <: Union{Missing, Bool}
end
