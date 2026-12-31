# Curried (Fix2-style) forms enabling `|>` composition, e.g. `col("x") |> top_k(3)`, mirroring
# Python polars' fluent `.method(...)` style. Each testset checks the curried form agrees with
# the non-curried form on the same fixture.

@testset "curried top-level: fill_nan / pct_change" begin
    df = DataFrame((; y = [1.0, NaN, 3.0], z = [1, 2, 3]))

    r_direct3 = select(df, alias(fill_nan(col("y"), lit(0.0)), "fn"))
    r_curried3 = select(df, alias(col("y") |> fill_nan(0.0), "fn"))
    @test r_direct3[:fn] == r_curried3[:fn]

    r_direct5 = select(df, alias(pct_change(col("z"), lit(1)), "pc"))
    r_curried5 = select(df, alias(col("z") |> pct_change(1), "pc"))
    @test isequal(r_direct5[:pc], r_curried5[:pc])
end

@testset "curried top-level: clip / replace_strict / top_k / sample_n / sample_frac" begin
    df = DataFrame((; x = [1, 2, 3, 4]))

    r_direct = select(df, alias(clip(col("x"), 2, 3), "c"))
    r_curried = select(df, alias(col("x") |> clip(2, 3), "c"))
    @test r_direct[:c] == r_curried[:c] == [2, 2, 3, 3]

    r_direct2 = select(df, alias(replace_strict(col("x"), [1, 2], [10, 20]; default = -1), "rs"))
    r_curried2 = select(df, alias(col("x") |> replace_strict([1, 2], [10, 20]; default = -1), "rs"))
    @test r_direct2[:rs] == r_curried2[:rs] == [10, 20, -1, -1]

    r_direct4 = select(df, alias(top_k(col("x"), 2), "tk"))
    r_curried4 = select(df, alias(col("x") |> top_k(2), "tk"))
    @test sort(r_direct4[:tk]) == sort(r_curried4[:tk]) == [3, 4]

    r_direct5 = select(df, alias(sample_n(col("x"), 2; seed = 1), "sn"))
    r_curried5 = select(df, alias(col("x") |> sample_n(2; seed = 1), "sn"))
    @test r_direct5[:sn] == r_curried5[:sn]

    r_direct6 = select(df, alias(sample_frac(col("x"), 0.5; seed = 1), "sf"))
    r_curried6 = select(df, alias(col("x") |> sample_frac(0.5; seed = 1), "sf"))
    @test r_direct6[:sf] == r_curried6[:sf]
end

@testset "curried Lists: get / contains / head" begin
    df = DataFrame((; l = [[1, 2, 3], [4, 5]]))

    r_direct = select(df, alias(Lists.get(col("l"), lit(0)), "g"))
    r_curried = select(df, alias(col("l") |> Lists.get(0), "g"))
    @test r_direct[:g] == r_curried[:g] == [1, 4]

    r_direct2 = select(df, alias(Lists.contains(col("l"), lit(2)), "c"))
    r_curried2 = select(df, alias(col("l") |> Lists.contains(2), "c"))
    @test r_direct2[:c] == r_curried2[:c] == [true, false]
end

@testset "curried Strings: binary namespace ops" begin
    df = DataFrame((; s = ["hello world", "foo bar", "baz"]))

    @test select(df, alias(col("s") |> Strings.ends_with("bar"), "r"))[:r] ==
        select(df, alias(Strings.ends_with(col("s"), lit("bar")), "r"))[:r] ==
        [false, true, false]

    @test select(df, alias(col("s") |> Strings.contains_literal("foo"), "r"))[:r] ==
        select(df, alias(Strings.contains_literal(col("s"), lit("foo")), "r"))[:r] ==
        [false, true, false]

    @test select(df, alias(col("s") |> Strings.strip_prefix("hello "), "r"))[:r] ==
        select(df, alias(Strings.strip_prefix(col("s"), lit("hello ")), "r"))[:r]

    @test select(df, alias(col("s") |> Strings.strip_suffix("bar"), "r"))[:r] ==
        select(df, alias(Strings.strip_suffix(col("s"), lit("bar")), "r"))[:r]

    @test select(df, alias(col("s") |> Strings.strip_chars("bz"), "r"))[:r] ==
        select(df, alias(Strings.strip_chars(col("s"), lit("bz")), "r"))[:r]

    r1 = select(df, alias(col("s") |> Strings.split(" "), "r"))
    r2 = select(df, alias(Strings.split(col("s"), lit(" ")), "r"))
    @test collect(r1[:r][1]) == collect(r2[:r][1]) == ["hello", "world"]

    @test select(df, alias(col("s") |> Strings.extract_all("\\w+"), "r"))[:r] ==
        select(df, alias(Strings.extract_all(col("s"), lit("\\w+")), "r"))[:r]

    df_pad = DataFrame((; n = ["1", "22", "333"]))
    @test select(df_pad, alias(col("n") |> Strings.zfill(5), "r"))[:r] ==
        select(df_pad, alias(Strings.zfill(col("n"), lit(5)), "r"))[:r] ==
        ["00001", "00022", "00333"]
