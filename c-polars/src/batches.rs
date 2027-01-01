//! The result of a query in parts, one after the other, while the query is still running.
//!
//! The query runs on a thread of its own, as every query with Julia functions has to (see `query.rs`). It
//! waits before it makes more of its result than one batch ahead. Whoever reads the batches may stop
//! reading at any time. Then the query has to end too, or its threads would wait forever.
use std::ffi::c_void;
use std::num::NonZeroUsize;
use std::sync::{Arc, Condvar, Mutex, MutexGuard, TryLockError, Weak};
use std::time::Duration;

use polars::prelude::*;

use crate::{
    guard_error, polars_error_t,
    query::{start_batches, CollectNotify, INTERRUPTED},
    types::*,
    Failed,
};

/// Wakes whoever waits for a batch, see [`CollectNotify`].
pub type BatchNotify = Option<unsafe extern "C" fn(handle: *mut c_void) -> i32>;

/// What the query and the reader share.
#[derive(Default)]
pub(crate) struct Batches {
    state: Mutex<State>,
    changed: Condvar,
}

#[derive(Default)]
pub(crate) struct State {
    ready: Option<DataFrame>,
    /// The query was told to end early, so its result is cut short. Whoever goes on reading hears of it.
    stopped: bool,
    over: bool,
    error: Option<Box<polars_error_t>>,
    /// Whom to tell, once, that there is something new.
    waiting: Option<(CollectNotify, *mut c_void)>,
}

// SAFETY: `handle` stays valid until `notify` is called on it, or the reader is told that it needn't be.
unsafe impl Send for State {}

/// The queries that aren't over yet.
static RUNNING: Mutex<Vec<Weak<Batches>>> = Mutex::new(Vec::new());

fn running() -> MutexGuard<'static, Vec<Weak<Batches>>> {
    RUNNING.lock().unwrap_or_else(|err| err.into_inner())
}

impl Batches {
    pub(crate) fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|err| err.into_inner())
    }

    fn wait<'a>(&self, state: MutexGuard<'a, State>) -> MutexGuard<'a, State> {
        self.changed
            .wait(state)
            .unwrap_or_else(|err| err.into_inner())
    }

    fn announce(&self, mut state: MutexGuard<'_, State>) {
        if let Some((notify, handle)) = state.waiting.take() {
            // With the lock still held, so that the reader can't free `handle` meanwhile.
            unsafe { notify(handle) };
        }
        drop(state);
        self.changed.notify_all();
    }

    /// Hands over a batch, after the one before it was taken. Returns whether the query should stop.
    fn send(&self, df: DataFrame) -> bool {
        let mut state = self.lock();
        while state.ready.is_some() && !state.stopped {
            state = self.wait(state);
        }
        if !state.stopped {
            state.ready = Some(df);
            self.announce(state);
            return false;
        }
        true
    }

    /// The query is over, with this error or null.
    pub(crate) unsafe fn end(&self, err: *const polars_error_t) {
        running().retain(|other| !std::ptr::eq(other.as_ptr(), self));
        let mut state = self.lock();
        state.over = true;
        state.error = (!err.is_null()).then(|| Box::from_raw(err.cast_mut()));
        self.announce(state);
    }

    /// Makes the query end when it has its next batch, which it doesn't wait for then.
    fn interrupt(&self) {
        self.lock().stopped = true;
        self.changed.notify_all();
    }

    /// The same, for a reader that doesn't want to hear of it.
    fn stop(&self) {
        self.stop_locked(self.lock());
    }

    /// The same, for a finalizer.
    pub(crate) fn stop_if_possible(&self) {
        // If a signal ends Julia, it may leave the code of its main thread anywhere, and run the finalizers there. So
        // this thread may hold the lock itself, in a `polars_batches_next` that never goes on. Nobody else has
        // it for long.
        let mut state = self.state.try_lock();
        for _ in 0..200 {
            if !matches!(state, Err(TryLockError::WouldBlock)) {
                break;
            }
            std::thread::sleep(Duration::from_millis(1));
            state = self.state.try_lock();
        }
        match state {
            Ok(state) => self.stop_locked(state),
            Err(TryLockError::Poisoned(err)) => self.stop_locked(err.into_inner()),
            Err(TryLockError::WouldBlock) => {}
        }
    }

    fn stop_locked(&self, mut state: MutexGuard<'_, State>) {
        state.stopped = true;
        state.waiting = None;
        let unread = state.ready.take();
        drop(state);
        self.changed.notify_all();
        drop(unread);
    }
}

/// Makes all queries end that are read in batches. One that waits for its reader can't see that polars wants
/// it to stop, and until it has ended, polars doesn't start another one.
pub(crate) fn interrupt_all() {
    let running: Vec<_> = running().iter().filter_map(Weak::upgrade).collect();
    running.iter().for_each(|batches| batches.interrupt());
}

