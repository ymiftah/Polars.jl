# Sinks and writers, ported from py-polars' io/test_sink.py, io/test_write.py and io/test_other.py.

import Arrow

const _SINKS = (
    (scan_ipc, sink_ipc), (scan_parquet, sink_parquet),
    (scan_csv, sink_csv), (scan_ndjson, sink_ndjson),
)
const _GZIP_MAGIC = UInt8[0x1f, 0x8b]
const _ZSTD_MAGIC = UInt8[0x28, 0xb5, 0x2f, 0xfd]
_magic(path, fmt) = (m = fmt == :gzip ? _GZIP_MAGIC : _ZSTD_MAGIC; read(path)[1:length(m)] == m)
_tmpfile(name = "f") = joinpath(mktempdir(), name)
_raises_polars(f) = try
    f()
    false
catch e
    e isa PolarsError || rethrow()
    true
end

@testset "$sink writes what the query gives" for (scan, sink) in _SINKS
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [1, 2, 10, 20, 30]))
    path = _tmpfile()
    query = select(filter(lazy(df), col("x") > 1), "g", alias(col("x") * 2, "x2"))
    sink(query, path)
    @test collect(scan(path)) == collect(query) == DataFrame((; g = ["a", "b", "b", "b"], x2 = [4, 20, 40, 60]))
    sink(df, path)
    @test collect(scan(path)) == df
end

# py-polars: io/test_sink.py::test_mkdir
@testset "sink mkdir" begin
    df = DataFrame((; a = [1, 2, 3]))
    for (scan, sink) in _SINKS
        dir = mktempdir()
        @test_throws PolarsError sink(df, joinpath(dir, "a", "b", "c", "file"))
        f = joinpath(dir, "a", "b", "c", "file2")
        sink(df, f; mkdir = true)
        @test collect(scan(f)) == df
    end
end

# py-polars: io/test_sink.py::test_write_mkdir, io/test_other.py::test_write_missing_directory
@testset "writing into a missing directory" begin
    df = DataFrame((; a = [1]))
    cd(mktempdir()) do
        for write_ in (write_csv, write_ipc, write_json, write_ndjson, write_parquet)
            @test_throws Union{SystemError, PolarsError} write_(joinpath("non", "existing", "path"), df)
        end
        @test !isdir("non")
    end
end

@testset "the sinks keep the order of the rows by default" begin
    # with fewer frames than this, the rows often stay in order by chance
    lf = with_columns(concat([lazy(DataFrame((; a = 1:7))) for _ in 1:1000]), alias(lit("x"), "k"))
    for (scan, sink) in _SINKS
        path = _tmpfile()
        sink(lf, path)
        @test collect(collect(scan(path))[:a]) == repeat(1:7, 1000)
    end
    dir = mktempdir()
    sink_parquet(lf, PartitionByKey(dir; by = "k"))
    @test collect(read_parquet(joinpath(dir, "k=x", "*.parquet"))[:a]) == repeat(1:7, 1000)
end

# py-polars: io/test_sink.py::test_sink_empty
@testset "sink of an empty result" begin
    none = DataFrame((; col1 = String[]))
    expected = collect(crossjoin(lazy(none), lazy(none)))
    for (scan, sink) in _SINKS
        path = _tmpfile()
        sink(crossjoin(lazy(none), lazy(none)), path)
        if scan === scan_ndjson
            # an empty NDJSON file has no schema, and scan_ndjson takes none
            @test filesize(path) == 0
        else
            out = collect(scan(path))
            @test out == expected
            @test isequal(collect_schema(lazy(out)), collect_schema(lazy(expected)))
        end
    end
end

# py-polars: io/test_sink.py::test_write_compressed, ::test_write_compressed_disk
@testset "sink_csv compression" begin
    df = DataFrame((; A = [3.2, 6.2], B = ["a", "z"]))
    for (compression, level) in ((:gzip, 1), (:zstd, nothing))
        path = _tmpfile("test_file")
        sink_csv(df, path; compression, compression_level = level)
        @test _magic(path, compression)
        @test collect(scan_csv(path)) == df
    end
    long = DataFrame((; x = 1:5000))
    size_with(level) = (path = _tmpfile("x"); sink_csv(long, path; compression = :gzip, compression_level = level); filesize(path))
    @test size_with(9) < size_with(1)
end

