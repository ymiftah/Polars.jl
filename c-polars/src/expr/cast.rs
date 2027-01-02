use polars::chunked_array::cast::CastOptions;

use super::*;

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
    /// A cast between numbers that wraps around, as `%` does in Julia, where `polars_expr_cast` gives a null.
    polars_expr_cast_wrapping(expr: Expr, dtype: polars_value_type_t) => {
        expr.cast_with_options(dtype.to_dtype()?, CastOptions::Overflowing)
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
        let time_zone = read_time_zone(tz, tz_len)?;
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
        expr.strict_cast(DataType::Datetime(unit, read_time_zone(tz, tz_len)?))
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

try_expr_fn!(
    /// Casts to the dtype of `dtype`, whose values aren't read.
    polars_expr_cast_to_dtype_of(expr: Expr, dtype: *const polars_series_t, strict: bool) => {
        let dtype = (*dtype).inner.dtype().clone();
        if strict { expr.strict_cast(dtype) } else { expr.cast(dtype) }
    }
);
