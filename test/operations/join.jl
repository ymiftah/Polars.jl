@testset "innerjoin" begin
    a = DataFrame((; id = [1, 2, 3], name = ["x", "y", "z"]))
    b = DataFrame((; id = [2, 3, 4], val = [20, 30, 40]))

    # single key, same name on both sides
    r = innerjoin(a, b, col("id"))
    @test r[:id] == [2, 3]
    @test r[:name] == ["y", "z"]
    @test r[:val] == [20, 30]

    # LazyFrame entry point agrees
    r_lazy = innerjoin(lazy(a), lazy(b), col("id"), col("id")) |> collect
    @test r_lazy[:id] == r[:id]
    @test r_lazy[:name] == r[:name]
    @test r_lazy[:val] == r[:val]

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

    # no matching rows -> empty result, correct column count preserved
    a4 = DataFrame((; id = [1, 2, 3], v = [10, 20, 30]))
    b4 = DataFrame((; id = [4, 5, 6], w = [100, 200, 300]))
    r4 = innerjoin(a4, b4, col("id"))
    @test size(r4) == (0, 3)

    # multi-key join with nulls in key columns (nulls should not match)
    a5 = DataFrame((; k1 = [1, 1, 2, missing], k2 = ["x", "y", "x", "x"], v = [10, 20, 30, 40]))
    b5 = DataFrame((; k1 = [1, 2, missing], k2 = ["x", "x", "x"], w = [100, 200, 300]))
    r5 = innerjoin(a5, b5, [col("k1"), col("k2")])
    # a: (1,x,10) (1,y,20) (2,x,30) (missing,x,40); b: (1,x,100) (2,x,200) (missing,x,300)
    # only (1,x) and (2,x) match on both sides; (1,y) has no partner; missing never matches
    @test size(r5) == (2, 4)
    @test r5[:k1] == [1, 2]
    @test r5[:k2] == ["x", "x"]
    @test r5[:v] == [10, 30]
    @test r5[:w] == [100, 200]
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

    # LazyFrame entry points agree
    @test collect(leftjoin(lazy(a), lazy(b), col("id")))[:val] |> collect |> x -> isequal(x, [missing, 20, 30])
end

@testset "join options: suffix, coalesce, validate, nulls_equal" begin
    a = DataFrame((; id = [1, 2, 3], name = ["x", "y", "z"]))
    b = DataFrame((; id = [2, 3, 4], val = [20, 30, 40]))

    # suffix: default is "_right"; a custom suffix is honored
    r_default = outerjoin(a, b, col("id"))
    @test "id_right" in Polars.names(r_default)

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

    # validate: :many_to_many (default) never raises; :one_to_one raises when a key repeats
    dup_a = DataFrame((; id = [1, 1, 2], v = [1, 2, 3]))
    dup_b = DataFrame((; id = [1, 2], w = [10, 20]))
    @test size(innerjoin(dup_a, dup_b, col("id"); validate = :many_to_many)) == (3, 3)
    @test_throws PolarsError innerjoin(dup_a, dup_b, col("id"); validate = :one_to_one)
    @test_throws PolarsError innerjoin(dup_a, dup_b, col("id"); validate = :one_to_many)
    # dup_b's key is unique, so many_to_one (checks uniqueness on the right) passes
    @test size(innerjoin(dup_a, dup_b, col("id"); validate = :many_to_one)) == (3, 3)
    @test_throws Exception innerjoin(a, b, col("id"); validate = :bogus)

    # nulls_equal: default false means a null key on both sides never matches
    a_null = DataFrame((; id = [1, missing], v = [10, 20]))
    b_null = DataFrame((; id = [1, missing], w = [100, 200]))
    r_no_match = innerjoin(a_null, b_null, col("id"))
    @test size(r_no_match) == (1, 3)

    r_match = innerjoin(a_null, b_null, col("id"); nulls_equal = true)
    @test size(r_match) == (2, 3)

    # joining on the same key expression twice is a Step-5 abort-safety check: a clean
    # PolarsError ("already joined on"), not a crash (py-polars test_join_raise_on_redundant_keys)
    left = DataFrame((; a = [1, 2, 3], b = [3, 4, 5], c = [5, 6, 7]))
    right = DataFrame((; a = [2, 3, 4], c = [4, 5, 6]))
    @test_throws PolarsError outerjoin(left, right, [col("a"), col("a")]; coalesce = :coalesce_columns)
end

@testset "rightjoin: coalesce column ordering and differently-named keys" begin
    # rightjoin's coalesced result keeps the RIGHT table's copy of the key (opposite of
    # inner/left, which keep the left's) -- column order interleaves left-then-right per side
    # (py-polars test_right_join_schemas)
    a = DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))
    b = DataFrame((; a = [1, 3], b = [1, 3], c = [1, 3]))
    r_coalesce = rightjoin(a, b, col("a"))
    @test Tables.columnnames(r_coalesce) == (:b, :a, :b_right, :c)
    r_keep = rightjoin(a, b, col("a"); coalesce = :keep_columns)
    @test Tables.columnnames(r_keep) == (:a, :b, :a_right, :b_right, :c)

    # differently-named keys: rightjoin keeps both key columns regardless of coalesce (there's
    # nothing to coalesce when the names differ), and the right table's rows all survive
    # (py-polars test_join_right_different_key)
    df = DataFrame((; foo = [1, 2, 3], ham1 = ["a", "b", "c"]))
    other = DataFrame((; apple = ["x", "y", "z"], ham2 = ["a", "b", "d"]))
    r_diffkey = rightjoin(df, other, col("ham1"), col("ham2"))
    @test Tables.columnnames(r_diffkey) == (:foo, :apple, :ham2)
    @test isequal(collect(r_diffkey[:foo]), [1, 2, missing])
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

    # by_left/by_right also accept Symbol column identifiers
    r_by_sym = join_asof(trades2, quotes2, "time"; by_left = [:g], by_right = [:g])
    @test r_by_sym[:val] == r_by[:val]

    # nearest strategy: matches to the nearest row (either before or after); ties (9:00:01 is
    # equidistant from 9:00:00/9:00:02, 9:00:03 from 9:00:02/9:00:04) break toward the later quote
    r_nearest = join_asof(trades, quotes, "time"; strategy = :nearest)
    @test r_nearest[:bid] == [11.0, 12.0, 13.0]
end

@testset "join_asof options: tolerance, allow_eq, suffix, nulls_equal" begin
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

    # no tolerance (default): every left row matches the nearest earlier quote, however far
    r_no_tolerance = join_asof(trades, quotes, "time")
    @test r_no_tolerance[:bid] == [10.0, 11.0, 11.0]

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

    # suffix: default "_right" on a colliding non-key column name
    a_collide = DataFrame((; time = [DateTime(2024, 1, 1, 9, 0, 1)], bid = [1.0]))
    r_suffix_default = join_asof(a_collide, quotes, "time")
    @test "bid_right" in Polars.names(r_suffix_default)
    r_suffix_custom = join_asof(a_collide, quotes, "time"; suffix = "_q")
    @test "bid_q" in Polars.names(r_suffix_custom)
    @test !("bid_right" in Polars.names(r_suffix_custom))

    # nulls_equal: a null asof key matches nothing regardless (asof needs an orderable value),
    # but nulls_equal is exercised here for API-surface coverage/no-crash, matching the other
    # join verbs' own convention
    @test join_asof(trades, quotes, "time"; nulls_equal = true)[:bid] == r_no_tolerance[:bid]

    # maintain_order: exercised for API-surface coverage/no-crash, same convention as the other
    # join verbs
    @test join_asof(trades, quotes, "time"; maintain_order = :left)[:bid] == r_no_tolerance[:bid]
end

@testset "join_asof with a numeric tolerance" begin
    values(T, tolerance; options...) = collect(
        join_asof(
            DataFrame((; t = T[1, 5, 10])), DataFrame((; t = T[2, 6, 20], v = [1, 2, 3])), "t";
            strategy = :nearest, tolerance, options...
        )[:v]
    )
    for T in (Int64, Int32, UInt8, UInt64, Float32, Float64)
        @test values(T, nothing) == [1, 2, 2]
        @test isequal(values(T, 1), [1, 2, missing])
        @test isequal(values(T, 0x01), [1, 2, missing])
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
_jt_cols(df) = NamedTuple{Tuple(Symbol.(Polars.names(df)))}(Tuple(collect(df[n]) for n in Polars.names(df)))
# The same columns with the rows in a canonical order, for results whose row order is undefined.
function _jt_sorted(t::NamedTuple)
    perm = sortperm([repr(map(c -> c[i], values(t))) for i in eachindex(first(values(t)))])
    return map(c -> c[perm], t)
end
_jt_sorted(df) = _jt_sorted(_jt_cols(df))
_jt_same(df, expected::NamedTuple) = isequal(_jt_cols(df), expected)
_jt_same_unordered(df, expected::NamedTuple) = isequal(_jt_sorted(df), _jt_sorted(expected))
# The join sides and filters of an optimized plan.
_jt_plan(q) = [
    s for s in strip.(split(explain(q), '\n')) if
        startswith(s, "LEFT PLAN") || startswith(s, "RIGHT PLAN") || startswith(s, "FILTER")
]

# py-polars: operations/test_cross_join.py::test_cross_join_predicate_pushdown_block_16956
@testset "cross join predicate pushdown with time zones" begin
    start = [1718085600000, 1718172000000, 1718776800000]
    stop = [1718114400000, 1718200800000, 1718805600000]
    ams(c) = alias(cast_datetime(col(c); time_unit = :ms, time_zone = "Europe/Amsterdam"), c)
    lf = select(lazy(DataFrame((; start, stop))), ams("start"), ams("stop"))
    q = select(
        filter(
            crossjoin(lf, lf),
            is_between(col("stop_right"), col("start"), Dt.offset_by(col("start"), lit("132h"))),
        ),
        col("start"), col("stop_right"),
    )
    out = collect(select(q, cast(col("start"), Int64), cast(col("stop_right"), Int64)))
    @test _jt_same_unordered(
        out, (;
            start = [start[1], start[1], start[2], start[3]],
            stop_right = [stop[1], stop[2], stop[2], stop[3]],
        )
    )
end

# py-polars: operations/test_cross_join.py::test_cross_join_raise_on_keys
# py-polars: operations/test_join.py::test_cross_join_no_on_keys
@testset "crossjoin takes no keys" begin
    df = DataFrame((; a = [0, 1], b = ["x", "y"]))
    @test_throws MethodError crossjoin(df, df, "a", "b")
    @test_throws MethodError crossjoin(df, df, "a")
    @test_throws MethodError crossjoin(lazy(df), lazy(df), "a")
end

# py-polars: operations/test_cross_join.py::test_nested_loop_join
# join_where is written as a filtered cross join, which polars plans as the same nested loop join.
@testset "nested loop join" begin
    left = lazy(DataFrame((; a = [1, 2, 1, 3], b = [1, 2, 3, 4])))
    right = lazy(DataFrame((; c = [4, 1, 2], d = [1, 2, 3])))
    q = filter(crossjoin(left, right), col("a") != col("c"))
    @test occursin("NESTED LOOP JOIN", explain(q))
    @test _jt_same_unordered(
        collect(q), (;
            a = [1, 1, 2, 2, 1, 1, 3, 3, 3],
            b = [1, 1, 2, 2, 3, 3, 4, 4, 4],
            c = [4, 2, 4, 1, 4, 2, 4, 1, 2],
            d = [1, 3, 1, 2, 1, 3, 1, 2, 3],
        )
    )
end

# py-polars: operations/test_cross_join.py::test_cross_join_chunking_panic_22793
@testset "cross join of a chunked frame with an empty frame" begin
    n = 4
    chunked = concat([DataFrame((; a = [0])) for _ in 1:n])
    df = with_columns(chunked, alias(lit(0), "b"))
    out = collect(filter(crossjoin(lazy(df), lazy(DataFrame((;)))), col("a") == col("a")))
    @test _jt_same(out, (; a = Int[], b = Int[]))
end

# py-polars: operations/test_cross_join.py::test_cross_join_maintain_order_24663
@testset "cross join maintain_order with a filter" begin
    df, df2 = DataFrame((; x = 0:4 |> collect)), DataFrame((; y = 0:4 |> collect))
    primary = [x for x in 0:4 for _ in 0:4]
    secondary = [x for _ in 0:4 for x in 0:4]
    even = iseven.(primary .+ secondary)
    for mo in (:left, :right, :left_right, :right_left)
        x, y = startswith(String(mo), "left") ? (primary, secondary) : (secondary, primary)
        @test _jt_same(crossjoin(df, df2; maintain_order = mo), (; x, y))
        q = filter(crossjoin(lazy(df), lazy(df2); maintain_order = mo), (col("x") + col("y")) % 2 == 0)
        @test _jt_same(collect(q), (; x = x[even], y = y[even]))
    end
end

# py-polars: operations/test_cross_join.py::test_cross_join_cast_eq_28447
@testset "cross join filtered on an integer and a float key" begin
    a = lazy(DataFrame((; ya = [1, 2, 3])))
    b = lazy(DataFrame((; yb = [1, 2], xb = [1.0, 2.5])))
    q = filter(filter(crossjoin(a, b), col("ya") == col("yb")), col("ya") == col("xb"))
    @test _jt_same(collect(q), (; ya = [1], yb = [1], xb = [1.0]))
end

