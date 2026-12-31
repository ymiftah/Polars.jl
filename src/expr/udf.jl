# Julia functions inside a query: `map_batches`.
#
# polars calls the function from its own threads, several at once, while `collect` waits. If `collect`
# waited inside a plain call into Rust, a function that prints, sleeps or takes a contended lock could
# hang: only Julia's main thread runs its event loop. So `collect` runs the query on a thread of Rust's and
# waits for it as a Julia task (`_collect_waiting`). That is also what lets Ctrl-C stop a query, and other
# tasks go on meanwhile.

"""A function that polars may call. Its address is what Rust gets, so it must not move or be freed."""
mutable struct UDF
    const f::Any
end

# Keeps every function alive that an expression or a query plan still refers to. Rust says when the
# last of them is gone, from any thread and also from inside a finalizer, so this must not be a lock
# that waits by switching tasks.
const LIVE_UDFS = IdDict{UDF, Nothing}()
const LIVE_UDFS_LOCK = Threads.SpinLock()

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
        # One that was read in batches, and left before its end, could go on for long.
        _stop_all_batches() || polars_interrupt_queries()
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
function _collect_waiting(lf::Union{LazyFrame, Vector{LazyFrame}}, engine::Symbol)
    out = _result_ref(lf)
    out_err = Ref{Ptr{polars_error_t}}(C_NULL)
    try
        # A Ctrl-C from meanwhile is raised at the end of `disable_sigint`.
        interruption = disable_sigint(() -> _run_to_the_end(lf, engine, out, out_err))
        interruption === nothing || throw(interruption)
    catch
        # Null pointers are fine here.
        _destroy_result(lf, out[])
        polars_error_destroy(out_err[])
        rethrow()
    end
    polars_error(out_err[])
    return out[]
end

# What a query, or several at once (`collect_all`), write their result to, and how they are started.
_result_ref(::LazyFrame) = Ref{Ptr{polars_dataframe_t}}(C_NULL)
_result_ref(::Vector{LazyFrame}) = Ref{Ptr{Ptr{polars_dataframe_t}}}(C_NULL)
_destroy_result(::LazyFrame, out) = polars_dataframe_destroy(out)
_destroy_result(frames::Vector{LazyFrame}, out) = (_take_frames(out, length(frames)); nothing)
_start(lf::LazyFrame, engine, notify, handle, out, out_err) =
    API.polars_lazy_frame_collect_async(lf, engine, notify, handle, out, out_err)
_start(frames::Vector{LazyFrame}, engine, notify, handle, out, out_err) =
    API.polars_lazy_frame_collect_all_async(frames, length(frames), engine, notify, handle, out, out_err)

"""
    _run_to_the_end(lf, engine, out, out_err)

Runs the query and returns once Rust is done with `out` and `out_err`, whatever else happens. If an
exception is thrown into this task meanwhile, returns it. Otherwise returns `nothing`. Ctrl-C also tells
polars to stop, which ends the query soon.

To be called with `disable_sigint`, so that Ctrl-C can't end anything but the waiting itself.
"""
function _run_to_the_end(lf, engine, out, out_err)
    interruption = nothing
    done = Base.AsyncCondition()
    Threads.atomic_add!(RUNNING_QUERIES, 1)
    # Julia runs finalizers in the middle of `wait` too, and only prints what is thrown there, so that a
    # Ctrl-C would be lost. This is about the current task alone. Those of others go on.
    GC.disable_finalizers()
    try
        GC.@preserve out out_err done begin
            err = _start(lf, engine, cglobal(:uv_async_send), done.handle, out, out_err)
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

"""
    _call_udf(udf, inputs, n, out)

What Rust calls instead of the function itself: the `UdfCallback` of `c-polars/src/udf.rs`. An
exception must not leave it, since that would unwind through Rust.
"""
function _call_udf(
        udf::Ptr{Cvoid}, inputs::Ptr{Ptr{polars_series_t}}, n::Csize_t, out::Ptr{Ptr{polars_series_t}}
    )::Ptr{polars_error_t}
    return try
        series = _own_inputs(inputs, n)
        EXITING[] && error("Julia is exiting")
        result = _nested() do
            # The latest version of the function, in case it was redefined.
            Base.invokelatest((unsafe_pointer_to_objref(udf)::UDF).f, series...)
        end
        unsafe_store!(out, _result_ptr(result))
        Ptr{polars_error_t}(C_NULL)
    catch err
        message = try
            sprint(showerror, err)
        catch
            "$(typeof(err))" # and showing it fails too
        end
        # Each level would add to this one.
        occursin(TOO_DEEP, message) && (message = TOO_DEEP)
        polars_error_new(message, ncodeunits(message))
    end
