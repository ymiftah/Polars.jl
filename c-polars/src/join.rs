use polars::prelude::*;

use crate::ffi_util::*;
use crate::types::*;
use crate::{guard_error, polars_error_t};

/// Merges two frames that are sorted by the columns `keys`. The result is sorted by them too.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_merge_sorted(
    a: *mut polars_lazy_frame_t,
    b: *mut polars_lazy_frame_t,
    keys: *const *const u8,
    lens: *const usize,
    n_keys: usize,
    maintain_order: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let keys = read_names(keys, lens, n_keys)?;
        let (a, b) = ((*a).inner.clone(), (*b).inner.clone());
        *out = make_lazy_frame(a.merge_sorted(b, keys, maintain_order)?);
        Ok(())
    })
}

#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_join(
    a: *mut polars_lazy_frame_t,
    b: *mut polars_lazy_frame_t,
    exprs_a: *const *const polars_expr_t,
    exprs_a_len: usize,
    exprs_b: *const *const polars_expr_t,
    exprs_b_len: usize,
    how: polars_join_type_t,
    suffix: *const u8,
    suffix_len: usize,
    coalesce: polars_join_coalesce_t,
    validate: polars_join_validation_t,
    nulls_equal: bool,
    maintain_order: polars_maintain_order_join_t,
    slice_offset: *const i64,
    slice_len: *const usize,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let exprs_a = read_exprs(exprs_a, exprs_a_len);
        let exprs_b = read_exprs(exprs_b, exprs_b_len);
        let suffix = read_opt_str(suffix, suffix_len)?;
        let slice = slice_offset
            .as_ref()
            .zip(slice_len.as_ref())
            .map(|(&offset, &len)| rows(offset, len));
        let args = JoinArgs {
            suffix,
            coalesce: coalesce.to_join_coalesce(),
            validation: validate.to_join_validation(),
            nulls_equal,
            maintain_order: maintain_order.to_maintain_order_join(),
            slice,
            ..JoinArgs::new(how.to_join_type())
        };
        let df = LazyFrame::join(
            (*a).inner.clone(),
            (*b).inner.clone(),
            exprs_a,
            exprs_b,
            args,
        )?;
        *out = make_lazy_frame(df);
        Ok(())
    })
}

/// At most one of `tolerance` (a duration string, for temporal keys), `tolerance_int` and `tolerance_float` (in the unit of the
/// keys) may be given; the others are null.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_join_asof_with_coalesce(
    a: *mut polars_lazy_frame_t,
    b: *mut polars_lazy_frame_t,
    on_a: *const polars_expr_t,
    on_b: *const polars_expr_t,
    by_a: *const *const u8,
    by_a_lens: *const usize,
    by_a_len: usize,
    by_b: *const *const u8,
    by_b_lens: *const usize,
    by_b_len: usize,
    strategy: polars_asof_strategy_t,
    tolerance: *const u8,
    tolerance_len: usize,
    tolerance_int: *const i64,
    tolerance_float: *const f64,
    allow_eq: bool,
    check_sortedness: bool,
    suffix: *const u8,
    suffix_len: usize,
    nulls_equal: bool,
    coalesce: polars_join_coalesce_t,
    maintain_order: polars_maintain_order_join_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let left_by = read_names(by_a, by_a_lens, by_a_len)?;
        let right_by = read_names(by_b, by_b_lens, by_b_len)?;
        let tolerance_str = read_opt_str(tolerance, tolerance_len)?;
        let tolerance = match (tolerance_int.as_ref(), tolerance_float.as_ref()) {
            (Some(int), _) => Some(Scalar::from(*int)),
            (None, Some(float)) => Some(Scalar::from(*float)),
            (None, None) => None,
        };
        let suffix = read_opt_str(suffix, suffix_len)?;

        let asof_options = AsOfOptions {
            strategy: strategy.to_asof_strategy(),
            tolerance,
            tolerance_str,
            left_by: if left_by.is_empty() {
                None
            } else {
                Some(left_by)
            },
            right_by: if right_by.is_empty() {
                None
            } else {
                Some(right_by)
            },
            allow_eq,
            check_sortedness,
        };

        let on_a = (*on_a).inner.clone();
        let on_b = (*on_b).inner.clone();
        let args = JoinArgs {
            suffix,
            nulls_equal,
            coalesce: coalesce.to_join_coalesce(),
            maintain_order: maintain_order.to_maintain_order_join(),
            ..JoinArgs::new(JoinType::AsOf(Box::new(asof_options)))
        };
        let df = LazyFrame::join(
            (*a).inner.clone(),
            (*b).inner.clone(),
            vec![on_a],
            vec![on_b],
            args,
        )?;
        *out = make_lazy_frame(df);
        Ok(())
    })
}

/// Joins `a` and `b` on the rows for which all of the `predicates` hold, which are evaluated on the columns
/// of both: those of `b` that `a` has too under their name with the suffix. `how` is for the rows without a match.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_join_where_with_type(
    a: *mut polars_lazy_frame_t,
    b: *mut polars_lazy_frame_t,
    predicates: *const *const polars_expr_t,
    n_predicates: usize,
    how: polars_join_type_t,
    suffix: *const u8,
    suffix_len: usize,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let predicates = read_exprs(predicates, n_predicates);
        let mut builder = (*a)
            .inner
            .clone()
            .join_builder()
            .with((*b).inner.clone())
            .how(how.to_join_type());
        if let Some(suffix) = read_opt_str(suffix, suffix_len)? {
            builder = builder.suffix(suffix);
        }
        *out = make_lazy_frame(builder.join_where(predicates));
        Ok(())
    })
}

/// The same with `coalesce: JoinSpecific`, the function that the released library has.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_join_asof_with_tolerance(
    a: *mut polars_lazy_frame_t,
    b: *mut polars_lazy_frame_t,
    on_a: *const polars_expr_t,
    on_b: *const polars_expr_t,
    by_a: *const *const u8,
    by_a_lens: *const usize,
    by_a_len: usize,
    by_b: *const *const u8,
    by_b_lens: *const usize,
    by_b_len: usize,
    strategy: polars_asof_strategy_t,
    tolerance: *const u8,
    tolerance_len: usize,
    tolerance_int: *const i64,
    tolerance_float: *const f64,
    allow_eq: bool,
    check_sortedness: bool,
    suffix: *const u8,
    suffix_len: usize,
    nulls_equal: bool,
    maintain_order: polars_maintain_order_join_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    polars_lazy_frame_join_asof_with_coalesce(
        a,
        b,
        on_a,
        on_b,
        by_a,
        by_a_lens,
        by_a_len,
        by_b,
        by_b_lens,
        by_b_len,
        strategy,
        tolerance,
        tolerance_len,
        tolerance_int,
        tolerance_float,
        allow_eq,
        check_sortedness,
        suffix,
        suffix_len,
        nulls_equal,
        polars_join_coalesce_t::PolarsJoinCoalesceJoinSpecific,
        maintain_order,
        out,
    )
}
