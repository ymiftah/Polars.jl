import Arrow

# The number of rows of each record batch of an IPC file, as Arrow.jl reads it.
_ipc_batches(path) = Int[length(first(batch)) for batch in Arrow.Stream(path)]

@testset "sink_ipc / scan_ipc / read_ipc" begin
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [1, 2, 10, 20, 30]))
    dir = mktempdir()

    pipeline(lf) = filter(lf, col("x") .> 1) |> x -> select(x, col("g"), (col("x") * 2) |> alias("x2"))

    # reference: eager equivalent of the same pipeline
    ref = collect(pipeline(lazy(df)))

    # sink_ipc: same pipeline, out-of-core write
    sink_path = joinpath(dir, "sunk.arrow")
    sink_ipc(pipeline(lazy(df)), sink_path)
    sunk = read_ipc(sink_path)

    @test size(sunk) == size(ref)
    @test sunk[:g] == ref[:g]
    @test sunk[:x2] == ref[:x2]

    # scan_ipc is lazy: collecting it agrees with read_ipc
    @test collect(scan_ipc(sink_path))[:g] == sunk[:g]
    @test collect(scan_ipc(sink_path))[:x2] == sunk[:x2]

    # DataFrame entry point agrees
    sink_path2 = joinpath(dir, "sunk_eager.arrow")
    sink_ipc(df, sink_path2)
    @test read_ipc(sink_path2)[:g] == df[:g]
    @test read_ipc(sink_path2)[:x] == df[:x]
end

@testset "write_ipc" begin
    df = DataFrame((; x = collect(1:100), y = string.(1:100)))
    dir = mktempdir()

    @testset "compression round-trips for every algorithm" begin
        for c in (:uncompressed, :lz4, :zstd)
            path = joinpath(dir, "c_$c.arrow")
            write_ipc(path, df; compression = c)
            df2 = read_ipc(path)
            @test df2[:x] == df[:x]
            @test df2[:y] == df[:y]
        end
    end

    @testset "compression_level tunes zstd output size" begin
        words = ["the", "quick", "brown", "fox", "jumps", "over", "lazy", "dog", "and", "cat"]
        compressible = DataFrame((; s = [join(rand(words, 30), ' ') for _ in 1:20_000]))
        p1 = joinpath(dir, "zstd1.arrow")
        p22 = joinpath(dir, "zstd22.arrow")
        write_ipc(p1, compressible; compression = :zstd, compression_level = 1)
        write_ipc(p22, compressible; compression = :zstd, compression_level = 22)
        @test filesize(p22) < filesize(p1)
        @test read_ipc(p22)[:s] == compressible[:s]
    end

    @testset "record_batch_size accepted" begin
        path = joinpath(dir, "rb.arrow")
        write_ipc(path, df; record_batch_size = 10)
        @test read_ipc(path)[:x] == df[:x]
        @test _ipc_batches(path) == fill(10, 10)
    end

    @testset "write_ipc(io::IO, df) works" begin
        io = IOBuffer()
        write_ipc(io, df)
        @test io.size > 0
    end

    @testset "write_ipc rejects cloud URIs instead of silently writing a local file" begin
        cloud_dir = mktempdir()
        err = nothing
        cd(cloud_dir) do
            try
                write_ipc("s3://some-bucket/out.arrow", df)
            catch e
                err = e
            end
        end
        @test err !== nothing
        @test occursin("sink_ipc", sprint(showerror, err))
        @test isempty(readdir(cloud_dir))
        @test !isdir(joinpath(cloud_dir, "s3:"))

        # a plain local path takes the same entry point and still writes normally
        local_path = joinpath(cloud_dir, "regression.arrow")
        write_ipc(local_path, df)
        @test read_ipc(local_path)[:x] == df[:x]
    end
end

