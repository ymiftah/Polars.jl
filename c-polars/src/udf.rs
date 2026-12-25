//! Julia functions as polars expressions, and running a query without holding up its caller.
//!
//! SCAFFOLD: the C ABI below is meant to be final; the bodies marked `TODO` are not written yet.
//!
//! polars calls a user's function from its own threads, several at once. Two things follow:
//!
//! - A Julia error or a Rust panic must never cross the boundary, so the callback reports failure by
//!   returning a `polars_error_t`, which `polars_error_new` makes.
//! - Julia's event loop has to keep running during the query, or a function that prints, sleeps or
//!   takes a contended lock waits forever. `polars_lazy_frame_collect_async` is for that: it runs the
//!   query on another thread and says when it is done.
use std::ffi::c_void;

use crate::{
    ffi_util::*, guard_error, make_error, polars_error_t, types::*, value::polars_value_type_t,
};

/// Calls the user's function on `n` series. Takes ownership of every handle in `inputs`, on failure
/// too. On success it writes an owned handle to `out` and returns null, otherwise it returns an owned
/// error.
pub type UdfCallback = unsafe extern "C" fn(
    user: *const c_void,
    inputs: *const *mut polars_series_t,
    n: usize,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t;

/// Tells the owner of `user` that polars holds no reference to it any more. Runs on any thread,
/// possibly inside a Julia finalizer, so it must not wait for a lock.
pub type UdfRelease = unsafe extern "C" fn(user: *const c_void);

/// Wakes whoever waits for a query. Has the signature of libuv's `uv_async_send`.
pub type CollectNotify = unsafe extern "C" fn(handle: *mut c_void) -> i32;

/// An error to return from a `UdfCallback`. Invalid UTF-8 in `msg` is replaced.
#[no_mangle]
pub unsafe extern "C" fn polars_error_new(msg: *const u8, len: usize) -> *const polars_error_t {
    guard_error(|| {
        if len == 0 {
            return make_error("");
        }
        make_error(String::from_utf8_lossy(std::slice::from_raw_parts(
            msg, len,
        )))
    })
}

/// An expression that calls a Julia function on whole columns, batches or groups of them.
///
/// `return_type` is a borrowed series whose dtype is the one the function returns. If it is null,
/// polars calls the function on dummy data to find out. `elementwise` promises that rows are
/// independent, `returns_scalar` that the function returns one value per group.
///
/// `release(user)` is called exactly once, whether this succeeds or not.
#[no_mangle]
pub unsafe extern "C" fn polars_expr_map_batches(
    exprs: *const *const polars_expr_t,
    n: usize,
    call: UdfCallback,
    release: UdfRelease,
    user: *const c_void,
    return_type: *const polars_series_t,
    elementwise: bool,
    returns_scalar: bool,
    out: *mut *const polars_expr_t,
) -> *const polars_error_t {
    guard_error(|| {
        // TODO: build an `Expr::AnonymousFunction` over an `AnonymousColumnsUdf`.
        // - Don't set `FunctionFlags::OPTIONAL_RE_ENTRANT`, although upstream's Python UDFs do. With
        //   it, the streaming engine calls the function on tokio's blocking threads, which come and
        //   go, and Julia never frees the slot of a thread it has seen.
        // - Check the length of the result when `elementwise`: the streaming engine doesn't.
        // - Check the dtype of the result, and cast it where upstream's Python UDFs do: polars
        //   relies on it.
        let _ = (read_exprs(exprs, n), call, return_type);
        let _ = (elementwise, returns_scalar, out);
        release(user);
        make_error("polars_expr_map_batches is not implemented yet")
    })
}

/// A numeric or Boolean series copied from the caller's memory. `valid` has one byte per value, zero
/// for a null; it is itself null if there are no nulls.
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
    guard_error(|| {
        // TODO: one arm per numeric type, plus Boolean; an error for any other type.
        // It must copy: a function may reuse its output buffer for the next call.
        let _ = (value_type, values, valid, len, out);
        make_error("polars_series_new_primitive is not implemented yet")
    })
}

/// Starts `df` on another thread and returns at once. When the query is done, writes its result to
/// `out` or its error to `out_err`, then calls `notify(handle)`.
///
/// If this returns an error, the query was not started and `notify` is never called. Otherwise
/// `out`, `out_err` and `handle` must stay valid until `notify` is called.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_collect_async(
    df: *mut polars_lazy_frame_t,
    engine: polars_engine_t,
    notify: CollectNotify,
    handle: *mut c_void,
    out: *mut *mut polars_dataframe_t,
    out_err: *mut *const polars_error_t,
) -> *const polars_error_t {
    guard_error(|| {
        // TODO: hand the query to a parked driver thread, or start one if none is idle.
        // - Reuse them: Julia never frees the slot of a thread it has seen.
        // - Return an error if a thread can't be started.
        let _ = (df, engine, notify, handle, out, out_err);
        make_error("polars_lazy_frame_collect_async is not implemented yet")
    })
}
