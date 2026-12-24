alleq(a, b) = length(a) == length(b) && all(isequal(a[i], b[i]) for i in eachindex(a))

@testset "Date" begin
    dates = [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3)]
    df = DataFrame((; d = dates))

    @test Polars.schema(df).types == (Date,)
    @test df[:d] == dates

    path = write_temp_parquet(df)
    df2 = read_parquet(path)
    @test df2[:d] == dates
end

@testset "parquet round-trip across dtypes" begin
    df = DataFrame(
        (;
            i = [1, 2, 3, missing],
            f = [1.5, 2.5, missing, 4.5],
            b = [true, false, true, missing],
            s = ["a", "b", missing, "d"],
            d = [Date(2024, 1, 1), Date(2024, 1, 2), missing, Date(2024, 1, 4)],
            dt = [DateTime(2024, 1, 1, 1), missing, DateTime(2024, 1, 1, 3), DateTime(2024, 1, 1, 4)],
        )
    )

    path = write_temp_parquet(df)
    df2 = read_parquet(path)

    @test size(df2) == size(df)
    @test alleq(df2[:i], df[:i])
    @test alleq(df2[:f], df[:f])
    @test alleq(df2[:b], df[:b])
    @test alleq(df2[:s], df[:s])
    @test alleq(df2[:d], df[:d])
    @test alleq(df2[:dt], df[:dt])
end

@testset "write_parquet options" begin
    df = DataFrame((; x = collect(1:200), y = string.(1:200)))
    dir = mktempdir()

    @testset "compression round-trips for every algorithm" begin
        for c in (:uncompressed, :snappy, :gzip, :brotli, :zstd, :lz4_raw)
            path = joinpath(dir, "c_$c.parquet")
            write_parquet(path, df; compression = c)
            df2 = read_parquet(path)
            @test df2[:x] == df[:x]
            @test df2[:y] == df[:y]
        end
    end

    @testset "compression_level rejected for non-leveled algorithms" begin
        for c in (:uncompressed, :snappy, :lz4_raw)
            @test_throws Exception write_parquet(
                joinpath(dir, "bad.parquet"), df; compression = c, compression_level = 3
            )
        end
    end

    @testset "compression_level tunes zstd output size" begin
        # Needs data that's redundant enough for zstd to work with but not so uniform that
        # parquet's own dictionary/RLE encoding collapses it before compression level matters —
        # distinct random word combinations from a small shared vocabulary fit that shape.
        words = ["the", "quick", "brown", "fox", "jumps", "over", "lazy", "dog", "and", "cat"]
        compressible = DataFrame((; s = [join(rand(words, 30), ' ') for _ in 1:20_000]))
        p1 = joinpath(dir, "zstd1.parquet")
        p22 = joinpath(dir, "zstd22.parquet")
        write_parquet(p1, compressible; compression = :zstd, compression_level = 1)
        write_parquet(p22, compressible; compression = :zstd, compression_level = 22)
        @test filesize(p22) < filesize(p1)
        @test read_parquet(p22)[:s] == compressible[:s]
    end

    @testset "statistics=false still round-trips" begin
        path = joinpath(dir, "nostat.parquet")
        write_parquet(path, df; statistics = false)
        @test read_parquet(path)[:x] == df[:x]
    end

    @testset "row_group_size / data_page_size accepted" begin
        path = joinpath(dir, "rg.parquet")
        write_parquet(path, df; row_group_size = 50, data_page_size = 1024)
        df2 = read_parquet(path)
        @test size(df2) == size(df)
    end
end

@testset "write_csv options" begin
    df = DataFrame((; x = [1, 2, 3], y = ["a", "b", "c"], d = [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3)]))
    dir = mktempdir()

    @testset "separator / quote_char / quote_style" begin
        path = joinpath(dir, "sep.csv")
        write_csv(path, df; separator = ';', quote_style = :always)
        content = read(path, String)
        @test occursin(";", content)
        @test occursin("\"1\"", content) # quote_style=:always quotes every field
        @test read_csv(path; separator = ';')[:x] == df[:x]
    end

    @testset "include_header=false" begin
        path = joinpath(dir, "noheader.csv")
        write_csv(path, df; include_header = false)
        @test !occursin("x", first(split(read(path, String), '\n')))
    end

    @testset "null_value" begin
        path = joinpath(dir, "nulls.csv")
        write_csv(path, DataFrame((; a = [1, missing, 3])); null_value = "NULL")
        @test occursin("NULL", read(path, String))
    end

    @testset "date_format" begin
        path = joinpath(dir, "dates.csv")
        write_csv(path, df; date_format = "%Y/%m/%d")
        @test occursin("2024/01/01", read(path, String))
    end

    @testset "float_precision" begin
        path = joinpath(dir, "prec.csv")
        write_csv(path, DataFrame((; f = [1.23456])); float_precision = 2)
        @test occursin("1.23", read(path, String))
    end
