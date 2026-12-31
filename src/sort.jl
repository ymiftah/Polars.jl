"""
    sort(df::LazyFrame, exprs...; rev=false, nulls_last=false, stable=false)::LazyFrame
    sort(df::DataFrame, exprs...; rev=false, nulls_last=false, stable=false)::DataFrame

Add a sort operation to the logical plan. Sorts `df` by the provided list of expressions, which
are turned into concrete columns before sorting.

 - The `rev` keyword parameter can be used to sort in reverse (descending) order. It
can also be provided as an array of booleans of the same size as the provided expressions.
 - The `stable` keyword argument ensures that rows with equal values from the provided expression
are still in the same order after sorting the dataframe. That takes longer, and more memory where only the first rows
are needed, as in `head(sort(lf, "a"), 10)`.
 - The `nulls_last` keyword argument indicates whether the null values in the dataframe should be
placed last or first in the resulting sorted dataframe. They come first by default, also with `rev`.
It can also be an array of booleans, one for each of the expressions.

Python's names `descending` for `rev` and `maintain_order` for `stable` work too.

Note: as in Python, rows with equal values come in any order by default, unlike with the `sort` of Julia.

`exprs` may also be given as a single vector -- `sort(df, [:a, :b])` is the same as
`sort(df, :a, :b)`.

```julia
julia> df = DataFrame((; letters=rand(["a", "b", "c", missing], 4)));

julia> sort(df, col("letters"); nulls_last=true)
4×1 DataFrame
 letters
 String?
─────────
       b
       b
       c
 missing


julia>

julia> sort(df, col("letters"))
4×1 DataFrame
 letters
 String?
─────────
 missing
       b
       b
       c


julia> sort(df, col("letters"); rev=true)
4×1 DataFrame
 letters
 String?
─────────
 missing
       c
       b
       b
```
"""
Base.sort(df::DataFrame, exprs...; options...) = sort(lazy(df), exprs...; options...) |> _collect_eager(df)
Base.sort(
    df::LazyFrame, exprs...; by = exprs, rev = false, descending = rev, stable::Bool = false, maintain_order::Bool = stable,
    nulls_last = false
) = _sort!(clone(df), by isa Tuple ? Any[by...] : Any[by], descending, maintain_order, nulls_last)

"""
    _flags(rev, n_keys::Int, name = "rev")::Vector{Bool}

The argument called `name`, such as `rev`, as one flag per sort key.

Always a fresh `Vector{Bool}`: it crosses the ccall as a `Ptr{Bool}`, and Julia converts an array of
any other element type to that without complaint, so Rust would read its raw bytes as the flags.
"""
function _flags(rev, n_keys::Int, name = "rev")
    flags = rev isa Bool ? fill(rev, n_keys) : collect(Bool, rev)
    length(flags) == n_keys || throw(
        ArgumentError("$name must have one entry per key expression (got $n_keys expressions and $(length(flags)) $name)")
    )
    return flags
end

function _sort!(df::LazyFrame, exprs::Vector, rev, stable, nulls_last)
    # `_expr_vector` flattens a vector argument, so the key count is only known after it runs --
    # `nexprs` is also the array length handed to the ccall, and a stale one would silently sort
    # by a prefix of the keys.
    exprs = _expr_vector(exprs)
    nexprs = length(exprs)
    if nulls_last isa Bool
        API.polars_lazy_frame_sort(df, exprs, nexprs, _flags(rev, nexprs), nulls_last, stable)
    else
        nulls_last = _flags(nulls_last, nexprs, "nulls_last")
        API.polars_lazy_frame_sort_nulls_last(df, exprs, nexprs, _flags(rev, nexprs), nulls_last, stable)
    end
    return df
end

