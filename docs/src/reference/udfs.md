# Julia functions in queries

`map_batches` calls a Julia function on the values of an expression, in the middle of a query. Use it
for what [Expressions](@ref) can't do: polars can neither optimize a Julia function nor run it as fast
as an expression.

```@docs
map_batches
```
