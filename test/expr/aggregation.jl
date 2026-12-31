using TimeZones: TimeZone, ZonedDateTime

@testset "basic aggregations" begin
    df = DataFrame((; x = [1.0, 2.0, 3.0, 4.0]))

    r = select(
        df, Polars.sum(col("x")) |> alias("sum"),
        prod(col("x")) |> alias("prod"),
        mean(col("x")) |> alias("mean"),
        median(col("x")) |> alias("median"),
        Polars.min(col("x")) |> alias("min"),
        Polars.max(col("x")) |> alias("max"),
        arg_min(col("x")) |> alias("arg_min"),
        arg_max(col("x")) |> alias("arg_max")
    )
    @test only(r[:sum]) == 10.0
    @test only(r[:prod]) == 24.0
    @test only(r[:mean]) == 2.5
    @test only(r[:median]) == 2.5
    @test only(r[:min]) == 1.0
    @test only(r[:max]) == 4.0
    @test only(r[:arg_min]) == 0
    @test only(r[:arg_max]) == 3

    df_dup = DataFrame((; x = [1, 2, 2, 3, 3, 3]))
    r2 = select(
        df_dup, n_unique(col("x")) |> alias("n_unique"),
        Polars.count(col("x")) |> alias("count"),
        Polars.first(col("x")) |> alias("first"),
        Polars.last(col("x")) |> alias("last")
    )
    @test only(r2[:n_unique]) == 3
    @test only(r2[:count]) == 6
    @test only(r2[:first]) == 1
    @test only(r2[:last]) == 3
    @test sort(collect(select(df_dup, Polars.unique(col("x")))[:x])) == [1, 2, 3]
end

@testset "len (pl.len(): row count, distinct from count/n_unique)" begin
    # zero-arg top-level constructor: the number of rows in the current context, output column
    # named "len" (matching upstream's own naming)
    df = DataFrame((; a = [1, missing, 3, missing], g = ["x", "x", "y", "y"]))
    r = select(df, len())
    @test names(r) == ["len"]
    @test only(collect(r[:len])) == 4

    # unlike `count`, `len` includes nulls: a column with 2 non-null values out of 4 rows still
    # reports 4 via `len()`, but 2 via `count(col("a"))`
    r2 = select(df, alias(len(), "n"), alias(Polars.count(col("a")), "c"))
    @test only(collect(r2[:n])) == 4
    @test only(collect(r2[:c])) == 2

    # inside `agg`, counts per group (the common `group_by(...).agg(len())` idiom)
    r3 = agg(group_by(lazy(df), col("g")), alias(len(), "n")) |> collect
    d = Dict(zip(collect(r3[:g]), collect(r3[:n])))
    @test d == Dict("x" => 2, "y" => 2)

    # an empty frame has zero rows, not an error
    empty_df = Polars.filter(df, col("a") .> 999)
    @test only(collect(select(empty_df, len())[:len])) == 0
end

@testset "Polars.item: aggregation form, raises unless exactly one value (see plans/parity/gap_closure_scope.md)" begin
    # not exported -- collides with the (1,1)-shape DataFrame/Series accessor of the same name
    df = DataFrame((; a = [42]))
    r = select(df, alias(Polars.item(col("a")), "n"))
    @test only(collect(r[:n])) == 42

    # more than one value always raises, regardless of allow_empty
    df_multi = DataFrame((; a = [1, 2]))
    @test_throws PolarsError collect(select(df_multi, alias(Polars.item(col("a")), "n")))
    @test_throws PolarsError collect(select(df_multi, alias(Polars.item(col("a"); allow_empty = true), "n")))

    # zero values: raises by default, becomes `missing` with allow_empty=true
    df_empty = DataFrame((; a = Int[]))
    @test_throws PolarsError collect(select(df_empty, alias(Polars.item(col("a")), "n")))
    r_empty = select(df_empty, alias(Polars.item(col("a"); allow_empty = true), "n"))
    @test ismissing(only(collect(r_empty[:n])))
end

@testset "nan-propagating min/max" begin
    df = DataFrame((; x = [1.0, 2.0, NaN, 4.0]))

    r = select(df, nan_min(col("x")) |> alias("nan_min"), nan_max(col("x")) |> alias("nan_max"))
    @test isnan(only(collect(r[:nan_min])))
    @test isnan(only(collect(r[:nan_max])))
