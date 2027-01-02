@testset "innerjoin" begin
    a = DataFrame((; id = [1, 2, 3], name = ["x", "y", "z"]))
    b = DataFrame((; id = [2, 3, 4], val = [20, 30, 40]))

    # single key, same name on both sides
    r = innerjoin(a, b, col("id"))
    @test r[:id] == [2, 3]
    @test r[:name] == ["y", "z"]
    @test r[:val] == [20, 30]

    # multi-key join
    a2 = DataFrame((; k1 = [1, 1, 2], k2 = ["x", "y", "x"], v = [10, 20, 30]))
    b2 = DataFrame((; k1 = [1, 1, 2], k2 = ["x", "y", "z"], w = [100, 200, 300]))
    r2 = innerjoin(a2, b2, [col("k1"), col("k2")])
    @test r2[:k1] == [1, 1]
    @test r2[:k2] == ["x", "y"]
    @test r2[:v] == [10, 20]
    @test r2[:w] == [100, 200]

    # differently-named keys on each side
    a3 = DataFrame((; id_a = [1, 2, 3], name = ["x", "y", "z"]))
    b3 = DataFrame((; id_b = [2, 3, 4], val = [20, 30, 40]))
    r3 = innerjoin(a3, b3, col("id_a"), col("id_b"))
    @test size(r3) == (2, 3)
    @test r3[:name] == ["y", "z"]
    @test r3[:val] == [20, 30]
end

@testset "leftjoin / rightjoin / outerjoin / semijoin / antijoin" begin
    a = DataFrame((; id = [1, 2, 3], name = ["x", "y", "z"]))
    b = DataFrame((; id = [2, 3, 4], val = [20, 30, 40]))

    r_left = leftjoin(a, b, col("id"))
    @test size(r_left) == (3, 3)
    @test r_left[:id] == [1, 2, 3]
    @test isequal(r_left[:val], [missing, 20, 30])

    r_right = rightjoin(a, b, col("id"))
    @test size(r_right) == (3, 3)
    @test r_right[:id] == [2, 3, 4]
    @test isequal(r_right[:name], ["y", "z", missing])  # left column has null for non-matching rows
    r_full = outerjoin(a, b, col("id"))
    @test size(r_full) == (4, 4) # keys not coalesced by default: id, name, id_right, val
    # id (left) is missing for the right-only row (id 4, which shows up in id_right instead);
    # row order isn't guaranteed, so compare as sets
    @test Set(skipmissing(r_full[:id])) == Set([1, 2, 3])
    @test count(ismissing, r_full[:id]) == 1
    @test Set(skipmissing(r_full[:id_right])) == Set([2, 3, 4])
    @test count(ismissing, r_full[:id_right]) == 1

    r_semi = semijoin(a, b, col("id"))
    @test size(r_semi) == (2, 2) # only left columns
    @test r_semi[:id] == [2, 3]

    r_anti = antijoin(a, b, col("id"))
    @test size(r_anti) == (1, 2)
    @test r_anti[:id] == [1]
end

@testset "join options: suffix, coalesce, validate, nulls_equal" begin
    a = DataFrame((; id = [1, 2, 3], name = ["x", "y", "z"]))
    b = DataFrame((; id = [2, 3, 4], val = [20, 30, 40]))

    r_suffix = outerjoin(a, b, col("id"); suffix = "_b")
    @test "id_b" in Polars.names(r_suffix)
    @test !("id_right" in Polars.names(r_suffix))

    # coalesce: default (:join_specific) coalesces the join key for inner/left/right, but *not*
    # for outer (matches upstream's own `JoinCoalesce::coalesce` table -- Full only coalesces
    # under :coalesce_columns, not :join_specific)
    r_coalesce_default = innerjoin(a, b, col("id"))
    @test Polars.names(r_coalesce_default) == ["id", "name", "val"]
    @test "id_right" in Polars.names(outerjoin(a, b, col("id")))

    # :keep_columns keeps both id columns even for a join type that would otherwise coalesce
    r_keep = innerjoin(a, b, col("id"); coalesce = :keep_columns)
    @test "id_right" in Polars.names(r_keep)

    # :coalesce_columns forces coalescing, including for outer (where :join_specific doesn't)
    r_force_coalesce = innerjoin(a, b, col("id"); coalesce = :coalesce_columns)
    @test Polars.names(r_force_coalesce) == ["id", "name", "val"]
    r_outer_force_coalesce = outerjoin(a, b, col("id"); coalesce = :coalesce_columns)
    @test !("id_right" in Polars.names(r_outer_force_coalesce))

    @test_throws Exception innerjoin(a, b, col("id"); coalesce = :bogus)

    @test_throws Exception innerjoin(a, b, col("id"); validate = :bogus)

    # nulls_equal: default false means a null key on both sides never matches
    a_null = DataFrame((; id = [1, missing], v = [10, 20]))
    b_null = DataFrame((; id = [1, missing], w = [100, 200]))
    r_no_match = innerjoin(a_null, b_null, col("id"))
    @test size(r_no_match) == (1, 3)

    r_match = innerjoin(a_null, b_null, col("id"); nulls_equal = true)
    @test size(r_match) == (2, 3)
