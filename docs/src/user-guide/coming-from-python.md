# Coming from Python

Polars.jl wraps the same Rust library as Python Polars. A query is made of the same parts, runs through the same optimizer and gives the same result. This page shows queries in Python, then in Julia with their result.

Three things are enough to read them:

- **The `.` before a method is a `|>`.** `pl.col("qty").sum().alias("total")` is `col("qty") |> sum |> alias("total")`. A method of a frame is a function with the frame first: `df.sort("price")` is `sort(df, "price")`.
- **A namespace is a module.** `.str` is `Strings`, `.dt` is `Dt`, `.list` is `Lists`, `.struct` is `Structs`, and `polars.selectors` is `Selectors`.
- **`None` is `missing`.** Square brackets count from 1, as everywhere in Julia, and functions count from 0, as in Python.

[Differences from Python](@ref) has a table with the names that differ, and the few places where the same call gives another result.

## The data

```python
import polars as pl
import polars.selectors as cs
from datetime import date

orders = pl.DataFrame({
    "id": [1, 2, 3, 4, 5, 6],
    "store": ["north", "south", "north", "east", "south", "north"],
    "product": ["tea", "tea", "coffee", "tea", "coffee", "tea"],
    "qty": [3, 1, None, 2, 5, 4],
    "price": [1.5, 1.75, 4.0, 1.25, 3.75, 1.5],
    "day": [date(2024, 1, 15), date(2024, 2, 1), date(2024, 2, 20), date(2024, 3, 1), date(2024, 3, 9), date(2024, 3, 9)],
})
stores = pl.DataFrame({"store": ["north", "south", "west"], "city": ["Oslo", "Rome", "Lyon"]})
```

