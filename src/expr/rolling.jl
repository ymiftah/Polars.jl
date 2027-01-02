# Functions over a window that moves along the rows: of a number of rows, or with `_by`, of a length of time.

"""
    rolling_mean(expr::Polars.Expr, window_size::Integer; weights=nothing,
                 min_samples::Integer=window_size, center::Bool=false)::Polars.Expr

Apply a rolling mean (moving average) over the values.

A window of length `window_size` traverses the values; the window at a given row includes the
row itself and the `window_size - 1` elements before it. `min_samples` is the number of non-null
values required in the window before a result is computed (defaults to `window_size`, so the
leading `min_samples - 1` rows are `null`). `center` labels each window's result at its middle
row instead of its last.

`weights` is a vector of `window_size` numbers, by which the values in the window are multiplied. The result of
`rolling_mean` is then the sum of these divided by the sum of the weights.

```julia
with_columns(df, col("price") |> rolling_mean(3; weights = [0.25, 0.5, 0.25]) |> alias("smooth"))
```
"""
function rolling_mean(
        expr::ExprLike, window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
        min_samples::Integer = window_size, center::Bool = false
    )
    weights === nothing || return _rolling_weighted(:mean, expr, window_size, weights, min_samples, center)
    return Expr(API.polars_expr_rolling_mean(expr, window_size, min_samples, center))
end

@curry rolling_mean(
    window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
    min_samples::Integer = window_size, center::Bool = false,
)

"""
    rolling_sum(expr::Polars.Expr, window_size::Integer; weights=nothing,
                min_samples::Integer=window_size, center::Bool=false)::Polars.Expr

Apply a rolling sum over the values. See [`rolling_mean`](@ref) for the meaning of `window_size`,
`weights`, `min_samples`, and `center`.
"""
function rolling_sum(
        expr::ExprLike, window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
        min_samples::Integer = window_size, center::Bool = false
    )
    weights === nothing || return _rolling_weighted(:sum, expr, window_size, weights, min_samples, center)
    return Expr(API.polars_expr_rolling_sum(expr, window_size, min_samples, center))
end

@curry rolling_sum(
    window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
    min_samples::Integer = window_size, center::Bool = false,
)

"""
    rolling_min(expr::Polars.Expr, window_size::Integer; weights=nothing,
                min_samples::Integer=window_size, center::Bool=false)::Polars.Expr

Apply a rolling minimum over the values. See [`rolling_mean`](@ref) for the meaning of
`window_size`, `weights`, `min_samples`, and `center`.
"""
function rolling_min(
        expr::ExprLike, window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
        min_samples::Integer = window_size, center::Bool = false
    )
    weights === nothing || return _rolling_weighted(:min, expr, window_size, weights, min_samples, center)
    return Expr(API.polars_expr_rolling_min(expr, window_size, min_samples, center))
end

@curry rolling_min(
    window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
    min_samples::Integer = window_size, center::Bool = false,
)

"""
    rolling_max(expr::Polars.Expr, window_size::Integer; weights=nothing,
                min_samples::Integer=window_size, center::Bool=false)::Polars.Expr

Apply a rolling maximum over the values. See [`rolling_mean`](@ref) for the meaning of
`window_size`, `weights`, `min_samples`, and `center`.
"""
function rolling_max(
        expr::ExprLike, window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
        min_samples::Integer = window_size, center::Bool = false
    )
    weights === nothing || return _rolling_weighted(:max, expr, window_size, weights, min_samples, center)
    return Expr(API.polars_expr_rolling_max(expr, window_size, min_samples, center))
end

@curry rolling_max(
    window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
    min_samples::Integer = window_size, center::Bool = false,
)

"""
    rolling_std(expr::Polars.Expr, window_size::Integer; weights=nothing,
                min_samples::Integer=window_size, center::Bool=false, ddof::Integer=1)::Polars.Expr

Compute a rolling standard deviation. See [`rolling_mean`](@ref) for the meaning of
`window_size`, `weights`, `min_samples`, and `center`. `ddof` is the "delta degrees of freedom": the divisor
used for a window of length `N` is `N - ddof`.
"""
function rolling_std(
        expr::ExprLike, window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
        min_samples::Integer = window_size, center::Bool = false, ddof::Integer = 1
    )
    weights === nothing || return _rolling_weighted(:std, expr, window_size, weights, min_samples, center; ddof)
    return Expr(API.polars_expr_rolling_std(expr, window_size, min_samples, center, ddof))
end

@curry rolling_std(
    window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
    min_samples::Integer = window_size, center::Bool = false, ddof::Integer = 1,
)

"""
    rolling_var(expr::Polars.Expr, window_size::Integer; weights=nothing,
                min_samples::Integer=window_size, center::Bool=false, ddof::Integer=1)::Polars.Expr

Compute a rolling variance. See [`rolling_mean`](@ref) for the meaning of `window_size`,
`weights`, `min_samples`, and `center`. `ddof` is the "delta degrees of freedom": the divisor used for a
window of length `N` is `N - ddof`.
"""
function rolling_var(
        expr::ExprLike, window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
        min_samples::Integer = window_size, center::Bool = false, ddof::Integer = 1
    )
    weights === nothing || return _rolling_weighted(:var, expr, window_size, weights, min_samples, center; ddof)
    return Expr(API.polars_expr_rolling_var(expr, window_size, min_samples, center, ddof))
end

@curry rolling_var(
    window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
    min_samples::Integer = window_size, center::Bool = false, ddof::Integer = 1,
)