end

const TOO_DEEP = "too many nested calls of Julia functions: does one use a query that calls it again?"

"""
Calls `f`, unless it is the 100th such call inside each other. A function that shows its own frame does
that, for example, if polars has to call it to find the schema. polars gets itself more stack whenever
it needs it, so without a limit that would take all the memory instead of overflowing the stack.
"""
function _nested(f)
    # Per task and not per thread, since a function that waits lets other tasks run on its thread.
    storage = task_local_storage()
    depth = get(storage, :polars_udf_depth, 0)::Int
    depth < 100 || error(TOO_DEEP)
    storage[:polars_udf_depth] = depth + 1
    try
        return f()
    finally
        storage[:polars_udf_depth] = depth
    end
end

"""Wraps the handles that Rust has given away. If that fails for one, the others are freed."""
function _own_inputs(inputs, n)
    series = Series[]
    for i in 1:n
        try
            push!(series, Series(unsafe_load(inputs, i)))
        catch
            foreach(j -> polars_series_destroy(unsafe_load(inputs, j)), (i + 1):n)
            rethrow()
        end
    end
    return series
end

"""The `UdfRelease` of `c-polars/src/udf.rs`: polars holds no reference to `udf` anymore."""
function _release_udf(udf::Ptr{Cvoid})::Cvoid
    @lock LIVE_UDFS_LOCK delete!(LIVE_UDFS, unsafe_pointer_to_objref(udf)::UDF)
    return nothing
end

# What `polars_series_new_primitive` takes.
const COPIED_TYPES = (
    Bool, Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float32, Float64,
)

"""
    _result_ptr(result)

A handle, for Rust to own, on a series of what a function returned.

The name of the series doesn't matter: polars gives the column the name of the first input.

`Series(name, values)` can share the memory of `values`. A function that reuses its output buffer would
then change its earlier results, so this copies. For the short vectors of an aggregation,
`_copy_to_series` is also much faster than going through Arrow.jl.
"""
_result_ptr(series::Series) = polars_series_slice(series, 0, length(series))
function _result_ptr(values::Vector)
    T = nonmissingtype(eltype(values))
    # Not `T <: Union{COPIED_TYPES...}`, as that includes `Union{Int64, Float64}`.
    T in COPIED_TYPES && return _copy_to_series(T, values)
    return _result_ptr(Series("result", copy(values)))
end
_result_ptr(::Vector{Union{}}) = _result_ptr(Missing[])
function _result_ptr(values::AbstractVector)
    collected = collect(values)
    # Not always a `Vector`: a `CategoricalArray` stays one.
    return _result_ptr(collected isa Vector ? collected : Series("result", collected))
end
_result_ptr(::Nothing) = _returned_nothing()
_result_ptr(value) = _result_ptr([value])

_returned_nothing() = error("the function returned `nothing`. Return `missing` for a null.")

function _copy_to_series(::Type{T}, values::Vector{Union{Missing, T}}) where {T}
    valid = Bool[!ismissing(value) for value in values]
    return _copy_to_series(T, T[coalesce(value, zero(T)) for value in values], valid)
end
_copy_to_series(::Type{T}, values::Vector{T}, valid = C_NULL) where {T} =
    polars_series_new_primitive(_plain_value_type_code(T), values, valid, length(values))

"""An empty series of the type that `type` becomes in polars. `option` is where the caller got it."""
_empty_series(type::Type, name = "return_type"; option = "return_type") =
    type === Missing ? Series(name, Missing[]) : _empty_nullable_series(nonmissingtype(type), name, option)
_empty_nullable_series(::Type{T}, name, option) where {P, S, T <: Decimal{P, S}} =
    select(DataFrame(NamedTuple()), alias(_cast_decimal(lit(Missing[]), T; strict = false), name))[1]
