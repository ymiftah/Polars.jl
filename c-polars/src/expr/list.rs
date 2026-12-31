use super::*;

expr_fn!(polars_expr_list_lengths(a: Expr) => a.list().len());
expr_fn!(polars_expr_list_max(a: Expr) => a.list().max());
expr_fn!(polars_expr_list_min(a: Expr) => a.list().min());
expr_fn!(polars_expr_list_arg_max(a: Expr) => a.list().arg_max());
expr_fn!(polars_expr_list_arg_min(a: Expr) => a.list().arg_min());
expr_fn!(polars_expr_list_sum(a: Expr) => a.list().sum());
expr_fn!(polars_expr_list_mean(a: Expr) => a.list().mean());
expr_fn!(polars_expr_list_reverse(a: Expr) => a.list().eval(element().reverse()));

expr_fn!(polars_expr_list_unique(a: Expr) => a.list().eval(element().unique()));

expr_fn!(polars_expr_list_unique_stable(a: Expr) => a.list().eval(element().unique_stable()));

// `n_unique`/`any`/`all` have no native `ListNameSpace` method (unlike `reverse`/`unique` above)
// -- built the same way python-polars itself builds them, as a per-list `agg` of the plain
// (non-list) `Expr` reducer. `agg` (not `eval`, unlike `reverse`/`unique` above) is required
// specifically because these reduce each list to one scalar: `eval` always re-wraps its result
// in a length-1 list per row, while `agg` unwraps it back down to a flat scalar column.
expr_fn!(polars_expr_list_n_unique(a: Expr) => a.list().agg(element().n_unique()));

expr_fn!(polars_expr_list_any(a: Expr, ignore_nulls: bool) => {
    a.list().agg(element().any(ignore_nulls))
});

expr_fn!(polars_expr_list_all(a: Expr, ignore_nulls: bool) => {
    a.list().agg(element().all(ignore_nulls))
});

expr_fn!(polars_expr_list_first(a: Expr) => a.list().first());
expr_fn!(polars_expr_list_last(a: Expr) => a.list().last());
expr_fn!(polars_expr_list_median(a: Expr) => a.list().median());
expr_fn!(polars_expr_list_drop_nulls(a: Expr) => a.list().drop_nulls());

expr_fn!(
    /// `Lists.eval`: runs `evaluation` once per row, with `element()` bound to that row's list values
    /// -- the same primitive the crate already uses internally for `reverse`/`unique`/`unique_stable`
    /// above, exposed directly. This is the multiplier for the "most of the list namespace is
    /// missing" finding (`plans/parity/batch-9-lists-structs.md`): `all`/`any` have no dedicated
    /// `ListNameSpace` method in this polars version at all and are *only* reachable this way
    /// (`eval(element().all(ignore_nulls))`), and `n_unique`/`filter` compose the same way.
    polars_expr_list_eval(a: Expr, evaluation: Expr) => a.list().eval(evaluation)
);

expr_fn!(
    /// `Lists.agg`: like `eval`, but the per-row expression is expected to reduce to a single scalar
    /// (`EvalVariant::ListAgg` instead of `::List`) -- needed for e.g. `n_unique` per row, which
    /// `eval` alone cannot express (it stays list-shaped).
    polars_expr_list_agg(a: Expr, evaluation: Expr) => a.list().agg(evaluation)
);

expr_fn!(polars_expr_list_sort(a: Expr, descending: bool, nulls_last: bool) => {
    a.list().sort(SortOptions {
        descending,
        nulls_last,
        ..Default::default()
    })
});

expr_fn!(polars_expr_list_get(a: Expr, index: Expr, null_on_oob: bool) => {
    a.list().get(index, null_on_oob)
});

expr_fn!(polars_expr_list_head(a: Expr, b: Expr) => a.list().head(b));
expr_fn!(polars_expr_list_tail(a: Expr, b: Expr) => a.list().tail(b));
expr_fn!(polars_expr_list_shift(a: Expr, b: Expr) => a.list().shift(b));
expr_fn!(polars_expr_list_count_matches(a: Expr, b: Expr) => a.list().count_matches(b));
expr_fn!(polars_expr_list_union(a: Expr, b: Expr) => a.list().union(b));
expr_fn!(polars_expr_list_set_difference(a: Expr, b: Expr) => a.list().set_difference(b));
expr_fn!(polars_expr_list_set_intersection(a: Expr, b: Expr) => a.list().set_intersection(b));
expr_fn!(polars_expr_list_set_symmetric_difference(a: Expr, b: Expr) => a.list().set_symmetric_difference(b));

expr_fn!(polars_expr_list_std(a: Expr, ddof: u8) => a.list().std(ddof));

expr_fn!(polars_expr_list_var(a: Expr, ddof: u8) => a.list().var(ddof));

expr_fn!(polars_expr_list_join(a: Expr, separator: Expr, ignore_nulls: bool) => {
    a.list().join(separator, ignore_nulls)
});

expr_fn!(polars_expr_list_slice(a: Expr, offset: Expr, length: Expr) => {
    a.list().slice(offset, length)
});

expr_fn!(polars_expr_list_gather(a: Expr, index: Expr, null_on_oob: bool) => {
    a.list().gather(index, null_on_oob)
});

expr_fn!(polars_expr_list_gather_every(a: Expr, n: Expr, offset: Expr) => {
    a.list().gather_every(n, offset)
});

expr_fn!(polars_expr_list_diff(a: Expr, n: i64, null_behavior: polars_null_behavior_t) => {
    a.list().diff(n, null_behavior.to_null_behavior())
});

expr_fn!(polars_expr_list_sample_n(
    a: Expr,
    n: Expr,
    with_replacement: bool,
    shuffle: bool,
    seed: *const u64,
) => {
    let seed = seed.as_ref().copied();
    a.list().sample_n(n, with_replacement, Some(shuffle), seed)
});

expr_fn!(polars_expr_list_sample_fraction(
    a: Expr,
    fraction: Expr,
    with_replacement: bool,
    shuffle: bool,
    seed: *const u64,
) => {
    let seed = seed.as_ref().copied();
    a.list()
        .sample_fraction(fraction, with_replacement, Some(shuffle), seed)
});

expr_fn!(polars_expr_list_to_array(a: Expr, width: usize) => a.list().to_array(width));

try_expr_fn!(
    /// Converts a `List` column to a `Struct` column, one field per list position, named `names[i]`.
    /// `names.len()` fixes the field count (and so the schema) -- a row whose list is shorter gets
    /// `null` for the missing trailing fields; longer is a runtime error (upstream's own behavior).
    polars_expr_list_to_struct(
        a: Expr,
        names: *const *const u8,
        lens: *const usize,
        num_names: usize,
    ) => {
        let names: Arc<[PlSmallStr]> = read_names(names, lens, num_names)?.into();
        a.list().to_struct(names)
    }
);

expr_fn!(polars_expr_list_contains(a: Expr, other: Expr, nulls_equal: bool) => {
    trimmed_lists(a).list().contains(other, nulls_equal)
});
