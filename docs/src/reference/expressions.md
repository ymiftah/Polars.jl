# Expressions

An `Expr` is a lazy column computation evaluated inside a context such as `select`, `with_columns`, `filter`, or `agg`. Expressions are composed left-to-right with `|>`, mirroring Python and Rust Polars' method chaining.

For functions that construct an expression from scratch (`col`, `lit`, `when`, horizontal reductions, ranges), see [Functions](@ref).

```@setup expressions
using Polars, Chain, Dates
df = DataFrame((; x = [1, 2, 3, 4], y = [true, false, true, false]))
```

```@docs
Polars.Expr
```

## [Aggregation](@id expr-aggregation)

Functions that reduce a column (or group) to a single summary value.

```@docs
sum
min
max
arg_min
arg_max
max_by
min_by
nan_min
nan_max
mean
median
std
var
quantile
approx_quantile
cov
cor
spearman_rank_corr
skew
Polars.kurtosis
count
n_unique
approx_n_unique
Base.first
Base.last
prod
value_counts
unique_counts
Polars.mode
```

`Polars.mode` is not exported, as StatsBase.jl has a function of this name; with StatsBase.jl loaded, bare `mode` also works. It returns every value that occurs most often:

```@example expressions
select(DataFrame((; x = [1, 2, 2, 3, 3])), col("x") |> Polars.mode(; maintain_order = true))
```

```@example expressions
select(
    df,
    col("x") |> sum |> alias("sum"),
    col("x") |> mean |> alias("mean"),
    col("x") |> std |> alias("std"),
)
```

```@example expressions
df_agg = DataFrame((; x = [3, 1, 4, 2]))
select(
    df_agg,
    col("x") |> min |> alias("min"),
    col("x") |> max |> alias("max"),
    col("x") |> arg_min |> alias("arg_min"),
    col("x") |> arg_max |> alias("arg_max"),
    col("x") |> count |> alias("count"),
    col("x") |> n_unique |> alias("n_unique"),
    col("x") |> first |> alias("first"),
    col("x") |> last |> alias("last"),
)
```

Unlike `min` and `max`, which ignore `NaN`, `nan_min` and `nan_max` propagate `NaN`:

```@example expressions
df_nan = DataFrame((; x = [1.0, NaN, 3.0]))
select(
    df_nan,
    col("x") |> min |> alias("min"),
    col("x") |> nan_min |> alias("nan_min"),
    col("x") |> max |> alias("max"),
    col("x") |> nan_max |> alias("nan_max"),
)
```

`maximum` and `minimum` are the same as `max` and `min`, for those who are used to Julia's names. `any` and `all` reduce a column of `Bool`s, or a condition:

```@example expressions
select(df, (col("x") > 3) |> any |> alias("any"), (col("x") > 0) |> all |> alias("all"))
```

Pairwise reductions (`cov`, `cor`, `spearman_rank_corr`) take two expressions:

```@example expressions
df_corr = DataFrame((; x = [1.0, 2.0, 3.0, 4.0], y = [1.0, 8.0, 27.0, 64.0]))
select(
    df_corr,
    cov(col("x"), col("y")) |> alias("cov"),
    cor(col("x"), col("y")) |> alias("pearson"),
    spearman_rank_corr(col("x"), col("y")) |> alias("spearman"),
)
```

`value_counts` returns a `Struct` column of value/count pairs that can be unpacked with `Structs.field_by_name`:

```@example expressions
df_vc = DataFrame((; g = ["a", "a", "b", "b", "b"]))
counts = select(df_vc, col("g") |> value_counts(; sort = true) |> alias("vc"))
select(
    counts,
    col("vc") |> Structs.field_by_name("g"),
    col("vc") |> Structs.field_by_name("count"),
)
```

Distribution shape statistics (`skew`, `Polars.kurtosis`; bare `kurtosis` and `skewness` also work when StatsBase.jl is loaded):

