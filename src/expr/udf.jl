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
#
# Nothing needs to be done about garbage collection while the lock is held, though `LIVE_UDFS` allocates
# when it grows: Julia runs no finalizer on a thread that holds a lock, so none can ask for this one again,
# and a thread that waits for a `SpinLock` lets the others collect garbage meanwhile.
const LIVE_UDFS = IdDict{UDF, Nothing}()
const LIVE_UDFS_LOCK = Threads.SpinLock()

"""
    _call_udf(udf, inputs, n, out)

What Rust calls instead of the function itself: the `UdfCallback` of `c-polars/src/udf.rs`. An
exception must not leave it, since that would unwind through Rust.
"""
function _call_udf(
        udf::Ptr{Cvoid}, inputs::Ptr{Ptr{polars_series_t}}, n::Csize_t, out::Ptr{Ptr{polars_series_t}}
    )::Ptr{polars_error_t}
    return _returning_errors() do
        result = _call_julia(udf, _own_inputs(inputs, n)...)
        unsafe_store!(out, _result_ptr(result))
    end
end

"""The `FrameUdfCallback` of `c-polars/src/udf.rs`, for a function of a whole frame."""
function _call_frame_udf(
        udf::Ptr{Cvoid}, input::Ptr{polars_dataframe_t}, out::Ptr{Ptr{polars_dataframe_t}}
    )::Ptr{polars_error_t}
    return _returning_errors() do
        result = _call_julia(udf, DataFrame(input))
        result isa DataFrame || error("the function must return a DataFrame, got a $(typeof(result))")
        unsafe_store!(out, polars_dataframe_clone(result))
    end
end

function _call_julia(udf::Ptr{Cvoid}, arguments...)
    EXITING[] && error("Julia is exiting")
    return _nested() do
        # The latest version of the function, in case it was redefined.
        Base.invokelatest((unsafe_pointer_to_objref(udf)::UDF).f, arguments...)
    end
end

"""Calls `f()`, and returns the error that it throws as one for Rust, or null."""
function _returning_errors(f::F)::Ptr{polars_error_t} where {F}
    return try
        f()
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

"""
    _give_to_rust(start, f, callback)

`start(callback, release, user)`, which gives Rust these three pointers: `callback`, which calls `f` and is one of those below, what to
call when `f` isn't needed anymore, and the `UDF` of `f`.
"""
function _give_to_rust(start::F, @nospecialize(f), callback::Ptr{Cvoid}) where {F}
    udf = UDF(f)
    # Not in a `const`, which would keep the addresses of another process when precompiled.
    release = @cfunction(_release_udf, Cvoid, (Ptr{Cvoid},))
    if ccall(:jl_generating_output, Cint, ()) == 1
        # Precompiling a package never ends once a thread that Julia didn't start has run Julia code and
        # lives on, as polars' threads do. With these, a query fails instead.
        callback = release = C_NULL
    else
        @lock LIVE_UDFS_LOCK LIVE_UDFS[udf] = nothing
    end
    # From here on it is Rust that calls `release`, also if this fails.
    return GC.@preserve udf start(callback, release, pointer_from_objref(udf))
end
_series_callback() = @cfunction(
    _call_udf, Ptr{polars_error_t}, (Ptr{Cvoid}, Ptr{Ptr{polars_series_t}}, Csize_t, Ptr{Ptr{polars_series_t}})
)
_frame_callback() =
    @cfunction(_call_frame_udf, Ptr{polars_error_t}, (Ptr{Cvoid}, Ptr{polars_dataframe_t}, Ptr{Ptr{polars_dataframe_t}}))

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
    isconcretetype(T) && T <: PhysicalDType && return _copy_to_series(T, values)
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
    polars_series_new_primitive(_plain_value_type_code(T)::polars_value_type_t, values, valid, length(values))

