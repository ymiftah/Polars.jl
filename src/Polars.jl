module Polars

import Arrow, DataAPI, Durations, PrecompileTools, PrettyTables, Tables
using Arrow: ArrowTypes

const MaybeMissing{T} = Union{T, Missing}
const PhysicalDType = Union{
    Bool, Int8, Int16, Int32, Int64, UInt8,
    UInt16, UInt32, UInt64, Float32, Float64,
}
# Types the C API has no function to get a single value of, neither on its own nor as a field of a
# struct, so these are read in bulk instead: much slower for a single element, but the only way.
const BulkOnlyType = Union{Float16, Int128, UInt128}

const ColId = Union{AbstractString, Symbol}

nomissing(::Type{Missing}) = Missing # the Null dtype
nomissing(::Type{MaybeMissing{T}}) where {T} = T
nomissing(::Type{T}) where {T} = T

"""Where [`_write_callback`](@ref) writes to, and the exception that stopped it, if any."""
mutable struct _WriteTarget
    const io::IO
    exception::Any
end

"""Called by Rust with every chunk of bytes to write. `user` is the address of a `Ref{Any}` holding a
`_WriteTarget`. Must not throw, since that would unwind through Rust: -1 reports an error."""
function _write_callback(user::Ptr{Cvoid}, data::Ptr{Cchar}, len::Csize_t)
    target = unsafe_load(Ptr{Any}(user))::_WriteTarget
    target.exception === nothing || return Cssize_t(-1)
    return try
        Cssize_t(unsafe_write(target.io, data, len))
    catch e
        target.exception = e
        Cssize_t(-1)
    end
end

"""
    _write_through(f, io::IO)

Runs `err = f(user, callback)`, a ccall that writes to `io` through the C ABI's `IOCallback`, and
throws whatever went wrong: the exception that writing to `io` raised, if any, else `err`.
"""
function _write_through(f::F, io::IO) where {F}
    target = _WriteTarget(io, nothing)
    # The callback gets the address of a reference to `target`. The address of `target` itself
    # wouldn't do: the compiler may keep an object that it sees being created on the stack, without
    # the type tag by which the callback recognizes it.
    ref = Ref{Any}(target)
    err = GC.@preserve ref f(
        Ptr{Cvoid}(Base.unsafe_convert(Ptr{Any}, ref)),
        @cfunction(_write_callback, Cssize_t, (Ptr{Cvoid}, Ptr{Cchar}, Csize_t)),
    )
    if target.exception !== nothing
        err == C_NULL || polars_error_destroy(err)
        throw(target.exception)
    end
    polars_error(err)
    return nothing
end

"""Like [`_write_through`](@ref), returning the written bytes."""
function _written_bytes(f::F) where {F}
    io = IOBuffer()
    _write_through(f, io)
    return take!(io)
end

include("./api/API.jl")

using .API

using Dates
using Statistics

include("./handles.jl")

# How Julia values become the arguments of a C function: strings, lists of names, optional numbers and
# the `Symbol`s that stand for C enums.
include("./arguments.jl")

# The macros that generate wrappers. Included before anything that wraps a `polars_*` symbol, since
# Julia resolves a macro at parse time. See the file header for which shape each macro covers, and
# prefer extending one over writing a wrapper by hand.
include("./macros.jl")

# Arrow C Data Interface. Julia -> polars goes through Arrow.jl (`write.jl`). polars -> Julia is read
# directly (`read.jl`): it yields plain Julia values without going through Arrow.jl's own types.
include("./arrow/schema.jl")
include("./series.jl")
include("./arrow/write.jl")
include("./arrow/read.jl")
include("./value.jl")

"""
    version()::VersionNumber

Returns the rust Polars version with which the C-API was built.
"""
function version()
    out = Ref{Ptr{UInt8}}()
    len = polars_version(out)
    ver = unsafe_string(out[], len)
    return VersionNumber(ver)
end

"""
    PolarsError <: Exception

Raised when the underlying Rust polars library reports a failure -- an unexecutable query, a
malformed argument to a fallible operation (e.g. an invalid duration string), and the like.
`message` is polars' own (Rust-side) error text, unmodified.
"""
struct PolarsError <: Exception
    message::String
