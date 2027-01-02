# How Julia values become the arguments of a C function.
#
# `ccall` converts every argument with `Base.cconvert` and keeps the result alive until the call has
# returned. So most values are passed as they are: a handle (`Expr`, `DataFrame`, ...), a `Vector` of
# handles, strings or numbers, any number, and a `Symbol` for a C enum (see below). None of them needs a
# `GC.@preserve`, and none a conversion such as `UInt8(ddof)`, which `ccall` makes and checks itself.
#
# What takes more than one C argument, or may be `nothing`, goes through one of these:
#
# | Julia value                         | write          | C arguments                   |
# |:------------------------------------|:---------------|:------------------------------|
# | a string, or `nothing`              | `_str(x)...`   | pointer, length               |
# | a vector of column names            | `_names(x)...` | pointers, lengths, their number |
# | a length of time                    | `_str(_duration_string(x))...` | pointer, length of `"2d"` |
# | a number or a Bool, or `nothing`    | `Nullable(x)`  | pointer to it                 |
# | a handle, or `nothing`              | `something(x, C_NULL)` | the handle            |
# | a path, or a file in memory         | `_source(x)...` | pointer, length of the path; pointer, length of the bytes |
#
# Only a pointer that is made by hand (`pointer`, `unsafe_convert`, `pointer_from_objref`) still has to be
# under `GC.@preserve` until the call has returned.

"""
    _str(s::Union{Nothing, AbstractString}) -> (string, length in bytes)

The two C arguments of a string. `nothing` is a null pointer, and an empty string a value like any other.
"""
_str(::Nothing) = (Ptr{UInt8}(C_NULL), 0)
_str(s::String) = (s, ncodeunits(s)) # not `length`, which counts characters
_str(s::AbstractString) = _str(String(s)) # whose length can be another one, if it isn't in UTF-8

"""
`path` with the home directory in the place of a `~` at its start, which `expanduser` leaves on Windows. For
`file:///C:/dir` there, polars would look for `/C:/dir`.
"""
function _path(path::AbstractString)
    home = path == "~" || startswith(path, "~/") || (Sys.iswindows() && startswith(path, "~\\"))
    home && return homedir() * chop(path; head = 1, tail = 0)
    return Sys.iswindows() ? replace(path, r"^file:///(?=[A-Za-z]:)" => "") : String(path)
end

_only_char(c::AbstractChar) = c
_only_char(s::AbstractString) = length(s) == 1 ? only(s) : throw(ArgumentError("expected a single character, got $(repr(s))"))

"""What a file can be read from instead of a path: its bytes, or an `IO` that gives them."""
const InMemory = Union{IO, AbstractVector{UInt8}}

_bytes(io::IO) = read(io)
_bytes(bytes::Vector{UInt8}) = bytes
_bytes(bytes::AbstractVector{UInt8}) = Vector{UInt8}(bytes)

"""
    _source(source) -> (path, its length in bytes, bytes, their number)

The four C arguments of a file to read: a path, with a null pointer for the bytes, or the bytes of a file
in memory, with a null pointer for the path. An `IO` is read to its end.
"""
_source(path) = (_str(_path(path))..., Ptr{UInt8}(C_NULL), 0)
_source(source::InMemory) = (bytes = _bytes(source); (Ptr{UInt8}(C_NULL), 0, bytes, length(bytes)))

const PathList = AbstractVector{<:AbstractString}

"""
    _sources(source) -> (paths, lengths in bytes, number of paths, bytes, their number)

The five C arguments of what can also be several files: paths, with a null pointer for the bytes, or the
bytes of a single file in memory, with a null pointer for the paths.
"""
_sources(paths::PathList) = (_names(map(_path, paths))..., Ptr{UInt8}(C_NULL), 0)
_sources(path::AbstractString) = _sources([path])
_sources(source::InMemory) = (bytes = _bytes(source); (C_NULL, C_NULL, 0, bytes, length(bytes)))

