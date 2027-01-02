use std::ffi::c_void;

use polars::prelude::*;
use polars_core::utils::polars_arrow::array::BooleanArray;
use polars_core::utils::polars_arrow::bitmap::Bitmap;
use polars_core::utils::polars_arrow::ffi::{self, ArrowArray, ArrowSchema};

use crate::ffi_util::*;
use crate::{guard_error, polars_error_t, types::*, value::polars_value_type_t};

pub(crate) fn make_series(series: Series) -> *mut polars_series_t {
    polars_series_t { inner: series }.into_handle()
}

#[no_mangle]
pub unsafe extern "C" fn polars_series_destroy(series: *mut polars_series_t) {
    Opaque::destroy(series);
}

#[no_mangle]
pub unsafe extern "C" fn polars_series_type(series: *mut polars_series_t) -> polars_value_type_t {
    polars_value_type_t::from_dtype((*series).inner.dtype())
}

#[no_mangle]
pub unsafe extern "C" fn polars_series_length(series: *mut polars_series_t) -> usize {
    (*series).inner.len()
}

#[no_mangle]
pub unsafe extern "C" fn polars_series_null_count(series: *mut polars_series_t) -> usize {
    // Not `Series::null_count`: what polars 0.55 stores for the result of `is_in` on a list or struct
    // column with a null is 0, while its bitmap does have the null. Tested in `is_in.jl`.
    let chunks = (*series).inner.chunks();
    chunks.iter().map(|chunk| chunk.null_count()).sum()
}

#[no_mangle]
pub unsafe extern "C" fn polars_series_schema(
    series: *mut polars_series_t,
    out: *mut ArrowSchema,
) -> *const polars_error_t {
    guard_error(|| {
        out.write(export_field(
            (*series).inner.field().to_arrow(CompatLevel::newest()),
        ));
        Ok(())
    })
}

/// Exports the series' data as a single Arrow C Data Interface `ArrowArray`, collapsing the
/// series to one chunk first if necessary. The returned `ArrowArray` is self-contained (owns its
/// buffers via the release callback) and can outlive `series` -- the caller takes ownership and
/// must eventually invoke `.release` exactly once.
#[no_mangle]
pub unsafe extern "C" fn polars_series_export_carray(
    series: *mut polars_series_t,
    out: *mut ArrowArray,
) -> *const polars_error_t {
    guard_error(|| {
        let rechunked = (*series).inner.rechunk();
        let Some(chunk) = rechunked.chunks().first() else {
            return Err("series has no chunks to export".into());
        };
        out.write(ffi::export_array_to_c(chunk.to_boxed()));
        Ok(())
    })
}

/// Returns whether or not the value at index `index` is null, return false if the index is out of
/// bounds.
#[no_mangle]
pub unsafe extern "C" fn polars_series_is_null(series: *mut polars_series_t, index: usize) -> bool {
    match (*series).inner.get(index) {
        Ok(AnyValue::Null) => true,
        Ok(_) => false,
        Err(_) => false,
    }
}

/// Returns a new owned series holding a zero-copy (Arc-refcount clone) slice of `length` elements
/// starting at `offset`.
#[no_mangle]
pub unsafe extern "C" fn polars_series_slice(
    series: *mut polars_series_t,
    offset: i64,
    length: usize,
) -> *mut polars_series_t {
    make_series((*series).inner.slice(rows(offset, length)))
}

/// Borrowed pointer into the series' name, valid only as long as `series` is alive.
#[no_mangle]
pub unsafe extern "C" fn polars_series_name(
    series: *mut polars_series_t,
    out: *mut *const u8,
) -> usize {
    let name = (*series).inner.name();
    *out = name.as_ptr();
    name.len()
}

#[no_mangle]
pub unsafe extern "C" fn polars_series_get(
    series: *mut polars_series_t,
    index: usize,
    out: *mut *mut polars_value_t,
) -> *const polars_error_t {
    guard_error(|| {
        let value = (*series).inner.get(index)?;
        *out = make_value(value);
        Ok(())
    })
}

macro_rules! gen_series_get {
    ($n: ident, $t: ident, $rt: ident) => {
        #[no_mangle]
        pub unsafe extern "C" fn $n(
            series: *mut polars_series_t,
            index: usize,
            out: *mut $t,
        ) -> *const polars_error_t {
            guard_error(|| match (*series).inner.get(index)? {
                AnyValue::$rt(value) => {
                    *out = value;
                    Ok(())
                }
                // Reached both when the element's dtype is not `$rt` and when it is null (the
                // Julia side checks `polars_series_is_null` first, so the latter is a direct-ABI
                // caller's path) -- name both the expectation and what was actually there.
                other => Err(format!(
                    "expected a {} value at index {index}, got {other:?}",
                    stringify!($rt),
                )
                .into()),
            })
        }
    };
}

