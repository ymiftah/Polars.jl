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

    # LazyFrame form agrees
    @test only(collect(select(lazy(df), len()) |> collect |> x -> x[:len])) == 4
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

@testset "Base.all / Base.any on Expr: whole-column aggregation with Kleene logic (distinct from Lists.all/any, see plans/parity/gap_closure_scope.md)" begin
    df_all = DataFrame((; a = Union{Missing, Bool}[true, true, missing]))
    # ignore_nulls=true (default): nulls skipped, remaining values are all true
    @test only(collect(select(df_all, alias(all(col("a")), "n"))[:n])) == true
    # ignore_nulls=false: no false value, but a null present -> null (three-valued logic)
    @test ismissing(only(collect(select(df_all, alias(all(col("a"); ignore_nulls = false), "n"))[:n])))

    df_any = DataFrame((; a = Union{Missing, Bool}[false, false, missing]))
    @test only(collect(select(df_any, alias(any(col("a")), "n"))[:n])) == false
    @test ismissing(only(collect(select(df_any, alias(any(col("a"); ignore_nulls = false), "n"))[:n])))
end

@testset "nan-propagating min/max" begin
    df = DataFrame((; x = [1.0, 2.0, NaN, 4.0]))

    r = select(df, nan_min(col("x")) |> alias("nan_min"), nan_max(col("x")) |> alias("nan_max"))
    @test isnan(only(collect(r[:nan_min])))
    @test isnan(only(collect(r[:nan_max])))
end

@testset "math functions" begin
    df = DataFrame((; x = [-1.5, 2.5, 0.0]))

    r = select(
        df, Polars.floor(col("x")) |> alias("floor"),
        Polars.ceil(col("x")) |> alias("ceil"),
        Polars.abs(col("x")) |> alias("abs")
    )
    @test collect(r[:floor]) == [-2.0, 2.0, 0.0]
    @test collect(r[:ceil]) == [-1.0, 3.0, 0.0]
    @test collect(r[:abs]) == [1.5, 2.5, 0.0]

    trig = DataFrame((; x = [0.0, 1.0]))
    rt = select(
        trig, Polars.cos(col("x")) |> alias("cos"),
        Polars.sin(col("x")) |> alias("sin"),
        Polars.tan(col("x")) |> alias("tan"),
        cosh(col("x")) |> alias("cosh"),
        sinh(col("x")) |> alias("sinh"),
        tanh(col("x")) |> alias("tanh")
    )
    @test collect(rt[:cos]) ≈ cos.([0.0, 1.0])
    @test collect(rt[:sin]) ≈ sin.([0.0, 1.0])
    @test collect(rt[:tan]) ≈ tan.([0.0, 1.0])
    @test collect(rt[:cosh]) ≈ cosh.([0.0, 1.0])
    @test collect(rt[:sinh]) ≈ sinh.([0.0, 1.0])
    @test collect(rt[:tanh]) ≈ tanh.([0.0, 1.0])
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

@testset "aggregation edge cases" begin
    # All-null column
    df_null = DataFrame((; x = Union{Float64, Missing}[missing, missing, missing]))
    r_null = select(df_null, median(col("x")) |> alias("med"), prod(col("x")) |> alias("prod"))
    @test ismissing(only(r_null[:med]))
    @test only(r_null[:prod]) == 1.0  # prod of no values is the multiplicative identity

    # Single-element column
    df_single = DataFrame((; x = [42.0]))
    r_single = select(df_single, median(col("x")) |> alias("med"), prod(col("x")) |> alias("prod"))
    @test only(r_single[:med]) == 42.0
    @test only(r_single[:prod]) == 42.0

    # Empty column
    df_empty = DataFrame((; x = Float64[]))
    r_empty = select(df_empty, median(col("x")) |> alias("med"), prod(col("x")) |> alias("prod"))
    @test ismissing(only(r_empty[:med]))
    @test only(r_empty[:prod]) == 1.0  # prod of no values is the multiplicative identity

    # nan_min/max with all-null
    df_nan_null = DataFrame((; x = Union{Float64, Missing}[missing, missing]))
    r_nan_null = select(df_nan_null, nan_min(col("x")) |> alias("nm"), nan_max(col("x")) |> alias("xm"))
    @test ismissing(only(r_nan_null[:nm]))
    @test ismissing(only(r_nan_null[:xm]))

    # nan_min/max with a single-element column
    r_nan_single = select(df_single, nan_min(col("x")) |> alias("nm"), nan_max(col("x")) |> alias("xm"))
    @test only(r_nan_single[:nm]) == 42.0
    @test only(r_nan_single[:xm]) == 42.0

    # nan_min/max with an empty column
    r_nan_empty = select(df_empty, nan_min(col("x")) |> alias("nm"), nan_max(col("x")) |> alias("xm"))
    @test ismissing(only(r_nan_empty[:nm]))
    @test ismissing(only(r_nan_empty[:xm]))
end

@testset "count excludes nulls, unlike size (py-polars test_count)" begin
    df = DataFrame(
        (;
            nulls = Union{Missing, Int}[missing, missing, missing],
            one_null_str = ["one", missing, "three"],
            one_null_float = [1.0, 2.0, missing],
            no_nulls_int = [1, 2, 3],
        )
    )
    r = select(
        df, alias(Polars.count(col("nulls")), "nulls"),
        alias(Polars.count(col("one_null_str")), "one_null_str"),
        alias(Polars.count(col("one_null_float")), "one_null_float"),
        alias(Polars.count(col("no_nulls_int")), "no_nulls_int"),
    )
    @test only(r[:nulls]) == 0
    @test only(r[:one_null_str]) == 2
    @test only(r[:one_null_float]) == 2
    @test only(r[:no_nulls_int]) == 3
end

@testset "aggregations on Boolean dtype (py-polars test_boolean_aggs)" begin
    df = DataFrame((; bool = [true, false, missing, true]))
    r = select(df, alias(mean(col("bool")), "mean"), alias(Polars.std(col("bool")), "std"), alias(Polars.var(col("bool")), "var"))
    @test only(r[:mean]) ≈ 0.6666666666666666
    @test only(r[:std]) ≈ 0.5773502691896258
    @test only(r[:var]) ≈ 0.33333333333333337
end