"""
    _check_source(source, storage_options; several = true)

Fails for what can't be meant: `storage_options` for a file in memory, and text or `nothing` in the place
of a path. `several` is whether a list of paths is possible.
"""
function _check_source(source, storage_options; several::Bool = true)
    if source isa AbstractVector && !(source isa InMemory) && several
        isempty(source) && throw(ArgumentError("expected at least one path, not an empty list"))
        foreach(path -> _check_source(path, storage_options), source)
        return nothing
    end
    source isa Union{InMemory, AbstractString} || throw(
        ArgumentError(
            "expected the path of a file, $(several ? "a list of paths, " : "")or its contents as an `IO` or a `Vector{UInt8}`, not a value of type " *
                "`$(typeof(source))`"
        )
    )
    source isa InMemory && storage_options !== nothing &&
        throw(ArgumentError("storage_options are for a path, not for a file in memory"))
    source isa AbstractString && occursin('\n', source) && throw(
        ArgumentError(
            "a string is the path of a file, and this one has several lines. " *
                "To read the text itself, pass `IOBuffer(text)` or `codeunits(text)`"
        )
    )
    return nothing
end

"""
    _names(columns) -> (names, lengths in bytes, number of names)

The three C arguments of a list of column names.
"""
function _names(columns::AbstractVector{<:ColId})
    names = String[String(column) for column in columns]
    return names, Csize_t[ncodeunits(name) for name in names], length(names)
end

"""What a length of time can be given as: `Dates.Day(2)`, or `"2d"`, which is what polars parses."""
const DurationLike = Union{AbstractString, Dates.Period, Dates.CompoundPeriod}

"""
    _duration_string(x::DurationLike)::String

The string for a length of time that polars parses, such as `"2d"` for `Dates.Day(2)`.
"""
_duration_string(x::AbstractString) = String(x)
_duration_string(x::Dates.Period) = string(Dates.value(x), _duration_unit(x))
function _duration_string(x::Dates.CompoundPeriod)
    isempty(x.periods) && return "0ns"
    # A minus sign applies to the whole string.
    allequal(signbit(Dates.value(p)) for p in x.periods) ||
        return _duration_string(_total(x, "can't be a single length of time, as it has parts of both signs"))
    sign = Dates.value(first(x.periods)) < 0 ? "-" : ""
    return sign * join(string(abs(Dates.value(p)), _duration_unit(p)) for p in x.periods)
end
_duration_string(x) = throw(
    ArgumentError(
        "expected a length of time, such as `Day(2)` or \"2d\", or \"2i\" for an integer column, got $(repr(x))"
    )
)

_duration_unit(::Dates.Year) = "y"
_duration_unit(::Dates.Quarter) = "q"
_duration_unit(::Dates.Month) = "mo"
_duration_unit(::Dates.Week) = "w"
_duration_unit(::Dates.Day) = "d"
_duration_unit(::Dates.Hour) = "h"
_duration_unit(::Dates.Minute) = "m"
_duration_unit(::Dates.Second) = "s"
_duration_unit(::Dates.Millisecond) = "ms"
_duration_unit(::Dates.Microsecond) = "us"
_duration_unit(::Dates.Nanosecond) = "ns"

"""The length of `x` as one number, or an error with `problem` if it has months, which differ in length."""
function _total(x::Dates.CompoundPeriod, problem)
    all(p -> p isa Dates.FixedPeriod, x.periods) || throw(ArgumentError("`$x` $problem"))
    return sum(p -> Dates.Nanosecond(p), x.periods; init = Dates.Nanosecond(0))
end

"""
    Nullable(value)

An argument for a C parameter that is a pointer to a number or a `Bool`: a null pointer for `nothing`. The
type of the number is that of the parameter.
"""
struct Nullable{V}
    value::V