end

@testset "curried Strings: hand-written ops (contains, slice, replace, replace_all, extract, count_matches)" begin
    df = DataFrame((; s = ["hello world", "foo bar", "baz"]))

    r_direct = select(df, alias(Strings.contains(col("s"), lit("^h")), "r"))
    r_curried = select(df, alias(col("s") |> Strings.contains("^h"), "r"))
    @test r_direct[:r] == r_curried[:r] == [true, false, false]

    r_direct2 = select(df, alias(Strings.slice(col("s"), lit(0), lit(3)), "r"))
    r_curried2 = select(df, alias(col("s") |> Strings.slice(0, 3), "r"))
    @test r_direct2[:r] == r_curried2[:r] == ["hel", "foo", "baz"]

    r_direct3 = select(df, alias(Strings.replace(col("s"), lit("o"), lit("0")), "r"))
    r_curried3 = select(df, alias(col("s") |> Strings.replace("o", "0"), "r"))
    @test r_direct3[:r] == r_curried3[:r]

    r_direct4 = select(df, alias(Strings.replace_all(col("s"), lit("a"), lit("A")), "r"))
    r_curried4 = select(df, alias(col("s") |> Strings.replace_all("a", "A"), "r"))
    @test r_direct4[:r] == r_curried4[:r]

    r_direct5 = select(df, alias(Strings.extract(col("s"), lit("(\\w+)"), 1), "r"))
    r_curried5 = select(df, alias(col("s") |> Strings.extract("(\\w+)", 1), "r"))
    @test r_direct5[:r] == r_curried5[:r] == ["hello", "foo", "baz"]
    patterns = DataFrame((; s = ["ab 12", "cd 34"], p = [raw"(\d+)", raw"([a-z]+)"]))
    @test values_of(patterns, col("s") |> Strings.extract(col("p"), 1)) == ["12", "cd"]

    r_direct6 = select(df, alias(Strings.count_matches(col("s"), lit("o")), "r"))
    r_curried6 = select(df, alias(col("s") |> Strings.count_matches("o"), "r"))
    @test r_direct6[:r] == r_curried6[:r] == [2, 2, 0]
end

# `filter(f)` of Base has the predicate and the values the other way round.
@testset "curried filter" begin
    df = DataFrame((; paid = [true, true, false, false], vip = [true, true, true, missing], x = [4, 3, 2, 1]))
    values(e) = values_of(df, e)
    @test values(col("paid") |> filter(col("vip"))) == values(filter(col("paid"), col("vip"))) == [true, true, false]
    @test values(col("x") |> filter(col("x") > 1) |> sum) == [9]
    @test values(Selectors.by_name("x") |> filter(Selectors.by_name("paid"))) == [4, 3]
    for frame in (df, lazy(df))
        @test collect(collect(lazy(frame |> filter(col("x") < 3)))["x"]) == [2, 1]
    end
    # several predicates, as in Python
    x, vip = col("x"), col("vip")
    for piped in (x |> filter([x > 1, vip]), x |> filter((x > 1, vip)), x |> filter((x > 1) & vip))
        @test values(piped) == [4, 3, 2]
    end
    for e in (filter(x, x > 1, vip), filter(x, [x > 1, vip]), filter(x, (x > 1, vip)), filter(x, x > 1, "vip"), filter(x, view([x > 1, vip], 1:2)))
        @test values(e) == [4, 3, 2]
    end
    @test values(filter(x, split("paid,x", ',')[1])) == [4, 3] == values(filter(x, "paid"))
    for frame in (df, lazy(df)), several in ([x > 1, vip], (x > 1, vip))
        @test collect(collect(lazy(filter(frame, several)))["x"]) == [4, 3, 2] == collect(collect(lazy(frame |> filter(several)))["x"])
    end
    for mask in ([true, false, true, true], trues(4), (true, false, true, true))
        @test_throws "use lit(mask)" filter(x, mask)
        @test_throws "use lit(mask)" filter(df, mask)
    end
    out = agg(group_by(df, "paid"; maintain_order = true), col("x") |> filter(col("vip")) |> sum)
    @test collect(out["x"]) == [7, 2]
