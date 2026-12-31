import Statistics: cor, cov, mean, median, quantile, std, var

"""
    mean(expr::Polars.Expr)::Polars.Expr

Arithmetic mean of the values.
"""
@wrap_expr_method Statistics.mean(expr::Expr) polars_expr_mean

"""
    median(expr::Polars.Expr)::Polars.Expr

Median of the values.
"""
@wrap_expr_method Statistics.median(expr::Expr) polars_expr_median

"""
    std(expr::Polars.Expr; ddof::Integer=1)::Polars.Expr

Standard deviation of the values, with `ddof` degrees of freedom subtracted (defaults to
`ddof=1`).

!!! note
    No curried (`|>`) form -- use `x -> std(x; ddof=2)` instead.
"""
@wrap_expr_method Statistics.std(expr::Expr; ddof::Integer = 1) polars_expr_std

"""
    var(expr::Polars.Expr; ddof::Integer=1)::Polars.Expr

Variance of the values, with `ddof` degrees of freedom subtracted (defaults to `ddof=1`).

!!! note
    No curried (`|>`) form -- use `x -> var(x; ddof=2)` instead.
"""
@wrap_expr_method Statistics.var(expr::Expr; ddof::Integer = 1) polars_expr_var

"""A vector of quantiles has to be one list value, not a column of numbers."""
_quantile_expr(q) = _column_or_value(q)
_quantile_expr(q::AbstractVector) = implode(convert(Expr, q))

"""
    quantile(expr::Polars.Expr, q; method::Symbol=:nearest)::Polars.Expr

Computes the `q`-th quantile (`q` is a number in `[0, 1]`, or an expression or the name of a column with one) of
the values, using
the given interpolation `method`: one of `:nearest` (default), `:lower`, `:higher`, `:midpoint`,
`:linear`, `:equiprobable`. A vector of quantiles gives a list of the values at each of them.

!!! note
    No curried (`|>`) form -- use `x -> quantile(x, 0.5)` instead.
"""
Statistics.quantile(expr::ExprLike, q; method::OptionName = :nearest) =
    Expr(API.polars_expr_quantile(expr, _quantile_expr(q), method))
Statistics.quantile(expr::ExprLike, q, method::OptionName) = quantile(expr, q; method)

export mean, median, std, var, quantile

"""
    cov(a, b; ddof::Integer=1)::Polars.Expr

Compute the covariance between two columns: two expressions, or one and the name of a column.

`ddof` is the "delta degrees of freedom": the divisor used in the calculation is `N - ddof`, where
`N` is the number of elements. Defaults to `1`.

!!! note
    No curried (`|>`) form.
"""
Statistics.cov(a::ExprLike, b::Union{ExprLike, ColId}; ddof::Integer = 1) = Expr(API.polars_expr_cov(a, _as_expr(b), ddof))
Statistics.cov(a::ColId, b::ExprLike; ddof::Integer = 1) = cov(_as_expr(a), b; ddof)

"""
    cor(a, b)::Polars.Expr

Compute the Pearson correlation between two columns: two expressions, or one and the name of a column.

A constant (zero-variance) input gives `NaN`.

See also [`spearman_rank_corr`](@ref) for the rank correlation.
"""
Statistics.cor(a::ExprLike, b::Union{ExprLike, ColId}) = Expr(API.polars_expr_pearson_corr(a, _as_expr(b)))
Statistics.cor(a::ColId, b::ExprLike) = cor(_as_expr(a), b)

export cov, cor

"""
    spearman_rank_corr(a, b; propagate_nans::Bool=false)::Polars.Expr

Compute the Spearman rank correlation between two columns, given as expressions or by their names.

If `propagate_nans` is `true`, any `NaN` encountered leads to `NaN` in the output. Defaults to
`false`, where `NaN`s are regarded as larger than any finite number and thus lead to the highest
rank.

See also [`cor`](@ref) for the Pearson correlation.
"""
spearman_rank_corr(a::Union{ExprLike, ColId}, b::Union{ExprLike, ColId}; propagate_nans::Bool = false) =
    Expr(API.polars_expr_spearman_rank_corr(_as_expr(a), _as_expr(b), propagate_nans))

export spearman_rank_corr

@wrap_expr_method skew(expr::Expr; bias::Bool = true) polars_expr_skew "Compute the sample skewness of the values.\n\nFor normally distributed data, the skewness should be about zero. For unimodal continuous distributions, a skewness value greater than zero means that there is more weight in the right tail of the distribution.\n\nThe sample skewness is computed as the Fisher-Pearson coefficient of skewness. If `bias` is `false`, the calculation is corrected for statistical bias." curried = true

export skew

@wrap_expr_method kurtosis(expr::Expr; fisher::Bool = true, bias::Bool = true) polars_expr_kurtosis "Compute the kurtosis (Fisher or Pearson) of the values.\n\nKurtosis is the fourth central moment divided by the square of the variance. If `fisher` is `true` (default), `3.0` is subtracted from the result so that a normal distribution gives `0.0`; if `false`, Pearson's definition is used (`3.0` for a normal distribution). If `bias` is `false`, the calculation is corrected for statistical bias.\n\nA constant (zero-variance) input gives `NaN`, not an error.\n\nWith StatsBase.jl loaded, the bare `kurtosis(expr)`/`skewness(expr)` also work." curried = true

@wrap_expr_method top_k(expr::Expr, k::ColumnOrValue = 5) polars_expr_top_k "Returns the `k` largest elements of `expr` (not necessarily sorted; combine with [`sort_by`](@ref) if order matters)." curried = true
export top_k

@wrap_expr_method bottom_k(expr::Expr, k::ColumnOrValue = 5) polars_expr_bottom_k "Returns the `k` smallest elements of `expr` (not necessarily sorted; combine with [`sort_by`](@ref) if order matters). The complement of [`top_k`](@ref)." curried = true
export bottom_k