end
Base.cconvert(::Type{Ptr{T}}, ::Nullable{Nothing}) where {T} = Ptr{T}(C_NULL)
Base.cconvert(::Type{Ptr{T}}, x::Nullable) where {T} = Ref{T}(x.value)

"""An option that is one of several names, such as `:left`, or `"left"` as in Python."""
const OptionName = Union{Symbol, AbstractString}

"""A single character, or a string of one, as in Python."""
const CharLike = Union{AbstractChar, AbstractString}

"""
    _enum_lookup(sym::Symbol, label::AbstractString, mapping::Pair{Symbol}...)

The value that `mapping` has for `sym`. Throws an error that names `label` and lists the valid keys if
there is none.
"""
function _enum_lookup(sym::Symbol, label::AbstractString, mapping::Pair{Symbol}...)
    for (key, value) in mapping
        sym === key && return value
    end
    valid = join((string(':', key) for (key, _) in mapping), ", ")
    error("unknown $label $sym, expected one of ($valid)")
end

"""The engine that `:default` stands for: the one that [`set_engine_affinity`](@ref) chose."""
function _default_engine()
    engine = get(ENV, "POLARS_ENGINE_AFFINITY", "")
    return isempty(engine) ? :default : Symbol(engine)
end
_our_engine(engine::Symbol) = _our_name(engine, :auto => :default, Symbol("in-memory") => :in_memory)

"""`sym`, or the name that we have for it if it is one of those that differ in Python."""
function _our_name(sym::Symbol, names::Pair{Symbol, Symbol}...)
    for (python, ours) in names
        python === sym && return ours
    end
    return sym
end

# The `Symbol`s that stand for the values of a C enum. With these methods, a `Symbol` or a string can be passed to
# any binding that takes the enum.
for name in names(API; all = true)
    T = isdefined(API, name) ? getglobal(API, name) : nothing
    T isa Type && T <: API.CEnum.Cenum && @eval Base.cconvert(::Type{$T}, name::AbstractString) = Base.cconvert($T, Symbol(name))
