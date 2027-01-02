module Structs
    using ..Polars: @wrap_expr_method, API, ColId, Expr, ExprLike, _named_exprs, _names

    """
        field_by_name(expr::Polars.Expr, name::String)::Polars.Expr
        field_by_name(name::String)::Base.Fix2{typeof(field_by_name), String}

    Returns a new expression corresponding to values of the selected field.
    """
    @wrap_expr_method field_by_name(expr::Expr, name::AbstractString) polars_expr_struct_field_by_name curried = true

    """
        field_by_index(expr::Polars.Expr, index::Integer)::Polars.Expr
        field_by_index(index::Integer)::Base.Fix2{typeof(field_by_index), Integer}

    Returns a new expression corresponding to values of the selected field.

    Note: `index` counts from 0, and a negative one from the end.
    """
    @wrap_expr_method field_by_index(expr::Expr, index::Integer) polars_expr_struct_field_by_index curried = true

    """
        field(expr::Polars.Expr, names...)::Polars.Expr
        field(names...)::Base.Callable

    Retrieve one or multiple struct fields, each as a new column, in the order that they have in the struct. A name that starts with `^` and ends with `\$` is a regular
    expression, and `"*"` is all of the fields.

    ```julia
    select(df, col("address") |> Structs.field("street", "city"))
    ```
    """
    field(expr::ExprLike, name::ColId, names::ColId...) = field(expr, ColId[name, names...])
    function field(expr::ExprLike, names::AbstractVector{<:ColId})
        isempty(names) && throw(ArgumentError("field needs the name of a field"))
        return Expr(API.polars_expr_struct_field_by_names(expr, _names(names)...))
    end
    field(name::ColId, names::ColId...) = expr -> field(expr, name, names...)
    field(names::AbstractVector{<:ColId}) = expr -> field(expr, names)

    """
        unnest(expr::Polars.Expr)::Polars.Expr

    Expand the struct into its individual fields: a column for each of them. This is `field(expr, "*")`.
    """
    unnest(expr::ExprLike) = field(expr, ["*"])

    """
        rename_fields(expr::Polars.Expr, new_names::Vector{String})::Polars.Expr
        rename_fields(new_names::Vector{String})::Base.Fix2{typeof(rename_fields), Vector{String}}

    Renames the fields of the struct series with the provided new names.
    """
    rename_fields(expr::ExprLike, new_names) =
        Expr(API.polars_expr_struct_rename_fields(expr, _names(convert(Vector{ColId}, new_names))...))
    rename_fields(new_names) = Base.Fix2(rename_fields, new_names)

    """
        with_fields(expr::Polars.Expr, fields::Polars.Expr...; named_fields...)::Polars.Expr
        with_fields(; named_fields...)::Base.Callable

    Adds or overwrites fields of the struct in `expr` with each (aliased) expression in `fields`, leaving
    any other fields untouched. In `fields`, [`Polars.field`](@ref) is a field of the struct. If an entry's alias matches an existing field name, that field is
    overwritten in place (count/order unchanged); an alias with no matching field is appended as a
    new field instead.

    A keyword gives its name to a field: `x |> Structs.with_fields(; double = Polars.field("a") * 2)`.

    Note: with `|>`, there are only keywords. What comes first in `with_fields(x, y)` is the struct.
    """
    function with_fields(expr::ExprLike, fields::ExprLike...; named_fields...)
        fields = Expr[fields..., _named_exprs(named_fields)...]
        return Expr(API.polars_expr_struct_with_fields(expr, fields, length(fields)))
    end
    with_fields(; named_fields...) = expr -> with_fields(expr; named_fields...)

    """
        apply(expr::Polars.Expr, fields::Polars.Expr...; named_fields...)::Polars.Expr
        apply(; named_fields...)::Base.Callable

    As [`with_fields`](@ref Polars.Structs.with_fields), but the result only has these fields, as with [`select`](@ref Polars.select) of a frame. This is
    `struct.eval` of polars.
    """
    function apply(expr::ExprLike, fields::ExprLike...; named_fields...)
        fields = Expr[fields..., _named_exprs(named_fields)...]
        return Expr(API.polars_expr_struct_eval(expr, fields, length(fields)))
    end
    apply(; named_fields...) = expr -> apply(expr; named_fields...)

    """
        drop(expr::Polars.Expr, names...; strict::Bool=true)::Polars.Expr
        drop(names...; strict::Bool=true)::Base.Callable

    Drop one or more fields from the struct. With `strict`, it is an error if it has no field of such a name.
    """
    drop(expr::ExprLike, name::ColId, names::ColId...; strict::Bool = true) = drop(expr, ColId[name, names...]; strict)
    drop(expr::ExprLike, names::AbstractVector{<:ColId}; strict::Bool = true) =
        Expr(API.polars_expr_struct_drop(expr, _names(names)..., strict))
    drop(name::ColId, names::ColId...; strict::Bool = true) = expr -> drop(expr, name, names...; strict)
    drop(names::AbstractVector{<:ColId}; strict::Bool = true) = expr -> drop(expr, names; strict)

    """
        json_encode(expr::Polars.Expr)::Polars.Expr

    Encodes each struct value of `expr` as a JSON string.
    """
    @wrap_expr_method json_encode(expr::Expr) polars_expr_struct_json_encode

    # `apply` and `drop` have names of `Lists` and of `Polars`.
    export field, field_by_name, field_by_index, rename_fields, with_fields, json_encode

end # module Structs

export Structs
