//! Julia functions as polars expressions.
//!
//! polars calls a user's function from its own threads, several at once. Two things follow:
//!
//! - A Julia error or a Rust panic must never cross the boundary, so the callback reports failure by
//!   returning a `polars_error_t`, which `polars_error_new` makes.
//! - Julia's event loop has to keep running during the query, or a function that prints, sleeps or
//!   takes a contended lock waits forever. `polars_lazy_frame_collect_async` is for that, see `query.rs`.

use std::cell::RefCell;
use std::ffi::c_void;
use std::sync::{Arc, Mutex, MutexGuard};

use polars::prelude::*;
use polars_plan::dsl::new_column_udf;
use polars_plan::dsl::udf::infer_udf_output_dtype;
use polars_plan::prelude::{AnonymousColumnsUdf, ColumnsUdf, FunctionFlags, FunctionOptions};

use crate::expr::make_expr;
use crate::ffi_util::*;
use crate::series::make_series;
use crate::types::*;
use crate::{guard_error, polars_error_t};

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
        if self.return_type.as_ref() == Some(out.dtype()) {
            return Ok(out);
        }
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
            return Err("".into());
        }
        Err(String::from_utf8_lossy(std::slice::from_raw_parts(msg, len)).into())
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
            return Err("a Julia function needs at least one expression as its input".into());
        }
        if elementwise && returns_scalar {
            return Err("`elementwise` and `returns_scalar` can't both be true".into());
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
        Ok(())
    })
}