end

@testset "DataFrame getindex" begin
    df = DataFrame((; a = [10, 20, 30], b = ["x", "y", "z"]))

    # Symbol and String column indexing are equivalent
    @test df[:a] == df["a"]
    @test df[2, :a] == df[2, "a"]

    # out-of-bounds row index raises a catchable error
    @test_throws Exception df[100, :a]

    # negative row index also raises (no negative-index support -- errors, doesn't wrap around)
    @test_throws Exception df[-1, :a]
end

const WRITERS = (write_parquet, write_csv, write_ipc, write_json, write_ndjson)

"""An `IO` whose writes fail with `exception`."""
struct FailingIO{E <: Exception} <: IO
    exception::E
end
Base.unsafe_write(io::FailingIO, ::Ptr{UInt8}, ::UInt) = throw(io.exception)
Base.write(io::FailingIO, ::UInt8) = throw(io.exception)

@testset "writing to any kind of IO" begin
    df = DataFrame((; x = 1:1000, s = string.(1:1000)))
    for write_ in WRITERS
        # `devnull` is an immutable without fields: there is no object to pass a pointer to
        @test write_(devnull, df) === nothing
        # The IO's own exception is what comes out, whatever type it has.
        @test_throws InterruptException write_(FailingIO(InterruptException()), df)
        @test_throws "disk on fire" write_(FailingIO(ErrorException("disk on fire")), df)
    end
end

@testset "a file is replaced only once writing it has succeeded" begin
    dir = mktempdir()
    path = joinpath(dir, "f")
    write(path, "old contents")
    # a CSV can't hold a list
    @test_throws PolarsError write_csv(path, DataFrame((; l = [[1, 2], [3]])))
    @test read(path, String) == "old contents"
    @test readdir(dir) == ["f"]

    df = DataFrame((; x = [1, 2]))
    chmod(path, 0o640)
    write_csv(path, df)
    @test read(path, String) == "x\n1\n2\n"
    @test readdir(dir) == ["f"]
    @test filemode(path) & 0o777 == 0o640

    # through a symbolic link, the file it points to is replaced
    link = joinpath(dir, "link")
    symlink(path, link)
    write_csv(link, select(df, col("x") * 2))
    @test islink(link)
    @test read(path, String) == "x\n2\n4\n"
end

@testset "a sink can replace a file its own query reads" begin
    n = 50_000
    df = DataFrame((; x = 1:n, s = "s" .* string.(1:n)))
    for (write_, scan, sink) in (
            (write_parquet, scan_parquet, sink_parquet), (write_csv, scan_csv, sink_csv),
            (write_ipc, scan_ipc, sink_ipc), (write_ndjson, scan_ndjson, sink_ndjson),
        )
        path = joinpath(mktempdir(), "f")
        write_(path, df)
        sink(filter(scan(path), col("x") > 10), path)
        @test collect(collect(scan(path))[:x]) == 11:n
        @test readdir(dirname(path)) == ["f"]

        # and a query that fails half-way leaves it as it was
        before = read(path)
        @test_throws PolarsError sink(select(scan(path), cast(col("s"), Int64; strict = true)), path)
        @test read(path) == before
        @test readdir(dirname(path)) == ["f"]
    end
end

@testset "a partitioned sink can write into the directory its own query reads" begin
    dir = mktempdir()
    df = DataFrame((; g = repeat(["a", "b"], 5000), x = 1:10_000))
    sink_parquet(df, PartitionByKey(dir; by = "g"))
    scan() = scan_parquet(joinpath(dir, "**", "*.parquet"); hive_partitioning = true)
    sink_parquet(select(scan(), col("g"), col("x") + 1), PartitionByKey(dir; by = "g"))
    @test sort(collect(collect(scan())[:x])) == 2:10_001
    @test sort(readdir(dir)) == ["g=a", "g=b"]
end
