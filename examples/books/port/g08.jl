# Guide, chapter 8: Continuing Expressions

ran("g08-01", Polars.version())
skip("g08-02", "python", "math.pi and a numpy random number")
# numpy's random numbers were exported by Python to out/*.parquet, so that both use the same data

penguins = select(read_csv("data/penguins.csv"; null_value = "NA"), "species", "island", "sex", "year", (col("body_mass_g") / 1000) |> alias("mass"))
check("g08-03", with_columns(penguins, sqrt(col("mass")) |> alias("mass_sqrt"), exp(col("mass")) |> alias("mass_exp")))
check("g08-04", select(penguins, mean(col("mass")), first(col("island"))))
check("g08-05", select(penguins, unique(col("island"))))

gap("g08-06", "repeat_by: repeat each value n times"; workaround = "gather with a repeated index: fld(int_range(0, 9000), 3000)")
check("g08-06", select(penguins, extend_constant(gather(unique(col("species"); maintain_order = true), fld(int_range(0, 9000), 3000)), "Saiyan", 1)))
check(
    "g08-07", with_columns(
        DataFrame((; x = [-2.0, 0.0, 0.5, 1.0, Float64(ℯ), 1000.0])),
        abs(col("x")) |> alias("abs"), exp(col("x")) |> alias("exp"), log(lit(2), col("x")) |> alias("log2"),
        log10(col("x")) |> alias("log10"), log1p(col("x")) |> alias("log1p"), sign(col("x")) |> alias("sign"), sqrt(col("x")) |> alias("sqrt")
    )
)
check(
    "g08-08", with_columns(
        DataFrame((; x = [-Float64(π), 0.0, 1.0, Float64(π), 2π, 90.0, 180.0, 360.0])),
        arccos(col("x")) |> alias("arccos"), cos(col("x")) |> alias("cos"), degrees(col("x")) |> alias("degrees"),
        radians(col("x")) |> alias("radians"), sin(col("x")) |> alias("sin")
    )
)
check(
    "g08-09", with_columns(
        DataFrame((; x = [-6.0, -0.5, 0.0, 0.5, Float64(π), 9.9, 9.99, 9.999])),
        ceil(col("x")) |> alias("ceil"), clip(col("x"), -1, 1) |> alias("clip"),
        Polars.cut(col("x"), [-1, 1]; labels = ["bad", "neutral", "good"]) |> alias("cut"), floor(col("x")) |> alias("floor"),
        qcut(col("x"), [0.5]; labels = ["below median", "above median"]) |> alias("qcut"),
        round(col("x"), 2) |> alias("round2"), round(col("x")) |> alias("round0")
    )
)

x = [42.0, NaN, missing, Inf, -Inf]
check(
    "g08-10", with_columns(
        DataFrame((; x)),
        fill_nan(col("x"), 999) |> alias("fill_nan"), fill_null(col("x"), 0) |> alias("fill_null"),
        is_finite(col("x")) |> alias("is_finite"), is_infinite(col("x")) |> alias("is_infinite"),
        is_nan(col("x")) |> alias("is_nan"), is_null(col("x")) |> alias("is_null")
    )
)
check(
    "g08-11", with_columns(
        DataFrame((; x)),
        fill_null(fill_nan(col("x"), 0), 0) |> alias("fill_both"), (is_nan(col("x")) | is_null(col("x"))) |> alias("is_either")
    )
)

words = DataFrame((; x = ["here", "there", "their", "they're"]))
gap("g08-12", "hash and repeat_by")
r = with_columns(words, replace(col("x"), ["here", "they're"], ["there", "they are"]) |> alias("replace"))
println(r["replace"] |> collect)
ran("g08-12")

check(
    "g08-13", with_columns(
        DataFrame((; x = [0.0, 1.0, 2.0, missing, 2.0, NaN, -1.0, 2.0])),
        cum_count(col("x")) |> alias("cum_count"), cum_max(col("x")) |> alias("cum_max"), cum_min(col("x")) |> alias("cum_min"),
        cum_prod(col("x"); reverse = true) |> alias("cum_prod"), cum_sum(col("x")) |> alias("cum_sum"),
        diff(col("x")) |> alias("diff"), pct_change(col("x"), 1) |> alias("pct_change")
    )
)

check(
    "g08-14", with_columns(
        DataFrame((; x = [-1.0, 0.0, 1.0, missing, missing, 3.0, 4.0, NaN, 6.0])),
        backward_fill(col("x")) |> alias("backward_fill"), forward_fill(col("x"); limit = 1) |> alias("forward_fill"),
        interpolate(col("x"); method = :linear) |> alias("interp1"), interpolate(col("x"); method = :nearest) |> alias("interp2"),
        shift(col("x"), 1) |> alias("shift1"), shift(col("x"), -2) |> alias("shift2")
    )
)

check(
    "g08-15", with_columns(
        DataFrame((; x = ["A", "C", "D", "C"])),
        is_duplicated(col("x")) |> alias("is_duplicated"), is_first_distinct(col("x")) |> alias("is_first_distinct"),
        is_last_distinct(col("x")) |> alias("is_last_distinct"), is_unique(col("x")) |> alias("is_unique")
    )
)

stock = with_columns(
    select(read_csv("data/stock/nvda/2023.csv"; try_parse_dates = true), "date", "close"),
    ewm_mean(col("close"); com = 7, ignore_nulls = true) |> alias("ewm_mean"),
    rolling_mean(col("close"), 7) |> alias("rolling_mean"), rolling_min(col("close"), 7) |> alias("rolling_min")
)
check("g08-16", stock)
unpivot(stock; index = ["date"])
skip("g08-17", "plotting", "plotnine; the unpivot ran")

