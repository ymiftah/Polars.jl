use std::ffi::c_void;
use std::io::Write;
use std::sync::Arc;

use polars::prelude::*;
use polars_core::query_result::QueryResult;
use polars_core::utils::polars_arrow as arrow;
use polars_core::utils::polars_arrow::ffi::ArrowSchema;
use polars_plan::dsl::functions::int_range;
use polars_plan::plans::{HintIR, Sorted};

use crate::ffi_util::*;
use crate::types::*;
use crate::{guard_error, polars_error_t, Failed};

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_destroy(df: *mut polars_lazy_frame_t) {
    Opaque::destroy(df);
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_clone(
    df: *mut polars_lazy_frame_t,
) -> *mut polars_lazy_frame_t {
    make_lazy_frame((*df).inner.clone())
}

lazy_frame_fn!(
    /// `descending` and `nulls_last` have a value for each of the `exprs`.
    polars_lazy_frame_sort_nulls_last(
        df,
        exprs: *const *const polars_expr_t,
        nexprs: usize,
        descending: *const bool,
        nulls_last: *const bool,
        maintain_order: bool,
    ) => {
        let (descending, nulls_last) = (read_bool_mask(descending, nexprs), read_bool_mask(nulls_last, nexprs));
        let options = sort_options(descending, nulls_last, maintain_order);
        df.sort_by_exprs(read_exprs(exprs, nexprs), options)
    }
);

/// The columns of all frames side by side. With `strict`, they need the same number of rows, otherwise the shorter
/// ones are filled up with nulls.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_concat_horizontal(
    lfs: *const *mut polars_lazy_frame_t,
    n: usize,
    strict: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let frames: Vec<LazyFrame> = (0..n).map(|i| (**lfs.add(i)).inner.clone()).collect();
        let options = HConcatOptions {
            strict,
            ..Default::default()
        };
        *out = make_lazy_frame(concat_lf_horizontal(&frames, options)?);
        Ok(())
    })
}

/// `how` selects the concat mode.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_concat(
    lfs: *const *mut polars_lazy_frame_t,
    n: usize,
    how: polars_concat_how_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let frames: Vec<LazyFrame> = (0..n).map(|i| (**lfs.add(i)).inner.clone()).collect();

        let df = match how {
            polars_concat_how_t::PolarsConcatHowHorizontal => {
                concat_lf_horizontal(&frames, HConcatOptions::default())?
            }
            polars_concat_how_t::PolarsConcatHowVertical => concat(&frames, UnionArgs::default())?,
            polars_concat_how_t::PolarsConcatHowVerticalRelaxed => concat(
                &frames,
                UnionArgs {
                    to_supertypes: true,
                    ..Default::default()
                },
            )?,
            polars_concat_how_t::PolarsConcatHowDiagonal => concat(
                &frames,
                UnionArgs {
                    diagonal: true,
                    ..Default::default()
                },
            )?,
            polars_concat_how_t::PolarsConcatHowDiagonalRelaxed => concat(
                &frames,
                UnionArgs {
                    diagonal: true,
                    to_supertypes: true,
                    ..Default::default()
                },
            )?,
        };
        *out = make_lazy_frame(df);

        Ok(())
    })
}

lazy_frame_fn!(polars_lazy_frame_with_columns(
    df,
    exprs: *const *const polars_expr_t,
    nexprs: usize,
) => {
    let exprs = read_exprs(exprs, nexprs);
    df.with_columns(&exprs)
});

lazy_frame_fn!(polars_lazy_frame_select(df, exprs: *const *const polars_expr_t, nexprs: usize) => {
    let exprs = read_exprs(exprs, nexprs);
    df.select(&exprs)
});

// We clone the expr; `LazyFrame::filter` takes it by value but the caller retains ownership of
// the `polars_expr_t` handle (destroyed separately via `polars_expr_destroy`).
lazy_frame_fn!(polars_lazy_frame_filter(df, expr: Expr) => df.filter(expr));

lazy_frame_fn!(
    /// Fills every `null` value across all columns of `df` with `fill_value` (an expression, typically
    /// a `lit`). Distinct from `polars_expr_fill_null` (per-expression, inside `select`/`with_columns`).
    polars_lazy_frame_fill_null(df, fill_value: Expr) => df.fill_null(fill_value)
);