@testset "scan_ipc / sink_ipc options" begin
    @testset "n_rows / row_index_name / row_index_offset" begin
        dir = mktempdir()
        path = joinpath(dir, "basic.arrow")
        write_ipc(path, DataFrame((; a = [1, 2, 3])))
        @test size(read_ipc(path; n_rows = 2)) == (2, 1)
        idx = read_ipc(path; row_index_name = "idx", row_index_offset = 10)
        @test Tables.columnnames(idx)[1] == :idx
        @test Vector(idx[:idx]) == [10, 11, 12]
    end

    @testset "hive_partitioning" begin
        dir = mktempdir()
        write_ipc(joinpath(mkpath(joinpath(dir, "year=2023")), "part.arrow"), DataFrame((; x = [1, 2])))
        write_ipc(joinpath(mkpath(joinpath(dir, "year=2024")), "part.arrow"), DataFrame((; x = [3, 4])))
        with_hive = read_ipc(dir)
        @test Set(Tables.columnnames(with_hive)) == Set([:x, :year])
        without_hive = read_ipc(dir; hive_partitioning = false)
        @test Set(Tables.columnnames(without_hive)) == Set([:x])
    end

    @testset "allow_missing_columns" begin
        multi = mkpath(joinpath(mktempdir(), "multi"))
        write_ipc(joinpath(multi, "f1.arrow"), DataFrame((; x = [1, 2], y = [3, 4])))
        write_ipc(joinpath(multi, "f2.arrow"), DataFrame((; x = [5, 6])))
        @test_throws Exception collect(scan_ipc(joinpath(multi, "*.arrow")))
        df = read_ipc(joinpath(multi, "*.arrow"); allow_missing_columns = true)
        @test size(df) == (4, 2)
    end

    @testset "sink_ipc mkdir" begin
        dir = mktempdir()
        df = DataFrame((; x = [1, 2, 3]))
        nested = joinpath(dir, "a", "b", "c", "out.arrow")
        @test !isdir(dirname(nested))
        sink_ipc(df, nested; mkdir = true)
        @test isfile(nested)
        @test read_ipc(nested)[:x] == df[:x]

        missing_dir_path = joinpath(dir, "does", "not", "exist", "out.arrow")
        @test_throws Exception sink_ipc(df, missing_dir_path)
    end

    @testset "sink_ipc compression round-trips for every algorithm" begin
        dir = mktempdir()
        df = DataFrame((; x = collect(1:100), y = string.(1:100)))
        for c in (:uncompressed, :lz4, :zstd)
            path = joinpath(dir, "c_$c.arrow")
            sink_ipc(df, path; compression = c)
            df2 = read_ipc(path)
            @test df2[:x] == df[:x]
            @test df2[:y] == df[:y]
        end
    end

    @testset "sink_ipc compression_level tunes zstd output size" begin
        dir = mktempdir()
        words = ["the", "quick", "brown", "fox", "jumps", "over", "lazy", "dog", "and", "cat"]
        compressible = DataFrame((; s = [join(rand(words, 30), ' ') for _ in 1:20_000]))
        p1 = joinpath(dir, "zstd1.arrow")
        p22 = joinpath(dir, "zstd22.arrow")
        sink_ipc(compressible, p1; compression = :zstd, compression_level = 1)
        sink_ipc(compressible, p22; compression = :zstd, compression_level = 22)
        @test filesize(p22) < filesize(p1)
        @test read_ipc(p22)[:s] == compressible[:s]
    end

    @testset "sink_ipc record_batch_size accepted" begin
        dir = mktempdir()
        df = DataFrame((; x = collect(1:100)))
        path = joinpath(dir, "rb.arrow")
        sink_ipc(df, path; record_batch_size = 10)
        @test read_ipc(path)[:x] == df[:x]
        @test _ipc_batches(path) == fill(10, 10)
    end

    @testset "sink_ipc maintain_order preserves row order; false doesn't break correctness" begin
        dir = mktempdir()
        df = DataFrame((; x = collect(1:20)))
        path_ordered = joinpath(dir, "ordered.arrow")
        sink_ipc(df, path_ordered; maintain_order = true)
        @test read_ipc(path_ordered)[:x] == df[:x]

        path_unordered = joinpath(dir, "unordered.arrow")
        sink_ipc(df, path_unordered; maintain_order = false)
        @test Set(collect(read_ipc(path_unordered)[:x])) == Set(collect(df[:x]))
    end