end

@testset "null/nan predicates" begin
    df = DataFrame((; x = [1.0, Inf, NaN, missing]))

    r = select(
        df, is_finite(col("x")) |> alias("fin"),
        is_infinite(col("x")) |> alias("inf"),
        is_nan(col("x")) |> alias("nan"),
        is_null(col("x")) |> alias("null"),
        is_not_null(col("x")) |> alias("notnull")
    )
    @test collect(skipmissing(r[:fin])) == [true, false, false]
    @test collect(skipmissing(r[:inf])) == [false, true, false]
    @test collect(skipmissing(r[:nan])) == [false, false, true]
    @test r[:null] == [false, false, false, true]
    @test r[:notnull] == [true, true, true, false]

    r2 = select(df, null_count(col("x")) |> alias("null_count"))
    @test only(r2[:null_count]) == 1

    df2 = DataFrame((; x = [1.0, NaN, missing, 4.0]))
    @test collect(skipmissing(select(df2, drop_nans(col("x")))[:x])) == [1.0, 4.0]
    @test isnan(collect(select(df2, drop_nulls(col("x")))[:x])[2])
end

@testset "keep_name / implode / flatten / reverse" begin
    df = DataFrame((; x = [1, 2, 3]))

    r = select(df, (col("x") |> Polars.sum) |> keep_name)
    @test Tables.columnnames(r) == (:x,)

    imploded = select(df, implode(col("x")))
    @test size(imploded) == (1, 1)
    @test collect(only(imploded[:x])) == [1, 2, 3]

    flat = select(imploded, flatten(col("x")))
    @test collect(flat[:x]) == [1, 2, 3]

    rev = select(df, Polars.reverse(col("x")))
    @test collect(rev[:x]) == [3, 2, 1]
end

@testset "flatten: empty_as_null / keep_nulls kwargs (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = Union{Missing, Vector{Int}}[[1, 2], missing, Int[]]))

    # defaults (both true): both a whole-row-null list and an empty list produce one `missing`
    r_default = select(df, alias(flatten(col("a")), "f"))
    @test isequal(collect(r_default[:f]), [1, 2, missing, missing])

    # empty_as_null=false: the empty list row contributes nothing at all
    r_no_empty = select(df, alias(flatten(col("a"); empty_as_null = false), "f"))
    @test isequal(collect(r_no_empty[:f]), [1, 2, missing])

    # keep_nulls=false: the whole-row-null list row contributes nothing at all
    r_no_nulls = select(df, alias(flatten(col("a"); keep_nulls = false), "f"))
    @test isequal(collect(r_no_nulls[:f]), [1, 2, missing])

    # both false: neither special row contributes anything
    r_both = select(df, alias(flatten(col("a"); empty_as_null = false, keep_nulls = false), "f"))
    @test collect(r_both[:f]) == [1, 2]
end

# py-polars: datatypes/test_bool.py::test_bool_literal_expressions
@testset "Bool column combined with a Bool literal, on either side" begin
    df = DataFrame((; x = [false, true]))
    val(e, name) = (r = select(df, e); @test(names(r) == [name]); collect(r[Symbol(name)]))
    x = col("x")
    @test val(x & false, "x") == [false, false]
    @test val(x & true, "x") == [false, true]
    @test val(x | false, "x") == [false, true]
    @test val(x | true, "x") == [true, true]
    @test val(xor(x, false), "x") == [false, true]
    @test val(xor(x, true), "x") == [true, false]
    @test val(false & x, "literal") == [false, false]
    @test val(true & x, "literal") == [false, true]
    @test val(false | x, "literal") == [false, true]
    @test val(true | x, "literal") == [true, true]
    @test val(xor(lit(false), x), "literal") == [false, true]
    @test val(xor(lit(true), x), "literal") == [true, false]
    @test val(xor(false, x), "literal") == [false, true]
    @test val(true ⊻ x, "literal") == [true, false]
end

