use std::ffi::c_void;
use std::io::Write;
use std::ops::Neg;
use std::sync::Arc;

use polars::{lazy::dsl::string::StringNameSpace, lazy::dsl::ListNameSpace, prelude::*};
use polars_compute::ewm::EWMOptions;
use polars_compute::rolling::RollingRankMethod;
use polars_core::series::ops::NullBehavior;
use polars_ops::series::round::RoundMode;
use polars_ops::series::InterpolationMethod;
use polars_plan::dsl::dt::DateLikeNameSpace;
use polars_plan::dsl::functions::{
    all_horizontal, any_horizontal, arg_sort_by, as_struct, business_day_count, coalesce,
    concat_arr, concat_list, concat_str, cov, cum_fold_exprs, date_range, date_ranges, datetime,
    datetime_range, datetime_ranges, duration, format_str, int_range, int_ranges, linear_space,
    linear_spaces, max_horizontal, mean_horizontal, min_horizontal, pearson_corr, rolling_corr,
    rolling_cov, spearman_rank_corr, sum_horizontal, time_range, time_ranges, DatetimeArgs,
    DurationArgs,
};
use polars_plan::dsl::{new_column_udf, BaseColumnUdf, DataTypeExpr};
use polars_plan::prelude::{FunctionOptions, Literal};
use polars_plan::utils::expr_output_name;

use crate::{
    ffi_util::{
        read_bool_mask, read_exprs, read_f64_array, read_i64_array, read_names, read_opt_str,
        read_str, selector_by_name, IOCallback, UserIOCallback,
    },
    guard_error, make_error, polars_error_t,
    types::*,
    value::{polars_closed_window_t, polars_time_unit_t, polars_value_type_t},
    Failed,
};