lazy_frame_fn!(polars_lazy_frame_slice(df, offset: i64, len: usize) => {
    let dropped = offset.min(0).unsigned_abs().saturating_sub(len as u64).min(i64::MAX as u64) as i64;
    if offset == 0 {
        first_rows(df, len)
    } else if dropped == 0 || len == 0 {
        df.slice(rows(offset, len))
    } else {
        // A slice that both begins and ends at a distance from the end. The streaming engine of
        // polars 0.55, and with it every sink, may add rows after it (tested in `sort.jl`). Only the start is safe there,
        // so take everything from it on, then drop the last rows.
        let height = polars::prelude::len().cast(DataType::Int64);
        let row = int_range(lit(0i64), height.clone(), 1, DataType::Int64);
        df.slice(rows(offset, usize::MAX)).filter(row.lt(height - lit(dropped)))
    }
});

lazy_frame_fn!(polars_lazy_frame_head(df, n: usize) => first_rows(df, n));

fn first_rows(df: LazyFrame, n: usize) -> LazyFrame {
    // No frame has more rows. After a sort, the streaming engine would allocate room for all `n`.
    if n >= IdxSize::MAX as usize {
        return df;
    }
    df.limit(row_count(n))
}

lazy_frame_fn!(
    /// The `k` rows with the largest values of `exprs`. polars puts nulls last here, whatever the options say.
    polars_lazy_frame_top_k(
        df,
        k: usize,
        exprs: *const *const polars_expr_t,
        nexprs: usize,
        descending: *const bool,
        maintain_order: bool,
    ) => {
        let options = sort_options(read_bool_mask(descending, nexprs), vec![true; nexprs], maintain_order);
        df.top_k(row_count(k), read_exprs(exprs, nexprs), options)
    }
);

lazy_frame_fn!(
    /// The `k` rows with the smallest values of `exprs`, see [`polars_lazy_frame_top_k`].
    polars_lazy_frame_bottom_k(
        df,
        k: usize,
        exprs: *const *const polars_expr_t,
        nexprs: usize,
        descending: *const bool,
        maintain_order: bool,
    ) => {
        let options = sort_options(read_bool_mask(descending, nexprs), vec![true; nexprs], maintain_order);
        df.bottom_k(row_count(k), read_exprs(exprs, nexprs), options)
    }
);

/// What `op` gives for a frame that may have no columns. Its number of rows would be lost, and so would the one
/// row of a reduction: another column keeps them, as in Python. polars leaves it out when it runs the query.
fn keeping_height(df: LazyFrame, op: impl FnOnce(LazyFrame) -> LazyFrame) -> LazyFrame {
    const HEIGHT: &str = "__POLARS_INTERNAL_HEIGHT_COLUMN";
    op(df.with_column(lit(0).alias(HEIGHT))).drop(by_name([HEIGHT], true, false))
}

lazy_frame_fn!(
    /// Reductions of a whole frame, and the like.
    polars_lazy_frame_sum(df) => keeping_height(df, LazyFrame::sum)
);

lazy_frame_fn!(polars_lazy_frame_mean(df) => keeping_height(df, LazyFrame::mean));

lazy_frame_fn!(polars_lazy_frame_min(df) => keeping_height(df, LazyFrame::min));

lazy_frame_fn!(polars_lazy_frame_max(df) => keeping_height(df, LazyFrame::max));

lazy_frame_fn!(polars_lazy_frame_median(df) => keeping_height(df, LazyFrame::median));

lazy_frame_fn!(polars_lazy_frame_std(df, ddof: u8) => keeping_height(df, |df| df.std(ddof)));

lazy_frame_fn!(polars_lazy_frame_var(df, ddof: u8) => keeping_height(df, |df| df.var(ddof)));

lazy_frame_fn!(polars_lazy_frame_quantile(df, quantile: Expr, method: polars_quantile_method_t) => {
    keeping_height(df, |df| df.quantile(quantile, method.to_quantile_method()))
});

lazy_frame_fn!(polars_lazy_frame_reverse(df) => keeping_height(df, LazyFrame::reverse));

lazy_frame_fn!(polars_lazy_frame_null_count(df) => keeping_height(df, LazyFrame::null_count));

lazy_frame_fn!(polars_lazy_frame_count(df) => keeping_height(df, LazyFrame::count));

lazy_frame_fn!(polars_lazy_frame_cache(df) => df.cache());

