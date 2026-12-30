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

    # with maintain_order, groups appear in the order their key first occurs
    r_ordered = collect(agg(group_by(lazy(df), "g"; maintain_order = true), Polars.sum(col("x"))))
    @test collect(r_ordered[:g]) == ["b", "a", "c"]
    @test collect(r_ordered[:x]) == [1 + 3, 2 + 4, 5]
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

# py-polars: operations/test_group_by.py::test_group_by, ::test_group_by_args, ::test_group_by_empty,
# ::test_group_by_agg_bad_input_types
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

    @test same(sort(agg(group_by(DataFrame((; a = [1, 1, 2])), "a")), "a"), (a = [1, 2],))

    lf = lazy(DataFrame((; a = [1, 1, 2, 2], b = [1, 2, 3, 4])))
    for input in (string, x -> join(x, "b"))
        @test_throws "expected a column" agg(group_by(lf, "a"), input)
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
        for T in (Int8, Float32)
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
        stamps = [DateTime(2023, 1, d) for d in days]
        r = run(select(DataFrame((; key, v = stamps)), col("key"), cast_datetime(col("v"); time_unit = :ns)))
        @test value(r) == [DateTime(2023, 1, d) for d in temporal]
        @test physical(r) == epoch([DateTime(2023, 1, d) for d in temporal], 10^6)
        r = run(select(DataFrame((; key, v = Day.(days))), col("key"), cast_duration(col("v"); time_unit = :ns)))
        @test nonmissingtype(Tables.schema(r).types[2]) == Nanosecond
        @test value(r) == Day.(temporal)
    end
end

# py-polars: operations/test_group_by.py::test_group_by_shorthands
@testset "group_by: aggregating every column" begin
    df = DataFrame((; a = [1, 2, 3, 4, 5], b = ["a", "a", "b", "b", "b"], c = [missing, 1, missing, 1, missing]))
    lists = (a = [[1, 2], [3, 4, 5]], c = [[missing, 1], [missing, 1, missing]])
    for (e, expected) in [(col("*"), lists), (len(), (len = [2, 3],))]
        expected = merge((b = ["a", "b"],), expected)
        @test isequal(Tables.columntable(agg(group_by(df, "b"; maintain_order = true), e)), expected)
    end
end

# py-polars: operations/test_group_by.py::test_lazy_group_by_reuse_11767
@testset "group_by: a LazyGroupBy can be used again" begin
    lgb = group_by(lazy(DataFrame((; x = [1]))), "x")
    for _ in 1:2
        @test Tables.columntable(collect(agg(lgb, len()))) == (x = [1], len = [1])
    end
end

# py-polars: operations/test_group_by.py::test_group_by_arrays_22574
@testset "group_by: an array key" begin
    for maintain_order in (false, true)
        arrays = select(DataFrame((; a = [[1], [2], [2]])), Lists.to_array(col("a"), 1))
        r = agg(group_by(arrays, "a"; maintain_order), len())
        @test names(select(r, Selectors.array())) == ["a"]
        r = explode(r, "a")
        maintain_order || (r = sort(r, "a"))
        @test isequal(Tables.columntable(r), (a = [1, 2], len = [1, 2]))
    end
end

# py-polars: operations/test_group_by.py::test_group_by_arg_max_boolean_26978,
# ::test_group_by_arg_max_arg_min_binary_27171, ::test_group_by_f16_agg_28353
@testset "group_by: arg_max, arg_min and f16" begin
    df = DataFrame((; group = fill("A", 5), val = [false, false, true, true, true]))
    r = agg(group_by(df, "group"), arg_max(col("val")))
    @test isequal(Tables.columntable(r), (group = ["A"], val = [2]))
    @test nonmissingtype(Tables.schema(r).types[2]) == UInt32

    by_key(df, e) = Tables.columntable(agg(group_by(df, "key"; maintain_order = true), e))
    bytes = DataFrame((; key = ["a", "a", "b"], val = [b"x", b"y", b"z"]))
    @test isequal(by_key(bytes, arg_max(col("val"))), (key = ["a", "b"], val = [1, 0]))
    @test isequal(by_key(bytes, arg_min(col("val"))), (key = ["a", "b"], val = [0, 0]))

    df64 = DataFrame((; g = ["a", "a", "b", "b"], x = [1.0, 2.0, 3.0, 4.0]))
    df16 = DataFrame((; g = ["a", "a", "b", "b"], x = Float16[1, 2, 3, 4]))
    @test nonmissingtype(Tables.schema(df16).types[2]) == Float16
    for f in (first, last, min, max, mean, median, var, std, skew, Polars.kurtosis, x -> quantile(x, 0.5))
        out64 = sort(agg(group_by(df64, "g"), f(col("x"))), "g")
        out16 = sort(agg(group_by(df16, "g"), cast(f(col("x")), Float64)), "g")
        @test isapprox(collect(out16["x"]), collect(out64["x"]); rtol = 1.0e-3, atol = 1.0e-4)
    end
