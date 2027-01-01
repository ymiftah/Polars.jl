using TimeZones

@testset "Dt.replace_time_zone / convert_time_zone (TimeZones.jl extension)" begin
    df = DataFrame((; t = [DateTime(2024, 6, 15, 12, 0, 0), DateTime(2024, 12, 15, 12, 0, 0)]))

    # attach a UTC label to a naive column
    utc = select(df, alias(Dt.replace_time_zone(col("t"), "UTC"), "t"))
    zdt_utc = collect(utc[:t])
    @test zdt_utc isa Vector{ZonedDateTime}
    @test all(==(TimeZone("UTC")), TimeZones.timezone.(zdt_utc))
    @test Dates.hour.(zdt_utc) == [12, 12]

    # convert_time_zone preserves the instant, relabels into a new zone -- local hour shifts by
    # the (DST-dependent) UTC offset
    ny = select(utc, alias(Dt.convert_time_zone(col("t"), "America/New_York"), "t"))
    zdt_ny = collect(ny[:t])
    @test all(==(TimeZone("America/New_York")), TimeZones.timezone.(zdt_ny))
    @test Dates.hour.(zdt_ny) == [8, 7] # EDT (UTC-4) in June, EST (UTC-5) in December

    # replace_time_zone(nothing) strips back to naive, keeping the *current* wall-clock value --
    # readable without the extension too
    naive_again = select(utc, alias(Dt.replace_time_zone(col("t"), nothing), "t"))
    @test eltype(naive_again[:t]) == Dates.DateTime
    @test collect(naive_again[:t]) == df[:t]

    naive_from_ny = select(ny, alias(Dt.replace_time_zone(col("t"), nothing), "t"))
    @test collect(naive_from_ny[:t]) == [DateTime(2024, 6, 15, 8), DateTime(2024, 12, 15, 7)]

    # non_existent / ambiguous keyword plumbing at least doesn't error for the common values
    r = select(df, alias(Dt.replace_time_zone(col("t"), "UTC"; ambiguous = "raise", non_existent = :null), "t"))
    @test collect(r[:t]) isa Vector{ZonedDateTime}
    @test_throws ErrorException Dt.replace_time_zone(col("t"), "UTC"; non_existent = :bogus)
end

@testset "curried Dt.replace_time_zone / convert_time_zone" begin
    df = DataFrame((; t = [DateTime(2024, 6, 15, 12, 0, 0), DateTime(2024, 12, 15, 12, 0, 0)]))

    r_direct = select(df, alias(Dt.replace_time_zone(col("t"), "UTC"), "t"))
    r_curried = select(df, alias(col("t") |> Dt.replace_time_zone("UTC"), "t"))
    @test collect(r_direct[:t]) == collect(r_curried[:t])

    r_direct2 = select(r_direct, alias(Dt.convert_time_zone(col("t"), "America/New_York"), "t"))
    r_curried2 = select(r_curried, alias(col("t") |> Dt.convert_time_zone("America/New_York"), "t"))
    @test collect(r_direct2[:t]) == collect(r_curried2[:t])

    # curried form also plumbs ambiguous/non_existent through correctly
    r_direct3 = select(df, alias(Dt.replace_time_zone(col("t"), "UTC"; non_existent = :null), "t"))
    r_curried3 = select(df, alias(col("t") |> Dt.replace_time_zone("UTC"; non_existent = :null), "t"))
    @test collect(r_direct3[:t]) == collect(r_curried3[:t])
end

@testset "null in a timezone-aware struct field (PolarsTimeZonesExt.load_value)" begin
    # The same as in structs.jl, for the `ZonedDateTime`
    # loader the TimeZones extension supplies. A null *column* element never reaches `load_value`
    # (`getindex` short-circuits on the validity bitmap first), but a null in a schema-typed
    # struct field does: it reports its real dtype even while null, so it slips past the
    # NamedTuple loader's `PolarsValueTypeUnknown` check and lands here. Without the null guard
    # every other `load_value` method has, this failed with polars' own "expected a datetime
    # value, got Null" instead of yielding `missing`.
    df = DataFrame((; t = [DateTime(2024, 6, 15, 12), missing], i = [1, 2]))
    zoned = select(df, alias(Dt.replace_time_zone(col("t"), "UTC"), "t"), col("i"))
    s = select(zoned, alias(as_struct(col("t"), col("i")), "s"))[:s]

    r = collect(s)
    @test r[1].t isa ZonedDateTime
    @test Dates.hour(r[1].t) == 12
    @test r[1].i == 1
    @test ismissing(r[2].t)
    @test r[2].i == 2

    # the plain column path (short-circuited by the validity bitmap) still agrees
    @test ismissing(collect(zoned[:t])[2])
end

@testset "Reading a zoned Datetime rounds down to a millisecond" begin
    df = DataFrame((; n = [1_704_067_199_999_600, -400]))
    t = select(df, alias(cast_datetime(col("n"); time_unit = :us, time_zone = "UTC"), "t"))
    expected = [
        ZonedDateTime(2023, 12, 31, 23, 59, 59, 999, tz"UTC"),
        ZonedDateTime(1969, 12, 31, 23, 59, 59, 999, tz"UTC"),
    ]
    @test collect(t[:t]) == expected
    @test [t[:t][i] for i in 1:2] == expected
end

@testset "ZonedDateTimes in lists and structs, and of several zones" begin
    paris, tokyo = ZonedDateTime(2024, 1, 1, 12, tz"Europe/Paris"), ZonedDateTime(2024, 1, 1, 12, tz"Asia/Tokyo")
    zone(df) = unique(select(df, Selectors.datetime("us", "Europe/Paris")) |> names)
    # A column is in microseconds and in the zone of its first value, wherever the values are.
    df = DataFrame((; a = [paris, tokyo, missing]))
    @test zone(df) == ["a"]
    @test isequal(collect(df["a"]), [paris, astimezone(tokyo, tz"Europe/Paris"), missing])
    lists = DataFrame((; a = [[paris], [tokyo], missing, [missing], []]))
    @test zone(explode(lists, "a")) == ["a"]
    @test isequal(collect(lists["a"]), [[paris], [tokyo], missing, [missing], []])
    @test isequal(collect(DataFrame((; a = [[missing], [tokyo, paris]]))["a"])[2], [tokyo, paris])
    records = DataFrame((; a = [(; t = paris, n = 1), (; t = missing, n = 2)]))
    @test zone(unnest(records, "a")) == ["t"]
    @test zone(unnest(DataFrame((; a = [Dict("t" => paris)])), "a")) == ["t"]
    @test zone(DataFrame([(; t = paris), (; t = tokyo)])) == ["t"]
    # and so they can be combined with those of a plain column
    listed = select(df, implode(col("a")))
    @test size(concat([listed, lists])) == (6, 1)
    # without a value, in UTC
    for empty in (ZonedDateTime[], Union{Missing, ZonedDateTime}[missing])
        @test names(select(DataFrame((; a = empty)), Selectors.datetime("us", "UTC"))) == ["a"]
    end
end

@testset "columns without a value, as without TimeZones.jl" begin
    @test Polars.schema(DataFrame((; a = Union{}[], b = Missing[], c = Any[]))).types == (Missing, Missing, Missing)
    @test Polars.schema(DataFrame((; a = Union{Missing, Union{}}[missing]))).types == (Missing,)
end
