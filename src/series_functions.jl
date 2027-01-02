# The functions of expressions for a `Series`, as each method of an expression is one of a `Series` in Python:
# `cum_sum(series)`, `Dt.year(series)`, `is_in(series, [1, 2])`.
#
# Each runs the expression on a frame that has nothing but the series. The methods are made from those for an expression,
# so a new function has one as soon as it is written. They take at least the arguments that the function needs, as with
# fewer, a `Series` belongs to the piped form: `col("x") |> is_in(series)`.

"""The functions whose result is one value, and not a `Series` with it."""
const _GIVE_ONE_VALUE = (
    arg_max, arg_min, bitwise_and, bitwise_or, bitwise_xor, entropy, has_nulls, index_of, is_empty, is_sorted,
    kurtosis, max, max_by, min, min_by, nan_max, nan_min, skew,
)
"""Those that give a number of values. polars counts with unsigned ones."""
const _GIVE_A_COUNT = (approx_n_unique, len, null_count)

# What makes no sense without a frame, changes names of several columns, or has a method in this file.
const _NOT_FOR_A_SERIES = (
    :exclude, :fill_null, :hist, :inspect, :keep_name, :map_batches, :map_elements, :map_fields, :map_name, :over, :prefix, :prefix_fields, :remove, :replace_name,
    :replace_strict, :rolling, :rolling_map, :search_sorted, :sort_by, :spearman_rank_corr, :strip_name_prefix, :strip_name_suffix, :suffix, :suffix_fields, :time, :to_lowercase,
    :to_uppercase, :when, :unnest,
)

# Those of `Base` that Julia doesn't have for a vector. The others, such as `sort` and `unique`, do there what they do for
# any vector.
const _OF_JULIA = (
    :!, :~, :abs, :acos, :acosh, :asin, :asinh, :atan, :atanh, :cbrt, :ceil, :cos, :cosh, :cot, :count_ones, :count_zeros, :exp,
    :floor, :leading_ones, :leading_zeros, :log, :log10, :log1p, :log2, :max, :min, :round, :sign, :sin, :sinh, :sqrt, :tan, :tanh,
    :trailing_ones, :trailing_zeros, :trunc,
)

function _on_series(f::F, series::Series, args...; options...) where {F}
    # The column of a series without a name would be called `column_0`.
    column = isempty(name(series)) ? alias(nth(0), "") : nth(0)
    return _select_column(series, f(column, args...; options...))
end

"""The number of arguments after the expression that `f` can't do without, or `nothing` if it isn't a function of one."""
function _arguments_needed(f)
    needed = Int[]
    for method in methods(f)
        parameters = Base.unwrap_unionall(method.sig).parameters
        Base.moduleroot(method.module) === Polars && length(parameters) > 1 || continue
        (parameters[2] === Expr || parameters[2] === ExprLike) && push!(needed, method.nargs - 2 - method.isva)
    end
    return isempty(needed) ? nothing : minimum(needed)
end

_has_series_method(f) = any(methods(f)) do method
    parameters = Base.unwrap_unionall(method.sig).parameters
    length(parameters) > 1 && parameters[2] == Series
end

for mod in (Polars, Strings, Dt, Lists, Arrays, Structs, Categoricals, Binaries, Maps), name in names(mod; all = true)
    isdefined(mod, name) && !startswith(String(name), r"[_#]") && !(mod === Polars && name in _NOT_FOR_A_SERIES) || continue
    f = getfield(mod, name)
    f isa Function && parentmodule(f) === mod && !_has_series_method(f) || continue
    needed = _arguments_needed(f)
    needed === nothing && continue
    arguments = [Symbol(:x, i) for i in 1:needed]
    result = :(_on_series($f, series, $(arguments...), rest...; options...))
    f in _GIVE_ONE_VALUE && (result = :($result[1]))
    f in _GIVE_A_COUNT && (result = :(Int($result[1])))
    @eval $mod.$name(series::Series, $(arguments...), rest...; options...) = $result
end
for name in _OF_JULIA
    f = getfield(Base, name)
    if f in _GIVE_ONE_VALUE # `max(series, other)` is that of two vectors
        @eval Base.$name(series::Series; options...) = _on_series($f, series; options...)[1]
    else
        @eval Base.$name(series::Series, args...; options...) = _on_series($f, series, args...; options...)
    end
end
# The base comes first.
Base.log(base::Number, series::Series) = _on_series(x -> log(base, x), series)

# A series and a length or a number are the piped form, in which the series is the other column. With `window_size`, the length
# is the name of that column.
for f in (rolling_mean_by, rolling_sum_by, rolling_min_by, rolling_max_by, rolling_median_by, rolling_std_by, rolling_var_by)
    @eval $(nameof(f))(series::Series, x::DurationLike; window_size::Union{Nothing, DurationLike} = nothing, options...) =
        window_size === nothing ? expr -> $f(expr, series, x; options...) : _on_series($f, series, x; window_size, options...)
end
Strings.extract(pattern::Series, group_index::Integer) = expr -> Strings.extract(expr, pattern, group_index)

sort_by(series::Series, by, more...; options...) = _on_series(sort_by, series, by, more...; options...)

cast(series::Series, dtype; options...) = _on_series(cast, series, dtype; options...)

fill_null(series::Series, value) = _on_series(fill_null, series, value)
fill_null(series::Series; strategy::Union{Nothing, OptionName} = nothing, limit::Union{Nothing, Integer} = nothing) =
    strategy === nothing ? expr -> fill_null(expr, series) : _on_series(fill_null, series; strategy, limit)