end

# py-polars: operations/test_group_by.py::test_group_by_shorthands, ::test_group_by_shorthand_quantile
@testset "group_by shortcuts: ports of py-polars" begin
    df = DataFrame((; a = [1, 2, 3, 4, 5], b = ["a", "a", "b", "b", "b"], c = [missing, 1, missing, 1, missing]))
    rows(out) = collect(zip(out[:b], out[:a], out[:c]))
    for (f, expected) in (
            (all, [("a", [1, 2], [missing, 1]), ("b", [3, 4, 5], [missing, 1, missing])]),
            (max, [("a", 2, 1), ("b", 5, 1)]),
            (mean, [("a", 1.5, 1.0), ("b", 4.0, 1.0)]),
            (median, [("a", 1.5, 1.0), ("b", 4.0, 1.0)]),
            (min, [("a", 1, 1), ("b", 3, 1)]),
            (n_unique, [("a", 2, 2), ("b", 3, 2)]),
            (gb -> quantile(gb, 0.5), [("a", 2.0, 1.0), ("b", 4.0, 1.0)]),
        )
        @test isequal(rows(f(group_by(df, "b"; maintain_order = true))), expected)
        @test isequal(rows(collect(f(group_by(lazy(df), "b"; maintain_order = true)))), expected)
    end
    for (f, expected) in ((first, [("a", 1, missing), ("b", 3, missing)]), (last, [("a", 2, 1), ("b", 5, missing)]))
        @test isequal(rows(collect(f(group_by(lazy(df), "b"; maintain_order = true)))), expected)
    end
    @test collect(len(group_by(df, "b"; maintain_order = true))[:len]) == [2, 3]
end

# The values are those of py-polars 1.43 for this frame.
@testset "group_by shortcuts" begin
    df = DataFrame(
        (;
            g = ["b", "a", "b", "a", "c", missing], x = [1, 2, missing, 4, 5, 6],
            y = [1.5, NaN, 3.0, missing, 5.0, 6.0], s = ["p", "q", "r", "s", missing, "u"],
        )
    )
    gb = group_by(df, "g"; maintain_order = true)
    keys = ["b", "a", "c", missing]

    # each is `agg(gb, f(col("*")))`: the keys stay, every other column is aggregated
    for (f, x, s) in (
            (min, [1, 2, 5, 6], ["p", "q", missing, "u"]),
            (max, [1, 4, 5, 6], ["r", "s", missing, "u"]),
            (mean, [1.0, 3.0, 5.0, 6.0], [missing, missing, missing, missing]),
            (median, [1.0, 3.0, 5.0, 6.0], [missing, missing, missing, missing]),
            (n_unique, [2, 2, 1, 1], [2, 2, 1, 1]),
        )
        out = f(gb)
        @test names(out) == ["g", "x", "y", "s"]
        @test isequal(collect(out[:g]), keys)
        @test isequal(collect(out[:x]), x)
        @test isequal(collect(out[:s]), s)
    end
    @test isequal(collect(mean(gb)[:y]), [2.25, NaN, 5.0, 6.0])
    # a String column has no sum, as in Python
    @test_throws PolarsError sum(gb)
    numbers = group_by(select(df, "g", "x", "y"), "g"; maintain_order = true)
    @test isequal(collect(sum(numbers)[:x]), [1, 6, 5, 6])
    @test isequal(collect(sum(numbers)[:y]), [4.5, NaN, 5.0, 6.0])

    @test isequal(collect(quantile(gb, 0.5)[:x]), [1.0, 4.0, 5.0, 6.0])
    @test isequal(collect(quantile(gb, 0.25; method = :linear)[:x]), [1.0, 2.5, 5.0, 6.0])
    @test isequal(collect(all(gb)[:x]), [[1, missing], [2, 4], [5], [6]])

    # `len` and `count` count rows, nulls included
    @test names(len(gb)) == ["g", "len"]
    @test collect(len(gb)[:len]) == [2, 2, 1, 1]
    @test collect(len(gb; name = "n")[:n]) == [2, 2, 1, 1]
    @test names(count(gb)) == ["g", "count"]
    @test collect(count(gb)[:count]) == [2, 2, 1, 1]

    # `head` and `tail` keep rows, not one value per group
    @test isequal(collect(head(gb, 1)[:x]), [1, 2, 5, 6])
    @test isequal(collect(tail(gb, 1)[:x]), [missing, 4, 5, 6])
    @test size(head(gb)) == (6, 4)
    @test isequal(collect(sort(tail(gb), "g", "x")[:x]), [6, 2, 4, missing, 1, 5])
    @test_throws ArgumentError head(gb, -1)
    @test_throws ArgumentError tail(gb, -1)

    # a key that is an expression, and a lazy frame
    odd = group_by(df, alias(col("x") % 2, "odd"); maintain_order = true)
    @test names(head(odd, 1)) == ["odd", "g", "x", "y", "s"]
    @test isequal(collect(len(odd)[:len]), [2, 3, 1])
    lazy_gb = group_by(lazy(df), "g"; maintain_order = true)
    @test len(lazy_gb) isa Polars.LazyFrame
    @test collect(collect(len(lazy_gb))[:len]) == [2, 2, 1, 1]
    @test isequal(collect(collect(head(lazy_gb, 1))[:s]), ["p", "q", missing, "u"])
    @test isequal(collect(collect(max(lazy_gb))[:x]), [1, 4, 5, 6])
    # `first` and `last` are for lazy groups only: `first` of the groups of a DataFrame is the first group
    @test isequal(collect(collect(first(lazy_gb))[:x]), [1, 2, 5, 6])
    @test isequal(collect(collect(last(lazy_gb))[:x]), [missing, 4, 5, 6])
    @test isequal(collect(collect(last(lazy_gb))[:s]), ["r", "s", missing, "u"])
    @test first(gb) isa Pair
    @test first(first(gb)) == (; g = "b")
    @test_throws MethodError last(gb)

    # without rows there are no groups, but the columns are there
    @test size(head(group_by(head(df, 0), "g"), 2)) == (0, 4)
    @test size(len(group_by(head(df, 0), "g"))) == (0, 2)

    # windows too
    t = DataFrame((; t = [1, 2, 3, 4], v = [1, 2, 3, 4]))
    @test collect(sum(group_by_dynamic(t, "t"; every = "2i"))[:v]) == [1, 5, 4]
