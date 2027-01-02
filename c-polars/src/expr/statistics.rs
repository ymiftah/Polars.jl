use polars_compute::ewm::EWMOptions;
use polars_plan::dsl::functions::{cov, pearson_corr, spearman_rank_corr};
use polars_plan::dsl::{BinMethod, BinOptions, DslIntervalSpec, FractionSpec};

use super::*;

expr_fn!(polars_expr_mean(expr: Expr) => expr.mean());
expr_fn!(polars_expr_median(expr: Expr) => expr.median());

expr_fn!(polars_expr_std(expr: Expr, ddof: u8) => expr.std(ddof));

expr_fn!(polars_expr_var(expr: Expr, ddof: u8) => expr.var(ddof));

expr_fn!(polars_expr_cov(a: Expr, b: Expr, ddof: u8) => cov(a, b, ddof));

expr_fn!(polars_expr_pearson_corr(a: Expr, b: Expr) => pearson_corr(a, b));

expr_fn!(polars_expr_spearman_rank_corr(a: Expr, b: Expr, propagate_nans: bool) => {
    spearman_rank_corr(a, b, propagate_nans)
});

expr_fn!(polars_expr_skew(expr: Expr, bias: bool) => expr.skew(bias));

expr_fn!(polars_expr_kurtosis(expr: Expr, fisher: bool, bias: bool) => expr.kurtosis(fisher, bias));

expr_fn!(
    /// Exponentially-weighted moving average. `alpha` must already be resolved to a concrete decay
    /// factor in `(0, 1]` by the caller (the `com`/`span`/`half_life`/`alpha` parameterizations all
    /// reduce to this single value client-side).
    polars_expr_ewm_mean(
        expr: Expr,
        alpha: f64,
        adjust: bool,
        min_samples: usize,
        ignore_nulls: bool,
    ) => {
        let options = EWMOptions {
            alpha,
            adjust,
            bias: false,
            min_samples: min_samples,
            ignore_nulls,
        };
        expr.ewm_mean(options)
    }
);

expr_fn!(
    /// Exponentially-weighted moving standard deviation. See `polars_expr_ewm_mean` for `alpha`.
    polars_expr_ewm_std(
        expr: Expr,
        alpha: f64,
        adjust: bool,
        bias: bool,
        min_samples: usize,
        ignore_nulls: bool,
    ) => {
        let options = EWMOptions {
            alpha,
            adjust,
            bias,
            min_samples: min_samples,
            ignore_nulls,
        };
        expr.ewm_std(options)
    }
);

expr_fn!(
    /// Exponentially-weighted moving variance. See `polars_expr_ewm_mean` for `alpha`.
    polars_expr_ewm_var(
        expr: Expr,
        alpha: f64,
        adjust: bool,
        bias: bool,
        min_samples: usize,
        ignore_nulls: bool,
    ) => {
        let options = EWMOptions {
            alpha,
            adjust,
            bias,
            min_samples: min_samples,
            ignore_nulls,
        };
        expr.ewm_var(options)
    }
);

/// Reads an optional label list: `n == 0` means `None` (the caller lets the engine generate
/// interval-string labels), matching the `read_names`-style `(ptrs, lens, n)` convention used
/// elsewhere for plain name lists.
unsafe fn read_opt_labels(
    labels: *const *const u8,
    label_lens: *const usize,
    n_labels: usize,
) -> Result<Option<Vec<PlSmallStr>>, std::str::Utf8Error> {
    if n_labels == 0 {
        Ok(None)
    } else {
        Ok(Some(read_names(labels, label_lens, n_labels)?))
    }
}

try_expr_fn!(
    /// Bins continuous values into discrete categories given explicit breakpoints. `breaks` is a
    /// plain array of cut points (not including the implicit `-inf`/`inf` ends); the result is a
    /// labelled Enum column with one more category than there are breaks. `labels`, if given
    /// (`n_labels > 0`), must have `breaks.len() + 1` entries; otherwise labels are generated as
    /// interval strings, `"(-inf, b] "`/`"(b1, b2]"`/`"(bn, inf]"` (or `[...)"`-style if
    /// `left_closed`). Raises if `breaks` contains `NaN`/duplicates/`inf`, or if `labels`' length
    /// doesn't match.
    polars_expr_cut(
        expr: Expr,
        breaks: *const f64,
        n_breaks: usize,
        labels: *const *const u8,
        label_lens: *const usize,
        n_labels: usize,
        left_closed: bool,
    ) => {
        let breaks = read_f64_array(breaks, n_breaks);
        let labels = read_opt_labels(labels, label_lens, n_labels)?;
        expr.cut(breaks, labels, left_closed, false)
    }
);

