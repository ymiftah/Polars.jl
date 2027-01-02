# Julia functions for whole frames, which polars calls while the query runs.

@testset "map_batches of a LazyFrame" begin
    lf = lazy(DataFrame((; a = [1, 2, 3], b = ["x", "y", missing])))
    @test isequal(columns_of(collect(map_batches(reverse, lf))), (; a = [3, 2, 1], b = [missing, "y", "x"]))
    count(df) = select(df, Polars.len() |> alias("n"))
    @test collect(collect(map_batches(count, lf; schema = ["n" => UInt32]))["n"]) == [3]
    # The columns are those of the input, unless `schema` has others.
    @test_throws "pass the right `schema`" collect(map_batches(count, lf))
    @test names(collect(map_batches(count, lf; validate_output_schema = false))) == ["n"]
    @test collect_schema(map_batches(count, lf; schema = ["n" => UInt32])).names == (:n,)
    # What comes after may not be done before the function unless it is allowed.
    seen = Int[]
    record(df) = (push!(seen, size(df, 1)); df)
    @test size(collect(filter(map_batches(record, lf), col("a") > 1)), 1) == 2
    @test size(collect(filter(map_batches(record, lf; predicate_pushdown = true), col("a") > 1)), 1) == 2
    @test seen == [3, 2]

    @test_throws "no luck" collect(map_batches(df -> error("no luck"), lf))
    @test_throws "DataFrame" collect(map_batches(df -> 1, lf))
    # a query in the function
    @test collect(collect(map_batches(df -> collect(filter(lazy(df), col("a") > 2)), lf))["a"]) == [3]
end

@testset "map_groups of a LazyFrame" begin
    lf = lazy(DataFrame((; k = ["x", "x", "y"], v = [1, 2, 5])))
    groups = group_by(lf, "k"; maintain_order = true)
    @test columns_of(collect(map_groups(df -> head(df, 1), groups))) == (; k = ["x", "y"], v = [1, 5])
    total(df) = select(df, col("k") |> first, col("v") |> sum |> alias("total"))
    @test columns_of(collect(map_groups(total, groups; schema = ["k" => String, "total" => Int64]))) == (; k = ["x", "y"], total = [3, 5])
    @test_throws "no luck" collect(map_groups(df -> error("no luck"), groups))
    @test_throws "DataFrame" collect(map_groups(df -> nothing, groups))
    for engine in (:in_memory, :streaming)
        @test size(collect(map_groups(identity, groups); engine), 1) == 3
    end
end

@testset "inspect" begin
    df = DataFrame((; a = [1, 2]))
    io = IOBuffer()
    @test values_of(df, col("a") |> inspect("before: {}!"; io) |> sum) == [3]
    text = String(take!(io))
    @test startswith(text, "before: ") && endswith(text, "!\n") && occursin("2-element Series", text)
    # It doesn't keep the query from being optimized.
    out = collect(filter(lazy(df) |> inspect(; io), col("a") > 1))
    @test collect(out["a"]) == [2]
    @test occursin("1×1 DataFrame", String(take!(io)))
end
