//! Rust-side smoke tests for the C ABI surface.
//!
//! These are deliberately about *safety*, not feature coverage (that lives in the Julia suite):
//! every case here exercises a path where a slip invokes undefined behaviour or aborts the
//! process. `cargo test` compiles the crate with the unit-test harness even though it is a
//! `cdylib`, so the `extern "C"` entry points are callable directly by their module paths.
#![allow(clippy::undocumented_unsafe_blocks)]

use std::collections::HashSet;
use std::ffi::c_void;
use std::sync::atomic::{AtomicPtr, AtomicUsize, Ordering};
use std::sync::{Condvar, Mutex};
use std::thread::ThreadId;
use std::time::Duration;

use polars::prelude::*;
use polars_core::utils::arrow::ffi::{ArrowArray, ArrowSchema};

use crate::dataframe::{
    polars_dataframe_array_free, polars_dataframe_destroy, polars_dataframe_lazy,
    polars_dataframe_partition_by, polars_dataframe_show, polars_dataframe_size,
    polars_dataframe_write_csv, polars_dataframe_write_ipc, polars_dataframe_write_json,
    polars_dataframe_write_ndjson, polars_lazy_frame_collect, polars_lazy_frame_select,
};
use crate::expr::{polars_expr_col, polars_expr_sum_horizontal};
use crate::ffi_util::{
    read_bool_mask, read_exprs, read_names, read_opt_str, read_str, UserIOCallback,
};
use crate::types::*;
use crate::udf::{
    polars_error_new, polars_expr_map_columns, polars_lazy_frame_collect_async,
    polars_series_new_primitive,
};
use crate::value::polars_value_type_t;
use crate::{guard_error, make_error, polars_error_message, polars_error_t};

/// A C-ABI write callback that appends into the `Vec<u8>` passed as `user`.
unsafe extern "C" fn collect_into_vec(user: *const c_void, data: *const u8, len: usize) -> isize {
    let buf = &mut *(user as *mut Vec<u8>);
    buf.extend_from_slice(std::slice::from_raw_parts(data, len));
    len as isize
}

unsafe fn error_message(err: *const polars_error_t) -> String {
    let mut data: *const u8 = std::ptr::null();
    let len = polars_error_message(err, &mut data);
    String::from_utf8_lossy(std::slice::from_raw_parts(data, len)).into_owned()
}

fn sample_frame() -> *mut polars_dataframe_t {
    let s = Column::new("x".into(), &[1i64, 2, 3]);
    make_dataframe(DataFrame::new(s.len(), vec![s]).unwrap())
}

#[test]
fn guard_error_turns_a_panic_into_an_error() {
    // The whole point of the panic guard: a panic inside must not unwind across `extern "C"`.
    let err = guard_error(|| panic!("boom from inside"));
    assert!(!err.is_null());
    unsafe {
        assert!(error_message(err).contains("boom from inside"));
        crate::polars_error_destroy(err);
    }

    // The success path passes its return value straight through.
    let ok = guard_error(std::ptr::null);
    assert!(ok.is_null());
}

#[test]
fn empty_slices_with_null_pointers_do_not_ub() {
    // `slice::from_raw_parts` requires a non-null aligned pointer even for len 0; the Julia side
    // may pass null/dangling for an empty list. These must short-circuit, not dereference.
    unsafe {
        assert!(read_exprs(std::ptr::null(), 0).is_empty());
        assert!(read_bool_mask(std::ptr::null(), 0).is_empty());
        assert_eq!(
            read_names(std::ptr::null(), std::ptr::null(), 0)
                .unwrap()
                .len(),
            0
        );
        assert_eq!(read_str(std::ptr::null(), 0).unwrap(), "");

        // ...and the same null/0 straight through a real entry point.
        let mut out: *const polars_expr_t = std::ptr::null();
        let err = polars_expr_sum_horizontal(std::ptr::null(), 0, true, &mut out);
        // polars rejects an empty horizontal fold -- but returns an error rather than crashing.
        assert!(!err.is_null());
        crate::polars_error_destroy(err);
    }
}

#[test]
fn read_str_rejects_invalid_utf8() {
    unsafe {
        let bad = [0xff_u8, 0xfe];
        assert!(read_str(bad.as_ptr(), bad.len()).is_err());
    }
}

#[test]
fn read_bool_mask_normalizes_non_0_1_bytes() {
    // Rust considers any byte other than 0/1 in a `bool` to be UB; `read_bool_mask` reads the
    // buffer as `u8` and normalizes via `!= 0` rather than reinterpreting it as `&[bool]`.
    unsafe {
        let bytes = [0u8, 1, 2, 255];
        let mask = read_bool_mask(bytes.as_ptr().cast::<bool>(), bytes.len());
        assert_eq!(mask, vec![false, true, true, true]);
    }
}

#[test]
fn read_opt_str_only_null_is_none() {
    unsafe {
        assert_eq!(read_opt_str(std::ptr::null(), 0).unwrap(), None);
        let s = b"hi";
        assert_eq!(read_opt_str(s.as_ptr(), 0).unwrap().as_deref(), Some(""));
        assert_eq!(read_opt_str(s.as_ptr(), 2).unwrap().as_deref(), Some("hi"));
    }
}

#[test]
fn read_opt_str_rejects_invalid_utf8() {
    unsafe {
        let bad = [0xff_u8, 0xfe];
        assert!(read_opt_str(bad.as_ptr(), bad.len()).is_err());
    }
}

#[test]
fn to_dtype_is_fallible_for_unencodable_types() {
    use polars_value_type_t::*;

    // encodable: a plain type code round-trips
    for code in [
        PolarsValueTypeInt64,
        PolarsValueTypeFloat64,
        PolarsValueTypeString,
        PolarsValueTypeBinary,
        PolarsValueTypeDate,
        PolarsValueTypeTime,
    ] {
        assert!(code.to_dtype().is_ok(), "{code:?} should be encodable");
    }

    // unencodable: needs parameters this enum cannot carry -> error, not a silent Unknown cast
    for code in [
        PolarsValueTypeDatetime,
        PolarsValueTypeDuration,
        PolarsValueTypeList,
        PolarsValueTypeStruct,
        PolarsValueTypeUnknown,
    ] {
        assert!(
            code.to_dtype().is_err(),
            "{code:?} must not silently cast to Unknown"
        );
    }
}

#[test]
fn end_to_end_select_collect_through_the_c_abi() {
    unsafe {
        let df = sample_frame();
        let lf = polars_dataframe_lazy(df);

        let mut col: *const polars_expr_t = std::ptr::null();
        let err = polars_expr_col(b"x".as_ptr(), 1, &mut col);
        assert!(err.is_null());

        let exprs = [col];
        polars_lazy_frame_select(lf, exprs.as_ptr(), exprs.len());

        let mut out: *mut polars_dataframe_t = std::ptr::null_mut();
        let err = polars_lazy_frame_collect(lf, polars_engine_t::PolarsEngineAuto, &mut out);
        assert!(err.is_null());

        let (mut rows, mut cols) = (0usize, 0usize);
        polars_dataframe_size(out, &mut rows, &mut cols);
        assert_eq!((rows, cols), (3, 1));

        crate::dataframe::polars_dataframe_destroy(df);
        crate::dataframe::polars_lazy_frame_destroy(lf);
        crate::dataframe::polars_dataframe_destroy(out);
        crate::expr::polars_expr_destroy(col);
    }
}

#[test]
fn write_callback_receives_the_full_output() {
    unsafe {
        let df = sample_frame();
        let mut buf: Vec<u8> = Vec::new();
        let err = polars_dataframe_show(
            df,
            &mut buf as *mut Vec<u8> as *const c_void,
            collect_into_vec,
        );
        assert!(err.is_null());
        // the Display of the frame must have reached the callback in full
        assert!(String::from_utf8_lossy(&buf).contains('x'));
        assert!(!buf.is_empty());
        crate::dataframe::polars_dataframe_destroy(df);
    }
}

