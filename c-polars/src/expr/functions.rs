use polars_plan::dsl::functions::{
    all_horizontal, any_horizontal, as_struct, coalesce, concat_arr, concat_list, concat_str,
    cum_fold_exprs, format_str, max_horizontal, mean_horizontal, min_horizontal, sum_horizontal,
};

use super::*;

try_expr_fn!(polars_expr_coalesce(exprs: *const *const polars_expr_t, n: usize) => {
    if n == 0 {
        return Err("coalesce requires at least one expression".into());
    }
    let exprs = read_exprs(exprs, n);
    coalesce(&exprs)
});

try_expr_fn!(polars_expr_as_struct(exprs: *const *const polars_expr_t, n: usize) => {
    if n == 0 {
        return Err("as_struct requires at least one field".into());
    }
    let exprs = read_exprs(exprs, n);
    as_struct(exprs)
});

/// `all/any/min/max_horizontal`: fallible reductions over a `Vec<Expr>` with no extra options.
macro_rules! gen_horizontal {
    ($n:ident, $f:path) => {
        try_expr_fn!($n(exprs: *const *const polars_expr_t, n: usize) => {
            $f(&read_exprs(exprs, n))?
        });
    };
}

/// `sum/mean_horizontal`: same, but carrying the extra `ignore_nulls` flag.
macro_rules! gen_horizontal_ignore_nulls {
    ($n:ident, $f:path) => {
        try_expr_fn!($n(exprs: *const *const polars_expr_t, n: usize, ignore_nulls: bool) => {
            $f(&read_exprs(exprs, n), ignore_nulls)?
        });
    };
}

gen_horizontal!(polars_expr_all_horizontal, all_horizontal);
gen_horizontal!(polars_expr_any_horizontal, any_horizontal);
gen_horizontal!(polars_expr_min_horizontal, min_horizontal);
gen_horizontal!(polars_expr_max_horizontal, max_horizontal);
gen_horizontal_ignore_nulls!(polars_expr_sum_horizontal, sum_horizontal);
gen_horizontal_ignore_nulls!(polars_expr_mean_horizontal, mean_horizontal);
gen_horizontal!(polars_expr_concat_list, concat_list);

try_expr_fn!(
    /// `pl.concat_str`: row-wise (horizontal) string concatenation across `exprs`, joined by
    /// `separator`. Unlike the `_horizontal` reductions above, upstream's `concat_str` is infallible
    /// (it just builds a `Function` plan node -- see `polars-plan-0.54.4/src/dsl/functions/concat.rs`,
    /// no `polars_ensure!` anywhere in it), but we keep the same fallible ABI shape as its siblings
    /// for uniformity rather than special-casing the one exception.
    polars_expr_concat_str(
        exprs: *const *const polars_expr_t,
        n: usize,
        separator: *const u8,
        separator_len: usize,
        ignore_nulls: bool,
    ) => {
        let exprs = read_exprs(exprs, n);
        let separator = read_str(separator, separator_len)?;
        concat_str(&exprs, separator, ignore_nulls)
    }
);

try_expr_fn!(
    /// `pl.format`: fills a `{}`-templated format string with `exprs`, one per placeholder, in order.
    /// Fallible: a mismatched placeholder/argument count raises rather than panicking (see
    /// `polars-plan-0.54.4/src/dsl/functions/concat.rs::format_str`).
    polars_expr_format(
        fmt: *const u8,
        fmt_len: usize,
        exprs: *const *const polars_expr_t,
        n: usize,
    ) => {
        let fmt = read_str(fmt, fmt_len)?;
        let exprs = read_exprs(exprs, n);
        format_str(fmt, &exprs)?
    }
);

try_expr_fn!(
    /// `pl.concat_arr`: horizontally concatenates `exprs` into a single fixed-size `Array` column.
    /// Gated on `dtype-array` inside `concat_arr` itself (`feature_gated!`), already enabled for
    /// `Expr::reshape` (Task 2 of this same plan).
    polars_expr_concat_arr(exprs: *const *const polars_expr_t, n: usize) => {
        let exprs = read_exprs(exprs, n);
        concat_arr(exprs)?
    }
);

expr_fn!(polars_expr_when_then_otherwise(cond: Expr, then: Expr, otherwise: Expr) => {
    when(cond).then(then).otherwise(otherwise)
});

expr_fn!(
    /// Chained `when(c1).then(v1).when(c2).then(v2)....otherwise(otherwise)`, given as two parallel
    /// expr-slices (`conds`/`vals`) plus a final `otherwise`. `n == 0` returns `otherwise` unchanged.
    polars_expr_when_then(
        conds: *const *const polars_expr_t,
        vals: *const *const polars_expr_t,
        n: usize,
        otherwise: Expr,
    ) => {
        let conds = read_exprs(conds, n);
        let vals = read_exprs(vals, n);
        let mut acc = otherwise;
        for i in (0..n).rev() {
            acc = when(conds[i].clone()).then(vals[i].clone()).otherwise(acc);
        }
        acc
    }
);

try_expr_fn!(
    /// The sums of the first, the first two, ... of `exprs` in each row, as the fields of a struct.
    polars_expr_cum_sum_horizontal(exprs: *const *const polars_expr_t, n: usize) => {
        let exprs = read_exprs(exprs, n);
        let total = DataTypeExpr::OfExpr(Box::new(sum_horizontal(&exprs, true)?));
        let add = PlanCallback::new(|(sum, next): (Series, Series)| {
            // polars would add the number of days or of units of a time to another number.
            let (a, b) = (sum.dtype(), next.dtype());
            if a.is_temporal() && b.is_primitive_numeric() || a.is_primitive_numeric() && b.is_temporal() {
                polars_bail!(InvalidOperation: "`cum_sum_horizontal` can't add {} and {}", a, b);
            }
            sum + next
        });
        cum_fold_exprs(lit(0).cast(total), add, &exprs, false, None, false)
    }
);