/// The reader's end of a query that [`polars_lazy_frame_collect_batches`] started.
pub struct polars_batches_t {
    inner: Arc<Batches>,
}

impl Opaque for polars_batches_t {}

impl Drop for polars_batches_t {
    fn drop(&mut self) {
        self.inner.stop_if_possible();
    }
}

/// Starts `df` on another thread, and returns at once with the handle to read its result from, with
/// [`polars_batches_next`]. All batches but the last have `chunk_size` rows, or as many as polars likes if
/// that is null.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_collect_batches(
    df: *mut polars_lazy_frame_t,
    engine: polars_engine_t,
    maintain_order: bool,
    chunk_size: *const usize,
    out: *mut *mut polars_batches_t,
) -> *const polars_error_t {
    guard_error(|| {
        let chunk_size = match chunk_size.as_ref() {
            Some(n) => {
                Some(NonZeroUsize::new(*n).ok_or("the size of a batch has to be at least 1")?)
            }
            None => None,
        };
        let batches = Arc::new(Batches::default());
        let sender = batches.clone();
        let send = PlanCallback::new(move |df| Ok(sender.send(df)));
        let lf = (*df).inner.clone();
        let lf = lf.sink_batches(send, maintain_order, chunk_size)?;
        running().push(Arc::downgrade(&batches));
        if let Err(err) = start_batches(lf, engine, batches.clone()) {
            batches.end(std::ptr::null());
            return Err(err.into());
        }
        *out = polars_batches_t { inner: batches }.into_handle();
        Ok(())
    })
}

/// Writes the next batch to `out`, or true to `over` if there are no more. An error of the query is
/// returned once, in place of the batch that it kept from being made. That the query was interrupted or
/// stopped is an error each time.
///
/// If there is no batch within a millisecond, and `notify` isn't null, this writes null and false, and calls
/// `notify(handle)` once when it is worth asking again. `handle` has to stay valid until this function
/// returned something else, or an error, or until [`polars_batches_stop`]. Without `notify`, this waits.
#[no_mangle]
pub unsafe extern "C" fn polars_batches_next(
    batches: *mut polars_batches_t,
    notify: BatchNotify,
    handle: *mut c_void,
    out: *mut *mut polars_dataframe_t,
    over: *mut bool,
) -> *const polars_error_t {
    guard_error(|| {
        let batches = &(*batches).inner;
        *out = std::ptr::null_mut();
        *over = false;
        let mut state = batches.lock();
        state.waiting = None;
        if notify.is_some() && state.ready.is_none() && !state.over {
            // Often it is ready soon, and to be told so through an event loop takes longer than that.
            let timeout = Duration::from_millis(1);
            state = match batches.changed.wait_timeout(state, timeout) {
                Ok((state, _)) => state,
                Err(err) => err.into_inner().0,
            };
        }
        while state.ready.is_none() && !state.over {
            if let Some(notify) = notify {
                state.waiting = Some((notify, handle));
                return Ok(());
            }
            state = batches.wait(state);
        }
        if let Some(df) = state.ready.take() {
            drop(state);
            batches.changed.notify_all();
            *out = make_dataframe(df);
            return Ok(());
        }
        *over = true;
        if state.stopped {
            return Err(INTERRUPTED.into());
        }
        match state.error.take() {
            Some(err) => Err(Failed(Box::into_raw(err))),
            None => Ok(()),
        }
    })
}

/// Tells the query to end when it has its next batch, and forgets whom to notify. [`polars_batches_next`]
/// says when it has ended.
#[no_mangle]
pub unsafe extern "C" fn polars_batches_stop(batches: *mut polars_batches_t) {
    (*batches).inner.stop();
}

/// Tells the query to end, if it hasn't, and doesn't wait for that. Never waits for long, so a finalizer can
/// call this.
#[no_mangle]
pub unsafe extern "C" fn polars_batches_destroy(batches: *mut polars_batches_t) {
    Opaque::destroy(batches);
}

/// How many queries that are read in batches haven't ended: those that were told to, or the others. Each of
/// them has a thread that may be waiting, of which polars doesn't start more than 512.
#[no_mangle]
pub extern "C" fn polars_batches_running(stopped: bool) -> usize {
    let running: Vec<_> = running().iter().filter_map(Weak::upgrade).collect();
    let is_counted = |batches: &&Arc<Batches>| batches.lock().stopped == stopped;
    running.iter().filter(is_counted).count()
}

/// Tells all queries whose batches are being read to end, and returns how many haven't yet.
#[no_mangle]
pub extern "C" fn polars_batches_stop_all() -> usize {
    let running: Vec<_> = running().iter().filter_map(Weak::upgrade).collect();
    running.iter().for_each(|batches| batches.stop());
    running.len()
}