```@example expressions
df_shape = DataFrame((; x = [1, 2, 3, 2, 2, 3, 0]))
select(
    df_shape,
    col("x") |> skew |> alias("skew"),
    col("x") |> Polars.kurtosis |> alias("kurtosis"),
)
```

`unique` (documented on [DataFrame](@ref)) also works on expressions. Inside `agg`, distinct values per group are collected into a `List`:

```@example expressions
df_u = DataFrame((; g = ["a", "a", "b"], x = [1, 1, 2]))
@chain df_u begin
    lazy
    group_by("g"; maintain_order = true)
    agg(col("x") |> unique |> alias("distinct_x"))
    collect
end
```

## Boolean

```@docs
not
Base.:!(::Polars.Expr)
is_finite
is_infinite
is_nan
is_null
is_not_null
is_duplicated
is_unique
is_first_distinct
is_last_distinct
is_between
is_close
Base.isapprox
is_sorted
eq
eq_missing
ne_missing
Base.lt
gt
or
xor
and
```

The bits of integers, for each value or over all of them. The functions of a single number that `Base` has work for expressions too, such as `col("x") |> count_ones`:

```@docs
bitwise_count_ones
bitwise_count_zeros
bitwise_leading_ones
bitwise_leading_zeros
bitwise_trailing_ones
bitwise_trailing_zeros
bitwise_and
bitwise_or
bitwise_xor
```

```@example expressions
df_flags = DataFrame((; x = Union{Float64, Missing}[1.0, NaN, Inf, missing]))
select(
    df_flags,
    col("x"),
    col("x") |> is_finite |> alias("finite"),
    col("x") |> is_infinite |> alias("infinite"),
    col("x") |> is_nan |> alias("nan"),
    col("x") |> is_null |> alias("null"),
    col("x") |> is_not_null |> alias("not_null"),
)
```

```@example expressions
select(df, col("y") |> not |> alias("not_y"))
```

```@example expressions
df_dup = DataFrame((; x = [1, 1, 2, 3, 3, 3]))
select(
    df_dup,
    col("x"),
    col("x") |> is_duplicated |> alias("dup"),
    col("x") |> is_unique |> alias("uniq"),
)
```

```@example expressions
df_between = DataFrame((; x = [1, 2, 3, 4, 5]))
select(
    df_between,
    col("x"),
    col("x") |> is_between(2, 4) |> alias("between"),
)
```

## Computation

Math, rounding, null handling, cumulative, rolling, and exponentially-weighted operations.

```@docs
Base.abs
floor
ceil
sqrt
cbrt
exp
sign
cos
sin
tan
cot
cosh
sinh
tanh
arccos
arccosh
arcsin
arcsinh
arctanh
arctan
degrees
radians
arctan2
dot
entropy
Base.log10
Base.log1p
x_log_y
erf
erfc
pow
add
sub
mul
Base.:/(::Polars.Expr, ::Polars.Expr)
Base.div
Base.rem
Base.fld
Base.mod
Base.round
round_sig_figs
Base.trunc
clip
clip_min
clip_max
Base.log
Base.diff
pct_change
shift
shift_and_fill
interpolate
interpolate_by
cum_sum
cum_prod
cum_min
cum_max
cum_count
cumulative_eval
rolling_mean
rolling_sum
rolling_min
rolling_max
rolling_std
rolling_var
rolling_median
rolling_quantile
rolling_rank
rolling_rank_by
rolling_skew
rolling_kurtosis
rolling_corr
rolling_cov
rolling_mean_by
rolling_sum_by
rolling_min_by
rolling_max_by
rolling_median_by
rolling_std_by
rolling_var_by
rolling_quantile_by
ewm_mean
ewm_mean_by
ewm_sum
ewm_sum_by
ewm_std
ewm_var
rank
null_count
has_nulls
Base.replace
replace_strict
fill_null
forward_fill
backward_fill
fill_nan
Base.coalesce
```

```@example expressions
select(
    df,
    ((col("x") + 1) * 2) |> alias("plus_one_times_two"),
    (col("x") ^ 2) |> alias("squared"),
)
```

