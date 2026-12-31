@testset "write_parquet options" begin
    df = DataFrame((; x = collect(1:200), y = string.(1:200)))
    dir = mktempdir()

    @testset "compression_level rejected for non-leveled algorithms" begin
        for c in (:uncompressed, :snappy, :lz4_raw, :lz4)
            @test_throws Exception write_parquet(
                joinpath(dir, "bad.parquet"), df; compression = c, compression_level = 3
            )
        end
    end

    @testset "statistics=false leaves the statistics out of the file" begin
        # distinct long strings, so that each row group's minimum and maximum take room
        long = DataFrame((; s = [string(i, pad = 6) * "x"^50 for i in 1:1000]))
        with, without = joinpath(dir, "stats.parquet"), joinpath(dir, "nostats.parquet")
        write_parquet(with, long; row_group_size = 100)
        write_parquet(without, long; row_group_size = 100, statistics = false)
        @test filesize(without) < filesize(with)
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
    Sys.iswindows() || @test filemode(path) & 0o777 == 0o640

    # through a symbolic link, the file it points to is replaced
    link = joinpath(dir, "link")
    symlink(path, link)
    write_csv(link, select(df, col("x") * 2))
    @test islink(link)
    @test read(path, String) == "x\n2\n4\n"

    for home in (Sys.iswindows() ? ("~/f", "~\\f") : ("~/f",))
        rm(path)
        withenv(() -> write_csv(home, df), "HOME" => dir, "USERPROFILE" => dir)
        @test read(path, String) == "x\n1\n2\n"
    end

    # one to a file that isn't there yet stays, and nothing else, if the write fails
    rm(path)
    @test_throws PolarsError sink_csv(select(lazy(DataFrame((; s = ["1", "x"]))), cast(col("s"), Int64)), link)
    @test readdir(dir) == ["link"] && islink(link)
    write_csv(link, df)
    @test read(path, String) == "x\n1\n2\n"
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
        # neither does one into a directory that is there already, or to a file
        existing = mktempdir()
        @test_throws PolarsError sink_parquet(keyed, PartitionByKey(existing; by = "g"))
        @test isempty(readdir(existing))
        file = joinpath(existing, "f")
        write(file, "contents")
        @test_throws PolarsError sink_parquet(lazy(DataFrame((; g = [1]))), PartitionByKey(file; by = "g"))
        @test read(file, String) == "contents"
        sink_parquet(with_columns(good, alias(col("x") % 3, "g")), PartitionByKey(joinpath(dir, "a", "b"); by = "g"))
        @test sort(readdir(joinpath(dir, "a", "b"))) == ["g=0", "g=1", "g=2"]
        @test readdir(dir) == ["a"]
        rm(joinpath(dir, "a"); recursive = true)
    end
    @test_throws PolarsError write_csv(joinpath(dir, "f"), DataFrame((; l = [[1, 2], [3]])))
    @test isempty(readdir(dir))
end

