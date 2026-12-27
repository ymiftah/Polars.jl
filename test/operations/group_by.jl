using TimeZones

@testset "group_by" begin
    lf = lazy(fruits_cars_df())

    # single key
    result = group_by(lf, "fruits") |> x -> agg(x, Polars.sum(col("A"))) |> collect
    by_fruit = Dict(zip(result[:fruits], result[:A]))
    @test by_fruit["banana"] == 1 + 2 + 5
    @test by_fruit["apple"] == 3 + 4

    # multi-key grouping
    result2 = group_by(lf, "fruits", "cars") |>
        x -> agg(x, Polars.sum(col("A")) |> alias("sumA")) |>
        collect
    by_pair = Dict(zip(zip(result2[:fruits], result2[:cars]), result2[:sumA]))
    @test by_pair[("banana", "beetle")] == 1 + 5
    @test by_pair[("banana", "audi")] == 2
    @test by_pair[("apple", "beetle")] == 3 + 4

    # multiple aggregations in one agg call
    result3 = group_by(lf, "fruits") |>
        x -> agg(
        x, Polars.sum(col("A")) |> alias("sumA"),
        mean(col("B")) |> alias("meanB"),
        n_unique(col("cars")) |> alias("n_cars")
    ) |>
        collect
    by_fruit3 = Dict(
        result3[:fruits][i] =>
            (result3[:sumA][i], result3[:meanB][i], result3[:n_cars][i]) for i in eachindex(result3[:fruits])
    )
    @test by_fruit3["banana"] == (8, (5 + 4 + 1) / 3, 2)
    @test by_fruit3["apple"] == (7, (3 + 2) / 2, 1)

    # null key grouping
    df_null = DataFrame((; key = ["a", "a", missing, missing, "b"], value = [1, 2, 3, 4, 5]))
    result4 = group_by(lazy(df_null), "key") |> x -> agg(x, Polars.sum(col("value"))) |> collect
    by_key = Dict(zip(result4[:key], result4[:value]))
    @test by_key["a"] == 3
    @test by_key["b"] == 5
    @test by_key[missing] == 7

    # empty frame group_by should return empty result
    df_empty = DataFrame((; key = String[], value = Int64[]))
    result_empty = group_by(lazy(df_empty), "key") |> x -> agg(x, Polars.sum(col("value"))) |> collect
    @test size(result_empty) == (0, 2)
end

@testset "group_by: maintain_order preserves each group's first-appearance order" begin
    df = DataFrame((; g = ["b", "a", "b", "a", "c"], x = [1, 2, 3, 4, 5]))

    # without maintain_order, group order in the output isn't guaranteed
    r_unordered = collect(agg(group_by(lazy(df), "g"), Polars.sum(col("x"))))
    @test Set(collect(r_unordered[:g])) == Set(["a", "b", "c"])

    # with maintain_order, groups appear in the order their key first occurs
    r_ordered = collect(agg(group_by(lazy(df), "g"; maintain_order = true), Polars.sum(col("x"))))
    @test collect(r_ordered[:g]) == ["b", "a", "c"]
    @test collect(r_ordered[:x]) == [1 + 3, 2 + 4, 5]
end

@testset "group_by with additional agg scenarios" begin
    lf = lazy(
        DataFrame(
            (;
                cat = ["A", "B", "A", "B", "A"],
                x = [1, 2, 3, 4, 5],
                y = [10.0, 20.0, 30.0, 40.0, 50.0],
            )
        )
    )

    # Group by with multiple aggregation types
    result = group_by(lf, "cat") |>
        x -> agg(
        x,
        Polars.count(col("x")) |> alias("count"),
        Polars.sum(col("x")) |> alias("sum_x"),
        mean(col("y")) |> alias("mean_y"),
        max(col("x")) |> alias("max_x"),
        min(col("x")) |> alias("min_x")
    ) |> collect

    # Check aggregations for category A: [1, 3, 5] -> count=3, sum=9, mean_y=30, max=5, min=1
    a_row = findfirst(==(["A"]), [[result[:cat][i]] for i in 1:size(result)[1]])
    @test result[:count][a_row] == 3
    @test result[:sum_x][a_row] == 9
    @test result[:mean_y][a_row] == 30.0
    @test result[:max_x][a_row] == 5
    @test result[:min_x][a_row] == 1
end

@testset "group_by agg abort-safety: unsupported dtype and out-of-bounds get" begin
    # summing a String column inside an agg is a clean PolarsError, not a process abort
    # (py-polars test_group_by_sum_on_strings_should_error_24659)
    df_str = DataFrame((; str = ["a", "b"]))
    @test_throws PolarsError agg(group_by(lazy(df_str), lit(1)), Base.sum(col("str"))) |> collect

    # an out-of-bounds `get` index inside an agg is also a clean PolarsError, not a crash
    # (py-polars test_group_by_agg_get_oob_error_26747)
    df_x = DataFrame((; x = [1, 1, 2, 3]))
    @test_throws PolarsError agg(group_by(lazy(df_x), "x"), Base.get(col("x"), 100) |> alias("y")) |> collect
end

@testset "group_by of a DataFrame" begin
    df = DataFrame((; g = ["b", "a", "b", missing], h = [1, 1, 2, 2], x = [1, 2, 3, 4]))
    same(a, b) = isequal(Tables.columntable(a), Tables.columntable(b))
    for by in (("g",), (:g, "h"), (alias(col("x") % 2, "odd"),), (["g", "h"],)), aggs in ((sum(col("x")),), ([sum(col("x")), alias(len(), "n")],))
        eager = agg(group_by(df, by...; maintain_order = true), aggs...)
        @test eager isa DataFrame
        @test same(eager, collect(agg(group_by(lazy(df), by...; maintain_order = true), aggs...)))
    end
    gb = group_by(df, "g")
    # it can be used more than once
    @test size(agg(gb, len())) == size(agg(gb, sum(col("x")))) == (3, 2)
    @test contains(repr(gb), "GroupBy")
    @test_throws PolarsError agg(group_by(df, "nope"), len())
end

@testset "looping over groups" begin
    df = DataFrame((; g = ["b", "a", "b", missing], h = [1, 1, 2, 2], x = [1, 2, 3, 4]))
    groups(by...; of = df) = [key => collect(group["x"]) for (key, group) in group_by(of, by...; maintain_order = true)]

    @test isequal(groups("g"), [(g = "b",) => [1, 3], (g = "a",) => [2], (g = missing,) => [4]])
    @test groups(:h) == [(h = 1,) => [1, 2], (h = 2,) => [3, 4]]
    @test isequal(
        groups("g", "h"),
        [(g = "b", h = 1) => [1], (g = "a", h = 1) => [2], (g = "b", h = 2) => [3], (g = missing, h = 2) => [4]]
    )
    @test groups(alias(col("x") > 1, "big")) == [(big = false,) => [1], (big = true,) => [2, 3, 4]]
    @test groups(lit(1)) == [(literal = 1,) => [1, 2, 3, 4]]
    # a selector sees the columns of the frame only
    @test length(groups(Selectors.integer())) == 4
    @test groups(Selectors.by_name("h")) == groups("h")
    @test isempty(groups("g"; of = filter(df, col("x") > 9)))
    @test Set(collect(group["x"]) for (_, group) in group_by(df, "h")) == Set([[1, 2], [3, 4]])

    # a group has all columns, with their types
    key, group = first(group_by(df, "h"; maintain_order = true))
    @test names(group) == names(df)
    @test Tables.schema(filter(df, col("h") == key.h)) == Tables.schema(group)
    @test length(collect(group_by(df, "g"))) == length(Dict(group_by(df, "g"))) == 3
    @test_throws PolarsError collect(group_by(df, "nope"))

    # columns called like those used on the way, or like patterns
    odd = DataFrame([Series("row0", [1, 1, 2]), Series("^x\$", [7, 7, 8]), Series("*", [1, 2, 3]), Series("x", [4, 5, 6])])
    @test groups("row0"; of = odd) == [(row0 = 1,) => [4, 5], (row0 = 2,) => [6]]
    @test groups(Selectors.by_name("^x\$"); of = odd) == [(var"^x$" = 7,) => [4, 5], (var"^x$" = 8,) => [6]]
    @test all(names(group) == names(odd) for (_, group) in group_by(odd, Selectors.by_name("*")))

    # keys of any type, and more groups than are made at once
    nested = DataFrame((; l = [[1], [1], [2]], s = [(a = 1,), (a = 1,), (a = 2,)], x = [1, 2, 3]))
    @test [collect(group["x"]) for (_, group) in group_by(nested, "l", "s"; maintain_order = true)] == [[1, 2], [3]]
    n = 250_000
    many = DataFrame((; g = repeat(1:(n ÷ 5), 5), x = 1:n))
    @test all(collect(group["x"]) == key.g:(n ÷ 5):n for (key, group) in Iterators.take(group_by(many, "g"), 100))
    @test sum(_ -> 1, group_by(many, "g")) == n ÷ 5

    # the keys are computed once, as that can take long
    calls = Threads.Atomic{Int}(0)
    key = map_batches(g -> (Threads.atomic_add!(calls, 1); g), col("h"); return_type = Int64)
    @test groups(key) == groups("h")
    @test calls[] == 1
end

@testset "partition_by" begin
    df = DataFrame((; g = ["b", "a", "b", missing], h = [1, 1, 2, 2], x = [1, 2, 3, 4]))
    xs(parts) = [collect(part["x"]) for part in parts]
    @test xs(partition_by(df, "g")) == xs(partition_by(df, [:g])) == [[1, 3], [2], [4]]
    @test xs(partition_by(df, "g", :h)) == [[1], [2], [3], [4]]
    @test Set(xs(partition_by(df, "g"; maintain_order = false))) == Set([[1, 3], [2], [4]])
    @test all(part -> names(part) == ["g", "h", "x"], partition_by(df, "g"))
    @test all(part -> names(part) == ["h", "x"], partition_by(df, "g"; include_key = false))
    @test partition_by(filter(df, col("x") > 9), "g") isa Vector{DataFrame}
    @test isempty(partition_by(filter(df, col("x") > 9), "g"))
    @test_throws PolarsError partition_by(df, "nope")
    @test_throws ArgumentError partition_by(df, String[])
    # each part owns its data
    parts = partition_by(DataFrame((; g = repeat(1:1000, 5), s = string.(1:5000))), "g")
    parts = parts[1:100:1000]
    GC.gc()
    @test all(((i, part),) -> collect(part["s"]) == string.((100i - 99):1000:5000), enumerate(parts))
