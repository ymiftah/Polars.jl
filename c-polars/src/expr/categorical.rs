use super::*;

// `.cat`, for columns of the dtype `Categorical`.
expr_fn!(polars_expr_cat_len_bytes(a: Expr) => a.cat().len_bytes());
expr_fn!(polars_expr_cat_len_chars(a: Expr) => a.cat().len_chars());
expr_fn!(polars_expr_cat_physical(a: Expr) => a.cat().physical());
try_expr_fn!(polars_expr_cat_starts_with(a: Expr, prefix: *const u8, len: usize) => {
    a.cat().starts_with(read_str(prefix, len)?.to_string())
});
try_expr_fn!(polars_expr_cat_ends_with(a: Expr, suffix: *const u8, len: usize) => {
    a.cat().ends_with(read_str(suffix, len)?.to_string())
});
expr_fn!(
    /// A null `length` stands for the rest of the string.
    polars_expr_cat_slice(a: Expr, offset: i64, length: *const usize) => {
        a.cat().slice(offset, length.as_ref().copied())
    }
);

try_expr_fn!(
    /// The values of the type of `dtype`, a series of which only the type matters, whose numbers are in `a`.
    polars_expr_cat_to(a: Expr, dtype: *const polars_series_t, strict: bool) => {
        a.cat().to((*dtype).inner.dtype().clone(), strict)
    }
);