"""
    map_batches(f, expr; return_type=nothing, elementwise=false, returns_scalar=false)::Polars.Expr
    map_batches(f, exprs::AbstractVector; kwargs...)::Polars.Expr

Apply a function/closure once the logical plan gets executed. `f` gets one [`Series`](@ref) for each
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
  `[v]` and pass `return_type = Vector{T}`. Only bytes, with `return_type = Vector{UInt8}`, are one value.

Note: if you leave `return_type` out, polars finds it by calling `f` on made-up data first. Pass it if
`f` is slow, has side effects or can't handle any input.

Note: `collect(series)` in `f` turns the column into a `Vector`, and doesn't run a query. It is required to change values in
place, as `sort!` does, and for functions that only take a `Vector`. Others, such as `cumsum`, take the `Series` as it is.

Note: polars calls `f` on its own threads, several at once. Use a lock for anything that the calls
share, and return a new array each time.

Note: with several expressions, polars calls `f` for one group at a time in [`agg`](@ref). Combine them
into one with [`as_struct`](@ref), and it works on several groups at once.

Note: the column is named after the first expression, whatever the name of a `Series` that `f` returns.
For a `Series` of dates with a time zone or another unit, `return_type` is a [`Polars.Datetime`](@ref). None stands for a
`Categorical`: to return one, leave it out.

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
        f, exprs::Vector{Expr}; return_type::Union{_DType, Nothing} = nothing,
        elementwise::Bool = false, returns_scalar::Bool = false, expand::Bool = false
    )
    # Not left to `ccall`, which would raise the error of an empty handle after `udf` is registered below.
    expr_ptrs = Ptr{polars_expr_t}[_handle_ptr(expr) for expr in exprs]
    # How Rust learns the dtype.
    empty_result = return_type === nothing ? nothing : _empty_series(return_type)
    return_type isa Datetime && (return_type = DateTime)

    returns_scalar && (f = _one_value ∘ f)
    return_type !== nothing && nonmissingtype(return_type) === Vector{UInt8} && returns_scalar && (f = _one_binary ∘ f)
    # A column of `Millisecond`s is in microseconds, see `_wiretype`, also if `f` returns a `Series` in milliseconds.
    return_type !== nothing && nonmissingtype(return_type) === Dates.Millisecond && (f = _values_of_milliseconds ∘ f)

    return _give_to_rust(f, _series_callback()) do call, release, user
        GC.@preserve exprs Expr(
            polars_expr_map_columns(
                expr_ptrs, length(expr_ptrs), call, release, user,
                something(empty_result, C_NULL), elementwise, returns_scalar, expand
            )
        )
    end
end

# Bytes are one value, and not a number for each of them.
_one_value(result) = result
_one_value(result::Base.CodeUnits{UInt8}) = [result]
_one_binary(result) = result
_one_binary(result::AbstractVector{UInt8}) = result isa Series ? result : [Vector{UInt8}(result)]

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
function fold(f, acc, exprs...; return_type::Union{_DType, Nothing} = nothing, returns_scalar::Bool = false)
    columns = _expr_vector(exprs)
    acc = convert(Expr, acc)
    isempty(columns) && return acc
    inputs = Expr[acc; columns]
    return _map_columns((acc, columns...) -> foldl(f, columns; init = acc), inputs; return_type, returns_scalar, expand = true)
end

export fold

"""
    Polars.reduce(f, exprs...; return_type=nothing, returns_scalar=false)::Polars.Expr

Accumulate over multiple columns horizontally / row wise, starting with the first one: `f(f(column1, column2), column3)`, and so
on. See [`fold`](@ref) for the arguments.

Note: `reduce` without `Polars.` is the function of Julia. `reduce((a, b) -> a + b * 2, [col("x"), col("y")])` makes an expression
of several, without calling Julia functions for the values.

```julia
df = DataFrame((; a = [1, 2, 3], b = [0, 1, 2]))
select(df, Polars.reduce((acc, x) -> acc .+ x, col("*")) |> alias("sum"))
```
"""
function reduce(f, exprs...; return_type::Union{_DType, Nothing} = nothing, returns_scalar::Bool = false)
    isempty(exprs) && throw(ArgumentError("reduce needs at least one column"))
    return _map_columns((columns...) -> foldl(f, columns), _expr_vector(exprs); return_type, returns_scalar, expand = true)
end

"""
    cum_fold(f, acc, exprs...; include_init::Bool=false, returns_scalar=false)::Polars.Expr

Cumulatively accumulate over multiple columns horizontally / row wise: what [`fold`](@ref) has after each column, as a
[Struct](@ref expr-struct) with a field for each of them. With `include_init`, `acc` comes first.

```julia
df = DataFrame((; a = [1, 2, 3], b = [3, 4, 5], c = [5, 6, 7]))
unnest(select(df, cum_fold((acc, x) -> acc .+ x, 1, col("*"))), "cum_fold")
```
"""
function cum_fold(f, acc, exprs...; include_init::Bool = false, returns_scalar::Bool = false)
    inputs = Expr[convert(Expr, acc); _expr_vector(exprs)]
    cumulated(acc, columns...) = _accumulated(f, acc, columns, include_init)
    return _map_columns(cumulated, inputs; returns_scalar, expand = true) |> alias("cum_fold")
end

"""
    cum_reduce(f, exprs...; returns_scalar=false)::Polars.Expr

Cumulatively accumulate over multiple columns horizontally / row wise, starting with the first one: what
[`Polars.reduce`](@ref) has after each column, as a [Struct](@ref expr-struct) with a field for each of them.

