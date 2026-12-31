use polars::prelude::*;
use polars_plan::utils::expr_output_name;

use crate::ffi_util::*;
use crate::lazyframe::with_own_lock;
use crate::types::*;
use crate::{guard_error, polars_error_t};

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_group_by(
    df: *mut polars_lazy_frame_t,
    exprs: *const *const polars_expr_t,
    nexprs: usize,
    maintain_order: bool,
) -> *mut polars_lazy_group_by_t {
    let exprs = read_exprs(exprs, nexprs);
    let df = (*df).inner.clone();
    let gb = if maintain_order {
        df.group_by_stable(&exprs)
    } else {
        df.group_by(&exprs)
    };
    make_lazy_group_by(gb)
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_group_by_dynamic(
    df: *mut polars_lazy_frame_t,
    index_expr: *const polars_expr_t,
    group_by_exprs: *const *const polars_expr_t,
    n_group_by: usize,
    every: *const u8,
    every_len: usize,
    period: *const u8,
    period_len: usize,
    offset: *const u8,
    offset_len: usize,
    label: polars_label_t,
    include_boundaries: bool,
    closed_window: polars_closed_window_t,
    start_by: polars_start_by_t,
    out: *mut *mut polars_lazy_group_by_t,
) -> *const polars_error_t {
    guard_error(|| {
        let group_by = read_exprs(group_by_exprs, n_group_by);

        let every = read_duration(every, every_len)?;
        // Without a `period`, windows are as wide as their step.
        let period = if period_len == 0 {
            every
        } else {
            read_duration(period, period_len)?
        };
        let offset = read_duration(offset, offset_len)?;

        let index_col_name = expr_output_name(&(*index_expr).inner)?;

        let opts = DynamicGroupOptions {
            index_column: index_col_name,
            every,
            period,
            offset,
            label: label.to_label(),
            include_boundaries,
            closed_window: closed_window.to_closed_window(),
            start_by: start_by.to_start_by(),
        };

        let gb = with_own_lock(&(*df).inner).group_by_dynamic(
            (*index_expr).inner.clone(),
            &group_by,
            opts,
        );
        *out = make_lazy_group_by(gb);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_rolling(
    df: *mut polars_lazy_frame_t,
    index_expr: *const polars_expr_t,
    group_by_exprs: *const *const polars_expr_t,
    n_group_by: usize,
    period: *const u8,
    period_len: usize,
    offset: *const u8,
    offset_len: usize,
    closed_window: polars_closed_window_t,
    out: *mut *mut polars_lazy_group_by_t,
) -> *const polars_error_t {
    guard_error(|| {
        let group_by = read_exprs(group_by_exprs, n_group_by);

        let period = read_duration(period, period_len)?;
        let offset = read_duration(offset, offset_len)?;

        let index_col_name = expr_output_name(&(*index_expr).inner)?;

        let opts = RollingGroupOptions {
            index_column: index_col_name,
            period,
            offset,
            closed_window: closed_window.to_closed_window(),
        };

        let gb = with_own_lock(&(*df).inner).rolling((*index_expr).inner.clone(), &group_by, opts);
        *out = make_lazy_group_by(gb);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_group_by_destroy(gb: *const polars_lazy_group_by_t) {
    Opaque::destroy(gb.cast_mut());
}

/// Keeps the groups for which `predicate` is true, also after earlier ones.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_group_by_having(
    gb: *mut polars_lazy_group_by_t,
    predicate: *const polars_expr_t,
) -> *mut polars_lazy_group_by_t {
    make_lazy_group_by((*gb).inner.clone().having((*predicate).inner.clone()))
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_group_by_agg(
    gb: *mut polars_lazy_group_by_t,
    exprs: *const *const polars_expr_t,
    nexprs: usize,
) -> *mut polars_lazy_frame_t {
    let exprs = read_exprs(exprs, nexprs);
    make_lazy_frame((*gb).inner.clone().agg(&exprs))
}

/// Returns the first `n` rows of each group.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_group_by_head(
    gb: *mut polars_lazy_group_by_t,
    n: usize,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        *out = make_lazy_frame((*gb).inner.clone().head(Some(n)));
        Ok(())
    })
}

/// Returns the last `n` rows of each group.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_group_by_tail(
    gb: *mut polars_lazy_group_by_t,
    n: usize,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        *out = make_lazy_frame((*gb).inner.clone().tail(Some(n)));
        Ok(())
    })
}