function _empty_nullable_series(::Type{T}, name, option) where {T}
    isconcretetype(T) || throw(
        ArgumentError("`$option` must be a concrete type such as `Float64` or `Vector{Int64}`, not `$T`")
    )
    return try
        Series(name, Union{Missing, T}[])
    catch err
        throw(ArgumentError("`$option = $T` has no counterpart in polars: $(sprint(showerror, err))"))
    end
end

"""
An empty series of exactly the type `dtype`, for when the user names the type of a column: unlike `_empty_series`,
which has that of a column of these values, it keeps the unit of a length of time and the digits of a `Decimal`.
"""
_dtype_series(dtype::Type, name; option) = head(select(DataFrame(), alias(_null_of(dtype, option), name)), 0)[1]

"""A null of the type `T`."""
_null_of(::Type{Missing}, option) = lit(missing)
function _null_of(::Type{T}, option) where {T}
    Missing <: T && T !== Any && return _null_of(nonmissingtype(T), option)
    T <: Dates.Period && !(T <: Union{Dates.Millisecond, Dates.Microsecond, Dates.Nanosecond}) && throw(
        ArgumentError("`$option`: a length of time in polars is a number of `Millisecond`s, `Microsecond`s or `Nanosecond`s, not of `$T`s")
    )
    (T === DateTime || T <: Union{Dates.Period, Decimal{<:Any, <:Any}, Int128, UInt128} || _plain_value_type_code(T) !== nothing) &&
        return cast(lit(missing), T; strict = false)
    T <: Enum && isconcretetype(T) && return cast_enum(lit(missing), T; strict = false)
    # The message of this one says what is wrong with `T`.
    if !isconcretetype(T) || !(T <: Union{AbstractVector, Tuple, NamedTuple}) || fieldcount(T) == 0
        return first(extend_constant(lit(_empty_series(T; option)), missing, 1))
    end
    T <: AbstractVector && return implode(_null_of(eltype(T), option))
    return as_struct([alias(_null_of(F, option), string(name)) for (name, F) in zip(fieldnames(T), fieldtypes(T))]...)
end

"""
    map_batches(f, expr; return_type=nothing, elementwise=false, returns_scalar=false)::Polars.Expr
    map_batches(f, exprs::AbstractVector; kwargs...)::Polars.Expr

Apply a function/closure once the logical plan get executed. `f` gets one [`Series`](@ref) for each
expression, and returns a `Series`, an `AbstractVector` or a single value.

It is the responsibility of the caller that the schema is correct by giving the correct
`return_type`, a Julia type such as `Float64`. A result of another type is an
error, even one that could be converted, such as `Int32` instead of `Int64`.

`map_batches(f; kwargs...)` returns a function of the expression, for use with `|>`.

- `elementwise`: `f` treats every row independently of the others, as `x -> 2x` does and `sum`
  doesn't. The streaming engine then calls `f` on batches of the column, several at once, and polars
  can move a filter ahead of `f`. If `f` isn't like that, the result is wrong without an error.
- `returns_scalar`: `f` returns a single value for its input. It is repeated where a value for each row
  is needed. In [`agg`](@ref), `f` is called once per group, and this makes the result a plain column
  instead of a column of lists. A vector counts as several values: to give one list per group, return
  `[v]` and pass `return_type = Vector{T}`.

Note: if you leave `return_type` out, polars finds it by calling `f` on made-up data first. Pass it if
`f` is slow, has side effects or can't handle any input.

Note: polars calls `f` on its own threads, several at once. Use a lock for anything that the calls
share, and return a new array each time.

Note: with several expressions, polars calls `f` for one group at a time in [`agg`](@ref). Combine them
into one with [`as_struct`](@ref), and it works on several groups at once.

Note: the column is named after the first expression, whatever the name of a `Series` that `f` returns.
Some columns have a type that no `return_type` stands for: a `Datetime` with a time zone or in
milliseconds, and a `Categorical`. To return one of those, leave `return_type` out.

Note: an error in `f` is raised as a [`PolarsError`](@ref) that contains its message. Ctrl-C takes
effect when the query ends.

```julia
df = DataFrame((; g = ["a", "a", "b"], x = [1, 2, 3]))
select(df, col("x") |> map_batches(s -> cumsum(collect(s)); return_type = Int64))
collect(agg(group_by(lazy(df), "g"), col("x") |> map_batches(s -> maximum(collect(s)); return_type = Int64, returns_scalar = true)))
```
"""
function map_batches(f, exprs::AbstractVector; kwargs...)
    isempty(exprs) && throw(ArgumentError("map_batches needs at least one expression"))
    return _map_columns(f, Expr[_as_expr(expr) for expr in exprs]; kwargs...)
