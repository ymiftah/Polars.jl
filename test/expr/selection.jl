@testset "filter(expr, predicate): a column name as predicate" begin
    # predicate accepts a column-name string/Symbol too (a boolean column used directly, same
    # coercion frame-level filter already uses via _as_expr)
    df_flag = DataFrame((; x = [1, 2, 3, 4], flag = [true, false, true, false]))
    r3 = select(df_flag, alias(filter(col("x"), "flag"), "f"))
    @test collect(r3[:f]) == [1, 3]
end

@testset "head(expr, n) / tail(expr, n): distinct from frame-level head/tail" begin
    df = DataFrame((; x = collect(1:10)))

    @test collect(select(df, alias(head(col("x"), 3), "h"))[:h]) == [1, 2, 3]
    @test collect(select(df, alias(tail(col("x"), 3), "t"))[:t]) == [8, 9, 10]

    # default length (upstream's own default of 10)
    df_big = DataFrame((; x = collect(1:20)))
    @test length(collect(select(df_big, alias(head(col("x")), "h"))[:h])) == 10
    @test length(collect(select(df_big, alias(tail(col("x")), "t"))[:t])) == 10
end

@testset "limit(expr, n) is an alias for head(expr, n)" begin
    df = DataFrame((; x = collect(1:10)))
    @test collect(select(df, alias(limit(col("x"), 4), "l"))[:l]) ==
        collect(select(df, alias(head(col("x"), 4), "h"))[:h])
end

@testset "slice(expr, offset, length): 0-based, negative offset counts from the end" begin
    df = DataFrame((; x = collect(1:10)))

    @test collect(select(df, alias(slice(col("x"), 2, 3), "s"))[:s]) == [3, 4, 5]

    # negative offset
    @test collect(select(df, alias(slice(col("x"), -3, 3), "s"))[:s]) == [8, 9, 10]

    # offset/length accept Expr too, not just literal integers
    @test collect(select(df, alias(slice(col("x"), lit(0), lit(2)), "s"))[:s]) == [1, 2]
end

@testset "get(expr, index): scalar counterpart to gather" begin
    df = DataFrame((; x = [10, 20, 30, 40]))

    # get reduces to a single value (like item), not one-per-row
    @test collect(select(df, alias(get(col("x"), 0), "g"))[:g]) == [10]
    @test collect(select(df, alias(get(col("x"), -1), "g"))[:g]) == [40]
end

@testset "arg_unique: row indices of first occurrence, in order" begin
    # lazyframe/test_lazyframe.py::test_arg_unique
    df = DataFrame((; a = [4, 1, 4]))
    r = select(df, alias(arg_unique(col("a")), "a"))
    @test r[:a] == UInt32[0, 1]
    @test eltype(r[:a]) == UInt32 # pl.get_index_type()
end

@testset "shuffle: random permutation, reproducible with a seed" begin
    # operations/test_random.py::test_shuffle_series -- an exact upstream-pinned permutation for a
    # given seed, live-verified to match bit-for-bit (same underlying Rust RNG/seeding scheme)
    df = DataFrame((; a = [1, 2, 3]))
    r = select(df, alias(shuffle(col("a"); seed = 1), "s"))
    @test r[:s] == [2, 3, 1]

    df4 = DataFrame((; x = [1.0, 2.0, 3.0, 4.0]))

    # nothing (default): draws a fresh seed each call, still preserves the multiset
    r3 = select(df4, alias(shuffle(col("x")), "s"))
    @test sort(r3[:s]) == sort(df4[:x])
end

@testset "Base.reshape: builds an Array-dtype plan; materializing it is not yet supported" begin
    df = DataFrame((; x = [1.0, 2.0, 3.0, 4.0]))
    lf = select(lazy(df), alias(Base.reshape(col("x"), 2, 2), "r"))

    # building the plan and running `explain` on it both succeed
    @test occursin("reshape()", explain(lf))

    # collect() itself succeeds -- the failure is in reading the Array column afterward
    d = collect(lf)

    @test collect_schema(lf).types == (Any,) # no Julia type for it
    @test_throws ErrorException d[:r]

    # operations/test_reshape.py -- upstream error paths.
    # Without dimensions, polars would panic.
    @test_throws ArgumentError Base.reshape(col("x"))
    @test_throws PolarsError collect(select(lazy(df), alias(Base.reshape(col("x"), 5, 1), "r"))) # size doesn't fit
end

@testset "col of several names" begin
    df = DataFrame((; a = [1, 2], b = [3, 4], é = [5, 6]))
    totals(expr) = (r = select(df, sum(expr)); [name => r[name][1] for name in names(r)])
    @test totals(col("a", "b")) == ["a" => 3, "b" => 7]
    @test totals(col("é", :a)) == ["é" => 11, "a" => 3]
    @test totals(col(["a", "b", "é"])) == totals(col("a", "b", "é")) == totals(col("*"))
    @test totals(col([:b])) == ["b" => 7]
    # a regex, as with a single name
    @test totals(col("^[ab]\$", "é")) == ["a" => 3, "b" => 7, "é" => 11]
    @test_throws PolarsError select(df, col("a", "nope"))
    @test size(select(df, col(String[]))) == (0, 0)
end

@testset "extend_constant: dtypes, scalar and expression arguments" begin
    # py-polars: operations/test_extend_constant.py::test_extend_constant
    cases = [
        (Int8(1), e -> cast(e, Int8), Int8),
        (missing, e -> cast(e, Float64), Float64),
        ("白鵬翔", identity, String),
    ]
    for (value, typed, T) in cases
        S = value === missing ? Float64 : typeof(value)
        df = select(DataFrame((; a = Union{Missing, S}[missing])), alias(typed(col("a")), "a"))
        for (v, n) in ((value, 3), (value, lit(2)), (typed(lit(value)), 3))
            r = select(df, extend_constant(col("a"), v, n))
            @test isequal(collect(r[:a]), [missing; fill(value, n === 3 ? 3 : 2)])
            @test nonmissingtype(only(Tables.schema(r).types)) == T
        end
    end

    # py-polars: operations/test_extend_constant.py::test_extend_by_not_uint_expr
    df = DataFrame((; s = [1]))
    @test_throws PolarsError select(df, extend_constant(col("s"), lit(Series("v", [2, 3])), 3))
    @test_throws PolarsError select(df, extend_constant(col("s"), 2, lit(Series("n", [3, 4]))))
end
