@testset "QueryOptFlags" begin
    lf = lazy(DataFrame((; a = [3, 1, 2], b = [1, 2, 3])))
    sorted = filter(sort(lf, "a"), col("a") > 1)
    # Without the optimization, the filter stays above the sort.
    above(plan) = findfirst("FILTER", plan).start < findfirst("SORT", plan).start
    @test !above(explain(sorted))
    @test above(explain(sorted; optimizations = QueryOptFlags(; predicate_pushdown = false)))
    @test above(explain(sorted; optimizations = QueryOptFlags(false)))
    @test !above(explain(sorted; optimizations = QueryOptFlags(false; predicate_pushdown = true)))
    @test !above(explain(sorted)) # the frame itself doesn't change
    flags = QueryOptFlags(; slice_pushdown = false)
    @test (flags.slice_pushdown, flags.predicate_pushdown) == (false, true)
    @test occursin("slice_pushdown = false", string(flags))
    @test_throws ArgumentError QueryOptFlags(; nonsense = true)
    @test_throws ArgumentError collect(lf; optimizations = false)

    off = QueryOptFlags(false)
    result = collect(sorted)
    @test collect(sorted; optimizations = off) == result
    @test collect_all([sorted, lf]; optimizations = off)[1] == result
    @test vstack(collect(collect_batches(sorted; optimizations = off))...) == result
    mktempdir() do dir
        for (sink, read, name) in ((sink_csv, read_csv, "csv"), (sink_parquet, read_parquet, "parquet"), (sink_ipc, read_ipc, "arrow"), (sink_ndjson, read_ndjson, "jsonl"))
            path = joinpath(dir, "f.$name")
            sink(sorted, path; optimizations = off)
            @test read(path) == result
            sink(sorted, PartitionByKey(joinpath(dir, name); by = "b"); optimizations = off)
            @test sort(readdir(joinpath(dir, name))) == ["b=1", "b=3"]
        end
    end
end

@testset "explain and explain_all" begin
    lf = lazy(DataFrame((; a = [3, 1, 2])))
    tree = explain(sort(lf, "a"); format = :tree)
    @test occursin("SORT BY", tree) && occursin("│", tree)
    @test explain(sort(lf, "a"); format = "tree") == tree
    @test_throws ArgumentError explain(lf; format = :dot)
    plan = explain_all([sort(lf, "a"), select(lf, "a")])
    @test occursin("SINK_MULTIPLE", plan)
    @test_throws PolarsError explain_all([select(lf, "nope")])
end

@testset "profile" begin
    lf = lazy(DataFrame((; a = [3, 1, 2])))
    result, times = profile(sort(filter(lf, col("a") > 1), "a"))
    @test collect(result["a"]) == [2, 3]
    @test names(times) == ["node", "start", "end"]
    @test "optimization" in collect(times["node"])
    @test_throws PolarsError profile(select(lf, "nope"))
end

@testset "the seed and the threads" begin
    df = DataFrame((; a = 1:50))
    draw() = collect(sample_n(df["a"], 10))
    set_random_seed(7)
    first_draw, second_draw = draw(), draw()
    @test first_draw != second_draw
    set_random_seed(7)
    @test draw() == first_draw
    @test thread_pool_size() >= 1
end
