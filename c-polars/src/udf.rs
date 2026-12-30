//! Julia functions as polars expressions, and running a query without holding up its caller.
//!
//! polars calls a user's function from its own threads, several at once. Two things follow:
//!
//! - A Julia error or a Rust panic must never cross the boundary, so the callback reports failure by
//!   returning a `polars_error_t`, which `polars_error_new` makes.
//! - Julia's event loop has to keep running during the query, or a function that prints, sleeps or
//!   takes a contended lock waits forever. `polars_lazy_frame_collect_async` is for that: it runs the
//!   query on another thread and says when it is done.
use std::cell::RefCell;
use std::ffi::c_void;
use std::panic::{catch_unwind, set_hook, take_hook, AssertUnwindSafe};
use std::sync::atomic::{fence, AtomicU64, Ordering::SeqCst};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex, MutexGuard, Once};

use polars::prelude::*;
use polars_core::utils::arrow::array::BooleanArray;
use polars_core::utils::arrow::bitmap::Bitmap;
use polars_error::abort::{catch_polars_abort, polars_abort_ooc_out_of_disk};
use polars_plan::dsl::udf::infer_udf_output_dtype;
use polars_plan::prelude::{
    new_column_udf, AnonymousColumnsUdf, ColumnsUdf, FunctionFlags, FunctionOptions,
};

use crate::{
    batches::{interrupt_all, Batches},
    dataframe::{all_frames, collect_all, polars_lazy_frame_collect},
    expr::make_expr,
    ffi_util::*,
    guard_error, make_error, polars_error_t,
    series::make_series,
    types::*,
    value::polars_value_type_t,
};

/// Calls the user's function on `n` series. Takes ownership of every handle in `inputs`, on failure
/// too. On success it writes an owned handle to `out` and returns null, otherwise it returns an owned
/// error.
pub type UdfCallback = Option<
    unsafe extern "C" fn(
        user: *const c_void,
        inputs: *const *mut polars_series_t,
        n: usize,
        out: *mut *mut polars_series_t,
    ) -> *const polars_error_t,
>;

/// Tells the owner of `user` that polars holds no reference to it any more. Runs on any thread,
/// possibly inside a Julia finalizer, so it must not wait for a lock.
pub type UdfRelease = Option<unsafe extern "C" fn(user: *const c_void)>;

/// Wakes whoever waits for a query. Has the signature of libuv's `uv_async_send`.
pub type CollectNotify = unsafe extern "C" fn(handle: *mut c_void) -> i32;

/// A function of the user's. Dropping it tells Julia that it isn't needed anymore.
struct Callback {
    call: UdfCallback,
    release: UdfRelease,
    user: *const c_void,
}

// SAFETY: a `UdfCallback` and a `UdfRelease` have to work on any thread, and several at once.
unsafe impl Send for Callback {}
unsafe impl Sync for Callback {}

impl Drop for Callback {
    fn drop(&mut self) {
        if let Some(release) = self.release {
            unsafe { release(self.user) }
        }
    }
}

impl Callback {
    fn call(&self, inputs: &[Column]) -> PolarsResult<Column> {
        let Some(call) = self.call else {
            polars_bail!(InvalidOperation:
                "a query can't call a Julia function while a package is being precompiled");
        };
        let inputs: Vec<_> = inputs
            .iter()
            .map(|column| make_series(column.as_materialized_series().clone()))
            .collect();
        let mut out = std::ptr::null_mut();
        let err = unsafe { call(self.user, inputs.as_ptr(), inputs.len(), &mut out) };
        if !err.is_null() {
            let err = unsafe { Box::from_raw(err.cast_mut()) };
            return Err(PolarsError::ComputeError(err.msg.into()));
        }
        polars_ensure!(!out.is_null(), ComputeError: "the Julia function returned nothing");
        Ok(unsafe { Box::from_raw(out) }.inner.into_column())
    }
}