"""
    value_counts(expr::Polars.Expr; sort::Bool=false, parallel::Bool=false, name=nothing,
                 normalize::Bool=false)::Polars.Expr
    value_counts(series::Series; kwargs...)::DataFrame

Counts the occurrences of each unique value in `expr`, returning a `Struct` column mapping value
to count (field `name`, by default `"count"`, or `"proportion"` with `normalize`). If `sort` is `true`, results are
sorted by count descending. If `normalize` is `true`, counts become fractions of the total instead. For a `Series`, the
values and their counts are the columns of a `DataFrame`.
"""
function value_counts(
        expr::ExprLike; sort::Bool = false, parallel::Bool = false, name::Union{Nothing, ColId} = nothing, normalize::Bool = false
    )
    name = String(something(name, normalize ? "proportion" : "count"))
    return Expr(API.polars_expr_value_counts(expr, sort, parallel, _str(name)..., normalize))
end
@curry value_counts(;
    sort::Bool = false, parallel::Bool = false, name::Union{Nothing, ColId} = nothing, normalize::Bool = false
)
value_counts(series::Series; options...) =
    unnest(select(DataFrame([series]), alias(value_counts(col("*"); options...), "counts")), "counts")

export value_counts

"""
    sample_n(expr::Polars.Expr, n; with_replacement::Bool=false, shuffle::Union{Nothing,Bool}=nothing,
             seed::Union{Nothing,Integer}=nothing)::Polars.Expr

Randomly samples `n` values from `expr`. If `seed` is given, sampling is reproducible. `true` for `shuffle` shuffles the
sampled values, and `false` keeps them in the order they have in the column. `nothing`, the default, is the fastest, and
can give any order.
"""
function sample_n(
        expr::ExprLike, n; with_replacement::Bool = false, shuffle::Union{Nothing, Bool} = nothing,
        seed::Union{Nothing, Integer} = nothing
    )
    n = _column_or_value(n)
    shuffle === nothing && return Expr(API.polars_expr_sample_any_order(expr, n, false, with_replacement, Nullable(seed)))
    return Expr(API.polars_expr_sample_n(expr, n, with_replacement, shuffle, Nullable(seed)))
end
sample_n(n; options...) = expr -> sample_n(expr, n; options...)

export sample_n

"""
    sample_frac(expr::Polars.Expr, frac; with_replacement::Bool=false, shuffle::Union{Nothing,Bool}=nothing,
                seed::Union{Nothing,Integer}=nothing)::Polars.Expr

Randomly samples a `frac` fraction of the values from `expr`. For the options, see [`sample_n`](@ref).
"""
function sample_frac(
        expr::ExprLike, frac; with_replacement::Bool = false, shuffle::Union{Nothing, Bool} = nothing,
        seed::Union{Nothing, Integer} = nothing
    )
    frac = _column_or_value(frac)
    shuffle === nothing && return Expr(API.polars_expr_sample_any_order(expr, frac, true, with_replacement, Nullable(seed)))
    return Expr(API.polars_expr_sample_frac(expr, frac, with_replacement, shuffle, Nullable(seed)))
end
sample_frac(frac; options...) = expr -> sample_frac(expr, frac; options...)

export sample_frac

"""
    Polars.sample(expr::Polars.Expr, n=nothing; fraction=nothing, with_replacement::Bool=false,
                  shuffle::Union{Nothing,Bool}=nothing, seed::Union{Nothing,Integer}=nothing)::Polars.Expr

Sample from this expression: `n` values, or a `fraction` of them. Each of the two is a number or an
expression. With neither, it is one value. See [`sample_n`](@ref) and [`sample_frac`](@ref), which this
calls, for the other options.

Note: `sample` is not exported, as StatsBase.jl has a function of this name. Call it as `Polars.sample`, or
load StatsBase.jl, whose `sample` then accepts an expression.
"""
function sample(expr::ExprLike, count = nothing; n = count, fraction = nothing, options...)
    n === nothing || fraction === nothing || throw(ArgumentError("cannot specify both `n` and `fraction`"))
    return fraction === nothing ? sample_n(expr, something(n, 1); options...) : sample_frac(expr, fraction; options...)
end
sample(; options...) = expr -> sample(expr; options...)

"""
    Polars.mode(expr::Polars.Expr; maintain_order::Bool=false)::Polars.Expr

Compute the mode(s) of this column. This is the most occurring value. If several values occur as often,
all of them are returned, in the order of their first appearance if `maintain_order` is `true`, and in any
order otherwise.

Note: `mode` is not exported, as StatsBase.jl has a function of this name. Call it as `Polars.mode`, or
load StatsBase.jl, whose `mode` then accepts an expression.
"""
@wrap_expr_method mode(expr::Expr; maintain_order::Bool = false) polars_expr_mode curried = true

@wrap_simple_ops begin
    gen_impl_expr!(polars_expr_approx_n_unique, Expr::approx_n_unique, "Get the approximate count of unique values, with the HyperLogLog++ algorithm. See [`n_unique`](@ref) for the exact count.")
    gen_impl_expr!(polars_expr_unique_counts, Expr::unique_counts, "Returns a count of the unique values in the order of appearance. This method differs from [`value_counts`](@ref) in that it does not return the values, only the counts and might be faster.")
end

"""
    hist(expr::Polars.Expr; bins=nothing, bin_count::Union{Nothing,Integer}=nothing,
         include_category::Bool=false, include_breakpoint::Bool=false)::Polars.Expr

Compute the histogram of a dataset: bin values into buckets and count their occurrences.

- `bins`: the bin edges, as a vector of numbers in increasing order, an expression or the name of a column. `n + 1` edges make
  `n` bins, each of which has its upper edge and not its lower one, except for the first, which has both.
- `bin_count`: the number of bins, of equal width between the smallest and the largest value. It is 10
  if neither `bins` nor `bin_count` is given.
- `include_category`: include a field `category` with the interval of each bin.
- `include_breakpoint`: include a field `breakpoint` with the upper edge of each bin.

The result is a column of counts, or a `Struct` column (see [Struct](@ref expr-struct)) with the count of
each bin in the field `count`, if either of the two fields is included.
"""
function hist(
        expr::ExprLike; bins = nothing, bin_count::Union{Nothing, Integer} = nothing,
        include_category::Bool = false, include_breakpoint::Bool = false
    )
    bins = bins === nothing ? C_NULL : _column_or_value(bins)
    return Expr(API.polars_expr_hist(expr, bins, Nullable(bin_count), include_category, include_breakpoint))
