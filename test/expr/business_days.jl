# Business days, ported from py-polars' functions/test_business_day_count.py and
# operations/namespaces/temporal/test_{add_business_days,is_business_day}.py.

const _NO_FRIDAY = (true, true, true, true, false, false, true)

@testset "business_day_count" begin
    count_days(df, args...; options...) = collect(select(df, n = business_day_count(args...; options...))["n"])
    df = DataFrame((; start = Date.(2020, 1, [1, 2]), stop = Date.(2020, 1, [2, 10])))
    # py-polars: ::test_business_day_count
    @test count_days(df, "start", "stop") == [1, 6]
    @test eltype(select(df, n = business_day_count("start", "stop"))["n"]) <: Union{Missing, Int32}
    @test count_days(df, col("start"), Date(2020, 1, 10)) == [7, 6]
    @test count_days(df, Date(2020, 1, 1), "stop") == [1, 7]
    @test count_days(df, Date(2020, 1, 1), Date(2020, 1, 10)) == [7]
    @test isequal(count_days(df, "start", cast(lit(missing), Date)), [missing, missing])
    @test count_days(df, "stop", "start") == [-1, -6]
    # py-polars: ::test_business_day_count_w_week_mask
    @test count_days(df, "start", "stop"; week_mask = (true, true, true, true, true, true, false)) == [1, 7]
    @test count_days(df, "start", "stop"; week_mask = Bool[1, 1, 1, 0, 0, 0, 1]) == [1, 4]
    # py-polars: ::test_business_day_count_w_week_mask_invalid
    @test_throws ArgumentError business_day_count("start", "stop"; week_mask = (false, false))
    @test_throws ArgumentError business_day_count("start", "stop"; week_mask = fill(false, 7))
    # py-polars: ::test_business_day_count_w_holidays
    df = DataFrame((; start = Date.(2020, 1, [1, 2, 2]), stop = Date.(2020, 1, [2, 10, 9])))
    @test count_days(df, "start", "stop"; holidays = Date.(2020, 1, [1, 9])) == [0, 5, 5]
    @test_throws PolarsError count_days(DataFrame((; a = ["x"])), "a", "a")
    # py-polars: ::test_business_day_count_multiple_holidays
    df = DataFrame(
        (;
            start = Date.(2020, 1, [1, 2, 2]), stop = Date.(2020, 1, [2, 10, 9]),
            holidays = [[Date(2020, 1, 1)], Date[], missing],
        )
    )
    @test isequal(count_days(df, "start", "stop"; holidays = col("holidays")), [0, 6, missing])
    for holidays in ("holidays", ["2020-01-01"], Date(2020), [Date(2020), missing], 1)
        @test_throws ArgumentError business_day_count("start", "stop"; holidays)
    end
end

