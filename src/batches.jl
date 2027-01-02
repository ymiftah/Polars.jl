# The result of a query in parts, for one that doesn't fit into memory.
#
# The query runs on a thread of Rust's and stays one batch ahead (`c-polars/src/batches.rs`). As in `collect`, Julia
# waits for it as a task, see `expr/udf.jl` and `lazyframe.jl`.

"""What `collect_batches` returns."""
mutable struct Batches
    ptr::Ptr{polars_batches_t} # null until the query is started
    start::Union{Nothing, Function}
    # Of several tasks that read them, each gets other batches. Rust can only tell one that there is something new.
    const lock::ReentrantLock
    # How Rust tells it. One for all batches, because opening and closing it takes locks of Julia's, and a script that
    # Ctrl-C ends while it has one of them can hang.
    news::Union{Nothing, Base.AsyncCondition}
    # Whether a task waits for `news`, which is open then
    waiting::Bool
    # How many tasks are using what `ptr` pointed to when they started. After `finalize`, which makes `ptr` null, the last
    # of them frees it.
    users::Int
    # For `ptr`, `news`, `waiting` and `users`. Only held for a moment, and without waiting for anything.
    const guard::Threads.SpinLock
    # The batches themselves, while a package is precompiled
    slices::Union{Nothing, Iterators.Stateful}

    Batches(start) = new(C_NULL, start, ReentrantLock(), nothing, false, 0, Threads.SpinLock(), nothing)
end

Base.deepcopy_internal(batches::Batches, ::IdDict) = batches # see handles.jl
Base.IteratorSize(::Type{Batches}) = Base.SizeUnknown()
Base.eltype(::Type{Batches}) = DataFrame
Base.show(io::IO, ::Batches) = print(io, "Batches of the result of a query")

# Whether there is anything to stop at exit. Without, that would need a libpolars that has these functions.
const BATCHES_USED = Threads.Atomic{Bool}(false)

"""Whether no query is being read in batches any more. Tells those that are to end."""
_stop_all_batches() = !BATCHES_USED[] || polars_batches_stop_all() == 0

"""
Ctrl-C stops the queries that are read in batches too. Waits a moment for that, because polars doesn't start another
query before.
"""
function _wait_for_stopped_batches()
    BATCHES_USED[] && timedwait(() -> polars_batches_running(true) == 0, 2; pollint = 0.001)
    return nothing
end

# With this many queries that are being read, it is worth a look whether some of them are garbage.
const MANY_BATCHES = Threads.Atomic{Int}(16)
# Whether a task is looking, as in `handles.jl`. The others needn't do the same at once.
const CHECKING_BATCHES = Threads.Atomic{Bool}(false)

"""
Stops queries whose batches nobody reads any more, if there are many. Each of them has a thread that waits, and there
can only be 512, but to Julia's garbage collector it is a few bytes.
"""
function _stop_unread_batches()
    BATCHES_USED[] && _can_wait_as_task() || return nothing
    Threads.atomic_xchg!(CHECKING_BATCHES, true) && return nothing
    try
        many = MANY_BATCHES[]
        polars_batches_running(false) < many && return nothing
        _collect_garbage(; full = false)
        # What has survived a few of those takes a full collection.
        polars_batches_running(false) > many ÷ 2 && _collect_garbage(; full = true)
        # Rare for a program that reads that many at once, but before there are too many.
        MANY_BATCHES[] = clamp(2 * polars_batches_running(false), 16, 400)
    finally
        CHECKING_BATCHES[] = false
    end
    return nothing
end

"""
    collect_batches(lf::LazyFrame; chunk_size::Union{Nothing,Integer}=nothing, maintain_order::Bool=true,
                    lazy::Bool=false, engine::Symbol=:default, optimizations=nothing)

Collects the query in batches: returns an iterator over `DataFrame`s, which together are the result of `lf`. The query
runs while they are read, and stays only one batch ahead, so the whole result doesn't have to fit into memory.

- `chunk_size`: how many rows a batch has. The last one can have less. If `nothing`, polars decides, and the batches
  can differ in size.
- `maintain_order`: whether the rows are in the order that the query gives them. Setting this to `false` is slightly
  faster.
- `lazy`: start the query only when the first batch is asked for, instead of right away.
- `engine`: that of [`collect`](@ref). `:in_memory` computes the whole result first.
- `optimizations`: that of [`collect`](@ref).

The iterator can be read once, and several tasks can share it, which then get different batches. If a loop is left early,
the query waits until the garbage collector finds the iterator, and is then stopped. `finalize(batches)` stops it right
away. After an exception such as Ctrl-C, reading on is an error.

```julia
total = 0
for df in collect_batches(scan_parquet("sales/*.parquet"); chunk_size = 100_000)
    total += sum(df["amount"])
end
```

See also [`sink_batches`](@ref), and [`sink_parquet`](@ref) and others to write the result to a file.
"""
collect_batches(lf::LazyFrame; lazy::Bool = false, options...) = _collect_batches(lf, lazy; options...)

