module PolarsCategoricalArraysExt

using Polars, CategoricalArrays

# CategoricalArrays owns `cut`; `Polars.cut` is unexported so the bare name stays theirs. This adds
# the `Expr` method to their generic.

CategoricalArrays.cut(
    expr::Polars.ExprLike, breaks::AbstractVector{<:Real};
    labels::Union{Nothing, Vector{String}} = nothing, left_closed::Bool = false, include_breaks::Bool = false
) = Polars.cut(expr, breaks; labels, left_closed, include_breaks)

# polars' Categorical holds strings only, so categories of any other type are stored as plain values.
Polars._keeps_categories(
    ::CategoricalArray{T, 1}
) where {T <: Union{Missing, AbstractString}} = true

# Arrow.jl takes the value type of the dictionary from the first category in use, so without one it
# has to be told.
function Polars._wirecolumn(v::CategoricalArray{T, 1}) where {T <: Union{Missing, AbstractString}}
    all(ismissing, v) || return v
    return Polars.Arrow.DictEncode(fill!(Vector{Union{Missing, String}}(undef, length(v)), missing))
end

# As the string or number it stands for, since a string in an expression could also be the name of a column.
Base.convert(::Type{Polars.Expr}, x::CategoricalValue) = convert(Polars.Expr, unwrap(x))

# Inside a list or a struct, a categorical value is stored as the value it stands for.
Polars._wiretype(::Type{<:CategoricalValue{T}}, outer::Tuple) where {T} = Polars._wiretype(T, outer)
Polars._wirevalue(::Type{W}, x::CategoricalValue) where {W} = Polars._wirevalue(W, unwrap(x))

# `schema_overrides = Dict("x" => eltype(v))` for a categorical vector `v`
Polars._schema_series(::Type{<:Union{Missing, CategoricalValue{<:AbstractString}}}, name; option) =
    Polars.Series(name, categorical(String[]))
# `Missing` alone is a subtype of that `Union` too.
Polars._schema_series(::Type{Missing}, name; option) = Polars._dtype_series(Missing, name; option)

Polars.PrecompileTools.@compile_workload begin
    Polars._extension_workload()
    collect(DataFrame((; c = categorical(["x", "y", "x"])))["c"])
end

end
