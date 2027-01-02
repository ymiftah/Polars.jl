# Functions of several expressions: `when`, and those that go across the columns of a row.

"""
    when(cond, then)::Polars.Expr
    when(cond, then, otherwise)::Polars.Expr

Start a `when-then-otherwise` expression: evaluates to `then` for rows where `cond` is `true`, and to
`otherwise` for the other rows, or to `missing` if there is no `otherwise`. `then` and `otherwise` are
expressions, names of columns, or plain values. `cond` is an expression, or the name of a Boolean column.

Note: a string is the name of a column. Use [`lit`](@ref) for the string itself:
`when(col("x") > 0, lit("positive"), lit("other"))`.
"""
function when(cond::Union{ExprLike, ColId, Bool, Missing}, then, otherwise = missing)
    return Expr(API.polars_expr_when_then_otherwise(_condition(cond), _column_or_value(then), _column_or_value(otherwise)))
end
when(::Union{ExprLike, ColId}) = throw(
    ArgumentError(
        "when needs the value for the rows where the condition holds: when(cond, then) or " *
            "when(cond, then, otherwise). For several conditions, it is " *
            "when(cond1 => then1, cond2 => then2; otherwise = value)"
    )
)

_condition(cond::ColId) = _as_expr(cond)
_condition(cond) = convert(Expr, cond)

"""
    when(pairs::Pair...; otherwise = missing)::Polars.Expr

Chained `when-then-otherwise` expression. Evaluates each `cond => value` pair in order and takes the
first `value` whose `cond` is `true`, falling back to `otherwise` if none match, or to `missing` if
there is no `otherwise`. Each `cond` is an expression or the name of a Boolean column; each `value` and
`otherwise` are expressions, names of columns, or plain values.

```julia
when(col("x") == 1 => lit("one"), col("x") == 2 => lit("two"); otherwise = lit("other"))
```

Note: a string is the name of a column. Use [`lit`](@ref) for the string itself, as above.
"""
function when(pairs::Pair...; otherwise = missing)
    isempty(pairs) && otherwise === missing && throw(
        ArgumentError(
            "when needs a condition and a value: when(cond, then), when(cond, then, otherwise) or " *
                "when(cond1 => then1, cond2 => then2; otherwise = value)"
        )
    )
    conds = Expr[_condition(first(p)) for p in pairs]
    vals = Expr[_column_or_value(last(p)) for p in pairs]
    return Expr(API.polars_expr_when_then(conds, vals, length(conds), _column_or_value(otherwise)))
end

export when

"""
    coalesce(first::Polars.Expr, rest...)::Polars.Expr

Returns the first non-null value among the arguments, evaluated left to right. Each of `rest` is an
expression, a column name (`String` or `Symbol`), or a plain value to fall back to.

Note: a string is a column name here. Wrap it in [`lit`](@ref) to fall back to the string itself.
"""
function Base.coalesce(first::ExprLike, rest...)
    rest = map(x -> x isa Union{Selector, AbstractString, Symbol} ? _as_expr(x) : x, rest)
    exprs = Expr[convert(Expr, x) for x in (first, rest...)]
    return Expr(API.polars_expr_coalesce(exprs, length(exprs)))
end

@wrap_expr_method as_struct(exprs...) polars_expr_as_struct "Collects `exprs` (columns or expressions) into a single `Struct`-typed expression, one field per input (named after each input's own output name). The write-side counterpart to [`Structs.field_by_name`](@ref)/[`Structs.field_by_index`](@ref)."

export as_struct

@wrap_expr_method concat_list(exprs...) polars_expr_concat_list "Horizontally concatenates the `List`-typed `exprs` into a single `List` per row (row `i`'s output is every input's row-`i` list, in order, flattened one level). Distinct from [`Lists.join`](@ref Polars.Lists.join) (string-joins one row's own list into a scalar) and [`concat`](@ref) (stacks whole frames, not per-row lists). Errors if `exprs` is empty."

export concat_list