"""
    rolling_median(expr::Polars.Expr, window_size::Integer; weights=nothing,
                   min_samples::Integer=window_size, center::Bool=false)::Polars.Expr

Apply a rolling median. See [`rolling_mean`](@ref) for the meaning of `window_size`,
`weights`, `min_samples`, and `center`.
"""
function rolling_median(
        expr::ExprLike, window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
        min_samples::Integer = window_size, center::Bool = false
    )
    weights === nothing || return _rolling_weighted(:median, expr, window_size, weights, min_samples, center)
    return Expr(API.polars_expr_rolling_median(expr, window_size, min_samples, center))
end

@curry rolling_median(
    window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
    min_samples::Integer = window_size, center::Bool = false,
)

"""
    rolling_quantile(expr::Polars.Expr, window_size::Integer, quantile::Real; weights=nothing,
                     min_samples::Integer=window_size, center::Bool=false,
                     method::Symbol=:nearest)::Polars.Expr

Apply a rolling quantile. See [`rolling_mean`](@ref) for the meaning of `window_size`, `weights`,
`min_samples`, and `center`. `method` controls how a quantile that falls between two values is
resolved -- one of `:nearest` (default), `:lower`, `:higher`, `:midpoint`, `:linear`,
`:equiprobable` (see [`quantile`](@ref) for details). A `quantile` outside 0 to 1 is an
`ArgumentError`.
"""
function rolling_quantile(
        expr::ExprLike, window_size::Integer, quantile::Real; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
        min_samples::Integer = window_size, center::Bool = false, method::OptionName = :nearest
    )
    0 <= quantile <= 1 || throw(ArgumentError("quantile should be between 0.0 and 1.0, got $quantile"))
    weights === nothing || return _rolling_weighted(:quantile, expr, window_size, weights, min_samples, center; quantile, method)
    return Expr(API.polars_expr_rolling_quantile(expr, window_size, min_samples, center, quantile, method))
end

@curry rolling_quantile(
    window_size::Integer, quantile::Real; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
    min_samples::Integer = window_size, center::Bool = false, method::OptionName = :nearest,
)

function _rolling_weighted(
        f::Symbol, expr, window_size, weights, min_samples, center;
        ddof = 1, quantile = 0.5, method::OptionName = :nearest
    )
    length(weights) == window_size ||
        throw(ArgumentError("`weights` needs a number for each of the $window_size rows of the window, but has $(length(weights))"))
    weights = Vector{Float64}(weights)
    return Expr(API.polars_expr_rolling_weighted(expr, f, window_size, weights, min_samples, center, ddof, quantile, method))
end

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
rolling_corr(a, b, window::Union{Nothing, Integer} = nothing; window_size::Union{Nothing, Integer} = window, min_samples::Union{Nothing, Integer} = nothing) =
    _rolling_cov(API.polars_expr_rolling_corr, a, b, window_size; min_samples)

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
has a result as soon as its window has one value. A row whose window has none is `null`, and so is a row whose
value of `by` is `null`.

```julia
with_columns(df, col("x") |> rolling_mean_by("date", Day(2); closed = :both) |> alias("mean"))
```
"""
rolling_mean_by(expr::ExprLike, by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right) =
    Expr(API.polars_expr_rolling_mean_by(expr, _rolling_by(by, window_size, min_samples, closed)...))

@curry rolling_mean_by(by, window_size::DurationLike; min_samples::Integer = 1, closed::OptionName = :right)

"""
    rolling_sum_by(expr::Polars.Expr, by, window_size; min_samples::Integer=0,
                   closed::Symbol=:right)::Polars.Expr

Apply a rolling sum based on another column. See [`rolling_mean_by`](@ref) for the meaning of `by`,
`window_size`, `min_samples`, and `closed`. The sum of a window without values is 0, or `null` with `min_samples = 1`.
"""
rolling_sum_by(expr::ExprLike, by, window_size::DurationLike; min_samples::Integer = 0, closed::OptionName = :right) =
    Expr(API.polars_expr_rolling_sum_by(expr, _rolling_by(by, window_size, min_samples, closed)...))

@curry rolling_sum_by(by, window_size::DurationLike; min_samples::Integer = 0, closed::OptionName = :right)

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
    offset = _window_offset(offset, period)
    return Expr(API.polars_expr_rolling(expr, _as_expr(index_column), _str(period)..., _str(offset)..., closed))
end

"""Where a rolling window starts: `offset`, or `period` before the row."""
_window_offset(offset, period::String) = _duration_string(offset)
_window_offset(::Nothing, period::String) = startswith(period, '-') ? String(chopprefix(period, "-")) : "-$period"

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
    rolling_rank_by(expr::Polars.Expr, by, window_size, method::Symbol=:average; seed=nothing,
                    min_samples::Integer=1, closed::Symbol=:right)::Polars.Expr

Compute a rolling rank based on another column: the rank of each value among those of its window. See
[`rolling_mean_by`](@ref) for the meaning of `by`, `window_size`, `min_samples`, and `closed`, and
[`rolling_rank`](@ref) for `method` and `seed`.

Note: the rows should be sorted by `by`. As in Python, the ranks are wrong otherwise, and where rows with a null have the same time as
others.
"""
function rolling_rank_by(
        expr::ExprLike, by, window_size::DurationLike, how::OptionName = :average; method::OptionName = how,
        seed::Union{Nothing, Integer} = nothing, min_samples::Integer = 1, closed::OptionName = :right
    )
    arguments = _rolling_by(by, window_size, min_samples, closed)
    return Expr(API.polars_expr_rolling_rank_by(expr, arguments..., method, Nullable(seed)))
end

@curry rolling_rank_by(
    by, window_size::DurationLike; method::OptionName = :average, seed::Union{Nothing, Integer} = nothing,
    min_samples::Integer = 1, closed::OptionName = :right,
)
rolling_rank_by(by::ColId, window_size::DurationLike, method::OptionName; options...) =
    expr -> rolling_rank_by(expr, by, window_size, method; options...)

export rolling_rank_by