# py-polars: operations/test_join_right.py::test_right_join_schemas
@testset "rightjoin schemas" begin
    a = DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))
    b = DataFrame((; a = [1, 3], b = [1, 3], c = [1, 3]))
    @test _jt_same(
        rightjoin(a, b, "a"; coalesce = :coalesce_columns, maintain_order = :right),
        (; b = [1, 3], a = [1, 3], b_right = [1, 3], c = [1, 3]),
    )
    @test names(rightjoin(a, b, "a"; coalesce = :keep_columns)) == ["a", "b", "a_right", "b_right", "c"]
    @test _jt_same_unordered(
        rightjoin(b, a, "a"; coalesce = :coalesce_columns),
        (; b = [1, missing, 3], c = [1, missing, 3], a = [1, 2, 3], b_right = [1, 2, 3]),
    )
    @test names(rightjoin(b, a, "a"; coalesce = :keep_columns)) == ["a", "b", "c", "a_right", "b_right"]
    schema(x, y, c) = collect(Symbol, collect_schema(rightjoin(lazy(x), lazy(y), "a"; coalesce = c)).names)
    @test schema(a, b, :coalesce_columns) == [:b, :a, :b_right, :c]
    @test schema(a, b, :keep_columns) == [:a, :b, :a_right, :b_right, :c]
    @test schema(b, a, :coalesce_columns) == [:b, :c, :a, :b_right]
    @test schema(b, a, :keep_columns) == [:a, :b, :c, :a_right, :b_right]
end

# py-polars: operations/test_join_right.py::test_right_join_schemas_multikey
@testset "rightjoin schemas with several keys" begin
    a = DataFrame((; a = [1, 2, 3], b = [1, 2, 3], c = [1, 2, 3]))
    b = DataFrame((; a = [1, 3], b = [1, 3], c = [1, 3]))
    @test names(rightjoin(a, b, ["a", "b"]; coalesce = :keep_columns)) == ["a", "b", "c", "a_right", "b_right", "c_right"]
    @test _jt_same_unordered(
        rightjoin(a, b, ["a", "b"]; coalesce = :coalesce_columns),
        (; c = [1, 3], a = [1, 3], b = [1, 3], c_right = [1, 3]),
    )
    @test _jt_same_unordered(
        rightjoin(b, a, ["a", "b"]; coalesce = :coalesce_columns),
        (; c = [1, missing, 3], a = [1, 2, 3], b = [1, 2, 3], c_right = [1, 2, 3]),
    )
end

# py-polars: operations/test_join_right.py::test_join_right_different_key, ::test_join_right_different_multikey
@testset "rightjoin with differently named keys" begin
    df = DataFrame((; foo = [1, 2, 3], bar = [6.0, 7.0, 8.0], ham1 = ["a", "b", "c"]))
    other = DataFrame((; apple = ["x", "y", "z"], ham2 = ["a", "b", "d"]))
    @test _jt_same(
        rightjoin(df, other, "ham1", "ham2"; maintain_order = :right),
        (; foo = [1, 2, missing], bar = [6.0, 7.0, missing], apple = ["x", "y", "z"], ham2 = ["a", "b", "d"]),
    )
    left = lazy(DataFrame((; a = [1, 2], b = [1, 2])))
    right = lazy(DataFrame((; c = [1, 2], d = [1, 2])))
    q = rightjoin(left, right, ["a", "b"], ["c", "d"])
    @test _jt_same_unordered(collect(q), (; c = [1, 2], d = [1, 2]))
    @test collect(Symbol, collect_schema(q).names) == [:c, :d]
end

# py-polars: operations/test_join_right.py::test_join_right_partial_rechunk_25971
@testset "rightjoin with a partly chunked right frame" begin
    lhs = DataFrame((; x = [0, 0]))
    part = select(DataFrame((; x = collect(0:1999))), col("x"))
    rhs = concat([part, part])
    rhs = select(
        with_row_index(rhs, "i"), col("x"),
        alias(when(col("i") == 1, lit(0), lit(missing)), "y"),
    )
    rhs = collect(agg(group_by(lazy(rhs), "x"), min(col("y"))))
    out = rightjoin(lhs, rhs, "x", "y")
    @test _jt_same_unordered(
        out, (; x = [0; 1; 1; 2:1999], y = [missing; 0; 0; fill(missing, 1998)]),
    )
end

# py-polars: operations/test_join.py::test_semi_anti_join
@testset "semi and anti join" begin
    a = DataFrame((; key = [1, 2, 3], payload = ["f", "i", missing]))
    b = DataFrame((; key = [3, 4, 5, missing]))
    for (x, y, f) in ((a, b, identity), (lazy(a), lazy(b), collect))
        @test _jt_same_unordered(f(antijoin(x, y, "key")), (; key = [1, 2], payload = ["f", "i"]))
        @test _jt_same(f(semijoin(x, y, "key")), (; key = [3], payload = [missing]))
    end
    a = DataFrame((; a = [1, 2, 3, 1], b = ["a", "b", "c", "a"], payload = [10, 20, 30, 40]))
    b = DataFrame((; a = [3, 3, 4, 5], b = ["c", "c", "d", "e"]))
    @test _jt_same_unordered(
        antijoin(a, b, ["a", "b"]), (; a = [1, 2, 1], b = ["a", "b", "a"], payload = [10, 20, 40]),
    )
    @test _jt_same(semijoin(a, b, ["a", "b"]), (; a = [3], b = ["c"], payload = [30]))
end

# py-polars: operations/test_join.py::test_join_same_cat_src
@testset "join a categorical frame with its own aggregation" begin
    df = select(
        DataFrame((; column = ["a", "a", "b"], more = Int32[1, 2, 3])),
        cast_categorical(col("column")), col("more"),
    )
    means = collect(agg(group_by(lazy(df), "column"), mean(col("more"))))
    out = innerjoin(df, means, "column")
    @test _jt_same_unordered(out, (; column = ["a", "a", "b"], more = [1, 2, 3], more_right = [1.5, 1.5, 3.0]))
    @test nonmissingtype(eltype(out["more"])) == Int32
    @test nonmissingtype(eltype(out["more_right"])) == Float64
    @test select(out, col("column") |> to_physical)["column"] |> collect |> eltype <: Union{Missing, UInt32}
end

# py-polars: operations/test_join.py::test_sorted_merge_joins
# There is no `set_sorted`; `sort` sets the same flag.
@testset "sorted merge joins agree with hash joins" begin
    keys_a = [mod(7i + 3, 15) for i in 1:30]
    keys_b = [mod(11i + 5, 15) for i in 1:15]
    for reverse in (false, true)
        a = with_row_index(sort(DataFrame((; a = keys_a)), col("a"); rev = reverse), "row_a")
        b = with_row_index(sort(DataFrame((; a = keys_b)), col("a"); rev = reverse), "row_b")
        # the same rows, in an order that leaves no sorted flag
        shuffle_rows(df, k) = sort(df, col(k) * 7 % 31)
        for T in (Int64, String, Float64), join_f in (leftjoin, innerjoin)
            conv(df) = with_columns(df, cast(col("a"), T))
            hashed = join_f(conv(shuffle_rows(a, "row_a")), conv(shuffle_rows(b, "row_b")), "a")
            flagged(df) = sort(conv(df), col("a"); rev = reverse)
            merged = join_f(flagged(a), flagged(b), "a")
            @test isequal(_jt_sorted(hashed), _jt_sorted(merged))
        end
    end
end

# py-polars: operations/test_join.py::test_join_negative_integers
@testset "innerjoin on negative integers" begin
    for T in (Int8, Int16, Int32, Int64)
        out = innerjoin(
            DataFrame((; a = T[-1, -6, -3, 0])),
            DataFrame((; a = T[-6, -1, -4, -2, 0], b = T[-6, -1, -4, -2, 0])), "a",
        )
        @test _jt_same_unordered(out, (; a = T[-6, -1, 0], b = T[-6, -1, 0]))
        @test nonmissingtype(eltype(out["a"])) == T
    end
end

# py-polars: operations/test_join.py::test_deprecated, ::test_deprecated_parameter_join_nulls
@testset "join with maintain_order, and nulls_equal on itself" begin
    df, other = DataFrame((; a = [1, 2], b = [3, 4])), DataFrame((; a = [1, 2], c = [3, 4]))
    expected = (; a = [1, 2], b = [3, 4], c = [3, 4])
    @test _jt_same(innerjoin(df, other, "a"; maintain_order = :left), expected)
    @test _jt_same(collect(innerjoin(lazy(df), lazy(other), "a"; maintain_order = :left)), expected)
    n = DataFrame((; a = [1, missing]))
    @test _jt_same_unordered(innerjoin(n, n, "a"; nulls_equal = true), (; a = [1, missing]))
end

# py-polars: operations/test_join.py::test_join_on_expressions, ::test_join_panic_on_binary_expr_5915
@testset "join on expressions" begin
    a, b = DataFrame((; a = [1, 2, 3])), DataFrame((; b = [1, 4, 9, 9, 0]))
    out = innerjoin(a, b, cast(col("a")^2, Int64), col("b"))
    @test _jt_same_unordered(out, (; a = [1, 2, 3, 3], b = [1, 4, 9, 9]))
    out = collect(innerjoin(lazy(a), lazy(b), [cast(col("a") + 1, Int64)], [col("b")]))
    @test _jt_same(out, (; a = [3], b = [4]))
end

# py-polars: operations/test_join.py::test_join_lazy_frame_on_expression
@testset "join on a coalesce expression with a projection" begin
    df = DataFrame((; a = [0, 1], b = [2, 3]))
    on = coalesce(col("b"), col("a"))
    lazy_out = collect(select(innerjoin(lazy(df), lazy(df), on, col("a")), col("a")))
    eager_out = select(innerjoin(df, df, on, col("a")), col("a"))
    @test size(lazy_out) == size(eager_out) == (0, 1)
end

# py-polars: operations/test_join.py::test_right_join_schema_maintained_22516
@testset "len of a right join" begin
    l, r = DataFrame((; number = [1])), DataFrame((; invoice_number = [1]))
    eager = select(rightjoin(l, r, "number", "invoice_number"), len())
    lazy_out = collect(select(rightjoin(lazy(l), lazy(r), "number", "invoice_number"), len()))
    @test only(collect(eager[1])) == only(collect(lazy_out[1])) == 1
end

# py-polars: operations/test_join.py::test_join, ::test_join_only_left_or_right_on
@testset "inner, left and full join on strings" begin
    l = DataFrame((; a = ["a", "b", "a", "z"], b = [1, 2, 3, 4], c = [6, 5, 4, 3]))
    r = DataFrame((; a = ["b", "c", "b", "a"], k = [0, 3, 9, 6], c = [1, 0, 2, 1]))

    j = sort(innerjoin(l, r, "a"; maintain_order = :left_right), col("a"))
    @test collect(j["b"]) == [1, 3, 2, 2]
    j = sort(leftjoin(l, r, "a"; maintain_order = :left_right), col("a"))
    @test count(ismissing, collect(j["c_right"])) == 1
    @test collect(j["b"]) == [1, 3, 2, 2, 4]
    j = sort(outerjoin(l, r, "a"), col("a"))
    for c in ("a", "b", "c", "k", "c_right")
        @test count(ismissing, collect(j[c])) == 1
    end

    # keys are mandatory, on both sides
    @test_throws MethodError innerjoin(l, r)

    a = DataFrame((; a = [1, 2, 1, 1], b = ["a", "b", "c", "c"]))
    b = DataFrame((; foo = [1, 1, 1], bar = ["a", "c", "c"], ham = ["let", "var", "const"]))
    @test size(innerjoin(a, b, ["a", "b"], ["foo", "bar"])) == (5, 3)
    eager = innerjoin(a, b, "a", "foo")
    lazy_out = collect(innerjoin(lazy(a), lazy(b), "a", "foo"))
    cols = [col("a"), col("b"), col("bar"), col("ham")]
    @test size(eager) == size(lazy_out) == (9, 4)
    @test isequal(_jt_cols(sort(eager, cols)), _jt_cols(sort(lazy_out, cols)))
    @test_throws PolarsError innerjoin(a, b, ["a", "b"], ["foo"])
end

# py-polars: operations/test_join.py::test_joins_dispatch
@testset "joins on date and datetime keys" begin
    dfa = select(
        DataFrame(
            (;
                a = ["a", "b", "c", "a"], b = [1, 2, 3, 1],
                date = ["2021-01-01", "2021-01-02", "2021-01-03", "2021-01-01"],
                datetime = [13241324, 12341256, 12341234, 13241324],
            )
        ),
        col("a"), col("b"), Strings.to_date(col("date"); format = "%Y-%m-%d"),
        cast(col("datetime"), DateTime),
    )
    keysets = (
        ["a", "b", "date", "datetime"], ["date", "datetime"], ["date", "datetime", "a"],
        ["date", "a"], ["a", "datetime"], ["date"],
    )
    for join_f in (leftjoin, innerjoin, outerjoin), on in keysets
        # rows 1 and 4 are duplicates of each other, the other two are unique
        @test size(join_f(dfa, dfa, on), 1) == 6
    end
end

# py-polars: operations/test_join.py::test_join_on_cast
@testset "join on a cast key" begin
    a = select(
        with_row_index(DataFrame((; a = [-5, -2, 3, 3, 9, 10]))), col("index"), cast(col("a"), Int32),
    )
    b = DataFrame((; a = [-2, -3, 3, 10]))
    expected = (; index = [1, 2, 3, 5], a = [-2, 3, 3, 10], a_right = [-2, 3, 3, 10])
    @test _jt_same_unordered(innerjoin(a, b, cast(col("a"), Int64)), expected)
    q = innerjoin(lazy(a), lazy(b), cast(col("a"), Int64); maintain_order = :left)
    @test _jt_same(collect(q), expected)
end