#[test]
fn writing_a_frame_leaves_the_callers_frame_untouched() {
    // Upstream's writers rechunk the frame they are given in place when its columns' chunks don't
    // line up. Doing that to the caller's frame raced any other thread reading or writing it, and
    // freed columns under it. `x` has two chunks and `y` one, so every writer wants to rechunk.
    let mut x = Column::new("x".into(), &[1i64, 2]);
    x.append(&Column::new("x".into(), &[3i64])).unwrap();
    let y = Column::new("y".into(), &[4i64, 5, 6]);
    let null = std::ptr::null::<u8>();
    unsafe {
        let df = make_dataframe(DataFrame::new(3, vec![x, y]).unwrap());
        assert!((*df).inner.should_rechunk());

        let mut buf: Vec<u8> = Vec::new();
        let user = &mut buf as *mut Vec<u8> as *const c_void;
        let write = collect_into_vec;
        #[rustfmt::skip]
        let errs = [
            polars_dataframe_write_ipc(
                df, user, write, polars_ipc_compression_t::PolarsIpcCompressionUncompressed,
                std::ptr::null(), std::ptr::null(),
            ),
            polars_dataframe_write_csv(
                df, user, write, true, false, b',', b'"', null, 0, null, 0,
                polars_quote_style_t::PolarsQuoteStyleNecessary, null, 0, null, 0, null, 0,
                std::ptr::null(), false,
            ),
            polars_dataframe_write_json(df, user, write),
            polars_dataframe_write_ndjson(df, user, write),
        ];
        assert!(errs.iter().all(|err| err.is_null()));
        assert!(!buf.is_empty());
        assert!(
            (*df).inner.should_rechunk(),
            "a writer rechunked the caller's frame"
        );
        crate::dataframe::polars_dataframe_destroy(df);
    }
}

#[test]
fn destroy_is_a_no_op_on_null_for_every_handle_type() {
    // `Opaque::destroy` treats null as a no-op, matching C's `free(NULL)`. An
    // `assert!(!ptr.is_null())` in its place would panic, and a panic crossing `extern "C"` aborts
    // the whole host process (destructors return void, so they cannot run inside `guard_error`) --
    // taking this test binary with it. This exercises that all 7 handle types get the no-op
    // behavior.
    unsafe {
        crate::polars_error_destroy(std::ptr::null());
        crate::expr::polars_expr_destroy(std::ptr::null());
        crate::series::polars_series_destroy(std::ptr::null_mut());
        crate::value::polars_value_destroy(std::ptr::null_mut());
        crate::dataframe::polars_dataframe_destroy(std::ptr::null_mut());
        crate::dataframe::polars_lazy_frame_destroy(std::ptr::null_mut());
        crate::dataframe::polars_lazy_group_by_destroy(std::ptr::null());
    }
}

#[test]
fn make_error_round_trips_through_the_accessor() {
    unsafe {
        let err = make_error("a specific message");
        assert_eq!(error_message(err), "a specific message");
        crate::polars_error_destroy(err);
    }
}

#[test]
fn read_str_accepts_valid_multi_byte_utf8() {
    // Guards against byte-length *truncation* for non-ASCII input (a caller passing a character
    // count where a byte count is required) -- `read_opt_str_rejects_invalid_utf8` above only
    // covers outright invalid bytes, not a correctly-encoded multi-byte string.
    unsafe {
        let s = "café 日本語 π_test";
        assert_eq!(read_str(s.as_ptr(), s.len()).unwrap(), s);
    }
}

unsafe extern "C" fn always_fails(_user: *const c_void, _data: *const u8, _len: usize) -> isize {
    -1
}

unsafe extern "C" fn claims_an_overlong_write(
    _user: *const c_void,
    _data: *const u8,
    _len: usize,
) -> isize {
    isize::MAX
}

#[test]
fn user_io_callback_propagates_a_negative_return_as_an_error() {
    use std::io::Write;
    let mut cb = UserIOCallback(always_fails, std::ptr::null());
    let err = cb.write(b"hello").unwrap_err();
    assert!(err.to_string().contains("user callback error"));
}

#[test]
fn user_io_callback_rejects_an_overlong_reported_write() {
    // A callback claiming to have written more than it was given violates `Write`'s contract; the
    // adapter must reject this rather than returning an out-of-range write count that could
    // desynchronize the caller (e.g. `write_all`'s internal bookkeeping).
    use std::io::Write;
    let mut cb = UserIOCallback(claims_an_overlong_write, std::ptr::null());
    let err = cb.write(b"hello").unwrap_err();
    assert!(err.to_string().contains("longer than the buffer"));
}

#[test]
fn export_carray_and_schema_handle_a_multi_chunk_series() {
    // `polars_series_export_carray` rechunks internally (see its doc comment) -- exercise that
    // path for real with a genuinely multi-chunk series, not just the common single-chunk case
    // the Julia-side read tests already cover extensively.
    unsafe {
        let mut s = Series::new("x".into(), &[1i64, 2, 3]);
        s.append(&Series::new("x".into(), &[4i64, 5])).unwrap();
        assert!(
            s.n_chunks() > 1,
            "test setup must produce a genuinely multi-chunk series"
        );
        let ptr = crate::series::make_series(s);

        let mut schema_out = std::mem::MaybeUninit::<ArrowSchema>::uninit();
        let err = crate::series::polars_series_schema(ptr, schema_out.as_mut_ptr());
        assert!(err.is_null());
        drop(schema_out.assume_init()); // `ArrowSchema: Drop` invokes the release callback

        let mut array_out = std::mem::MaybeUninit::<ArrowArray>::uninit();
        let err = crate::series::polars_series_export_carray(ptr, array_out.as_mut_ptr());
        assert!(err.is_null());
        drop(array_out.assume_init()); // `ArrowArray: Drop` invokes the release callback

        crate::series::polars_series_destroy(ptr);
    }
}

#[test]
fn partition_by_hands_over_the_frames_and_then_the_array() {
    unsafe fn partition(
        df: *mut polars_dataframe_t,
        name: &str,
    ) -> Result<Vec<*mut polars_dataframe_t>, String> {
        let (names, lens) = ([name.as_ptr()], [name.len()]);
        let (mut out, mut n) = (std::ptr::null_mut(), usize::MAX);
        let err = polars_dataframe_partition_by(
            df,
            names.as_ptr(),
            lens.as_ptr(),
            1,
            true,
            true,
            &mut out,
            &mut n,
        );
        if !err.is_null() {
            let message = error_message(err);
            crate::polars_error_destroy(err);
            return Err(message);
        }
        let frames = std::slice::from_raw_parts(out, n).to_vec();
        polars_dataframe_array_free(out, n);
        Ok(frames)
    }

    unsafe {
        let df = sample_frame();
        let frames = partition(df, "x").unwrap();
        assert_eq!(frames.len(), 3);
        // The frames outlive both the array and the frame they come from.
        let message = partition(df, "nope").unwrap_err();
        assert!(message.contains("nope"), "{message}");
        polars_dataframe_destroy(df);
        for frame in frames {
            assert_eq!((*frame).inner.height(), 1);
            polars_dataframe_destroy(frame);
        }

        // No rows, no frames: an array of length 0 can be freed too.
        let empty = make_dataframe(
            DataFrame::new(0, vec![Column::new_empty("x".into(), &DataType::Int64)]).unwrap(),
        );
        assert!(partition(empty, "x").unwrap().is_empty());
        polars_dataframe_destroy(empty);
        polars_dataframe_array_free(std::ptr::null_mut(), 0);
    }
}

