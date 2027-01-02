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
        print(io, join(_column_names(lf), ", "))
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
    collect(lf::LazyFrame; engine=:default, optimizations=nothing)::DataFrame

Execute all the lazy operations and collect them into a [`DataFrame`](@ref). The query is
optimized prior to execution.

Ctrl-C stops the query, and with it all others that are running. The streaming engine stops at once. The
in-memory engine first finishes the step that it is at, or sometimes several.

Note: `engine` is `:default` (let polars choose, as upstream's own `collect` does), `:in_memory`
or `:streaming`. polars chooses the streaming engine. It can return the rows in another order if nothing
in the query asks for one, such as `maintain_order = true` or a `sort`: see the limitations page of the
documentation. Setting the environment variable
`POLARS_FORCE_STREAMING` to `1` makes every query use the streaming engine, including the eager
`DataFrame` operations and those that ask for `:in_memory`.

`optimizations` is a [`QueryOptFlags`](@ref), which can turn off some of the optimizations.
"""
function Base.collect(df::LazyFrame; engine::OptionName = :default, optimizations = nothing)
    return _collect(_optimized(df, optimizations), Symbol(engine), _can_wait_as_task())
end

"""
    _collect_eager(lf)
    _collect_eager(lf, df)

Runs the query of a function of a `DataFrame`: with the in-memory engine, as in Python, which keeps the order of
the rows.

With `df`, the query is on that alone. If it is small, there is no point in letting another thread do it: that takes
longer than such a query, which also needn't be interrupted. Not for what can make a large frame of a small one,
such as a join or `explode`.
"""
_collect_eager(lf::LazyFrame) = _collect(lf, :in_memory, _can_wait_as_task())
function _collect_eager(lf::LazyFrame, df::DataFrame)
    small = size(df, 1) <= 10_000 && !_may_call_julia()
    return _collect(lf, :in_memory, !small && _can_wait_as_task())
end
_collect_eager(df::DataFrame) = Base.Fix2(_collect_eager, df)

function _collect(lf::LazyFrame, engine::Symbol, waiting::Bool)
    run = waiting ? _collect_waiting : polars_lazy_frame_collect
    result = DataFrame(run(lf, engine))
    _collect_garbage_if_memory_grew()
    return result
end

"""
    collect_all(lazy_frames::AbstractVector{LazyFrame}; engine::Symbol=:default, optimizations=nothing)::Vector{DataFrame}

Collect multiple `LazyFrame`s at the same time.

This can run all the computation graphs in parallel or combined. Common Subplan Elimination is applied
on the combined plan, meaning that diverging queries will run only once.

`engine` and `optimizations` are those of [`collect`](@ref). The frames come back in the order of `lazy_frames`.
"""
function collect_all(lazy_frames::AbstractVector; engine::OptionName = :default, optimizations = nothing)
    frames = _lazy_frames("collect_all", lazy_frames, optimizations)
    array = _can_wait_as_task() ? _collect_waiting(frames, Symbol(engine)) :
        polars_lazy_frame_collect_all(frames, length(frames), engine)
    result = _take_frames(array, length(frames))
    _collect_garbage_if_memory_grew()
    return result
end

function _lazy_frames(f, lazy_frames, optimizations)
    frames = LazyFrame[]
    for frame in lazy_frames
        frame isa LazyFrame || throw(ArgumentError("$f takes LazyFrames, got a $(typeof(frame)): use `lazy(df)`"))
        push!(frames, _optimized(frame, optimizations))
    end
    return frames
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

Create a copy of this `LazyFrame`. This is a cheap operation that does not copy data.

Note: no function of Polars.jl changes a `LazyFrame` that it is given, so this is rarely needed.
"""
clone(df::LazyFrame) = LazyFrame(polars_lazy_frame_clone(df))

"""
    _apply(f!, df, args...)

What the C function `f!(df, args...)`, which changes the frame that it is given, makes of a copy of `df`.
"""
_apply(f!::F, df::DataFrame, args...) where {F} = _apply(f!, lazy(df), args...) |> _collect_eager(df)
function _apply(f!::F, df::LazyFrame, args...) where {F}
    out = clone(df)
    f!(out, args...)
    return out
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
_column_names(df::LazyFrame) = first(_names_and_types(df))
_names_and_types(df::LazyFrame) = load_dataframe_schema(polars_lazy_frame_collect_schema(df))

"""
    explain(df::LazyFrame; format::Symbol=:plain, optimized::Bool=true, optimizations=nothing)::String

Return a `String` describing `df`'s logical plan. If `optimized` is `true` (the default), explains
the optimized plan — after predicate/projection pushdown and the other optimizer passes. If
`optimized` is `false`, explains the naive, un-optimized plan.

`format` is `:plain`, or `:tree` for a drawing of the plan. `optimizations` is a [`QueryOptFlags`](@ref), which can turn off some of
the optimizations.
"""
function explain(df::LazyFrame; format::OptionName = :plain, optimized::Bool = true, optimizations = nothing)
    Symbol(format) in (:plain, :tree) || throw(ArgumentError("`format` must be :plain or :tree, got $(repr(format))"))
    df = _optimized(df, optimizations)
    f = Symbol(format) === :tree ? API.polars_lazy_frame_explain_tree : API.polars_lazy_frame_explain
    return String(_written_bytes((user, callback) -> f(df, optimized, user, callback)))
end

"""
    cache(df::LazyFrame)::LazyFrame

Caches the result into a new `LazyFrame`. This should be used to prevent computations running
multiple times.
"""
cache(df::LazyFrame) = _apply(API.polars_lazy_frame_cache, df)

export explain, cache

# How a query runs: `collect` waits for it as a Julia task, see the start of `expr/udf.jl` for why.

# Leaving Julia while polars is calling a function can crash. So an exit hook waits for the queries that
# `_collect_waiting` has started, and `EXITING` makes further calls fail, which ends them soon.
const RUNNING_QUERIES = Threads.Atomic{Int}(0)
const EXITING = Threads.Atomic{Bool}(false)

function _wait_for_queries_at_exit(exitcode)
    EXITING[] = true
    try
        # Here a function itself called `exit`, and its query can't end before the function does.
        Threads.threadpool() === :foreign && return nothing
        # Ctrl-C in a script, or another signal. Julia then calls this in the middle of whatever its main
        # thread was doing, where any kind of waiting can hang.
        exitcode == 128 && return nothing
        # Any of them could go on for long. So could one that was read in batches, and left before its end.
        (_stop_all_batches() && RUNNING_QUERIES[] == 0) || polars_interrupt_queries()
        # Not forever, since the function may be waiting for something that won't happen anymore.
        timedwait(() -> _stop_all_batches() && RUNNING_QUERIES[] == 0, 10; pollint = 0.01)
    finally
        ENDING[] = true
    end
    return nothing
end

"""
    _can_wait_as_task()

Not on one of polars' own threads, where a function is running a query of its own: waiting as a task
there can hang, and the event loop runs elsewhere. Nor in a finalizer.
"""
_can_wait_as_task() = !(Threads.threadpool() === :foreign || GC.in_finalizer())

"""Whether a query may call a Julia function, so that Julia's event loop has to keep running meanwhile."""
_may_call_julia() = @lock LIVE_UDFS_LOCK !isempty(LIVE_UDFS)

"""
    _collect_waiting(lf, engine)

Does what `polars_lazy_frame_collect` does, but runs the query on a thread of Rust's, and lets other
Julia tasks run until it is done.
"""
_collect_waiting(lf::LazyFrame, engine::Symbol) = _wait_for_result(
    (args...) -> API.polars_lazy_frame_collect_async(lf, engine, args...), polars_dataframe_destroy, Ptr{polars_dataframe_t}
)
_collect_waiting(frames::Vector{LazyFrame}, engine::Symbol) = _wait_for_result(
    (args...) -> API.polars_lazy_frame_collect_all_async(frames, length(frames), engine, args...),
    array -> _take_frames(array, length(frames)), Ptr{Ptr{polars_dataframe_t}}
)

"""
    _wait_for_result(start, destroy, P)

What the query, or several at once, that `start(notify, handle, out, out_err)` starts writes to `out`, a pointer of the type
`P`. If something else goes wrong, `destroy` gets it, which has to take a null pointer too.
"""
function _wait_for_result(start::F, destroy::G, ::Type{P}) where {F, G, P <: Ptr}
    out = Ref{P}(C_NULL)
    out_err = Ref{Ptr{polars_error_t}}(C_NULL)
    try
        # A Ctrl-C from meanwhile is raised at the end of `disable_sigint`.
        interruption = disable_sigint(() -> _run_to_the_end(start, out, out_err))
        interruption === nothing || throw(interruption)
    catch
        # Null pointers are fine here.
        destroy(out[])
        polars_error_destroy(out_err[])
        rethrow()
    end
    polars_error(out_err[])
    return out[]
end

"""
    _run_to_the_end(start, out, out_err)

Starts a query with `start` and returns once Rust is done with `out` and `out_err`, whatever else happens. If an
exception is thrown into this task meanwhile, returns it. Otherwise returns `nothing`. Ctrl-C also tells
polars to stop, which ends the query soon.

To be called with `disable_sigint`, so that Ctrl-C can't end anything but the waiting itself.
"""
function _run_to_the_end(start::F, out, out_err) where {F}
    interruption = nothing
    done = Base.AsyncCondition()
    Threads.atomic_add!(RUNNING_QUERIES, 1)
    # Julia runs finalizers in the middle of `wait` too, and only prints what is thrown there, so that a
    # Ctrl-C would be lost. This is about the current task alone. Those of others go on.
    GC.disable_finalizers()
    try
        GC.@preserve out out_err done begin
            err = start(cglobal(:uv_async_send), done.handle, out, out_err)
            polars_error(err)
            while true
                try
                    reenable_sigint(() -> wait(done))
                    break
                catch err
                    err isa InterruptException && polars_interrupt_queries()
                    interruption = something(interruption, err)
                end
            end
        end
        interruption isa InterruptException && _wait_for_stopped_batches()
    finally
        # First, as `close` waits too, and an exception thrown into this task would end that.
        Threads.atomic_sub!(RUNNING_QUERIES, 1)
        GC.enable_finalizers()
        close(done)
    end
    return interruption
end
