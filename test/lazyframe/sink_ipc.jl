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
        text = DataFrame((; s = ["abcdefghij"^3 * string(i) for i in 1:5000]))
        for write_ in ((path; options...) -> sink_ipc(text, path; options...), (path; options...) -> open(io -> write_ipc(io, text; options...), path, "w"))
            size_with(; options...) = (path = tempname(); write_(path; options...); filesize(path))
            @test size_with(; compression = :zstd) < size_with(; compression = :lz4) < size_with(; compression = :uncompressed)
            @test size_with(; compression = :zstd, compression_level = 1) != size_with(; compression = :zstd, compression_level = 22)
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

    @testset "sink_ipc maintain_order=false still writes every row" begin
        dir = mktempdir()
        df = DataFrame((; x = collect(1:20)))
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