# py-polars: operations/test_join.py::test_join_chunks_alignment_4720
@testset "leftjoin on the result of a cross join" begin
    df1 = DataFrame((; index1 = [0, 1], index2 = [10, 11]))
    df2 = DataFrame((; index3 = [100, 101]))
    df3 = DataFrame((; index1 = [0, 1], index2 = [10, 11], index3 = [100, 101]))
    expected = (; index1 = [0, 0, 1, 1], index2 = [10, 10, 11, 11], index3 = [100, 101, 100, 101])
    for on in (["index1", "index2", "index3"], ["index3", "index1", "index2"])
        @test _jt_same_unordered(leftjoin(crossjoin(df1, df2), df3, on), expected)
    end
end

# py-polars: operations/test_join.py::test_jit_sort_joins
# The pandas reference is a brute-force join. Sortedness flags can't be inspected.
@testset "joins with one sorted side" begin
    a_key = [mod(37i + 11, 100) for i in 0:199]
    b_key = [mod(53i + 7, 100) for i in 0:39]
    dfa = sort(DataFrame((; a = a_key, b = collect(0:199))), col("a"))
    dfb = DataFrame((; a = b_key, b = collect(0:39)))
    for (l, lk, r, rk) in ((dfa, a_key, dfb, b_key), (dfb, b_key, dfa, a_key)), how in (:left, :inner)
        rows = Tuple{Int, Int, Union{Missing, Int}}[]
        for (i, k) in enumerate(lk)
            hits = findall(==(k), rk)
            append!(rows, [(k, i - 1, j - 1) for j in hits])
            isempty(hits) && how === :left && push!(rows, (k, i - 1, missing))
        end
        join_f = how === :left ? leftjoin : innerjoin
        out = sort(join_f(l, r, "a"), [col("a"), col("b"), col("b_right")])
        sort!(rows; by = t -> (t[1], t[2], coalesce(t[3], -1)))
        @test isequal(collect(zip(collect(out["a"]), collect(out["b"]), collect(out["b_right"]))), rows)
    end
end

# py-polars: operations/test_join.py::test_semi_join_projection_pushdown_6423, ::test_semi_join_projection_pushdown_6455
@testset "semijoin with projection pushdown" begin
    df1 = lazy(DataFrame((; x = [1])))
    df2 = lazy(DataFrame((; y = [1], x = [1])))
    q = select(semijoin(semijoin(df1, df2, "x", "y"), df2, "x", "y"), col("x"))
    @test _jt_same(collect(q), (; x = [1]))

    df = lazy(
        DataFrame(
            (;
                id = [1, 1, 2],
                timestamp = [DateTime(2022, 12, 11), DateTime(2022, 12, 12), DateTime(2022, 1, 1)],
                value = [1, 2, 4],
            )
        )
    )
    latest = agg(group_by(df, "id"), max(col("timestamp")))
    out = collect(select(semijoin(df, latest, ["id", "timestamp"]), col("id"), col("value")))
    @test _jt_same_unordered(out, (; id = [1, 2], value = [2, 4]))
end

# py-polars: operations/test_join.py::test_join_frame_consistency
@testset "DataFrame and LazyFrame can't be joined with each other" begin
    df = DataFrame((; A = [1, 2, 3]))
    ldf = lazy(DataFrame((; A = [1, 2, 5])))
    @test_throws MethodError innerjoin(ldf, df, "A")
    @test_throws MethodError innerjoin(df, ldf, "A")
    @test_throws MethodError join_asof(ldf, df, "A")
    @test_throws MethodError join_asof(df, ldf, "A")
end

# py-polars: operations/test_join.py::test_join_concat_projection_pd_case_7071
@testset "concat of a join, then a projection" begin
    a = lazy(DataFrame((; id = [1, 2], value = [100, 200])))
    b = lazy(DataFrame((; id = [1, 3], value = [100, 300])))
    q = select(concat([innerjoin(a, b, ["id", "value"]), b]), col("id"))
    @test _jt_same(collect(q), (; id = [1, 1, 3]))
end

# py-polars: operations/test_join.py::test_join_sorted_fast_paths_null
@testset "joins of a sorted key with a key holding missing" begin
    a = sort(DataFrame((; x = [0, 1, 0])), col("x"))
    b = DataFrame((; x = [0, missing], y = [0, 1]))
    @test _jt_same_unordered(innerjoin(a, b, "x"), (; x = [0, 0], y = [0, 0]))
    @test _jt_same_unordered(leftjoin(a, b, "x"), (; x = [0, 0, 1], y = [0, 0, missing]))
    @test _jt_same(antijoin(a, b, "x"), (; x = [1]))
    @test _jt_same(semijoin(a, b, "x"), (; x = [0, 0]))
    @test _jt_same_unordered(
        outerjoin(a, b, "x"),
        (; x = [0, 0, 1, missing], x_right = [0, 0, missing, missing], y = [0, 0, missing, 1]),
    )
end

# py-polars: operations/test_join.py::test_full_outer_join_list_
@testset "full join with a list column" begin
    df1 = DataFrame((; id = [1], vals = [Float64[]]))
    df2 = DataFrame((; id = [2, 3], vals = [Float64[], [4.0]]))
    out = outerjoin(df1, df2, "id"; maintain_order = :right_left)
    @test _jt_same(
        out, (;
            id = [missing, missing, 1], vals = [missing, missing, Float64[]],
            id_right = [2, 3, missing], vals_right = [Float64[], [4.0], missing],
        )
    )
    @test nonmissingtype(eltype(out["vals"])) <: AbstractVector{Union{Missing, Float64}}
end

# py-polars: operations/test_join.py::test_join_validation
@testset "join validate" begin
    frame(ids, payload) = DataFrame((; id = ids, id_str = string.(ids), payload))
    short_unique = frame([1, 2, 3, 4], ["hello", "world", "rust", "polars"])
    short_duplicate = frame([1, 2, 3, 1], [2, 4, 6, 1])
    long_unique = frame([1, 2, 3, 4, 5], ["hello", "world", "rust", "polars", "meow"])
    long_duplicate = frame([1, 2, 3, 1, 5], [2, 4, 6, 1, 8])
    pairs = ((long_unique, long_duplicate), (long_unique, short_duplicate), (short_unique, long_duplicate))
    for key in ("id", "id_str"), join_f in (innerjoin, outerjoin, leftjoin), (u, d) in pairs
        run(a, b, validate) = size(join_f(a, b, key; validate), 1)
        n = run(u, d, :many_to_many)
        @test n > 0
        @test run(u, d, :one_to_many) == n
        @test run(d, u, :many_to_one) == run(d, u, :many_to_many)
        @test_throws PolarsError run(d, u, :one_to_many)
        @test_throws PolarsError run(u, d, :one_to_one)
        @test_throws PolarsError run(d, u, :one_to_one)
        @test_throws PolarsError run(u, d, :many_to_one)
    end
end

# py-polars: operations/test_join.py::test_join_validation_many_keys
@testset "join validate with several keys" begin
    unique_df = DataFrame((; val1 = [11, 12, 13, 14], val2 = [1, 2, 3, 4]))
    dup = DataFrame((; val1 = [11, 11, 12, 13, 14], val2 = [1, 1, 2, 3, 4]))
    on = ["val1", "val2"]
    for join_f in (innerjoin, leftjoin, outerjoin)
        for validate in (:many_to_many, :many_to_one, :one_to_one, :one_to_many)
            @test size(join_f(unique_df, unique_df, on; validate), 1) == 4
        end
        for validate in (:one_to_one, :one_to_many)
            @test_throws PolarsError join_f(dup, unique_df, on; validate)
        end
        for validate in (:many_to_one, :one_to_one)
            @test_throws PolarsError join_f(unique_df, dup, on; validate)
        end
    end
end

# py-polars: operations/test_join.py::test_full_outer_join_bool
@testset "full join on a Bool key" begin
    df1 = DataFrame((; id = [true, false], val = [1, 2]))
    df2 = DataFrame((; id = [true, false], val = [0, -1]))
    @test _jt_same(
        outerjoin(df1, df2, "id"; maintain_order = :right),
        (; id = [true, false], val = [1, 2], id_right = [true, false], val_right = [0, -1]),
    )
end

# py-polars: operations/test_join.py::test_full_outer_join_coalesce_different_names_13450
@testset "coalescing full join with differently named keys" begin
    df1 = DataFrame((; L1 = ["a", "b", "c"], L3 = ["b", "c", "d"], L2 = [1, 2, 3]))
    df2 = DataFrame((; L3 = ["a", "c", "d"], R2 = [7, 8, 9]))
    @test _jt_same_unordered(
        outerjoin(df1, df2, "L1", "L3"; coalesce = :coalesce_columns),
        (;
            L1 = ["a", "c", "d", "b"], L3 = ["b", "d", missing, "c"],
            L2 = [1, 3, missing, 2], R2 = [7, 8, 9, missing],
        ),
    )
end

# py-polars: operations/test_join.py::test_join_on_wildcard_error, ::test_join_on_nth_error
@testset "join keys can't be a multi-column selection" begin
    df, df2 = DataFrame((; x = [1])), DataFrame((; x = [1], y = [2]))
    @test_throws PolarsError innerjoin(df, df2, col("*"))
    @test_throws PolarsError innerjoin(df, df2, nth(1))
end

# py-polars: operations/test_join.py::test_join_results_in_duplicate_names,
#   ::test_join_duplicate_suffixed_columns_from_join_key_column_21048
@testset "a join that would give duplicate names raises" begin
    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6], c = [1, 2, 3], c_right = [1, 2, 3]))
    f(x) = leftjoin(x, x, ["a", "b"])
    @test_throws PolarsError collect_schema(f(lazy(df)))
    @test_throws PolarsError collect(f(lazy(df)))
    @test_throws PolarsError f(df)

    df = DataFrame((; a = [1], b = [1], b_right = [1]))
    g(x) = innerjoin(x, x, "a")
    @test_throws PolarsError collect_schema(g(lazy(df)))
    @test_throws PolarsError collect(g(lazy(df)))
    @test_throws PolarsError g(df)
end

# py-polars: operations/test_join.py::test_join_projection_invalid_name_contains_suffix_15243
@testset "a suffixed name that doesn't exist raises" begin
    a = lazy(DataFrame((; a = [1, 2, 3])))
    b = lazy(DataFrame((; a = [1, 2, 3], b = [4, 5, 6])))
    q = select(innerjoin(a, b, "a"), filter(col("b"), col("b") == col("foo_right")))
    @test_throws PolarsError collect(q)
end

# py-polars: operations/test_join.py::test_join_list_non_numeric
@testset "group_by on a list of strings" begin
    df = DataFrame((; lists = [["a", "b", "c"], ["a", "c", "b"], ["a", "c", "b"], ["a", "c", "d"]]))
    out = collect(agg(group_by(lazy(df), "lists"; maintain_order = true), alias(len(), "count")))
    @test _jt_same(out, (; lists = [["a", "b", "c"], ["a", "c", "b"], ["a", "c", "d"]], count = [1, 2, 1]))
end

# py-polars: operations/test_join.py::test_join_4_columns_with_validity
@testset "join on four columns with missing values" begin
    a = with_columns(
        DataFrame((; a = [i % 6 == 0 ? missing : i for i in 0:137])),
        alias(col("a"), "b"), alias(col("a"), "c"), alias(col("a"), "d"),
    )
    on = ["a", "b", "c", "d"]
    @test size(innerjoin(a, a, on; nulls_equal = true)) == (644, 4)
    @test size(innerjoin(a, a, on; nulls_equal = false)) == (115, 4)
end

# py-polars: operations/test_join.py::test_cross_join
@testset "cross join of more than 100 rows" begin
    one = DataFrame((; col1 = ["a"], col2 = ["d"]))
    out = crossjoin(DataFrame((; frame2 = collect(0:99))), one)
    bigger = crossjoin(DataFrame((; frame2 = collect(0:100))), one; maintain_order = :left_right)
    @test isequal(_jt_cols(slice(bigger, 0, 100)), _jt_cols(out))
    @test collect(out["frame2"]) == 0:99
end

# py-polars: operations/test_join.py::test_cross_join_slice_pushdown
@testset "cross join with a slice of billions of rows" begin
    df = lazy(DataFrame((; x = UInt16[i % 2^15 for i in 0:(2^16 - 2)])))
    q = crossjoin(df, df; maintain_order = :left_right, suffix = "_")
    @test _jt_same(collect(slice(q, -5, 10)), (; x = fill(0x7ffe, 5), x_ = UInt16.(32762:32766)))
    @test _jt_same(collect(slice(q, 2, 10)), (; x = zeros(UInt16, 10), x_ = UInt16.(2:11)))
end

# py-polars: operations/test_join.py::test_join_coalesce
@testset "join coalesce and the lazy schema" begin
    a = lazy(DataFrame((; a = [1, 2], b = [1, 2])))
    b = lazy(DataFrame((; a = [1, 2, 1, 2], b = [5, 7, 8, 9], c = [1, 2, 1, 2])))
    for (on, coalesce, expected) in (
            ("a", :keep_columns, ["a", "b", "a_right", "b_right", "c"]),
            (["a", "b"], :keep_columns, ["a", "b", "a_right", "b_right", "c"]),
            (["a", "b"], :coalesce_columns, ["a", "b", "c"]),
        )
        q = innerjoin(a, b, on; coalesce)
        @test names(collect(q)) == expected
        @test collect(Symbol, collect_schema(q).names) == Symbol.(expected)
    end
end

# py-polars: operations/test_join.py::test_join_empties
@testset "joins of empty frames" begin
    df1 = DataFrame((; col1 = Missing[], col2 = Missing[], col3 = Missing[]))
    df2 = DataFrame((; col2 = Missing[], col4 = Missing[], col5 = Missing[]))
    for join_f in (leftjoin, innerjoin, outerjoin)
        @test size(join_f(df1, df2, "col2"), 1) == 0
    end
