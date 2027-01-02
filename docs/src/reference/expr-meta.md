# [Meta](@id expr-meta)

The `Polars.Meta` namespace (matching Python Polars' `Expr.meta`) inspects an expression tree without executing it against a frame.

```@setup meta
using Polars
```

```@docs
Polars.Meta
Polars.Meta.output_name
Polars.Meta.is_column
Polars.Meta.is_literal
Polars.Meta.has_multiple_outputs
Polars.Meta.undo_aliases
Polars.Meta.root_names
Polars.Meta.tree_format
Polars.Meta.show_graph
Polars.Meta.eq
Polars.Meta.ne
Polars.Meta.pop
Polars.Meta.is_regex_projection
Polars.Meta.is_column_selection
Polars.Meta.is_scalar
Polars.Meta.is_length_preserving
Polars.Meta.is_known_length
Polars.Meta.is_row_separable
Polars.Meta.as_selector
Polars.Meta.as_expression
```

```@example meta
expr = (col("x") + col("y")) |> alias("total")
(
    output = expr |> Polars.Meta.output_name,
    roots = expr |> Polars.Meta.root_names,
    unaliased = expr |> Polars.Meta.undo_aliases |> Polars.Meta.output_name,
)
```

`Polars.Meta.output_name` raises a `PolarsError` if an expression can expand to multiple columns (such as `col("*")`), while `Polars.Meta.root_names` returns an empty vector for literals:

```@example meta
lit(1) |> Polars.Meta.root_names
```

## Visualizing expression trees

`Polars.Meta.tree_format` renders an expression tree as plain text, and `Polars.Meta.show_graph` emits Graphviz `.dot` source:

```@example meta
print((col("x") + col("y")) |> Polars.Meta.tree_format)
```

```@example meta
using GraphViz
q = when(col("qty") > 1, col("price") * col("qty"), lit(0.0)) |> alias("revenue")
g = GraphViz.Graph(q |> Polars.Meta.show_graph)
GraphViz.layout!(g; engine = "dot")
g
```