end

# py-polars: operations/map/test_map_groups.py::test_map_groups, ::test_map_groups_empty
@testset "map_groups" begin
    df = DataFrame((; g = ["b", "a", "b", "a", "c"], x = [1, 2, 3, 4, 5]))
    gb = group_by(df, "g"; maintain_order = true)

    out = map_groups(group -> head(sort(group, "x"; rev = true), 1), gb)
    @test collect(out[:g]) == ["b", "a", "c"]
    @test collect(out[:x]) == [3, 4, 5]
    # with a `do` block, and returning other columns than the group has
    out = map_groups(gb) do group
        select(group, first(col("g")), alias(sum(col("x")), "total"))
    end
    @test names(out) == ["g", "total"]
    @test collect(out[:total]) == [4, 6, 5]

    # py-polars: operations/map/test_map_groups.py::test_map_groups
    abc = DataFrame((; a = ["a", "b", "a", "b", "b", "c"], b = [1, 2, 3, 4, 5, 6], c = [6, 5, 4, 3, 2, 1]))
    out = map_groups(group -> select(group, sum(col("c"))), group_by(abc, "a"; maintain_order = true))
    @test collect(out[:c]) == [10, 10, 1]

    @test_throws ArgumentError map_groups(group -> 1, gb)
    @test_throws ErrorException map_groups(group -> error("no"), gb)
    @test_throws PolarsError map_groups(group -> group[:g][1] == "a" ? select(group, "x") : group, gb)
    @test_throws ArgumentError map_groups(identity, group_by(head(df, 0), "g"))
    @test_throws MethodError map_groups(identity, group_by(lazy(df), "g"))
end

@testset "having" begin
    df = DataFrame((; g = ["a", "a", "b", "b", missing], x = [1, 3, missing, 2, 5]))
    groups = group_by(df, "g"; maintain_order = true)
    lazy_groups = group_by(lazy(df), "g"; maintain_order = true)
    kept(gb) = collect(agg(gb, maximum(col("x"))))
    kept(gb::Polars.GroupBy) = agg(gb, maximum(col("x")))

    @test isequal(kept(having(groups, sum(col("x")) > 2)), DataFrame((; g = ["a", missing], x = [3, 5])))
    @test isequal(kept(having(lazy_groups, sum(col("x")) > 2)), DataFrame((; g = ["a", missing], x = [3, 5])))
    both = DataFrame((; g = ["a", "b"], x = [3, 2]))
    @test kept(having(groups, sum(col("x")) > 1, len() > 1)) == both
    @test kept(having(groups, [sum(col("x")) > 1, len() > 1])) == both
    @test kept(having(having(groups, sum(col("x")) > 1), len() > 1)) == both
    @test isequal(kept(having(groups, first(col("x")) > 0))["g"], kept(having(groups, sum(col("x")) > 2))["g"]) # missing isn't true
    @test isempty(kept(having(groups, len() > 10)))
    @test_throws PolarsError kept(having(groups, col("x") > 1)) # not one value

    many = having(groups, len() > 1)
    @test sum(many)["x"] == [4, 2]
    @test collect(head(many, 1)["g"]) == ["a", "b"]
    @test [key.g => size(group, 1) for (key, group) in many] == ["a" => 2, "b" => 2]
    # A missing key is a group like the others.
    @test [size(group, 1) for (key, group) in having(groups, len() < 2)] == [1]
    @test size(map_groups(group -> head(group, 1), many), 1) == 2
    # The groups that it was made of stay as they are.
    @test size(kept(groups), 1) == 3
end
