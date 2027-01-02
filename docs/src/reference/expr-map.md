# [Map](@id expr-map)

The `Maps` namespace (matching Python Polars' `Expr.map`) provides operations on `Map` columns, whose values are dictionaries.

```@setup maps
using Polars
```

```@docs
Polars.Maps
Polars.Maps.get
Polars.Maps.contains_key
Polars.Maps.keys
Polars.Maps.values
Polars.Maps.entries
Polars.Maps.lengths
Polars.Lists.to_map
```

```@example maps
df = DataFrame(
    (; id = [1, 2], tags = [Dict("color" => "red", "size" => "L"), Dict("size" => "S")]);
    schema_overrides = ["tags" => Dict{String, String}],
)
select(
    df,
    col("id"),
    col("tags") |> Maps.get("color") |> alias("color"),
    col("tags") |> Maps.contains_key("size") |> alias("has a size"),
    col("tags") |> Maps.lengths |> alias("tags"),
)
```