gen_series_get!(polars_series_get_bool, bool, Boolean);
gen_series_get!(polars_series_get_u8, u8, UInt8);
gen_series_get!(polars_series_get_u16, u16, UInt16);
gen_series_get!(polars_series_get_u32, u32, UInt32);
gen_series_get!(polars_series_get_u64, u64, UInt64);
gen_series_get!(polars_series_get_i8, i8, Int8);
gen_series_get!(polars_series_get_i16, i16, Int16);
gen_series_get!(polars_series_get_i32, i32, Int32);
gen_series_get!(polars_series_get_i64, i64, Int64);
gen_series_get!(polars_series_get_f32, f32, Float32);
gen_series_get!(polars_series_get_f64, f64, Float64);

unsafe fn copy_values<T: PolarsNumericType>(
    values: *const c_void,
    validity: Option<Bitmap>,
    len: usize,
) -> Series
where
    ChunkedArray<T>: IntoSeries,
{
    let values = match len {
        0 => Vec::new(), // the pointer may be null
        _ => std::slice::from_raw_parts(values.cast::<T::Native>(), len).to_vec(),
    };
    ChunkedArray::<T>::from_vec_validity(PlSmallStr::EMPTY, values, validity).into_series()
}

/// A numeric or Boolean series copied from the caller's memory. `valid` has one byte per value, zero
/// for a null; it is itself null if there are no nulls.
///
/// It has to be a copy, because a function may reuse its output buffer for the next call.
///
/// This exists because an aggregation calls the function once per group, and a round trip through
/// Arrow costs far more than copying a few values.
#[no_mangle]
pub unsafe extern "C" fn polars_series_new_primitive(
    value_type: polars_value_type_t,
    values: *const c_void,
    valid: *const bool,
    len: usize,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t {
    use polars_value_type_t::*;
    guard_error(|| {
        let validity = (!valid.is_null()).then(|| Bitmap::from(read_bool_mask(valid, len)));
        let series = match value_type {
            PolarsValueTypeInt8 => copy_values::<Int8Type>(values, validity, len),
            PolarsValueTypeInt16 => copy_values::<Int16Type>(values, validity, len),
            PolarsValueTypeInt32 => copy_values::<Int32Type>(values, validity, len),
            PolarsValueTypeInt64 => copy_values::<Int64Type>(values, validity, len),
            PolarsValueTypeUInt8 => copy_values::<UInt8Type>(values, validity, len),
            PolarsValueTypeUInt16 => copy_values::<UInt16Type>(values, validity, len),
            PolarsValueTypeUInt32 => copy_values::<UInt32Type>(values, validity, len),
            PolarsValueTypeUInt64 => copy_values::<UInt64Type>(values, validity, len),
            PolarsValueTypeFloat32 => copy_values::<Float32Type>(values, validity, len),
            PolarsValueTypeFloat64 => copy_values::<Float64Type>(values, validity, len),
            PolarsValueTypeBoolean => {
                let values = BooleanArray::from_slice(read_bool_mask(values.cast(), len));
                let array = values.with_validity(validity);
                BooleanChunked::with_chunk(PlSmallStr::EMPTY, array).into_series()
            }
            other => return Err(format!("{other:?} is neither numeric nor Boolean").into()),
        };
        *out = make_series(series);
        Ok(())
    })
}

/// Whether two series have the same values and, if asked for, the same type and name.
#[no_mangle]
pub unsafe extern "C" fn polars_series_equals(
    a: *mut polars_series_t,
    b: *mut polars_series_t,
    check_dtypes: bool,
    check_names: bool,
    null_equal: bool,
    out: *mut bool,
) -> *const polars_error_t {
    guard_error(|| {
        let (a, b) = (&(*a).inner, &(*b).inner);
        *out = if (check_dtypes && a.dtype() != b.dtype()) || (check_names && a.name() != b.name())
        {
            false
        } else if null_equal {
            a.equals_missing(b)
        } else {
            a.equals(b)
        };
        Ok(())
    })
}

/// The number of chunks of `series`. Writes the lengths of the first `n` to `lengths`.
#[no_mangle]
pub unsafe extern "C" fn polars_series_chunk_lengths(
    series: *mut polars_series_t,
    lengths: *mut usize,
    n: usize,
) -> usize {
    for (i, length) in (*series).inner.chunk_lengths().take(n).enumerate() {
        *lengths.add(i) = length;
    }
    (*series).inner.n_chunks()
}

/// The categories of an Enum, in order.
#[no_mangle]
pub unsafe extern "C" fn polars_series_enum_categories(
    series: *mut polars_series_t,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t {
    guard_error(|| {
        let series = &(*series).inner;
        let DataType::Enum(categories, _) = series.dtype() else {
            return Err(format!(
                "only an Enum has a list of categories, not a {}",
                series.dtype()
            )
            .into());
        };
        let categories = categories.categories().clone();
        *out = make_series(Series::from_arrow(
            series.name().clone(),
            categories.boxed(),
        )?);
        Ok(())
    })
}
