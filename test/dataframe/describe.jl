using TimeZones

@testset "describe: percentile labels keep their precision" begin
    df = DataFrame((; x = [1, 2, 3, 4, missing]))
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
    @test r[:a][1] == 0 && r[:a][2] == 0  # count, null_count
    @test all(ismissing, collect(r[:a])[3:end])

    # a frame without columns has nothing to describe
    @test_throws ArgumentError describe(DataFrame(NamedTuple()))
end

@testset "describe: a column of the frame's own named \"statistic\"" begin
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
    @test column("a") ≈ [3, 0, 2.2666666666666666, 1.1015141094572205, 1, 2.8, 2.8, 3, 3]
    @test column("b") ≈ [2, 1, 4.5, 0.7071067811865476, 4, 4, 5, 5, 5]
    @test isequal(column("c"), [3, 0, 2 / 3, missing, 0, missing, missing, missing, 1])
    @test isequal(column("d"), ["2", "1", missing, missing, "b", missing, missing, missing, "c"])
    @test isequal(column("e"), ["2"; "1"; fill(missing, 7)])
    times(mean, low, median, high) = ["3", "0", mean, missing, low, median, median, high, high]
    @test isequal(column("f"), times("2021-07-03 07:20:00", "2020-01-01 10:30:00", "2021-07-05 15:00:00", "2022-12-31 20:30:00"))
    @test isequal(column("g"), times("2021-07-02 16:00:00", "2020-01-01", "2021-07-05", "2022-12-31"))
    @test isequal(column("h"), times("15:20:00", "10:30:00", "15:00:00", "20:30:00"))
    @test isequal(column("i"), times("2s", "1s", "2s", "3s")) # which Python writes as `0:00:02`

    @test isequal(describe(lazy(df)), r)
    fraction = describe(DataFrame((; t = [Time(1, 2, 3, 500), Time(1, 2, 3, 500)])))
    @test fraction[:t][3] == "01:02:03.500000"
    zoned = describe(DataFrame((; z = [ZonedDateTime(2024, 1, 1, tz"UTC")])))
    @test zoned[:z][9] == "2024-01-01 00:00:00+00:00"
end

# py-polars: series/test_describe.py::test_series_describe_string
@testset "describe: a Series" begin
    r = describe(Series("s", ["cc", "aa", "bb", missing]))
    @test names(r) == ["statistic", "value"]
    @test collect(r[:statistic]) == ["count", "null_count", "min", "max"] # only those that strings have
    @test collect(r[:value]) == ["3", "1", "aa", "cc"]
    @test collect(describe(Series("n", [1, 2, 6]); percentiles = 0.5)[:value]) ≈ [3, 0, 3, sqrt(7), 1, 2, 6]
end

# py-polars: dataframe/test_describe.py::test_df_describe_nested, ::test_df_describe_custom_percentiles, ::test_df_describe_no_percentiles
@testset "describe: nested columns and chosen percentiles" begin
    s = Union{Missing, @NamedTuple{x::Int, y::Int}}[(x = 1, y = 2), (x = 3, y = 4), (x = 1, y = 2), missing]
    nested = DataFrame((; var"struct" = s, list = [[1, 2], [3, 4], [1, 2], missing]))
    r = describe(nested)
    for name in names(nested)
        @test isequal(collect(r[name]), [3; 1; fill(missing, 7)])
    end

    df = DataFrame((; numeric = [1, 2, 1, missing]))
    r = describe(df; percentiles = [0.2, 0.4, 0.5, 0.6, 0.8])
    @test r[:statistic] == ["count", "null_count", "mean", "std", "min", "20%", "40%", "50%", "60%", "80%", "max"]
    @test collect(r[:numeric]) ≈ [3, 1, 4 / 3, 0.5773502691896257, 1, 1, 1, 1, 1, 2, 2]

    r = describe(df; percentiles = nothing)
    # The last digit of `std` can vary: a lazy query adds up in parallel.
    @test approx_or_missing(collect(describe(df; percentiles = Float64[])[:numeric]), collect(r[:numeric]))
    @test r[:statistic] == ["count", "null_count", "mean", "std", "min", "max"]
    @test describe(df; percentiles = 0.25, interpolation = :linear)[:numeric][6] == 1
    @test describe(df; percentiles = [0.9, 0.1])[:statistic][6:7] == ["10%", "90%"]
    @test_throws ArgumentError describe(df; percentiles = [2])
    @test collect(r[:numeric]) ≈ [3, 1, 4 / 3, 0.5773502691896257, 1, 2]
end

# py-polars: dataframe/test_glimpse.py::test_glimpse, ::test_glimpse_colname_length, ::test_glimpse_items_length
@testset "glimpse" begin
    df = DataFrame((; foo = [1, 2, missing], bar = ["a", "b", "a"], ham = [1.5, NaN, 1.5], d = [Date(2020, 1, 1), missing, missing]))
    @test sprint(glimpse, df) == """
        Rows: 3
        Columns: 4
        \$ foo   <Int64> 1, 2, missing
        \$ bar  <String> "a", "b", "a"
        \$ ham <Float64> 1.5, NaN, 1.5
        \$ d      <Date> 2020-01-01, missing, missing
        """
    @test sprint(io -> glimpse(io, df; max_items_per_column = 1, max_colname_length = 2)) == """
        Rows: 3
        Columns: 4
        \$ f…   <Int64> 1
        \$ b…  <String> "a"
        \$ h… <Float64> 1.5
        \$ d     <Date> 2020-01-01
        """
    nested = DataFrame((; l = [[1, 2], [3]], s = [(x = 1, y = "a"), (x = 2, y = "b")]))
    @test endswith(sprint(glimpse, nested), "[1, 2], [3]\n\$ s " * "<@NamedTuple{x::Union{Missing, Int64}, y::Union{Missing, String}}> (x = 1, y = \"a\"), (x = 2, y = \"b\")\n")
    @test sprint(glimpse, DataFrame((;))) == "Rows: 0\nColumns: 0\n"
    @test_throws ArgumentError glimpse(devnull, df; max_colname_length = 0)
end

@testset "describe: text that looks like a time or a number" begin
    d = describe(DataFrame((; s = ["1.000000", "2.000000"], t = [Time(1), Time(3)])))
    @test (d["s"][5], d["s"][9]) == ("1.000000", "2.000000")
    @test (d["t"][5], d["t"][9]) == ("01:00:00", "03:00:00")
end

@testset "describe: dates that are all missing" begin # their quantile is a panic of polars 0.55
    for dates in (Union{Missing, Date}[missing, missing], Date[])
        d = describe(DataFrame((; d = dates, x = dates .|> _ -> 1)))
        @test d["statistic"] == ["count", "null_count", "mean", "std", "min", "25%", "50%", "75%", "max"]
        @test isequal(d["d"], ["0", string(length(dates)), missing, missing, missing, missing, missing, missing, missing])
    end
    df = DataFrame((; d = Date.(2024, 1, [1, 4, 6, 10])))
    quantiles(method) = collect(describe(df; interpolation = method)["d"])[6:8]
    @test quantiles(:nearest) == ["2024-01-04", "2024-01-06", "2024-01-06"]
    @test quantiles(:linear) == ["2024-01-03", "2024-01-05", "2024-01-07"]
end

@testset "describe: a Binary column" begin
    out = describe(DataFrame((; b = [b"ab", b"zz", missing])))
    values = Dict(zip(out["statistic"], out["b"]))
    @test values["min"] == "b\"ab\"" && values["max"] == "b\"zz\"" && values["null_count"] == "1" && ismissing(values["mean"])
end
