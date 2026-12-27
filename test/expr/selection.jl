@testset "filter(expr, predicate): filters expr's own values, distinct from frame-level filter" begin
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [1, 2, 10, 20, 30]))

    r = select(df, alias(filter(col("x"), col("x") .> 5), "f"))
    @test collect(r[:f]) == [10, 20, 30]

    # typical use: an aggregation over a filtered subset, per group
    r2 = collect(agg(group_by(lazy(df), "g"), Polars.sum(filter(col("x"), col("x") .> 5)) |> alias("s")))
    r2 = Base.sort(r2, col("g"))
    @test collect(r2[:s]) == [0, 60]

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

    # per-group, inside agg -- distinct from frame-level head/tail which take whole rows
    df2 = DataFrame((; g = ["a", "a", "a", "b", "b"], x = [1, 2, 3, 4, 5]))
    r = collect(agg(group_by(lazy(df2), "g"), alias(head(col("x"), 2), "h")))
    r = Base.sort(r, col("g"))
    @test collect(r[:h][1]) == [1, 2]
    @test collect(r[:h][2]) == [4, 5]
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

    # null_on_oob = false (default) -> a catchable PolarsError, not a process abort
    @test_throws PolarsError collect(select(lazy(df), alias(get(col("x"), 99), "g")))

    # null_on_oob = true -> missing instead of raising
    r_null = select(df, alias(get(col("x"), 99; null_on_oob = true), "g"))
    @test isequal(collect(r_null[:g]), [missing])

    # index as Expr, e.g. driven by arg_max -- typical "value at the row where y is max" idiom
    df2 = DataFrame((; x = [10, 20, 30], y = [1, 5, 2]))
    r2 = select(df2, alias(get(col("x"), arg_max(col("y"))), "g"))
    @test collect(r2[:g]) == [20]

    # per-group, inside agg -- one value per group, driven by that group's own arg_max
    df3 = DataFrame((; g = ["a", "a", "b", "b"], x = [10, 20, 30, 40], y = [1, 5, 9, 2]))
    r3 = collect(agg(group_by(lazy(df3), "g"), alias(get(col("x"), arg_max(col("y"))), "picked")))
    r3 = Base.sort(r3, col("g"))
    @test collect(r3[:picked]) == [20, 30]
end

@testset "arg_unique: row indices of first occurrence, in order" begin
    # lazyframe/test_lazyframe.py::test_arg_unique
    df = DataFrame((; a = [4, 1, 4]))
    r = select(df, alias(arg_unique(col("a")), "a"))
    @test r[:a] == UInt32[0, 1]
    @test eltype(r[:a]) == UInt32 # pl.get_index_type()

    # series/test_series.py:427-431 (a non-trivial run of duplicates, not just adjacent pairs)
    df2 = DataFrame((; a = [2, 1, 1, 4, 4, 4]))
    r2 = select(df2, alias(arg_unique(col("a")), "a"))
    @test r2[:a] == UInt32[0, 1, 3]

    dfm = DataFrame((; y = Union{Int, Missing}[1, missing, 1]))
    r_missing = select(dfm, alias(arg_unique(col("y")), "au"))
    @test r_missing[:au] == UInt32[0, 1] # `missing` counts as its own distinct value

    # empty input
    dfe = DataFrame((; y = Int64[]))
    r_empty = select(dfe, alias(arg_unique(col("y")), "au"))
    @test r_empty[:au] == UInt32[]

    # datatypes/test_float.py::test_unique (nulls variant): NaN and -0.0 dedup like their upstream
    # IEEE-754 equals (-0.0 == 0.0, and any two NaN payloads/signs collapse together), and
    # `gather(arg_unique(...))` round-trips the first-occurrence unique subsequence exactly
    dff = DataFrame((; x = Union{Float64, Missing}[-0.0, -NaN, 0.0, missing, 1.0, NaN]))
    r_nan = select(dff, alias(gather(col("x"), arg_unique(col("x"))), "g"))
    @test isequal(collect(r_nan[:g]), [-0.0, NaN, missing, 1.0])
end

