# DataFrame

An eager, two-dimensional columnar table. Every frame verb below also has a [`LazyFrame`](@ref) method with identical semantics; verbs are documented once here for both types.

```@setup dataframe
using Polars, Chain, Dates, Tables
orders = DataFrame((;
    store = ["a", "a", "b"],
    product = ["x", "y", "x"],
    qty = [2, 1, 3],
    price = [10.0, 5.0, 10.0],
))
stores = DataFrame((; store = ["a", "b"], city = ["Springfield", "Shelbyville"]))
```

```@docs
DataFrame
```

Construct a `DataFrame` from any [Tables.jl](https://github.com/JuliaData/Tables.jl) source, such as a `NamedTuple` of vectors or a `Vector` of `NamedTuple`s:

```@example dataframe
df = DataFrame((; x = [1, 2, missing, 4], y = ["a", "b", "c", "d"]))
```

```@example dataframe
DataFrame([
    (; x = 1, y = "a"),
    (; x = 2, y = "b"),
])
```

`schema` names the columns and their types, and `schema_overrides` changes only some of the types:

```@example dataframe
DataFrame([1 "2024-01-31"; 2 "2024-02-29"]; schema = ["id" => Int32, "day" => Date])
```

```@example dataframe
DataFrame(; schema = ["id" => Int64, "name" => String])
```

Columns support scalar types, `List` (`Vector{<:Vector}`), `Struct` (`Vector{<:NamedTuple}`), and `Binary` (`Vector{UInt8}`). See [Data types](@ref) for the complete mapping.

## Attributes

Use `size(df)` for `(nrows, ncols)`, `df[:col]` or `df["col"]` to extract a [`Series`](@ref), and `df[row, col]` for a single cell:

```@example dataframe
df[:x], size(df), df[2, :x]
```

`Matrix(df)` has all values in one matrix. `copy(df)` is `df` itself, as nothing changes a frame.

A range, vector, or `Bool` mask of rows, and a vector or [selector](@ref Selectors) of columns, gives another `DataFrame`:

```@example dataframe
df[2:end, [:x]]
```

To keep the rows that meet a condition, prefer `filter`.

```@docs
Base.getindex(::DataFrame, ::Colon)
Base.names
Base.isempty
get_column
Polars.item
```

```@example dataframe
Polars.item(DataFrame((; x = [42])))
```

## Descriptive

```@docs
describe
```

```@example dataframe
describe(orders)
```

`DataFrame` also implements structural equality (`a == b`, treating `missing == missing` as `true`), `Base.summary`, and `PrettyTables`-based `Base.show`. For Polars' native Rust table formatting, use `Polars.native_repr`:

```@docs
Polars.native_repr
```

```@example dataframe
print(Polars.native_repr(orders))
```

Notebooks such as Jupyter show a frame as an HTML table. Pluto has a viewer of its own for tables, and uses that.

```@docs
Base.show(::IO, ::MIME"text/html", ::DataFrame)
```

```@docs
glimpse
estimated_size
```

`glimpse` prints one line per column, which suits a frame with many of them:

```@example dataframe
glimpse(orders)
```

## Manipulation and selection

Every verb below accepts `Expr` values, [`Selector`](@ref Polars.Selector)s, or plain column names (`String`/`Symbol`).

```@docs
select
with_columns
```

```@example dataframe
select(orders, col("store"), col("product"))
```

```@example dataframe
with_columns(orders, (col("qty") * col("price")) |> alias("revenue"))
```

A keyword names a new column, in `select`, `with_columns` and `agg`:

```@example dataframe
with_columns(orders; revenue = col("qty") * col("price"))
```

```@docs
Base.filter
remove
```

```@example dataframe
filter(orders, col("qty") > 1)
```

```@docs
Base.sort
```

```@example dataframe
sort(orders, col("qty"); rev = true)
```

```@docs
head
tail
```

```@example dataframe
head(orders, 2)
```

```@example dataframe
tail(orders, 2)
```

`limit` (documented in [Expressions](@ref)) is an alias for `head` on both frames and expressions. `reverse(df)` reverses row order:

```@example dataframe
reverse(orders)
```

```@docs
Base.unique
```

```@example dataframe
dup = DataFrame((; store = ["a", "a", "b"], product = ["x", "x", "x"]))
unique(dup; keep = :first, maintain_order = true)
```

```@docs
drop
Base.rename
drop_nulls
drop_nans
with_row_index
```

```@example dataframe
@chain orders begin
    drop("price")
    rename(["qty"], ["quantity"])
end
```

```@example dataframe
@chain orders begin
    with_columns((col("qty") * col("price")) |> alias("revenue"))
    drop_nulls(["revenue"])
end
```

`rename` also takes a function of the old name, as its first argument:

```@example dataframe
rename(uppercase, orders)
```

```@docs
set_sorted
```

### Sampling and duplicates

`gather_every(df, n; offset)` keeps every `n`th row. `is_duplicated(df)` and `is_unique(df)` return a `Bool` [`Series`](@ref) that marks the rows that are equal to another one, or to none, and `n_unique(df; subset)` counts the distinct rows. `Polars.sample(df, n; ...)` returns `n` random rows, or a `fraction` of them. All but the first are for a `DataFrame` only; their docstrings are with the expression functions of the same name in [Expressions](@ref).

```@example dataframe
Polars.sample(orders, 2; seed = 1)
```

```@example dataframe
n_unique(orders; subset = "store")
```

## Whole-frame computation

These functions, which are described with the [Expressions](@ref), also take a whole frame, and work on each of its columns:

- `sum`, `mean`, `min`, `max`, `median`, `std`, `var`, `quantile`, `prod`, `count` and `null_count` give a frame with one row.
- `cast`, `fill_null` and `fill_nan` change the values.
- `cor` gives the correlation between every two columns.

Others work on its rows: `sort`, `top_k`, `bottom_k`, `head`, `tail`, `slice`, `reverse`, `gather_every`, `unique` and `filter`. `vcat(a, b)` and `hcat(a, b)`, or `[a; b]` and `[a b]`, put frames together, as [`concat`](@ref) does.

```@example dataframe
null_count(orders)
```

```@docs
fold(::Any, ::DataFrame)
hash_rows
```

## Aggregation and group-by

`group_by` returns a `GroupBy` (or a [`LazyGroupBy`](@ref Polars.LazyGroupBy) for a `LazyFrame`). Pass it to `agg` to evaluate expressions per group:

```@docs
group_by
agg
Polars.GroupBy
partition_by
iter_slices
```

```@example dataframe
@chain orders begin
    group_by("store"; maintain_order = true)
    agg((col("qty") * col("price")) |> sum |> alias("revenue"))
end
```

For one aggregation of every column that isn't a key, there are shortcuts on the result of `group_by`, for both `GroupBy` and `LazyGroupBy`:

| Shortcut | Same as |
|---|---|
| `sum(gb)`, `mean(gb)`, `median(gb)`, `min(gb)`, `max(gb)`, `n_unique(gb)` | `agg(gb, col("*") \|> sum)`, ... |
| `first(gb)`, `last(gb)` of lazy groups only: `first` of the groups of a `DataFrame` is the first group | `agg(gb, col("*") \|> first)`, ... |
| `quantile(gb, q; method)` | `agg(gb, quantile(col("*"), q; method))` |
| `all(gb)` | `agg(gb, col("*"))`: a list of the values of each group |
| `len(gb; name = "len")`, `count(gb)` | `agg(gb, len() \|> alias(name))`: the rows of each group |
| `head(gb, n)`, `tail(gb, n)` | the first or last `n` rows of each group |

```@example dataframe
@chain orders begin
    group_by("store"; maintain_order = true)
    len
end
```

```@example dataframe
@chain orders begin
    select("store", "qty", "price")
    group_by("store"; maintain_order = true)
    sum
end
```

`having` keeps only some of the groups, by a condition on each:

```@docs
having
```

```@example dataframe
@chain orders begin
    group_by("store"; maintain_order = true)
    having((col("qty") |> sum) > 2)
    agg(col("price") |> mean)
end
```

```@docs
map_groups
```

```@example dataframe
map_groups(group_by(orders, "store"; maintain_order = true)) do group
    head(sort(group, "price"), 1)
end
```

You can also iterate over an eager `GroupBy` directly, or split it into a vector of frames with `partition_by`. [`iter_slices`](@ref) goes through any frame in parts of a given size.

```@example dataframe
for (key, group) in group_by(orders, "store"; maintain_order = true)
    println(key.store, ": ", sum(group["qty"]), " items in ", size(group, 1), " orders")
end
```

### Time-window grouping

```@docs
group_by_dynamic
rolling
```

`group_by_dynamic` groups rows into fixed time buckets, while `rolling` computes a sliding window anchored at each row's timestamp. Window sizes are duration strings (`"1d"`, `"4h"`) or `Dates` periods (`Day(1)`, `Hour(4)`). See [Time series](@ref) in the user guide for examples.

### Upsampling

```@docs
upsample
```

```@example dataframe
gaps = DataFrame((;
    time = DateTime(2024, 1, 1, 0) .+ Hour.([0, 2, 3]),
    v = [1, 2, 3],
))
upsample(gaps, "time"; every = "1h")
```

Pair `upsample` with `interpolate` or `forward_fill` to fill the inserted `missing` values.

## Joins

| Function | Rows kept |
|---|---|
| `innerjoin` | Matching rows from both frames |
| `leftjoin` | All left rows, `missing` on the right where unmatched |
| `rightjoin` | All right rows, `missing` on the left where unmatched |
| `outerjoin` | All rows from both frames |
| `semijoin` | Left rows with a match on the right (left columns only) |
| `antijoin` | Left rows without a match on the right (left columns only) |
| `crossjoin` | Cartesian product of left and right rows |

```@docs
innerjoin
leftjoin
rightjoin
outerjoin
semijoin
antijoin
crossjoin
join_asof
```

```@example dataframe
innerjoin(orders, stores, "store")
```

See [Joins and concatenation](@ref) in the user guide for additional join and `join_asof` examples.

### Inequality joins

```@docs
join_where
```

```@example dataframe
discounts = DataFrame((; min_qty = [2, 3], discount = [0.1, 0.2]))
join_where(orders, discounts, col("qty") >= col("min_qty"))
```

### Updating values

```@docs
update
```

```@example dataframe
update(stores, DataFrame((; store = ["b"], city = ["Lausanne"])), "store")
```

### Columns by position

```@docs
insert_column
replace_column
```

## Rows as values of Julia

```@docs
rows_by_key
to_dicts
```

```@example dataframe
rows_by_key(orders, "store")
```

`Tables.rowtable(df)` gives the rows as named tuples.

## Combining frames

```@docs
concat
align_frames
```

```@example dataframe
concat([orders, orders])
```

```@docs
hstack
vstack
merge_sorted
```

`concat` with `how = :align` joins the frames on the columns that all of them have, and sorts the rows by these:

```@example dataframe
concat([stores, DataFrame((; store = ["b", "c"], manager = ["Lenny", "Carl"]))]; how = :align)
```

`hstack` and `vstack` are eager-only methods on `DataFrame`:

```@example dataframe
hstack(orders, [Series("note", ["rush", "-", "-"])])
```

```@example dataframe
vstack(orders, orders)
```

## Reshaping

```@docs
explode
```

```@example dataframe
per_store = @chain orders begin
    lazy
    group_by("store"; maintain_order = true)
    agg(col("product") |> implode |> alias("products"))
    collect
end
explode(per_store, "products")
```

```@docs
unpivot
pivot
```

`unpivot` converts wide columns to long format; `pivot` is its inverse (long to wide). For a `LazyFrame`, `pivot` needs `on_columns`, the values that become columns, as it can't look them up before the query runs:

```@example dataframe
wide = DataFrame((; id = [1, 2], a = [10, 20], b = [100, 200]))
unpivot(wide; index = "id")
```

```@example dataframe
pivot(orders, "product", "store", "qty"; agg = element() |> sum)
```

Without an explicit `agg`, duplicate `(index, on)` pairs raise an error. Pass `agg = element() |> first` to keep the first value.

```@docs
unnest
to_struct
```

```@example dataframe
people = DataFrame((;
    id = [1, 2],
    info = [(name = "Alice", age = 30), (name = "Bob", age = 25)],
))
unnest(people, "info")
```

```@docs
to_dummies
```

```@example dataframe
to_dummies(orders, "product")
```

```@docs
unstack
```

```@example dataframe
unstack(select(orders, "qty"); step = 2)
```

```@docs
Base.transpose
```

`transpose` is eager-only and turns rows into columns:

```@example dataframe
numbers = DataFrame((; a = [1, 2, 3], b = [10, 20, 30]))
transpose(numbers)
```

## Tables.jl integration

`DataFrame` implements the [Tables.jl](https://github.com/JuliaData/Tables.jl) columnar interface (`Tables.istable`, `Tables.columns`, `Tables.schema`), enabling interoperability with packages across the Julia ecosystem.

```@docs
Polars.schema
```

```@example dataframe
Tables.schema(df)
```
