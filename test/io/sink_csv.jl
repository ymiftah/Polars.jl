@testset "sink_csv options" begin
    df = DataFrame((; x = collect(1:50)))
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

    @testset "float_precision" begin
        path = joinpath(dir, "float.csv")
        sink_csv(DataFrame((; a = [1.23456])), path; float_precision = 2)
        @test read(path, String) == "a\n1.23\n"
    end

    @testset "maintain_order=false still writes every row" begin
        path_unordered = joinpath(dir, "unordered.csv")
        sink_csv(df, path_unordered; maintain_order = false)
        @test Set(collect(read_csv(path_unordered)[:x])) == Set(collect(df[:x]))
    end
end

@testset "write_csv takes cloud URIs for the cloud, not for a local file" begin
    df = DataFrame((; x = [1, 2, 3]))
    dir = mktempdir()

    cd(dir) do
        # Nobody listens there, so this fails without leaving the machine.
        options = Dict(
            "aws_endpoint_url" => "http://127.0.0.1:9", "aws_allow_http" => "true", "aws_region" => "us-east-1",
            "aws_access_key_id" => "a", "aws_secret_access_key" => "b", "max_retries" => "0",
        )
        @test_throws PolarsError write_csv("s3://some-bucket/out.csv", df; storage_options = options)
    end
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
