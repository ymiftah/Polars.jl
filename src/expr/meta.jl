"""
    Meta

Introspection over `Polars.Expr` values. Every function here
accepts anything `_as_expr` accepts (an `Expr`, a [`Polars.Selector`](@ref),
or a column-name `String`/`Symbol`) and inspects the expression *tree itself* -- not any
DataFrame/LazyFrame it might later be applied to, so no schema is consulted (e.g.
[`tree_format`](@ref)/[`show_graph`](@ref) render unresolved column types as untyped).
"""
module Meta
using ..Polars: Polars, API, Expr, Selector, _written_bytes, _as_expr

"""
    output_name(expr)::String

Returns the single output column name `expr` would produce, e.g. `col("x")` -> `"x"`,
`col("x") |> alias("y")` -> `"y"`, `col("x") + col("y")` -> `"x"` (the left/first root column).
Raises a `PolarsError` if `expr` has no single well-defined output name -- e.g. a wildcard or a
selector-expanded expression that can match more than one column.
"""
function output_name(expr)
    expr = _as_expr(expr)
    return String(_written_bytes((user, callback) -> API.polars_expr_meta_output_name(expr, user, callback)))
end

"""
    is_column(expr)::Bool

Returns `true` if `expr` is a plain (non-regex) column reference, e.g. `col("x")`. Returns
`false` for anything else, including an aliased column (`col("x") |> alias("y")`) or a
[`Selectors`](@ref) expression.
"""
function is_column(expr)
    expr = _as_expr(expr)
    return API.polars_expr_meta_is_column(expr)
end

"""
    is_literal(expr; allow_aliasing::Bool=false)::Bool

Returns `true` if `expr` is a literal value, e.g. `lit(1)`. If `allow_aliasing`, an aliased
literal (`lit(1) |> alias("x")`) also counts as one; otherwise it does not.
"""
function is_literal(expr; allow_aliasing::Bool = false)
    expr = _as_expr(expr)
    return API.polars_expr_meta_is_literal(expr, allow_aliasing)
end

"""
    has_multiple_outputs(expr)::Bool

Returns `true` if `expr` can expand to more than one output column -- e.g. a [`Selectors`](@ref)
expression like `Selectors.numeric()`. Returns `false` for a plain single-column expression like
`col("x")`.
"""
function has_multiple_outputs(expr)
    expr = _as_expr(expr)
    return API.polars_expr_meta_has_multiple_outputs(expr)
end

"""
    undo_aliases(expr)::Polars.Expr

Strips any renaming (`alias`/`keep_name`) applied anywhere in `expr`, returning the same
expression with those renames removed.
"""
function undo_aliases(expr)
    expr = _as_expr(expr)
    out = API.polars_expr_meta_undo_aliases(expr)
    return Expr(out)
end

"""
    root_names(expr)::Vector{String}

Returns the names of the root (leaf) columns `expr` reads from, e.g. `col("x") + col("y")` ->
`["x", "y"]`. Empty for an expression with no column reference at all, e.g. a bare literal
`lit(1)`.
"""
function root_names(expr)
    expr = _as_expr(expr)
    # `n` is `Csize_t` (unsigned): `n - 1` at `n == 0` (a real case -- e.g. a bare literal) would
    # wrap around instead of underflowing to a negative, turning `0:(n - 1)` into a giant nonempty
    # range instead of the intended empty one. Convert to a signed `Int` first.
    n = Int(API.polars_expr_meta_root_names_len(expr))
    return map(0:(n - 1)) do i
        String(_written_bytes((user, callback) -> API.polars_expr_meta_root_names_get(expr, i, user, callback)))
    end
end

function _tree_format(expr, display_as_dot::Bool)
    expr = _as_expr(expr)
    return String(_written_bytes((user, callback) -> API.polars_expr_meta_tree_format(expr, display_as_dot, user, callback)))
end

"""
    tree_format(expr)::String

Renders `expr` as a human-readable tree. No frame schema is consulted, so unresolved column
types show as untyped. See also [`show_graph`](@ref) for a Graphviz rendering of the same tree.
"""
tree_format(expr) = _tree_format(expr, false)

"""
    show_graph(expr)::String

Renders `expr` as a Graphviz (`.dot`) graph description -- write the result to a `.dot` file (or
pass it to a Graphviz renderer) to visualize. See also [`tree_format`](@ref) for a plain-text
rendering of the same tree.
"""
show_graph(expr) = _tree_format(expr, true)