```@example expressions
df_math = DataFrame((; x = [-4.0, 9.0, 2.5]))
select(
    df_math,
    col("x") |> abs |> alias("abs"),
    col("x") |> floor |> alias("floor"),
    col("x") |> ceil |> alias("ceil"),
    col("x") |> abs |> sqrt |> alias("sqrt"),
    col("x") |> exp |> alias("exp"),
    col("x") |> sign |> alias("sign"),
)
```

```@example expressions
select(
    df_math,
    (col("x") ^ 2) |> alias("squared"),
    log(2, col("x") |> abs) |> alias("log2"),
    (col("x") % 3) |> alias("rem3"),
)
```

```@example expressions
df_trig = DataFrame((; theta = [0.0, pi / 2, pi]))
select(
    df_trig,
    col("theta") |> cos |> alias("cos"),
    col("theta") |> sin |> alias("sin"),
    col("theta") |> tan |> alias("tan"),
    col("theta") |> cosh |> alias("cosh"),
    col("theta") |> sinh |> alias("sinh"),
    col("theta") |> tanh |> alias("tanh"),
)
```

!!! note "`log` argument order"
    `log(x)` is the natural logarithm. `log(base, x)` follows `Base.log` (`log(2, 8) == 3`), taking the base first rather than the value first. Write `log(2, col("x"))` for $\log_2(x)$, or `log(col("x"); base = 2)`.

Julia's names `asin`, `acos`, `atan`, `asinh`, `acosh`, `atanh` and `clamp` do the same as `arcsin`, `arccos`, `arctan`, `arcsinh`, `arccosh`, `arctanh` and `clip`.

```@example expressions
df_math2 = DataFrame((; x = [1.0, 100.0], theta = [1.0, 0.0]))
select(
    df_math2,
    col("theta") |> arccos |> alias("arccos"),
    col("theta") |> degrees |> alias("degrees"),
    col("theta") |> radians |> alias("radians"),
    col("x") |> log10 |> alias("log10"),
    col("x") |> log1p |> alias("log1p"),
)
```

Missing values, `NaN`, and value replacement. `drop_nulls` and `drop_nans` leave out the missing values and the `NaN`s of an expression, and whole rows of a frame:

```@example expressions
df_null = DataFrame((; x = Union{Float64, Missing}[1.0, NaN, Inf, missing]))
select(
    df_null,
    col("x") |> null_count |> alias("nulls"),
    col("x") |> drop_nans |> alias("no_nans"),
)
```

```@example expressions
df_nan2 = DataFrame((; x = [1.0, NaN, 3.0]))
select(df_nan2, col("x") |> fill_nan(0.0) |> alias("filled"))
```

```@example expressions
df_fill = DataFrame((; x = [1, missing, missing, 4]))
select(
    df_fill,
    col("x") |> fill_null(; strategy = :forward) |> alias("ffill"),
    col("x") |> backward_fill |> alias("bfill"),
)
```

```@example expressions
df_interp = DataFrame((; x = [missing, 1.0, missing, missing, 4.0, missing]))
select(
    df_interp,
    col("x") |> interpolate |> alias("linear"),
    col("x") |> interpolate(; method = :nearest) |> alias("nearest"),
)
```

```@example expressions
df_rep = DataFrame((; x = ["a", "b", "c", "d"]))
select(
    df_rep,
    replace(col("x"), "a" => "A", "c" => "C") |> alias("replaced"),
    col("x") |> replace_strict("a", "A"; default = "?") |> alias("strict"),
)
```

```@example expressions
df_coal = DataFrame((; a = [missing, 2, missing], b = [1, missing, missing], c = [9, 9, 9]))
select(df_coal, coalesce(col("a"), col("b"), col("c")) |> alias("first_non_null"))
```

Shifts, rolling windows, and exponentially-weighted moving statistics:

```@example expressions
df_shift = DataFrame((; x = [10, 20, 30]))
select(
    df_shift,
    col("x") |> shift(1) |> alias("shifted"),
    col("x") |> pct_change(1) |> alias("pct_change"),
)
```

