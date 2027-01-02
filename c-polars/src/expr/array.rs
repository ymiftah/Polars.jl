use super::*;

// `.arr`, for columns of the dtype `Array`. The ones that Rust hasn't got are made as py-polars does.
expr_fn!(polars_expr_arr_len(a: Expr) => a.arr().len());
expr_fn!(polars_expr_arr_max(a: Expr) => a.arr().max());
expr_fn!(polars_expr_arr_min(a: Expr) => a.arr().min());
expr_fn!(polars_expr_arr_sum(a: Expr) => a.arr().sum());
expr_fn!(polars_expr_arr_mean(a: Expr) => a.arr().mean());
expr_fn!(polars_expr_arr_median(a: Expr) => a.arr().median());
expr_fn!(polars_expr_arr_std(a: Expr, ddof: u8) => a.arr().std(ddof));
expr_fn!(polars_expr_arr_var(a: Expr, ddof: u8) => a.arr().var(ddof));
expr_fn!(polars_expr_arr_arg_max(a: Expr) => a.arr().arg_max());
expr_fn!(polars_expr_arr_arg_min(a: Expr) => a.arr().arg_min());
expr_fn!(polars_expr_arr_to_list(a: Expr) => a.arr().to_list());
expr_fn!(polars_expr_arr_first(a: Expr) => a.arr().get(lit(0), true));
expr_fn!(polars_expr_arr_last(a: Expr) => a.arr().get(lit(-1), true));
expr_fn!(polars_expr_arr_reverse(a: Expr) => a.arr().eval(element().reverse(), false));
expr_fn!(polars_expr_arr_unique(a: Expr) => a.arr().eval(element().unique(), true));
expr_fn!(polars_expr_arr_unique_stable(a: Expr) => a.arr().eval(element().unique_stable(), true));
expr_fn!(polars_expr_arr_n_unique(a: Expr) => a.arr().agg(element().n_unique()));
expr_fn!(polars_expr_arr_any(a: Expr, ignore_nulls: bool) => {
    a.arr().agg(element().any(ignore_nulls))
});
expr_fn!(polars_expr_arr_all(a: Expr, ignore_nulls: bool) => {
    a.arr().agg(element().all(ignore_nulls))
});
expr_fn!(polars_expr_arr_sort(a: Expr, descending: bool, nulls_last: bool) => {
    a.arr().sort(SortOptions {
        descending,
        nulls_last,
        ..Default::default()
    })
});
expr_fn!(polars_expr_arr_get(a: Expr, index: Expr, null_on_oob: bool) => {
    a.arr().get(index, null_on_oob)
});
expr_fn!(polars_expr_arr_shift(a: Expr, n: Expr) => a.arr().shift(n));
expr_fn!(polars_expr_arr_join(a: Expr, separator: Expr, ignore_nulls: bool) => {
    a.arr().join(separator, ignore_nulls)
});
expr_fn!(polars_expr_arr_contains(a: Expr, other: Expr, nulls_equal: bool) => {
    a.arr().contains(other, nulls_equal)
});
expr_fn!(polars_expr_arr_count_matches(a: Expr, element: Expr) => a.arr().count_matches(element));
expr_fn!(
    /// The result has the same number of values for each row, or, `as_list`, a list of them.
    polars_expr_arr_eval(a: Expr, evaluation: Expr, as_list: bool) => {
        a.arr().eval(evaluation, as_list)
    }
);
expr_fn!(polars_expr_arr_agg(a: Expr, evaluation: Expr) => a.arr().agg(evaluation));
try_expr_fn!(
    /// With `as_array`, `offset` and `length` have to be literals.
    polars_expr_arr_slice(a: Expr, offset: Expr, length: Expr, as_array: bool) => {
        a.arr().slice(offset, length, as_array)?
    }
);
try_expr_fn!(
    /// Without names (`num_names` 0), the fields are `field_0`, `field_1`, ...
    polars_expr_arr_to_struct(
        a: Expr,
        names: *const *const u8,
        lens: *const usize,
        num_names: usize,
    ) => {
        let names = read_names(names, lens, num_names)?;
        let fields = a.arr().to_struct(None);
        if names.is_empty() {
            fields
        } else {
            fields.struct_().rename_fields(names)
        }
    }
);

expr_fn!(polars_expr_arr_dot(a: Expr, other: Expr) => a.arr().dot(other));