# py-polars: series/test_all_any.py::test_any, ::test_any_kleene, ::test_all, ::test_all_kleene
@testset "any / all, with and without ignore_nulls" begin
    u, T, F = missing, true, false
    run(e, data) = only(select(DataFrame((; a = Union{Missing, Bool}[data...])), e)[:a])
    for (data, expected) in (([F, u], F), ([T], T))
        @test run(any(col("a")), data) === expected
    end
    for (data, expected) in (([F, u], u), ([T, u], T))
        @test run(any(col("a"); ignore_nulls = false), data) === expected
    end
    for (data, expected) in (([T, u], T), ([F], F))
        @test run(all(col("a")), data) === expected
    end
    for (data, expected) in (([T, u], u), ([F, u], F))
        @test run(all(col("a"); ignore_nulls = false), data) === expected
    end
end

# py-polars: series/test_all_any.py::test_binary_bitwise_kleene_24809
@testset "Kleene truth tables of & | xor, against literals and columns" begin
    F, u, T = false, missing, true
    B = Union{Missing, Bool}
    rhs = B[F, u, T]
    scalar(s) = s === missing ? cast(lit(missing), Bool) : lit(s)
    # expected result of `scalar op [F, U, T]`, one row per scalar in [F, U, T]
    for (op, table) in (
                (&, [[F, F, F], [F, u, u], [F, u, T]]),
                (|, [[F, u, T], [u, u, T], [T, T, T]]),
                (xor, [[F, u, T], [u, u, u], [T, u, F]]),
            ), (s, expected) in zip((F, u, T), table)
        df = DataFrame((; r = rhs, l = B[s, s, s]))
        for e in (op(col("l"), col("r")), op(scalar(s), col("r")))
            r = select(df, alias(e, "out"))
            @test isequal(collect(r[:out]), expected)
        end
    end
end

# py-polars: functions/test_functions.py::test_concat_diagonal_relaxed_with_empty_frame
@testset "diagonal concat with an empty frame" begin
    out = concat([DataFrame((;)), DataFrame((; a = ["a", "b"], b = [1, 2]))]; how = :diagonal_relaxed)
    @test names(out) == ["a", "b"]
    @test collect(out[:a]) == ["a", "b"]
    @test collect(out[:b]) == [1, 2]
end

# py-polars: functions/test_functions.py::test_concat_horizontal_duplicate_col
@testset "horizontal concat with a duplicate column name raises" begin
    a = DataFrame((; a = ["a", "b"], b = [1, 2]))

    dup = DataFrame((; c = [5, 7, 8, 9], d = [1, 2, 1, 2], a = [1, 2, 1, 2]))
    q = concat([lazy(a), lazy(dup)]; how = :horizontal)
    @test_throws PolarsError collect(q)
end

# py-polars: functions/test_functions.py::test_coalesce, ::test_coalesce_eager
@testset "coalesce with columns and a trailing literal" begin
    df = DataFrame(
        (; a = [1, missing, missing, missing], b = [1, 2, missing, missing], c = [5, missing, 3, missing])
    )
    r = select(df, alias(coalesce(col("a"), col("b"), col("c"), 10), "d"))
    @test collect(r[:d]) == [1, 2, 3, 10]
    @test nonmissingtype(eltype(r[:d])) == Int64
    r = select(df, alias(coalesce(col("a", "b", "c"), 10.0), "d"))
    @test collect(r[:d]) == [1.0, 2.0, 3.0, 10.0]
    @test nonmissingtype(eltype(r[:d])) == Float64
end

# py-polars: functions/test_functions.py::test_head_tail
@testset "head / tail of one column" begin
    fc = fruits_cars_df()
    @test collect(select(fc, head(col("A"), 2))[:A]) == [1, 2]
    @test collect(select(fc, Polars.tail(col("A"), 2))[:A]) == [4, 5]
end

