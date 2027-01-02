"""What the C function `f!`, `select` or `with_columns`, does with these expressions."""
function _apply_exprs(f!::F, df::LazyFrame, exprs, named_exprs) where {F}
    exprs = _expr_vector(Any[exprs..., _named_exprs(named_exprs)], _verb_operand)
    return _apply(f!, df, exprs, length(exprs))
end

"""
    _named_exprs(named)::Vector{Expr}

The expressions that a verb gets as keywords, each with the keyword as its name.
"""
_named_exprs(named) = Expr[alias(_named_expr(value), String(name)) for (name, value) in named]
_named_expr(value::Union{ColId, ExprLike, Series}) = _as_expr(value)
_named_expr(value) = convert(Expr, value)

"""
    select(lf::LazyFrame, exprs...; named_exprs...)::LazyFrame
    select(df::DataFrame, exprs...; named_exprs...)::DataFrame

Select (and optionally rename, with [`alias`](@ref)) columns from the query. Columns can be
selected with [`col`](@ref); to select all columns use `col("*")`.

`exprs` may also be given as a single vector -- `select(df, [:a, :b])` is the same as
`select(df, :a, :b)`.

A keyword gives its name to an expression: `select(df, "a"; double = col("x") * 2)` is the same as
`select(df, "a", col("x") * 2 |> alias("double"))`. These columns come after those of `exprs`.

Note: as a keyword, a string or a `Symbol` is the name of a column, as it is in `exprs`, and any other
value is a literal: `select(df; y = "x", one = 1)` has the column `x` under the name `y`, and a column
`one` with the value 1.
"""
select(df::LazyFrame, exprs...; named_exprs...) = _apply_exprs(polars_lazy_frame_select, df, exprs, named_exprs)
select(df::DataFrame, exprs...; named_exprs...) = select(lazy(df), exprs...; named_exprs...) |> _collect_eager(df)

"""The only column of `select(data, expr)`, or of the same for the frame that has nothing but a series."""
_select_column(df::DataFrame, expr::ExprLike) = select(df, expr)[1]
_select_column(series::Series, expr::ExprLike) = _select_column(DataFrame(series), expr)

"""
    with_columns(lf::LazyFrame, exprs...; named_exprs...)::LazyFrame
    with_columns(df::DataFrame, exprs...; named_exprs...)::DataFrame

Add or replace multiple columns, given as expressions, to `df`.

```julia-repl
julia> df = DataFrame((; x=[1,2,3]))
3×1 DataFrame
 x      
 Int64? 
────────
      1
      2
      3

julia> with_columns(df, col("x") * 2 |> alias("2x"))
3×2 DataFrame
 x       2x     
 Int64?  Int64? 
────────────────
      1       2
      2       4
      3       6
```

`exprs` may also be given as a single vector -- `with_columns(df, [a, b])` is the same as
`with_columns(df, a, b)`.

A keyword gives its name to an expression: `with_columns(df; double = col("x") * 2)` is the same as
`with_columns(df, col("x") * 2 |> alias("double"))`.

Note: as a keyword, a string or a `Symbol` is the name of a column, as it is in `exprs`, and any other
value is a literal: `with_columns(df; y = "x", one = 1)` adds a copy of the column `x` under the name
`y`, and a column `one` with the value 1.
"""
with_columns(df::LazyFrame, exprs...; named_exprs...) =
    _apply_exprs(polars_lazy_frame_with_columns, df, exprs, named_exprs)
with_columns(df::DataFrame, exprs...; named_exprs...) = with_columns(lazy(df), exprs...; named_exprs...) |> _collect_eager(df)

"""
    head(lf::LazyFrame, n)::LazyFrame
    head(df::DataFrame, n)::DataFrame

Limit the frame to the first `n` rows. For a `DataFrame`, a negative `n` is all rows but the last `-n`.
"""
head(df::Union{DataFrame, LazyFrame}, n = 5) = _apply(polars_lazy_frame_head, df, _row_count("head", df, n))