end

@testset "crossjoin" begin
    a = DataFrame((; id = [1, 2], v = ["x", "y"]))
    b = DataFrame((; bid = [10, 20, 30]))

    r = crossjoin(a, b)
    @test size(r) == (6, 3) # 2 * 3 rows, Cartesian product

    # Verify all pairs appear exactly once: (1,x,10), (1,x,20), (1,x,30), (2,y,10), (2,y,20), (2,y,30)
    pairs = [(r[:id][i], r[:v][i], r[:bid][i]) for i in 1:6]
    expected_pairs = Set(
        [
            (1, "x", 10), (1, "x", 20), (1, "x", 30),
            (2, "y", 10), (2, "y", 20), (2, "y", 30),
        ]
    )
    @test Set(pairs) == expected_pairs
end

@testset "join_asof" begin
    trades = DataFrame(
        (;
            time = [DateTime(2024, 1, 1, 9, 0, 1), DateTime(2024, 1, 1, 9, 0, 3), DateTime(2024, 1, 1, 9, 0, 7)],
            price = [100.0, 101.0, 102.0],
        )
    )
    quotes = DataFrame(
        (;
            time = [
                DateTime(2024, 1, 1, 9, 0, 0), DateTime(2024, 1, 1, 9, 0, 2),
                DateTime(2024, 1, 1, 9, 0, 4), DateTime(2024, 1, 1, 9, 0, 6),
            ],
            bid = [10.0, 11.0, 12.0, 13.0],
        )
    )

    r_back = join_asof(trades, quotes, "time")
    @test r_back[:bid] == [10.0, 11.0, 13.0]

    r_fwd = join_asof(trades, quotes, "time"; strategy = :forward)
    @test isequal(r_fwd[:bid], [11.0, 12.0, missing])

    # by-group matching
    trades2 = DataFrame(
        (;
            g = ["a", "a", "b"],
            time = [DateTime(2024, 1, 1, 9, 0, 1), DateTime(2024, 1, 1, 9, 0, 5), DateTime(2024, 1, 1, 9, 0, 3)],
        )
    )
    quotes2 = DataFrame(
        (;
            g = ["a", "a", "b", "b"],
            time = [
                DateTime(2024, 1, 1, 9, 0, 0), DateTime(2024, 1, 1, 9, 0, 4),
                DateTime(2024, 1, 1, 9, 0, 0), DateTime(2024, 1, 1, 9, 0, 2),
            ],
            val = [1, 2, 3, 4],
        )
    )
    r_by = join_asof(trades2, quotes2, "time"; by_left = ["g"], by_right = ["g"])
    @test r_by[:val] == [1, 2, 4]

    # nearest strategy: matches to the nearest row (either before or after); ties (9:00:01 is
    # equidistant from 9:00:00/9:00:02, 9:00:03 from 9:00:02/9:00:04) break toward the later quote
    r_nearest = join_asof(trades, quotes, "time"; strategy = :nearest)
    @test r_nearest[:bid] == [11.0, 12.0, 13.0]
end

@testset "join_asof options: tolerance, allow_eq, suffix" begin
    trades = DataFrame(
        (;
            time = [DateTime(2024, 1, 1, 9, 0, 1), DateTime(2024, 1, 1, 9, 0, 3), DateTime(2024, 1, 1, 9, 0, 7)],
            price = [100.0, 101.0, 102.0],
        )
    )
    quotes = DataFrame(
        (;
            time = [DateTime(2024, 1, 1, 9, 0, 0), DateTime(2024, 1, 1, 9, 0, 2)],
            bid = [10.0, 11.0],
        )
    )

    # tolerance caps how far a match may be: the third trade (9:00:07) is >2s past its nearest
    # quote (9:00:02), so it gets `missing` instead
    r_tolerance = join_asof(trades, quotes, "time"; tolerance = "2s")
    @test isequal(collect(r_tolerance[:bid]), [10.0, 11.0, missing])

    # an invalid tolerance string raises a catchable PolarsError, not a crash
    @test_throws PolarsError join_asof(trades, quotes, "time"; tolerance = "not_a_duration")

    # allow_eq = false: an exact key match no longer counts, so a trade must match a *strictly
    # earlier* quote
    exact = DataFrame((; time = [DateTime(2024, 1, 1, 9, 0, 0)], v = [1]))
    quotes_exact = DataFrame((; time = [DateTime(2024, 1, 1, 9, 0, 0)], bid = [99.0]))
    r_allow_eq = join_asof(exact, quotes_exact, "time"; allow_eq = true)
    @test r_allow_eq[:bid] == [99.0]
    r_no_allow_eq = join_asof(exact, quotes_exact, "time"; allow_eq = false)
    @test isequal(collect(r_no_allow_eq[:bid]), [missing])
    asofs = (
        (a, b, on) -> join_asof(a, b, on), (a, b, on) -> join_asof(a, b, on, on),
        (a, b, on) -> collect(join_asof(lazy(a), lazy(b), on)), (a, b, on) -> collect(join_asof(lazy(a), lazy(b), on, on)),
    )
    for asof in asofs
        @test asof(exact, quotes_exact, "time")[:bid] == [99.0]
        @test_throws PolarsError asof(DataFrame((; t = [2, 1])), DataFrame((; t = [1, 2])), "t")
    end

    # the same with a number as tolerance, which is another entry point of polars
    numbers = DataFrame((; t = [2, 1]))
    values = DataFrame((; t = [1, 2], v = [10, 20]))
    near(; options...) = collect(join_asof(sort(numbers, "t"), values, "t"; tolerance = 1, options...)[:v])
    @test near() == [10, 20]
    @test isequal(near(; allow_eq = false), [missing, 10])
    @test_throws PolarsError join_asof(numbers, values, "t"; tolerance = 1)
    @test size(join_asof(numbers, values, "t"; tolerance = 1, check_sortedness = false)) == (2, 2)

    # suffix: default "_right" on a colliding non-key column name
    a_collide = DataFrame((; time = [DateTime(2024, 1, 1, 9, 0, 1)], bid = [1.0]))
    r_suffix_default = join_asof(a_collide, quotes, "time")
    @test "bid_right" in Polars.names(r_suffix_default)
    r_suffix_custom = join_asof(a_collide, quotes, "time"; suffix = "_q")
    @test "bid_q" in Polars.names(r_suffix_custom)
    @test !("bid_right" in Polars.names(r_suffix_custom))