end

@testset "curried top-level: arg_sort / rank / value_counts / interpolate / cum_*" begin
    df = DataFrame((; g = ["a", "a", "b"], x = [3, 1, 2]))

    r_direct = select(df, alias(arg_sort(col("x"); descending = true), "as"))
    r_curried = select(df, alias(col("x") |> arg_sort(descending = true), "as"))
    @test r_direct[:as] == r_curried[:as]

    r_direct2 = select(df, alias(rank(col("x"); method = :ordinal), "rk"))
    r_curried2 = select(df, alias(col("x") |> rank(method = :ordinal), "rk"))
    @test r_direct2[:rk] == r_curried2[:rk]

    r_direct3 = select(df, alias(value_counts(col("g"); sort = true), "vc"))
    r_curried3 = select(df, alias(col("g") |> value_counts(sort = true), "vc"))
    @test collect(r_direct3[:vc]) == collect(r_curried3[:vc])

    dfi = DataFrame((; y = [missing, 1.0, missing, 4.0]))
    r_direct4 = select(dfi, alias(interpolate(col("y"); method = :nearest), "i"))
    r_curried4 = select(dfi, alias(col("y") |> interpolate(method = :nearest), "i"))
    @test isequal(r_direct4[:i], r_curried4[:i])

    r_direct5 = select(df, alias(cum_sum(col("x"); reverse = true), "cs"))
    r_curried5 = select(df, alias(col("x") |> cum_sum(reverse = true), "cs"))
    @test r_direct5[:cs] == r_curried5[:cs]

    r_direct6 = select(df, alias(cum_max(col("x")), "cm"))
    r_curried6 = select(df, alias(col("x") |> cum_max(), "cm"))
    @test r_direct6[:cm] == r_curried6[:cm]

    r_direct7 = select(df, alias(cum_prod(col("x")), "cp"))
    r_curried7 = select(df, alias(col("x") |> cum_prod(), "cp"))
    @test r_direct7[:cp] == r_curried7[:cp]

    r_direct8 = select(df, alias(cum_min(col("x")), "cn"))
    r_curried8 = select(df, alias(col("x") |> cum_min(), "cn"))
    @test r_direct8[:cn] == r_curried8[:cn]

    r_direct9 = select(df, alias(cum_count(col("x")), "cc"))
    r_curried9 = select(df, alias(col("x") |> cum_count(), "cc"))
    @test r_direct9[:cc] == r_curried9[:cc]
end

@testset "curried Strings: to_date / to_datetime" begin
    df = DataFrame((; d = ["2024-01-15", "2024-06-30"]))

    r_direct = select(df, alias(Strings.to_date(col("d")), "date"))
    r_curried = select(df, alias(col("d") |> Strings.to_date(), "date"))
    @test collect(r_direct[:date]) == collect(r_curried[:date])

    df2 = DataFrame((; d = ["2024-01-15 09:30:00", "2024-06-30 14:00:00"]))
    r_direct2 = select(df2, alias(Strings.to_datetime(col("d")), "dt"))
    r_curried2 = select(df2, alias(col("d") |> Strings.to_datetime(), "dt"))
    @test collect(r_direct2[:dt]) == collect(r_curried2[:dt])

    # the defaults are strict and exact
    for parse in (Strings.to_date, Strings.to_datetime), value in ("nothing", "2024-01-15x")
        @test_throws PolarsError select(DataFrame((; d = [value])), col("d") |> parse(; format = "%Y-%m-%d"))
    end
end