```@example expressions
df_roll = DataFrame((; x = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]))
select(
    df_roll,
    col("x"),
    col("x") |> rolling_mean(3) |> alias("rolling_mean"),
    col("x") |> rolling_mean(3; center = true) |> alias("centered"),
    col("x") |> rolling_std(3) |> alias("std"),
    col("x") |> rolling_var(3; ddof = 0) |> alias("var_pop"),
)
```

A window can also be a length of time, or a distance in another column, rather than a number of rows. The `rolling_*_by` functions take the column and the length. [`rolling`](@ref) does the same for any expression: it is evaluated on the rows of each window.

```@example expressions
df_by = DataFrame((; date = Date(2024, 1, 1) .+ Day.([0, 1, 2, 3, 5]), x = [2, 1, 2, 4, 2]))
with_columns(
    df_by,
    col("x") |> rolling_sum_by("date", Day(2)) |> alias("sum_2d"),
    col("x") |> rolling_mean_by("date", "2d"; closed = :both) |> alias("mean_both"),
    col("x") |> max |> rolling("date"; period = Day(3)) |> alias("max_3d"),
)
```

```@example expressions
df_ewm = DataFrame((; x = [2.0, 5.0, 3.0]))
select(
    df_ewm,
    col("x"),
    col("x") |> ewm_mean(; alpha = 0.5) |> alias("ewm_mean"),
    col("x") |> ewm_std(; alpha = 0.5) |> alias("ewm_std"),
)
```

## Manipulation and selection

```@docs
implode
flatten
reverse
is_in
top_k
top_k_by
bottom_k
bottom_k_by
arg_sort
arg_sort_by
gather
gather_every
Base.get(::Polars.Expr, ::Any)
limit
slice
sort_by
over
as_struct
sample_n
sample_frac
Polars.sample
index_of
arg_true
arg_where
search_sorted
peak_min
peak_max
repeat_by
hash_values
rle
rle_id
arg_unique
to_physical
lower_bound
upper_bound
extend_constant
shuffle
Base.reshape
```

`filter`, `sort`, `head`, and `tail` also have `Expr` methods (documented alongside their frame counterparts in [DataFrame](@ref)) for operating on an expression's own values inside `agg` or `over`.

```@example expressions
df_topk = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [3, 1, 10, 20, 5]))
select(df_topk, col("x") |> top_k(2) |> alias("top2"))
```

```@example expressions
df_shape2 = DataFrame((; x = [10, 20, 30]))
select(df_shape2, col("x") |> reverse |> alias("reversed"))
```

```@example expressions
imploded = select(df_shape2, col("x") |> implode |> alias("x"))
select(imploded, col("x") |> flatten |> alias("flattened"))
```

Window evaluation (`over`) and sorting by another key (`sort_by`):

```@example expressions
df_win = DataFrame((; g = ["a", "a", "b", "b", "b"], t = [2, 1, 3, 1, 2], x = [20, 10, 30, 5, 15]))
select(df_win, col("x") |> sort_by("t"; rev = true))
```

```@example expressions
with_columns(df_win, col("x") |> sum |> over("g") |> alias("group_total"))
```

Sampling and indexing (`gather` uses 0-based indices so it composes directly with `arg_sort`, `arg_min`, and `arg_max`):

```@example expressions
df_sample = DataFrame((; x = collect(1:10)))
select(df_sample, col("x") |> sample_n(3; seed = 42))
```

```@example expressions
df_gather = DataFrame((; x = [10, 20, 30, 40]))
select(
    df_gather,
    col("x") |> gather([0, -1]) |> alias("first_last"),
    col("x") |> gather_every(2) |> alias("every_other"),
)
```

Finding positions (`index_of`, `arg_true` and `search_sorted` return 0-based positions, like `arg_sort`):

```@example expressions
df_pos = DataFrame((; x = [1, 3, 3, 5, 8]))
select(
    df_pos,
    col("x") |> index_of(3) |> alias("index_of"),
    col("x") |> search_sorted(4) |> alias("search_sorted"),
    (col("x") > 2) |> arg_true |> implode |> alias("arg_true"),
)
```

