module Structs
    using ..Polars: API, Expr, _str, _names

    """
        field_by_name(expr::Polars.Expr, name::String)::Polars.Expr
        field_by_name(name::String)::Base.Fix2{typeof(field_by_name), String}

    Returns a new expression corresponding to values of the selected field.
    """
    function field_by_name(expr, name)
        return Expr(API.polars_expr_struct_field_by_name(expr, _str(name)...))
    end
    field_by_name(name) = Base.Fix2(field_by_name, name)

    """
        field_by_index(expr::Polars.Expr, index::Integer)::Polars.Expr
        field_by_index(index::Integer)::Base.Fix2{typeof(field_by_index), Integer}

    Returns a new expression corresponding to values of the selected field.
    """
    function field_by_index(expr, fieldidx)
        field = API.polars_expr_struct_field_by_index(expr, fieldidx)
        return Expr(field)
    end
    field_by_index(fieldidx) = Base.Fix2(field_by_index, fieldidx)

    """
        rename_fields(expr::Polars.Expr, new_names::Vector{String})::Polars.Expr
        rename_fields(new_names::Vector{String})::Base.Fix2{typeof(rename_fields), Vector{String}}

    Renames the fields of the struct series with the provided new names.
    """
    rename_fields(expr, new_names) =
        Expr(API.polars_expr_struct_rename_fields(expr, _names(new_names)...))
    rename_fields(new_names) = Base.Fix2(rename_fields, new_names)

    """
        with_fields(expr::Polars.Expr, fields::Polars.Expr...)::Polars.Expr

    Adds or overwrites fields of the struct in `expr` with each (aliased) expression in `fields`
    (referencing existing fields via `field_by_name`/`field_by_index` on the struct itself), leaving
    any other fields untouched. If an entry's alias matches an existing field name, that field is
    overwritten in place (count/order unchanged); an alias with no matching field is appended as a
    new field instead.
    """
    function with_fields(expr::Expr, fields::Expr...)
        return Expr(API.polars_expr_struct_with_fields(expr, collect(Expr, fields), length(fields)))
    end

    """
        json_encode(expr::Polars.Expr)::Polars.Expr

    Encodes each struct value of `expr` as a JSON string.
    """
    json_encode(expr::Expr) = Expr(API.polars_expr_struct_json_encode(expr))

    export field_by_name, field_by_index, rename_fields, with_fields, json_encode

end # module Structs

export Structs