end

# py-polars: operations/test_join.py::test_join_raise_on_redundant_keys,
#   ::test_join_raise_on_repeated_expression_key_names
@testset "the same key name twice raises" begin
    left = DataFrame((; a = [1, 2, 3], b = [3, 4, 5], c = [5, 6, 7]))
    right = DataFrame((; a = [2, 3, 4], c = [4, 5, 6]))
    @test_throws PolarsError outerjoin(left, right, ["a", "a"]; coalesce = :coalesce_columns)
    for coalesce in (:keep_columns, :coalesce_columns)
        @test_throws PolarsError outerjoin(left, right, [col("a"), col("a") % 2]; coalesce)
    end
end

# py-polars: operations/test_join.py::test_join_lit_panic_11410, ::test_join_empty_literal_17027
@testset "join on literal keys" begin
    df = lazy(DataFrame((; date = [1, 2, 3], symbol = [4, 5, 6])))
    dates = unique(select(df, col("date")); maintain_order = true)
    symbols = unique(select(df, col("symbol")); maintain_order = true)
    q = innerjoin(symbols, dates, lit(1), lit(1); maintain_order = :left_right)
    @test _jt_same(collect(q), (; symbol = repeat([4, 5, 6]; inner = 3), date = repeat([1, 2, 3], 3)))

    df1, df2 = DataFrame((; a = [1])), DataFrame((; a = Int64[]))
    @test size(leftjoin(df1, df2, lit(0)), 1) == 1
    @test size(innerjoin(df1, df2, lit(0)), 1) == 0
    @test size(collect(innerjoin(lazy(df1), lazy(df2), lit(0)); engine = :streaming), 1) == 0
    @test size(collect(leftjoin(lazy(df1), lazy(df2), lit(0)); engine = :streaming), 1) == 1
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

# py-polars: operations/test_join.py::test_join_coalesce_not_supported_warning
@testset "coalesce is turned off for computed keys" begin
    lf = lazy(DataFrame((; a = [1, 2, 3], b = [3, 4, 5])))
    q = innerjoin(lf, lf, [col("a") * 2], [col("a") * 2]; coalesce = :coalesce_columns)
    @test _jt_same_unordered(
        collect(q), (; a = [1, 2, 3], b = [3, 4, 5], a_right = [1, 2, 3], b_right = [3, 4, 5]),
    )
end

# py-polars: operations/test_join.py::test_left_join_slice_pushdown_19405
# There is no `set_sorted`, so only the unflagged case.
@testset "head of a left join keeping the left order" begin
    l = lazy(DataFrame((; k = [1, 2, 3, 4, 0])))
    r = lazy(DataFrame((; k = [1, 1, 1, 1, 0])))
    q = head(leftjoin(l, r, "k"; maintain_order = :left_right), 5)
    @test _jt_same(collect(q), (; k = [1, 1, 1, 1, 2]))
end

# py-polars: operations/test_join.py::test_join_key_type_coercion_19597
@testset "Float64 and Int64 keys don't match" begin
    l = lazy(DataFrame((; a = [1.0, 2.0, 3.0])))
    r = lazy(DataFrame((; a = [1, 2, 3])))
    @test_throws PolarsError collect_schema(innerjoin(l, r, col("a"), col("a")))
    @test_throws PolarsError collect_schema(innerjoin(l, r, col("a") * 2, col("a") * 2))
end

# py-polars: operations/test_join.py::test_array_explode_join_19763
@testset "join on an exploded array" begin
    q = select(
        lazy(DataFrame((; k = [[1], [2]]))), alias(flatten(Lists.to_array(col("k"), 1)), "k"),
    )
    out = collect(innerjoin(q, lazy(DataFrame((; k = [1, 2]))), "k"))
    @test _jt_same_unordered(out, (; k = [1, 2]))
end

# py-polars: operations/test_join.py::test_join_full_19814
@testset "coalescing full join with an all-missing categorical" begin
    a = select(
        lazy(DataFrame((; a = [1], c = Union{Missing, String}[missing]))), col("a"), cast_categorical(col("c")),
    )
    b = lazy(DataFrame((; a = [1, 3, 4])))
    out = collect(outerjoin(a, b, "a"; coalesce = :coalesce_columns))
    @test _jt_same_unordered(out, (; a = [1, 3, 4], c = fill(missing, 3)))
    @test nonmissingtype(eltype(out["c"])) <: AbstractString
end

# py-polars: operations/test_join.py::test_join_preserve_order_inner
@testset "inner join maintain_order" begin
    left = lazy(DataFrame((; a = [missing, 2, 1, 1, 5])))
    right = lazy(DataFrame((; a = [1, 1, missing, 2], b = [6, 7, 8, 9])))
    a(mo) = collect(collect(innerjoin(left, right, "a"; maintain_order = mo))["a"])
    @test a(:left) == [2, 1, 1, 1, 1]
    @test a(:right) == [1, 1, 1, 1, 2]
    @test a(:left_right) == [2, 1, 1, 1, 1]
    @test a(:right_left) == [1, 1, 1, 1, 2]
end

# py-polars: operations/test_join.py::test_join_preserve_order_left
@testset "left and right join maintain_order" begin
    left = lazy(DataFrame((; a = [missing, 2, 1, 1, 5])))
    right = lazy(DataFrame((; a = [1, missing, 2, 6], b = [6, 7, 8, 9])))
    a(join_f, mo) = collect(collect(join_f(left, right, "a"; maintain_order = mo))["a"])
    for mo in (:none, :left, :left_right)
        @test isequal(a(leftjoin, mo), [missing, 2, 1, 1, 5])
    end
    for mo in (:right, :right_left)
        @test isequal(a(leftjoin, mo), [1, 1, 2, missing, 5])
    end
    @test isequal(a(rightjoin, :left), [2, 1, 1, missing, 6])
    @test isequal(a(rightjoin, :right), [1, 1, missing, 2, 6])
end

# py-polars: operations/test_join.py::test_join_preserve_order_full
@testset "full join maintain_order" begin
    left = lazy(DataFrame((; a = [missing, 2, 1, 1, 5])))
    right = lazy(DataFrame((; a = [1, missing, 2, 6], b = [6, 7, 8, 9])))
    a(mo, c = "a") = collect(collect(outerjoin(left, right, "a"; maintain_order = mo))[c])
    @test isequal(a(:left)[1:5], [missing, 2, 1, 1, 5])
    @test isequal(a(:right)[1:5], [1, 1, missing, 2, missing])
    @test isequal(a(:left_right, "a_right"), [missing, 2, 1, 1, missing, missing, 6])
    @test isequal(a(:right_left), [1, 1, missing, 2, missing, missing, 5])
end

# py-polars: operations/test_join.py::test_join_numeric_key_upcast_15338
# join_where is written as a filtered cross join. UInt128 columns can't be built.
@testset "numeric join keys are upcast" begin
    # Int128 columns only come from a file whose values don't fit an Int64
    path = joinpath(mktempdir(), "i128.csv")
    write(path, "a\n99999999999999999999\n1\n1\n3\n")
    i128 = slice(read_csv(path), 1, 3)
    frame(T, v) = T === Int128 ? (length(v) == 3 ? i128 : head(i128, 1)) : DataFrame((; a = T.(v)))
    dtypes = (
        (Int128, Int128, (Int64, Int32, Int16, Int8)), (Int128, UInt64, (Int128, Int64, Int32, Int16, Int8)),
        (Int128, UInt32, (Int128,)), (Int128, UInt16, (Int128,)), (Int128, UInt8, (Int128,)),
        (Int64, Int64, (Int32, Int16, Int8)), (Int64, UInt32, (Int64, Int32, Int16, Int8)),
        (Int64, UInt16, (Int64,)), (Int64, UInt8, (Int64,)),
        (Int32, Int32, (Int16, Int8)), (Int32, UInt16, (Int32, Int16, Int8)), (Int32, UInt8, (Int32,)),
        (Int16, Int16, (Int8,)), (Int16, UInt8, (Int16, Int8)),
        (UInt64, UInt64, (UInt32, UInt16, UInt8)), (UInt32, UInt32, (UInt16, UInt8)),
        (UInt16, UInt16, (UInt8,)), (Float64, Float64, (Float32,)), (Float32, Float32, (Float16,)),
    )
    elt(df, c) = nonmissingtype(eltype(df[c]))
    ab = (; a = [1, 1, 3], b = ["A", "A", missing])
    for (super, l, rs) in dtypes, r0 in rs, swap in (false, true)
        ltype, rtype = swap ? (r0, l) : (l, r0)
        left = lazy(frame(ltype, [1, 1, 3]))
        right = with_columns(lazy(frame(rtype, [1])), alias(lit("A"), "b"))

        out = collect(leftjoin(left, right, "a"))
        @test _jt_same_unordered(out, ab) && elt(out, "a") == ltype
        out = collect(drop(leftjoin(left, right, "a"; coalesce = :keep_columns), "a_right"))
        @test _jt_same_unordered(out, ab) && elt(out, "a") == ltype
        out = collect(outerjoin(left, right, "a"))
        @test _jt_same_unordered(out, (; a = [1, 1, 3], a_right = [1, 1, missing], b = ab.b))
        @test (elt(out, "a"), elt(out, "a_right")) == (ltype, rtype)
        out = collect(outerjoin(left, right, "a"; coalesce = :coalesce_columns))
        @test _jt_same_unordered(out, ab) && elt(out, "a") == super
        out = collect(semijoin(left, right, "a"))
        @test _jt_same(out, (; a = [1, 1])) && elt(out, "a") == ltype
        out = collect(filter(crossjoin(left, right), col("a") == col("a_right")))
        @test _jt_same(out, (; a = [1, 1], a_right = [1, 1], b = ["A", "A"]))
        @test (elt(out, "a"), elt(out, "a_right")) == (ltype, rtype)
    end
end

# py-polars: operations/test_join.py::test_join_numeric_key_upcast_forbid_float_int
@testset "Float64 and Int128 keys don't match" begin
    path = joinpath(mktempdir(), "i128.csv")
    write(path, "a\n99999999999999999999\n1\n2\n")
    left = lazy(DataFrame((; a = [1.0, 0.0])))
    right = lazy(slice(read_csv(path), 1, 2))
    # outside a join, the two types can be compared
    both = concat([left, rename(right, "a" => "a_right")]; how = :horizontal)
    @test collect(collect(select(both, col("a") == col("a_right")))[1]) == [true, false]
    @test_throws PolarsError collect(leftjoin(left, right, "a"))
end

# py-polars: operations/test_join.py::test_join_numeric_key_upcast_order
@testset "a key expression is evaluated before it is upcast" begin
    left = lazy(DataFrame((; a = Int8[1])))
    right = with_columns(lazy(DataFrame((; a = [1, 128, -128]))), alias(lit("A"), "b"))
    # Int8 arithmetic overflows to -128. A plain `127` would be an Int64 literal.
    key = col("a") + Int8(127)
    out = collect(innerjoin(left, right, key, col("a")))
    @test _jt_same(out, (; a = [1], a_right = [-128], b = ["A"]))
    @test nonmissingtype(eltype(out["a"])) == Int8
    @test nonmissingtype(eltype(out["a_right"])) == Int64
    out = collect(filter(crossjoin(left, right), key == col("a_right")))
    @test _jt_same(out, (; a = [1], a_right = [-128], b = ["A"]))
    out = collect(outerjoin(left, right, key, col("a")))
    @test _jt_same_unordered(
        out, (; a = [1, missing, missing], a_right = [-128, 1, 128], b = ["A", "A", "A"]),
    )
end

# py-polars: operations/test_join.py::test_no_collapse_join_when_maintain_order_20725
@testset "filtered cross joins keep their order" begin
    df1 = lazy(DataFrame((; Fraction_1 = [0, 25, 50, 75, 100])))
    df2 = lazy(DataFrame((; Fraction_2 = [0, 1])))
    df3 = lazy(DataFrame((; Fraction_3 = [0, 1])))
    ldf = crossjoin(crossjoin(df1, df2; maintain_order = :left_right), df3; maintain_order = :left_right)
    pred = col("Fraction_1") == 100
    lazy_out = collect(filter(ldf, pred))
    @test isequal(_jt_cols(lazy_out), _jt_cols(filter(collect(ldf), pred)))
    @test _jt_same(lazy_out, (; Fraction_1 = fill(100, 4), Fraction_2 = [0, 0, 1, 1], Fraction_3 = [0, 1, 0, 1]))
end

# py-polars: operations/test_join.py::test_join_where_predicate_type_coercion_21009
# join_where is written as a filtered cross join, here and below.
@testset "filtered cross join with an equality becomes an inner join" begin
    l = lazy(DataFrame((; left_match = ["A", "B", "C", "D", "E", "F"], left_date_start = 0:5 |> collect)))
    r = lazy(DataFrame((; right_match = ["D", "E", "F", "G", "H", "I"], right_date = 0:5 |> collect)))
    date = col("right_date") >= col("left_date_start")
    q1 = filter(filter(crossjoin(l, r), col("left_match") == col("right_match")), date)
    q2 = filter(filter(crossjoin(l, r), all_horizontal(col("left_match") == col("right_match"))), date)
    for q in (q1, q2)
        @test occursin("INNER JOIN", explain(q))
    end
    @test isequal(_jt_sorted(collect(q1)), _jt_sorted(collect(q2)))
end

