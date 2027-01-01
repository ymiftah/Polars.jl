# Offsets are 0-based. `slice` has no default length, so upstream's `None` is written as `typemax(Int)`.

@testset "slice and limit" begin
    # py-polars: operations/test_slice.py::test_python_slicing_data_frame
    df = DataFrame((; a = [1, 2, 3], b = ["a", "b", "c"]))
    for (offset, len, a, b) in [
            (1, 10, [2, 3], ["b", "c"]), (1, 2, [2, 3], ["b", "c"]),
            (1, typemax(Int), [2, 3], ["b", "c"]), (-5, 4, [1, 2], ["a", "b"]),
        ]
        r = slice(df, offset, len)
        @test r[:a] == a
        @test r[:b] == b
    end

    # py-polars: operations/test_slice.py::test_python_slicing_series
    s = DataFrame((; a = UInt8.(0:5)))
    for (offset, len, expected) in [
            (2, 3, [2, 3, 4]), (-2, typemax(Int32), [4, 5]),
        ]
        @test select(s, slice(col("a"), offset, len))[:a] == expected
    end

    @test limit(DataFrame((; a = 0:9)), -7)[:a] == 0:2
end

# As `head`, `tail` and `slice` of Python's DataFrame. Those of a LazyFrame refuse a negative number.
@testset "a negative number of rows leaves out that many" begin
    df = DataFrame((; a = 1:5))
    rows(x) = collect(x["a"])
    @test rows(head(df, -1)) == 1:4 && rows(tail(df, -1)) == 2:5
    @test rows(limit(df, -2)) == 1:3 && rows(limit(DataFrame((; a = 1:9)))) == 1:5
    @test isempty(rows(head(df, -5))) && isempty(rows(tail(df, -9)))
    @test rows(slice(df, 1, -1)) == 2:4 && rows(slice(df, 0, -2)) == 1:3
    @test isempty(rows(slice(df, 3, -4)))
    # Python returns all rows from the offset on here.
    @test rows(slice(df, -3, -1)) == 3:4 && rows(slice(df, -4, -2)) == 2:3 && rows(slice(df, -9, -2)) == 1:3
    @test isempty(rows(slice(df, -2, -2))) && isempty(rows(slice(df, -1, -3))) && isempty(rows(slice(df, 7, -1)))
    @test rows(slice(df, 2)) == 3:5 && rows(slice(df, -2)) == 4:5 && rows(collect(slice(lazy(df), 2))) == 3:5
    @test_throws ArgumentError head(lazy(df), -1)
    @test_throws ArgumentError tail(lazy(df), -1)
    @test_throws ArgumentError slice(lazy(df), 0, -1)
end