check(
    "g08-18", with_columns(
        DataFrame((; x = [1, 3, missing, 3, 7], y = ["D", "I", "S", "C", "O"])),
        arg_sort(col("x")) |> alias("arg_sort"), shuffle(col("x"); seed = 7) |> alias("shuffle"),
        sort(col("x"); nulls_last = true) |> alias("sort"), sort_by(col("x"), col("y")) |> alias("sort_by"),
        reverse(col("x")) |> alias("reverse"), rank(col("x"); method = :average) |> alias("rank")
    )
)

check("g08-19", with_columns(DataFrame((; x = [33, 33, 27, 33, 60, 60, 60, 33, 60])), rle_id(col("x")) |> alias("rle_id")))
check("g08-20", with_columns(DataFrame((; x = [1, 3, 3, 7])), mean(col("x")) |> alias("mean")))
check("g08-21", agg(group_by(DataFrame((; cluster = ["a", "a", "b", "b"], x = [1, 3, 3, 7])), "cluster"), mean(col("x")) |> alias("mean")))

df = DataFrame((; x = [true, false, false], y = [true, true, true], z = [false, false, false]))
show(stdout, MIME"text/plain"(), df); println()
r = select(df, all(col("*")) |> suffix("_all"), any(col("*")) |> suffix("_any"))
show(stdout, MIME"text/plain"(), r); println()
ran("g08-22")

samples = read_parquet("out/normal.parquet")
check(
    "g08-23", select(
        samples, max(col("x")) |> alias("max"), mean(col("x")) |> alias("mean"),
        quantile(col("x"), 0.95) |> alias("quantile"), skew(col("x")) |> alias("skew"), std(col("x")) |> alias("std"),
        sum(col("x")) |> alias("sum"), var(col("x")) |> alias("var")
    )
)

gap("g08-24", "assign to an element of a Series (samples[403] = None)"; workaround = "build the column with when(...) on a row index")
ints = with_row_index(read_parquet("out/ints.parquet"), "index")
df_ints = with_columns(ints, when(col("index") == 403, lit(missing), col("x")) |> alias("x"))
check("g08-24", slice(df_ints, 400, 6))

gap("g08-25", "approx_n_unique"; workaround = "n_unique (exact)")
check(
    "g08-25", select(
        df_ints, n_unique(col("x")) |> alias("approx_n_unique"), count(col("x")) |> alias("count"),
        len() |> alias("len"), n_unique(col("x")) |> alias("n_unique"), null_count(col("x")) |> alias("null_count")
    )
)
large = read_parquet("out/large.parquet")
ran("g08-26")
check("g08-27", select(large, n_unique(col("x"))))
gap("g08-28", "approx_n_unique")

check(
    "g08-29", select(
        df_ints, arg_min(col("x")) |> alias("arg_min"), first(col("x")) |> alias("first"),
        Polars.get(col("x"), 403) |> alias("get"), implode(col("x")) |> alias("implode"), last(col("x")) |> alias("last"),
        upper_bound(col("x")) |> alias("upper_bound")
    )
)

gap("g08-30", "unique_counts: count of each distinct value in order of appearance"; workaround = "gather(over(len(), col(\"x\")), arg_unique(col(\"x\")))")
check(
    "g08-30", select(
        DataFrame((; x = ["A", "C", "D", "C"])), arg_unique(col("x")) |> alias("arg_unique"),
        unique(col("x"); maintain_order = true) |> alias("unique"),
        gather(over(len(), col("x")), arg_unique(col("x"))) |> alias("unique_counts"),
        value_counts(col("x"); sort = true) |> alias("value_counts")
    )
)

check(
    "g08-31", select(
        df_ints, bottom_k(col("x"), 7) |> alias("bottom_k"), head(col("x"), 7) |> alias("head"),
        sample_n(col("x"), 7) |> alias("sample"), slice(col("x"), 400, 7) |> alias("slice"),
        gather(col("x"), [1, 1, 2, 3, 5, 8, 13]) |> alias("gather"), gather_every(col("x"), 247) |> alias("gather_every"),
        top_k(col("x"), 7) |> alias("top_k")
    ); note = "column sample is random"
)

check("g08-32", select(DataFrame((; x = [missing, 1.0, 2.0, 3.0, NaN])), drop_nans(col("x")) |> alias("drop_nans"), drop_nulls(col("x")) |> alias("drop_nulls")))

numbers = [33, 33, 27, 33, 60, 60, 60, 33, 60]
gap("g08-33", "arg_true / arg_where: positions where true"; workaround = "filter(int_range(0, len()), mask)")
check("g08-33", select(DataFrame((; x = numbers)), filter(int_range(0, len()), col("x") >= 60) |> alias("arg_true")))
gap("g08-34", "mode"; workaround = "filter the values with the largest count")
m = select(DataFrame((; x = numbers)), value_counts(col("x")) |> alias("vc"))
m = unnest(m, ["vc"])
check("g08-34", select(filter(m, col("count") == max(col("count"))), sort(col("x")) |> alias("mode")))
check("g08-35", select(DataFrame((; x = numbers)), reshape(col("x"), 3, 3) |> alias("reshape")))
check("g08-36", select(DataFrame((; x = numbers)), rle(col("x")) |> alias("rle")))
gap("g08-37", "search_sorted"; workaround = "count of values below the needle: sum(col(\"x\") < 42)")
check("g08-37", select(DataFrame((; x = numbers)), sum(col("x") < 42) |> alias("rle")))
check("g08-38", select(DataFrame((; x = [["a", "b"], ["c", "d"]])), flatten(col("x")) |> alias("explode")))