@testset "curried Dt: truncate / round / offset_by / strftime" begin
    df = DataFrame((; d = [Date(2024, 1, 15), Date(2024, 6, 30)]))

    r_direct = select(df, alias(Dt.truncate(col("d"), lit("1mo")), "r"))
    r_curried = select(df, alias(col("d") |> Dt.truncate("1mo"), "r"))
    @test r_direct[:r] == r_curried[:r] == [Date(2024, 1, 1), Date(2024, 6, 1)]

    r_direct2 = select(df, alias(Dt.offset_by(col("d"), lit("1d")), "r"))
    r_curried2 = select(df, alias(col("d") |> Dt.offset_by("1d"), "r"))
    @test r_direct2[:r] == r_curried2[:r] == [Date(2024, 1, 16), Date(2024, 7, 1)]

    r_direct3 = select(df, alias(Dt.round(col("d"), lit("1mo")), "r"))
    r_curried3 = select(df, alias(col("d") |> Dt.round("1mo"), "r"))
    @test r_direct3[:r] == r_curried3[:r]

    r_direct4 = select(df, alias(Dt.strftime(col("d"), "%Y-%m"), "r"))
    r_curried4 = select(df, alias(col("d") |> Dt.strftime("%Y-%m"), "r"))
    @test r_direct4[:r] == r_curried4[:r] == ["2024-01", "2024-06"]
end

@testset "curried rolling / is_between / skew / kurtosis" begin
    df = DataFrame((; x = collect(1.0:6.0), a = [1, 2, 3, 4, 5, 6]))
    # `x` is symmetric, so its skew is exactly 0.0 and bias correction (a scale factor) cannot
    # change it -- asymmetric data is required to show `bias` having any effect
    df_skewed = DataFrame((; x = [1.0, 2.0, 3.0, 2.0, 2.0, 3.0, 0.0]))
    one_skewed(e) = only(select(df_skewed, alias(e, "r"))[:r])
    vec(e) = values_of(df, e)
    one(e) = only(select(df, alias(e, "r"))[:r])

    @testset "rolling: curried == direct, for every op and every keyword" begin
        # results carry `missing`, so compare with isequal -- `==` against a missing-bearing
        # vector evaluates to `missing`, which @test reports as non-boolean rather than failing
        for (c, d) in (
                (col("x") |> rolling_mean(3), rolling_mean(col("x"), 3)),
                (col("x") |> rolling_sum(3), rolling_sum(col("x"), 3)),
                (col("x") |> rolling_min(3), rolling_min(col("x"), 3)),
                (col("x") |> rolling_max(3), rolling_max(col("x"), 3)),
                (col("x") |> rolling_std(3), rolling_std(col("x"), 3)),
                (col("x") |> rolling_var(3), rolling_var(col("x"), 3)),
                # min_samples
                (col("x") |> rolling_mean(3; min_samples = 1), rolling_mean(col("x"), 3; min_samples = 1)),
                # center
                (col("x") |> rolling_mean(3; center = true), rolling_mean(col("x"), 3; center = true)),
                # ddof, std/var only
                (col("x") |> rolling_std(3; ddof = 0), rolling_std(col("x"), 3; ddof = 0)),
                (col("x") |> rolling_var(3; ddof = 0), rolling_var(col("x"), 3; ddof = 0)),
                # several keywords at once
                (
                    col("x") |> rolling_var(4; min_samples = 2, center = true, ddof = 0),
                    rolling_var(col("x"), 4; min_samples = 2, center = true, ddof = 0),
                ),
            )
            @test isequal(vec(c), vec(d))
        end
    end

    @testset "ewm_*, sort_by, arg_sort and replace_n: the same defaults" begin
        gaps = DataFrame((; x = [1.0, missing, 3.0, 2.0], i = [2, missing, 1, 3], s = ["a", "1", "a.b", "."]))
        for (c, d, expected) in (
                (ewm_mean(; alpha = 0.5), e -> ewm_mean(e; alpha = 0.5), [1.0, missing, 13 / 5, 29 / 13]),
                (ewm_std(; alpha = 0.5), e -> ewm_std(e; alpha = 0.5), [missing, missing, sqrt(2), sqrt(7 / 11)]),
                (ewm_std(; alpha = 0.5, bias = true), e -> ewm_std(e; alpha = 0.5, bias = true), [0.0, missing, 0.8, sqrt(56 / 169)]),
                (ewm_var(; alpha = 0.5, bias = true), e -> ewm_var(e; alpha = 0.5, bias = true), [0.0, missing, 0.64, 56 / 169]),
                (ewm_var(; alpha = 0.5), e -> ewm_var(e; alpha = 0.5), [missing, missing, 2.0, 7 / 11]),
            )
            @test approx_or_missing(collect(select(gaps, col("x") |> c)[1]), expected)
            @test approx_or_missing(collect(select(gaps, d(col("x")))[1]), expected)
        end
        for (c, d, expected) in (
                (col("x") |> sort_by("i"), sort_by(col("x"), "i"), [missing, 3.0, 1.0, 2.0]),
                (col("i") |> arg_sort(), arg_sort(col("i")), [1, 2, 0, 3]),
                (col("s") |> Strings.replace_n(".", "-", 1), Strings.replace_n(col("s"), ".", "-", 1), ["-", "-", "-.b", "-"]),
                (
                    col("s") |> Strings.replace_n(".", "-", 1; literal = true), Strings.replace_n(col("s"), ".", "-", 1; literal = true),
                    ["a", "1", "a-b", "-"],
                ),
            )
            @test isequal(collect(select(gaps, c)[1]), expected)
            @test isequal(collect(select(gaps, d)[1]), expected)
        end
    end

    @testset "is_between: curried == direct, with a closed mode" begin
        @test vec(col("a") |> is_between(2, 4; closed = :left)) == vec(is_between(col("a"), 2, 4; closed = :left))
    end

    @testset "skew / kurtosis: curried == direct, including keywords" begin
        # on skewed data the curried keyword must actually change the result, and match upstream
        @test one_skewed(col("x") |> skew()) ≈ -0.5953924651018018
        @test one_skewed(col("x") |> skew(; bias = false)) ≈ -0.7717168360221258
        @test one_skewed(col("x") |> skew()) != one_skewed(col("x") |> skew(; bias = false))

        @test one(col("x") |> Polars.kurtosis()) == one(Polars.kurtosis(col("x")))
        @test one(col("x") |> Polars.kurtosis(; fisher = false)) ==
            one(Polars.kurtosis(col("x"); fisher = false))
        @test one(col("x") |> Polars.kurtosis(; bias = false)) ==
            one(Polars.kurtosis(col("x"); bias = false))
        # fisher = false is Pearson's definition, exactly 3.0 higher
        @test one(col("x") |> Polars.kurtosis(; fisher = false)) ≈
            one(col("x") |> Polars.kurtosis()) + 3.0
    end
