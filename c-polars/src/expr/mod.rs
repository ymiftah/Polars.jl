pub(crate) mod array;
pub(crate) mod binary;
pub(crate) mod cast;
pub(crate) mod categorical;
pub(crate) mod datetime;
pub(crate) mod functions;
pub(crate) mod list;
pub(crate) mod map;
pub(crate) mod meta;
pub(crate) mod operators;
pub(crate) mod ranges;
pub(crate) mod remainder;
pub(crate) mod rolling;
pub(crate) mod selectors;
pub(crate) mod statistics;
pub(crate) mod string;
pub(crate) mod structs;

use std::ffi::c_void;
use std::io::Write;
use std::sync::Arc;

use polars::prelude::*;
use polars_core::series::ops::NullBehavior;
use polars_defs::expr::{InterpolationMethod, RoundMode};
use polars_plan::dsl::functions::{arg_sort_by, datetime};
use polars_plan::dsl::DataTypeExpr;
use polars_plan::prelude::Literal;
use polars_plan::utils::expr_output_name;

use crate::ffi_util::*;
use crate::types::*;
use crate::value::polars_value_type_t;
use crate::{guard_error, polars_error_t};

pub(crate) fn make_expr(expr: Expr) -> *const polars_expr_t {
    polars_expr_t { inner: expr }.into_handle().cast_const()
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_destroy(expr: *const polars_expr_t) {
    Opaque::destroy(expr.cast_mut());
}

macro_rules! gen_literal_get {
    ($n:ident, $t:ident, $v:ident) => {
        expr_fn!($n(value: $v) => {
            Expr::Literal(LiteralValue::Scalar(Scalar::new(DataType::$t, value.into())))
        });
    };
}

gen_literal_get!(polars_expr_literal_bool, Boolean, bool);
gen_literal_get!(polars_expr_literal_i32, Int32, i32);
gen_literal_get!(polars_expr_literal_i64, Int64, i64);
gen_literal_get!(polars_expr_literal_u32, UInt32, u32);
gen_literal_get!(polars_expr_literal_u64, UInt64, u64);
gen_literal_get!(polars_expr_literal_f32, Float32, f32);

expr_fn!(
    /// An `Int128`, or a `UInt128` if it isn't `signed`, from its upper and lower half.
    polars_expr_literal_128_bits(high: u64, low: u64, signed: bool) => {
        let value = (u128::from(high) << 64) | u128::from(low);
        lit(if signed {
            Scalar::new(DataType::Int128, AnyValue::Int128(value as i128))
        } else {
            Scalar::new(DataType::UInt128, AnyValue::UInt128(value))
        })
    }
);

expr_fn!(
    /// An integer without a type of its own, which is what `lit(1)` is in Rust: it takes the type of the
    /// integer or float column it is combined with, or a wider one if it doesn't fit in there.
    polars_expr_literal_untyped_int(value: i64) => lit(value)
);

expr_fn!(
    /// A float without a type of its own, as `polars_expr_literal_untyped_int` is for an integer.
    polars_expr_literal_untyped_float(value: f64) => lit(value)
);

expr_fn!(polars_expr_literal_null() => Expr::Literal(LiteralValue::untyped_null()));

expr_fn!(polars_expr_lit_series(series: *const polars_series_t) => {
    let series = (*series).inner.clone();
    series.lit()
});

try_expr_fn!(
    /// The first value of `series` as a single value with its type.
    polars_expr_literal_scalar(series: *const polars_series_t) => {
        let series = &(*series).inner;
        let value = series.get(0)?.into_static();
        Expr::Literal(LiteralValue::Scalar(Scalar::new(series.dtype().clone(), value)))
    }
);

try_expr_fn!(polars_expr_literal_utf8(s: *const u8, len: usize) => {
    let value = read_str(s, len)?;
    Expr::Literal(LiteralValue::Scalar(Scalar::new(
        DataType::String,
        AnyValue::StringOwned(PlSmallStr::from_str(value)),
    )))
});

try_expr_fn!(polars_expr_col(name: *const u8, len: usize) => {
    let name = read_str(name, len)?;
    col(name)
});

try_expr_fn!(
    /// Several columns at once. As in `polars_expr_col`, a name that starts with `^` is a regex.
    polars_expr_cols(names: *const *const u8, lens: *const usize, n: usize) => {
        let names = read_names(names, lens, n)?;
        cols(names).as_expr()
    }
);

try_expr_fn!(polars_expr_nth(n: i64) => Expr::Selector(nth(n)));

expr_fn!(
    /// A placeholder for "the values in this group", used to build the `agg` expression passed to
    /// `pivot` (e.g. `element().sum()`) -- substituted in-place with the actual value column filtered
    /// to the current group at plan-build time.
    polars_expr_element() => element()
);

expr_fn!(
    /// `pl.len()`: the number of rows in the current context (a whole frame, or the current group
    /// inside `agg`).
    polars_expr_len() => polars_plan::dsl::functions::len()
);

c_enum! {
    pub enum polars_interpolation_method_t => InterpolationMethod, fn to_interpolation_method {
        PolarsInterpolationMethodLinear => Linear,
        PolarsInterpolationMethodNearest => Nearest,
    }
}

expr_fn!(polars_expr_interpolate(expr: Expr, method: polars_interpolation_method_t) => {
    expr.interpolate(method.to_interpolation_method())
});

try_expr_fn!(polars_expr_alias(expr: Expr, name: *const u8, len: usize) => {
    let name = read_str(name, len)?;
    expr.alias(name)
});

try_expr_fn!(polars_expr_prefix(expr: Expr, name: *const u8, len: usize) => {
    let name = read_str(name, len)?;
    expr.name().prefix(name)
});

try_expr_fn!(polars_expr_suffix(expr: Expr, name: *const u8, len: usize) => {
    let name = read_str(name, len)?;
    expr.name().suffix(name)
});

try_expr_fn!(
    /// Replaces what matches `pattern` in the name of the column by `value`. `pattern` is a regex, or the text itself if
    /// `literal`.
    polars_expr_name_replace(
        expr: Expr,
        pattern: *const u8,
        pattern_len: usize,
        value: *const u8,
        value_len: usize,
        literal: bool,
    ) => {
        let pattern = read_str(pattern, pattern_len)?;
        let value = read_str(value, value_len)?;
        expr.name().replace(pattern, value, literal)
    }
);

try_expr_fn!(
    /// Prefixes every *field name* of a Struct-typed `expr` (not the expression's own output name --
    /// contrast [`polars_expr_prefix`], which does that). Gated `#[cfg(feature = "dtype-struct")]` in
    /// polars-plan, already active here (same feature the rest of the `Structs` namespace needs).
    polars_expr_prefix_fields(expr: Expr, name: *const u8, len: usize) => {
        let name = read_str(name, len)?;
        expr.name().prefix_fields(name)
    }
);

try_expr_fn!(
    /// Suffixes every *field name* of a Struct-typed `expr` (not the expression's own output name --
    /// contrast [`polars_expr_suffix`], which does that). Same feature gate as
    /// [`polars_expr_prefix_fields`] above.
    polars_expr_suffix_fields(expr: Expr, name: *const u8, len: usize) => {
        let name = read_str(name, len)?;
        expr.name().suffix_fields(name)
    }
);

expr_fn!(polars_expr_keep_name(expr: Expr) => expr.name().keep());

expr_fn!(polars_expr_to_lowercase(expr: Expr) => expr.name().to_lowercase());

expr_fn!(polars_expr_to_uppercase(expr: Expr) => expr.name().to_uppercase());

expr_fn!(polars_expr_sum(expr: Expr) => expr.sum());
expr_fn!(polars_expr_product(expr: Expr) => expr.product());
expr_fn!(polars_expr_min(expr: Expr) => expr.min());
expr_fn!(polars_expr_max(expr: Expr) => expr.max());
expr_fn!(polars_expr_arg_min(expr: Expr) => expr.arg_min());
expr_fn!(polars_expr_arg_max(expr: Expr) => expr.arg_max());
expr_fn!(polars_expr_nan_min(expr: Expr) => expr.nan_min());
expr_fn!(polars_expr_nan_max(expr: Expr) => expr.nan_max());

c_enum! {
    pub enum polars_closed_interval_t => ClosedInterval, fn to_closed_interval {
        PolarsClosedIntervalBoth => Both,
        PolarsClosedIntervalLeft => Left,
        PolarsClosedIntervalRight => Right,
        PolarsClosedIntervalNone => None,
    }
}

expr_fn!(polars_expr_is_between(
    expr: Expr,
    lower: Expr,
    upper: Expr,
    closed: polars_closed_interval_t,
) => {
    expr.is_between(lower, upper, closed.to_closed_interval())
});

try_expr_fn!(
    /// `order_by` is a single optional expr (null = none). An empty `partition_by` with a null
    /// `order_by` is valid -- the whole frame is treated as one group (see the whole-frame-sentinel
    /// substitution below).
    polars_expr_over(
        expr: Expr,
        partition_by: *const *const polars_expr_t,
        n_partition_by: usize,
        order_by: *const polars_expr_t,
        descending: bool,
        nulls_last: bool,
        mapping: polars_window_mapping_t,
    ) => {
        let mut partition_by = read_exprs(partition_by, n_partition_by);
        // An empty partition list is a real, meaningful window spec (the whole frame as one group),
        // but `over_with_options` does not treat `Some(vec![])` that way -- only its own `None` branch
        // substitutes the whole-frame sentinel `vec![lit(1)]` (upstream `dsl/mod.rs`); `Some(vec![])`
        // is passed straight through as zero actual group-by keys, which polars-core's group-by
        // execution then rejects at *run* time ("at least one key is required in a group_by
        // operation") even though building the `Expr` itself succeeds. Passing `None` outright doesn't
        // work either -- `over_with_options`'s own `polars_ensure!` then requires `order_by` to be set.
        // So: replicate upstream's `None`-branch substitution ourselves whenever the caller passed an
        // empty list, keeping `Some(..)` (which upstream's ensure is satisfied by) either way.
        if partition_by.is_empty() {
            partition_by.push(lit(1));
        }
        let partition_by = Some(partition_by);
        let order_by = if order_by.is_null() {
            None
        } else {
            Some((
                vec![(*order_by).inner.clone()],
                SortOptions {
                    descending,
                    nulls_last,
                    ..Default::default()
                },
            ))
        };
        expr.over_with_options(partition_by, order_by, mapping.to_window_mapping())?
    }
);

expr_fn!(
    /// `descending` and `nulls_last` have a value for each of the `by`.
    polars_expr_sort_by_nulls_last(
        expr: Expr,
        by: *const *const polars_expr_t,
        n_by: usize,
        descending: *const bool,
        nulls_last: *const bool,
        maintain_order: bool,
    ) => {
        let (descending, nulls_last) = (read_bool_mask(descending, n_by), read_bool_mask(nulls_last, n_by));
        let options = sort_options(descending, nulls_last, maintain_order);
        expr.sort_by(read_exprs(by, n_by), options)
    }
);

expr_fn!(polars_expr_floor(expr: Expr) => expr.floor());
expr_fn!(polars_expr_ceil(expr: Expr) => expr.ceil());
expr_fn!(polars_expr_abs(expr: Expr) => expr.abs());
expr_fn!(polars_expr_cos(expr: Expr) => expr.cos());
expr_fn!(polars_expr_sin(expr: Expr) => expr.sin());
expr_fn!(polars_expr_tan(expr: Expr) => expr.tan());
expr_fn!(polars_expr_cosh(expr: Expr) => expr.cosh());
expr_fn!(polars_expr_sinh(expr: Expr) => expr.sinh());
expr_fn!(polars_expr_tanh(expr: Expr) => expr.tanh());
expr_fn!(polars_expr_arccos(expr: Expr) => expr.arccos());
expr_fn!(polars_expr_arcsin(expr: Expr) => expr.arcsin());
expr_fn!(polars_expr_arctan(expr: Expr) => expr.arctan());
expr_fn!(polars_expr_arccosh(expr: Expr) => expr.arccosh());
expr_fn!(polars_expr_arcsinh(expr: Expr) => expr.arcsinh());
expr_fn!(polars_expr_arctanh(expr: Expr) => expr.arctanh());
expr_fn!(polars_expr_cot(expr: Expr) => expr.cot());
expr_fn!(polars_expr_degrees(expr: Expr) => expr.degrees());
expr_fn!(polars_expr_radians(expr: Expr) => expr.radians());

expr_fn!(polars_expr_sqrt(expr: Expr) => expr.sqrt());
expr_fn!(polars_expr_cbrt(expr: Expr) => expr.cbrt());
expr_fn!(polars_expr_sign(expr: Expr) => expr.sign());
expr_fn!(polars_expr_exp(expr: Expr) => expr.exp());
expr_fn!(polars_expr_log1p(expr: Expr) => expr.log1p());
expr_fn!(polars_expr_x_log_y(x: Expr, y: Expr, base: f64) => x.x_log_y(y, base));
expr_fn!(polars_expr_erf(expr: Expr) => expr.erf());
expr_fn!(polars_expr_erfc(expr: Expr) => expr.erfc());

expr_fn!(polars_expr_rle(expr: Expr) => rle(expr));
expr_fn!(polars_expr_rle_id(expr: Expr) => expr.rle_id());

/// `Expr::rle`, but the same code for both engines. The streaming one of polars 0.55 declares its
/// struct as `value, len` and fills it as `len, value`, so that what follows takes the one for the
/// other, such as numbers for strings. Tested in `order_window.jl`.
fn rle(expr: Expr) -> Expr {
    expr.apply_with_fmt_str(
        |column| polars_ops::series::rle(&column),
        |_, field| {
            let len = Field::new("len".into(), IDX_DTYPE);
            let value = Field::new("value".into(), field.dtype().clone());
            Ok(Field::new(
                field.name().clone(),
                DataType::Struct(vec![len, value]),
            ))
        },
        "rle",
    )
}

c_enum! {
    pub enum polars_round_mode_t => RoundMode, fn to_round_mode {
        PolarsRoundModeHalfToEven => HalfToEven,
        PolarsRoundModeHalfAwayFromZero => HalfAwayFromZero,
        PolarsRoundModeToZero => ToZero,
    }
}

expr_fn!(polars_expr_round(expr: Expr, decimals: u32, mode: polars_round_mode_t) => {
    expr.round(decimals, mode.to_round_mode())
});

expr_fn!(polars_expr_clip(expr: Expr, min: Expr, max: Expr) => expr.clip(min, max));

expr_fn!(polars_expr_replace(expr: Expr, old: Expr, new: Expr) => expr.replace(old, new));

expr_fn!(polars_expr_replace_strict(
    expr: Expr,
    old: Expr,
    new: Expr,
    default: *const polars_expr_t,
) => {
    let default = if default.is_null() {
        None
    } else {
        Some((*default).inner.clone())
    };
    expr.replace_strict(old, new, default, Option::<DataTypeExpr>::None)
});

expr_fn!(polars_expr_n_unique(expr: Expr) => expr.n_unique());
expr_fn!(polars_expr_unique(expr: Expr) => expr.unique());
expr_fn!(polars_expr_unique_stable(expr: Expr) => expr.unique_stable());
expr_fn!(polars_expr_is_duplicated(expr: Expr) => expr.is_duplicated());
expr_fn!(polars_expr_is_unique(expr: Expr) => expr.is_unique());
expr_fn!(polars_expr_is_first_distinct(expr: Expr) => expr.is_first_distinct());
expr_fn!(polars_expr_is_last_distinct(expr: Expr) => expr.is_last_distinct());
expr_fn!(polars_expr_count(expr: Expr) => expr.count());
expr_fn!(polars_expr_first(expr: Expr) => expr.first());
expr_fn!(polars_expr_last(expr: Expr) => expr.last());

expr_fn!(
    /// The aggregation form of `item()`: errors if the expression evaluates to `!= 1` values, unless
    /// `allow_empty` is set, in which case zero values also succeeds (producing `null`). Distinct from
    /// `DataFrame`/`Series` `item()`, which is a `(1,1)`-shape accessor, not an aggregation -- the two
    /// share a name upstream but are different functions.
    polars_expr_item(expr: Expr, allow_empty: bool) => expr.item(allow_empty)
);

expr_fn!(polars_expr_all(expr: Expr, ignore_nulls: bool) => expr.all(ignore_nulls));

expr_fn!(polars_expr_any(expr: Expr, ignore_nulls: bool) => expr.any(ignore_nulls));

expr_fn!(polars_expr_is_finite(expr: Expr) => expr.is_finite());
expr_fn!(polars_expr_is_infinite(expr: Expr) => expr.is_infinite());
expr_fn!(polars_expr_is_nan(expr: Expr) => expr.is_nan());
expr_fn!(polars_expr_is_null(expr: Expr) => expr.is_null());
expr_fn!(polars_expr_is_not_null(expr: Expr) => expr.is_not_null());
expr_fn!(polars_expr_null_count(expr: Expr) => expr.null_count());
expr_fn!(polars_expr_drop_nans(expr: Expr) => expr.drop_nans());
expr_fn!(polars_expr_drop_nulls(expr: Expr) => expr.drop_nulls());

expr_fn!(polars_expr_arg_sort(expr: Expr, descending: bool, nulls_last: bool) => {
    expr.arg_sort(descending, nulls_last)
});

expr_fn!(polars_expr_implode(expr: Expr) => {
    // The `true` is `implode`'s `maintain_order` flag (same knob `explode`'s `ExplodeOptions`
    // exposes below) -- an order-agnostic implode could be faster in a grouped context, but this
    // wrapper always preserves input order rather than exposing the tradeoff as a parameter.
    expr.implode(true)
});

expr_fn!(polars_expr_implode_in_any_order(expr: Expr) => expr.implode(false));

expr_fn!(polars_expr_flatten(expr: Expr, empty_as_null: bool, keep_nulls: bool) => {
    expr.explode(ExplodeOptions {
        empty_as_null,
        keep_nulls,
    })
});

expr_fn!(polars_expr_reverse(expr: Expr) => expr.reverse());

expr_fn!(polars_expr_arg_unique(expr: Expr) => expr.arg_unique());
expr_fn!(polars_expr_to_physical(expr: Expr) => expr.to_physical());
expr_fn!(polars_expr_lower_bound(expr: Expr) => expr.lower_bound());
expr_fn!(polars_expr_upper_bound(expr: Expr) => expr.upper_bound());

// Single-sided clip -- the existing `polars_expr_clip` above only wraps the two-sided form.
expr_fn!(polars_expr_clip_min(a: Expr, b: Expr) => a.clip_min(b));
expr_fn!(polars_expr_clip_max(a: Expr, b: Expr) => a.clip_max(b));

expr_fn!(
    /// `shift(n, fill_value)` -- unlike the existing binary `shift(n)` (no fill), out-of-range rows
    /// get `fill_value` instead of `null`.
    polars_expr_shift_and_fill(expr: Expr, n: Expr, fill_value: Expr) => {
        expr.shift_and_fill(n, fill_value)
    }
);

expr_fn!(polars_expr_fill_null(a: Expr, b: Expr) => a.fill_null(b));
expr_fn!(polars_expr_fill_nan(a: Expr, b: Expr) => a.fill_nan(b));

expr_fn!(
    /// `limit` applies only to the `Backward`/`Forward` strategies and is ignored otherwise; a null
    /// `limit` means unlimited.
    polars_expr_fill_null_with_strategy(
        expr: Expr,
        strategy: polars_fill_null_strategy_t,
        limit: *const u32,
    ) => {
        expr.fill_null_with_strategy(strategy.to_fill_null_strategy(limit.as_ref().copied()))
    }
);
// The trailing `false` is `nulls_equal`.
expr_fn!(polars_expr_is_in(a: Expr, b: Expr) => a.is_in(trimmed_lists(constant_list(b)), false));
expr_fn!(
    /// `polars_expr_is_in`, but a null is in a list that has one.
    polars_expr_is_in_nulls_equal(a: Expr, b: Expr) => a.is_in(trimmed_lists(constant_list(b)), true)
);

/// The implode of a literal, as the literal that it comes to. Polars doesn't split a filter that has an
/// aggregation in it, so none of its other conditions would get to the scan of a file either.
fn constant_list(expr: Expr) -> Expr {
    if let Expr::Agg(AggExpr::Implode { input, .. }) = &expr {
        if let Expr::Literal(LiteralValue::Series(series)) = input.as_ref() {
            return lit(Scalar::new_list((**series).clone()));
        }
    }
    expr
}

/// `expr`, laid out so that `is_in` and `list.contains` of polars 0.55 look at the right elements if
/// it is a column of lists. They don't if the lists begin further on in their buffer, as after a
/// `filter` or in all but the first part of a streamed column. Tested in `lists.jl`.
fn trimmed_lists(expr: Expr) -> Expr {
    if matches!(expr, Expr::Literal(_) | Expr::Agg(_)) {
        return expr; // a single list, which polars has faster ways for
    }
    expr.map_with_fmt_str(
        |column| {
            if !column.dtype().is_list() {
                return Ok(column);
            }
            let column = column.rechunk();
            Ok(column.trim_lists_to_normalized_offsets().unwrap_or(column))
        },
        |_, field| Ok(field.clone()),
        "trim_lists",
    )
}

expr_fn!(polars_expr_shift(a: Expr, b: Expr) => a.shift(b));
expr_fn!(polars_expr_pct_change(a: Expr, b: Expr) => a.pct_change(b));

expr_fn!(polars_expr_log(a: Expr, b: Expr) => a.log(b));

expr_fn!(polars_expr_arctan2(a: Expr, b: Expr) => a.arctan2(b));
expr_fn!(polars_expr_dot(a: Expr, b: Expr) => a.dot(b));

expr_fn!(
    /// Infallible -- `Expr::entropy` only builds a plan node.
    polars_expr_entropy(expr: Expr, base: f64, normalize: bool) => expr.entropy(base, normalize)
);

expr_fn!(
    /// Infallible -- `Expr::extend_constant` only builds a plan node.
    polars_expr_extend_constant(expr: Expr, value: Expr, n: Expr) => expr.extend_constant(value, n)
);

expr_fn!(
    /// Infallible -- `Expr::shuffle` only builds a plan node. `seed` null means "draw one from the OS".
    polars_expr_shuffle(expr: Expr, seed: *const u64) => expr.shuffle(seed.as_ref().copied())
);

expr_fn!(
    /// Infallible -- `Expr::reshape` only builds a plan node.
    polars_expr_reshape(expr: Expr, dims: *const i64, n_dims: usize) => {
        expr.reshape(&read_i64_array(dims, n_dims))
    }
);

c_enum! {
    pub enum polars_null_behavior_t => NullBehavior, fn to_null_behavior {
        PolarsNullBehaviorDrop => Drop,
        PolarsNullBehaviorIgnore => Ignore,
    }
}

expr_fn!(polars_expr_diff(expr: Expr, n: Expr, null_behavior: polars_null_behavior_t) => {
    expr.diff(n, null_behavior.to_null_behavior())
});

expr_fn!(polars_expr_gather(expr: Expr, idx: Expr, null_on_oob: bool) => {
    expr.gather(idx, null_on_oob)
});

expr_fn!(polars_expr_gather_every(expr: Expr, n: usize, offset: usize) => {
    expr.gather_every(n, offset)
});

expr_fn!(
    /// `Expr::filter` -- filters `expr`'s own values by `predicate`, both evaluated in the same
    /// context (typically inside `agg`, e.g. `col("x").filter(col("x") > 0).sum()`). Distinct from
    /// `polars_lazy_frame_filter`, which filters a whole frame's rows.
    polars_expr_filter(expr: Expr, predicate: Expr) => expr.filter(predicate)
);

expr_fn!(
    /// `Expr::sort` -- sorts `expr`'s own values (as opposed to `polars_expr_sort_by_nulls_last`, which sorts by
    /// a different key).
    polars_expr_sort(
        expr: Expr,
        descending: bool,
        nulls_last: bool,
        multithreaded: bool,
        maintain_order: bool,
    ) => {
        expr.sort(SortOptions {
            descending,
            nulls_last,
            multithreaded,
            maintain_order,
            limit: None,
        })
    }
);

expr_fn!(
    /// `Expr::head` -- the first `length` elements of `expr`'s result (`length: null` = upstream's
    /// own default of 10).
    polars_expr_head(expr: Expr, length: *const usize) => expr.head(length.as_ref().copied())
);

expr_fn!(
    /// `Expr::tail` -- the last `length` elements of `expr`'s result (`length: null` = upstream's own
    /// default of 10).
    polars_expr_tail(expr: Expr, length: *const usize) => expr.tail(length.as_ref().copied())
);

expr_fn!(
    /// `Expr::slice` -- both `offset` and `length` are themselves expressions (typically `lit`s);
    /// `offset` may be negative (counts from the end).
    polars_expr_slice(expr: Expr, offset: Expr, length: Expr) => expr.slice(offset, length)
);

expr_fn!(
    /// `Expr::get` -- a scalar counterpart to `polars_expr_gather` (which takes a vector of indices);
    /// `index` is itself an expression (typically a `lit`), 0-based, and may be negative.
    polars_expr_get(expr: Expr, index: Expr, null_on_oob: bool) => expr.get(index, null_on_oob)
);

// `by` is one or more key expressions, and `descending` a mask of the same length, as in
// `polars_expr_sort_by_nulls_last`.
expr_fn!(polars_expr_top_k_by(
    expr: Expr,
    k: Expr,
    by: *const *const polars_expr_t,
    n_by: usize,
    descending: *const bool,
) => {
    expr.top_k_by(k, read_exprs(by, n_by), read_bool_mask(descending, n_by))
});

expr_fn!(polars_expr_bottom_k_by(
    expr: Expr,
    k: Expr,
    by: *const *const polars_expr_t,
    n_by: usize,
    descending: *const bool,
) => {
    expr.bottom_k_by(k, read_exprs(by, n_by), read_bool_mask(descending, n_by))
});

/// The expression as polars writes it in its error messages and query plans.
#[no_mangle]
pub unsafe extern "C" fn polars_expr_show(
    expr: *const polars_expr_t,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    guard_error(|| {
        let mut w = UserIOCallback(callback, user);
        write!(w, "{}", (*expr).inner)?;
        Ok(())
    })
}
expr_fn!(polars_expr_peak_min(expr: Expr) => expr.peak_min());
expr_fn!(polars_expr_peak_max(expr: Expr) => expr.peak_max());
expr_fn!(polars_expr_arg_where(expr: Expr) => polars_plan::dsl::functions::arg_where(expr));
expr_fn!(polars_expr_index_of(a: Expr, b: Expr) => a.index_of(b));
expr_fn!(polars_expr_repeat_by(a: Expr, b: Expr) => a.repeat_by(b));
expr_fn!(polars_expr_repeat(value: Expr, n: Expr) => polars_plan::dsl::functions::repeat(value, n));
expr_fn!(
    /// The values of `a` and then those of `b`. With `upcast`, both get a type that holds all of them.
    polars_expr_append(a: Expr, b: Expr, upcast: bool) => a.append(b, upcast)
);
expr_fn!(polars_expr_is_empty(expr: Expr, ignore_nulls: bool) => expr.is_empty(ignore_nulls));

expr_fn!(polars_expr_hash_with_seed(expr: Expr, seed: u64) => expr.hash(seed));

c_enum! {
    pub enum polars_search_sorted_side_t => SearchSortedSide, fn to_search_sorted_side {
        PolarsSearchSortedSideAny => Any,
        PolarsSearchSortedSideLeft => Left,
        PolarsSearchSortedSideRight => Right,
    }
}

try_expr_fn!(polars_expr_search_sorted(
    expr: Expr,
    element: Expr,
    side: polars_search_sorted_side_t,
    descending: bool,
) => {
    expr.search_sorted(element, side.to_search_sorted_side(), descending)
});

try_expr_fn!(polars_expr_is_close(
    expr: Expr,
    other: Expr,
    abs_tol: f64,
    rel_tol: f64,
    nans_equal: bool,
) => {
    expr.is_close(other, abs_tol, rel_tol, nans_equal)
});

try_expr_fn!(
    /// `descending` or `nulls_last` is null if either order is fine.
    polars_expr_is_sorted(expr: Expr, descending: *const bool, nulls_last: *const bool) => {
        expr.is_sorted(descending.as_ref().copied(), nulls_last.as_ref().copied())
    }
);

try_expr_fn!(polars_expr_round_sig_figs(expr: Expr, digits: i32) => expr.round_sig_figs(digits));

try_expr_fn!(polars_expr_truncate(expr: Expr, decimals: u32) => expr.truncate(decimals));

/// `by`, laid out so that the `max_by` and `min_by` of polars 0.55 look at the values of the right rows. They take a
/// column for granted that stores one value per row, but polars may store only one if all are the same or
/// there are none, and an aggregation has one per group. They then fail in `group_by`, or read the values of
/// other groups or beyond the end of the column. Tested in `aggregation.jl`.
fn one_value_per_row(by: Expr, expr: &Expr) -> Expr {
    let mut inputs = vec![by];
    if !matches!(inputs[0], Expr::Column(_)) {
        inputs.push(expr.clone()); // so that polars compares the lengths
    }
    let mut by = map_multiple(
        |columns| {
            let by = std::mem::take(&mut columns[0]);
            let is_constant = matches!(by, Column::Scalar(_));
            let mut by = by.take_materialized_series();
            if is_constant {
                // It counts as sorted, and `max_by` would take the last row for that, not the first.
                by.set_sorted_flag(polars::series::IsSorted::Not);
            }
            Ok(by.into_column())
        },
        inputs,
        |_, fields| {
            // That of `when(...).then(1)` is still open, as `1` has no type of its own.
            let dtype = fields[0].dtype().clone().materialize_unknown(true)?;
            Ok(Field::new(fields[0].name().clone(), dtype))
        },
    );
    if let Expr::AnonymousFunction { fmt_str, .. } = &mut by {
        **fmt_str = "one_value_per_row".into(); // for `explain`
    }
    by
}

expr_fn!(polars_expr_max_by(expr: Expr, by: Expr) => {
    let by = one_value_per_row(by, &expr);
    expr.max_by(by)
});

expr_fn!(polars_expr_min_by(expr: Expr, by: Expr) => {
    let by = one_value_per_row(by, &expr);
    expr.min_by(by)
});

expr_fn!(polars_expr_interpolate_by(a: Expr, b: Expr) => a.interpolate_by(b));

expr_fn!(polars_expr_bitwise_count_ones(expr: Expr) => expr.bitwise_count_ones());
expr_fn!(polars_expr_bitwise_count_zeros(expr: Expr) => expr.bitwise_count_zeros());
expr_fn!(polars_expr_bitwise_leading_ones(expr: Expr) => expr.bitwise_leading_ones());
expr_fn!(polars_expr_bitwise_leading_zeros(expr: Expr) => expr.bitwise_leading_zeros());
expr_fn!(polars_expr_bitwise_trailing_ones(expr: Expr) => expr.bitwise_trailing_ones());
expr_fn!(polars_expr_bitwise_trailing_zeros(expr: Expr) => expr.bitwise_trailing_zeros());
expr_fn!(polars_expr_bitwise_and(expr: Expr) => expr.bitwise_and());
expr_fn!(polars_expr_bitwise_or(expr: Expr) => expr.bitwise_or());
expr_fn!(polars_expr_bitwise_xor(expr: Expr) => expr.bitwise_xor());

expr_fn!(polars_expr_cumulative_eval(expr: Expr, evaluation: Expr, min_samples: usize) => {
    // A constant is a single value to polars 0.55, not one per row. With `min_samples`, that fails a debug
    // assertion, though a release build repeats the value. So this makes it depend on the row. Tested in `math.jl`.
    let depends_on_row =
        (&evaluation).into_iter().any(|part| matches!(part, Expr::Element | Expr::Len));
    let evaluation = if depends_on_row || min_samples == 0 {
        evaluation
    } else {
        when(len().gt_eq(lit(0))).then(evaluation).otherwise(lit(NULL))
    };
    expr.cumulative_eval(evaluation, min_samples)
});

expr_fn!(
    /// The same bits as another type: that of `dtype`, or the signed or unsigned integer of the same size if it
    /// is null.
    polars_expr_reinterpret(expr: Expr, signed: bool, dtype: *const polars_series_t) => {
        match dtype.as_ref() {
            Some(series) => expr.reinterpret(None, Some(series.inner.dtype().clone())),
            None => expr.reinterpret(Some(signed), None),
        }
    }
);

try_expr_fn!(
    /// The positions that sort by several expressions, counting from 0.
    polars_expr_arg_sort_by(
        by: *const *const polars_expr_t,
        n: usize,
        descending: *const bool,
        nulls_last: *const bool,
        maintain_order: bool,
        multithreaded: bool,
    ) => {
        if n == 0 {
            return Err("`arg_sort_by` needs at least one expression to sort by".into());
        }
        let options = SortMultipleOptions {
            descending: read_bool_mask(descending, n),
            nulls_last: read_bool_mask(nulls_last, n),
            maintain_order,
            multithreaded,
            limit: None,
        };
        let by = read_exprs(by, n);
        // The result has this name. Upstream panics if there is none, as for a wildcard.
        expr_output_name(&by[0])?;
        arg_sort_by(by, options)
    }
);

try_expr_fn!(polars_expr_name_strip_prefix(a: Expr, prefix: *const u8, len: usize) => {
    let pattern = format!("^{}", selectors::escape_regex_literal(read_str(prefix, len)?));
    a.name().replace(&pattern, "", false)
});

try_expr_fn!(polars_expr_name_strip_suffix(a: Expr, suffix: *const u8, len: usize) => {
    let pattern = format!("{}$", selectors::escape_regex_literal(read_str(suffix, len)?));
    a.name().replace(&pattern, "", false)
});