@testset "Dt.add_business_days" begin
    add(df, n; options...) = collect(select(df, Dt.add_business_days(col("start"), n; options...))["start"])
    df = DataFrame((; start = Date.(2020, 1, [1, 2]), n = [-1, 5]))
    # py-polars: ::test_add_business_days
    @test add(df, "n") == [Date(2019, 12, 31), Date(2020, 1, 9)]
    @test add(df, 5) == Date.(2020, 1, [8, 9])
    @test collect(select(df, r = lit(Date(2020)) |> Dt.add_business_days(col("n")))["r"]) == [Date(2019, 12, 31), Date(2020, 1, 8)]
    # py-polars: ::test_add_business_day_w_week_mask
    df = DataFrame((; start = Date.(2020, 1, [1, 2]), n = [1, 5]))
    @test add(df, "n"; week_mask = (true, true, true, true, true, true, false)) == Date.(2020, 1, [2, 8])
    @test add(df, "n"; week_mask = _NO_FRIDAY) == Date.(2020, 1, [2, 9])
    @test_throws ArgumentError add(df, "n"; week_mask = fill(false, 7))
    # py-polars: ::test_add_business_days_w_holidays
    df = DataFrame((; start = Date.(2020, 1, [1, 2, 2]), n = [1, 5, 7]))
    @test add(df, "n"; holidays = Date.(2020, 1, [3, 9])) == Date.(2020, 1, [2, 13, 15])
    @test add(df, "n"; holidays = Date.(2020, 1, [1, 2]), roll = :backward) == Date.(2020, 1, [3, 9, 13])
    # py-polars: ::test_add_business_days_multiple_holidays
    df = DataFrame(
        (;
            start = Date.(2020, 1, [1, 2, 2, 3]), n = [5, 5, 7, 7],
            holidays = [Date.(2020, 1, [3, 9]), Date[], missing, [Date(2020, 1, 9)]],
        )
    )
    @test isequal(add(df, "n"; holidays = col("holidays")), [Date(2020, 1, 10), Date(2020, 1, 9), missing, Date(2020, 1, 15)])
    # py-polars: ::test_add_business_days_bad_holidays
    @test_throws PolarsError add(df, "n"; holidays = col("n"))
    # 2020-01-04 is a Saturday
    df = DataFrame((; start = Date.(2020, 1, [1, 4])))
    @test_throws PolarsError add(df, 0)
    @test_throws ErrorException add(df, 0; roll = :nearest)
    @test add(df, 0; roll = :forward) == Date.(2020, 1, [1, 6])
    @test add(df, 0; roll = :backward) == Date.(2020, 1, [1, 3])
    df = DataFrame((; start = [DateTime(2020, 1, 1, 13), missing]))
    @test isequal(add(df, 3), [DateTime(2020, 1, 6, 13), missing])
    # py-polars: ::test_add_business_days_datetime. The day is the local one: a Tuesday there, a Monday in UTC.
    df = with_columns(DataFrame((; start = [DateTime(2020, 1, 7, 0, 30)])), Dt.replace_time_zone(col("start"), "Asia/Kathmandu"))
    local_time(e) = Dt.replace_time_zone(e, nothing)
    monday = (true, false, false, false, false, false, false)
    @test collect(select(df, local_time(Dt.add_business_days(col("start"), 4)))["start"]) == [DateTime(2020, 1, 13, 0, 30)]
    @test collect(select(df, Dt.is_business_day(col("start"); week_mask = monday))["start"]) == [false]
end

@testset "Dt.is_business_day" begin
    # py-polars: ::test_is_business_day
    all_days, no_wednesday = fill(true, 7), (true, true, false, true, true, true, true)
    for start in (Date.(2020, 1, [1, 2]), DateTime.(2020, 1, [1, 2], [3, 1])), (holidays, week_mask, expected) in (
                (Date[], (true, true, true, true, true, false, false), [true, true]),
                ([Date(2020, 1, 1)], (true, true, true, true, true, false, false), [false, true]),
                (Date.(2020, 1, [2, 1]), (true, true, true, true, true, false, false), [false, false]),
                (Date[], no_wednesday, [false, true]), (Date[], all_days, [true, true]),
                ([Date(2020, 1, 1)], all_days, [false, true]), ((Date(2020, 1, 2),), all_days, [true, false]),
            )
        df = DataFrame((; date = start))
        @test collect(select(df, Dt.is_business_day(col("date"); holidays, week_mask))["date"]) == expected
    end
    weekend = DataFrame((; date = Date.(2020, 1, 3:6)))
    @test collect(filter(weekend, col("date") |> Dt.is_business_day())["date"]) == Date.(2020, 1, [3, 6])
    # py-polars: ::test_different_holidays_per_day
    df = DataFrame(
        (;
            date = [Date(2026, 5, 1), missing, Date(2026, 5, 1), Date(2026, 9, 7)],
            holidays = [[Date(2026, 9, 7)], [Date(2026, 9, 7)], [Date(2026, 5, 1)], missing],
        )
    )
    out = select(df, Dt.is_business_day(col("date"); holidays = col("holidays"), week_mask = all_days))
    @test isequal(collect(out["date"]), [true, missing, false, missing])
end

@testset "Dt.days_in_month" begin
    df = DataFrame((; d = [Date(2024, 2, 10), Date(2023, 2, 1), Date(2024, 4, 30), missing]))
    @test isequal(collect(select(df, Dt.days_in_month(col("d")))["d"]), [29, 28, 30, missing])
    @test collect(select(DataFrame((; t = [DateTime(1900, 2, 1, 12)])), Dt.days_in_month(col("t")))["t"]) == [28]
end
