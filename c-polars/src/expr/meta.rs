use super::*;

// ------------------------------------------------------------------------------------------
// Meta (`Expr.meta()` introspection namespace) -- see
// `plans/definitive_guide_gap_closure.md`'s Phase 3 for the full design writeup. `.meta()`
// consumes its receiver by value (`MetaNameSpace(pub(crate) Expr)`), so every function here
// clones `(*expr).inner` first, same as the `.struct_()`/`.dt()` namespace functions above.
// ------------------------------------------------------------------------------------------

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