end
Base.cconvert(::Type{polars_asof_strategy_t}, strategy::Symbol) = _enum_lookup(
    strategy, "asof strategy",
    :backward => API.PolarsAsofStrategyBackward,
    :forward => API.PolarsAsofStrategyForward,
    :nearest => API.PolarsAsofStrategyNearest,
)
Base.cconvert(::Type{polars_closed_interval_t}, closed::Symbol) = _enum_lookup(
    closed, "closed",
    :both => API.PolarsClosedIntervalBoth,
    :left => API.PolarsClosedIntervalLeft,
    :right => API.PolarsClosedIntervalRight,
    :none => API.PolarsClosedIntervalNone,
)
# The same values as those of `polars_closed_interval_t`, but another C enum.
Base.cconvert(::Type{polars_closed_window_t}, closed::Symbol) = _enum_lookup(
    closed, "closed",
    :left => API.PolarsClosedWindowLeft,
    :right => API.PolarsClosedWindowRight,
    :both => API.PolarsClosedWindowBoth,
    :none => API.PolarsClosedWindowNone,
)
Base.cconvert(::Type{polars_concat_how_t}, how::Symbol) = _enum_lookup(
    how, "concat how",
    :vertical => API.PolarsConcatHowVertical,
    :vertical_relaxed => API.PolarsConcatHowVerticalRelaxed,
    :diagonal => API.PolarsConcatHowDiagonal,
    :diagonal_relaxed => API.PolarsConcatHowDiagonalRelaxed,
    :horizontal => API.PolarsConcatHowHorizontal,
)
Base.cconvert(::Type{polars_csv_compression_t}, compression::Symbol) = _enum_lookup(
    compression, "compression",
    :uncompressed => API.PolarsCsvCompressionUncompressed,
    :gzip => API.PolarsCsvCompressionGzip,
    :zstd => API.PolarsCsvCompressionZstd,
)
Base.cconvert(::Type{polars_csv_encoding_t}, encoding::Symbol) = _enum_lookup(
    encoding, "encoding",
    :utf8 => API.PolarsCsvEncodingUtf8,
    :utf8_lossy => API.PolarsCsvEncodingUtf8Lossy,
)
Base.cconvert(::Type{polars_date_diff_unit_t}, unit::Symbol) = _enum_lookup(
    unit, "unit",
    :year => API.PolarsDateDiffUnitYear,
    :quarter => API.PolarsDateDiffUnitQuarter,
    :month => API.PolarsDateDiffUnitMonth,
    :week => API.PolarsDateDiffUnitWeek,
    :day => API.PolarsDateDiffUnitDay,
    :hour => API.PolarsDateDiffUnitHour,
    :minute => API.PolarsDateDiffUnitMinute,
    :second => API.PolarsDateDiffUnitSecond,
    :millisecond => API.PolarsDateDiffUnitMillisecond,
    :microsecond => API.PolarsDateDiffUnitMicrosecond,
    :nanosecond => API.PolarsDateDiffUnitNanosecond,
)
Base.cconvert(::Type{polars_engine_t}, engine::Symbol) = _enum_lookup(
    _our_engine(engine in (:default, :auto) ? _default_engine() : engine), "engine",
    :default => API.PolarsEngineAuto,
    :in_memory => API.PolarsEngineInMemory,
    :streaming => API.PolarsEngineStreaming,
)
Base.cconvert(::Type{polars_fill_null_strategy_t}, strategy::Symbol) = _enum_lookup(
    strategy, "fill_null strategy",
    :backward => API.PolarsFillNullStrategyBackward,
    :forward => API.PolarsFillNullStrategyForward,
    :mean => API.PolarsFillNullStrategyMean,
    :min => API.PolarsFillNullStrategyMin,
    :max => API.PolarsFillNullStrategyMax,
    :zero => API.PolarsFillNullStrategyZero,
    :one => API.PolarsFillNullStrategyOne,
)
Base.cconvert(::Type{polars_interpolation_method_t}, method::Symbol) = _enum_lookup(
    method, "interpolation method",
    :linear => API.PolarsInterpolationMethodLinear,
    :nearest => API.PolarsInterpolationMethodNearest,
)
Base.cconvert(::Type{polars_ipc_compression_t}, compression::Symbol) = _enum_lookup(
    compression, "compression",
    :uncompressed => API.PolarsIpcCompressionUncompressed,
    :lz4 => API.PolarsIpcCompressionLz4,
    :zstd => API.PolarsIpcCompressionZstd,
)
Base.cconvert(::Type{polars_join_coalesce_t}, coalesce::Symbol) = _enum_lookup(
    coalesce, "coalesce",
    :join_specific => API.PolarsJoinCoalesceJoinSpecific,
    :coalesce_columns => API.PolarsJoinCoalesceCoalesceColumns,
    :keep_columns => API.PolarsJoinCoalesceKeepColumns,
)
Base.cconvert(::Type{polars_join_validation_t}, validate::Symbol) = _enum_lookup(
    _our_name(
        validate, Symbol("m:m") => :many_to_many, Symbol("m:1") => :many_to_one, Symbol("1:m") => :one_to_many,
        Symbol("1:1") => :one_to_one,
    ), "validate",
    :many_to_many => API.PolarsJoinValidationManyToMany,
    :many_to_one => API.PolarsJoinValidationManyToOne,
    :one_to_many => API.PolarsJoinValidationOneToMany,
    :one_to_one => API.PolarsJoinValidationOneToOne,
)
Base.cconvert(::Type{polars_label_t}, label::Symbol) = _enum_lookup(
    _our_name(label, :datapoint => :data_point), "label",
    :left => API.PolarsLabelLeft,
    :right => API.PolarsLabelRight,
    :data_point => API.PolarsLabelDataPoint,
)
Base.cconvert(::Type{polars_maintain_order_join_t}, maintain_order::Symbol) = _enum_lookup(
    maintain_order, "maintain_order",
    :none => API.PolarsMaintainOrderJoinNone,
    :left => API.PolarsMaintainOrderJoinLeft,
    :right => API.PolarsMaintainOrderJoinRight,
    :left_right => API.PolarsMaintainOrderJoinLeftRight,
    :right_left => API.PolarsMaintainOrderJoinRightLeft,
)
Base.cconvert(::Type{polars_non_existent_t}, non_existent::Symbol) = _enum_lookup(
    non_existent, "non_existent mode",
    :raise => API.PolarsNonExistentRaise,
    :null => API.PolarsNonExistentNull,
)
Base.cconvert(::Type{polars_null_behavior_t}, null_behavior::Symbol) = _enum_lookup(
    null_behavior, "null_behavior",
    :ignore => API.PolarsNullBehaviorIgnore,
    :drop => API.PolarsNullBehaviorDrop,
)
Base.cconvert(::Type{polars_parquet_compression_t}, compression::Symbol) = _enum_lookup(
    _our_name(compression, :lz4 => :lz4_raw), "compression",
    :uncompressed => API.PolarsParquetCompressionUncompressed,
    :snappy => API.PolarsParquetCompressionSnappy,
    :gzip => API.PolarsParquetCompressionGzip,
    :brotli => API.PolarsParquetCompressionBrotli,
    :zstd => API.PolarsParquetCompressionZstd,
    :lz4_raw => API.PolarsParquetCompressionLz4Raw,
)
Base.cconvert(::Type{polars_parquet_parallel_strategy_t}, parallel::Symbol) = _enum_lookup(
    parallel, "parallel strategy",
    :auto => API.PolarsParquetParallelAuto,
    :none => API.PolarsParquetParallelNone,
    :columns => API.PolarsParquetParallelColumns,
    :row_groups => API.PolarsParquetParallelRowGroups,
)
Base.cconvert(::Type{polars_pivot_column_naming_t}, column_naming::Symbol) = _enum_lookup(
    column_naming, "column_naming",
    :auto => API.PolarsPivotColumnNamingAuto,
    :combine => API.PolarsPivotColumnNamingCombine,
)
Base.cconvert(::Type{polars_quantile_method_t}, method::Symbol) = _enum_lookup(
    method, "quantile method",
    :nearest => API.PolarsQuantileMethodNearest,
    :lower => API.PolarsQuantileMethodLower,
    :higher => API.PolarsQuantileMethodHigher,
    :midpoint => API.PolarsQuantileMethodMidpoint,
    :linear => API.PolarsQuantileMethodLinear,
    :equiprobable => API.PolarsQuantileMethodEquiprobable,
)
Base.cconvert(::Type{polars_quote_style_t}, quote_style::Symbol) = _enum_lookup(
    quote_style, "quote_style",
    :necessary => API.PolarsQuoteStyleNecessary,
    :always => API.PolarsQuoteStyleAlways,
    :non_numeric => API.PolarsQuoteStyleNonNumeric,
    :never => API.PolarsQuoteStyleNever,
)
Base.cconvert(::Type{polars_rank_method_t}, method::Symbol) = _enum_lookup(
    method, "rank method",
    :average => API.PolarsRankMethodAverage,
    :min => API.PolarsRankMethodMin,
    :max => API.PolarsRankMethodMax,
    :dense => API.PolarsRankMethodDense,
    :ordinal => API.PolarsRankMethodOrdinal,
)
Base.cconvert(::Type{polars_rolling_rank_method_t}, method::Symbol) = _enum_lookup(
    method, "rolling rank method",
    :average => API.PolarsRollingRankMethodAverage,
    :min => API.PolarsRollingRankMethodMin,
    :max => API.PolarsRollingRankMethodMax,
    :dense => API.PolarsRollingRankMethodDense,
    :random => API.PolarsRollingRankMethodRandom,
)
Base.cconvert(::Type{polars_rolling_function_t}, f::Symbol) = _enum_lookup(
    f, "rolling function",
    :mean => API.PolarsRollingFunctionMean,
    :sum => API.PolarsRollingFunctionSum,
    :min => API.PolarsRollingFunctionMin,
    :max => API.PolarsRollingFunctionMax,
    :median => API.PolarsRollingFunctionMedian,
    :quantile => API.PolarsRollingFunctionQuantile,
    :std => API.PolarsRollingFunctionStd,
    :var => API.PolarsRollingFunctionVar,
)
Base.cconvert(::Type{polars_round_mode_t}, mode::Symbol) = _enum_lookup(
    mode, "round mode",
    :half_to_even => API.PolarsRoundModeHalfToEven,
    :half_away_from_zero => API.PolarsRoundModeHalfAwayFromZero,
    :to_zero => API.PolarsRoundModeToZero,
)
Base.cconvert(::Type{polars_roll_t}, roll::Symbol) = _enum_lookup(
    roll, "roll",
    :raise => API.PolarsRollRaise,
    :forward => API.PolarsRollForward,
    :backward => API.PolarsRollBackward,
)
Base.cconvert(::Type{polars_search_sorted_side_t}, side::Symbol) = _enum_lookup(
    side, "side",
    :any => API.PolarsSearchSortedSideAny,
    :left => API.PolarsSearchSortedSideLeft,
    :right => API.PolarsSearchSortedSideRight,
)
Base.cconvert(::Type{polars_start_by_t}, start_by::Symbol) = _enum_lookup(
    _our_name(start_by, :window => :window_bound, :datapoint => :data_point), "start_by",
    :window_bound => API.PolarsStartByWindowBound,
    :data_point => API.PolarsStartByDataPoint,
    :monday => API.PolarsStartByMonday,
    :tuesday => API.PolarsStartByTuesday,
    :wednesday => API.PolarsStartByWednesday,
    :thursday => API.PolarsStartByThursday,
    :friday => API.PolarsStartByFriday,
    :saturday => API.PolarsStartBySaturday,
    :sunday => API.PolarsStartBySunday,
)
Base.cconvert(::Type{polars_time_unit_t}, time_unit::Symbol) = _enum_lookup(
    time_unit, "time_unit",
    :ns => API.PolarsTimeUnitNanosecond,
    :us => API.PolarsTimeUnitMicrosecond,
    :ms => API.PolarsTimeUnitMillisecond,
)
Base.cconvert(::Type{polars_transfer_encoding_t}, encoding::Symbol) = _enum_lookup(
    encoding, "encoding",
    :hex => API.PolarsTransferEncodingHex,
    :base64 => API.PolarsTransferEncodingBase64,
)
Base.cconvert(::Type{polars_unicode_form_t}, form::Symbol) = _enum_lookup(
    form, "normal form",
    :NFC => API.PolarsUnicodeFormNfc,
    :NFKC => API.PolarsUnicodeFormNfkc,
    :NFD => API.PolarsUnicodeFormNfd,
    :NFKD => API.PolarsUnicodeFormNfkd,
)
Base.cconvert(::Type{polars_unique_keep_t}, keep::Symbol) = _enum_lookup(
    keep, "keep strategy",
    :first => API.PolarsUniqueKeepFirst,
    :last => API.PolarsUniqueKeepLast,
    :none => API.PolarsUniqueKeepNone,
    :any => API.PolarsUniqueKeepAny,
)
Base.cconvert(::Type{polars_window_mapping_t}, mapping_strategy::Symbol) = _enum_lookup(
    mapping_strategy, "over mapping_strategy",
    :group_to_rows => API.PolarsWindowMappingGroupsToRows,
    :explode => API.PolarsWindowMappingExplode,
    :join => API.PolarsWindowMappingJoin,
)
