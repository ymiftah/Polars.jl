//! The result of a query in batches (`batches.rs`).

use polars::prelude::*;

use super::error_message;
use super::udf::{double, TestUdf};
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

    let udf = TestUdf::new(double);
    let expr = udf.on(&["x"], None, true, false);
    let batches = read_one(start(numbers(100_000).select([expr]), 1));
    unsafe { polars_batches_destroy(batches) };
    for _ in 0..6000 {
        if udf.released.load(std::sync::atomic::Ordering::SeqCst) == 1 {
            return;
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    panic!("the query is still there after a minute");
}

/// As a finalizer does it, if a signal ended Julia while this thread was reading.
#[test]
fn can_be_stopped_by_the_thread_that_has_their_lock() {
    let batches = Batches::default();
    let _held = batches.lock();
    batches.stop_if_possible();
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
