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
Polars.Lists.std
Polars.Lists.var
Polars.Lists.any
Polars.Lists.all
Polars.Lists.first
Polars.Lists.last
Polars.Lists.reverse
Polars.Lists.sort
Polars.Lists.shift
Polars.Lists.diff
Polars.Lists.unique
Polars.Lists.unique_stable
Polars.Lists.n_unique
Polars.Lists.arg_max
Polars.Lists.arg_min
Polars.Lists.head
Polars.Lists.tail
Polars.Lists.slice
Polars.Lists.get
Polars.Lists.gather
Polars.Lists.gather_every
Polars.Lists.contains
Polars.Lists.count_matches
Polars.Lists.drop_nulls
Polars.Lists.filter
Polars.Lists.item
Polars.Lists.sample_n
Polars.Lists.sample_fraction
Polars.Lists.union
Polars.Lists.set_difference
Polars.Lists.set_intersection
Polars.Lists.set_symmetric_difference
Polars.Lists.join
Polars.Lists.apply
Polars.Lists.agg
Polars.Lists.to_array
Polars.Lists.to_struct
Polars.Lists.concat
Polars.Lists.explode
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

`Lists.apply` runs any expression on the items of each list, and `Lists.agg` one that gives a single result:

```@example lists
select(
    df,
    col("xs") |> Lists.apply(element() * 10) |> alias("times 10"),
    col("xs") |> Lists.agg((element() |> max) - (element() |> min)) |> alias("range"),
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

All multi-argument and keyword `Lists` functions provide curried forms for `|>` pipelines (see [Curried forms for pipe-based composition](@ref)). Unary accessors (`Lists.lengths`, `Lists.sum`, `Lists.unique`, ...) work with `|>` directly.
