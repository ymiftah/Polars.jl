//! # Ownership conventions
//!
//! Handles (`polars_dataframe_t`, `polars_lazy_frame_t`, `polars_expr_t`, ...) are opaque
//! `Box`-allocated pointers; the caller owns every handle it receives and frees it with the
//! matching `*_destroy`. Three shapes, applied consistently by category:
//!
//! - **Constructors** (`scan_parquet`, `group_by`, `clone`, `unique`, `drop`, ...) return a
//!   *fresh* handle -- directly when infallible, else via an `out` param with a
//!   `*const polars_error_t` return. Inputs are only read/cloned, never consumed.
//! - **In-place mutators** (`select`, `with_columns`, `sort`, `filter`, `head`, `tail`) mutate
//!   `(*handle).inner` through `&mut` and return void. They are deliberately *not* out-param
//!   constructors: the Julia wrapper clones first (`select(df) = _select!(clone(df), ...)`), so
//!   no caller ever observes the mutation and the value-semantics live one layer up. Handles
//!   never alias -- each mutator replaces `inner` wholesale, so a `polars_lazy_frame_clone`d
//!   sibling is unaffected.
//! - **Destructors** (`*_destroy`) reclaim the `Box` and drop it.
//!
//! Note that argument handles are always borrowed, never consumed: `polars_lazy_frame_filter`
//! clones the `Expr` it is given, and the caller still owns (and must destroy) that `Expr`.
//!
//! `polars_dataframe_write_*` clone `(*handle).inner` before writing (a refcount bump per column).
//! Upstream's writers take `&mut DataFrame` and rechunk it in place when its columns' chunks don't
//! line up, so handing them the caller's own frame made a write mutate it -- and two threads
//! writing, or one writing and one reading, the same frame freed columns under each other.
//!
//! # C ABI trust boundary
//!
//! Every `#[repr(C)]` enum crossing this boundary is passed/returned by value and matched against
//! its declared variants. Rust considers an out-of-range discriminant (or a `bool` byte other than
//! `0`/`1`) to be undefined behavior *before* any `match` runs, so the Julia side is the single
//! source of truth for these values: the `@cenum` mirrors in `src/api/generated.jl` are generated
//! from `include/polars.h`, and callers must only ever pass in-range discriminants. Boolean *masks*
//! read from caller memory (e.g. `descending` arrays) are read as bytes and normalized rather than
//! reinterpreted as `&[bool]` (see `ffi_util::read_bool_mask`) precisely to avoid that UB.
//!
//! Handle pointers (`*const`/`*mut polars_foo_t`) are non-null, and **this is unchecked**: every
//! entry point dereferences its handle arguments directly, so passing null is undefined behavior,
//! not a reportable error. A `debug_assert`-style null trap is deliberately *not* used here -- it
//! would fire on well under half the surface, and a failed assertion aborts the process across
//! `extern "C"` anyway (see `guard_error`, which the destructors and the infallible entry points
//! do not run inside), so it neither enforces the contract nor degrades gracefully. The Julia
//! wrapper is the layer that guarantees non-null, via one finalizer-owned handle per object.
//!
//! Individual arguments *may* be nullable where a function's own doc says so -- optional scalars
//! (`sample_n`'s `seed`, `fill_null_with_strategy`'s `limit`, every `*const usize`/`*const i32`
//! knob in `io/`), optional handles (`replace_strict`'s `default`, `over`'s `order_by`,
//! `cloud_options`), and optional strings (null pointer; see
//! `ffi_util::read_opt_str`). That set is large and grows with the API, so each function documents
//! its own rather than this list trying to stay exhaustive: if a pointer's own doc does not call it
//! optional, it must be non-null.
#![allow(non_camel_case_types)]
#![allow(clippy::missing_safety_doc)]
// The `#[repr(C)]` mirrors of polars' enums all share one prefix per type by design, and their `to_*` conversion
// methods take `self` by value since these are small Copy-able marker types -- both trip
// idioms clippy expects from ordinary Rust enums.
#![allow(clippy::enum_variant_names)]
#![allow(clippy::wrong_self_convention)]

