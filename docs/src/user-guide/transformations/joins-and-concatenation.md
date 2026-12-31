# Joins and concatenation

Polars supports two main ways to combine multiple dataframes: **joins** (combining columns from two tables based on matching keys) and **concatenation** (stacking dataframes vertically or horizontally).

```@setup joins-concat
using Polars, Chain, Dates
```

## [Joins](@id ug-joins)

We will use an `orders` fact table and a `stores` dimension table:

```@example joins-concat
orders = DataFrame((;
    order_id = [101, 102, 103, 104],
    store_id = [1, 2, 1, 3],
    amount = [14.5, 9.0, 22.0, 6.5],
))

stores = DataFrame((;
    store_id = [1, 2],
    store_name = ["Downtown", "Riverside"],
))
```

### Equi-joins

Polars.jl provides the full family of SQL join verbs:

| Function | Rows kept |
|---|---|
| `innerjoin` | Only rows with a match on both sides |
| `leftjoin` | All rows from the left frame; `missing` on the right where unmatched |
| `rightjoin` | All rows from the right frame; `missing` on the left where unmatched |
| `outerjoin` | All rows from both frames |
| `semijoin` | Left rows that have at least one match on the right (left columns only) |
| `antijoin` | Left rows with no match on the right (left columns only) |
| `crossjoin` | Cartesian product of every left row with every right row |

When both frames share the same key column name, pass a single key name or expression:

```@example joins-concat
innerjoin(orders, stores, "store_id")
```

Notice that order `104` (`store_id = 3`) was dropped because `stores` has no row for store `3`. Use `leftjoin` to keep every row from `orders` and fill `missing` for unmatched lookup fields:

```@example joins-concat
leftjoin(orders, stores, "store_id")
```

Use `antijoin` to find rows that did *not* match:

```@example joins-concat
antijoin(orders, stores, "store_id")
```

When the join columns have different names on each side, pass the left key and right key separately:

```@example joins-concat
stores_renamed = rename(stores, ["store_id"], ["id"])
innerjoin(orders, stores_renamed, col("store_id"), col("id"))
```

### Joins inside lazy pipelines

All join verbs work on `LazyFrame`s as well, so they compose cleanly inside `@chain`:

```@example joins-concat
@chain orders begin
    lazy
    innerjoin(lazy(stores), "store_id")
    group_by("store_name")
    agg(col("amount") |> sum |> alias("total_sales"))
    sort("total_sales"; rev = true)
    collect
end
```

### Asof joins

An asof join (`join_asof`) matches each row in the left frame to the *nearest* key in the right frame (typically a timestamp) rather than requiring exact equality. Both frames must be sorted on the join key:

```@example joins-concat
trades = DataFrame((;
    time = [Time(9, 30, 1), Time(9, 30, 5), Time(9, 30, 9)],
    ticker = ["AAA", "AAA", "AAA"],
    qty = [100, 50, 200],
))

quotes = DataFrame((;
    time = [Time(9, 30, 0), Time(9, 30, 4), Time(9, 30, 10)],
    ticker = ["AAA", "AAA", "AAA"],
    bid = [10.10, 10.25, 10.40],
))

join_asof(trades, quotes, "time"; by = ["ticker"], strategy = :backward)
```

With `strategy = :backward` (the default), each trade matches the most recent quote at or before its timestamp. See [Joins](@ref) in the API reference for `strategy`, `tolerance`, `validate`, and `coalesce` options.

### Joins on other conditions

`join_where` keeps every pair of rows that meets a condition, which can be any comparison between columns of both frames:

```@example joins-concat
discounts = DataFrame((; from = [10, 20], percent = [5, 10]))
join_where(orders, discounts, col("amount") >= col("from"))
```

### Updating a frame

`Polars.update` replaces the values of a frame with those that another one has for the same key. Where the other one has a `missing`, the old value stays:

```@example joins-concat
corrections = DataFrame((; order_id = [102, 104], amount = [9.5, missing]))
Polars.update(orders, corrections, "order_id")
```

## Concatenation

### Vertical concatenation (`concat` and `vstack`)

Use `concat` to stack two or more `DataFrame`s or `LazyFrame`s with matching schemas on top of one another:

```@example joins-concat
batch1 = filter(orders, col("order_id") <= 102)
batch2 = filter(orders, col("order_id") > 102)

concat([batch1, batch2])
```

For eager `DataFrame`s, `vstack(df1, df2)`, `vcat(df1, df2)` and `[df1; df2]` do the same.

Two frames that are both sorted by a column stay sorted with `merge_sorted`, which is faster than sorting them again:

```@example joins-concat
merge_sorted(batch1, batch2, "order_id")
```

### Horizontal stacking (`hstack`)

For eager `DataFrame`s of equal height, `hstack` appends one or more `Series` as new columns:

```@example joins-concat
hstack(stores, [Series("city", ["Springfield", "Shelbyville"])])
```
