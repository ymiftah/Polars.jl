module PolarsCategoricalArraysExt

using Polars, CategoricalArrays

# CategoricalArrays owns `cut`; `Polars.cut` is unexported so the bare name stays theirs. This adds
# the `Expr` method to their generic.

CategoricalArrays.cut(
    expr::Polars.Expr, breaks::AbstractVector{<:Real};
    labels::Union{Nothing, Vector{String}} = nothing, left_closed::Bool = false
) = Polars.cut(expr, breaks; labels, left_closed)

# polars' Categorical holds strings only, so categories of any other type are stored as plain values.
Polars._keeps_categories(
    ::CategoricalArray{T, 1}
) where {T <: Union{Missing, AbstractString}} = true

# Inside a list or a struct, a categorical value is stored as the value it stands for.
Polars._wiretype(::Type{<:CategoricalValue{T}}, outer::Tuple) where {T} = Polars._wiretype(T, outer)
Polars._wirevalue(::Type{W}, x::CategoricalValue) where {W} = Polars._wirevalue(W, unwrap(x))

end