/// Defines an `extern "C"` function that builds an `Expr`: `expr_fn!`, or `try_expr_fn!` if it can fail.
///
/// ```ignore
/// expr_fn!(polars_expr_std(expr: Expr, ddof: u8) => expr.std(ddof));
/// try_expr_fn!(polars_expr_alias(expr: Expr, name: *const u8, len: usize) => {
///     expr.alias(read_str(name, len)?)
/// });
/// ```
///
/// What is in the parentheses are the arguments of the C function, in the same order. `x: Expr` is a
/// `*const polars_expr_t` in C. It is only borrowed: `x` is a clone of its `Expr`, as the methods of
/// polars take them by value. Every other argument has the type that is written there.
///
/// After the `=>` comes the `Expr` to return. A doc comment for the header goes before the name, inside
/// of the call.
///
/// - `expr_fn!` returns the handle. It has nothing to return an error in, so the body must not be able to
///   panic (see `guard_error`).
/// - `try_expr_fn!` returns a `*const polars_error_t`, and has `out: *mut *const polars_expr_t` as one
///   more argument at the end. The body runs inside of `guard_error`, and `?` in it returns the error.
///   **Use this one for anything new**, unless it certainly can't fail.
///
/// rustfmt leaves these calls alone, so they are formatted by hand.
macro_rules! expr_fn {
    ($(#[$meta:meta])* $n:ident($($args:tt)*) => $body:expr $(,)?) => {
        expr_fn_impl!(@args plain [$(#[$meta])*] $n [] [] ($($args)*) $body);
    };
}

macro_rules! try_expr_fn {
    ($(#[$meta:meta])* $n:ident($($args:tt)*) => $body:expr $(,)?) => {
        expr_fn_impl!(@args fallible [$(#[$meta])*] $n [] [] ($($args)*) $body);
    };
}

/// Defines an `extern "C"` function that changes a lazy frame in place:
/// `lazy_frame_fn!(polars_lazy_frame_std(df, ddof: u8) => df.std(ddof));`
///
/// The first argument is a `*mut polars_lazy_frame_t` in C and the plan of the frame in the body, which
/// is the plan to put in its place. The others are as in `expr_fn!`. Nothing is returned, so the body
/// must not be able to panic.
macro_rules! lazy_frame_fn {
    ($(#[$meta:meta])* $n:ident($df:ident $(, $($args:tt)*)?) => $body:expr $(,)?) => {
        expr_fn_impl!(@args [in_place $df] [$(#[$meta])*] $n [] [] ($($($args)*)?) $body);
    };
}

/// The common part of the three macros above. `@args` takes the arguments one by one, and collects the
/// arguments of the C function and the `let`s that clone the `Expr`s. `@emit` writes the function.
macro_rules! expr_fn_impl {
    (@args $k:tt $m:tt $n:ident [$($sig:tt)*] [$($bind:tt)*] () $body:expr) => {
        expr_fn_impl!(@emit $k $m $n [$($sig)*] [$($bind)*] $body);
    };
    (@args $k:tt $m:tt $n:ident [$($sig:tt)*] [$($bind:tt)*]
        ($x:ident: Expr $(, $($rest:tt)*)?) $body:expr) => {
        expr_fn_impl!(@args $k $m $n [$($sig)* $x: *const $crate::types::polars_expr_t,]
            [$($bind)* let $x: ::polars::prelude::Expr = (*$x).inner.clone();]
            ($($($rest)*)?) $body);
    };
    (@args $k:tt $m:tt $n:ident [$($sig:tt)*] [$($bind:tt)*]
        ($x:ident: $t:ty $(, $($rest:tt)*)?) $body:expr) => {
        expr_fn_impl!(@args $k $m $n [$($sig)* $x: $t,] [$($bind)*] ($($($rest)*)?) $body);
    };
    (@emit plain [$(#[$meta:meta])*] $n:ident [$($sig:tt)*] [$($bind:tt)*] $body:expr) => {
        $(#[$meta])*
        #[no_mangle]
        pub unsafe extern "C" fn $n($($sig)*) -> *const $crate::types::polars_expr_t {
            $($bind)*
            $crate::expr::make_expr($body)
        }
    };
    (@emit fallible [$(#[$meta:meta])*] $n:ident [$($sig:tt)*] [$($bind:tt)*] $body:expr) => {
        $(#[$meta])*
        #[no_mangle]
        pub unsafe extern "C" fn $n(
            $($sig)*
            out: *mut *const $crate::types::polars_expr_t,
        ) -> *const $crate::polars_error_t {
            $crate::guard_error(|| {
                $($bind)*
                *out = $crate::expr::make_expr($body);
                Ok(())
            })
        }
    };
    (@emit [in_place $df:ident] [$(#[$meta:meta])*] $n:ident [$($sig:tt)*] [$($bind:tt)*] $body:expr) => {
        $(#[$meta])*
        #[no_mangle]
        pub unsafe extern "C" fn $n($df: *mut $crate::types::polars_lazy_frame_t, $($sig)*) {
            $($bind)*
            let plan = &mut (*$df).inner;
            // The plan is moved out and the new one moved in, which saves a clone. This is only sound as long
            // as it is not inside of `guard_error`: a panic in between ends the process, while an error would
            // leave the caller with an empty frame.
            let $df: ::polars::prelude::LazyFrame = std::mem::take(plan);
            *plan = $body;
        }
    };
}

/// A `#[repr(C)]` mirror of an enum of polars with its conversion, a method of the mirror. Each line
/// is a value of the mirror, as C and Julia see it, and the value of polars that it stands for.
macro_rules! c_enum {
    ($(#[$meta:meta])* pub enum $c:ident => $rust:ty, $vis:vis fn $conv:ident {
        $($cv:ident => $rv:ident),+ $(,)?
    }) => {
        $(#[$meta])*
        #[repr(C)]
        #[allow(dead_code)] // the values are made in Julia
        pub enum $c {
            $($cv),+
        }

        impl $c {
            $vis fn $conv(&self) -> $rust {
                match self {
                    $(Self::$cv => <$rust>::$rv),+
                }
            }
        }
    };
}

mod batches;
mod dataframe;
mod expr;
mod ffi_util;
mod group_by;
mod io;
mod join;
mod lazyframe;
mod memory;
mod query;
mod series;
mod types;
mod udf;
mod value;

#[cfg(test)]
mod tests;

use types::Opaque;

#[no_mangle]
pub unsafe extern "C" fn polars_version(out: *mut *const u8) -> usize {
    let v = polars::VERSION;
    if !out.is_null() {
        *out = v.as_ptr();
    }
    v.len()
}

/// Sets the seed for everything random that has no seed of its own.
#[no_mangle]
pub unsafe extern "C" fn polars_set_random_seed(seed: u64) -> *const polars_error_t {
    guard_error(|| {
        polars_core::random::set_global_random_seed(seed);
        Ok(())
    })
}

/// The number of threads that run queries.
#[no_mangle]
pub unsafe extern "C" fn polars_thread_pool_size(out: *mut usize) -> *const polars_error_t {
    guard_error(|| {
        // Starting the threads can fail.
        *out = polars_core::runtime::THREAD_POOL.current_num_threads();
        Ok(())
    })
}

pub struct polars_error_t {
    msg: String,
}

impl types::Opaque for polars_error_t {}

fn make_error<E: ToString>(err: E) -> *const polars_error_t {
    polars_error_t {
        msg: err.to_string(),
    }
    .into_handle()
    .cast_const()
}

/// The error of a fallible entry point on its way out, for `?`: anything that `make_error` takes
/// becomes one.
pub(crate) struct Failed(pub(crate) *const polars_error_t);

impl<E: ToString> From<E> for Failed {
    fn from(err: E) -> Self {
        Failed(make_error(err))
    }
}

impl Failed {
    /// What another fallible function returned: its error, or null for success.
    pub(crate) fn check(err: *const polars_error_t) -> Result<(), Failed> {
        if err.is_null() {
            Ok(())
        } else {
            Err(Failed(err))
        }
    }
}

/// Files can have columns with an extension type of Arrow, such as the periods of pandas or `arrow.uuid`. These become
/// columns of what the type is stored as, as in Python. By default, polars has a type for them that few functions take.
fn load_unknown_extension_types_as_storage() {
    use polars::datatypes::extension;
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| {
        extension::set_unknown_extension_type_behavior(
            extension::UnknownExtensionTypeBehavior::LoadAsStorage,
        );
    });
}

/// Runs `f`, the body of a function that can fail, and returns its error or null. In it, `?` and
/// `return Err("...".into())` take anything with a `to_string()`.
///
/// Converts a Rust panic into a `polars_error_t` instead of letting it unwind across the `extern "C"`
/// boundary (which aborts the whole host process). polars still `panic!`s in some places, such as for a
/// function whose Cargo feature isn't enabled, and this turns those into an error in Julia rather than a
/// hard crash.
///
/// **Every entry point returning `*const polars_error_t` is wrapped in this** -- the rule is the
/// signature, not a per-function judgement about which upstream calls look risky. `catch_unwind`
/// costs nothing when nothing panics, so there is no reason to spend judgement here, and a rule
/// stated as "wherever a panic seems likely" is not one anybody can check. `check_panic_guards.py`
/// enforces the signature rule in CI.
///
/// What this *cannot* cover is the entry points with no error channel: those returning a handle,
/// `usize`, `bool`, or a `#[repr(C)]` enum by value, plus the void in-place mutators. A panic in
/// any of those still aborts the host process. That is why `polars_value_type_t::from_any_value`
/// guards `AnyValue::dtype()`'s known Categorical/Enum panic by hand:
/// it returns an enum by value, so there is nothing to report an error through. Giving such a
/// function an error channel is an ABI change -- until then, an operation known to be able to
/// panic must not be exposed through an infallible signature.
pub(crate) fn guard_error(f: impl FnOnce() -> Result<(), Failed>) -> *const polars_error_t {
    load_unknown_extension_types_as_storage();
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(Ok(())) => std::ptr::null(),
        Ok(Err(Failed(err))) => err,
        Err(payload) => {
            let msg = payload
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| payload.downcast_ref::<String>().cloned())
                .unwrap_or_else(|| "unknown cause".to_string());
            if query::is_interruption(&msg) {
                return make_error(query::INTERRUPTED);
            }
            make_error(format!("internal panic in polars: {msg}"))
        }
    }
}

/// Borrowed pointer into the error's message, valid only as long as `err` is alive.
#[no_mangle]
pub unsafe extern "C" fn polars_error_message(
    err: *const polars_error_t,
    data: *mut *const u8,
) -> usize {
    let str = &(*err).msg;
    let len = str.len();

    *data = str.as_ptr();
    len
}

#[no_mangle]
pub unsafe extern "C" fn polars_error_destroy(err: *const polars_error_t) {
    Opaque::destroy(err.cast_mut());
}