end

# py-polars: operations/test_group_by.py::test_group_by, ::test_group_by_count_respects_inner_nulls_in_aggregated_list_27031,
# ::test_group_by_args, ::test_group_by_empty, ::test_group_by_agg_input_types, ::test_group_by_agg_bad_input_types
@testset "group_by: agg argument forms and output names" begin
    same(df, expected) = isequal(Tables.columntable(df), expected)
    df = DataFrame((; a = ["a", "b", "a", "b", "b", "c"], b = [1, 2, 3, 4, 5, 6], c = [6, 5, 4, 3, 2, 1]))
    @test same(sort(agg(group_by(df, "a"), [sum(col("b"))]), "a"), (a = ["a", "b", "c"], b = [4, 11, 6]))
    @test same(agg(group_by(df, "a"; maintain_order = true), sum(col("b"))), (a = ["a", "b", "c"], b = [4, 11, 6]))

    for (by, aggs, expected) in [
            (("a",), ("b",), ["a", "b"]),
            ((["a", "b"],), ("c",), ["a", "b", "c"]),
            (("a", "b"), ("c",), ["a", "b", "c"]),
            (("a",), (["b", "c"],), ["a", "b", "c"]),
            (("a",), ("b", "c"), ["a", "b", "c"]),
            (("a",), (alias(col("b"), "q"), alias(col("c"), "r")), ["a", "q", "r"]),
        ]
        @test names(agg(group_by(df, by...), aggs...)) == expected
    end
    @test names(agg(group_by(df, "a", "b"; maintain_order = true), "c")) == ["a", "b", "c"]

    df = DataFrame((; a = [1, 2, 3, 4, 5], b = ["a", "a", "b", "b", "b"], c = [missing, 1, missing, 1, missing]))
    filled = explode(agg(group_by(df, "b"; maintain_order = true), fill_null(col("c"); strategy = :forward)), "c")
    @test same(filled, (b = ["a", "a", "b", "b", "b"], c = [missing, 1, missing, 1, 1]))
    @test same(agg(group_by(df, "b"; maintain_order = true), count(col("a"))), (b = ["a", "b"], a = [2, 3]))

    inner = DataFrame((; g = [1, 1, 1], x = [1, 2, missing]))
    r = agg(group_by(inner, "g"; maintain_order = true), alias(count(cum_sum(col("x"))), "x_count"))
    @test same(r, (g = [1], x_count = [2]))

    @test same(sort(agg(group_by(DataFrame((; a = [1, 1, 2])), "a")), "a"), (a = [1, 2],))

    lf = lazy(DataFrame((; a = [1, 1, 2, 2], b = [1, 2, 3, 4])))
    for input in ([sum(col("b"))], sum(col("b")))
        @test same(collect(agg(group_by(lf, "a"; maintain_order = true), input)), (a = [1, 2], b = [3, 7]))
    end
    for input in (string, x -> join(x, "b"))
        @test_throws MethodError agg(group_by(lf, "a"), input)
    end
end

# py-polars: operations/test_group_by.py::test_group_by_mean_by_dtype, ::test_group_by_median_by_dtype
@testset "group_by: mean and median by dtype" begin
    key = ["a", "a", "a", "b"]
    # the physical integers show the time unit, which `eltype` doesn't
    epoch(dates, per_ms) = [Dates.value(d - DateTime(1970)) * per_ms for d in dates]
    physical(r) = collect(select(r, cast(col("v"), Int64))["v"])
    for (f, ints, bools, dates, temporal) in [
            (
                mean, [1, 2, 3, 4], [2 / 3, 1.0],
                [DateTime(2023, 1, 2, 8), DateTime(2023, 1, 5)], [2, 4],
            ),
            (median, [1, 2, 4, 5], [1.0, 1.0], [DateTime(2023, 1, 2), DateTime(2023, 1, 5)], [2, 5]),
        ]
        run(df) = collect(agg(group_by(lazy(df), "key"; maintain_order = true), f(col("*"))))
        value(r) = (@test collect(r["key"]) == ["a", "b"]; collect(r["v"]))
        expected = f === mean ? [2.0, 4.0] : [2.0, 5.0]
        for T in (UInt8, Int8, UInt16, Int16, UInt32, Int32, UInt64, Float32, Float64)
            r = run(DataFrame((; key, v = T.(ints))))
            @test nonmissingtype(Tables.schema(r).types[2]) == (T == Float32 ? Float32 : Float64)
            @test value(r) == expected
        end
        r = run(DataFrame((; key, v = [false, true, true, true])))
        @test nonmissingtype(Tables.schema(r).types[2]) == Float64
        @test value(r) == bools

        input_dates = [Date(2023, 1, 1), Date(2023, 1, 2), Date(2023, 1, 4), Date(2023, 1, 5)]
        r = run(DataFrame((; key, v = input_dates)))
        @test value(r) == dates
        @test physical(r) == epoch(dates, 1000)

        days = f === mean ? [1, 2, 3, 4] : [1, 2, 4, 5]
        for (tu, per_ms, P) in ((:ms, 1, Millisecond), (:us, 1000, Microsecond), (:ns, 10^6, Nanosecond))
            stamps = [DateTime(2023, 1, d) for d in days]
            r = run(select(DataFrame((; key, v = stamps)), col("key"), cast_datetime(col("v"); time_unit = tu)))
            @test value(r) == [DateTime(2023, 1, d) for d in temporal]
            @test physical(r) == epoch([DateTime(2023, 1, d) for d in temporal], per_ms)
            r = run(select(DataFrame((; key, v = Day.(days))), col("key"), cast_duration(col("v"); time_unit = tu)))
            @test nonmissingtype(Tables.schema(r).types[2]) == P
            @test value(r) == Day.(temporal)
        end
    end
end

# py-polars: operations/test_group_by.py::test_group_by_shorthands, ::test_group_by_shorthand_quantile
@testset "group_by: aggregating every column" begin
    df = DataFrame((; a = [1, 2, 3, 4, 5], b = ["a", "a", "b", "b", "b"], c = [missing, 1, missing, 1, missing]))
    lists = (a = [[1, 2], [3, 4, 5]], c = [[missing, 1], [missing, 1, missing]])
    for (e, expected) in [
            (col("*"), lists),
            (len(), (len = [2, 3],)),
            (first(col("*")), (a = [1, 3], c = [missing, missing])),
            (last(col("*")), (a = [2, 5], c = [1, missing])),
            (max(col("*")), (a = [2, 5], c = [1, 1])),
            (mean(col("*")), (a = [1.5, 4.0], c = [1.0, 1.0])),
            (median(col("*")), (a = [1.5, 4.0], c = [1.0, 1.0])),
            (min(col("*")), (a = [1, 3], c = [1, 1])),
            (n_unique(col("*")), (a = [2, 3], c = [2, 2])),
            (quantile(col("*"), 0.5), (a = [2.0, 4.0], c = [1.0, 1.0])),
        ]
        expected = merge((b = ["a", "b"],), expected)
        @test isequal(Tables.columntable(agg(group_by(df, "b"; maintain_order = true), e)), expected)
        lazily = collect(agg(group_by(lazy(df), "b"; maintain_order = true), e))
        @test isequal(Tables.columntable(lazily), expected)
    end
end

# py-polars: operations/test_group_by.py::test_group_by_quantile_date, ::test_group_by_quantile_datetime,
# ::test_group_by_quantile_duration, ::test_group_by_quantile_time
@testset "group_by: quantile of temporal columns" begin
    group = [1, 1, 1, 1, 2, 2, 2, 2]
    methods = (:nearest, :higher, :lower, :linear)
    function check(df, expected, dtype)
        q = agg(
            group_by(lazy(df), "group"; maintain_order = true),
            [alias(quantile(col("value"), 0.5; method = m), String(m)) for m in methods]
        )
        r = collect(q)
        @test names(r) == ["group", "nearest", "higher", "lower", "linear"]
        @test collect(r["group"]) == [1, 2]
        @test all(T -> nonmissingtype(T) == dtype, Tables.schema(r).types[2:end])
        @test all(T -> nonmissingtype(T) == dtype, collect_schema(q).types[2:end])
        @test all(((m, e),) -> collect(r[String(m)]) == e, zip(methods, expected))
        return r
    end
    at(a, b) = [a, b]
    stamps = [DateTime(2025, 1, x) for x in 1:8]
    days(T) = (
        at(T(3, 0), T(7, 0)), at(T(3, 0), T(7, 0)), at(T(2, 0), T(6, 0)), at(T(2, 12), T(6, 12)),
    )
    naive(d, h) = DateTime(2025, 1, d, h)
    check(DataFrame((; group, value = Date.(stamps))), days(naive), DateTime)
    zone = TimeZone("Asia/Tokyo")
    zoned(d, h) = ZonedDateTime(DateTime(2025, 1, d, h), zone)
    epoch(d, per_ms) = [Dates.value(x - DateTime(1970)) * per_ms for x in d]
    physical(r, name) = collect(select(r, cast(col(name), Int64))[name])
    for (tu, per_ms) in ((:ms, 1), (:us, 1000), (:ns, 10^6))
        df = select(DataFrame((; group, value = stamps)), col("group"), cast_datetime(col("value"); time_unit = tu))
        r = check(df, days(naive), DateTime)
        @test physical(r, "linear") == epoch(days(naive)[4], per_ms)
        r = check(select(df, col("group"), Dt.replace_time_zone(col("value"), "Asia/Tokyo")), days(zoned), ZonedDateTime)
        # stored as UTC, nine hours behind Tokyo
        @test physical(r, "linear") == epoch(days(naive)[4] .- Hour(9), per_ms)
    end
    for (tu, P) in ((:ms, Millisecond), (:us, Microsecond), (:ns, Nanosecond))
        df = select(DataFrame((; group, value = Hour.(1:8))), col("group"), cast_duration(col("value"); time_unit = tu))
        m(h, minutes = 0) = P(Hour(h)) + P(Minute(minutes))
        check(df, (at(m(3), m(7)), at(m(3), m(7)), at(m(2), m(6)), at(m(2, 30), m(6, 30))), P)
    end
    check(
        DataFrame((; group, value = [Time(x) for x in 1:8])),
        (at(Time(3), Time(7)), at(Time(3), Time(7)), at(Time(2), Time(6)), at(Time(2, 30), Time(6, 30))),
        Time
    )
