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
select(df_cond, when(col("y"), "yes", "no") |> alias("flag"))
```

Without a value for the other rows, these are `missing`. Several conditions are given as pairs, of which the first that holds counts:

```@example functions
select(
    df_cond,
    when(col("x") > 2, col("x") * 10) |> alias("large"),
    when(col("x") == 1 => "one", col("x") == 2 => "two") |> alias("name"),
)
```

For casting functions (`cast`, `cast_datetime`, `cast_duration`, `cast_decimal`, `cast_categorical`), see [Casting](@ref casting).

## Horizontal reductions

Row-wise reductions across multiple expressions:

```@docs
all_horizontal
any_horizontal
min_horizontal
max_horizontal
sum_horizontal
mean_horizontal
```

```@example functions
df_horiz = DataFrame((; a = [1, 2, missing], b = [4, missing, 6], c = [7, 8, 9]))
select(
    df_horiz,
    min_horizontal(col("a"), col("b"), col("c")) |> alias("row_min"),
    sum_horizontal(col("a"), col("b"), col("c")) |> alias("row_sum"),
)
```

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
Base.time(::Union{Real, Polars.Expr}, ::Union{Real, Polars.Expr}, ::Union{Real, Polars.Expr}, ::Union{Real, Polars.Expr})
from_epoch
```

```@example functions
df_time = DataFrame((; y = [2024, 2025], m = [1, 6], d = [15, 30]))
select(df_time, datetime(col("y"), col("m"), col("d"); hour = 12) |> alias("dt"))
```

## Ranges

```@docs
int_range
date_range
datetime_range
time_range
```

```@example functions
select(DataFrame((; x = [1])), int_range(0, len() * 5) |> alias("idx"))
```

!!! note
    Only scalar (column-generating) range functions are currently exposed. Per-row list-valued variants (`int_ranges`, `date_ranges`, ...) and `linear_space` are not yet implemented.
