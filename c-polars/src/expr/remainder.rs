//! The remainder of Julia, of a division that rounds toward zero. polars has this division, but only the remainder of one that
//! rounds down, which is corrected here, in a single pass over the values.

use polars_core::utils::polars_arrow::offset::{Offsets, OffsetsBuffer};

use super::*;

/// The correction of a remainder that is rounded down. It is also called for the values under a null.
trait Remainder: Sized {
    fn toward_zero(down: Self, a: Self, b: Self) -> Self;
}

macro_rules! remainder {
    ($($t:ty),*: |$down:ident, $a:ident, $b:ident| $remainder:expr) => {$(
        impl Remainder for $t {
            #[inline(always)]
            fn toward_zero($down: Self, $a: Self, $b: Self) -> Self {
                $remainder
            }
        }
    )*};
}
remainder!(i8, i16, i32, i64, i128: |down, a, b|
    // `down` has the sign of `b`, so this can't overflow.
    if down != 0 && (down < 0) != (a < 0) { down - b } else { down }
);
remainder!(f32, f64: |down, a, b|
    // How polars computes it, which is less exact than `a % b`. With the same signs, its own result stays.
    if (a < 0.0) == (b < 0.0) { down } else { a - (a / b).trunc() * b }
);

/// [`Remainder::toward_zero`] for each row, where `a` and `b` can have a single value for all of them.
fn corrected<T>(rounded_down: &Series, a: &Series, b: &Series) -> PolarsResult<Series>
where
    T: PolarsNumericType,
    T::Native: Remainder,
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
        (&[a], &[b]) => rows.map(|&x| Remainder::toward_zero(x, a, b)).collect(),
        (a, &[b]) => rows
            .zip(a)
            .map(|(&x, &a)| Remainder::toward_zero(x, a, b))
            .collect(),
        (&[a], b) => rows
            .zip(b)
            .map(|(&x, &b)| Remainder::toward_zero(x, a, b))
            .collect(),
        (a, b) => (rows.zip(a).zip(b))
            .map(|((&x, &a), &b)| Remainder::toward_zero(x, a, b))
            .collect(),
    };
    // polars has made a null of every row with a null or with a division by zero.
    let values = T::Array::from_vec(values).with_validity_typed(down.validity().cloned());
    Ok(ChunkedArray::<T>::with_chunk(rounded_down.name().clone(), values).into_series())
}

/// The remainder of `a` and `b`, which polars has `rounded_down`. This also goes for the values of lists and arrays
/// and for the fields of structs, where either side can also have one number for each row.
fn toward_zero(rounded_down: &Series, a: &Series, b: &Series) -> PolarsResult<Series> {
    macro_rules! corrected {
        ($t:ty) => {
            corrected::<$t>(rounded_down, a, b)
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
        DataType::List(_) => lists_toward_zero(rounded_down.list()?, a, b),
        DataType::Array(inner, _) => {
            let as_list = |x: &Series| match x.dtype() {
                DataType::Array(inner, _) => x.cast(&DataType::List(inner.clone())),
                _ => Ok(x.clone()),
            };
            let down = rounded_down.cast(&DataType::List(inner.clone()))?;
            lists_toward_zero(down.list()?, &as_list(a)?, &as_list(b)?)?.cast(rounded_down.dtype())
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
                    (Some(a), Some(b)) => toward_zero(down, &a, &b),
                    _ => Ok(down.clone()),
                })
                .collect::<PolarsResult<Vec<_>>>()?;
            let out = StructChunked::from_series(down.name().clone(), down.len(), fields.iter())?;
            Ok(out
                .with_outer_validity(down.rechunk_validity())
                .into_series())
        }
        dtype => polars_bail!(
            InvalidOperation: "`%` isn't supported for dtype `{dtype}`"
        ),
    }
}

/// [`toward_zero`] for all values of the lists at once.
fn lists_toward_zero(down: &ListChunked, a: &Series, b: &Series) -> PolarsResult<Series> {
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
    let values = toward_zero(&values_of(&values)?, &values_of(a)?, &values_of(b)?)?;

    let values = values.rechunk().chunks()[0].clone();
    let lists = LargeListArray::new(
        LargeListArray::default_datatype(values.dtype().clone()),
        OffsetsBuffer::from(Offsets::try_from_lengths(lengths.into_iter())?),
        values,
        down.rechunk_validity(),
    );
    Ok(ListChunked::with_chunk(down.name().clone(), lists).into_series())
}

fn remainder(a: Expr, b: Expr) -> Expr {
    let rounded_down = a.clone() % b.clone();
    let mut expr = map_multiple(
        move |columns: &mut [Column]| {
            let [a, b, down] = columns else {
                unreachable!()
            };
            let out = toward_zero(
                down.as_materialized_series(),
                a.as_materialized_series(),
                b.as_materialized_series(),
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
        **fmt_str = PlSmallStr::from_static("rem");
    }
    expr
}

expr_fn!(polars_expr_trunc_rem(a: Expr, b: Expr) => remainder(a, b));