# py-polars: operations/aggregation/test_aggregations.py::test_horizontal_sum_bool_dtype, ::test_int16_max_12904
@testset "horizontal sum of Bool, small integer min/max" begin
    r = select(DataFrame((; a = [true, false])), sum_horizontal(col("a")))
    @test collect(r[:a]) == [1, 0]
    @test nonmissingtype(eltype(r[:a])) == UInt32

    for T in (Int16, UInt16)
        df = DataFrame((; a = Union{Missing, T}[missing, 1]))
        r = select(df, alias(Polars.min(col("a")), "min"), alias(Polars.max(col("a")), "max"))
        @test only(r[:min]) == 1
        @test only(r[:max]) == 1
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_horizontal_mean_single_column
@testset "mean_horizontal of a single column, per dtype" begin
    for T in (Bool, Int64, Float32)
        r = collect(select(lazy(DataFrame((; a = T[1, 0]))), mean_horizontal(col("*"))))
        @test collect(r[:a]) == [1.0, 0.0]
        @test nonmissingtype(eltype(r[:a])) == (T == Float32 ? Float32 : Float64)
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_agg_filter_over_empty_df_13610,
# ::test_agg_empty_sum_after_filter_14734, ::test_empty_agg_22005, ::test_slice_after_agg,
# ::test_agg_scalar_empty_groups_20115, ::test_agg_expr_returns_list_type_15574
@testset "aggregations over empty inputs and empty selections" begin
    lf = lazy(DataFrame((; a = [1, 1, 1, 2, 3], b = fill(true, 5), c = fill(missing, 5))))
    for q in (
            agg(group_by(drop_nulls(lf), "a"; maintain_order = true), filter(col("b"), shift(col("b"), 1))),
            agg(group_by(lazy(DataFrame((; a = Int[], b = Bool[]))), "a"), filter(col("b"), shift(col("b"), 1))),
        )
        r = collect(q)
        @test size(r) == (0, 2)
        @test nonmissingtype.(Tables.schema(r).types) == (Int64, Vector{Union{Missing, Bool}})
    end

    q = agg(group_by(lazy(DataFrame((; a = [1, 2], b = [1, 2]))), "a"), Polars.sum(filter(col("b"), lit(false))))
    @test collect(collect(q)[:b]) == [0, 0]

    l = lazy(DataFrame((; a = [1, 2])))
    r = collect(select(limit(concat([l, l]), 0), Polars.sum(col("a"))))
    @test collect(r[:a]) == [0]

    one = lazy(DataFrame((; a = [1], b = [1])))
    r = collect(agg(group_by(one, "a"), slice(Polars.first(col("b")), 99, 0)))
    @test collect(r[:a]) == [1]
    @test collect.(collect(r[:b])) == [Int[]]

    kv = lazy(DataFrame((; key = [123], value = [456])))
    r = collect(agg(group_by(kv, "key"), Polars.first(slice(col("value"), 1, 1))))
    @test isequal((collect(r[:key]), collect(r[:value])), ([123], [missing]))

    q = agg(group_by(lazy(DataFrame((; a = [1, missing], b = [1, 2]))), "b"), drop_nulls(col("a")))
    @test nonmissingtype.(collect_schema(q).types) == (Int64, Vector{Union{Missing, Int64}})
    @test collect_schema(q).names == (:b, :a)
end

# py-polars: operations/aggregation/test_aggregations.py::test_quantile_expr_input
@testset "quantile with an expression as the quantile" begin
    df = DataFrame((; a = [1, 2, 3, 4, 5], b = [0.0, 0.0, 0.3, 0.2, 0.0]))
    r = select(df, Polars.quantile(col("a"), Polars.sum(col("b")) + 0.1))
    @test collect(r[:a]) == [3.0] == collect(select(df, Polars.quantile(col("a"), 0.6))[:a])

    df = DataFrame((; x = [1, 2, 3, 4], y = [0.25, 0.3, 0.4, 0.75]))
    q = concat_list(Polars.min(col("y")), Polars.first(Polars.max(col("y"))))
    @test collect(only(select(df, Polars.quantile(col("x"), q))[:x])) == [2.0, 3.0]
    @test collect(only(select(df, Polars.quantile(col("x"), implode(lit([0.25, 0.75]))))[:x])) == [2.0, 3.0]
    @test collect(only(select(df, Polars.quantile(col("x"), [0.25, 0.75]))[:x])) == [2.0, 3.0]
    @test collect(only(Polars.quantile(select(df, "x"), [0.25, 0.75])[:x])) == [2.0, 3.0]
end