/// Modelled on upstream's `PythonUdfExpression`.
struct JuliaUdf {
    callback: Callback,
    return_type: Option<DataType>,
    elementwise: bool,
    returns_scalar: bool,
    /// What the function returns for inputs of these types, if there is no `return_type`. More than one
    /// entry if the same expression is used on several frames.
    inferred: Mutex<Vec<(Vec<DataType>, DataType)>>,
}

impl JuliaUdf {
    /// The type that the function returns for `inputs`.
    fn output_type(&self, inputs: &[Field]) -> PolarsResult<DataType> {
        if let Some(return_type) = &self.return_type {
            return Ok(return_type.clone());
        }
        let types: Vec<_> = inputs.iter().map(|field| field.dtype().clone()).collect();
        let known = self.inferred().iter().find(|(t, _)| *t == types).cloned();
        if let Some((_, output)) = known {
            return Ok(output);
        }
        // Not under the lock, since the function may do anything.
        let output = self.infer_type(inputs)?;
        self.inferred().push((types, output.clone()));
        Ok(output)
    }

    fn inferred(&self) -> MutexGuard<'_, Vec<(Vec<DataType>, DataType)>> {
        self.inferred.lock().unwrap_or_else(|err| err.into_inner())
    }

    /// Finds out what the function returns by calling it on made-up data.
    fn infer_type(&self, inputs: &[Field]) -> PolarsResult<DataType> {
        let failed = RefCell::new(None);
        let call = |inputs: &[Column]| {
            let result = self.callback.call(inputs);
            result.inspect_err(|err| *failed.borrow_mut() = Some(err.to_string()))
        };
        infer_udf_output_dtype(&call, inputs).ok_or_else(|| {
            let reason = failed.take().unwrap_or("its input is of unknown type".into());
            polars_err!(InvalidOperation:
                "can't find out what the Julia function returns by calling it on made-up data ({}); \
                pass `return_type`", reason)
        })
    }
}

/// Whether a function may return `from` instead of `to`: only nulls and decimals are converted.
///
/// Not `matches_schema_type`, which lets through arrays of another width and structs with other field
/// names as if they needed no conversion.
fn can_become(from: &DataType, to: &DataType) -> bool {
    match (from, to) {
        (DataType::Null, _) | (DataType::Decimal(..), DataType::Decimal(..)) => true,
        (DataType::List(from), DataType::List(to)) => can_become(from, to),
        (DataType::Array(from, n), DataType::Array(to, m)) => n == m && can_become(from, to),
        (DataType::Struct(from), DataType::Struct(to)) => {
            let mut pairs = from.iter().zip(to);
            from.len() == to.len()
                && pairs.all(|(from, to)| {
                    from.name() == to.name() && can_become(from.dtype(), to.dtype())
                })
        }
        _ => from == to,
    }
}

impl ColumnsUdf for JuliaUdf {
    fn call_udf(&self, inputs: &mut [Column]) -> PolarsResult<Column> {
        let out = self.callback.call(inputs)?;

        // The streaming engine doesn't check this. An input of length 1 may be a literal.
        let rows = inputs.iter().map(Column::len).find(|&len| len != 1);
        let rows = rows.unwrap_or(1);
        polars_ensure!(!self.elementwise || out.len() == rows, ShapeMismatch:
            "a Julia function with `elementwise = true` must return a value for each row, but \
            returned {} for {}", out.len(), rows);
        polars_ensure!(!self.returns_scalar || out.len() == 1, ShapeMismatch:
            "a Julia function with `returns_scalar = true` must return a single value, but \
            returned {}", out.len());

        // polars relies on this being the type it was told.
        let fields: Vec<_> = inputs.iter().map(|c| c.field().into_owned()).collect();
        let expected = self.output_type(&fields)?;
        if *out.dtype() == expected {
            return Ok(out);
        }
        polars_ensure!(self.return_type.is_some() || !expected.is_null(), SchemaMismatch:
            "the Julia function returned values of type {:?}, but only nulls when polars called it on \
            made-up data to find that type; pass `return_type`", out.dtype());
        polars_ensure!(can_become(out.dtype(), &expected), SchemaMismatch:
            "the Julia function returned values of type {:?} instead of {:?}; pass the right \
            `return_type`", out.dtype(), expected);
        out.strict_cast(&expected)
    }
}

