# Aggregation

Polars lets you express complex grouped aggregations by combining `group_by` and `agg` with the same expression API used in `select` and `with_columns`.

```@setup aggregation
using Polars, Chain
```

We will use a small sales table for the examples on this page:

```@example aggregation
sales = DataFrame((;
    store = ["Downtown", "Downtown", "Downtown", "Riverside", "Riverside", "Uptown"],
    category = ["Coffee", "Coffee", "Bakery", "Coffee", "Tea", "Bakery"],
    quantity = [2, 3, 1, 4, 2, 5],
    unit_price = [3.50, 4.75, 2.80, 3.50, 3.00, 3.20],
))
```

## Basic aggregations

Use `group_by` to partition rows by one or more keys, and `agg` to evaluate expressions on each group:

```@example aggregation
@chain sales begin
    lazy
    with_columns((col("quantity") * col("unit_price")) |> alias("revenue"))
    group_by("store"; maintain_order = true)
    agg(
        len() |> alias("n_orders"),
        col("revenue") |> sum |> alias("total_revenue"),
        col("unit_price") |> mean |> alias("avg_price"),
    )
    collect
end
```

## Grouping by multiple keys

Pass multiple column names or expressions to `group_by` to group on their combinations:

```@example aggregation
@chain sales begin
    lazy
    group_by("store", "category"; maintain_order = true)
    agg(
        col("quantity") |> sum |> alias("units_sold"),
        col("unit_price") |> max |> alias("max_price"),
    )
    collect
end
```

## Collecting values into lists

Any expression inside `agg` that is not reduced to a scalar produces a `List` column containing all values for that group:

```@example aggregation
@chain sales begin
    group_by("store"; maintain_order = true)
    agg(
        col("category") |> unique |> alias("categories"),
        col("quantity") |> alias("quantities"),
    )
end
```

## Filtering and sorting within groups

Expressions can be filtered and sorted *inside* `agg` without filtering the entire dataframe. This makes it easy to compute conditional aggregates or top-N values per group in a single pass:

```@example aggregation
@chain sales begin
    lazy
    with_columns((col("quantity") * col("unit_price")) |> alias("revenue"))
    group_by("store"; maintain_order = true)
    agg(
        col("revenue") |> sum |> alias("all_revenue"),
        col("revenue") |> filter(col("category") == "Coffee") |> sum |> alias("coffee_revenue"),
        col("category") |> sort_by("revenue"; rev = true) |> first |> alias("top_category"),
    )
    collect
end
```

`max_by` and `min_by` give the value in the row where another column is largest or smallest, without sorting the group for it. `having` leaves out whole groups, here the stores with a single order:

```@example aggregation
@chain sales begin
    group_by("store"; maintain_order = true)
    having(len() > 1)
    agg(
        col("category") |> max_by("unit_price") |> alias("most_expensive"),
        col("category") |> min_by("unit_price") |> alias("cheapest"),
    )
end
```

## Descriptive statistics

Statistical reducers such as `mean`, `median`, `std`, `var`, `quantile`, `skew`, and `Polars.kurtosis` work both in `select` (across the entire column) and inside `agg` (per group):

```@example aggregation
select(
    sales,
    col("unit_price") |> mean |> alias("mean"),
    col("unit_price") |> median |> alias("median"),
    col("unit_price") |> std |> alias("std"),
    quantile(col("unit_price"), 0.75) |> alias("p75"),
)
```

!!! note "Extending `Base` and `Statistics`"
    Functions such as `sum`, `prod`, `count`, `first`, `last`, `mean`, `median`, `std`, `var`, and `quantile` extend Julia's `Base` and `Statistics` generics for `Expr`, so they can be called unqualified. See [Exports](@ref) on the Limitations page for the few names that require qualification (such as `Polars.kurtosis` or `Polars.cut`).