# py-polars: operations/aggregation/test_aggregations.py::test_boolean_aggs, ::test_duration_aggs
@testset "mean / std / var of Bool and mean of durations, also grouped" begin
    df = DataFrame((; bool = [true, false, missing, true]))
    aggs = [alias(mean(col("bool")), "mean"), alias(Polars.std(col("bool")), "std"), alias(Polars.var(col("bool")), "var")]
    r = collect(agg(group_by(lazy(df), lit(1)), aggs...))
    @test names(r) == ["literal", "mean", "std", "var"]
    @test [only(r[Symbol(n)]) for n in names(r)] == [1, 0.6666666666666666, 0.5773502691896258, 0.33333333333333337]
    time1 = DateTime(2022, 12, 12):Day(1):DateTime(2022, 12, 18)
    df = with_columns(
        DataFrame((; time1 = collect(time1), time2 = collect(time1 .+ Day(31)))),
        alias(col("time2") - col("time1"), "time_difference"),
    )
    @test only(mean(select(df, "time_difference"))[:time_difference]) == Day(31)
    r = collect(agg(group_by(lazy(df), lit(1)), mean(col("time_difference"))))
    @test (only(r[:literal]), only(r[:time_difference])) == (1, Day(31))
end

# py-polars: operations/aggregation/test_aggregations.py::test_median, ::test_single_element_std,
# ::test_quantile, ::test_quantile_error_checking, ::test_multi_quantile_group_by_unsupported_26956,
# ::test_mean_overflow, ::test_mean_null_simd
@testset "median / std / quantile / mean of short columns" begin
    df = DataFrame((; a = [1, 2, 3]))
    @test only(select(df, median(col("a")))[:a]) == 2
    one = DataFrame((; a = [1]))
    r = select(one, alias(Polars.std(col("a")), "d1"), alias(Polars.std(col("a"); ddof = 0), "d0"))
    @test ismissing(only(r[:d1]))
    @test only(r[:d0]) == 0.0

    for method in (:nearest, :lower, :higher)
        @test only(select(df, Polars.quantile(col("a"), 0.5; method))[:a]) == 2
    end
    two = implode(lit([0.25, 0.75]))
    @test collect(only(select(df, Polars.quantile(col("a"), two; method = :linear))[:a])) == [1.5, 2.5]
    fl = DataFrame((; a = [1.0, 2.0, 3.0]))
    r = select(fl, Polars.quantile(col("a"), implode(lit([0.5])); method = :linear))
    @test collect.(collect(r[:a])) == [[2.0]]

    for q in (-0.1, 1.1, implode(lit([0.0, 1.2])))
        bad = select(lazy(df), Polars.quantile(col("a"), q))
        @test_throws PolarsError collect(bad)
    end
    g = DataFrame((; g = ["a", "a", "b", "b"], v = [1, 2, 3, 4]))
    bad = agg(group_by(lazy(g), "g"), Polars.quantile(col("v"), two))
    @test_throws PolarsError collect(bad)

    r = select(DataFrame((; a = [9_223_372_036_854_775_800, 100])), mean(col("a")))
    @test only(r[:a]) isa Float64
    @test only(r[:a]) ≈ 4.611686018427388e18

    for T in (Int64, Float64)
        a = T[mod(37i, 100) for i in 1:1000]
        r = select(DataFrame((; a)), when(col("a") > 40, col("a"), lit(missing)))
        @test only(select(r, mean(col("a")))[:a]) == mean(a[a .> 40])
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_quantile_date,
# ::test_quantile_datetime, ::test_quantile_duration, ::test_quantile_time
@testset "quantile of temporal columns keeps a temporal dtype" begin
    methods = (:nearest, :lower, :higher, :linear)
    function check(df, expected)
        q = select(lazy(df), [alias(Polars.quantile(col("a"), 0.5; method = m), string(m)) for m in methods]...)
        r = collect(q)
        @test [only(r[m]) for m in methods] == expected
        return collect_schema(q).types
    end
    midnights = [DateTime(2025, 1, d) for d in 1:4]
    expected = [DateTime(2025, 1, 3), DateTime(2025, 1, 2), DateTime(2025, 1, 3), DateTime(2025, 1, 2, 12)]

    types = check(DataFrame((; a = [Date(2025, 1, d) for d in 1:4])), expected)
    @test all(T -> nonmissingtype(T) == DateTime, types)

    for time_unit in (:ms, :us, :ns)
        naive = cast_datetime(col("a"); time_unit)
        types = check(select(DataFrame((; a = midnights)), naive), expected)
        @test all(T -> nonmissingtype(T) == DateTime, types)
        for zone in ("Asia/Tokyo", "UTC")
            df = select(DataFrame((; a = midnights)), Dt.replace_time_zone(naive, zone))
            types = check(df, [ZonedDateTime(t, TimeZone(zone)) for t in expected])
            @test all(T -> nonmissingtype(T) == ZonedDateTime, types)
        end
    end

    for (time_unit, P) in ((:ms, Millisecond), (:us, Microsecond), (:ns, Nanosecond))
        df = select(DataFrame((; a = [Day(d) for d in 1:4])), cast_duration(col("a"); time_unit))
        types = check(df, [Day(3), Day(2), Day(3), Hour(60)])
        @test all(T -> nonmissingtype(T) == P, types)
    end

    types = check(
        DataFrame((; a = [Dates.Time(h) for h in 1:4])),
        [Dates.Time(3), Dates.Time(2), Dates.Time(3), Dates.Time(2, 30)],
    )
    @test all(T -> nonmissingtype(T) == Dates.Time, types)
