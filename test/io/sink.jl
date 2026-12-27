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
            @test_throws SystemError write_(joinpath("non", "existing", "path"), df)
        end
        @test !isdir("non")
    end
end

# py-polars: io/test_sink.py::test_sink_empty
@testset "sink of an empty result" begin
    one = DataFrame((; col1 = ["a"]))
    none = DataFrame((; col1 = String[]))
    expected = collect(crossjoin(lazy(none), lazy(one)))
    for (scan, sink) in _SINKS, (left, right) in ((one, none), (none, one), (none, none))
        path = _tmpfile()
        sink(crossjoin(lazy(left), lazy(right)), path)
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

# py-polars: io/test_sink.py::test_sink_boolean_panic_25806
@testset "sink of several morsels of booleans" begin
    df = DataFrame((; bool = fill(true, 300_000)))
    for (scan, sink) in _SINKS
        path = _tmpfile()
        sink(df, path)
        @test collect(scan(path)) == df
    end
end

# py-polars: io/test_sink.py::test_write_compressed, ::test_write_compressed_disk
@testset "sink_csv compression" begin
    df = DataFrame((; A = [3.2, 6.2], B = ["a", "z"]))
    for compression in (:gzip, :zstd), level in (nothing, 0, 1, 9), suffix in ("", compression == :gzip ? ".gz" : ".zst")
        path = _tmpfile("test_file$suffix")
        sink_csv(df, path; compression, compression_level = level)
        @test _magic(path, compression)
        @test collect(scan_csv(path)) == df
    end
end

# py-polars: io/test_sink.py::test_write_uncommon_file_suffix_ignore
@testset "compressed sink_csv of a frame with no columns" begin
    for compression in (:gzip, :zstd)
        path = _tmpfile("x")
        sink_csv(DataFrame(NamedTuple()), path; compression)
        @test _magic(path, compression)
    end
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

# py-polars: io/test_sink.py::test_write_alternative_extension
@testset "writing with an unrelated file extension" begin
    df = DataFrame((; a = [1]))
    for extension in ("tsv", "xslb", "cs")
        for write_ in (write_csv, write_ndjson)
            path = _tmpfile("x.$extension")
            write_(path, df)
            @test isfile(path)
        end
        for sink in (sink_csv, sink_ndjson)
            path = _tmpfile("x.$extension")
            sink(df, path)
            @test isfile(path)
        end
    end
end

# py-polars: io/test_sink.py::test_write_unsupported_compression
@testset "sink_csv unknown compression" begin
    path = _tmpfile("x")
    for compression in (:gzipd, :zs, Symbol(""))
        @test_throws ErrorException sink_csv(DataFrame((; a = [1])), path; compression)
    end
    @test !isfile(path)
end

# py-polars: io/test_sink.py::test_sink_path_slicing_utf8_boundaries_26324
@testset "relative non-ASCII path" begin
    cd(mktempdir()) do
        df = DataFrame((; a = [1]))
        for name in ("凸变英雄X", "影分身の術")
            write_parquet(name, df)
            @test collect(scan_parquet(name)) == df
        end
    end
end

# py-polars: io/test_sink.py::test_sink_predicate_pushdown_streaming_flag_27922
@testset "sink of a filtered cross join" begin
    q = crossjoin(
        lazy(DataFrame((; role = ["ST"]))), lazy(DataFrame((; key = ["cb", "st"], tags = [["CB"], ["ST"]]))),
    )
    q = filter(q, Lists.contains(col("tags"), col("role")))
    path = _tmpfile()
    sink_ipc(q, path)
    @test collect(scan_ipc(path)) == DataFrame((; role = ["ST"], key = ["st"], tags = [["ST"]]))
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
    uri = "file://" * path
    for (scan, sink) in scans
        sink(df, uri)
        @test collect(scan(uri)) == df
    end
    write_parquet(uri, df)
    @test read_parquet(uri) == df
    # documented: these write local paths only
    for write_ in (write_csv, write_ipc)
        @test_throws ErrorException write_(uri, df)
    end

    cd(mktempdir()) do
        for p in ("1", abspath("1"))
            for (scan, sink) in scans
                sink(df, p)
                @test collect(scan(p)) == df
            end
            for (scan, write_) in ((scan_parquet, write_parquet), (scan_csv, write_csv), (scan_ipc, write_ipc))
                write_(p, df)
                @test collect(scan(p)) == df
            end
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

# py-polars: io/test_other.py::test_categorical_round_trip
@testset "categorical through Arrow" begin
    df = with_columns(DataFrame((; ints = [1, 2, 3], cat = ["a", "b", "c"])), cast_categorical(col("cat")) |> alias("cat"))
    path = _tmpfile()
    write_ipc(path, df)
    table = Arrow.Table(path)
    @test table.cat == ["a", "b", "c"]
    @test table.cat isa Arrow.DictEncoded

    Arrow.write(path, (; ints = [1, 2, 3], cat = Arrow.DictEncode(["a", "b", "c"])); file = true)
    out = read_ipc(path)
    @test out == df
    @test isequal(collect_schema(lazy(out)), collect_schema(lazy(df)))
end

# py-polars: io/test_other.py::test_no_glob
@testset "glob=false reads only the named file" begin
    df = DataFrame((; x = [1]))
    for (scan, read_, write_) in ((scan_parquet, read_parquet, write_parquet), (scan_csv, read_csv, write_csv)),
            char in ("[", "*")
        dir = mktempdir()
        paths = [joinpath(dir, char), joinpath(dir, char * "1")]
        foreach(p -> write_(p, df), paths)
        @test collect(scan(paths[1]; glob = false)) == df
        @test read_(paths[1]; glob = false) == df
    end
end