pub(crate) fn make_expr(expr: Expr) -> *const polars_expr_t {
    polars_expr_t { inner: expr }.into_handle().cast_const()
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_destroy(expr: *const polars_expr_t) {
    Opaque::destroy(expr.cast_mut());
}

/// The end of a `try_expr_fn!`: the `Expr` of `body` as a handle in `out`, or its error.
pub(crate) unsafe fn write_expr(
    out: *mut *const polars_expr_t,
    body: impl FnOnce() -> Result<Expr, Failed>,
) -> *const polars_error_t {
    match body() {
        Ok(expr) => {
            *out = make_expr(expr);
            std::ptr::null()
        }
        Err(Failed(err)) => err,
    }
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
gen_literal_get!(polars_expr_literal_f64, Float64, f64);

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
    /// inside `agg`) -- infallible, just `Expr::Len` (`polars-plan-0.54.4/src/dsl/functions/mod.rs`),
    /// ungated by any Cargo feature.
    polars_expr_len() => polars_plan::dsl::functions::len()
);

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

try_expr_fn!(polars_expr_cast(expr: Expr, dtype: polars_value_type_t) => {
    // Fallible since `to_dtype` rejects type codes it cannot encode, rather than silently
    // producing a cast to `Unknown` (see `polars_value_type_t::to_dtype`).
    let dtype = dtype.to_dtype()?;
    cast(expr, dtype)
});

try_expr_fn!(
    /// Strict cast: raises on overflow/loss instead of `polars_expr_cast`'s non-strict "overflow
    /// becomes null" behavior. The two modes are separate functions rather than one function with a
    /// mode flag, mirroring upstream's own `Expr::strict_cast`/`Expr::cast` split (note upstream's
    /// *Python* `Expr.cast(dtype, strict=True)` defaults to the strict branch, so `cast` here is the
    /// non-default one).
    polars_expr_strict_cast(expr: Expr, dtype: polars_value_type_t) => {
        let dtype = dtype.to_dtype()?;
        expr.strict_cast(dtype)
    }
);

try_expr_fn!(
    /// Casts to `Datetime(unit, tz)`. A null `tz` casts to a naive (timezone-less) Datetime.
    polars_expr_cast_datetime(
        expr: Expr,
        unit: polars_time_unit_t,
        tz: *const u8,
        tz_len: usize,
    ) => {
        let unit = unit.to_time_unit()?;
        let tz = read_opt_str(tz, tz_len)?;
        let time_zone = TimeZone::opt_try_new(tz)?;
        let dtype = DataType::Datetime(unit, time_zone);
        cast(expr, dtype)
    }
);

try_expr_fn!(
    /// Casts to `Duration(unit)`.
    polars_expr_cast_duration(expr: Expr, unit: polars_time_unit_t) => {
        let unit = unit.to_time_unit()?;
        let dtype = DataType::Duration(unit);
        cast(expr, dtype)
    }
);

try_expr_fn!(
    /// `polars_expr_cast_datetime`, which raises where that one makes a null, see
    /// [`polars_expr_strict_cast`].
    polars_expr_strict_cast_datetime(
        expr: Expr,
        unit: polars_time_unit_t,
        tz: *const u8,
        tz_len: usize,
    ) => {
        let unit = unit.to_time_unit()?;
        let tz = read_opt_str(tz, tz_len)?;
        expr.strict_cast(DataType::Datetime(unit, TimeZone::opt_try_new(tz)?))
    }
);

try_expr_fn!(
    polars_expr_strict_cast_duration(expr: Expr, unit: polars_time_unit_t) => {
        expr.strict_cast(DataType::Duration(unit.to_time_unit()?))
    }
);

try_expr_fn!(
    polars_expr_strict_cast_decimal(expr: Expr, precision: usize, scale: usize) => {
        expr.strict_cast(DataType::Decimal(precision, scale))
    }
);

try_expr_fn!(
    polars_expr_strict_cast_categorical(expr: Expr) => {
        expr.strict_cast(DataType::from_categories(Categories::global()))
    }
);

try_expr_fn!(
    /// Casts to an `Enum` with `n` categories, which have to be different ones.
    polars_expr_cast_enum(
        expr: Expr,
        categories: *const *const u8,
        lens: *const usize,
        n: usize,
        strict: bool,
    ) => {
        let categories = read_names(categories, lens, n)?;
        let categories = FrozenCategories::new(categories.iter().map(|name| name.as_str()))?;
        let dtype = DataType::from_frozen_categories(categories);
        if strict { expr.strict_cast(dtype) } else { expr.cast(dtype) }
    }
);

try_expr_fn!(
    /// Component-wise `Datetime` constructor (`pl.datetime`). `ambiguous` controls how a DST
    /// fall-back local time resolves; passed through as a string-literal expression, matching
    /// upstream's own `DatetimeArgs::ambiguous: Expr` field.
    polars_expr_datetime(
        year: Expr,
        month: Expr,
        day: Expr,
        hour: Expr,
        minute: Expr,
        second: Expr,
        microsecond: Expr,
        time_unit: polars_time_unit_t,
        tz: *const u8,
        tz_len: usize,
        ambiguous: *const u8,
        ambiguous_len: usize,
    ) => {
        let time_unit = time_unit.to_time_unit()?;
        let tz = read_opt_str(tz, tz_len)?;
        let time_zone = TimeZone::opt_try_new(tz)?;
        let ambiguous = read_str(ambiguous, ambiguous_len)?;
        let args = DatetimeArgs {
            year,
            month,
            day,
            hour,
            minute,
            second,
            microsecond,
            time_unit,
            time_zone,
            ambiguous: ambiguous.to_string().lit(),
        };
        datetime(args)
    }
);

try_expr_fn!(
    /// Component-wise `Duration` constructor (`pl.duration`).
    polars_expr_duration(
        weeks: Expr,
        days: Expr,
        hours: Expr,
        minutes: Expr,
        seconds: Expr,
        milliseconds: Expr,
        microseconds: Expr,
        nanoseconds: Expr,
        time_unit: polars_time_unit_t,
    ) => {
        let time_unit = time_unit.to_time_unit()?;
        let args = DurationArgs {
            weeks,
            days,
            hours,
            minutes,
            seconds,
            milliseconds,
            microseconds,
            nanoseconds,
            time_unit,
        };
        duration(args)
    }
);

try_expr_fn!(
    /// Generates a sequence of integers from `start` to `end` (exclusive), spaced `step` apart, typed
    /// `dtype`. `pl.int_range`.
    polars_expr_int_range(start: Expr, end: Expr, step: i64, dtype: polars_value_type_t) => {
        let dtype = dtype.to_dtype()?;
        int_range(start, end, step, dtype)
    }
);

try_expr_fn!(
    /// Generates a `Date` column from `start` to `end`, spaced `interval` apart (a duration-literal
    /// string, e.g. `"1d"`). `closed_window` controls which end(s) of the range are inclusive.
    /// `pl.date_range`, scoped to the `start`/`end`/`interval` argument combination (no
    /// `num_samples`).
    polars_expr_date_range(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed_window: polars_closed_window_t,
    ) => {
        let interval_str = read_str(interval, interval_len)?;
        let interval = Duration::try_parse(interval_str)?;
        date_range(
            Some(start),
            Some(end),
            Some(interval),
            None,
            closed_window.to_closed_window(),
        )?
    }
);

try_expr_fn!(
    /// Generates a `Datetime` column from `start` to `end`, spaced `interval` apart, at resolution
    /// `time_unit` and (optionally) time zone `tz`/`tz_len` (empty = naive). `pl.datetime_range`,
    /// scoped the same way as [`polars_expr_date_range`].
    polars_expr_datetime_range(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed_window: polars_closed_window_t,
        time_unit: polars_time_unit_t,
        tz: *const u8,
        tz_len: usize,
    ) => {
        let interval_str = read_str(interval, interval_len)?;
        let interval = Duration::try_parse(interval_str)?;
        let unit = time_unit.to_time_unit()?;
        let tz = read_opt_str(tz, tz_len)?;
        let time_zone = TimeZone::opt_try_new(tz)?;
        datetime_range(
            Some(start),
            Some(end),
            Some(interval),
            None,
            closed_window.to_closed_window(),
            Some(unit),
            time_zone,
        )?
    }
);

try_expr_fn!(
    /// Generates a `Time` column from `start` to `end`, spaced `interval` apart. `pl.time_range`.
    /// Unlike `date_range`/`datetime_range`, upstream's `time_range` takes `start`/`end` directly
    /// (not `Option`) and is infallible once `interval` itself parses.
    polars_expr_time_range(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed_window: polars_closed_window_t,
    ) => {
        let interval_str = read_str(interval, interval_len)?;
        let interval = Duration::try_parse(interval_str)?;
        time_range(start, end, interval, closed_window.to_closed_window())
    }
);

expr_fn!(
    /// Targeted cast to `Decimal(precision, scale)` (`dtype-decimal` is already enabled). polars'
    /// own invariant is `1 <= precision <= 38`; violating it surfaces as a normal cast error rather
    /// than a panic (`DataType::Decimal` itself does not validate -- `cast` does, at execution time).
    polars_expr_cast_decimal(expr: Expr, precision: usize, scale: usize) => {
        let dtype = DataType::Decimal(precision, scale);
        cast(expr, dtype)
    }
);

expr_fn!(
    /// Cast to `Int128`, or to `UInt128` if it isn't `signed`, which `polars_value_type_t` doesn't have.
    polars_expr_cast_128_bits(expr: Expr, signed: bool, strict: bool) => {
        let dtype = if signed { DataType::Int128 } else { DataType::UInt128 };
        if strict { expr.strict_cast(dtype) } else { expr.cast(dtype) }
    }
);

expr_fn!(
    /// Casts to `Categorical`, using the global category registry shared by every Categorical column
    /// in the session.
    polars_expr_cast_categorical(expr: Expr) => {
        let dtype = DataType::from_categories(Categories::global());
        cast(expr, dtype)
    }
);

macro_rules! gen_impl_expr {
    ($n:ident, $t:expr) => {
        expr_fn!($n(expr: Expr) => $t(expr));
    };
}

gen_impl_expr!(polars_expr_sum, Expr::sum);
gen_impl_expr!(polars_expr_product, Expr::product);
gen_impl_expr!(polars_expr_mean, Expr::mean);
gen_impl_expr!(polars_expr_median, Expr::median);
gen_impl_expr!(polars_expr_min, Expr::min);
gen_impl_expr!(polars_expr_max, Expr::max);
gen_impl_expr!(polars_expr_arg_min, Expr::arg_min);
gen_impl_expr!(polars_expr_arg_max, Expr::arg_max);
gen_impl_expr!(polars_expr_nan_min, Expr::nan_min);
gen_impl_expr!(polars_expr_nan_max, Expr::nan_max);

expr_fn!(polars_expr_std(expr: Expr, ddof: u8) => expr.std(ddof));

expr_fn!(polars_expr_var(expr: Expr, ddof: u8) => expr.var(ddof));

expr_fn!(polars_expr_cov(a: Expr, b: Expr, ddof: u8) => cov(a, b, ddof));

expr_fn!(polars_expr_pearson_corr(a: Expr, b: Expr) => pearson_corr(a, b));

expr_fn!(polars_expr_spearman_rank_corr(a: Expr, b: Expr, propagate_nans: bool) => {
    spearman_rank_corr(a, b, propagate_nans)
});

expr_fn!(polars_expr_skew(expr: Expr, bias: bool) => expr.skew(bias));

expr_fn!(polars_expr_kurtosis(expr: Expr, fisher: bool, bias: bool) => expr.kurtosis(fisher, bias));

expr_fn!(
    /// Exponentially-weighted moving average. `alpha` must already be resolved to a concrete decay
    /// factor in `(0, 1]` by the caller (the `com`/`span`/`half_life`/`alpha` parameterizations all
    /// reduce to this single value client-side).
    polars_expr_ewm_mean(
        expr: Expr,
        alpha: f64,
        adjust: bool,
        min_samples: usize,
        ignore_nulls: bool,
    ) => {
        let options = EWMOptions {
            alpha,
            adjust,
            bias: false,
            min_periods: min_samples,
            ignore_nulls,
        };
        expr.ewm_mean(options)
    }
);

expr_fn!(
    /// Exponentially-weighted moving standard deviation. See `polars_expr_ewm_mean` for `alpha`.
    polars_expr_ewm_std(
        expr: Expr,
        alpha: f64,
        adjust: bool,
        bias: bool,
        min_samples: usize,
        ignore_nulls: bool,
    ) => {
        let options = EWMOptions {
            alpha,
            adjust,
            bias,
            min_periods: min_samples,
            ignore_nulls,
        };
        expr.ewm_std(options)
    }
);

expr_fn!(
    /// Exponentially-weighted moving variance. See `polars_expr_ewm_mean` for `alpha`.
    polars_expr_ewm_var(
        expr: Expr,
        alpha: f64,
        adjust: bool,
        bias: bool,
        min_samples: usize,
        ignore_nulls: bool,
    ) => {
        let options = EWMOptions {
            alpha,
            adjust,
            bias,
            min_periods: min_samples,
            ignore_nulls,
        };
        expr.ewm_var(options)
    }
);

/// Reads an optional label list: `n == 0` means `None` (the caller lets the engine generate
/// interval-string labels), matching the `read_names`-style `(ptrs, lens, n)` convention used
/// elsewhere for plain name lists.
unsafe fn read_opt_labels(
    labels: *const *const u8,
    label_lens: *const usize,
    n_labels: usize,
) -> Result<Option<Vec<PlSmallStr>>, std::str::Utf8Error> {
    if n_labels == 0 {
        Ok(None)
    } else {
        Ok(Some(read_names(labels, label_lens, n_labels)?))
    }
}

try_expr_fn!(
    /// Bins continuous values into discrete categories given explicit breakpoints. `breaks` is a
    /// plain array of cut points (not including the implicit `-inf`/`inf` ends); the result is a
    /// labelled Enum column with one more category than there are breaks. `labels`, if given
    /// (`n_labels > 0`), must have `breaks.len() + 1` entries; otherwise labels are generated as
    /// interval strings, `"(-inf, b] "`/`"(b1, b2]"`/`"(bn, inf]"` (or `[...)"`-style if
    /// `left_closed`). Raises if `breaks` contains `NaN`/duplicates/`inf`, or if `labels`' length
    /// doesn't match.
    polars_expr_cut(
        expr: Expr,
        breaks: *const f64,
        n_breaks: usize,
        labels: *const *const u8,
        label_lens: *const usize,
        n_labels: usize,
        left_closed: bool,
    ) => {
        let breaks = read_f64_array(breaks, n_breaks);
        let labels = read_opt_labels(labels, label_lens, n_labels)?;
        expr.cut(breaks, labels, left_closed, false)
    }
);

try_expr_fn!(
    /// Bins continuous values into discrete categories based on their quantiles. `probs` are the
    /// quantile cut points in `[0, 1]`; the result is a `Categorical` column. `allow_duplicates`
    /// controls whether repeated quantile breakpoints (common with few distinct values) are silently
    /// collapsed instead of raising. See `polars_expr_cut` for `labels`/error conditions.
    polars_expr_qcut(
        expr: Expr,
        probs: *const f64,
        n_probs: usize,
        labels: *const *const u8,
        label_lens: *const usize,
        n_labels: usize,
        left_closed: bool,
        allow_duplicates: bool,
    ) => {
        let probs = read_f64_array(probs, n_probs);
        let labels = read_opt_labels(labels, label_lens, n_labels)?;
        expr.qcut(probs, labels, left_closed, allow_duplicates, false)
    }
);

try_expr_fn!(
    /// Like `polars_expr_qcut`, but with `n_bins` uniformly-spaced quantile probabilities instead of
    /// an explicit `probs` array.
    polars_expr_qcut_uniform(
        expr: Expr,
        n_bins: usize,
        labels: *const *const u8,
        label_lens: *const usize,
        n_labels: usize,
        left_closed: bool,
        allow_duplicates: bool,
    ) => {
        let labels = read_opt_labels(labels, label_lens, n_labels)?;
        expr.qcut_uniform(n_bins, labels, left_closed, allow_duplicates, false)
    }
);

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

/// Builds the shared fixed-window options for `rolling_mean`/`rolling_sum`/`rolling_min`/
/// `rolling_max`. `rolling_var`/`rolling_std` build their own (see below) to additionally set
/// `fn_params` for `ddof`.
fn read_rolling_options(
    window_size: usize,
    min_periods: usize,
    center: bool,
) -> RollingOptionsFixedWindow {
    RollingOptionsFixedWindow {
        window_size,
        min_periods,
        weights: None,
        center,
        fn_params: None,
    }
}

macro_rules! gen_rolling {
    ($n:ident, $f:ident) => {
        expr_fn!($n(expr: Expr, window_size: usize, min_periods: usize, center: bool) => {
            expr.$f(read_rolling_options(window_size, min_periods, center))
        });
    };
}

gen_rolling!(polars_expr_rolling_mean, rolling_mean);
gen_rolling!(polars_expr_rolling_sum, rolling_sum);
gen_rolling!(polars_expr_rolling_min, rolling_min);
gen_rolling!(polars_expr_rolling_max, rolling_max);

macro_rules! gen_rolling_var {
    ($n:ident, $f:ident) => {
        expr_fn!($n(
            expr: Expr,
            window_size: usize,
            min_periods: usize,
            center: bool,
            ddof: u8,
        ) => {
            let mut options = read_rolling_options(window_size, min_periods, center);
            options.fn_params = Some(RollingFnParams::Var(RollingVarParams { ddof }));
            expr.$f(options)
        });
    };
}

gen_rolling_var!(polars_expr_rolling_var, rolling_var);
gen_rolling_var!(polars_expr_rolling_std, rolling_std);

gen_rolling!(polars_expr_rolling_median, rolling_median);

c_enum! {
    pub enum polars_quantile_method_t => polars_compute::rolling::QuantileMethod, pub(crate) fn to_quantile_method {
        PolarsQuantileMethodNearest => Nearest,
        PolarsQuantileMethodLower => Lower,
        PolarsQuantileMethodHigher => Higher,
        PolarsQuantileMethodMidpoint => Midpoint,
        PolarsQuantileMethodLinear => Linear,
        PolarsQuantileMethodEquiprobable => Equiprobable,
    }
}

expr_fn!(polars_expr_rolling_quantile(
    expr: Expr,
    window_size: usize,
    min_periods: usize,
    center: bool,
    quantile: f64,
    method: polars_quantile_method_t,
) => {
    let options = read_rolling_options(window_size, min_periods, center);
    expr.rolling_quantile(method.to_quantile_method(), quantile, options)
});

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

expr_fn!(polars_expr_sort_by(
    expr: Expr,
    by: *const *const polars_expr_t,
    n_by: usize,
    descending: *const bool,
    nulls_last: bool,
    maintain_order: bool,
) => {
    let by = read_exprs(by, n_by);
    let descending = read_bool_mask(descending, n_by);
    expr.sort_by(
        by,
        SortMultipleOptions {
            descending,
            nulls_last: std::iter::repeat_n(nulls_last, n_by).collect(),
            maintain_order,
            multithreaded: true,
            limit: None,
        },
    )
});

expr_fn!(
    /// As `polars_expr_sort_by`, but with a `nulls_last` for each of the `by`.
    polars_expr_sort_by_nulls_last(
        expr: Expr,
        by: *const *const polars_expr_t,
        n_by: usize,
        descending: *const bool,
        nulls_last: *const bool,
        maintain_order: bool,
    ) => {
        let options = SortMultipleOptions {
            descending: read_bool_mask(descending, n_by),
            nulls_last: read_bool_mask(nulls_last, n_by),
            maintain_order,
            multithreaded: true,
            limit: None,
        };
        expr.sort_by(read_exprs(by, n_by), options)
    }
);

expr_fn!(polars_expr_quantile(expr: Expr, quantile: Expr, method: polars_quantile_method_t) => {
    expr.quantile(quantile, method.to_quantile_method())
});

gen_impl_expr!(polars_expr_floor, Expr::floor);
gen_impl_expr!(polars_expr_ceil, Expr::ceil);
gen_impl_expr!(polars_expr_abs, Expr::abs);
gen_impl_expr!(polars_expr_cos, Expr::cos);
gen_impl_expr!(polars_expr_sin, Expr::sin);
gen_impl_expr!(polars_expr_tan, Expr::tan);
gen_impl_expr!(polars_expr_cosh, Expr::cosh);
gen_impl_expr!(polars_expr_sinh, Expr::sinh);
gen_impl_expr!(polars_expr_tanh, Expr::tanh);
gen_impl_expr!(polars_expr_arccos, Expr::arccos);
gen_impl_expr!(polars_expr_arcsin, Expr::arcsin);
gen_impl_expr!(polars_expr_arctan, Expr::arctan);
gen_impl_expr!(polars_expr_arccosh, Expr::arccosh);
gen_impl_expr!(polars_expr_arcsinh, Expr::arcsinh);
gen_impl_expr!(polars_expr_arctanh, Expr::arctanh);
gen_impl_expr!(polars_expr_cot, Expr::cot);
gen_impl_expr!(polars_expr_degrees, Expr::degrees);
gen_impl_expr!(polars_expr_radians, Expr::radians);

gen_impl_expr!(polars_expr_sqrt, Expr::sqrt);
gen_impl_expr!(polars_expr_cbrt, Expr::cbrt);
gen_impl_expr!(polars_expr_sign, Expr::sign);
gen_impl_expr!(polars_expr_exp, Expr::exp);
gen_impl_expr!(polars_expr_log1p, Expr::log1p);

gen_impl_expr!(polars_expr_rle, rle);
gen_impl_expr!(polars_expr_rle_id, Expr::rle_id);

/// `Expr::rle`, but the same code for both engines. The streaming one of polars 0.55 declares its
/// struct as `value, len` and fills it as `len, value`, so that what follows takes the one for the
/// other, such as numbers for strings.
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

// Unary negation (`-expr`). Not reachable by composing `0 .- expr` from the existing binary
// `sub` -- that silently wraps on an unsigned column (e.g. `UInt8` `0-1` -> `255`) where
// `Expr::neg` (via `FunctionExpr::Negate`) has its own per-dtype validation and correctly raises
// instead (upstream `test_neg_unsigned_int`, live-verified both directions before writing this).
gen_impl_expr!(polars_expr_neg, Neg::neg);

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

gen_impl_expr!(polars_expr_n_unique, Expr::n_unique);
gen_impl_expr!(polars_expr_unique, Expr::unique);
gen_impl_expr!(polars_expr_unique_stable, Expr::unique_stable);
gen_impl_expr!(polars_expr_is_duplicated, Expr::is_duplicated);
gen_impl_expr!(polars_expr_is_unique, Expr::is_unique);
gen_impl_expr!(polars_expr_is_first_distinct, Expr::is_first_distinct);
gen_impl_expr!(polars_expr_is_last_distinct, Expr::is_last_distinct);
gen_impl_expr!(polars_expr_count, Expr::count);
gen_impl_expr!(polars_expr_first, Expr::first);
gen_impl_expr!(polars_expr_last, Expr::last);

expr_fn!(
    /// The aggregation form of `item()`: errors if the expression evaluates to `!= 1` values, unless
    /// `allow_empty` is set, in which case zero values also succeeds (producing `null`). Distinct from
    /// `DataFrame`/`Series` `item()`, which is a `(1,1)`-shape accessor, not an aggregation -- the two
    /// share a name upstream but are different functions (see `plans/parity/batch-2-aggregation-
    /// statistics.md`'s Step-9 finding).
    polars_expr_item(expr: Expr, allow_empty: bool) => expr.item(allow_empty)
);

gen_impl_expr!(polars_expr_not, Expr::not);

expr_fn!(polars_expr_all(expr: Expr, ignore_nulls: bool) => expr.all(ignore_nulls));

expr_fn!(polars_expr_any(expr: Expr, ignore_nulls: bool) => expr.any(ignore_nulls));

gen_impl_expr!(polars_expr_is_finite, Expr::is_finite);
gen_impl_expr!(polars_expr_is_infinite, Expr::is_infinite);
gen_impl_expr!(polars_expr_is_nan, Expr::is_nan);
gen_impl_expr!(polars_expr_is_null, Expr::is_null);
gen_impl_expr!(polars_expr_is_not_null, Expr::is_not_null);
gen_impl_expr!(polars_expr_null_count, Expr::null_count);
gen_impl_expr!(polars_expr_drop_nans, Expr::drop_nans);
gen_impl_expr!(polars_expr_drop_nulls, Expr::drop_nulls);

expr_fn!(polars_expr_arg_sort(expr: Expr, descending: bool, nulls_last: bool) => {
    expr.arg_sort(descending, nulls_last)
});

try_expr_fn!(polars_expr_value_counts(
    expr: Expr,
    sort: bool,
    parallel: bool,
    name: *const u8,
    name_len: usize,
    normalize: bool,
) => {
    let name = read_str(name, name_len)?;
    expr.value_counts(sort, parallel, name, normalize)
});

expr_fn!(polars_expr_implode(expr: Expr) => {
    // The `true` is `implode`'s `maintain_order` flag (same knob `explode`'s `ExplodeOptions`
    // exposes below) -- an order-agnostic implode could be faster in a grouped context, but this
    // wrapper always preserves input order rather than exposing the tradeoff as a parameter.
    expr.implode(true)
});

expr_fn!(polars_expr_flatten(expr: Expr, empty_as_null: bool, keep_nulls: bool) => {
    expr.explode(ExplodeOptions {
        empty_as_null,
        keep_nulls,
    })
});

gen_impl_expr!(polars_expr_reverse, Expr::reverse);

gen_impl_expr!(polars_expr_arg_unique, Expr::arg_unique);
gen_impl_expr!(polars_expr_to_physical, Expr::to_physical);
gen_impl_expr!(polars_expr_lower_bound, Expr::lower_bound);
gen_impl_expr!(polars_expr_upper_bound, Expr::upper_bound);

macro_rules! gen_impl_expr_binary {
    ($n:ident, $t:expr) => {
        expr_fn!($n(a: Expr, b: Expr) => $t(a, b));
    };
}

gen_impl_expr_binary!(polars_expr_eq, Expr::eq);
gen_impl_expr_binary!(polars_expr_eq_missing, Expr::eq_missing);
gen_impl_expr_binary!(polars_expr_neq_missing, Expr::neq_missing);
gen_impl_expr_binary!(polars_expr_lt, Expr::lt);
gen_impl_expr_binary!(polars_expr_gt, Expr::gt);
gen_impl_expr_binary!(polars_expr_or, Expr::or);
gen_impl_expr_binary!(polars_expr_xor, Expr::xor);
gen_impl_expr_binary!(polars_expr_and, Expr::and);

gen_impl_expr_binary!(polars_expr_pow, Expr::pow);
gen_impl_expr_binary!(polars_expr_add, core::ops::Add::add);
gen_impl_expr_binary!(polars_expr_sub, core::ops::Sub::sub);
gen_impl_expr_binary!(polars_expr_mul, core::ops::Mul::mul);
// Not `core::ops::Div::div`: that is `RustDivide`, which floors integers and divides floats exactly.
// These two are Python polars' `/` and `//`, which do one or the other whatever the dtype.
gen_impl_expr_binary!(polars_expr_div, Expr::true_div);
gen_impl_expr_binary!(polars_expr_floor_div, Expr::floor_div);

// Single-sided clip -- the existing `polars_expr_clip` above only wraps the two-sided form.
gen_impl_expr_binary!(polars_expr_clip_min, Expr::clip_min);
gen_impl_expr_binary!(polars_expr_clip_max, Expr::clip_max);

gen_impl_expr_binary!(polars_expr_bottom_k, Expr::bottom_k);

expr_fn!(
    /// `shift(n, fill_value)` -- unlike the existing binary `shift(n)` (no fill), out-of-range rows
    /// get `fill_value` instead of `null`.
    polars_expr_shift_and_fill(expr: Expr, n: Expr, fill_value: Expr) => {
        expr.shift_and_fill(n, fill_value)
    }
);

gen_impl_expr_binary!(polars_expr_fill_null, Expr::fill_null);
gen_impl_expr_binary!(polars_expr_fill_nan, Expr::fill_nan);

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
// The trailing `false` is `nulls_equal`: a null in `a` is not considered "in" a set containing
// null (matching Polars' default `is_in`). Exposing this flag is a possible future extension.
gen_impl_expr_binary!(polars_expr_is_in, |a, b| Expr::is_in(
    a,
    trimmed_lists(constant_list(b)),
    false
));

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
/// `filter` or in all but the first part of a streamed column.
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

gen_impl_expr_binary!(polars_expr_shift, Expr::shift);
gen_impl_expr_binary!(polars_expr_pct_change, Expr::pct_change);

gen_impl_expr_binary!(polars_expr_log, Expr::log);
gen_impl_expr_binary!(polars_expr_rem, core::ops::Rem::rem);
gen_impl_expr_binary!(polars_expr_top_k, Expr::top_k);

gen_impl_expr_binary!(polars_expr_arctan2, Expr::arctan2);
gen_impl_expr_binary!(polars_expr_dot, Expr::dot);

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
        let dims = std::slice::from_raw_parts(dims, n_dims);
        expr.reshape(dims)
    }
);

