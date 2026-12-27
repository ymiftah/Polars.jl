@testset "sample_n" begin
    df = DataFrame((; x = collect(1:20)))

    r = select(df, alias(sample_n(col("x"), 5; seed = 42), "s"))
    @test length(r[:s]) == 5
    @test allunique(r[:s])  # with_replacement=false by default
    @test all(v -> v in 1:20, r[:s])

    # same seed gives reproducible output
    r2 = select(df, alias(sample_n(col("x"), 5; seed = 42), "s"))
    @test r[:s] == r2[:s]

    # different seed can give a different sample
    r3 = select(df, alias(sample_n(col("x"), 5; seed = 43), "s"))
    @test length(r3[:s]) == 5

    # with_replacement allows sampling more than the population size, with duplicates possible
    r_wr = select(df, alias(sample_n(col("x"), 30; with_replacement = true, seed = 1), "s"))
    @test length(r_wr[:s]) == 30

    # shuffle=false (the default), without replacement, preserves the sampled rows' original
    # relative order -- across several seeds, not just one (py-polars
    # test_sample_no_shuffle_preserves_order_23557, adapted from `DataFrame.sample` to the
    # `Expr`-level `sample_n` this wrapper actually has)
    df_small = DataFrame((; a = [1, 2, 3, 4]))
    for seed in 0:9
        v = collect(select(df_small, sample_n(col("a"), 3; shuffle = false, seed))[:a])
        @test v == sort(v)
    end

    # NOTE: py-polars' `test_sample_no_shuffle_with_replacement_preserves_order_23557` asserts the
    # same order-preservation additionally holds under `with_replacement=true`, but that test
    # exercises `DataFrame.sample()` (which this wrapper doesn't have at all -- a separate,
    # already-recorded gap), not `Expr.sample_n`. Live-verified this does NOT hold for
    # `Expr.sample_n(...; shuffle=false, with_replacement=true)`: draws come back in arbitrary
    # order (e.g. `[2, 2, 2]`, `[4, 3, 1]`, `[3, 3, 2]` across ten seeds), never sorted. Whether
    # that is `DataFrame.sample()` applying extra ordering beyond what `Expr.sample_n` itself
    # does, or a version-specific difference, wasn't investigated further -- recorded as its own
    # narrow finding rather than asserted either way.
end

@testset "sample_frac" begin
    df = DataFrame((; x = collect(1:20)))

    r = select(df, alias(sample_frac(col("x"), 0.5; seed = 42), "s"))
    @test length(r[:s]) == 10
    @test allunique(r[:s])

    r2 = select(df, alias(sample_frac(col("x"), 0.5; seed = 42), "s"))
    @test r[:s] == r2[:s]

    r_wr = select(df, alias(sample_frac(col("x"), 2.0; with_replacement = true, seed = 1), "s"))
    @test length(r_wr[:s]) == 40
end

@testset "sample on literals, whole frames and empty input" begin
    # py-polars: operations/test_random.py::test_shuffle_group_by_reseed
    groups = DataFrame((; l = repeat([1, 2, 3], 50), group = repeat(0:49; inner = 3)))
    shuffled = collect(agg(group_by(lazy(groups), "group"), shuffle(col("l"))))
    @test length(unique(collect(shuffled[:l]))) > 1

    # py-polars: operations/test_random.py::test_sample_expr
    values = lit(Series("a", collect(0:19)))
    one = DataFrame((; x = [1]))
    out = collect(select(one, sample_frac(values, 0.5; seed = 1))[1])
    @test length(out) == 10 && allunique(out) && issubset(out, 0:19)
    out = collect(select(one, sample_n(values, 10; shuffle = false, seed = 1))[1])
    @test length(out) == 10 && allunique(out) && issorted(out)

    # py-polars: operations/test_random.py::test_sample_df
    frame = DataFrame((; foo = [1, 2, 3], bar = [6, 7, 8], ham = ["a", "b", "c"]))
    rows = [(1, 6, "a"), (2, 7, "b"), (3, 8, "c")]
    for (sample, n) in [
            (sample_n(col("*"), 1), 1),
            (sample_n(col("*"), 2; seed = 0), 2),
            (sample_frac(col("*"), 0.4; seed = 0), 1),
            (sample_n(col("*"), lit(Series("n", [2])); seed = 0), 2),
            (sample_frac(col("*"), lit(Series("f", [0.4])); seed = 0), 1),
        ]
        r = select(frame, sample)
        @test names(r) == ["foo", "bar", "ham"]
        sampled = collect(zip(r[:foo], r[:bar], r[:ham]))
        @test length(sampled) == n
        # without a seed each column is drawn on its own, so rows only stay together with one
        n == 2 && @test issubset(sampled, rows)
    end

    # py-polars: operations/test_random.py::test_sample_n_expr
    g = DataFrame((; group = [1, 1, 1, 2, 2, 2], val = [1, 2, 3, 2, 1, 1]))
    r = select(g, sample_n(col("*"), lit(Series("n", [3])); seed = 0))
    @test r[:group] == [1, 1, 2]
    @test r[:val] == [2, 3, 1]
    r = collect(agg(group_by(lazy(g), "group"; maintain_order = true), sample_n(col("val"), max(col("val")); seed = 0)))
    @test r[:group] == [1, 2]
    @test collect(r[:val]) == [[1, 2, 3], [2, 1]]
    @test select(g, sample_n(col("val"), max(col("val")); seed = 0))[:val] == [2, 3, 1]

    # py-polars: operations/test_random.py::test_sample_empty_df
    empty = DataFrame((; foo = Float64[]))
    for sample in (
            sample_n(col("foo"), 3; with_replacement = true),
            sample_frac(col("foo"), 0.4; with_replacement = true),
            sample_frac(col("foo"), 0.4),
        )
        @test isempty(collect(select(empty, sample)[:foo]))
    end
    @test_throws PolarsError select(empty, sample_n(col("foo"), 3))

    # py-polars: operations/test_random.py::test_sample_series
    five = DataFrame((; a = [1, 2, 3, 4, 5]))
    taken(e) = collect(select(five, e)[:a])
    @test length(taken(sample_n(col("a"), 2; seed = 0))) == 2
    @test length(taken(sample_frac(col("a"), 0.4; seed = 0))) == 2
    @test length(taken(sample_n(col("a"), 2; with_replacement = true, seed = 0))) == 2
    @test_throws PolarsError select(five, sample_n(col("a"), 10; seed = 0))
    @test length(taken(sample_n(col("a"), 10; with_replacement = true, seed = 0))) == 10

    # py-polars: operations/test_random.py::test_sample_16232
    lists = DataFrame((; a = [0, 0, 1], b = [[1], [1], [1]]))
    @test collect(select(lists, Lists.sample_n(col("b"), col("a"); seed = 0))[:b]) == [Int[], Int[], [1]]
end

# py-polars: operations/test_random.py::test_sample_no_shuffle_preserves_order_23557
@testset "sample_frac: shuffle" begin
    df = DataFrame((; a = collect(1:10)))
    for seed in 0:3
        kept = collect(select(df, sample_frac(col("a"), 1.0; shuffle = false, seed))["a"])
        shuffled = collect(select(df, sample_frac(col("a"), 1.0; shuffle = true, seed))["a"])
        @test kept == 1:10
        @test shuffled != 1:10 && sort(shuffled) == 1:10
    end
end
