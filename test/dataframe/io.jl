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

@testset "a write that fails leaves nothing behind" begin
    n = 200_000
    good = lazy(DataFrame((; x = 1:n)))
    s = string.(1:n)
    s[end - 1] = "not a number"
    late = select(lazy(DataFrame((; s))), cast(col("s"), Int64; strict = true)) # fails near the end
    dir = mktempdir()
    @testset "$sink" for (scan, sink) in (
            (scan_parquet, sink_parquet), (scan_csv, sink_csv), (scan_ipc, sink_ipc), (scan_ndjson, sink_ndjson),
        )
        @test_throws PolarsError sink(select(good, col("nope")), joinpath(dir, "f"))
        @test isempty(readdir(dir))
        # A sink that has failed must not go on writing to its file either, or creating it again.
        for i in 1:(sink === sink_parquet ? 60 : 10)
            @test_throws PolarsError sink(late, joinpath(dir, "f"))
            @test isempty(readdir(dir))
            sink(good, joinpath(dir, "f"))
            sleep(0.005)
            @test collect(collect(scan(joinpath(dir, "f")))[:x]) == 1:n
            rm(joinpath(dir, "f"))
        end
    end
    @testset "partitioned" begin
        keyed = with_columns(late, alias(col("s") % 3, "g"))
        for path in (joinpath(dir, "p"), joinpath(dir, "a", "b", "c"))
            @test_throws PolarsError sink_parquet(keyed, PartitionByKey(path; by = "g"))
            sleep(0.01)
            @test isempty(readdir(dir))
        end
        sink_parquet(with_columns(good, alias(col("x") % 3, "g")), PartitionByKey(joinpath(dir, "a", "b"); by = "g"))
        @test sort(readdir(joinpath(dir, "a", "b"))) == ["g=0", "g=1", "g=2"]
        @test readdir(dir) == ["a"]
        rm(joinpath(dir, "a"); recursive = true)
    end
    @test_throws PolarsError write_csv(joinpath(dir, "f"), DataFrame((; l = [[1, 2], [3]])))
    @test isempty(readdir(dir))
end

# polars 0.55 ignored that the last part of a CSV or NDJSON file couldn't be written.
ispath("/dev/full") && @testset "a full disk is an error" begin
    for sink in (sink_parquet, sink_csv, sink_ipc, sink_ndjson), n in (1, 100_000)
        @test_throws "os error 28" sink(DataFrame((; x = 1:n)), "/dev/full")
    end
    for write_ in (write_parquet, write_csv, write_ipc, write_json, write_ndjson)
        @test_throws Union{PolarsError, SystemError} write_("/dev/full", DataFrame((; x = 1:100_000)))
    end
end

# polars 0.55 writes a wrong null count for a dictionary encoded column of more than one page.
@testset "filter a parquet file with many missing values" begin
    frame(n) = DataFrame(
        (;
            text = [isodd(i) ? missing : "v$(i % 100)" for i in 1:n], int = [isodd(i) ? missing : i % 100 for i in 1:n],
            row = 1:n,
        )
    )
    n = 400_000
    df = frame(n)
    # polars merges the short parts at the start only
    parts = concat([[frame(10) for _ in 1:5]; frame(600_000)])
    path = joinpath(mktempdir(), "f")
    all_options = (
        (;), (; row_group_size = n), (; row_group_size = 10^9), (; data_page_size = 1000),
        (; data_page_size = 1024^2, row_group_size = 250_000), (; data_page_size = 4 * 1024^2, row_group_size = 250_000),
    )
    writes = [
        [() -> write_parquet(path, df; options...) for options in all_options]
        [() -> sink_parquet(df, path; options...) for options in all_options]
        [() -> write_parquet(path, parts), () -> sink_parquet(parts, path)]
    ]
    for write_ in writes
        write_()
        total = size(collect(scan_parquet(path)), 1)
        for (column, value) in (("text", "v0"), ("int", 0))
            found(predicate) = size(collect(select(filter(scan_parquet(path), predicate), col("row"))), 1)
            @test found(col(column) == lit(value)) == total ÷ 100
            @test found(is_not_null(col(column))) == found(is_null(col(column))) == total ÷ 2
        end
    end
    dir = joinpath(mktempdir(), "parts")
    keyed = with_columns(df, alias(lit("k"), "key"))
    sink_parquet(keyed, PartitionByKey(dir; by = "key"); row_group_size = n)
    @test size(collect(filter(scan_parquet(dir), col("text") == "v0")), 1) == n ÷ 100
end

@testset "write_ipc to a pipe" begin
    df = DataFrame((; x = 1:3, s = ["a", "b", "c"]))
    path, copy = joinpath(mktempdir(), "pipe"), tempname()
    for kwargs in ((;), (; record_batch_size = 2))
        run(`mkfifo $path`)
        reader = run(pipeline(`cat $path`; stdout = copy); wait = false)
        write_ipc(path, df; kwargs...)
        wait(reader)
        @test read_ipc(copy) == df
        rm(path)
    end
end

@testset "a partition can't be written outside of the target" begin
    dir = mktempdir()
    df = DataFrame(NamedTuple{(Symbol("../../up"), :x)}(([1, 2], [1, 2])))
    @test_throws "is not inside of" sink_parquet(df, PartitionByKey(joinpath(dir, "a", "b"); by = "../../up"))
    @test isempty(readdir(dir))
end

@testset "write_ipc of categoricals in several chunks" begin
    path = joinpath(mktempdir(), "f")
    s = string.("s", (1:3_000) .% 700)
    df = select(DataFrame((; s, i = 1:3_000)), cast_categorical(col("s")), col("i"))
    write_parquet(path, df; row_group_size = 1_000)
    parts = read_parquet(path)
    write_ipc(path, parts)
    back = collect(scan_ipc(path))
    @test collect(back[:s]) == s
    @test collect(back[:i]) == 1:3_000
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
