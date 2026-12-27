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
