//! Functions of columns of bytes, the `bin` namespace of polars.

use super::*;

expr_fn!(polars_expr_bin_contains(a: Expr, b: Expr) => a.binary().contains_literal(b));
expr_fn!(polars_expr_bin_starts_with(a: Expr, b: Expr) => a.binary().starts_with(b));
expr_fn!(polars_expr_bin_ends_with(a: Expr, b: Expr) => a.binary().ends_with(b));
expr_fn!(polars_expr_bin_size(a: Expr) => a.binary().size_bytes());
expr_fn!(polars_expr_bin_hex_encode(a: Expr) => a.binary().hex_encode());
expr_fn!(polars_expr_bin_hex_decode(a: Expr, strict: bool) => a.binary().hex_decode(strict));
expr_fn!(polars_expr_bin_base64_encode(a: Expr) => a.binary().base64_encode());
expr_fn!(polars_expr_bin_base64_decode(a: Expr, strict: bool) => a.binary().base64_decode(strict));
expr_fn!(polars_expr_bin_slice(a: Expr, offset: Expr, length: Expr) => a.binary().slice(offset, length));
expr_fn!(polars_expr_bin_head(a: Expr, n: Expr) => a.binary().head(n));
expr_fn!(polars_expr_bin_tail(a: Expr, n: Expr) => a.binary().tail(n));
expr_fn!(polars_expr_bin_get(a: Expr, index: Expr, null_on_oob: bool) => a.binary().get(index, null_on_oob));

try_expr_fn!(
    /// The bytes of each row as a value of the type of `dtype`, a series of which only the type matters.
    polars_expr_bin_reinterpret(a: Expr, dtype: *const polars_series_t, little_endian: bool) => {
        a.binary().reinterpret((*dtype).inner.dtype().clone(), little_endian)
    }
);

expr_fn!(polars_expr_bin_find(a: Expr, pattern: Expr) => a.binary().find(pattern));
expr_fn!(polars_expr_bin_find_many(
    a: Expr,
    patterns: Expr,
    ascii_case_insensitive: bool,
    overlapping: bool,
    leftmost: bool,
) => {
    a.binary().find_many(patterns, ascii_case_insensitive, overlapping, leftmost)
});
