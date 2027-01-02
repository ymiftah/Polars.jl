module Categoricals
    import ..Polars
    using ..Polars: @wrap_simple_ops, @wrap_expr_method, @curry, API, DataFrame, Expr, ExprLike, Nullable, Series, cast_enum, lit

    @wrap_simple_ops begin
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

    """
        to(expr::Polars.Expr, dtype; strict::Bool=true)::Polars.Expr

    Convert the numbers of categories, as [`physical`](@ref Polars.Categoricals.physical) gives them, to the values of an Enum. `dtype` is a vector of its
    categories, in order, or a Julia enum, as for [`cast_enum`](@ref Polars.cast_enum). With `strict` (default), a number that none of them has is an error,
    otherwise it becomes `missing`.
    """
    to(expr::ExprLike, dtype; strict::Bool = true) = Expr(API.polars_expr_cat_to(expr, _enum_series(dtype), strict))
    @curry to(dtype; strict::Bool = true)
    _enum_series(categories) = Polars._select_column(DataFrame(), cast_enum(lit(missing), categories))

    """
        categories(series::Series)::Vector{String}

    The categories of an Enum, in order, whether or not they occur in `series`. This is `dtype.categories` of Python. For the values of a Categorical,
    there is [`unique`](@ref).
    """
    categories(series::Series) = convert(Vector{String}, collect(Series(API.polars_series_enum_categories(series))))

    # `slice` has the name of a function of `Polars`.
    export starts_with, ends_with, categories
end # module Categoricals

export Categoricals
