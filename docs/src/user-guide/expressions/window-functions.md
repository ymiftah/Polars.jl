# Window functions

Window functions evaluate an expression over groups of rows while preserving the original row count. Where `group_by` + `agg` collapses each group into a single row, `over` computes per-group values and maps them back onto every row of the dataframe.

```@setup window-fns
using Polars, Chain, Dates
```

We will use the following table of orders across stores:

```@example window-fns
orders = DataFrame((;
    day = [1, 1, 2, 2, 3, 3],
    store = ["Downtown", "Riverside", "Downtown", "Riverside", "Downtown", "Riverside"],
    revenue = [12.0, 20.0, 18.0, 15.0, 30.0, 25.0],
))
```

## Partitioned aggregations with `over`

Pipe any aggregation expression into `over("group_col")` to compute it per group and broadcast the result back to each row:

```@example window-fns
with_columns(
    orders,
    col("revenue") |> sum |> over("store") |> alias("store_total"),
    col("revenue") |> mean |> over("store") |> alias("store_avg"),
)
```

Because `over` returns a regular `Expr`, you can combine it with arithmetic in the same query—for example, computing each row's share of its store's total revenue:

```@example window-fns
with_columns(
    orders,
    (col("revenue") / (col("revenue") |> sum |> over("store"))) |> alias("share_of_store"),
)
```

Multiple window expressions with different partition keys can be evaluated side by side in a single `select` or `with_columns`:

```@example window-fns
with_columns(
    orders,
    col("revenue") |> sum |> over("store") |> alias("store_total"),
    col("revenue") |> sum |> over("day") |> alias("day_total"),
)
```

## Ranking within groups

Combine `rank` with `over` to rank rows within each partition:

```@example window-fns
with_columns(
    orders,
    col("revenue") |> rank(; method = :dense, descending = true) |> over("store") |> alias("rank_in_store"),
)
```

## Cumulative operations

`cum_sum`, `cum_prod`, `cum_min`, `cum_max`, and `cum_count` accumulate along the row order. Pair them with `over` (and optionally `order_by`) to compute running totals per group:

```@example window-fns
@chain orders begin
    sort("store", "day")
    with_columns(
        col("revenue") |> cum_sum |> over("store") |> alias("running_total"),
    )
end
```

## Shifting and percent change

`shift` offsets values by `n` rows and `pct_change` computes relative change from `n` rows earlier. Both compose with `over` to stay within each group:

```@example window-fns
@chain orders begin
    sort("store", "day")
    with_columns(
        col("revenue") |> shift(1) |> over("store") |> alias("prev_day"),
        col("revenue") |> pct_change(1) |> over("store") |> alias("pct_change"),
    )
end
```

## Rolling and exponentially-weighted windows

Use `rolling_mean`, `rolling_sum`, `rolling_min`, `rolling_max`, `rolling_std`, `rolling_var`, `rolling_median`, and `rolling_quantile` for fixed-length row windows, and `ewm_mean`, `ewm_std`, and `ewm_var` for exponentially-weighted moving statistics:

```@example window-fns
series_df = DataFrame((; x = [1.0, 2.0, 4.0, 7.0, 11.0, 16.0]))

select(
    series_df,
    col("x"),
    col("x") |> rolling_mean(3) |> alias("rolling_mean_3"),
    col("x") |> ewm_mean(; alpha = 0.5) |> alias("ewm_mean"),
)
```

The rolling functions also exist with a column that says when each value was measured: `rolling_mean_by("day", "7d")`, `rolling_sum_by` and so on take the length of the window as a time, and `ewm_mean_by("day"; half_life = "2d")` weights the values by their age:

```@example window-fns
measured = DataFrame((; day = Date(2024, 1, 1) .+ Day.([0, 1, 5, 6]), x = [1.0, 2.0, 10.0, 12.0]))
select(
    measured,
    col("day"),
    col("x") |> rolling_mean_by("day", "3d") |> alias("last 3 days"),
    col("x") |> ewm_mean_by("day"; half_life = "2d") |> alias("weighted"),
)
```

For time-based rolling windows (such as trailing 7-day averages over irregular timestamps), see `rolling` in [Time series](@ref).