end

# py-polars: operations/test_group_by.py::test_group_by_iteration, ::test_group_by_next_raises_type_error,
# ::test_group_by_iteration_selector, ::test_group_by_all_12869, ::test_group_by_wildcard, ::test_group_by_named,
# ::test_group_by_with_expr_as_key, ::test_lazy_group_by_reuse_11767
@testset "group_by: iteration and keys given as expressions" begin
    rows(g) = [Tuple(t) for t in Tables.rowtable(g)]
    df = DataFrame((; foo = ["a", "b", "a", "b", "b", "c"], bar = [1, 2, 3, 4, 5, 6], baz = [6, 5, 4, 3, 2, 1]))
    groups = [key => rows(group) for (key, group) in group_by(df, "foo"; maintain_order = true)]
    @test groups == [
        (foo = "a",) => [("a", 1, 6), ("a", 3, 4)],
        (foo = "b",) => [("b", 2, 5), ("b", 4, 3), ("b", 5, 2)],
        (foo = "c",) => [("c", 6, 1)],
    ]
    @test length(collect(group_by(df, ["foo", "bar", "baz"]))) == 6
    @test length(collect(group_by(df, "foo", col("bar") * col("baz")))) == 5
    halves = group_by(DataFrame((; foo = 1:6)), alias(fld(col("foo"), 2), "bar"); maintain_order = true)
    @test [key.bar => collect(group["foo"]) for (key, group) in halves] == [0 => [1], 1 => [2, 3], 2 => [4, 5], 3 => [6]]

    key, group = first(group_by(DataFrame((; a = [1, 1, 2], b = [10, 20, 30])), "a"; maintain_order = true))
    @test key == (a = 1,)
    @test size(group) == (2, 2)

    words = DataFrame((; a = ["one", "two", "one", "two"], b = [1, 2, 3, 4]))
    one_group = Dict(group_by(words, Selectors.string()))[(a = "one",)]
    @test Tables.columntable(one_group) == (a = ["one", "one"], b = [1, 3])

    single = DataFrame((; a = [1]))
    @test Tables.columntable(first(group_by(single, col("*")))[2]) == Tables.columntable(single)

    wild = agg(group_by(DataFrame((; a = [1, 2], b = [1, 2])), [col("*")]; maintain_order = true), suffix(first(col("a")), "_agg"))
    @test Tables.columntable(wild) == (a = [1, 2], b = [1, 2], a_agg = [1, 2])

    named = DataFrame((; a = [1, 1, 2, 2, 3, 3], b = 0:5))
    r = agg(group_by(named, alias(col("a") * 2, "z"); maintain_order = true), min(col("b")))
    @test Tables.columntable(r) == (z = [2, 4, 6], b = [0, 2, 4])

    gb = group_by(DataFrame((; x = [1])), alias(col("x"), "key"))
    @test Tables.columntable(agg(gb, first(col("*")))) == Tables.columntable(agg(gb, first(col("x")))) == (key = [1], x = [1])
    for f in (head, Base.tail)
        r = explode(agg(gb, f(col("*"), 0)), "x")
        @test isequal(Tables.columntable(r), (key = [1], x = [missing]))
    end

    lgb = group_by(lazy(DataFrame((; x = [1]))), "x")
    for _ in 1:2
        @test Tables.columntable(collect(agg(lgb, len()))) == (x = [1], len = [1])
    end
end

# py-polars: operations/test_group_by.py::test_group_by_sorted_empty_dataframe_3680, ::test_group_by_custom_agg_empty_list,
# ::test_apply_after_take_in_group_by_3869, ::test_group_by_signed_transmutes, ::test_arg_sort_sort_by_groups_update__4360,
# ::test_unique_order, ::test_group_by_dynamic_flat_agg_4814, ::test_take_in_group_by, ::test_group_by_all_masked_out,
# ::test_group_by_null_propagation_6185, ::test_group_by_when_then_with_binary_and_agg_in_pred_6202
@testset "group_by: empty frames, ordering and expressions in agg" begin
    same(df, expected) = isequal(Tables.columntable(df), expected)
    empty = select(DataFrame((; key = String[], val = Float64[])), cast_categorical(col("key")), col("val"))
    r = explode(collect(agg(group_by(sort(lazy(empty), "key"), "key"), Base.tail(col("*"), 1))), "val")
    @test size(r) == (0, 2)
    @test names(select(r, Selectors.categorical())) == ["key"]
    @test nonmissingtype(Tables.schema(r).types[2]) == Float64
    r = agg(
        group_by(empty, "key"), alias(mean(col("val")), "mean"), alias(std(col("val")), "std"),
        alias(skew(col("val")), "skew"), alias(Polars.kurtosis(col("val")), "kurt")
    )
    @test names(select(r, Selectors.categorical())) == ["key"]
    @test all(T -> nonmissingtype(T) == Float64, Tables.schema(r).types[2:end])
    @test size(r) == (0, 5)

    df = DataFrame((; k = ["a", "a", "a", "b", "b", "b"], t = 1:6, v = [3, 1, 2, 5, 6, 4]))
    r = agg(group_by(df, "k"; maintain_order = true), sqrt(Base.get(col("v"), arg_max(col("t")))))
    @test same(r, (k = ["a", "b"], v = [sqrt(2), 2.0]))

    df = DataFrame((; foo = [-1, -2, -3, -4, -5], bar = [500, 600, 700, 800, 900]))
    for T in (Int8, Int16, Int32, Int64)
        df = agg(group_by(with_columns(df, cast(col("foo"), T), col("bar")), "foo"; maintain_order = true), median(col("bar")))
        @test same(df, (foo = [-1, -2, -3, -4, -5], bar = [500.0, 600.0, 700.0, 800.0, 900.0]))
    end

    df = DataFrame((; group = repeat(["a", "b", "c"]; inner = 3), col1 = repeat([1, 2, 3], 3), col2 = [1, 2, 3, 3, 2, 1, 2, 3, 1]))
    out = with_columns(df, alias(over(arg_sort(col("col2")), col("group")), "col2_arg_sort"))
    out = with_columns(
        out,
        alias(over(sort_by(col("col1"), col("col2_arg_sort")), col("group")), "result_a"),
        alias(over(sort_by(col("col1"), arg_sort(col("col2"))), col("group")), "result_b")
    )
    @test collect(out["result_a"]) == collect(out["result_b"]) == [1, 2, 3, 3, 2, 1, 2, 3, 1]

    df = with_row_index(DataFrame((; a = [1, 2, 1])))
    @test same(unique(df, ["a"]; keep = :last, maintain_order = true), (index = [1, 2], a = [2, 1]))
    @test same(unique(df, ["a"]; keep = :first, maintain_order = true), (index = [0, 1], a = [1, 2]))

    flat = agg(
        group_by_dynamic(DataFrame((; a = [1, 2, 2], b = [1, 8, 12])), "a"; every = "1i", period = "2i"),
        alias(sum(col("b")) / sum(col("a")), "sum_ratio_1"),
        alias(last(col("b")) / last(col("a")), "last_ratio_1"),
        alias(last(col("b") / col("a")), "last_ratio_2")
    )
    @test same(flat, (a = [1, 2], sum_ratio_1 = [4.2, 5.0], last_ratio_1 = [6.0, 6.0], last_ratio_2 = [6.0, 6.0]))

    df = DataFrame((; group = [1, 1, 1, 2, 2, 2], values = [10, 200, 3, 40, 500, 6]))
    r = sort(agg(group_by(df, "group"), Base.get(col("values"), 1) - Base.get(col("values"), 2)), "group")
    @test same(r, (group = [1, 2], values = [197, 494]))

    nulls = DataFrame([Series("val", Union{Missing, String}[missing, missing, missing, missing]), Series("col", [4, 4, 4, 4])])
    nulls = with_columns(nulls, cast_categorical(col("val")))
    parts = partition_by(nulls, "val")
    @test length(parts) == 1
    @test isequal(Tables.columntable(parts[1]), Tables.columntable(nulls))
    @test names(select(parts[1], Selectors.categorical())) == ["val"]

    positive = filter(col("A"), col("A") > 0)
    r = sort(agg(group_by(DataFrame((; A = [0, 0], B = [1, 2])), "B"), mean(positive - mean(positive))), "B")
    @test same(r, (B = [1, 2], A = [missing, missing]))

    df = DataFrame((; code = ["a", "b", "b", "b", "a"], xx = [1.0, -1.5, -0.2, -3.9, 3.0]))
    r = agg(group_by(df, "code"; maintain_order = true), when(col("xx") > min(col("xx")), true, false))
    @test same(r, (code = ["a", "b"], literal = [[false, true], [true, true, false]]))
end