end

@testset "join_asof with a numeric tolerance" begin
    values(T, tolerance; options...) = collect(
        join_asof(
            DataFrame((; t = T[1, 5, 10])), DataFrame((; t = T[2, 6, 20], v = [1, 2, 3])), "t";
            strategy = :nearest, tolerance, options...
        )[:v]
    )
    for T in (Int64, Float64)
        @test values(T, nothing) == [1, 2, 2]
        @test isequal(values(T, 1), [1, 2, missing])
        @test isequal(values(T, 1.5), [1, 2, missing])
        @test values(T, 4) == [1, 2, 2]
        @test isequal(values(T, 0), [missing, missing, missing])
    end
    @test isequal(values(Float64, 0.5), [missing, missing, missing])
    # in both directions
    @test isequal(values(Int64, 3; strategy = :backward), [missing, 1, missing])
    @test isequal(values(Int64, 4; strategy = :backward), [missing, 1, 2])
    @test isequal(values(Int64, 1; strategy = :forward), [1, 2, missing])
    # per group, and on frames that aren't collected
    a = lazy(DataFrame((; g = ["x", "y"], t = [1, 2])))
    b = lazy(DataFrame((; g = ["x", "y"], t = [2, 9], v = [1, 2])))
    @test isequal(collect(collect(join_asof(a, b, "t"; by = "g", strategy = :nearest, tolerance = 2))[:v]), [1, missing])
    # a duration is not for numbers
    @test_throws PolarsError values(Int64, "1d")
    # nor is a Bool one
    @test_throws ArgumentError values(Int64, true)
    @test_throws ArgumentError values(Int64, false)
    # Polars takes an Int64
    @test_throws ArgumentError values(UInt64, typemax(UInt64))
end

@testset "join_asof with a number as tolerance of temporal keys" begin
    for (first, unit, one, two) in (
            (DateTime(2024), Microsecond(1), 1_000_000, 2_000_000), (Date(2024), Day(1), 1, 2), (Time(9), Nanosecond(1), 10^9, 2 * 10^9),
        )
        # the second key is two seconds (or days) after the first
        a, b = DataFrame((; t = [first + two * unit])), DataFrame((; t = [first], v = [1]))
        value(tolerance) = only(collect(join_asof(a, b, "t"; tolerance)["v"]))
        @test value(two) == 1
        @test ismissing(value(two - 1))
        @test ismissing(value(one))
        # as a duration
        @test value(first isa Date ? "2d" : "2s") == 1
        @test ismissing(value(first isa Date ? "1d" : "1s"))
    end
end

@testset "join_asof accepts a single `by`" begin
    a = DataFrame((; t = [1, 2, 3, 4], g = ["x", "x", "y", "y"], va = [10, 20, 30, 40]))
    b = DataFrame((; t = [1, 3], g = ["x", "y"], vb = [100, 300]))

    both = join_asof(a, b, :t; by_left = ["g"], by_right = ["g"])
    one = join_asof(a, b, :t; by = ["g"])
    @test Polars.names(one) == Polars.names(both)
    @test isequal(collect(one[:vb]), collect(both[:vb]))

    # Symbols too, matching every other column-list keyword in this package.
    @test isequal(collect(join_asof(a, b, :t; by = [:g])[:vb]), collect(both[:vb]))

    # Giving both spellings is a mistake, not a silent precedence rule.
    @test_throws ArgumentError join_asof(a, b, :t; by = ["g"], by_left = ["g"])
    @test_throws ArgumentError join_asof(a, b, :t; by = ["g"], by_right = ["g"])
end