function _collect_batches(
        lf, later; chunk_size::Union{Nothing, Integer} = nothing, maintain_order::Bool = true, engine::OptionName = :default,
        optimizations = nothing
    )
    lf = _optimized(lf, optimizations)
    chunk_size === nothing || chunk_size > 0 || throw(ArgumentError("`chunk_size` must be at least 1, got $chunk_size"))
    chosen = Symbol(engine) in (:default, :auto) ? _default_engine() : Symbol(engine)
    chosen = _our_engine(chosen) === :default ? :streaming : chosen
    start = if ccall(:jl_generating_output, Cint, ()) == 1
        # Precompiling a package never ends once a thread that Julia didn't start has run Julia code. The query's would,
        # to free the columns that are Julia's.
        () -> iter_slices(collect(lf; engine = chosen), something(chunk_size, typemax(Int)))
    else
        () -> polars_lazy_frame_collect_batches(lf, chosen, maintain_order, Nullable(chunk_size))
    end
    batches = Batches(start)
    if !later
        _stop_unread_batches()
        _start(batches)
    end
    return batches
end

function _start(batches::Batches)
    start = batches.start
    start === nothing && return nothing
    batches.start = nothing
    started = start()
    if started isa Ptr
        batches.ptr = started
        # One that nobody reads to the end stops its query when it is garbage collected.
        finalizer(_stop_reading, batches)
        BATCHES_USED[] = true
    else
        batches.slices = Iterators.Stateful(started)
    end
    return nothing
end

"""
    _use(batches)

What `batches.ptr` points to, which stays until `_release`. Null, without any need for that, if the query isn't
started, or after `finalize(batches)`.
"""
function _use(batches::Batches)
    return @lock batches.guard begin
        batches.ptr == C_NULL || (batches.users += 1)
        batches.ptr
    end
end

"""Ends the use of `ptr`, and frees it if `batches` is finalized and nobody else uses it."""
function _release(batches::Batches, ptr)
    is_last, news = @lock batches.guard begin
        batches.users -= 1
        is_last = batches.users == 0 && batches.ptr == C_NULL
        news = batches.news
        is_last && (batches.news = nothing)
        is_last, news
    end
    is_last || return nothing
    # Before `news` is closed, as Rust forgets it here.
    polars_batches_destroy(ptr)
    # The garbage collector finds this as well.
    news === nothing || GC.in_finalizer() || close(news)
    return nothing
end

"""The finalizer, which can also be called while another task reads."""
function _stop_reading(batches::Batches)
    ENDING[] && return nothing
    ptr, is_used = @lock batches.guard begin
        ptr = batches.ptr
        batches.ptr = C_NULL
        batches.users += 1
        ptr, batches.users > 1
    end
    if is_used
        polars_batches_stop(ptr)
        # If that task waits, it has to be told. It then finds that there is nothing to read.
        @lock batches.guard begin
            news = batches.news
            batches.waiting && news !== nothing && !EXITING[] &&
                GC.@preserve news ccall(:uv_async_send, Cint, (Ptr{Cvoid},), news.handle)
        end
    end
    _release(batches, ptr)
    return nothing
end

"""Ends the query, if there is one. Whoever goes on reading gets an error."""
function _stop_query(batches::Batches)
    ptr = _use(batches)
    ptr == C_NULL && return nothing
    polars_batches_stop(ptr)
    _release(batches, ptr)
    return nothing
end

function Base.iterate(batches::Batches, ::Nothing = nothing)
    batches.start === nothing || _stop_unread_batches()
    # Before there is a batch that an exception could lose, and outside of the lock, which keeps finalizers from running
    _collect_garbage_if_memory_grew()
    _can_wait_as_task() ? lock(batches.lock) : trylock(batches.lock) || error("another task is reading these batches")
    batch = try
        _next_batch(batches)
    catch err
        # The query itself failed, or was stopped. Otherwise, a batch could be lost, so whoever goes on reading has to
        # get an error.
        err isa PolarsError || _stop_query(batches)
        rethrow()
    finally
        unlock(batches.lock)
    end
    return batch === nothing ? nothing : (batch, nothing)
