use super::*;

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_is_column(expr: *const polars_expr_t) -> bool {
    (*expr).inner.clone().meta().is_column()
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_is_literal(
    expr: *const polars_expr_t,
    allow_aliasing: bool,
) -> bool {
    (*expr).inner.clone().meta().is_literal(allow_aliasing)
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_has_multiple_outputs(expr: *const polars_expr_t) -> bool {
    (*expr).inner.clone().meta().has_multiple_outputs()
}

expr_fn!(polars_expr_meta_undo_aliases(expr: Expr) => expr.meta().undo_aliases());

/// Fails if the expression has no single well-defined output name (e.g. a wildcard or a
/// selector-expanded expression).
#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_output_name(
    expr: *const polars_expr_t,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    // guard_error-wrapped: unlike the infallible structural checks above (is_column/is_literal/...),
    // output_name() resolves the expression's output field, which is closer to "execution" than pure
    // node construction -- so a hypothetical internal upstream panic becomes a catchable error here
    // rather than aborting the process across the FFI boundary.
    guard_error(|| {
        let name = (*expr).inner.clone().meta().output_name()?;
        let mut w = UserIOCallback(callback, user);
        // write_all, not write: a single write() may report a short count and silently drop the tail.
        w.write_all(name.as_bytes())?;
        Ok(())
    })
}

/// Backs both `tree_format` (`display_as_dot = false`) and `show_graph` (`true`). No schema is
/// threaded through, so unresolved column types show as untyped.
#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_tree_format(
    expr: *const polars_expr_t,
    display_as_dot: bool,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    // guard_error-wrapped for the same reason as output_name above: into_tree_formatter resolves
    // the expression tree for display, so guard against an internal upstream panic.
    guard_error(|| {
        let formatter = (*expr)
            .inner
            .clone()
            .meta()
            .into_tree_formatter(display_as_dot, None)?;
        let text = formatter.to_string();
        let mut w = UserIOCallback(callback, user);
        w.write_all(text.as_bytes())?;
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_root_names_len(expr: *const polars_expr_t) -> usize {
    (*expr).inner.clone().meta().root_names().len()
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_root_names_get(
    expr: *const polars_expr_t,
    index: usize,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    // guard_error-wrapped for the same reason as output_name above: root_names() walks the resolved
    // expression tree, so guard against an internal upstream panic.
    guard_error(|| {
        let names = (*expr).inner.clone().meta().root_names();
        let Some(name) = names.get(index) else {
            return Err(format!(
                "root_names index {index} out of bounds (len {})",
                names.len()
            )
            .into());
        };
        let mut w = UserIOCallback(callback, user);
        w.write_all(name.as_bytes())?;
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_is_regex_projection(expr: *const polars_expr_t) -> bool {
    (*expr).inner.clone().meta().is_regex_projection()
}

#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_is_column_selection(
    expr: *const polars_expr_t,
    allow_aliasing: bool,
) -> bool {
    (*expr)
        .inner
        .clone()
        .meta()
        .is_column_selection(allow_aliasing)
}

/// Whether both are the same expression, without computing anything.
#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_equal(
    a: *const polars_expr_t,
    b: *const polars_expr_t,
) -> bool {
    (*a).inner == (*b).inner
}

/// The number of expressions that `expr` is directly made of.
#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_inputs_len(expr: *const polars_expr_t) -> usize {
    let mut inputs = Vec::new();
    (*expr).inner.clone().nodes_owned(&mut inputs);
    inputs.len()
}

/// The `index`-th expression that `expr` is directly made of, counting from 0.
#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_inputs_get(
    expr: *const polars_expr_t,
    index: usize,
    out: *mut *const polars_expr_t,
) -> *const polars_error_t {
    guard_error(|| {
        let mut inputs = Vec::new();
        (*expr).inner.clone().nodes_owned(&mut inputs);
        let Some(input) = inputs.into_iter().nth(index) else {
            return Err(format!("the expression has no input {index}").into());
        };
        *out = make_expr(input);
        Ok(())
    })
}

/// What [`polars_expr_meta_shape`] can tell about an expression.
#[repr(C)]
#[allow(dead_code)] // the values are made in Julia
pub enum polars_expr_shape_t {
    PolarsExprShapeScalar,
    PolarsExprShapeLengthPreserving,
    PolarsExprShapeKnownLength,
    PolarsExprShapeRowSeparable,
}

/// Whether the result of `expr` has the given shape. `schema` is a frame with the columns that it is for, or null.
#[no_mangle]
pub unsafe extern "C" fn polars_expr_meta_shape(
    expr: *const polars_expr_t,
    shape: polars_expr_shape_t,
    schema: *const polars_dataframe_t,
    out: *mut bool,
) -> *const polars_error_t {
    guard_error(|| {
        let meta = (*expr).inner.clone().meta();
        let schema = read_schema(schema);
        let schema = schema.as_deref();
        *out = match shape {
            polars_expr_shape_t::PolarsExprShapeScalar => meta.is_scalar(schema),
            polars_expr_shape_t::PolarsExprShapeLengthPreserving => {
                meta.is_length_preserving(schema)
            }
            polars_expr_shape_t::PolarsExprShapeKnownLength => meta.is_known_length(schema),
            polars_expr_shape_t::PolarsExprShapeRowSeparable => meta.is_row_separable(schema),
        }?;
        Ok(())
    })
}