end

# py-polars: operations/aggregation/test_aggregations.py::test_group_by_categorical_min_max_25906
@testset "grouped min / max of a categorical" begin
    df = select(DataFrame((; a = ["a", "b"])), alias(cast_categorical(col("a")), "cat"), alias(lit(1), "g"))
    for (f, expected) in ((Polars.min, "a"), (Polars.max, "b"))
        @test only(collect(agg(group_by(lazy(df), "g"), f(col("cat"))))[:cat]) == expected
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_agg_invalid_same_engines_behavior
@testset "aggregations agree between the engines, or fail on both" begin
    path = joinpath(mktempdir(), "int128.csv")
    write(path, "a\n100000000000000000000\n")
    frames = [
        select(DataFrame((; a = ["a"])), cast_categorical(col("a"))),
        DataFrame((; a = Float16[10])),
        read_csv(path),
        select(DataFrame((; a = [10])), cast_decimal(col("a"), 38, 0)),
        DataFrame((; a = [DateTime(2024, 3, 5, 12)])),
    ]
    a = col("*")
    ops = [
        "any" => any(cast(a, Bool)), "all" => all(cast(a, Bool)), "arg_max" => arg_max(a), "arg_min" => arg_min(a),
        "min" => Polars.min(a), "max" => Polars.max(a), "mean" => mean(a), "median" => median(a),
        "product" => prod(a), "quantile" => Polars.quantile(a, 0.5), "std" => Polars.std(a),
        "var" => Polars.var(a), "sum" => Polars.sum(a), "first" => Polars.first(a), "last" => Polars.last(a),
    ]
    run(q, engine) =
    try
        (sprint(show, collect(q; engine)), nothing)
    catch err
        err isa PolarsError || rethrow()
        (nothing, typeof(err))
    end
    for df in frames, (name, e) in ops, grouped in (false, true)
        # as upstream, grouping by the only column leaves nothing to aggregate
        q = grouped ? agg(group_by(lazy(df), "a"), e) : select(lazy(df), e)
        @test run(q, :streaming) == run(q, :in_memory)
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_invalid_agg_dtypes_should_raise
@testset "numeric aggregations raise on non-numeric dtypes" begin
    frames = [
        select(DataFrame((; x = Int32[10])), alias(concat_arr(col("x")), "a")),
        select(DataFrame((; x = Int32[1])), alias(as_struct(alias(col("x"), "a")), "a")),
        select(DataFrame((; a = ["a"])), cast_categorical(col("a"))),
        select(DataFrame((; a = ["a"])), cast(col("a"), Vector{UInt8})),
    ]
    a = col("*")
    strings = DataFrame((; a = ["a"]))
    for e in (Polars.sum(a), mean(a), median(a), Polars.std(a), Polars.var(a), Polars.quantile(a, 0.5), cum_sum(a))
        @test_throws PolarsError select(strings, e)
    end
    for df in frames
        @test_throws PolarsError select(df, Polars.sum(a))
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_single, ::test_single_empty,
# ::test_item_too_many, ::test_item_on_groups, ::test_item_on_groups_empty,
# ::test_item_on_groups_too_many
@testset "item over whole columns, groups and lists, on the streaming engine" begin
    one = DataFrame(
        (;
            i = [1], f = [NaN], b = [missing], s = ["x"], l = [[1, 2]], d = [Date(2024, 1, 1)],
            dt = [DateTime(2024, 1, 1)], dur = [Second(1)], t = [(a = 1, b = "q")],
        )
    )
    k = DataFrame((; col0 = [7], col1 = ["x"], col2 = [2.5]))
    item_of_list = Lists.agg(col("*"), Polars.item(element()))
    r = collect(select(lazy(one), Polars.item(col("*"))); engine = :streaming)
    @test sprint(show, r) == sprint(show, one)
    for df in (slice(one, 0, 0), concat([one, one]))
        q = select(lazy(df), Polars.item(col("*")))
        @test_throws PolarsError collect(q; engine = :streaming)
    end

    q = agg(group_by(lazy(with_columns(k, alias(col("col0"), "key"))), "col0"), Polars.item(col("*")))
    r = collect(q; engine = :streaming)
    @test names(r) == ["col0", "col1", "col2", "key"]
    @test [only(r[Symbol(n)]) for n in names(r)] == [7, "x", 2.5, 7]
    for l in ([Int[]], [[1, 2, 3]])
        q = select(lazy(DataFrame((; col0 = l))), item_of_list)
        @test_throws PolarsError collect(q; engine = :streaming)
    end
    r = collect(select(lazy(DataFrame((; col0 = [[4]]))), item_of_list); engine = :streaming)
    @test only(r[:col0]) == 4