# py-polars: operations/test_join.py::test_join_right_predicate_pushdown_21142
@testset "filters above a right join" begin
    l = lazy(DataFrame((; key = [1, 2, 4], values = ["a", "b", "c"])))
    r = lazy(DataFrame((; key = [1, 2, 3], values = ["d", "e", "f"])))
    j = rightjoin(l, r, "key")
    q = filter(j, is_null(col("values")))
    @test _jt_same(collect(q), (; values = [missing], key = [3], values_right = ["f"]))
    q = filter(j, is_null(col("values_right")))
    plan = explain(q)
    @test first(findfirst("FILTER", plan)) > first(findfirst("RIGHT PLAN ON", plan))
    @test _jt_same(collect(q), (; values = String[], key = Int[], values_right = String[]))
end

# py-polars: operations/test_join.py::test_join_where_nested_expr_21066, ::test_join_where_nested_boolean,
#   ::test_join_where_dtype_upcast, ::test_join_where_valid_dtype_upcast_same_side,
#   ::test_join_where_invalid_dtype_upcast_different_side, ::test_join_where_literals,
#   ::test_join_where_categorical_string_compare
@testset "filtered cross join predicates" begin
    cross(a, b, pred) = filter(crossjoin(a, b), pred)

    q = cross(lazy(DataFrame((; a = [1, 2]))), lazy(DataFrame((; a = [1]))), col("a") == col("a_right") + 1)
    @test _jt_same(collect(q), (; a = [2], a_right = [1]))

    df1 = DataFrame((; a = [1, 9, 22], b = [6, 4, 50]))
    out = cross(df1, DataFrame((; c = [1])), cast(col("a") < col("b"), Int32) < col("c"))
    @test _jt_same(out, (; a = [9], b = [4], c = [1]))

    df1 = DataFrame((; a = Int8[1, 9, 22], b = [6, 4, 50]))
    out = cross(df1, DataFrame((; c = [10])), col("a") + (col("b") > 0) < col("c"))
    @test _jt_same(out, (; a = [1], b = [6], c = [10]))
    @test nonmissingtype(eltype(out["a"])) == Int8

    df1 = DataFrame((; a = Float32[1, 9, 22], b = [6, 4, 50]))
    df2 = DataFrame((; c = [10, 1, 5]))
    out = cross(df1, df2, cast(col("a") < col("b"), Int32) + 3 < col("c"))
    @test _jt_same_unordered(
        out, (; a = Float32[1, 1, 9, 9, 22, 22], b = [6, 6, 4, 4, 50, 50], c = [5, 10, 5, 10, 5, 10]),
    )

    df1 = DataFrame((; a = Float32[1, 9, 22], b = [6.0, 4.0, 50.0]))
    out = cross(df1, df2, cast(col("a"), UInt8) >= col("c"))
    out = cross(df1, df2, cast(cast(col("a"), UInt8) >= col("c"), Int32) + 3 < 4)
    @test _jt_same_unordered(out, (; a = Float32[1, 1, 9], b = [6.0, 6.0, 4.0], c = [5, 10, 10]))

    for T in (Int32, Float32)
        out = cross(DataFrame((; a = T[0, 1])), DataFrame((; b = T[1, 2])), col("a") + col("b") < 2)
        @test _jt_same(out, (; a = T[0], b = T[1]))
        @test (nonmissingtype(eltype(out["a"])), nonmissingtype(eltype(out["b"]))) == (T, T)
    end

    df1 = select(DataFrame((; a = ["a", "a", "b", "c"])), cast_categorical(col("a")))
    out = cross(df1, DataFrame((; b = [1, 6, 4])), is_in(col("a"), ["a", "b"]) & (col("b") < 5))
    @test _jt_same_unordered(out, (; a = ["a", "a", "a", "a", "b", "b"], b = [1, 1, 4, 4, 1, 4]))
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
    @test _jt_same_unordered(select(collect(q), col("d")), (; d = [missing, missing, 7, 8, 8, 8]))
    # Upstream selects in the lazy query. Here the projection drops the left `c`, after which the
    # filter's `c_right` no longer exists: "not found". The build lacks the `iejoin` feature, so
    # these inequalities are planned as a nested loop join, where py-polars uses an IEJoin.
    @test_broken _jt_same_unordered(collect(select(q, col("d"))), (; d = [missing, missing, 7, 8, 8, 8]))
    @test_broken only(collect(collect(select(q, len()))[1])) == 6
end

# py-polars: operations/test_join.py::test_join_on_nested
@testset "join on nested keys" begin
    cases = (
        ([(x = 1,), (x = 2,), (x = 3,), (x = 4,)], identity),
        ([[1], [2, 2], [3, 3, 3], [4, 4, 4, 4]], identity),
        # an Array column can't be read into Julia, so its values aren't compared
        ([[1, 1], [2, 2], [3, 3], [4, 4]], e -> Lists.to_array(e, 2)),
    )
    for (data, key) in cases
        is_array = key !== identity
        frame(a, rest) = with_columns(DataFrame(merge((; a), rest)), key(col("a")))
        lhs = frame(data[1:3], (; b = [1, 2, 3]))
        rhs = frame([data[4], data[2]], (; c = [4, 2]))
        check(df, expected) = is_array ?
            _jt_same(drop(df, filter(startswith("a"), names(df))), Base.structdiff(expected, NamedTuple{(:a, :a_right)})) :
            _jt_same(df, expected)

        @test check(leftjoin(lhs, rhs, "a"; maintain_order = :left), (; a = data[1:3], b = [1, 2, 3], c = [missing, 2, missing]))
        @test check(rightjoin(lhs, rhs, "a"; maintain_order = :right), (; b = [missing, 2], a = [data[4], data[2]], c = [4, 2]))
        @test check(innerjoin(lhs, rhs, "a"), (; a = [data[2]], b = [2], c = [2]))
        @test check(
            outerjoin(lhs, rhs, "a"; maintain_order = :left_right),
            (;
                a = [data[1:3]; missing], b = [1, 2, 3, missing],
                a_right = [missing, data[2], missing, data[4]], c = [missing, 2, missing, 4],
            ),
        )
        @test check(semijoin(lhs, rhs, "a"), (; a = [data[2]], b = [2]))
        @test check(antijoin(lhs, rhs, "a"; maintain_order = :left), (; a = [data[1], data[3]], b = [1, 3]))
        @test check(
            crossjoin(lhs, rhs; maintain_order = :left_right),
            (;
                a = data[[1, 1, 2, 2, 3, 3]], b = [1, 1, 2, 2, 3, 3],
                a_right = data[[4, 2, 4, 2, 4, 2]], c = [4, 2, 4, 2, 4, 2],
            ),
        )
    end
end

# py-polars: operations/test_join.py::test_empty_join_result_with_array_15474
@testset "empty join result with an array column" begin
    lhs = with_columns(DataFrame((; x = [1, 2], y = [[1, 2, 3], [4, 5, 6]])), Lists.to_array(col("y"), 3))
    out = innerjoin(lhs, DataFrame((; x = [0])), "x")
    @test size(out) == (0, 2)
    @test names(out) == ["x", "y"]
    # an Array column reads as Any
    @test names(select(out, flatten(col("y")))) == ["y"]
    @test nonmissingtype(eltype(select(out, flatten(col("y")))["y"])) == Int64
end

# py-polars: operations/test_join.py::test_select_len_after_semi_anti_join_21343
@testset "len after an anti join" begin
    lhs = lazy(DataFrame((; a = [1, 2, 3], b = [4, 5, 6])))
    q = select(antijoin(lhs, lazy(DataFrame((; a = [1, 2, 3]))), "a"), len())
    @test only(collect(collect(q)[1])) == 0
end

# py-polars: operations/test_join.py::test_multi_leftjoin_empty_right_21701
@testset "nested left joins with empty right frames" begin
    parent = lazy(DataFrame((; id = [1, 30, 80], parent_field1 = [3, 20, 17])))
    child = lazy(DataFrame((; id = Int32[], parent_id = Int32[], child_field1 = Int32[])))
    subchild = lazy(DataFrame((; child_id = Int32[], subchild_field1 = Int32[])))
    q = leftjoin(parent, leftjoin(child, subchild, col("id"), col("child_id")), col("id"), col("parent_id"))
    out = collect(select(q, col("id"), col("parent_field1")))
    @test _jt_same_unordered(out, _jt_cols(collect(parent)))
end

# py-polars: operations/test_join.py::test_join_null_equal
@testset "joins with nulls_equal" begin
    lhs = DataFrame((; x = [1, missing, missing], y = [1, 2, 3]))
    with_null = DataFrame((; x = [1, missing], z = [1, 2]))
    without_null = DataFrame((; x = [1, 3], z = [1, 3]))
    matched = (; x = [1, missing, missing], y = [1, 2, 3], z = [1, 2, 2])
    for order in (:none, :left_right, :right_left)
        check(df, e) = order === :none ? _jt_same_unordered(df, e) : _jt_same(df, e)
        opts = (; nulls_equal = true, maintain_order = order)
        @test check(innerjoin(lhs, with_null, "x"; opts...), matched)
        @test _jt_same(innerjoin(lhs, without_null, "x"; nulls_equal = true), (; x = [1], y = [1], z = [1]))
        @test check(leftjoin(lhs, with_null, "x"; opts...), matched)
        @test check(leftjoin(lhs, without_null, "x"; opts...), (; x = [1, missing, missing], y = [1, 2, 3], z = [1, missing, missing]))
        @test check(outerjoin(lhs, with_null, "x"; coalesce = :coalesce_columns, opts...), matched)
        expected = order === :left_right ?
            (; x = [1, missing, missing, missing], y = [1, 2, 3, missing], x_right = [1, missing, missing, 3], z = [1, missing, missing, 3]) :
            (; x = [1, missing, missing, missing], y = [1, missing, 2, 3], x_right = [1, 3, missing, missing], z = [1, 3, missing, missing])
        @test check(outerjoin(lhs, without_null, "x"; opts...), expected)
    end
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
    @test _jt_same_unordered(outerjoin(left, right, "x"), expected)
end

# py-polars: operations/test_join.py::test_empty_outer_join_22206, ::test_join_coalesce_22498
@testset "coalescing full join with an empty side" begin
    df = lazy(DataFrame((; a = [5, 6], b = [1, 2])))
    empty = lazy(DataFrame((; a = Int64[], b = Int64[])))
    for (l, r) in ((df, empty), (empty, df))
        out = collect(outerjoin(l, r, ["a", "b"]; coalesce = :coalesce_columns))
        @test _jt_same_unordered(out, (; a = [5, 6], b = [1, 2]))
    end
    q = outerjoin(lazy(DataFrame((; y = [2]))), lazy(DataFrame((; x = [1], y = [2]))), "y"; coalesce = :coalesce_columns)
    @test _jt_same(collect(q), (; y = [2], x = [1]))
end

# py-polars: operations/test_join.py::test_redundant_join_key_filter_inner_join_21710,
#   ::test_redundant_join_key_filter_partial_reduction_21710, ::test_redundant_join_key_filter_restores_schema_21710,
#   ::test_redundant_join_key_filter_respects_nulls_equal_21710
@testset "redundant inner join keys become filters" begin
    left = lazy(DataFrame((; a = [1, 2, 3, 4], b = [1, 2, 4, 4], payload = ["aa", "bb", "cc", "dd"])))
    right = lazy(DataFrame((; x = [1, 2, 4], value = [10, 20, 40])))
    q = innerjoin(left, right, [col("a"), col("b")], [col("x"), col("x")])
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") == col(\"b\")", "RIGHT PLAN ON: [col(\"x\")]"]
    @test _jt_same_unordered(collect(q), (; a = [1, 2, 4], b = [1, 2, 4], payload = ["aa", "bb", "dd"], value = [10, 20, 40]))

    left = lazy(DataFrame((; a = [1, 2, 3, 4], b = [9, 9, 8, 8], c = [1, 0, 4, 4])))
    right = lazy(DataFrame((; x = [1, 4], y = [9, 8], value = [10, 40])))
    q = innerjoin(left, right, [col("a"), col("b"), col("c")], [col("x"), col("y"), col("x")])
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"a\") == col(\"c\")",
        "RIGHT PLAN ON: [col(\"x\"), col(\"y\")]",
    ]
    @test _jt_same_unordered(collect(q), (; a = [1, 4], b = [9, 8], c = [1, 4], value = [10, 40]))

    left = lazy(DataFrame((; a = [1, 2, 3], payload = ["aa", "bb", "cc"])))
    right = lazy(DataFrame((; x = [1, 2, 3], y = [1, 0, 3], value = [10, 20, 30])))
    q = innerjoin(left, right, [col("a"), col("a")], [col("x"), col("y")])
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\")]", "RIGHT PLAN ON: [col(\"x\")]", "FILTER col(\"x\") == col(\"y\")"]
    @test _jt_same_unordered(collect(q), (; a = [1, 3], payload = ["aa", "cc"], value = [10, 30]))

    left = lazy(DataFrame((; a = [1, missing, 2], b = [1, missing, 3])))
    right = lazy(DataFrame((; x = [1, missing, 3], value = [10, 20, 30])))
    q = innerjoin(left, right, [col("a"), col("b")], [col("x"), col("x")]; nulls_equal = true)
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") ==v col(\"b\")", "RIGHT PLAN ON: [col(\"x\")]"]
    @test _jt_same_unordered(collect(q), (; a = [1, missing], b = [1, missing], value = [10, 20]))
end