@testset "extend_constant: appends n copies of value" begin
    # operations/test_extend_constant.py::test_extend_constant (a slice of the parametrized cases:
    # Int64/Float64/String/missing-const, since our literal `convert(Expr, ...)` overloads don't
    # cover every dtype upstream parametrizes over, e.g. Int8/date/datetime/time/duration)
    df = DataFrame((; a = Union{Int64, Missing}[missing]))
    r = select(df, alias(extend_constant(col("a"), 1, 3), "e"))
    @test isequal(collect(r[:e]), [missing, 1, 1, 1])

    dff = DataFrame((; a = Union{Float64, Missing}[missing]))
    r_f = select(dff, alias(extend_constant(col("a"), 4.5, 3), "e"))
    @test isequal(collect(r_f[:e]), [missing, 4.5, 4.5, 4.5])

    dfs = DataFrame((; a = Union{String, Missing}[missing]))
    r_s = select(dfs, alias(extend_constant(col("a"), "hi", 3), "e"))
    @test isequal(collect(r_s[:e]), [missing, "hi", "hi", "hi"])

    # value may be `missing`, appending nulls
    r_null = select(dff, alias(extend_constant(col("a"), missing, 3), "e"))
    @test isequal(collect(r_null[:e]), [missing, missing, missing, missing])

    # n as an expression (`pl.lit(2)` upstream), not just a literal Int
    r_nexpr = select(df, alias(extend_constant(col("a"), 1, lit(2)), "e"))
    @test isequal(collect(r_nexpr[:e]), [missing, 1, 1])

    # value as an expression (`pl.lit(const, dtype=dtype)` upstream)
    r_vexpr = select(df, alias(extend_constant(col("a"), lit(1), 3), "e"))
    @test isequal(collect(r_vexpr[:e]), [missing, 1, 1, 1])

    # operations/test_extend_constant.py::test_extend_by_not_uint_expr -- a non-scalar `value`/`n`
    # raises ShapeError upstream ("must be a scalar value"); here that surfaces as PolarsError
    @test_throws PolarsError collect(select(lazy(df), alias(extend_constant(col("a"), implode(lit([2, 3])), 3), "e")))
    @test_throws PolarsError collect(select(lazy(df), alias(extend_constant(col("a"), 1, implode(lit([2, 3]))), "e")))
end

@testset "shuffle: random permutation, reproducible with a seed" begin
    # operations/test_random.py::test_shuffle_series -- an exact upstream-pinned permutation for a
    # given seed, live-verified to match bit-for-bit (same underlying Rust RNG/seeding scheme)
    df = DataFrame((; a = [1, 2, 3]))
    r = select(df, alias(shuffle(col("a"); seed = 1), "s"))
    @test r[:s] == [2, 3, 1]

    df4 = DataFrame((; x = [1.0, 2.0, 3.0, 4.0]))

    r1 = select(df4, alias(shuffle(col("x"); seed = 42), "s"))
    r2 = select(df4, alias(shuffle(col("x"); seed = 42), "s"))
    @test r1[:s] == r2[:s] # same seed -> same permutation

    @test sort(r1[:s]) == sort(df4[:x]) # multiset of values is preserved

    # nothing (default): draws a fresh seed each call, still preserves the multiset
    r3 = select(df4, alias(shuffle(col("x")), "s"))
    @test sort(r3[:s]) == sort(df4[:x])

    # operations/test_random.py::test_shuffle_group_by_reseed -- a fixed seed reseeds identically
    # per group, so every group ends up with the *same* shuffled order
    n = 5
    dfg = DataFrame(
        (;
            l = repeat([1, 2, 3], n),
            group = sort(repeat(0:(n - 1); inner = 3)),
        )
    )
    shuffled = collect(agg(group_by(lazy(dfg), "group"), alias(shuffle(col("l"); seed = 0xDEADBEEF), "l")))
    shuffled = Base.sort(shuffled, col("group"))
    per_group = collect(shuffled[:l])
    @test all(==(per_group[1]), per_group)

    # empty input
    dfe = DataFrame((; a = Int64[]))
    r_empty = select(dfe, alias(shuffle(col("a"); seed = 1), "s"))
    @test r_empty[:s] == Int64[]

    # null propagation: nulls are shuffled along with the rest, multiset preserved
    dfm = DataFrame((; a = Union{Int64, Missing}[1, missing, 3]))
    r_null = select(dfm, alias(shuffle(col("a"); seed = 1), "s"))
    @test isequal(sort(collect(r_null[:s])), sort(collect(dfm[:a])))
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

    # operations/test_reshape.py::test_reshape -- upstream's `(-1, 2)` and `(2, 2)` both produce
    # the same reshape given this length-4 input; `-1` as the first dimension is inferred here too.
    lf2 = select(lazy(df), alias(Base.reshape(col("x"), -1, 2), "r"))
    @test occursin("reshape()", explain(lf2))

    # operations/test_reshape.py::test_reshape -- upstream's own dedicated non-first-`-1` error
    # case is `pl.col("a").reshape((2, -1))`, raising "can only infer the first dimension" even
    # though the earlier `(-1, 2)`-family shapes above resolve fine: this package's restriction to
    # inferring only the first `-1` matches upstream exactly, not a divergence
    @test_throws PolarsError collect(select(lazy(df), alias(Base.reshape(col("x"), 2, -1), "r")))

    # operations/test_reshape.py -- further upstream error-path fixtures, all raise cleanly here.
    # Without dimensions, polars would panic.
    @test_throws ArgumentError Base.reshape(col("x"))
    @test_throws PolarsError collect(select(lazy(df), alias(Base.reshape(col("x"), -1, -1), "r"))) # multiple inferred dims
    @test_throws PolarsError collect(select(lazy(df), alias(Base.reshape(col("x"), 5, 1), "r"))) # size doesn't fit
    @test_throws PolarsError collect(select(lazy(df), alias(Base.reshape(col("x"), -1, 0), "r"))) # zero dim, non-empty array

    # empty input: reshape((0,)) on an empty series is valid; reshape((1,)) is not (size mismatch)
    dfe = DataFrame((; x = Int64[]))
    lfe = select(lazy(dfe), alias(Base.reshape(col("x"), 0), "r"))
    @test occursin("reshape()", explain(lfe))
    @test_throws PolarsError collect(select(lazy(dfe), alias(Base.reshape(col("x"), 1), "r")))

    # higher-dimensional reshape: an inferred first dim and a fully explicit one agree
    df3 = DataFrame((; x = collect(1:(3 * 5 * 7 * 2))))
    lf3a = select(lazy(df3), alias(Base.reshape(col("x"), 3, 5, 7, 2), "r"))
    lf3b = select(lazy(df3), alias(Base.reshape(col("x"), -1, 5, 7, 2), "r"))
    @test occursin("reshape()", explain(lf3a))
    @test occursin("reshape()", explain(lf3b))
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

