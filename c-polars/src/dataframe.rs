use std::ffi::c_void;
use std::io::Write;

use either::Either;
use polars::prelude::*;
use polars_core::utils::polars_arrow as arrow;
use polars_core::utils::polars_arrow::array::StructArray;
use polars_core::utils::polars_arrow::ffi;
use polars_core::utils::polars_arrow::ffi::{ArrowArray, ArrowSchema};

use crate::ffi_util::*;
use crate::series::make_series;
use crate::types::*;
use crate::{guard_error, polars_error_t};

#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_size(
    df: *mut polars_dataframe_t,
    rows: *mut usize,
    cols: *mut usize,
) {
    let df = &(*df).inner;
    *rows = df.height();
    *cols = df.width();
}

/// Whether two frames have the same names and values, where a null is equal to a null and NaN to NaN. An integer
/// can be equal to one of another type, or to a float.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_equals(
    a: *const polars_dataframe_t,
    b: *const polars_dataframe_t,
    out: *mut bool,
) -> *const polars_error_t {
    guard_error(|| {
        *out = (*a).inner.equals_missing(&(*b).inner);
        Ok(())
    })
}

/// Creates a DataFrame from an ArrowArray + ArrowSchema pair per the Arrow C Data Interface.
///
/// # Safety
/// `cfield` must be a valid `ArrowSchema` per the C Data Interface. `carray` must be a valid
/// `ArrowArray` per the C Data Interface, and **ownership of it transfers to this call**: the
/// caller must not release it. It is released either via the resulting DataFrame's destructor
/// (`polars_dataframe_destroy`) on success, or before returning on failure -- `carray` is an
/// owned by-value local and polars-arrow's `impl Drop for ArrowArray` invokes its `release`
/// callback, so every early return below releases rather than leaks it. On the success path it is
/// moved into `import_array_from_c`, which likewise takes it by value.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_new_from_carrow(
    cfield: *const ArrowSchema,
    carray: ArrowArray,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(move || {
        // Safety: the field ptr is expected to be a valid pointer to an ArrowSchema according to
        // the C Data interface.
        let field = ffi::import_field_from_c(&*cfield)?;

        let array = ffi::import_array_from_c(carray, field.dtype.clone())?;

        // The caller is expected to provide a struct array (arrow format "+s") whose fields are
        // the dataframe's columns.
        let Some(sarray) = array.as_any().downcast_ref::<StructArray>() else {
            return Err(format!(
                "expected a struct array (arrow format \"+s\") whose fields are the dataframe's columns, got dtype {:?}",
                array.dtype()
            ).into());
        };

        let df = DataFrame::try_from(sarray.clone())?;

        *out = make_dataframe(df);
        Ok(())
    })
}

