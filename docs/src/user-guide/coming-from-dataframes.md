# Coming from DataFrames.jl

This page shows queries in [DataFrames.jl](https://dataframes.juliadata.org/), then in Polars.jl with their result.

In DataFrames.jl, an operation is a Julia function that gets the vectors of the columns. In Polars.jl, it is an *expression*: a description of what to compute, which polars runs itself, on all threads. Four things follow from that:

- **An expression replaces `source => function => target`.** `:price => mean => :avg` is `col("price") |> mean |> alias("avg")`: a column, followed by what to do with it, one `|>` after the other.
- **There is no `ByRow` and no broadcasting.** `col("qty") * col("price")` multiplies row by row.
- **A frame never changes.** There are no functions with a `!`, and no `df.total = ...`: every function returns a new frame, which shares the columns that stay the same.
- **Aggregations leave out missing values.** `col("qty") |> sum` needs no `skipmissing`.

DataFrames.jl holds columns of any Julia type and runs any Julia function at full speed. Polars.jl has the types of polars: numbers, text, dates and times, categories, lists and structs. What it offers for that are parallel queries, [lazy ones](@ref "Queries on files") that read only what they need, and data that doesn't fit into memory. Both work together, see [From one to the other](@ref).

## The data

```julia
using DataFrames, Chain, Dates, Statistics

orders = DataFrame(
    id = [1, 2, 3, 4, 5, 6],
    store = ["north", "south", "north", "east", "south", "north"],
    product = ["tea", "tea", "coffee", "tea", "coffee", "tea"],
    qty = [3, 1, missing, 2, 5, 4],
    price = [1.5, 1.75, 4.0, 1.25, 3.75, 1.5],
    day = [Date(2024, 1, 15), Date(2024, 2, 1), Date(2024, 2, 20), Date(2024, 3, 1), Date(2024, 3, 9), Date(2024, 3, 9)],
)
stores = DataFrame(store = ["north", "south", "west"], city = ["Oslo", "Rome", "Lyon"])
```

In Polars.jl, the columns are a `NamedTuple`, written `(; a = ..., b = ...)`, or any other table:

```@example dfs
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

## Look at a frame

| DataFrames.jl | Polars.jl |
|---|---|
| `df.price`, `df[!, :price]` | `df["price"]` or `df[:price]`: a `Series`, and `collect(df["price"])` for a `Vector` |
| `df[2, :store]`, `df[1:3, [:id, :store]]` | the same, `df[2, :store]` and `df[1:3, [:id, :store]]` |
| `nrow(df)`, `ncol(df)`, `names(df)` | `size(df, 1)`, `size(df, 2)`, `names(df)` |
| `first(df, 3)`, `last(df, 3)` | `head(df, 3)`, `tail(df, 3)` |
| `describe(df)` | `describe(df)`, with a column for each column |
| `eachrow(df)` | `Tables.rows(df)`, or `Tables.rowtable(df)` for a vector of `NamedTuple`s |
| `eachcol(df)` | `(df[name] for name in names(df))` |

The name of a column can be a `String` or a `Symbol` everywhere.

## Select columns

```julia
select(orders, :store, :qty, [:qty, :price] => ByRow(*) => :revenue)
```

```@example dfs
select(orders, "store", "qty"; revenue = col("qty") * col("price"))
```

A keyword gives a column its name, as `alias("revenue")` does. `transform`, which keeps the other columns, is `with_columns`:

```julia
transform(
    orders,
    :price => ByRow(p -> p * 1.25) => :with_tax,
    :qty => ByRow(q -> coalesce(q, 0)) => :qty,
    :qty => ByRow(q -> ismissing(q) ? "unknown" : q > 2 ? "large" : "small") => :size,
)
```

```@example dfs
with_columns(
    orders,
    (col("price") * 1.25) |> alias("with_tax"),
    col("qty") |> fill_null(0);
    size = when(
        col("qty") |> is_null => lit("unknown"),
        col("qty") > 2 => lit("large");
        otherwise = lit("small"),
    ),
)
```

As in DataFrames.jl, all expressions see the frame as it was before, so `size` sees the missing value of `qty`. `lit("small")` is the text, since a plain string is the name of a column there.

| DataFrames.jl | Polars.jl |
|---|---|
| `select(df, Not(:id))`, `select!(df, Not(:id))` | `drop(df, "id")`, or `select(df, exclude("id"))` |
| `select(df, r"^p")` | `select(df, Selectors.matches("^p"))` |
| `select(df, names(df, Union{Missing, Number}))` | `select(df, Selectors.numeric())` |
| `select(df, :price, :)` | `select(df, "price", exclude("price"))` |
| `rename(df, :qty => :quantity)`, `rename(uppercase, df)` | `rename(df, "qty" => "quantity")`, `rename(uppercase, df)` |

## Filter rows

```julia
subset(orders, :qty => ByRow(>(1)), :product => ByRow(==("tea")); skipmissing = true)
```

```@example dfs
filter(orders, col("qty") > 1, col("product") == "tea")
```

A row where the condition is `missing` is left out. Combine conditions with `&`, `|` and `~`, each in parentheses. This is `orders[(orders.price .> 2) .| (orders.store .== "east"), :]`:

```@example dfs
filter(orders, (col("price") > 2) | (col("store") == "east"))
```

| DataFrames.jl | Polars.jl |
|---|---|
| `dropmissing(df)`, `dropmissing(df, :qty)` | `drop_nulls(df)`, `drop_nulls(df, "qty")` |
| `df[in.(df.store, Ref(["north", "east"])), :]` | `filter(df, col("store") \|> is_in(["north", "east"]))` |
| `df[startswith.(df.store, "n"), :]` | `filter(df, col("store") \|> Strings.starts_with("n"))` |
| `unique(df, :store)` | `unique(df, "store"; keep = :first, maintain_order = true)` |

## Sort

```julia
sort(orders, [order(:price; rev = true), :id])
```

```@example dfs
sort(orders, "price", "id"; rev = [true, false])
```

Missing values come first, also with `rev = true`, where DataFrames.jl takes them for the largest: write `nulls_last = true` to have them at the end. Rows that are equal in these columns come in any order, unless you write `stable = true`.

## Group and aggregate

```julia
@chain orders begin
    groupby(:store)
    combine(
        nrow => :orders,
        :qty => (q -> sum(skipmissing(q))) => :qty,
        :price => mean => :mean_price,
        [:qty, :product] => ((q, p) -> sum(skipmissing(q[p .== "tea"]); init = 0)) => :tea,
        [:price, :product] => ((x, p) -> p[argmax(x)]) => :most_expensive,
    )
    sort(:store)
end
```

```@example dfs
@chain orders begin
    group_by("store")
    agg(
        len() |> alias("orders"),
        col("qty") |> sum,
        col("price") |> mean |> alias("mean_price"),
        col("qty") |> filter(col("product") == "tea") |> sum |> alias("tea"),
        col("product") |> max_by("price") |> alias("most_expensive"),
    )
    sort("store")
end
```

A column keeps its name, so there is no `price_mean` or `qty_sum`. For several columns at once, give the name a suffix:

```julia
combine(groupby(orders, :product; sort = true), [:qty, :price] .=> (x -> maximum(skipmissing(x))) .=> [:qty_max, :price_max])
```

```@example dfs
@chain orders begin
    group_by("product")
    agg(col("qty", "price") |> maximum |> suffix("_max"))
    sort("product")
end
```

The groups come in any order. `group_by(df, "store"; maintain_order = true)` keeps the order of their first rows. `for (key, group) in group_by(df, "store")` loops over the groups, and [`map_groups`](@ref) calls a function with each as a frame.

## Compute within groups

`transform` and `subset` of a grouped frame are an expression with `over`, in any function:

```julia
@chain orders begin
    groupby(:store)
    transform(:price => (p -> p ./ sum(p)) => :share, :price => (p -> [missing; diff(p)]) => :change)
    select(:id, :store, :price, :share, :change)
end
```

```@example dfs
select(
    orders,
    "id", "store", "price",
    (col("price") / (col("price") |> sum |> over("store"))) |> alias("share"),
    col("price") |> diff |> over("store") |> alias("change"),
)
```

```julia
subset(groupby(orders, :store), :price => p -> p .== maximum(p))
```

```@example dfs
filter(orders, col("price") == (col("price") |> maximum |> over("store")))
```

## Join

The functions have the same names. The columns are an argument instead of `on`, which works too:

```julia
sort(leftjoin(orders[:, [:id, :store]], stores; on = :store), :id)
```

```@example dfs
@chain orders begin
    select("id", "store")
    leftjoin(stores, "store")
    sort("id")
end
```

| DataFrames.jl | Polars.jl |
|---|---|
| `innerjoin(a, b; on = :store => :name)` | `innerjoin(a, b, "store", "name")` |
| `innerjoin(a, b; on = [:store, :day])` | `innerjoin(a, b, ["store", "day"])` |
| `makeunique = true`, which gives `x_1` | the second column `x` is called `x_right`, or see `suffix` |
| `validate = (true, true)` | `validate = "1:1"` |
| `matchmissing = :equal` | `nulls_equal = true`. By default, a missing key matches nothing, which is `matchmissing = :notequal` |
| `source = :from` | none: add a column to one of the frames |

[`join_asof`](@ref) for the closest earlier row, and [`join_where`](@ref) for other conditions than equality, have no counterpart in DataFrames.jl.

## Reshape

```julia
wide = unstack(orders, :store, :product, :qty; combine = sum ∘ skipmissing, fill = 0)
```

```@example dfs
wide = pivot(orders, "product"; index = "store", values = "qty", agg = :sum)
```

The store `east` has no coffee, and the sum of no rows is 0. Other aggregations, such as `:max`, give `missing` there.

```julia
sort(dropmissing(stack(wide, [:tea, :coffee], :store; variable_name = :product, value_name = :qty)), [:store, :product])
```

```@example dfs
@chain wide begin
    unpivot(["tea", "coffee"]; index = "store", variable_name = "product", value_name = "qty")
    drop_nulls
    sort("store", "product")
end
```

`flatten(df, :items)`, which makes a row of each element of a vector, is `explode(df, "items")`. `vcat(a, b)` and `hcat(a, b)` are the same as there, and [`concat`](@ref) puts together a vector of frames.

## Instead of changing a frame

| DataFrames.jl | Polars.jl |
|---|---|
| `df.total = df.qty .* df.price` | `df = with_columns(df; total = col("qty") * col("price"))` |
| `df.x = values` | `df = with_columns(df; x = values)` |
| `df[df.id .== 3, :qty] .= 0` | `df = with_columns(df; qty = when(col("id") == 3, 0, "qty"))` |
| `replace!(df.store, "east" => "west")` | `df = with_columns(df, replace(col("store"), "east" => "west"))` |
| `insertcols!(df, 1, :row => 1:nrow(df))` | `df = with_row_index(df, "row"; offset = 1)` |
| `push!(df, (id = 7, ...))` | `df = concat([df, DataFrame([(id = 7, ...)])])` |
| `sort!(df, :id)`, `unique!(df)`, `dropmissing!(df)` | `df = sort(df, "id")`, `df = unique(df)`, `df = drop_nulls(df)` |

Collect rows in a `Vector` of `NamedTuple`s and make one frame of it at the end: thousands of calls of `concat` are slow, and so are queries on a frame of thousands of pieces.

## Julia functions

Most functions that you would put into `ByRow` have a counterpart that polars runs itself: `uppercase` is `Strings.uppercase`, `year` is `Dt.year`, and `ismissing` is `is_null`, while `round`, `clamp`, `log` and the like have the same name. The error for `col("store") |> uppercase` tells you its name. Only `col("qty") |> ismissing` is no error but always `false`, as it asks whether the expression itself is missing. For any other function, there is [`map_elements`](@ref), which gets one value at a time, and [`map_batches`](@ref), which gets the column:

```julia
select(orders, :product, :product => ByRow(reverse) => :backwards)
```

```@example dfs
select(
    orders,
    "product",
    col("product") |> map_elements(reverse; return_type = String) |> alias("backwards"),
)
```

## Queries on files

`CSV.read(path, DataFrame)` is `read_csv(path)`, and there are `read_parquet`, `read_ipc` for Arrow files, `read_json` and `read_ndjson`. What has no counterpart in DataFrames.jl is a lazy query. It starts with a function such as `scan_parquet`, or `lazy(df)`, and runs with `collect`. Polars then reads only the columns and rows that the query needs, also from many files or from cloud storage:

```@example dfs
cd(mktempdir()) # hide
write_parquet(orders, "orders.parquet")

@chain scan_parquet("orders.parquet") begin
    filter(col("product") == "tea")
    group_by("store")
    agg(col("qty") |> sum)
    sort("qty"; rev = true)
    collect
end
```

[Lazy API](@ref) has more on this.

## From one to the other

Both are [Tables.jl](https://github.com/JuliaData/Tables.jl) tables, so each `DataFrame` takes the other. As both packages export this name, and some more, load one of them with `import`:

```julia
using Polars
import DataFrames

df = DataFrames.DataFrame(orders)   # a frame of DataFrames.jl
orders = DataFrame(df)              # and back
```

A usual combination is to read, join and aggregate large data with Polars.jl, and to go on with the small result in DataFrames.jl.