end

@testset "two-argument functions take a plain value like their curried forms do" begin
    df = DataFrame((; m = [1, missing, 3], s = ["a-b", "b", "c"], g = [1, 1, 2], h = [1, 2, 2], l = [[1, 2, 3], [4], [5, 6]]))
    vals(e) = values_of(df, e)
    for (direct, curried) in (
            (fill_null(col("m"), 0), col("m") |> fill_null(0)),
            (Polars.shift(col("g"), 1), col("g") |> Polars.shift(1)),
            (is_in(col("g"), [1, 5]), col("g") |> is_in([1, 5])),
            (Strings.starts_with(col("s"), "a"), col("s") |> Strings.starts_with("a")),
            (Strings.head(col("s"), 1), col("s") |> Strings.head(1)),
            (Strings.tail(col("s"), 1), col("s") |> Strings.tail(1)),
            (Strings.replace_n(col("s"), "-", "é", 1), col("s") |> Strings.replace_n("-", "é", 1)),
            (Strings.splitn(col("s"), "-", 2), col("s") |> Strings.splitn("-", 2)),
            (Strings.split_exact(col("s"), "-", 1), col("s") |> Strings.split_exact("-", 1)),
            (Lists.head(col("l"), 2), col("l") |> Lists.head(2)),
            (Lists.tail(col("l"), 2), col("l") |> Lists.tail(2)),
            (Lists.shift(col("l"), 1), col("l") |> Lists.shift(1)),
        )
        @test isequal(vals(direct), vals(curried))
    end
    @test vals(fill_null(col("m"), 0)) == [1, 0, 3]
    @test vals(gt(col("g"), 1)) == [false, false, true]
    @test vals(is_in(col("g"), [1, 5])) == [true, true, false]

    # vectors of names, as the direct forms accept
    @test vals(Polars.sum(col("m")) |> over(["g", "h"])) == [1, 0, 3]
    @test isequal(vals(col("m") |> sort_by(["g", "h"]; rev = [true, false])), [3, 1, missing])