@testset "sum: empty/all-null identity is 0, not missing (py-polars test_sum_empty_and_null_set)" begin
    df_empty = DataFrame((; a = Float32[]))
    @test only(select(df_empty, alias(Polars.sum(col("a")), "s"))[:s]) == 0.0

    df_null = DataFrame((; a = Union{Missing, Float32}[missing]))
    @test only(select(df_null, alias(Polars.sum(col("a")), "s"))[:s]) == 0.0
end

@testset "sum_horizontal: a missing operand is the identity, not propagated (py-polars test_horizontal_sum_null_to_identity)" begin
    df = DataFrame((; a = [1, 5], b = Union{Missing, Int}[10, missing]))
    r = select(df, alias(sum_horizontal(col("a"), col("b")), "s"))
    @test collect(r[:s]) == [11, 5]
end

@testset "grouped min/max/mean: NaN vs null vs Inf asymmetry (py-polars test_nan_inf_aggregation)" begin
    # min/max treat NaN as non-extremal when a real value exists in the same group ([NaN,5] ->
    # min=max=5), but mean is poisoned by any NaN -> NaN. All-null groups return missing for all
    # three; Inf behaves as an ordinary value throughout. Upstream's exact 6-group fixture.
    df = DataFrame(
        (;
            g = [
                "both_nan", "both_nan", "nan_5", "nan_5", "nan_null", "nan_null",
                "both_none", "both_none", "both_inf", "both_inf", "inf_null", "inf_null",
            ],
            v = Union{Float64, Missing}[NaN, NaN, NaN, 5.0, NaN, missing, missing, missing, Inf, Inf, Inf, missing],
        )
    )
    r = collect(
        agg(
            group_by(lazy(df), "g"), alias(Polars.min(col("v")), "min"),
            alias(Polars.max(col("v")), "max"), alias(mean(col("v")), "mean"),
        )
    )
    byrow = Dict(r[:g][i] => (min = r[:min][i], max = r[:max][i], mean = r[:mean][i]) for i in 1:size(r, 1))

    @test isnan(byrow["both_nan"].min) && isnan(byrow["both_nan"].max) && isnan(byrow["both_nan"].mean)
    @test byrow["nan_5"].min == 5.0 && byrow["nan_5"].max == 5.0 && isnan(byrow["nan_5"].mean)
    @test isnan(byrow["nan_null"].min) && isnan(byrow["nan_null"].max) && isnan(byrow["nan_null"].mean)
    @test ismissing(byrow["both_none"].min) && ismissing(byrow["both_none"].max) && ismissing(byrow["both_none"].mean)
    @test isinf(byrow["both_inf"].min) && isinf(byrow["both_inf"].max) && isinf(byrow["both_inf"].mean)
    @test isinf(byrow["inf_null"].min) && isinf(byrow["inf_null"].max) && isinf(byrow["inf_null"].mean)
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

# py-polars: datatypes/test_bool.py::test_bool_arg_min_max
@testset "arg_min / arg_max of Bool columns, sliced across 64-bit chunks" begin
    for offset in (0, 1, 63, 64, 99), trues_at in ([], [3, 65, 700], [128, 129], [1000])
        for background in (false, true)
            a = fill(background, 1000)
            a[trues_at] .= !background
            df = DataFrame((; a))
            s = slice(col("a"), offset, 1000 - offset)
            r = select(df, alias(arg_max(s), "max"), alias(arg_min(s), "min"))
            @test (only(r[:max]), only(r[:min])) == (argmax(a[(offset + 1):end]) - 1, argmin(a[(offset + 1):end]) - 1)
        end
    end
end

# py-polars: datatypes/test_bool.py::test_bool_sum_empty, ::test_bool_min_max
@testset "sum / min / max of Bool columns" begin
    r = select(DataFrame((; a = Bool[])), Polars.sum(col("a")))
    @test collect(r[:a]) == [0]

    for (data, expected_min, expected_max) in (
            ([missing, true], true, true), ([missing, true, false], false, true),
            ([false, true], false, true), ([true, true], true, true), ([false, false], false, false),
        )
        df = DataFrame((; a = Union{Missing, Bool}[data...]))
        r = select(df, alias(Polars.min(col("a")), "min"), alias(Polars.max(col("a")), "max"))
        @test only(r[:min]) === expected_min
        @test only(r[:max]) === expected_max
    end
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
    # WRAPPER: `xor` has no method with a plain value on the left (`&` and `|` do), so this is a
    # MethodError where upstream returns the `literal` column
    @test_broken collect(select(df, xor(false, x))[:literal]) == [false, true]
    @test_broken collect(select(df, xor(true, x))[:literal]) == [true, false]
end

# py-polars: datatypes/test_bool.py::test_bool_min_max_streaming_23343
@testset "grouped min / max of Bool with the streaming engine" begin
    n = 9
    df = DataFrame((; k = collect(0:(n - 1)), a = fill(true, n)))
    for f in (Polars.min, Polars.max)
        r = sort(collect(agg(group_by(lazy(df), col("k")), f(col("a"))); engine = :streaming), col("k"))
        @test names(r) == ["k", "a"]
        @test collect(r[:k]) == 0:(n - 1)
        @test collect(r[:a]) == fill(true, n)
        @test nonmissingtype(eltype(r[:a])) == Bool
    end
end

# py-polars: series/test_all_any.py::test_any, ::test_any_kleene, ::test_all, ::test_all_kleene
@testset "any / all, with and without ignore_nulls" begin
    u, T, F = missing, true, false
    run(e, data) = only(select(DataFrame((; a = Union{Missing, Bool}[data...])), e)[:a])
    for (data, expected) in (
            ([], F), ([u], F), ([F], F), ([F, u], F), ([T], T), ([T, u], T),
            ([fill(u, 199); T], T), (fill(u, 200), F), ([fill(u, 200); fill(F, 200)], F),
        )
        @test run(any(col("a")), data) === expected
    end
    for (data, expected) in (([], F), ([u], u), ([F], F), ([F, u], u), ([T], T), ([T, u], T))
        @test run(any(col("a"); ignore_nulls = false), data) === expected
    end
    for (data, expected) in (
            ([], T), ([u], T), ([F], F), ([F, u], F), ([T], T), ([T, u], T),
            ([fill(u, 200); fill(T, 199); F], F), ([fill(T, 200); fill(u, 200); fill(T, 200)], T),
        )
        @test run(all(col("a")), data) === expected
    end
    for (data, expected) in (([], T), ([u], u), ([F], F), ([F, u], F), ([T], T), ([T, u], u))
        @test run(all(col("a"); ignore_nulls = false), data) === expected
    end
