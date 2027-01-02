//! Functions of columns of maps, the `map` namespace of polars.

expr_fn!(polars_expr_map_entries(a: Expr) => a.map_().entries());
expr_fn!(polars_expr_map_keys(a: Expr) => a.map_().keys());
expr_fn!(polars_expr_map_values(a: Expr) => a.map_().values());
expr_fn!(polars_expr_map_lengths(a: Expr) => a.map_().len());
expr_fn!(polars_expr_map_contains_key(a: Expr, key: Expr) => a.map_().contains_key(key));
expr_fn!(polars_expr_map_get(a: Expr, key: Expr) => a.map_().get(key));
