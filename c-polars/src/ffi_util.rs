use std::ffi::c_void;
use std::num::NonZeroUsize;

use polars::prelude::*;
use polars_core::utils::polars_arrow::ffi;

use crate::types::{polars_dataframe_t, polars_expr_t, polars_series_t};
use crate::Failed;

/// The callback provided for display functions, returns -1 on error.
pub(crate) type IOCallback =
    unsafe extern "C" fn(user: *const c_void, data: *const u8, len: usize) -> isize;

/// Reads a `(ptr-array, n)` of borrowed `polars_expr_t` handles into an owned `Vec<Expr>` (each
/// `Expr` is cloned; the handles remain owned by the caller). The shared convention for passing
/// `Vec<Expr>`-shaped arguments across the C ABI.
///
/// `n == 0` short-circuits without touching `exprs`, since `slice::from_raw_parts` requires a
/// non-null aligned pointer even for length 0 and callers may pass null/dangling for an empty list.
pub(crate) unsafe fn read_exprs(exprs: *const *const polars_expr_t, n: usize) -> Vec<Expr> {
    if n == 0 {
        return Vec::new();
    }
    std::slice::from_raw_parts(exprs, n)
        .iter()
        .map(|expr| (**expr).inner.clone())
        .collect()
}

/// The C form of a schema field. Its names end at the first NUL there, so a NUL in a name, as in the header
/// of a UTF-16 file read as UTF-8, is a U+10FFFF, which Julia changes back (`_name` in `arrow/schema.jl`).
pub(crate) fn export_field(field: ArrowField) -> ffi::ArrowSchema {
    fn rename(mut field: ArrowField) -> ArrowField {
        if field.name.contains('\0') {
            field.name = field.name.replace('\0', "\u{10FFFF}").into();
        }
        field.dtype = match field.dtype {
            ArrowDataType::Struct(fields) => {
                ArrowDataType::Struct(fields.into_iter().map(rename).collect())
            }
            ArrowDataType::LargeList(item) => ArrowDataType::LargeList(Box::new(rename(*item))),
            ArrowDataType::FixedSizeList(item, width) => {
                ArrowDataType::FixedSizeList(Box::new(rename(*item)), width)
            }
            ArrowDataType::Map(entries, is_sorted) => {
                ArrowDataType::Map(Box::new(rename(*entries)), is_sorted)
            }
            dtype => dtype,
        };
        field
    }
    ffi::export_field_to_c(&rename(field))
}

/// Reads a `(ptr-array, n)` of borrowed `polars_series_t` handles into an owned `Vec<Column>`
/// (each `Series` is cloned -- an `Arc`-refcount bump, not a data copy -- then converted via
/// `.into_column()`; the handles remain owned by the caller). `Column`s,
/// as that is what `DataFrame::hstack` takes.
///
/// `n == 0` short-circuits without touching `series` (see `read_exprs` for why).
pub(crate) unsafe fn read_series(series: *const *mut polars_series_t, n: usize) -> Vec<Column> {
    if n == 0 {
        return Vec::new();
    }
    std::slice::from_raw_parts(series, n)
        .iter()
        .map(|s| (**s).inner.clone().into_column())
        .collect()
}

/// Reads a `(ptrs, lens, n)` triple of UTF-8 byte slices into a `Vec<PlSmallStr>`, the shared
/// convention for passing plain column-name lists (as opposed to `Vec<Expr>`) across the C ABI.
pub(crate) unsafe fn read_names(
    ptrs: *const *const u8,
    lens: *const usize,
    n: usize,
) -> Result<Vec<PlSmallStr>, std::str::Utf8Error> {
    // `slice::from_raw_parts` requires a non-null, aligned pointer even for len 0, and callers may
    // legitimately pass a null/dangling pointer for an empty list -- so short-circuit here.
    if n == 0 {
        return Ok(Vec::new());
    }
    let ptrs = std::slice::from_raw_parts(ptrs, n);
    let lens = std::slice::from_raw_parts(lens, n);
    ptrs.iter()
        .zip(lens.iter())
        .map(|(&p, &len)| read_str(p, len).map(PlSmallStr::from_str))
        .collect()
}

/// Reads an `n`-element boolean mask supplied by the caller. Rust considers any byte other than
/// `0`/`1` in a `bool` to be UB, so we read the buffer as `u8` and normalize (`!= 0`) rather than
/// materializing a `&[bool]` directly. `n == 0` short-circuits (see `read_names` for why).
pub(crate) unsafe fn read_bool_mask(ptr: *const bool, n: usize) -> Vec<bool> {
    if n == 0 {
        return Vec::new();
    }
    std::slice::from_raw_parts(ptr.cast::<u8>(), n)
        .iter()
        .map(|&b| b != 0)
        .collect()
}

/// Reads an `n`-element `i64` array supplied by the caller (e.g. `Selector::ByIndex`'s column
/// indices). `n == 0` short-circuits (see `read_names` for why).
pub(crate) unsafe fn read_i64_array(ptr: *const i64, n: usize) -> Vec<i64> {
    if n == 0 {
        return Vec::new();
    }
    std::slice::from_raw_parts(ptr, n).to_vec()
}

/// Reads an `n`-element `f64` array supplied by the caller (e.g. `cut`/`qcut`'s `breaks`/`probs`,
/// passed by value rather than as `Expr`s). Modeled on `read_i64_array`; `n == 0` short-circuits
/// (see `read_names` for why).
pub(crate) unsafe fn read_f64_array(ptr: *const f64, n: usize) -> Vec<f64> {
    if n == 0 {
        return Vec::new();
    }
    std::slice::from_raw_parts(ptr, n).to_vec()
}