replace_strict(series::Series, old, new; options...) = _on_series(replace_strict, series, old, new; options...)
replace_strict(series::Series, pairs::Pair...; options...) = _on_series(replace_strict, series, pairs...; options...)
replace_strict(series::Series, mapping::AbstractDict; options...) = _on_series(replace_strict, series, mapping; options...)

function search_sorted(series::Series, element; options...)
    positions = _on_series(search_sorted, series, element; options...)
    return element isa AbstractVector ? positions : positions[1]
end

hist(series::Series; bins = nothing, bin_count::Union{Nothing, Integer} = nothing, include_category::Bool = true, include_breakpoint::Bool = true) =
    unnest(DataFrame(_on_series(hist, series; bins, bin_count, include_category, include_breakpoint)), name(series))

map_elements(f, series::Series; options...) = _on_series(x -> map_elements(f, x; options...), series)
map_elements(series::Series, f::Base.Callable; options...) = map_elements(f, series; options...)
rolling_map(f, series::Series, window_size::Integer; options...) = _on_series(x -> rolling_map(f, x, window_size; options...), series)
spearman_rank_corr(a::Series, b::Series; options...) = _of_two(spearman_rank_corr, a, b, (:propagate_nans,), options)

Base.filter(series::Series, condition::Union{Series, Vector{<:Union{Missing, Bool}}, BitVector}) = _on_series(filter, series, lit(condition))

# Without a `seed`, a vector with the random numbers of Julia, as for any vector.
shuffle(series::Series; seed::Union{Nothing, Integer} = nothing) =
    seed === nothing ? collect(series)[randperm(length(series))] : _on_series(shuffle, series; seed)

to_dummies(series::Series; options...) = to_dummies(DataFrame(series); options...)
Base.rename(series::Series, name::ColId) = alias(series, name)

Base.reinterpret(series::Series; options...) = _on_series(reinterpret, series; options...)
Base.reinterpret(series::Series, type::Type) = _on_series(reinterpret, series, type)
unnest(series::Series; options...) = unnest(DataFrame(series); options...)
rechunk(series::Series) = rechunk(DataFrame(series))[1]
estimated_size(series::Series, unit::OptionName = :b) = estimated_size(DataFrame(series), unit)

"""
    to_frame(series::Series, name=nothing)::DataFrame

Cast this `Series` to a [`DataFrame`](@ref) with a single column, called `name` if it is given.
"""
to_frame(series::Series, name::ColId) = DataFrame(alias(series, name))
to_frame(series::Series, ::Nothing = nothing) = DataFrame(series)

"""
    zip_with(series::Series, mask, other::Series)::Series

Take values from `series` or `other` based on the given mask: where `mask`, a vector of `Bool`, is `true`, from `series`, and otherwise
from `other`.

Note: in a query, it is [`when`](@ref).
"""
zip_with(series::Series, mask::AbstractVector, other::Series) = _on_series(x -> when(lit(mask), x, lit(other)), series)

"""
    scatter(series::Series, indices, values)::Series

Set values at the index locations, which count from 0, and from the end if they are negative: `values` is a vector with one for each of
`indices`, or a single value for all of them.

Note: `series` stays as it is. In Python, this changes it.
"""
function scatter(series::Series, indices::Union{Integer, AbstractVector{<:Integer}}, values)
    n = length(series)
    rows = collect(Int, 0:(n - 1))
    values = values isa AbstractVector ? values : [values]
    length(values) == 1 || length(values) == length(indices) ||
        throw(ArgumentError("scatter: $(length(values)) values for $(length(indices)) indices"))
    for (i, index) in enumerate(indices)
        -n <= index < n || throw(ArgumentError("scatter: the index $index is out of bounds for a series of $n values, and functions count from 0"))
        rows[mod(index, n) + 1] = n + (length(values) == 1 ? 1 : i) - 1
    end
    return gather(append(series, _as_type_of(series, values); upcast = false), rows)
end

"""
    Polars.set(series::Series, filter, value)::Series

Set masked values: `value`, where `filter`, a vector of `Bool`, is `true`.

Note: `series` stays as it is. In a query, it is [`when`](@ref).
"""
function set(series::Series, filter::AbstractVector, value)
    length(filter) == length(series) || throw(ArgumentError("set: the filter has $(length(filter)) values, and the series $(length(series))"))
    return _on_series(x -> when(lit(filter), lit(_as_type_of(series, [value])) |> first, x) |> alias(name(series)), series)
end

"""The `values` as a series of the same type."""
function _as_type_of(series::Series, values)
    values = values isa Series ? values : Series(name(series), values)
    return _select_column(values, Expr(polars_expr_cast_to_dtype_of(nth(0), series, true)))
end

"""
    new_from_index(series::Series, index::Integer, length::Integer)::Series

Create a new `Series` filled with the value at `index`, which counts from 0, `length` times.
"""
new_from_index(series::Series, index::Integer, length::Integer) = gather(series, fill(Int(index), length))

"""
    shrink_dtype(series::Series)::Series

Shrink numeric columns to the minimal required datatype: the smallest type of integer that holds the values, signed or unsigned as it was, and
`Float32` for a `Float64`.
"""
function shrink_dtype(series::Series{T}) where {T}
    own = nomissing(T)
    own === Float64 && return cast(series, Float32; strict = false)
    own <: Union{Base.BitSigned, Base.BitUnsigned} || return series
    low, high = coalesce(minimum(series), zero(own)), coalesce(maximum(series), zero(own))
    types = own <: Signed ? (Int8, Int16, Int32, Int64, Int128) : (UInt8, UInt16, UInt32, UInt64, UInt128)
    return cast(series, first(S for S in types if typemin(S) <= low && high <= typemax(S)))
end

export to_frame, zip_with, scatter, new_from_index, shrink_dtype