try_expr_fn!(
    /// Bins continuous values into discrete categories based on their quantiles. `probs` are the
    /// quantile cut points in `[0, 1]`; the result is a `Categorical` column. `allow_duplicates`
    /// controls whether repeated quantile breakpoints (common with few distinct values) are silently
    /// collapsed instead of raising. See `polars_expr_cut` for `labels`/error conditions.
    polars_expr_qcut(
        expr: Expr,
        probs: *const f64,
        n_probs: usize,
        labels: *const *const u8,
        label_lens: *const usize,
        n_labels: usize,
        left_closed: bool,
        allow_duplicates: bool,
    ) => {
        let probs = read_f64_array(probs, n_probs);
        let labels = read_opt_labels(labels, label_lens, n_labels)?;
        expr.qcut(probs, labels, left_closed, allow_duplicates, false)
    }
);

try_expr_fn!(
    /// Like `polars_expr_qcut`, but with `n_bins` uniformly-spaced quantile probabilities instead of
    /// an explicit `probs` array.
    polars_expr_qcut_uniform(
        expr: Expr,
        n_bins: usize,
        labels: *const *const u8,
        label_lens: *const usize,
        n_labels: usize,
        left_closed: bool,
        allow_duplicates: bool,
    ) => {
        let labels = read_opt_labels(labels, label_lens, n_labels)?;
        expr.qcut_uniform(n_bins, labels, left_closed, allow_duplicates, false)
    }
);

try_expr_fn!(
    /// `polars_expr_cut` as a struct: the category and, before it, the right end of its interval.
    polars_expr_cut_with_breaks(
        expr: Expr,
        breaks: *const f64,
        n_breaks: usize,
        labels: *const *const u8,
        label_lens: *const usize,
        n_labels: usize,
        left_closed: bool,
    ) => {
        let breaks = read_f64_array(breaks, n_breaks);
        let labels = read_opt_labels(labels, label_lens, n_labels)?;
        expr.cut(breaks, labels, left_closed, true)
    }
);

try_expr_fn!(
    /// `polars_expr_qcut` as a struct, as `polars_expr_cut_with_breaks`. Without `probs`, the quantiles are those of
    /// `n_probs` bins with the same number of values.
    polars_expr_qcut_with_breaks(
        expr: Expr,
        probs: *const f64,
        n_probs: usize,
        labels: *const *const u8,
        label_lens: *const usize,
        n_labels: usize,
        left_closed: bool,
        allow_duplicates: bool,
    ) => {
        let labels = read_opt_labels(labels, label_lens, n_labels)?;
        if probs.is_null() {
            expr.qcut_uniform(n_probs, labels, left_closed, allow_duplicates, true)
        } else {
            let probs = read_f64_array(probs, n_probs);
            expr.qcut(probs, labels, left_closed, allow_duplicates, true)
        }
    }
);

expr_fn!(polars_expr_quantile(expr: Expr, quantile: Expr, method: polars_quantile_method_t) => {
    expr.quantile(quantile, method.to_quantile_method())
});

try_expr_fn!(polars_expr_value_counts(
    expr: Expr,
    sort: bool,
    parallel: bool,
    name: *const u8,
    name_len: usize,
    normalize: bool,
) => {
    let name = read_str(name, name_len)?;
    expr.value_counts(sort, parallel, name, normalize)
});

expr_fn!(polars_expr_bottom_k(a: Expr, b: Expr) => a.bottom_k(b));
expr_fn!(polars_expr_top_k(a: Expr, b: Expr) => a.top_k(b));

expr_fn!(polars_expr_cum_sum(expr: Expr, reverse: bool) => expr.cum_sum(reverse));

expr_fn!(polars_expr_cum_prod(expr: Expr, reverse: bool) => expr.cum_prod(reverse));

expr_fn!(polars_expr_cum_min(expr: Expr, reverse: bool) => expr.cum_min(reverse));

expr_fn!(polars_expr_cum_max(expr: Expr, reverse: bool) => expr.cum_max(reverse));

expr_fn!(polars_expr_cum_count(expr: Expr, reverse: bool) => expr.cum_count(reverse));

c_enum! {
    pub enum polars_rank_method_t => RankMethod, fn to_rank_method {
        PolarsRankMethodAverage => Average,
        PolarsRankMethodMin => Min,
        PolarsRankMethodMax => Max,
        PolarsRankMethodDense => Dense,
        PolarsRankMethodOrdinal => Ordinal,
    }
}

expr_fn!(polars_expr_rank(expr: Expr, method: polars_rank_method_t, descending: bool) => {
    let options = RankOptions {
        method: method.to_rank_method(),
        descending,
    };
    expr.rank(options, None)
});

// `rank` with the method `random`, for which `polars_expr_rank` can't take the seed.
expr_fn!(polars_expr_rank_random(expr: Expr, descending: bool, seed: *const u64) => {
    let options = RankOptions {
        method: RankMethod::Random,
        descending,
    };
    expr.rank(options, seed.as_ref().copied())
});

expr_fn!(polars_expr_sample_n(
    expr: Expr,
    n: Expr,
    with_replacement: bool,
    shuffle: bool,
    seed: *const u64,
) => {
    expr.sample_n(n, with_replacement, Some(shuffle), seed.as_ref().copied())
});