# py-polars: operations/test_group_by.py::test_group_by_binary_agg_with_literal, ::test_overflow_mean_partitioned_group_by_5194,
# ::test_group_by_multiple_column_reference, ::test_group_by_empty_groups, ::test_perfect_hash_table_null_values,
# ::test_group_by_partitioned_ending_cast, ::test_group_by_series_partitioned, ::test_group_by_list_scalar_11749,
# ::test_group_by_double_on_empty_12194, ::test_group_by_when_then_no_aggregation_predicate,
# ::test_group_by_apply_first_input_is_literal
@testset "group_by: literals, empty groups and large groups" begin
    same(df, expected) = isequal(Tables.columntable(df), expected)
    gb = group_by(DataFrame((; id = ["a", "a", "b", "b"], value = [1, 2, 3, 4])), "id"; maintain_order = true)
    ids = ["a", "b"]
    @test same(agg(gb, col("value") + lit([1, 3])), (id = ids, value = [[2, 5], [4, 7]]))
    @test same(agg(gb, col("value") + lit(1)), (id = ids, value = [[2, 3], [4, 5]]))
    @test same(agg(gb, lit(1) + lit(2)), (id = ids, literal = [3, 3]))
    @test same(agg(gb, lit(1) + lit([2, 3])), (id = ids, literal = [[3, 4], [3, 4]]))
    @test same(agg(gb, alias(lit([1, 2]) + lit([3, 4]), "value")), (id = ids, value = [[4, 6], [4, 6]]))

    for T in (Int32, UInt32)
        big = DataFrame((; data = fill(T(10_00_00_00), 100_000), group = repeat(T[1, 2], 50_000)))
        r = sort(agg(group_by(big, "group"), mean(col("data"))), "group")
        @test same(r, (group = [1, 2], data = [1.0e7, 1.0e7]))
    end

    df = DataFrame((; gr = ["a", "b", "a", "b", "a", "b"], val = [1, 20, 100, 2000, 10000, 200000]))
    r = sort(agg(group_by(df, "gr"), col("val") + fill_null(shift(col("val"), 1), 0)), "gr")
    @test same(r, (gr = ["a", "b"], val = [[1, 101, 10100], [20, 2020, 202000]]))

    emptied = filter(col("a"), col("b") != 2)
    gb = group_by(DataFrame((; a = [1, 2], b = [1, 2])), "b"; maintain_order = true)
    for (e, value, dtype) in [
            (first(emptied), 1, Int64),
            (last(emptied), 1, Int64),
            (max(emptied), 1, Int64),
            (mean(emptied), 1.0, Float64),
            (median(emptied), 1.0, Float64),
            (min(emptied), 1, Int64),
            (n_unique(emptied), 1, UInt32),
            (quantile(emptied, 0.5), 1.0, Float64),
        ]
        r = agg(gb, e)
        @test same(r, (b = [1, 2], a = [value, dtype == UInt32 ? 0 : missing]))
        @test nonmissingtype(Tables.schema(r).types[2]) == dtype
    end

    keys = [
        "3", "41", "17", "5", "26", "27", "43", "45", "41", "13", "45", "48", "17", "22", "31", "25", "28", "13", "7", "26",
        "17", "4", "43", "47", "30", "28", "8", "27", "6", "7", "26", "11", "37", "29", "49", "20", "29", "28", "23", "9",
        missing, "38", "19", "7", "38", "3", "30", "37", "41", "5", "16", "26", "31", "6", "25", "11", "17", "31", "31", "20",
        "26", missing, "39", "10", "38", "4", "39", "15", "13", "35", "38", "11", "39", "11", "48", "36", "18", "11", "34", "16", "28",
        "9", "37", "8", "17", "48", "44", "28", "25", "30", "37", "30", "18", "12", missing, "27", "10", "3", "16", "27", "6",
    ]
    r = agg(group_by(select(DataFrame((; a = keys)), cast_categorical(col("a"))), "a"; maintain_order = true), alias(col("a"), "agg"))
    @test isequal(collect(r["a"]), unique(keys))
    @test isequal(collect.(collect(r["agg"])), [filter(isequal(k), keys) for k in unique(keys)])
    @test names(select(r, Selectors.categorical())) == ["a"]
    @test names(select(explode(r, "agg"), Selectors.categorical())) == ["a", "agg"]

    ones_ = DataFrame((; a = fill(1, 5), b = fill(1, 5)))
    r = agg(group_by(ones_, ["a", "b"]), alias(cast(len(), Int64), "num"))
    @test same(r, (a = [1], b = [1], num = [5]))
    @test nonmissingtype(Tables.schema(r).types[3]) == Int64

    halves = DataFrame((; a = zeros(Int, 2000), g = repeat([0, 1], 1000)))
    r = sort(agg(group_by(halves, "g"), sum(is_not_null(col("*")))), "g")
    @test same(r, (g = [0, 1], a = [1000, 1000]))

    df = DataFrame(
        (;
            group_name = ["a;b", "a;b", "c;d", "c;d", "a;b", "a;b"], parent_name = ["a", "b", "c", "d", "a", "b"],
            measurement = [["x1", "x2"], ["x1", "x2"], ["y1", "y2"], ["z1", "z2"], ["x1", "x2"], ["x1", "x2"]],
        )
    )
    r = sort(agg(group_by(df, "group_name"), alias(first(col("measurement")) == col("measurement"), "eq")), "group_name")
    @test same(r, (group_name = ["a;b", "c;d"], eq = [[true, true, true, true], [true, false]]))

    none = DataFrame((; group = Int64[], x = Int64[]))
    r = agg(group_by(none, "group"), sum((col("x") - mean(col("x")))^2))
    @test names(r) == ["group", "x"]
    @test nonmissingtype.(collect(Tables.schema(r).types)) == [Int64, Float64]

    df = DataFrame((; key = ["aa", "aa", "bb", "bb", "aa", "aa"], val = [-3, -2, 1, 4, -3, 5]))
    r = agg(
        group_by(df, "key"),
        alias(sum(when(col("val") >= 0, col("val"), missing)), "pos"),
        alias(sum(when(col("val") < 0, col("val"), missing)), "neg")
    )
    @test same(sort(r, "key"), (key = ["aa", "bb"], pos = [5, 5], neg = [-8, 0]))

    r = sort(agg(group_by(DataFrame((; x = [1, 2, 3, 4, 5], g = [1, 1, 2, 2, 2])), "g"), 2^col("x")), "g")
    @test same(r, (g = [1, 2], literal = [[2, 4], [8, 16, 32]]))
end

# py-polars: operations/test_group_by.py::test_group_by_with_null, ::test_partitioned_group_by_14954,
# ::test_partitioned_group_by_nulls_mean_21838, ::test_aggregated_scalar_elementwise_15602,
# ::test_group_by_multiple_null_cols_15623, ::test_categorical_vs_str_group_by, ::test_boolean_min_max_agg,
# ::test_partitioned_group_by_chunked, ::test_schema_on_agg, ::test_group_by_schema_err, ::test_schemas, ::test_lit_iter_schema
@testset "group_by: null keys, dtypes and output schemas" begin
    same(df, expected) = isequal(Tables.columntable(df), expected)
    df = DataFrame((; a = [missing, missing, missing, missing], b = [1, 1, 2, 2], c = ["x", "y", "z", "u"]))
    r = agg(group_by(df, ["a", "b"]; maintain_order = true), col("c"))
    @test same(r, (a = [missing, missing], b = [1, 2], c = [["x", "y"], ["z", "u"]]))

    df = select(DataFrame((; a = 0:19)), col("a") % 2)
    r = sort(agg(group_by(df, "a"), alias(col("a") > 1000, "a > 1000")), "a")
    @test same(r, NamedTuple{(:a, Symbol("a > 1000"))}(([0, 1], [fill(false, 10), fill(false, 10)])))

    df = DataFrame((; a = repeat([1, 2, 3]; inner = 10), b = [i <= 10 ? 1 : missing for i in 1:30]))
    r = sort(agg(group_by(df, "a"), mean(col("*"))), "a")
    @test same(r, (a = [1, 2, 3], b = [1.0, missing, missing]))

    r = agg(
        group_by(DataFrame((; group = [1, 2, 1])), "group"; maintain_order = true),
        alias(is_between(col("group"), 1, max(col("group"))), "foo")
    )
    @test same(r, (group = [1, 2], foo = [[true, true], [true]]))

    nulls = DataFrame([Series("a", Missing[]), Series("b", Missing[])])
    @test size(agg(group_by(nulls, col("*")), len())) == (0, 3)

    for values in (
            [string(mod(7i, 50)) for i in 1:100],
            [mod(7i, 50) < 3 ? missing : string(mod(7i, 50)) for i in 1:100],
        )
        strings = DataFrame((; a = values))
        cats = agg(group_by(select(strings, cast_categorical(col("a"))), "a"), alias(first(col("a")), "first"))
        plain = agg(group_by(strings, "a"), alias(first(col("a")), "first"))
        cats = with_columns(cats, cast(col("a"), String), cast(col("first"), String))
        @test isequal(Tables.columntable(sort(cats, "a")), Tables.columntable(sort(plain, "a")))
    end

    idx = [mod(i, 400) for i in 1:1000]
    truth = [mod(i * i, 11) > 3 for i in 1:1000]
    for c in (truth, [mod(i, 7) < 2 ? missing : truth[i] for i in 1:1000])
        gb = group_by(DataFrame((; idx, c)), "idx")
        r = select(agg(gb, alias(min(col("c")), "c_min"), alias(max(col("c")), "c_max")), sum(col("*")))
        groups = [collect(skipmissing(c[idx .== k])) for k in unique(idx)]
        expected = (idx = [sum(unique(idx))], c_min = [count(g -> !isempty(g) && all(g), groups)], c_max = [count(any, groups)])
        @test same(r, expected)
        @test nonmissingtype.(collect(Tables.schema(r).types)) == [Int64, UInt32, UInt32]
    end

    n = 1000
    chunked = vstack(DataFrame((; x = sin.(1:n), y = cos.(1:n))), DataFrame((; x = sin.((n + 1):2n), y = cos.((n + 1):2n))))
    chunked = hstack(chunked, [Series("oo", repeat([0, 1]; inner = n))])
    whole = DataFrame((; x = sin.(1:2n), y = cos.(1:2n), oo = repeat([0, 1]; inner = n)))
    a = sort(agg(group_by(chunked, "oo"), sum(col("*"))), "oo")
    b = agg(group_by(whole, "oo"; maintain_order = true), sum(col("*")))
    @test collect(a["oo"]) == collect(b["oo"]) == [0, 1]
    @test collect(a["x"]) ≈ collect(b["x"]) && collect(a["y"]) ≈ collect(b["y"])

    lf = lazy(DataFrame((; a = ["x", "x", "y", "n"], b = [1, 2, 3, 4])))
    aggs = [
        alias(f(col("b")), name) for (f, name) in
            ((min, "min"), (max, "max"), (sum, "sum"), (first, "first"), (last, "last"), (Polars.item, "item"))
    ]
    schema = collect_schema(agg(group_by(lf, "a"), aggs))
    @test schema.names == (:a, :min, :max, :sum, :first, :last, :item)
    @test nonmissingtype.(collect(schema.types)) == [String; fill(Int64, 6)]

    missing_key = group_by(lazy(DataFrame((; foo = [missing, 1, 2], bar = [1, 2, 3]))), "not-existent")
    failing = agg(missing_key, alias(max(col("bar")), "max_bar"))
    @test_throws PolarsError collect_schema(failing)

    for (data, e, selected, grouped) in [
            ((; x = ["x"], y = ["y"]), coalesce(col("x"), col("y")), String, Vector{Union{Missing, String}}),
            ((; x = [true]), sum(col("x")), UInt32, UInt32),
            ((; a = [[1, 2]]), Lists.sum(col("a")), Int64, Vector{Union{Missing, Int64}}),
        ]
        df = DataFrame(data)
        @test nonmissingtype(Tables.schema(select(df, e)).types[1]) == selected
        @test nonmissingtype(Tables.schema(agg(group_by(df, lit(1)), e)).types[2]) == grouped
    end

    df = DataFrame(
        (;
            key = fill("A", 4),
            dates = [Date(1970, 1, 1), Date(1970, 1, 1), Date(1970, 1, 2), Date(1970, 1, 3)],
        )
    )
    r = agg(group_by(df, "key"), Base.unique(col("dates"); maintain_order = true) + Day(1))
    @test same(r, (key = ["A"], dates = [[Date(1970, 1, 2), Date(1970, 1, 3), Date(1970, 1, 4)]]))
