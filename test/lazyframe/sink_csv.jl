@testset "sink_csv" begin
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [1, 2, 10, 20, 30]))
    dir = mktempdir()

    pipeline(lf) = filter(lf, col("x") .> 1) |> x -> select(x, col("g"), (col("x") * 2) |> alias("x2"))

    # reference: eager collect -> write -> read
    ref_path = joinpath(dir, "ref.csv")
    write_csv(ref_path, collect(pipeline(lazy(df))))
    ref = read_csv(ref_path)

    # sink_csv: same pipeline, out-of-core write
    sink_path = joinpath(dir, "sunk.csv")
    sink_csv(pipeline(lazy(df)), sink_path)
    sunk = read_csv(sink_path)

    @test size(sunk) == size(ref)
    @test sunk[:g] == ref[:g]
    @test sunk[:x2] == ref[:x2]

    # DataFrame entry point agrees
    sink_path2 = joinpath(dir, "sunk_eager.csv")
    sink_csv(df, sink_path2)
    @test read_csv(sink_path2)[:g] == df[:g]
    @test read_csv(sink_path2)[:x] == df[:x]
end

@testset "sink_csv options" begin
    # `y` uses non-numeric-looking strings deliberately -- CSV has no explicit schema, so a
    # string column of purely numeric-looking values (e.g. "1", "2", ...) round-trips back as an
    # inferred integer column, losing the original string dtype. Not a compression concern.
    df = DataFrame((; x = collect(1:50), y = ["v$i" for i in 1:50]))
    dir = mktempdir()

    @testset "include_bom prefixes a UTF-8 BOM" begin
        path = joinpath(dir, "bom.csv")
        sink_csv(df, path; include_bom = true)
        @test read(path)[1:3] == [0xef, 0xbb, 0xbf]
    end

    @testset "null_value" begin
        path = joinpath(dir, "nulls.csv")
        sink_csv(DataFrame((; a = [1, missing, 3])), path; null_value = "NULL")
        @test occursin("NULL", read(path, String))
    end

    @testset "line_terminator" begin
        path = joinpath(dir, "crlf.csv")
        sink_csv(DataFrame((; a = [1, 2])), path; line_terminator = "\r\n")
        @test occursin("\r\n", read(path, String))
    end

    @testset "date_format" begin
        path = joinpath(dir, "dates.csv")
        sink_csv(DataFrame((; d = [Date(2024, 1, 1), Date(2024, 1, 2)])), path; date_format = "%Y/%m/%d")
        @test occursin("2024/01/01", read(path, String))
    end

    @testset "maintain_order preserves row order; false doesn't break correctness" begin
        path_ordered = joinpath(dir, "ordered.csv")
        sink_csv(df, path_ordered; maintain_order = true)
        @test read_csv(path_ordered)[:x] == df[:x]

        path_unordered = joinpath(dir, "unordered.csv")
        sink_csv(df, path_unordered; maintain_order = false)
        @test Set(collect(read_csv(path_unordered)[:x])) == Set(collect(df[:x]))
    end
end

@testset "write_csv rejects cloud URIs instead of silently writing a local file" begin
    df = DataFrame((; x = [1, 2, 3]))
    dir = mktempdir()

    err = nothing
    cd(dir) do
        try
            write_csv("s3://some-bucket/out.csv", df)
        catch e
            err = e
        end
    end
    @test err !== nothing
    @test occursin("sink_csv", sprint(showerror, err))
    @test isempty(readdir(dir))
    @test !isdir(joinpath(dir, "s3:"))

    # a plain local path takes the same entry point and still writes normally
    local_path = joinpath(dir, "out.csv")
    write_csv(local_path, df)
    @test read_csv(local_path)[:x] == df[:x]
end

# py-polars: io/test_csv.py::test_datetime_format, ::test_time_format
@testset "sink_csv: datetime_format and time_format" begin
    df = DataFrame((; dt = [DateTime(2022, 1, 2), missing], t = [Time(16, 15, 30), missing]))
    path = joinpath(mktempdir(), "formats.csv")
    sink_csv(df, path; datetime_format = "%F %T%.3f", time_format = "%R")
    @test read(path, String) == "dt,t\n2022-01-02 00:00:00.000,16:15\n,\n"
    sink_csv(filter(df, lit(false)), path; datetime_format = "%Y", time_format = "%R")
    @test read(path, String) == "dt,t\n"
end