impl AnonymousColumnsUdf for JuliaUdf {
    fn as_column_udf(self: Arc<Self>) -> Arc<dyn ColumnsUdf> {
        self
    }

    /// For state that belongs to one query, of which there is none here.
    fn deep_clone(self: Arc<Self>) -> Arc<dyn AnonymousColumnsUdf> {
        self
    }

    fn get_field(&self, _schema: &Schema, inputs: &[Field]) -> PolarsResult<Field> {
        polars_ensure!(!inputs.is_empty(), InvalidOperation:
            "there is no column to call the Julia function with");
        let name = inputs[0].name().clone();
        Ok(Field::new(name, self.output_type(inputs)?))
    }
}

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
/// With `expand`, an expression that stands for several columns gives an input for each of them. Without
/// it, there is one result for each of these columns.
///
/// `release(user)` is called exactly once, whether this succeeds or not.
///
/// If `call` is null, a query fails instead of calling the function. Julia needs that while it
/// precompiles a package, which never ends once a thread of polars' has run Julia code. `release` can be
/// null too, for the same reason.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_expr_map_columns(
    exprs: *const *const polars_expr_t,
    n: usize,
    call: UdfCallback,
    release: UdfRelease,
    user: *const c_void,
    return_type: *const polars_series_t,
    elementwise: bool,
    returns_scalar: bool,
    expand: bool,
    out: *mut *const polars_expr_t,
) -> *const polars_error_t {
    let callback = Callback {
        call,
        release,
        user,
    };
    guard_error(move || {
        if n == 0 {
            return make_error("a Julia function needs at least one expression as its input");
        }
        if elementwise && returns_scalar {
            return make_error("`elementwise` and `returns_scalar` can't both be true");
        }
        // Upstream sets `OPTIONAL_RE_ENTRANT` for Python functions, in case they run a query. With
        // it, the streaming engine calls the function on tokio's blocking threads, which come and
        // go, and Julia never frees the slot of a thread it has seen. Such a query works without.
        let mut flags = FunctionFlags::default();
        if elementwise {
            flags.set_elementwise();
        }
        if returns_scalar {
            flags |= FunctionFlags::RETURNS_SCALAR;
        }
        if expand {
            flags |= FunctionFlags::INPUT_WILDCARD_EXPANSION;
        }
        let function = JuliaUdf {
            callback,
            return_type: return_type.as_ref().map(|s| s.inner.dtype().clone()),
            elementwise,
            returns_scalar,
            inferred: Mutex::default(),
        };
        *out = make_expr(Expr::AnonymousFunction {
            input: read_exprs(exprs, n),
            function: new_column_udf(function),
            options: FunctionOptions {
                flags,
                ..Default::default()
            },
            fmt_str: Box::new("julia_udf".into()),
        });
        std::ptr::null()
    })
}

/// [`polars_expr_map_columns`] without `expand`.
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
    guard_error(move || {
        polars_expr_map_columns(
            exprs,
            n,
            call,
            release,
            user,
            return_type,
            elementwise,
            returns_scalar,
            false,
            out,
        )
    })
}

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
            other => return make_error(format!("{other:?} is neither numeric nor Boolean")),
        };
        *out = make_series(series);
        std::ptr::null()
    })
}

/// For a thread that runs queries. polars plans them recursively, so a query of many steps needs a deep
/// stack. This is well above the usual 8 MiB of Julia's main thread, where a query runs if there are no
/// Julia functions. The memory is only taken as it is used.
const QUERY_STACK: usize = 64 << 20;

