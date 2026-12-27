@testset "describe" begin
    df = DataFrame(
        (;
            x = [1, 2, 3, 4, missing],
            s = ["a", "b", "b", "c", "c"],
            d = [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3), Date(2024, 1, 4), Date(2024, 1, 5)],
        )
    )
    r = describe(df)

    @test size(r) == (9, 4)
    @test r[:statistic] == ["count", "null_count", "mean", "std", "min", "25%", "50%", "75%", "max"]

    function stat(name)
        i = findfirst(==(name), r[:statistic])
        return (r[:x][i], r[:s][i], r[:d][i])
    end

    # numeric column: full stat set, correctly stringified
    @test parse(Int, stat("count")[1]) == 4
    @test parse(Int, stat("null_count")[1]) == 1
    @test parse(Float64, stat("mean")[1]) ≈ 2.5
    @test parse(Float64, stat("std")[1]) ≈ sqrt(5 / 3)
    @test parse(Int, stat("min")[1]) == 1
    @test parse(Int, stat("max")[1]) == 4

    # string column: mean/std/percentiles are missing, min/max/count/null_count still apply
    @test parse(Int, stat("count")[2]) == 5
    @test parse(Int, stat("null_count")[2]) == 0
    @test ismissing(stat("mean")[2])
    @test ismissing(stat("std")[2])
    @test ismissing(stat("25%")[2])
    @test stat("min")[2] == "a"
    @test stat("max")[2] == "c"

    # date column: same reduced stat set as string, but min/max are still meaningful
    @test ismissing(stat("mean")[3])
    @test stat("min")[3] == "2024-01-01"
    @test stat("max")[3] == "2024-01-05"

    # custom percentiles
    r2 = describe(df; percentiles = [0.1, 0.9])
    @test r2[:statistic] == ["count", "null_count", "mean", "std", "min", "10%", "90%", "max"]

    # empty percentiles: drops all percentile rows, leaves the rest of the stat set intact
    r3 = describe(df; percentiles = Float64[])
    @test r3[:statistic] == ["count", "null_count", "mean", "std", "min", "max"]

    # fractional percentiles must keep their distinguishing precision in the label -- 99.9% and
    # 99.99% previously both rounded to the same "100%" (a real bug, fixed alongside this test;
    # py-polars test_df_describe_quantile_precision)
    r4 = describe(df; percentiles = [0.99, 0.999, 0.9999])
    @test all(in(collect(r4[:statistic])), ["99%", "99.9%", "99.99%"])
    @test length(unique(collect(r4[:statistic]))) == length(r4[:statistic])  # no more label collisions
end

# py-polars: dataframe/test_describe.py::test_df_describe_empty_column, ::test_df_describe_empty, ::test_df_describe_quantile_precision
@testset "describe edge cases (py-polars test_df_describe_empty_column, test_df_describe_empty)" begin
    # a 0-row frame with a real (typed) schema still describes cleanly: count/null_count are 0,
    # everything else is `missing` rather than an error
    df_empty_col = DataFrame((; a = Int64[]))
    r = describe(df_empty_col)
    @test collect(r[:statistic]) == ["count", "null_count", "mean", "std", "min", "25%", "50%", "75%", "max"]
    @test r[:a][1] == "0" && r[:a][2] == "0"  # count, null_count
    @test all(ismissing, collect(r[:a])[3:end])

    # a frame without columns has nothing to describe
    @test_throws ArgumentError describe(DataFrame(NamedTuple()))
end

@testset "describe: Duration columns, and a column of the frame's own named \"statistic\"" begin
    r = describe(DataFrame((; d = [Second(1), Second(3)], t = [Time(1), Time(2)])))
    row(name) = findfirst(==(name), r[:statistic])
    @test r[:d][row("min")] == "1s"
    @test r[:d][row("max")] == "3s"
    @test r[:t][row("max")] == "02:00:00"

    @test_throws "a column named \"statistic\"" describe(DataFrame((; statistic = [1, 2], x = [1, 2])))
end

# py-polars: dataframe/test_describe.py::test_df_describe
@testset "describe: every dtype" begin
    df = DataFrame(
        (;
            a = [1.0, 2.8, 3.0], b = [4, 5, missing], c = [true, false, true], d = [missing, "b", "c"],
            e = ["usd", "eur", missing],
            f = [DateTime(2020, 1, 1, 10, 30), DateTime(2021, 7, 5, 15), DateTime(2022, 12, 31, 20, 30)],
            g = [Date(2020, 1, 1), Date(2021, 7, 5), Date(2022, 12, 31)],
            h = [Time(10, 30), Time(15), Time(20, 30)], i = [Second(1), Second(2), Second(3)],
        )
    )
    df = with_columns(df, cast_categorical(col("e")) |> alias("e"))
    r = describe(df)
    @test names(r) == ["statistic"; names(df)]
    column(name) = collect(r[name])
    a = column("a")
    @test parse.(Float64, a) ≈ [3, 0, 2.2666666666666666, 1.1015141094572205, 1, 2.8, 2.8, 3, 3]
    @test parse.(Float64, column("b")) ≈ [2, 1, 4.5, 0.7071067811865476, 4, 4, 5, 5, 5]
    # mean and percentiles are missing for non-numeric columns, where py-polars fills the mean of
    # Boolean and temporal columns and the percentiles of temporal ones
    ordered(count, nulls, lo, hi) = [count, nulls, missing, missing, lo, missing, missing, missing, hi]
    @test isequal(column("c"), ordered("3", "0", "false", "true"))
    @test isequal(column("d"), ordered("2", "1", "b", "c"))
    @test isequal(column("f"), ordered("3", "0", "2020-01-01 10:30:00.000000", "2022-12-31 20:30:00.000000"))
    @test isequal(column("g"), ordered("3", "0", "2020-01-01", "2022-12-31"))
    @test isequal(column("h"), ordered("3", "0", "10:30:00", "20:30:00"))
    @test isequal(column("i"), ordered("3", "0", "1s", "3s"))
    @test isequal(column("e"), ordered("2", "1", missing, missing))

    @test_throws MethodError describe(lazy(df))
end

# py-polars: dataframe/test_describe.py::test_df_describe_nested, ::test_df_describe_custom_percentiles, ::test_df_describe_no_percentiles
@testset "describe: nested columns and chosen percentiles" begin
    s = Union{Missing, @NamedTuple{x::Int, y::Int}}[(x = 1, y = 2), (x = 3, y = 4), (x = 1, y = 2), missing]
    nested = DataFrame((; var"struct" = s, list = [[1, 2], [3, 4], [1, 2], missing]))
    r = describe(nested)
    for name in names(nested)
        @test isequal(collect(r[name]), ["3"; "1"; fill(missing, 7)])
    end

    df = DataFrame((; numeric = [1, 2, 1, missing]))
    r = describe(df; percentiles = [0.2, 0.4, 0.5, 0.6, 0.8])
    @test r[:statistic] == ["count", "null_count", "mean", "std", "min", "20%", "40%", "50%", "60%", "80%", "max"]
    @test parse.(Float64, collect(r[:numeric])) ≈ [3, 1, 4 / 3, 0.5773502691896257, 1, 1, 1, 1, 1, 2, 2]

    r = describe(df; percentiles = Float64[])
    @test r[:statistic] == ["count", "null_count", "mean", "std", "min", "max"]
    @test parse.(Float64, collect(r[:numeric])) ≈ [3, 1, 4 / 3, 0.5773502691896257, 1, 2]
end