end
map_batches(f, expr; kwargs...) = map_batches(f, [_as_expr(expr)]; kwargs...)
map_batches(f; kwargs...) = expr -> map_batches(f, expr; kwargs...)
map_batches(expr::ExprLike, f::Base.Callable; kwargs...) = map_batches(f, expr; kwargs...) # as in `expr.map_batches(f)`

export map_batches

"""
    _map_columns(f, exprs; expand, options...)

[`map_batches`](@ref). With `expand`, an expression that stands for several columns, such as `col("*")`,
gives `f` a `Series` for each of them, instead of one result for each of them.
"""
function _map_columns(
        f, exprs::Vector{Expr}; return_type::Union{Type, Nothing} = nothing,
        elementwise::Bool = false, returns_scalar::Bool = false, expand::Bool = false
    )
    # Not left to `ccall`, which would raise the error of an empty handle after `udf` is registered below.
    expr_ptrs = Ptr{polars_expr_t}[_handle_ptr(expr) for expr in exprs]
    # How Rust learns the dtype.
    empty_result = return_type === nothing ? nothing : _empty_series(return_type)

    # A column of `Millisecond`s is in microseconds, see `_wiretype`, also if `f` returns a `Series` in milliseconds.
    return_type !== nothing && nonmissingtype(return_type) === Dates.Millisecond && (f = _values_of_milliseconds ∘ f)

    udf = UDF(f)
    # Not in a `const`, which would keep the addresses of another process when precompiled.
    call = @cfunction(
        _call_udf, Ptr{polars_error_t},
        (Ptr{Cvoid}, Ptr{Ptr{polars_series_t}}, Csize_t, Ptr{Ptr{polars_series_t}})
    )
    release = @cfunction(_release_udf, Cvoid, (Ptr{Cvoid},))
    if ccall(:jl_generating_output, Cint, ()) == 1
        # Precompiling a package never ends once a thread that Julia didn't start has run Julia code and
        # lives on, as polars' threads do. With these, a query fails instead.
        call = release = C_NULL
    else
        @lock LIVE_UDFS_LOCK LIVE_UDFS[udf] = nothing
    end
    # From here on it is Rust that calls `release`, also if this fails.
    out = GC.@preserve exprs udf begin
        arguments = (
            expr_ptrs, length(expr_ptrs), call, release, pointer_from_objref(udf),
            something(empty_result, C_NULL), elementwise, returns_scalar,
        )
        expand ? polars_expr_map_columns(arguments..., true) : polars_expr_map_batches(arguments...)
    end
    return Expr(out)
end

_values_of_milliseconds(result) = result
_values_of_milliseconds(result::Series{<:Union{Missing, Dates.Millisecond}}) = collect(result)

"""
    fold(f, acc, exprs...; return_type=nothing, returns_scalar=false)::Polars.Expr

Accumulate over multiple columns horizontally / row wise: `f(f(acc, column1), column2)`, and so on.

`f` gets what has been accumulated so far and the next column as a [`Series`](@ref), and returns a `Series`,
an `AbstractVector` or a single value, which is what it gets with the next column.

- `acc`: what to start with, an expression or a value. A string is a value too, so write `col("x")` for a
  column. A value is a `Series` with only that one, so `f` has to broadcast: `.+`, not `+`.
- `exprs`: the columns to accumulate, as expressions or names, also as a single vector. An expression can
  stand for several columns, as `col("*")` does.
- `return_type`, `returns_scalar`: see [`map_batches`](@ref).

Note: the column is named after `acc`, which is `literal` for a value. Use [`alias`](@ref) to name it. Its
type is the one that `f` returns, and not that of `acc` as in Python.

Note: if `f` can be written with expressions, write `foldl((a, b) -> a + b * 2, [col("x"), col("y")])`
instead. It does the same without calling Julia functions for the values, so polars can optimize it. See
also [`sum_horizontal`](@ref), [`max_horizontal`](@ref) and [`all_horizontal`](@ref).

```julia
df = DataFrame((; a = [1, 2, 3], b = [10, 20, 30]))
select(df, fold((acc, x) -> acc .+ x, 0, col("*"); return_type = Int64) |> alias("sum"))
```
"""
function fold(f, acc, exprs...; return_type::Union{Type, Nothing} = nothing, returns_scalar::Bool = false)
    columns = _expr_vector(exprs)
    acc = convert(Expr, acc)
    isempty(columns) && return acc
    inputs = Expr[acc; columns]
    return _map_columns((acc, columns...) -> foldl(f, columns; init = acc), inputs; return_type, returns_scalar, expand = true)