end

# py-polars: series/test_all_any.py::test_any_wrong_dtype, ::test_all_wrong_dtype
@testset "any / all of a non-Boolean Series" begin
    @test_throws TypeError any(Series("a", [0, 1, 0]))
    @test_throws TypeError all(Series("a", [0, 1, 0]))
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
            ), swap in (false, true), (s, expected) in zip((F, u, T), table)
        o(a, b) = swap ? op(b, a) : op(a, b)
        df = DataFrame((; r = rhs, l = B[s, s, s]))
        for e in (
                o(scalar(s), col("r")), o(col("l"), col("r")), o(head(col("l"), 1), col("r")),
                o(lit(B[s]), col("r")), o(lit(B[s, s, s]), col("r")),
            )
            r = select(df, alias(e, "out"))
            @test isequal(collect(r[:out]), expected)
        end
    end
end

# py-polars: functions/test_functions.py::test_concat_diagonal,
# ::test_concat_diagonal_relaxed_with_empty_frame
@testset "diagonal concat matches columns by name, eager and lazy" begin
    function check(frames, how)
        for out in (concat(frames; how), collect(concat(map(lazy, frames); how)))
            @test names(out) == ["a", "b", "c", "d"]
            @test isequal(collect(out[:a]), [1, 2, missing, missing, 5, 6])
            @test isequal(collect(out[:b]), [missing, missing, "a", "b", "x", "y"])
            @test isequal(collect(out[:c]), [missing, missing, 3, 4, 5, 6])
            @test isequal(collect(out[:d]), [missing, missing, missing, missing, 5, 6])
            @test nonmissingtype.(Tables.schema(out).types) == (Int64, String, Int64, Int64)
        end
        return
    end
    a = DataFrame((; a = [1, 2]))
    b = DataFrame((; b = ["a", "b"], c = [3, 4]))
    c = DataFrame((; a = [5, 6], c = [5, 6], d = [5, 6], b = ["x", "y"]))
    check([a, b, c], :diagonal)
    check(
        [
            DataFrame((; a = Int32[1, 2])), DataFrame((; b = ["a", "b"], c = UInt8[3, 4])),
            with_columns(c, cast_categorical(col("b"))),
        ], :diagonal_relaxed
    )

    out = concat([DataFrame((;)), DataFrame((; a = ["a", "b"], b = [1, 2]))]; how = :diagonal_relaxed)
    @test names(out) == ["a", "b"]
    @test collect(out[:a]) == ["a", "b"]
    @test collect(out[:b]) == [1, 2]
end

# py-polars: functions/test_functions.py::test_concat_horizontal, ::test_concat_horizontal_three_dfs,
# ::test_concat_horizontal_single_df, ::test_concat_horizontal_duplicate_col,
# ::test_concat_vertical, ::test_extend_ints
@testset "horizontal concat pads the shorter frames; vertical concat and vstack" begin
    a = DataFrame((; a = ["a", "b"], b = [1, 2]))
    b = DataFrame((; c = [5, 7, 8, 9], d = [1, 2, 1, 2], e = [1, 2, 1, 2]))
    x = DataFrame((; a1 = [1, 2, 3], a2 = ["a", "b", "c"]))
    y = DataFrame((; b1 = [0.25, 0.5]))
    z = DataFrame((; c1 = [1, 2, 3, 4], c2 = [5, 6, 7, 8], c3 = [9, 10, 11, 12]))
    m = missing
    values(df) = [collect(df[Symbol(n)]) for n in names(df)]
    for run in (frames -> concat(frames; how = :horizontal), frames -> collect(concat(map(lazy, frames); how = :horizontal)))
        out = run([a, b])
        @test names(out) == ["a", "b", "c", "d", "e"]
        @test isequal(values(out), [["a", "b", m, m], [1, 2, m, m], [5, 7, 8, 9], [1, 2, 1, 2], [1, 2, 1, 2]])

        out = run([x, y, z])
        @test names(out) == ["a1", "a2", "b1", "c1", "c2", "c3"]
        @test isequal(
            values(out),
            [[1, 2, 3, m], ["a", "b", "c", m], [0.25, 0.5, m, m], [1, 2, 3, 4], [5, 6, 7, 8], [9, 10, 11, 12]],
        )

        out = run([a])
        @test names(out) == ["a", "b"]
        @test values(out) == [["a", "b"], [1, 2]]
    end

    dup = DataFrame((; c = [5, 7, 8, 9], d = [1, 2, 1, 2], a = [1, 2, 1, 2]))
    q = concat([lazy(a), lazy(dup)]; how = :horizontal)
    @test_throws PolarsError collect(q)

    out = concat([a, DataFrame((; a = ["c", "d", "e"], b = [3, 4, 5]))]; how = :vertical)
    @test names(out) == ["a", "b"]
    @test values(out) == [["a", "b", "c", "d", "e"], [1, 2, 3, 4, 5]]

    ints = DataFrame((; a = [1]))
    other = select(ints, alias(lit(Int32(0)), "a"))
    @test_throws PolarsError vstack(ints, other)
end

# py-polars: functions/test_functions.py::test_coalesce, ::test_coalesce_eager
@testset "coalesce with columns and a trailing or leading literal" begin
    df = DataFrame(
        (; a = [1, missing, missing, missing], b = [1, 2, missing, missing], c = [5, missing, 3, missing])
    )
    r = select(df, alias(coalesce(col("a"), col("b"), col("c"), 10), "d"))
    @test collect(r[:d]) == [1, 2, 3, 10]
    @test nonmissingtype(eltype(r[:d])) == Int64
    r = select(df, alias(coalesce(col("a", "b", "c"), 10.0), "d"))
    @test collect(r[:d]) == [1.0, 2.0, 3.0, 10.0]
    @test nonmissingtype(eltype(r[:d])) == Float64

    s = DataFrame((; colx = [missing, 2, missing], coly = [1, missing, missing], colz = [missing, missing, 3]))
    r = select(s, coalesce(col("colx"), col("coly"), col("colz")))
    @test names(r) == ["colx"]
    @test collect(r[:colx]) == [1, 2, 3]
    for zero in (0, lit(0))
        r = select(s, coalesce(col("colx"), zero))
        @test names(r) == ["colx"]
        @test collect(r[:colx]) == [0, 2, 0]
    end
    # a leading plain value is Base.coalesce's own, so it has to be a `lit`
    r = select(s, coalesce(lit(0), col("colx")))
    @test names(r) == ["literal"]
    @test collect(r[:literal]) == [0, 0, 0]