@testset "maintain_order across join variants" begin
    # crossjoin: :none/:left/:left_right give left-major row order (every b-row for a given
    # a-row before advancing a); :right/:right_left give right-major order -- matches upstream's
    # own primary/secondary iteration pattern (py-polars test_cross_join_maintain_order_24663)
    a = DataFrame((; x = [0, 1, 2]))
    b = DataFrame((; y = [0, 1]))
    left_major = [(x, y) for x in 0:2 for y in 0:1]
    right_major = [(x, y) for y in 0:1 for x in 0:2]
    for mo in (:none, :left, :left_right)
        r = crossjoin(a, b; maintain_order = mo)
        @test collect(zip(r[:x], r[:y])) == left_major
    end
    for mo in (:right, :right_left)
        r = crossjoin(a, b; maintain_order = mo)
        @test collect(zip(r[:x], r[:y])) == right_major
    end

    # innerjoin: :left preserves the left frame's key order even when the right frame's rows
    # arrive in a different order
    c = DataFrame((; k = [1, 2, 3], v = ["a", "b", "c"]))
    d = DataFrame((; k = [3, 2, 1], w = ["x", "y", "z"]))
    r_left = innerjoin(c, d, col("k"); maintain_order = :left)
    @test r_left[:k] == [1, 2, 3]
    @test r_left[:w] == ["z", "y", "x"]

    # an unknown maintain_order value is a clear ArgumentError-style error, not a crash
    @test_throws ErrorException innerjoin(c, d, col("k"); maintain_order = :bogus)
end

@testset "Decimal columns as keys" begin
    dec(v) = with_columns(DataFrame((; k = v, i = eachindex(v))), cast_decimal(col("k"), 10, 2))
    left, right = dec([1, 2, 2, missing]), dec([2, 3, missing])
    @test sort(collect(innerjoin(left, right, "k")[:i])) == [2, 3]
    @test size(leftjoin(left, right, "k")) == (4, 3)
    @test size(crossjoin(left, right)) == (12, 4)
    @test isequal(collect(select(left, is_duplicated(col("k")))[1]), [false, true, true, false])
    @test isequal(collect(select(left, is_unique(col("k")))[1]), [true, false, false, true])
    @test size(select(left, value_counts(col("k")))) == (3, 1)
    @test size(select(left, rle(col("k")))) == (3, 1)
    @test sort(collect(collect(agg(group_by(lazy(left), "k"), alias(sum(col("i")), "n")))[:n])) == [1, 4, 5]
end

# Helpers for the ports below. Missing and NaN compare equal to themselves through `isequal`.
# The same columns with the rows in a canonical order, for results whose row order is undefined.
function _jt_sorted(t::NamedTuple)
    perm = sortperm([repr(map(c -> c[i], values(t))) for i in eachindex(first(values(t)))])
    return map(c -> c[perm], t)
end
_jt_sorted(df) = _jt_sorted(columns_of(df))
_jt_same(df, expected::NamedTuple) = isequal(columns_of(df), expected)
_jt_same_unordered(df, expected::NamedTuple) = isequal(_jt_sorted(df), _jt_sorted(expected))
# The join sides and filters of an optimized plan.
_jt_plan(q) = [
    s for s in strip.(split(explain(q), '\n')) if
        startswith(s, "LEFT PLAN") || startswith(s, "RIGHT PLAN") || startswith(s, "FILTER")
]

# py-polars: operations/test_join_right.py::test_right_join_schemas
@testset "rightjoin schemas" begin
    a = DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))
    b = DataFrame((; a = [1, 3], b = [1, 3], c = [1, 3]))
    @test _jt_same(
        rightjoin(a, b, "a"; coalesce = :coalesce_columns, maintain_order = :right),
        (; b = [1, 3], a = [1, 3], b_right = [1, 3], c = [1, 3]),
    )
    @test names(rightjoin(a, b, "a"; coalesce = :keep_columns)) == ["a", "b", "a_right", "b_right", "c"]
    schema(x, y, c) = collect(Symbol, collect_schema(rightjoin(lazy(x), lazy(y), "a"; coalesce = c)).names)
    @test schema(a, b, :coalesce_columns) == [:b, :a, :b_right, :c]
    @test schema(a, b, :keep_columns) == [:a, :b, :a_right, :b_right, :c]
end

# py-polars: operations/test_join_right.py::test_join_right_different_key
@testset "rightjoin with differently named keys" begin
    df = DataFrame((; foo = [1, 2, 3], bar = [6.0, 7.0, 8.0], ham1 = ["a", "b", "c"]))
    other = DataFrame((; apple = ["x", "y", "z"], ham2 = ["a", "b", "d"]))
    @test _jt_same(
        rightjoin(df, other, "ham1", "ham2"; maintain_order = :right),
        (; foo = [1, 2, missing], bar = [6.0, 7.0, missing], apple = ["x", "y", "z"], ham2 = ["a", "b", "d"]),
    )
end

# py-polars: operations/test_join.py::test_join_on_expressions, ::test_join_panic_on_binary_expr_5915
@testset "join on expressions" begin
    a, b = DataFrame((; a = [1, 2, 3])), DataFrame((; b = [1, 4, 9, 9, 0]))
    out = innerjoin(a, b, cast(col("a")^2, Int64), col("b"))
    @test _jt_same_unordered(out, (; a = [1, 2, 3, 3], b = [1, 4, 9, 9]))
    out = collect(innerjoin(lazy(a), lazy(b), [cast(col("a") + 1, Int64)], [col("b")]))
    @test _jt_same(out, (; a = [3], b = [4]))
