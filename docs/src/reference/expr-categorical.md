# [Categorical](@id expr-categorical)

The `Categoricals` namespace (matching Python Polars' `Expr.cat`) provides operations on `Categorical` and `Enum` columns, which [`cast_categorical`](@ref) and [`cast_enum`](@ref) make. They work on the string of each value, but compute the result only once for each category.

```@setup categoricals
using Polars
```

```@docs
Polars.Categoricals.len_bytes
Polars.Categoricals.len_chars
Polars.Categoricals.starts_with
Polars.Categoricals.ends_with
Polars.Categoricals.slice
Polars.Categoricals.physical
Polars.Categoricals.to
Polars.Categoricals.categories
```

```@example categoricals
df = select(DataFrame((; fruit = ["apple", "pear", "apple", missing])), col("fruit") |> cast_categorical)
select(
    df,
    col("fruit"),
    col("fruit") |> Categoricals.starts_with("a") |> alias("starts with a"),
    col("fruit") |> Categoricals.len_chars |> alias("length"),
    col("fruit") |> Categoricals.slice(0, 2) |> alias("start"),
)
```

For the other functions of [`Strings`](@ref expr-string), convert the column with `cast(String)`.