A frame is made of a `NamedTuple`, whose names are those of the columns, or of any other table. `@chain` comes from [Chain.jl](https://github.com/jkrumbiegel/Chain.jl):

```@example py
using Polars, Chain, Dates

orders = DataFrame((;
    id = [1, 2, 3, 4, 5, 6],
    store = ["north", "south", "north", "east", "south", "north"],
    product = ["tea", "tea", "coffee", "tea", "coffee", "tea"],
    qty = [3, 1, missing, 2, 5, 4],
    price = [1.5, 1.75, 4.0, 1.25, 3.75, 1.5],
    day = [Date(2024, 1, 15), Date(2024, 2, 1), Date(2024, 2, 20), Date(2024, 3, 1), Date(2024, 3, 9), Date(2024, 3, 9)],
))
stores = DataFrame((; store = ["north", "south", "west"], city = ["Oslo", "Rome", "Lyon"]))
orders
```

## Select and compute columns

A keyword names a column, as in Python. It comes after a `;`:

```python
orders.select("store", "qty", revenue=pl.col("qty") * pl.col("price"))
```

```@example py
select(orders, "store", "qty"; revenue = col("qty") * col("price"))
```

`when` takes the condition and both values. For several conditions, it takes pairs:

```python
orders.with_columns(
    (pl.col("price") * 1.25).round(2).alias("with_tax"),
    pl.col("qty").fill_null(0),
    size=pl.when(pl.col("qty") > 3).then(pl.lit("large"))
    .when(pl.col("qty") > 1).then(pl.lit("medium"))
    .otherwise(pl.lit("small")),
)
```

```@example py
with_columns(
    orders,
    round(col("price") * 1.25, 2) |> alias("with_tax"),
    col("qty") |> fill_null(0);
    size = when(
        col("qty") > 3 => lit("large"),
        col("qty") > 1 => lit("medium");
        otherwise = lit("small"),
    ),
)
```

`round` with a number of digits is one of the few functions that take the expression as an argument instead of after a `|>`, since the name is Julia's. [Curried forms for pipe-based composition](@ref) lists them.

## Filter and sort

`@chain` puts the frame into the first argument of each line, so that a chain of methods keeps its order:

```python
(
    orders
    .filter(pl.col("qty") > 1, pl.col("store").is_in(["north", "south"]))
    .sort("price", "id", descending=[True, False])
    .head(2)
)
```

```@example py
@chain orders begin
    filter(col("qty") > 1, col("store") |> is_in(["north", "south"]))
    sort("price", "id"; descending = [true, false])
    head(2)
end
```

Conditions are combined with `&`, `|` and `~`, and need the same parentheses as in Python:

```python
orders.filter((pl.col("qty") > 2) | ~(pl.col("product") == "tea"))
```

```@example py
filter(orders, (col("qty") > 2) | ~(col("product") == "tea"))
```

## Group and aggregate

```python
(
    orders
    .group_by("store")
    .agg(
        pl.len().alias("orders"),
        pl.col("qty").sum(),
        pl.col("price").mean().alias("mean_price"),
        pl.col("qty").filter(pl.col("product") == "tea").sum().alias("tea"),
        pl.col("product").sort_by("price").last().alias("most_expensive"),
        revenue=(pl.col("qty") * pl.col("price")).sum(),
    )
    .sort("store")
)
```

```@example py
@chain orders begin
    group_by("store")
    agg(
        len() |> alias("orders"),
        col("qty") |> sum,
        col("price") |> mean |> alias("mean_price"),
        col("qty") |> filter(col("product") == "tea") |> sum |> alias("tea"),
        col("product") |> sort_by("price") |> last |> alias("most_expensive");
        revenue = (col("qty") * col("price")) |> sum,
    )
    sort("store")
end
```

## Window functions

```python
orders.select(
    "store",
    "price",
    pl.col("price").rank("dense", descending=True).over("store").alias("rank"),
    (pl.col("price") / pl.col("price").sum().over("store")).alias("share"),
    pl.col("price").cum_sum().over("store", order_by="day").alias("running"),
    pl.col("price").diff().over("store").alias("change"),
)
```

```@example py
select(
    orders,
    "store",
    "price",
    col("price") |> rank("dense"; descending = true) |> over("store") |> alias("rank"),
    (col("price") / (col("price") |> sum |> over("store"))) |> alias("share"),
    col("price") |> cum_sum |> over("store"; order_by = "day") |> alias("running"),
    col("price") |> diff |> over("store") |> alias("change"),
)
```

## Join

There is one function for each kind of join, as in DataFrames.jl and SQL:

```python
orders.join(stores, on="store", how="left", maintain_order="left").select("id", "store", "city")
```

```@example py
@chain orders begin
    leftjoin(stores, "store"; maintain_order = "left")
    select("id", "store", "city")
end
```

```python
stores.join(orders, on="store", how="anti")
```

```@example py
antijoin(stores, orders, "store")
```

`join_asof` finds the last row that isn't later, such as the rate of the day:

```python
rates = pl.DataFrame({"since": [date(2024, 1, 1), date(2024, 3, 1)], "rate": [1.08, 1.1]})
(
    orders
    .select("id", "day", "price")
    .join_asof(rates, left_on="day", right_on="since")
    .with_columns(usd=pl.col("price") * pl.col("rate"))
)
```

```@example py
rates = DataFrame((; since = [Date(2024, 1, 1), Date(2024, 3, 1)], rate = [1.08, 1.1]))
@chain orders begin
    select("id", "day", "price")
    join_asof(rates; left_on = "day", right_on = "since")
    with_columns(; usd = col("price") * col("rate"))
end
```

## Text and dates

```python
people = pl.DataFrame({
    "name": ["Ada Lovelace", "Alan Turing"],
    "email": ["ada@example.org", "alan@example.com"],
    "born": ["1815-12-10", "1912-06-23"],
})
people.select(
    pl.col("name").str.split(" ").list.last().str.to_uppercase().alias("surname"),
    pl.col("email").str.extract(r"@(.+)$", 1).alias("domain"),
    pl.col("email").str.ends_with(".org").alias("is_org"),
    pl.col("born").str.to_date("%Y-%m-%d").dt.year().alias("year"),
    pl.col("born").str.to_date("%Y-%m-%d").dt.offset_by("1mo").dt.strftime("%d %B").alias("a month later"),
)
```

```@example py
people = DataFrame((;
    name = ["Ada Lovelace", "Alan Turing"],
    email = ["ada@example.org", "alan@example.com"],
    born = ["1815-12-10", "1912-06-23"],
))
born = col("born") |> Strings.to_date("%Y-%m-%d")
select(
    people,
    col("name") |> Strings.split(" ") |> Lists.last |> Strings.uppercase |> alias("surname"),
    col("email") |> Strings.extract(raw"@(.+)$", 1) |> alias("domain"),
    col("email") |> Strings.ends_with(".org") |> alias("is_org"),
    born |> Dt.year |> alias("year"),
    born |> Dt.offset_by("1mo") |> Dt.strftime("%d %B") |> alias("a month later"),
)
```

A pattern with a `$` is written as `raw"..."`, since `"$x"` inserts a variable in Julia.

## Missing values

```python
readings = pl.DataFrame({"a": [1.0, None, None, 4.0], "b": [None, 2.0, None, 8.0]})
readings.select(
    "a",
    pl.col("a").is_null().alias("missing"),
    pl.col("a").fill_null(strategy="forward").alias("forward"),
    pl.col("a").interpolate().alias("interpolated"),
    pl.coalesce("a", "b", pl.lit(0.0)).alias("a, b or 0"),
)
```

```@example py
readings = DataFrame((; a = [1.0, missing, missing, 4.0], b = [missing, 2.0, missing, 8.0]))
select(
    readings,
    "a",
    col("a") |> is_null |> alias("missing"),
    col("a") |> fill_null(; strategy = "forward") |> alias("forward"),
    col("a") |> interpolate |> alias("interpolated"),
    coalesce(col("a"), "b", 0.0) |> alias("a, b or 0"),
)
```

## Reshape

```python
wide = orders.pivot("product", index="store", values="qty", aggregate_function="sum")
wide
```

```@example py
wide = pivot(orders, "product"; index = "store", values = "qty", agg = "sum")
```

```python
wide.unpivot(["tea", "coffee"], index="store", variable_name="product", value_name="qty").drop_nulls().sort("store", "product")
```

```@example py
@chain wide begin
    unpivot(["tea", "coffee"]; index = "store", variable_name = "product", value_name = "qty")
    drop_nulls
    sort("store", "product")
end
```

## Lists and structs

```python
baskets = pl.DataFrame({
    "customer": ["ann", "bob"],
    "items": [["tea", "milk"], ["coffee"]],
    "prices": [[1.5, 0.75], [4.0]],
    "address": [{"city": "Oslo", "zip": "0150"}, {"city": "Rome", "zip": "00118"}],
})
baskets.select(
    "customer",
    pl.col("items").list.join(", "),
    pl.col("prices").list.sum().alias("total"),
    pl.col("prices").list.eval(pl.element() * 2).alias("doubled"),
    pl.col("address").struct.field("city"),
)
```

```@example py
baskets = DataFrame((;
    customer = ["ann", "bob"],
    items = [["tea", "milk"], ["coffee"]],
    prices = [[1.5, 0.75], [4.0]],
    address = [(city = "Oslo", zip = "0150"), (city = "Rome", zip = "00118")],
))
select(
    baskets,
    "customer",
    col("items") |> Lists.join(", "),
    col("prices") |> Lists.sum |> alias("total"),
    col("prices") |> Lists.apply(element() * 2) |> alias("doubled"),
    col("address") |> Structs.field("city"),
)
```

```python
baskets.explode("items", "prices").unnest("address")
```

```@example py
@chain baskets begin
    explode("items", "prices")
    unnest("address")
end
```

## Time windows

```python
(
    orders
    .sort("day")
    .group_by_dynamic("day", every="1mo")
    .agg(pl.len().alias("orders"), pl.col("qty").sum())
)
```

```@example py
@chain orders begin
    sort("day")
    group_by_dynamic("day"; every = "1mo")
    agg(len() |> alias("orders"), col("qty") |> sum)
end
```

A length of time can also be a period of Julia: `every = Month(1)`.

```python
orders.select(
    "day",
    pl.col("price").rolling_mean(window_size=3, min_samples=1).alias("last 3 orders"),
    pl.col("price").rolling_sum_by("day", window_size="30d").alias("last 30 days"),
)
```

```@example py
select(
    orders,
    "day",
    col("price") |> rolling_mean(3; min_samples = 1) |> alias("last 3 orders"),
    col("price") |> rolling_sum_by("day", Day(30)) |> alias("last 30 days"),
)
```

## Many columns at once

```python
orders.group_by("product").agg(
    (cs.numeric() - cs.by_name("id")).mean().name.suffix("_mean"),
    cs.date().max(),
).sort("product")
```

```@example py
@chain orders begin
    group_by("product")
    agg(
        (Selectors.numeric() - Selectors.by_name("id")) |> mean |> suffix("_mean"),
        Selectors.date() |> maximum,
    )
    sort("product")
end
```

## Your own functions

A Julia function gets the values as Julia has them. With `return_type`, polars knows the type of the new column without calling it:

```python
orders.select(
    "product",
    pl.col("product").map_elements(lambda s: s[::-1], return_dtype=pl.String).alias("backwards"),
)
```

```@example py
select(
    orders,
    "product",
    col("product") |> map_elements(reverse; return_type = String) |> alias("backwards"),
)
```

`map_batches` gives the function the whole column as a `Series`, and `collect(series)` turns it into an array. Both functions also work in lazy queries: see [Julia functions in queries](@ref). As in Python, use an expression where there is one: it is faster, and runs in parallel.

## Lazy queries

`lazy(df)` or a function that starts with `scan_` makes a `LazyFrame`. The same functions work on it, and nothing is read before `collect`:

```python
orders.write_parquet("orders.parquet")

query = (
    pl.scan_parquet("orders.parquet")
    .filter(pl.col("product") == "tea")
    .group_by("store")
    .agg(pl.col("qty").sum())
    .sort("qty", descending=True)
)
print(query.explain())
query.collect()
```

```@example py
cd(mktempdir()) # hide
write_parquet(orders, "orders.parquet")

query = @chain scan_parquet("orders.parquet") begin
    filter(col("product") == "tea")
    group_by("store")
    agg(col("qty") |> sum)
    sort("qty"; descending = true)
end
print(explain(query))
```

```@example py
collect(query)
```

For a result that doesn't fit into memory, `sink_parquet(query, "teas.parquet")` writes it while the query runs, and `collect(query; engine = "in-memory")` uses the in-memory engine instead of the streaming one, as in Python.

## One column by itself

A `Series` has the same functions as an expression:

```python
price = orders["price"]
price.cum_sum()
price.fill_null(0).round(1)
orders["day"].dt.month()
price.is_between(2, 3).sum()
```

```@example py
price = orders["price"]
price |> cum_sum
```

```@example py
round(price |> fill_null(0), 1)
```

```@example py
orders["day"] |> Dt.month
```

```@example py
price |> is_between(2, 3) |> sum
```

## Convert to Julia values

```python
orders["qty"].to_list()
orders["price"].to_numpy()
orders[0, "store"]
orders.rows(named=True)
```

`collect` makes a `Vector` of a column. A frame is a [Tables.jl](https://github.com/JuliaData/Tables.jl) table, so every package that takes tables takes it, such as those for plots and models, and `DataFrame(table)` goes the other way:

```@example py
collect(orders["qty"])
```

```@example py
orders[1, "store"]
```

```@example py
using Tables
first(Tables.rowtable(orders))
```
