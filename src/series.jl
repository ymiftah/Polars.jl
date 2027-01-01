"""
    Series(name::String, values::Vector{T})::Series{T}

A series is a collection of values used as columns inside a [`DataFrame`](@ref).
"""
mutable struct Series{T} <: AbstractVector{T}
    ptr::Ptr{polars_series_t}
    null_count::Int
    length::Int
    # Raw top-level Arrow format string captured once at construction (`""` for a
    # dictionary-encoded column) -- lets `read_series` dispatch directly instead of re-fetching
    # and re-parsing the schema via `polars_series_schema` on every `collect`/`copy`.
    fmt::String

    function Series(ptr::Ptr{polars_series_t})
        ptr == C_NULL && error("cannot build a Series from a null pointer")

        # No finalizer is registered yet at this point, so an error anywhere below (e.g.
        # `load_series_schema`/`parse_format` throwing on an unsupported dtype,
        # see `src/arrow/schema.jl`) would otherwise leak `ptr` -- catch, destroy
        # the still-owned pointer, and rethrow the original error.
        try
            _, T, fmt = load_series_schema(polars_series_schema(ptr))

            len = polars_series_length(ptr)
            null_count = polars_series_null_count(ptr)

            # A plain call, for a type that only the data knows, takes 20 µs to find the parameter of the method.
            T = iszero(null_count) ? invokelatest(nomissing, T) : T

            series = new{T}(ptr, null_count, len, fmt)

            return _own_handle!(polars_series_destroy, series)
        catch
            API.polars_series_destroy(ptr)
            rethrow()
        end
    end
end

function Series(name::Union{AbstractString, Symbol}, values)
    name = Symbol(name)
    table = NamedTuple((name => values,))
    df = DataFrame(table)
    return df[name]
end

Base.cconvert(::Type{Ptr{polars_series_t}}, series::Series) = series # unlike any other array, see handles.jl
Base.unsafe_convert(::Type{Ptr{polars_series_t}}, series::Series) = _handle_ptr(series)
Base.deepcopy_internal(series::Series, ::IdDict) = series # see handles.jl

Base.size(series::Series) = (series.length,)

# `getindex` below takes a single linear index, which is what `IndexLinear` declares -- without it
# `Series` inherits `AbstractArray`'s `IndexCartesian` default and generic Base code goes through
# the (slower, and for a vector entirely pointless) cartesian machinery.
Base.IndexStyle(::Type{<:Series}) = IndexLinear()

"""
    Polars.item(series::Series)

Returns the sole value of a length-1 `series`, and errors for any other length.
"""
function item(series::Series)
    length(series) == 1 || error("item() requires a Series of length 1, got length $(length(series))")
    return series[1]
end
# ## Statistics of a series
#
# These are the expressions of the same name, so that a column has the same sum, mean and maximum in a query, as a
# `Series` and in py-polars: without the missing values, where Julia's functions for vectors give `missing`.
# Those with a function, such as `sum(ismissing, series)`, stay Julia's, as the function may be about these values.

"""The value of the aggregation `f`, a function of an expression, over a series."""
_aggregate(f, series::Series) = _select_column(series, f(nth(0)))[1]

"""
    _statistic(f, series, own, options, aggregation = f)

`aggregation` for a series, with the keywords `own` of polars. With those of Julia, such as `dims`, `init` or
`corrected`, and for lists, such as those that `sum` adds up, it is Julia's `f`, also without the missing values. So are
`any` and `all` of what isn't `Bool`, for their error.
"""
function _statistic(f, series::Series, own, options, aggregation = f)
    issubset(keys(options), own) && !_in_lists(series) && !(f in (any, all) && nomissing(eltype(series)) !== Bool) &&
        return _aggregate(expr -> aggregation(expr; options...), series)
    return f(collect(skipmissing(collect(series))); options...)
end

_in_lists(::Series{T}) where {T} = nomissing(T) <: Union{AbstractVector, NamedTuple}

# polars keeps the type of an `Int32` for the sum, which can be too large for it, and counts with unsigned numbers.
_sum_type(::Type{<:Union{Bool, Int8, Int16, Int32}}) = Int64
_sum_type(::Type{<:Union{UInt8, UInt16, UInt32}}) = UInt64
_sum_type(::Type) = nothing
_widened(f, ::Series{T}) where {T} = _widened(f, _sum_type(nomissing(T)))
_widened(f, ::Nothing) = f
_widened(f, T::Type) = expr -> f(cast(expr, T))

Base.sum(series::Series; options...) = _statistic(sum, series, (), options, _widened(sum, series))
Base.prod(series::Series; options...) = _statistic(prod, series, (), options, _widened(prod, series))
Base.maximum(series::Series; options...) = _statistic(maximum, series, (), options)
Base.minimum(series::Series; options...) = _statistic(minimum, series, (), options)
Base.extrema(series::Series; options...) =
    isempty(options) ? (minimum(series), maximum(series)) : extrema(collect(skipmissing(collect(series))); options...)