end

# py-polars: functions/test_functions.py::test_overflow_diff, ::test_fill_null_unknown_output_type
@testset "diff of UInt64 goes negative; fill_null after exp" begin
    r = select(DataFrame((; a = [20, 10, 30])), diff(cast(col("a"), UInt64)))
    @test isequal(collect(r[:a]), [missing, -10, 20])

    r = with_columns(DataFrame((; a = [missing, 2, 3, 4, 5])), fill_null(exp(col("a")), lit(1.0)))
    @test collect(r[:a]) ≈ [1.0, 7.38905609893065, 20.085536923187668, 54.598150033144236, 148.4131591025766]
end

# py-polars: functions/test_functions.py::test_lazy_functions
@testset "aggregations over several columns, and regex selections" begin
    df = DataFrame((; a = ["foo", "bar", "foo"], b = [1, 2, 3], c = [-1.0, 2.0, 4.0]))
    r = select(
        df, suffix(Polars.var(col("b")), "_var"), suffix(Polars.std(col("b")), "_std"),
        suffix(Polars.max(col("a", "b")), "_max"), suffix(Polars.min(col("a", "b")), "_min"),
        suffix(Polars.sum(col("b", "c")), "_sum"), suffix(mean(col("b", "c")), "_mean"),
        suffix(median(col("c", "b")), "_median"), suffix(n_unique(col("b", "a")), "_n_unique"),
        suffix(Polars.first(col("a")), "_first"), suffix(Polars.first(col("b", "c")), "_first"),
        suffix(Polars.last(col("c", "b", "a")), "_last"),
    )
    expected = [
        "b_var" => 1.0, "b_std" => 1.0, "a_max" => "foo", "b_max" => 3, "a_min" => "bar", "b_min" => 1,
        "b_sum" => 6, "c_sum" => 5.0, "b_mean" => 2.0, "c_mean" => 5 / 3, "c_median" => 2.0,
        "b_median" => 2.0, "b_n_unique" => 3, "a_n_unique" => 2, "a_first" => "foo", "b_first" => 1,
        "c_first" => -1.0, "c_last" => 4.0, "b_last" => 3, "a_last" => "foo",
    ]
    @test names(r) == first.(expected)
    @test [only(r[Symbol(n)]) for n in names(r)] == last.(expected)
    @test nonmissingtype(eltype(r[:a_n_unique])) == UInt32

    r = select(
        df, alias(as_struct(Polars.max(col("^a|b\$"))), "x"), alias(as_struct(Polars.min(col("^.*[bc]\$"))), "y"),
        alias(as_struct(Polars.sum(col("^[^a]\$"))), "z"),
    )
    @test only(r[:x]) == (a = "foo", b = 3)
    @test only(r[:y]) == (b = 1, c = -1.0)
    @test only(r[:z]) == (b = 6, c = 5.0)
end

# py-polars: functions/test_functions.py::test_count, ::test_head_tail
@testset "count of several columns; head / tail of one column" begin
    df = DataFrame((; a = [1, 1, 1], b = [missing, "xx", "yy"]))
    r = select(df, Polars.count(col("a")))
    @test collect(r[:a]) == [3]
    for r in (select(df, Polars.count(col("b", "a"))), select(df, Polars.count(col("b")), Polars.count(col("a"))))
        @test names(r) == ["b", "a"]
        @test (only(r[:b]), only(r[:a])) == (2, 3)
    end

    fc = fruits_cars_df()
    @test collect(select(fc, head(col("A"), 2))[:A]) == [1, 2]
    @test collect(select(fc, Polars.tail(col("A"), 2))[:A]) == [4, 5]
end

# py-polars: functions/test_functions.py::test_escape_regex
@testset "escape_regex of a literal string" begin
    r = select(DataFrame((; x = [1])), alias(Strings.escape_regex(lit("abc(\\w+)")), "e"))
    @test only(r[:e]) == "abc\\(\\\\w\\+\\)"
end

# py-polars: functions/test_functions.py::test_row_index_expr
@testset "row index, per frame and per group" begin
    df = DataFrame((; x = ["A", "A", "B", "B", "B"]))
    r = with_row_index(with_row_index(df), "another_index")
    for name in (:index, :another_index)
        @test collect(r[name]) == 0:4
        @test nonmissingtype(eltype(r[name])) == UInt32
    end
    # there is no row_index expression; int_range(0, len()) is its equivalent
    idx = [alias(int_range(0, len()), "index"), alias(int_range(0, len()), "another_index")]
    r = collect(sort(agg(group_by(lazy(df), "x"), idx...), col("x")))
    @test collect.(collect(r[:index])) == [[0, 1], [0, 1, 2]]
    @test collect.(collect(r[:another_index])) == [[0, 1], [0, 1, 2]]
    @test collect(select(df, idx[1])[:index]) == 0:4
end