end

@testset "the piped form makes the same expression: $name" for (name, piped, direct) in (
        ("head", head(2), x -> head(x, 2)), ("limit", limit(2), x -> limit(x, 2)),
        ("slice", slice(1), x -> slice(x, 1)), ("slice with a length", slice(1, 2), x -> slice(x, 1, 2)),
        ("gather", gather([2, 0]), x -> gather(x, [2, 0])), ("gather of a column", gather(col("i")), x -> gather(x, col("i"))),
        ("gather_every", gather_every(2; offset = 1), x -> gather_every(x, 2; offset = 1)),
        ("extend_constant", extend_constant(0, 2), x -> extend_constant(x, 0, 2)),
        ("shift_and_fill", shift_and_fill(1, 0), x -> shift_and_fill(x, 1, 0)),
        ("flatten", flatten(; keep_nulls = false), x -> flatten(x; keep_nulls = false)),
        ("explode", explode(; empty_as_null = false), x -> explode(x; empty_as_null = false)),
        ("item", Polars.item(; allow_empty = true), x -> Polars.item(x; allow_empty = true)),
        ("top_k_by", top_k_by(2, "y", "z"; rev = [true, false]), x -> top_k_by(x, 2, "y", "z"; rev = [true, false])),
        ("bottom_k_by", bottom_k_by(2, "y"), x -> bottom_k_by(x, 2, "y")),
        ("Strings.join", Strings.join("-"; ignore_nulls = false), x -> Strings.join(x, "-"; ignore_nulls = false)),
        ("Lists.apply", Lists.apply(element() * 2), x -> Lists.apply(x, element() * 2)), ("Lists.agg", Lists.agg(sum(element())), x -> Lists.agg(x, sum(element()))),
        ("Lists.gather", Lists.gather([0, -1]; null_on_oob = true), x -> Lists.gather(x, [0, -1]; null_on_oob = true)),
        ("Lists.gather_every", Lists.gather_every(2; offset = 1), x -> Lists.gather_every(x, 2; offset = 1)),
        ("Lists.sample_n", Lists.sample_n(2; seed = 1), x -> Lists.sample_n(x, 2; seed = 1)),
        ("Lists.sample_fraction", Lists.sample_fraction(0.5; seed = 1), x -> Lists.sample_fraction(x, 0.5; seed = 1)),
        ("Lists.any", Lists.any(; ignore_nulls = false), x -> Lists.any(x; ignore_nulls = false)), ("Lists.all", Lists.all(; ignore_nulls = false), x -> Lists.all(x; ignore_nulls = false)),
        ("Lists.to_array", Lists.to_array(2), x -> Lists.to_array(x, 2)),
        ("Arrays.apply", Arrays.apply(element(); as_list = true), x -> Arrays.apply(x, element(); as_list = true)), ("Arrays.agg", Arrays.agg(sum(element())), x -> Arrays.agg(x, sum(element()))),
        ("Arrays.any", Arrays.any(; ignore_nulls = false), x -> Arrays.any(x; ignore_nulls = false)), ("Arrays.all", Arrays.all(; ignore_nulls = false), x -> Arrays.all(x; ignore_nulls = false)),
        ("Arrays.to_struct", Arrays.to_struct(["a", "b"]), x -> Arrays.to_struct(x, ["a", "b"])),
    )
    @test repr(col("x") |> piped) == repr(direct(col("x")))
    @test repr(col("x") |> piped) != repr(col("x"))
end

@testset "piped forms on frames" begin
    df = DataFrame((; x = 1:5, l = [[i, 2i] for i in 1:5]))
    @test columns_of(df |> head(2)) == columns_of(df |> slice(0, 2)) == columns_of(head(df, 2))
    @test collect(lazy(df) |> slice(3))[:x] == [4, 5]
    @test values_of(df, col("l") |> Lists.apply(element() * 2)) == [[2i, 4i] for i in 1:5]
    @test values_of(df, col("x") |> gather([4, 0])) == [5, 1]
    @test values_of(df, col("x") |> top_k_by(2, col("x") * -1) |> sort) == [1, 2]
end