#[test]
fn scanning_and_collecting_a_malformed_file_returns_an_error_not_a_crash() {
    // `scan_parquet` itself only builds a lazy DSL scan node: it returns `Ok` for any path, valid
    // or not (verified empirically -- hence the first assertion below, which pins that down rather
    // than the more obvious "scanning garbage errors"). The actual file read/validation is deferred
    // to schema resolution inside `collect`. This test exercises the real user-facing property: the
    // full scan-then-collect pipeline on a malformed file surfaces a clean `PolarsError`, not a
    // crash.
    unsafe {
        let mut path = std::env::temp_dir();
        path.push(format!(
            "polars_jl_malformed_test_{}_{}.parquet",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::write(&path, b"this is not a real parquet file").unwrap();
        let path_str = path.to_str().unwrap();

        let mut lf: *mut polars_lazy_frame_t = std::ptr::null_mut();
        let err = crate::io::polars_lazy_frame_scan_parquet_sources(
            &path_str.as_ptr(),
            &path_str.len(),
            1,
            std::ptr::null(),
            0,
            std::ptr::null(),
            std::ptr::null(),
            0,
            0,
            polars_parquet_parallel_strategy_t::PolarsParquetParallelAuto,
            false,
            false,
            false,
            false,
            false,
            false,
            false,
            std::ptr::null(),
            0,
            std::ptr::null(),
            &crate::types::polars_cast_columns_policy_t::default(),
            std::ptr::null(),
            &mut lf,
        );
        assert!(err.is_null(), "scan_parquet itself is purely lazy plan construction and must not error on file content");

        let mut out: *mut polars_dataframe_t = std::ptr::null_mut();
        let err = polars_lazy_frame_collect(lf, polars_engine_t::PolarsEngineInMemory, &mut out);
        assert!(
            !err.is_null(),
            "collecting a scan of a malformed parquet file must produce an error, not silently succeed"
        );
        crate::polars_error_destroy(err);

        crate::dataframe::polars_lazy_frame_destroy(lf);
        let _ = std::fs::remove_file(&path);
    }
}

#[test]
fn partitions_with_the_same_file_are_an_error() {
    /// Writes `keys` as partitions of `k` into `dir`.
    unsafe fn write(dir: &std::path::Path, keys: &[Option<&str>]) -> Result<(), String> {
        let df = DataFrame::new(keys.len(), vec![Column::new("k".into(), keys)]).unwrap();
        let df = make_dataframe(df);
        let lf = polars_dataframe_lazy(df);
        let key = [crate::expr::make_expr(col("k"))];
        let path = dir.to_str().unwrap();
        let mut sink: *mut polars_lazy_frame_t = std::ptr::null_mut();
        let err = crate::io::polars_lazy_frame_sink_parquet_partitioned(
            lf,
            path.as_ptr(),
            path.len(),
            key.as_ptr(),
            1,
            true,
            std::ptr::null(),
            std::ptr::null(),
            polars_parquet_compression_t::PolarsParquetCompressionSnappy,
            std::ptr::null(),
            true,
            std::ptr::null(),
            std::ptr::null(),
            true,
            std::ptr::null(),
            &mut sink,
        );
        assert!(err.is_null());
        let mut out: *mut polars_dataframe_t = std::ptr::null_mut();
        let err = polars_lazy_frame_collect(sink, polars_engine_t::PolarsEngineStreaming, &mut out);
        let result = if err.is_null() {
            polars_dataframe_destroy(out);
            Ok(())
        } else {
            let message = error_message(err);
            crate::polars_error_destroy(err);
            Err(message)
        };
        crate::dataframe::polars_lazy_frame_destroy(sink);
        crate::dataframe::polars_lazy_frame_destroy(lf);
        crate::expr::polars_expr_destroy(key[0]);
        polars_dataframe_destroy(df);
        result
    }

    let dir = std::env::temp_dir().join(format!("polars_jl_partitions_{}", std::process::id()));
    std::fs::create_dir_all(dir.join("k=a")).unwrap();
    unsafe {
        write(&dir, &[Some("a"), Some("b"), None]).unwrap();
        // Files that are there already are replaced.
        write(&dir, &[Some("a"), Some("b"), None]).unwrap();

        let message = write(&dir, &[Some("__HIVE_DEFAULT_PARTITION__"), None]).unwrap_err();
        assert!(message.contains("the same file"), "{message}");

        // What a file system that ignores case does.
        #[cfg(unix)]
        {
            let _ = std::os::unix::fs::symlink(dir.join("k=a"), dir.join("k=A"));
            let message = write(&dir, &[Some("a"), Some("A")]).unwrap_err();
            assert!(
                message.contains("k=a/00000000.parquet")
                    && message.contains("k=A/00000000.parquet"),
                "{message}"
            );
            write(&dir, &[Some("A")]).unwrap();
        }
    }
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn cloud_options_handle_is_a_no_op_for_local_paths() {
    // `CloudScheme::from_path` returns `None` for a plain local path (no `://`), so a non-null
    // `cloud_options` handle resolves via the `CloudType::File` default regardless of what pairs
    // are inside it. This exercises `polars_cloud_options_new` -> `polars_lazy_frame_sink_parquet`
    // -> `polars_cloud_options_destroy` end-to-end with a real (irrelevant) key/value pair, proving
    // a non-null handle never breaks an ordinary local-file sink.
    unsafe {
        let key = b"endpoint_url";
        let value = b"http://unused.invalid";
        let keys = [key.as_ptr()];
        let key_lens = [key.len()];
        let values = [value.as_ptr()];
        let value_lens = [value.len()];

        let mut opts: *mut polars_cloud_options_t = std::ptr::null_mut();
        let err = crate::io::polars_cloud_options_new(
            keys.as_ptr(),
            key_lens.as_ptr(),
            values.as_ptr(),
            value_lens.as_ptr(),
            1,
            &mut opts,
        );
        assert!(err.is_null());
        assert!(!opts.is_null());

        let df = sample_frame();
        let lf = polars_dataframe_lazy(df);

        let mut path = std::env::temp_dir();
        path.push(format!(
            "polars_jl_cloud_options_test_{}_{}.parquet",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let path_str = path.to_str().unwrap();

        let mut sunk: *mut polars_lazy_frame_t = std::ptr::null_mut();
        let err = crate::io::polars_lazy_frame_sink_parquet(
            lf,
            path_str.as_ptr(),
            path_str.len(),
            polars_parquet_compression_t::PolarsParquetCompressionSnappy,
            std::ptr::null(),
            true,
            std::ptr::null(),
            std::ptr::null(),
            false,
            true,
            opts as *const polars_cloud_options_t,
            &mut sunk,
        );
        assert!(
            err.is_null(),
            "sink_parquet must accept a non-null cloud_options handle for a plain local path"
        );

        let mut collected: *mut polars_dataframe_t = std::ptr::null_mut();
        let err =
            polars_lazy_frame_collect(sunk, polars_engine_t::PolarsEngineStreaming, &mut collected);
        assert!(err.is_null(), "collecting the sink pipeline must succeed");

        // Read the file back (through the ordinary null-cloud_options path, already covered by
        // `end_to_end_select_collect_through_the_c_abi`-style tests) to confirm the sink actually
        // wrote the expected data, not just that it didn't error.
        let mut rescanned: *mut polars_lazy_frame_t = std::ptr::null_mut();
        let err = crate::io::polars_lazy_frame_scan_parquet_sources(
            &path_str.as_ptr(),
            &path_str.len(),
            1,
            std::ptr::null(),
            0,
            std::ptr::null(),
            std::ptr::null(),
            0,
            0,
            polars_parquet_parallel_strategy_t::PolarsParquetParallelAuto,
            false,
            false,
            false,
            false,
            false,
            false,
            false,
            std::ptr::null(),
            0,
            std::ptr::null(),
            &crate::types::polars_cast_columns_policy_t::default(),
            std::ptr::null(),
            &mut rescanned,
        );
        assert!(err.is_null());

        let mut out: *mut polars_dataframe_t = std::ptr::null_mut();
        let err =
            polars_lazy_frame_collect(rescanned, polars_engine_t::PolarsEngineInMemory, &mut out);
        assert!(err.is_null());

        let (mut rows, mut cols) = (0usize, 0usize);
        polars_dataframe_size(out, &mut rows, &mut cols);
        assert_eq!((rows, cols), (3, 1));

        crate::io::polars_cloud_options_destroy(opts);
        crate::dataframe::polars_dataframe_destroy(df);
        crate::dataframe::polars_lazy_frame_destroy(lf);
        crate::dataframe::polars_lazy_frame_destroy(sunk);
        crate::dataframe::polars_dataframe_destroy(collected);
        crate::dataframe::polars_lazy_frame_destroy(rescanned);
        crate::dataframe::polars_dataframe_destroy(out);
        let _ = std::fs::remove_file(&path);
    }
}

// Julia functions (`udf.rs`). A Rust `extern "C"` function stands in for Julia here.

#[test]
fn error_new_round_trips_through_the_accessor() {
    unsafe {
        for (msg, want) in [
            ("d\u{e9}sol\u{e9}".as_bytes(), "d\u{e9}sol\u{e9}"),
            (b"\xff", "\u{fffd}"),
        ] {
            let err = polars_error_new(msg.as_ptr(), msg.len());
            assert_eq!(error_message(err), want);
            crate::polars_error_destroy(err);
        }
        let empty = polars_error_new(std::ptr::null(), 0);
        assert_eq!(error_message(empty), "");
        crate::polars_error_destroy(empty);
    }
}

/// Counts its calls in the `AtomicUsize` passed as `user`.
unsafe extern "C" fn count_release(user: *const c_void) {
    (*user.cast::<AtomicUsize>()).fetch_add(1, Ordering::SeqCst);
}

/// Returns its first input unchanged.
unsafe extern "C" fn identity_udf(
    _user: *const c_void,
    inputs: *const *mut polars_series_t,
    n: usize,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t {
    let inputs = std::slice::from_raw_parts(inputs, n);
    *out = inputs[0];
    inputs[1..].iter().for_each(|&s| Opaque::destroy(s));
    std::ptr::null()
}

#[test]
fn map_columns_releases_the_function_once_when_it_fails() {
    let released = AtomicUsize::new(0);
    let mut out = std::ptr::null();
    unsafe {
        let err = polars_expr_map_columns(
            std::ptr::null(),
            0,
            Some(identity_udf),
            Some(count_release),
            (&raw const released).cast(),
            std::ptr::null(),
            false,
            false,
            false,
            &mut out,
        );
        assert!(!err.is_null());
        crate::polars_error_destroy(err);
    }
    assert_eq!(released.load(Ordering::SeqCst), 1);
}

#[test]
fn map_columns_without_a_callback_fails_when_the_query_runs() {
    let mut out = std::ptr::null();
    let input = polars_expr_t { inner: col("x") };
    let int = polars_series_t {
        inner: Series::new_empty("".into(), &DataType::Int64),
    };
    let expr = unsafe {
        let err = polars_expr_map_columns(
            [std::ptr::from_ref(&input)].as_ptr(),
            1,
            None,
            None,
            std::ptr::null(),
            &int,
            false,
            false,
            false,
            &mut out,
        );
        assert!(err.is_null());
        Box::from_raw(out.cast_mut()).inner
    };
    for engine in ENGINES {
        let err = try_select(expr.clone(), engine).unwrap_err();
        assert!(err.contains("being precompiled"), "{err}");
    }
}

/// A Rust function to call through the C ABI, as Julia's would be.
struct TestUdf {
    #[allow(clippy::type_complexity)]
    f: Box<dyn Fn(&[Series]) -> Result<Option<Series>, String> + Send + Sync>,
    calls: AtomicUsize,
    released: AtomicUsize,
}

impl TestUdf {
    /// Leaked, since a failing test may drop the expression last.
    fn new(
        f: impl Fn(&[Series]) -> Result<Option<Series>, String> + Send + Sync + 'static,
    ) -> &'static Self {
        Box::leak(Box::new(Self {
            f: Box::new(f),
            calls: AtomicUsize::new(0),
            released: AtomicUsize::new(0),
        }))
    }

    /// A function that always returns the same thing.
    fn returning(s: Series) -> &'static Self {
        Self::new(move |_| Ok(Some(s.clone())))
    }

    unsafe extern "C" fn call(
        user: *const c_void,
        inputs: *const *mut polars_series_t,
        n: usize,
        out: *mut *mut polars_series_t,
    ) -> *const polars_error_t {
        let udf = &*user.cast::<Self>();
        udf.calls.fetch_add(1, Ordering::SeqCst);
        let inputs: Vec<_> = std::slice::from_raw_parts(inputs, n)
            .iter()
            .map(|&s| Box::from_raw(s).inner)
            .collect();
        match (udf.f)(&inputs) {
            Ok(Some(s)) => *out = crate::series::make_series(s),
            Ok(None) => {}
            Err(msg) => return polars_error_new(msg.as_ptr(), msg.len()),
        }
        std::ptr::null()
    }

    unsafe extern "C" fn release(user: *const c_void) {
        (*user.cast::<Self>())
            .released
            .fetch_add(1, Ordering::SeqCst);
    }

    /// The function called on the columns `inputs`.
    fn on(
        &'static self,
        inputs: &[&str],
        return_type: Option<DataType>,
        elementwise: bool,
        returns_scalar: bool,
    ) -> Expr {
        let inputs: Vec<_> = inputs
            .iter()
            .map(|&name| polars_expr_t { inner: col(name) })
            .collect();
        let inputs: Vec<_> = inputs.iter().map(std::ptr::from_ref).collect();
        let return_type = return_type.map(|dtype| polars_series_t {
            inner: Series::new_empty("".into(), &dtype),
        });
        let mut out = std::ptr::null();
        unsafe {
            let err = polars_expr_map_columns(
                inputs.as_ptr(),
                inputs.len(),
                Some(Self::call),
                Some(Self::release),
                std::ptr::from_ref(self).cast(),
                return_type.as_ref().map_or(std::ptr::null(), |s| s),
                elementwise,
                returns_scalar,
                false,
                &mut out,
            );
            assert!(err.is_null(), "{}", error_message(err));
            Box::from_raw(out.cast_mut()).inner
        }
    }
}

const ENGINES: [Engine; 2] = [Engine::InMemory, Engine::Streaming];

fn double(inputs: &[Series]) -> Result<Option<Series>, String> {
    Ok(Some(&inputs[0] * 2i64))
}

/// Collects `expr` over `x = 1, 2, 3`, and returns the message if that fails.
fn try_select(expr: Expr, engine: Engine) -> Result<Series, String> {
    let df = df!("x" => [1i64, 2, 3]).unwrap().lazy().select([expr]);
    match df.collect_with_engine(engine) {
        Ok(result) => Ok(result.unwrap_single().columns()[0]
            .as_materialized_series()
            .clone()),
        Err(err) => Err(err.to_string()),
    }
}

#[test]
fn map_columns_runs_on_both_engines() {
    let n = 100_000i64;
    let df = df!("x" => (0..n).collect::<Vec<_>>()).unwrap();
    let expected = Series::new("x".into(), (0..n).map(|x| 2 * x).collect::<Vec<_>>());
    for engine in ENGINES {
        for return_type in [None, Some(DataType::Int64)] {
            for elementwise in [false, true] {
                let expr = TestUdf::new(double).on(&["x"], return_type.clone(), elementwise, false);
                let df = df.clone().lazy().select([expr]);
                let out = df.collect_with_engine(engine).unwrap().unwrap_single();
                let out = out.column("x").unwrap().as_materialized_series();
                assert!(out.equals(&expected), "{engine:?} {elementwise}: {out:?}");
            }
        }
    }
}

#[test]
fn map_columns_passes_several_columns_in_order() {
    let df = df!("a" => [10i64, 20], "b" => [1i64, 2]).unwrap();
    for engine in ENGINES {
        let udf = TestUdf::new(|s| Ok(Some((&s[0] - &s[1]).unwrap())));
        let df = df
            .clone()
            .lazy()
            .select([udf.on(&["a", "b"], None, true, false)]);
        let out = df.collect_with_engine(engine).unwrap().unwrap_single();
        assert_eq!(out, df!("a" => [9i64, 18]).unwrap());
    }
}

#[test]
fn map_columns_passes_the_callbacks_error_on() {
    for engine in ENGINES {
        let failing = || TestUdf::new(|_| Err("héllo from the function".into()));
        let int = Some(DataType::Int64);
        let err = try_select(failing().on(&["x"], int, false, false), engine).unwrap_err();
        assert!(err.contains("héllo from the function"), "{err}");

        // Here it already fails on the made-up data.
        let err = try_select(failing().on(&["x"], None, false, false), engine).unwrap_err();
        assert!(err.contains("héllo from the function"), "{err}");
        assert!(err.contains("pass `return_type`"), "{err}");
    }
}

#[test]
fn map_columns_reports_a_callback_that_returns_nothing() {
    for engine in ENGINES {
        let udf = TestUdf::new(|_| Ok(None));
        let expr = udf.on(&["x"], Some(DataType::Int64), false, false);
        let err = try_select(expr, engine).unwrap_err();
        assert!(err.contains("returned nothing"), "{err}");
    }
}

#[test]
fn map_columns_rejects_a_wrong_dtype() {
    let ints = Series::new("".into(), [1i64, 2, 3]);
    let lists = Series::new("".into(), vec![Series::new("".into(), [1i64, 2]); 3]);
    let array = |width| DataType::Array(Box::new(DataType::Int64), width);
    let pairs = lists.cast(&array(2)).unwrap();
    let field = |name: &str| Field::new(name.into(), DataType::Int64);
    let nulls = Series::full_null("b".into(), 3, &DataType::Null);
    // Its second field is all null, so that this looks like something to cast.
    let a = ints.clone().with_name("a".into());
    let structs = StructChunked::from_series("".into(), 3, [&a, &nulls].into_iter());
    let structs = structs.unwrap().into_series();

    for (returned, declared) in [
        (ints.clone(), DataType::Int32),
        (ints.clone(), DataType::Float64),
        (ints, DataType::String),
        (pairs, array(3)),
        (structs, DataType::Struct(vec![field("c"), field("b")])),
    ] {
        for engine in ENGINES {
            let udf = TestUdf::returning(returned.clone());
            let expr = udf.on(&["x"], Some(declared.clone()), false, false);
            let err = try_select(expr, engine).unwrap_err();
            assert!(err.contains("the Julia function returned values of type"));
            assert!(err.contains("pass the right `return_type`"), "{err}");
        }
    }
}

#[test]
fn map_columns_says_so_if_made_up_data_gave_only_nulls() {
    // The made-up data has two rows, and the real data three.
    let udf = || {
        TestUdf::new(|s| {
            let nulls = Series::full_null("".into(), 2, &DataType::Null);
            Ok(Some(if s[0].len() == 2 { nulls } else { s[0].clone() }))
        })
    };
    for engine in ENGINES {
        let err = try_select(udf().on(&["x"], None, false, false), engine).unwrap_err();
        assert!(err.contains("only nulls"), "{err}");
        let int = Some(DataType::Int64);
        assert!(try_select(udf().on(&["x"], int, false, false), engine).is_ok());
    }
}

#[test]
fn map_columns_turns_nulls_into_the_declared_dtype() {
    let int = DataType::Int64;
    let field = Field::new("a".into(), int.clone());
    for declared in [
        int.clone(),
        DataType::String,
        DataType::List(Box::new(int.clone())),
        DataType::Array(Box::new(int), 2),
        DataType::Struct(vec![field]),
        DataType::from_categories(Categories::global()),
    ] {
        for engine in ENGINES {
            let udf = TestUdf::returning(Series::full_null("".into(), 3, &DataType::Null));
            let expr = udf.on(&["x"], Some(declared.clone()), false, false);
            let out = try_select(expr, engine).unwrap();
            assert_eq!(out.dtype(), &declared);
            assert_eq!((out.len(), out.null_count()), (3, 3), "{declared:?}");
        }
    }
}

#[test]
fn map_columns_rejects_a_wrong_length() {
    let int = Some(DataType::Int64);
    for engine in ENGINES {
        let two = TestUdf::returning(Series::new("".into(), [1i64, 2]));
        let err = try_select(two.on(&["x"], int.clone(), true, false), engine).unwrap_err();
        // The streaming engine may split even three rows.
        assert!(
            err.contains("a value for each row, but returned 2"),
            "{err}"
        );

        let two = TestUdf::returning(Series::new("".into(), [1i64, 2]));
        let err = try_select(two.on(&["x"], int.clone(), false, true), engine).unwrap_err();
        assert!(err.contains("a single value"), "{err}");

        // Neither was promised, so any length will do.
        let two = TestUdf::returning(Series::new("".into(), [1i64, 2]));
        let out = try_select(two.on(&["x"], int.clone(), false, false), engine).unwrap();
        assert_eq!(out.len(), 2);
    }

    // The two promises contradict each other.
    let mut out = std::ptr::null();
    let input = polars_expr_t { inner: col("x") };
    let udf = TestUdf::new(double);
    unsafe {
        let err = polars_expr_map_columns(
            [std::ptr::from_ref(&input)].as_ptr(),
            1,
            Some(TestUdf::call),
            Some(TestUdf::release),
            std::ptr::from_ref(udf).cast(),
            std::ptr::null(),
            true,
            true,
            false,
            &mut out,
        );
        assert!(error_message(err).contains("can't both be true"));
        crate::polars_error_destroy(err);
    }
    assert_eq!(udf.released.load(Ordering::SeqCst), 1);
}

#[test]
fn map_columns_calls_the_function_once_per_group() {
    let df = df!("g" => [1i64, 2, 1, 3, 2, 1], "x" => [1i64, 2, 3, 4, 5, 6]).unwrap();
    for engine in ENGINES {
        let sum = TestUdf::new(|s| {
            let sum = s[0].sum::<i64>().map_err(|err| err.to_string())?;
            Ok(Some(Series::new("".into(), [sum])))
        });
        let out = df
            .clone()
            .lazy()
            .group_by([col("g")])
            .agg([sum.on(&["x"], Some(DataType::Int64), false, true)])
            .sort(["g"], Default::default())
            .collect_with_engine(engine)
            .unwrap()
            .unwrap_single();
        assert_eq!(out, df!("g" => [1i64, 2, 3], "x" => [10i64, 7, 4]).unwrap());
        assert_eq!(sum.calls.load(Ordering::SeqCst), 3, "{engine:?}");
    }
}

#[test]
fn map_columns_finds_the_dtype_for_each_use_of_an_expression() {
    // `x` has another type in each frame, so one answer must not be used for the next.
    let same = TestUdf::new(|s| Ok(Some(s[0].clone())));
    let expr = same.on(&["x"], None, false, false);
    let frames = [
        df!("x" => [1i64, 2]).unwrap(),
        df!("x" => ["a", "b"]).unwrap(),
        df!("x" => [0.5, 1.5]).unwrap(),
    ];
    let plans: Vec<_> = frames
        .iter()
        .map(|df| df.clone().lazy().select([expr.clone()]))
        .collect();
    // All of them ask for the type before any of them runs.
    for plan in &plans {
        plan.clone().collect_schema().unwrap();
    }
    for (plan, df) in plans.into_iter().zip(&frames) {
        assert_eq!(plan.collect().unwrap(), *df);
    }
    // Once per type on made-up data, and once per query.
    assert_eq!(same.calls.load(Ordering::SeqCst), 6);
}

#[test]
fn map_columns_can_ask_for_the_schema_of_its_own_frame() {
    unsafe fn ask(lf: *mut polars_lazy_frame_t) -> bool {
        let mut schema = std::mem::MaybeUninit::uninit();
        let err = crate::dataframe::polars_lazy_frame_collect_schema(lf, schema.as_mut_ptr());
        if err.is_null() {
            schema.assume_init_drop();
        }
        err.is_null()
    }

    // As when two Julia tasks do so on the same thread. That would wait forever for a lock.
    static FRAME: AtomicPtr<polars_lazy_frame_t> = AtomicPtr::new(std::ptr::null_mut());
    let (done, wait) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let udf = TestUdf::new(|s| {
            // Only the first time, since that calls the function again.
            let lf = FRAME.swap(std::ptr::null_mut(), Ordering::SeqCst);
            Ok((lf.is_null() || unsafe { ask(lf) }).then(|| s[0].clone()))
        });
        let lf = df!("x" => [1i64, 2, 3]).unwrap().lazy();
        let lf = lf.select([udf.on(&["x"], None, false, false)]);
        let lf = Box::into_raw(Box::new(polars_lazy_frame_t {
            inner: lf,
            sink: None,
        }));
        FRAME.store(lf, Ordering::SeqCst);
        done.send(unsafe { ask(lf) }).unwrap();
        unsafe { crate::dataframe::polars_lazy_frame_destroy(lf) };
    });
    let answer = wait.recv_timeout(std::time::Duration::from_secs(20));
    assert!(answer.expect("it hangs"));
}

#[test]
fn map_columns_accepts_literals() {
    for engine in ENGINES {
        for elementwise in [false, true] {
            let sum = TestUdf::new(|s| Ok(Some((&s[0] + &s[1]).unwrap())));
            let expr = sum.on(&["x", "n"], None, elementwise, false);
            // The type of `10` isn't settled until later.
            let expr = expr.map_expr(|e| match e {
                Expr::Column(name) if name == "n" => lit(10),
                e => e,
            });
            let out = try_select(expr, engine).unwrap();
            assert_eq!(out, Series::new("x".into(), [11i64, 12, 13]));
        }
    }
}

#[test]
fn map_columns_releases_the_function_once_when_the_last_plan_is_dropped() {
    let udf = TestUdf::new(double);
    let released = || udf.released.load(Ordering::SeqCst);
    let expr = udf.on(&["x"], None, false, false);
    let first = df!("x" => [1i64]).unwrap().lazy().select([expr.clone()]);
    let second = first.clone();
    drop(expr);
    first.collect().unwrap();
    assert_eq!(released(), 0);
    second.collect().unwrap();
    assert_eq!(released(), 1);
}

#[test]
fn series_new_primitive_copies_every_type_with_and_without_nulls() {
    unsafe fn check<T>(value_type: fn() -> polars_value_type_t, a: T, b: T)
    where
        T: Copy,
        Series: NamedFrom<Vec<T>, [T]> + NamedFrom<Vec<Option<T>>, [Option<T>]>,
    {
        for valid in [None, Some([true, false, true])] {
            let mut values = [a, b, a];
            let mut out = std::ptr::null_mut();
            let err = polars_series_new_primitive(
                value_type(),
                values.as_ptr().cast(),
                valid.as_ref().map_or(std::ptr::null(), |v| v.as_ptr()),
                3,
                &mut out,
            );
            assert!(err.is_null(), "{}", error_message(err));
            let series = Box::from_raw(out).inner;
            values.fill(b); // the function may reuse its buffer
            std::hint::black_box(&values);
            let expected = match valid {
                None => Series::new("".into(), vec![a, b, a]),
                Some(_) => Series::new("".into(), vec![Some(a), None, Some(a)]),
            };
            assert_eq!(series.dtype(), expected.dtype());
            assert!(series.equals_missing(&expected), "{series:?}");
        }
    }
    use polars_value_type_t::*;
    unsafe {
        check(|| PolarsValueTypeInt8, i8::MIN, 1);
        check(|| PolarsValueTypeInt16, i16::MIN, 1);
        check(|| PolarsValueTypeInt32, i32::MIN, 1);
        check(|| PolarsValueTypeInt64, i64::MIN, 1);
        check(|| PolarsValueTypeUInt8, u8::MAX, 1);
        check(|| PolarsValueTypeUInt16, u16::MAX, 1);
        check(|| PolarsValueTypeUInt32, u32::MAX, 1);
        check(|| PolarsValueTypeUInt64, u64::MAX, 1);
        check(|| PolarsValueTypeFloat32, f32::MIN, 1.5);
        check(|| PolarsValueTypeFloat64, f64::MIN, 1.5);
        check(|| PolarsValueTypeBoolean, true, false);
    }
}

#[test]
fn series_new_primitive_accepts_null_pointers_for_an_empty_series() {
    for (value_type, dtype) in [
        (polars_value_type_t::PolarsValueTypeInt64, DataType::Int64),
        (
            polars_value_type_t::PolarsValueTypeBoolean,
            DataType::Boolean,
        ),
    ] {
        let mut out = std::ptr::null_mut();
        unsafe {
            let (values, valid) = (std::ptr::null(), std::ptr::null());
            let err = polars_series_new_primitive(value_type, values, valid, 0, &mut out);
            assert!(err.is_null(), "{}", error_message(err));
            let series = Box::from_raw(out).inner;
            assert_eq!((series.len(), series.dtype()), (0, &dtype));
        }
    }
}

#[test]
fn series_new_primitive_rejects_other_types() {
    let mut out = std::ptr::null_mut();
    let value_type = polars_value_type_t::PolarsValueTypeString;
    unsafe {
        let (values, valid) = (std::ptr::null(), std::ptr::null());
        let err = polars_series_new_primitive(value_type, values, valid, 0, &mut out);
        assert!(error_message(err).contains("neither numeric nor Boolean"));
        crate::polars_error_destroy(err);
    }
    assert!(out.is_null());
}

/// Where a query on another thread puts its result, and what its `notify` saw.
struct Waiting {
    out: *mut polars_dataframe_t,
    out_err: *const polars_error_t,
    /// For each call of `notify`: whether the result or error was there, and on which thread.
    notified: Mutex<Vec<(bool, ThreadId)>>,
    changed: Condvar,
}

impl Waiting {
    unsafe extern "C" fn notify(handle: *mut c_void) -> i32 {
        let this = &*handle.cast::<Self>();
        let written = this.out.is_null() != this.out_err.is_null();
        let mut notified = this.notified.lock().unwrap();
        notified.push((written, std::thread::current().id()));
        this.changed.notify_all();
        0
    }

    /// Runs a query, and returns its result and the thread that it ran on.
    fn collect(df: LazyFrame) -> (Result<DataFrame, String>, ThreadId) {
        // Not null, so that a result that isn't written can't go unnoticed.
        let garbage = std::ptr::dangling_mut::<polars_error_t>();
        let waiting = Box::into_raw(Box::new(Waiting {
            out: std::ptr::null_mut(),
            out_err: garbage,
            notified: Default::default(),
            changed: Default::default(),
        }));
        unsafe {
            let df = make_lazy_frame(df);
            let err = polars_lazy_frame_collect_async(
                df,
                polars_engine_t::PolarsEngineAuto,
                Self::notify,
                waiting.cast(),
                &raw mut (*waiting).out,
                &raw mut (*waiting).out_err,
            );
            assert!(err.is_null(), "{}", error_message(err));
            // The caller may be done with its own handle first.
            Opaque::destroy(df);

            let this = &*waiting;
            let notified = this.notified.lock().unwrap();
            let long = Duration::from_secs(60);
            let (notified, _) = this
                .changed
                .wait_timeout_while(notified, long, |notified| notified.is_empty())
                .unwrap();
            let [(true, thread)] = notified[..] else {
                panic!("expected a single call with a result, got {notified:?}");
            };
            drop(notified);
            let result = if this.out_err.is_null() {
                Ok(Box::from_raw(this.out).inner)
            } else {
                assert!(this.out.is_null());
                let msg = error_message(this.out_err);
                crate::polars_error_destroy(this.out_err);
                Err(msg)
            };
            // `waiting` is leaked, in case of a second `notify`.
            (result, thread)
        }
    }
}

#[test]
fn collect_async_notifies_once_after_writing_its_result() {
    let df = df!("x" => [1i64, 2, 3]).unwrap();
    let expr = TestUdf::new(double).on(&["x"], None, false, false);
    let (result, thread) = Waiting::collect(df.lazy().select([expr]));
    assert_eq!(result.unwrap(), df!("x" => [2i64, 4, 6]).unwrap());
    assert_ne!(thread, std::thread::current().id());
}

#[test]
fn collect_async_notifies_once_after_writing_its_error() {
    let df = df!("x" => [1i64, 2, 3]).unwrap();
    let failing = TestUdf::new(|_| Err("no luck".into()));
    let expr = failing.on(&["x"], Some(DataType::Int64), false, false);
    let (result, _) = Waiting::collect(df.lazy().select([expr]));
    assert!(result.unwrap_err().contains("no luck"));
    // The query is gone by now, and with it the function.
    assert_eq!(failing.released.load(Ordering::SeqCst), 1);
}

#[test]
fn collect_async_runs_a_query_of_many_steps() {
    let mut lf = df!("x" => [1i64, 2, 3]).unwrap().lazy();
    for _ in 0..90 {
        lf = lf.with_columns([col("x") + lit(1i64)]);
    }
    // Making and dropping this is recursive as well, and tests have small stacks.
    let run = std::thread::Builder::new().stack_size(64 << 20);
    let run = run.spawn(move || Waiting::collect(lf).0.unwrap());
    let out = run.unwrap().join().unwrap();
    assert_eq!(out, df!("x" => [91i64, 92, 93]).unwrap());
}

#[test]
fn collect_async_reuses_its_threads() {
    let df = df!("x" => [1i64, 2, 3]).unwrap().lazy();
    let threads: HashSet<_> = (0..100)
        .map(|_| {
            let (result, thread) = Waiting::collect(df.clone());
            assert_eq!(result.unwrap().height(), 3);
            thread
        })
        .collect();
    // The other two tests of this function may be running a query each.
    assert!(threads.len() <= 3, "{} threads", threads.len());
}

/// The result of a query in batches (`batches.rs`).
mod batches {
    use polars::prelude::*;

    use super::{error_message, TestUdf};
    use crate::batches::*;
    use crate::types::*;

    /// Starts `lf`, which has to work.
    fn start(lf: LazyFrame, chunk_size: usize) -> *mut polars_batches_t {
        let mut out = std::ptr::null_mut();
        unsafe {
            let lf = make_lazy_frame(lf);
            let engine = polars_engine_t::PolarsEngineStreaming;
            let err = polars_lazy_frame_collect_batches(lf, engine, true, &chunk_size, &mut out);
            assert!(err.is_null(), "{}", error_message(err));
            Opaque::destroy(lf);
        }
        out
    }

    /// The number of rows of the next batch, or `None` if there is none.
    fn next(batches: *mut polars_batches_t) -> Result<Option<usize>, String> {
        let (mut df, mut over) = (std::ptr::null_mut(), false);
        unsafe {
            let null = std::ptr::null_mut();
            let err = polars_batches_next(batches, None, null, &mut df, &mut over);
            if !err.is_null() {
                let msg = error_message(err);
                crate::polars_error_destroy(err);
                return Err(msg);
            }
            assert_eq!(over, df.is_null());
            Ok((!over).then(|| Box::from_raw(df).inner.height()))
        }
    }

    fn numbers(n: i64) -> LazyFrame {
        df!("x" => (0..n).collect::<Vec<_>>()).unwrap().lazy()
    }

    #[test]
    fn come_one_after_the_other() {
        let batches = start(numbers(10), 4);
        let heights: Vec<_> = std::iter::from_fn(|| next(batches).unwrap()).collect();
        assert_eq!(heights, [4, 4, 2]);
        assert_eq!(next(batches), Ok(None));
        unsafe { polars_batches_destroy(batches) };
    }

    #[test]
    fn report_the_error_of_the_query_once() {
        let failing = TestUdf::new(|_| Err("no luck".into()));
        let expr = failing.on(&["x"], Some(DataType::Int64), false, false);
        let batches = start(numbers(10).select([expr]), 4);
        assert!(next(batches).unwrap_err().contains("no luck"));
        assert_eq!(next(batches), Ok(None));
        unsafe { polars_batches_destroy(batches) };
    }

    #[test]
    fn stop_the_query_when_nobody_reads_them() {
        let read_one = |batches| {
            assert_eq!(next(batches), Ok(Some(1)));
            batches
        };
        // The query waits for the second one to be taken.
        let batches = read_one(start(numbers(100_000), 1));
        unsafe { polars_batches_stop(batches) };
        // Whoever goes on reading mustn't take this for the end of the result.
        for _ in 0..2 {
            assert!(next(batches).unwrap_err().contains("interrupted"));
        }
        unsafe { polars_batches_destroy(batches) };

        let udf = TestUdf::new(super::double);
        let expr = udf.on(&["x"], None, true, false);
        let batches = read_one(start(numbers(100_000).select([expr]), 1));
        unsafe { polars_batches_destroy(batches) };
        for _ in 0..6000 {
            if udf.released.load(super::Ordering::SeqCst) == 1 {
                return;
            }
            std::thread::sleep(super::Duration::from_millis(10));
        }
        panic!("the query is still there after a minute");
    }

    /// As a finalizer does it, if a signal ended Julia while this thread was reading.
    #[test]
    fn can_be_stopped_by_the_thread_that_has_their_lock() {
        let batches = Batches::default();
        let _held = batches.lock();
        batches.stop();
    }

    #[test]
    fn need_a_size_of_at_least_one() {
        let (n, mut out) = (0usize, std::ptr::null_mut());
        unsafe {
            let lf = make_lazy_frame(numbers(1));
            let engine = polars_engine_t::PolarsEngineAuto;
            let err = polars_lazy_frame_collect_batches(lf, engine, true, &n, &mut out);
            assert!(error_message(err).contains("at least 1"));
            crate::polars_error_destroy(err);
            Opaque::destroy(lf);
        }
        assert!(out.is_null());
    }
}

/// What the macros that define entry points promise, on functions of their own. Everything that is made
/// with them relies on this.
mod macros {
    use polars::prelude::*;
    use polars_plan::dsl::functions::{max_horizontal, sum_horizontal};

    use crate::dataframe::polars_lazy_frame_destroy;
    use crate::expr::*;
    use crate::types::{make_lazy_frame, polars_expr_t, polars_lazy_frame_t};
    use crate::{polars_error_destroy, polars_error_t};

    use super::error_message;

    expr_fn!(macro_test_no_args() => lit(1i64));

    expr_fn!(
        /// A doc comment is allowed, and so is a comma at the end of the arguments and of the call.
        macro_test_mixed(a: Expr, n: i64, b: Expr, flag: *const bool,) => {
            if flag.is_null() { a + lit(n) } else { b }
        },
    );

    try_expr_fn!(macro_test_fallible(a: Expr, mode: u8) => {
        match mode {
            0 => a.alias("ok"),
            1 => return Err("refused".into()),
            2 => Err(polars_err!(InvalidOperation: "from polars"))?,
            _ => panic!("boom in the body"),
        }
    });

    lazy_frame_fn!(macro_test_in_place_alone(df) => df.reverse());

    lazy_frame_fn!(macro_test_in_place(df, n: IdxSize, by: Expr) => df.limit(n).select([by]));

    // The C signatures, checked by the compiler: arguments in the order written, a handle for each
    // `Expr`, and `out` last.
    const _: unsafe extern "C" fn() -> *const polars_expr_t = macro_test_no_args;
    const _: unsafe extern "C" fn(
        *const polars_expr_t,
        i64,
        *const polars_expr_t,
        *const bool,
    ) -> *const polars_expr_t = macro_test_mixed;
    const _: unsafe extern "C" fn(
        *const polars_expr_t,
        u8,
        *mut *const polars_expr_t,
    ) -> *const polars_error_t = macro_test_fallible;
    const _: unsafe extern "C" fn(*mut polars_lazy_frame_t) = macro_test_in_place_alone;
    const _: unsafe extern "C" fn(*mut polars_lazy_frame_t, IdxSize, *const polars_expr_t) =
        macro_test_in_place;

    unsafe fn take(handle: *const polars_expr_t) -> Expr {
        let expr = (*handle).inner.clone();
        polars_expr_destroy(handle);
        expr
    }

    #[test]
    fn arguments_arrive_in_order_and_handles_are_only_borrowed() {
        unsafe {
            let (a, b) = (make_expr(col("a")), make_expr(col("b")));
            assert_eq!(take(macro_test_no_args()), lit(1i64));
            assert_eq!(
                take(macro_test_mixed(a, 7, b, std::ptr::null())),
                col("a") + lit(7i64)
            );
            assert_eq!(take(macro_test_mixed(a, 7, b, &true)), col("b"));
            // the handles are as they were, and still the caller's
            assert_eq!(take(a), col("a"));
            assert_eq!(take(b), col("b"));
        }
    }

    #[test]
    fn a_fallible_one_writes_out_only_on_success() {
        unsafe {
            let a = make_expr(col("a"));
            let mut out: *const polars_expr_t = std::ptr::null();
            assert!(macro_test_fallible(a, 0, &mut out).is_null());
            assert_eq!(take(out), col("a").alias("ok"));

            for (mode, message) in [(1, "refused"), (2, "from polars"), (3, "boom in the body")] {
                let mut out: *const polars_expr_t = std::ptr::null();
                let err = macro_test_fallible(a, mode, &mut out);
                assert!(!err.is_null(), "mode {mode}");
                assert!(error_message(err).contains(message), "mode {mode}");
                assert!(
                    out.is_null(),
                    "mode {mode} wrote a handle next to its error"
                );
                polars_error_destroy(err);
            }
            assert_eq!(take(a), col("a"));
        }
    }

    #[test]
    fn a_lazy_frame_is_changed_in_place() {
        unsafe {
            let df = df!("a" => [1, 2, 3], "b" => [4, 5, 6]).unwrap();
            let handle = make_lazy_frame(df.lazy());
            let by = make_expr(col("b"));

            macro_test_in_place(handle, 2, by);
            let two = (*handle).inner.clone().collect().unwrap();
            assert!(two.equals(&df!("b" => [4, 5]).unwrap()));

            macro_test_in_place_alone(handle);
            let turned = (*handle).inner.clone().collect().unwrap();
            assert!(turned.equals(&df!("b" => [5, 4]).unwrap()));

            assert_eq!(take(by), col("b"));
            polars_lazy_frame_destroy(handle);
        }
    }

    c_enum! {
        /// Not in the order of `UniqueKeepStrategy`, and without one of its values.
        pub enum macro_test_keep_t => UniqueKeepStrategy, fn to_keep {
            MacroTestKeepLast => Last,
            MacroTestKeepFirst => First,
            MacroTestKeepAny => Any,
        }
    }

    #[test]
    fn an_enum_counts_from_zero_and_converts_by_name() {
        use macro_test_keep_t::*;
        assert_eq!(MacroTestKeepLast.to_keep(), UniqueKeepStrategy::Last);
        assert_eq!(MacroTestKeepFirst.to_keep(), UniqueKeepStrategy::First);
        assert_eq!(MacroTestKeepAny.to_keep(), UniqueKeepStrategy::Any);
        assert_eq!(MacroTestKeepLast as i32, 0);
        assert_eq!(MacroTestKeepFirst as i32, 1);
        assert_eq!(MacroTestKeepAny as i32, 2);
        assert_eq!(
            std::mem::size_of::<macro_test_keep_t>(),
            std::mem::size_of::<std::ffi::c_int>()
        );
    }

    /// One function of each `gen_*` macro of `expr.rs`: the namespace, and which argument is which.
    #[test]
    fn the_short_forms_build_what_they_say() {
        unsafe {
            let (a, b) = (make_expr(col("a")), make_expr(col("b")));
            let (x, y) = (|| col("a"), || col("b"));

            // `lit(5i32)` has no type of its own, this has
            let int32 = Scalar::new(DataType::Int32, 5i32.into());
            for (handle, expected) in [
                (polars_expr_literal_i32(5), Expr::Literal(int32.into())),
                (polars_expr_sum(a), x().sum()),
                (polars_expr_sub(a, b), x() - y()),
                (polars_expr_list_max(a), x().list().max()),
                (polars_expr_list_head(a, b), x().list().head(y())),
                (polars_expr_str_len_bytes(a), x().str().len_bytes()),
                (
                    polars_expr_str_starts_with(a, b),
                    x().str().starts_with(y()),
                ),
                (polars_expr_dt_year(a), x().dt().year()),
                (polars_expr_dt_truncate(a, b), x().dt().truncate(y())),
                (
                    polars_expr_dt_total_days(a, true),
                    x().dt().total_days(true),
                ),
                (
                    polars_expr_dt_total_days(a, false),
                    x().dt().total_days(false),
                ),
            ] {
                assert_eq!(take(handle), expected);
            }

            let window = |fn_params| RollingOptionsFixedWindow {
                window_size: 4,
                min_periods: 2,
                center: true,
                fn_params,
                ..Default::default()
            };
            assert_eq!(
                take(polars_expr_rolling_sum(a, 4, 2, true)),
                x().rolling_sum(window(None))
            );
            let var = RollingFnParams::Var(RollingVarParams { ddof: 3 });
            assert_eq!(
                take(polars_expr_rolling_var(a, 4, 2, true, 3)),
                x().rolling_var(window(Some(var)))
            );

            let both = [a, b];
            let mut out: *const polars_expr_t = std::ptr::null();
            assert!(polars_expr_max_horizontal(both.as_ptr(), 2, &mut out).is_null());
            assert_eq!(take(out), max_horizontal([x(), y()]).unwrap());
            for ignore_nulls in [true, false] {
                let err = polars_expr_sum_horizontal(both.as_ptr(), 2, ignore_nulls, &mut out);
                assert!(err.is_null());
                assert_eq!(take(out), sum_horizontal([x(), y()], ignore_nulls).unwrap());
            }

            let selector = |name| by_name([name], true, false);
            let (c, d) = (
                make_expr(Expr::Selector(selector("c"))),
                make_expr(Expr::Selector(selector("d"))),
            );
            assert!(polars_expr_selector_difference(c, d, &mut out).is_null());
            assert_eq!(take(out), Expr::Selector(selector("c") - selector("d")));
            out = std::ptr::null();
            let err = polars_expr_selector_difference(c, b, &mut out);
            assert!(error_message(err).contains("require both operands to be Selectors"));
            assert!(out.is_null());
            polars_error_destroy(err);

            for handle in [a, b, c, d] {
                polars_expr_destroy(handle);
            }
        }
    }
}
