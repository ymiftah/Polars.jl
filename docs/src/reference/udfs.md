# Julia functions in queries

`map_elements` and `map_batches` call a Julia function on the values of an expression, in the middle of
a query. Use them for what [Expressions](@ref) can't do: polars can neither optimize a Julia function
nor run it as fast as an expression.

```@docs
map_elements
map_batches
```

```@setup udfs
using Polars
```

## Which one to use

**One value at a time:** `map_elements`. It passes over `missing` unless you ask for it.

```@example udfs
df = DataFrame((; account = ["a", "a", "a", "b", "b"], change = [5, -8, 3, missing, 2]))
with_columns(df, alias(map_elements(bitstring ∘ Int8, col("change"); return_type = String), "bits"))
```

**A whole column at a time:** `map_batches`. For example, a running total that never goes below zero:

```@example udfs
balance(changes) = accumulate((total, change) -> max(0, total + coalesce(change, 0)), collect(changes); init = 0)
expr = map_batches(balance, col("change"); return_type = Int64)
with_columns(df, alias(expr, "balance"))
```

**A whole group at a time:** the same inside [`over`](@ref), which calls the function once per group.

```@example udfs
with_columns(df, alias(over(expr, col("account")), "balance"))
```

**One value per group:** `map_batches` with `returns_scalar = true`, inside [`agg`](@ref).

```@example udfs
closest_to_zero(changes) = argmin(abs, skipmissing(collect(changes)))
smallest = map_batches(closest_to_zero, col("change"); return_type = Int64, returns_scalar = true)
collect(sort(agg(group_by(lazy(df), "account"), smallest), "account"))
```

## What to keep in mind

- **Your function runs on several threads at once**, and they are polars' threads, not Julia's. Use a
  lock for anything the calls share. Don't index a buffer by `Threads.threadid()`: the number can be
  larger than `Threads.nthreads()`.
- **Don't count on when or how often it is called.** polars can split a column into batches, call the
  function on no rows at all, or leave out a call whose result it doesn't need.
- **Don't hold a lock while running another query** in the function, if another call can be waiting for
  that lock.
- **An error ends the query**, and comes out as a [`PolarsError`](@ref) with the original message.
- **Ctrl-C takes effect when the query has ended**, not at once.

## Speed

- Pass `return_type`. Without it, polars also calls the function to plan the query.
- Set `elementwise = true` in `map_batches` if each row is independent of the others. The streaming
  engine then works on several batches at once. `map_elements` always does this.
- Many small groups cost more than a few large ones, as each group is one call.