# py-polars: functions/test_functions.py::test_first_last
@testset "first / last, with and without missing values, per dtype" begin
    # upstream's first(ignore_nulls=True) is written first(drop_nulls(x))
    ends(x) = [
        alias(Polars.first(x), "first"), alias(Polars.last(x), "last"),
        alias(Polars.first(drop_nulls(x)), "first_valid"), alias(Polars.last(drop_nulls(x)), "last_valid"),
    ]
    function check(df, expected)
        r = collect(select(lazy(df), ends(col("a"))...))
        @test isequal([only(r[Symbol(n)]) for n in names(r)], expected)
        @test all(T -> nonmissingtype(T) == nonmissingtype(Tables.schema(df).types[1]), Tables.schema(r).types)
        return
    end
    m = missing
    parts = [[m, m], [m, 3, 4, m], [m, m]]
    one_to_five = [1, 2, 3, 4, 5]
    for value in (Int32, isodd, string, x -> [Int32(x)])
        V = typeof(value(3))
        df = concat([DataFrame((; a = Union{Missing, V}[x === m ? m : value(x) for x in p])) for p in parts])
        check(df, [m, m, value(3), value(4)])
        check(DataFrame((; a = Union{Missing, V}[])), [m, m, m, m])
        full = DataFrame((; a = V[value(x) for x in one_to_five]))
        check(full, [value(1), value(5), value(1), value(5)])
    end

    for (values, expected) in (
            ([[m, m], [m, "3", "4", m]], [m, m, "3", "4"]), ([String[]], [m, m, m, m]),
            ([["1", "2", "3", "4", "5"]], ["1", "5", "1", "5"]),
        )
        df = DataFrame((; a = Union{Missing, String}[x for p in values for x in p]))
        r = select(with_columns(df, cast_categorical(col("a"))), ends(col("a"))...)
        @test isequal([only(r[Symbol(n)]) for n in names(r)], expected)
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_sum_empty_and_null_set,
# ::test_horizontal_sum_bool_dtype, ::test_int16_max_12904, ::test_sum_inf_not_nan_25849
@testset "grouped sum of missing, horizontal sum of Bool, small integer min/max, sum with Inf" begin
    df = DataFrame((; a = Union{Missing, Float32}[missing], b = [1]))
    r = collect(agg(group_by(lazy(df), "b"), Polars.sum(col("a"))))
    @test only(r[:a]) === 0.0f0

    r = select(DataFrame((; a = [true, false])), sum_horizontal(col("a")))
    @test collect(r[:a]) == [1, 0]
    @test nonmissingtype(eltype(r[:a])) == UInt32

    for T in (Int16, UInt16)
        df = DataFrame((; a = Union{Missing, T}[missing, 1]))
        r = select(df, alias(Polars.min(col("a")), "min"), alias(Polars.max(col("a")), "max"))
        @test only(r[:min]) == 1
        @test only(r[:max]) == 1
    end

    x = [10.0, missing, 10.0, 10.0, 10.0, 10.0, Inf, 10.0, 10.0]
    r = collect(agg(group_by(lazy(DataFrame((; x, g = fill("X", 9)))), "g"), Polars.sum(col("x"))))
    @test only(r[:x]) === Inf
end

# py-polars: operations/aggregation/test_aggregations.py::test_horizontal_sum_in_group_by_15102,
# ::test_horizontal_mean_in_group_by_15115
@testset "horizontal sum / mean of is_null, then group_by" begin
    x = repeat([missing, "two", missing], 1000)
    y = repeat(["one", "two", missing], 1000)
    q = select(lazy(DataFrame((; x, y, z = x))), alias(sum_horizontal(is_null(col("*"))), "num_null"))
    r = collect(sort(agg(group_by(q, "num_null"), len()), col("num_null")))
    @test collect(r[:num_null]) == [0, 2, 3]
    @test collect(r[:len]) == [1000, 1000, 1000]
    @test all(T -> nonmissingtype(T) == UInt32, Tables.schema(r).types)

    w = repeat([missing, "one", "two", "three"], 1000)
    x = repeat([missing, missing, "two", "three"], 1000)
    y = repeat([missing, missing, missing, "three"], 1000)
    q = select(lazy(DataFrame((; w, x, y, z = fill(missing, 4000)))), alias(mean_horizontal(is_null(col("*"))), "mean_null"))
    r = collect(sort(agg(group_by(q, "mean_null"), len()), col("mean_null")))
    @test collect(r[:mean_null]) == [0.25, 0.5, 0.75, 1.0]
    @test collect(r[:len]) == fill(1000, 4)
end

# py-polars: operations/aggregation/test_aggregations.py::test_horizontal_mean_single_column
@testset "mean_horizontal of a single column, per dtype" begin
    for T in (Bool, UInt8, UInt16, UInt32, UInt64, Int8, Int16, Int32, Int64, Float32, Float64)
        r = collect(select(lazy(DataFrame((; a = T[1, 0]))), mean_horizontal(col("*"))))
        @test collect(r[:a]) == [1.0, 0.0]
        @test nonmissingtype(eltype(r[:a])) == (T == Float32 ? Float32 : Float64)
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_first_last_unit_length_12363,
# ::test_binary_op_agg_context_no_simplify_expr_12423, ::test_group_count_over_null_column_15705,
# ::test_multi_arg_structify_15834
@testset "first / last of an all-missing column, literal and struct aggregations" begin
    df = DataFrame((; a = [1, 2], b = [missing, missing]))
    r = select(
        df, suffix(Polars.first(drop_nulls(col("*"))), "_first"), suffix(Polars.last(drop_nulls(col("*"))), "_last")
    )
    @test names(r) == ["a_first", "b_first", "a_last", "b_last"]
    @test isequal([only(r[Symbol(n)]) for n in names(r)], [1, missing, 2, missing])

    one = lit(Int32(1))
    r = collect(agg(group_by(lazy(DataFrame((; x = [1]))), "x"), alias(one * one, "y")))
    @test (only(r[:x]), only(r[:y])) == (1, 1)
    @test nonmissingtype.(Tables.schema(r).types) == (Int64, Int32)

    df = DataFrame((; a = [1, 1, 2, 2, 3, 3], c = fill(missing, 6)))
    r = collect(agg(group_by(lazy(df), "a"; maintain_order = true), Polars.count(col("c"))))
    @test collect(r[:c]) == [0, 0, 0]

    df = DataFrame(
        (;
            group = [1, 2, 1, 2],
            value = [0.1973209146402105, 0.13380719982405365, 0.6152394463707009, 0.4558767896005155],
        )
    )
    s = as_struct(alias(lit(1), "a"), alias(Polars.sum(col("value")), "value"))
    r = collect(sort(agg(group_by(lazy(df), "group"), s), col("group")))
    @test names(r) == ["group", "a"]
    @test collect(r[:a]) == [(a = 1, value = 0.8125603610109114), (a = 1, value = 0.5896839894245691)]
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

# py-polars: operations/aggregation/test_aggregations.py::test_grouping_hash_14749,
# ::test_min_max_2850, ::test_filter_aggregation_16642
@testset "max over groups and of filtered dates" begin
    df = DataFrame((; grp = repeat(0:250, inner = 4), x = repeat(0:3, 251)))
    r = select(select(df, over(Polars.max(col("x")), col("grp"))), value_counts(col("x")))
    @test collect(r[:x]) == [(x = 3, count = 1004)]

    ids = DataFrame(
        (;
            id = [
                130352432, 130352277, 130352611, 130352833, 130352305, 130352258, 130352764,
                130352475, 130352368, 130352346,
            ],
        )
    )
    r = select(select(ids, shuffle(col("id"); seed = 0)), alias(Polars.min(col("id")), "min"), alias(Polars.max(col("id")), "max"))
    @test (only(r[:min]), only(r[:max])) == (130352258, 130352833)

    datetime = [DateTime(2022, 1, d, 11, m, m == 9 ? 1 : 0) for d in 1:2 for m in 0:9]
    df = DataFrame((; datetime, alpha = repeat(string.('A':'J'), 2), num = repeat(0:9, 2)))
    f = Dt.time(col("datetime")) <= lit(Dates.Time(11, 3))
    q = agg(group_by(lazy(df), Dt.date(col("datetime"))), Polars.max(filter(col("num"), f)))
    r = collect(sort(q, col("datetime")))
    @test collect(r[:datetime]) == [Date(2022, 1, 1), Date(2022, 1, 2)]
    @test collect(r[:num]) == [3, 3]