end

# py-polars: operations/test_join.py::test_join
@testset "a different number of keys on each side raises" begin
    a = DataFrame((; a = [1, 2, 1, 1], b = ["a", "b", "c", "c"]))
    b = DataFrame((; foo = [1, 1, 1], bar = ["a", "c", "c"]))
    @test_throws PolarsError innerjoin(a, b, ["a", "b"], ["foo"])
end

# py-polars: operations/test_join.py::test_join_validation
@testset "join validate" begin
    u = DataFrame((; id = [1, 2, 3, 4, 5]))
    d = DataFrame((; id = [1, 2, 3, 1, 5]))
    run(a, b, validate) = size(innerjoin(a, b, "id"; validate), 1)
    n = run(u, d, :many_to_many)
    @test n > 0
    @test run(u, d, :one_to_many) == n
    @test run(d, u, :many_to_one) == run(d, u, :many_to_many)
    @test_throws PolarsError run(d, u, :one_to_many)
    @test_throws PolarsError run(u, d, :one_to_one)
    @test_throws PolarsError run(d, u, :one_to_one)
    @test_throws PolarsError run(u, d, :many_to_one)
end

# py-polars: operations/test_join.py::test_join_on_wildcard_error
@testset "join keys that aren't names" begin
    df, df2 = DataFrame((; x = [1])), DataFrame((; x = [1], y = [2]))
    @test_throws PolarsError innerjoin(df, df2, col("*"))
    @test innerjoin(df, df2, nth(0)) == df2
end

# py-polars: operations/test_join.py::test_join_results_in_duplicate_names
@testset "a join that would give duplicate names raises" begin
    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6], c = [1, 2, 3], c_right = [1, 2, 3]))
    f(x) = leftjoin(x, x, ["a", "b"])
    @test_throws PolarsError collect_schema(f(lazy(df)))
    @test_throws PolarsError f(df)
end

# py-polars: operations/test_join.py::test_join_raise_on_redundant_keys
@testset "the same key name twice raises" begin
    left = DataFrame((; a = [1, 2, 3], b = [3, 4, 5], c = [5, 6, 7]))
    right = DataFrame((; a = [2, 3, 4], c = [4, 5, 6]))
    @test_throws PolarsError outerjoin(left, right, ["a", "a"]; coalesce = :coalesce_columns)
end

# py-polars: operations/test_join.py::test_join_non_elementwise_keys_raises
@testset "keys that aren't elementwise raise" begin
    lf = lazy(DataFrame((; a = [1, 2, 3], b = [3, 4, 5])))
    for (left_on, right_on) in (
            ([col("a")], [slice(col("a"), 0, 2) * 2]),
            ([sort(col("a"))], [col("b")]),
            ([col("a"), col("b")], [col("a"), head(col("b"))]),
        )
        q = innerjoin(lf, lf, left_on, right_on)
        @test_throws PolarsError collect(q)
    end
end

# py-polars: operations/test_join.py::test_join_key_type_coercion_19597
@testset "Float64 and Int64 keys don't match" begin
    l = lazy(DataFrame((; a = [1.0, 2.0, 3.0])))
    r = lazy(DataFrame((; a = [1, 2, 3])))
    @test_throws PolarsError collect_schema(innerjoin(l, r, col("a"), col("a")))
    @test_throws PolarsError collect_schema(innerjoin(l, r, col("a") * 2, col("a") * 2))
end

# py-polars: operations/test_join.py::test_select_after_join_where_20831
@testset "select after a filtered cross join" begin
    l = lazy(DataFrame((; a = [1, 2, 3, 1, missing], b = [1, 2, 3, 4, 5], c = [2, 3, 4, 5, 6])))
    r = lazy(
        DataFrame(
            (;
                a = [1, 4, 3, 7, missing, missing, 1], c = [2, 3, 4, 5, 6, 7, 8],
                d = [6, missing, 7, 8, -1, 2, 4],
            )
        )
    )
    q = filter(filter(crossjoin(l, r), col("b") * 2 <= col("a_right")), col("a") < col("c_right"))
    # Upstream selects in the lazy query, which needs the `iejoin` feature: as a nested loop join
    # the projection dropped the left `c`, after which the filter's `c_right` was "not found".
    @test _jt_same_unordered(collect(select(q, col("d"))), (; d = [missing, missing, 7, 8, 8, 8]))
    @test only(collect(collect(select(q, len()))[1])) == 6
end