Base.any(series::Series; options...) = _statistic(any, series, (:ignore_nulls,), options)
Base.all(series::Series; options...) = _statistic(all, series, (:ignore_nulls,), options)
Statistics.mean(series::Series; options...) = _statistic(mean, series, (), options)
Statistics.median(series::Series; options...) = _statistic(median, series, (), options)
Statistics.std(series::Series; options...) = _statistic(std, series, (:ddof,), options)
Statistics.var(series::Series; options...) = _statistic(var, series, (:ddof,), options)

# A vector of quantiles is a list in polars, whose values have the type of the column. For a Decimal, the single ones are
# a `Float64`.
Statistics.quantile(series::Series{<:Union{Missing, Decimal}}, q::Union{AbstractArray{<:Real}, Tuple{Vararg{Real}}}; options...) =
    [quantile(series, x; options...) for x in q]
function Statistics.quantile(series::Series, q::Union{Real, AbstractArray{<:Real}, Tuple{Vararg{Real}}}; options...)
    result = _statistic((x; options...) -> quantile(x, q isa Tuple ? collect(q) : q; options...), series, (:method,), options)
    return result isa AbstractVector ? identity.(result) : result
end

# Where the value is that `maximum` gives, for the brackets, so from 1 as for any vector.
for (f, position, find, value) in (
        (:argmax, :arg_max, :findmax, :maximum), (:argmin, :arg_min, :findmin, :minimum),
    )
    @eval function Base.$f(series::Series; options...)
        isempty(options) || return $f(collect(series); options...)
        if _in_lists(series)
            values = skipmissing(collect(series))
            return isempty(values) ? missing : $f(values)
        end
        found = _aggregate($position, series)
        return ismissing(found) ? missing : Int(found) + 1
    end
    @eval Base.$find(series::Series; options...) =
        isempty(options) ? ($value(series), $f(series)) : $find(collect(series); options...)
end

const _STATISTICS_DOC = """
    sum(series::Series)
    prod(series::Series)
    maximum(series::Series)
    minimum(series::Series)
    extrema(series::Series)
    argmax(series::Series)
    argmin(series::Series)
    findmax(series::Series)
    findmin(series::Series)
    mean(series::Series)
    median(series::Series)
    std(series::Series; ddof::Integer=1)
    var(series::Series; ddof::Integer=1)
    quantile(series::Series, q; method::Symbol=:nearest)
    any(series::Series; ignore_nulls::Bool=true)
    all(series::Series; ignore_nulls::Bool=true)

The same as the expressions with these names, as a value. So missing values are left out, `maximum` and `minimum` leave
out `NaN` too, and without any value all but `sum`, `prod`, `any` and `all` give `missing`.

`argmax` and `argmin` give the position of the `maximum` and the `minimum` for the brackets, so counting from 1. `findmax`
and `findmin` give the value and its position.
`quantile` takes a vector for `q` too.

Note: `sum` and `prod` of integers are an `Int64` or a `UInt64`, as in Julia, while the expressions keep an `Int32` or
`UInt32` column as it is, and can overflow.

Note: for a `Vector` of Julia, a missing value makes the result `missing`, and `quantile` interpolates, as
`method = :linear` does here. That is still so for `sum(collect(series))`. The functions with a function as their first
argument, such as `count(ismissing, series)` or `sum(abs, series)`, are those of Julia, and get the missing values too.
"""
for f in (
        :(Base.sum), :(Base.prod), :(Base.maximum), :(Base.minimum), :(Base.extrema), :(Base.argmax), :(Base.argmin), :(Base.findmax), :(Base.findmin),
        :(Base.any), :(Base.all), :(Statistics.mean), :(Statistics.median), :(Statistics.std), :(Statistics.var),
    )
    @eval @doc _STATISTICS_DOC $f(::Series)
end
@doc _STATISTICS_DOC Statistics.quantile(::Series, ::Any)

# No `Base.eltype(::Series{T}) where {T} = T` method is needed: `Series{T} <: AbstractVector{T}`
# gets it for free from `AbstractArray`'s own default (`eltype(::Type{<:AbstractArray{T}}) where
# T = T`), which folds to the same `Core.Const` field-type extraction.

# Defined explicitly so generic code calling `copy` (rather than `collect`) on an
# `AbstractVector` still hits the bulk `read_series` path, instead of falling back to the default
# `AbstractArray` `copy`, which loops over `getindex` one element at a time.
#
# The comment sits above the docstring, not between it and the definition, to ensure Documenter
# can locate the docstring.
"""
    Base.copy(series::Series)

Materializes `series` into a native Julia `Vector`, same as [`collect`](@ref).
"""
Base.copy(series::Series) = collect(series)

