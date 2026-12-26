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

**Several columns:** `map_batches` with a vector of expressions, or `map_elements` with
[`as_struct`](@ref), which gives the function a `NamedTuple`. An expression that stands for several
columns, such as a [selector](@ref Selectors), means one call for each of them.

```@example udfs
df = DataFrame((; name = ["ada", "grace"], year = [1815, 1906]))
label = map_elements(row -> "$(row.name) ($(row.year))", as_struct([col("name"), col("year")]); return_type = String)
select(df, alias(label, "label"))
```

## What to keep in mind

- **Your function can run on several threads at once**, even if Julia was started with one. They are
  polars' threads, not Julia's. Use a lock for anything the calls share. Don't index a buffer by
  `Threads.threadid()`: the number can be larger than `Threads.nthreads()`.
- **Return a new array from each call.** If calls share a buffer, one can overwrite it before polars has
  copied the result of another, even if the function uses a lock.
- **Don't run a query while holding a lock that such a function takes**, even if it is the function of
  another query. The function runs on another thread, so both could wait forever. This includes a query
  that a function runs itself.
- **Don't wait in it for another task that runs a query.** If all of polars' threads wait like that, none
  is left for those queries. The function can run a query itself.
- **It doesn't see the state of the task that runs the query**: not its random seed, its logger, its
  scoped values or its task-local storage.
- **Deep recursion fails earlier than elsewhere**, with a `ReadOnlyMemoryError`, because polars' threads
  have a small stack.
- **Don't count on when or how often it is called.** polars can split a column into batches, call the
  function on no rows at all, or leave out a call whose result it doesn't need.
- **An error ends the query**, and comes out as a [`PolarsError`](@ref) with the original message, but
  without the stack trace.
- **Ctrl-C in the REPL takes effect when the query has ended**, not at once.
- **Every query that runs at the same time needs a thread of its own**, which is kept until Julia exits.
  If you start thousands of tasks with such queries, limit how many run at once, for example with a
  `Base.Semaphore`.
- **It can't run while a package is being precompiled**, so leave such queries out of a precompile
  workload.

## Speed

- Pass `return_type`. Without it, polars also calls the function to plan the query.
- Set `elementwise = true` in `map_batches` if each row is independent of the others. The streaming
  engine then works on several batches at once. `map_elements` always does this.
- Many small groups cost more than a few large ones, as each group is one call.
