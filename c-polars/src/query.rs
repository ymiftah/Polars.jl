//! Running a query without holding up its caller: on another thread, which says when it is done.

use std::ffi::c_void;
use std::panic::{catch_unwind, set_hook, take_hook, AssertUnwindSafe};
use std::sync::atomic::Ordering::SeqCst;
use std::sync::atomic::{fence, AtomicU64};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex, MutexGuard, Once};

use polars::prelude::*;
use polars_error::abort::{catch_polars_abort, polars_abort_ooc_out_of_disk};

use crate::batches::{interrupt_all, Batches};
use crate::lazyframe::{
    all_frames, collect_all, polars_lazy_frame_collect, polars_lazy_frame_profile,
};
use crate::types::*;
use crate::{guard_error, make_error, polars_error_t, Failed};

/// Wakes whoever waits for a query. Has the signature of libuv's `uv_async_send`.
pub type CollectNotify = unsafe extern "C" fn(handle: *mut c_void) -> i32;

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
    /// Two frames, the result and how long each step took.
    Profile(*mut *mut *mut polars_dataframe_t),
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
        // Whatever happens, also if the query doesn't even start: the files of its sink are closed then.
        let sink = frame.sink.clone();
        let stop = sink.as_ref().map(|sink| sink.stop_on_drop());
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
                QueryOut::Profile(out) => polars_lazy_frame_profile(&mut frame, out),
                QueryOut::Batches => run_sink(frame, engine),
            }
        });
        // Only what runs in `catch_polars_abort` can be interrupted. The error is made in `run` already,
        // unless another query was interrupted that isn't over yet.
        let err = guard_error(|| match catch_polars_abort(run) {
            Ok(err) => Failed::check(err),
            // Waiting for the end of the other isn't an option, as that may be waiting for this one.
            Err(_) => Err(
                "the query wasn't started, as another that was interrupted isn't over yet".into(),
            ),
        });
        drop(stop);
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
        frame.inner.collect_with_engine(engine.into())?;
        Ok(())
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
            return Err(err.into());
        }
        Ok(())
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
            frame: all_frames(frames, n)?,
            engine,
            out: QueryOut::All(n, out),
            caller: Caller::Waiting {
                notify,
                handle,
                out_err,
            },
            interruptions: INTERRUPTIONS.load(SeqCst),
        };
        query.start()?;
        Ok(())
    })
}

/// [`polars_lazy_frame_profile`](crate::lazyframe::polars_lazy_frame_profile) on another thread, as
/// [`polars_lazy_frame_collect_async`] is for a query that isn't measured.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_profile_async(
    df: *mut polars_lazy_frame_t,
    notify: CollectNotify,
    handle: *mut c_void,
    out: *mut *mut *mut polars_dataframe_t,
    out_err: *mut *const polars_error_t,
) -> *const polars_error_t {
    guard_error(|| {
        let query = Query {
            frame: polars_lazy_frame_t {
                inner: (*df).inner.clone(),
                sink: (*df).sink.clone(),
            },
            engine: polars_engine_t::PolarsEngineInMemory,
            out: QueryOut::Profile(out),
            caller: Caller::Waiting {
                notify,
                handle,
                out_err,
            },
            interruptions: INTERRUPTIONS.load(SeqCst),
        };
        query.start()?;
        Ok(())
    })
}