end

"""The next batch, or `nothing` if there are no more."""
function _next_batch(batches)
    _start(batches)
    slices = batches.slices
    if slices !== nothing
        next = iterate(slices)
        return next === nothing ? nothing : first(next)::DataFrame
    end
    ptr = _use(batches)
    ptr == C_NULL && _throw_empty_handle(batches)
    return try
        _read_batch(batches, ptr)
    finally
        _release(batches, ptr)
    end
end

function _read_batch(batches, ptr)
    out = Ref{Ptr{polars_dataframe_t}}(C_NULL)
    over = Ref(false)
    if _can_wait_as_task()
        # A Ctrl-C from meanwhile is raised at the end of `disable_sigint`.
        try
            interruption = disable_sigint(() -> _wait_for_batch(batches, ptr, out, over))
            interruption === nothing || throw(interruption)
        catch
            polars_dataframe_destroy(out[]) # null is fine here
            rethrow()
        end
    else
        polars_error(polars_batches_next(ptr, C_NULL, C_NULL, out, over))
    end
    return over[] ? nothing : DataFrame(out[])
end

"""
Waits until there is a batch in `out`, or `over`. If an exception is thrown into this task meanwhile, tells the query
to stop, and returns the exception. Ctrl-C stops all queries, as in `collect`, and this waits for the end of this one:
polars doesn't start another one before.
"""
function _wait_for_batch(batches, ptr, out, over)
    interruption = nothing
    news = @something batches.news Base.AsyncCondition()
    GC.disable_finalizers() # see `_run_to_the_end`
    @lock batches.guard (batches.news = news; batches.waiting = true)
    try
        while true
            if @lock(batches.guard, batches.ptr) == C_NULL
                polars_batches_stop(ptr) # so that Rust has forgotten `news`
                interruption === nothing && _throw_empty_handle(batches)
                break
            end
            err = polars_batches_next(ptr, cglobal(:uv_async_send), news.handle, out, over)
            # That the query was stopped is no news then.
            interruption === nothing ? polars_error(err) : polars_error_destroy(err)
            (over[] || out[] != C_NULL) && break
            try
                reenable_sigint(() -> wait(news))
            catch err
                polars_batches_stop(ptr)
                interruption = something(interruption, err)
                err isa InterruptException || break
                polars_interrupt_queries()
            end
        end
        interruption isa InterruptException && _wait_for_stopped_batches()
    finally
        # From here on, `finalize` doesn't use `news` any more. Nor does Rust: it only keeps the handle while there is
        # neither a batch nor an end, and until it is told to stop.
        @lock batches.guard (batches.waiting = false; over[] && (batches.news = nothing))
        GC.enable_finalizers()
        over[] && close(news)
    end
    return interruption
end

"""
    sink_batches(f, lf::LazyFrame; chunk_size::Union{Nothing,Integer}=nothing, maintain_order::Bool=true,
                 engine::Symbol=:default, optimizations=nothing)::Nothing

Evaluates the query and calls `f` with every batch of its result, a `DataFrame`. If `f` returns `true`, the query is
stopped. The options are those of [`collect_batches`](@ref).

```julia
sink_batches(scan_csv("events.csv"); chunk_size = 10_000) do df
    upload(df)
    return false
end
```

Note: `f` runs in the task that calls `sink_batches`, one batch after the other.
"""
function sink_batches(
        f, lf::LazyFrame; chunk_size::Union{Nothing, Integer} = nothing, maintain_order::Bool = true, engine::OptionName = :default,
        optimizations = nothing
    )
    batches = collect_batches(lf; chunk_size, maintain_order, engine, optimizations)
    try
        for df in batches
            f(df) === true && break
        end
    finally
        finalize(batches)
    end
    return nothing
end

"""
    iter_slices(df::DataFrame, n_rows::Integer=10_000)

Returns an iterator over the rows of `df` in slices of `n_rows`, each a `DataFrame` that shares its memory with `df`.
The last one can have less.
"""
function iter_slices(df::DataFrame, n_rows::Integer = 10_000)
    n_rows > 0 || throw(ArgumentError("`n_rows` must be at least 1, got $n_rows"))
    return (slice(df, offset, n_rows) for offset in 0:n_rows:(size(df, 1) - 1))
end

export collect_batches, sink_batches, iter_slices