# py-polars: io/test_sink.py::test_write_uncommon_file_suffix_raise, ::test_write_intended_compression
@testset "file suffix that contradicts the compression" begin
    df = DataFrame((; a = [1]))
    # broken: these succeed. Upstream raises InvalidOperationError, but c-polars builds the CSV
    # writer options with `check_extension: false`.
    for compression in (:gzip, :zstd)
        @test_broken _raises_polars(() -> sink_csv(df, _tmpfile("x.csv"); compression))
    end
    for extension in ("gz", "zst", "zstd"), write_ in (write_csv, write_ndjson)
        @test_broken _raises_polars(() -> write_(_tmpfile("x.csv.$extension"), df))
    end
    for extension in ("gz", "zst", "zstd"), sink in (sink_csv, sink_ndjson)
        @test_broken _raises_polars(() -> sink(df, _tmpfile("x.csv.$extension")))
    end
end

# py-polars: io/test_sink.py::test_write_unsupported_compression
@testset "sink_csv unknown compression" begin
    path = _tmpfile("x")
    @test_throws ErrorException sink_csv(DataFrame((; a = [1])), path; compression = :gzipd)
    @test !isfile(path)
end

# py-polars: io/test_sink.py::test_sink_path_slicing_utf8_boundaries_26324
@testset "relative non-ASCII path" begin
    cd(mktempdir()) do
        df = DataFrame((; a = [1]))
        write_parquet("凸变英雄X", df)
        @test collect(scan_parquet("凸变英雄X")) == df
    end
end

_batch_rows(path) = Int[length(batch.x) for batch in Arrow.Stream(path)]
"""A UInt8 column `x` with one chunk of each of the given lengths."""
function _chunked(lengths)
    return concat([DataFrame((; x = fill(UInt8(1), n))) for n in lengths])
end

# upstream writes these with `write_ipc`, which is a sink there
# py-polars: io/test_sink.py::test_sink_morsel_splitting_without_user_configuration
@testset "IPC record batches of a chunked frame" begin
    cases = [
        [0] => Int[], [1] => [1], [81_920] => [81_920], [163_840] => [163_840],
        [163_841] => [81_921, 81_920], [250_000, 250_000] => fill(125_000, 4),
        [1, 350] => [351], [1, 351] => [1, 351], [1, 351, 6475] => [1, 6826],
        [1, 351, 6476] => [1, 351, 6476], [1, 351, 6476, 25903] => [1, 351, 32379],
        [1, 351, 6476, 25904] => [1, 351, 6476, 25904],
        [1, 351, 6476, 25904, 51807] => [1, 351, 6476, 77711],
        [1, 351, 6476, 25904, 51808] => [1, 351, 6476, 25904, 51808],
        [1, 351, 6476, 25904, 51808, 71073] => [1, 351, 6476, 25904, 51808, 71073],
        [1, 351, 6476, 25904, 51808, 71073, 71073] => [1, 351, 6476, 25904, 51808, 142146],
        [1, 351, 6476, 25904, 51808, 71073, 71074] => [1, 351, 6476, 25904, 51808, 71073, 71074],
        [351, 1] => [352], [351, 1, 6474] => [6826], [351, 1, 6475] => [352, 6475],
        fill(100_000, 3) => fill(100_000, 3),
    ]
    path = _tmpfile()
    for (chunks, expected) in cases
        df = _chunked(chunks)
        sink_ipc(df, path)
        @test _batch_rows(path) == expected
        write_ipc(path, df)
        @test _batch_rows(path) == expected
    end
end

# py-polars: io/test_sink.py::test_sink_morsel_splitting_with_user_configuration
@testset "IPC record_batch_size across chunks" begin
    df = _chunked([250_000, 250_000])
    expected = [122_880, 122_880, 122_880, 122_880, 8480]
    path = _tmpfile()
    sink_ipc(df, path; record_batch_size = 122_880)
    @test _batch_rows(path) == expected
    write_ipc(path, df; record_batch_size = 122_880)
    @test _batch_rows(path) == expected
    open(io -> write_ipc(io, df; record_batch_size = 122_880), path, "w")
    @test _batch_rows(path) == expected
    io = IOBuffer()
    write_ipc(io, df; record_batch_size = 250_000, compression = :zstd)
    @test [length(batch.x) for batch in Arrow.Stream(take!(io))] == [250_000, 250_000]
end