Run-length encoding (`rle` and `rle_id`):

```@example expressions
df_rle = DataFrame((; x = [1, 1, 2, 2, 2, 3]))
select(df_rle, col("x") |> rle)
```

```@example expressions
select(df_rle, col("x"), col("x") |> rle_id |> alias("run_id"))
```

## Binning

```@docs
Polars.cut
qcut
qcut_uniform
bin_intervals
bin_quantiles
bin_ranks
hist
```

With CategoricalArrays.jl loaded, bare `cut` also works.

```@example expressions
df_cut = DataFrame((; x = [-2, -1, 0, 1, 2]))
select(
    df_cut,
    col("x"),
    col("x") |> Polars.cut([-1.0, 1.0]) |> alias("cut"),
    col("x") |> qcut([0.25, 0.50]) |> alias("qcut"),
    col("x") |> qcut_uniform(2; labels = ["low", "high"]) |> alias("qcut_uniform"),
)
```

## Name

```@docs
alias
prefix
suffix
prefix_fields
suffix_fields
to_lowercase
to_uppercase
keep_name
map_name
replace_name
strip_name_prefix
strip_name_suffix
map_fields
```

```@example expressions
df_name = DataFrame((; x = [1, 2, 3]))
select(df_name, col("x") |> alias("renamed") |> keep_name)
```

```@example expressions
df_struct = DataFrame((; x = [(a = 1, b = 2)]))
select(df_struct, col("x") |> prefix_fields("p_"))
```

## [Casting](@id casting)

```@docs
cast
cast_datetime
Polars.Datetime
cast_duration
cast_decimal
cast_categorical
cast_enum
Base.reinterpret
```

`cast` handles numbers (`Int128` and `UInt128` too), `Bool`, `String`, `Vector{UInt8}`, `Date`, `Time`, `DateTime`, `Dates.Nanosecond`, `Dates.Microsecond`, `Dates.Millisecond`, `Decimal{P, S}` of DataDecimals.jl (see [Decimals](@ref)), vectors and named tuples of these, for lists and structs, and [`Polars.Datetime`](@ref) for a `Datetime` with another unit or a time zone. Use `cast_datetime`, `cast_duration`, `cast_decimal`, `cast_categorical`, and `cast_enum` when passing explicit Polars dtype parameters:

A value that can't be cast raises an error. With `strict = false`, it becomes `missing`:

```@example expressions
select(DataFrame((; text = ["1", "x"])), col("text") |> cast(Int64; strict = false))
```

```@example expressions
df_cast = DataFrame((; ns = Int64[0, 3_600_000_000_000]))
select(df_cast, col("ns") |> cast_duration(; time_unit = :ns) |> alias("d"))
```

## Named binary functions

Every arithmetic, comparison, and logical operator also has a named-function equivalent, useful when constructing expressions programmatically:

| Function | Operator equivalent |
|---|---|
| `eq(a, b)` | `a == b` |
| `Base.lt(a, b)` | `a < b` |
| `gt(a, b)` | `a > b` |
| `and(a, b)` | `a & b` |
| `or(a, b)` | `a \| b` |
| `xor(a, b)` | `a ⊻ b` |
| `add(a, b)`, `sub(a, b)`, `mul(a, b)`, `pow(a, b)` | `+`, `-`, `*`, `^` |
| `div(a, b)`, `rem(a, b)` | `÷`, `%` |
| `fld(a, b)` or `floor_div(a, b)`, `mod(a, b)` | *(floor division and remainder, `//` and `%` in Python)* |
| `/` | `/` |

```@example expressions
comparisons = Dict("gt" => gt, "eq" => eq)
op = comparisons["gt"]
select(df, op(col("x"), lit(2)) |> alias("cmp"))
```