"""
    _series_getter(::Type{T})

Compile-time dispatch table from a physical dtype `T` to its `polars_series_get_*` ccall
wrapper, one method per type. `T` is known at compile time inside each `getindex` specialization
(see below), so this call constant-folds to a direct, inlinable reference to the right ccall
wrapper -- unlike a name-based `getproperty(API, name)` lookup, which is a runtime global
resolution returning an un-inferred `Function` that can be neither inlined nor specialized.
"""
_series_getter(::Type{Bool}) = API.polars_series_get_bool
_series_getter(::Type{Int8}) = API.polars_series_get_i8
_series_getter(::Type{Int16}) = API.polars_series_get_i16
_series_getter(::Type{Int32}) = API.polars_series_get_i32
_series_getter(::Type{Int64}) = API.polars_series_get_i64
_series_getter(::Type{UInt8}) = API.polars_series_get_u8
_series_getter(::Type{UInt16}) = API.polars_series_get_u16
_series_getter(::Type{UInt32}) = API.polars_series_get_u32
_series_getter(::Type{UInt64}) = API.polars_series_get_u64
_series_getter(::Type{Float32}) = API.polars_series_get_f32
_series_getter(::Type{Float64}) = API.polars_series_get_f64

function Base.getindex(series::Series{T}, index::Int) where {T}
    checkbounds(series, index)
    T === Missing && return missing # the Null dtype, of which there is nothing to fetch from Rust
    Missing <: T && polars_series_is_null(series, index - 1) && return missing # otherwise, there are no nulls
    return _load_element(nomissing(T), series, index - 1)
end

_load_element(::Type{T}, series::Series, index::Int) where {T <: PhysicalDType} = _series_getter(T)(series, index)
# `parse_format` wraps every nesting level in `MaybeMissing` (it cannot know a child's real
# null count from the schema alone), while `load_value` builds the row from the *child
# series'* own null-count-narrowed type. `Vector` is invariant, so the narrower result is not
# a subtype of the declared `T` -- convert so `Series{T} <: AbstractVector{T}`'s `s[i]::T`
# promise actually holds. A no-op whenever the two already agree.
_load_element(::Type{T}, series::Series, index::Int) where {T} =
    convert(T, load_value(Value{T}(polars_series_get(series, index), series)))

# One by one, each value is a call into Rust. So what goes over all of them reads them in parts, or all at once where
# Julia does so for an array: `series .* 2`, `sum(abs, series)`.
Base.broadcastable(series::Series) = collect(series)
Base.mapreduce(f, op, series::Series; options...) = mapreduce(f, op, collect(series); options...)
Base.copyto!(target::Array, series::Series) = copyto!(target, collect(series)) # also for `sort`, `convert` and `Array`
Base.vcat(series::Series, others::Series...) = vcat(collect(series), map(collect, others)...)
dot(a::Series, b::Series) = dot(collect(a), collect(b))
dot(a::Series, b::AbstractVector) = dot(collect(a), b)
dot(a::AbstractVector, b::Series) = dot(a, collect(b))
Base.getindex(series::Series, mask::AbstractVector{Bool}) = collect(series)[mask]
for f in (:cumsum, :cumprod, :diff, :reverse, :sortperm)
    @eval Base.$f(series::Series; options...) = $f(collect(series); options...)
end
for f in (:accumulate, :filter, :findfirst, :findlast)
    @eval Base.$f(f::Function, series::Series; options...) = $f(f, collect(series); options...)
end

const _ITERATED_AT_ONCE = 16_384
function Base.iterate(series::Series{T}, (i, values) = (1, T[])) where {T}
    i > length(series) && return nothing
    k = (i - 1) % _ITERATED_AT_ONCE + 1
    k == 1 && (values = _values(series, i:min(i + _ITERATED_AT_ONCE - 1, length(series))))
    return @inbounds(values[k]), (i + 1, values)
end
# The slice has a type of its own, without `Missing` if it has no nulls.
_values(series::Series{T}, rows) where {T} = convert(Vector{T}, collect(length(rows) == length(series) ? series : series[rows]))::Vector{T}

# Zero-copy row-range slicing, backed by polars_series_slice (Rust's Series::slice, an
# Arc-refcount clone under the hood -- no data copy).
function Base.getindex(series::Series, r::UnitRange)
    checkbounds(series, r)
    offset = first(r) - 1
    len = length(r)
    return Series(polars_series_slice(series, offset, len))
end

"""
    dtype(series::Series)::API.polars_value_type_t

Returns the raw polars dtype code of `series`, as one of the `API.PolarsValueType*` enum values
(e.g. `API.PolarsValueTypeInt64`). This is the low-level dtype code, not a Julia `Type` -- for
plain dtypes it agrees with `eltype(series)` (modulo `missing`-wrapping), but it also distinguishes
cases the `Series{T}` type parameter can't represent on its own, e.g. Datetime (no time
unit/timezone). A Categorical or an Enum has the code of a String. `select(df, Selectors.categorical())` finds them.
"""
function dtype(series::Series)
    return API.polars_series_type(series)
end

"""
    name(series::Series)::String

Returns the name of this polars series.
"""
function name(series::Series)
    ptr = Ref{Ptr{UInt8}}()
    return GC.@preserve series begin
        len = polars_series_name(series, ptr)
        unsafe_string(ptr[], len)
    end
end