@testset "extend_constant: every dtype, scalar and expression arguments" begin
    # py-polars: operations/test_extend_constant.py::test_extend_constant
    cases = [
        (Int8(1), e -> cast(e, Int8), Int8),
        (UInt32(4), e -> cast(e, UInt32), UInt32),
        (4.5f0, e -> cast(e, Float32), Float32),
        (missing, e -> cast(e, Float64), Float64),
        ("白鵬翔", identity, String),
        (Date(2024, 3, 1), e -> cast(e, Date), Date),
        (DateTime(2024, 3, 1, 12, 30, 5), e -> cast_datetime(e; time_unit = :ns), DateTime),
        (Time(23, 59, 59), e -> cast(e, Time), Time),
        (Millisecond(Second(7 * 3600 + 123)), e -> cast_duration(e; time_unit = :ms), Millisecond),
    ]
    for (value, typed, T) in cases
        S = value === missing ? Float64 : typeof(value)
        df = select(DataFrame((; a = Union{Missing, S}[missing])), alias(typed(col("a")), "a"))
        for (v, n) in ((value, 3), (value, lit(2)), (typed(lit(value)), 3))
            r = select(df, extend_constant(col("a"), v, n))
            @test isequal(collect(r[:a]), [missing; fill(value, n === 3 ? 3 : 2)])
            @test nonmissingtype(only(Tables.schema(r).types)) == T
        end

        # py-polars: operations/test_extend_constant.py::test_extend_constant_arr
        lists = select(DataFrame((; a = [Union{Missing, S}[value]])), Lists.apply(col("a"), typed(element())))
        r = select(lists, Lists.apply(col("a"), extend_constant(element(), value, 3)))
        @test isequal(collect(only(r[:a])), fill(value, 4))
        @test nonmissingtype(eltype(only(r[:a]))) == T
    end

    # py-polars: operations/test_extend_constant.py::test_extend_by_not_uint_expr
    df = DataFrame((; s = [1]))
    @test_throws PolarsError select(df, extend_constant(col("s"), lit(Series("v", [2, 3])), 3))
    @test_throws PolarsError select(df, extend_constant(col("s"), 2, lit(Series("n", [3, 4]))))
end
