# py-polars: io/test_lines.py
@testset "scan_lines and read_lines" begin
    lines(source; options...) = collect(read_lines(source; options...)[1])
    mktempdir() do dir
        a, b = joinpath(dir, "a.txt"), joinpath(dir, "b.txt")
        write(a, "first\r\nsecond, \"q\"\n\n  tab\t\nlast")
        write(b, "é\nü\n")
        @test names(read_lines(a)) == ["line"]
        @test lines(a) == ["first", "second, \"q\"", "", "  tab\t", "last"]
        @test lines(joinpath(dir, "*.txt")) == [lines(a); "é"; "ü"]
        @test lines([b, a]; n_rows = 3) == ["é", "ü", "first"]
        out = read_lines([b, a]; name = :l, row_index_name = "i", row_index_offset = 2, include_file_paths = "path")
        @test names(out) == ["i", "l", "path"]
        @test collect(out["i"])[1:2] == [2, 3]
        @test first(collect(out["path"])) == polars_path(b)
        @test collect(select(filter(scan_lines(a), col("line") |> Strings.contains("s")), Polars.len()))[1, 1] == 3
        @test_throws PolarsError lines(joinpath(dir, "none.txt"))
    end
    @test lines(IOBuffer("x\ny\r\n")) == lines(Vector{UInt8}("x\ny")) == ["x", "y"]
    @test lines(UInt8[]) == []
    @test_throws PolarsError lines(UInt8[0xff, 0x0a])
end