"""
    field(names...)::Polars.Expr

Select one or several fields of a struct in [`Structs.with_fields`](@ref Polars.Structs.with_fields), for computing others from them.

```julia
select(df, col("point") |> Structs.with_fields(; norm = sqrt(field("x")^2 + field("y")^2)))
```

Note: outside of `with_fields`, it is an error. There, a field is `col("point") |> Structs.field("x")`.
"""
field(name::ColId, names::ColId...) = Expr(API.polars_expr_field(_names(ColId[name, names...])...))
field(names::AbstractVector{<:ColId}) = Expr(API.polars_expr_field(_names(names)...))
export field

"""
    concat_str(exprs...; separator::AbstractString="", ignore_nulls::Bool=false)::Polars.Expr

Row-wise (horizontal) string concatenation across `exprs` (columns or expressions -- non-string
dtypes are cast to string first), joined by `separator`. If `ignore_nulls` is `false` (default),
any `null` in a row makes that row's whole result `null`; if `true`, `null`s are skipped (treated
as empty) instead. Distinct from [`Strings.join`](@ref Polars.Strings.join) (an aggregation across *all* rows into one
value) and [`Lists.join`](@ref Polars.Lists.join) (joins each row's own list independently) -- this concatenates
sibling columns within each row.
"""
@wrap_expr_method concat_str(
    exprs...; separator::AbstractString = "", ignore_nulls::Bool = false
) polars_expr_concat_str

export concat_str

"""
    format(fmt::AbstractString, args...)::Polars.Expr

Formats `args` into `fmt`, where each `{}` placeholder consumes one argument in order. Each
argument is an expression, the name of a column, or a value. The number of `{}` placeholders must equal the number of `args`, or a
`PolarsError` is raised. `fmt` also accepts upstream's `{0}`/`{name}` forms (positional/named
placeholders, matching `args` by index or resolving `name` directly as a column reference) --
but not mixed with bare `{}` in the same call. The row-wise counterpart of `Base.string` over
several columns; see also [`concat_str`](@ref), which joins with a fixed separator instead of a
template.
"""
function format(fmt::AbstractString, args...)
    exprs = _expr_vector(args, _operand)
    return Expr(API.polars_expr_format(_str(fmt)..., exprs, length(exprs)))
end

export format

@wrap_expr_method concat_arr(exprs...) polars_expr_concat_arr "Horizontally concatenates `exprs` into a single fixed-size `Array` column, one element per input expression -- the `Array`-dtype counterpart of [`concat_list`](@ref). All inputs must share a dtype. \n\nNote: each value of an `Array` column is read as a `Vector`, like that of a `List` column."

export concat_arr

@wrap_expr_method all_horizontal(exprs...) polars_expr_all_horizontal "Row-wise (horizontal) boolean AND across `exprs`. The output column has the name of the first of `exprs`."
@wrap_expr_method any_horizontal(exprs...) polars_expr_any_horizontal "Row-wise (horizontal) boolean OR across `exprs`. The output column has the name of the first of `exprs`."
@wrap_expr_method min_horizontal(exprs...) polars_expr_min_horizontal "Row-wise (horizontal) minimum across `exprs`. The output column has the name of the first of `exprs`."
@wrap_expr_method max_horizontal(exprs...) polars_expr_max_horizontal "Row-wise (horizontal) maximum across `exprs`. The output column has the name of the first of `exprs`."
@wrap_expr_method sum_horizontal(exprs...; ignore_nulls::Bool = true) polars_expr_sum_horizontal "Row-wise (horizontal) sum across `exprs`. If `ignore_nulls` is `true` (default), nulls are treated as `0`; if `false`, any null in a row makes that row's sum `null`.\n\nNote: the values are added up in the type that `exprs` have in common, where integers of 8 and 16 bits become `Int64`, as in [`sum`](@ref). A sum of `Int32`s can overflow."
@wrap_expr_method _mean_horizontal(exprs...; ignore_nulls::Bool = true) polars_expr_mean_horizontal "polars' own, which overflows on small integers."

