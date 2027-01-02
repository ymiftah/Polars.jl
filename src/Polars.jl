module Polars

import Arrow, DataAPI, DataDecimals, Durations, LinearAlgebra, PrecompileTools, PrettyTables, Tables
using Arrow: ArrowTypes
using DataDecimals: Decimal

const MaybeMissing{T} = Union{T, Missing}
# The types that polars and Julia store in the same way, and `polars_series_new_primitive` takes.
const PhysicalDType = Union{
    Bool, Int8, Int16, Int32, Int64, UInt8,
    UInt16, UInt32, UInt64, Float32, Float64,
}

const ColId = Union{AbstractString, Symbol}

"""`T` without `Missing`, unless that is all there is, as for the Null dtype."""
nomissing(::Type{T}) where {T} = T === Missing ? Missing : nonmissingtype(T)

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

# Functions that other packages have too, for their own types. We add methods to theirs, so that a name is
# the same function wherever it comes from, and `using Polars, DataFrames` or `using Polars, Random` leaves
# no name undefined for being exported twice.
import DataAPI: innerjoin, leftjoin, rightjoin, outerjoin, semijoin, antijoin, crossjoin, describe
import LinearAlgebra: dot
import Random: randperm, shuffle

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
`message` is polars' own error text, in which the functions and options have their names in Julia.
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
    throw(PolarsError(_in_julia(message)))
end

# Options and functions that the messages of polars recommend under the name that they have in Python.
const _NAMES_IN_JULIA = (
    "cast_options=pl.ScanCastOptions(datetime_cast='millisecond-upcast')" => "`cast_policy = CastPolicy(datetime_milliseconds_upcast = true)` to `scan_parquet`",
    "cast_options=pl.ScanCastOptions(datetime_cast='microsecond-upcast')" => "`cast_policy = CastPolicy(datetime_microseconds_upcast = true)` to `scan_parquet`",
    "cast_options=pl.ScanCastOptions(datetime_cast='microsecond-downcast')" => "`cast_policy = CastPolicy(datetime_microseconds_downcast = true)` to `scan_parquet`",
    "cast_options=pl.ScanCastOptions(datetime_cast='nanosecond-downcast')" => "`cast_policy = CastPolicy(datetime_nanoseconds_downcast = true)` to `scan_parquet`",
    "cast_options=pl.ScanCastOptions(datetime_cast='convert-timezone')" => "`cast_policy = CastPolicy(datetime_convert_timezone = true)` to `scan_parquet`",
    "cast_options=pl.ScanCastOptions(integer_cast='allow-float')" => "`cast_policy = CastPolicy(integer_to_float_cast = true)` to `scan_parquet`",
    "extra_columns='ignore'" => "extra_columns = :ignore", "missing_columns='insert'" => "missing_columns = :insert",
    "cast_options=pl.ScanCastOptions(integer_cast='upcast')" => "`cast_policy = CastPolicy(integer_upcast = true)` to `scan_parquet`",
    "cast_options=pl.ScanCastOptions(float_cast='downcast')" => "`cast_policy = CastPolicy(float_downcast = true)` to `scan_parquet`",
    "cast_options=pl.ScanCastOptions(float_cast='upcast')" => "`cast_policy = CastPolicy(float_upcast = true)` to `scan_parquet`",
    "cast_options=pl.ScanCastOptions(categorical_to_string='allow')" => "`cast_policy = CastPolicy(categorical_to_string = true)` to `scan_parquet`",
    "cast_options=pl.ScanCastOptions(missing_struct_fields='insert')" => "`cast_policy = CastPolicy(missing_struct_fields_raise = false)` to `scan_parquet`",
    "with different heights in 'strict' mode" => "with different heights: write `how = :horizontal_extend` to fill the shorter ones with nulls",
    "strict=False" => "strict = false", "use_statistics=False" => "use_statistics = false", "pl.Expr.cast()" => "`cast`",
    "Use pl.list(expr)" => "Use concat_list(expr)", "`.cast(Enum([...])`" => "`cast_enum([...])`", "`.cast(Categorical`" => "`cast_categorical()`",
    "`.cast(" => "`cast(", "`.cat.to(Enum([...]))`" => "`Categoricals.to([...])`", "`.cat.to(Categorical)`" => "`Categoricals.to()`", "`.cat." => "`Categoricals.", "`Expr.map." => "`Maps.",
    "`str." => "`Strings.", "`dt." => "`Dt.", "`list." => "`Lists.", "`arr." => "`Arrays.", "`map." => "`Maps.",
)
_in_julia(message::String) = replace(message, _NAMES_IN_JULIA...)