end

Base.showerror(io::IO, err::PolarsError) = print(io, "PolarsError: ", err.message)

# The generated bindings call this for every function that can fail (see `gen/generate.jl`).
function API.polars_error(err::Ptr{polars_error_t})
    err == C_NULL && return
    str = Ref{Ptr{UInt8}}()
    len = polars_error_message(err, str)
    message = unsafe_string(str[], len)
    polars_error_destroy(err)
    throw(PolarsError(message))
end

# `dataframe.jl`/`lazyframe.jl` must precede every other file below: they define `DataFrame`
# and `LazyFrame`, which appear as eager type annotations (`df::DataFrame`, `lf::LazyFrame`) in
# nearly every verb's method signature -- unlike a plain call inside a function body, a type
# annotation in a signature is resolved the moment that method is defined, not lazily.
include("./dataframe.jl")
include("./lazyframe.jl")

# `expr/*.jl` must precede `reshape.jl`: `pivot`'s `agg::Expr` keyword argument is itself an
# eager type annotation needing `Expr` already defined.
include("./expr/expr.jl")
include("./expr/ranges.jl")
include("./expr/statistics.jl")
include("./expr/list.jl")
include("./expr/string.jl")
include("./expr/datetime.jl")
include("./expr/udf.jl")

include("./group_by.jl")
include("./select.jl")
include("./verbs.jl")

include("./expr/struct.jl")

# `expr/selectors.jl` must follow `expr/expr.jl`: it adds an `_as_expr` method for the `Selector` type
# it defines, extending the function that `expr/expr.jl` first declares -- see that file's own header
# comment for why the method lives in a different file from `_as_expr`'s others.
include("./expr/selectors.jl")
include("./expr/meta.jl")

include("./join.jl")
include("./reshape.jl")
include("./sort.jl")
include("./describe.jl")
include("./io/overwrite.jl")
include("./io/partition.jl")
include("./io/cast_policy.jl")
include("./io/parquet.jl")
include("./io/csv.jl")
include("./io/ipc.jl")
include("./io/json.jl")

# `Expr` methods (both the `@wrap_simple_ops`-generated ones and the hand-written ones needing
# extra args the macro's plain shape can't express, e.g. `mean`/`median`/`std`/`var`/`quantile`)
# export themselves inline in src/expr/expr.jl, next to their definitions, rather than here --
# see that file for the full list. The `Lists`/`Strings`/`Dt`/`Structs` namespace submodules
# likewise export their own members from their own files, for qualified use (`Lists.get`, etc.).
export Series, DataFrame, PolarsError, PartitionByKey, CastPolicy,
    read_series, names, dtype, native_repr,
    select, with_columns, head, tail, collect_schema,
    read_parquet, write_parquet, scan_parquet,
    read_csv, write_csv, scan_csv, sink_parquet,
    read_ipc, write_ipc, scan_ipc, sink_csv, sink_ipc,
    read_json, write_json, read_ndjson, write_ndjson, scan_ndjson, sink_ndjson,
    lazy, group_by, group_by_dynamic, rolling, agg, partition_by, concat,
    innerjoin, leftjoin, rightjoin, outerjoin, semijoin, antijoin, crossjoin, join_asof,
    drop, rename, drop_nulls, with_row_index, explode, unpivot, unnest, nth,
    describe, pivot, upsample, hstack, vstack, transpose, get_column

# Exit hooks run in reverse order. Registered here, this one comes after those of whoever uses Polars, which
# can still run queries.
__init__() = atexit(_wait_for_queries_at_exit)

# Precompilation to reduce TTFX.
PrecompileTools.@compile_workload begin
    df = DataFrame(
        (;
            a = [1, 2, 3], b = ["x", "y", "z"], c = [1.5, missing, 2.5], d = [true, false, true],
            t = [Dates.DateTime(2024), missing, Dates.DateTime(2025)], l = [[1], [2, 3], Int[]],
        )
    )
    lf = lazy(df)
    lf = select(lf, col("a"), col("b"))
    lf = filter(lf, col("a") > 1)
    out = collect(lf)
    collect(out["a"])
    collect(out["b"])
end

end # module Polars
