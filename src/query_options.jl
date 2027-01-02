# Which optimizations polars makes, and how long the steps of a query take.

# In the order of the bits of `polars_lazy_frame_set_optimizations`.
const _OPTIMIZATIONS = (
    :predicate_pushdown, :projection_pushdown, :simplify_expression, :slice_pushdown, :comm_subplan_elim, :comm_subexpr_elim,
    :cluster_with_columns, :check_order_observe, :fast_projection, :sort_collapse, :pre_partition_hive,
)

"""
    QueryOptFlags(; predicate_pushdown=true, projection_pushdown=true, ...)
    QueryOptFlags(default::Bool; ...)

The set of the optimizations considered during query optimization, for the option `optimizations` of [`collect`](@ref),
[`explain`](@ref), [`collect_batches`](@ref) and others. All are on, unless you turn them off. `QueryOptFlags(false)` has none, apart
from those that you turn on.

- `predicate_pushdown`: apply predicates/filters as early as possible.
- `projection_pushdown`: only read columns that are used later in the query.
- `simplify_expression`: run many expression optimization rules until fixed point.
- `slice_pushdown`: pushdown slices/limits.
- `comm_subplan_elim`: elide duplicate plans and caches their outputs.
- `comm_subexpr_elim`: elide duplicate expressions and caches their outputs.
- `cluster_with_columns`: cluster sequential `with_columns` calls to independent calls.
- `check_order_observe`: do not maintain order if the order would not be observed.
- `fast_projection`: replace simple projections with a faster inlined projection that skips the expression engine.
- `sort_collapse`: collapse several sorts after each other into one.
- `pre_partition_hive`: use the directories of a partitioned dataset to group its rows.

```julia
explain(lf; optimizations = QueryOptFlags(; predicate_pushdown = false))
```
"""
struct QueryOptFlags
    on::UInt32

    function QueryOptFlags(default::Bool = true; options...)
        unknown = setdiff(keys(options), _OPTIMIZATIONS)
        isempty(unknown) || throw(ArgumentError("unknown optimization `$(first(unknown))`. There are $(join(_OPTIMIZATIONS, ", ", " and "))"))
        on = UInt32(0)
        for (i, name) in enumerate(_OPTIMIZATIONS)
            on |= UInt32(get(options, name, default)::Bool) << (i - 1)
        end
        return new(on)
    end
end

Base.propertynames(::QueryOptFlags) = _OPTIMIZATIONS
function Base.getproperty(flags::QueryOptFlags, name::Symbol)
    i = findfirst(==(name), _OPTIMIZATIONS)
    return i === nothing ? getfield(flags, name) : getfield(flags, :on) >> (i - 1) & 1 == 1
end
Base.show(io::IO, flags::QueryOptFlags) =
    print(io, "QueryOptFlags(; ", join(("$name = $(getproperty(flags, name))" for name in _OPTIMIZATIONS), ", "), ")")

"""`lf` with these optimizations, for the option `optimizations` of a function that runs it."""
_optimized(lf::LazyFrame, ::Nothing) = lf
_optimized(lf::LazyFrame, flags::QueryOptFlags) = _apply(API.polars_lazy_frame_set_optimizations, lf, getfield(flags, :on))
_optimized(lf::LazyFrame, x) = throw(ArgumentError("`optimizations` is a `QueryOptFlags`, such as `QueryOptFlags(; predicate_pushdown = false)`, not $(repr(x))"))

"""
    explain_all(lazy_frames::AbstractVector{LazyFrame}; optimizations=nothing)::String

Explain multiple `LazyFrame`s as if passed to [`collect_all`](@ref). Common Subplan Elimination is applied on the combined plan, meaning
that diverging queries will run only once. `optimizations` are those of [`explain`](@ref).
"""
function explain_all(lazy_frames::AbstractVector; optimizations::Union{Nothing, QueryOptFlags} = nothing)
    frames = _lazy_frames("explain_all", lazy_frames, optimizations)
    return String(_written_bytes((user, callback) -> API.polars_lazy_frame_explain_all(frames, length(frames), user, callback)))
end

"""
    profile(lf::LazyFrame; optimizations=nothing)::Tuple{DataFrame, DataFrame}

Run a `LazyFrame` and get its result and how long each step took: a [`DataFrame`](@ref) with the `node`s of the plan, and their `start` and
`end` in microseconds since the query began.

`optimizations` are those of [`explain`](@ref).

Note: this uses the in-memory engine. The streaming engine runs the steps at the same time, so there are no such times.

```julia
df, times = profile(group_by(scan_parquet("sales.parquet"), "store") |> agg(col("amount") |> sum))
```
"""
function profile(lf::LazyFrame; optimizations::Union{Nothing, QueryOptFlags} = nothing)
    lf = _optimized(lf, optimizations)
    array = _can_wait_as_task() ? _wait_for_result(
            (args...) -> API.polars_lazy_frame_profile_async(lf, args...), array -> _take_frames(array, 2), Ptr{Ptr{polars_dataframe_t}}
        ) : polars_lazy_frame_profile(lf)
    result, times = _take_frames(array, 2)
    _collect_garbage_if_memory_grew()
    return result, times
end

"""
    set_random_seed(seed::Integer)

Set the global random seed for Polars. This random seed is used to determine things such as shuffle ordering, for the functions that get no
`seed`.

Note: `Random.seed!` is for the random numbers of Julia, and doesn't change those of polars.
"""
set_random_seed(seed::Integer) = polars_error(API.polars_set_random_seed(seed))

"""
    thread_pool_size()::Int

Return the number of threads in the Polars thread pool. It is that of the processors, unless the environment variable `POLARS_MAX_THREADS`
has another number when Polars.jl is loaded. The option `-t` of Julia is for the threads of Julia only.
"""
thread_pool_size() = Int(API.polars_thread_pool_size())

export QueryOptFlags, explain_all, profile, set_random_seed, thread_pool_size