"""
    top_k(df::LazyFrame, k::Integer, exprs...; rev=false, stable=false)::LazyFrame
    top_k(df::DataFrame, k::Integer, exprs...; rev=false, stable=false)::DataFrame

Returns the `k` rows of `df` with the largest values of `exprs` (not necessarily sorted within
those `k` -- combine with [`Base.sort`](@ref) if order matters). The frame-level counterpart to the
`Expr`-level [`top_k`](@ref) (which returns the top `k` *values* of a single column, not whole
rows). `rev`/`stable` mean the same as in [`Base.sort`](@ref); unlike `sort`, there is no
`nulls_last` here -- upstream's own `top_k`/`bottom_k` always treat nulls as sorting last,
regardless of what's requested, so this package doesn't expose a parameter that upstream itself
ignores.

`exprs` may also be given as a single vector -- `top_k(df, k, [:a, :b])` is the same as
`top_k(df, k, :a, :b)`. Python's keywords `by` and `reverse`, for `rev`, work too.
"""
top_k(df::DataFrame, k::Integer, exprs...; options...) = top_k(lazy(df), k, exprs...; options...) |> _collect_eager(df)
top_k(df::LazyFrame, k::Integer, exprs...; by = exprs, rev = false, reverse = rev, stable::Bool = false) =
    _top_or_bottom_k!(clone(df), k, by === exprs ? Any[exprs...] : Any[by], reverse, stable, false)

"""
    bottom_k(df::LazyFrame, k::Integer, exprs...; rev=false, stable=false)::LazyFrame
    bottom_k(df::DataFrame, k::Integer, exprs...; rev=false, stable=false)::DataFrame

The complement of [`top_k`](@ref): returns the `k` rows of `df` with the smallest values of
`exprs`. See [`top_k`](@ref) for the parameters.
"""
bottom_k(df::DataFrame, k::Integer, exprs...; options...) = bottom_k(lazy(df), k, exprs...; options...) |> _collect_eager(df)
bottom_k(df::LazyFrame, k::Integer, exprs...; by = exprs, rev = false, reverse = rev, stable::Bool = false) =
    _top_or_bottom_k!(clone(df), k, by === exprs ? Any[exprs...] : Any[by], reverse, stable, true)

function _top_or_bottom_k!(df::LazyFrame, k::Integer, exprs::Vector, rev, stable, bottom::Bool)
    # See the identical comment in `_sort!`: the key count must come from the flattened list, not
    # the pre-flattening argument count, since it is also the ccall's array length.
    exprs = _expr_vector(exprs)
    nexprs = length(exprs)
    f = bottom ? API.polars_lazy_frame_bottom_k : API.polars_lazy_frame_top_k
    f(df, k, exprs, nexprs, _flags(rev, nexprs), stable)
    return df
end

export top_k, bottom_k

"""
    slice(df::LazyFrame, offset::Integer, length=nothing)::LazyFrame
    slice(df::DataFrame, offset::Integer, length=nothing)::DataFrame

Slice `df` using an `offset` (starting row) and a `length`. If `offset` is negative, it is counted
from the end of the frame -- e.g. `slice(df, -5, 3)` gets three rows, starting at the row fifth
from the end. If `offset` and `length` are such that the slice extends beyond the end of the
frame, the portion between `offset` and the end is returned, so the result has fewer than `length`
rows. Without `length`, it is all rows from `offset` on. For a `DataFrame`, a negative `length` leaves out
the last `-length` rows.

Note: distinct from the `Expr`-level [`slice`](@ref), which slices one expression's own result,
not the whole frame's rows.
"""
slice(df::LazyFrame, offset::Integer, length::Union{Nothing, Integer} = nothing) = _slice!(clone(df), offset, length)
function slice(df::DataFrame, offset::Integer, length::Union{Nothing, Integer} = nothing)
    length !== nothing && length < 0 && (length = max(size(df, 1) - offset + length, 0)) # as in Python
    return _slice!(lazy(df), offset, length) |> _collect_eager(df)
end

function _slice!(df::LazyFrame, offset::Integer, length::Union{Nothing, Integer})
    length === nothing && (length = typemax(UInt32))
    length >= 0 || throw(ArgumentError("slice: length must not be negative for a LazyFrame, got $length"))
    API.polars_lazy_frame_slice(df, offset, length)
    return df
end

export slice
