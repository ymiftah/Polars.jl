# Several rows or columns of a `DataFrame` at once. `df[column]` and `df[row, column]` are in dataframe.jl.

const _Columns = Union{Colon, AbstractVector, Selector}

"""
    df[rows, columns]
    df[columns]

The given rows of the given columns, as a `DataFrame`.

- `columns`: a vector of names or positions, a [`Selector`](@ref), or `:` for all of them. A single
  name or position gives a [`Series`](@ref) instead, and `df[column]` is short for all of its rows.
- `rows`: a range or a vector of positions, a vector with a `Bool` for each row, or `:` for all of
  them. A single position gives the row as a `NamedTuple`, or the value if there is a single column too.

Rows and columns count from 1. To select rows by a condition, [`filter`](@ref) is faster than a
vector of `Bool`s, and allows it to be `missing`.
"""
Base.getindex(df::DataFrame, ::Colon) = df
Base.getindex(df::DataFrame, columns::Selector) = select(df, columns)
Base.getindex(df::DataFrame, columns::AbstractVector) = select(df, _exact_col.(names(df)[columns]))
Base.getindex(df::DataFrame, columns::AbstractVector{<:ColId}) = select(df, _exact_col.(columns))
Base.getindex(df::DataFrame, rows, columns::_Columns) = _rows(df[columns], rows)
function Base.getindex(df::DataFrame, row::Integer, columns::_Columns)
    df = df[columns]
    1 <= row <= size(df, 1) || throw(BoundsError(df, (row, :)))
    return NamedTuple(Symbol(name) => df[name][row] for name in names(df))
end

_rows(df, ::Colon) = df
function _rows(df, rows::AbstractVector{<:Integer})
    n = size(df, 1)
    checkbounds(Bool, 1:n, rows) || throw(BoundsError(df, (rows, :)))
    eltype(rows) <: Bool && return filter(df, lit(rows))
    rows isa AbstractUnitRange && return slice(df, first(rows) - 1, length(rows))
    return select(df, gather(col("*"), lit(Int64.(rows) .- 1)))
end
_rows(df, rows::AbstractVector{Union{Missing, Bool}}) = throw(
    ArgumentError("can't select rows by a vector with `missing` in it: use `coalesce.(rows, false)`, or `filter`")
)
_rows(df, rows) = throw(ArgumentError("can't select rows by a value of type `$(typeof(rows))`"))

Base.axes(df::DataFrame) = map(Base.OneTo, size(df))
Base.axes(df::DataFrame, dim::Integer) = axes(df)[dim]
Base.firstindex(df::DataFrame, dim::Integer = 2) = first(axes(df, dim))
Base.lastindex(df::DataFrame, dim::Integer = 2) = last(axes(df, dim))