lazy_frame_fn!(polars_lazy_frame_fill_nan(df, value: Expr) => df.fill_nan(value));

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_explain(
    df: *mut polars_lazy_frame_t,
    optimized: bool,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    guard_error(|| {
        let df = (*df).inner.clone();
        let text = df.explain(optimized)?;
        let mut w = UserIOCallback(callback, user);
        write!(w, "{text}")?;
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_collect(
    df: *mut polars_lazy_frame_t,
    engine: polars_engine_t,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        // An error may be here before the sink's own tasks are done. Don't let them go on.
        let _stop = (*df).sink.as_ref().map(|sink| sink.stop_on_drop());
        let df = (*df).inner.clone();
        let result = df.collect_with_engine(engine.into())?;
        let df = match result {
            QueryResult::Single(df) => df,
            QueryResult::Multiple(_) => {
                return Err("query produced multiple frames; expected a single result".into())
            }
        };
        *out = make_dataframe(df);
        Ok(())
    })
}

/// A copy of `lf` to call upstream's `collect_schema` on.
///
/// Upstream holds a lock meanwhile that all clones of a frame share. Finding the schema can call a Julia
/// function, to learn what it returns. If that lets another task run, the task may ask for the schema of
/// the same frame, and would then block the thread that the function needs.
pub(crate) fn with_own_lock(lf: &LazyFrame) -> LazyFrame {
    LazyFrame::from_logical_plan(lf.logical_plan.clone(), lf.get_current_optimizations())
}

/// Resolves the lazy frame's schema (without collecting it) and returns it as an ArrowSchema
/// according to the Arrow C Data interface, wrapping the columns in a struct field the same way
/// `polars_dataframe_schema` does. Unlike that function, this one is fallible (schema resolution
/// can fail on an unresolved lazy plan) and so returns via out-param + `polars_error_t` rather
/// than by value.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_collect_schema(
    df: *mut polars_lazy_frame_t,
    out: *mut ArrowSchema,
) -> *const polars_error_t {
    guard_error(|| {
        let schema = with_own_lock(&(*df).inner).collect_schema()?;
        let arrow_schema = schema.to_arrow(CompatLevel::newest());
        let structfield = arrow::datatypes::Field::new(
            "polars.dataframe".into(),
            arrow::datatypes::ArrowDataType::Struct(arrow_schema.iter_values().cloned().collect()),
            false,
        );
        // `out` points at caller-allocated but *uninitialized* memory (the Julia side passes
        // `Ref{ArrowSchema}()`, never an already-initialized schema) -- `*out = ...` would first run
        // `ArrowSchema`'s `Drop` impl (it has a `release` callback) on whatever garbage bytes are
        // already there before overwriting them, which is UB: on one allocator's leftover
        // garbage that's a harmless no-op, on another's it's a segfault deep in the drop glue.
        // `write` (aka `std::ptr::write`) stores the value without touching/dropping the
        // destination first, which is the correct way to populate caller-allocated-but-not-yet-
        // initialized memory.
        out.write(export_field(structfield));
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_unique(
    lf: *mut polars_lazy_frame_t,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    keep: polars_unique_keep_t,
    maintain_order: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let names = read_names(names, lens, n)?;
        let subset = selector_by_name_opt(names, true);
        let lf = (*lf).inner.clone();
        let result = if maintain_order {
            lf.unique_stable(subset, keep.to_keep_strategy())
        } else {
            lf.unique(subset, keep.to_keep_strategy())
        };
        *out = make_lazy_frame(result);
        Ok(())
    })
}

/// As `polars_lazy_frame_unique`, but for expressions, which can be selectors.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_unique_by_exprs(
    lf: *mut polars_lazy_frame_t,
    exprs: *const *const polars_expr_t,
    n: usize,
    keep: polars_unique_keep_t,
    maintain_order: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let subset = Some(read_exprs(exprs, n));
        let lf = (*lf).inner.clone();
        *out = make_lazy_frame(if maintain_order {
            lf.unique_stable_generic(subset, keep.to_keep_strategy())
        } else {
            lf.unique_generic(subset, keep.to_keep_strategy())
        });
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_drop(
    lf: *mut polars_lazy_frame_t,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    strict: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let names = read_names(names, lens, n)?;
        let result = (*lf).inner.clone().drop(selector_by_name(names, strict));
        *out = make_lazy_frame(result);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_rename(
    lf: *mut polars_lazy_frame_t,
    existing: *const *const u8,
    existing_lens: *const usize,
    new: *const *const u8,
    new_lens: *const usize,
    n: usize,
    strict: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let existing = read_names(existing, existing_lens, n)?;
        let new = read_names(new, new_lens, n)?;
        let result = (*lf).inner.clone().rename(existing, new, strict);
        *out = make_lazy_frame(result);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_drop_nulls(
    lf: *mut polars_lazy_frame_t,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let names = read_names(names, lens, n)?;
        let subset = selector_by_name_opt(names, true);
        let result = (*lf).inner.clone().drop_nulls(subset);
        *out = make_lazy_frame(result);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_drop_nans(
    lf: *mut polars_lazy_frame_t,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let names = read_names(names, lens, n)?;
        let subset = selector_by_name_opt(names, true);
        let result = (*lf).inner.clone().drop_nans(subset);
        *out = make_lazy_frame(result);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_with_row_index(
    lf: *mut polars_lazy_frame_t,
    name: *const u8,
    name_len: usize,
    offset: i64,
    has_offset: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let name = PlSmallStr::from_str(read_str(name, name_len)?);
        let offset = if has_offset {
            match IdxSize::try_from(offset) {
                Ok(o) => Some(o),
                Err(_) => {
                    return Err(format!(
                        "row index offset must be between 0 and {}, got {offset}",
                        IdxSize::MAX
                    )
                    .into())
                }
            }
        } else {
            None
        };
        let result = (*lf).inner.clone().with_row_index(name, offset);
        *out = make_lazy_frame(result);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_explode(
    lf: *mut polars_lazy_frame_t,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    // `empty_as_null`: exploding an empty list produces one `null` row rather than disappearing
    // (row-count-preserving) when true. `keep_nulls`: exploding a `null` list entry produces one
    // `null` row rather than disappearing too, when true. Upstream's own default is `true`/`true`,
    // which the Julia side mirrors as its keyword default.
    empty_as_null: bool,
    keep_nulls: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let names = read_names(names, lens, n)?;
        let result = (*lf).inner.clone().explode(
            selector_by_name(names, true),
            ExplodeOptions {
                empty_as_null,
                keep_nulls,
            },
        );
        *out = make_lazy_frame(result);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_unpivot(
    lf: *mut polars_lazy_frame_t,
    index_names: *const *const u8,
    index_lens: *const usize,
    n_index: usize,
    on_names: *const *const u8,
    on_lens: *const usize,
    n_on: usize,
    variable_name: *const u8,
    variable_name_len: usize,
    value_name: *const u8,
    value_name_len: usize,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let index_names = read_names(index_names, index_lens, n_index)?;
        let on_names = read_names(on_names, on_lens, n_on)?;
        let variable_name = read_opt_str(variable_name, variable_name_len)?;
        let value_name = read_opt_str(value_name, value_name_len)?;

        let args = UnpivotArgsDSL {
            on: selector_by_name_opt(on_names, true),
            index: selector_by_name(index_names, true),
            variable_name,
            value_name,
        };
        let result = (*lf).inner.clone().unpivot(args);
        *out = make_lazy_frame(result);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_unnest(
    lf: *mut polars_lazy_frame_t,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    separator: *const u8,
    separator_len: usize,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let names = read_names(names, lens, n)?;
        let separator = read_opt_str(separator, separator_len)?;
        // `LazyFrame::unnest` is infallible (`-> Self`) -- the strict-by-name selector below still
        // surfaces a nonexistent-column or non-struct-dtype error, just deferred until `collect`
        // resolves the schema (see the `guard_error`-wrapped collect path).
        let result = (*lf)
            .inner
            .clone()
            .unnest(selector_by_name(names, true), separator);
        *out = make_lazy_frame(result);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_pivot(
    lf: *mut polars_lazy_frame_t,
    on_names: *const *const u8,
    on_lens: *const usize,
    n_on: usize,
    on_columns: *mut polars_dataframe_t,
    index_names: *const *const u8,
    index_lens: *const usize,
    n_index: usize,
    values_names: *const *const u8,
    values_lens: *const usize,
    n_values: usize,
    agg: *const polars_expr_t,
    maintain_order: bool,
    separator: *const u8,
    separator_len: usize,
    column_naming: polars_pivot_column_naming_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let on_names = read_names(on_names, on_lens, n_on)?;
        let index_names = read_names(index_names, index_lens, n_index)?;
        let values_names = read_names(values_names, values_lens, n_values)?;
        let separator = PlSmallStr::from_str(read_str(separator, separator_len)?);

        let on_columns = Arc::new((*on_columns).inner.clone());
        let agg = (*agg).inner.clone();
        let lf = (*lf).inner.clone();

        let result = lf.pivot(
            selector_by_name(on_names, true),
            on_columns,
            selector_by_name(index_names, true),
            selector_by_name(values_names, true),
            agg,
            maintain_order,
            separator,
            column_naming.to_pivot_column_naming(),
        );
        *out = make_lazy_frame(result);
        Ok(())
    })
}

lazy_frame_fn!(polars_lazy_frame_tail(df, n: usize) => {
    df.tail(row_count(n))
});

/// The plan as a tree, in the text that [`polars_lazy_frame_explain`] writes.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_explain_tree(
    df: *mut polars_lazy_frame_t,
    optimized: bool,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    guard_error(|| {
        let df = (*df).inner.clone();
        let text = if optimized {
            df.describe_optimized_plan_tree()?
        } else {
            df.describe_plan_tree()?
        };
        UserIOCallback(callback, user).write_all(text.as_bytes())?;
        Ok(())
    })
}

/// The optimized plan that [`polars_lazy_frame_collect_all`] runs for the `n` `frames`.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_explain_all(
    frames: *const *mut polars_lazy_frame_t,
    n: usize,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    guard_error(|| {
        let text = all_frames(frames, n)?.inner.explain(true)?;
        UserIOCallback(callback, user).write_all(text.as_bytes())?;
        Ok(())
    })
}

/// The optimizations of `df`, as a bit for each one: see [`polars_lazy_frame_set_optimizations`].
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_optimizations(df: *mut polars_lazy_frame_t) -> u32 {
    let flags = (*df).inner.get_current_optimizations();
    OPTIMIZATIONS
        .iter()
        .enumerate()
        .filter(|(_, flag)| flags.contains(**flag))
        .map(|(i, _)| 1 << i)
        .sum()
}

/// What can be turned off, in the order of the bits.
const OPTIMIZATIONS: [OptFlags; 13] = [
    OptFlags::PREDICATE_PUSHDOWN,
    OptFlags::PROJECTION_PUSHDOWN,
    OptFlags::SIMPLIFY_EXPR,
    OptFlags::SLICE_PUSHDOWN,
    OptFlags::COMM_SUBPLAN_ELIM,
    OptFlags::COMM_SUBEXPR_ELIM,
    OptFlags::CLUSTER_WITH_COLUMNS,
    OptFlags::CHECK_ORDER_OBSERVE,
    OptFlags::FAST_PROJECTION,
    OptFlags::SORT_COLLAPSE,
    OptFlags::PARTITION_HIVE,
    OptFlags::JOIN_ORDER,
    OptFlags::ROW_ESTIMATE,
];

lazy_frame_fn!(
    /// Turns each of these optimizations on or off, by its bit from the lowest: predicate pushdown, projection pushdown,
    /// simplify expression, slice pushdown, common subplan elimination, common subexpression elimination, cluster with
    /// columns, check order observe, fast projection, sort collapse, pre-partition hive, join order, row estimate.
    polars_lazy_frame_set_optimizations(df, on: u32) => {
        let mut flags = df.get_current_optimizations();
        for (i, flag) in OPTIMIZATIONS.iter().enumerate() {
            flags.set(*flag, on & (1 << i) != 0);
        }
        df.with_optimizations(flags)
    }
);

/// What `match_to_schema` does for a column, as a sum of these.
const INSERT_MISSING: u8 = 1;
const INSERT_MISSING_FIELDS: u8 = 2;
const IGNORE_EXTRA_FIELDS: u8 = 4;
const UPCAST_INTEGERS: u8 = 8;
const UPCAST_FLOATS: u8 = 16;

/// Makes the columns of `df` those of `schema`, a frame whose rows don't matter. `options` and `defaults` have a value for
/// each of its columns: whether to insert nulls if it is missing (1), for missing fields of structs (2), whether to ignore extra
/// fields (4), and whether integers (8) and floats (16) may become larger ones. A column with a `default` that isn't null gets this
/// expression if it is missing.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_match_to_schema(
    df: *mut polars_lazy_frame_t,
    schema: *const polars_dataframe_t,
    options: *const u8,
    defaults: *const *const polars_expr_t,
    ignore_extra_columns: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let schema = (*schema).inner.schema().clone();
        let policy = |on: bool| {
            if on {
                MissingColumnsPolicy::Insert
            } else {
                MissingColumnsPolicy::Raise
            }
        };
        let extra = |on: bool| {
            if on {
                ExtraColumnsPolicy::Ignore
            } else {
                ExtraColumnsPolicy::Raise
            }
        };
        let cast = |on: bool| {
            if on {
                UpcastOrForbid::Upcast
            } else {
                UpcastOrForbid::Forbid
            }
        };
        let per_column = (0..schema.len()).map(|i| {
            let (options, default) = (*options.add(i), *defaults.add(i));
            let has = |option| options & option != 0;
            MatchToSchemaPerColumn {
                missing_columns: match default.as_ref() {
                    Some(default) => MissingColumnsPolicyOrExpr::InsertWith(default.inner.clone()),
                    None if has(INSERT_MISSING) => MissingColumnsPolicyOrExpr::Insert,
                    None => MissingColumnsPolicyOrExpr::Raise,
                },
                missing_struct_fields: policy(has(INSERT_MISSING_FIELDS)),
                extra_struct_fields: extra(has(IGNORE_EXTRA_FIELDS)),
                integer_cast: cast(has(UPCAST_INTEGERS)),
                float_cast: cast(has(UPCAST_FLOATS)),
            }
        });
        let per_column: Arc<[_]> = per_column.collect();
        *out = make_lazy_frame((*df).inner.clone().match_to_schema(
            schema,
            per_column,
            extra(ignore_extra_columns),
        ));
        Ok(())
    })
}

/// One plan that runs all the `frames`, so that what they have in common is computed once.
pub(crate) unsafe fn all_frames(
    frames: *const *mut polars_lazy_frame_t,
    n: usize,
) -> PolarsResult<polars_lazy_frame_t> {
    let frames = if n == 0 {
        &[]
    } else {
        std::slice::from_raw_parts(frames, n)
    };
    polars_ensure!(
        frames.iter().all(|frame| (**frame).sink.is_none()),
        InvalidOperation: "a query that writes to a file can't be one of several to collect"
    );
    let flags = match frames.first() {
        Some(frame) => (**frame).inner.get_current_optimizations(),
        None => OptFlags::default(),
    };
    let inputs = frames
        .iter()
        .map(|frame| (**frame).inner.logical_plan.clone())
        .collect();
    Ok(polars_lazy_frame_t {
        inner: LazyFrame::from_logical_plan(DslPlan::SinkMultiple { inputs }, flags),
        sink: None,
    })
}

/// Runs `all`, which [`all_frames`] made of `n` frames. `out` receives an array of `n` frames, to be freed
/// like that of [`polars_dataframe_partition_by`].
pub(crate) unsafe fn collect_all(
    all: &polars_lazy_frame_t,
    n: usize,
    engine: polars_engine_t,
    out: *mut *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let frames = if n == 0 {
            Vec::new()
        } else {
            match all.inner.clone().collect_with_engine(engine.into())? {
                QueryResult::Multiple(frames) => frames,
                QueryResult::Single(_) => return Err("expected a result for each query".into()),
            }
        };
        if frames.len() != n {
            return Err(format!("expected {n} results, got {}", frames.len()).into());
        }
        let handles: Box<[_]> = frames.into_iter().map(make_dataframe).collect();
        *out = Box::into_raw(handles).cast();
        Ok(())
    })
}

/// Collects the `n` `frames` at once, so that what they have in common is computed once. `out` receives an
/// array of `n` frames. Each is the caller's, and the array itself is freed by
/// [`polars_dataframe_array_free`].
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_collect_all(
    frames: *const *mut polars_lazy_frame_t,
    n: usize,
    engine: polars_engine_t,
    out: *mut *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let all = all_frames(frames, n)?;
        Failed::check(collect_all(&all, n, engine, out))
    })
}

/// Tells polars that the frame is sorted by each of the `names` columns, without checking it.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_set_sorted(
    df: *mut polars_lazy_frame_t,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    descending: bool,
    nulls_last: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let sorted: Vec<_> = read_names(names, lens, n)?
            .into_iter()
            .map(|column| Sorted {
                column,
                descending: Some(descending),
                nulls_last: Some(nulls_last),
            })
            .collect();
        let hinted = (*df).inner.clone().hint(HintIR::Sorted(sorted.into()))?;
        *out = make_lazy_frame(hinted);
        Ok(())
    })
}
