# Exceptions

All fallible Polars operations raise a single exception type, `PolarsError`, carrying Polars' underlying error message.

```@docs
PolarsError
```

```julia
using Polars

try
    select(DataFrame((; x = [1])), col("does_not_exist"))
catch e
    e isa PolarsError  # true
end
```