end

# py-polars: operations/aggregation/test_aggregations.py::test_sort_by_over_single_nulls_first,
# ::test_sort_by_over_single_nulls_last, ::test_sort_by_over_multiple_nulls_first,
# ::test_sort_by_over_multiple_nulls_last
@testset "sort_by with missing values, over one and two keys" begin
    m = missing
    single = DataFrame((; key = [0, 0, 0, 0, 1, 1, 1, 1], value = [2, m, 1, 0, 2, m, 1, 0]))
    multi = DataFrame(
        (;
            key1 = repeat([0, 1], inner = 6), key2 = repeat([0, 1], inner = 3, outer = 2),
            value = [1, m, 0, 1, m, 0, 1, m, 0, m, 1, 0],
        )
    )
    for (nulls_last, run) in ((false, [m, 0, 1]), (true, [0, 1, m]))
        sorted = sort_by(col("*"), col("value"); nulls_last, maintain_order = true)

        r = select(single, over(sorted, col("key")))
        @test collect(r[:key]) == collect(single[:key])
        @test isequal(collect(r[:value]), repeat(nulls_last ? [0, 1, 2, m] : [m, 0, 1, 2], 2))

        r = select(multi, over(sorted, col("key1"), col("key2")))
        @test collect(r[:key1]) == collect(multi[:key1])
        @test collect(r[:key2]) == collect(multi[:key2])
        @test isequal(collect(r[:value]), repeat(run, 4))
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_agg_with_filter_then_cast_23682,
# ::test_agg_with_slice_then_cast_23682
@testset "filter or slice, then cast, inside agg" begin
    lf = lazy(DataFrame((; a = [123, 123], b = [12, 257])))
    for strict in (true, false), inner in (filter(col("b"), col("b") < 256), slice(col("b"), 0, 1))
        r = collect(agg(group_by(lf, "a"), cast(inner, UInt8; strict)))
        @test collect(r[:a]) == [123]
        @test collect.(collect(r[:b])) == [[12]]
        @test nonmissingtype.(Tables.schema(r).types) == (Int64, Vector{Union{Missing, UInt8}})
    end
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
    # WRAPPER: a plain Vector of quantiles is made a column literal rather than a list literal
    @test_broken collect(only(select(df, Polars.quantile(col("x"), [0.25, 0.75]))[:x])) == [2.0, 3.0]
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

# py-polars: operations/aggregation/test_aggregations.py::test_list_aggregation_that_filters_all_data_6017
@testset "diff of a fully filtered column inside agg" begin
    df = DataFrame((; col_to_group_by = [2], flt = [1672740910.967138], col3 = [1]))
    calc = alias(diff(diff(filter(col("flt"), col("col3") == 0)) * 1000), "calc")
    r = collect(agg(group_by(lazy(df), "col_to_group_by"), calc))
    @test nonmissingtype.(Tables.schema(r).types) == (Int64, Vector{Union{Missing, Float64}})
    @test collect(r[:col_to_group_by]) == [2]
    @test collect.(collect(r[:calc])) == [Float64[]]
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

# py-polars: operations/aggregation/test_aggregations.py::test_duration_function_literal,
# ::test_string_par_materialize_8207, ::test_online_variance, ::test_mapped_literal_to_literal_9217
@testset "grouped aggregations: literals in arithmetic, string min, std of all other columns" begin
    df = DataFrame(
        (; A = ["x", "x", "y", "y", "y"], T = [DateTime(2022, m, 1) for m in 1:5], S = [1, 2, 4, 8, 16])
    )
    e = (Polars.max(col("T")) + duration(; seconds = 1)) - col("T")
    r = collect(agg(group_by(lazy(df), "A"; maintain_order = true), e))
    @test collect(r[:A]) == ["x", "y"]
    @test collect.(collect(r[:T])) == [
        [Day(31) + Second(1), Second(1)], [Day(61) + Second(1), Day(30) + Second(1), Second(1)],
    ]

    df = DataFrame((; a = ["a", "b", "d", "c", "e"], b = ["P", "L", "R", "T", "a long string"]))
    r = collect(sort(agg(group_by(lazy(df), "a"), Polars.min(col("b"))), col("a")))
    @test collect(r[:a]) == ["a", "b", "c", "d", "e"]
    @test collect(r[:b]) == ["P", "L", "T", "R", "a long string"]

    df = DataFrame((; id = fill(1, 5), no_nulls = [1, 2, 3, 4, 5], nulls = [1, missing, 3, missing, 5]))
    others = Polars.std(Selectors.as_expr(exclude("id")))
    grouped = collect(agg(group_by(lazy(df), "id"), others))
    whole = select(df, others)
    for r in (grouped, whole)
        @test only(r[:no_nulls]) ≈ std([1, 2, 3, 4, 5])
        @test only(r[:nulls]) ≈ 2.0
    end

    r = collect(
        agg(group_by(lazy(DataFrame((; unique_id = ["a", "b"]))), lit(true)), as_struct(alias(lit("unique_id"), "unique_id")))
    )
    @test collect(r[:literal]) == [true]
    @test collect(r[:unique_id]) == [(unique_id = "unique_id",)]
end

# py-polars: operations/aggregation/test_aggregations.py::test_implode_and_agg
@testset "implode inside agg and over" begin
    df = DataFrame((; type = ["water", "fire", "water", "earth"]))
    for e in (Polars.first(implode(col("type"))), Lists.head(implode(col("type")), 5))
        r = collect(agg(group_by(lazy(df), "type"; maintain_order = true), alias(e, "foo")))
        @test collect(r[:type]) == ["water", "fire", "earth"]
        @test collect.(collect(r[:foo])) == [["water", "water"], ["fire"], ["earth"]]
    end
    r = select(df, over(Lists.head(implode(col("type")), 1), col("type")))
    @test collect.(collect(r[:type])) == [["water"], ["fire"], ["water"], ["earth"]]