"""The number of rows that `f(df, n)` takes. A negative `n` is all but `-n`, which only a `DataFrame` can count."""
_row_count(f, df::DataFrame, n) = n < 0 ? max(size(df, 1) + n, 0) : n
_row_count(f, df, n) = n >= 0 ? n : throw(ArgumentError("$f: n must be non-negative, got $n"))

"""
    tail(lf::LazyFrame, n)::LazyFrame
    tail(df::DataFrame, n)::DataFrame

Get the last `n` rows, like `slice(df, -n, n)`. For a `DataFrame`, a negative `n` is all rows but the first `-n`.
"""
tail(df::Union{DataFrame, LazyFrame}, n = 5) = _apply(polars_lazy_frame_tail, df, _row_count("tail", df, n))

"""
    filter(lf::LazyFrame, exprs...)
    filter(df::DataFrame, exprs...)
    df |> filter(expr)

Filter the rows of the frame based on an expression: a `String`/`Symbol` column name, an `Expr`, or a
`Selector` (each treated as a boolean-dtype column reference). It must yield boolean values;
rows where it resolves to `missing` are not included in the result.

Given several expressions, also as a vector or a tuple, only the rows where all of them are `true` are
included: `filter(df, col("x") > 1, col("y") == "a")`. Without any, those are all rows.
"""
Base.filter(df::Union{DataFrame, LazyFrame}, expr::_Condition) = _filter(df, expr)
Base.filter(df::Union{DataFrame, LazyFrame}) = df
function _filter(df, expr)
    _check_not_mask(expr)
    return _apply(polars_lazy_frame_filter, df, _as_expr(expr))
end

for T in _STRINGS
    @eval Base.filter(df::Union{DataFrame, LazyFrame}, expr::$T) = _filter(df, expr)
end
for T in _SEVERAL_CONDITIONS
    @eval Base.filter(df::Union{DataFrame, LazyFrame}, exprs::$T) = _filter(df, _all_of(exprs))
end
Base.filter(df::Union{DataFrame, LazyFrame}, first, second, rest...) = filter(df, Any[first, second, rest...])

function _all_of(exprs; name = "filter")
    isempty(exprs) && throw(ArgumentError("$name needs at least one expression"))
    foreach(expr -> _check_not_mask(expr; name), exprs)
    return Base.reduce(&, _expr_vector(exprs))
end

"""A condition that is a value or a mask, not an expression, would end as a `MethodError` for a `Bool`."""
_check_not_mask(expr; name = "filter") = nothing
_check_not_mask(::Union{Bool, Missing, AbstractVector{<:Union{Bool, Missing}}}; name = "filter") = throw(
    ArgumentError(
        "$name takes expressions: use lit(mask) for a vector with a Bool for each row, and lit(true) for a single one. " *
            "If this was a condition on a column, it needs `col`: `col(\"a\") == \"x\"` and not `\"a\" == \"x\"`, " *
            "`is_null(col(\"a\"))` and not `ismissing(col(\"a\"))`"
    )
)

"""
    remove(lf::LazyFrame, exprs...)::LazyFrame
    remove(df::DataFrame, exprs...)::DataFrame
    df |> remove(exprs...)

Remove rows, dropping those that match the given predicate expression(s): the opposite of [`filter`](@ref), whose
arguments it takes. Rows where the predicate is `missing` are kept.

Given several expressions, also as a vector or a tuple, only the rows where all of them are `true` are removed.

Note: `filter(df, !(predicate))` isn't the same, as it also leaves out the rows where the predicate is `missing`.

```julia
remove(df, col("status") == "deleted")
```
"""
remove(df::Union{DataFrame, LazyFrame}) = head(df, 0) # as in Python, where a row matches if no condition is false
remove(df::Union{DataFrame, LazyFrame}, exprs...) = _filter(df, ne_missing(_all_of(_expr_args(exprs); name = "remove"), true))
remove(predicate::Union{ExprLike, ColId, AbstractVector}, more...) = df -> remove(df, predicate, more...)

_expr_args(exprs::Tuple) = length(exprs) == 1 && only(exprs) isa AbstractVector ? _not_mask(only(exprs)) : collect(Any, exprs)
_not_mask(exprs) = (isempty(exprs) || _check_not_mask(exprs; name = "remove"); exprs)

export remove