```@example expressions
df_bin = DataFrame((; a = [1, 2, 3], b = [3, 2, 1]))
select(
    df_bin,
    eq(col("a"), col("b")) |> alias("eq"),
    Base.lt(col("a"), col("b")) |> alias("lt"),
    and(col("a") > 1, col("b") > 1) |> alias("and"),
    or(col("a") > 2, col("b") > 2) |> alias("or"),
)
```

## Curried forms for pipe-based composition

Every unary `Expr` function (`sum`, `mean`, `abs`, `Dt.year`, `Strings.lowercase`, ...) works with `|>` directly. In addition, most multi-argument and keyword `Expr` functions provide a curried form `f(args...; kwargs...)` returning a callable `expr -> f(expr, args...; kwargs...)` for left-to-right piping:

| Function | Curried form |
|---|---|
| `alias`, `prefix`, `suffix`, `prefix_fields`, `suffix_fields` | `alias(name)`, `prefix(p)`, `suffix(s)`, `prefix_fields(p)`, `suffix_fields(s)` |
| `cast`, `cast_datetime`, `cast_duration`, `cast_decimal`, `cast_categorical`, `cast_enum` | `cast(dtype; kwargs...)`, `cast_datetime(; time_unit, time_zone, strict)`, `cast_duration(; time_unit, strict)`, `cast_decimal(p, s; strict)`, `cast_categorical(; strict)`, `cast_enum(categories; strict)` |
| `eq_missing`, `ne_missing` | `eq_missing(other)`, `ne_missing(other)` |
| `eq`, `gt`, `and`, `or`, `add`, `sub`, `mul`, `pow`, `arctan2`, `dot` | `eq(other)`, `gt(other)`, `pow(exponent)`, ..., `dot(other)` (an expression only) |
| `is_in(expr, values)` | `is_in(values)` (vectors/sets are auto-wrapped) |
| `fill_null(expr, value)` / `fill_null(expr; strategy, limit)` | `fill_null(value)` / `fill_null(; strategy, limit)` |
| `forward_fill`, `backward_fill`, `fill_nan` | `forward_fill(limit)`, `backward_fill(limit)`, `fill_nan(value)` |
| `filter(expr, predicates...)` | `filter(predicate)` |
| `shift`, `pct_change`, `interpolate` | `shift(n)`, `pct_change(n)`, `interpolate(method)` |
| `clip`, `clip_min`, `clip_max` | `clip(min, max)`, `clip(; lower_bound, upper_bound)`, `clip_min(min)`, `clip_max(max)` |
| `replace_strict` | `replace_strict(old, new; default)`, `replace_strict(old => new, ...; default)` |
| `is_between`, `is_close` | `is_between(lower, upper, closed)`, `is_close(other; abs_tol, rel_tol, nans_equal)` |
| `head`, `tail`, `limit`, `slice`, `gather`, `gather_every` | `head(n)`, `tail(n)`, `limit(n)`, `slice(offset, length)`, `gather(idx)`, `gather_every(n, offset)` |
| `extend_constant`, `shift_and_fill` | `extend_constant(value, n)`, `shift_and_fill(n, fill_value)` |
| `flatten`, `explode`, `Polars.item` | `flatten(; empty_as_null, keep_nulls)`, `explode(; ...)`, `Polars.item(; allow_empty)` |
| `is_sorted`, `round_sig_figs` | `is_sorted(; rev, nulls_last)`, `round_sig_figs(digits)` |
| `top_k`, `bottom_k`, `top_k_by`, `bottom_k_by` | `top_k(k)`, `bottom_k(k)`, `top_k_by(k, by...; rev)`, `bottom_k_by(k, by...; rev)` |
| `sample_n`, `sample_frac`, `Polars.sample` | `sample_n(n; ...)`, `sample_frac(frac; ...)`, `Polars.sample(n; ...)`, `Polars.sample(; n, fraction, ...)` |
| `rolling_mean_by`/`sum`/`min`/`max`/`std`/`var`/`median`/`quantile` | `rolling_mean_by(by, window_size; ...)`, `rolling_quantile_by(by, window_size, q; ...)`, ... |
| `rolling(expr, index_column; period, ...)` | `rolling(index_column; period, ...)` (a column name only) |
| `index_of`, `search_sorted`, `repeat_by` | `index_of(element)`, `search_sorted(element; ...)`, `repeat_by(by)` (a number or a column name) |
| `Polars.mode`, `hist`, `hash_values` | `Polars.mode(; maintain_order)`, `hist(; bins, bin_count, ...)`, `hash_values(; seed, ...)` |
| `rolling_mean`/`sum`/`min`/`max`/`std`/`var`/`median`/`quantile`/`rank`/`skew`/`kurtosis` | `rolling_mean(window_size; ...)`, `rolling_quantile(window_size, q; ...)`, ... |
| `ewm_mean_by`, `ewm_sum_by`, `interpolate_by` | `ewm_mean_by(by; half_life)`, `ewm_sum_by(by; half_life)`, `interpolate_by(by)` (`by` is a column name) |
| `ewm_mean`, `ewm_sum`, `ewm_std`, `ewm_var` | `ewm_mean(; alpha, ...)`, ... |
| `Polars.cut`, `qcut`, `qcut_uniform` | `Polars.cut(breaks; ...)`, `qcut(probs; ...)`, `qcut_uniform(n_bins; ...)` |
| `skew`, `Polars.kurtosis`, `entropy` | `skew(; bias)`, `Polars.kurtosis(; fisher, bias)`, `entropy(; base, normalize)` |
| `over(expr, partition_by...; ...)` | `over(partition_by...; ...)` (column names / vectors of names only) |
| `sort_by(expr, by...; ...)` | `sort_by(by...; ...)` (column names / vectors of names only) |
| `arg_sort`, `rank`, `value_counts` | `arg_sort(; ...)`, `rank(method; ...)`, `value_counts(; ...)` |
| `cum_sum`, `cum_prod`, `cum_min`, `cum_max`, `cum_count` | `cum_sum(; reverse)`, ... |
| `max_by`, `min_by`, `cumulative_eval` | `max_by(by)`, `min_by(by)` (a column name), `cumulative_eval(evaluation; min_samples)` |
| `map_batches`, `map_elements` | `map_batches(f; ...)`, `map_elements(f; ...)` |