end

@curry hist(;
    bins = nothing, bin_count::Union{Nothing, Integer} = nothing,
    include_category::Bool = false, include_breakpoint::Bool = false,
)

export hist

@wrap_expr_method cum_sum(expr::Expr; reverse::Bool = false) polars_expr_cum_sum "Cumulative sum of the values. If `reverse` is `true`, accumulates from the last value to the first." curried = true
@wrap_expr_method cum_prod(expr::Expr; reverse::Bool = false) polars_expr_cum_prod "Cumulative product of the values. If `reverse` is `true`, accumulates from the last value to the first." curried = true
@wrap_expr_method cum_min(expr::Expr; reverse::Bool = false) polars_expr_cum_min "Cumulative minimum of the values. If `reverse` is `true`, accumulates from the last value to the first." curried = true
@wrap_expr_method cum_max(expr::Expr; reverse::Bool = false) polars_expr_cum_max "Cumulative maximum of the values. If `reverse` is `true`, accumulates from the last value to the first." curried = true
@wrap_expr_method cum_count(expr::Expr; reverse::Bool = false) polars_expr_cum_count "Cumulative count of non-null values. If `reverse` is `true`, accumulates from the last value to the first." curried = true

export cum_sum, cum_prod, cum_min, cum_max, cum_count

"""
    rolling_mean(expr::Polars.Expr, window_size::Integer; min_samples::Integer=window_size,
                 center::Bool=false)::Polars.Expr

Apply a rolling mean (moving average) over the values.

A window of length `window_size` traverses the values; the window at a given row includes the
row itself and the `window_size - 1` elements before it. `min_samples` is the number of non-null
values required in the window before a result is computed (defaults to `window_size`, so the
leading `min_samples - 1` rows are `null`). `center` labels each window's result at its middle
row instead of its last.
"""
@wrap_expr_method rolling_mean(
    expr::Expr, window_size::Integer; min_samples::Integer = window_size, center::Bool = false
) polars_expr_rolling_mean curried = true

"""
    rolling_sum(expr::Polars.Expr, window_size::Integer; min_samples::Integer=window_size,
                center::Bool=false)::Polars.Expr

Apply a rolling sum over the values. See [`rolling_mean`](@ref) for the meaning of `window_size`,
`min_samples`, and `center`.
"""
@wrap_expr_method rolling_sum(
    expr::Expr, window_size::Integer; min_samples::Integer = window_size, center::Bool = false
) polars_expr_rolling_sum curried = true

"""
    rolling_min(expr::Polars.Expr, window_size::Integer; min_samples::Integer=window_size,
                center::Bool=false)::Polars.Expr

Apply a rolling minimum over the values. See [`rolling_mean`](@ref) for the meaning of
`window_size`, `min_samples`, and `center`.
"""
@wrap_expr_method rolling_min(
    expr::Expr, window_size::Integer; min_samples::Integer = window_size, center::Bool = false
) polars_expr_rolling_min curried = true

"""
    rolling_max(expr::Polars.Expr, window_size::Integer; min_samples::Integer=window_size,
                center::Bool=false)::Polars.Expr

Apply a rolling maximum over the values. See [`rolling_mean`](@ref) for the meaning of
`window_size`, `min_samples`, and `center`.
"""
@wrap_expr_method rolling_max(
    expr::Expr, window_size::Integer; min_samples::Integer = window_size, center::Bool = false
) polars_expr_rolling_max curried = true

"""
    rolling_std(expr::Polars.Expr, window_size::Integer; min_samples::Integer=window_size,
                center::Bool=false, ddof::Integer=1)::Polars.Expr

Compute a rolling standard deviation. See [`rolling_mean`](@ref) for the meaning of
`window_size`, `min_samples`, and `center`. `ddof` is the "delta degrees of freedom": the divisor
used for a window of length `N` is `N - ddof`.
"""
@wrap_expr_method rolling_std(
    expr::Expr, window_size::Integer;
    min_samples::Integer = window_size, center::Bool = false, ddof::Integer = 1
) polars_expr_rolling_std curried = true

"""
    rolling_var(expr::Polars.Expr, window_size::Integer; min_samples::Integer=window_size,
                center::Bool=false, ddof::Integer=1)::Polars.Expr

Compute a rolling variance. See [`rolling_mean`](@ref) for the meaning of `window_size`,
`min_samples`, and `center`. `ddof` is the "delta degrees of freedom": the divisor used for a
window of length `N` is `N - ddof`.
"""
@wrap_expr_method rolling_var(
    expr::Expr, window_size::Integer;
    min_samples::Integer = window_size, center::Bool = false, ddof::Integer = 1
) polars_expr_rolling_var curried = true

"""
    rolling_median(expr::Polars.Expr, window_size::Integer; min_samples::Integer=window_size,
                   center::Bool=false)::Polars.Expr

Apply a rolling median. See [`rolling_mean`](@ref) for the meaning of `window_size`,
`min_samples`, and `center`.
"""
@wrap_expr_method rolling_median(
    expr::Expr, window_size::Integer; min_samples::Integer = window_size, center::Bool = false
) polars_expr_rolling_median curried = true