"""
    is_regex_projection(expr)::Bool

Returns `true` if `expr` selects columns by a regular expression, e.g. `col("^price_.*\$")`.
"""
is_regex_projection(expr) = API.polars_expr_meta_is_regex_projection(_as_expr(expr))

"""
    is_column_selection(expr; allow_aliasing::Bool=false)::Bool

Returns `true` if `expr` only selects columns, by name, by regular expression or with a [`Selectors`](@ref) expression, without
computing anything. If `allow_aliasing`, renaming them (`alias`, `prefix` and the like) is fine; otherwise it is not.
"""
is_column_selection(expr; allow_aliasing::Bool = false) =
    API.polars_expr_meta_is_column_selection(_as_expr(expr), allow_aliasing)

"""
    is_scalar(expr; schema=nothing)::Bool

Whether or not `expr` produces a scalar, such as `col("x") |> sum`.

`schema` is that of the frame the expression is evaluated on: the `DataFrame`, or the types of all columns that it reads, as in
`["x" => Int64]`. The expression is then resolved as in `select`.
"""
is_scalar(expr; schema = nothing) = _has_shape(expr, API.PolarsExprShapeScalar, schema)

"""
    is_length_preserving(expr; schema=nothing)::Bool

Whether or not the result of `expr` has as many values as its input. See [`is_scalar`](@ref Polars.Meta.is_scalar) for `schema`.
"""
is_length_preserving(expr; schema = nothing) = _has_shape(expr, API.PolarsExprShapeLengthPreserving, schema)

"""
    is_known_length(expr; schema=nothing)::Bool

Whether or not we can define the length of the result of `expr`, which is that of a column, 1, or that of a range. See
[`is_scalar`](@ref Polars.Meta.is_scalar) for `schema`.
"""
is_known_length(expr; schema = nothing) = _has_shape(expr, API.PolarsExprShapeKnownLength, schema)

"""
    is_row_separable(expr; schema=nothing)::Bool

Whether `expr` can be evaluated in batches of rows: doing so and concatenating the results gives the same as evaluating it on the whole frame.
Without a `schema` (see [`is_scalar`](@ref Polars.Meta.is_scalar)), the answer is `false` where only that could tell.
"""
is_row_separable(expr; schema = nothing) = _has_shape(expr, API.PolarsExprShapeRowSeparable, schema)

function _has_shape(expr, shape, schema)
    frame = schema isa Polars.DataFrame ? schema : something(Polars._schema_frame(schema, "schema"), C_NULL)
    return API.polars_expr_meta_shape(_as_expr(expr), shape, frame)
end

"""
    eq(expr, other)::Bool

Indicates if this expression is the same as another expression.

Note: `col("x") == col("y")` is an expression too, which compares the values of the columns.
"""
eq(expr, other) = API.polars_expr_meta_equal(_as_expr(expr), _as_expr(other))

"""
    ne(expr, other)::Bool

Indicates if this expression is NOT the same as another expression. See [`eq`](@ref Polars.Meta.eq).
"""
ne(expr, other) = !eq(expr, other)

"""
    pop(expr)::Vector{Polars.Expr}

Pop the latest expression and return the input(s) of the popped expression: those of `col("x") |> sum` are `[col("x")]`. If there are
several, the last one comes first, as in Python. A column or a literal has none.
"""
function pop(expr)
    expr = _as_expr(expr)
    n = Int(API.polars_expr_meta_inputs_len(expr))
    return Expr[Expr(API.polars_expr_meta_inputs_get(expr, i)) for i in 0:(n - 1)]
end

"""
    as_selector(expr)::Selector

Try to turn this expression in a selector. Raises if the underlying expression is not a column or a selector.
"""
as_selector(expr) = Selector(Expr(API.polars_expr_as_selector(_as_expr(expr))))

"""
    as_expression(expr)::Polars.Expr

Turn a selector into an expression, like [`Selectors.as_expr`](@ref Polars.Selectors.as_expr). An expression stays as it is.
"""
as_expression(expr) = _as_expr(expr)

export output_name, is_column, is_literal, has_multiple_outputs, undo_aliases, root_names,
    tree_format, show_graph, is_regex_projection, is_column_selection, as_selector, as_expression, is_scalar,
    is_length_preserving, is_known_length, is_row_separable

end # module Meta