# `POLARS_FORCE_ASYNC`, which upstream sets in one of these, is an internal switch of polars.
# py-polars: io/test_write.py::test_write_async, ::test_write_async_force_async
@testset "writing to a file URI and to a relative path" begin
    df = DataFrame((; x = [1]))
    scans = ((scan_parquet, sink_parquet), (scan_csv, sink_csv), (scan_ipc, sink_ipc), (scan_ndjson, sink_ndjson))
    path = _tmpfile("1")
    uri = file_uri(path)
    for (scan, sink) in scans
        sink(df, uri)
        @test collect(scan(uri)) == df
    end
    for (write_, read_) in ((write_parquet, read_parquet), (write_csv, read_csv), (write_ipc, read_ipc), (write_ndjson, read_ndjson))
        write_(uri, df)
        @test read_(uri) == df
    end
    write_parquet(uri, df)
    @test Polars._exists(Polars._local_path(uri))
    if !Sys.iswindows()
        # polars 0.55 puts a new file in place of what is at a URI, such as a link.
        link = _tmpfile("link")
        symlink(path * ".to", link)
        for (scan, sink) in scans
            sink(df, file_uri(link))
            @test islink(link) && collect(scan(path * ".to")) == df
            sink(DataFrame((; x = [2])), file_uri(link))
            @test islink(link) && collect(collect(scan(path * ".to"))["x"]) == [2]
            rm(path * ".to")
        end
    end
    # As for a path, a write that fails leaves the old file as it was.
    @test_throws PolarsError write_parquet(uri, DataFrame((; x = [1])); compression = :zstd, compression_level = 1000)
    @test read_parquet(uri) == df
    @test_throws ErrorException write_json(uri, df) # documented: only local paths

    cd(mktempdir()) do
        for (scan, sink) in scans
            sink(df, "1")
            @test collect(scan("1")) == df
        end
        for (scan, write_) in ((scan_parquet, write_parquet), (scan_csv, write_csv), (scan_ipc, write_ipc))
            write_("1", df)
            @test collect(scan("1")) == df
        end
    end
end

# py-polars: io/test_write.py::test_write_with_storage_options_22873
@testset "storage_options on a local sink" begin
    df = DataFrame((; x = [1]))
    path = _tmpfile("data")
    for (scan, sink) in _SINKS
        sink(df, path; storage_options = Dict("test" => "1"))
        @test collect(scan(path)) == df
    end
end

# py-polars: io/test_other.py::test_read_missing_file
@testset "reading a missing file" begin
    for read_ in (read_csv, read_ipc, read_json, read_parquet, read_ndjson)
        @test_throws PolarsError read_("fake_file_path")
    end
    for scan in (scan_csv, scan_ipc, scan_parquet, scan_ndjson)
        @test_throws PolarsError collect(scan("fake_file_path"))
    end
end

# py-polars: io/test_other.py::test_copy
@testset "deepcopy of a frame and a series" begin
    df = DataFrame((; a = [1, 2], b = ["a", missing], c = [true, false]))
    @test deepcopy(df) == df
    s = Series("a", [1, 2])
    @test collect(copy(s)) == [1, 2]
    @test collect(deepcopy(s)) == [1, 2]
end

# py-polars: io/test_other.py::test_no_glob
@testset "glob=false reads only the named file" begin
    df = DataFrame((; x = [1]))
    for (scan, read_, write_) in ((scan_parquet, read_parquet, write_parquet), (scan_csv, read_csv, write_csv))
        dir = mktempdir()
        # Windows has no files with a `*` in their name
        paths = joinpath.(dir, Sys.iswindows() ? ["a[1]", "a1"] : ["*", "*1"])
        foreach(p -> write_(p, df), paths)
        @test collect(scan(paths[1]; glob = false)) == df
        @test read_(paths[1]; glob = false) == df
    end
end

@testset "a path in the home directory" begin
    df = DataFrame((; a = [1, 2]))
    mktempdir() do dir
        withenv("HOME" => dir, "USERPROFILE" => dir) do
            for (write, sink, read, name) in (
                    (write_csv, sink_csv, read_csv, "a.csv"), (write_parquet, sink_parquet, read_parquet, "a.parquet"),
                    (write_ipc, sink_ipc, read_ipc, "a.arrow"), (write_ndjson, sink_ndjson, read_ndjson, "a.ndjson"),
                )
                write("~/$name", df) # a new file, and one that is there
                write("~/$name", df)
                sink(df, "~/sunk-$name")
                @test isfile(joinpath(dir, name)) && isfile(joinpath(dir, "sunk-$name"))
                @test read("~/$name") == read("~/sunk-$name") == df
            end
            write_json("~/a.json", df)
            @test read_json("~/a.json") == df
        end
    end
end