// Python's default for `shuffle`, which the two others can't take: whichever order is the fastest.
expr_fn!(polars_expr_sample_any_order(
    expr: Expr,
    amount: Expr,
    is_fraction: bool,
    with_replacement: bool,
    seed: *const u64,
) => {
    let seed = seed.as_ref().copied();
    if is_fraction {
        expr.sample_frac(amount, with_replacement, None, seed)
    } else {
        expr.sample_n(amount, with_replacement, None, seed)
    }
});

expr_fn!(polars_expr_sample_frac(
    expr: Expr,
    frac: Expr,
    with_replacement: bool,
    shuffle: bool,
    seed: *const u64,
) => {
    expr.sample_frac(
        frac,
        with_replacement,
        Some(shuffle),
        seed.as_ref().copied(),
    )
});

try_expr_fn!(polars_expr_mode(expr: Expr, maintain_order: bool) => expr.mode(maintain_order));
expr_fn!(polars_expr_approx_n_unique(expr: Expr) => expr.approx_n_unique());
expr_fn!(polars_expr_unique_counts(expr: Expr) => expr.unique_counts());

try_expr_fn!(
    /// `bins` and `bin_count` may be null.
    polars_expr_hist(
        expr: Expr,
        bins: *const polars_expr_t,
        bin_count: *const usize,
        include_category: bool,
        include_breakpoint: bool,
    ) => {
        let bins = bins.as_ref().map(|bins| bins.inner.clone());
        expr.hist(bins, bin_count.as_ref().copied(), include_category, include_breakpoint)
    }
);

expr_fn!(
    /// Exponentially-weighted moving sum. See `polars_expr_ewm_mean` for `alpha`.
    polars_expr_ewm_sum(expr: Expr, alpha: f64, min_samples: usize, ignore_nulls: bool) => {
        let options = EWMOptions {
            alpha,
            adjust: false,
            bias: false,
            min_samples: min_samples,
            ignore_nulls,
        };
        expr.ewm_sum(options)
    }
);

macro_rules! gen_ewm_by {
    ($n:ident, $f:ident) => {
        try_expr_fn!($n(
            expr: Expr,
            by: Expr,
            half_life: *const u8,
            half_life_len: usize,
        ) => {
            let half_life = read_duration(half_life, half_life_len)?;
            expr.$f(by, half_life)
        });
    };
}

gen_ewm_by!(polars_expr_ewm_mean_by, ewm_mean_by);
gen_ewm_by!(polars_expr_ewm_sum_by, ewm_sum_by);

/// What the ends of the bins of [`polars_expr_bin`] are: values, quantiles, or positions in sorted order.
#[repr(C)]
#[allow(dead_code)] // the values are made in Julia
pub enum polars_bin_method_t {
    PolarsBinMethodIntervals,
    PolarsBinMethodQuantiles,
    PolarsBinMethodRanks,
}

try_expr_fn!(
    /// `bin_intervals`, `bin_quantiles` and `bin_ranks`. The bins end at `ends`, or there are `n_bins` of them if it
    /// is null. Without `labels`, the result has the numbers of the bins.
    polars_expr_bin(
        expr: Expr,
        method: polars_bin_method_t,
        ends: *const polars_series_t,
        n_bins: usize,
        has_labels: bool,
        labels: *const *const u8,
        label_lens: *const usize,
        n_labels: usize,
        include_intervals: bool,
        right_closed: bool,
    ) => {
        let fractions = || match ends.as_ref() {
            None => FractionSpec::from_count(n_bins),
            Some(ends) => {
                let ends = ends.inner.strict_cast(&DataType::Float64)?;
                let Some(fractions) = ends.f64()?.iter().collect() else {
                    polars_bail!(ComputeError: "the ends of bins must not be null")
                };
                FractionSpec::from_fractions(fractions)
            }
        };
        let method = match method {
            polars_bin_method_t::PolarsBinMethodIntervals => BinMethod::Intervals {
                spec: match ends.as_ref() {
                    None => DslIntervalSpec::from_count(n_bins)?,
                    Some(ends) => DslIntervalSpec::from_breaks(ends.inner.clone()),
                },
                right_closed,
            },
            polars_bin_method_t::PolarsBinMethodQuantiles => BinMethod::Quantiles {
                spec: fractions()?,
                right_closed,
            },
            polars_bin_method_t::PolarsBinMethodRanks => BinMethod::Ranks { spec: fractions()? },
        };
        let labels = match has_labels {
            true => Some(read_names(labels, label_lens, n_labels)?),
            false => None,
        };
        expr.bin(BinOptions { method, labels, include_intervals })
    }
);

try_expr_fn!(
    /// `method` is the name of one in Python, such as `"auto"` or `"req_lo"`.
    polars_expr_approx_quantile(
        expr: Expr,
        quantile: Expr,
        method: *const u8,
        method_len: usize,
        error: f64,
        use_formal_bound: bool,
    ) => {
        let method = read_str(method, method_len)?.parse()?;
        expr.approx_quantile(quantile, error, use_formal_bound, method)
    }
);