/// Returns a ArrowSchema describing the dataframe's schema according to Arrow C Data interface.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_schema(
    df: *mut polars_dataframe_t,
    out: *mut ArrowSchema,
) -> *const polars_error_t {
    guard_error(|| {
        let schema = (*df).inner.schema().to_arrow(CompatLevel::newest());
        let structfield = arrow::datatypes::Field::new(
            "polars.dataframe".into(),
            arrow::datatypes::ArrowDataType::Struct(schema.iter_values().cloned().collect()),
            false,
        );
        out.write(export_field(structfield));
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_new_from_series(
    series: *const *mut polars_series_t,
    nseries: usize,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        // As in `read_names`, the pointer may be null for an empty list.
        let series: Vec<Column> = if nseries == 0 {
            Vec::new()
        } else {
            let slice: &[*mut polars_series_t] = std::slice::from_raw_parts(series, nseries);
            slice
                .iter()
                .enumerate()
                .map(|(i, s)| {
                    let s = (**s).inner.clone();
                    // Preserve the Series' own name; only synthesize `column_i` for genuinely unnamed
                    // inputs (duplicate names then surface as a `DataFrame::new` error, as they should).
                    if s.name().is_empty() {
                        Column::new(format!("column_{i}").into(), s)
                    } else {
                        s.into_column()
                    }
                })
                .collect()
        };
        let height = series.first().map_or(0, |s| s.len());
        let df = DataFrame::new(height, series)?;
        *out = make_dataframe(df);
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_destroy(df: *mut polars_dataframe_t) {
    Opaque::destroy(df);
}

#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_show(
    df: *mut polars_dataframe_t,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    guard_error(|| {
        let df = &(*df).inner;
        let mut w = UserIOCallback(callback, user);
        write!(w, "{df}")?;
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_get(
    df: *mut polars_dataframe_t,
    name: *const u8,
    len: usize,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t {
    guard_error(|| {
        let name = read_str(name, len)?;

        let df = &(*df).inner;
        let column = df.column(name)?;

        *out = make_series(column.as_materialized_series().clone());

        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_lazy(
    df: *mut polars_dataframe_t,
) -> *mut polars_lazy_frame_t {
    let df = &(*df).inner;
    make_lazy_frame(df.clone().lazy())
}

#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_upsample(
    df: *mut polars_dataframe_t,
    by_names: *const *const u8,
    by_lens: *const usize,
    n_by: usize,
    time_column: *const u8,
    time_column_len: usize,
    every: *const u8,
    every_len: usize,
    stable: bool,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let by = read_names(by_names, by_lens, n_by)?;
        let time_column = read_str(time_column, time_column_len)?;
        let every = read_duration(every, every_len)?;

        let result = if stable {
            (*df).inner.upsample_stable(by, time_column, every)
        } else {
            (*df).inner.upsample(by, time_column, every)
        };
        *out = make_dataframe(result?);
        Ok(())
    })
}

/// Splits `df` into one frame per distinct value of the `names` columns. `out` receives an array of
/// `out_len` frames. Each is the caller's, and the array itself is freed by
/// [`polars_dataframe_array_free`].
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_partition_by(
    df: *mut polars_dataframe_t,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    maintain_order: bool,
    include_key: bool,
    out: *mut *mut *mut polars_dataframe_t,
    out_len: *mut usize,
) -> *const polars_error_t {
    guard_error(|| {
        let names = read_names(names, lens, n)?;
        let df = &(*df).inner;
        let frames = if maintain_order {
            df.partition_by_stable(names, include_key)
        } else {
            df.partition_by(names, include_key)
        }?;
        let handles: Box<[_]> = frames.into_iter().map(make_dataframe).collect();
        *out_len = handles.len();
        *out = Box::into_raw(handles).cast();
        Ok(())
    })
}

/// Frees an array of [`polars_dataframe_partition_by`], but not the frames in it.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_array_free(
    frames: *mut *mut polars_dataframe_t,
    n: usize,
) {
    if !frames.is_null() {
        drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(frames, n)));
    }
}

/// Attaches loose `Series` as new columns. A length mismatch between `series` and `df`'s existing
/// height, or a name collision with an existing column (or between two of the given `series`
/// themselves), raises a `PolarsError`.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_hstack(
    df: *mut polars_dataframe_t,
    series: *const *mut polars_series_t,
    n: usize,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let columns = read_series(series, n);
        let result = (*df).inner.hstack(&columns)?;
        *out = make_dataframe(result);
        Ok(())
    })
}

/// Stacks `other`'s rows beneath `df`'s. Does no supertype casting: a column-count/dtype mismatch
/// between `df` and `other` raises a `PolarsError`.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_vstack(
    df: *mut polars_dataframe_t,
    other: *mut polars_dataframe_t,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let result = (*df).inner.vstack(&(*other).inner)?;
        *out = make_dataframe(result);
        Ok(())
    })
}

/// Transposes rows and columns. `keep_names_as`, if given, names a new first column holding the
/// original column names. `new_col_names`, if given (a zero-length array counts as omitted), sets
/// the transposed frame's column names explicitly; otherwise they are auto-generated
/// (`"column_N"`). Setting an existing column's *values* as the new names is not supported. A
/// `new_col_names` of the wrong length (relative to `df`'s original column count) raises a
/// `ShapeMismatch` `PolarsError`.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_transpose(
    df: *mut polars_dataframe_t,
    keep_names_as: *const u8,
    keep_names_as_len: usize,
    new_col_names: *const *const u8,
    new_col_names_lens: *const usize,
    n_new_col_names: usize,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let keep_names_as = read_opt_str(keep_names_as, keep_names_as_len)?;
        let names = read_names(new_col_names, new_col_names_lens, n_new_col_names)?;
        let new_col_names = if names.is_empty() {
            None
        } else {
            Some(Either::Right(
                names.into_iter().map(|s| s.to_string()).collect(),
            ))
        };
        let result = (*df)
            .inner
            .clone()
            .transpose(keep_names_as.as_deref(), new_col_names)?;
        *out = make_dataframe(result);
        Ok(())
    })
}