/// A query for another thread, and where to put its result.
struct Query {
    frame: polars_lazy_frame_t,
    engine: polars_engine_t,
    out: QueryOut,
    caller: Caller,
    /// What [`INTERRUPTIONS`] was when the caller asked for this query.
    interruptions: u64,
}

/// How often `polars_interrupt_queries` was called. polars forgets an interruption if no query runs in
/// `catch_polars_abort` yet, so one that is only being started has to find out by itself.
static INTERRUPTIONS: AtomicU64 = AtomicU64::new(0);

/// Where the result of a query goes: one frame, or an array of this many of them, or nowhere, if the query
/// itself hands it over in batches.
enum QueryOut {
    One(*mut *mut polars_dataframe_t),
    All(usize, *mut *mut *mut polars_dataframe_t),
    Batches,
}

/// Who wants to know when a query is over, and how it ended.
enum Caller {
    Waiting {
        notify: CollectNotify,
        handle: *mut c_void,
        out_err: *mut *const polars_error_t,
    },
    Batches(Arc<Batches>),
}

impl Caller {
    unsafe fn tell(self, err: *const polars_error_t) {
        match self {
            Caller::Waiting {
                notify,
                handle,
                out_err,
            } => {
                *out_err = err;
                notify(handle);
            }
            Caller::Batches(batches) => batches.end(err),
        }
    }
}

// SAFETY: the caller leaves the pointers alone until `notify` is called.
unsafe impl Send for Query {}

/// The threads that wait for their next query. They are kept, because Julia never frees the slot of
/// a thread it has seen.
static IDLE: Mutex<Vec<Sender<Query>>> = Mutex::new(Vec::new());

fn idle_threads() -> MutexGuard<'static, Vec<Sender<Query>>> {
    IDLE.lock().unwrap_or_else(|err| err.into_inner())
}

impl Query {
    /// Runs the query on the current thread, which gets its next one through `thread`.
    unsafe fn run(self, thread: &Sender<Query>) {
        let Query {
            mut frame,
            engine,
            out,
            caller,
            interruptions,
        } = self;
        // The frame is dropped in here too, before anyone hears that the query is done.
        let run = AssertUnwindSafe(move || {
            // From here on, polars notices an interruption. The fence is for one that comes right now:
            // either it is counted already, or it finds this query running.
            fence(SeqCst);
            if INTERRUPTIONS.load(SeqCst) != interruptions {
                drop(frame);
                return make_error(INTERRUPTED);
            }
            match out {
                QueryOut::One(out) => polars_lazy_frame_collect(&mut frame, engine, out),
                QueryOut::All(n, out) => collect_all(&frame, n, engine, out),
                QueryOut::Batches => run_sink(frame, engine),
            }
        });
        // Only what runs in `catch_polars_abort` can be interrupted. The error is made in `run` already,
        // unless another query was interrupted that isn't over yet.
        let err = guard_error(|| {
            catch_polars_abort(run).unwrap_or_else(|_| {
                // Waiting for the end of the other isn't an option, as that may be waiting for this one.
                make_error(
                    "the query wasn't started, as another that was interrupted isn't over yet",
                )
            })
        });
        // First, or the caller's next query might find no idle thread.
        idle_threads().push(thread.clone());
        caller.tell(err);
    }

    /// Runs the query on an idle thread, or on a new one if there is none.
    fn start(mut self) -> std::io::Result<()> {
        loop {
            // Not in a `while let`, which would hold on to the lock.
            let Some(thread) = idle_threads().pop() else {
                break;
            };
            match thread.send(self) {
                Ok(()) => return Ok(()),
                Err(unsent) => self = unsent.0, // that thread is gone
            }
        }
        let (thread, queries) = channel::<Query>();
        std::thread::Builder::new()
            .name("polars-jl-query".into())
            .stack_size(QUERY_STACK)
            .spawn(move || {
                unsafe { self.run(&thread) };
                for query in queries {
                    unsafe { query.run(&thread) };
                }
            })
            .map(drop)
    }
}