# `dataframe.jl`/`lazyframe.jl` must precede every other file below: they define `DataFrame`
# and `LazyFrame`, which appear as eager type annotations (`df::DataFrame`, `lf::LazyFrame`) in
# nearly every verb's method signature -- unlike a plain call inside a function body, a type
# annotation in a signature is resolved the moment that method is defined, not lazily.
include("./dataframe.jl")
include("./lazyframe.jl")

# `expr/*.jl` must precede `reshape.jl`: `pivot`'s `agg::Expr` keyword argument is itself an
# eager type annotation needing `Expr` already defined.
include("./expr/expr.jl")
include("./expr/operators.jl")
include("./expr/cast.jl")
include("./expr/functions.jl")
include("./expr/ranges.jl")
include("./expr/statistics.jl")
include("./expr/rolling.jl")
include("./expr/list.jl")
include("./expr/array.jl")
include("./expr/categorical.jl")
include("./expr/string.jl")
include("./expr/datetime.jl")
include("./expr/udf.jl")

include("./query_options.jl")
include("./batches.jl")
include("./group_by.jl")
include("./select.jl")
include("./verbs.jl")

include("./expr/struct.jl")
include("./expr/binary.jl")
include("./expr/map.jl")

include("./expr/selectors.jl")
include("./expr/meta.jl")
include("./indexing.jl")

include("./join.jl")
include("./reshape.jl")
include("./sort.jl")
include("./describe.jl")
include("./series_functions.jl")
include("./frame_functions.jl")
include("./io/overwrite.jl")
include("./io/common.jl")
include("./io/partition.jl")
include("./io/cast_policy.jl")
include("./io/parquet.jl")
include("./io/encoding.jl")
include("./io/csv.jl")
include("./io/ipc.jl")
include("./io/json.jl")
include("./io/lines.jl")

# Most functions are exported next to their definitions.
export Series, DataFrame, PolarsError, PartitionByKey, CastPolicy,
    read_series, names, dtype, native_repr,
    select, with_columns, head, tail, collect_schema,
    read_parquet, write_parquet, scan_parquet,
    read_csv, write_csv, scan_csv, sink_parquet,
    read_ipc, write_ipc, scan_ipc, sink_csv, sink_ipc,
    read_json, write_json, read_ndjson, write_ndjson, scan_ndjson, sink_ndjson,
    lazy, group_by, group_by_dynamic, rolling, agg, partition_by, concat,
    innerjoin, leftjoin, rightjoin, outerjoin, semijoin, antijoin, crossjoin, join_asof, join_where, update,
    merge_sorted, map_groups,
    drop, rename, drop_nulls, with_row_index, explode, unpivot, unnest, nth,
    describe, pivot, upsample, hstack, vstack, transpose, get_column

include("./hints.jl")

# Exit hooks run in reverse order. Registered here, this one comes after those of whoever uses Polars, which
# can still run queries.
function __init__()
    atexit(_wait_for_queries_at_exit)
    Base.Experimental.register_error_hint(_method_hint, MethodError)
    return nothing
end

# Precompilation to reduce TTFX.
include("./workload.jl")
PrecompileTools.@compile_workload begin
    try
        _workload()
    catch e
        # Such as without a writable temporary directory. That is no reason not to load.
        @warn "Polars.jl could not be precompiled in full, so the first calls will be slower." exception = e
    end
end
# What the workload has no part of: a terminal, and the end of the process.
precompile(show, (IOContext{Base.TTY}, MIME"text/plain", DataFrame))
precompile(_wait_for_queries_at_exit, (Int32,))

end # module Polars