end

export fold

"""
    map_elements(f, expr; return_type=nothing, skip_nulls=true)::Polars.Expr

Calls `f` on each value of `expr`, one at a time.

Each result is converted to `return_type`, a Julia type such as `Float64`. One that can't be, such as
`1.5` to `Int64`, is an error.

`map_elements(f; kwargs...)` returns a function of the expression, for use with `|>`.

- `skip_nulls`: give `missing` for a `missing` value, without calling `f`.

Note: if you leave `return_type` out, polars finds it by calling `f` on a made-up value first. Pass it if
`f` is slow, has side effects, can't handle any input, or doesn't always return the same type.

Note: polars calls `f` on its own threads, several at once. Use a lock for anything that the calls
share.

Note: an error in `f` is raised as a [`PolarsError`](@ref) that contains its message. Ctrl-C takes
effect when the query ends.

```julia
df = DataFrame((; name = ["ada", missing, "grace"]))
select(df, col("name") |> map_elements(uppercasefirst; return_type = String))
```
"""
function map_elements(f, expr; return_type::Union{Type, Nothing} = nothing, skip_nulls::Bool = true)
    on_batch(series) = _map_series(f, series, return_type, skip_nulls)
    return map_batches(on_batch, expr; return_type, elementwise = true)
end
map_elements(f, ::AbstractVector; kwargs...) = throw(
    ArgumentError(
        "`map_elements` takes a single expression. For several, pass `as_struct` of them, which gives " *
            "the function a `NamedTuple`, or use `map_batches`."
    )
)
map_elements(f; kwargs...) = expr -> map_elements(f, expr; kwargs...)
map_elements(expr::ExprLike, f::Base.Callable; kwargs...) = map_elements(f, expr; kwargs...) # as in `expr.map_elements(f)`

# As Julia values, a column of lists or strings can take many times the memory it does in polars.
const MAP_BLOCK = 16_384

"""
    _map_series(f, series, return_type, skip_nulls)

What `f` returns for each value of `series`, as a new vector. Only `MAP_BLOCK` values at a time exist as
Julia values.
"""
function _map_series(f, series, ::Type{T}, skip_nulls) where {T}
    results = Vector{Union{Missing, T}}(undef, length(series))
    for rows in _blocks(series)
        _map_values!(results, first(rows), f, collect(series[rows]), skip_nulls)
    end
    return results
end
function _map_series(f, series, ::Nothing, skip_nulls)
    # The element type would only be a guess, which can be `Any`. Nulls fit every type.
    isempty(series) && return Missing[]
    blocks = [_map_values(f, collect(series[rows]), skip_nulls) for rows in _blocks(series)]
    # The type of a block depends on what `f` returned there. This is the type of all results together.
    return allequal(eltype.(blocks)) ? reduce(vcat, blocks) : [value for block in blocks for value in block]
end

_blocks(series) = Iterators.partition(1:length(series), MAP_BLOCK)

# Function barriers: the type of `values` is only known at run time.
_map_values(f::F, values, skip_nulls) where {F} = [_map_value(f, value, skip_nulls) for value in values]
function _map_values!(results, first, f::F, values, skip_nulls) where {F}
    for (i, value) in enumerate(values)
        # The assignment is what converts to the type of the results.
        results[first + i - 1] = _map_value(f, value, skip_nulls)
    end
    return
end

function _map_value(f::F, value, skip_nulls) where {F}
    skip_nulls && ismissing(value) && return missing
    result = f(value)
    result === nothing && _returned_nothing()
    return result
end

export map_elements