end

# py-polars: operations/aggregation/test_aggregations.py::test_all_any_on_list_raises_error
@testset "all / any of a list column raise" begin
    lf = lazy(DataFrame((; x = [[true]])))
    for e in (all(col("x")), any(col("x"))), engine in (:in_memory, :streaming)
        q = select(lf, e)
        @test_throws PolarsError collect(q; engine)
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_first_last_nested,
# ::test_struct_enum_agg_streaming_24936
@testset "first / last of nested columns" begin
    frames = [
        # upstream's struct has an Enum field, a Categorical one here
        (
            select(
                DataFrame((; x = ["c0", "c1"], y = Float32[1.2, 3.4])),
                alias(as_struct(cast_categorical(col("x")), col("y")), "a"),
            ), (x = "c0", y = 1.2f0), (x = "c1", y = 3.4f0),
        ),
        (DataFrame((; a = [UInt8[1], UInt8[2]])), UInt8[1], UInt8[2]),
        (DataFrame((; a = [Date(2025, 1, 1), Date(2025, 1, 2)])), Date(2025, 1, 1), Date(2025, 1, 2)),
        (DataFrame((; a = Float32[1, 2])), 1.0f0, 2.0f0),
    ]
    for (s, first_value, last_value) in frames
        null = select(s, alias(when(lit(false), col("a"), lit(missing)), "a"))
        df = concat([head(null, 1), s, head(null, 1)])
        for ignore_nulls in (false, true)
            a = ignore_nulls ? drop_nulls(col("a")) : col("a")
            for (f, value) in ((Polars.first, first_value), (Polars.last, last_value))
                r = select(df, f(a))
                @test isequal(collect(r[:a]), [ignore_nulls ? value : missing])
                @test nonmissingtype(Tables.schema(r).types[1]) == nonmissingtype(Tables.schema(s).types[1])
            end
        end
    end

    # an Array column, of which the elements are compared
    s = select(DataFrame((; x = Int16[1, 3], y = Int16[2, 4])), alias(concat_arr(col("x"), col("y")), "a"))
    null = select(s, alias(when(lit(false), col("a"), lit(missing)), "a"))
    df = concat([head(null, 1), s, head(null, 1)])
    for ignore_nulls in (false, true)
        a = ignore_nulls ? drop_nulls(col("a")) : col("a")
        for (f, value) in ((Polars.first, [1, 2]), (Polars.last, [3, 4]))
            r = select(df, f(a))
            if ignore_nulls
                @test collect(explode(r, "a")[:a]) == value
            else
                @test only(select(r, null_count(col("a")))[:a]) == 1
            end
        end
    end

    s = select(DataFrame((; f0 = ["c0"])), alias(as_struct(cast_categorical(col("f0"))), "a"))
    for engine in (:in_memory, :streaming)
        @test collect(collect(select(lazy(s), Polars.first(col("*"))); engine)[:a]) == [(f0 = "c0",)]
    end
end