"""
    rolling_quantile(expr::Polars.Expr, window_size::Integer, quantile::Real;
                     min_samples::Integer=window_size, center::Bool=false,
                     method::Symbol=:nearest)::Polars.Expr

Apply a rolling quantile. See [`rolling_mean`](@ref) for the meaning of `window_size`,
`min_samples`, and `center`. `method` controls how a quantile that falls between two values is
resolved -- one of `:nearest` (default), `:lower`, `:higher`, `:midpoint`, `:linear`,
`:equiprobable` (see [`quantile`](@ref) for details). A `quantile` outside 0 to 1 is an
`ArgumentError`.
"""
function rolling_quantile(
        expr::ExprLike, window_size::Integer, quantile::Real;
        min_samples::Integer = window_size, center::Bool = false, method::OptionName = :nearest
    )
    0 <= quantile <= 1 || throw(ArgumentError("quantile should be between 0.0 and 1.0, got $quantile"))
    return Expr(API.polars_expr_rolling_quantile(expr, window_size, min_samples, center, quantile, method))
end

@curry rolling_quantile(
    window_size::Integer, quantile::Real; min_samples::Integer = window_size, center::Bool = false,
    method::OptionName = :nearest,
)

"""
    rolling_rank(expr::Polars.Expr, window_size::Integer, method::Symbol=:average; seed=nothing,
                 min_samples::Integer=window_size, center::Bool=false)::Polars.Expr

Compute a rolling rank: the rank of each value among those of its window. See [`rolling_mean`](@ref) for the
meaning of `window_size`, `min_samples`, and `center`.

- `method`: how to rank equal values: `:average` (default), `:min`, `:max`, `:dense` or `:random`. See
  [`rank`](@ref).
- `seed`: an integer with which `:random` gives the same ranks each time.
"""
function rolling_rank(
        expr::ExprLike, window_size::Integer, how::OptionName = :average; method::OptionName = how,
        seed::Union{Nothing, Integer} = nothing, min_samples::Integer = window_size, center::Bool = false
    )
    return Expr(API.polars_expr_rolling_rank(expr, window_size, min_samples, center, method, Nullable(seed)))
end

@curry rolling_rank(
    window_size::Integer, how::OptionName = :average; method::OptionName = how,
    seed::Union{Nothing, Integer} = nothing, min_samples::Integer = window_size, center::Bool = false,
)

"""
    rolling_skew(expr::Polars.Expr, window_size::Integer; bias::Bool=true,
                 min_samples::Integer=window_size, center::Bool=false)::Polars.Expr

Compute a rolling skew. See [`rolling_mean`](@ref) for the meaning of `window_size`, `min_samples`, and
`center`, and [`skew`](@ref) for `bias`.
"""
function rolling_skew(
        expr::ExprLike, window_size::Integer; bias::Bool = true, min_samples::Integer = window_size, center::Bool = false
    )
    return Expr(API.polars_expr_rolling_skew(expr, window_size, min_samples, center, bias))
end

@curry rolling_skew(
    window_size::Integer; bias::Bool = true, min_samples::Integer = window_size, center::Bool = false,
)

"""
    rolling_kurtosis(expr::Polars.Expr, window_size::Integer; fisher::Bool=true, bias::Bool=true,
                     min_samples::Integer=window_size, center::Bool=false)::Polars.Expr

Compute a rolling kurtosis. See [`rolling_mean`](@ref) for the meaning of `window_size`, `min_samples`, and
`center`, and [`kurtosis`](@ref) for `fisher` and `bias`.
"""
function rolling_kurtosis(
        expr::ExprLike, window_size::Integer; fisher::Bool = true, bias::Bool = true,
        min_samples::Integer = window_size, center::Bool = false
    )
    return Expr(API.polars_expr_rolling_kurtosis(expr, window_size, min_samples, center, fisher, bias))
end

@curry rolling_kurtosis(
    window_size::Integer; fisher::Bool = true, bias::Bool = true,
    min_samples::Integer = window_size, center::Bool = false,
)

"""
    rolling_corr(a, b, window_size::Integer; min_samples::Integer=window_size)::Polars.Expr

Compute the rolling correlation between two columns: the Pearson correlation of the values in the window that
ends at each row. `a` and `b` are expressions or names of columns. A row has a value if its window has at least
`min_samples` rows in which neither is `null`.

`window_size` can be a keyword, as in Python.

```julia
with_columns(df, rolling_corr("price", "volume", 20) |> alias("corr"))
```
"""
rolling_corr(a, b, window::Union{Nothing, Integer} = nothing; window_size::Union{Nothing, Integer} = window, options...) =
    _rolling_cov(API.polars_expr_rolling_corr, a, b, window_size; options...)

"""
    rolling_cov(a, b, window_size::Integer; min_samples::Integer=window_size, ddof::Integer=1)::Polars.Expr

Compute the rolling covariance between two columns. See [`rolling_corr`](@ref) for the arguments. `ddof` is the
"delta degrees of freedom": the divisor for a window of length `N` is `N - ddof`.
"""
rolling_cov(a, b, window::Union{Nothing, Integer} = nothing; window_size::Union{Nothing, Integer} = window, options...) =
    _rolling_cov(API.polars_expr_rolling_cov, a, b, window_size; options...)

function _rolling_cov(f, a, b, window_size; min_samples::Union{Nothing, Integer} = nothing, ddof::Integer = 1)
    window_size === nothing && throw(ArgumentError("`window_size`, the length of the window, is missing, as the 3 in `rolling_corr(a, b, 3)`"))
    return Expr(f(_as_expr(a), _as_expr(b), window_size, something(min_samples, window_size), ddof))
end

export rolling_mean, rolling_sum, rolling_min, rolling_max, rolling_std, rolling_var,
    rolling_median, rolling_quantile, rolling_rank, rolling_skew, rolling_kurtosis, rolling_corr, rolling_cov

"""The arguments of the C function of a window over the values of `by`, after its `expr`."""
_rolling_by(by, window_size::DurationLike, min_samples::Integer, closed::OptionName) =
    (_as_expr(by), _str(_duration_string(window_size))..., min_samples, closed)