```julia
df = DataFrame((; a = [1, 2, 3], b = [3, 4, 5], c = [5, 6, 7]))
unnest(select(df, cum_reduce((acc, x) -> acc .+ x, col("*"))), "cum_reduce")
```
"""
function cum_reduce(f, exprs...; returns_scalar::Bool = false)
    isempty(exprs) && throw(ArgumentError("cum_reduce needs at least one column"))
    cumulated(first, columns...) = _accumulated(f, first, columns, true)
    return _map_columns(cumulated, _expr_vector(exprs); returns_scalar, expand = true) |> alias("cum_reduce")
end

"""A `Series` of structs with each step of `foldl(f, columns; init)`, named after the columns."""
function _accumulated(f, init::Series, columns, include_init::Bool)
    steps = Pair{String, Any}[]
    include_init && push!(steps, name(init) => init)
    acc = init
    for column in columns
        acc = f(acc, column)
        push!(steps, name(column) => acc)
    end
    return to_struct(DataFrame(steps...))
end

export cum_fold, cum_reduce

"""
    rolling_map(f, expr, window_size::Integer; weights=nothing, min_samples::Integer=window_size,
                center::Bool=false, return_type=nothing)::Polars.Expr

Compute a custom rolling window function. `f` gets the values of each window as a [`Series`](@ref) and returns a single value.
See [`rolling_mean`](@ref) for the meaning of `window_size`, `weights`, `min_samples`, and `center`.

`rolling_map(f, window_size; kwargs...)` returns a function of the expression, for use with `|>`.

- `return_type`: a Julia type such as `Float64`. If you leave it out, it is that of the values that `f` returns.

Note: this is slow, as `f` is called for each row. Use [`rolling_mean`](@ref), [`rolling_sum`](@ref) and the like where
they do the same, or `rolling_sum(expr, n) / ...` and other expressions of them. See also the notes of [`map_batches`](@ref).

```julia
with_columns(df, col("x") |> rolling_map(w -> maximum(w) - minimum(w), 3) |> alias("range"))
```
"""
function rolling_map(
        f, expr, window_size::Integer; weights::Union{Nothing, AbstractVector{<:Real}} = nothing,
        min_samples::Integer = window_size, center::Bool = false, return_type::Union{_DType, Nothing} = nothing
    )
    window_size > 0 || throw(ArgumentError("the size of the window has to be positive, got $window_size"))
    weights === nothing || length(weights) == window_size ||
        throw(ArgumentError("`weights` needs a number for each of the $window_size rows of the window, but has $(length(weights))"))
    on_column(series) = _rolling_map(f, series, window_size, weights, min_samples, center)
    return map_batches(on_column, expr; return_type)
end
rolling_map(f, window_size::Integer; options...) = expr -> rolling_map(f, expr, window_size; options...)
rolling_map(expr::ExprLike, f::Base.Callable, window_size::Integer; options...) = rolling_map(f, expr, window_size; options...)

function _rolling_map(f, series::Series, window_size, weights, min_samples, center)
    n = length(series)
    # How many rows of a window come after its own.
    after = center ? (window_size + 1) ÷ 2 - 1 : 0
    values = cumsum(Int[!ismissing(x) for x in series])
    weighted = weights === nothing ? nothing : collect(series)
    results = map(1:n) do row
        first_row, last_row = max(row + after - window_size + 1, 1), min(row + after, n)
        valid = values[last_row] - (first_row == 1 ? 0 : values[first_row - 1])
        valid < min_samples && return missing
        weighted === nothing && return f(series[first_row:last_row])
        # The first weights belong to rows before the first one.
        skipped = first_row - (row + after - window_size + 1)
        return f(Series(name(series), weighted[first_row:last_row] .* view(weights, (1:(last_row - first_row + 1)) .+ skipped)))
    end
    all(ismissing, results) || return results
    # So that the type is known also if no window has enough values, as when polars calls this on made-up data.
    T = typeof(f(weighted === nothing ? series : Series(name(series), weighted .* 1.0)))
    return Vector{Union{Missing, T}}(missing, n)
end

export rolling_map

"""
    inspect(expr::Polars.Expr, text="{}"; io::IO=stdout)::Polars.Expr
    inspect(lf::LazyFrame, text="{}"; io::IO=stdout)::LazyFrame

Print the value that this expression evaluates to and pass on the value, or the rows of a query at this point. `{}` in `text` stands
for the value.

Note: a query is optimized as without this, so that it can print fewer rows and columns, if the steps after it need no more.

`inspect(text="{}"; io)` returns a function of the expression or the query, for use with `|>`.