end

# py-polars: operations/aggregation/test_aggregations.py::test_group_by_categorical_min_max_25906,
# ::test_grouped_minmax_after_reverse_on_sorted_column_26141
@testset "grouped min / max of a categorical and of a reversed sorted column" begin
    df = select(DataFrame((; a = ["a", "b"])), alias(cast_categorical(col("a")), "cat"), alias(lit(1), "g"))
    for (f, expected) in ((Polars.min, "a"), (Polars.max, "b"))
        @test only(collect(agg(group_by(lazy(df), "g"), f(col("cat"))))[:cat]) == expected
    end
    s = sort(DataFrame((; a = [0, 1, 2])), col("a"))
    for (f, expected) in ((Polars.max, 2), (Polars.min, 0))
        r = collect(agg(group_by(lazy(s), lit(Int32(1))), f(Polars.reverse(col("a")))))
        @test (only(r[:literal]), only(r[:a])) == (1, expected)
        @test nonmissingtype(Tables.schema(r).types[1]) == Int32
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_agg_invalid_same_engines_behavior
@testset "aggregations agree between the engines, or fail on both" begin
    path = joinpath(mktempdir(), "int128.csv")
    write(path, "a\n100000000000000000000\n")
    ten(e) = select(DataFrame((; a = [10])), e)
    frames = [
        select(DataFrame((; x = Int32[10])), alias(concat_arr(col("x")), "a")),
        select(DataFrame((; x = Int32[1])), alias(as_struct(alias(col("x"), "a")), "a")),
        DataFrame((; a = [true])),
        select(DataFrame((; a = ["a"])), cast_categorical(col("a"))),
        select(DataFrame((; a = ["a"])), cast(col("a"), Vector{UInt8})),
        DataFrame((; a = ["a"])),
        DataFrame((; a = Int32[10])),
        DataFrame((; a = Float16[10])),
        DataFrame((; a = Float32[10])),
        DataFrame((; a = [10.0])),
        read_csv(path),
        DataFrame((; a = [missing])),
        ten(cast_decimal(col("a"), 38, 0)),
        DataFrame((; a = [DateTime(2024, 3, 5, 12)])),
        DataFrame((; a = [Date(2024, 3, 5)])),
        DataFrame((; a = [Second(10)])),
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
        # both skipped upstream too: polars#24509, and no streaming std / var of durations
        name in ("any", "all") && df === frames[2] && continue
        name in ("std", "var") && df === last(frames) && continue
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
        DataFrame((; a = ["a"])),
    ]
    a = col("*")
    for df in frames, e in (Polars.sum(a), mean(a), median(a), Polars.std(a), Polars.var(a), Polars.quantile(a, 0.5), cum_sum(a))
        for engine in (:in_memory, :streaming)
            q = select(lazy(df), e)
            @test_throws PolarsError collect(q; engine)
        end
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_single, ::test_single_empty,
# ::test_item_too_many, ::test_item_on_groups, ::test_item_on_groups_empty,
# ::test_item_on_groups_too_many
@testset "item over whole columns, groups and lists, on both engines" begin
    one = DataFrame(
        (;
            i = [1], f = [NaN], b = [missing], s = ["x"], l = [[1, 2]], d = [Date(2024, 1, 1)],
            dt = [DateTime(2024, 1, 1)], dur = [Second(1)], t = [(a = 1, b = "q")],
        )
    )
    k = DataFrame((; col0 = [7], col1 = ["x"], col2 = [2.5]))
    item_of_list = Lists.agg(col("*"), Polars.item(element()))
    for engine in (:in_memory, :streaming)
        r = collect(select(lazy(one), Polars.item(col("*"))); engine)
        @test sprint(show, r) == sprint(show, one)
        for df in (slice(one, 0, 0), concat([one, one]))
            q = select(lazy(df), Polars.item(col("*")))
            @test_throws PolarsError collect(q; engine)
        end

        q = agg(group_by(lazy(with_columns(k, alias(col("col0"), "key"))), "col0"), Polars.item(col("*")))
        r = collect(q; engine)
        @test names(r) == ["col0", "col1", "col2", "key"]
        @test [only(r[Symbol(n)]) for n in names(r)] == [7, "x", 2.5, 7]

        for l in ([Int[]], [[1, 2, 3]])
            q = select(lazy(DataFrame((; col0 = l))), item_of_list)
            @test_throws PolarsError collect(q; engine)
        end
        r = collect(select(lazy(DataFrame((; col0 = [[4]]))), item_of_list); engine)
        @test only(r[:col0]) == 4
    end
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
        for null_endpoints in (false, true), ignore_nulls in (false, true)
            df = null_endpoints ? concat([head(null, 1), s, head(null, 1)]) : s
            a = ignore_nulls ? drop_nulls(col("a")) : col("a")
            for (f, value) in ((Polars.first, first_value), (Polars.last, last_value))
                r = select(df, f(a))
                @test isequal(collect(r[:a]), [null_endpoints && !ignore_nulls ? missing : value])
                @test nonmissingtype(Tables.schema(r).types[1]) == nonmissingtype(Tables.schema(s).types[1])
            end
        end
    end

    # an Array column can't be read, so its elements are
    s = select(DataFrame((; x = Int16[1, 3], y = Int16[2, 4])), alias(concat_arr(col("x"), col("y")), "a"))
    null = select(s, alias(when(lit(false), col("a"), lit(missing)), "a"))
    for null_endpoints in (false, true), ignore_nulls in (false, true)
        df = null_endpoints ? concat([head(null, 1), s, head(null, 1)]) : s
        a = ignore_nulls ? drop_nulls(col("a")) : col("a")
        for (f, value) in ((Polars.first, [1, 2]), (Polars.last, [3, 4]))
            r = select(df, f(a))
            if null_endpoints && !ignore_nulls
                @test only(select(r, null_count(col("a")))[:a]) == 1
            else
                @test collect(explode(r, "a")[:a]) == value
            end
        end
    end

    s = select(DataFrame((; f0 = ["c0"])), alias(as_struct(cast_categorical(col("f0"))), "a"))
    for engine in (:in_memory, :streaming)
        @test collect(collect(select(lazy(s), Polars.first(col("*"))); engine)[:a]) == [(f0 = "c0",)]
    end
end