# polars adds the values up in the type they have in common, and only then divides: the mean of two
# UInt8 columns is wrong from a sum of 256 on. Dividing by 1 makes integers Float64s, and leaves floats
# as they are.
"""
    mean_horizontal(exprs...; ignore_nulls::Bool=true)::Polars.Expr

Row-wise (horizontal) mean across `exprs`. If `ignore_nulls` is `true` (default), nulls are excluded from the average; if `false`, any null in a row makes that row's mean `null`.
"""
mean_horizontal(exprs...; ignore_nulls::Bool = true) =
    _mean_horizontal([e / 1 for e in _expr_vector(exprs, _operand)]; ignore_nulls)

"""
    cum_sum_horizontal(exprs...)::Polars.Expr

Cumulatively sum all values horizontally across columns: a `Struct` column called `cum_sum`, with a field for
each of `exprs`, which has the sum up to there. A `null` makes that sum and all later ones `null`. See
[`unnest`](@ref) for a column for each field.

```julia
unnest(select(df, cum_sum_horizontal("jan", "feb", "mar")), "cum_sum")
```
"""
cum_sum_horizontal(exprs...) = alias(_cum_sum_horizontal(exprs...), "cum_sum")
@wrap_expr_method _cum_sum_horizontal(exprs...) polars_expr_cum_sum_horizontal "without its name"

export all_horizontal, any_horizontal, min_horizontal, max_horizontal, sum_horizontal, mean_horizontal,
    cum_sum_horizontal

"""
    Polars.repeat(value, n; dtype=nothing)::Polars.Expr

Construct a column of length `n` filled with the given `value`, which is a plain value or an expression with a single one. `n` is a
number, or an expression such as `Polars.len()`. `dtype` is a Julia type. The column has the name of the expression, and is called
`"literal"` for a plain value.

Note: a string is the value itself, not the name of a column. An integer without a `dtype` gives a column of `Int32` if it fits, as
in Python.

Note: `repeat` without `Polars.` is the function of Julia.

```julia
with_columns(df, Polars.repeat("new", Polars.len()) |> alias("state"))
```
"""
function repeat(value, n; dtype::Union{Nothing, _DType} = nothing)
    if dtype === nothing && value isa Integer && !(value isa Bool)
        dtype = typemin(Int32) <= value <= typemax(Int32) ? Int32 : Int64
    end
    value = value isa ColId ? lit(value) : convert(Expr, value)
    dtype === nothing || (value = cast(value, dtype))
    return Expr(API.polars_expr_repeat(value, _column_or_value(n)))
end

"""
    Polars.ones(n, dtype=Float64)::Polars.Expr

Construct a column of length `n` filled with ones. See [`Polars.repeat`](@ref) for `n` and `dtype`.
"""
ones(n, dtype::_DType = Float64) = repeat(lit(1), n; dtype) |> alias("ones")

"""
    Polars.zeros(n, dtype=Float64)::Polars.Expr

Construct a column of length `n` filled with zeros. See [`Polars.repeat`](@ref) for `n` and `dtype`.
"""
zeros(n, dtype::_DType = Float64) = repeat(lit(0), n; dtype) |> alias("zeros")

"""
    row_index(name="index")::Polars.Expr

Generates a sequence of integers, which count the rows from 0. The length of this sequence will match the context length.

```julia
select(df, row_index(), col("name"))
```
"""
row_index(name::ColId = "index") = int_range(0, len(); dtype = UInt32) |> alias(name)

"""
    escape_regex(text::AbstractString)::String

Escapes regular expression meta characters, so that a function that takes a regular expression finds this text.

```julia
filter(df, col("price") |> Strings.contains(escape_regex("\$5.00")))
```
"""
escape_regex(text::AbstractString) = replace(String(text), r"[\\.+*?()|\[\]{}^$#&\-~]" => s"\\\0")

export row_index, escape_regex