# py-polars: operations/test_join.py::test_redundant_join_key_filter_does_not_filter_preserved_side_21710,
#   ::test_redundant_join_key_filter_does_not_filter_anti_join_21710
@testset "redundant keys of outer and anti joins are kept" begin
    left = lazy(DataFrame((; a = [1, 2, 3], b = [1, 0, 3])))
    right = lazy(DataFrame((; x = [1, 3], value = [10, 30])))
    for join_f in (leftjoin, outerjoin)
        q = join_f(left, right, [col("a"), col("b")], [col("x"), col("x")])
        @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "RIGHT PLAN ON: [col(\"x\"), col(\"x\")]"]
        out = collect(q)
        @test size(out, 1) == 3
        @test sort(collect(skipmissing(collect(out["value"])))) == [10, 30]
    end
    q = rightjoin(right, left, [col("x"), col("x")], [col("a"), col("b")])
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"x\"), col(\"x\")]", "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]"]
    @test size(collect(q), 1) == 3

    left = lazy(DataFrame((; a = [1, 2, 3, 4], b = [1, 2, 4, 4], payload = ["aa", "bb", "cc", "dd"])))
    q = antijoin(left, lazy(DataFrame((; x = [1, 2, 4]))), [col("a"), col("b")], [col("x"), col("x")])
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "RIGHT PLAN ON: [col(\"x\"), col(\"x\")]"]
    @test _jt_same(collect(q), (; a = [3], b = [4], payload = ["cc"]))
end

# py-polars: operations/test_join.py::test_redundant_join_key_filter_semi_join_duplicate_right_21710,
#   ::test_redundant_join_key_filter_semi_join_duplicate_left_21710,
#   ::test_redundant_join_key_filter_semi_join_nulls_equal_21710,
#   ::test_redundant_join_key_filter_semi_join_duplicate_left_nulls_equal_21710
@testset "redundant semi join keys become filters" begin
    left = lazy(DataFrame((; a = [1, 2, 3, 4], b = [1, 2, 4, 4], payload = ["aa", "bb", "cc", "dd"])))
    q = semijoin(left, lazy(DataFrame((; x = [1, 2, 4]))), [col("a"), col("b")], [col("x"), col("x")])
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") == col(\"b\")", "RIGHT PLAN ON: [col(\"x\")]"]
    @test _jt_same_unordered(collect(q), (; a = [1, 2, 4], b = [1, 2, 4], payload = ["aa", "bb", "dd"]))

    left = lazy(DataFrame((; a = [1, 2, 3, 4], payload = ["aa", "bb", "cc", "dd"])))
    right = lazy(DataFrame((; x = [1, 2, 4], y = [1, 0, 4])))
    q = semijoin(left, right, [col("a"), col("a")], [col("x"), col("y")])
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\")]", "RIGHT PLAN ON: [col(\"x\")]", "FILTER col(\"x\") == col(\"y\")"]
    @test _jt_same_unordered(collect(q), (; a = [1, 4], payload = ["aa", "dd"]))

    for (nulls_equal, op, expected) in ((false, "==", [1]), (true, "==v", [1, missing]))
        left = lazy(DataFrame((; a = [1, missing, 2], b = [1, missing, 3])))
        q = semijoin(left, lazy(DataFrame((; x = [1, missing, 3]))), [col("a"), col("b")], [col("x"), col("x")]; nulls_equal)
        @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") $op col(\"b\")", "RIGHT PLAN ON: [col(\"x\")]"]
        @test _jt_same_unordered(collect(q), (; a = expected, b = expected))

        left = lazy(DataFrame((; a = [1, missing, 2])))
        right = lazy(DataFrame((; x = [1, missing, 2], y = [1, missing, 3])))
        q = semijoin(left, right, [col("a"), col("a")], [col("x"), col("y")]; nulls_equal)
        @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\")]", "RIGHT PLAN ON: [col(\"x\")]", "FILTER col(\"x\") $op col(\"y\")"]
        @test _jt_same_unordered(collect(q), (; a = expected))
    end
end

_jt_lhs() = lazy(DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, 4, missing], c = ["a", "b", "c", "d", "e"])))
_jt_rhs() = lazy(DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, missing, 5], c = ["A", "B", "C", "D", "E"])))
# Every string of `parts` occurs in the line.
_jt_has(line, parts...) = all(p -> occursin(p, line), parts)

