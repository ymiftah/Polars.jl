# Julia functions inside a query: `map_batches`.
#
# SCAFFOLD: the signatures, the docstring and the tests (test/expr/udf.jl) are in place. The bodies
# marked `TODO` are not written yet.
#
# polars calls the function from its own threads, several at once, while `collect` waits. If `collect`
# waited inside a plain call into Rust, a function that prints, sleeps or takes a contended lock could
# hang: only Julia's main thread runs its event loop. So while any such function is alive, `collect`
# runs the query on a thread of Rust's and waits for it as a Julia task (`_collect_waiting`).

"""A function that polars may call. Its address is what Rust gets, so it must not move or be freed."""
mutable struct UDF
    const f::Any
end

# Keeps every function alive that an expression or a query plan still refers to. Rust says when the
# last of them is gone, from any thread and also from inside a finalizer, so this must not be a lock
# that waits by switching tasks.
const LIVE_UDFS = IdDict{UDF, Nothing}()
const LIVE_UDFS_LOCK = Threads.SpinLock()

"""
    _must_wait_as_task()

Whether `collect` has to keep Julia's event loop running because the query may call a Julia function.
Not on one of polars' own threads, where a function is running a query of its own: waiting as a task
there can hang, and the event loop runs elsewhere.
"""
function _must_wait_as_task()
    Threads.threadpool() === :foreign && return false
    return @lock LIVE_UDFS_LOCK !isempty(LIVE_UDFS)
end

"""
    _collect_waiting(lf, engine, out)

Runs the query on a thread of Rust's, and lets other Julia tasks run until it is done.
"""
function _collect_waiting(lf::LazyFrame, engine::API.polars_engine_t, out::Ref{Ptr{polars_dataframe_t}})
    # TODO: `polars_lazy_frame_collect_async`, with `uv_async_send` and a `Base.AsyncCondition`.
    # - Never stop waiting early: Rust writes to `out` when the query ends. After an
    #   `InterruptException`, wait for that, free the result, then rethrow.
    # - Count the running queries and wait for them in an `atexit` hook. Leaving while a function runs
    #   crashes Julia at exit. Later calls of a function should fail at once, to keep `exit()` quick.
    return error("collecting a query that calls a Julia function is not implemented yet")
end

# TODO: the callback for `API.polars_expr_map_batches`.
# - One `@cfunction` for all functions, made at run time: a pointer in a `const` would not survive
#   precompilation.
# - Catch everything, `InterruptException` included, and return it through `API.polars_error_new`.
# - Return numbers and Booleans through `API.polars_series_new_primitive`, which copies them, and
#   everything else through `Series(name, values)`. That one can share the memory of a `Vector`, so a
#   function that reuses its output buffer would change earlier results.
# - A `Vector{Missing}` also matches `Vector{Union{Missing, T}} where T`: give it its own method.

"""
    map_batches(f, expr; return_type=nothing, elementwise=false, returns_scalar=false)::Polars.Expr
    map_batches(f, exprs::AbstractVector; kwargs...)::Polars.Expr

Apply a function/closure once the logical plan get executed. `f` gets one [`Series`](@ref) for each
expression, and returns a `Series`, an `AbstractVector` or a single value.

It is the responsibility of the caller that the schema is correct by giving the correct
`return_type`, a Julia type such as `Float64`. A result of another type is an
error, even one that could be converted, such as `Int32` instead of `Int64`.

`map_batches(f; kwargs...)` returns a function of the expression, for use with `|>`.

- `elementwise`: `f` treats every row independently of the others, as `multiply * 2` does and `sum`
  doesn't. The streaming engine then calls `f` on batches of the column, several at once, and polars
  can move a filter ahead of `f`.
- `returns_scalar`: `f` returns a single value for its input. In [`agg`](@ref), `f` is called once per
  group, and this makes the result a plain column instead of a column of lists.

Note: if you leave `return_type` out, polars finds it by calling `f` on made-up data whenever it needs
the schema. Pass it if `f` is slow, has side effects or can't handle any input.

Note: polars calls `f` on its own threads, several at once. Use a lock for anything that the calls
share, and return a new array each time.

Note: an error in `f` is raised as a [`PolarsError`](@ref) that contains its message.

```julia
df = DataFrame((; g = ["a", "a", "b"], x = [1, 2, 3]))
select(df, map_batches(s -> cumsum(collect(s)), col("x"); return_type = Int64))
collect(agg(group_by(lazy(df), "g"), map_batches(s -> maximum(collect(s)), col("x"); return_type = Int64, returns_scalar = true)))
```
"""
function map_batches(
        f, exprs::AbstractVector; return_type::Union{Type, Nothing} = nothing,
        elementwise::Bool = false, returns_scalar::Bool = false
    )
    isempty(exprs) && throw(ArgumentError("map_batches needs at least one expression"))
    # TODO: add a `UDF` to `LIVE_UDFS`, then call `API.polars_expr_map_batches`. A zero-length
    # `Series` with elements of type `Union{Missing, return_type}` carries the dtype to Rust.
    return error("map_batches is not implemented yet")
end
map_batches(f, expr; kwargs...) = map_batches(f, [_as_expr(expr)]; kwargs...)
map_batches(f; kwargs...) = expr -> map_batches(f, expr; kwargs...)

export map_batches

"""
    map_elements(f, expr; return_type=nothing, skip_nulls=true)::Polars.Expr

Calls `f` on each value of `expr`, one at a time.

It is the responsibility of the caller that the schema is correct by giving the correct
`return_type`, a Julia type such as `Float64`.

`map_elements(f; kwargs...)` returns a function of the expression, for use with `|>`.

- `skip_nulls`: give `missing` for a `missing` value, without calling `f`.

What [`map_batches`](@ref) says about leaving out `return_type`, about threads and about errors
applies here too.

```julia
df = DataFrame((; name = ["ada", missing, "grace"]))
select(df, map_elements(uppercasefirst, col("name"); return_type = String))
```
"""
function map_elements(f, expr; return_type::Union{Type, Nothing} = nothing, skip_nulls::Bool = true)
    # TODO: `map_batches` with `elementwise = true` and a function that maps `f` over the values.
    # - Give the result the element type `Union{Missing, return_type}`. What `map` infers is not
    #   enough for an empty or all-missing column.
    # - That vector is always a new one, so it could skip the copy that `map_batches` makes.
    return error("map_elements is not implemented yet")
end
map_elements(f; kwargs...) = expr -> map_elements(f, expr; kwargs...)

export map_elements
