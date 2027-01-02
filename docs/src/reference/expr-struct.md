# [Struct](@id expr-struct)

The `Structs` namespace (matching Python Polars' `Expr.struct`) provides operations on `Struct`-typed columns.

```@setup structs
using Polars
```

## Constructing a `Struct` column

Construct a `Struct` column directly from a `Vector{<:NamedTuple}`, or combine existing expressions with [`as_struct`](@ref):

```@example structs
df = DataFrame((; s = [(a = 1, b = "x"), (a = 2, b = "y"), (a = 3, b = "z")]))
```

```@example structs
df2 = DataFrame((; x = [1, 2, 3], y = ["p", "q", "r"]))
combined = select(df2, as_struct(col("x"), col("y")) |> alias("s"))
select(
    combined,
    col("s") |> Structs.field_by_name("x"),
    col("s") |> Structs.field_by_name("y"),
)
```

## Field access and renaming

```@docs
Polars.Structs.field
Polars.Structs.field_by_name
Polars.Structs.field_by_index
Polars.Structs.rename_fields
Polars.Structs.with_fields
field
Polars.Structs.unnest
Polars.Structs.apply
Polars.Structs.drop
Polars.Structs.json_encode
```

```@example structs
select(
    df,
    col("s") |> Structs.field_by_name("a"),
    col("s") |> Structs.field_by_name("b"),
)
```

`field` is a field of the struct that `Structs.with_fields` changes:

```@example structs
select(df, col("s") |> Structs.with_fields(; c = field("a") * 10))
```

- `Structs.field`, `Structs.field_by_name`, `Structs.field_by_index`, `Structs.rename_fields`, and `Structs.with_fields` all provide curried forms for `|>` pipelines.
- To add a common prefix or suffix to all struct field names, see [`prefix_fields`](@ref) and [`suffix_fields`](@ref).
- To unpack a `Struct` column into top-level dataframe columns, use [`unnest`](@ref).