"""
    rolling_mean_by(expr::Polars.Expr, by, window_size; min_samples::Integer=1,
                    closed::Symbol=:right)::Polars.Expr

Apply a rolling mean based on another column.

The window of a row is made of the rows whose value of `by` is within `window_size` before its own:
with the values `t_0, t_1, ..., t_n` of `by` and `closed = :right` (the default), the windows are
`(t_0 - window_size, t_0]`, `(t_1 - window_size, t_1]`, ..., `(t_n - window_size, t_n]`.

- `by`: the column that the windows are based on, as a name or an expression. Its type is `Date`,
  `DateTime` or an integer.
- `window_size`: the length of the window, as a string or a `Dates` period, such as `"2d"` or `Day(2)`,
  or `"2i"` for an integer column.
- `min_samples`: the number of values in the window that should be non-null before computing a result.
- `closed`: which sides of the interval are closed (inclusive): `:left`, `:right` (default), `:both`,
  or `:none`.

Note: unlike [`rolling_mean`](@ref), whose `min_samples` is the size of the window by default, a row
has a result as soon as its window has one value. A row whose window has none is `null`, also in
[`rolling_sum_by`](@ref), and so is a row whose value of `by` is `null`.

```julia
with_columns(df, col("x") |> rolling_mean_by("date", Day(2); closed = :both) |> alias("mean"))
```
"""
rolling_mean_by(expr::ExprLike, by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right) =
    Expr(API.polars_expr_rolling_mean_by(expr, _rolling_by(by, window_size, min_samples, closed)...))

@curry rolling_mean_by(by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right)

"""
    rolling_sum_by(expr::Polars.Expr, by, window_size; min_samples::Integer=1,
                   closed::Symbol=:right)::Polars.Expr

Apply a rolling sum based on another column. See [`rolling_mean_by`](@ref) for the meaning of `by`,
`window_size`, `min_samples`, and `closed`.
"""
rolling_sum_by(expr::ExprLike, by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right) =
    Expr(API.polars_expr_rolling_sum_by(expr, _rolling_by(by, window_size, min_samples, closed)...))

@curry rolling_sum_by(by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right)

"""
    rolling_min_by(expr::Polars.Expr, by, window_size; min_samples::Integer=1,
                   closed::Symbol=:right)::Polars.Expr

Apply a rolling minimum based on another column. See [`rolling_mean_by`](@ref) for the meaning of `by`,
`window_size`, `min_samples`, and `closed`.
"""
rolling_min_by(expr::ExprLike, by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right) =
    Expr(API.polars_expr_rolling_min_by(expr, _rolling_by(by, window_size, min_samples, closed)...))

@curry rolling_min_by(by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right)

"""
    rolling_max_by(expr::Polars.Expr, by, window_size; min_samples::Integer=1,
                   closed::Symbol=:right)::Polars.Expr

Apply a rolling maximum based on another column. See [`rolling_mean_by`](@ref) for the meaning of `by`,
`window_size`, `min_samples`, and `closed`.
"""
rolling_max_by(expr::ExprLike, by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right) =
    Expr(API.polars_expr_rolling_max_by(expr, _rolling_by(by, window_size, min_samples, closed)...))

@curry rolling_max_by(by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right)

"""
    rolling_median_by(expr::Polars.Expr, by, window_size; min_samples::Integer=1,
                      closed::Symbol=:right)::Polars.Expr

Apply a rolling median based on another column. See [`rolling_mean_by`](@ref) for the meaning of `by`,
`window_size`, `min_samples`, and `closed`.
"""
rolling_median_by(expr::ExprLike, by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right) =
    Expr(API.polars_expr_rolling_median_by(expr, _rolling_by(by, window_size, min_samples, closed)...))

@curry rolling_median_by(by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right)

"""
    rolling_std_by(expr::Polars.Expr, by, window_size; min_samples::Integer=1,
                   closed::Symbol=:right, ddof::Integer=1)::Polars.Expr

Apply a rolling std-dev based on another column. See [`rolling_mean_by`](@ref) for the meaning of `by`,
`window_size`, `min_samples`, and `closed`. `ddof` is the "delta degrees of freedom": the divisor used
for a window of `N` values is `N - ddof`.
"""
rolling_std_by(
    expr::ExprLike, by, window_size::DurationLike;
    min_samples::Integer = 1, closed::OptionName = :right, ddof::Integer = 1
) = Expr(API.polars_expr_rolling_std_by(expr, _rolling_by(by, window_size, min_samples, closed)..., ddof))

@curry rolling_std_by(
    by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right, ddof::Integer = 1,
)

"""
    rolling_var_by(expr::Polars.Expr, by, window_size; min_samples::Integer=1,
                   closed::Symbol=:right, ddof::Integer=1)::Polars.Expr

Apply a rolling variance based on another column. See [`rolling_mean_by`](@ref) for the meaning of `by`,
`window_size`, `min_samples`, and `closed`. `ddof` is the "delta degrees of freedom": the divisor used
for a window of `N` values is `N - ddof`.
"""
rolling_var_by(
    expr::ExprLike, by, window_size::DurationLike;
    min_samples::Integer = 1, closed::OptionName = :right, ddof::Integer = 1
) = Expr(API.polars_expr_rolling_var_by(expr, _rolling_by(by, window_size, min_samples, closed)..., ddof))

@curry rolling_var_by(
    by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right, ddof::Integer = 1,
)

"""
    rolling_quantile_by(expr::Polars.Expr, by, window_size, quantile::Real; min_samples::Integer=1,
                        closed::Symbol=:right, method::Symbol=:nearest)::Polars.Expr

Apply a rolling quantile based on another column. See [`rolling_mean_by`](@ref) for the meaning of `by`,
`window_size`, `min_samples`, and `closed`, and [`rolling_quantile`](@ref) for `quantile` and `method`.
"""
function rolling_quantile_by(
        expr::ExprLike, by, window_size::DurationLike, quantile::Real;
        min_samples::Integer = 1, closed::OptionName = :right, method::OptionName = :nearest
    )
    0 <= quantile <= 1 || throw(ArgumentError("quantile should be between 0.0 and 1.0, got $quantile"))
    options = _rolling_by(by, window_size, min_samples, closed)
    return Expr(API.polars_expr_rolling_quantile_by(expr, options..., quantile, method))