# Windows keeps the file of a sink that has failed until polars closes it, and nothing can be written there.
@testset "the file of a sink that has failed is closed" begin
    path = joinpath(mktempdir(), "f")
    late = select(lazy(DataFrame((; s = [string.(1:200_000); "x"]))), cast(col("s"), Int64))
    opened(fd) = try
        readlink(fd)
    catch
        "" # closed meanwhile
    end
    for sink in (sink_parquet, sink_csv, sink_ipc, sink_ndjson)
        @test_throws PolarsError sink(late, path)
        @test !ispath(path)
        isdir("/proc/self/fd") && @test !any(startswith(path), opened.(readdir("/proc/self/fd"; join = true)))
    end

    # So is that of one that didn't even start, because a query that was interrupted isn't over yet.
    started, go_on = Threads.Atomic{Bool}(false), Threads.Atomic{Bool}(false)
    waiting(s) = (started[] = true; timedwait(() -> go_on[], 60); s)
    waits = select(lazy(DataFrame((; x = [1]))), col("x") |> map_batches(waiting; return_type = Int64))
    query = @async collect(waits)
    try
        @test timedwait(() -> started[], 60) === :ok
        Polars.polars_interrupt_queries()
        @test_throws PolarsError sink_csv(waits, path)
        @test !ispath(path)
        isdir("/proc/self/fd") && @test !any(startswith(path), opened.(readdir("/proc/self/fd"; join = true)))
    finally
        go_on[] = true
    end
    @test timedwait(() -> istaskdone(query), 60) === :ok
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
    # polars merges the short parts at the start only, and doesn't split a long one after them
    parts(n) = concat([[frame(10) for _ in 1:5]; frame(n)])
    both = (; row_group_size = 100_000, data_page_size = 1024^2)
    path = joinpath(mktempdir(), "f")
    all_options = (
        (;), (; row_group_size = n), (; row_group_size = 10^9), (; data_page_size = 1000),
        (; data_page_size = 1024^2, row_group_size = 250_000), (; data_page_size = 4 * 1024^2, row_group_size = 250_000),
    )
    writes = [
        [() -> write_parquet(path, df; options...) for options in all_options]
        [() -> sink_parquet(df, path; options...) for options in all_options]
        [() -> write_parquet(path, parts(600_000)), () -> sink_parquet(parts(600_000), path)]
        [() -> write_parquet(path, parts(300_000); both...), () -> sink_parquet(parts(300_000), path; both...)]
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
    # The statistics are left out only if they would be wrong. A page of 1 MiB is enough for row groups of up
    # to 200_000 rows, but not for one of 300_000.
    function has_statistics(df; options...)
        sizes = map((true, false)) do statistics
            write_parquet(path, df; both..., options..., statistics)
            filesize(path)
        end
        return sizes[1] > sizes[2]
    end
    @test has_statistics(df)
    @test has_statistics(parts(300_000)) # which are split into row groups all the same
    @test !has_statistics(df; row_group_size = 300_000)

    dir = joinpath(mktempdir(), "parts")
    keyed = with_columns(df, alias(lit("k"), "key"))
    sink_parquet(keyed, PartitionByKey(dir; by = "key"); row_group_size = n)
    @test size(collect(filter(scan_parquet(dir), col("text") == "v0")), 1) == n ÷ 100
end

Sys.iswindows() || @testset "write_ipc to a pipe" begin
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

@testset "strings in a list are written as Python writes them" begin
    # pandas can't read a list of views, which polars writes unless it writes through a sink.
    df = DataFrame((; l = [["a", "b"], ["c"]]))
    path, sunk = tempname(), tempname()
    write_parquet(path, df)
    sink_parquet(lazy(df), sunk)
    from_io = sprint(write_parquet, df)
    @test read(path, String) == read(sunk, String) == from_io
    @test read_parquet(codeunits(from_io)) == df
end

@testset "a path that is a part of another string" begin
    df = DataFrame((; x = [1, 2], s = ["a", "b"]))
    dir = mktempdir()
    for (write, sink, read) in (
            (write_csv, sink_csv, read_csv), (write_parquet, sink_parquet, read_parquet), (write_ipc, sink_ipc, read_ipc),
            (write_ndjson, sink_ndjson, read_ndjson), (write_json, nothing, read_json),
        )
        file(name) = first(split(joinpath(dir, "$name.$write") * "|rest", '|'))::SubString
        new, frame_first, old, sunk = file.(("new", "frame first", "old", "sunk"))
        write(new, df)
        write(df, frame_first)
        write(old, head(df, 1))
        write(old, df) # over the one that is there
        for path in (new, frame_first, old)
            @test read(path) == df
        end
        sink === nothing && continue
        sink(lazy(df), sunk)
        @test read(sunk) == df
        sink(df, sunk)
        @test read(sunk) == df
    end
    partitions = first(split(joinpath(dir, "parts") * "|rest", '|'))
    sink_parquet(df, PartitionByKey(partitions; by = "s"))
    @test sort(read_parquet(joinpath(partitions, "**", "*.parquet")), "x")["x"] == [1, 2]
end