# py-polars: operations/test_join.py::test_join_categorical_21815
@testset "full join on and with categorical columns" begin
    frame(v) = with_columns(DataFrame((; x = v)), alias(cast_categorical(col("x")), "xc"))
    left, right = frame(["a", "b", "c", "d"]), frame(["c", "d", "e", "f"])
    expected = (;
        x = ["a", "b", "c", "d", missing, missing], xc = ["a", "b", "c", "d", missing, missing],
        x_right = [missing, missing, "c", "d", "e", "f"], xc_right = [missing, missing, "c", "d", "e", "f"],
    )
    @test _jt_same_unordered(outerjoin(left, right, "xc"), expected)
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_iejoin, ::test_join_filter_pushdown_iejoin_cse_23469
@testset "filter pushdown through inequality joins" begin
    lhs = lazy(DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, 4, missing], c = ["a", "b", "c", "d", "e"])))
    rhs = lazy(DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, missing, 5], c = ["A", "B", "C", "D", "E"])))

    q = filter(crossjoin(lhs, rhs), col("a") >= 1, col("a") >= col("a_right"), col("c_right") <= "B")
    @test occursin("IEJOIN", explain(q))

    x = lazy(DataFrame((; x = [1, 2, 3])))
    q = filter(crossjoin(x, x), col("x") > col("x_right"), col("x") > 1)
    @test occursin("IEJOIN", explain(q))

    # pushdown below a shared subplan, polars issue 23489
    lx = lazy(DataFrame((; a = [1, 2, 3], b = [1, 2, 3])))
    ly = lazy(DataFrame((; a = [1, 2, 3], b = [3, 3, 3])))
    xy = filter(crossjoin(lx, ly), col("a") > col("a_right"))
    q = filter(concat([xy, xy]), col("b") < col("b_right"), col("a") > 0)
    @test occursin("IEJOIN", explain(q))
end

# py-polars: operations/test_join.py::test_full_join_coalesce_empty_suffix_succeeds_27368,
#   ::test_full_join_coalesce_empty_suffix_non_key_collision_27368
@testset "coalescing full join with an empty suffix" begin
    df1 = DataFrame((; a = [0, 1], b = [10, 11]))
    out = outerjoin(df1, DataFrame((; a = [1, 2], c = [11, 12])), "a"; coalesce = :coalesce_columns, suffix = "")
    @test _jt_same_unordered(out, (; a = [0, 1, 2], b = [10, 11, missing], c = [missing, 11, 12]))
    @test_throws PolarsError outerjoin(
        df1, DataFrame((; a = [1, 2], b = [11, 12])), "a"; coalesce = :coalesce_columns, suffix = "",
    )
end

# py-polars: operations/test_join.py::test_join_nested_key_nulls_not_equal_28584
@testset "missing nested keys don't match by default" begin
    cases = (
        ([1], [missing], identity),
        ([1], [missing], e -> Lists.to_array(e, 1)),
        ((a = 1,), (a = missing,), identity),
    )
    for (present, inner_null, key) in cases
        frame(k, rest) = with_columns(DataFrame(merge((; k), rest)), key(col("k")))
        left = frame([present, missing], (; l = [0, 1]))
        right = frame([missing, present], (; r = [10, 11]))
        rows(join_f; kw...) = size(join_f(left, right, "k"; kw...), 1)
        matched(; kw...) = collect(sort(leftjoin(left, right, "k"; kw...), col("l"))["r"])
        @test [rows(f) for f in (innerjoin, outerjoin, semijoin, antijoin)] == [1, 3, 1, 1]
        @test isequal(matched(), [11, missing])
        @test [rows(f; nulls_equal = true) for f in (innerjoin, rightjoin, outerjoin, semijoin, antijoin)] == [2, 2, 2, 2, 0]
        @test matched(; nulls_equal = true) == [11, 10]
        # missing values inside the key still match
        @test size(innerjoin(frame([inner_null], (; l = [0])), frame([inner_null], (; r = [9])), "k"), 1) == 1
    end
end

# py-polars: dataframe/test_df.py::test_join_where, operations/test_inequality_join.py::test_self_join,
# ::test_join_partial_column_name_overlap_19119, ::test_raise_invalid_input_join_where
# py-polars: operations/test_inequality_join.py, `how`
@testset "join_where: rows without a match" begin
    a, b = DataFrame((; x = [1, 2, 3])), DataFrame((; y = [2, 3, 0]))
    rows(how) = (r = sort(join_where(a, b, col("x") < col("y"); how), ["x", "y"]); collect(zip(r["x"], r["y"])))
    matches, left, right = [(1, 2), (1, 3), (2, 3)], [(3, missing)], [(missing, 0)]
    @test isequal(rows(:inner), matches)
    @test isequal(rows(:left), [matches; left])
    @test isequal(rows("right"), [right; matches])
    @test isequal(rows(:full), [right; matches; left])
    @test_throws ArgumentError rows(:semi)
end