end

@curry rolling_quantile_by(
    by, window_size::DurationLike, quantile::Real;
    min_samples::Integer = 1, closed::OptionName = :right, method::OptionName = :nearest,
)

export rolling_mean_by, rolling_sum_by, rolling_min_by, rolling_max_by, rolling_median_by,
    rolling_std_by, rolling_var_by, rolling_quantile_by

"""
    rolling(expr::Polars.Expr, index_column; period, offset=nothing, closed::Symbol=:right)::Polars.Expr

Create rolling groups based on a temporal or integer column, and evaluate `expr` on each of them. It is
[`rolling`](@ref) of a frame followed by [`agg`](@ref), as an expression: the result has a row for each
row of the frame.

- `index_column`: the column that the windows are based on, as a name or an expression. Its type is
  `Date`, `DateTime` or an integer, and it has to be sorted.
- `period`: the length of the window, as a string or a `Dates` period, such as `"2d"` or `Day(2)`, or
  `"2i"` for an integer column.
- `offset`: where each window starts, relative to the row's own value. The default is minus `period`: the
  window ends at the row.
- `closed`: which sides of the interval are closed (inclusive): `:left`, `:right` (default), `:both`,
  or `:none`.

```julia
with_columns(df, col("x") |> sum |> rolling("date"; period = Day(2)) |> alias("sum"))
```
"""
function rolling(expr::ExprLike, index_column; period::DurationLike, offset = nothing, closed::OptionName = :right)
    period = _duration_string(period)
    offset = offset !== nothing ? _duration_string(offset) :
        startswith(period, '-') ? String(chopprefix(period, "-")) : "-$period"
    return Expr(API.polars_expr_rolling(expr, _as_expr(index_column), _str(period)..., _str(offset)..., closed))
end

"""
    rolling(index_column; period, offset=nothing, closed::Symbol=:right)::Base.Callable

Curried form of [`rolling`](@ref) for use with `|>`. `index_column` is the name of a column.
"""
rolling(index_column::ColId; options...) = expr -> rolling(expr, index_column; options...)

# The length of the window as a keyword, as it is often written in Python.
for f in (:rolling_skew, :rolling_kurtosis, :rolling_rank)
    @eval $f(expr::ExprLike; window_size::Integer, options...) = $f(expr, window_size; options...)
    @eval $f(; window_size::Integer, options...) = expr -> $f(expr, window_size; options...)
end
for f in (
        :rolling_mean, :rolling_sum, :rolling_min, :rolling_max, :rolling_std, :rolling_var, :rolling_median,
    )
    @eval $f(expr::ExprLike; window_size::Integer, options...) = $f(expr, window_size; options...)
    @eval $f(; window_size::Integer, options...) = expr -> $f(expr, window_size; options...)
    f_by = Symbol(f, :_by)
    @eval $f_by(expr::ExprLike, by; window_size::DurationLike, options...) = $f_by(expr, by, window_size; options...)
    @eval $f_by(by; window_size::DurationLike, options...) = expr -> $f_by(expr, by, window_size; options...)
    # A string is the column, or without the keyword the length, in the form for pipelines.
    @eval function $f_by(x::ExprLike, y::DurationLike; window_size::Union{Nothing, DurationLike} = nothing, options...)
        return window_size === nothing ? expr -> $f_by(expr, x, y; options...) : $f_by(x, y, window_size; options...)
    end
end
rolling_quantile(expr::ExprLike, quantile::Real; window_size::Integer, options...) =
    rolling_quantile(expr, window_size, quantile; options...)
rolling_quantile(quantile::Real; window_size::Integer, options...) =
    expr -> rolling_quantile(expr, window_size, quantile; options...)

"""
    rank(expr::Polars.Expr; method::Symbol=:average, descending::Bool=false, seed=nothing)::Polars.Expr
    rank(; method::Symbol=:average, descending::Bool=false, seed=nothing)::Base.Callable
    rank(series::Series; kwargs...)::Series

Assigns ranks to the values, dealing with ties according to `method`: one of `:average`
(default), `:min`, `:max`, `:dense`, `:ordinal`. `:average` gives `Float64`s, the others integers.
`descending` can also be called `rev`. `seed`, an integer, makes `:random` give the same ranks each time.
"""
function rank(
        expr::ExprLike; method::OptionName = :average, rev::Bool = false, descending::Bool = rev,
        seed::Union{Nothing, Integer} = nothing
    )
    Symbol(method) === :random && return Expr(API.polars_expr_rank_random(expr, descending, Nullable(seed)))
    return Expr(API.polars_expr_rank(expr, method, descending))
end
rank(expr::ExprLike, method::OptionName; options...) = rank(expr; method, options...)
rank(; options...) = expr -> rank(expr; options...)
rank(series::Series; options...) = select(DataFrame([series]), rank(col("*"); options...))[1] # not that of LinearAlgebra, which is 1

export rank

"""Resolves exactly one of `com`/`span`/`half_life`/`alpha` to a concrete decay factor in
`(0, 1]`, matching the one-liner conversions `EWMOptions`'s Rust-side builder methods use.
Errors if zero or more than one is given, or if the given one is out of its valid domain."""
function _resolve_ewm_alpha(; com = nothing, span = nothing, half_life = nothing, alpha = nothing)
    given = count(!isnothing, (com, span, half_life, alpha))
    given == 1 ||
        error("specify exactly one of `com`, `span`, `half_life`, `alpha` (got $given)")
    if alpha !== nothing
        0 < alpha <= 1 || error("require 0 < `alpha` <= 1, got $alpha")
        return Float64(alpha)
    elseif com !== nothing
        com >= 0 || error("require `com` >= 0, got $com")
        return 1.0 / (1.0 + com)
    elseif span !== nothing
        span >= 1 || error("require `span` >= 1, got $span")
        return 2.0 / (span + 1.0)
    else
        half_life > 0 || error("require `half_life` > 0, got $half_life")
        return 1.0 - exp(-log(2.0) / half_life)
    end