# py-polars: operations/test_join.py::test_join_filter_pushdown_inner_join
@testset "filter pushdown through an inner join" begin
    lhs, rhs = _jt_lhs(), _jt_rhs()
    lr = (; maintain_order = :left_right)
    j = innerjoin(lhs, rhs, ["a", "b"]; lr...)
    q = filter(j, col("b") <= 2)
    e = (; a = [1, 2], b = [1, 2], c = ["a", "b"], c_right = ["A", "B"])
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") <= 2",
        "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") <= 2",
    ]
    @test _jt_same(collect(q), e)

    q = filter(filter(j, col("b") <= 2), col("c") == "a", col("c_right") == "A")
    p = _jt_plan(q)
    @test p[1] == "LEFT PLAN ON: [col(\"a\"), col(\"b\")]" && p[3] == "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]"
    @test _jt_has(p[2], "col(\"c\") == \"a\"", "col(\"b\") <= 2")
    @test _jt_has(p[4], "col(\"c\") == \"A\"", "col(\"b\") <= 2")
    @test _jt_same(collect(q), (; a = [1], b = [1], c = ["a"], c_right = ["A"]))

    q = filter(innerjoin(lhs, rhs, ["a", "b"]; coalesce = :keep_columns, lr...), col("a_right") <= 2)
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"a\") <= 2",
        "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"a\") <= 2",
    ]
    @test _jt_same(collect(q), (; a = [1, 2], b = [1, 2], c = ["a", "b"], a_right = [1, 2], b_right = [1, 2], c_right = ["A", "B"]))

    two = [
        "LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") <= 2",
        "RIGHT PLAN ON: [col(\"b\")]", "FILTER col(\"b\") <= 2",
    ]
    q = filter(innerjoin(lhs, rhs, "a", "b"; lr...), col("a") <= 2)
    @test _jt_plan(q) == two
    @test _jt_same(collect(q), (; a = [1, 2], b = [1, 2], c = ["a", "b"], a_right = [1, 2], c_right = ["A", "B"]))
    q = filter(innerjoin(lhs, rhs, "a", "b"; coalesce = :keep_columns, lr...), col("a") <= 2)
    @test _jt_plan(q) == two
    @test _jt_same(collect(q), (; a = [1, 2], b = [1, 2], c = ["a", "b"], a_right = [1, 2], b_right = [1, 2], c_right = ["A", "B"]))

    # Int32 literals, as py-polars' own: they are cast to the Int64 of the other side's key
    q = filter(
        innerjoin(lhs, rhs, [col("a"), lit(Int32(1))], [lit(Int32(1)), col("b")]; coalesce = :keep_columns, lr...),
        col("a") == 1, col("b") >= 1, col("a_right") <= 1, col("b_right") >= 0,
    )
    p = _jt_plan(q)
    @test p[1] == "LEFT PLAN ON: [col(\"a\").cast(Int64), col(\"_POLARS_0\").cast(Int64)]"
    @test _jt_has(p[2], "col(\"a\") == 1", "col(\"b\") >= 1")
    @test p[3] == "RIGHT PLAN ON: [col(\"_POLARS_1\").cast(Int64), col(\"b\").cast(Int64)]"
    @test _jt_has(p[4], "col(\"b\") >= 0", "col(\"a\") <= 1")
    @test _jt_same(collect(q), (; a = [1], b = [1], c = ["a"], a_right = [1], b_right = [1], c_right = ["A"]))

    q = filter(innerjoin(lhs, rhs, ["a"]; lr...), col("b") == col("b_right"))
    @test _jt_plan(q) == ["FILTER col(\"b\") == col(\"b_right\")", "LEFT PLAN ON: [col(\"a\")]", "RIGHT PLAN ON: [col(\"a\")]"]
    @test _jt_same(collect(q), (; a = [1, 2, 3], b = [1, 2, 3], c = ["a", "b", "c"], b_right = [1, 2, 3], c_right = ["A", "B", "C"]))

    x = lazy(DataFrame((; x = [1, 2, 3])))
    y = lazy(DataFrame((; x = [1, 2, 3])))
    q = filter(innerjoin(x, y, "x"; coalesce = :keep_columns), col("x") == 2, col("x_right") == 2)
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"x\")]", "FILTER col(\"x\") == 2",
        "RIGHT PLAN ON: [col(\"x\")]", "FILTER col(\"x\") == 2",
    ]
    @test _jt_same(collect(q), (; x = [2], x_right = [2]))
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_left_join
# There is no `eq_missing`; a `fill_null` comparison blocks the join downgrade the same way.
@testset "filter pushdown through a left join" begin
    lhs, rhs = _jt_lhs(), _jt_rhs()
    lr = (; maintain_order = :left_right)
    j = leftjoin(lhs, rhs, ["a", "b"]; lr...)
    q = filter(j, col("b") <= 2)
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") <= 2",
        "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") <= 2",
    ]
    @test _jt_same(collect(q), (; a = [1, 2], b = [1, 2], c = ["a", "b"], c_right = ["A", "B"]))

    q = filter(leftjoin(lhs, rhs, "a", "b"; lr...), col("a") <= 2)
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") <= 2",
        "RIGHT PLAN ON: [col(\"b\")]", "FILTER col(\"b\") <= 2",
    ]
    @test _jt_same(collect(q), (; a = [1, 2], b = [1, 2], c = ["a", "b"], a_right = [1, 2], c_right = ["A", "B"]))

    e = (; a = [2], b = [2], c = ["b"], c_right = ["B"])
    q = filter(j, col("c") == "b")
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"c\") == \"b\"", "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]"]
    @test _jt_same(collect(q), e)

    above(q) = (p = _jt_plan(q); startswith(p[1], "FILTER") && p[2:end] == ["LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]"])
    q = filter(j, fill_null(col("c_right"), "") == "B")
    @test above(q)
    @test _jt_same(collect(q), e)
    q = filter(leftjoin(lhs, rhs, ["a", "b"]; coalesce = :keep_columns, lr...), fill_null(col("b_right"), 0) == 2)
    @test above(q)
    @test _jt_same(collect(q), (; a = [2], b = [2], c = ["b"], a_right = [2], b_right = [2], c_right = ["B"]))
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_right_join
@testset "filter pushdown through a right join" begin
    lhs, rhs = _jt_lhs(), _jt_rhs()
    lr = (; maintain_order = :left_right)
    j = rightjoin(lhs, rhs, ["a", "b"]; lr...)
    q = filter(j, col("b") <= 2)
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") <= 2",
        "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") <= 2",
    ]
    @test _jt_same(collect(q), (; c = ["a", "b"], a = [1, 2], b = [1, 2], c_right = ["A", "B"]))

    q = filter(rightjoin(lhs, rhs, "a", "b"; lr...), col("b_right") <= 2)
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") <= 2",
        "RIGHT PLAN ON: [col(\"b\")]", "FILTER col(\"b\") <= 2",
    ]
    @test _jt_same(collect(q), (; b = [1, 2], c = ["a", "b"], a = [1, 2], b_right = [1, 2], c_right = ["A", "B"]))

    e = (; c = ["b"], a = [2], b = [2], c_right = ["B"])
    q = filter(j, col("c_right") == "B")
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"c\") == \"B\""]
    @test _jt_same(collect(q), e)

    above(q) = (p = _jt_plan(q); startswith(p[1], "FILTER") && p[2:end] == ["LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]"])
    q = filter(j, fill_null(col("c"), "") == "b")
    @test above(q)
    @test _jt_same(collect(q), e)
    q = filter(rightjoin(lhs, rhs, ["a", "b"]; coalesce = :keep_columns, lr...), fill_null(col("b"), 0) == 2)
    @test above(q)
    @test _jt_same(collect(q), (; a = [2], b = [2], c = ["b"], a_right = [2], b_right = [2], c_right = ["B"]))
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_full_join
@testset "filter pushdown through a full join" begin
    lhs, rhs = _jt_lhs(), _jt_rhs()
    lr = (; maintain_order = :left_right)
    q = filter(outerjoin(lhs, rhs, "a", "b"; coalesce = :coalesce_columns, lr...), col("a") == 2)
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") == 2",
        "RIGHT PLAN ON: [col(\"b\")]", "FILTER col(\"b\") == 2",
    ]
    @test _jt_same(collect(q), (; a = [2], b = [2], c = ["b"], a_right = [2], c_right = ["B"]))

    q = filter(
        outerjoin(lhs, rhs, "a", "b"; coalesce = :keep_columns, lr...),
        fill_null(col("a"), 0) >= 2, fill_null(col("a"), 0) <= 2,
    )
    p = _jt_plan(q)
    @test startswith(p[1], "FILTER ")
    @test p[2:end] == ["LEFT PLAN ON: [col(\"a\")]", "RIGHT PLAN ON: [col(\"b\")]"]
    @test _jt_same(collect(q), (; a = [2], b = [2], c = ["b"], a_right = [2], b_right = [2], c_right = ["B"]))
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_semi_join, ::test_join_filter_pushdown_anti_join
@testset "filter pushdown through semi and anti joins" begin
    lhs, rhs = _jt_lhs(), _jt_rhs()
    for (join_f, k) in ((semijoin, 2), (antijoin, 1))
        q = filter(
            join_f(lhs, rhs, [col("a"), col("b")], [col("b"), lit(Int32(k))]; maintain_order = :left_right),
            col("a") == 2, col("b") == 2, col("c") == "b",
        )
        p = _jt_plan(q)
        @test p[1] == "LEFT PLAN ON: [col(\"a\"), col(\"b\").cast(Int64)]"
        @test _jt_has(p[2], "col(\"a\") == 2", "col(\"b\") == 2", "col(\"c\") == \"b\"")
        @test p[3:end] == ["RIGHT PLAN ON: [col(\"b\"), col(\"_POLARS_0\").cast(Int64)]", "FILTER col(\"b\") == 2"]
        @test _jt_same(collect(q), (; a = [2], b = [2], c = ["b"]))
    end
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_cross_join
@testset "filter pushdown through a cross join" begin
    lhs = _jt_lhs()
    rhs = lazy(DataFrame((; a = zeros(Int, 5), b = [1, 2, 3, missing, 5], c = ["A", "B", "C", "D", "E"])))
    q = sort(
        filter(
            crossjoin(with_row_index(lhs), rhs),
            col("a") <= 4, col("c_right") <= "B", col("a") != col("a_right"),
        ),
        col("index"); stable = true,
    )
    @test occursin("NESTED LOOP JOIN ON col(\"a\") != col(\"a_right\")", explain(q))
    @test _jt_plan(q) == ["LEFT PLAN:", "FILTER col(\"a\") <= 4", "RIGHT PLAN:", "FILTER col(\"c\") <= \"B\""]
    e = (;
        index = repeat(0:3; inner = 2), a = repeat(1:4; inner = 2), b = repeat(1:4; inner = 2),
        c = repeat(["a", "b", "c", "d"]; inner = 2), a_right = zeros(Int, 8),
        b_right = repeat([1, 2], 4), c_right = repeat(["A", "B"], 4),
    )
    @test _jt_same_unordered(collect(q), e)

    q = filter(
        crossjoin(lhs, rhs; maintain_order = :left_right),
        col("a") <= 4, col("c_right") <= "B", col("a") == col("a_right") + 1,
    )
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") <= 4",
        "RIGHT PLAN ON: [col(\"a\") + 1]", "FILTER col(\"c\") <= \"B\"",
    ]
    @test _jt_same(
        collect(q), (; a = [1, 1], b = [1, 1], c = ["a", "a"], a_right = [0, 0], b_right = [1, 2], c_right = ["A", "B"]),
    )

    l = lazy(DataFrame((; a = [2, 4, 8, 9, 11], b = [1, 2, 3, 4, 5])))
    q = filter(crossjoin(l, lazy(DataFrame((; c = 0:4 |> collect))); maintain_order = :left_right), col("c") <= col("b"))
    @test startswith(explain(q), "NESTED LOOP JOIN ON col(\"c\") <= col(\"b\"):")
    n = [2, 3, 4, 5, 5]
    @test _jt_same(
        collect(q), (;
            a = reduce(vcat, fill.([2, 4, 8, 9, 11], n)), b = reduce(vcat, fill.(1:5, n)),
            c = reduce(vcat, [collect(0:(k - 1)) for k in n]),
        )
    )
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_categorical_28426
@testset "comparing categorical columns above a cross join" begin
    frame(id, cat, ids, cats) = select(
        lazy(DataFrame(NamedTuple{(id, cat)}((ids, cats)))), col(String(id)), cast_categorical(col(String(cat))),
    )
    l = frame(:left_id, :left_category, [1, 2], ["cc", "aa"])
    r = frame(:right_id, :right_category, [101, 102], ["bb", "cc"])
    q = sort(
        select(
            filter(crossjoin(l, r), col("left_category") < col("right_category")),
            col("left_id"), col("right_id"),
        ), [col("left_id"), col("right_id")],
    )
    @test !occursin("IEJOIN JOIN", explain(q))
    @test _jt_same(collect(q), (; left_id = [2, 2], right_id = [101, 102]))
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_iejoin, ::test_join_filter_pushdown_iejoin_cse_23469
@testset "filter pushdown through inequality joins" begin
    lhs, rhs = _jt_lhs(), _jt_rhs()
    where_(preds...) = sort(filter(crossjoin(with_row_index(lhs), rhs), preds...), col("index"))

    q = where_(col("a") >= 1, col("a") == col("a_right"), col("c_right") <= "B")
    @test occursin("INNER JOIN", explain(q))
    p = _jt_plan(q)
    @test p[1:3] == ["LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") >= 1", "RIGHT PLAN ON: [col(\"a\")]"]
    @test length(p) == 4 && _jt_has(p[4], "FILTER", "col(\"c\") <= \"B\"", "col(\"a\") >= 1")
    @test _jt_same(
        collect(q), (;
            index = [0, 1], a = [1, 2], b = [1, 2], c = ["a", "b"],
            a_right = [1, 2], b_right = [1, 2], c_right = ["A", "B"],
        )
    )

    q = where_(col("a") >= 1, col("a") >= col("a_right"), col("c_right") <= "B")
    # The build lacks the `iejoin` feature: inequalities are planned as nested loop joins.
    @test_broken occursin("IEJOIN", explain(q))
    @test _jt_plan(q) == ["LEFT PLAN:", "FILTER col(\"a\") >= 1", "RIGHT PLAN:", "FILTER col(\"c\") <= \"B\""]
    a = [1, 2, 2, 3, 3, 4, 4, 5, 5]
    ar = [1, 1, 2, 1, 2, 1, 2, 1, 2]
    @test _jt_same_unordered(
        collect(q), (;
            index = a .- 1, a, b = [1, 2, 2, 3, 3, 4, 4, missing, missing],
            c = ["a", "b", "b", "c", "c", "d", "d", "e", "e"],
            a_right = ar, b_right = ar, c_right = ["A", "B"][ar],
        )
    )

    x = lazy(DataFrame((; x = [1, 2, 3])))
    q = filter(crossjoin(x, x), col("x") > col("x_right"), col("x") > 1)
    @test_broken occursin("IEJOIN", explain(q))
    @test _jt_plan(q) == ["LEFT PLAN:", "FILTER col(\"x\") > 1", "RIGHT PLAN:"]
    @test _jt_same_unordered(collect(q), (; x = [2, 3, 3], x_right = [1, 1, 2]))

    # pushdown below a shared subplan, polars issue 23489
    lx = lazy(DataFrame((; a = [1, 2, 3], b = [1, 2, 3])))
    ly = lazy(DataFrame((; a = [1, 2, 3], b = [3, 3, 3])))
    xy = filter(crossjoin(lx, ly), col("a") > col("a_right"))
    q = filter(concat([xy, xy]), col("b") < col("b_right"), col("a") > 0)
    @test_broken occursin("IEJOIN", explain(q))
    @test _jt_same_unordered(collect(q), (; a = [2, 2], b = [2, 2], a_right = [1, 1], b_right = [3, 3]))

    lx, ly = x, lazy(DataFrame((; y = [1, 2, 3])))
    xy = filter(crossjoin(lx, ly), col("x") > col("y"))
    e = (; x = [2, 2, 3, 3, 3, 3], y = [1, 1, 1, 1, 2, 2])
    @test _jt_same_unordered(collect(concat([xy, xy])), e)
    @test _jt_same_unordered(collect(filter(concat([xy, xy]), col("x") > col("y"))), e)
    q = filter(cache(filter(crossjoin(lx, ly), col("x") == col("y"))), col("x") >= 0)
    @test _jt_same_unordered(collect(q), (; x = [1, 2, 3], y = [1, 2, 3]))
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_full_join_rewrite
@testset "a filtered full join is downgraded" begin
    lhs = _jt_lhs()
    rhs = lazy(DataFrame((; a = [1, 2, 3, 4, missing], b = [1, 2, 3, missing, 5], c = ["A", "B", "C", "D", "E"])))
    lr = (; maintain_order = :left_right)
    full = outerjoin(lhs, rhs, ["a", "b"]; lr...)

    q = filter(full, col("b") >= 3)
    @test startswith(explain(q), "LEFT JOIN")
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") >= 3",
        "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") >= 3",
    ]
    @test _jt_same(
        collect(q), (;
            a = [3, 4], b = [3, 4], c = ["c", "d"], a_right = [3, missing],
            b_right = [3, missing], c_right = ["C", missing],
        )
    )

    q = filter(outerjoin(lhs, rhs, "a", "b"; lr...), col("b_right") >= 3)
    @test occursin("RIGHT JOIN", explain(q)) && !occursin("FULL JOIN", explain(q))
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\")]", "FILTER col(\"a\") >= 3",
        "RIGHT PLAN ON: [col(\"b\")]", "FILTER col(\"b\") >= 3",
    ]
    @test _jt_same(
        collect(q), (;
            a = [3, 5], b = [3, missing], c = ["c", "e"], a_right = [3, missing],
            b_right = [3, 5], c_right = ["C", "E"],
        )
    )

    q = filter(
        outerjoin(lhs, rhs, "a", "b"; coalesce = :coalesce_columns, lr...),
        (col("a") >= 1) | is_null(col("a")), col("a_right") >= 3,
        (col("b") >= 2) | is_null(col("b")), col("c_right") >= "C",
    )
    @test occursin("RIGHT JOIN", explain(q)) && !occursin("FULL JOIN", explain(q))
    p = _jt_plan(q)
    @test length(p) == 5
    @test _jt_has(p[5], "col(\"a\") >= 3", "col(\"b\") >= 1) | col(\"b\").alias(\"a\").is_null()", "col(\"c\") >= \"C\"")
    @test _jt_same(collect(q), (; a = [3, missing], b = [3, missing], c = ["c", missing], a_right = [3, 4], c_right = ["C", "D"]))

    q = filter(full, is_not_null(col("b")), is_not_null(col("b_right")))
    @test startswith(explain(q), "INNER JOIN")
    p = _jt_plan(q)
    @test length(p) == 4 && p[1] == "LEFT PLAN ON: [col(\"a\"), col(\"b\")]" && p[3] == "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]"
    for line in p[[2, 4]]
        @test occursin("col(\"b\").is_not_null()", line) || occursin("col(\"b\").alias(\"b_right\").is_not_null()", line)
    end
    @test _jt_same(
        collect(q), (;
            a = [1, 2, 3], b = [1, 2, 3], c = ["a", "b", "c"], a_right = [1, 2, 3],
            b_right = [1, 2, 3], c_right = ["A", "B", "C"],
        )
    )

    q = filter(outerjoin(lhs, rhs, ["a", "b"]; coalesce = :coalesce_columns, lr...), col("b") >= 3)
    @test startswith(explain(q), "FULL JOIN")
    @test _jt_plan(q) == [
        "LEFT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") >= 3",
        "RIGHT PLAN ON: [col(\"a\"), col(\"b\")]", "FILTER col(\"b\") >= 3",
    ]
    @test _jt_same(collect(q), (; a = [3, 4, missing], b = [3, 4, 5], c = ["c", "d", missing], c_right = ["C", missing, "E"]))
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_right_join_rewrite,
#   ::test_join_filter_pushdown_join_rewrite_equality_above_and
@testset "filtered right and full joins" begin
    lhs, rhs = _jt_lhs(), _jt_rhs()
    lr = (; maintain_order = :left_right)
    q = filter(
        rightjoin(lhs, rhs, "a", "b"; coalesce = :coalesce_columns, lr...),
        col("a") <= 7, col("b_right") <= 10, col("c") <= "b",
    )
    @test occursin("INNER JOIN", explain(q)) && !occursin("RIGHT JOIN", explain(q))
    p = _jt_plan(q)
    @test length(p) == 4 && p[1] == "LEFT PLAN ON: [col(\"a\")]" && p[3] == "RIGHT PLAN ON: [col(\"b\")]"
    @test _jt_has(p[2], "col(\"a\") <= 10", "col(\"c\") <= \"b\"")
    @test _jt_has(p[4], "col(\"a\") <= 7", "col(\"b\") <= 10")
    @test _jt_same(collect(q), (; b = [1, 2], c = ["a", "b"], a = [1, 2], b_right = [1, 2], c_right = ["A", "B"]))

    q = filter(
        outerjoin(lhs, rhs, "a", "b"; coalesce = :keep_columns, lr...), ((col("b") >= 3) & false) >= false,
    )
    @test _jt_same(
        collect(q), (;
            a = [1, 2, 3, 4, 5, missing], b = [1, 2, 3, 4, missing, missing],
            c = ["a", "b", "c", "d", "e", missing], a_right = [1, 2, 3, missing, 5, 4],
            b_right = [1, 2, 3, missing, 5, missing], c_right = ["A", "B", "C", missing, "E", "D"],
        )
    )
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_left_join_rewrite,
#   ::test_join_filter_pushdown_left_join_rewrite_23133
@testset "a filtered left join is downgraded" begin
    lr = (; maintain_order = :left_right)
    rhs = lazy(DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, missing, 5], c = ["A", "B", missing, "D", "E"])))
    q = filter(leftjoin(_jt_lhs(), rhs, "a", "b"; coalesce = :coalesce_columns, lr...), col("c_right") <= "B")
    @test startswith(explain(q), "INNER JOIN")
    @test _jt_plan(q) == ["LEFT PLAN ON: [col(\"a\")]", "RIGHT PLAN ON: [col(\"b\")]", "FILTER col(\"c\") <= \"B\""]
    @test _jt_same(collect(q), (; a = [1, 2], b = [1, 2], c = ["a", "b"], a_right = [1, 2], c_right = ["A", "B"]))

    lhs = lazy(DataFrame((; foo = [1, 2, 3], bar = [6.0, 7.0, 8.0], ham = ["a", "b", "c"])))
    rhs = lazy(DataFrame((; apple = ["x", "y", "z"], ham = ["a", "b", "d"], bar = ["a", "b", "c"], foo2 = [1, 2, 3])))
    q = filter(leftjoin(lhs, rhs, "ham"; lr...), col("ham") == "a", col("apple") == "x", col("foo") <= 2)
    @test startswith(explain(q), "INNER JOIN")
    p = _jt_plan(q)
    @test length(p) == 4 && p[1] == "LEFT PLAN ON: [col(\"ham\")]" && p[3] == "RIGHT PLAN ON: [col(\"ham\")]"
    @test _jt_has(p[2], "col(\"foo\") <= 2", "col(\"ham\") == \"a\"")
    @test _jt_has(p[4], "col(\"ham\") == \"a\"", "col(\"apple\") == \"x\"")
    @test _jt_same(collect(q), (; foo = [1], bar = [6.0], ham = ["a"], apple = ["x"], bar_right = ["a"], foo2 = [1]))
