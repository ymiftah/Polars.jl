# Ports of py-polars' operations/test_queries.py.

@testset "queries: casts of times before the epoch" begin
    # py-polars: operations/test_queries.py::test_temporal_downcasts, ::test_temporal_time_casts
    base = select(DataFrame((; a = [-1, 0, 1])), cast(col("a"), DateTime))
    physical(expr) = collect(select(base, cast(expr, Int64))["a"])
    @test physical(col("a")) == [-1, 0, 1]
    for expr in (Dt.date(col("a")), cast(col("a"), Date))
        @test collect(select(base, expr)["a"]) == [Date(1969, 12, 31), Date(1970, 1, 1), Date(1970, 1, 1)]
    end
    ms = cast(col("a"), DateTime; time_unit = :ms)
    @test physical(ms) == [-1, 0, 0]
    @test collect(select(base, ms)["a"]) == [DateTime(1969, 12, 31, 23, 59, 59, 999), DateTime(1970), DateTime(1970)]
    for expr in (Dt.time(col("a")), cast(col("a"), Dates.Time))
        @test collect(select(base, expr)["a"]) ==
            [Time(23, 59, 59, 999, 999), Time(0), Time(0, 0, 0, 0, 1)]
    end
end