end

"""
    ewm_mean(expr::Polars.Expr; com=nothing, span=nothing, half_life=nothing, alpha=nothing,
             adjust::Bool=true, min_samples::Integer=1, ignore_nulls::Bool=false)::Polars.Expr

Compute the exponentially-weighted moving average.

Exactly one of `com`, `span`, `half_life`, `alpha` must be given, specifying the decay in terms
of center of mass (`alpha = 1 / (1 + com)`, `com >= 0`), span (`alpha = 2 / (span + 1)`,
`span >= 1`), half-life (`alpha = 1 - exp(-ln(2) / half_life)`, `half_life > 0`), or the smoothing
factor directly (`0 < alpha <= 1`).

`adjust` selects between the two weighting schemes: when `true` (default), weights are
`(1 - alpha)^i`; when `false`, the average is computed recursively,
`y[0] = x[0]; y[t] = (1 - alpha) * y[t - 1] + alpha * x[t]`.

`min_samples` is the minimum number of observations in a window required to produce a value
(otherwise `missing`). `ignore_nulls` controls whether weights are based on absolute (`false`, the
default) or relative (`true`) positions when nulls are present.

See [`ewm_mean_by`](@ref) for a decay by the time between the values, rather than by their number.
"""
function ewm_mean(
        expr::ExprLike; com = nothing, span = nothing, half_life = nothing, alpha = nothing,
        adjust::Bool = true, min_samples::Integer = 1, ignore_nulls::Bool = false
    )
    alpha = _resolve_ewm_alpha(; com, span, half_life, alpha)
    return Expr(API.polars_expr_ewm_mean(expr, alpha, adjust, min_samples, ignore_nulls))
end

@curry ewm_mean(;
    com = nothing, span = nothing, half_life = nothing, alpha = nothing,
    adjust::Bool = true, min_samples::Integer = 1, ignore_nulls::Bool = false,
)

export ewm_mean

"""
    ewm_std(expr::Polars.Expr; com=nothing, span=nothing, half_life=nothing, alpha=nothing,
            adjust::Bool=true, bias::Bool=false, min_samples::Integer=1,
            ignore_nulls::Bool=false)::Polars.Expr

Compute the exponentially-weighted moving standard deviation. See [`ewm_mean`](@ref) for
`com`/`span`/`half_life`/`alpha`, `adjust`, `min_samples`, and `ignore_nulls`.

If `bias` is `false` (default), the calculation is corrected for statistical bias.
"""
function ewm_std(
        expr::ExprLike; com = nothing, span = nothing, half_life = nothing, alpha = nothing,
        adjust::Bool = true, bias::Bool = false, min_samples::Integer = 1, ignore_nulls::Bool = false
    )
    alpha = _resolve_ewm_alpha(; com, span, half_life, alpha)
    return Expr(API.polars_expr_ewm_std(expr, alpha, adjust, bias, min_samples, ignore_nulls))
end

@curry ewm_std(;
    com = nothing, span = nothing, half_life = nothing, alpha = nothing,
    adjust::Bool = true, bias::Bool = false, min_samples::Integer = 1, ignore_nulls::Bool = false,
)

export ewm_std

"""
    ewm_var(expr::Polars.Expr; com=nothing, span=nothing, half_life=nothing, alpha=nothing,
            adjust::Bool=true, bias::Bool=false, min_samples::Integer=1,
            ignore_nulls::Bool=false)::Polars.Expr

Compute the exponentially-weighted moving variance. See [`ewm_mean`](@ref) for
`com`/`span`/`half_life`/`alpha`, `adjust`, `min_samples`, and `ignore_nulls`, and [`ewm_std`](@ref)
for `bias`.
"""
function ewm_var(
        expr::ExprLike; com = nothing, span = nothing, half_life = nothing, alpha = nothing,
        adjust::Bool = true, bias::Bool = false, min_samples::Integer = 1, ignore_nulls::Bool = false
    )
    alpha = _resolve_ewm_alpha(; com, span, half_life, alpha)
    return Expr(API.polars_expr_ewm_var(expr, alpha, adjust, bias, min_samples, ignore_nulls))
end

@curry ewm_var(;
    com = nothing, span = nothing, half_life = nothing, alpha = nothing,
    adjust::Bool = true, bias::Bool = false, min_samples::Integer = 1, ignore_nulls::Bool = false,
)

export ewm_var

# Without labels, polars makes them up from the intervals.
_cut_labels(labels::Union{Nothing, Vector{String}}) = _names(something(labels, String[]))

"""
    cut(expr::Polars.Expr, breaks::AbstractVector{<:Real}; labels::Union{Nothing,Vector{String}}=nothing,
        left_closed::Bool=false)::Polars.Expr

Bin continuous values into discrete categories, given explicit cut points. `breaks` are the
interior cut points (not including the implicit `-inf`/`inf` ends), so the result has
`length(breaks) + 1` categories.

`labels`, if given, must have `length(breaks) + 1` entries; otherwise labels are generated as
interval strings (`"(-inf, b]"`, `"(b1, b2]"`, ..., `"(bn, inf]"`, or the `"[...)"` form if
`left_closed` is `true`).

Returns a labelled Enum column, which materializes as `String` (see [`cast_categorical`](@ref)).

With CategoricalArrays.jl loaded, the bare `cut(expr, breaks)` also works.

!!! note
    `include_breaks` (returning a `Struct` of breakpoint and category together) is not
    implemented.

See also [`qcut`](@ref)/[`qcut_uniform`](@ref) for quantile-based binning.
"""
function cut(
        expr::ExprLike, breaks::AbstractVector{<:Real};
        labels::Union{Nothing, Vector{String}} = nothing, left_closed::Bool = false
    )
    breaks = Vector{Float64}(breaks)
    out = API.polars_expr_cut(expr, breaks, length(breaks), _cut_labels(labels)..., left_closed)
    return Expr(out)