/// The error of an interrupted query.
pub(crate) const INTERRUPTED: &str = "the query was interrupted";

/// Whether this is the message of a panic by which polars leaves an interrupted query.
pub(crate) fn is_interruption(panic: &str) -> bool {
    panic.contains("__POLARS_ABORT_")
}

/// Stops the queries that run on threads of their own, soon but not at once: polars looks now and then
/// whether it should. They end with an error, and so do those that are started before all of them are over.
///
/// For Ctrl-C. In Python, polars has a signal handler for it, which Julia's own would never let run. The
/// only other way to make polars stop is what it does itself when there is no space left on the disk.
#[no_mangle]
pub extern "C" fn polars_interrupt_queries() {
    static QUIET: Once = Once::new();
    QUIET.call_once(|| {
        let hook = take_hook();
        set_hook(Box::new(move |panic| {
            let payload = panic.payload();
            let message = payload
                .downcast_ref::<&str>()
                .copied()
                .or_else(|| payload.downcast_ref::<String>().map(String::as_str));
            if !message.is_some_and(is_interruption) {
                hook(panic);
            }
        }));
    });
    INTERRUPTIONS.fetch_add(1, SeqCst);
    fence(SeqCst);
    interrupt_all();
    // It panics here too.
    let _ = catch_unwind(|| polars_abort_ooc_out_of_disk());
}

/// Runs a query that hands over its result by itself.
unsafe fn run_sink(frame: polars_lazy_frame_t, engine: polars_engine_t) -> *const polars_error_t {
    guard_error(|| {
        tri!(frame.inner.collect_with_engine(engine.into()));
        std::ptr::null()
    })
}

/// Starts `lf`, which sends its result to `batches`, on another thread. If this returns an error, the query
/// was not started.
pub(crate) fn start_batches(
    lf: LazyFrame,
    engine: polars_engine_t,
    batches: Arc<Batches>,
) -> std::io::Result<()> {
    Query {
        frame: polars_lazy_frame_t {
            inner: lf,
            sink: None,
        },
        engine,
        out: QueryOut::Batches,
        caller: Caller::Batches(batches),
        interruptions: INTERRUPTIONS.load(SeqCst),
    }
    .start()
}

/// Starts `df` on another thread and returns at once. When the query is done, writes its result to
/// `out` and null to `out_err`, or its error to `out_err`, then calls `notify(handle)`.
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
        let query = Query {
            frame: polars_lazy_frame_t {
                inner: (*df).inner.clone(),
                sink: (*df).sink.clone(),
            },
            engine,
            out: QueryOut::One(out),
            caller: Caller::Waiting {
                notify,
                handle,
                out_err,
            },
            interruptions: INTERRUPTIONS.load(SeqCst),
        };
        if let Err(err) = query.start() {
            // The query doesn't run, so it can't close the file of its sink.
            let _stop = (*df).sink.as_ref().map(|sink| sink.stop_on_drop());
            return make_error(err);
        }
        std::ptr::null()
    })
}

/// [`polars_lazy_frame_collect_all`](crate::dataframe::polars_lazy_frame_collect_all) on another thread,
/// as [`polars_lazy_frame_collect_async`] is for a single query. `out` receives the array of `n` frames.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_collect_all_async(
    frames: *const *mut polars_lazy_frame_t,
    n: usize,
    engine: polars_engine_t,
    notify: CollectNotify,
    handle: *mut c_void,
    out: *mut *mut *mut polars_dataframe_t,
    out_err: *mut *const polars_error_t,
) -> *const polars_error_t {
    guard_error(|| {
        let query = Query {
            frame: tri!(all_frames(frames, n)),
            engine,
            out: QueryOut::All(n, out),
            caller: Caller::Waiting {
                notify,
                handle,
                out_err,
            },
            interruptions: INTERRUPTIONS.load(SeqCst),
        };
        tri!(query.start());
        std::ptr::null()
    })
}
