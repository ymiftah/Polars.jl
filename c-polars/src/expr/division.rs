//! The division of Julia, which rounds toward zero. polars only rounds down, so its result is corrected here, in
//! a single pass over the values.

use super::*;

/// The correction of a result that is rounded down. It is also called for the values under a null.
trait RoundTowardZero: Sized {
    fn quotient(rounded_down: Self, a: Self, b: Self) -> Self;
    fn remainder(rounded_down: Self, a: Self, b: Self) -> Self;
}

macro_rules! round_toward_zero {
    (integers: $($t:ty),*) => {
        round_toward_zero!($($t: |q: $t, a, b| q + (q < 0 && q.wrapping_mul(b) != a) as $t),*);
    };
    ($($t:ty: $quotient:expr),*) => {$(
        impl RoundTowardZero for $t {
            #[inline(always)]
            fn quotient(rounded_down: Self, a: Self, b: Self) -> Self {
                $quotient(rounded_down, a, b)
            }

            #[inline(always)]
            fn remainder(rounded_down: Self, a: Self, b: Self) -> Self {
                let zero = 0 as Self;
                // The remainder has the sign of `b`, so this can't overflow.
                if rounded_down != zero && (rounded_down < zero) != (a < zero) {
                    rounded_down - b
                } else {
                    rounded_down
                }
            }
        }
    )*};
}
round_toward_zero!(integers: i8, i16, i32, i64, i128);
round_toward_zero!(f32: |_, a: f32, b: f32| (a / b).trunc(), f64: |_, a: f64, b: f64| (a / b).trunc());

/// `correct(rounded_down, a, b)` for each row, where `a` and `b` can have a single value for all of them.
fn corrected<T>(
    rounded_down: &Series,
    a: &Series,
    b: &Series,
    correct: impl Fn(T::Native, T::Native, T::Native) -> T::Native,
) -> PolarsResult<Series>
where
    T: PolarsNumericType,
    ChunkedArray<T>: IntoSeries,
{
    let (a, b) = (a.cast(rounded_down.dtype())?, b.cast(rounded_down.dtype())?);
    let rounded_down = rounded_down.unpack::<T>()?.rechunk();
    let (a, b) = (a.unpack::<T>()?.rechunk(), b.unpack::<T>()?.rechunk());
    let down = rounded_down.downcast_as_array();
    let (a, b) = (
        a.downcast_as_array().values(),
        b.downcast_as_array().values(),
    );
    let rows = down.values().iter();
    let values: Vec<_> = match (a.as_slice(), b.as_slice()) {
        (&[a], &[b]) => rows.map(|&x| correct(x, a, b)).collect(),
        (a, &[b]) => rows.zip(a).map(|(&x, &a)| correct(x, a, b)).collect(),
        (&[a], b) => rows.zip(b).map(|(&x, &b)| correct(x, a, b)).collect(),
        (a, b) => (rows.zip(a).zip(b))
            .map(|((&x, &a), &b)| correct(x, a, b))
            .collect(),
    };
    // polars has made a null of every row with a null or with a division by zero.
    let values = T::Array::from_vec(values).with_validity_typed(down.validity().cloned());
    Ok(ChunkedArray::<T>::with_chunk(rounded_down.name().clone(), values).into_series())
}

/// The expression for `RoundTowardZero::$function`. `$name` is what `explain` shows.
macro_rules! toward_zero {
    ($function:ident, $name:literal, $rounded_down:expr, $a:expr, $b:expr) => {{
        let rounded_down = $rounded_down;
        let mut expr = map_multiple(
            |columns: &mut [Column]| {
                let [a, b, down] = columns else { unreachable!() };
                let (a, b) = (a.as_materialized_series(), b.as_materialized_series());
                let down = down.as_materialized_series();
                macro_rules! corrected {
                    ($t:ty) => { corrected::<$t>(down, a, b, RoundTowardZero::$function) };
                }
                let out = match down.dtype() {
                    DataType::Int8 => corrected!(Int8Type),
                    DataType::Int16 => corrected!(Int16Type),
                    DataType::Int32 => corrected!(Int32Type),
                    DataType::Int64 => corrected!(Int64Type),
                    DataType::Int128 => corrected!(Int128Type),
                    DataType::Float32 => corrected!(Float32Type),
                    DataType::Float64 => corrected!(Float64Type),
                    dtype if dtype.is_unsigned_integer() => Ok(down.clone()),
                    // Null and a period, for example.
                    _ if down.null_count() == down.len() => Ok(down.clone()),
                    dtype => polars_bail!(
                        InvalidOperation: "a division with a remainder isn't supported for dtype `{dtype}`"
                    ),
                }?;
                Ok(out.with_name(a.name().clone()).into_column())
            },
            [$a, $b, rounded_down],
            // The type of literals on both sides is still open here, and polars panics if it stays so. It doesn't know
            // that of a Boolean and a literal like 2.5 at all.
            |_, fields| {
                let dtype = fields[2].dtype().clone();
                let dtype = dtype.materialize_unknown(false).unwrap_or(DataType::Float64);
                Ok(Field::new(fields[0].name().clone(), dtype))
            },
        );
        if let Expr::AnonymousFunction { fmt_str, .. } = &mut expr {
            **fmt_str = PlSmallStr::from_static($name);
        }
        expr
    }};
}

expr_fn!(polars_expr_trunc_div(a: Expr, b: Expr) => {
    toward_zero!(quotient, "div", a.clone().floor_div(b.clone()), a, b)
});
expr_fn!(polars_expr_trunc_rem(a: Expr, b: Expr) => {
    toward_zero!(remainder, "rem", a.clone() % b.clone(), a, b)
});
