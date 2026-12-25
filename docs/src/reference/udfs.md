# Julia functions in queries

`map_elements` and `map_batches` call a Julia function on the values of an expression, in the middle of
a query. Use them for what [Expressions](@ref) can't do: polars can neither optimize a Julia function
nor run it as fast as an expression.

```@docs
map_elements
map_batches
```

## Which one to use

- **One value in, one value out:** `map_elements`. It handles `missing` for you.
- **A whole column at a time**, for example to filter a signal or to solve a system: `map_batches`.
- **One value per group:** `map_batches` with `returns_scalar = true`, inside [`agg`](@ref).

```julia
df = DataFrame((; station = ["a", "a", "b", "b"], level = [1.0, 3.0, 2.0, 8.0]))

# each value
select(df, map_elements(x -> round(x; sigdigits = 1), col("level"); return_type = Float64))

# each group
rms(s) = sqrt(sum(abs2, collect(s)) / length(s))
collect(agg(group_by(lazy(df), "station"), map_batches(rms, col("level"); return_type = Float64, returns_scalar = true)))
```

## What your function has to put up with

- **It runs on several threads at once**, and they are polars' threads, not Julia's. Use a lock for
  anything the calls share. Don't index a buffer by `Threads.threadid()`: the number can be larger than
  `Threads.nthreads()`.
- **Return a new array each time**, not a buffer that another call may be writing to.
- **Don't count on when or how often it is called.** polars can split a column into batches, call the
  function on no rows at all, or leave out a call whose result it doesn't need.
- **Don't hold a lock while running another query** in the function, if another call can be waiting for
  that lock.
- **An error ends the query**, and comes out as a [`PolarsError`](@ref) with the original message.
- **Ctrl-C takes effect when the query has ended**, not at once.

## Speed

- Pass `return_type`. Without it, polars also calls the function to plan the query.
- Set `elementwise = true` in `map_batches` if each row is independent of the others. The streaming
  engine then works on several batches at once.
- Many small groups cost more than a few large ones, as each group is one call.
