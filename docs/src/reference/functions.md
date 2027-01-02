# Functions

Top-level functions that construct [`Expr`](@ref Polars.Expr) values: column references, literals, conditionals, horizontal reductions, string/array combinators, temporal constructors, and ranges.

```@setup functions
using Polars, Dates
```

## Column references

```@docs
col
nth
element
len
```

For selecting columns by data type, position, or name pattern, see [Selectors](@ref).

```@example functions
df = DataFrame((; a = [1, 2], b = [3, 4], c = ["x", "y"]))
select(df, col("a", "b") |> sum)
```

## Literals and conditionals

```@docs
lit
when
```

`lit` wraps scalars, vectors, `Series`, and `Dates` values (`Date`, `Time`, `DateTime`, `Period`) as expressions:

```@example functions
df_dates = DataFrame((; d = [Date(2024, 3, 15), Date(2024, 3, 16), Date(2024, 3, 17)]))
filter(df_dates, col("d") == lit(Date(2024, 3, 15)))
```

```@example functions
df_cond = DataFrame((; x = [1, 2, 3, 4], y = [true, false, true, false]))
select(df_cond, when(col("y"), lit("yes"), lit("no")) |> alias("flag"))
```

Without a value for the other rows, these are `missing`. Several conditions are given as pairs, of which the first that holds counts:

```@example functions
select(
    df_cond,
    when(col("x") > 2, col("x") * 10) |> alias("large"),
    when(col("x") == 1 => lit("one"), col("x") == 2 => lit("two")) |> alias("name"),
)
```

For casting functions (`cast`, `cast_datetime`, `cast_duration`, `cast_decimal`, `cast_categorical`, `cast_enum`), see [Casting](@ref casting).

## Horizontal reductions

Row-wise reductions across multiple expressions:

```@docs
all_horizontal
any_horizontal
min_horizontal
max_horizontal
sum_horizontal
mean_horizontal
cum_sum_horizontal
```

```@example functions
df_horiz = DataFrame((; a = [1, 2, missing], b = [4, missing, 6], c = [7, 8, 9]))
select(
    df_horiz,
    min_horizontal(col("a"), col("b"), col("c")) |> alias("row_min"),
    sum_horizontal(col("a"), col("b"), col("c")) |> alias("row_sum"),
)
```

### Folding over columns

`fold` calls a function of Julia on the columns, one after the other, while the query runs, and `Polars.reduce` does this without a first value. `cum_fold` and `cum_reduce` keep the results in between:

```@docs
fold(::Any, ::Any, ::Vararg{Any})
Polars.reduce
cum_fold
cum_reduce
```

```@example functions
select(
    df_horiz,
    fold((acc, x) -> hypot.(acc, x), 0.0, "a", "b"; return_type = Float64) |> alias("norm"),
    Polars.reduce((acc, x) -> acc .- x, "b", "c") |> alias("difference"),
)
```

If the function can be written with expressions, Julia's own `reduce` and `foldl` are faster. An operator of two expressions gives an expression, so they build a single one, and no function of Julia is called while the query runs:

```@example functions
select(
    df_horiz,
    reduce(+, [col("a"), col("b"), col("c")]) |> alias("reduce"),
    foldl(max_horizontal, [col("a"), col("b")]; init = lit(5)) |> alias("fold"),
)
```

!!! note
    `pl.fold` casts its result to the type of `acc`, so `pl.fold(pl.lit(0), ...)` over a `Float64` column gives integers. `foldl` and `fold` give the type that the operations themselves have, as `pl.reduce` does. Julia's `reduce` and `foldl` don't expand a selector into its columns: give the columns one by one, or use `fold` or a horizontal function such as [`sum_horizontal`](@ref).

## String and array combination

```@docs
format
concat_arr
concat_str
concat_list
```

```@example functions
df_fmt = DataFrame((; name = ["Alice", "Bob"], age = [30, 25]))
select(df_fmt, format("{} is {}", col("name"), col("age")) |> alias("greeting"))
```

## Temporal constructors

```@docs
datetime
duration
date
Polars.time
from_epoch
```

```@example functions
df_time = DataFrame((; y = [2024, 2025], m = [1, 6], d = [15, 30]))
select(df_time, datetime(col("y"), col("m"), col("d"); hour = 12) |> alias("dt"))
```

## Ranges

```@docs
int_range
int_ranges
date_range
date_ranges
datetime_range
datetime_ranges
time_range
time_ranges
linear_space
linear_spaces
row_index
Polars.repeat
Polars.ones
Polars.zeros
```

```@example functions
select(DataFrame((; x = [1])), int_range(0, len() * 5) |> alias("idx"))
```

`int_ranges`, `date_ranges` and the other functions in the plural make a range in each row:

```@example functions
df_ranges = DataFrame((; start = [0, 2], stop = [3, 4]))
with_columns(df_ranges, int_ranges("start", "stop") |> alias("range"))
```

`linear_space` makes evenly spaced numbers, dates or times:

```@example functions
select(DataFrame(), linear_space(0, 1, 5))
```