end

# py-polars: operations/test_group_by.py::test_absence_off_null_prop_8224, ::test_grouped_slice_literals,
# ::test_group_by_agg_19173, ::test_group_by_lit_series, ::test_group_by_list_column, ::test_partitioned_group_by_21634,
# ::test_group_by_cse_dup_key_alias_22238, ::test_group_by_22328, ::test_group_by_arrays_22574,
# ::test_group_by_empty_rows_with_literal_21959, ::test_group_by_empty_dtype_22716, ::test_group_by_implode_22870,
# ::test_group_by_empty_groups_23338, ::test_group_by_filter_all_22955
@testset "group_by: list, array and empty-group outputs" begin
    same(df, expected) = isequal(Tables.columntable(df), expected)
    df = DataFrame(
        (;
            group = [1, 1, 2, 2], vals_num = [10.0, 11.0, 12.0, 13.0],
            vals_partial = [missing, missing, 12.0, 13.0], vals_null = [missing, missing, missing, missing],
        )
    )
    sub(column, min_column) = col(column) - min(col(min_column))
    r = collect(
        agg(
            group_by(lazy(df), "group"),
            alias(sub("vals_num", "vals_num"), "sub_num"),
            alias(sub("vals_num", "vals_partial"), "sub_partial"),
            alias(sub("vals_num", "vals_null"), "sub_null")
        )
    )
    @test nonmissingtype.(collect(Tables.schema(r).types)) == [Int64; fill(Vector{Union{Missing, Float64}}, 3)]

    for maintain_order in (false, true)
        q = agg(
            group_by(lazy(DataFrame((; idx = [1, 2, 3]))), lit(true); maintain_order),
            alias(slice(implode(lit([1, 2])), -1, 1), "x"),
            alias(slice(lit([1, 2]), -1, 1), "x2"),
            alias(slice(lit([[1, 2]]), -1, 1), "x3")
        )
        r = collect(q)
        @test same(r, (literal = [true], x = [[[1, 2]]], x2 = [[2]], x3 = [[[1, 2]]]))
        @test nonmissingtype.(collect(collect_schema(q).types)) == nonmissingtype.(collect(Tables.schema(r).types))
    end

    none = head(DataFrame((; x = [1.0], g = [0])), 0)
    r = agg(group_by(none, "g"), (col("x") - sum(col("x")) * col("x"))^2)
    @test size(r) == (0, 2) && names(r) == ["g", "x"]
    @test nonmissingtype.(collect(Tables.schema(r).types)) == [Int64, Vector{Union{Missing, Float64}}]

    df = DataFrame((; x = ones(20), y = repeat([0, 1], 10)))
    r = collect(agg(group_by(lazy(df), "y"), dot(col("x"), lit(ones(10)))))
    @test same(sort(r, "y"), (y = [0, 1], x = [10.0, 10.0]))

    r = agg(group_by(DataFrame((; a = [1, 2, 3], b = [[1, 2], [3], [1, 2]])), "b"), sum(col("a")))
    @test same(sort(r, "b"), (b = [[1, 2], [3]], a = [4, 2]))

    r = agg(group_by(DataFrame((; grp = fill(1, 1000), x = fill(1, 1000))), "grp", lit(true)))
    @test same(r, (grp = [1], literal = [true]))

    q = agg(
        group_by(lazy(DataFrame((; a = [1, 1, 2, 2, -1], x = [0, 1, 2, 3, 10]))), abs(col("a")), alias(abs(col("a")), "a_with_alias")),
        sum(col("x"))
    )
    @test same(sort(collect(q), "a"), (a = [1, 2], a_with_alias = [1, 2], x = [11, 5]))

    df1 = lazy(select(DataFrame((; x = [fill(1, 10); fill(2, 10)], y = fill(3.0f0, 20))), shuffle(col("x")), col("y")))
    df2 = lazy(DataFrame((; x = fill(4, 20))))
    means = with_columns(agg(group_by(df1, "x"), mean(col("*"))), alias(col("y"), "z"))
    r = collect(with_columns(leftjoin(df2, means, "x"), fill_null(col("z"), 0)))
    @test size(r) == (20, 3)

    for maintain_order in (false, true)
        arrays = select(DataFrame((; a = [[1], [2], [2]])), Lists.to_array(col("a"), 1))
        r = agg(group_by(arrays, "a"; maintain_order), len())
        @test names(select(r, Selectors.array())) == ["a"]
        r = explode(r, "a")
        maintain_order || (r = sort(r, "a"))
        @test same(r, (a = [1, 2], len = [1, 2]))

        nested = select(
            DataFrame((; a = [[[1, 2]], [[2, 3]], [[2, 3]]])),
            Lists.to_array(Lists.apply(col("a"), Lists.to_array(element(), 2)), 1)
        )
        r = agg(group_by(nested, "a"; maintain_order), len())
        @test names(select(r, Selectors.array())) == ["a"]
        r = explode(explode(r, "a"), "a")
        maintain_order || (r = sort(r, ["a", "len"]))
        @test same(r, (a = [1, 2, 2, 3], len = [1, 1, 2, 2]))
    end

    lf = lazy(DataFrame((; a = [1, 2, 3], b = [4, 5, 6], c = [1, 1, 3])))
    q = agg(group_by(filter(lf, col("c") == 99), alias(lit(Int32(1)), "d"), col("a"), col("b")))
    @test size(collect(q)) == (0, 3)
    @test nonmissingtype.(collect(collect_schema(q).types)) == [Int32, Int64, Int64]

    r = agg(group_by(DataFrame((; a = String[], b = Int64[])), "a"), alias(all(col("b") == int_range(0, len())), "x"))
    @test size(r) == (0, 2) && names(r) == ["a", "x"]
    @test nonmissingtype.(collect(Tables.schema(r).types)) == [String, Bool]

    mapped = replace_strict(col("x"), implode(lit(["a", "b"])), implode(lit([1, 2])); default = -1)
    r = agg(group_by(DataFrame((; x = ["a", "b"])), col("x")), alias(mapped, "y"))
    @test same(sort(r, "x"), (x = ["a", "b"], y = [[1], [2]]))

    df = DataFrame((; k = [10, 10, 20, 30, 40, 50, 60, 70, 80, 90], a = [1, 1, 2, 3, 4, 5, 6, 7, 8, 9]))
    expected = (k = collect(10:10:90), a = [2; zeros(Int, 8)])
    @test same(sort(agg(group_by(df, "k"), sum(fill_nan(filter(col("a"), col("a") == 1), missing))), "k"), expected)
    @test same(sort(agg(group_by(df, "k"), sum(filter(col("a"), col("a") == 1))), "k"), expected)

    df = DataFrame((; grp = [1, 2, 3, 4, 5], value = [10, 20, 30, 40, 50]))
    r = sort(agg(group_by(df, "grp"), filter(col("*"), col("value") > 20)), "grp")
    @test same(r, (grp = [1, 2, 3, 4, 5], value = [Int[], Int[], [30], [40], [50]]))
end

