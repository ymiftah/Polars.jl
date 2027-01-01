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

Rows and columns count from 1. The positions that polars returns count from 0, such as those of
[`arg_max`](@ref) and [`arg_sort`](@ref). They are unsigned integers, which are an error as the number of a
row: write `Int(i) + 1` for such a position. To select rows by a condition, [`filter`](@ref) is faster than a
vector of `Bool`s, and allows it to be `missing`.
"""
Base.getindex(df::DataFrame, ::Colon) = df
Base.getindex(df::DataFrame, columns::Selector) = select(df, columns)
function Base.getindex(df::DataFrame, columns::AbstractVector)
    # The type of `["a", :b]` doesn't say that these are names.
    !isempty(columns) && all(column -> column isa ColId, columns) && return select(df, _exact_col.(columns))
    return select(df, _exact_col.(names(df)[columns]))
end
Base.getindex(df::DataFrame, columns::AbstractVector{<:ColId}) = select(df, _exact_col.(columns))
Base.getindex(df::DataFrame, rows, columns::_Columns) = _rows(df, rows, columns)
# `Bool <: Integer`, but a single one is no position, as for an `Array`.
Base.getindex(df::DataFrame, row::Bool, columns::_Columns) = _rows(df, row, columns)
function Base.getindex(df::DataFrame, row::Integer, columns::_Columns)
    1 <= row <= size(df, 1) || throw(BoundsError(df, (row, :)))
    df = df[columns]
    return NamedTuple(_symbol(name) => df[name][row] for name in names(df))
end

_rows(df, ::Colon, columns) = df[columns]
function _rows(df, rows::AbstractVector{<:Integer}, columns)
    # Before the columns are selected: without any, polars has no rows either.
    checkbounds(Bool, 1:size(df, 1), rows) || throw(BoundsError(df, (rows, :)))
    df = df[columns]
    size(df, 2) == 0 && return df
    eltype(rows) <: Bool && return filter(df, lit(rows))
    rows isa AbstractUnitRange && return slice(df, first(rows) - 1, length(rows))
    return select(df, gather(col("*"), lit(Int64.(rows) .- 1)))
end
_rows(df, rows::AbstractVector{Union{Missing, Bool}}, columns) = throw(
    ArgumentError("can't select rows by a vector with `missing` in it: use `coalesce.(rows, false)`, or `filter`")
)

# Every position that polars returns is unsigned and counts from 0. Taken as one that counts from 1, it gives the
# row before, or an error only if it is 0. Julia code has next to no other unsigned numbers of rows.
const _UnsignedVector = Union{
    AbstractVector{<:Unsigned}, AbstractVector{Union{Missing, UInt32}}, AbstractVector{Union{Missing, UInt64}},
}
Base.getindex(::Series, i::Unsigned) = _unsigned_index(i)
Base.getindex(::Series, i::_UnsignedVector) = _unsigned_index(i)
Base.getindex(::Series, i::UnitRange{<:Unsigned}) = _unsigned_index(i)
Base.getindex(::DataFrame, i::Unsigned) = _unsigned_index(i)
Base.getindex(::DataFrame, i::_UnsignedVector) = _unsigned_index(i)
Base.getindex(::DataFrame, row::Unsigned, ::_Columns) = _unsigned_index(row)
_rows(_, rows::_UnsignedVector, _) = _unsigned_index(rows)
@noinline function _unsigned_index(i)
    int = i isa AbstractVector ? "Int.(i)" : "Int(i)"
    plus = i isa AbstractVector ? ".+" : "+"
    throw(
        ArgumentError(
            "can't index with a `$(nomissing(eltype(i)))`, which polars returns for positions. These count from 0 (`arg_max`, `arg_sort`, " *
                "`with_row_index`, ...). Brackets count from 1: write `$int $plus 1` for such a position, or `$int` if it " *
                "counts from 1 already, as a length or a rank does"
        )
    )
end

_rows(df, rows, columns) = throw(ArgumentError("can't select rows by a value of type `$(typeof(rows))`"))

Base.axes(df::DataFrame) = map(Base.OneTo, size(df))
Base.axes(df::DataFrame, dim::Integer) = axes(df)[dim]
Base.firstindex(df::DataFrame, dim::Integer = 2) = first(axes(df, dim))
Base.lastindex(df::DataFrame, dim::Integer = 2) = last(axes(df, dim))