```@example expressions
df_pipe = DataFrame((; x = [1, 2, 3, 4, missing]))
filter(df_pipe, col("x") |> is_in([2, 4]))
```

```@example expressions
select(df_pipe, col("x") |> fill_null(0) |> clip(0, 3))
```

```@example expressions
df_order = DataFrame((; g = ["a", "a", "b"], x = [3, 1, 2]))
select(
    df_order,
    col("x") |> arg_sort(; descending = true) |> alias("order"),
    col("x") |> cum_max |> alias("running_max"),
)
```

!!! note "Exceptions to currying"
    - **`over` and `sort_by`** only accept column names (`String`, `Symbol`, or vectors of them) in their curried form to avoid ambiguity with the leading `expr` argument. For expression-valued keys, call `over(expr, key_expr)` or `sort_by(expr, key_expr)` directly.
    - **Functions of `Base`, `Statistics` and `Random`** (`log`, `rem`, `mod`, `fld`, `replace`, `diff`, `round`, `trunc`, `get`, `quantile`, `std`, `var`, `sort`, `unique`, `shuffle` and others) have no curried form with arguments or options, as that would be type piracy: `round(2)` is a number already. Without any, `col("x") |> std` and `col("x") |> round` work. Otherwise, call them directly, `round(col("x"), 2)`, or with an anonymous function, `col("x") |> x -> std(x; ddof = 2)`.

## Multi-value literals

Passing a `Vector` or `Set` directly to `is_in` automatically wraps it as a Polars list:

```@example expressions
df_in = DataFrame((; x = [1, 2, 3, 4]))
filter(df_in, col("x") |> is_in([2, 4]))
```

When passing an explicit `lit([...])` expression to `is_in`, wrap it in `implode` (`lit([2, 4]) |> implode`) to avoid a Polars deprecation warning. `replace` takes `lit([...])` directly without `implode`.