# py-polars: operations/test_group_by.py::test_group_by_series_lit_22103, ::test_group_by_filter_sum_23897,
# ::test_group_by_shift_filter_23910, ::test_group_by_having, ::test_group_by_input_independent_with_len_23868,
# ::test_group_by_head_tail_24215, ::test_slice_group_by_offset_24259, ::test_group_by_first_nondet_24278,
# ::test_group_by_cum_sum_key_24489, ::test_group_by_length_preserving_on_scalar, ::test_group_by_filter_24838
@testset "group_by: filters, slices and literals per group" begin
    same(df, expected) = isequal(Tables.columntable(df), expected)
    for maintain_order in (false, true)
        ordered(r, by) = maintain_order ? r : sort(r, by)
        gb(df, by) = group_by(df, by; maintain_order)

        r = agg(gb(DataFrame((; g = [0, 1])), "g"), alias(lit([42, 2, 3]), "foo"))
        @test same(ordered(r, "g"), (g = [0, 1], foo = [[42, 2, 3], [42, 2, 3]]))

        w = filter(col("weight"), is_finite(col("value")))
        w = w / sum(w)
        df = DataFrame((; id = [8113, 9110, 9110], value = [missing, missing, 1.0], weight = [1.0, 1.0, 1.0]))
        @test same(ordered(agg(gb(df, "id"), sum(w)), "id"), (id = [8113, 9110], weight = [0.0, 1.0]))

        df = DataFrame((; a = [3, 7, 5, 9, 2, 1], b = [2, 2, 2, 3, 3, 1]))
        r = agg(gb(df, "b"), alias(sum(filter(col("a"), col("a") > shift(col("a"), 1))), "tt"))
        expected = (b = [2, 3, 1], tt = [7, 0, 0])
        @test maintain_order ? same(r, expected) : same(sort(r, "b"), (b = [1, 2, 3], tt = [0, 7, 0]))

        # `having` is a filter on the aggregated frame
        df = DataFrame((; grp = ["A", "A", "B", "B", "C", "C"], value = [10, 15, 5, 15, 5, 10]))
        r = filter(agg(gb(df, "grp"), alias(mean(col("value")), "m")), col("m") >= 10)
        @test same(ordered(select(r, col("grp")), "grp"), (grp = ["A", "B"],))

        df = DataFrame((; station = ["A", "A", "B"], num_rides = [1, 2, 3]))
        first_agg = agg(
            gb(df, "station"), mean(Selectors.as_expr(Selectors.numeric())),
            alias(col("num_rides"), "rides_per_day")
        )
        expected = (station = ["A", "B"], num_rides = [1.5, 3.0], rides_per_day = [[1, 2], [3]])
        for f in (head, Base.tail)
            r = explode(agg(gb(first_agg, "station"), f(col("*"), 1)), "num_rides", "rides_per_day")
            @test same(ordered(r, "station"), expected)
        end

        r = agg(gb(DataFrame((; a = [1, 1, 2, 2, 3], b = [1, 2, 1, 2, 1])), "a"), alias(filter(lit(2), col("b") != 1), "b"))
        @test same(ordered(r, "a"), (a = [1, 2, 3], b = [[2], [2], Int[]]))
        @test nonmissingtype(Tables.schema(r).types[2]) == Vector{Union{Missing, Int64}}
    end

    r = agg(group_by(DataFrame((; a = ["A", "B", "C"])), lit("G")), len())
    @test same(r, (literal = ["G"], len = [3]))
    @test nonmissingtype.(collect(Tables.schema(r).types)) == [String, UInt32]

    df = DataFrame((; letters = ["c", "c", "a", "c", "a", "b", "d"], nrs = [1, 2, 3, 4, 5, 6, missing]))
    r = agg(group_by(df, "letters"), alias(drop_nulls(col("nrs")), "x"), alias(Base.tail(drop_nulls(col("nrs")), 1), "tail"))
    @test same(
        sort(r, "letters"),
        (letters = ["a", "b", "c", "d"], x = [[3, 5], [6], [1, 2, 4], Int[]], tail = [[5], [6], [4], Int[]])
    )

    values = [
        96, 86, 0, 86, 43, 50, 9, 14, 98, 39, 93, 7, 71, 1, 93, 41, 56, 56, 93, 41, 58, 91, 81, 29, 81, 68, 5, 9, 32, 93, 78,
        34, 17, 40, 14, 2, 52, 77, 81, 4, 56, 42, 64, 12, 29, 58, 71, 98, 32, 49, 34, 86, 29, 94, 37, 21, 41, 36, 9, 72, 23,
        28, 71, 9, 66, 72, 84, 81, 23, 12, 64, 57, 99, 15, 77, 38, 95, 64, 13, 91, 43, 61, 70, 47, 39, 75, 47, 93, 45, 1, 95,
        55, 29, 5, 83, 8, 3, 6, 45, 84,
    ]
    q = select(agg(group_by(lazy(DataFrame((; a = values, idx = 0:99))), "a"), first(col("idx"))), alias(col("idx"), "a"))
    expected_sum = sum(findfirst(==(v), values) - 1 for v in unique(values))
    @test all(sum(collect(collect(q)["a"])) == expected_sum for _ in 1:11)

    r = collect(agg(group_by(lazy(DataFrame((; x = [1, 2]))), cum_sum(col("x") > 1))))
    @test same(sort(r, "x"), (x = [0, 1],))
    @test nonmissingtype(Tables.schema(r).types[1]) == UInt32

    r = agg(
        group_by(DataFrame((; a = [[1], [2], [3]])), lit(1)),
        alias(reverse(first(col("a"))), "a"), alias(first(col("a")), "b"), alias(reverse(col("a")), "c"),
        alias(reverse(lit(1)), "d"), alias(Base.unique(lit(1)), "e")
    )
    @test same(r, (literal = [1], a = [[1]], b = [[1]], c = [[[3], [2], [1]]], d = [1], e = [[1]]))
end

# py-polars: operations/test_group_by.py::test_group_by_agg_on_lit, ::test_double_aggregations,
# ::test_group_by_filter_parametric, ::test_group_broadcast_binary_apply_expr_25046
@testset "group_by: every aggregation of a literal or a first value" begin
    # there is no `len` of an expression: the two counts add up to it
    fs = [
        min, max, mean, sum, x -> count(x) + null_count(x), count, first, last, n_unique, implode, std, var,
        x -> quantile(x, 0.5), nan_min, nan_max, skew, null_count, prod, x -> cor(x, x),
    ]
    aggs(x) = [alias(f(x), "c$i") for (i, f) in enumerate(fs)]
    for b in ([1, 1], [missing, 1]), maintain_order in (false, true)
        df = DataFrame((; a = [1, 2], b))
        gb = group_by(df, "a"; maintain_order)
        literal = select(df, alias(lit([1, 2]), "a"), aggs(lit(1))...)
        @test isequal(Tables.columntable(sort(agg(gb, aggs(lit(1))), "a")), Tables.columntable(literal))
        @test isequal(
            Tables.columntable(sort(agg(gb, aggs(col("b"))), "a")),
            Tables.columntable(sort(agg(gb, aggs(first(col("b")))), "a"))
        )
    end

    df = DataFrame((; a = [1, 1, 2, 2, 3], b = [1, 2, 1, 2, 1]))
    lhs = [lit(2), col("a"), first(col("a")), reverse(col("a")), forward_fill(col("a"))]
    rhs = [
        col("b") == 3, col("b") != 3, reverse(col("b")) == 3, reverse(col("b")) != 3, fill_null(col("b"), 1) != 3,
        fill_null(col("b"), 1) == 3, lit(true), lit(false), lit([true]), lit([false]), first(lit([true])), first(lit([false])),
    ]
    for l in lhs, r in rhs, f in (implode, sum, first)
        e = alias(f(filter(l, r)), "a")
        @test isequal(collect(agg(group_by(df, lit(1)), e)["a"]), collect(select(df, e)["a"]))
    end

    df = DataFrame((; g = [10, 10, 20], a = [1, 2, 3]))
    operands = [col("a"), filter(col("a"), col("a") <= 1), first(col("a")), alias(lit(1), "one"), lit([1])]
    for l in operands, r in operands, op in (+, ^)
        e = alias(implode(op(l, r)), "o")
        @test isequal(collect(agg(group_by(df, lit(1)), e)["o"]), collect(select(df, e)["o"]))
    end
end