/// Converts the `names` columns, or all of them if `all_columns`, to one column of 0 and 1 for each of
/// their values.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_dataframe_to_dummies(
    df: *mut polars_dataframe_t,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    all_columns: bool,
    separator: *const u8,
    separator_len: usize,
    drop_first: bool,
    drop_nulls: bool,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let names = read_names(names, lens, n)?;
        let separator = read_opt_str(separator, separator_len)?;
        let separator = separator.as_deref();
        let df = &(*df).inner;
        let result = if all_columns {
            df.to_dummies(separator, drop_first, drop_nulls)
        } else {
            let names = names.iter().map(|name| name.as_str()).collect();
            df.columns_to_dummies(names, separator, drop_first, drop_nulls)
        };
        *out = make_dataframe(result?);
        Ok(())
    })
}

/// Samples `n` rows. Without a `seed`, they are others every time. Without `shuffle`, their order is
/// whatever is fastest.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_sample_n(
    df: *mut polars_dataframe_t,
    n: usize,
    with_replacement: bool,
    shuffle: *const bool,
    seed: *const u64,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let shuffle = shuffle.as_ref().copied();
        let seed = seed.as_ref().copied();
        let result = (*df)
            .inner
            .sample_n_literal(n, with_replacement, shuffle, seed);
        *out = make_dataframe(result?);
        Ok(())
    })
}

/// A mask of the rows that are equal to another one, or of those that are not if `unique`.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_is_duplicated(
    df: *mut polars_dataframe_t,
    unique: bool,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t {
    guard_error(|| {
        let df = &(*df).inner;
        let mask = if unique {
            df.is_unique()
        } else {
            df.is_duplicated()
        }?;
        *out = make_series(mask.into_series());
        Ok(())
    })
}

/// An estimation of the total (heap) allocated size of the frame, in bytes.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_estimated_size(
    df: *mut polars_dataframe_t,
    out: *mut usize,
) -> *const polars_error_t {
    guard_error(|| {
        *out = (*df).inner.estimated_size(false);
        Ok(())
    })
}

/// A frame with each column in a single chunk.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_rechunk(
    df: *mut polars_dataframe_t,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let mut df = (*df).inner.clone();
        df.rechunk_mut_par();
        *out = make_dataframe(df);
        Ok(())
    })
}

/// A hash of each row, as a series of `UInt64`.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_hash_rows_with_seed(
    df: *mut polars_dataframe_t,
    seed: u64,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t {
    guard_error(|| {
        let state = PlSeedableRandomStateQuality::seed_from_u64(seed);
        let mut df = (*df).inner.clone();
        *out = make_series(df.hash_rows(Some(state))?.into_series());
        Ok(())
    })
}

/// The same with `k0` as the seed, the function that libpolars 0.18 has. Remove it once 0.19 is released.
#[no_mangle]
#[allow(unused_variables)]
pub unsafe extern "C" fn polars_dataframe_hash_rows(
    df: *mut polars_dataframe_t,
    k0: u64,
    k1: u64,
    k2: u64,
    k3: u64,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t {
    polars_dataframe_hash_rows_with_seed(df, k0, out)
}

/// The columns as one of structs, called `name`.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_to_struct(
    df: *mut polars_dataframe_t,
    name: *const u8,
    len: usize,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t {
    guard_error(|| {
        let name = PlSmallStr::from_str(read_str(name, len)?);
        *out = make_series((*df).inner.clone().into_struct(name).into_series());
        Ok(())
    })
}

/// Another handle to the same columns.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_clone(
    df: *mut polars_dataframe_t,
) -> *mut polars_dataframe_t {
    make_dataframe((*df).inner.clone())
}