expr_fn!(polars_expr_cum_sum(expr: Expr, reverse: bool) => expr.cum_sum(reverse));

expr_fn!(polars_expr_cum_prod(expr: Expr, reverse: bool) => expr.cum_prod(reverse));

expr_fn!(polars_expr_cum_min(expr: Expr, reverse: bool) => expr.cum_min(reverse));

expr_fn!(polars_expr_cum_max(expr: Expr, reverse: bool) => expr.cum_max(reverse));

expr_fn!(polars_expr_cum_count(expr: Expr, reverse: bool) => expr.cum_count(reverse));

c_enum! {
    pub enum polars_null_behavior_t => NullBehavior, fn to_null_behavior {
        PolarsNullBehaviorDrop => Drop,
        PolarsNullBehaviorIgnore => Ignore,
    }
}

expr_fn!(polars_expr_diff(expr: Expr, n: Expr, null_behavior: polars_null_behavior_t) => {
    expr.diff(n, null_behavior.to_null_behavior())
});

c_enum! {
    pub enum polars_rank_method_t => RankMethod, fn to_rank_method {
        PolarsRankMethodAverage => Average,
        PolarsRankMethodMin => Min,
        PolarsRankMethodMax => Max,
        PolarsRankMethodDense => Dense,
        PolarsRankMethodOrdinal => Ordinal,
    }
}

expr_fn!(polars_expr_rank(expr: Expr, method: polars_rank_method_t, descending: bool) => {
    let options = RankOptions {
        method: method.to_rank_method(),
        descending,
    };
    expr.rank(options, None)
});

// `rank` with the method `random`, for which `polars_expr_rank` can't take the seed.
expr_fn!(polars_expr_rank_random(expr: Expr, descending: bool, seed: *const u64) => {
    let options = RankOptions {
        method: RankMethod::Random,
        descending,
    };
    expr.rank(options, seed.as_ref().copied())
});

expr_fn!(polars_expr_sample_n(
    expr: Expr,
    n: Expr,
    with_replacement: bool,
    shuffle: bool,
    seed: *const u64,
) => {
    expr.sample_n(n, with_replacement, Some(shuffle), seed.as_ref().copied())
});

// Python's default for `shuffle`, which the two others can't take: whichever order is the fastest.
expr_fn!(polars_expr_sample_any_order(
    expr: Expr,
    amount: Expr,
    is_fraction: bool,
    with_replacement: bool,
    seed: *const u64,
) => {
    let seed = seed.as_ref().copied();
    if is_fraction {
        expr.sample_frac(amount, with_replacement, None, seed)
    } else {
        expr.sample_n(amount, with_replacement, None, seed)
    }
});

