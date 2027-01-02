# Reading what isn't a single path: a `Vector{UInt8}` or an `IO` with the contents of a file, or several paths.

# py-polars: io/test_scan.py::test_scan_in_memory, io/test_parquet.py::test_read_parquet_binary_bytes
# py-polars: io/test_csv.py::test_empty_bytes
@testset "reading from memory" begin
    df = DataFrame((; x = [1, 2, missing, 4], s = ["a", "é", "c", "d"]))
    bytes_of(write, options...) = (io = IOBuffer(); write(io, df, options...); take!(io))
    formats = (
        (read_csv, scan_csv, bytes_of(write_csv)), (read_parquet, scan_parquet, bytes_of(write_parquet)),
        (read_ipc, scan_ipc, bytes_of(write_ipc)), (read_ndjson, scan_ndjson, bytes_of(write_ndjson)),
    )
    @testset "$(nameof(read))" for (read, scan, bytes) in formats
        @test read(bytes) == df
        @test read(IOBuffer(bytes)) == df
        @test read(view(bytes, :)) == df
        path = tempname()
        write(path, bytes)
        @test open(read, path) == df
        # an option, and a query on top of the scan, in both engines
        lf = scan(bytes; n_rows = 3, row_index_name = "i")
        @test Polars.collect_schema(lf).names == (:i, :x, :s)
        for engine in (:default, :streaming)
            out = collect(select(filter(lf, col("x") > 1), "i", "s"); engine)
            @test collect(out[:i]) == [1] && collect(out[:s]) == ["é"]
        end
        # the query has the bytes it was made from, whatever happens to the vector
        lf = let copied = copy(bytes)
            scanned = scan(copied)
            fill!(copied, 0x00)
            scanned
        end
        @test collect(lf) == df
        @test_throws PolarsError read(UInt8[])
        read === read_csv || @test_throws PolarsError read(Vector{UInt8}("abc\x00"))
        @test_throws ArgumentError read(bytes; storage_options = Dict("aws_region" => "us-east-1"))
    end
    @test read_json(bytes_of(write_json)) == df
    @test read_json(IOBuffer(bytes_of(write_json)); schema_overrides = Dict("x" => Float64))[:x][1] === 1.0
    @test_throws PolarsError read_json(UInt8[])
    # the options that the other entry point of CSV has
    csv = codeunits("a,b\n1,2\n")
    @test names(read_csv(csv; new_columns = ["p", "q"], schema_overrides = Dict("q" => String))) == ["p", "q"]
    @test_throws PolarsError read_csv(csv; new_columns = ["p"])
    @test read_csv(csv; schema_overrides = Dict("b" => String))[:b] == ["2"]
    @test collect(scan_csv(csv; include_file_paths = "path"))[:path] == ["in-mem"]
    # a string is a path, and text in its place says what to pass
    for read in (read_csv, read_json, read_ndjson, read_parquet, read_ipc)
        err = try
            read("a,b\n1,2\n")
        catch e
            e
        end
        @test err isa ArgumentError && contains(err.msg, "IOBuffer(text)")
        @test_throws "not a value of type `Nothing`" read(nothing)
    end
end

# py-polars: io/test_multiscan.py::test_include_file_paths, ::test_multiscan_row_index,
# io/test_lazy_parquet.py::test_parquet_different_schema
@testset "a list of paths" begin
    dir = mktempdir()
    frames = [DataFrame((; x = [i, 10i], s = ["é$i", "b"])) for i in 1:3]
    for (write, read, scan) in (
            (write_csv, read_csv, scan_csv), (write_parquet, read_parquet, scan_parquet),
            (write_ipc, read_ipc, scan_ipc), (write_ndjson, read_ndjson, scan_ndjson),
        )
        paths = [joinpath(dir, "é $i $(nameof(write))") for i in 1:3]
        foreach(write, paths, frames)
        @test read(paths) == concat(frames)
        @test read(paths[[3, 1]]) == concat(frames[[3, 1]]) # in the order of the list
        @test read(paths[2:2]) == read(paths[2]) == frames[2]
        @test read(view(paths, 1:2)) == read(split(join(paths[1:2], ","), ",")) == concat(frames[1:2])
        df = collect(scan(paths; row_index_name = "i", n_rows = 5, include_file_paths = "path"))
        @test df["i"] == 0:4 && df["path"] == polars_path.(paths[[1, 1, 2, 2, 3]])
        @test collect(select(filter(scan(paths), col("x") >= 20), "x"); engine = :streaming)["x"] == [20, 30]
        @test_throws ArgumentError read(String[])
        @test_throws "not a value of type `Nothing`" read(Union{Nothing, String}[paths[1], nothing])
        @test_throws PolarsError read([paths[1], joinpath(dir, "not there")])
    end
    write_csv(joinpath(dir, "other"), DataFrame((; y = [1])))
    @test_throws PolarsError read_csv([joinpath(dir, "é 1 write_csv"), joinpath(dir, "other")])
    @test_throws ArgumentError read_json([joinpath(dir, "é 1 write_ndjson")])
end
