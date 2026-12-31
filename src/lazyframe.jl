"""
    LazyFrame

A lazy frame: operations are only recorded into a query plan, not executed, until
[`collect`](@ref) runs the whole thing (optionally fused and reordered by polars' query
optimizer). Obtained from a [`DataFrame`](@ref) via [`lazy`](@ref), or directly via
`scan_parquet`/`scan_csv`/`scan_ipc`.
"""
mutable struct LazyFrame
    ptr::Ptr{polars_lazy_frame_t}

    LazyFrame(ptr) =
        _own_handle!(polars_lazy_frame_destroy, new(ptr))
end

Base.unsafe_convert(::Type{Ptr{polars_lazy_frame_t}}, df::LazyFrame) = _handle_ptr(df)
Base.deepcopy_internal(df::LazyFrame, ::IdDict) = df # see handles.jl
Base.copy(df::LazyFrame) = df # nothing changes a frame

# lazy is a no-op on a LazyFrame, same as in py-polars
lazy(df::LazyFrame) = identity(df)

"""
    Base.show(io::IO, lf::LazyFrame)

Prints the column names (resolved via [`collect_schema`](@ref), which doesn't execute the query),
or a bare `"LazyFrame"` if the plan can't be resolved (e.g. it references a column that doesn't
exist).
"""
function Base.show(io::IO, lf::LazyFrame)
    print(io, "LazyFrame(")
    try
        print(io, join(first(_names_and_types(lf)), ", "))
    catch
        print(io, "?")
    end
    return print(io, ")")
end

"""
    lazy(df::DataFrame)::LazyFrame

Converts `df` into a `LazyFrame`.

See also [`collect`](@ref).
"""
function lazy(df::DataFrame)
    out = polars_dataframe_lazy(df)
    return LazyFrame(out)
end

"""
    collect(lf::LazyFrame; engine=:default)::DataFrame

Execute all the lazy operations and collect them into a [`DataFrame`](@ref). The query is
optimized prior to execution.

Ctrl-C stops the query, and with it all others that are running. The streaming engine stops at once. The
in-memory engine first finishes the step that it is at, or sometimes several.

Note: `engine` is `:default` (let polars choose, as upstream's own `collect` does), `:in_memory`
or `:streaming`. At the moment polars chooses the in-memory engine. The streaming engine can return
the rows in another order, and a few operations give another result: see the limitations page of the
documentation. Setting the environment variable
`POLARS_FORCE_STREAMING` to `1` makes every query use the streaming engine, including the eager
`DataFrame` operations and those that ask for `:in_memory`.
"""
function Base.collect(df::LazyFrame; engine::OptionName = :default)
    return _collect(df, Symbol(engine), _can_wait_as_task())
end

"""
    _collect_eager(lf, df)

Runs a query on `df` alone. If that is small, there is no point in letting another thread do it: that takes
longer than such a query, which also needn't be interrupted.
"""
function _collect_eager(lf::LazyFrame, df::DataFrame)
    small = size(df, 1) <= 10_000 && !_may_call_julia()
    return _collect(lf, :default, !small && _can_wait_as_task())
end
_collect_eager(df::DataFrame) = Base.Fix2(_collect_eager, df)

function _collect(lf::LazyFrame, engine::Symbol, waiting::Bool)
    run = waiting ? _collect_waiting : polars_lazy_frame_collect # see expr/udf.jl
    result = DataFrame(run(lf, engine))
    _collect_garbage_if_memory_grew()
    return result
end

"""
    collect_all(lazy_frames::AbstractVector{LazyFrame}; engine::Symbol=:default)::Vector{DataFrame}

Collect multiple `LazyFrame`s at the same time.

This can run all the computation graphs in parallel or combined. Common Subplan Elimination is applied
on the combined plan, meaning that diverging queries will run only once.

`engine` is that of [`collect`](@ref). The frames come back in the order of `lazy_frames`.

"""
function collect_all(lazy_frames::AbstractVector; engine::OptionName = :default)
    frames = LazyFrame[
        frame isa LazyFrame ? frame :
            throw(ArgumentError("collect_all takes LazyFrames, got a $(typeof(frame)): use `lazy(df)`"))
            for frame in lazy_frames
    ]
    # See expr/udf.jl.
    array = _can_wait_as_task() ? _collect_waiting(frames, Symbol(engine)) :
        polars_lazy_frame_collect_all(frames, length(frames), engine)
    result = _take_frames(array, length(frames))
    _collect_garbage_if_memory_grew()
    return result
end

"""The `n` frames of an array that Rust made, which is freed."""
function _take_frames(array::Ptr{Ptr{polars_dataframe_t}}, n::Integer)
    array == C_NULL && return DataFrame[]
    return try
        DataFrame[DataFrame(unsafe_load(array, i)) for i in 1:n]
    finally
        polars_dataframe_array_free(array, n)
    end
end

export collect_all

"""
    clone(lf::LazyFrame)::LazyFrame

Returns a new `LazyFrame` wrapping a clone of `lf`'s underlying query plan. Mutating in-place
operations (`select`, `filter`, etc.) always clone their input first, so this is only needed
when you want an explicit, independent handle to the same plan -- e.g. to branch it into two
different downstream queries without one affecting the other.
"""
function clone(df::LazyFrame)
    out = polars_lazy_frame_clone(df)
    return LazyFrame(out)
end
"""
    collect_schema(lf::LazyFrame)::Tables.Schema

A handle to the schema — a map from column names to data types — of the current `LazyFrame`
computation, without executing the query.

Note: unlike upstream, whose schema carries no nullability, this wrapper must choose between `T`
and `Union{T,Missing}` per column; since the query hasn't run, actual null counts are unknown and
every column is conservatively reported as nullable. See [`schema`](@ref) for a `DataFrame`'s
schema refined by actual null counts.

Note: the type of a column whose values cannot be read into Julia, such as a `Datetime` with a time zone without TimeZones.jl, is `Any`.
"""
function collect_schema(df::LazyFrame)
    return _tables_schema(_names_and_types(df)...)
end
_names_and_types(df::LazyFrame) = load_dataframe_schema(polars_lazy_frame_collect_schema(df))

"""
    explain(df::LazyFrame; optimized::Bool=true)::String

Return a `String` describing `df`'s logical plan. If `optimized` is `true` (the default), explains
the optimized plan — after predicate/projection pushdown and the other optimizer passes. If
`optimized` is `false`, explains the naive, un-optimized plan.
"""
function explain(df::LazyFrame; optimized::Bool = true)
    return String(_written_bytes((user, callback) -> API.polars_lazy_frame_explain(df, optimized, user, callback)))
end

"""
    cache(df::LazyFrame)::LazyFrame

Caches the result into a new `LazyFrame`. This should be used to prevent computations running
multiple times.
"""
function cache(df::LazyFrame)
    out = clone(df)
    API.polars_lazy_frame_cache(out)
    return out
end

export explain, cache