end

# py-polars: operations/test_join.py::test_join_rewrite_panic_23307
@testset "rewriting a left join with casts" begin
    lhs = lazy(DataFrame((; a = Int8[1])))
    rhs = lazy(DataFrame((; a = Int16[1], x = Int32[1])))
    q = filter(leftjoin(lhs, rhs, "a"; coalesce = :coalesce_columns), col("x") >= 1)
    out = collect(q)
    @test _jt_same(out, (; a = [1], x = [1]))
    @test nonmissingtype(eltype(out["a"])) == Int8

    lhs = lazy(DataFrame((; a = Int16[999])))
    rhs = lazy(DataFrame((; a = Int8[1, -25], x = Int32[1, 2])))
    # there is no wrapping cast, so -25 (999 wrapped to Int8) is written out
    key = when(col("a") > 127, col("a") - Int16(1024), col("a"))
    q = filter(leftjoin(lhs, rhs, cast(key, Int8); coalesce = :keep_columns), col("a") >= 0)
    @test !startswith(explain(q), "FILTER")
    @test _jt_same(collect(q), (; a = [999], a_right = [-25], x = [2]))
end

# py-polars: operations/test_join.py::test_join_rewrite_null_preserving_exprs
# There is no `is_close`, and `!is_nan` stands for `is_not_nan`.
@testset "filters that drop missing values downgrade a left join" begin
    lhs = lazy(DataFrame((; a = [1])))
    funcs = (
        x -> x >= 1, x -> is_not_null(x >= 1), x -> is_not_null(!(x >= 1)), x -> !is_null(x >= 1),
        x -> is_in(x, [1]), x -> !is_in(x, [1]), x -> is_between(x, 1, 1),
        is_nan, x -> !is_nan(x), is_finite, is_infinite,
    )
    for (T, fs) in ((Int64, funcs), (Float64, funcs[8:end])), f in fs
        rhs = lazy(DataFrame((; a = [1], x = Union{Missing, T}[missing])))
        q = filter(leftjoin(lhs, rhs, "a"; maintain_order = :left_right), f(col("x")))
        @test startswith(explain(q), "INNER JOIN")
        @test size(collect(q)) == (0, 2)
    end
end

# py-polars: operations/test_join.py::test_join_rewrite_forbid_exprs
# There is no `is_in(...; nulls_equal)`; `is_null` expresses the same "missing matches" test.
@testset "filters that keep missing values don't downgrade a left join" begin
    lhs = lazy(DataFrame((; a = [1])))
    rhs = lazy(DataFrame((; a = [1], x = Union{Missing, Int64}[missing])))
    matches(x, values) = fill_null(is_in(x, values), true)
    for (f, height) in ((x -> !matches(x, [1]), 0), (x -> matches(x, [1]) > true, 0), (x -> matches(x, [1]), 1))
        q = filter(leftjoin(lhs, rhs, "a"; maintain_order = :left_right), f(col("x")))
        @test startswith(explain(q), "FILTER")
        @test size(collect(q)) == (height, 2)
    end
end

# py-polars: operations/test_join.py::test_join_coalesce_column_order_23177
@testset "column order of a coalescing full join" begin
    a = lazy(DataFrame((; time = ["09:00:21"], symbol = [5253])))
    b = lazy(DataFrame((; symbol = [5253], time = ["09:00:21"])))
    q = outerjoin(a, b, ["time", "symbol"]; coalesce = :coalesce_columns)
    @test _jt_same(collect(q), (; time = ["09:00:21"], symbol = [5253]))
end

# py-polars: operations/test_join.py::test_join_cast_type_coercion_23236,
#   ::test_join_lazyframe_with_itself_after_sort_25395
@testset "join on a cast key, and of a frame with its own sort" begin
    lhs = rename(lazy(DataFrame((; name = ["a"]))), "name" => "newname")
    rhs = lazy(DataFrame((; name = ["a"])))
    q = innerjoin(lhs, rhs, cast(col("newname"), String), col("name"))
    @test _jt_same(collect(q), (; newname = ["a"], name = ["a"]))
    lf = lazy(DataFrame((; a = [1])))
    @test _jt_same(collect(innerjoin(sort(lf, col("a")), lf, "a")), (; a = [1]))
end

# py-polars: operations/test_join.py::test_join_i128_23688, ::test_join_asof_by_i128
@testset "joins on Int128 keys" begin
    dir = mktempdir()
    # an Int128 column only comes from a file with a value too large for Int64
    function i128(name, values)
        path = joinpath(dir, name)
        write(path, "a\n99999999999999999999\n" * join(values, "\n") * "\n")
        return lazy(slice(read_csv(path), 1, length(values)))
    end
    lo = typemin(Int64) .+ Int128[0, 1, 2]
    lhs0, rhs0 = i128("l.csv", [1, 1, 2]), i128("r.csv", lo)
    lhs_only = Int128[1, 1, 2]
    m3, m6 = fill(missing, 3), fill(missing, 6)
    expected = (
        (innerjoin, (; a = Int128[], a_right = Int128[])),
        (leftjoin, (; a = lhs_only, a_right = m3)),
        (rightjoin, (; a = m3, a_right = lo)),
        (outerjoin, (; a = [m3; lhs_only], a_right = [lo; m3])),
        (semijoin, (; a = Int128[])),
        (antijoin, (; a = lhs_only)),
    )
    for sort_left in (true, false), sort_right in (true, false), (join_f, e) in expected
        lhs = sort_left ? sort(lhs0, col("a")) : lhs0
        rhs = sort_right ? sort(rhs0, col("a")) : rhs0
        out = collect(join_f(lhs, rhs, "a"; coalesce = :keep_columns))
        @test _jt_same_unordered(out, e)
        @test nonmissingtype(eltype(out["a"])) <: Union{Int128, Union{}}
        with_b(lf) = with_columns(lf, alias(col("a"), "b"))
        q = select(join_f(with_b(lhs), with_b(rhs), ["a", "b"]; coalesce = :keep_columns), map(col, String.(collect(keys(e))))...)
        @test _jt_same_unordered(collect(q), e)
    end

    lhs = with_columns(lhs0, alias(lit(1), "i"))
    rhs = with_columns(rhs0, alias(lit(1), "i"), alias(col("a"), "b"))
    out = collect(join_asof(lhs, rhs, "i"; by = "a", check_sortedness = false))
    @test _jt_same_unordered(out, (; a = lhs_only, i = [1, 1, 1], b = m3))
    @test nonmissingtype(eltype(out["a"])) == Int128
end

# py-polars: operations/test_join.py::test_join_right_with_cast_predicate_pushdown,
#   ::test_full_join_rewrite_to_right_with_cast
@testset "filtered joins with keys of different width" begin
    lhs = lazy(DataFrame((; x = [0, 1], z = [4, 5])))
    rhs = lazy(DataFrame((; y = Int32[2, 3])))
    out = collect(filter(rightjoin(lhs, rhs, "x", "y"), col("z") >= 6))
    @test _jt_same(out, (; z = Int[], y = Int32[]))

    lhs = lazy(DataFrame((; x = [0, 1], a = [10, 20])))
    rhs = lazy(DataFrame((; y = Int32[2, 3], b = Int32[30, 40])))
    out = collect(filter(outerjoin(lhs, rhs, "x", "y"), col("b") >= 0))
    @test _jt_same_unordered(out, (; x = [missing, missing], a = [missing, missing], y = [2, 3], b = [30, 40]))
    @test nonmissingtype(eltype(out["y"])) == Int32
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

# py-polars: operations/test_join.py::test_join_computed_key_no_temp_column_leak_28264,
#   ::test_full_join_coalesce_computed_payload_filter_28264
@testset "computed keys leave no temporary columns" begin
    left = lazy(DataFrame((; a = [1, 9], x = [10, 90])))
    right = lazy(DataFrame((; b = [1, 9], y = [100, 900])))
    all_ = (; a = [1, 9], x = [10, 90], b = [1, 9], y = [100, 900])
    for (join_f, e) in (
            (innerjoin, all_), (leftjoin, all_), (rightjoin, all_), (outerjoin, all_),
            (semijoin, (; a = [1, 9], x = [10, 90])), (antijoin, (; a = Int[], x = Int[])),
        )
        out = collect(join_f(left, right, is_in(col("a"), [1]), is_in(col("b"), [1])))
        @test _jt_same_unordered(out, e)
    end
    out = collect(
        outerjoin(
            lazy(DataFrame((; a = [1, 2], x = [10, 20]))), lazy(DataFrame((; a = [2, 3], y = [30, 40]))), "a";
            coalesce = :coalesce_columns,
        )
    )
    @test _jt_same_unordered(out, (; a = [1, 2, 3], x = [10, 20, missing], y = [missing, 30, 40]))
end

# py-polars: operations/test_join.py::test_join_slice_maintain_order_28419_28448,
#   ::test_join_slice_maintain_order_negative_offset_overshoot_28538
@testset "slice after an order-preserving join" begin
    lf1 = lazy(DataFrame((; a = [1, 0], s = ["k", "k"])))
    q = slice(filter(innerjoin(lf1, lazy(DataFrame((; a = [0, 1]))), "a"; maintain_order = :left_right), col("s") == "k"), 1, 1)
    @test _jt_same(collect(q), (; a = [0], s = ["k"]))

    lf1 = lazy(DataFrame((; a = [1, 0, 2, 0, 1], v = [10, 20, 30, 40, 50])))
    lf2 = lazy(DataFrame((; a = [0, 1, 2], jx = [9, 8, 7])))
    q = slice(innerjoin(lf1, lf2, "a"; maintain_order = :right_left), 1, 2)
    @test _jt_same(collect(q), (; a = [0, 1], v = [40, 10], jx = [9, 8]))

    lf = lazy(DataFrame((; a = [1, 2])))
    @test _jt_same(collect(Base.tail(innerjoin(lf, lf, "a"; maintain_order = :left), 6)), (; a = [1, 2]))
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

# py-polars: operations/test_join.py::test_join_slice_pushdown_maintain_order_matrix_28551
# The slice can't be excluded from the optimizer, so the reference slices the collected join.
@testset "slice pushdown into order-preserving joins" begin
    lf1 = lazy(DataFrame((; a = [2, 5, 1, 3], v = [20, 50, 10, 30])))
    lf2 = lazy(DataFrame((; a = [3, 1, 4, 2], w = [300, 100, 400, 200])))
    slices = ((0, 1), (0, 3), (1, 2), (2, 4), (0, 100), (3, 10), (-1, 1), (-3, 2), (-100, 3))
    for join_f in (innerjoin, leftjoin, rightjoin, outerjoin, semijoin, antijoin),
            mo in (:left, :right, :left_right, :right_left)
        q = join_f(lf1, lf2, "a"; maintain_order = mo)
        full = collect(q)
        for (offset, n) in slices
            @test isequal(_jt_cols(collect(slice(q, offset, n))), _jt_cols(slice(full, offset, n)))
        end
    end
end

# py-polars: operations/test_join.py::test_full_join_slice_pushdown_no_maintain_order_28551
@testset "a slice isn't pushed into the sides of a full join" begin
    lf1 = lazy(DataFrame((; a = [1, 2, 3, 4])))
    lf2 = lazy(DataFrame((; a = [4, 3, 2, 1])))
    for (offset, n) in ((0, 2), (0, 4), (1, 2), (2, 5))
        out = collect(slice(outerjoin(lf1, lf2, "a"), offset, n))
        @test size(out, 1) == min(n, 4 - offset)
        @test !any(ismissing, collect(out["a"])) && !any(ismissing, collect(out["a_right"]))
    end
end

# py-polars: operations/test_join.py::test_join_filter_pushdown_asof_join
# There is no `set_sorted`, so the plans name the plain key columns.
@testset "filter pushdown through an asof join" begin
    lhs = _jt_lhs()
    rhs = lazy(DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, missing, missing], c = ["A", "B", "C", "D", "E"])))
    preds = (col("a") >= 2, col("b") >= 3, col("c") >= "A", col("c_right") >= "B")
    # upstream flags `b`, whose missing values come last, as sorted
    q = filter(join_asof(lhs, rhs, "a", "b"; tolerance = 0, check_sortedness = false), preds...)
    p = _jt_plan(q)
    @test p[1:2] == ["FILTER col(\"c_right\") >= \"B\"", "LEFT PLAN ON: [col(\"a\")]"]
    @test _jt_has(p[3], "col(\"b\") >= 3", "col(\"c\") >= \"A\"", "col(\"a\") >= 2")
    @test p[4:end] == ["RIGHT PLAN ON: [col(\"b\")]"]
    @test _jt_same(collect(q), (; a = [3], b = [3], c = ["c"], a_right = [3], b_right = [3], c_right = ["C"]))

    q = filter(join_asof(lhs, rhs, "a", "b"; tolerance = 99, by_left = "b", by_right = "a"), preds...)
    p = _jt_plan(q)
    @test p[1:2] == ["FILTER col(\"c_right\") >= \"B\"", "LEFT PLAN ON: [col(\"a\")]"]
    @test _jt_has(p[3], "col(\"a\") >= 2", "col(\"b\") >= 3")
    @test p[4:end] == ["RIGHT PLAN ON: [col(\"b\")]", "FILTER col(\"a\") >= 3"]
    @test _jt_same(collect(q), (; a = [3], b = [3], c = ["c"], b_right = [3], c_right = ["C"]))
end