expr_fn!(polars_expr_sample_frac(
    expr: Expr,
    frac: Expr,
    with_replacement: bool,
    shuffle: bool,
    seed: *const u64,
) => {
    expr.sample_frac(
        frac,
        with_replacement,
        Some(shuffle),
        seed.as_ref().copied(),
    )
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
    /// `Expr::sort` -- sorts `expr`'s own values (as opposed to `polars_expr_sort_by`, which sorts by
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
// `polars_expr_sort_by`.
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

macro_rules! gen_impl_expr_list {
    ($n:ident, $t:expr) => {
        expr_fn!($n(a: Expr) => $t(a.list()));
    };
}

gen_impl_expr_list!(polars_expr_list_lengths, ListNameSpace::len);
gen_impl_expr_list!(polars_expr_list_max, ListNameSpace::max);
gen_impl_expr_list!(polars_expr_list_min, ListNameSpace::min);
gen_impl_expr_list!(polars_expr_list_arg_max, ListNameSpace::arg_max);
gen_impl_expr_list!(polars_expr_list_arg_min, ListNameSpace::arg_min);
gen_impl_expr_list!(polars_expr_list_sum, ListNameSpace::sum);
gen_impl_expr_list!(polars_expr_list_mean, ListNameSpace::mean);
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

gen_impl_expr_list!(polars_expr_list_first, ListNameSpace::first);
gen_impl_expr_list!(polars_expr_list_last, ListNameSpace::last);
gen_impl_expr_list!(polars_expr_list_median, ListNameSpace::median);
gen_impl_expr_list!(polars_expr_list_drop_nulls, ListNameSpace::drop_nulls);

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

macro_rules! gen_impl_expr_binary_list {
    ($n:ident, $t:expr) => {
        expr_fn!($n(a: Expr, b: Expr) => $t(a.list(), b));
    };
}

gen_impl_expr_binary_list!(polars_expr_list_head, ListNameSpace::head);
gen_impl_expr_binary_list!(polars_expr_list_tail, ListNameSpace::tail);
gen_impl_expr_binary_list!(polars_expr_list_shift, ListNameSpace::shift);
gen_impl_expr_binary_list!(polars_expr_list_count_matches, ListNameSpace::count_matches);
gen_impl_expr_binary_list!(polars_expr_list_union, ListNameSpace::union);
gen_impl_expr_binary_list!(
    polars_expr_list_set_difference,
    ListNameSpace::set_difference
);
gen_impl_expr_binary_list!(
    polars_expr_list_set_intersection,
    ListNameSpace::set_intersection
);
gen_impl_expr_binary_list!(
    polars_expr_list_set_symmetric_difference,
    ListNameSpace::set_symmetric_difference
);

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

// `.cat`, for columns of the dtype `Categorical`.
expr_fn!(polars_expr_cat_get_categories(a: Expr) => a.cat().get_categories());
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

macro_rules! gen_impl_expr_str {
    ($n:ident, $t:expr) => {
        expr_fn!($n(a: Expr) => $t(a.str()));
    };
}

gen_impl_expr_str!(polars_expr_str_to_uppercase, StringNameSpace::to_uppercase);
gen_impl_expr_str!(polars_expr_str_to_lowercase, StringNameSpace::to_lowercase);
gen_impl_expr_str!(polars_expr_str_to_titlecase, StringNameSpace::to_titlecase);
gen_impl_expr_str!(polars_expr_str_len_bytes, StringNameSpace::len_bytes);
gen_impl_expr_str!(polars_expr_str_reverse, StringNameSpace::reverse);
gen_impl_expr_str!(polars_expr_str_len_chars, StringNameSpace::len_chars);
gen_impl_expr_str!(polars_expr_str_escape_regex, StringNameSpace::escape_regex);

macro_rules! gen_impl_expr_binary_str {
    ($n:ident, $t:expr) => {
        expr_fn!($n(a: Expr, b: Expr) => $t(a.str(), b));
    };
}

gen_impl_expr_binary_str!(polars_expr_str_starts_with, StringNameSpace::starts_with);
gen_impl_expr_binary_str!(polars_expr_str_ends_with, StringNameSpace::ends_with);
gen_impl_expr_binary_str!(
    polars_expr_str_contains_literal,
    StringNameSpace::contains_literal
);

gen_impl_expr_binary_str!(polars_expr_str_strip_chars, StringNameSpace::strip_chars);
gen_impl_expr_binary_str!(polars_expr_str_strip_prefix, StringNameSpace::strip_prefix);
gen_impl_expr_binary_str!(polars_expr_str_strip_suffix, StringNameSpace::strip_suffix);
gen_impl_expr_binary_str!(polars_expr_str_split, StringNameSpace::split);
gen_impl_expr_binary_str!(
    polars_expr_str_split_inclusive,
    StringNameSpace::split_inclusive
);
gen_impl_expr_binary_str!(polars_expr_str_extract_all, StringNameSpace::extract_all);
gen_impl_expr_binary_str!(polars_expr_str_zfill, StringNameSpace::zfill);
gen_impl_expr_binary_str!(polars_expr_str_head, StringNameSpace::head);
gen_impl_expr_binary_str!(polars_expr_str_tail, StringNameSpace::tail);
gen_impl_expr_binary_str!(
    polars_expr_str_strip_chars_start,
    StringNameSpace::strip_chars_start
);
gen_impl_expr_binary_str!(
    polars_expr_str_strip_chars_end,
    StringNameSpace::strip_chars_end
);

expr_fn!(polars_expr_str_replace_n(a: Expr, pat: Expr, value: Expr, literal: bool, n: i64) => {
    a.str().replace_n(pat, value, literal, n)
});

expr_fn!(
    /// Struct-typed split: exactly `n` fields, the remainder (if any) folded into the last one.
    /// Distinct from `polars_expr_str_split` above, which produces a variable-length `List<String>`.
    polars_expr_str_splitn(a: Expr, by: Expr, n: usize) => a.str().splitn(by, n)
);

expr_fn!(polars_expr_str_split_exact(a: Expr, by: Expr, n: usize) => a.str().split_exact(by, n));

try_expr_fn!(
    /// Aggregating join-with-separator across *all* rows into a single value (upstream `str.join`,
    /// the replacement for the deprecated `str.concat`) -- distinct from `Lists.join` above, which
    /// joins each row's own list independently. `delimiter` is a plain string (not an `Expr`) because
    /// the aggregation itself has no per-row context to evaluate a column expression against.
    polars_expr_str_join(
        a: Expr,
        delimiter: *const u8,
        delimiter_len: usize,
        ignore_nulls: bool,
    ) => {
        let delimiter = read_str(delimiter, delimiter_len)?;
        a.str().join(delimiter, ignore_nulls)
    }
);

try_expr_fn!(
    /// Named-capture-group regex extraction into a `Struct` column (one field per named group).
    /// `pat` is a plain string, not an `Expr` -- upstream compiles the regex at plan time to
    /// determine the output `Struct`'s schema (field names/count), so it cannot vary per row.
    polars_expr_str_extract_groups(a: Expr, pat: *const u8, pat_len: usize) => {
        let pat = read_str(pat, pat_len)?;
        a.str().extract_groups(pat)?
    }
);

expr_fn!(polars_expr_str_contains(a: Expr, pat: Expr, strict: bool) => {
    a.str().contains(pat, strict)
});

expr_fn!(polars_expr_str_slice(a: Expr, offset: Expr, length: Expr) => {
    a.str().slice(offset, length)
});

expr_fn!(
    /// Position (not just presence, unlike `contains`) of the first regex match.
    polars_expr_str_find(a: Expr, pat: Expr, strict: bool) => a.str().find(pat, strict)
);

fn read_char(codepoint: u32) -> Result<char, String> {
    char::from_u32(codepoint)
        .ok_or_else(|| format!("{codepoint} is not a valid Unicode scalar value"))
}

try_expr_fn!(
    /// `fill_char` crosses the FFI boundary as a `u32` codepoint (there is no C `char32_t` binding on
    /// the Julia side) and is fallible since not every `u32` is a valid Unicode scalar value.
    polars_expr_str_pad_start(a: Expr, length: Expr, fill_char: u32) => {
        a.str().pad_start(length, read_char(fill_char)?)
    }
);

try_expr_fn!(polars_expr_str_pad_end(a: Expr, length: Expr, fill_char: u32) => {
    a.str().pad_end(length, read_char(fill_char)?)
});

expr_fn!(polars_expr_str_replace(a: Expr, pat: Expr, value: Expr, literal: bool) => {
    a.str().replace(pat, value, literal)
});

expr_fn!(polars_expr_str_replace_all(a: Expr, pat: Expr, value: Expr, literal: bool) => {
    a.str().replace_all(pat, value, literal)
});

expr_fn!(polars_expr_str_extract(a: Expr, pat: Expr, group_index: usize) => {
    a.str().extract(pat, group_index)
});

expr_fn!(polars_expr_str_count_matches(a: Expr, pat: Expr, literal: bool) => {
    a.str().count_matches(pat, literal)
});

fn string_literal(s: &str) -> Expr {
    Expr::Literal(LiteralValue::Scalar(Scalar::new(
        DataType::String,
        AnyValue::StringOwned(PlSmallStr::from_str(s)),
    )))
}

try_expr_fn!(polars_expr_str_to_date(
    expr: Expr,
    format: *const u8,
    format_len: usize,
    strict: bool,
    exact: bool,
) => {
    let format = read_opt_str(format, format_len)?;
    let options = StrptimeOptions {
        format,
        strict,
        exact,
        cache: true,
    };
    expr.str().to_date(options)
});

try_expr_fn!(polars_expr_str_to_datetime(
    expr: Expr,
    format: *const u8,
    format_len: usize,
    time_unit: polars_time_unit_t,
    strict: bool,
    exact: bool,
) => {
    let format = read_opt_str(format, format_len)?;
    let options = StrptimeOptions {
        format,
        strict,
        exact,
        cache: true,
    };
    let time_unit = time_unit.to_time_unit()?;
    expr.str()
        .to_datetime(Some(time_unit), None, options, string_literal("raise"))
});

try_expr_fn!(
    /// As `polars_expr_str_to_datetime`, but into a time zone. `ambiguous` is what to do with a time that
    /// the zone has twice.
    polars_expr_str_to_datetime_in_zone(
        expr: Expr,
        format: *const u8,
        format_len: usize,
        time_unit: polars_time_unit_t,
        tz: *const u8,
        tz_len: usize,
        strict: bool,
        exact: bool,
        ambiguous: Expr,
    ) => {
        let options = StrptimeOptions {
            format: read_opt_str(format, format_len)?,
            strict,
            exact,
            cache: true,
        };
        let time_unit = time_unit.to_time_unit()?;
        let tz = read_opt_str(tz, tz_len)?;
        let time_zone = TimeZone::opt_try_new(tz)?;
        expr.str().to_datetime(Some(time_unit), time_zone, options, ambiguous)
    }
);

try_expr_fn!(
    polars_expr_str_to_integer(a: Expr, base: Expr, dtype: polars_value_type_t, strict: bool) => {
        a.str().to_integer(base, Some(dtype.to_dtype()?), strict)
    }
);

macro_rules! gen_impl_expr_dt {
    ($n:ident, $t:expr) => {
        expr_fn!($n(a: Expr) => $t(a.dt()));
    };
}

gen_impl_expr_dt!(polars_expr_dt_month_start, DateLikeNameSpace::month_start);
gen_impl_expr_dt!(polars_expr_dt_month_end, DateLikeNameSpace::month_end);
gen_impl_expr_dt!(
    polars_expr_dt_days_in_month,
    DateLikeNameSpace::days_in_month
);
gen_impl_expr_dt!(polars_expr_dt_year, DateLikeNameSpace::year);
gen_impl_expr_dt!(polars_expr_dt_month, DateLikeNameSpace::month);
gen_impl_expr_dt!(polars_expr_dt_day, DateLikeNameSpace::day);
gen_impl_expr_dt!(polars_expr_dt_hour, DateLikeNameSpace::hour);
gen_impl_expr_dt!(polars_expr_dt_minute, DateLikeNameSpace::minute);
gen_impl_expr_dt!(polars_expr_dt_second, DateLikeNameSpace::second);
gen_impl_expr_dt!(polars_expr_dt_weekday, DateLikeNameSpace::weekday);
gen_impl_expr_dt!(polars_expr_dt_ordinal_day, DateLikeNameSpace::ordinal_day);
gen_impl_expr_dt!(polars_expr_dt_week, DateLikeNameSpace::week);
gen_impl_expr_dt!(polars_expr_dt_quarter, DateLikeNameSpace::quarter);
gen_impl_expr_dt!(polars_expr_dt_millisecond, DateLikeNameSpace::millisecond);
gen_impl_expr_dt!(polars_expr_dt_microsecond, DateLikeNameSpace::microsecond);
gen_impl_expr_dt!(polars_expr_dt_nanosecond, DateLikeNameSpace::nanosecond);
// Both ungated in polars-plan (no `#[cfg]`) -- unlike the `total_*` family below, no
// `dtype-duration` feature is needed for these two.
gen_impl_expr_dt!(polars_expr_dt_date, DateLikeNameSpace::date);
gen_impl_expr_dt!(polars_expr_dt_time, DateLikeNameSpace::time);
gen_impl_expr_dt!(polars_expr_dt_datetime, DateLikeNameSpace::datetime);
gen_impl_expr_dt!(polars_expr_dt_iso_year, DateLikeNameSpace::iso_year);
gen_impl_expr_dt!(polars_expr_dt_is_leap_year, DateLikeNameSpace::is_leap_year);
gen_impl_expr_dt!(polars_expr_dt_century, DateLikeNameSpace::century);
gen_impl_expr_dt!(polars_expr_dt_millennium, DateLikeNameSpace::millennium);
// Gated `#[cfg(feature = "timezones")]` in polars-plan, not by anything of ours -- `timezones` is
// already active (`c-polars/Cargo.toml`), same as `convert_time_zone`/`replace_time_zone` below.
gen_impl_expr_dt!(
    polars_expr_dt_base_utc_offset,
    DateLikeNameSpace::base_utc_offset
);
gen_impl_expr_dt!(polars_expr_dt_dst_offset, DateLikeNameSpace::dst_offset);

macro_rules! gen_impl_expr_binary_dt {
    ($n:ident, $t:expr) => {
        expr_fn!($n(a: Expr, b: Expr) => $t(a.dt(), b));
    };
}

gen_impl_expr_binary_dt!(polars_expr_dt_truncate, DateLikeNameSpace::truncate);
gen_impl_expr_binary_dt!(polars_expr_dt_round, DateLikeNameSpace::round);
gen_impl_expr_binary_dt!(polars_expr_dt_offset_by, DateLikeNameSpace::offset_by);

// Both variants are only ever produced on the Julia side (`@cenum`) and received here as a
// C-ABI parameter value, never constructed by Rust itself -- a false positive for dead_code.
c_enum! {
    pub enum polars_non_existent_t => NonExistent, fn to_non_existent {
        PolarsNonExistentRaise => Raise,
        PolarsNonExistentNull => Null,
    }
}

try_expr_fn!(
    /// `convert_time_zone`: re-labels the same instant into a different (mandatory) time zone,
    /// e.g. UTC -> "America/New_York". Fails if `tz` is not a valid IANA time zone name.
    polars_expr_dt_convert_time_zone(expr: Expr, tz: *const u8, tz_len: usize) => {
        let tz = read_str(tz, tz_len)?;
        let time_zone = TimeZone::opt_try_new(Some(tz))?.ok_or("invalid time zone")?;
        expr.dt().convert_time_zone(time_zone)
    }
);

try_expr_fn!(
    /// `replace_time_zone`: attaches/strips/re-attaches a time zone label to the *same* local
    /// wall-clock values (unlike `convert_time_zone`, which preserves the instant).
    /// A null `tz` means "strip the time zone back to naive" (`time_zone = None`).
    polars_expr_dt_replace_time_zone(
        expr: Expr,
        tz: *const u8,
        tz_len: usize,
        ambiguous: Expr,
        non_existent: polars_non_existent_t,
    ) => {
        let tz = read_opt_str(tz, tz_len)?;
        let time_zone = TimeZone::opt_try_new(tz)?;
        expr.dt()
            .replace_time_zone(time_zone, ambiguous, non_existent.to_non_existent())
    }
);

try_expr_fn!(
    /// Fallible since `polars_time_unit_t` mirrors a Julia-side `@cenum` and must reject an
    /// out-of-range value rather than let `to_time_unit` panic across the FFI boundary.
    polars_expr_dt_timestamp(expr: Expr, unit: polars_time_unit_t) => {
        let unit = unit.to_time_unit()?;
        expr.dt().timestamp(unit)
    }
);

try_expr_fn!(
    /// Changes the underlying `TimeUnit` and rescales the data accordingly (e.g. `:ms` -> `:ns`
    /// multiplies by 1e6). Compare [`polars_expr_dt_with_time_unit`], which relabels without rescaling.
    /// Fallible for the same reason as [`polars_expr_dt_timestamp`] above.
    polars_expr_dt_cast_time_unit(expr: Expr, unit: polars_time_unit_t) => {
        let unit = unit.to_time_unit()?;
        expr.dt().cast_time_unit(unit)
    }
);

try_expr_fn!(
    /// Relabels the underlying `TimeUnit` without touching the data (e.g. reinterpreting `:ms` values
    /// as `:ns` without rescaling). Compare [`polars_expr_dt_cast_time_unit`], which rescales.
    /// Fallible for the same reason as [`polars_expr_dt_timestamp`] above.
    polars_expr_dt_with_time_unit(expr: Expr, unit: polars_time_unit_t) => {
        let unit = unit.to_time_unit()?;
        expr.dt().with_time_unit(unit)
    }
);

try_expr_fn!(
    /// Combines a Date/Datetime `expr` with a Time `time`, producing a new Datetime at the given
    /// `TimeUnit`. Fallible for the same reason as [`polars_expr_dt_timestamp`] above.
    polars_expr_dt_combine(expr: Expr, time: Expr, unit: polars_time_unit_t) => {
        let unit = unit.to_time_unit()?;
        expr.dt().combine(time, unit)
    }
);

expr_fn!(
    /// Replaces the named date/time components of a Date/Datetime `expr` with the values from the
    /// given expressions (each may be a full column expression, not just a scalar). `ambiguous`
    /// controls how a resulting local time that occurs twice (e.g. a DST fall-back) is resolved --
    /// same string values as `polars_expr_dt_replace_time_zone`'s `ambiguous` parameter. Infallible:
    /// unlike `combine`/`cast_time_unit`/`with_time_unit` above, every argument here is already an
    /// `Expr`, with no C-enum conversion that could reject an out-of-range value.
    polars_expr_dt_replace(
        expr: Expr,
        year: Expr,
        month: Expr,
        day: Expr,
        hour: Expr,
        minute: Expr,
        second: Expr,
        microsecond: Expr,
        ambiguous: Expr,
    ) => {
        expr.dt().replace(
            year,
            month,
            day,
            hour,
            minute,
            second,
            microsecond,
            ambiguous,
        )
    }
);

try_expr_fn!(polars_expr_dt_strftime(expr: Expr, format: *const u8, len: usize) => {
    let format = read_str(format, len)?;
    expr.dt().strftime(format)
});

/// `total_*` Duration-decomposition family (`total_days`/`total_hours`/`total_minutes`/
/// `total_seconds`/`total_milliseconds`/`total_microseconds`/`total_nanoseconds`) -- each takes
/// a `fractional` flag (whole-unit truncation vs. exact fractional value) and is otherwise
/// identical in shape, so unlike `gen_impl_expr_dt!` above (no extra args) these get their own
/// small macro rather than 7x hand-written boilerplate. Gated on `dtype-duration` in polars-plan
/// (see c-polars/Cargo.toml and the gap-closure plan's Phase 5 sweep notes) -- also reached
/// transitively via `dtype-slim` (part of the `polars` crate's own default features), so naming it
/// in Cargo.toml is belt-and-suspenders explicitness (contrast `dtype-time`, which polars-ops does
/// not get from any default and must be listed).
macro_rules! gen_impl_expr_dt_fractional {
    ($n:ident, $t:expr) => {
        expr_fn!($n(a: Expr, fractional: bool) => $t(a.dt(), fractional));
    };
}

gen_impl_expr_dt_fractional!(polars_expr_dt_total_days, DateLikeNameSpace::total_days);
gen_impl_expr_dt_fractional!(polars_expr_dt_total_hours, DateLikeNameSpace::total_hours);
gen_impl_expr_dt_fractional!(
    polars_expr_dt_total_minutes,
    DateLikeNameSpace::total_minutes
);
gen_impl_expr_dt_fractional!(
    polars_expr_dt_total_seconds,
    DateLikeNameSpace::total_seconds
);
gen_impl_expr_dt_fractional!(
    polars_expr_dt_total_milliseconds,
    DateLikeNameSpace::total_milliseconds
);
gen_impl_expr_dt_fractional!(
    polars_expr_dt_total_microseconds,
    DateLikeNameSpace::total_microseconds
);
gen_impl_expr_dt_fractional!(
    polars_expr_dt_total_nanoseconds,
    DateLikeNameSpace::total_nanoseconds
);

try_expr_fn!(polars_expr_struct_field_by_name(a: Expr, name: *const u8, len: usize) => {
    let name = read_str(name, len)?;
    a.struct_().field_by_name(name)
});

expr_fn!(polars_expr_struct_field_by_index(a: Expr, fieldidx: i64) => {
    a.struct_().field_by_index(fieldidx)
});

try_expr_fn!(polars_expr_struct_rename_fields(
    a: Expr,
    names: *const *const u8,
    lens: *const usize,
    num_names: usize,
) => {
    // `read_names` validates UTF-8 and returns the same error every peer function does;
    // `from_utf8_unchecked` in its place is UB on invalid input.
    let names = read_names(names, lens, num_names)?;
    a.struct_().rename_fields(names)
});

gen_impl_expr!(polars_expr_struct_json_encode, |e: Expr| e
    .struct_()
    .json_encode());

expr_fn!(
    /// Applies each of `fields` to the struct's selected field(s) in place (via `pl.field("x")...`
    /// inside each expression), leaving other fields untouched -- upstream `struct.with_fields`.
    polars_expr_struct_with_fields(
        a: Expr,
        fields: *const *const polars_expr_t,
        n_fields: usize,
    ) => {
        let fields = read_exprs(fields, n_fields);
        a.struct_().with_fields(fields)
    }
);

// ------------------------------------------------------------------------------------------
// Meta (`Expr.meta()` introspection namespace) -- see
// `plans/definitive_guide_gap_closure.md`'s Phase 3 for the full design writeup. `.meta()`
// consumes its receiver by value (`MetaNameSpace(pub(crate) Expr)`), so every function here
// clones `(*expr).inner` first, same as the `.struct_()`/`.dt()` namespace functions above.
// ------------------------------------------------------------------------------------------

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_is_column(expr: *const polars_expr_t) -> bool {
    (*expr).inner.clone().meta().is_column()
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_is_literal(
    expr: *const polars_expr_t,
    allow_aliasing: bool,
) -> bool {
    (*expr).inner.clone().meta().is_literal(allow_aliasing)
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_has_multiple_outputs(expr: *const polars_expr_t) -> bool {
    (*expr).inner.clone().meta().has_multiple_outputs()
}

expr_fn!(polars_expr_meta_undo_aliases(expr: Expr) => expr.meta().undo_aliases());

/// Fails if the expression has no single well-defined output name (e.g. a wildcard or a
/// selector-expanded expression).
#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_output_name(
    expr: *const polars_expr_t,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    // guard_error-wrapped: unlike the infallible structural checks above (is_column/is_literal/...),
    // output_name() resolves the expression's output field, which is closer to "execution" than pure
    // node construction -- so a hypothetical internal upstream panic becomes a catchable error here
    // rather than aborting the process across the FFI boundary.
    guard_error(|| {
        let name = tri!((*expr).inner.clone().meta().output_name());
        let mut w = UserIOCallback(callback, user);
        // write_all, not write: a single write() may report a short count and silently drop the tail.
        tri!(w.write_all(name.as_bytes()));
        std::ptr::null()
    })
}

/// The expression as polars writes it in its error messages and query plans.
#[no_mangle]
pub unsafe extern "C" fn polars_expr_show(
    expr: *const polars_expr_t,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    guard_error(|| {
        let mut w = UserIOCallback(callback, user);
        tri!(write!(w, "{}", (*expr).inner));
        std::ptr::null()
    })
}

/// Backs both `tree_format` (`display_as_dot = false`) and `show_graph` (`true`). No schema is
/// threaded through, so unresolved column types show as untyped.
#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_tree_format(
    expr: *const polars_expr_t,
    display_as_dot: bool,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    // guard_error-wrapped for the same reason as output_name above: into_tree_formatter resolves
    // the expression tree for display, so guard against an internal upstream panic.
    guard_error(|| {
        let formatter = tri!((*expr)
            .inner
            .clone()
            .meta()
            .into_tree_formatter(display_as_dot, None));
        let text = formatter.to_string();
        let mut w = UserIOCallback(callback, user);
        tri!(w.write_all(text.as_bytes()));
        std::ptr::null()
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_root_names_len(expr: *const polars_expr_t) -> usize {
    (*expr).inner.clone().meta().root_names().len()
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_root_names_get(
    expr: *const polars_expr_t,
    index: usize,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    // guard_error-wrapped for the same reason as output_name above: root_names() walks the resolved
    // expression tree, so guard against an internal upstream panic.
    guard_error(|| {
        let names = (*expr).inner.clone().meta().root_names();
        let Some(name) = names.get(index) else {
            return make_error(format!(
                "root_names index {index} out of bounds (len {})",
                names.len()
            ));
        };
        let mut w = UserIOCallback(callback, user);
        tri!(w.write_all(name.as_bytes()));
        std::ptr::null()
    })
}

// ------------------------------------------------------------------------------------------
// Selectors (py-polars' `polars.selectors` / `cs.*`) -- see
// `plans/definitive_guide_gap_closure.md`'s Phase 2 for the full design writeup. A `Selector` is
// just another `Expr` variant (`Expr::Selector(Selector)`), so these functions reuse the same
// `polars_expr_t` handle/destructor/error conventions as every other `Expr`-producing function
// above -- no new opaque pointer type is introduced. The Julia-side `Polars.Selectors.Selector`
// wrapper stays entirely on the Julia side (`struct Selector; expr::Expr; end`), just carrying
// the `Expr` handle these functions hand back.
// ------------------------------------------------------------------------------------------

expr_fn!(polars_expr_selector_all() => Expr::Selector(Selector::Wildcard));

expr_fn!(
    /// The identity element for selector combinators (`empty() | s == s`, `empty() & s == empty()`).
    polars_expr_selector_empty() => Expr::Selector(Selector::Empty)
);

try_expr_fn!(polars_expr_selector_by_name(
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    strict: bool,
) => {
    let names = read_names(names, lens, n)?;
    Expr::Selector(selector_by_name(names, strict))
});

expr_fn!(
    /// Selects columns by 0-based index; negative indices count back from the end.
    polars_expr_selector_by_index(indices: *const i64, n: usize, strict: bool) => {
        let indices = read_i64_array(indices, n);
        Expr::Selector(Selector::ByIndex {
            indices: indices.into(),
            strict,
        })
    }
);

#[repr(C)]
#[allow(dead_code)]
pub enum polars_selector_match_kind_t {
    PolarsSelectorMatchKindRegex,
    PolarsSelectorMatchKindStartsWith,
    PolarsSelectorMatchKindEndsWith,
    PolarsSelectorMatchKindContains,
}

/// Escapes every regex metacharacter in `s`, mirroring `regex_syntax::is_meta_character`'s table
/// (`\ . + * ? ( ) | [ ] { } ^ $ # & - ~`). `regex-syntax` is only a transitive dependency here
/// (reached via `polars_utils::regex_cache`, which backs `Selector::Matches`' own regex
/// compilation), not a direct one, so this small inline table avoids adding it just for
/// `regex::escape` -- matching CLAUDE.md's "the C ABI layer does the minimum possible" principle.
fn escape_regex_literal(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        if matches!(
            c,
            '\\' | '.'
                | '+'
                | '*'
                | '?'
                | '('
                | ')'
                | '|'
                | '['
                | ']'
                | '{'
                | '}'
                | '^'
                | '$'
                | '#'
                | '&'
                | '-'
                | '~'
        ) {
            out.push('\\');
        }
        out.push(c);
    }
    out
}

try_expr_fn!(
    /// Backs `matches` (verbatim regex) and the regex-sugar `starts_with`/`ends_with`/`contains`
    /// (anchored/escaped literal substrings) -- all four build a `Selector::Matches(pattern)`, differing
    /// only in how `pattern` is derived from the caller's raw string. Anchoring and escaping happen
    /// here, not on the Julia side: Julia has no built-in regex-metacharacter escaper (`escape_string`
    /// escapes string *literals*, not regex syntax), so hand-rolling that table would otherwise have
    /// to happen twice.
    polars_expr_selector_matches(
        kind: polars_selector_match_kind_t,
        pattern: *const u8,
        len: usize,
    ) => {
        let pattern = read_str(pattern, len)?;
        let regex_str = match kind {
            polars_selector_match_kind_t::PolarsSelectorMatchKindRegex => pattern.to_string(),
            polars_selector_match_kind_t::PolarsSelectorMatchKindStartsWith => {
                format!("^{}", escape_regex_literal(pattern))
            }
            polars_selector_match_kind_t::PolarsSelectorMatchKindEndsWith => {
                format!("{}$", escape_regex_literal(pattern))
            }
            polars_selector_match_kind_t::PolarsSelectorMatchKindContains => {
                escape_regex_literal(pattern)
            }
        };
        Expr::Selector(Selector::Matches(PlSmallStr::from_string(regex_str)))
    }
);

/// Zero-argument `DataTypeSelector` leaves. `Datetime`/`Duration`/`List`/`Array` match any
/// unit/timezone rather than a specific one; List/Array do not support inner-selector composition.
#[repr(C)]
#[allow(dead_code)]
pub enum polars_dtype_selector_kind_t {
    PolarsDtypeSelectorKindNumeric,
    PolarsDtypeSelectorKindInteger,
    PolarsDtypeSelectorKindUnsignedInteger,
    PolarsDtypeSelectorKindSignedInteger,
    PolarsDtypeSelectorKindFloat,
    PolarsDtypeSelectorKindEnum,
    PolarsDtypeSelectorKindCategorical,
    PolarsDtypeSelectorKindNested,
    PolarsDtypeSelectorKindStruct,
    PolarsDtypeSelectorKindDecimal,
    PolarsDtypeSelectorKindTemporal,
    PolarsDtypeSelectorKindObject,
    PolarsDtypeSelectorKindDatetime,
    PolarsDtypeSelectorKindDuration,
    PolarsDtypeSelectorKindList,
    PolarsDtypeSelectorKindArray,
}

expr_fn!(polars_expr_selector_dtype_simple(kind: polars_dtype_selector_kind_t) => {
    use polars_dtype_selector_kind_t::*;
    let dts = match kind {
        PolarsDtypeSelectorKindNumeric => DataTypeSelector::Numeric,
        PolarsDtypeSelectorKindInteger => DataTypeSelector::Integer,
        PolarsDtypeSelectorKindUnsignedInteger => DataTypeSelector::UnsignedInteger,
        PolarsDtypeSelectorKindSignedInteger => DataTypeSelector::SignedInteger,
        PolarsDtypeSelectorKindFloat => DataTypeSelector::Float,
        PolarsDtypeSelectorKindEnum => DataTypeSelector::Enum,
        PolarsDtypeSelectorKindCategorical => DataTypeSelector::Categorical,
        PolarsDtypeSelectorKindNested => DataTypeSelector::Nested,
        PolarsDtypeSelectorKindStruct => DataTypeSelector::Struct,
        PolarsDtypeSelectorKindDecimal => DataTypeSelector::Decimal,
        PolarsDtypeSelectorKindTemporal => DataTypeSelector::Temporal,
        PolarsDtypeSelectorKindObject => DataTypeSelector::Object,
        PolarsDtypeSelectorKindDatetime => {
            DataTypeSelector::Datetime(TimeUnitSet::all(), TimeZoneSet::Any)
        }
        PolarsDtypeSelectorKindDuration => DataTypeSelector::Duration(TimeUnitSet::all()),
        PolarsDtypeSelectorKindList => DataTypeSelector::List(None),
        PolarsDtypeSelectorKindArray => DataTypeSelector::Array(None, None),
    };
    Expr::Selector(Selector::ByDType(dts))
});

try_expr_fn!(
    /// `ByDType(AnyOf([...]))` -- backs `string`/`boolean`/`binary`/`date`/`time` (dtypes with no
    /// dedicated `DataTypeSelector` variant, so they must route through `AnyOf` rather than
    /// `dtype_simple` above) and the explicit `by_dtype([...])`. Fallible per-element: `to_dtype`
    /// rejects type codes that need parameters it can't carry (Datetime/Duration/Decimal/List/Struct)
    /// -- see `polars_value_type_t::to_dtype`'s own doc. That is intentional here too: those
    /// parametrized dtypes are reached via `dtype_simple` instead, so hitting this error path from
    /// e.g. `by_dtype([Datetime])` is a real, expected error, not a bug.
    polars_expr_selector_dtype_any_of(value_types: *const polars_value_type_t, n: usize) => {
        let mut dtypes: Vec<DataType> = Vec::with_capacity(n);
        if n > 0 {
            for vt in std::slice::from_raw_parts(value_types, n) {
                dtypes.push(vt.to_dtype()?);
            }
        }
        Expr::Selector(Selector::ByDType(DataTypeSelector::AnyOf(dtypes.into())))
    }
);

try_expr_fn!(
    /// The columns with the dtype of any of these series, whose values aren't read.
    polars_expr_selector_dtypes_of(series: *const *mut polars_series_t, n: usize) => {
        let columns = crate::ffi_util::read_series(series, n);
        let dtypes: Vec<DataType> = columns.iter().map(|column| column.dtype().clone()).collect();
        Expr::Selector(Selector::ByDType(DataTypeSelector::AnyOf(dtypes.into())))
    }
);

fn time_unit_set(ns: bool, us: bool, ms: bool) -> TimeUnitSet {
    let mut units = TimeUnitSet::empty();
    units.set(TimeUnitSet::NANO_SECONDS, ns);
    units.set(TimeUnitSet::MICRO_SECONDS, us);
    units.set(TimeUnitSet::MILLI_SECONDS, ms);
    units
}

expr_fn!(
    /// Duration columns with one of the units.
    polars_expr_selector_duration(ns: bool, us: bool, ms: bool) => {
        let dtypes = DataTypeSelector::Duration(time_unit_set(ns, us, ms));
        Expr::Selector(Selector::ByDType(dtypes))
    }
);

try_expr_fn!(
    /// Datetime columns with one of the units, and with one of the time zones, where `"*"` is any of them.
    /// Those without a time zone are selected if `naive`.
    polars_expr_selector_datetime(
        ns: bool,
        us: bool,
        ms: bool,
        zones: *const *const u8,
        zone_lens: *const usize,
        n_zones: usize,
        naive: bool,
    ) => {
        let zones = crate::ffi_util::read_names(zones, zone_lens, n_zones)?;
        let any = zones.iter().any(|zone| zone == "*");
        let named = zones
            .into_iter()
            .filter(|zone| zone != "*")
            .map(|zone| TimeZone::opt_try_new(Some(zone)))
            .collect::<PolarsResult<Vec<_>>>()?;
        let named: Vec<TimeZone> = named.into_iter().flatten().collect();
        let zones = match (any, naive) {
            (true, true) => TimeZoneSet::Any,
            (true, false) => TimeZoneSet::AnySet,
            (false, true) if named.is_empty() => TimeZoneSet::Unset,
            (false, true) => TimeZoneSet::UnsetOrAnyOf(named.into()),
            (false, false) => TimeZoneSet::AnyOf(named.into()),
        };
        let dtypes = DataTypeSelector::Datetime(time_unit_set(ns, us, ms), zones);
        Expr::Selector(Selector::ByDType(dtypes))
    }
);

try_expr_fn!(
    /// List columns, or Array columns if `is_array`, whose elements have a dtype that `inner` selects, and with
    /// that `width`. Null pointers stand for any.
    polars_expr_selector_nested_of(
        inner: *const polars_expr_t,
        is_array: bool,
        width: *const usize,
    ) => {
        let inner = match inner.as_ref() {
            None => None,
            Some(inner) => {
                let dtypes = expect_selector(inner)?.to_dtype_selector();
                let dtypes = dtypes.ok_or("the elements can only be selected by their data type")?;
                Some(Arc::new(dtypes))
            }
        };
        let dtypes = match is_array {
            true => DataTypeSelector::Array(inner, width.as_ref().copied()),
            false => DataTypeSelector::List(inner),
        };
        Expr::Selector(Selector::ByDType(dtypes))
    }
);

/// Extracts the `Selector` inside an `Expr::Selector(...)`, or a clear error otherwise. Backs the
/// combinators below, which the gap-closure plan deliberately restricts to Selector-Selector
/// operands only: mixing in a bare `Expr` (e.g. `Selectors.numeric() | col("x")`) is rejected
/// rather than silently promoted (a `col("x")` reasonably *could* mean `by_name("x")`, but that
/// promotion is a deliberate follow-up, not an accident -- see the plan). Note this deliberately
/// does *not* use upstream `Expr::try_into_selector`, which treats a bare `Expr::Column` as an
/// implicit single-name selector -- exactly the silent promotion this is meant to reject. The
/// Julia side already raises a `MethodError` before ever reaching here (no `Base.|(::Selector,
/// ::Expr)` method exists), so this is a backstop for anyone calling the C ABI directly.
unsafe fn expect_selector(expr: *const polars_expr_t) -> Result<Selector, String> {
    match &(*expr).inner {
        Expr::Selector(s) => Ok(s.clone()),
        _ => Err(
            "selector combinators require both operands to be Selectors (e.g. from \
             Polars.Selectors), not a plain expression"
                .to_string(),
        ),
    }
}

macro_rules! gen_selector_combinator {
    ($n:ident, $variant:ident) => {
        try_expr_fn!($n(a: *const polars_expr_t, b: *const polars_expr_t) => {
            let (a, b) = (expect_selector(a)?, expect_selector(b)?);
            Expr::Selector(Selector::$variant(Arc::new(a), Arc::new(b)))
        });
    };
}

gen_selector_combinator!(polars_expr_selector_union, Union);
gen_selector_combinator!(polars_expr_selector_difference, Difference);
gen_selector_combinator!(polars_expr_selector_exclusive_or, ExclusiveOr);
gen_selector_combinator!(polars_expr_selector_intersect, Intersect);

/// The options of a window over the values of another column: `rolling_mean_by` and the like.
unsafe fn read_rolling_by_options(
    window_size: *const u8,
    window_size_len: usize,
    min_periods: usize,
    closed: polars_closed_window_t,
    fn_params: Option<RollingFnParams>,
) -> Result<RollingOptionsDynamicWindow, Failed> {
    Ok(RollingOptionsDynamicWindow {
        window_size: Duration::try_parse(read_str(window_size, window_size_len)?)?,
        min_periods,
        closed_window: closed.to_closed_window(),
        fn_params,
    })
}

macro_rules! gen_rolling_by {
    ($n:ident, $f:ident) => {
        try_expr_fn!($n(
            expr: Expr,
            by: Expr,
            window_size: *const u8,
            window_size_len: usize,
            min_periods: usize,
            closed: polars_closed_window_t,
        ) => {
            let options =
                read_rolling_by_options(window_size, window_size_len, min_periods, closed, None)?;
            expr.$f(by, options)
        });
    };
}

gen_rolling_by!(polars_expr_rolling_mean_by, rolling_mean_by);
gen_rolling_by!(polars_expr_rolling_sum_by, rolling_sum_by);
gen_rolling_by!(polars_expr_rolling_min_by, rolling_min_by);
gen_rolling_by!(polars_expr_rolling_max_by, rolling_max_by);
gen_rolling_by!(polars_expr_rolling_median_by, rolling_median_by);

macro_rules! gen_rolling_var_by {
    ($n:ident, $f:ident) => {
        try_expr_fn!($n(
            expr: Expr,
            by: Expr,
            window_size: *const u8,
            window_size_len: usize,
            min_periods: usize,
            closed: polars_closed_window_t,
            ddof: u8,
        ) => {
            let params = RollingFnParams::Var(RollingVarParams { ddof });
            let options = read_rolling_by_options(
                window_size, window_size_len, min_periods, closed, Some(params),
            )?;
            expr.$f(by, options)
        });
    };
}

gen_rolling_var_by!(polars_expr_rolling_var_by, rolling_var_by);
gen_rolling_var_by!(polars_expr_rolling_std_by, rolling_std_by);

try_expr_fn!(polars_expr_rolling_quantile_by(
    expr: Expr,
    by: Expr,
    window_size: *const u8,
    window_size_len: usize,
    min_periods: usize,
    closed: polars_closed_window_t,
    quantile: f64,
    method: polars_quantile_method_t,
) => {
    let options =
        read_rolling_by_options(window_size, window_size_len, min_periods, closed, None)?;
    expr.rolling_quantile_by(by, method.to_quantile_method(), quantile, options)
});

try_expr_fn!(
    /// `Expr::rolling`: `expr` over the windows `(t + offset, t + offset + period]` of `index_column`.
    polars_expr_rolling(
        expr: Expr,
        index_column: Expr,
        period: *const u8,
        period_len: usize,
        offset: *const u8,
        offset_len: usize,
        closed: polars_closed_window_t,
    ) => {
        let period = Duration::try_parse(read_str(period, period_len)?)?;
        let offset = Duration::try_parse(read_str(offset, offset_len)?)?;
        expr.rolling(index_column, period, offset, closed.to_closed_window())
    }
);

try_expr_fn!(polars_expr_mode(expr: Expr, maintain_order: bool) => expr.mode(maintain_order));
gen_impl_expr!(polars_expr_approx_n_unique, Expr::approx_n_unique);
gen_impl_expr!(polars_expr_unique_counts, Expr::unique_counts);
gen_impl_expr!(polars_expr_peak_min, Expr::peak_min);
gen_impl_expr!(polars_expr_peak_max, Expr::peak_max);
gen_impl_expr!(
    polars_expr_arg_where,
    polars_plan::dsl::functions::arg_where
);
gen_impl_expr_binary!(polars_expr_index_of, Expr::index_of);
gen_impl_expr_binary!(polars_expr_repeat_by, Expr::repeat_by);

try_expr_fn!(polars_expr_hash(expr: Expr, k0: u64, k1: u64, k2: u64, k3: u64) => {
    expr.hash(k0, k1, k2, k3)
});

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

try_expr_fn!(
    /// `bins` and `bin_count` may be null.
    polars_expr_hist(
        expr: Expr,
        bins: *const polars_expr_t,
        bin_count: *const usize,
        include_category: bool,
        include_breakpoint: bool,
    ) => {
        let bins = bins.as_ref().map(|bins| bins.inner.clone());
        expr.hist(bins, bin_count.as_ref().copied(), include_category, include_breakpoint)
    }
);

try_expr_fn!(
    /// Casts to the dtype of `dtype`, whose values aren't read.
    polars_expr_cast_to_dtype_of(expr: Expr, dtype: *const polars_series_t, strict: bool) => {
        let dtype = (*dtype).inner.dtype().clone();
        if strict { expr.strict_cast(dtype) } else { expr.cast(dtype) }
    }
);

try_expr_fn!(
    /// The dtype is that of `dtype`, whose values aren't read.
    polars_expr_str_json_decode(expr: Expr, dtype: *const polars_series_t) => {
        expr.str().json_decode((*dtype).inner.dtype().clone())
    }
);

gen_impl_expr_binary_str!(
    polars_expr_str_json_path_match,
    StringNameSpace::json_path_match
);

try_expr_fn!(polars_expr_str_contains_any(
    expr: Expr,
    patterns: Expr,
    ascii_case_insensitive: bool,
) => {
    expr.str().contains_any(patterns, ascii_case_insensitive)
});

try_expr_fn!(polars_expr_str_to_time(
    expr: Expr,
    format: *const u8,
    format_len: usize,
    strict: bool,
) => {
    let options = StrptimeOptions {
        format: read_opt_str(format, format_len)?,
        strict,
        exact: true,
        cache: true,
    };
    expr.str().to_time(options)
});

try_expr_fn!(
    /// A list of the integers from `start` to `end` (exclusive) for each row. `pl.int_ranges`.
    polars_expr_int_ranges(start: Expr, end: Expr, step: Expr, dtype: polars_value_type_t) => {
        int_ranges(start, end, step, dtype.to_dtype()?)
    }
);

try_expr_fn!(polars_expr_str_replace_many(
    expr: Expr,
    patterns: Expr,
    replace_with: Expr,
    ascii_case_insensitive: bool,
    leftmost: bool,
) => {
    expr.str().replace_many(patterns, replace_with, ascii_case_insensitive, leftmost)
});

try_expr_fn!(polars_expr_str_extract_many(
    expr: Expr,
    patterns: Expr,
    ascii_case_insensitive: bool,
    overlapping: bool,
    leftmost: bool,
) => {
    expr.str().extract_many(patterns, ascii_case_insensitive, overlapping, leftmost)
});

try_expr_fn!(polars_expr_str_find_many(
    expr: Expr,
    patterns: Expr,
    ascii_case_insensitive: bool,
    overlapping: bool,
    leftmost: bool,
) => {
    expr.str().find_many(patterns, ascii_case_insensitive, overlapping, leftmost)
});

#[repr(C)]
#[allow(dead_code)] // the values are made in Julia
pub enum polars_transfer_encoding_t {
    PolarsTransferEncodingHex,
    PolarsTransferEncodingBase64,
}

try_expr_fn!(polars_expr_str_encode(expr: Expr, encoding: polars_transfer_encoding_t) => {
    match encoding {
        polars_transfer_encoding_t::PolarsTransferEncodingHex => expr.str().hex_encode(),
        polars_transfer_encoding_t::PolarsTransferEncodingBase64 => expr.str().base64_encode(),
    }
});

try_expr_fn!(
    /// The result is a Binary column.
    polars_expr_str_decode(expr: Expr, encoding: polars_transfer_encoding_t, strict: bool) => {
        match encoding {
            polars_transfer_encoding_t::PolarsTransferEncodingHex => expr.str().hex_decode(strict),
            polars_transfer_encoding_t::PolarsTransferEncodingBase64 => {
                expr.str().base64_decode(strict)
            }
        }
    }
);

c_enum! {
    pub enum polars_unicode_form_t => UnicodeForm, fn to_unicode_form {
        PolarsUnicodeFormNfc => NFC,
        PolarsUnicodeFormNfkc => NFKC,
        PolarsUnicodeFormNfd => NFD,
        PolarsUnicodeFormNfkd => NFKD,
    }
}

try_expr_fn!(polars_expr_str_normalize(expr: Expr, form: polars_unicode_form_t) => {
    expr.str().normalize(form.to_unicode_form())
});

c_enum! {
    pub enum polars_roll_t => Roll, fn to_roll {
        PolarsRollForward => Forward,
        PolarsRollBackward => Backward,
        PolarsRollRaise => Raise,
    }
}

/// The 7 days of a week from Monday on, `true` for the business days. Read as `u8`, see `read_bool_mask`.
unsafe fn read_week_mask(week_mask: *const bool) -> [bool; 7] {
    let days = std::slice::from_raw_parts(week_mask.cast::<u8>(), 7);
    std::array::from_fn(|day| days[day] != 0)
}

try_expr_fn!(
    /// `week_mask` has 7 values. `holidays` is a list of dates. `pl.business_day_count`.
    polars_expr_business_day_count(
        start: Expr,
        end: Expr,
        week_mask: *const bool,
        holidays: Expr,
    ) => {
        business_day_count(start, end, read_week_mask(week_mask), holidays)
    }
);

try_expr_fn!(polars_expr_dt_add_business_days(
    expr: Expr,
    n: Expr,
    week_mask: *const bool,
    holidays: Expr,
    roll: polars_roll_t,
) => {
    expr.dt().add_business_days(n, read_week_mask(week_mask), holidays, roll.to_roll())
});

try_expr_fn!(polars_expr_dt_is_business_day(
    expr: Expr,
    week_mask: *const bool,
    holidays: Expr,
) => {
    expr.dt().is_business_day(read_week_mask(week_mask), holidays)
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
/// other groups or beyond the end of the column.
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

gen_impl_expr_binary!(polars_expr_interpolate_by, Expr::interpolate_by);

gen_impl_expr!(polars_expr_bitwise_count_ones, Expr::bitwise_count_ones);
gen_impl_expr!(polars_expr_bitwise_count_zeros, Expr::bitwise_count_zeros);
gen_impl_expr!(polars_expr_bitwise_leading_ones, Expr::bitwise_leading_ones);
gen_impl_expr!(
    polars_expr_bitwise_leading_zeros,
    Expr::bitwise_leading_zeros
);
gen_impl_expr!(
    polars_expr_bitwise_trailing_ones,
    Expr::bitwise_trailing_ones
);
gen_impl_expr!(
    polars_expr_bitwise_trailing_zeros,
    Expr::bitwise_trailing_zeros
);
gen_impl_expr!(polars_expr_bitwise_and, Expr::bitwise_and);
gen_impl_expr!(polars_expr_bitwise_or, Expr::bitwise_or);
gen_impl_expr!(polars_expr_bitwise_xor, Expr::bitwise_xor);

expr_fn!(polars_expr_str_to_decimal(expr: Expr, scale: usize) => expr.str().to_decimal(scale));

expr_fn!(polars_expr_cumulative_eval(expr: Expr, evaluation: Expr, min_samples: usize) => {
    // A constant is a single value to polars 0.55, not one per row. With `min_samples`, that fails a debug
    // assertion, though a release build repeats the value. So this makes it depend on the row.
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

/// The options of `rolling_corr` and `rolling_cov`.
fn read_rolling_cov_options(window_size: usize, min_periods: usize, ddof: u8) -> RollingCovOptions {
    RollingCovOptions {
        window_size: window_size.min(IdxSize::MAX as usize) as IdxSize,
        min_periods: min_periods.min(IdxSize::MAX as usize) as IdxSize,
        ddof,
    }
}

macro_rules! gen_rolling_cov {
    ($n:ident, $f:path) => {
        expr_fn!($n(a: Expr, b: Expr, window_size: usize, min_periods: usize, ddof: u8) => {
            $f(a, b, read_rolling_cov_options(window_size, min_periods, ddof))
        });
    };
}

gen_rolling_cov!(polars_expr_rolling_corr, rolling_corr);
gen_rolling_cov!(polars_expr_rolling_cov, rolling_cov);

c_enum! {
    pub enum polars_rolling_rank_method_t => RollingRankMethod, fn to_rolling_rank_method {
        PolarsRollingRankMethodAverage => Average,
        PolarsRollingRankMethodMin => Min,
        PolarsRollingRankMethodMax => Max,
        PolarsRollingRankMethodDense => Dense,
        PolarsRollingRankMethodRandom => Random,
    }
}

/// The rolling rank with a window that is larger than most columns. polars 0.55 reserves memory for the whole window,
/// and a failure to do so ends the process, so this takes no more than it needs to cover the column from each row.
fn rolling_rank_in_large_window(
    expr: Expr,
    options: RollingOptionsFixedWindow,
    is_average: bool,
) -> Expr {
    let dtype = if is_average {
        DataType::Float64
    } else {
        IDX_DTYPE
    };
    let output_type = dtype.clone();
    let function = move |columns: &mut [Column]| {
        let column = std::mem::take(&mut columns[0]);
        let series = column.as_materialized_series();
        let mut options = options.clone();
        options.window_size = options.window_size.min(2 * series.len() + 2);
        if options.min_periods > series.len() {
            options.min_periods = 0;
            // An error if there is no rank for its type.
            let _ = series.clear().rolling_rank(options)?;
            return Ok(Column::full_null(
                series.name().clone(),
                series.len(),
                &dtype,
            ));
        }
        series.rolling_rank(options).map(Column::from)
    };
    let output_type = move |_: &Schema, fields: &[Field]| {
        Ok(Field::new(fields[0].name().clone(), output_type.clone()))
    };
    Expr::AnonymousFunction {
        input: vec![expr],
        function: new_column_udf(BaseColumnUdf::new(function, output_type)),
        options: FunctionOptions::length_preserving(),
        fmt_str: Box::new("rolling_rank".into()),
    }
}

expr_fn!(
    /// `seed` is only used by the method `random`, and may be null.
    polars_expr_rolling_rank(
        expr: Expr,
        window_size: usize,
        min_periods: usize,
        center: bool,
        method: polars_rolling_rank_method_t,
        seed: *const u64,
    ) => {
        let mut options = read_rolling_options(window_size, min_periods, center);
        options.fn_params = Some(RollingFnParams::Rank {
            method: method.to_rolling_rank_method(),
            seed: seed.as_ref().copied(),
        });
        if window_size > 10_000_000 {
            let is_average = matches!(method, polars_rolling_rank_method_t::PolarsRollingRankMethodAverage);
            rolling_rank_in_large_window(expr, options, is_average)
        } else {
            expr.rolling_rank(options)
        }
    }
);

expr_fn!(polars_expr_rolling_skew(
    expr: Expr,
    window_size: usize,
    min_periods: usize,
    center: bool,
    bias: bool,
) => {
    let mut options = read_rolling_options(window_size, min_periods, center);
    options.fn_params = Some(RollingFnParams::Skew { bias });
    expr.rolling_skew(options)
});

expr_fn!(polars_expr_rolling_kurtosis(
    expr: Expr,
    window_size: usize,
    min_periods: usize,
    center: bool,
    fisher: bool,
    bias: bool,
) => {
    let mut options = read_rolling_options(window_size, min_periods, center);
    options.fn_params = Some(RollingFnParams::Kurtosis { fisher, bias });
    expr.rolling_kurtosis(options)
});

expr_fn!(
    /// Exponentially-weighted moving sum. See `polars_expr_ewm_mean` for `alpha`.
    polars_expr_ewm_sum(expr: Expr, alpha: f64, min_samples: usize, ignore_nulls: bool) => {
        let options = EWMOptions {
            alpha,
            adjust: false,
            bias: false,
            min_periods: min_samples,
            ignore_nulls,
        };
        expr.ewm_sum(options)
    }
);

macro_rules! gen_ewm_by {
    ($n:ident, $f:ident) => {
        try_expr_fn!($n(
            expr: Expr,
            by: Expr,
            half_life: *const u8,
            half_life_len: usize,
        ) => {
            let half_life = Duration::try_parse(read_str(half_life, half_life_len)?)?;
            expr.$f(by, half_life)
        });
    };
}

gen_ewm_by!(polars_expr_ewm_mean_by, ewm_mean_by);
gen_ewm_by!(polars_expr_ewm_sum_by, ewm_sum_by);

expr_fn!(polars_expr_linear_space(
    start: Expr,
    end: Expr,
    num_samples: Expr,
    closed: polars_closed_interval_t,
) => {
    linear_space(start, end, num_samples, closed.to_closed_interval())
});

try_expr_fn!(polars_expr_linear_spaces(
    start: Expr,
    end: Expr,
    num_samples: Expr,
    closed: polars_closed_interval_t,
    as_array: bool,
) => {
    linear_spaces(start, end, num_samples, closed.to_closed_interval(), as_array)?
});

try_expr_fn!(
    /// As `polars_expr_date_range`, with a list of dates for each row.
    polars_expr_date_ranges(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed: polars_closed_window_t,
    ) => {
        let interval = Duration::try_parse(read_str(interval, interval_len)?)?;
        date_ranges(Some(start), Some(end), Some(interval), None, closed.to_closed_window())?
    }
);

macro_rules! gen_datetime_range {
    ($(#[$doc:meta])* $n:ident, $f:path) => {
        try_expr_fn!(
            $(#[$doc])*
            $n(
                start: Expr,
                end: Expr,
                interval: *const u8,
                interval_len: usize,
                closed: polars_closed_window_t,
                time_unit: polars_time_unit_t,
                tz: *const u8,
                tz_len: usize,
            ) => {
                let unit = match time_unit {
                    polars_time_unit_t::PolarsTimeUnitInvalid => None,
                    unit => Some(unit.to_time_unit()?),
                };
                $f(
                    Some(start),
                    Some(end),
                    Some(Duration::try_parse(read_str(interval, interval_len)?)?),
                    None,
                    closed.to_closed_window(),
                    unit,
                    TimeZone::opt_try_new(read_opt_str(tz, tz_len)?)?,
                )?
            }
        );
    };
}

gen_datetime_range!(
    /// As `polars_expr_datetime_range`, but with `PolarsTimeUnitInvalid`, the unit is that of `start` and `end`.
    polars_expr_datetime_range_in_unit,
    datetime_range
);
gen_datetime_range!(
    /// As `polars_expr_datetime_range_in_unit`, with a list of datetimes for each row.
    polars_expr_datetime_ranges,
    datetime_ranges
);

try_expr_fn!(
    /// A list of times for each row, from `start` to `end`.
    polars_expr_time_ranges(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed: polars_closed_window_t,
    ) => {
        let interval = Duration::try_parse(read_str(interval, interval_len)?)?;
        time_ranges(start, end, interval, closed.to_closed_window())
    }
);