# py-polars: operations/aggregation/test_aggregations.py::test_unordered_implode_reduction_27373
@testset "grouped unique with the streaming engine, per dtype" begin
    dates = [Date(2020, 1, 1), Date(2020, 1, 2), Date(2020, 1, 2)]
    text = ["A", "B", "B"]
    for (values, convert, expected) in (
            (Int32[1, 2, 2], col("val"), [[1, 2], [2]]),
            ([true, false, false], col("val"), [[false, true], [false]]),
            (dates, col("val"), [dates[1:2], dates[3:3]]),
            ([1, 2, 2], cast_decimal(col("val"), 38, 0), [[1, 2], [2]]),
            (text, cast_categorical(col("val")), [["A", "B"], ["B"]]),
            (text, col("val"), [["A", "B"], ["B"]]),
            (text, cast(col("val"), Vector{UInt8}), [[b"A", b"B"], [b"B"]]),
        )
        df = with_columns(DataFrame((; group = ["a", "a", "b"], val = values)), alias(convert, "val"))
        r = collect(agg(group_by(lazy(df), "group"), Base.unique(col("val"))); engine = :streaming)
        r = sort(r, col("group"))
        # decimals can't be read into Julia
        eltype(values) == Int && (r = select(r, col("group"), Lists.agg(col("val"), cast(element(), Int64))))
        @test collect(r[:group]) == ["a", "b"]
        @test sort.(collect.(collect(r[:val]))) == expected
    end
end

# py-polars: operations/aggregation/test_vertical.py::test_all_expr, ::test_any_expr,
# ::test_alias_for_col_agg_bool, ::test_alias_for_col_agg
@testset "column aggregations by name and by regex" begin
    df = DataFrame((; nrs = [1, 2, 3, 4, 5, missing]))
    @test isequal(collect(select(df, col("*"))[:nrs]), [1, 2, 3, 4, 5, missing])
    r = select(with_columns(fruits_cars_df(), cast(col("A"), Bool)), any(col("A")))
    @test only(r[:A]) === true

    values(r) = [n => collect(r[Symbol(n)]) for n in names(r)]
    df = DataFrame((; a = [true, false], b = [true, true]))
    for (name, f, expected) in (
            ("a", all, ["a" => [false]]), ("a", any, ["a" => [true]]),
            ("^a|b\$", all, ["a" => [false], "b" => [true]]), ("^a|b\$", any, ["a" => [true], "b" => [true]]),
        )
        @test values(select(df, f(col(name)))) == expected
    end

    df = DataFrame((; a = [1, 4], b = [3, 2]))
    for (f, a, b) in (
            (Polars.min, [1], [2]), (Polars.max, [4], [3]), (Polars.sum, [5], [5]), (cum_sum, [1, 5], [3, 5]),
        )
        @test values(select(df, f(col("a")))) == ["a" => a]
        @test values(select(df, f(col("^a|b\$")))) == ["a" => a, "b" => b]
    end
end

# py-polars: operations/aggregation/test_vertical.py::test_mean_overflow,
# ::test_deep_subexpression_f32_schema_7129
@testset "mean of many values; Float32 stays Float32 through aggregations" begin
    df = DataFrame((; value = repeat(500:1039, 9260)))
    for df in (df, with_columns(df, cast(col("value"), Int32)))
        @test with_columns(df, mean(col("value")))[:value][1] ≈ 769.5
    end

    df = DataFrame((; a = Float32[1.1, 2.3, 3.4, 4.5]))
    for e in (
            col("a") - median(col("a")),
            # python's 0.001 takes the column's type, a Julia literal has its own
            (col("a") - mean(col("a"))) / (Polars.std(col("a")) + 0.001f0),
        )
        @test nonmissingtype.(Tables.schema(with_columns(df, e)).types) == (Float32,)
    end
end

# py-polars: operations/test_has_nulls.py::test_has_nulls_series_no_nulls, ::test_has_nulls_expr_no_nulls,
# ::test_has_nulls_series_parametric, ::test_has_nulls_expr_parametric, ::test_has_nulls_series,
# ::test_has_nulls_expr
@testset "has_nulls agrees with null_count and is_null, per dtype" begin
    m = missing
    for (values, expected) in (
            ([1, 2, m], true), ([1, 2], false), ([true, false, m], true), (Int[], false),
            (Union{Missing, Int}[m], true), ([[1], m], true), (["a"], false), ([1.0, NaN], false), ([m, m], true),
        )
        q = select(
            lazy(DataFrame((; a = values))), alias(has_nulls(col("a")), "has"),
            alias(null_count(col("a")) > 0, "count"), alias(any(is_null(col("a"))), "any"),
        )
        r = collect(q)
        @test [only(r[n]) for n in (:has, :count, :any)] == fill(expected, 3)
    end
    r = select(DataFrame((; a = [1, 2, m], b = ["x", "y", "z"])), has_nulls(col("*")))
    @test names(r) == ["a", "b"]
    @test (only(r[:a]), only(r[:b])) === (true, false)
end

# py-polars: operations/test_has_nulls.py::test_has_nulls_group_by, ::test_has_nulls_group_by_no_nulls,
# ::test_has_nulls_group_by_literal, ::test_has_nulls_streaming_group_by,
# ::test_has_nulls_streaming_group_by_no_nulls
@testset "has_nulls per group, on both engines" begin
    m = missing
    function check(g, x, expected)
        q = agg(group_by(lazy(DataFrame((; g, x))), "g"), has_nulls(col("x")))
        for engine in (:in_memory, :streaming)
            r = sort(collect(q; engine), col("g"))
            @test collect(r[:g]) == sort(unique(g))
            @test collect(r[:x]) == expected
        end
        return
    end
    check(["a", "a", "b", "b", "c", "c", "d"], [1, m, 2, 3, m, m, 4], [true, false, true, false])
    check(["a", "a", "b", "b"], [1, 2, 3, 4], [false, false])
    check(["a", "b", "a", "b", "c", "c", "d", "d"], [m, 1, 2, 3, m, m, 4, 5], [true, false, true, false])
    check(["a", "b", "a", "b"], [1, 2, 3, 4], [false, false])

    q = agg(
        group_by(lazy(DataFrame((; g = ["a", "a", "b"]))), "g"), alias(has_nulls(lit(m)), "has_nulls"),
        alias(has_nulls(lit(1)), "has_no_nulls"),
    )
    r = collect(sort(q, col("g")))
    @test collect(r[:has_nulls]) == [true, true]
    @test collect(r[:has_no_nulls]) == [false, false]
end