@testset "piped forms of the functions for operators" begin
    df = DataFrame((; x = [1.0, 2.0, missing], y = [2.0, 1.0, 5.0], b = [true, false, true], s = ["x", "y", missing]))
    x, y, b = col("x"), col("y"), col("b")
    # With arguments that can't be swapped. A string is a column or a value, as next to the operator.
    for (piped, direct) in (
            (x |> add(1), x + 1), (x |> sub(1), x - 1), (x |> sub("y"), x - y), (x |> mul("y"), x * y), (x |> pow(2), x^2), (x |> pow(y), x^y),
            (x |> eq(1), x == 1), (x |> eq(missing), x == missing), (col("s") |> eq("x"), col("s") == "x"), (x |> gt(1), x > 1), (x |> gt(y), x > y),
            (b |> and(y > 1), b & (y > 1)), (b |> or("b"), b | b), (x |> arctan2("y"), arctan2(x, "y")), (x |> arctan2(1), arctan2(x, 1)),
            (x |> dot(y), dot(x, y)), (Selectors.by_name("x") |> pow(2), x^2),
        )
        @test isequal(values_of(df, piped), values_of(df, direct))
    end
    @test isequal(values_of(df, x |> sub("y")), [-1.0, 1.0, missing]) && values_of(df, x |> dot(y)) == [4.0]
    # `dot` is a function of LinearAlgebra: we only add to it what has our own types
    @test_throws MethodError dot("y")
end

@testset "piped forms: tail, Dt.second, Structs.with_fields" begin
    df = DataFrame((; x = 1:12, t = DateTime(2024) .+ Millisecond.(1500 .* (1:12)), s = [(a = i, b = 2i) for i in 1:12]))
    @test values_of(df, col("x") |> tail(2)) == [11, 12] == values_of(df, col("x") |> tail |> tail(2))
    @test columns_of(df |> tail(2)) == columns_of(tail(df, 2))
    @test collect(lazy(df) |> tail(1))[:x] == [12]
    @test values_of(df, col("t") |> Dt.second(; fractional = true) |> head(2)) == [1.5, 3.0]
    @test values_of(df, col("t") |> Dt.second |> head(2)) == [1, 3]
    double = Structs.field_by_name(col("s"), "a") * 2
    @test values_of(df, col("s") |> Structs.with_fields(; c = double) |> head(1)) == [(a = 1, b = 2, c = 2)]
end

@testset "piped forms with an option by position, as in Python" begin
    df = DataFrame((; x = [1.0, missing, 4.0, 5.0], l = [[i, 2i, 3i] for i in 1:4], t = [Date(2024, 1, i) for i in 1:4], n = [1, 1, 0, 0]))
    x, l = col("x"), col("l")
    @test values_of(df, x |> interpolate("nearest")) == [1.0, 4.0, 4.0, 5.0] == values_of(df, x |> interpolate(:nearest))
    @test isequal(values_of(df, x |> gather_every(2, 1)), [missing, 5.0])
    @test values_of(df, l |> Lists.gather_every(2, 1)) == [[2i] for i in 1:4]
    @test values_of(df, l |> Lists.gather_every(2, "n")) == values_of(df, Lists.gather_every(l, 2; offset = "n"))
    @test values_of(df, l |> Lists.gather_every(2, col("n"))) == values_of(df, Lists.gather_every(l, 2; offset = "n"))
    @test isequal(values_of(df, x |> is_between(1, 4, "right")), [false, missing, true, false])
    @test isequal(values_of(df, x |> is_between(1, 4, :left)), [true, missing, false, false])
    @test values_of(df, col("t") |> is_between(Date(2024, 1, 2), Date(2024, 1, 3), "none")) == [false, false, false, false]
    @test values_of(df, col("n") |> is_between("n", 1, "left")) == [false, false, true, true]
    @test values_of(df, col("n") |> rank("dense")) == [2, 2, 1, 1] == rank(df["n"], "dense")
    @test values_of(df, col("n") |> rank(:dense; descending = true)) == [1, 1, 2, 2]
    @test values_of(df, col("n") |> Polars.sample(3; seed = 1)) == values_of(df, Polars.sample(col("n"), 3; seed = 1))
    @test size(df |> Polars.sample(3)) == (3, 4)
    # With an expression first, it is the call for this column, and not the piped form.
    @test values_of(df, is_between(col("n"), 0, "n")) == [true, true, true, true]
end
