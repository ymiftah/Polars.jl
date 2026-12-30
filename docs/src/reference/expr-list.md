# [List](@id expr-list)

The `Lists` namespace (matching Python Polars' `Expr.list`) provides operations on `List`-typed columns.

```@setup lists
using Polars, Chain
```

```@docs
Polars.Lists.lengths
Polars.Lists.max
Polars.Lists.min
Polars.Lists.sum
Polars.Lists.mean
Polars.Lists.median
Polars.Lists.first
Polars.Lists.last
Polars.Lists.reverse
Polars.Lists.unique
Polars.Lists.unique_stable
Polars.Lists.n_unique
Polars.Lists.arg_max
Polars.Lists.arg_min
Polars.Lists.head
Polars.Lists.slice
Polars.Lists.get
Polars.Lists.contains
Polars.Lists.count_matches
Polars.Lists.drop_nulls
Polars.Lists.filter
Polars.Lists.item
Polars.Lists.sample_fraction
Polars.Lists.set_difference
Polars.Lists.set_intersection
Polars.Lists.set_symmetric_difference
Polars.Lists.join
Polars.Lists.to_array
Polars.Lists.to_struct
```

Per-list aggregations reduce each row's list to a single scalar:

```@example lists
df = DataFrame((; xs = [[3, 1, 4], [1, 5, 9, 2]]))
select(
    df,
    col("xs") |> Lists.lengths |> alias("lengths"),
    col("xs") |> Lists.max |> alias("max"),
    col("xs") |> Lists.min |> alias("min"),
    col("xs") |> Lists.arg_max |> alias("arg_max"),
    col("xs") |> Lists.arg_min |> alias("arg_min"),
    col("xs") |> Lists.sum |> alias("sum"),
    col("xs") |> Lists.mean |> alias("mean"),
    col("xs") |> Lists.first |> alias("first"),
    col("xs") |> Lists.last |> alias("last"),
)
```

Reversing and deduplicating elements within each list:

```@example lists
select(df, col("xs") |> Lists.reverse |> alias("reversed"))
```

```@example lists
df_dup = DataFrame((; xs = [[3, 1, 3, 2]]))
select(
    df_dup,
    col("xs") |> Lists.unique |> alias("unique"),
    col("xs") |> Lists.unique_stable |> alias("unique_stable"),
)
```

Combining `group_by` + `implode` with `Lists` operations:

```@example lists
orders = DataFrame((; store = ["a", "a", "b", "b"], product = [1, 2, 1, 3]))
result = @chain orders begin
    lazy
    group_by("store"; maintain_order = true)
    agg(col("product") |> implode)
    with_columns(
        col("product") |> Lists.unique_stable |> alias("unique_products"),
        col("product") |> Lists.head(1) |> alias("first_product"),
    )
    collect
end
```

## Curried forms

`Lists.head`, `Lists.tail`, `Lists.shift`, `Lists.get`, `Lists.contains`, `Lists.count_matches`, `Lists.sort`, `Lists.join`, `Lists.slice`, `Lists.union`, `Lists.set_difference`, `Lists.set_intersection`, and `Lists.set_symmetric_difference` all provide curried forms for `|>` pipelines (see [Curried forms for pipe-based composition](@ref)). Unary accessors (`Lists.lengths`, `Lists.sum`, `Lists.unique`, ...) work with `|>` directly.
