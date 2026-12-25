# Julia functions in queries

`map_batches` calls a Julia function on the values of an expression, in the middle of a query. Use it
for what [Expressions](@ref) can't do: polars can neither optimize a Julia function nor run it as fast
as an expression.

```@docs
map_batches
```

```@setup udfs
using Polars
```

A running total that never goes below zero:

```@example udfs
balance(changes) = accumulate((total, change) -> max(0, total + change), collect(changes); init = 0)

df = DataFrame((; account = ["a", "a", "a", "b", "b"], change = [5, -8, 3, -1, 2]))
with_columns(df, alias(map_batches(balance, col("change"); return_type = Int64), "balance"))
```

The same for each account. Here `balance` is called once per account:

```@example udfs
with_columns(df, alias(over(map_batches(balance, col("change"); return_type = Int64), col("account")), "balance"))
```

With `returns_scalar = true`, the function gives one value per group:

```@example udfs
closest_to_zero(changes) = argmin(abs, collect(changes))
smallest = map_batches(closest_to_zero, col("change"); return_type = Int64, returns_scalar = true)
collect(sort(agg(group_by(lazy(df), "account"), smallest), "account"))
```
