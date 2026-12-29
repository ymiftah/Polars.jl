# Reading a file that is in memory: a `Vector{UInt8}` or an `IO`, in the place of a path.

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
    @test names(read_csv(csv; new_columns = ["p"], schema_overrides = Dict("b" => String))) == ["p", "b"]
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