# py-polars: operations/test_group_by.py::test_group_by_enum_min_max_18394, ::test_group_by_unique_parametric,
# ::test_group_by_any_all, ::test_group_by_rolling_fill_null_25036, ::test_group_by_explode_none_dtype_25045,
# ::test_group_by_forward_backward_fill, ::test_group_by_drop_nulls, ::test_group_by_drop_nans
@testset "group_by: per-group results match select and Lists.agg" begin
    same(df, expected) = isequal(Tables.columntable(df), expected)
    eq(a, b) = isequal(Tables.columntable(a), Tables.columntable(b))
    others(name) = Selectors.as_expr(exclude(name))

    for s in ([1], [3, 1, 3, missing, 1, missing], [NaN, 1.0, NaN, missing], ["b", "a", "b"])
        df = DataFrame((; a = s))
        for (f, scalar, ordered) in (
                (n_unique, true, true), (x -> Base.unique(x), false, false),
                (x -> Base.unique(x; maintain_order = true), false, true),
            )
            values(r) = ordered ? collect(r["a"]) : sort(collect(r["a"]))
            flat(r) = select(r, flatten(col("a"); empty_as_null = false))
            for input in (col("a"), first(col("a")))
                grouped = select(agg(group_by(df, lit(1)), f(input)), col("a"))
                @test isequal(values(select(df, f(input))), values(scalar ? grouped : flat(grouped)))
            end
            listed = flat(select(df, Lists.apply(implode(col("a")), f(element()))))
            @test isequal(values(select(df, f(col("a")))), values(listed))
        end
    end

    combos = [[true, missing], [missing, missing], [false, missing], [true, true], [false, false], [true, false]]
    xs = Polars.Series[Series("x$i", Vector{Union{Missing, Bool}}(c)) for (i, c) in enumerate(combos)]
    df = DataFrame(pushfirst!(xs, Series("g", [1, 1])))
    cl = Selectors.as_expr(Selectors.starts_with("x"))
    none = DataFrame((; x = Bool[]))
    for f in (any, all, x -> any(x; ignore_nulls = false), x -> all(x; ignore_nulls = false))
        selected = select(df, f(cl))
        @test size(selected) == (1, 6)
        @test eq(selected, select(agg(group_by(df, alias(lit(1), "lit")), f(cl)), others("lit")))
        @test eq(selected, select(agg(group_by(df, "g"), f(cl)), others("g")))
        @test eq(selected, select(df, Lists.agg(implode(cl), f(element()))))
        empty = select(none, f(cl))
        grouped = agg(group_by(DataFrame((; x = [missing])), alias(lit(1), "lit")), f(lit(Series("x", Bool[]))))
        @test collect(empty["x"]) == collect(grouped[2])
        @test eq(empty, select(none, Lists.agg(implode(cl), f(element()))))
    end

    combos = [
        [1, missing, 2, missing, missing], [missing, 1, 2, 3, 4], [missing, missing, missing, missing, missing],
        [1, 2, 3, 4, 5], [1, missing, 2, 3, 4], [missing, missing, missing, missing, 1],
        [1, missing, missing, missing, missing], [missing, missing, missing, 1, missing],
        [missing, 1, missing, missing, missing],
    ]
    names_ = ["x$i" for i in 1:9]
    xs = Polars.Series[Series(n, Vector{Union{Missing, Int64}}(c)) for (n, c) in zip(names_, combos)]
    df = DataFrame(pushfirst!(xs, Series("g", fill(1, 5))))
    none = DataFrame((; x = Int64[]))
    for (f, scalar) in (
            (forward_fill, false), (backward_fill, false),
            (x -> forward_fill(x; limit = 1), false), (x -> backward_fill(x; limit = 1), false),
            (x -> forward_fill(x; limit = 2), false), (x -> backward_fill(x; limit = 2), false),
            (x -> min(forward_fill(x)), true), (x -> min(backward_fill(x)), true),
            (x -> first(forward_fill(x)), true), (x -> first(backward_fill(x)), true),
        )
        selected = select(df, f(cl))
        @test size(selected) == (scalar ? 1 : 5, 9)
        for (key, drop_) in ((alias(lit(1), "lit"), "lit"), ("g", "g"))
            grouped = select(agg(group_by(df, key), f(cl)), others(drop_))
            @test eq(selected, scalar ? grouped : explode(grouped, names_))
        end
        @test eq(selected, explode(select(df, Lists.apply(implode(cl), f(element()))), names_))
        empty = collect(select(none, f(cl))["x"])
        grouped = select(
            agg(group_by(DataFrame((; x = [missing])), alias(lit(1), "lit")), f(lit(Series("x", Int64[])))),
            others("lit")
        )
        scalar || (grouped = select(grouped, reshape(col("*"), -1)))
        @test isequal(empty, collect(grouped[1]))
        @test isequal(empty, collect(select(none, reshape(Lists.apply(implode(cl), f(element())), -1))["x"]))
    end

    for s in ([1.0, missing, NaN, 2.0], Union{Missing, Float64}[], [missing, missing]), f in (drop_nulls, drop_nans)
        df = DataFrame((; f = s))
        selected = select(df, f(col("f")))
        kept = f === drop_nulls ? filter(!ismissing, s) : filter(v -> ismissing(v) || !isnan(v), s)
        @test same(selected, (f = kept,))
        grouped = agg(group_by(df, alias(lit(1), "lit")), f(col("f")))
        @test eq(selected, select(grouped, reshape(col("f"), -1)))
        @test eq(selected, select(df, reshape(Lists.apply(implode(col("f")), f(element())), -1)))
    end
    none = DataFrame((; f = Int64[]))
    for f in (drop_nulls, drop_nans)
        grouped = agg(group_by(DataFrame((; x = [missing])), alias(lit(1), "lit")), f(lit(Series("f", Int64[]))))
        @test size(select(grouped, reshape(others("lit"), -1))) == (0, 1)
        @test size(select(none, reshape(Lists.apply(implode(col("f")), f(element())), -1))) == (0, 1)
    end

    df = DataFrame(
        (;
            date = repeat([Date(2013, 1, 1), Date(2013, 1, 2), Date(2013, 1, 3)], 2),
            group = repeat(["A", "B"]; inner = 3), value = [missing, missing, 3, 4, missing, missing],
        )
    )
    r = agg(rolling(df, "date", ["group"]; period = "2d"), last(forward_fill(col("value"))))
    @test same(r, (group = collect(df["group"]), date = collect(df["date"]), value = [missing, missing, 3, 4, 4, missing]))

    df = DataFrame((; a = [missing, missing, missing], b = [1.0, 2.0, missing]))
    @test same(agg(group_by(df, lit(1)), flatten(col("a"))), (literal = [1], a = [[missing, missing, missing]]))
    @test length(first(collect(agg(group_by(df, lit(1)), flatten(col("b")))["b"]))) == 3
    r = select(df, over(implode(coalesce(flatten(col("a")), flatten(col("b")))), int_range(0, len())))
    @test same(r, (a = [[1.0], [2.0], [missing]],))
end

# py-polars: operations/test_group_by.py::test_grouped_agg_parametric, ::test_group_by_skew_kurtosis
@testset "group_by: grouped expressions match the same expression on each group" begin
    df = DataFrame(
        (;
            key = UInt8[0, 1, 2, 3, 0, 1, 2, 0, 1, 0, 0, 2],
            x = [5, 3, missing, 1, 5, missing, 2, 7, 3, missing, 2, 2],
            y = ["b", "a", "a", missing, "b", "c", "c", "a", "a", "b", missing, "d"],
        )
    )
    pattern(x) = int_range(len(x) - len(x), len(x)) % 3 == 0
    len(x) = count(x) + null_count(x)
    exprs = [
        x -> Base.unique(x; maintain_order = true), drop_nans, drop_nulls, null_count, n_unique,
        x -> filter(x, int_range(0, len(x)) % 3 == 0), x -> shift(x, 1), forward_fill, backward_fill, reverse,
        x -> any(pattern(x)), x -> all(pattern(x)), x -> head(x, 2), first,
        x -> over(fill_null(x, first(x)), x), x -> over(first(x), x),
        x -> over(fill_null(x, first(x)), x; mapping_strategy = :join),
        x -> over(fill_null(x, first(x)), x; mapping_strategy = :explode),
        x -> over(forward_fill(x), x),
        x -> over(fill_null(x, first(x)), x; order_by = x),
        x -> over(fill_null(x, first(x)), x; order_by = x, descending = true),
        x -> gather(x, slice(int_range(0, len(x)), 1, 3)),
    ]
    values_of(v) = v isa AbstractVector ? collect(v) : [v]
    # the last one puts a literal in place of the column
    transforms = [
        identity, first, x -> slice(x, 1, 3), x -> flatten(implode(x)), x -> over(forward_fill(x), x),
        _ -> lit(Int64(5)),
    ]
    for name in ("x", "y"), (i, f) in enumerate(exprs), (j, t) in enumerate(transforms)
        name == "y" && i == 2 && continue  # no NaN to drop from strings
        window = 15 <= i <= 21
        window && j > 1 && continue
        e = alias(f(t(col(name))), "out")
        gb = group_by(df, "key"; maintain_order = true)
        grouped = agg(gb, e)
        results = Any[grouped["out"]]
        window || push!(results, select(agg(gb, col(name)), alias(Lists.apply(col(name), f(t(element()))), "out"))["out"])
        expected = [collect(select(filter(df, col("key") == k), e)["out"]) for k in grouped["key"]]
        for result in results
            # `:join` makes a list in every row
            actual = i == 17 ? [collect.(collect(v)) for v in result] : values_of.(result)
            @test isequal(actual, i == 17 ? [collect.(v) for v in expected] : expected)
        end
    end

    moments = [
        skew, x -> skew(x; bias = false), Polars.kurtosis, x -> Polars.kurtosis(x; fisher = false),
        x -> Polars.kurtosis(x; bias = false), x -> Polars.kurtosis(x; fisher = false, bias = false),
    ]
    columns = ["c$i" for i in 1:6]
    aggs(x) = [alias(f(x), c) for (f, c) in zip(moments, columns)]
    eq(a, b) = isequal(Tables.columntable(a), Tables.columntable(b))
    for s in ([1.0, 2.0, 7.0, -3.0, 4.5], [1.0, missing, NaN, 2.0], Float64[], [1.0e300, -1.0e300, 0.0], Union{Missing, Float64}[missing])
        df = DataFrame((; f = s))
        selected = select(df, aggs(col("f")))
        listed = select(select(df, implode(col("f"))), [alias(Lists.agg(col("f"), f(element())), c) for (f, c) in zip(moments, columns)])
        @test eq(selected, listed)
        isempty(s) && continue
        for x in (col("f"), first(col("f")))
            @test eq(select(df, aggs(x)), select(agg(group_by(df, lit(1)), aggs(x)), columns))
        end
    end
end

