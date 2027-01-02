// Unary negation (`-expr`). Not reachable by composing `0 .- expr` from the existing binary
// `sub` -- that silently wraps on an unsigned column (e.g. `UInt8` `0-1` -> `255`) where
// `Expr::neg` (via `FunctionExpr::Negate`) has its own per-dtype validation and correctly raises
// instead.
expr_fn!(polars_expr_neg(expr: Expr) => -expr);

expr_fn!(polars_expr_not(expr: Expr) => expr.not());

expr_fn!(polars_expr_eq(a: Expr, b: Expr) => a.eq(b));
expr_fn!(polars_expr_eq_missing(a: Expr, b: Expr) => a.eq_missing(b));
expr_fn!(polars_expr_neq_missing(a: Expr, b: Expr) => a.neq_missing(b));
expr_fn!(polars_expr_lt(a: Expr, b: Expr) => a.lt(b));
expr_fn!(polars_expr_gt(a: Expr, b: Expr) => a.gt(b));
expr_fn!(polars_expr_or(a: Expr, b: Expr) => a.or(b));
expr_fn!(polars_expr_xor(a: Expr, b: Expr) => a.xor(b));
expr_fn!(polars_expr_and(a: Expr, b: Expr) => a.and(b));

expr_fn!(polars_expr_pow(a: Expr, b: Expr) => a.pow(b));
expr_fn!(polars_expr_add(a: Expr, b: Expr) => a + b);
expr_fn!(polars_expr_sub(a: Expr, b: Expr) => a - b);
expr_fn!(polars_expr_mul(a: Expr, b: Expr) => a * b);
// Not `core::ops::Div::div`: that is `RustDivide`, which floors integers and divides floats exactly.
// These two are Python polars' `/` and `//`, which do one or the other whatever the dtype.
expr_fn!(polars_expr_div(a: Expr, b: Expr) => a.true_div(b));
expr_fn!(polars_expr_floor_div(a: Expr, b: Expr) => a.floor_div(b));
expr_fn!(polars_expr_rem(a: Expr, b: Expr) => a % b);
// The two of Julia, which round toward zero.
expr_fn!(polars_expr_trunc_div(a: Expr, b: Expr) => a.trunc_div(b));
expr_fn!(polars_expr_trunc_rem(a: Expr, b: Expr) => a.clone() - a.trunc_div(b.clone()) * b);