end

# py-polars: io/test_lazy_ipc.py::test_sink_ipc_record_batch_size
@testset "sink_ipc record_batch_size" begin
    path = joinpath(mktempdir(), "f.ipc")
    df0 = DataFrame((; a = collect(0:99)))
    for n in (1, 2, 5, 7, 50, 99, 100, 101, 299, 300, 100_000), n_chunks in 1:3
        df = concat(fill(df0, n_chunks))
        sink_ipc(df, path; record_batch_size = n)
        @test collect(scan_ipc(path)) == df
        lengths = _ipc_batches(path)
        @test all(==(n), lengths[1:(end - 1)])
        @test lengths[end] <= n
        @test sum(lengths) == 100n_chunks
    end
end

# py-polars: io/test_lazy_ipc.py::test_scan_ipc_varying_block_metadata_len_c4812
@testset "scan_ipc of batches with metadata of different lengths" begin
    path = joinpath(mktempdir(), "f.ipc")
    for n_a in (1, 999), n_b in (1, 12, 13, 999), compression in (:uncompressed, :lz4, :zstd)
        df = DataFrame((; a = ["A"^n_a, "B"^n_b]))
        sink_ipc(df, path; compression, record_batch_size = 1)
        @test _ipc_batches(path) == [1, 1]
        @test collect(scan_ipc(path)) == df
    end
end

# py-polars: io/test_lazy_ipc.py::test_scan_ipc_compression_with_slice_26063
@testset "slice of a compressed IPC scan" begin
    path = joinpath(mktempdir(), "f.ipc")
    df = DataFrame((; a = collect(0:14), b = [string(i^3) for i in 0:14]))
    for record_batch_size in (nothing, 3), compression in (:uncompressed, :lz4, :zstd)
        sink_ipc(df, path; compression, record_batch_size)
        for (o, l) in ((0, 0), (0, 1), (0, 5), (4, 7), (-1, 1), (-5, 4))
            @test collect(slice(scan_ipc(path), o, l)) == slice(df, o, l)
        end
    end
end

# Upstream counts the record batches fetched in its verbose log and also scans the footer alone.
# py-polars: io/test_lazy_ipc.py::test_sink_ipc_custom_metadata, ::test_scan_ipc_slicing_and_count_with_custom_metadata, ::test_scan_ipc_fast_count_does_not_read_row_values, ::test_scan_ipc_slicing_and_count
@testset "slice and len of an IPC scan with several batches" begin
    len_of(lf) = collect(collect(select(lf, len()))[:len])
    dir = mktempdir()
    path = joinpath(dir, "a.ipc")
    df = DataFrame((; a = collect(0:36)))
    sink_ipc(df, path; record_batch_size = 10)
    @test _ipc_batches(path) == [10, 10, 10, 7]
    @test collect(slice(scan_ipc(path), 10, 10)) == DataFrame((; a = 10:19))
    @test len_of(scan_ipc(path)) == [37]

    two = mktempdir()
    three = mktempdir()
    foreach(i -> cp(path, joinpath(two, "$i.ipc")), 1:2)
    foreach(i -> cp(path, joinpath(three, "$i.ipc")), 1:3)
    @test len_of(scan_ipc(three)) == [111]
    for (o, l) in ((0, 0), (-1, 0), (1, 0), (-999, 1), (999, 1))
        @test size(collect(slice(scan_ipc(two), o, l)), 1) == 0
    end
    @test len_of(slice(scan_ipc(two), 47, 1)) == [1]
    @test len_of(slice(scan_ipc(two), 47, 999)) == [27]

    sink_ipc(DataFrame((; a = [0, 1, 2])), path; record_batch_size = 999)
    @test len_of(scan_ipc(path)) == [3]
    sink_ipc(DataFrame((; a = [0, 1, 2])), path; record_batch_size = 1)
    @test _ipc_batches(path) == [1, 1, 1]
    @test len_of(scan_ipc(path)) == [3]
    @test collect(slice(scan_ipc(path), 1, 1)) == DataFrame((; a = [1]))
end
