//! Queries on another thread (`query.rs`).

use std::collections::HashSet;
use std::sync::{Condvar, Mutex};
use std::thread::ThreadId;
use std::time::Duration;

use super::udf::{double, TestUdf};
use super::*;
use crate::query::polars_lazy_frame_collect_async;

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
                polars_error_destroy(this.out_err);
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