end

@curry cut(breaks::AbstractVector{<:Real}; labels::Union{Nothing, Vector{String}} = nothing, left_closed::Bool = false)

"""
    qcut(expr::Polars.Expr, probs::AbstractVector{<:Real}; labels::Union{Nothing,Vector{String}}=nothing,
         left_closed::Bool=false, allow_duplicates::Bool=false)::Polars.Expr
    qcut(expr::Polars.Expr, n_bins::Integer; options...)::Polars.Expr

Bin continuous values into discrete categories based on their quantiles. `probs` are quantile
probabilities in `[0, 1]`; the result has `length(probs) + 1` categories. `n_bins` is the number of categories,
with uniform quantile probabilities.

`allow_duplicates`, if `true`, silently collapses repeated quantile breakpoints (which can occur
even with distinct probabilities, depending on the data) instead of raising.

Returns a `Categorical` column, which materializes as `String`. See [`cut`](@ref) for `labels`,
and [`qcut_uniform`](@ref) for uniformly-spaced probabilities given as a bin count.
"""
function qcut(
        expr::ExprLike, probs::AbstractVector{<:Real};
        labels::Union{Nothing, Vector{String}} = nothing, left_closed::Bool = false,
        allow_duplicates::Bool = false
    )
    probs = Vector{Float64}(probs)
    out = API.polars_expr_qcut(
        expr, probs, length(probs), _cut_labels(labels)..., left_closed, allow_duplicates
    )
    return Expr(out)
end

@curry qcut(
    probs::AbstractVector{<:Real}; labels::Union{Nothing, Vector{String}} = nothing,
    left_closed::Bool = false, allow_duplicates::Bool = false,
)

qcut(expr::ExprLike, n_bins::Integer; options...) = qcut_uniform(expr, n_bins; options...)
qcut(n_bins::Integer; options...) = qcut_uniform(n_bins; options...)

export qcut

"""
    qcut_uniform(expr::Polars.Expr, n_bins::Integer; labels::Union{Nothing,Vector{String}}=nothing,
                 left_closed::Bool=false, allow_duplicates::Bool=false)::Polars.Expr

Like [`qcut`](@ref), but with `n_bins` uniformly-spaced quantile probabilities instead of an
explicit `probs` list.
"""
function qcut_uniform(
        expr::ExprLike, n_bins::Integer;
        labels::Union{Nothing, Vector{String}} = nothing, left_closed::Bool = false,
        allow_duplicates::Bool = false
    )
    return Expr(API.polars_expr_qcut_uniform(expr, n_bins, _cut_labels(labels)..., left_closed, allow_duplicates))
end

@curry qcut_uniform(
    n_bins::Integer; labels::Union{Nothing, Vector{String}} = nothing,
    left_closed::Bool = false, allow_duplicates::Bool = false,
)

export qcut_uniform

"""
    ewm_sum(expr::Polars.Expr; com=nothing, span=nothing, half_life=nothing, alpha=nothing,
            min_samples::Integer=1, ignore_nulls::Bool=false)::Polars.Expr

Calculate the exponentially-weighted moving sum: `y[0] = x[0]; y[t] = (1 - alpha) * y[t - 1] + x[t]`. See
[`ewm_mean`](@ref) for `com`/`span`/`half_life`/`alpha`, `min_samples`, and `ignore_nulls`.
"""
function ewm_sum(
        expr::ExprLike; com = nothing, span = nothing, half_life = nothing, alpha = nothing,
        min_samples::Integer = 1, ignore_nulls::Bool = false
    )
    alpha = _resolve_ewm_alpha(; com, span, half_life, alpha)
    return Expr(API.polars_expr_ewm_sum(expr, alpha, min_samples, ignore_nulls))
end

@curry ewm_sum(;
    com = nothing, span = nothing, half_life = nothing, alpha = nothing,
    min_samples::Integer = 1, ignore_nulls::Bool = false,
)

export ewm_sum

"""
    ewm_mean_by(expr::Polars.Expr, by; half_life)::Polars.Expr

Calculate the exponentially-weighted moving average by a time column: the weight of a value halves with each
`half_life` that has passed since, whatever the number of values in between.

- `by`: the times of the values, as an expression or the name of a column of type `Date`, `DateTime` or integer.
  It doesn't have to be sorted.
- `half_life`: the length of time after which a value has half of its weight, as a string such as `"4d"`, or a
  `Dates` period of a fixed length, such as `Day(4)`. For an integer column, it is a string such as `"3i"`.

With `x` the values and `t` their times, in order: `y[0] = x[0]`, and
`y[i] = alpha[i] * x[i] + (1 - alpha[i]) * y[i - 1]`, where `alpha[i] = 1 - exp(-ln(2) * (t[i] - t[i-1]) / half_life)`.

```julia
with_columns(df, col("price") |> ewm_mean_by("date"; half_life = Day(4)) |> alias("smooth"))
```
"""
ewm_mean_by(expr::ExprLike, by; half_life::DurationLike) =
    Expr(API.polars_expr_ewm_mean_by(expr, _as_expr(by), _str(_duration_string(half_life))...))

@curry ewm_mean_by(by; half_life::DurationLike)

"""
    ewm_sum_by(expr::Polars.Expr, by; half_life)::Polars.Expr

Calculate the exponentially-weighted moving sum by a time column: the sum of the values so far, in which the
weight of a value halves with each `half_life` that has passed since. See [`ewm_mean_by`](@ref) for `by` and
`half_life`.
"""
ewm_sum_by(expr::ExprLike, by; half_life::DurationLike) =
    Expr(API.polars_expr_ewm_sum_by(expr, _as_expr(by), _str(_duration_string(half_life))...))

@curry ewm_sum_by(by; half_life::DurationLike)

export ewm_mean_by, ewm_sum_by