/// Reads a required `(ptr, len)` UTF-8 string. `len == 0` yields `""` without dereferencing `ptr`
/// (see `read_names` for why). Unlike `unwrap_or_default()`, invalid UTF-8 surfaces as an error
/// rather than being silently coerced to `""`.
pub(crate) unsafe fn read_str<'a>(
    ptr: *const u8,
    len: usize,
) -> Result<&'a str, std::str::Utf8Error> {
    if len == 0 {
        return Ok("");
    }
    std::str::from_utf8(std::slice::from_raw_parts(ptr, len))
}

/// Reads an optional `(ptr, len)` string: a null pointer means `None`, the shared convention for
/// optional strings across the C ABI (mirroring the nullable-pointer convention already used for
/// optional scalars, e.g. `polars_expr_sample_n`'s `seed`). An empty string is `Some("")`: a caller
/// may well ask for an empty separator, suffix or name.
pub(crate) unsafe fn read_opt_str(
    ptr: *const u8,
    len: usize,
) -> Result<Option<PlSmallStr>, std::str::Utf8Error> {
    if ptr.is_null() {
        return Ok(None);
    }
    read_str(ptr, len).map(|s| Some(PlSmallStr::from_str(s)))
}

/// Reads a length of time, such as `"1d12h"`.
pub(crate) unsafe fn read_duration(ptr: *const u8, len: usize) -> Result<Duration, Failed> {
    Ok(Duration::try_parse(read_str(ptr, len)?)?)
}

/// Reads the name of a time zone, or null for none.
pub(crate) unsafe fn read_time_zone(
    ptr: *const u8,
    len: usize,
) -> Result<Option<TimeZone>, Failed> {
    Ok(TimeZone::opt_try_new(read_opt_str(ptr, len)?)?)
}

/// Reads a schema, which is that of a frame whose rows don't matter, or null for none.
pub(crate) unsafe fn read_schema(df: *const polars_dataframe_t) -> Option<SchemaRef> {
    df.as_ref().map(|df| df.inner.schema().clone())
}

/// Reads how many rows to infer the schema of a JSON file from, or null for all of them.
pub(crate) unsafe fn read_rows_to_infer(n: *const usize) -> Result<Option<NonZeroUsize>, Failed> {
    match n.as_ref() {
        Some(&n) => match NonZeroUsize::new(n) {
            Some(n) => Ok(Some(n)),
            None => Err("infer_schema_length must be positive".into()),
        },
        None => Ok(None),
    }
}

/// A number of rows for polars. No frame has more of them than an `IdxSize`.
pub(crate) fn row_count(n: usize) -> IdxSize {
    IdxSize::try_from(n).unwrap_or(IdxSize::MAX)
}

/// `length` rows from `offset` on, which counts from the end if it is negative.
pub(crate) fn rows(offset: i64, length: usize) -> Slice {
    // polars has an error for a slice that ends after `i64::MAX`.
    let length = length.min((i64::MAX - offset.max(0)) as usize);
    Slice::new(offset, Some(length)).unwrap_or(Slice::EMPTY)
}

/// How to sort by several expressions, with a value in `descending` and `nulls_last` for each.
pub(crate) fn sort_options(
    descending: Vec<bool>,
    nulls_last: Vec<bool>,
    maintain_order: bool,
) -> SortMultipleOptions {
    SortMultipleOptions {
        descending,
        nulls_last,
        maintain_order,
        multithreaded: true,
        limit: None,
    }
}

/// Builds a `Selector::ByName` from a name list (always `Some`, for methods that take a plain
/// `Selector` rather than an `Option`).
pub(crate) fn selector_by_name(names: Vec<PlSmallStr>, strict: bool) -> Selector {
    Selector::ByName {
        names: names.into(),
        strict,
    }
}

/// Builds a `Selector::ByName` from a name list, or `None` if the list is empty (matching the
/// "no subset specified" convention several LazyFrame methods use for `Option<Selector>`).
pub(crate) fn selector_by_name_opt(names: Vec<PlSmallStr>, strict: bool) -> Option<Selector> {
    if names.is_empty() {
        None
    } else {
        Some(Selector::ByName {
            names: names.into(),
            strict,
        })
    }
}

/// A `std::io::Write` adapter over a caller-supplied C callback (the `user` context pointer plus
/// the function). It holds a raw `*const c_void` and so is `!Send`/`!Sync` -- deliberately: the
/// callback reaches back into the caller's runtime (the Julia GC heap), which must only be touched
/// from the thread that made the call. The write paths that use it (`write_*`, `show`) run the
/// writer synchronously on the calling thread; the *sink* pipeline, which can write from worker
/// threads, writes to a filesystem path instead of a callback, so no `Send` writer is ever needed.
/// Keep it that way: never hand a `UserIOCallback` to an API that may move it across threads.
pub(crate) struct UserIOCallback(pub(crate) IOCallback, pub(crate) *const c_void);

impl std::io::Write for UserIOCallback {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        let n = unsafe { self.0(self.1, buf.as_ptr(), buf.len()) };
        if n < 0 {
            Err(std::io::Error::other("user callback error"))
        } else if (n as usize) > buf.len() {
            // A callback claiming to have written more than it was given is a bug on the caller's
            // side; reject it rather than fabricating an out-of-range write count that would
            // violate the `Write` contract and confuse `write_all`.
            Err(std::io::Error::other(
                "user callback reported a write longer than the buffer",
            ))
        } else {
            Ok(n as usize)
        }
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}
