module Categoricals
    using ..Polars: @wrap_simple_ops, @wrap_expr_method, @curry, API, Expr, ExprLike, Nullable

    @wrap_simple_ops begin
        gen_impl_expr_cat!(polars_expr_cat_get_categories, CategoricalNameSpace::get_categories, "Get the categories stored in this data type, as a column with one row for each.")
        gen_impl_expr_cat!(polars_expr_cat_len_bytes, CategoricalNameSpace::len_bytes, "Length of the string of each value, in bytes.")
        gen_impl_expr_cat!(polars_expr_cat_len_chars, CategoricalNameSpace::len_chars, "Length of the string of each value, in Unicode characters.")
        gen_impl_expr_cat!(polars_expr_cat_physical, CategoricalNameSpace::physical, "The number of the category of each value, as an unsigned integer.")
    end

    @wrap_expr_method starts_with(expr::Expr, prefix::AbstractString) polars_expr_cat_starts_with "Whether the string of each value starts with `prefix`." curried = true
    @wrap_expr_method ends_with(expr::Expr, suffix::AbstractString) polars_expr_cat_ends_with "Whether the string of each value ends with `suffix`." curried = true

    """
        slice(expr::Polars.Expr, offset::Integer, length::Union{Nothing,Integer}=nothing)::Polars.Expr

    Extract a substring of the string of each value, as a `String`: `length` characters from `offset` on,
    which counts from 0, and from the end if it is negative. Without a `length`, it goes to the end.
    """
    function slice(expr::ExprLike, offset::Integer, length::Union{Nothing, Integer} = nothing)
        return Expr(API.polars_expr_cat_slice(expr, offset, Nullable(length)))
    end
    @curry slice(offset::Integer, length::Union{Nothing, Integer} = nothing)

    # `slice` has the name of a function of `Polars`.
    export starts_with, ends_with
end # module Categoricals

export Categoricals