# py-polars: operations/test_group_by.py::test_n_unique_masked_bools, ::test_group_bool_unique_25267,
# ::test_group_by_first_last, ::test_group_by_first_last_big, ::test_agg_first_last_non_null_25405
@testset "group_by: n_unique, unique, first and last" begin
    same(df, expected) = isequal(Tables.columntable(df), expected)
    eq(a, b) = isequal(Tables.columntable(a), Tables.columntable(b))
    for (key, a, mask) in (
                ([0, 0, 0, 0, 1], [true, false, false, false, false], [false, false, false, false, true]),
                ([0, 0, 1, 1], [false, false, false, false], [false, false, true, true]),
            ), maintain_order in (false, true)
        df = with_columns(DataFrame((; key, a)), alias(when(lit(mask), col("a"), missing), "a"))
        r = agg(group_by(df, "key"; maintain_order), n_unique(col("a")))
        expected = (key = [0, 1], a = [1, 1])
        @test same(sort(r, "key"), expected)
        @test nonmissingtype(Tables.schema(r).types[2]) == UInt32
        listed = with_columns(agg(group_by(df, "key"; maintain_order), col("a")), Lists.agg(col("a"), n_unique(element())))
        @test same(sort(listed, "key"), expected)
    end

    df = DataFrame(
        (;
            id = ["A", "A", "B", "B", "C", "C"], str_values = ["D", "E", "F", "F", "G", "G"],
            bool_values = [true, false, true, true, false, false],
        )
    )
    expected = (
        id = ["A", "B", "C"], str_values = [["D", "E"], ["F"], ["G"]],
        bool_values = [[true, false], [true], [false]],
    )
    for maintain_order in (false, true)
        gb = group_by(df, "id"; maintain_order)
        r = agg(gb, Base.unique(col("str_values", "bool_values"); maintain_order = true))
        @test same(sort(r, "id"), expected)
        listed = with_columns(
            agg(gb, "str_values", "bool_values"),
            Lists.agg(col("str_values", "bool_values"), Base.unique(element(); maintain_order = true))
        )
        @test same(sort(listed, "id"), expected)
        unordered = agg(gb, Base.unique(col("str_values", "bool_values")))
        sorted = with_columns(unordered, Lists.sort(col("str_values", "bool_values"); descending = true))
        @test same(
            sort(sorted, "id"),
            (id = ["A", "B", "C"], str_values = [["E", "D"], ["F"], ["G"]], bool_values = expected.bool_values)
        )
    end

    # there is no cast to a list type; a null stays null, not a list of one null
    conversions = (
        identity, x -> cast(x, Bool), x -> cast(x, String), x -> cast_categorical(cast(x, String)),
        x -> when(is_not_null(x), concat_list(x), missing),
    )
    for n in (10, 100, 519, 1056, 10_432), nulls in (true, false), as_slice in (false, true)
        a = Union{Missing, Int32}[]
        for g in 0:4
            nulls && append!(a, fill(missing, g))
            append!(a, (g + 1):(nulls ? n - g : n + g))
            nulls && append!(a, fill(missing, g))
        end
        lf = lazy(DataFrame((; idx = repeat(Int32(1):Int32(5); inner = n), a)))
        as_slice && (lf = sort(lf, "idx"))
        first_values = nulls ? [1, missing, missing, missing, missing] : collect(1:5)
        last_values = nulls ? [n, missing, missing, missing, missing] : collect(n:(n + 4))
        for (i, convert_) in enumerate(conversions)
            # the small size covers the dtypes, the others the sizes
            n > 100 && i > 1 && continue
            typed = with_columns(lf, alias(convert_(col("a")), "a"))
            gb = group_by(typed, "idx"; maintain_order = true)
            values(e) = collect(select(DataFrame((; a = e)), alias(convert_(col("a")), "a"))["a"])
            for (f, expected) in (
                    (first, first_values), (last, last_values),
                    (x -> first(drop_nulls(x)), collect(1:5)),
                    (x -> last(drop_nulls(x)), nulls ? collect(n:-1:(n - 4)) : last_values),
                )
                r = collect(agg(gb, f(col("a"))))
                @test collect(r["idx"]) == 1:5
                @test isequal(collect(r["a"]), values(convert(Vector{Union{Missing, Int32}}, expected)))
            end
        end
    end

    lf = lazy(DataFrame((; a = [1, 1, 1, 1, 2, 2, 2, 2, 2], b = [1, 2, 3, missing, missing, 4, 5, 6, missing])))
    for (f, per_group) in ((first, [1, 4]), (last, [3, 6]))
        e = f(drop_nulls(col("b")))
        r = collect(agg(group_by(lf, "a"; maintain_order = true), e))
        @test same(r, (a = [1, 2], b = per_group))
        r = collect(with_columns(lf, over(e, col("a"))))
        @test same(r, (a = [1, 1, 1, 1, 2, 2, 2, 2, 2], b = [fill(per_group[1], 4); fill(per_group[2], 5)]))
    end
end

# py-polars: operations/test_group_by.py::test_sorted_group_by, ::test_sorted_group_by_slice, ::test_unique_head_tail_26429,
# ::test_group_by_cse_alias_26423, ::test_group_by_arg_max_boolean_26978, ::test_structify_keyword_27147,
# ::test_group_by_arg_max_arg_min_binary_27171, ::test_group_by_arg_max_string_single_element_27171,
# ::test_group_by_arg_min_string_nullable_single_element_27171, ::test_group_by_max_by_min_by_string_single_element_27171,
# ::test_group_by_sort_flag_27672, ::test_group_by_when_then_with_mutated_idxs, ::test_group_by_max_sorted_nan_28121,
# ::test_group_by_f16_agg_28353
@testset "group_by: sorted input, arg_max and arg_min, f16" begin
    same(df, expected) = isequal(Tables.columntable(df), expected)
    lf = lazy(DataFrame((; a = [1, 1, 2, 2, 3, 3, 3], b = [4, 5, 8, 1, 0, 1, 3])))
    expected = (a = [1, 2, 3], b_first = [4, 8, 0], b_sum = [9, 9, 4], b = [[4, 5], [8, 1], [0, 1, 3]])
    aggs = [alias(first(col("b")), "b_first"), alias(sum(col("b")), "b_sum"), col("b")]
    for q in (lf, sort(lf, "a"))
        r = collect(agg(group_by(q, "a"), aggs); engine = :streaming)
        @test same(sort(r, "a"), expected)
    end
    with_id = with_columns(lf, alias(rle_id(col("a")), "c"))
    for q in (with_id, sort(with_id, ["a", "c"]))
        r = collect(agg(group_by(q, "a", "c"), aggs); engine = :streaming)
        @test same(select(sort(r, "a"), "a", "b_first", "b_sum", "b"), expected)
        @test collect(sort(r, "a")["c"]) == [0, 1, 2]
    end

    lf = lazy(with_row_index(DataFrame((; a = repeat([0, 5, 2, 1, 3], 50)))))
    lf = sort(with_columns(lf, fld(col("index"), 5)), "index")
    lf = agg(group_by(lf, "index"; maintain_order = true), sum(col("a")) + first(col("index")))
    indices = 0:49
    for (q, rows) in [
            (head(lf, 2), 1:2), (Polars.slice(lf, 1, 3), 2:4), (Base.tail(lf, 2), 49:50), (Polars.slice(lf, 5, 1), 6:6),
            (Polars.slice(lf, 5, 0), 1:0), (Polars.slice(lf, 2, 1), 3:3), (Polars.slice(lf, 50, 1), 1:0),
            (Polars.slice(lf, 20, 30), 21:50),
        ]
        @test same(collect(q), (index = indices[rows], a = (11:60)[rows]))
    end

    five = lazy(DataFrame((; x = [1, 2, 3, 4, 5])))
    for t in (0, 1, 4, 5, 6, 10)
        @test size(collect(Base.tail(unique(five), t))) == (min(t, 5), 1)
    end

    q = agg(group_by(lazy(DataFrame((; a = [1, 2, 1, 2, 3, 4]))), "a"), len(), alias(len(), "len_a"))
    r = sort(collect(q), "a")
    @test same(r, (a = [1, 2, 3, 4], len = [2, 2, 1, 1], len_a = [2, 2, 1, 1]))
    @test nonmissingtype.(collect(Tables.schema(r).types)) == [Int64, UInt32, UInt32]

    df = DataFrame((; group = fill("A", 5), val = [false, false, true, true, true]))
    r = agg(group_by(df, "group"), arg_max(col("val")))
    @test same(r, (group = ["A"], val = [2]))
    @test nonmissingtype(Tables.schema(r).types[2]) == UInt32
    # `max_by` is taking at the position of the maximum
    r = with_columns(with_row_index(df), over(Base.get(col("index"), arg_max(col("val"))), col("group")))
    index = collect(r["index"])
    @test allequal(index) && first(index) in (2, 3, 4)

    r = agg(group_by(DataFrame((; b = [1, 1, 2])), "b"), alias(len(), "__structify"))
    @test same(sort(r, "b"), (b = [1, 2], __structify = [2, 1]))
    @test nonmissingtype(Tables.schema(r).types[2]) == UInt32

    by_key(df, e) = agg(group_by(df, "key"; maintain_order = true), e)
    bytes = DataFrame((; key = ["a", "a", "b"], val = [b"x", b"y", b"z"]))
    @test same(by_key(bytes, arg_max(col("val"))), (key = ["a", "b"], val = [1, 0]))
    @test same(by_key(bytes, arg_min(col("val"))), (key = ["a", "b"], val = [0, 0]))
    strings = DataFrame((; key = ["a", "a", "b"], val = ["x", "y", "z"]))
    r = by_key(strings, arg_max(col("val")))
    @test same(r, (key = ["a", "b"], val = [1, 0]))
    @test nonmissingtype(Tables.schema(r).types[2]) == UInt32
    nullable = DataFrame((; key = ["a", "a", "b", "c"], val = ["x", missing, "z", "w"]))
    @test same(by_key(nullable, arg_min(col("val"))), (key = ["a", "b", "c"], val = [0, 0, 0]))
    df = DataFrame((; key = ["a", "a", "b"], val = [10, 20, 30], by = ["x", "y", "z"]))
    @test same(by_key(df, Base.get(col("val"), arg_max(col("by")))), (key = ["a", "b"], val = [20, 30]))
    @test same(by_key(df, Base.get(col("val"), arg_min(col("by")))), (key = ["a", "b"], val = [10, 30]))

    df = DataFrame((; s = ["a", "b", "b", "b"], z = [1, 2, 0, missing]))
    r = agg(group_by(sort(df, "z"), "s"; maintain_order = true), max(col("*")))
    @test same(sort(r, "z"; rev = true), (s = ["b", "a"], z = [2, 1]))

    df = DataFrame((; g = ["A", "A"], v = [10.0, missing], m = [true, true]))
    for (f, expected) in ((forward_fill, [10.0, 10.0]), (reverse, [missing, 10.0]))
        r = select(df, alias(over(when(col("m"), f(col("v")), missing), col("g")), "out"))
        @test same(r, (out = expected,))
    end

    df = sort(DataFrame((; g = [1, 1, 1], x = [1.0, 2.0, NaN])), "x")
    @test same(agg(group_by(df, "g"), max(col("x"))), (g = [1], x = [2.0]))

    df64 = DataFrame((; g = ["a", "a", "b", "b"], x = [1.0, 2.0, 3.0, 4.0]))
    df16 = DataFrame((; g = ["a", "a", "b", "b"], x = Float16[1, 2, 3, 4]))
    @test nonmissingtype(Tables.schema(df16).types[2]) == Float16
    for f in (first, last, min, max, mean, median, var, std, skew, Polars.kurtosis, x -> quantile(x, 0.5))
        out64 = sort(agg(group_by(df64, "g"), f(col("x"))), "g")
        out16 = sort(agg(group_by(df16, "g"), cast(f(col("x")), Float64)), "g")
        @test isapprox(collect(out16["x"]), collect(out64["x"]); rtol = 1.0e-3, atol = 1.0e-4)
    end
end