```julia
select(df, col("x") |> cum_sum |> inspect("the sums: {}") |> alias("y"))
```
"""
function inspect(expr::ExprLike, text::AbstractString = "{}"; io::IO = stdout)
    show_it(series) = (_print_value(io, text, series); series)
    return _give_to_rust(show_it, _series_callback()) do call, release, user
        Expr(polars_expr_inspect(expr, call, release, user))
    end
end
inspect(lf::LazyFrame, text::AbstractString = "{}"; io::IO = stdout) =
    map_batches(df -> (_print_value(io, text, df); df), lf; predicate_pushdown = true, projection_pushdown = true)
inspect(text::AbstractString = "{}"; options...) = x -> inspect(x, text; options...)

function _print_value(io::IO, text, value)
    shown = sprint(show, MIME("text/plain"), value; context = :limit => true)
    # At once, as several threads can do this.
    return print(io, replace(text, "{}" => shown) * "\n")
end

export inspect

"""
    map_name(f, expr)::Polars.Expr

Define an alias by mapping a function over the original root column name: `f` gets it as a `String` and returns the new one. This is
`name.map` of polars.

`map_name(f)` returns a function of the expression, for use with `|>`.

```julia
select(df, col("*") |> map_name(name -> replace(name, "_" => "-")))
```
"""
map_name(f, expr::ExprLike) = _map_name(f, expr, false)
map_name(f) = Base.Fix1(map_name, f)
map_name(expr::ExprLike, f::Base.Callable) = map_name(f, expr)

"""
    map_fields(f, expr)::Polars.Expr

Rename fields of a struct by mapping a function over the field name(s). See [`map_name`](@ref) for the arguments. This is
`name.map_fields` of polars.

```julia
select(df, col("person") |> map_fields(uppercase))
```
"""
map_fields(f, expr::ExprLike) = _map_name(f, expr, true)
map_fields(f) = Base.Fix1(map_fields, f)
map_fields(expr::ExprLike, f::Base.Callable) = map_fields(f, expr)

function _map_name(f, expr, fields::Bool)
    renamed(name) = Series("name", String[String(f(only(name)))])
    return _give_to_rust(renamed, _series_callback()) do call, release, user
        Expr(polars_expr_name_map(expr, fields, call, release, user))
    end
end

export map_name, map_fields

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
function map_elements(f, expr; return_type::Union{_DType, Nothing} = nothing, skip_nulls::Bool = true)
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
    results = Vector{_with_missings(T)}(undef, length(series))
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
    return allequal(eltype.(blocks)) ? Base.reduce(vcat, blocks) : [value for block in blocks for value in block]
end

_map_series(f, series, type::Datetime, skip_nulls) =
    _select_column(Series("x", _map_series(f, series, nothing, skip_nulls)), cast(nth(0), type))

"""`T`, in which every value can be missing, also those in a list or a field of a struct."""
function _with_missings(T::Type)
    T = nonmissingtype(T)
    T <: Vector && T !== Vector{UInt8} && isconcretetype(T) && (T = Vector{_with_missings(eltype(T))})
    T <: NamedTuple && isconcretetype(T) && (T = NamedTuple{fieldnames(T), Tuple{map(_with_missings, fieldtypes(T))...}})
    return Union{Missing, T}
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

"""
    map_batches(f, lf::LazyFrame; schema=nothing, validate_output_schema::Bool=true, predicate_pushdown::Bool=false,
                projection_pushdown::Bool=false, slice_pushdown::Bool=false)::LazyFrame

Apply a function/closure on the whole frame once the logical plan gets executed. `f` gets a [`DataFrame`](@ref) and returns
another one.

- `schema`: the names and types of the columns that `f` returns, as for [`DataFrame`](@ref): `["a" => Int64, "b" => String]`.
  Without it, they have to be the columns of `lf`.
- `validate_output_schema`: whether it is an error if `f` returns other columns than that.
- `predicate_pushdown`, `projection_pushdown`, `slice_pushdown`: whether polars may filter the rows, select the columns or take the
  first rows before it calls `f`. The result is only right if `f` doesn't need what these leave out.

Note: `f` gets all the rows at once, so they have to fit into memory. See also the notes of `map_batches(f, expr)`.

```julia
map_batches(lazy(df); schema = ["n" => Int64]) do df
    DataFrame((; n = [size(df, 1)]))
end
```
"""
function map_batches(
        f, lf::LazyFrame; schema = nothing, validate_output_schema::Bool = true, predicate_pushdown::Bool = false,
        projection_pushdown::Bool = false, slice_pushdown::Bool = false
    )
    schema = something(_schema_frame(schema, "schema"), C_NULL)
    return _give_to_rust(f, _frame_callback()) do call, release, user
        out = polars_lazy_frame_map_batches(
            lf, call, release, user, schema, validate_output_schema, predicate_pushdown, projection_pushdown, slice_pushdown
        )
        LazyFrame(out)
    end
end
map_batches(lf::LazyFrame, f::Base.Callable; options...) = map_batches(f, lf; options...)
