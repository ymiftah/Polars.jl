//! The division of Julia, which rounds toward zero. polars only rounds down, so its result is corrected here, in
//! a single pass over the values.

use polars_core::utils::arrow::offset::{Offsets, OffsetsBuffer};

use super::*;

/// The correction of a result that is rounded down. It is also called for the values under a null.
trait RoundTowardZero: Sized {
    fn quotient(rounded_down: Self, a: Self, b: Self) -> Self;
    fn remainder(rounded_down: Self, a: Self, b: Self) -> Self;
}

macro_rules! round_toward_zero {
    ($($t:ty),*: |$down:ident, $a:ident, $b:ident| $quotient:expr, $remainder:expr) => {$(
        impl RoundTowardZero for $t {
            #[inline(always)]
            fn quotient($down: Self, $a: Self, $b: Self) -> Self {
                $quotient
            }

            #[inline(always)]
            fn remainder($down: Self, $a: Self, $b: Self) -> Self {
                $remainder
            }
        }
    )*};
}
round_toward_zero!(i8, i16, i32, i64, i128: |down, a, b|
    down + (down < 0 && down.wrapping_mul(b) != a) as Self,
    // The remainder has the sign of `b`, so this can't overflow.
    if down != 0 && (down < 0) != (a < 0) { down - b } else { down }
);
round_toward_zero!(f32, f64: |down, a, b|
    { let _ = down; (a / b).trunc() },
    // How polars computes it, which is less exact than `a % b`. With the same signs, its own result stays.
    if (a < 0.0) == (b < 0.0) { down } else { a - (a / b).trunc() * b }
);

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

#[derive(Clone, Copy)]
enum Part {
    Quotient,
    Remainder,
}

/// The `part` of `a` divided by `b`, which polars has `rounded_down`. This also goes for the values of lists and arrays
/// and for the fields of structs, where either side can also have one number for each row.
fn toward_zero(rounded_down: &Series, a: &Series, b: &Series, part: Part) -> PolarsResult<Series> {
    macro_rules! corrected {
        ($t:ty) => {
            match part {
                Part::Quotient => corrected::<$t>(rounded_down, a, b, RoundTowardZero::quotient),
                Part::Remainder => corrected::<$t>(rounded_down, a, b, RoundTowardZero::remainder),
            }
        };
    }
    match rounded_down.dtype() {
        DataType::Int8 => corrected!(Int8Type),
        DataType::Int16 => corrected!(Int16Type),
        DataType::Int32 => corrected!(Int32Type),
        DataType::Int64 => corrected!(Int64Type),
        DataType::Int128 => corrected!(Int128Type),
        DataType::Float32 => corrected!(Float32Type),
        DataType::Float64 => corrected!(Float64Type),
        dtype if dtype.is_unsigned_integer() => Ok(rounded_down.clone()),
        // Null and a period, for example.
        _ if rounded_down.null_count() == rounded_down.len() => Ok(rounded_down.clone()),
        DataType::List(_) => lists_toward_zero(rounded_down.list()?, a, b, part),
        DataType::Array(inner, _) => {
            let as_list = |x: &Series| match x.dtype() {
                DataType::Array(inner, _) => x.cast(&DataType::List(inner.clone())),
                _ => Ok(x.clone()),
            };
            let down = rounded_down.cast(&DataType::List(inner.clone()))?;
            lists_toward_zero(down.list()?, &as_list(a)?, &as_list(b)?, part)?
                .cast(rounded_down.dtype())
        }
        DataType::Struct(_) => {
            let down = rounded_down.struct_()?;
            // A struct with a single field stands for any number of them, as in polars.
            let field = |x: &Series, i: usize| match x.struct_() {
                Ok(x) => {
                    let fields = x.fields_as_series();
                    fields.get(i).or(fields.first()).cloned()
                }
                Err(_) => Some(x.clone()),
            };
            let fields = (down.fields_as_series().iter().enumerate())
                .map(|(i, down)| match (field(a, i), field(b, i)) {
                    (Some(a), Some(b)) => toward_zero(down, &a, &b, part),
                    _ => Ok(down.clone()),
                })
                .collect::<PolarsResult<Vec<_>>>()?;
            let out = StructChunked::from_series(down.name().clone(), down.len(), fields.iter())?;
            Ok(out
                .with_outer_validity(down.rechunk_validity())
                .into_series())
        }
        dtype => polars_bail!(
            InvalidOperation: "a division with a remainder isn't supported for dtype `{dtype}`"
        ),
    }
}

/// [`toward_zero`] for all values of the lists at once.
fn lists_toward_zero(
    down: &ListChunked,
    a: &Series,
    b: &Series,
    part: Part,
) -> PolarsResult<Series> {
    // Without the rows that have no list, as `a` or `b` can still have values there.
    let has_list = down.is_not_null();
    let explode = ExplodeOptions {
        empty_as_null: false,
        keep_nulls: false,
    };
    let lengths: Vec<usize> = (down.downcast_iter().flat_map(|lists| lists.iter()))
        .map(|list| list.map_or(0, |list| list.len()))
        .collect();
    let values_of = |x: &Series| {
        let x = match x.len() {
            1 => x.new_from_index(0, down.len()),
            _ => x.clone(),
        };
        if matches!(x.dtype(), DataType::List(_)) {
            return x.filter(&has_list)?.explode(explode);
        }
        let rows = (lengths.iter().enumerate())
            .flat_map(|(row, &length)| std::iter::repeat_n(row as IdxSize, length))
            .collect();
        x.take(&IdxCa::from_vec(PlSmallStr::EMPTY, rows))
    };
    let values = down.clone().into_series();
    let values = toward_zero(&values_of(&values)?, &values_of(a)?, &values_of(b)?, part)?;

    let values = values.rechunk().chunks()[0].clone();
    let lists = LargeListArray::new(
        LargeListArray::default_datatype(values.dtype().clone()),
        OffsetsBuffer::from(Offsets::try_from_lengths(lengths.into_iter())?),
        values,
        down.rechunk_validity(),
    );
    Ok(ListChunked::with_chunk(down.name().clone(), lists).into_series())
}

fn expr_toward_zero(rounded_down: Expr, a: Expr, b: Expr, part: Part) -> Expr {
    let mut expr = map_multiple(
        move |columns: &mut [Column]| {
            let [a, b, down] = columns else {
                unreachable!()
            };
            let out = toward_zero(
                down.as_materialized_series(),
                a.as_materialized_series(),
                b.as_materialized_series(),
                part,
            )?;
            Ok(out.with_name(a.name().clone()).into_column())
        },
        [a, b, rounded_down],
        // The type of literals on both sides is still open here, and polars panics if it stays so. It doesn't know
        // that of a Boolean and a literal like 2.5 at all.
        |_, fields| {
            let dtype = fields[2].dtype().clone();
            let dtype = dtype
                .materialize_unknown(false)
                .unwrap_or(DataType::Float64);
            Ok(Field::new(fields[0].name().clone(), dtype))
        },
    );
    // What `explain` shows.
    if let Expr::AnonymousFunction { fmt_str, .. } = &mut expr {
        **fmt_str = PlSmallStr::from_static(match part {
            Part::Quotient => "div",
            Part::Remainder => "rem",
        });
    }
    expr
}

expr_fn!(polars_expr_trunc_div(a: Expr, b: Expr) => {
    expr_toward_zero(a.clone().floor_div(b.clone()), a, b, Part::Quotient)
});
expr_fn!(polars_expr_trunc_rem(a: Expr, b: Expr) => {
    expr_toward_zero(a.clone() % b.clone(), a, b, Part::Remainder)
});