@testset "max_by / min_by" begin
    df = DataFrame(
        (;
            g = ["a", "a", "b", "b", "b"], x = [1, 3, missing, 2, 5], y = [2.0, NaN, 1.0, missing, 0.5],
            z = [5, 5, 1, 2, 2], s = ["p", "q", missing, "r", "s"],
        )
    )
    one(expr) = only(select(df, expr)[1])
    # Of equal values, the first one counts. NaN and nulls in `by` are left out.
    @test one(max_by(col("s"), "z")) == "p"
    @test one(max_by(col("s"), "y")) == "p"
    @test one(col("s") |> min_by("y")) == "s"
    @test one(col("s") |> min_by(col("x"))) == "p"
    @test one(col("s") |> max_by(-col("x"))) == "p"
    @test one(max_by(col("x"), "s")) == 5
    @test ismissing(only(select(head(df, 0), max_by(col("s"), "z"))[1]))

    groups = agg(group_by(df, "g"; maintain_order = true), max_by(col("s"), "z"), min_by(col("x"), "y"))
    @test groups["s"] == ["p", "r"]
    @test groups["x"] == [1, 5]
    @test select(df, max_by(col("s"), "z") |> over("g"))[1] == ["p", "p", "r", "r", "r"]
    @test_throws PolarsError select(df, max_by(col("x"), lit([1, 2])))
    @test Polars.Meta.root_names(max_by(col("s"), "z")) == ["s", "z"]
end

@testset "max_by / min_by when `by` isn't stored as one value per row ($engine)" for engine in (:in_memory, :streaming)
    # polars 0.55 stores one value for a column that has the same one everywhere, and may do so for an empty column. Its
    # own `max_by` then fails in `group_by`, and with `over` gives rows of other groups or values from anywhere.
    df = DataFrame((; g = [1, 1, 2, 2, 3], x = 1:5, y = [2, 1, 3, 4, 5]))
    by_group(lf, expr) = collect(agg(group_by(lf, "g"; maintain_order = true), expr); engine)
    for f in (max_by, min_by)
        expr = f(col("x"), "y")
        for empty in (lazy(head(df, 0)), head(lazy(df), 0), filter(lazy(df), col("x") > 5))
            groups = by_group(empty, expr)
            @test size(groups) == (0, 2) && eltype(groups["x"]) == Int64
            @test isempty(collect(select(empty, expr |> over("g")); engine)["x"])
        end
        for (constant, found) in ((lit(7), true), (lit("a"), true), (cast(lit(missing), Int64), false))
            lf = with_columns(lazy(df), alias(constant, "c"))
            for by in ("c", col("c"), when(col("c") |> is_null, col("c"), col("c")))
                # Any row is right, but it has to be one of the same group.
                rows = by_group(lf, f(col("x"), by))["x"]
                windows = collect(select(lf, col("g"), f(col("x"), by) |> over("g")); engine)
                if found
                    @test rows[1] in 1:2 && rows[2] in 3:4 && rows[3] == 5
                    @test all(x in (1:2, 3:4, 5:5)[g] for (g, x) in zip(windows["g"], windows["x"]))
                else
                    @test all(ismissing, rows) && all(ismissing, windows["x"])
                end
            end
        end
        # One value per group isn't one per row.
        @test_throws "lengths" by_group(lazy(df), f(col("x"), sum(col("y"))))
        @test_throws "lengths" collect(select(lazy(df), f(col("x"), sum(col("y"))) |> over("g")); engine)
    end
end

@testset "max_by / min_by by numbers of `when` ($engine)" for engine in (:in_memory, :streaming)
    # These have no type of their own until the query runs.
    df = DataFrame((; g = [1, 1, 2], x = [1, 2, 3], s = ["a", "b", "c"]))
    for (high, low) in ((1, 0), (1.5, 0.5), (Int8(1), Int8(0)), (lit("b"), lit("a")))
        by = when(col("s") == "b", high, low)
        @test collect(select(lazy(df), max_by(col("x"), by), min_by(col("s"), by) |> alias("m")); engine)["x"] == [2]
        groups = collect(agg(group_by(lazy(df), "g"; maintain_order = true), max_by(col("x"), by), min_by(col("s"), by)); engine)
        @test groups["x"] == [2, 3] && groups["s"] == ["a", "c"]
        @test collect(select(lazy(df), max_by(col("x"), by) |> over("g")); engine)["x"] == [2, 2, 3]
    end
end