@testset "join_where" begin
    east = DataFrame((; id = [100, 101, 102], dur = [120, 140, 160], rev = [12, 14, 16], cores = [2, 8, 4]))
    west = DataFrame((; t_id = [404, 498, 676, 742], time = [90, 130, 150, 170], cost = [9, 13, 15, 16], cores = [4, 2, 1, 4]))
    pairs(df) = sort(collect(zip(df[:id], df[:t_id])))

    # several predicates must all hold, given one by one or as a vector
    both = [(100, 498), (100, 676), (100, 742), (101, 676), (101, 742)]
    out = join_where(east, west, col("dur") < col("time"), col("rev") < col("cost"))
    @test pairs(out) == both
    @test names(out) == ["id", "dur", "rev", "cores", "t_id", "time", "cost", "cores_right"]
    @test pairs(join_where(east, west, [col("dur") < col("time"), col("rev") < col("cost")])) == both
    @test pairs(collect(join_where(lazy(east), lazy(west), col("dur") < col("time"), col("rev") < col("cost")))) == both
    @test pairs(join_where(east, west, (col("dur") < col("time")) | (col("rev") < col("cost")))) == [both; (102, 742)]

    # a column of both frames: the bare name is the left one, the suffix names the right one
    @test pairs(join_where(east, west, col("cores") < col("cores_right"))) == [(100, 404), (100, 742)]
    out = join_where(east, west, col("cores") < col("cores_w"); suffix = "_w")
    @test pairs(out) == [(100, 404), (100, 742)]
    @test "cores_w" in names(out)
    @test size(join_where(east, west, col("cores") < col("cores")), 1) == 0
    @test_throws PolarsError join_where(east, west, col("cores") < col("cores_right"); suffix = "_w")

    # a predicate on one side only, as the name of a Bool column
    flags = DataFrame((; a = [1, 2], ok = [true, false]))
    @test collect(join_where(flags, DataFrame((; b = [7, 8])), :ok)[:a]) == [1, 1]

    # nulls match nothing
    out = join_where(DataFrame((; a = [1, missing, 3])), DataFrame((; b = [missing, 2, 2])), col("a") >= col("b"))
    @test collect(out[:a]) == [3, 3]

    @test_throws ArgumentError join_where(east, west)
    @test_throws ArgumentError join_where(east, west, "dur" < "time")
    @test_throws PolarsError join_where(east, west, col("dur")) # not a Bool
    @test_throws PolarsError join_where(east, west, col("nope") < col("time"))
    @test_throws PolarsError join_where(DataFrame((; a = ["x"])), DataFrame((; b = [1])), col("a") < col("b"))
end

# py-polars: operations/test_join.py::test_update
@testset "update" begin
    same(df, expected) = names(df) == collect(String.(keys(expected))) && all(isequal(collect(df[name]), expected[name]) for name in keys(expected))
    day = Date(2023, 5, 5)
    a = DataFrame((; key1 = 1:4, key2 = 1:4, a = 1:4, b = 1:4, c = string.(1:4), d = Date(2023, 1, 1) .+ Day.(0:3)))
    b = DataFrame((; key1 = 1:4, key2 = [1, 2, 3, 5], a = fill(1, 4), b = fill(2, 4), c = fill("3", 4), d = fill(day, 4)))
    all_new = (; key1 = 1:4, key2 = [1, 2, 3, 5], a = fill(1, 4), b = fill(2, 4), c = fill("3", 4), d = fill(day, 4))
    @test same(update(a, b, "key1"), all_new)
    @test same(collect(update(lazy(a), lazy(b), :key1)), all_new)
    @test same(update(a, rename(b, "key1" => "key1b"), "key1", "key1b"), all_new)
    # the last row has no match on both
    three_new = (; key1 = 1:4, key2 = 1:4, a = [1, 1, 1, 4], b = [2, 2, 2, 4], c = ["3", "3", "3", "4"], d = [day, day, day, Date(2023, 1, 4)])
    @test same(update(a, b, ["key1", "key2"]), three_new)
    renamed = rename(b, "key1" => "key1b", "key2" => "key2b")
    @test same(update(a, renamed, ["key1", "key2"], ["key1b", "key2b"]), three_new)

    # row by row
    df = DataFrame((; A = 1:4, B = [400, 500, 600, 700]))
    new = DataFrame((; B = [4, missing, 6], C = [7, 8, 9]))
    @test same(update(df, new), (; A = 1:4, B = [4, 500, 6, 700]))
    @test same(update(df, new; include_nulls = true), (; A = 1:4, B = [4, missing, 6, 700]))
    @test same(update(df, new; how = :inner), (; A = 1:3, B = [4, 500, 6]))
    longer = DataFrame((; B = [1, 2, 3, 4, 5]))
    @test same(update(df, longer), (; A = 1:4, B = 1:4))
    @test same(update(df, longer; how = :full), (; A = [1, 2, 3, 4, missing], B = 1:5))
    @test same(update(DataFrame((; a = 1:3)), DataFrame((; b = [4, 5], c = [3, 1]))), (; a = 1:3))

    # `how`
    a, b = DataFrame((; a = 1:3)), DataFrame((; b = [4, 5], c = [3, 1]))
    @test same(update(a, b, "a", "c"), (; a = 1:3))
    @test sort(collect(update(a, b, "a", "c"; how = :inner)["a"])) == [1, 3]
    @test sort(collect(update(a, rename(b, "b" => "a"), "a"; how = :full)["a"])) == 1:5
    @test sort(collect(update(DataFrame((; a = [0, 1])), DataFrame((; a = [2, 3])), "a"; how = :full)["a"])) == 0:3 # polars #11684
    for how in (:cross, :anti, :semi)
        @test_throws ArgumentError update(a, b; how)
    end

    # `include_nulls`
    new = DataFrame((; B = [-66, missing, -99], C = [5, 3, 1]))
    out = sort(update(df, new, "A", "C"; how = :full, include_nulls = true), "A")
    @test same(out, (; A = 1:5, B = [-99, 500, missing, 700, -66]))
    @test same(sort(update(df, new, "A", "C"; how = :full), "A"), (; A = 1:5, B = [-99, 500, 600, 700, -66]))
    @test same(update(df, new, "A", "C"; include_nulls = true), (; A = 1:4, B = [-99, 500, missing, 700]))

    # rows that match several times, names that look like patterns, and names that aren't there
    twice = DataFrame((; A = [1, 1], B = [7, 8]))
    @test same(update(df, twice, "A"), (; A = [1, 1, 2, 3, 4], B = [7, 8, 500, 600, 700]))
    odd(x) = DataFrame([(; k = 1, var"^k$" = x, var"*" = x)])
    @test same(update(odd(1), odd(2), "k"), (; k = [1], var"^k$" = [2], var"*" = [2]))
    @test_throws "first frame has no column `nope`" update(df, new, "nope", "C")
    @test_throws "second frame has no column `A`" update(df, new, "A")
end

# py-polars: operations/test_merge_sorted.py
@testset "merge_sorted" begin
    # ::test_merge_sorted, ::test_merge_sorted_pred_pd, ::test_merge_sorted_proj_pd
    left, right = DataFrame((; a = [42, 13, 37], b = [3, 8, 9])), DataFrame((; a = [5, 10, 1996], b = [1, 5, 7]))
    merged = merge_sorted(left, right, "b")
    @test collect(merged["a"]) == [5, 42, 10, 1996, 13, 37] && collect(merged["b"]) == [1, 3, 5, 7, 8, 9]
    q = merge_sorted(lazy(left), lazy(right), :b)
    for engine in (:in_memory, :streaming)
        @test collect(collect(q; engine)["a"]) == [5, 42, 10, 1996, 13, 37]
        @test collect(collect(filter(q, col("a") < 11); engine)["b"]) == [1, 5]
        @test collect(collect(select(q, "a"); engine)["a"]) == [5, 42, 10, 1996, 13, 37]
        # ::test_merge_sorted_chain_streaming_21789_a
        parts = [lazy(DataFrame((; foo = ["$(c)1", "$(c)2"], n = [10 + i, 20 + i]))) for (i, c) in enumerate("abc")]
        chain = merge_sorted(merge_sorted(parts[1], parts[2], "n"), parts[3], "n")
        @test collect(collect(chain; engine)["foo"]) == ["a1", "b1", "c1", "a2", "b2", "c2"]
        # ::test_merge_sorted_unbalanced
        for few in ([1, 2471, 6432], [777, 777, 777], [510, 1509, 1996, 2000], [missing, missing, 1], [missing, missing, missing])
            many = lazy(DataFrame((; a = Union{Int, Missing}[0:9_999;])))
            out = collect(collect(merge_sorted(many, lazy(DataFrame((; a = Union{Int, Missing}[few;]))), "a"); engine)["a"])
            nulls = count(ismissing, few)
            @test all(ismissing, out[1:nulls]) && out[(nulls + 1):end] == sort([0:9_999; collect(skipmissing(few))])
        end
        # Several keys with nulls, which come first, as `sort` puts them. polars 0.55 gets the order wrong if they
        # come last, also in Python.
        nulls = [lazy(DataFrame((; k = [missing, missing, 1], l = [missing, i, i]))) for i in (3, 2)]
        out = collect(merge_sorted(nulls..., ["k", "l"]; maintain_order = true); engine)
        @test isequal(collect(out["l"]), [missing, missing, 2, 3, 2, 3]) && isequal(collect(out["k"]), [fill(missing, 4); 1; 1])
    end

    # ::test_merge_sorted_deep_chain_maintain_order
    frames = [DataFrame((; key = [0, 0, 1, 1], src = fill(i, 4), pos = [0, 1, 0, 1])) for i in 1:4]
    out = foldl((a, b) -> merge_sorted(a, b, "key"; maintain_order = true), frames)
    @test Tables.rowtable(out) == sort(vcat(Tables.rowtable.(frames)...))
    # several keys
    out = merge_sorted(DataFrame((; k = [1, 1, 2], l = [1, 3, 0])), DataFrame((; k = [1, 2], l = [2, 1])), ["k", "l"])
    @test Tables.rowtable(out) == [(k = 1, l = 1), (k = 1, l = 2), (k = 1, l = 3), (k = 2, l = 0), (k = 2, l = 1)]

    # ::test_merge_sorted_categorical, ::test_merge_time, ::test_merge_sorted_decimal_20990
    for values in (["a", "b"], [Time(0), Time(1)], [dec"0.1", dec"1.0"], [(x = 1, y = "a"), (x = 1, y = "b")])
        df = DataFrame((; a = values))
        @test collect(merge_sorted(df, df, "a")["a"]) == repeat(values; inner = 2)
    end
    cats = select(DataFrame((; a = ["b", "a"])), sort(cast_categorical(col("a"))))
    @test collect(merge_sorted(cats, cats, "a")["a"]) == ["a", "a", "b", "b"]

    @test_throws PolarsError merge_sorted(left, right, "nope")
    @test_throws PolarsError merge_sorted(left, DataFrame((; a = ["x"], b = [1])), "b")
    @test_throws PolarsError merge_sorted(left, DataFrame((; b = [1])), "b")
end
