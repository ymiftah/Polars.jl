using CEnum: CEnum, @cenum

using Artifacts

# Resolve the native `libpolars` shared library.
#
# Priority: a local `cargo build` (the dev loop -- `release/` first, then `debug/`), then the
# prebuilt artifact published as a GitHub Release asset on this repo and pinned by the root
# `Artifacts.toml`.
#
# The registered `libpolars_jll` is NOT used: it is built from the repository that this one was forked
# from (`Pangoraw/Polars.jl`) and has only some of the functions, so calling the others would fail.
#
# Self-hosted artifacts work for an unregistered package because Pkg fetches artifacts by URL with
# no registry lookup; a package *dependency* could only ever be resolved through a registry.
const libpolars_artifacts_toml = joinpath(@__DIR__, "..", "..", "Artifacts.toml")
const libpolars_file_name = "libpolars" * (Sys.iswindows() ? ".dll" : Sys.isapple() ? ".dylib" : ".so")
# On Windows, cargo builds `polars.dll`, without the prefix.
const libpolars_local_file_name = Sys.iswindows() ? "polars.dll" : libpolars_file_name
const libpolars_local_release_path = joinpath(@__DIR__, "..", "..", "c-polars", "target", "release", libpolars_local_file_name)
const libpolars_local_debug_path = joinpath(@__DIR__, "..", "..", "c-polars", "target", "debug", libpolars_local_file_name)

@static if isfile(libpolars_local_release_path)
    const libpolars = libpolars_local_release_path
elseif isfile(libpolars_local_debug_path)
    const libpolars = libpolars_local_debug_path
elseif artifact_meta("libpolars", libpolars_artifacts_toml) !== nothing
    # This guard is load-bearing. Pkg silently skips a non-lazy artifact when no entry matches the
    # host platform, so without it an unsupported platform hits a bare `@artifact_str` failure
    # instead of the actionable message below.
    const libpolars = joinpath(artifact"libpolars", Sys.iswindows() ? "bin" : "lib", libpolars_file_name)
else
    error(
        "Polars.jl: no prebuilt `libpolars` is available for this platform ($(Sys.MACHINE)), " *
            "and no local build was found. Build one from source with " *
            "`cd c-polars && cargo build --release`."
    )
end

# Throws the error of a failed call. The method is in src/Polars.jl.
function polars_error end


struct ArrowSchema
    format::Cstring
    name::Cstring
    metadata::Cstring
    flags::Int64
    n_children::Int64
    children::Ptr{Ptr{ArrowSchema}}
    dictionary::Ptr{ArrowSchema}
    release::Ptr{Cvoid}
    private_data::Ptr{Cvoid}
end

struct ArrowArray
    length::Int64
    null_count::Int64
    offset::Int64
    n_buffers::Int64
    n_children::Int64
    buffers::Ptr{Ptr{Cvoid}}
    children::Ptr{Ptr{ArrowArray}}
    dictionary::Ptr{ArrowArray}
    release::Ptr{Cvoid}
    private_data::Ptr{Cvoid}
end

@cenum polars_asof_strategy_t::UInt32 begin
    PolarsAsofStrategyBackward = 0
    PolarsAsofStrategyForward = 1
    PolarsAsofStrategyNearest = 2
end

"""
    polars_bin_method_t

What the ends of the bins of [[`polars_expr_bin`](@ref)] are: values, quantiles, or positions in sorted order.
"""
@cenum polars_bin_method_t::UInt32 begin
    PolarsBinMethodIntervals = 0
    PolarsBinMethodQuantiles = 1
    PolarsBinMethodRanks = 2
end

@cenum polars_closed_interval_t::UInt32 begin
    PolarsClosedIntervalBoth = 0
    PolarsClosedIntervalLeft = 1
    PolarsClosedIntervalRight = 2
    PolarsClosedIntervalNone = 3
end

@cenum polars_closed_window_t::UInt32 begin
    PolarsClosedWindowLeft = 0
    PolarsClosedWindowRight = 1
    PolarsClosedWindowBoth = 2
    PolarsClosedWindowNone = 3
end

@cenum polars_concat_how_t::UInt32 begin
    PolarsConcatHowVertical = 0
    PolarsConcatHowVerticalRelaxed = 1
    PolarsConcatHowDiagonal = 2
    PolarsConcatHowDiagonalRelaxed = 3
    PolarsConcatHowHorizontal = 4
end

@cenum polars_csv_compression_t::UInt32 begin
    PolarsCsvCompressionUncompressed = 0
    PolarsCsvCompressionGzip = 1
    PolarsCsvCompressionZstd = 2
end

@cenum polars_csv_encoding_t::UInt32 begin
    PolarsCsvEncodingUtf8 = 0
    PolarsCsvEncodingUtf8Lossy = 1
end

@cenum polars_date_diff_unit_t::UInt32 begin
    PolarsDateDiffUnitYear = 0
    PolarsDateDiffUnitQuarter = 1
    PolarsDateDiffUnitMonth = 2
    PolarsDateDiffUnitWeek = 3
    PolarsDateDiffUnitDay = 4
    PolarsDateDiffUnitHour = 5
    PolarsDateDiffUnitMinute = 6
    PolarsDateDiffUnitSecond = 7
    PolarsDateDiffUnitMillisecond = 8
    PolarsDateDiffUnitMicrosecond = 9
    PolarsDateDiffUnitNanosecond = 10
end

"""
    polars_dtype_selector_kind_t

Zero-argument `DataTypeSelector` leaves. `Datetime`/`Duration`/`List`/`Array` match any unit/timezone rather than a specific one; List/Array do not support inner-selector composition.
"""
@cenum polars_dtype_selector_kind_t::UInt32 begin
    PolarsDtypeSelectorKindNumeric = 0
    PolarsDtypeSelectorKindInteger = 1
    PolarsDtypeSelectorKindUnsignedInteger = 2
    PolarsDtypeSelectorKindSignedInteger = 3
    PolarsDtypeSelectorKindFloat = 4
    PolarsDtypeSelectorKindEnum = 5
    PolarsDtypeSelectorKindCategorical = 6
    PolarsDtypeSelectorKindNested = 7
    PolarsDtypeSelectorKindStruct = 8
    PolarsDtypeSelectorKindDecimal = 9
    PolarsDtypeSelectorKindTemporal = 10
    PolarsDtypeSelectorKindObject = 11
    PolarsDtypeSelectorKindDatetime = 12
    PolarsDtypeSelectorKindDuration = 13
    PolarsDtypeSelectorKindList = 14
    PolarsDtypeSelectorKindArray = 15
end

@cenum polars_engine_t::UInt32 begin
    PolarsEngineAuto = 0
    PolarsEngineStreaming = 1
    PolarsEngineInMemory = 2
end

"""
    polars_expr_shape_t

What [[`polars_expr_meta_shape`](@ref)] can tell about an expression.
"""
@cenum polars_expr_shape_t::UInt32 begin
    PolarsExprShapeScalar = 0
    PolarsExprShapeLengthPreserving = 1
    PolarsExprShapeKnownLength = 2
    PolarsExprShapeRowSeparable = 3
end

@cenum polars_fill_null_strategy_t::UInt32 begin
    PolarsFillNullStrategyBackward = 0
    PolarsFillNullStrategyForward = 1
    PolarsFillNullStrategyMean = 2
    PolarsFillNullStrategyMin = 3
    PolarsFillNullStrategyMax = 4
    PolarsFillNullStrategyZero = 5
    PolarsFillNullStrategyOne = 6
end

@cenum polars_interpolation_method_t::UInt32 begin
    PolarsInterpolationMethodLinear = 0
    PolarsInterpolationMethodNearest = 1
end

@cenum polars_ipc_compression_t::UInt32 begin
    PolarsIpcCompressionUncompressed = 0
    PolarsIpcCompressionLz4 = 1
    PolarsIpcCompressionZstd = 2
end

@cenum polars_join_coalesce_t::UInt32 begin
    PolarsJoinCoalesceJoinSpecific = 0
    PolarsJoinCoalesceCoalesceColumns = 1
    PolarsJoinCoalesceKeepColumns = 2
end

@cenum polars_join_type_t::UInt32 begin
    PolarsJoinTypeInner = 0
    PolarsJoinTypeLeft = 1
    PolarsJoinTypeRight = 2
    PolarsJoinTypeFull = 3
    PolarsJoinTypeSemi = 4
    PolarsJoinTypeAnti = 5
    PolarsJoinTypeCross = 6
end

@cenum polars_join_validation_t::UInt32 begin
    PolarsJoinValidationManyToMany = 0
    PolarsJoinValidationManyToOne = 1
    PolarsJoinValidationOneToMany = 2
    PolarsJoinValidationOneToOne = 3
end

@cenum polars_label_t::UInt32 begin
    PolarsLabelLeft = 0
    PolarsLabelRight = 1
    PolarsLabelDataPoint = 2
end

@cenum polars_maintain_order_join_t::UInt32 begin
    PolarsMaintainOrderJoinNone = 0
    PolarsMaintainOrderJoinLeft = 1
    PolarsMaintainOrderJoinRight = 2
    PolarsMaintainOrderJoinLeftRight = 3
    PolarsMaintainOrderJoinRightLeft = 4
end

@cenum polars_non_existent_t::UInt32 begin
    PolarsNonExistentRaise = 0
    PolarsNonExistentNull = 1
end

@cenum polars_null_behavior_t::UInt32 begin
    PolarsNullBehaviorDrop = 0
    PolarsNullBehaviorIgnore = 1
end

@cenum polars_parquet_compression_t::UInt32 begin
    PolarsParquetCompressionUncompressed = 0
    PolarsParquetCompressionSnappy = 1
    PolarsParquetCompressionGzip = 2
    PolarsParquetCompressionBrotli = 3
    PolarsParquetCompressionZstd = 4
    PolarsParquetCompressionLz4Raw = 5
end

@cenum polars_parquet_parallel_strategy_t::UInt32 begin
    PolarsParquetParallelAuto = 0
    PolarsParquetParallelNone = 1
    PolarsParquetParallelColumns = 2
    PolarsParquetParallelRowGroups = 3
end

@cenum polars_pivot_column_naming_t::UInt32 begin
    PolarsPivotColumnNamingCombine = 0
    PolarsPivotColumnNamingAuto = 1
end

@cenum polars_quantile_method_t::UInt32 begin
    PolarsQuantileMethodNearest = 0
    PolarsQuantileMethodLower = 1
    PolarsQuantileMethodHigher = 2
    PolarsQuantileMethodMidpoint = 3
    PolarsQuantileMethodLinear = 4
    PolarsQuantileMethodEquiprobable = 5
end

@cenum polars_quote_style_t::UInt32 begin
    PolarsQuoteStyleNecessary = 0
    PolarsQuoteStyleAlways = 1
    PolarsQuoteStyleNonNumeric = 2
    PolarsQuoteStyleNever = 3
end

@cenum polars_rank_method_t::UInt32 begin
    PolarsRankMethodAverage = 0
    PolarsRankMethodMin = 1
    PolarsRankMethodMax = 2
    PolarsRankMethodDense = 3
    PolarsRankMethodOrdinal = 4
end

@cenum polars_roll_t::UInt32 begin
    PolarsRollForward = 0
    PolarsRollBackward = 1
    PolarsRollRaise = 2
end

"""
    polars_rolling_function_t

The functions that take weights.
"""
@cenum polars_rolling_function_t::UInt32 begin
    PolarsRollingFunctionMean = 0
    PolarsRollingFunctionSum = 1
    PolarsRollingFunctionMin = 2
    PolarsRollingFunctionMax = 3
    PolarsRollingFunctionMedian = 4
    PolarsRollingFunctionQuantile = 5
    PolarsRollingFunctionStd = 6
    PolarsRollingFunctionVar = 7
end

@cenum polars_rolling_rank_method_t::UInt32 begin
    PolarsRollingRankMethodAverage = 0
    PolarsRollingRankMethodMin = 1
    PolarsRollingRankMethodMax = 2
    PolarsRollingRankMethodDense = 3
    PolarsRollingRankMethodRandom = 4
end

@cenum polars_round_mode_t::UInt32 begin
    PolarsRoundModeHalfToEven = 0
    PolarsRoundModeHalfAwayFromZero = 1
    PolarsRoundModeToZero = 2
end

@cenum polars_search_sorted_side_t::UInt32 begin
    PolarsSearchSortedSideAny = 0
    PolarsSearchSortedSideLeft = 1
    PolarsSearchSortedSideRight = 2
end

@cenum polars_selector_match_kind_t::UInt32 begin
    PolarsSelectorMatchKindRegex = 0
    PolarsSelectorMatchKindStartsWith = 1
    PolarsSelectorMatchKindEndsWith = 2
    PolarsSelectorMatchKindContains = 3
end

@cenum polars_start_by_t::UInt32 begin
    PolarsStartByWindowBound = 0
    PolarsStartByDataPoint = 1
    PolarsStartByMonday = 2
    PolarsStartByTuesday = 3
    PolarsStartByWednesday = 4
    PolarsStartByThursday = 5
    PolarsStartByFriday = 6
    PolarsStartBySaturday = 7
    PolarsStartBySunday = 8
end

@cenum polars_time_unit_t::UInt32 begin
    PolarsTimeUnitNanosecond = 0
    PolarsTimeUnitMicrosecond = 1
    PolarsTimeUnitMillisecond = 2
    PolarsTimeUnitInvalid = 3
end

@cenum polars_transfer_encoding_t::UInt32 begin
    PolarsTransferEncodingHex = 0
    PolarsTransferEncodingBase64 = 1
end

@cenum polars_unicode_form_t::UInt32 begin
    PolarsUnicodeFormNfc = 0
    PolarsUnicodeFormNfkc = 1
    PolarsUnicodeFormNfd = 2
    PolarsUnicodeFormNfkd = 3
end

@cenum polars_unique_keep_t::UInt32 begin
    PolarsUniqueKeepFirst = 0
    PolarsUniqueKeepLast = 1
    PolarsUniqueKeepNone = 2
    PolarsUniqueKeepAny = 3
end

@cenum polars_value_type_t::UInt32 begin
    PolarsValueTypeNull = 0
    PolarsValueTypeBoolean = 1
    PolarsValueTypeUInt8 = 2
    PolarsValueTypeUInt16 = 3
    PolarsValueTypeUInt32 = 4
    PolarsValueTypeUInt64 = 5
    PolarsValueTypeInt8 = 6
    PolarsValueTypeInt16 = 7
    PolarsValueTypeInt32 = 8
    PolarsValueTypeInt64 = 9
    PolarsValueTypeFloat32 = 10
    PolarsValueTypeFloat64 = 11
    PolarsValueTypeList = 12
    PolarsValueTypeString = 13
    PolarsValueTypeStruct = 14
    PolarsValueTypeBinary = 15
    PolarsValueTypeDatetime = 16
    PolarsValueTypeDate = 17
    PolarsValueTypeDuration = 18
    PolarsValueTypeTime = 19
    PolarsValueTypeUnknown = 20
end

@cenum polars_window_mapping_t::UInt32 begin
    PolarsWindowMappingGroupsToRows = 0
    PolarsWindowMappingExplode = 1
    PolarsWindowMappingJoin = 2
end

mutable struct polars_batches_t end

mutable struct polars_cloud_options_t end

mutable struct polars_dataframe_t end

mutable struct polars_error_t end

mutable struct polars_expr_t end

mutable struct polars_lazy_frame_t end

mutable struct polars_lazy_group_by_t end

mutable struct polars_series_t end

mutable struct polars_value_t end

# typedef int32_t ( * BatchNotify ) ( void * handle )
"""
Wakes whoever waits for a batch, see [[`CollectNotify`](@ref)].
"""
const BatchNotify = Ptr{Cvoid}

# typedef intptr_t ( * IOCallback ) ( const void * user , const uint8_t * data , uintptr_t len )
"""
The callback provided for display functions, returns -1 on error.
"""
const IOCallback = Ptr{Cvoid}

# typedef const struct polars_error_t * ( * UdfCallback ) ( const void * user , struct polars_series_t * const * inputs , uintptr_t n , struct polars_series_t * * out )
"""
Calls the user's function on `n` series. Takes ownership of every handle in `inputs`, on failure too. On success it writes an owned handle to `out` and returns null, otherwise it returns an owned error.
"""
const UdfCallback = Ptr{Cvoid}

# typedef void ( * UdfRelease ) ( const void * user )
"""
Tells the owner of `user` that polars holds no reference to it any more. Runs on any thread, possibly inside a Julia finalizer, so it must not wait for a lock.
"""
const UdfRelease = Ptr{Cvoid}

# typedef int32_t ( * CollectNotify ) ( void * handle )
"""
Wakes whoever waits for a query. Has the signature of libuv's `uv_async_send`.
"""
const CollectNotify = Ptr{Cvoid}

# typedef const struct polars_error_t * ( * FrameUdfCallback ) ( const void * user , struct polars_dataframe_t * input , struct polars_dataframe_t * * out )
"""
Calls the user's function on a frame, which it takes ownership of, on failure too. The rest is as for [[`UdfCallback`](@ref)].
"""
const FrameUdfCallback = Ptr{Cvoid}

"""
    polars_cast_columns_policy_t

C-compatible mirror of polars\\_plan::dsl::CastColumnsPolicy Controls how type mismatches are handled when reading parquet files with schema overrides.
"""
struct polars_cast_columns_policy_t
    integer_upcast::Bool
    integer_to_float_cast::Bool
    float_upcast::Bool
    float_downcast::Bool
    datetime_nanoseconds_downcast::Bool
    datetime_microseconds_downcast::Bool
    datetime_milliseconds_upcast::Bool
    datetime_microseconds_upcast::Bool
    datetime_convert_timezone::Bool
    null_upcast::Bool
    categorical_to_string::Bool
    missing_struct_fields_raise::Bool
    extra_struct_fields_raise::Bool
end

"""
    polars_int128_t

The two halves of a 128-bit integer, for which C has no type.
"""
struct polars_int128_t
    low::UInt64
    high::UInt64
end

"""
    polars_batches_destroy(batches)

Tells the query to end, if it hasn't, and doesn't wait for that. Never waits for long, so a finalizer can call this.
"""
function polars_batches_destroy(batches)
    return @ccall gc_safe = true libpolars.polars_batches_destroy(batches::Ptr{polars_batches_t})::Cvoid
end

"""
    polars_batches_next(batches, notify, handle, out, over)

Writes the next batch to `out`, or true to `over` if there are no more. An error of the query is returned once, in place of the batch that it kept from being made. That the query was interrupted or stopped is an error each time.

If there is no batch within a millisecond, and `notify` isn't null, this writes null and false, and calls `notify(handle)` once when it is worth asking again. `handle` has to stay valid until this function returned something else, or an error, or until [[`polars_batches_stop`](@ref)]. Without `notify`, this waits.
"""
function polars_batches_next(batches, notify, handle, out, over)
    return @ccall gc_safe = true libpolars.polars_batches_next(batches::Ptr{polars_batches_t}, notify::BatchNotify, handle::Ptr{Cvoid}, out::Ptr{Ptr{polars_dataframe_t}}, over::Ptr{Bool})::Ptr{polars_error_t}
end

"""
    polars_batches_running(stopped)

How many queries that are read in batches haven't ended: those that were told to, or the others. Each of them has a thread that may be waiting, of which polars doesn't start more than 512.
"""
function polars_batches_running(stopped)
    return @ccall gc_safe = true libpolars.polars_batches_running(stopped::Bool)::Csize_t
end

"""
    polars_batches_stop(batches)

Tells the query to end when it has its next batch, and forgets whom to notify. [[`polars_batches_next`](@ref)] says when it has ended.
"""
function polars_batches_stop(batches)
    return @ccall gc_safe = true libpolars.polars_batches_stop(batches::Ptr{polars_batches_t})::Cvoid
end

"""
    polars_batches_stop_all()

Tells all queries whose batches are being read to end, and returns how many haven't yet.
"""
function polars_batches_stop_all()
    return @ccall gc_safe = true libpolars.polars_batches_stop_all()::Csize_t
end

function polars_cloud_options_destroy(ptr)
    return @ccall gc_safe = true libpolars.polars_cloud_options_destroy(ptr::Ptr{polars_cloud_options_t})::Cvoid
end

"""
    polars_cloud_options_new(keys, key_lens, values, value_lens, n)

Builds a [`polars_cloud_options_t`](@ref) from parallel `(ptr-array, len-array, n)` key/value pairs -- e.g. `("aws\\_access\\_key\\_id", "...")`. The pairs are stored unparsed (see the type's own doc comment in `types.rs`); actual `CloudOptions` construction is deferred to each scan/sink call site, once the destination path (and so the cloud scheme) is known.
"""
function polars_cloud_options_new(keys, key_lens, values, value_lens, n)
    out = Ref{Ptr{polars_cloud_options_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_cloud_options_new(keys::Ptr{Ptr{UInt8}}, key_lens::Ptr{Csize_t}, values::Ptr{Ptr{UInt8}}, value_lens::Ptr{Csize_t}, n::Csize_t, out::Ptr{Ptr{polars_cloud_options_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_array_free(frames, n)

Frees an array of [[`polars_dataframe_partition_by`](@ref)], but not the frames in it.
"""
function polars_dataframe_array_free(frames, n)
    return @ccall gc_safe = true libpolars.polars_dataframe_array_free(frames::Ptr{Ptr{polars_dataframe_t}}, n::Csize_t)::Cvoid
end

"""
    polars_dataframe_clone(df)

Another handle to the same columns.
"""
function polars_dataframe_clone(df)
    return @ccall gc_safe = true libpolars.polars_dataframe_clone(df::Ptr{polars_dataframe_t})::Ptr{polars_dataframe_t}
end

function polars_dataframe_destroy(df)
    return @ccall gc_safe = true libpolars.polars_dataframe_destroy(df::Ptr{polars_dataframe_t})::Cvoid
end

"""
    polars_dataframe_equals(a, b)

Whether two frames have the same names and values, where a null is equal to a null and NaN to NaN. An integer can be equal to one of another type, or to a float.
"""
function polars_dataframe_equals(a, b)
    out = Ref{Bool}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_equals(a::Ptr{polars_dataframe_t}, b::Ptr{polars_dataframe_t}, out::Ptr{Bool})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_estimated_size(df)

An estimation of the total (heap) allocated size of the frame, in bytes.
"""
function polars_dataframe_estimated_size(df)
    out = Ref{Csize_t}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_estimated_size(df::Ptr{polars_dataframe_t}, out::Ptr{Csize_t})::Ptr{polars_error_t})
    return out[]
end

function polars_dataframe_get(df, name, len)
    out = Ref{Ptr{polars_series_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_get(df::Ptr{polars_dataframe_t}, name::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_series_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_hash_rows(df, k0, k1, k2, k3)

The same with `k0` as the seed, the function that libpolars 0.18 has. Remove it once 0.19 is released.
"""
function polars_dataframe_hash_rows(df, k0, k1, k2, k3)
    out = Ref{Ptr{polars_series_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_hash_rows(df::Ptr{polars_dataframe_t}, k0::UInt64, k1::UInt64, k2::UInt64, k3::UInt64, out::Ptr{Ptr{polars_series_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_hash_rows_with_seed(df, seed)

A hash of each row, as a series of `UInt64`.
"""
function polars_dataframe_hash_rows_with_seed(df, seed)
    out = Ref{Ptr{polars_series_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_hash_rows_with_seed(df::Ptr{polars_dataframe_t}, seed::UInt64, out::Ptr{Ptr{polars_series_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_hstack(df, series, n)

Attaches loose `Series` as new columns. A length mismatch between `series` and `df`'s existing height, or a name collision with an existing column (or between two of the given `series` themselves), raises a `PolarsError`.
"""
function polars_dataframe_hstack(df, series, n)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_hstack(df::Ptr{polars_dataframe_t}, series::Ptr{Ptr{polars_series_t}}, n::Csize_t, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_is_duplicated(df, unique)

A mask of the rows that are equal to another one, or of those that are not if `unique`.
"""
function polars_dataframe_is_duplicated(df, unique)
    out = Ref{Ptr{polars_series_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_is_duplicated(df::Ptr{polars_dataframe_t}, unique::Bool, out::Ptr{Ptr{polars_series_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_dataframe_lazy(df)
    return @ccall gc_safe = true libpolars.polars_dataframe_lazy(df::Ptr{polars_dataframe_t})::Ptr{polars_lazy_frame_t}
end

"""
    polars_dataframe_new_from_carrow(cfield, carray)

Creates a DataFrame from an [`ArrowArray`](@ref) + [`ArrowSchema`](@ref) pair per the Arrow C Data Interface.

# Safety `cfield` must be a valid [`ArrowSchema`](@ref) per the C Data Interface. `carray` must be a valid [`ArrowArray`](@ref) per the C Data Interface, and **ownership of it transfers to this call**: the caller must not release it. It is released either via the resulting DataFrame's destructor ([`polars_dataframe_destroy`](@ref)) on success, or before returning on failure -- `carray` is an owned by-value local and polars-arrow's `impl Drop for [`ArrowArray`](@ref)` invokes its `release` callback, so every early return below releases rather than leaks it. On the success path it is moved into `import_array_from_c`, which likewise takes it by value.
"""
function polars_dataframe_new_from_carrow(cfield, carray)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_new_from_carrow(cfield::Ptr{ArrowSchema}, carray::ArrowArray, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_dataframe_new_from_series(series, nseries)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_new_from_series(series::Ptr{Ptr{polars_series_t}}, nseries::Csize_t, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_partition_by(df, names, lens, n, maintain_order, include_key, out, out_len)

Splits `df` into one frame per distinct value of the `names` columns. `out` receives an array of `out_len` frames. Each is the caller's, and the array itself is freed by [[`polars_dataframe_array_free`](@ref)].
"""
function polars_dataframe_partition_by(df, names, lens, n, maintain_order, include_key, out, out_len)
    return @ccall gc_safe = true libpolars.polars_dataframe_partition_by(df::Ptr{polars_dataframe_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, maintain_order::Bool, include_key::Bool, out::Ptr{Ptr{Ptr{polars_dataframe_t}}}, out_len::Ptr{Csize_t})::Ptr{polars_error_t}
end

"""
    polars_dataframe_read_ipc_stream(data, datalen, columns, column_lens, n_columns, n_rows, row_index_name, row_index_name_len, row_index_offset, rechunk)

Reads the `datalen` bytes at `data`, a stream of Arrow record batches. Without `columns` (`n_columns` 0), all of them.
"""
function polars_dataframe_read_ipc_stream(data, datalen, columns, column_lens, n_columns, n_rows, row_index_name, row_index_name_len, row_index_offset, rechunk)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_read_ipc_stream(data::Ptr{UInt8}, datalen::Csize_t, columns::Ptr{Ptr{UInt8}}, column_lens::Ptr{Csize_t}, n_columns::Csize_t, n_rows::Ptr{Csize_t}, row_index_name::Ptr{UInt8}, row_index_name_len::Csize_t, row_index_offset::UInt32, rechunk::Bool, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_read_json_with_options(path, pathlen, data, datalen, infer_schema_length, schema, schema_overrides)

Reads a JSON file, which is one array of objects at the top level, from `path`, or if that is null, from the `datalen` bytes in memory at `data`. There is no scan of such a file in polars. `infer_schema_length` is how many of the first objects give the schema, null for all of them. `schema` and `schema_overrides` are frames whose columns have the names and types to read the file as, or null: the first for all of its columns, the second for some of them. Their rows don't matter.
"""
function polars_dataframe_read_json_with_options(path, pathlen, data, datalen, infer_schema_length, schema, schema_overrides)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_read_json_with_options(path::Ptr{UInt8}, pathlen::Csize_t, data::Ptr{UInt8}, datalen::Csize_t, infer_schema_length::Ptr{Csize_t}, schema::Ptr{polars_dataframe_t}, schema_overrides::Ptr{polars_dataframe_t}, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_rechunk(df)

A frame with each column in a single chunk.
"""
function polars_dataframe_rechunk(df)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_rechunk(df::Ptr{polars_dataframe_t}, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_sample_n(df, n, with_replacement, shuffle, seed)

Samples `n` rows. Without a `seed`, they are others every time. Without `shuffle`, their order is whatever is fastest.
"""
function polars_dataframe_sample_n(df, n, with_replacement, shuffle, seed)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_sample_n(df::Ptr{polars_dataframe_t}, n::Csize_t, with_replacement::Bool, shuffle::Ptr{Bool}, seed::Ptr{UInt64}, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_schema(df)

Returns a [`ArrowSchema`](@ref) describing the dataframe's schema according to Arrow C Data interface.
"""
function polars_dataframe_schema(df)
    out = Ref{ArrowSchema}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_schema(df::Ptr{polars_dataframe_t}, out::Ptr{ArrowSchema})::Ptr{polars_error_t})
    return out[]
end

function polars_dataframe_show(df, user, callback)
    return @ccall gc_safe = true libpolars.polars_dataframe_show(df::Ptr{polars_dataframe_t}, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

function polars_dataframe_size(df, rows, cols)
    return @ccall gc_safe = true libpolars.polars_dataframe_size(df::Ptr{polars_dataframe_t}, rows::Ptr{Csize_t}, cols::Ptr{Csize_t})::Cvoid
end

"""
    polars_dataframe_to_dummies(df, names, lens, n, all_columns, separator, separator_len, drop_first, drop_nulls)

Converts the `names` columns, or all of them if `all_columns`, to one column of 0 and 1 for each of their values.
"""
function polars_dataframe_to_dummies(df, names, lens, n, all_columns, separator, separator_len, drop_first, drop_nulls)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_to_dummies(df::Ptr{polars_dataframe_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, all_columns::Bool, separator::Ptr{UInt8}, separator_len::Csize_t, drop_first::Bool, drop_nulls::Bool, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_to_struct(df, name, len)

The columns as one of structs, called `name`.
"""
function polars_dataframe_to_struct(df, name, len)
    out = Ref{Ptr{polars_series_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_to_struct(df::Ptr{polars_dataframe_t}, name::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_series_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_transpose(df, keep_names_as, keep_names_as_len, new_col_names, new_col_names_lens, n_new_col_names)

Transposes rows and columns. `keep_names_as`, if given, names a new first column holding the original column names. `new_col_names`, if given (a zero-length array counts as omitted), sets the transposed frame's column names explicitly; otherwise they are auto-generated (`"column\\_N"`). Setting an existing column's *values* as the new names is not supported. A `new_col_names` of the wrong length (relative to `df`'s original column count) raises a `ShapeMismatch` `PolarsError`.
"""
function polars_dataframe_transpose(df, keep_names_as, keep_names_as_len, new_col_names, new_col_names_lens, n_new_col_names)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_transpose(df::Ptr{polars_dataframe_t}, keep_names_as::Ptr{UInt8}, keep_names_as_len::Csize_t, new_col_names::Ptr{Ptr{UInt8}}, new_col_names_lens::Ptr{Csize_t}, n_new_col_names::Csize_t, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_dataframe_upsample(df, by_names, by_lens, n_by, time_column, time_column_len, every, every_len, stable)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_upsample(df::Ptr{polars_dataframe_t}, by_names::Ptr{Ptr{UInt8}}, by_lens::Ptr{Csize_t}, n_by::Csize_t, time_column::Ptr{UInt8}, time_column_len::Csize_t, every::Ptr{UInt8}, every_len::Csize_t, stable::Bool, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_dataframe_vstack(df, other)

Stacks `other`'s rows beneath `df`'s. Does no supertype casting: a column-count/dtype mismatch between `df` and `other` raises a `PolarsError`.
"""
function polars_dataframe_vstack(df, other)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_dataframe_vstack(df::Ptr{polars_dataframe_t}, other::Ptr{polars_dataframe_t}, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_dataframe_write_csv(df, user, callback, include_header, include_bom, separator, quote_char, null_value, null_value_len, line_terminator, line_terminator_len, quote_style, date_format, date_format_len, time_format, time_format_len, datetime_format, datetime_format_len, float_precision, decimal_comma)
    return @ccall gc_safe = true libpolars.polars_dataframe_write_csv(df::Ptr{polars_dataframe_t}, user::Ptr{Cvoid}, callback::IOCallback, include_header::Bool, include_bom::Bool, separator::UInt8, quote_char::UInt8, null_value::Ptr{UInt8}, null_value_len::Csize_t, line_terminator::Ptr{UInt8}, line_terminator_len::Csize_t, quote_style::polars_quote_style_t, date_format::Ptr{UInt8}, date_format_len::Csize_t, time_format::Ptr{UInt8}, time_format_len::Csize_t, datetime_format::Ptr{UInt8}, datetime_format_len::Csize_t, float_precision::Ptr{Csize_t}, decimal_comma::Bool)::Ptr{polars_error_t}
end

function polars_dataframe_write_ipc(df, user, callback, compression, compression_level, record_batch_size)
    return @ccall gc_safe = true libpolars.polars_dataframe_write_ipc(df::Ptr{polars_dataframe_t}, user::Ptr{Cvoid}, callback::IOCallback, compression::polars_ipc_compression_t, compression_level::Ptr{Int32}, record_batch_size::Ptr{Csize_t})::Ptr{polars_error_t}
end

"""
    polars_dataframe_write_ipc_stream(df, user, callback, compression, compression_level)

Writes `df` as a stream of Arrow record batches.
"""
function polars_dataframe_write_ipc_stream(df, user, callback, compression, compression_level)
    return @ccall gc_safe = true libpolars.polars_dataframe_write_ipc_stream(df::Ptr{polars_dataframe_t}, user::Ptr{Cvoid}, callback::IOCallback, compression::polars_ipc_compression_t, compression_level::Ptr{Int32})::Ptr{polars_error_t}
end

"""
    polars_dataframe_write_json(df, user, callback)

Writes `df` as a single top-level JSON array of objects (upstream's `JsonFormat::Json`), via the same [`IOCallback`](@ref) shape as [`polars_dataframe_write_csv`](@ref).
"""
function polars_dataframe_write_json(df, user, callback)
    return @ccall gc_safe = true libpolars.polars_dataframe_write_json(df::Ptr{polars_dataframe_t}, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

"""
    polars_dataframe_write_ndjson(df, user, callback)

Writes `df` as newline-delimited JSON (upstream's `JsonFormat::JsonLines`), via the same [`IOCallback`](@ref) shape as [`polars_dataframe_write_csv`](@ref).
"""
function polars_dataframe_write_ndjson(df, user, callback)
    return @ccall gc_safe = true libpolars.polars_dataframe_write_ndjson(df::Ptr{polars_dataframe_t}, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

function polars_error_destroy(err)
    return @ccall gc_safe = true libpolars.polars_error_destroy(err::Ptr{polars_error_t})::Cvoid
end

"""
    polars_error_message(err, data)

Borrowed pointer into the error's message, valid only as long as `err` is alive.
"""
function polars_error_message(err, data)
    return @ccall gc_safe = true libpolars.polars_error_message(err::Ptr{polars_error_t}, data::Ptr{Ptr{UInt8}})::Csize_t
end

"""
    polars_error_new(msg, len)

An error to return from a [`UdfCallback`](@ref). Invalid UTF-8 in `msg` is replaced.
"""
function polars_error_new(msg, len)
    return @ccall gc_safe = true libpolars.polars_error_new(msg::Ptr{UInt8}, len::Csize_t)::Ptr{polars_error_t}
end

function polars_expr_abs(expr)
    return @ccall gc_safe = true libpolars.polars_expr_abs(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_add(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_add(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_alias(expr, name, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_alias(expr::Ptr{polars_expr_t}, name::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_all(expr, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_all(expr::Ptr{polars_expr_t}, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_all_horizontal(exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_all_horizontal(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_and(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_and(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_any(expr, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_any(expr::Ptr{polars_expr_t}, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_any_horizontal(exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_any_horizontal(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_append(a, b, upcast)

The values of `a` and then those of `b`. With `upcast`, both get a type that holds all of them.
"""
function polars_expr_append(a, b, upcast)
    return @ccall gc_safe = true libpolars.polars_expr_append(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t}, upcast::Bool)::Ptr{polars_expr_t}
end

function polars_expr_approx_n_unique(expr)
    return @ccall gc_safe = true libpolars.polars_expr_approx_n_unique(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_approx_quantile(expr, quantile, method, method_len, error, use_formal_bound)

`method` is the name of one in Python, such as `"auto"` or `"req\\_lo"`.
"""
function polars_expr_approx_quantile(expr, quantile, method, method_len, error, use_formal_bound)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_approx_quantile(expr::Ptr{polars_expr_t}, quantile::Ptr{polars_expr_t}, method::Ptr{UInt8}, method_len::Csize_t, error::Cdouble, use_formal_bound::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_arccos(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arccos(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arccosh(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arccosh(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arcsin(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arcsin(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arcsinh(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arcsinh(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arctan(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arctan(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arctan2(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_arctan2(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arctanh(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arctanh(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arg_max(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arg_max(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arg_min(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arg_min(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arg_sort(expr, descending, nulls_last)
    return @ccall gc_safe = true libpolars.polars_expr_arg_sort(expr::Ptr{polars_expr_t}, descending::Bool, nulls_last::Bool)::Ptr{polars_expr_t}
end

"""
    polars_expr_arg_sort_by(by, n, descending, nulls_last, maintain_order, multithreaded)

The positions that sort by several expressions, counting from 0.
"""
function polars_expr_arg_sort_by(by, n, descending, nulls_last, maintain_order, multithreaded)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_arg_sort_by(by::Ptr{Ptr{polars_expr_t}}, n::Csize_t, descending::Ptr{Bool}, nulls_last::Ptr{Bool}, maintain_order::Bool, multithreaded::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_arg_unique(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arg_unique(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arg_where(expr)
    return @ccall gc_safe = true libpolars.polars_expr_arg_where(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_agg(a, evaluation)
    return @ccall gc_safe = true libpolars.polars_expr_arr_agg(a::Ptr{polars_expr_t}, evaluation::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_all(a, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_arr_all(a::Ptr{polars_expr_t}, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_arr_any(a, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_arr_any(a::Ptr{polars_expr_t}, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_arr_arg_max(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_arg_max(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_arg_min(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_arg_min(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_contains(a, other, nulls_equal)
    return @ccall gc_safe = true libpolars.polars_expr_arr_contains(a::Ptr{polars_expr_t}, other::Ptr{polars_expr_t}, nulls_equal::Bool)::Ptr{polars_expr_t}
end

function polars_expr_arr_count_matches(a, element)
    return @ccall gc_safe = true libpolars.polars_expr_arr_count_matches(a::Ptr{polars_expr_t}, element::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_dot(a, other)
    return @ccall gc_safe = true libpolars.polars_expr_arr_dot(a::Ptr{polars_expr_t}, other::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_arr_eval(a, evaluation, as_list)

The result has the same number of values for each row, or, `as_list`, a list of them.
"""
function polars_expr_arr_eval(a, evaluation, as_list)
    return @ccall gc_safe = true libpolars.polars_expr_arr_eval(a::Ptr{polars_expr_t}, evaluation::Ptr{polars_expr_t}, as_list::Bool)::Ptr{polars_expr_t}
end

function polars_expr_arr_first(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_first(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_get(a, index, null_on_oob)
    return @ccall gc_safe = true libpolars.polars_expr_arr_get(a::Ptr{polars_expr_t}, index::Ptr{polars_expr_t}, null_on_oob::Bool)::Ptr{polars_expr_t}
end

function polars_expr_arr_join(a, separator, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_arr_join(a::Ptr{polars_expr_t}, separator::Ptr{polars_expr_t}, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_arr_last(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_last(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_len(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_len(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_max(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_max(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_mean(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_mean(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_median(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_median(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_min(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_min(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_n_unique(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_n_unique(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_reverse(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_reverse(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_shift(a, n)
    return @ccall gc_safe = true libpolars.polars_expr_arr_shift(a::Ptr{polars_expr_t}, n::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_arr_slice(a, offset, length, as_array)

With `as_array`, `offset` and `length` have to be literals.
"""
function polars_expr_arr_slice(a, offset, length, as_array)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_arr_slice(a::Ptr{polars_expr_t}, offset::Ptr{polars_expr_t}, length::Ptr{polars_expr_t}, as_array::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_arr_sort(a, descending, nulls_last)
    return @ccall gc_safe = true libpolars.polars_expr_arr_sort(a::Ptr{polars_expr_t}, descending::Bool, nulls_last::Bool)::Ptr{polars_expr_t}
end

function polars_expr_arr_std(a, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_arr_std(a::Ptr{polars_expr_t}, ddof::UInt8)::Ptr{polars_expr_t}
end

function polars_expr_arr_sum(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_sum(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_to_list(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_to_list(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_arr_to_struct(a, names, lens, num_names)

Without names (`num_names` 0), the fields are `field_0`, `field_1`, ...
"""
function polars_expr_arr_to_struct(a, names, lens, num_names)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_arr_to_struct(a::Ptr{polars_expr_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, num_names::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_arr_unique(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_unique(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_unique_stable(a)
    return @ccall gc_safe = true libpolars.polars_expr_arr_unique_stable(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_arr_var(a, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_arr_var(a::Ptr{polars_expr_t}, ddof::UInt8)::Ptr{polars_expr_t}
end

"""
    polars_expr_as_selector(a)

The selector that `a`, a column or a selector, stands for.
"""
function polars_expr_as_selector(a)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_as_selector(a::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_as_struct(exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_as_struct(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_bin(expr, method, ends, n_bins, has_labels, labels, label_lens, n_labels, include_intervals, right_closed)

`bin_intervals`, `bin_quantiles` and `bin_ranks`. The bins end at `ends`, or there are `n_bins` of them if it is null. Without `labels`, the result has the numbers of the bins.
"""
function polars_expr_bin(expr, method, ends, n_bins, has_labels, labels, label_lens, n_labels, include_intervals, right_closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_bin(expr::Ptr{polars_expr_t}, method::polars_bin_method_t, ends::Ptr{polars_series_t}, n_bins::Csize_t, has_labels::Bool, labels::Ptr{Ptr{UInt8}}, label_lens::Ptr{Csize_t}, n_labels::Csize_t, include_intervals::Bool, right_closed::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_bin_base64_decode(a, strict)
    return @ccall gc_safe = true libpolars.polars_expr_bin_base64_decode(a::Ptr{polars_expr_t}, strict::Bool)::Ptr{polars_expr_t}
end

function polars_expr_bin_base64_encode(a)
    return @ccall gc_safe = true libpolars.polars_expr_bin_base64_encode(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bin_contains(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_bin_contains(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bin_ends_with(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_bin_ends_with(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bin_find(a, pattern)
    return @ccall gc_safe = true libpolars.polars_expr_bin_find(a::Ptr{polars_expr_t}, pattern::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bin_find_many(a, patterns, ascii_case_insensitive, overlapping, leftmost)
    return @ccall gc_safe = true libpolars.polars_expr_bin_find_many(a::Ptr{polars_expr_t}, patterns::Ptr{polars_expr_t}, ascii_case_insensitive::Bool, overlapping::Bool, leftmost::Bool)::Ptr{polars_expr_t}
end

function polars_expr_bin_get(a, index, null_on_oob)
    return @ccall gc_safe = true libpolars.polars_expr_bin_get(a::Ptr{polars_expr_t}, index::Ptr{polars_expr_t}, null_on_oob::Bool)::Ptr{polars_expr_t}
end

function polars_expr_bin_head(a, n)
    return @ccall gc_safe = true libpolars.polars_expr_bin_head(a::Ptr{polars_expr_t}, n::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bin_hex_decode(a, strict)
    return @ccall gc_safe = true libpolars.polars_expr_bin_hex_decode(a::Ptr{polars_expr_t}, strict::Bool)::Ptr{polars_expr_t}
end

function polars_expr_bin_hex_encode(a)
    return @ccall gc_safe = true libpolars.polars_expr_bin_hex_encode(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_bin_reinterpret(a, dtype, little_endian)

The bytes of each row as a value of the type of `dtype`, a series of which only the type matters.
"""
function polars_expr_bin_reinterpret(a, dtype, little_endian)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_bin_reinterpret(a::Ptr{polars_expr_t}, dtype::Ptr{polars_series_t}, little_endian::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_bin_size(a)
    return @ccall gc_safe = true libpolars.polars_expr_bin_size(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bin_slice(a, offset, length)
    return @ccall gc_safe = true libpolars.polars_expr_bin_slice(a::Ptr{polars_expr_t}, offset::Ptr{polars_expr_t}, length::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bin_starts_with(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_bin_starts_with(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bin_tail(a, n)
    return @ccall gc_safe = true libpolars.polars_expr_bin_tail(a::Ptr{polars_expr_t}, n::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bitwise_and(expr)
    return @ccall gc_safe = true libpolars.polars_expr_bitwise_and(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bitwise_count_ones(expr)
    return @ccall gc_safe = true libpolars.polars_expr_bitwise_count_ones(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bitwise_count_zeros(expr)
    return @ccall gc_safe = true libpolars.polars_expr_bitwise_count_zeros(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bitwise_leading_ones(expr)
    return @ccall gc_safe = true libpolars.polars_expr_bitwise_leading_ones(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bitwise_leading_zeros(expr)
    return @ccall gc_safe = true libpolars.polars_expr_bitwise_leading_zeros(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bitwise_or(expr)
    return @ccall gc_safe = true libpolars.polars_expr_bitwise_or(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bitwise_trailing_ones(expr)
    return @ccall gc_safe = true libpolars.polars_expr_bitwise_trailing_ones(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bitwise_trailing_zeros(expr)
    return @ccall gc_safe = true libpolars.polars_expr_bitwise_trailing_zeros(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bitwise_xor(expr)
    return @ccall gc_safe = true libpolars.polars_expr_bitwise_xor(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bottom_k(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_bottom_k(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_bottom_k_by(expr, k, by, n_by, descending)
    return @ccall gc_safe = true libpolars.polars_expr_bottom_k_by(expr::Ptr{polars_expr_t}, k::Ptr{polars_expr_t}, by::Ptr{Ptr{polars_expr_t}}, n_by::Csize_t, descending::Ptr{Bool})::Ptr{polars_expr_t}
end

"""
    polars_expr_business_day_count(start, _end, week_mask, holidays)

`week_mask` has 7 values. `holidays` is a list of dates. `pl.business\\_day\\_count`.
"""
function polars_expr_business_day_count(start, _end, week_mask, holidays)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_business_day_count(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, week_mask::Ptr{Bool}, holidays::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_cast(expr, dtype)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cast(expr::Ptr{polars_expr_t}, dtype::polars_value_type_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_cast_128_bits(expr, signed_, strict)

Cast to `Int128`, or to `UInt128` if it isn't `signed`, which [`polars_value_type_t`](@ref) doesn't have.
"""
function polars_expr_cast_128_bits(expr, signed_, strict)
    return @ccall gc_safe = true libpolars.polars_expr_cast_128_bits(expr::Ptr{polars_expr_t}, signed_::Bool, strict::Bool)::Ptr{polars_expr_t}
end

"""
    polars_expr_cast_categorical(expr)

Casts to `Categorical`, using the global category registry shared by every Categorical column in the session.
"""
function polars_expr_cast_categorical(expr)
    return @ccall gc_safe = true libpolars.polars_expr_cast_categorical(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_cast_datetime(expr, unit, tz, tz_len)

Casts to `Datetime(unit, tz)`. A null `tz` casts to a naive (timezone-less) Datetime.
"""
function polars_expr_cast_datetime(expr, unit, tz, tz_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cast_datetime(expr::Ptr{polars_expr_t}, unit::polars_time_unit_t, tz::Ptr{UInt8}, tz_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_cast_decimal(expr, precision, scale)

Targeted cast to `Decimal(precision, scale)` (`dtype-decimal` is already enabled). polars' own invariant is `1 <= precision <= 38`; violating it surfaces as a normal cast error rather than a panic (`DataType::Decimal` itself does not validate -- `cast` does, at execution time).
"""
function polars_expr_cast_decimal(expr, precision, scale)
    return @ccall gc_safe = true libpolars.polars_expr_cast_decimal(expr::Ptr{polars_expr_t}, precision::Csize_t, scale::Csize_t)::Ptr{polars_expr_t}
end

"""
    polars_expr_cast_duration(expr, unit)

Casts to `Duration(unit)`.
"""
function polars_expr_cast_duration(expr, unit)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cast_duration(expr::Ptr{polars_expr_t}, unit::polars_time_unit_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_cast_enum(expr, categories, lens, n, strict)

Casts to an `Enum` with `n` categories, which have to be different ones.
"""
function polars_expr_cast_enum(expr, categories, lens, n, strict)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cast_enum(expr::Ptr{polars_expr_t}, categories::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, strict::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_cast_to_dtype_of(expr, dtype, strict)

Casts to the dtype of `dtype`, whose values aren't read.
"""
function polars_expr_cast_to_dtype_of(expr, dtype, strict)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cast_to_dtype_of(expr::Ptr{polars_expr_t}, dtype::Ptr{polars_series_t}, strict::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_cast_wrapping(expr, dtype)

A cast between numbers that wraps around, as `%` does in Julia, where [`polars_expr_cast`](@ref) gives a null.
"""
function polars_expr_cast_wrapping(expr, dtype)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cast_wrapping(expr::Ptr{polars_expr_t}, dtype::polars_value_type_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_cat_ends_with(a, suffix, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cat_ends_with(a::Ptr{polars_expr_t}, suffix::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_cat_len_bytes(a)
    return @ccall gc_safe = true libpolars.polars_expr_cat_len_bytes(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_cat_len_chars(a)
    return @ccall gc_safe = true libpolars.polars_expr_cat_len_chars(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_cat_physical(a)
    return @ccall gc_safe = true libpolars.polars_expr_cat_physical(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_cat_slice(a, offset, length)

A null `length` stands for the rest of the string.
"""
function polars_expr_cat_slice(a, offset, length)
    return @ccall gc_safe = true libpolars.polars_expr_cat_slice(a::Ptr{polars_expr_t}, offset::Int64, length::Ptr{Csize_t})::Ptr{polars_expr_t}
end

function polars_expr_cat_starts_with(a, prefix, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cat_starts_with(a::Ptr{polars_expr_t}, prefix::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_cat_to(a, dtype, strict)

The values of the type of `dtype`, a series of which only the type matters, whose numbers are in `a`.
"""
function polars_expr_cat_to(a, dtype, strict)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cat_to(a::Ptr{polars_expr_t}, dtype::Ptr{polars_series_t}, strict::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_cbrt(expr)
    return @ccall gc_safe = true libpolars.polars_expr_cbrt(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_ceil(expr)
    return @ccall gc_safe = true libpolars.polars_expr_ceil(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_clip(expr, min, max)
    return @ccall gc_safe = true libpolars.polars_expr_clip(expr::Ptr{polars_expr_t}, min::Ptr{polars_expr_t}, max::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_clip_max(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_clip_max(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_clip_min(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_clip_min(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_coalesce(exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_coalesce(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_col(name, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_col(name::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_cols(names, lens, n)

Several columns at once. As in [`polars_expr_col`](@ref), a name that starts with `^` is a regex.
"""
function polars_expr_cols(names, lens, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cols(names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_concat_arr(exprs, n)

`pl.concat\\_arr`: horizontally concatenates `exprs` into a single fixed-size `Array` column.
"""
function polars_expr_concat_arr(exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_concat_arr(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_concat_list(exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_concat_list(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_concat_str(exprs, n, separator, separator_len, ignore_nulls)

`pl.concat\\_str`: row-wise (horizontal) string concatenation across `exprs`, joined by `separator`.
"""
function polars_expr_concat_str(exprs, n, separator, separator_len, ignore_nulls)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_concat_str(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, separator::Ptr{UInt8}, separator_len::Csize_t, ignore_nulls::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_cos(expr)
    return @ccall gc_safe = true libpolars.polars_expr_cos(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_cosh(expr)
    return @ccall gc_safe = true libpolars.polars_expr_cosh(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_cot(expr)
    return @ccall gc_safe = true libpolars.polars_expr_cot(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_count(expr)
    return @ccall gc_safe = true libpolars.polars_expr_count(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_cov(a, b, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_cov(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t}, ddof::UInt8)::Ptr{polars_expr_t}
end

function polars_expr_cum_count(expr, reverse)
    return @ccall gc_safe = true libpolars.polars_expr_cum_count(expr::Ptr{polars_expr_t}, reverse::Bool)::Ptr{polars_expr_t}
end

function polars_expr_cum_max(expr, reverse)
    return @ccall gc_safe = true libpolars.polars_expr_cum_max(expr::Ptr{polars_expr_t}, reverse::Bool)::Ptr{polars_expr_t}
end

function polars_expr_cum_min(expr, reverse)
    return @ccall gc_safe = true libpolars.polars_expr_cum_min(expr::Ptr{polars_expr_t}, reverse::Bool)::Ptr{polars_expr_t}
end

function polars_expr_cum_prod(expr, reverse)
    return @ccall gc_safe = true libpolars.polars_expr_cum_prod(expr::Ptr{polars_expr_t}, reverse::Bool)::Ptr{polars_expr_t}
end

function polars_expr_cum_sum(expr, reverse)
    return @ccall gc_safe = true libpolars.polars_expr_cum_sum(expr::Ptr{polars_expr_t}, reverse::Bool)::Ptr{polars_expr_t}
end

"""
    polars_expr_cum_sum_horizontal(exprs, n)

The sums of the first, the first two, ... of `exprs` in each row, as the fields of a struct.
"""
function polars_expr_cum_sum_horizontal(exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cum_sum_horizontal(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_cumulative_eval(expr, evaluation, min_samples)
    return @ccall gc_safe = true libpolars.polars_expr_cumulative_eval(expr::Ptr{polars_expr_t}, evaluation::Ptr{polars_expr_t}, min_samples::Csize_t)::Ptr{polars_expr_t}
end

"""
    polars_expr_cut(expr, breaks, n_breaks, labels, label_lens, n_labels, left_closed)

Bins continuous values into discrete categories given explicit breakpoints. `breaks` is a plain array of cut points (not including the implicit `-inf`/`inf` ends); the result is a labelled Enum column with one more category than there are breaks. `labels`, if given (`n\\_labels > 0`), must have `breaks.len() + 1` entries; otherwise labels are generated as interval strings, `"(-inf, b] "`/`"(b1, b2]"`/`"(bn, inf]"` (or `[...)"`-style if `left_closed`). Raises if `breaks` contains `NaN`/duplicates/`inf`, or if `labels`' length doesn't match.
"""
function polars_expr_cut(expr, breaks, n_breaks, labels, label_lens, n_labels, left_closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cut(expr::Ptr{polars_expr_t}, breaks::Ptr{Cdouble}, n_breaks::Csize_t, labels::Ptr{Ptr{UInt8}}, label_lens::Ptr{Csize_t}, n_labels::Csize_t, left_closed::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_cut_with_breaks(expr, breaks, n_breaks, labels, label_lens, n_labels, left_closed)

[`polars_expr_cut`](@ref) as a struct: the category and, before it, the right end of its interval.
"""
function polars_expr_cut_with_breaks(expr, breaks, n_breaks, labels, label_lens, n_labels, left_closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_cut_with_breaks(expr::Ptr{polars_expr_t}, breaks::Ptr{Cdouble}, n_breaks::Csize_t, labels::Ptr{Ptr{UInt8}}, label_lens::Ptr{Csize_t}, n_labels::Csize_t, left_closed::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_date_diff(start, _end, unit)
    return @ccall gc_safe = true libpolars.polars_expr_date_diff(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, unit::polars_date_diff_unit_t)::Ptr{polars_expr_t}
end

"""
    polars_expr_date_range(start, _end, interval, interval_len, closed_window)

Generates a `Date` column from `start` to `end`, spaced `interval` apart (a duration-literal string, e.g. `"1d"`). `closed_window` controls which end(s) of the range are inclusive. `pl.date\\_range`, scoped to the `start`/`end`/`interval` argument combination (no `num_samples`).
"""
function polars_expr_date_range(start, _end, interval, interval_len, closed_window)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_date_range(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, interval::Ptr{UInt8}, interval_len::Csize_t, closed_window::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_date_ranges(start, _end, interval, interval_len, closed)

As [`polars_expr_date_range`](@ref), with a list of dates for each row.
"""
function polars_expr_date_ranges(start, _end, interval, interval_len, closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_date_ranges(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, interval::Ptr{UInt8}, interval_len::Csize_t, closed::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_datetime(year, month, day, hour, minute, second, microsecond, time_unit, tz, tz_len, ambiguous, ambiguous_len)

Component-wise `Datetime` constructor (`pl.datetime`). `ambiguous` controls how a DST fall-back local time resolves; passed through as a string-literal expression, matching upstream's own `DatetimeArgs::ambiguous: Expr` field.
"""
function polars_expr_datetime(year, month, day, hour, minute, second, microsecond, time_unit, tz, tz_len, ambiguous, ambiguous_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_datetime(year::Ptr{polars_expr_t}, month::Ptr{polars_expr_t}, day::Ptr{polars_expr_t}, hour::Ptr{polars_expr_t}, minute::Ptr{polars_expr_t}, second::Ptr{polars_expr_t}, microsecond::Ptr{polars_expr_t}, time_unit::polars_time_unit_t, tz::Ptr{UInt8}, tz_len::Csize_t, ambiguous::Ptr{UInt8}, ambiguous_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_datetime_range(start, _end, interval, interval_len, closed_window, time_unit, tz, tz_len)

Generates a `Datetime` column from `start` to `end`, spaced `interval` apart, at resolution `time_unit` and (optionally) time zone `tz`/`tz_len` (empty = naive). `pl.datetime\\_range`, scoped the same way as [[`polars_expr_date_range`](@ref)].
"""
function polars_expr_datetime_range(start, _end, interval, interval_len, closed_window, time_unit, tz, tz_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_datetime_range(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, interval::Ptr{UInt8}, interval_len::Csize_t, closed_window::polars_closed_window_t, time_unit::polars_time_unit_t, tz::Ptr{UInt8}, tz_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_datetime_range_in_unit(start, _end, interval, interval_len, closed, time_unit, tz, tz_len)

As [`polars_expr_datetime_range`](@ref), but with `PolarsTimeUnitInvalid`, the unit is that of `start` and `end`.
"""
function polars_expr_datetime_range_in_unit(start, _end, interval, interval_len, closed, time_unit, tz, tz_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_datetime_range_in_unit(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, interval::Ptr{UInt8}, interval_len::Csize_t, closed::polars_closed_window_t, time_unit::polars_time_unit_t, tz::Ptr{UInt8}, tz_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_datetime_ranges(start, _end, interval, interval_len, closed, time_unit, tz, tz_len)

As [`polars_expr_datetime_range_in_unit`](@ref), with a list of datetimes for each row.
"""
function polars_expr_datetime_ranges(start, _end, interval, interval_len, closed, time_unit, tz, tz_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_datetime_ranges(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, interval::Ptr{UInt8}, interval_len::Csize_t, closed::polars_closed_window_t, time_unit::polars_time_unit_t, tz::Ptr{UInt8}, tz_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_datetime_with_ambiguous(year, month, day, hour, minute, second, microsecond, time_unit, tz, tz_len, ambiguous)

As [`polars_expr_datetime`](@ref), with an expression for `ambiguous`.
"""
function polars_expr_datetime_with_ambiguous(year, month, day, hour, minute, second, microsecond, time_unit, tz, tz_len, ambiguous)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_datetime_with_ambiguous(year::Ptr{polars_expr_t}, month::Ptr{polars_expr_t}, day::Ptr{polars_expr_t}, hour::Ptr{polars_expr_t}, minute::Ptr{polars_expr_t}, second::Ptr{polars_expr_t}, microsecond::Ptr{polars_expr_t}, time_unit::polars_time_unit_t, tz::Ptr{UInt8}, tz_len::Csize_t, ambiguous::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_degrees(expr)
    return @ccall gc_safe = true libpolars.polars_expr_degrees(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_destroy(expr)
    return @ccall gc_safe = true libpolars.polars_expr_destroy(expr::Ptr{polars_expr_t})::Cvoid
end

function polars_expr_diff(expr, n, null_behavior)
    return @ccall gc_safe = true libpolars.polars_expr_diff(expr::Ptr{polars_expr_t}, n::Ptr{polars_expr_t}, null_behavior::polars_null_behavior_t)::Ptr{polars_expr_t}
end

function polars_expr_div(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_div(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dot(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_dot(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_drop_nans(expr)
    return @ccall gc_safe = true libpolars.polars_expr_drop_nans(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_drop_nulls(expr)
    return @ccall gc_safe = true libpolars.polars_expr_drop_nulls(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_add_business_days(expr, n, week_mask, holidays, roll)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_dt_add_business_days(expr::Ptr{polars_expr_t}, n::Ptr{polars_expr_t}, week_mask::Ptr{Bool}, holidays::Ptr{polars_expr_t}, roll::polars_roll_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_dt_base_utc_offset(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_base_utc_offset(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_dt_cast_time_unit(expr, unit)

Changes the underlying `TimeUnit` and rescales the data accordingly (e.g. `:ms` -> `:ns` multiplies by 1e6). Compare [`polars_expr_dt_with_time_unit`], which relabels without rescaling. Fallible for the same reason as [[`polars_expr_dt_timestamp`](@ref)] above.
"""
function polars_expr_dt_cast_time_unit(expr, unit)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_dt_cast_time_unit(expr::Ptr{polars_expr_t}, unit::polars_time_unit_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_dt_century(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_century(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_dt_combine(expr, time, unit)

Combines a Date/Datetime `expr` with a Time `time`, producing a new Datetime at the given `TimeUnit`. Fallible for the same reason as [[`polars_expr_dt_timestamp`](@ref)] above.
"""
function polars_expr_dt_combine(expr, time, unit)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_dt_combine(expr::Ptr{polars_expr_t}, time::Ptr{polars_expr_t}, unit::polars_time_unit_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_dt_convert_time_zone(expr, tz, tz_len)

`convert_time_zone`: re-labels the same instant into a different (mandatory) time zone, e.g. UTC -> "America/New\\_York". Fails if `tz` is not a valid IANA time zone name.
"""
function polars_expr_dt_convert_time_zone(expr, tz, tz_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_dt_convert_time_zone(expr::Ptr{polars_expr_t}, tz::Ptr{UInt8}, tz_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_dt_date(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_date(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_day(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_day(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_days_in_month(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_days_in_month(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_dst_offset(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_dst_offset(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_hour(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_hour(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_is_business_day(expr, week_mask, holidays)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_dt_is_business_day(expr::Ptr{polars_expr_t}, week_mask::Ptr{Bool}, holidays::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_dt_is_leap_year(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_is_leap_year(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_iso_year(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_iso_year(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_microsecond(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_microsecond(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_millennium(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_millennium(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_millisecond(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_millisecond(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_minute(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_minute(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_month(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_month(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_month_end(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_month_end(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_month_start(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_month_start(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_nanosecond(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_nanosecond(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_offset_by(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_dt_offset_by(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_ordinal_day(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_ordinal_day(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_quarter(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_quarter(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_dt_replace(expr, year, month, day, hour, minute, second, microsecond, ambiguous)

Replaces the named date/time components of a Date/Datetime `expr` with the values from the given expressions (each may be a full column expression, not just a scalar). `ambiguous` controls how a resulting local time that occurs twice (e.g. a DST fall-back) is resolved -- same string values as [`polars_expr_dt_replace_time_zone`](@ref)'s `ambiguous` parameter. Infallible: unlike `combine`/`cast_time_unit`/`with_time_unit` above, every argument here is already an `Expr`, with no C-enum conversion that could reject an out-of-range value.
"""
function polars_expr_dt_replace(expr, year, month, day, hour, minute, second, microsecond, ambiguous)
    return @ccall gc_safe = true libpolars.polars_expr_dt_replace(expr::Ptr{polars_expr_t}, year::Ptr{polars_expr_t}, month::Ptr{polars_expr_t}, day::Ptr{polars_expr_t}, hour::Ptr{polars_expr_t}, minute::Ptr{polars_expr_t}, second::Ptr{polars_expr_t}, microsecond::Ptr{polars_expr_t}, ambiguous::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_dt_replace_time_zone(expr, tz, tz_len, ambiguous, non_existent)

`replace_time_zone`: attaches/strips/re-attaches a time zone label to the *same* local wall-clock values (unlike `convert_time_zone`, which preserves the instant). A null `tz` means "strip the time zone back to naive" (`time\\_zone = None`).
"""
function polars_expr_dt_replace_time_zone(expr, tz, tz_len, ambiguous, non_existent)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_dt_replace_time_zone(expr::Ptr{polars_expr_t}, tz::Ptr{UInt8}, tz_len::Csize_t, ambiguous::Ptr{polars_expr_t}, non_existent::polars_non_existent_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_dt_round(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_dt_round(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_second(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_second(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_strftime(expr, format, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_dt_strftime(expr::Ptr{polars_expr_t}, format::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_dt_time(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_time(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_dt_timestamp(expr, unit)

Fallible since [`polars_time_unit_t`](@ref) mirrors a Julia-side `

`` and must reject an`

out-of-range value rather than let `to_time_unit` panic across the FFI boundary.
"""
function polars_expr_dt_timestamp(expr, unit)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_dt_timestamp(expr::Ptr{polars_expr_t}, unit::polars_time_unit_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_dt_total_days(a, fractional)
    return @ccall gc_safe = true libpolars.polars_expr_dt_total_days(a::Ptr{polars_expr_t}, fractional::Bool)::Ptr{polars_expr_t}
end

function polars_expr_dt_total_hours(a, fractional)
    return @ccall gc_safe = true libpolars.polars_expr_dt_total_hours(a::Ptr{polars_expr_t}, fractional::Bool)::Ptr{polars_expr_t}
end

function polars_expr_dt_total_microseconds(a, fractional)
    return @ccall gc_safe = true libpolars.polars_expr_dt_total_microseconds(a::Ptr{polars_expr_t}, fractional::Bool)::Ptr{polars_expr_t}
end

function polars_expr_dt_total_milliseconds(a, fractional)
    return @ccall gc_safe = true libpolars.polars_expr_dt_total_milliseconds(a::Ptr{polars_expr_t}, fractional::Bool)::Ptr{polars_expr_t}
end

function polars_expr_dt_total_minutes(a, fractional)
    return @ccall gc_safe = true libpolars.polars_expr_dt_total_minutes(a::Ptr{polars_expr_t}, fractional::Bool)::Ptr{polars_expr_t}
end

function polars_expr_dt_total_nanoseconds(a, fractional)
    return @ccall gc_safe = true libpolars.polars_expr_dt_total_nanoseconds(a::Ptr{polars_expr_t}, fractional::Bool)::Ptr{polars_expr_t}
end

function polars_expr_dt_total_seconds(a, fractional)
    return @ccall gc_safe = true libpolars.polars_expr_dt_total_seconds(a::Ptr{polars_expr_t}, fractional::Bool)::Ptr{polars_expr_t}
end

function polars_expr_dt_truncate(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_dt_truncate(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_week(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_week(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_weekday(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_weekday(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_dt_year(a)
    return @ccall gc_safe = true libpolars.polars_expr_dt_year(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_duration(weeks, days, hours, minutes, seconds, milliseconds, microseconds, nanoseconds, time_unit)

Component-wise `Duration` constructor (`pl.duration`).
"""
function polars_expr_duration(weeks, days, hours, minutes, seconds, milliseconds, microseconds, nanoseconds, time_unit)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_duration(weeks::Ptr{polars_expr_t}, days::Ptr{polars_expr_t}, hours::Ptr{polars_expr_t}, minutes::Ptr{polars_expr_t}, seconds::Ptr{polars_expr_t}, milliseconds::Ptr{polars_expr_t}, microseconds::Ptr{polars_expr_t}, nanoseconds::Ptr{polars_expr_t}, time_unit::polars_time_unit_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_element()

A placeholder for "the values in this group", used to build the `agg` expression passed to `pivot` (e.g. `element().sum()`) -- substituted in-place with the actual value column filtered to the current group at plan-build time.
"""
function polars_expr_element()
    return @ccall gc_safe = true libpolars.polars_expr_element()::Ptr{polars_expr_t}
end

"""
    polars_expr_entropy(expr, base, normalize)

Infallible -- `Expr::entropy` only builds a plan node.
"""
function polars_expr_entropy(expr, base, normalize)
    return @ccall gc_safe = true libpolars.polars_expr_entropy(expr::Ptr{polars_expr_t}, base::Cdouble, normalize::Bool)::Ptr{polars_expr_t}
end

function polars_expr_eq(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_eq(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_eq_missing(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_eq_missing(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_erf(expr)
    return @ccall gc_safe = true libpolars.polars_expr_erf(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_erfc(expr)
    return @ccall gc_safe = true libpolars.polars_expr_erfc(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_ewm_mean(expr, alpha, adjust, min_samples, ignore_nulls)

Exponentially-weighted moving average. `alpha` must already be resolved to a concrete decay factor in `(0, 1]` by the caller (the `com`/`span`/`half_life`/`alpha` parameterizations all reduce to this single value client-side).
"""
function polars_expr_ewm_mean(expr, alpha, adjust, min_samples, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_ewm_mean(expr::Ptr{polars_expr_t}, alpha::Cdouble, adjust::Bool, min_samples::Csize_t, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_ewm_mean_by(expr, by, half_life, half_life_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_ewm_mean_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, half_life::Ptr{UInt8}, half_life_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_ewm_std(expr, alpha, adjust, bias, min_samples, ignore_nulls)

Exponentially-weighted moving standard deviation. See [`polars_expr_ewm_mean`](@ref) for `alpha`.
"""
function polars_expr_ewm_std(expr, alpha, adjust, bias, min_samples, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_ewm_std(expr::Ptr{polars_expr_t}, alpha::Cdouble, adjust::Bool, bias::Bool, min_samples::Csize_t, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

"""
    polars_expr_ewm_sum(expr, alpha, min_samples, ignore_nulls)

Exponentially-weighted moving sum. See [`polars_expr_ewm_mean`](@ref) for `alpha`.
"""
function polars_expr_ewm_sum(expr, alpha, min_samples, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_ewm_sum(expr::Ptr{polars_expr_t}, alpha::Cdouble, min_samples::Csize_t, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_ewm_sum_by(expr, by, half_life, half_life_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_ewm_sum_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, half_life::Ptr{UInt8}, half_life_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_ewm_var(expr, alpha, adjust, bias, min_samples, ignore_nulls)

Exponentially-weighted moving variance. See [`polars_expr_ewm_mean`](@ref) for `alpha`.
"""
function polars_expr_ewm_var(expr, alpha, adjust, bias, min_samples, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_ewm_var(expr::Ptr{polars_expr_t}, alpha::Cdouble, adjust::Bool, bias::Bool, min_samples::Csize_t, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_exp(expr)
    return @ccall gc_safe = true libpolars.polars_expr_exp(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_extend_constant(expr, value, n)

Infallible -- `Expr::extend\\_constant` only builds a plan node.
"""
function polars_expr_extend_constant(expr, value, n)
    return @ccall gc_safe = true libpolars.polars_expr_extend_constant(expr::Ptr{polars_expr_t}, value::Ptr{polars_expr_t}, n::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_field(names, lens, n)

The fields with these names of the struct whose fields [`polars_expr_struct_with_fields`](@ref) changes.
"""
function polars_expr_field(names, lens, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_field(names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_fill_nan(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_fill_nan(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_fill_null(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_fill_null(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_fill_null_with_strategy(expr, strategy, limit)

`limit` applies only to the `Backward`/`Forward` strategies and is ignored otherwise; a null `limit` means unlimited.
"""
function polars_expr_fill_null_with_strategy(expr, strategy, limit)
    return @ccall gc_safe = true libpolars.polars_expr_fill_null_with_strategy(expr::Ptr{polars_expr_t}, strategy::polars_fill_null_strategy_t, limit::Ptr{UInt32})::Ptr{polars_expr_t}
end

"""
    polars_expr_filter(expr, predicate)

`Expr::filter` -- filters `expr`'s own values by `predicate`, both evaluated in the same context (typically inside `agg`, e.g. `col("x").filter(col("x") > 0).sum()`). Distinct from [`polars_lazy_frame_filter`](@ref), which filters a whole frame's rows.
"""
function polars_expr_filter(expr, predicate)
    return @ccall gc_safe = true libpolars.polars_expr_filter(expr::Ptr{polars_expr_t}, predicate::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_first(expr)
    return @ccall gc_safe = true libpolars.polars_expr_first(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_flatten(expr, empty_as_null, keep_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_flatten(expr::Ptr{polars_expr_t}, empty_as_null::Bool, keep_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_floor(expr)
    return @ccall gc_safe = true libpolars.polars_expr_floor(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_floor_div(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_floor_div(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_format(fmt, fmt_len, exprs, n)

`pl.format`: fills a `{}`-templated format string with `exprs`, one per placeholder, in order. Another number of placeholders than of expressions is an error.
"""
function polars_expr_format(fmt, fmt_len, exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_format(fmt::Ptr{UInt8}, fmt_len::Csize_t, exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_gather(expr, idx, null_on_oob)
    return @ccall gc_safe = true libpolars.polars_expr_gather(expr::Ptr{polars_expr_t}, idx::Ptr{polars_expr_t}, null_on_oob::Bool)::Ptr{polars_expr_t}
end

function polars_expr_gather_every(expr, n, offset)
    return @ccall gc_safe = true libpolars.polars_expr_gather_every(expr::Ptr{polars_expr_t}, n::Csize_t, offset::Csize_t)::Ptr{polars_expr_t}
end

"""
    polars_expr_get(expr, index, null_on_oob)

`Expr::get` -- a scalar counterpart to [`polars_expr_gather`](@ref) (which takes a vector of indices); `index` is itself an expression (typically a `lit`), 0-based, and may be negative.
"""
function polars_expr_get(expr, index, null_on_oob)
    return @ccall gc_safe = true libpolars.polars_expr_get(expr::Ptr{polars_expr_t}, index::Ptr{polars_expr_t}, null_on_oob::Bool)::Ptr{polars_expr_t}
end

function polars_expr_gt(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_gt(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_hash_with_seed(expr, seed)
    return @ccall gc_safe = true libpolars.polars_expr_hash_with_seed(expr::Ptr{polars_expr_t}, seed::UInt64)::Ptr{polars_expr_t}
end

"""
    polars_expr_head(expr, length)

`Expr::head` -- the first `length` elements of `expr`'s result (`length: null` = upstream's own default of 10).
"""
function polars_expr_head(expr, length)
    return @ccall gc_safe = true libpolars.polars_expr_head(expr::Ptr{polars_expr_t}, length::Ptr{Csize_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_hist(expr, bins, bin_count, include_category, include_breakpoint)

`bins` and `bin_count` may be null.
"""
function polars_expr_hist(expr, bins, bin_count, include_category, include_breakpoint)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_hist(expr::Ptr{polars_expr_t}, bins::Ptr{polars_expr_t}, bin_count::Ptr{Csize_t}, include_category::Bool, include_breakpoint::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_implode(expr)
    return @ccall gc_safe = true libpolars.polars_expr_implode(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_implode_in_any_order(expr)
    return @ccall gc_safe = true libpolars.polars_expr_implode_in_any_order(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_index_of(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_index_of(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_inspect(expr, call, release, user)

The values of `expr`, which a Julia function gets to see: it gets each column, or group of it, as a series. What it returns doesn't matter. `release` is as in [[`polars_expr_map_columns`](@ref)].
"""
function polars_expr_inspect(expr, call, release, user)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_inspect(expr::Ptr{polars_expr_t}, call::UdfCallback, release::UdfRelease, user::Ptr{Cvoid}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_int_range(start, _end, step, dtype)

Generates a sequence of integers from `start` to `end` (exclusive), spaced `step` apart, typed `dtype`. `pl.int\\_range`.
"""
function polars_expr_int_range(start, _end, step, dtype)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_int_range(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, step::Int64, dtype::polars_value_type_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_int_ranges(start, _end, step, dtype)

A list of the integers from `start` to `end` (exclusive) for each row. `pl.int\\_ranges`.
"""
function polars_expr_int_ranges(start, _end, step, dtype)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_int_ranges(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, step::Ptr{polars_expr_t}, dtype::polars_value_type_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_interpolate(expr, method)
    return @ccall gc_safe = true libpolars.polars_expr_interpolate(expr::Ptr{polars_expr_t}, method::polars_interpolation_method_t)::Ptr{polars_expr_t}
end

function polars_expr_interpolate_by(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_interpolate_by(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_is_between(expr, lower, upper, closed)
    return @ccall gc_safe = true libpolars.polars_expr_is_between(expr::Ptr{polars_expr_t}, lower::Ptr{polars_expr_t}, upper::Ptr{polars_expr_t}, closed::polars_closed_interval_t)::Ptr{polars_expr_t}
end

function polars_expr_is_close(expr, other, abs_tol, rel_tol, nans_equal)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_is_close(expr::Ptr{polars_expr_t}, other::Ptr{polars_expr_t}, abs_tol::Cdouble, rel_tol::Cdouble, nans_equal::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_is_duplicated(expr)
    return @ccall gc_safe = true libpolars.polars_expr_is_duplicated(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_is_empty(expr, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_is_empty(expr::Ptr{polars_expr_t}, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_is_finite(expr)
    return @ccall gc_safe = true libpolars.polars_expr_is_finite(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_is_first_distinct(expr)
    return @ccall gc_safe = true libpolars.polars_expr_is_first_distinct(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_is_in(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_is_in(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_is_in_nulls_equal(a, b)

[`polars_expr_is_in`](@ref), but a null is in a list that has one.
"""
function polars_expr_is_in_nulls_equal(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_is_in_nulls_equal(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_is_infinite(expr)
    return @ccall gc_safe = true libpolars.polars_expr_is_infinite(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_is_last_distinct(expr)
    return @ccall gc_safe = true libpolars.polars_expr_is_last_distinct(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_is_nan(expr)
    return @ccall gc_safe = true libpolars.polars_expr_is_nan(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_is_not_null(expr)
    return @ccall gc_safe = true libpolars.polars_expr_is_not_null(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_is_null(expr)
    return @ccall gc_safe = true libpolars.polars_expr_is_null(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_is_sorted(expr, descending, nulls_last)

`descending` or `nulls_last` is null if either order is fine.
"""
function polars_expr_is_sorted(expr, descending, nulls_last)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_is_sorted(expr::Ptr{polars_expr_t}, descending::Ptr{Bool}, nulls_last::Ptr{Bool}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_is_unique(expr)
    return @ccall gc_safe = true libpolars.polars_expr_is_unique(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_item(expr, allow_empty)

The aggregation form of `item()`: errors if the expression evaluates to `!= 1` values, unless `allow_empty` is set, in which case zero values also succeeds (producing `null`). Distinct from `DataFrame`/`Series` `item()`, which is a `(1,1)`-shape accessor, not an aggregation -- the two share a name upstream but are different functions.
"""
function polars_expr_item(expr, allow_empty)
    return @ccall gc_safe = true libpolars.polars_expr_item(expr::Ptr{polars_expr_t}, allow_empty::Bool)::Ptr{polars_expr_t}
end

function polars_expr_keep_name(expr)
    return @ccall gc_safe = true libpolars.polars_expr_keep_name(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_kurtosis(expr, fisher, bias)
    return @ccall gc_safe = true libpolars.polars_expr_kurtosis(expr::Ptr{polars_expr_t}, fisher::Bool, bias::Bool)::Ptr{polars_expr_t}
end

function polars_expr_last(expr)
    return @ccall gc_safe = true libpolars.polars_expr_last(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_len()

`pl.len()`: the number of rows in the current context (a whole frame, or the current group inside `agg`).
"""
function polars_expr_len()
    return @ccall gc_safe = true libpolars.polars_expr_len()::Ptr{polars_expr_t}
end

function polars_expr_linear_space(start, _end, num_samples, closed)
    return @ccall gc_safe = true libpolars.polars_expr_linear_space(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, num_samples::Ptr{polars_expr_t}, closed::polars_closed_interval_t)::Ptr{polars_expr_t}
end

function polars_expr_linear_spaces(start, _end, num_samples, closed, as_array)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_linear_spaces(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, num_samples::Ptr{polars_expr_t}, closed::polars_closed_interval_t, as_array::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_list_agg(a, evaluation)

`Lists.agg`: like `eval`, but the per-row expression is expected to reduce to a single scalar (`EvalVariant::ListAgg` instead of `::List`) -- needed for e.g. `n_unique` per row, which `eval` alone cannot express (it stays list-shaped).
"""
function polars_expr_list_agg(a, evaluation)
    return @ccall gc_safe = true libpolars.polars_expr_list_agg(a::Ptr{polars_expr_t}, evaluation::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_all(a, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_list_all(a::Ptr{polars_expr_t}, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_list_any(a, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_list_any(a::Ptr{polars_expr_t}, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_list_arg_max(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_arg_max(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_arg_min(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_arg_min(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_contains(a, other, nulls_equal)
    return @ccall gc_safe = true libpolars.polars_expr_list_contains(a::Ptr{polars_expr_t}, other::Ptr{polars_expr_t}, nulls_equal::Bool)::Ptr{polars_expr_t}
end

function polars_expr_list_count_matches(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_list_count_matches(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_diff(a, n, null_behavior)
    return @ccall gc_safe = true libpolars.polars_expr_list_diff(a::Ptr{polars_expr_t}, n::Int64, null_behavior::polars_null_behavior_t)::Ptr{polars_expr_t}
end

function polars_expr_list_drop_nulls(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_drop_nulls(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_list_eval(a, evaluation)

`Lists.eval`: runs `evaluation` once per row, with `element()` bound to that row's list values -- the same that `reverse` and `unique` above are made from.
"""
function polars_expr_list_eval(a, evaluation)
    return @ccall gc_safe = true libpolars.polars_expr_list_eval(a::Ptr{polars_expr_t}, evaluation::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_first(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_first(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_gather(a, index, null_on_oob)
    return @ccall gc_safe = true libpolars.polars_expr_list_gather(a::Ptr{polars_expr_t}, index::Ptr{polars_expr_t}, null_on_oob::Bool)::Ptr{polars_expr_t}
end

function polars_expr_list_gather_every(a, n, offset)
    return @ccall gc_safe = true libpolars.polars_expr_list_gather_every(a::Ptr{polars_expr_t}, n::Ptr{polars_expr_t}, offset::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_get(a, index, null_on_oob)
    return @ccall gc_safe = true libpolars.polars_expr_list_get(a::Ptr{polars_expr_t}, index::Ptr{polars_expr_t}, null_on_oob::Bool)::Ptr{polars_expr_t}
end

function polars_expr_list_head(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_list_head(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_join(a, separator, ignore_nulls)
    return @ccall gc_safe = true libpolars.polars_expr_list_join(a::Ptr{polars_expr_t}, separator::Ptr{polars_expr_t}, ignore_nulls::Bool)::Ptr{polars_expr_t}
end

function polars_expr_list_last(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_last(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_lengths(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_lengths(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_max(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_max(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_mean(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_mean(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_median(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_median(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_min(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_min(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_n_unique(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_n_unique(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_reverse(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_reverse(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_sample_fraction(a, fraction, with_replacement, shuffle, seed)
    return @ccall gc_safe = true libpolars.polars_expr_list_sample_fraction(a::Ptr{polars_expr_t}, fraction::Ptr{polars_expr_t}, with_replacement::Bool, shuffle::Bool, seed::Ptr{UInt64})::Ptr{polars_expr_t}
end

function polars_expr_list_sample_n(a, n, with_replacement, shuffle, seed)
    return @ccall gc_safe = true libpolars.polars_expr_list_sample_n(a::Ptr{polars_expr_t}, n::Ptr{polars_expr_t}, with_replacement::Bool, shuffle::Bool, seed::Ptr{UInt64})::Ptr{polars_expr_t}
end

function polars_expr_list_set_difference(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_list_set_difference(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_set_intersection(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_list_set_intersection(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_set_symmetric_difference(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_list_set_symmetric_difference(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_shift(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_list_shift(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_slice(a, offset, length)
    return @ccall gc_safe = true libpolars.polars_expr_list_slice(a::Ptr{polars_expr_t}, offset::Ptr{polars_expr_t}, length::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_sort(a, descending, nulls_last)
    return @ccall gc_safe = true libpolars.polars_expr_list_sort(a::Ptr{polars_expr_t}, descending::Bool, nulls_last::Bool)::Ptr{polars_expr_t}
end

function polars_expr_list_std(a, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_list_std(a::Ptr{polars_expr_t}, ddof::UInt8)::Ptr{polars_expr_t}
end

function polars_expr_list_sum(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_sum(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_tail(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_list_tail(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_to_array(a, width)
    return @ccall gc_safe = true libpolars.polars_expr_list_to_array(a::Ptr{polars_expr_t}, width::Csize_t)::Ptr{polars_expr_t}
end

"""
    polars_expr_list_to_map(a)

A map from a list of structs with the fields `key` and `value`.
"""
function polars_expr_list_to_map(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_to_map(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_list_to_struct(a, names, lens, num_names)

Converts a `List` column to a `Struct` column, one field per list position, named `names[i]`. `names.len()` fixes the field count (and so the schema) -- a row whose list is shorter gets `null` for the missing trailing fields; longer is a runtime error (upstream's own behavior).
"""
function polars_expr_list_to_struct(a, names, lens, num_names)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_list_to_struct(a::Ptr{polars_expr_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, num_names::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_list_union(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_list_union(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_unique(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_unique(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_unique_stable(a)
    return @ccall gc_safe = true libpolars.polars_expr_list_unique_stable(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_list_var(a, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_list_var(a::Ptr{polars_expr_t}, ddof::UInt8)::Ptr{polars_expr_t}
end

function polars_expr_lit_series(series)
    return @ccall gc_safe = true libpolars.polars_expr_lit_series(series::Ptr{polars_series_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_literal_128_bits(high, low, signed_)

An `Int128`, or a `UInt128` if it isn't `signed`, from its upper and lower half.
"""
function polars_expr_literal_128_bits(high, low, signed_)
    return @ccall gc_safe = true libpolars.polars_expr_literal_128_bits(high::UInt64, low::UInt64, signed_::Bool)::Ptr{polars_expr_t}
end

function polars_expr_literal_bool(value)
    return @ccall gc_safe = true libpolars.polars_expr_literal_bool(value::Bool)::Ptr{polars_expr_t}
end

function polars_expr_literal_f32(value)
    return @ccall gc_safe = true libpolars.polars_expr_literal_f32(value::Cfloat)::Ptr{polars_expr_t}
end

function polars_expr_literal_i32(value)
    return @ccall gc_safe = true libpolars.polars_expr_literal_i32(value::Int32)::Ptr{polars_expr_t}
end

function polars_expr_literal_i64(value)
    return @ccall gc_safe = true libpolars.polars_expr_literal_i64(value::Int64)::Ptr{polars_expr_t}
end

function polars_expr_literal_null()
    return @ccall gc_safe = true libpolars.polars_expr_literal_null()::Ptr{polars_expr_t}
end

"""
    polars_expr_literal_scalar(series)

The first value of `series` as a single value with its type.
"""
function polars_expr_literal_scalar(series)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_literal_scalar(series::Ptr{polars_series_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_literal_u32(value)
    return @ccall gc_safe = true libpolars.polars_expr_literal_u32(value::UInt32)::Ptr{polars_expr_t}
end

function polars_expr_literal_u64(value)
    return @ccall gc_safe = true libpolars.polars_expr_literal_u64(value::UInt64)::Ptr{polars_expr_t}
end

"""
    polars_expr_literal_untyped_float(value)

A float without a type of its own, as [`polars_expr_literal_untyped_int`](@ref) is for an integer.
"""
function polars_expr_literal_untyped_float(value)
    return @ccall gc_safe = true libpolars.polars_expr_literal_untyped_float(value::Cdouble)::Ptr{polars_expr_t}
end

"""
    polars_expr_literal_untyped_int(value)

An integer without a type of its own, which is what `lit(1)` is in Rust: it takes the type of the integer or float column it is combined with, or a wider one if it doesn't fit in there.
"""
function polars_expr_literal_untyped_int(value)
    return @ccall gc_safe = true libpolars.polars_expr_literal_untyped_int(value::Int64)::Ptr{polars_expr_t}
end

function polars_expr_literal_utf8(s, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_literal_utf8(s::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_log(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_log(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_log1p(expr)
    return @ccall gc_safe = true libpolars.polars_expr_log1p(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_lower_bound(expr)
    return @ccall gc_safe = true libpolars.polars_expr_lower_bound(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_lt(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_lt(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_map_columns(exprs, n, call, release, user, return_type, elementwise, returns_scalar, expand)

An expression that calls a Julia function on whole columns, batches or groups of them.

`return_type` is a borrowed series whose dtype is the one the function returns. If it is null, polars calls the function on dummy data to find out. `elementwise` promises that rows are independent, `returns_scalar` that the function returns one value per group.

With `expand`, an expression that stands for several columns gives an input for each of them. Without it, there is one result for each of these columns.

`release(user)` is called exactly once, whether this succeeds or not.

If `call` is null, a query fails instead of calling the function. Julia needs that while it precompiles a package, which never ends once a thread of polars' has run Julia code. `release` can be null too, for the same reason.
"""
function polars_expr_map_columns(exprs, n, call, release, user, return_type, elementwise, returns_scalar, expand)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_map_columns(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, call::UdfCallback, release::UdfRelease, user::Ptr{Cvoid}, return_type::Ptr{polars_series_t}, elementwise::Bool, returns_scalar::Bool, expand::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_map_contains_key(a, key)
    return @ccall gc_safe = true libpolars.polars_expr_map_contains_key(a::Ptr{polars_expr_t}, key::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_map_entries(a)
    return @ccall gc_safe = true libpolars.polars_expr_map_entries(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_map_get(a, key)
    return @ccall gc_safe = true libpolars.polars_expr_map_get(a::Ptr{polars_expr_t}, key::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_map_keys(a)
    return @ccall gc_safe = true libpolars.polars_expr_map_keys(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_map_lengths(a)
    return @ccall gc_safe = true libpolars.polars_expr_map_lengths(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_map_values(a)
    return @ccall gc_safe = true libpolars.polars_expr_map_values(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_max(expr)
    return @ccall gc_safe = true libpolars.polars_expr_max(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_max_by(expr, by)
    return @ccall gc_safe = true libpolars.polars_expr_max_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_max_horizontal(exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_max_horizontal(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_mean(expr)
    return @ccall gc_safe = true libpolars.polars_expr_mean(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_mean_horizontal(exprs, n, ignore_nulls)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_mean_horizontal(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, ignore_nulls::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_median(expr)
    return @ccall gc_safe = true libpolars.polars_expr_median(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_meta_equal(a, b)

Whether both are the same expression, without computing anything.
"""
function polars_expr_meta_equal(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_meta_equal(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Bool
end

function polars_expr_meta_has_multiple_outputs(expr)
    return @ccall gc_safe = true libpolars.polars_expr_meta_has_multiple_outputs(expr::Ptr{polars_expr_t})::Bool
end

"""
    polars_expr_meta_inputs_get(expr, index)

The `index`-th expression that `expr` is directly made of, counting from 0.
"""
function polars_expr_meta_inputs_get(expr, index)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_meta_inputs_get(expr::Ptr{polars_expr_t}, index::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_meta_inputs_len(expr)

The number of expressions that `expr` is directly made of.
"""
function polars_expr_meta_inputs_len(expr)
    return @ccall gc_safe = true libpolars.polars_expr_meta_inputs_len(expr::Ptr{polars_expr_t})::Csize_t
end

function polars_expr_meta_is_column(expr)
    return @ccall gc_safe = true libpolars.polars_expr_meta_is_column(expr::Ptr{polars_expr_t})::Bool
end

function polars_expr_meta_is_column_selection(expr, allow_aliasing)
    return @ccall gc_safe = true libpolars.polars_expr_meta_is_column_selection(expr::Ptr{polars_expr_t}, allow_aliasing::Bool)::Bool
end

function polars_expr_meta_is_literal(expr, allow_aliasing)
    return @ccall gc_safe = true libpolars.polars_expr_meta_is_literal(expr::Ptr{polars_expr_t}, allow_aliasing::Bool)::Bool
end

function polars_expr_meta_is_regex_projection(expr)
    return @ccall gc_safe = true libpolars.polars_expr_meta_is_regex_projection(expr::Ptr{polars_expr_t})::Bool
end

"""
    polars_expr_meta_output_name(expr, user, callback)

Fails if the expression has no single well-defined output name (e.g. a wildcard or a selector-expanded expression).
"""
function polars_expr_meta_output_name(expr, user, callback)
    return @ccall gc_safe = true libpolars.polars_expr_meta_output_name(expr::Ptr{polars_expr_t}, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

function polars_expr_meta_root_names_get(expr, index, user, callback)
    return @ccall gc_safe = true libpolars.polars_expr_meta_root_names_get(expr::Ptr{polars_expr_t}, index::Csize_t, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

function polars_expr_meta_root_names_len(expr)
    return @ccall gc_safe = true libpolars.polars_expr_meta_root_names_len(expr::Ptr{polars_expr_t})::Csize_t
end

"""
    polars_expr_meta_shape(expr, shape, schema)

Whether the result of `expr` has the given shape. `schema` is a frame with the columns that it is for, or null.
"""
function polars_expr_meta_shape(expr, shape, schema)
    out = Ref{Bool}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_meta_shape(expr::Ptr{polars_expr_t}, shape::polars_expr_shape_t, schema::Ptr{polars_dataframe_t}, out::Ptr{Bool})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_meta_tree_format(expr, display_as_dot, user, callback)

Backs both `tree_format` (`display\\_as\\_dot = false`) and `show_graph` (`true`). No schema is threaded through, so unresolved column types show as untyped.
"""
function polars_expr_meta_tree_format(expr, display_as_dot, user, callback)
    return @ccall gc_safe = true libpolars.polars_expr_meta_tree_format(expr::Ptr{polars_expr_t}, display_as_dot::Bool, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

function polars_expr_meta_undo_aliases(expr)
    return @ccall gc_safe = true libpolars.polars_expr_meta_undo_aliases(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_min(expr)
    return @ccall gc_safe = true libpolars.polars_expr_min(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_min_by(expr, by)
    return @ccall gc_safe = true libpolars.polars_expr_min_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_min_horizontal(exprs, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_min_horizontal(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_mode(expr, maintain_order)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_mode(expr::Ptr{polars_expr_t}, maintain_order::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_mul(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_mul(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_n_unique(expr)
    return @ccall gc_safe = true libpolars.polars_expr_n_unique(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_name_map(expr, fields, call, release, user)

Gives the column of `expr` the name that a Julia function makes of it, or with `fields`, each field of its structs. The function gets a series with the name, and returns one with the new name. `release` is as in [[`polars_expr_map_columns`](@ref)].
"""
function polars_expr_name_map(expr, fields, call, release, user)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_name_map(expr::Ptr{polars_expr_t}, fields::Bool, call::UdfCallback, release::UdfRelease, user::Ptr{Cvoid}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_name_replace(expr, pattern, pattern_len, value, value_len, literal)

Replaces what matches `pattern` in the name of the column by `value`. `pattern` is a regex, or the text itself if `literal`.
"""
function polars_expr_name_replace(expr, pattern, pattern_len, value, value_len, literal)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_name_replace(expr::Ptr{polars_expr_t}, pattern::Ptr{UInt8}, pattern_len::Csize_t, value::Ptr{UInt8}, value_len::Csize_t, literal::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_name_strip_prefix(a, prefix, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_name_strip_prefix(a::Ptr{polars_expr_t}, prefix::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_name_strip_suffix(a, suffix, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_name_strip_suffix(a::Ptr{polars_expr_t}, suffix::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_nan_max(expr)
    return @ccall gc_safe = true libpolars.polars_expr_nan_max(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_nan_min(expr)
    return @ccall gc_safe = true libpolars.polars_expr_nan_min(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_neg(expr)
    return @ccall gc_safe = true libpolars.polars_expr_neg(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_neq_missing(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_neq_missing(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_not(expr)
    return @ccall gc_safe = true libpolars.polars_expr_not(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_nth(n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_nth(n::Int64, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_null_count(expr)
    return @ccall gc_safe = true libpolars.polars_expr_null_count(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_or(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_or(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_over(expr, partition_by, n_partition_by, order_by, descending, nulls_last, mapping)

`order_by` is a single optional expr (null = none). An empty `partition_by` with a null `order_by` is valid -- the whole frame is treated as one group (see the whole-frame-sentinel substitution below).
"""
function polars_expr_over(expr, partition_by, n_partition_by, order_by, descending, nulls_last, mapping)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_over(expr::Ptr{polars_expr_t}, partition_by::Ptr{Ptr{polars_expr_t}}, n_partition_by::Csize_t, order_by::Ptr{polars_expr_t}, descending::Bool, nulls_last::Bool, mapping::polars_window_mapping_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_pct_change(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_pct_change(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_peak_max(expr)
    return @ccall gc_safe = true libpolars.polars_expr_peak_max(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_peak_min(expr)
    return @ccall gc_safe = true libpolars.polars_expr_peak_min(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_pearson_corr(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_pearson_corr(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_pow(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_pow(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_prefix(expr, name, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_prefix(expr::Ptr{polars_expr_t}, name::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_prefix_fields(expr, name, len)

Prefixes every *field name* of a Struct-typed `expr` (not the expression's own output name -- contrast [[`polars_expr_prefix`](@ref)], which does that). Gated `#[cfg(feature = "dtype-struct")]` in polars-plan, already active here (same feature the rest of the `Structs` namespace needs).
"""
function polars_expr_prefix_fields(expr, name, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_prefix_fields(expr::Ptr{polars_expr_t}, name::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_product(expr)
    return @ccall gc_safe = true libpolars.polars_expr_product(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_qcut(expr, probs, n_probs, labels, label_lens, n_labels, left_closed, allow_duplicates)

Bins continuous values into discrete categories based on their quantiles. `probs` are the quantile cut points in `[0, 1]`; the result is a `Categorical` column. `allow_duplicates` controls whether repeated quantile breakpoints (common with few distinct values) are silently collapsed instead of raising. See [`polars_expr_cut`](@ref) for `labels`/error conditions.
"""
function polars_expr_qcut(expr, probs, n_probs, labels, label_lens, n_labels, left_closed, allow_duplicates)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_qcut(expr::Ptr{polars_expr_t}, probs::Ptr{Cdouble}, n_probs::Csize_t, labels::Ptr{Ptr{UInt8}}, label_lens::Ptr{Csize_t}, n_labels::Csize_t, left_closed::Bool, allow_duplicates::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_qcut_uniform(expr, n_bins, labels, label_lens, n_labels, left_closed, allow_duplicates)

Like [`polars_expr_qcut`](@ref), but with `n_bins` uniformly-spaced quantile probabilities instead of an explicit `probs` array.
"""
function polars_expr_qcut_uniform(expr, n_bins, labels, label_lens, n_labels, left_closed, allow_duplicates)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_qcut_uniform(expr::Ptr{polars_expr_t}, n_bins::Csize_t, labels::Ptr{Ptr{UInt8}}, label_lens::Ptr{Csize_t}, n_labels::Csize_t, left_closed::Bool, allow_duplicates::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_qcut_with_breaks(expr, probs, n_probs, labels, label_lens, n_labels, left_closed, allow_duplicates)

[`polars_expr_qcut`](@ref) as a struct, as [`polars_expr_cut_with_breaks`](@ref). Without `probs`, the quantiles are those of `n_probs` bins with the same number of values.
"""
function polars_expr_qcut_with_breaks(expr, probs, n_probs, labels, label_lens, n_labels, left_closed, allow_duplicates)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_qcut_with_breaks(expr::Ptr{polars_expr_t}, probs::Ptr{Cdouble}, n_probs::Csize_t, labels::Ptr{Ptr{UInt8}}, label_lens::Ptr{Csize_t}, n_labels::Csize_t, left_closed::Bool, allow_duplicates::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_quantile(expr, quantile, method)
    return @ccall gc_safe = true libpolars.polars_expr_quantile(expr::Ptr{polars_expr_t}, quantile::Ptr{polars_expr_t}, method::polars_quantile_method_t)::Ptr{polars_expr_t}
end

function polars_expr_radians(expr)
    return @ccall gc_safe = true libpolars.polars_expr_radians(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_rank(expr, method, descending)
    return @ccall gc_safe = true libpolars.polars_expr_rank(expr::Ptr{polars_expr_t}, method::polars_rank_method_t, descending::Bool)::Ptr{polars_expr_t}
end

function polars_expr_rank_random(expr, descending, seed)
    return @ccall gc_safe = true libpolars.polars_expr_rank_random(expr::Ptr{polars_expr_t}, descending::Bool, seed::Ptr{UInt64})::Ptr{polars_expr_t}
end

"""
    polars_expr_reinterpret(expr, signed_, dtype)

The same bits as another type: that of `dtype`, or the signed or unsigned integer of the same size if it is null.
"""
function polars_expr_reinterpret(expr, signed_, dtype)
    return @ccall gc_safe = true libpolars.polars_expr_reinterpret(expr::Ptr{polars_expr_t}, signed_::Bool, dtype::Ptr{polars_series_t})::Ptr{polars_expr_t}
end

function polars_expr_rem(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_rem(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_repeat(value, n)
    return @ccall gc_safe = true libpolars.polars_expr_repeat(value::Ptr{polars_expr_t}, n::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_repeat_by(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_repeat_by(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_replace(expr, old, new_)
    return @ccall gc_safe = true libpolars.polars_expr_replace(expr::Ptr{polars_expr_t}, old::Ptr{polars_expr_t}, new_::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_replace_strict(expr, old, new_, default_)
    return @ccall gc_safe = true libpolars.polars_expr_replace_strict(expr::Ptr{polars_expr_t}, old::Ptr{polars_expr_t}, new_::Ptr{polars_expr_t}, default_::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_reshape(expr, dims, n_dims)

Infallible -- `Expr::reshape` only builds a plan node.
"""
function polars_expr_reshape(expr, dims, n_dims)
    return @ccall gc_safe = true libpolars.polars_expr_reshape(expr::Ptr{polars_expr_t}, dims::Ptr{Int64}, n_dims::Csize_t)::Ptr{polars_expr_t}
end

function polars_expr_reverse(expr)
    return @ccall gc_safe = true libpolars.polars_expr_reverse(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_rle(expr)
    return @ccall gc_safe = true libpolars.polars_expr_rle(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_rle_id(expr)
    return @ccall gc_safe = true libpolars.polars_expr_rle_id(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_rolling(expr, index_column, period, period_len, offset, offset_len, closed)

`Expr::rolling`: `expr` over the windows `(t + offset, t + offset + period]` of `index_column`.
"""
function polars_expr_rolling(expr, index_column, period, period_len, offset, offset_len, closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling(expr::Ptr{polars_expr_t}, index_column::Ptr{polars_expr_t}, period::Ptr{UInt8}, period_len::Csize_t, offset::Ptr{UInt8}, offset_len::Csize_t, closed::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_rolling_corr(a, b, window_size, min_periods, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_corr(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, ddof::UInt8)::Ptr{polars_expr_t}
end

function polars_expr_rolling_cov(a, b, window_size, min_periods, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_cov(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, ddof::UInt8)::Ptr{polars_expr_t}
end

function polars_expr_rolling_kurtosis(expr, window_size, min_periods, center, fisher, bias)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_kurtosis(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool, fisher::Bool, bias::Bool)::Ptr{polars_expr_t}
end

function polars_expr_rolling_max(expr, window_size, min_periods, center)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_max(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool)::Ptr{polars_expr_t}
end

function polars_expr_rolling_max_by(expr, by, window_size, window_size_len, min_periods, closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling_max_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, window_size::Ptr{UInt8}, window_size_len::Csize_t, min_periods::Csize_t, closed::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_rolling_mean(expr, window_size, min_periods, center)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_mean(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool)::Ptr{polars_expr_t}
end

function polars_expr_rolling_mean_by(expr, by, window_size, window_size_len, min_periods, closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling_mean_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, window_size::Ptr{UInt8}, window_size_len::Csize_t, min_periods::Csize_t, closed::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_rolling_median(expr, window_size, min_periods, center)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_median(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool)::Ptr{polars_expr_t}
end

function polars_expr_rolling_median_by(expr, by, window_size, window_size_len, min_periods, closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling_median_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, window_size::Ptr{UInt8}, window_size_len::Csize_t, min_periods::Csize_t, closed::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_rolling_min(expr, window_size, min_periods, center)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_min(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool)::Ptr{polars_expr_t}
end

function polars_expr_rolling_min_by(expr, by, window_size, window_size_len, min_periods, closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling_min_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, window_size::Ptr{UInt8}, window_size_len::Csize_t, min_periods::Csize_t, closed::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_rolling_quantile(expr, window_size, min_periods, center, quantile, method)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_quantile(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool, quantile::Cdouble, method::polars_quantile_method_t)::Ptr{polars_expr_t}
end

function polars_expr_rolling_quantile_by(expr, by, window_size, window_size_len, min_periods, closed, quantile, method)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling_quantile_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, window_size::Ptr{UInt8}, window_size_len::Csize_t, min_periods::Csize_t, closed::polars_closed_window_t, quantile::Cdouble, method::polars_quantile_method_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_rolling_rank(expr, window_size, min_periods, center, method, seed)

`seed` is only used by the method `random`, and may be null.
"""
function polars_expr_rolling_rank(expr, window_size, min_periods, center, method, seed)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_rank(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool, method::polars_rolling_rank_method_t, seed::Ptr{UInt64})::Ptr{polars_expr_t}
end

"""
    polars_expr_rolling_rank_by(expr, by, window_size, window_size_len, min_periods, closed, method, seed)

`seed` is only used by the method `random`, and may be null.
"""
function polars_expr_rolling_rank_by(expr, by, window_size, window_size_len, min_periods, closed, method, seed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling_rank_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, window_size::Ptr{UInt8}, window_size_len::Csize_t, min_periods::Csize_t, closed::polars_closed_window_t, method::polars_rolling_rank_method_t, seed::Ptr{UInt64}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_rolling_skew(expr, window_size, min_periods, center, bias)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_skew(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool, bias::Bool)::Ptr{polars_expr_t}
end

function polars_expr_rolling_std(expr, window_size, min_periods, center, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_std(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool, ddof::UInt8)::Ptr{polars_expr_t}
end

function polars_expr_rolling_std_by(expr, by, window_size, window_size_len, min_periods, closed, ddof)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling_std_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, window_size::Ptr{UInt8}, window_size_len::Csize_t, min_periods::Csize_t, closed::polars_closed_window_t, ddof::UInt8, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_rolling_sum(expr, window_size, min_periods, center)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_sum(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool)::Ptr{polars_expr_t}
end

function polars_expr_rolling_sum_by(expr, by, window_size, window_size_len, min_periods, closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling_sum_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, window_size::Ptr{UInt8}, window_size_len::Csize_t, min_periods::Csize_t, closed::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_rolling_var(expr, window_size, min_periods, center, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_var(expr::Ptr{polars_expr_t}, window_size::Csize_t, min_periods::Csize_t, center::Bool, ddof::UInt8)::Ptr{polars_expr_t}
end

function polars_expr_rolling_var_by(expr, by, window_size, window_size_len, min_periods, closed, ddof)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_rolling_var_by(expr::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, window_size::Ptr{UInt8}, window_size_len::Csize_t, min_periods::Csize_t, closed::polars_closed_window_t, ddof::UInt8, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_rolling_weighted(expr, _function, window_size, weights, min_periods, center, ddof, quantile, method)

[`polars_expr_rolling_mean`](@ref) and the like, where the values of a window are multiplied by its `window_size` weights. `ddof` is for the standard deviation and the variance, `quantile` and `method` are for the quantile.
"""
function polars_expr_rolling_weighted(expr, _function, window_size, weights, min_periods, center, ddof, quantile, method)
    return @ccall gc_safe = true libpolars.polars_expr_rolling_weighted(expr::Ptr{polars_expr_t}, _function::polars_rolling_function_t, window_size::Csize_t, weights::Ptr{Cdouble}, min_periods::Csize_t, center::Bool, ddof::UInt8, quantile::Cdouble, method::polars_quantile_method_t)::Ptr{polars_expr_t}
end

function polars_expr_round(expr, decimals, mode)
    return @ccall gc_safe = true libpolars.polars_expr_round(expr::Ptr{polars_expr_t}, decimals::UInt32, mode::polars_round_mode_t)::Ptr{polars_expr_t}
end

function polars_expr_round_sig_figs(expr, digits)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_round_sig_figs(expr::Ptr{polars_expr_t}, digits::Int32, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_sample_any_order(expr, amount, is_fraction, with_replacement, seed)
    return @ccall gc_safe = true libpolars.polars_expr_sample_any_order(expr::Ptr{polars_expr_t}, amount::Ptr{polars_expr_t}, is_fraction::Bool, with_replacement::Bool, seed::Ptr{UInt64})::Ptr{polars_expr_t}
end

function polars_expr_sample_frac(expr, frac, with_replacement, shuffle, seed)
    return @ccall gc_safe = true libpolars.polars_expr_sample_frac(expr::Ptr{polars_expr_t}, frac::Ptr{polars_expr_t}, with_replacement::Bool, shuffle::Bool, seed::Ptr{UInt64})::Ptr{polars_expr_t}
end

function polars_expr_sample_n(expr, n, with_replacement, shuffle, seed)
    return @ccall gc_safe = true libpolars.polars_expr_sample_n(expr::Ptr{polars_expr_t}, n::Ptr{polars_expr_t}, with_replacement::Bool, shuffle::Bool, seed::Ptr{UInt64})::Ptr{polars_expr_t}
end

function polars_expr_search_sorted(expr, element, side, descending)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_search_sorted(expr::Ptr{polars_expr_t}, element::Ptr{polars_expr_t}, side::polars_search_sorted_side_t, descending::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_selector_all()
    return @ccall gc_safe = true libpolars.polars_expr_selector_all()::Ptr{polars_expr_t}
end

"""
    polars_expr_selector_by_index(indices, n, strict)

Selects columns by 0-based index; negative indices count back from the end.
"""
function polars_expr_selector_by_index(indices, n, strict)
    return @ccall gc_safe = true libpolars.polars_expr_selector_by_index(indices::Ptr{Int64}, n::Csize_t, strict::Bool)::Ptr{polars_expr_t}
end

function polars_expr_selector_by_name(names, lens, n, strict)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_by_name(names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, strict::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_selector_datetime(ns, us, ms, zones, zone_lens, n_zones, naive)

Datetime columns with one of the units, and with one of the time zones, where `"*"` is any of them. Those without a time zone are selected if `naive`.
"""
function polars_expr_selector_datetime(ns, us, ms, zones, zone_lens, n_zones, naive)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_datetime(ns::Bool, us::Bool, ms::Bool, zones::Ptr{Ptr{UInt8}}, zone_lens::Ptr{Csize_t}, n_zones::Csize_t, naive::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_selector_difference(a, b)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_difference(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_selector_dtype_any_of(value_types, n)

`ByDType(AnyOf([...]))` -- backs `string`/`boolean`/`binary`/`date`/`time` (dtypes with no dedicated `DataTypeSelector` variant, so they must route through `AnyOf` rather than `dtype_simple` above) and the explicit `by\\_dtype([...])`. Fallible per-element: `to_dtype` rejects type codes that need parameters it can't carry (Datetime/Duration/Decimal/List/Struct) -- see `[`polars_value_type_t`](@ref)::to\\_dtype`'s own doc. That is intentional here too: those parametrized dtypes are reached via `dtype_simple` instead, so hitting this error path from e.g. `by\\_dtype([Datetime])` is a real, expected error, not a bug.
"""
function polars_expr_selector_dtype_any_of(value_types, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_dtype_any_of(value_types::Ptr{polars_value_type_t}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_selector_dtype_simple(kind)
    return @ccall gc_safe = true libpolars.polars_expr_selector_dtype_simple(kind::polars_dtype_selector_kind_t)::Ptr{polars_expr_t}
end

"""
    polars_expr_selector_dtypes_of(series, n)

The columns with the dtype of any of these series, whose values aren't read.
"""
function polars_expr_selector_dtypes_of(series, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_dtypes_of(series::Ptr{Ptr{polars_series_t}}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_selector_duration(ns, us, ms)

Duration columns with one of the units.
"""
function polars_expr_selector_duration(ns, us, ms)
    return @ccall gc_safe = true libpolars.polars_expr_selector_duration(ns::Bool, us::Bool, ms::Bool)::Ptr{polars_expr_t}
end

"""
    polars_expr_selector_empty()

The identity element for selector combinators (`empty() | s == s`, `empty() & s == empty()`).
"""
function polars_expr_selector_empty()
    return @ccall gc_safe = true libpolars.polars_expr_selector_empty()::Ptr{polars_expr_t}
end

function polars_expr_selector_exclusive_or(a, b)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_exclusive_or(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_selector_intersect(a, b)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_intersect(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_selector_map()
    return @ccall gc_safe = true libpolars.polars_expr_selector_map()::Ptr{polars_expr_t}
end

"""
    polars_expr_selector_matches(kind, pattern, len)

Backs `matches` (verbatim regex) and the regex-sugar `starts_with`/`ends_with`/`contains` (anchored/escaped literal substrings) -- all four build a `Selector::Matches(pattern)`, differing only in how `pattern` is derived from the caller's raw string. Anchoring and escaping happen here, not on the Julia side: Julia has no built-in regex-metacharacter escaper (`escape_string` escapes string *literals*, not regex syntax), so hand-rolling that table would otherwise have to happen twice.
"""
function polars_expr_selector_matches(kind, pattern, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_matches(kind::polars_selector_match_kind_t, pattern::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_selector_nested_of(inner, is_array, width)

List columns, or Array columns if `is_array`, whose elements have a dtype that `inner` selects, and with that `width`. Null pointers stand for any.
"""
function polars_expr_selector_nested_of(inner, is_array, width)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_nested_of(inner::Ptr{polars_expr_t}, is_array::Bool, width::Ptr{Csize_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_selector_union(a, b)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_selector_union(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_shift(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_shift(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_shift_and_fill(expr, n, fill_value)

`shift(n, fill\\_value)` -- unlike the existing binary `shift(n)` (no fill), out-of-range rows get `fill_value` instead of `null`.
"""
function polars_expr_shift_and_fill(expr, n, fill_value)
    return @ccall gc_safe = true libpolars.polars_expr_shift_and_fill(expr::Ptr{polars_expr_t}, n::Ptr{polars_expr_t}, fill_value::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_show(expr, user, callback)

The expression as polars writes it in its error messages and query plans.
"""
function polars_expr_show(expr, user, callback)
    return @ccall gc_safe = true libpolars.polars_expr_show(expr::Ptr{polars_expr_t}, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

"""
    polars_expr_shuffle(expr, seed)

Infallible -- `Expr::shuffle` only builds a plan node. `seed` null means "draw one from the OS".
"""
function polars_expr_shuffle(expr, seed)
    return @ccall gc_safe = true libpolars.polars_expr_shuffle(expr::Ptr{polars_expr_t}, seed::Ptr{UInt64})::Ptr{polars_expr_t}
end

function polars_expr_sign(expr)
    return @ccall gc_safe = true libpolars.polars_expr_sign(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_sin(expr)
    return @ccall gc_safe = true libpolars.polars_expr_sin(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_sinh(expr)
    return @ccall gc_safe = true libpolars.polars_expr_sinh(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_skew(expr, bias)
    return @ccall gc_safe = true libpolars.polars_expr_skew(expr::Ptr{polars_expr_t}, bias::Bool)::Ptr{polars_expr_t}
end

"""
    polars_expr_slice(expr, offset, length)

`Expr::slice` -- both `offset` and `length` are themselves expressions (typically `lit`s); `offset` may be negative (counts from the end).
"""
function polars_expr_slice(expr, offset, length)
    return @ccall gc_safe = true libpolars.polars_expr_slice(expr::Ptr{polars_expr_t}, offset::Ptr{polars_expr_t}, length::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_sort(expr, descending, nulls_last, multithreaded, maintain_order)

`Expr::sort` -- sorts `expr`'s own values (as opposed to [`polars_expr_sort_by_nulls_last`](@ref), which sorts by a different key).
"""
function polars_expr_sort(expr, descending, nulls_last, multithreaded, maintain_order)
    return @ccall gc_safe = true libpolars.polars_expr_sort(expr::Ptr{polars_expr_t}, descending::Bool, nulls_last::Bool, multithreaded::Bool, maintain_order::Bool)::Ptr{polars_expr_t}
end

"""
    polars_expr_sort_by_nulls_last(expr, by, n_by, descending, nulls_last, maintain_order)

`descending` and `nulls_last` have a value for each of the `by`.
"""
function polars_expr_sort_by_nulls_last(expr, by, n_by, descending, nulls_last, maintain_order)
    return @ccall gc_safe = true libpolars.polars_expr_sort_by_nulls_last(expr::Ptr{polars_expr_t}, by::Ptr{Ptr{polars_expr_t}}, n_by::Csize_t, descending::Ptr{Bool}, nulls_last::Ptr{Bool}, maintain_order::Bool)::Ptr{polars_expr_t}
end

function polars_expr_spearman_rank_corr(a, b, propagate_nans)
    return @ccall gc_safe = true libpolars.polars_expr_spearman_rank_corr(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t}, propagate_nans::Bool)::Ptr{polars_expr_t}
end

function polars_expr_sqrt(expr)
    return @ccall gc_safe = true libpolars.polars_expr_sqrt(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_std(expr, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_std(expr::Ptr{polars_expr_t}, ddof::UInt8)::Ptr{polars_expr_t}
end

function polars_expr_str_contains(a, pat, strict)
    return @ccall gc_safe = true libpolars.polars_expr_str_contains(a::Ptr{polars_expr_t}, pat::Ptr{polars_expr_t}, strict::Bool)::Ptr{polars_expr_t}
end

function polars_expr_str_contains_any(expr, patterns, ascii_case_insensitive)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_contains_any(expr::Ptr{polars_expr_t}, patterns::Ptr{polars_expr_t}, ascii_case_insensitive::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_contains_literal(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_contains_literal(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_count_matches(a, pat, literal)
    return @ccall gc_safe = true libpolars.polars_expr_str_count_matches(a::Ptr{polars_expr_t}, pat::Ptr{polars_expr_t}, literal::Bool)::Ptr{polars_expr_t}
end

"""
    polars_expr_str_decode(expr, encoding, strict)

The result is a Binary column.
"""
function polars_expr_str_decode(expr, encoding, strict)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_decode(expr::Ptr{polars_expr_t}, encoding::polars_transfer_encoding_t, strict::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_encode(expr, encoding)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_encode(expr::Ptr{polars_expr_t}, encoding::polars_transfer_encoding_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_ends_with(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_ends_with(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_escape_regex(a)
    return @ccall gc_safe = true libpolars.polars_expr_str_escape_regex(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_extract(a, pat, group_index)
    return @ccall gc_safe = true libpolars.polars_expr_str_extract(a::Ptr{polars_expr_t}, pat::Ptr{polars_expr_t}, group_index::Csize_t)::Ptr{polars_expr_t}
end

function polars_expr_str_extract_all(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_extract_all(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_str_extract_groups(a, pat, pat_len)

Named-capture-group regex extraction into a `Struct` column (one field per named group). `pat` is a plain string, not an `Expr` -- upstream compiles the regex at plan time to determine the output `Struct`'s schema (field names/count), so it cannot vary per row.
"""
function polars_expr_str_extract_groups(a, pat, pat_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_extract_groups(a::Ptr{polars_expr_t}, pat::Ptr{UInt8}, pat_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_extract_many(expr, patterns, ascii_case_insensitive, overlapping, leftmost)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_extract_many(expr::Ptr{polars_expr_t}, patterns::Ptr{polars_expr_t}, ascii_case_insensitive::Bool, overlapping::Bool, leftmost::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_str_find(a, pat, strict)

Position (not just presence, unlike `contains`) of the first regex match.
"""
function polars_expr_str_find(a, pat, strict)
    return @ccall gc_safe = true libpolars.polars_expr_str_find(a::Ptr{polars_expr_t}, pat::Ptr{polars_expr_t}, strict::Bool)::Ptr{polars_expr_t}
end

function polars_expr_str_find_literal(a, pat)
    return @ccall gc_safe = true libpolars.polars_expr_str_find_literal(a::Ptr{polars_expr_t}, pat::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_find_many(expr, patterns, ascii_case_insensitive, overlapping, leftmost)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_find_many(expr::Ptr{polars_expr_t}, patterns::Ptr{polars_expr_t}, ascii_case_insensitive::Bool, overlapping::Bool, leftmost::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_from_code_point(a)
    return @ccall gc_safe = true libpolars.polars_expr_str_from_code_point(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_head(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_head(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_str_join(a, delimiter, delimiter_len, ignore_nulls)

Aggregating join-with-separator across *all* rows into a single value (upstream `str.join`, the replacement for the deprecated `str.concat`) -- distinct from `Lists.join` above, which joins each row's own list independently. `delimiter` is a plain string (not an `Expr`) because the aggregation itself has no per-row context to evaluate a column expression against.
"""
function polars_expr_str_join(a, delimiter, delimiter_len, ignore_nulls)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_join(a::Ptr{polars_expr_t}, delimiter::Ptr{UInt8}, delimiter_len::Csize_t, ignore_nulls::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_str_json_decode(expr, dtype)

The dtype is that of `dtype`, whose values aren't read.
"""
function polars_expr_str_json_decode(expr, dtype)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_json_decode(expr::Ptr{polars_expr_t}, dtype::Ptr{polars_series_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_json_path_match(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_json_path_match(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_len_bytes(a)
    return @ccall gc_safe = true libpolars.polars_expr_str_len_bytes(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_len_chars(a)
    return @ccall gc_safe = true libpolars.polars_expr_str_len_chars(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_normalize(expr, form)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_normalize(expr::Ptr{polars_expr_t}, form::polars_unicode_form_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_pad_end(a, length, fill_char)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_pad_end(a::Ptr{polars_expr_t}, length::Ptr{polars_expr_t}, fill_char::UInt32, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_str_pad_start(a, length, fill_char)

`fill_char` crosses the FFI boundary as a `u32` codepoint (there is no C `char32_t` binding on the Julia side) and is fallible since not every `u32` is a valid Unicode scalar value.
"""
function polars_expr_str_pad_start(a, length, fill_char)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_pad_start(a::Ptr{polars_expr_t}, length::Ptr{polars_expr_t}, fill_char::UInt32, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_replace(a, pat, value, literal)
    return @ccall gc_safe = true libpolars.polars_expr_str_replace(a::Ptr{polars_expr_t}, pat::Ptr{polars_expr_t}, value::Ptr{polars_expr_t}, literal::Bool)::Ptr{polars_expr_t}
end

function polars_expr_str_replace_all(a, pat, value, literal)
    return @ccall gc_safe = true libpolars.polars_expr_str_replace_all(a::Ptr{polars_expr_t}, pat::Ptr{polars_expr_t}, value::Ptr{polars_expr_t}, literal::Bool)::Ptr{polars_expr_t}
end

function polars_expr_str_replace_many(expr, patterns, replace_with, ascii_case_insensitive, leftmost)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_replace_many(expr::Ptr{polars_expr_t}, patterns::Ptr{polars_expr_t}, replace_with::Ptr{polars_expr_t}, ascii_case_insensitive::Bool, leftmost::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_replace_n(a, pat, value, literal, n)
    return @ccall gc_safe = true libpolars.polars_expr_str_replace_n(a::Ptr{polars_expr_t}, pat::Ptr{polars_expr_t}, value::Ptr{polars_expr_t}, literal::Bool, n::Int64)::Ptr{polars_expr_t}
end

function polars_expr_str_reverse(a)
    return @ccall gc_safe = true libpolars.polars_expr_str_reverse(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_slice(a, offset, length)
    return @ccall gc_safe = true libpolars.polars_expr_str_slice(a::Ptr{polars_expr_t}, offset::Ptr{polars_expr_t}, length::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_split(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_split(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_split_exact(a, by, n)
    return @ccall gc_safe = true libpolars.polars_expr_str_split_exact(a::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, n::Csize_t)::Ptr{polars_expr_t}
end

function polars_expr_str_split_exact_inclusive(a, by, n)
    return @ccall gc_safe = true libpolars.polars_expr_str_split_exact_inclusive(a::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, n::Csize_t)::Ptr{polars_expr_t}
end

function polars_expr_str_split_inclusive(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_split_inclusive(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_split_regex(a, pat, strict, inclusive)
    return @ccall gc_safe = true libpolars.polars_expr_str_split_regex(a::Ptr{polars_expr_t}, pat::Ptr{polars_expr_t}, strict::Bool, inclusive::Bool)::Ptr{polars_expr_t}
end

"""
    polars_expr_str_splitn(a, by, n)

Struct-typed split: exactly `n` fields, the remainder (if any) folded into the last one. Distinct from [`polars_expr_str_split`](@ref) above, which produces a variable-length `List<String>`.
"""
function polars_expr_str_splitn(a, by, n)
    return @ccall gc_safe = true libpolars.polars_expr_str_splitn(a::Ptr{polars_expr_t}, by::Ptr{polars_expr_t}, n::Csize_t)::Ptr{polars_expr_t}
end

function polars_expr_str_starts_with(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_starts_with(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_strip_chars(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_strip_chars(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_strip_chars_end(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_strip_chars_end(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_strip_chars_start(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_strip_chars_start(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_strip_prefix(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_strip_prefix(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_strip_suffix(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_strip_suffix(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_tail(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_tail(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_to_date(expr, format, format_len, strict, exact)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_to_date(expr::Ptr{polars_expr_t}, format::Ptr{UInt8}, format_len::Csize_t, strict::Bool, exact::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_to_datetime(expr, format, format_len, time_unit, strict, exact)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_to_datetime(expr::Ptr{polars_expr_t}, format::Ptr{UInt8}, format_len::Csize_t, time_unit::polars_time_unit_t, strict::Bool, exact::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_str_to_datetime_in_zone(expr, format, format_len, time_unit, tz, tz_len, strict, exact, ambiguous)

As [`polars_expr_str_to_datetime`](@ref), but into a time zone. `ambiguous` is what to do with a time that the zone has twice.
"""
function polars_expr_str_to_datetime_in_zone(expr, format, format_len, time_unit, tz, tz_len, strict, exact, ambiguous)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_to_datetime_in_zone(expr::Ptr{polars_expr_t}, format::Ptr{UInt8}, format_len::Csize_t, time_unit::polars_time_unit_t, tz::Ptr{UInt8}, tz_len::Csize_t, strict::Bool, exact::Bool, ambiguous::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_to_decimal(expr, scale)
    return @ccall gc_safe = true libpolars.polars_expr_str_to_decimal(expr::Ptr{polars_expr_t}, scale::Csize_t)::Ptr{polars_expr_t}
end

function polars_expr_str_to_integer(a, base, dtype, strict)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_to_integer(a::Ptr{polars_expr_t}, base::Ptr{polars_expr_t}, dtype::polars_value_type_t, strict::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_str_to_integer_of(a, base, dtype, strict)

As [`polars_expr_str_to_integer`](@ref), into the dtype of `dtype`, whose values aren't read: [`polars_value_type_t`](@ref) has no integers of 128 bits.
"""
function polars_expr_str_to_integer_of(a, base, dtype, strict)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_to_integer_of(a::Ptr{polars_expr_t}, base::Ptr{polars_expr_t}, dtype::Ptr{polars_series_t}, strict::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_to_lowercase(a)
    return @ccall gc_safe = true libpolars.polars_expr_str_to_lowercase(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_to_time(expr, format, format_len, strict)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_str_to_time(expr::Ptr{polars_expr_t}, format::Ptr{UInt8}, format_len::Csize_t, strict::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_str_to_titlecase(a)
    return @ccall gc_safe = true libpolars.polars_expr_str_to_titlecase(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_to_uppercase(a)
    return @ccall gc_safe = true libpolars.polars_expr_str_to_uppercase(a::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_str_zfill(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_str_zfill(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_strict_cast(expr, dtype)

Strict cast: raises on overflow/loss instead of [`polars_expr_cast`](@ref)'s non-strict "overflow becomes null" behavior. The two modes are separate functions rather than one function with a mode flag, mirroring upstream's own `Expr::strict\\_cast`/`Expr::cast` split (note upstream's *Python* `Expr.cast(dtype, strict=True)` defaults to the strict branch, so `cast` here is the non-default one).
"""
function polars_expr_strict_cast(expr, dtype)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_strict_cast(expr::Ptr{polars_expr_t}, dtype::polars_value_type_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_strict_cast_categorical(expr)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_strict_cast_categorical(expr::Ptr{polars_expr_t}, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_strict_cast_datetime(expr, unit, tz, tz_len)

[`polars_expr_cast_datetime`](@ref), which raises where that one makes a null, see [[`polars_expr_strict_cast`](@ref)].
"""
function polars_expr_strict_cast_datetime(expr, unit, tz, tz_len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_strict_cast_datetime(expr::Ptr{polars_expr_t}, unit::polars_time_unit_t, tz::Ptr{UInt8}, tz_len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_strict_cast_decimal(expr, precision, scale)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_strict_cast_decimal(expr::Ptr{polars_expr_t}, precision::Csize_t, scale::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_strict_cast_duration(expr, unit)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_strict_cast_duration(expr::Ptr{polars_expr_t}, unit::polars_time_unit_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_struct_drop(a, names, lens, n, strict)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_struct_drop(a::Ptr{polars_expr_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, strict::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_struct_eval(a, fields, n_fields)

[`polars_expr_struct_with_fields`](@ref), but the result only has the fields that `fields` makes.
"""
function polars_expr_struct_eval(a, fields, n_fields)
    return @ccall gc_safe = true libpolars.polars_expr_struct_eval(a::Ptr{polars_expr_t}, fields::Ptr{Ptr{polars_expr_t}}, n_fields::Csize_t)::Ptr{polars_expr_t}
end

function polars_expr_struct_field_by_index(a, fieldidx)
    return @ccall gc_safe = true libpolars.polars_expr_struct_field_by_index(a::Ptr{polars_expr_t}, fieldidx::Int64)::Ptr{polars_expr_t}
end

function polars_expr_struct_field_by_name(a, name, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_struct_field_by_name(a::Ptr{polars_expr_t}, name::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_struct_field_by_names(a, names, lens, n)

Stands for several columns, one for each of the fields. A name can be a regex, or `*` for all of them.
"""
function polars_expr_struct_field_by_names(a, names, lens, n)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_struct_field_by_names(a::Ptr{polars_expr_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_struct_json_encode(expr)
    return @ccall gc_safe = true libpolars.polars_expr_struct_json_encode(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_struct_rename_fields(a, names, lens, num_names)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_struct_rename_fields(a::Ptr{polars_expr_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, num_names::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_struct_with_fields(a, fields, n_fields)

Applies each of `fields` to the struct's selected field(s) in place (via `pl.field("x")...` inside each expression), leaving other fields untouched -- upstream `struct.with\\_fields`.
"""
function polars_expr_struct_with_fields(a, fields, n_fields)
    return @ccall gc_safe = true libpolars.polars_expr_struct_with_fields(a::Ptr{polars_expr_t}, fields::Ptr{Ptr{polars_expr_t}}, n_fields::Csize_t)::Ptr{polars_expr_t}
end

function polars_expr_sub(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_sub(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_suffix(expr, name, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_suffix(expr::Ptr{polars_expr_t}, name::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_suffix_fields(expr, name, len)

Suffixes every *field name* of a Struct-typed `expr` (not the expression's own output name -- contrast [[`polars_expr_suffix`](@ref)], which does that). Same feature gate as [[`polars_expr_prefix_fields`](@ref)] above.
"""
function polars_expr_suffix_fields(expr, name, len)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_suffix_fields(expr::Ptr{polars_expr_t}, name::Ptr{UInt8}, len::Csize_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_sum(expr)
    return @ccall gc_safe = true libpolars.polars_expr_sum(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_sum_horizontal(exprs, n, ignore_nulls)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_sum_horizontal(exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, ignore_nulls::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_tail(expr, length)

`Expr::tail` -- the last `length` elements of `expr`'s result (`length: null` = upstream's own default of 10).
"""
function polars_expr_tail(expr, length)
    return @ccall gc_safe = true libpolars.polars_expr_tail(expr::Ptr{polars_expr_t}, length::Ptr{Csize_t})::Ptr{polars_expr_t}
end

function polars_expr_tan(expr)
    return @ccall gc_safe = true libpolars.polars_expr_tan(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_tanh(expr)
    return @ccall gc_safe = true libpolars.polars_expr_tanh(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_expr_time_range(start, _end, interval, interval_len, closed_window)

Generates a `Time` column from `start` to `end`, spaced `interval` apart. `pl.time\\_range`. Unlike `date_range`/`datetime_range`, upstream's `time_range` takes `start`/`end` directly (not `Option`) and is infallible once `interval` itself parses.
"""
function polars_expr_time_range(start, _end, interval, interval_len, closed_window)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_time_range(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, interval::Ptr{UInt8}, interval_len::Csize_t, closed_window::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_expr_time_ranges(start, _end, interval, interval_len, closed)

A list of times for each row, from `start` to `end`.
"""
function polars_expr_time_ranges(start, _end, interval, interval_len, closed)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_time_ranges(start::Ptr{polars_expr_t}, _end::Ptr{polars_expr_t}, interval::Ptr{UInt8}, interval_len::Csize_t, closed::polars_closed_window_t, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_to_lowercase(expr)
    return @ccall gc_safe = true libpolars.polars_expr_to_lowercase(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_to_physical(expr)
    return @ccall gc_safe = true libpolars.polars_expr_to_physical(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_to_uppercase(expr)
    return @ccall gc_safe = true libpolars.polars_expr_to_uppercase(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_top_k(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_top_k(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_top_k_by(expr, k, by, n_by, descending)
    return @ccall gc_safe = true libpolars.polars_expr_top_k_by(expr::Ptr{polars_expr_t}, k::Ptr{polars_expr_t}, by::Ptr{Ptr{polars_expr_t}}, n_by::Csize_t, descending::Ptr{Bool})::Ptr{polars_expr_t}
end

function polars_expr_trunc_div(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_trunc_div(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_trunc_rem(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_trunc_rem(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_truncate(expr, decimals)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_truncate(expr::Ptr{polars_expr_t}, decimals::UInt32, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_unique(expr)
    return @ccall gc_safe = true libpolars.polars_expr_unique(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_unique_counts(expr)
    return @ccall gc_safe = true libpolars.polars_expr_unique_counts(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_unique_stable(expr)
    return @ccall gc_safe = true libpolars.polars_expr_unique_stable(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_upper_bound(expr)
    return @ccall gc_safe = true libpolars.polars_expr_upper_bound(expr::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_value_counts(expr, sort, parallel, name, name_len, normalize)
    out = Ref{Ptr{polars_expr_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_expr_value_counts(expr::Ptr{polars_expr_t}, sort::Bool, parallel::Bool, name::Ptr{UInt8}, name_len::Csize_t, normalize::Bool, out::Ptr{Ptr{polars_expr_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_expr_var(expr, ddof)
    return @ccall gc_safe = true libpolars.polars_expr_var(expr::Ptr{polars_expr_t}, ddof::UInt8)::Ptr{polars_expr_t}
end

"""
    polars_expr_when_then(conds, vals, n, otherwise)

Chained `when(c1).then(v1).when(c2).then(v2)....otherwise(otherwise)`, given as two parallel expr-slices (`conds`/`vals`) plus a final `otherwise`. `n == 0` returns `otherwise` unchanged.
"""
function polars_expr_when_then(conds, vals, n, otherwise)
    return @ccall gc_safe = true libpolars.polars_expr_when_then(conds::Ptr{Ptr{polars_expr_t}}, vals::Ptr{Ptr{polars_expr_t}}, n::Csize_t, otherwise::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_when_then_otherwise(cond, then, otherwise)
    return @ccall gc_safe = true libpolars.polars_expr_when_then_otherwise(cond::Ptr{polars_expr_t}, then::Ptr{polars_expr_t}, otherwise::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

function polars_expr_x_log_y(x, y, base)
    return @ccall gc_safe = true libpolars.polars_expr_x_log_y(x::Ptr{polars_expr_t}, y::Ptr{polars_expr_t}, base::Cdouble)::Ptr{polars_expr_t}
end

function polars_expr_xor(a, b)
    return @ccall gc_safe = true libpolars.polars_expr_xor(a::Ptr{polars_expr_t}, b::Ptr{polars_expr_t})::Ptr{polars_expr_t}
end

"""
    polars_interrupt_queries()

Stops the queries that run on threads of their own, soon but not at once: polars looks now and then whether it should. They end with an error, and so do those that are started before all of them are over.

For Ctrl-C. In Python, polars has a signal handler for it, which Julia's own would never let run. The only other way to make polars stop is what it does itself when there is no space left on the disk.
"""
function polars_interrupt_queries()
    return @ccall gc_safe = true libpolars.polars_interrupt_queries()::Cvoid
end

"""
    polars_lazy_frame_bottom_k(df, k, exprs, nexprs, descending, maintain_order)

The `k` rows with the smallest values of `exprs`, see [[`polars_lazy_frame_top_k`](@ref)].
"""
function polars_lazy_frame_bottom_k(df, k, exprs, nexprs, descending, maintain_order)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_bottom_k(df::Ptr{polars_lazy_frame_t}, k::Csize_t, exprs::Ptr{Ptr{polars_expr_t}}, nexprs::Csize_t, descending::Ptr{Bool}, maintain_order::Bool)::Cvoid
end

function polars_lazy_frame_cache(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_cache(df::Ptr{polars_lazy_frame_t})::Cvoid
end

function polars_lazy_frame_clone(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_clone(df::Ptr{polars_lazy_frame_t})::Ptr{polars_lazy_frame_t}
end

function polars_lazy_frame_collect(df, engine)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_collect(df::Ptr{polars_lazy_frame_t}, engine::polars_engine_t, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_collect_all(frames, n, engine)

Collects the `n` `frames` at once, so that what they have in common is computed once. `out` receives an array of `n` frames. Each is the caller's, and the array itself is freed by [[`polars_dataframe_array_free`](@ref)].
"""
function polars_lazy_frame_collect_all(frames, n, engine)
    out = Ref{Ptr{Ptr{polars_dataframe_t}}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_collect_all(frames::Ptr{Ptr{polars_lazy_frame_t}}, n::Csize_t, engine::polars_engine_t, out::Ptr{Ptr{Ptr{polars_dataframe_t}}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_collect_all_async(frames, n, engine, notify, handle, out, out_err)

[[`polars_lazy_frame_collect_all`](@ref)](crate::dataframe::[`polars_lazy_frame_collect_all`](@ref)) on another thread, as [[`polars_lazy_frame_collect_async`](@ref)] is for a single query. `out` receives the array of `n` frames.
"""
function polars_lazy_frame_collect_all_async(frames, n, engine, notify, handle, out, out_err)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_collect_all_async(frames::Ptr{Ptr{polars_lazy_frame_t}}, n::Csize_t, engine::polars_engine_t, notify::CollectNotify, handle::Ptr{Cvoid}, out::Ptr{Ptr{Ptr{polars_dataframe_t}}}, out_err::Ptr{Ptr{polars_error_t}})::Ptr{polars_error_t}
end

"""
    polars_lazy_frame_collect_async(df, engine, notify, handle, out, out_err)

Starts `df` on another thread and returns at once. When the query is done, writes its result to `out` and null to `out_err`, or its error to `out_err`, then calls `notify(handle)`.

If this returns an error, the query was not started and `notify` is never called. Otherwise `out`, `out_err` and `handle` must stay valid until `notify` is called.
"""
function polars_lazy_frame_collect_async(df, engine, notify, handle, out, out_err)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_collect_async(df::Ptr{polars_lazy_frame_t}, engine::polars_engine_t, notify::CollectNotify, handle::Ptr{Cvoid}, out::Ptr{Ptr{polars_dataframe_t}}, out_err::Ptr{Ptr{polars_error_t}})::Ptr{polars_error_t}
end

"""
    polars_lazy_frame_collect_batches(df, engine, maintain_order, chunk_size)

Starts `df` on another thread, and returns at once with the handle to read its result from, with [[`polars_batches_next`](@ref)]. All batches but the last have `chunk_size` rows, or as many as polars likes if that is null.
"""
function polars_lazy_frame_collect_batches(df, engine, maintain_order, chunk_size)
    out = Ref{Ptr{polars_batches_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_collect_batches(df::Ptr{polars_lazy_frame_t}, engine::polars_engine_t, maintain_order::Bool, chunk_size::Ptr{Csize_t}, out::Ptr{Ptr{polars_batches_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_collect_schema(df)

Resolves the lazy frame's schema (without collecting it) and returns it as an [`ArrowSchema`](@ref) according to the Arrow C Data interface, wrapping the columns in a struct field the same way [`polars_dataframe_schema`](@ref) does. Unlike that function, this one is fallible (schema resolution can fail on an unresolved lazy plan) and so returns via out-param + [`polars_error_t`](@ref) rather than by value.
"""
function polars_lazy_frame_collect_schema(df)
    out = Ref{ArrowSchema}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_collect_schema(df::Ptr{polars_lazy_frame_t}, out::Ptr{ArrowSchema})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_concat(lfs, n, how)

`how` selects the concat mode.
"""
function polars_lazy_frame_concat(lfs, n, how)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_concat(lfs::Ptr{Ptr{polars_lazy_frame_t}}, n::Csize_t, how::polars_concat_how_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_concat_horizontal(lfs, n, strict)

The columns of all frames side by side. With `strict`, they need the same number of rows, otherwise the shorter ones are filled up with nulls.
"""
function polars_lazy_frame_concat_horizontal(lfs, n, strict)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_concat_horizontal(lfs::Ptr{Ptr{polars_lazy_frame_t}}, n::Csize_t, strict::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_count(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_count(df::Ptr{polars_lazy_frame_t})::Cvoid
end

function polars_lazy_frame_destroy(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_destroy(df::Ptr{polars_lazy_frame_t})::Cvoid
end

function polars_lazy_frame_drop(lf, names, lens, n, strict)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_drop(lf::Ptr{polars_lazy_frame_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, strict::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_drop_nans(lf, names, lens, n)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_drop_nans(lf::Ptr{polars_lazy_frame_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_drop_nulls(lf, names, lens, n)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_drop_nulls(lf::Ptr{polars_lazy_frame_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_explain(df, optimized, user, callback)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_explain(df::Ptr{polars_lazy_frame_t}, optimized::Bool, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

"""
    polars_lazy_frame_explain_all(frames, n, user, callback)

The optimized plan that [[`polars_lazy_frame_collect_all`](@ref)] runs for the `n` `frames`.
"""
function polars_lazy_frame_explain_all(frames, n, user, callback)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_explain_all(frames::Ptr{Ptr{polars_lazy_frame_t}}, n::Csize_t, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

"""
    polars_lazy_frame_explain_tree(df, optimized, user, callback)

The plan as a tree, in the text that [[`polars_lazy_frame_explain`](@ref)] writes.
"""
function polars_lazy_frame_explain_tree(df, optimized, user, callback)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_explain_tree(df::Ptr{polars_lazy_frame_t}, optimized::Bool, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

function polars_lazy_frame_explode(lf, names, lens, n, empty_as_null, keep_nulls)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_explode(lf::Ptr{polars_lazy_frame_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, empty_as_null::Bool, keep_nulls::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_fill_nan(df, value)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_fill_nan(df::Ptr{polars_lazy_frame_t}, value::Ptr{polars_expr_t})::Cvoid
end

"""
    polars_lazy_frame_fill_null(df, fill_value)

Fills every `null` value across all columns of `df` with `fill_value` (an expression, typically a `lit`). Distinct from [`polars_expr_fill_null`](@ref) (per-expression, inside `select`/`with_columns`).
"""
function polars_lazy_frame_fill_null(df, fill_value)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_fill_null(df::Ptr{polars_lazy_frame_t}, fill_value::Ptr{polars_expr_t})::Cvoid
end

function polars_lazy_frame_filter(df, expr)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_filter(df::Ptr{polars_lazy_frame_t}, expr::Ptr{polars_expr_t})::Cvoid
end

function polars_lazy_frame_group_by(df, exprs, nexprs, maintain_order)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_group_by(df::Ptr{polars_lazy_frame_t}, exprs::Ptr{Ptr{polars_expr_t}}, nexprs::Csize_t, maintain_order::Bool)::Ptr{polars_lazy_group_by_t}
end

function polars_lazy_frame_group_by_dynamic(df, index_expr, group_by_exprs, n_group_by, every, every_len, period, period_len, offset, offset_len, label, include_boundaries, closed_window, start_by)
    out = Ref{Ptr{polars_lazy_group_by_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_group_by_dynamic(df::Ptr{polars_lazy_frame_t}, index_expr::Ptr{polars_expr_t}, group_by_exprs::Ptr{Ptr{polars_expr_t}}, n_group_by::Csize_t, every::Ptr{UInt8}, every_len::Csize_t, period::Ptr{UInt8}, period_len::Csize_t, offset::Ptr{UInt8}, offset_len::Csize_t, label::polars_label_t, include_boundaries::Bool, closed_window::polars_closed_window_t, start_by::polars_start_by_t, out::Ptr{Ptr{polars_lazy_group_by_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_head(df, n)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_head(df::Ptr{polars_lazy_frame_t}, n::Csize_t)::Cvoid
end

function polars_lazy_frame_join(a, b, exprs_a, exprs_a_len, exprs_b, exprs_b_len, how, suffix, suffix_len, coalesce, validate, nulls_equal, maintain_order, slice_offset, slice_len)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_join(a::Ptr{polars_lazy_frame_t}, b::Ptr{polars_lazy_frame_t}, exprs_a::Ptr{Ptr{polars_expr_t}}, exprs_a_len::Csize_t, exprs_b::Ptr{Ptr{polars_expr_t}}, exprs_b_len::Csize_t, how::polars_join_type_t, suffix::Ptr{UInt8}, suffix_len::Csize_t, coalesce::polars_join_coalesce_t, validate::polars_join_validation_t, nulls_equal::Bool, maintain_order::polars_maintain_order_join_t, slice_offset::Ptr{Int64}, slice_len::Ptr{Csize_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_join_asof_with_coalesce(a, b, on_a, on_b, by_a, by_a_lens, by_a_len, by_b, by_b_lens, by_b_len, strategy, tolerance, tolerance_len, tolerance_int, tolerance_float, allow_eq, check_sortedness, suffix, suffix_len, nulls_equal, coalesce, maintain_order)

At most one of `tolerance` (a duration string, for temporal keys), `tolerance_int` and `tolerance_float` (in the unit of the keys) may be given; the others are null.
"""
function polars_lazy_frame_join_asof_with_coalesce(a, b, on_a, on_b, by_a, by_a_lens, by_a_len, by_b, by_b_lens, by_b_len, strategy, tolerance, tolerance_len, tolerance_int, tolerance_float, allow_eq, check_sortedness, suffix, suffix_len, nulls_equal, coalesce, maintain_order)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_join_asof_with_coalesce(a::Ptr{polars_lazy_frame_t}, b::Ptr{polars_lazy_frame_t}, on_a::Ptr{polars_expr_t}, on_b::Ptr{polars_expr_t}, by_a::Ptr{Ptr{UInt8}}, by_a_lens::Ptr{Csize_t}, by_a_len::Csize_t, by_b::Ptr{Ptr{UInt8}}, by_b_lens::Ptr{Csize_t}, by_b_len::Csize_t, strategy::polars_asof_strategy_t, tolerance::Ptr{UInt8}, tolerance_len::Csize_t, tolerance_int::Ptr{Int64}, tolerance_float::Ptr{Cdouble}, allow_eq::Bool, check_sortedness::Bool, suffix::Ptr{UInt8}, suffix_len::Csize_t, nulls_equal::Bool, coalesce::polars_join_coalesce_t, maintain_order::polars_maintain_order_join_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_join_where(a, b, predicates, n_predicates, suffix, suffix_len)

The same with `how: Inner`, the function that libpolars 0.18 has. Remove it once 0.19 is released.
"""
function polars_lazy_frame_join_where(a, b, predicates, n_predicates, suffix, suffix_len)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_join_where(a::Ptr{polars_lazy_frame_t}, b::Ptr{polars_lazy_frame_t}, predicates::Ptr{Ptr{polars_expr_t}}, n_predicates::Csize_t, suffix::Ptr{UInt8}, suffix_len::Csize_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_join_where_with_type(a, b, predicates, n_predicates, how, suffix, suffix_len)

Joins `a` and `b` on the rows for which all of the `predicates` hold, which are evaluated on the columns of both: those of `b` that `a` has too under their name with the suffix. `how` is for the rows without a match.
"""
function polars_lazy_frame_join_where_with_type(a, b, predicates, n_predicates, how, suffix, suffix_len)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_join_where_with_type(a::Ptr{polars_lazy_frame_t}, b::Ptr{polars_lazy_frame_t}, predicates::Ptr{Ptr{polars_expr_t}}, n_predicates::Csize_t, how::polars_join_type_t, suffix::Ptr{UInt8}, suffix_len::Csize_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_map_batches(lf, call, release, user, schema, validate, predicate_pushdown, projection_pushdown, slice_pushdown)

A frame that a Julia function makes of `lf`, all of it at once. `schema` is a frame with the names and types of its columns, of which the rows don't matter, or null if they are those of `lf`. A result with other columns is an error if `validate`.

With `predicate_pushdown`, `projection_pushdown` and `slice_pushdown`, polars may filter the rows, select columns or take the first rows before it calls the function. `release` is as in [[`polars_expr_map_columns`](@ref)].
"""
function polars_lazy_frame_map_batches(lf, call, release, user, schema, validate, predicate_pushdown, projection_pushdown, slice_pushdown)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_map_batches(lf::Ptr{polars_lazy_frame_t}, call::FrameUdfCallback, release::UdfRelease, user::Ptr{Cvoid}, schema::Ptr{polars_dataframe_t}, validate::Bool, predicate_pushdown::Bool, projection_pushdown::Bool, slice_pushdown::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_match_to_schema(df, schema, options, defaults, ignore_extra_columns)

Makes the columns of `df` those of `schema`, a frame whose rows don't matter. `options` and `defaults` have a value for each of its columns: whether to insert nulls if it is missing (1), for missing fields of structs (2), whether to ignore extra fields (4), and whether integers (8) and floats (16) may become larger ones. A column with a `default` that isn't null gets this expression if it is missing.
"""
function polars_lazy_frame_match_to_schema(df, schema, options, defaults, ignore_extra_columns)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_match_to_schema(df::Ptr{polars_lazy_frame_t}, schema::Ptr{polars_dataframe_t}, options::Ptr{UInt8}, defaults::Ptr{Ptr{polars_expr_t}}, ignore_extra_columns::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_max(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_max(df::Ptr{polars_lazy_frame_t})::Cvoid
end

function polars_lazy_frame_mean(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_mean(df::Ptr{polars_lazy_frame_t})::Cvoid
end

function polars_lazy_frame_median(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_median(df::Ptr{polars_lazy_frame_t})::Cvoid
end

"""
    polars_lazy_frame_merge_sorted(a, b, keys, lens, n_keys, maintain_order)

Merges two frames that are sorted by the columns `keys`. The result is sorted by them too.
"""
function polars_lazy_frame_merge_sorted(a, b, keys, lens, n_keys, maintain_order)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_merge_sorted(a::Ptr{polars_lazy_frame_t}, b::Ptr{polars_lazy_frame_t}, keys::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n_keys::Csize_t, maintain_order::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_min(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_min(df::Ptr{polars_lazy_frame_t})::Cvoid
end

function polars_lazy_frame_null_count(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_null_count(df::Ptr{polars_lazy_frame_t})::Cvoid
end

"""
    polars_lazy_frame_optimizations(df)

The optimizations of `df`, as a bit for each one: see [[`polars_lazy_frame_set_optimizations`](@ref)].
"""
function polars_lazy_frame_optimizations(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_optimizations(df::Ptr{polars_lazy_frame_t})::UInt32
end

function polars_lazy_frame_pivot(lf, on_names, on_lens, n_on, on_columns, index_names, index_lens, n_index, values_names, values_lens, n_values, agg, maintain_order, separator, separator_len, column_naming)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_pivot(lf::Ptr{polars_lazy_frame_t}, on_names::Ptr{Ptr{UInt8}}, on_lens::Ptr{Csize_t}, n_on::Csize_t, on_columns::Ptr{polars_dataframe_t}, index_names::Ptr{Ptr{UInt8}}, index_lens::Ptr{Csize_t}, n_index::Csize_t, values_names::Ptr{Ptr{UInt8}}, values_lens::Ptr{Csize_t}, n_values::Csize_t, agg::Ptr{polars_expr_t}, maintain_order::Bool, separator::Ptr{UInt8}, separator_len::Csize_t, column_naming::polars_pivot_column_naming_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_quantile(df, quantile, method)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_quantile(df::Ptr{polars_lazy_frame_t}, quantile::Ptr{polars_expr_t}, method::polars_quantile_method_t)::Cvoid
end

function polars_lazy_frame_rename(lf, existing, existing_lens, new_, new_lens, n, strict)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_rename(lf::Ptr{polars_lazy_frame_t}, existing::Ptr{Ptr{UInt8}}, existing_lens::Ptr{Csize_t}, new_::Ptr{Ptr{UInt8}}, new_lens::Ptr{Csize_t}, n::Csize_t, strict::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_reverse(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_reverse(df::Ptr{polars_lazy_frame_t})::Cvoid
end

function polars_lazy_frame_rolling(df, index_expr, group_by_exprs, n_group_by, period, period_len, offset, offset_len, closed_window)
    out = Ref{Ptr{polars_lazy_group_by_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_rolling(df::Ptr{polars_lazy_frame_t}, index_expr::Ptr{polars_expr_t}, group_by_exprs::Ptr{Ptr{polars_expr_t}}, n_group_by::Csize_t, period::Ptr{UInt8}, period_len::Csize_t, offset::Ptr{UInt8}, offset_len::Csize_t, closed_window::polars_closed_window_t, out::Ptr{Ptr{polars_lazy_group_by_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_scan_csv_with_format(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, has_header, separator, quote_char, comment_prefix, comment_prefix_len, skip_rows, skip_rows_after_header, null_value, null_value_len, missing_is_null, truncate_ragged_lines, try_parse_dates, infer_schema_length, ignore_errors, low_memory, rechunk, cache, glob, include_file_paths, include_file_paths_len, allow_missing_columns, schema_overrides, new_columns, new_column_lens, n_new_columns, encoding, skip_lines, eol_char, decimal_comma, raise_if_empty, null_values, null_value_lens, n_null_values, null_value_columns, null_value_column_lens, n_null_value_columns, schema, cloud_options)

The same without the options that came with 0.19, the function that libpolars 0.18 has. Remove it once 0.19 is released.
"""
function polars_lazy_frame_scan_csv_with_format(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, has_header, separator, quote_char, comment_prefix, comment_prefix_len, skip_rows, skip_rows_after_header, null_value, null_value_len, missing_is_null, truncate_ragged_lines, try_parse_dates, infer_schema_length, ignore_errors, low_memory, rechunk, cache, glob, include_file_paths, include_file_paths_len, allow_missing_columns, schema_overrides, new_columns, new_column_lens, n_new_columns, encoding, skip_lines, eol_char, decimal_comma, raise_if_empty, null_values, null_value_lens, n_null_values, null_value_columns, null_value_column_lens, n_null_value_columns, schema, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_scan_csv_with_format(paths::Ptr{Ptr{UInt8}}, path_lens::Ptr{Csize_t}, n_paths::Csize_t, data::Ptr{UInt8}, datalen::Csize_t, n_rows::Ptr{Csize_t}, row_index_name::Ptr{UInt8}, row_index_name_len::Csize_t, row_index_offset::UInt32, has_header::Bool, separator::UInt8, quote_char::Ptr{UInt8}, comment_prefix::Ptr{UInt8}, comment_prefix_len::Csize_t, skip_rows::Csize_t, skip_rows_after_header::Csize_t, null_value::Ptr{UInt8}, null_value_len::Csize_t, missing_is_null::Bool, truncate_ragged_lines::Bool, try_parse_dates::Bool, infer_schema_length::Ptr{Csize_t}, ignore_errors::Bool, low_memory::Bool, rechunk::Bool, cache::Bool, glob::Bool, include_file_paths::Ptr{UInt8}, include_file_paths_len::Csize_t, allow_missing_columns::Bool, schema_overrides::Ptr{polars_dataframe_t}, new_columns::Ptr{Ptr{UInt8}}, new_column_lens::Ptr{Csize_t}, n_new_columns::Csize_t, encoding::polars_csv_encoding_t, skip_lines::Csize_t, eol_char::UInt8, decimal_comma::Bool, raise_if_empty::Bool, null_values::Ptr{Ptr{UInt8}}, null_value_lens::Ptr{Csize_t}, n_null_values::Csize_t, null_value_columns::Ptr{Ptr{UInt8}}, null_value_column_lens::Ptr{Csize_t}, n_null_value_columns::Csize_t, schema::Ptr{polars_dataframe_t}, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_scan_csv_with_schema(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, has_header, separator, quote_char, comment_prefix, comment_prefix_len, skip_rows, skip_lines, skip_rows_after_header, eol_char, decimal_comma, null_value, null_value_len, null_values, null_value_lens, n_null_values, null_value_columns, null_value_column_lens, n_null_value_columns, empty_string_is_null, truncate_ragged_lines, try_parse_dates, infer_schema_length, infer_schema_files, ignore_errors, low_memory, glob, include_file_paths, include_file_paths_len, schema, schema_overrides, overrides_by_position, new_columns, new_column_lens, n_new_columns, encoding, raise_if_empty, ignore_extra_columns, insert_missing_columns, cloud_options)

Scans the CSV files at `n_paths` paths. If `n_paths` is 0, the contents of one file are at `data`. `null_values` take the place of `null_value`: those of all columns, or with as many `null_value_columns`, one for each of these. `schema` is an empty frame with the names and types of all columns, and `schema_overrides` one with those to change, whose names don't matter with `overrides_by_position`. `n_new_columns` names replace those of the first columns.
"""
function polars_lazy_frame_scan_csv_with_schema(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, has_header, separator, quote_char, comment_prefix, comment_prefix_len, skip_rows, skip_lines, skip_rows_after_header, eol_char, decimal_comma, null_value, null_value_len, null_values, null_value_lens, n_null_values, null_value_columns, null_value_column_lens, n_null_value_columns, empty_string_is_null, truncate_ragged_lines, try_parse_dates, infer_schema_length, infer_schema_files, ignore_errors, low_memory, glob, include_file_paths, include_file_paths_len, schema, schema_overrides, overrides_by_position, new_columns, new_column_lens, n_new_columns, encoding, raise_if_empty, ignore_extra_columns, insert_missing_columns, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_scan_csv_with_schema(paths::Ptr{Ptr{UInt8}}, path_lens::Ptr{Csize_t}, n_paths::Csize_t, data::Ptr{UInt8}, datalen::Csize_t, n_rows::Ptr{Csize_t}, row_index_name::Ptr{UInt8}, row_index_name_len::Csize_t, row_index_offset::UInt32, has_header::Bool, separator::UInt8, quote_char::Ptr{UInt8}, comment_prefix::Ptr{UInt8}, comment_prefix_len::Csize_t, skip_rows::Csize_t, skip_lines::Csize_t, skip_rows_after_header::Csize_t, eol_char::UInt8, decimal_comma::Bool, null_value::Ptr{UInt8}, null_value_len::Csize_t, null_values::Ptr{Ptr{UInt8}}, null_value_lens::Ptr{Csize_t}, n_null_values::Csize_t, null_value_columns::Ptr{Ptr{UInt8}}, null_value_column_lens::Ptr{Csize_t}, n_null_value_columns::Csize_t, empty_string_is_null::Bool, truncate_ragged_lines::Bool, try_parse_dates::Bool, infer_schema_length::Ptr{Csize_t}, infer_schema_files::Csize_t, ignore_errors::Bool, low_memory::Bool, glob::Bool, include_file_paths::Ptr{UInt8}, include_file_paths_len::Csize_t, schema::Ptr{polars_dataframe_t}, schema_overrides::Ptr{polars_dataframe_t}, overrides_by_position::Bool, new_columns::Ptr{Ptr{UInt8}}, new_column_lens::Ptr{Csize_t}, n_new_columns::Csize_t, encoding::polars_csv_encoding_t, raise_if_empty::Bool, ignore_extra_columns::Bool, insert_missing_columns::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_scan_ipc_sources(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, rechunk, cache, glob, include_file_paths, include_file_paths_len, hive_partitioning, allow_missing_columns, allow_extra_columns, cloud_options)

Scans the IPC files at `n_paths` paths. If `paths` is null, the file is the `datalen` bytes in memory at `data`.
"""
function polars_lazy_frame_scan_ipc_sources(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, rechunk, cache, glob, include_file_paths, include_file_paths_len, hive_partitioning, allow_missing_columns, allow_extra_columns, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_scan_ipc_sources(paths::Ptr{Ptr{UInt8}}, path_lens::Ptr{Csize_t}, n_paths::Csize_t, data::Ptr{UInt8}, datalen::Csize_t, n_rows::Ptr{Csize_t}, row_index_name::Ptr{UInt8}, row_index_name_len::Csize_t, row_index_offset::UInt32, rechunk::Bool, cache::Bool, glob::Bool, include_file_paths::Ptr{UInt8}, include_file_paths_len::Csize_t, hive_partitioning::Ptr{Bool}, allow_missing_columns::Bool, allow_extra_columns::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_scan_lines(paths, path_lens, n_paths, data, datalen, name, name_len, n_rows, row_index_name, row_index_name_len, row_index_offset, glob, include_file_paths, include_file_paths_len, cloud_options)

Scans the text files at `n_paths` paths, with a row for each line in the column `name`. If `paths` is null, the file is the `datalen` bytes in memory at `data`.
"""
function polars_lazy_frame_scan_lines(paths, path_lens, n_paths, data, datalen, name, name_len, n_rows, row_index_name, row_index_name_len, row_index_offset, glob, include_file_paths, include_file_paths_len, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_scan_lines(paths::Ptr{Ptr{UInt8}}, path_lens::Ptr{Csize_t}, n_paths::Csize_t, data::Ptr{UInt8}, datalen::Csize_t, name::Ptr{UInt8}, name_len::Csize_t, n_rows::Ptr{Csize_t}, row_index_name::Ptr{UInt8}, row_index_name_len::Csize_t, row_index_offset::UInt32, glob::Bool, include_file_paths::Ptr{UInt8}, include_file_paths_len::Csize_t, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_scan_ndjson_with_options(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, infer_schema_length, ignore_errors, low_memory, rechunk, include_file_paths, include_file_paths_len, schema, schema_overrides, cloud_options)

Scans the NDJSON files at `n_paths` paths. If `paths` is null, the file is the `datalen` bytes in memory at `data`. `schema` and `schema_overrides` are frames whose columns have the names and types to read the file as, or null: the first for all of its columns, the second for some of them. Their rows don't matter.
"""
function polars_lazy_frame_scan_ndjson_with_options(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, infer_schema_length, ignore_errors, low_memory, rechunk, include_file_paths, include_file_paths_len, schema, schema_overrides, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_scan_ndjson_with_options(paths::Ptr{Ptr{UInt8}}, path_lens::Ptr{Csize_t}, n_paths::Csize_t, data::Ptr{UInt8}, datalen::Csize_t, n_rows::Ptr{Csize_t}, row_index_name::Ptr{UInt8}, row_index_name_len::Csize_t, row_index_offset::UInt32, infer_schema_length::Ptr{Csize_t}, ignore_errors::Bool, low_memory::Bool, rechunk::Bool, include_file_paths::Ptr{UInt8}, include_file_paths_len::Csize_t, schema::Ptr{polars_dataframe_t}, schema_overrides::Ptr{polars_dataframe_t}, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_scan_parquet_sources(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, parallel, low_memory, rechunk, cache, glob, use_statistics, allow_missing_columns, allow_extra_columns, include_file_paths, include_file_paths_len, hive_partitioning, cast_policy, cloud_options)

Scans the Parquet files at `n_paths` paths. If `paths` is null, the file is the `datalen` bytes in memory at `data`.
"""
function polars_lazy_frame_scan_parquet_sources(paths, path_lens, n_paths, data, datalen, n_rows, row_index_name, row_index_name_len, row_index_offset, parallel, low_memory, rechunk, cache, glob, use_statistics, allow_missing_columns, allow_extra_columns, include_file_paths, include_file_paths_len, hive_partitioning, cast_policy, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_scan_parquet_sources(paths::Ptr{Ptr{UInt8}}, path_lens::Ptr{Csize_t}, n_paths::Csize_t, data::Ptr{UInt8}, datalen::Csize_t, n_rows::Ptr{Csize_t}, row_index_name::Ptr{UInt8}, row_index_name_len::Csize_t, row_index_offset::UInt32, parallel::polars_parquet_parallel_strategy_t, low_memory::Bool, rechunk::Bool, cache::Bool, glob::Bool, use_statistics::Bool, allow_missing_columns::Bool, allow_extra_columns::Bool, include_file_paths::Ptr{UInt8}, include_file_paths_len::Csize_t, hive_partitioning::Ptr{Bool}, cast_policy::Ptr{polars_cast_columns_policy_t}, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_scan_set_hidden_prefixes(lf, prefixes, lens, n)

Leaves out the files and folders whose names start with one of the `n` `prefixes` when a scan looks for files itself, in a folder or by a pattern.
"""
function polars_lazy_frame_scan_set_hidden_prefixes(lf, prefixes, lens, n)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_scan_set_hidden_prefixes(lf::Ptr{polars_lazy_frame_t}, prefixes::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_scan_set_hive_types(lf, schema, try_parse_dates)

Sets the types of the partition columns of a hive partitioned dataset, for a scan of Parquet or IPC files. `schema` is a frame with these columns, or null, and `try_parse_dates` whether to look for dates and times in the columns that it doesn't have.
"""
function polars_lazy_frame_scan_set_hive_types(lf, schema, try_parse_dates)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_scan_set_hive_types(lf::Ptr{polars_lazy_frame_t}, schema::Ptr{polars_dataframe_t}, try_parse_dates::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_scan_set_parquet_schema(lf, schema)

Sets the columns that the files of `lf`, a scan of Parquet files, have. `schema` is a frame of which the rows don't matter.
"""
function polars_lazy_frame_scan_set_parquet_schema(lf, schema)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_scan_set_parquet_schema(lf::Ptr{polars_lazy_frame_t}, schema::Ptr{polars_dataframe_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_select(df, exprs, nexprs)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_select(df::Ptr{polars_lazy_frame_t}, exprs::Ptr{Ptr{polars_expr_t}}, nexprs::Csize_t)::Cvoid
end

"""
    polars_lazy_frame_set_optimizations(df, on)

Turns each of these optimizations on or off, by its bit from the lowest: predicate pushdown, projection pushdown, simplify expression, slice pushdown, common subplan elimination, common subexpression elimination, cluster with columns, check order observe, fast projection, sort collapse, pre-partition hive, join order, row estimate.
"""
function polars_lazy_frame_set_optimizations(df, on)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_set_optimizations(df::Ptr{polars_lazy_frame_t}, on::UInt32)::Cvoid
end

"""
    polars_lazy_frame_set_sorted(df, names, lens, n, descending, nulls_last)

Tells polars that the frame is sorted by each of the `names` columns, without checking it.
"""
function polars_lazy_frame_set_sorted(df, names, lens, n, descending, nulls_last)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_set_sorted(df::Ptr{polars_lazy_frame_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, descending::Bool, nulls_last::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_sink_csv(lf, path, pathlen, include_header, include_bom, separator, quote_char, null_value, null_value_len, line_terminator, line_terminator_len, quote_style, date_format, date_format_len, time_format, time_format_len, datetime_format, datetime_format_len, float_precision, decimal_comma, compression, compression_level, mkdir, maintain_order, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_sink_csv(lf::Ptr{polars_lazy_frame_t}, path::Ptr{UInt8}, pathlen::Csize_t, include_header::Bool, include_bom::Bool, separator::UInt8, quote_char::UInt8, null_value::Ptr{UInt8}, null_value_len::Csize_t, line_terminator::Ptr{UInt8}, line_terminator_len::Csize_t, quote_style::polars_quote_style_t, date_format::Ptr{UInt8}, date_format_len::Csize_t, time_format::Ptr{UInt8}, time_format_len::Csize_t, datetime_format::Ptr{UInt8}, datetime_format_len::Csize_t, float_precision::Ptr{Csize_t}, decimal_comma::Bool, compression::polars_csv_compression_t, compression_level::Ptr{UInt32}, mkdir::Bool, maintain_order::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_sink_csv_partitioned(lf, base_path, base_pathlen, keys, n_keys, include_keys, max_rows_per_file, approximate_bytes_per_file, include_header, include_bom, separator, quote_char, null_value, null_value_len, line_terminator, line_terminator_len, quote_style, date_format, date_format_len, time_format, time_format_len, datetime_format, datetime_format_len, float_precision, decimal_comma, compression, compression_level, maintain_order, cloud_options)

`sink_csv` into one file for each partition, as `sink_parquet_partitioned`.
"""
function polars_lazy_frame_sink_csv_partitioned(lf, base_path, base_pathlen, keys, n_keys, include_keys, max_rows_per_file, approximate_bytes_per_file, include_header, include_bom, separator, quote_char, null_value, null_value_len, line_terminator, line_terminator_len, quote_style, date_format, date_format_len, time_format, time_format_len, datetime_format, datetime_format_len, float_precision, decimal_comma, compression, compression_level, maintain_order, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_sink_csv_partitioned(lf::Ptr{polars_lazy_frame_t}, base_path::Ptr{UInt8}, base_pathlen::Csize_t, keys::Ptr{Ptr{polars_expr_t}}, n_keys::Csize_t, include_keys::Bool, max_rows_per_file::Ptr{UInt64}, approximate_bytes_per_file::Ptr{UInt64}, include_header::Bool, include_bom::Bool, separator::UInt8, quote_char::UInt8, null_value::Ptr{UInt8}, null_value_len::Csize_t, line_terminator::Ptr{UInt8}, line_terminator_len::Csize_t, quote_style::polars_quote_style_t, date_format::Ptr{UInt8}, date_format_len::Csize_t, time_format::Ptr{UInt8}, time_format_len::Csize_t, datetime_format::Ptr{UInt8}, datetime_format_len::Csize_t, float_precision::Ptr{Csize_t}, decimal_comma::Bool, compression::polars_csv_compression_t, compression_level::Ptr{UInt32}, maintain_order::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_sink_ipc(lf, path, pathlen, compression, compression_level, record_batch_size, mkdir, maintain_order, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_sink_ipc(lf::Ptr{polars_lazy_frame_t}, path::Ptr{UInt8}, pathlen::Csize_t, compression::polars_ipc_compression_t, compression_level::Ptr{Int32}, record_batch_size::Ptr{Csize_t}, mkdir::Bool, maintain_order::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_sink_ipc_partitioned(lf, base_path, base_pathlen, keys, n_keys, include_keys, max_rows_per_file, approximate_bytes_per_file, compression, compression_level, record_batch_size, maintain_order, cloud_options)

`sink_ipc` into one file for each partition, as `sink_parquet_partitioned`.
"""
function polars_lazy_frame_sink_ipc_partitioned(lf, base_path, base_pathlen, keys, n_keys, include_keys, max_rows_per_file, approximate_bytes_per_file, compression, compression_level, record_batch_size, maintain_order, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_sink_ipc_partitioned(lf::Ptr{polars_lazy_frame_t}, base_path::Ptr{UInt8}, base_pathlen::Csize_t, keys::Ptr{Ptr{polars_expr_t}}, n_keys::Csize_t, include_keys::Bool, max_rows_per_file::Ptr{UInt64}, approximate_bytes_per_file::Ptr{UInt64}, compression::polars_ipc_compression_t, compression_level::Ptr{Int32}, record_batch_size::Ptr{Csize_t}, maintain_order::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_sink_ndjson(lf, path, pathlen, mkdir, maintain_order, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_sink_ndjson(lf::Ptr{polars_lazy_frame_t}, path::Ptr{UInt8}, pathlen::Csize_t, mkdir::Bool, maintain_order::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_sink_ndjson_partitioned(lf, base_path, base_pathlen, keys, n_keys, include_keys, max_rows_per_file, approximate_bytes_per_file, maintain_order, cloud_options)

`sink_ndjson` into one file for each partition, as `sink_parquet_partitioned`.
"""
function polars_lazy_frame_sink_ndjson_partitioned(lf, base_path, base_pathlen, keys, n_keys, include_keys, max_rows_per_file, approximate_bytes_per_file, maintain_order, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_sink_ndjson_partitioned(lf::Ptr{polars_lazy_frame_t}, base_path::Ptr{UInt8}, base_pathlen::Csize_t, keys::Ptr{Ptr{polars_expr_t}}, n_keys::Csize_t, include_keys::Bool, max_rows_per_file::Ptr{UInt64}, approximate_bytes_per_file::Ptr{UInt64}, maintain_order::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_sink_parquet(lf, path, pathlen, compression, compression_level, statistics, row_group_size, data_page_size, mkdir, maintain_order, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_sink_parquet(lf::Ptr{polars_lazy_frame_t}, path::Ptr{UInt8}, pathlen::Csize_t, compression::polars_parquet_compression_t, compression_level::Ptr{Int32}, statistics::Bool, row_group_size::Ptr{Csize_t}, data_page_size::Ptr{Csize_t}, mkdir::Bool, maintain_order::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_sink_parquet_partitioned(lf, base_path, base_pathlen, keys, n_keys, include_keys, max_rows_per_file, approximate_bytes_per_file, compression, compression_level, statistics, row_group_size, data_page_size, maintain_order, cloud_options)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_sink_parquet_partitioned(lf::Ptr{polars_lazy_frame_t}, base_path::Ptr{UInt8}, base_pathlen::Csize_t, keys::Ptr{Ptr{polars_expr_t}}, n_keys::Csize_t, include_keys::Bool, max_rows_per_file::Ptr{UInt64}, approximate_bytes_per_file::Ptr{UInt64}, compression::polars_parquet_compression_t, compression_level::Ptr{Int32}, statistics::Bool, row_group_size::Ptr{Csize_t}, data_page_size::Ptr{Csize_t}, maintain_order::Bool, cloud_options::Ptr{polars_cloud_options_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_sink_set_compression(lf, compression, compression_level)

Makes `lf`, a query that writes CSV or NDJSON files, compress them.
"""
function polars_lazy_frame_sink_set_compression(lf, compression, compression_level)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_sink_set_compression(lf::Ptr{polars_lazy_frame_t}, compression::polars_csv_compression_t, compression_level::Ptr{UInt32})::Ptr{polars_error_t}
end

"""
    polars_lazy_frame_sink_set_float_scientific(lf, scientific)

Makes `lf`, a query that writes CSV files, write all floats in scientific notation, or none.
"""
function polars_lazy_frame_sink_set_float_scientific(lf, scientific)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_sink_set_float_scientific(lf::Ptr{polars_lazy_frame_t}, scientific::Bool)::Ptr{polars_error_t}
end

"""
    polars_lazy_frame_sink_set_metadata(lf, keys, key_lens, values, value_lens, n)

Makes `lf`, a query that writes Parquet files, add `n` pairs to the metadata of the files.
"""
function polars_lazy_frame_sink_set_metadata(lf, keys, key_lens, values, value_lens, n)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_sink_set_metadata(lf::Ptr{polars_lazy_frame_t}, keys::Ptr{Ptr{UInt8}}, key_lens::Ptr{Csize_t}, values::Ptr{Ptr{UInt8}}, value_lens::Ptr{Csize_t}, n::Csize_t)::Ptr{polars_error_t}
end

function polars_lazy_frame_slice(df, offset, len)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_slice(df::Ptr{polars_lazy_frame_t}, offset::Int64, len::Csize_t)::Cvoid
end

"""
    polars_lazy_frame_sort_nulls_last(df, exprs, nexprs, descending, nulls_last, maintain_order)

`descending` and `nulls_last` have a value for each of the `exprs`.
"""
function polars_lazy_frame_sort_nulls_last(df, exprs, nexprs, descending, nulls_last, maintain_order)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_sort_nulls_last(df::Ptr{polars_lazy_frame_t}, exprs::Ptr{Ptr{polars_expr_t}}, nexprs::Csize_t, descending::Ptr{Bool}, nulls_last::Ptr{Bool}, maintain_order::Bool)::Cvoid
end

function polars_lazy_frame_std(df, ddof)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_std(df::Ptr{polars_lazy_frame_t}, ddof::UInt8)::Cvoid
end

"""
    polars_lazy_frame_sum(df)

Reductions of a whole frame, and the like.
"""
function polars_lazy_frame_sum(df)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_sum(df::Ptr{polars_lazy_frame_t})::Cvoid
end

function polars_lazy_frame_tail(df, n)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_tail(df::Ptr{polars_lazy_frame_t}, n::Csize_t)::Cvoid
end

"""
    polars_lazy_frame_top_k(df, k, exprs, nexprs, descending, maintain_order)

The `k` rows with the largest values of `exprs`. polars puts nulls last here, whatever the options say.
"""
function polars_lazy_frame_top_k(df, k, exprs, nexprs, descending, maintain_order)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_top_k(df::Ptr{polars_lazy_frame_t}, k::Csize_t, exprs::Ptr{Ptr{polars_expr_t}}, nexprs::Csize_t, descending::Ptr{Bool}, maintain_order::Bool)::Cvoid
end

function polars_lazy_frame_unique(lf, names, lens, n, keep, maintain_order)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_unique(lf::Ptr{polars_lazy_frame_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, keep::polars_unique_keep_t, maintain_order::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_frame_unique_by_exprs(lf, exprs, n, keep, maintain_order)

As [`polars_lazy_frame_unique`](@ref), but for expressions, which can be selectors.
"""
function polars_lazy_frame_unique_by_exprs(lf, exprs, n, keep, maintain_order)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_unique_by_exprs(lf::Ptr{polars_lazy_frame_t}, exprs::Ptr{Ptr{polars_expr_t}}, n::Csize_t, keep::polars_unique_keep_t, maintain_order::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_unnest(lf, names, lens, n, separator, separator_len)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_unnest(lf::Ptr{polars_lazy_frame_t}, names::Ptr{Ptr{UInt8}}, lens::Ptr{Csize_t}, n::Csize_t, separator::Ptr{UInt8}, separator_len::Csize_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_unpivot(lf, index_names, index_lens, n_index, on_names, on_lens, n_on, variable_name, variable_name_len, value_name, value_name_len)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_unpivot(lf::Ptr{polars_lazy_frame_t}, index_names::Ptr{Ptr{UInt8}}, index_lens::Ptr{Csize_t}, n_index::Csize_t, on_names::Ptr{Ptr{UInt8}}, on_lens::Ptr{Csize_t}, n_on::Csize_t, variable_name::Ptr{UInt8}, variable_name_len::Csize_t, value_name::Ptr{UInt8}, value_name_len::Csize_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_frame_var(df, ddof)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_var(df::Ptr{polars_lazy_frame_t}, ddof::UInt8)::Cvoid
end

function polars_lazy_frame_with_columns(df, exprs, nexprs)
    return @ccall gc_safe = true libpolars.polars_lazy_frame_with_columns(df::Ptr{polars_lazy_frame_t}, exprs::Ptr{Ptr{polars_expr_t}}, nexprs::Csize_t)::Cvoid
end

function polars_lazy_frame_with_row_index(lf, name, name_len, offset, has_offset)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_frame_with_row_index(lf::Ptr{polars_lazy_frame_t}, name::Ptr{UInt8}, name_len::Csize_t, offset::Int64, has_offset::Bool, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_lazy_group_by_agg(gb, exprs, nexprs)
    return @ccall gc_safe = true libpolars.polars_lazy_group_by_agg(gb::Ptr{polars_lazy_group_by_t}, exprs::Ptr{Ptr{polars_expr_t}}, nexprs::Csize_t)::Ptr{polars_lazy_frame_t}
end

function polars_lazy_group_by_destroy(gb)
    return @ccall gc_safe = true libpolars.polars_lazy_group_by_destroy(gb::Ptr{polars_lazy_group_by_t})::Cvoid
end

"""
    polars_lazy_group_by_having(gb, predicate)

Keeps the groups for which `predicate` is true, also after earlier ones.
"""
function polars_lazy_group_by_having(gb, predicate)
    return @ccall gc_safe = true libpolars.polars_lazy_group_by_having(gb::Ptr{polars_lazy_group_by_t}, predicate::Ptr{polars_expr_t})::Ptr{polars_lazy_group_by_t}
end

"""
    polars_lazy_group_by_head(gb, n)

Returns the first `n` rows of each group.
"""
function polars_lazy_group_by_head(gb, n)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_group_by_head(gb::Ptr{polars_lazy_group_by_t}, n::Csize_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_group_by_map_groups(gb, call, release, user, schema)

The rows that a Julia function makes of each group, one after the other. `schema` is a frame with the names and types of their columns, of which the rows don't matter, or null if they are those of the rows that are grouped. `release` is as in [[`polars_expr_map_columns`](@ref)].
"""
function polars_lazy_group_by_map_groups(gb, call, release, user, schema)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_group_by_map_groups(gb::Ptr{polars_lazy_group_by_t}, call::FrameUdfCallback, release::UdfRelease, user::Ptr{Cvoid}, schema::Ptr{polars_dataframe_t}, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_lazy_group_by_tail(gb, n)

Returns the last `n` rows of each group.
"""
function polars_lazy_group_by_tail(gb, n)
    out = Ref{Ptr{polars_lazy_frame_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_lazy_group_by_tail(gb::Ptr{polars_lazy_group_by_t}, n::Csize_t, out::Ptr{Ptr{polars_lazy_frame_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_memory_in_use()

The memory polars holds at the moment, in bytes.
"""
function polars_memory_in_use()
    return @ccall gc_safe = true libpolars.polars_memory_in_use()::Csize_t
end

"""
    polars_read_parquet_metadata(path, path_len, data, datalen)

The pairs in the metadata of a Parquet file, as a frame with the columns `key` and `value`. The file is at `path`, or if that is null, it is the `datalen` bytes at `data`.
"""
function polars_read_parquet_metadata(path, path_len, data, datalen)
    out = Ref{Ptr{polars_dataframe_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_read_parquet_metadata(path::Ptr{UInt8}, path_len::Csize_t, data::Ptr{UInt8}, datalen::Csize_t, out::Ptr{Ptr{polars_dataframe_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_series_chunk_lengths(series, lengths, n)

The number of chunks of `series`. Writes the lengths of the first `n` to `lengths`.
"""
function polars_series_chunk_lengths(series, lengths, n)
    return @ccall gc_safe = true libpolars.polars_series_chunk_lengths(series::Ptr{polars_series_t}, lengths::Ptr{Csize_t}, n::Csize_t)::Csize_t
end

function polars_series_destroy(series)
    return @ccall gc_safe = true libpolars.polars_series_destroy(series::Ptr{polars_series_t})::Cvoid
end

"""
    polars_series_enum_categories(series)

The categories of an Enum, in order.
"""
function polars_series_enum_categories(series)
    out = Ref{Ptr{polars_series_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_enum_categories(series::Ptr{polars_series_t}, out::Ptr{Ptr{polars_series_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_series_equals(a, b, check_dtypes, check_names, null_equal)

Whether two series have the same values and, if asked for, the same type and name.
"""
function polars_series_equals(a, b, check_dtypes, check_names, null_equal)
    out = Ref{Bool}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_equals(a::Ptr{polars_series_t}, b::Ptr{polars_series_t}, check_dtypes::Bool, check_names::Bool, null_equal::Bool, out::Ptr{Bool})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_series_export_carray(series)

Exports the series' data as a single Arrow C Data Interface [`ArrowArray`](@ref), collapsing the series to one chunk first if necessary. The returned [`ArrowArray`](@ref) is self-contained (owns its buffers via the release callback) and can outlive `series` -- the caller takes ownership and must eventually invoke `.release` exactly once.
"""
function polars_series_export_carray(series)
    out = Ref{ArrowArray}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_export_carray(series::Ptr{polars_series_t}, out::Ptr{ArrowArray})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get(series, index)
    out = Ref{Ptr{polars_value_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{Ptr{polars_value_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_bool(series, index)
    out = Ref{Bool}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_bool(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{Bool})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_f32(series, index)
    out = Ref{Cfloat}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_f32(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{Cfloat})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_f64(series, index)
    out = Ref{Cdouble}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_f64(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{Cdouble})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_i16(series, index)
    out = Ref{Int16}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_i16(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{Int16})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_i32(series, index)
    out = Ref{Int32}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_i32(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{Int32})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_i64(series, index)
    out = Ref{Int64}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_i64(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{Int64})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_i8(series, index)
    out = Ref{Int8}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_i8(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{Int8})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_u16(series, index)
    out = Ref{UInt16}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_u16(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{UInt16})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_u32(series, index)
    out = Ref{UInt32}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_u32(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{UInt32})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_u64(series, index)
    out = Ref{UInt64}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_u64(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{UInt64})::Ptr{polars_error_t})
    return out[]
end

function polars_series_get_u8(series, index)
    out = Ref{UInt8}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_get_u8(series::Ptr{polars_series_t}, index::Csize_t, out::Ptr{UInt8})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_series_is_null(series, index)

Returns whether or not the value at index `index` is null, return false if the index is out of bounds.
"""
function polars_series_is_null(series, index)
    return @ccall gc_safe = true libpolars.polars_series_is_null(series::Ptr{polars_series_t}, index::Csize_t)::Bool
end

function polars_series_length(series)
    return @ccall gc_safe = true libpolars.polars_series_length(series::Ptr{polars_series_t})::Csize_t
end

"""
    polars_series_name(series, out)

Borrowed pointer into the series' name, valid only as long as `series` is alive.
"""
function polars_series_name(series, out)
    return @ccall gc_safe = true libpolars.polars_series_name(series::Ptr{polars_series_t}, out::Ptr{Ptr{UInt8}})::Csize_t
end

"""
    polars_series_new_primitive(value_type, values, valid, len)

A numeric or Boolean series copied from the caller's memory. `valid` has one byte per value, zero for a null; it is itself null if there are no nulls.

It has to be a copy, because a function may reuse its output buffer for the next call.

This exists because an aggregation calls the function once per group, and a round trip through Arrow costs far more than copying a few values.
"""
function polars_series_new_primitive(value_type, values, valid, len)
    out = Ref{Ptr{polars_series_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_new_primitive(value_type::polars_value_type_t, values::Ptr{Cvoid}, valid::Ptr{Bool}, len::Csize_t, out::Ptr{Ptr{polars_series_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_series_null_count(series)
    return @ccall gc_safe = true libpolars.polars_series_null_count(series::Ptr{polars_series_t})::Csize_t
end

function polars_series_schema(series)
    out = Ref{ArrowSchema}()
    polars_error(@ccall gc_safe = true libpolars.polars_series_schema(series::Ptr{polars_series_t}, out::Ptr{ArrowSchema})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_series_slice(series, offset, length)

Returns a new owned series holding a zero-copy (Arc-refcount clone) slice of `length` elements starting at `offset`.
"""
function polars_series_slice(series, offset, length)
    return @ccall gc_safe = true libpolars.polars_series_slice(series::Ptr{polars_series_t}, offset::Int64, length::Csize_t)::Ptr{polars_series_t}
end

function polars_series_type(series)
    return @ccall gc_safe = true libpolars.polars_series_type(series::Ptr{polars_series_t})::polars_value_type_t
end

"""
    polars_set_random_seed(seed)

Sets the seed for everything random that has no seed of its own.
"""
function polars_set_random_seed(seed)
    return @ccall gc_safe = true libpolars.polars_set_random_seed(seed::UInt64)::Ptr{polars_error_t}
end

"""
    polars_thread_pool_size()

The number of threads that run queries.
"""
function polars_thread_pool_size()
    out = Ref{Csize_t}()
    polars_error(@ccall gc_safe = true libpolars.polars_thread_pool_size(out::Ptr{Csize_t})::Ptr{polars_error_t})
    return out[]
end

function polars_value_binary_get(value, user, callback)
    return @ccall gc_safe = true libpolars.polars_value_binary_get(value::Ptr{polars_value_t}, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

"""
    polars_value_date_get(value)

Get the underlying int32 (days since UNIX epoch) for this date value.
"""
function polars_value_date_get(value)
    out = Ref{Int32}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_date_get(value::Ptr{polars_value_t}, out::Ptr{Int32})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_value_datetime_get(value)

Get the underlying int64 for this datetime value.
"""
function polars_value_datetime_get(value)
    out = Ref{Int64}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_datetime_get(value::Ptr{polars_value_t}, out::Ptr{Int64})::Ptr{polars_error_t})
    return out[]
end

function polars_value_destroy(value)
    return @ccall gc_safe = true libpolars.polars_value_destroy(value::Ptr{polars_value_t})::Cvoid
end

"""
    polars_value_duration_get(value)

Get the underlying int64 for this duration value.
"""
function polars_value_duration_get(value)
    out = Ref{Int64}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_duration_get(value::Ptr{polars_value_t}, out::Ptr{Int64})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_bool(value)
    out = Ref{Bool}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_bool(value::Ptr{polars_value_t}, out::Ptr{Bool})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_value_get_f32(value)

Returns the value of a Float32, or of a Float16, for which C has no type.
"""
function polars_value_get_f32(value)
    out = Ref{Cfloat}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_f32(value::Ptr{polars_value_t}, out::Ptr{Cfloat})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_f64(value)
    out = Ref{Cdouble}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_f64(value::Ptr{polars_value_t}, out::Ptr{Cdouble})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_i16(value)
    out = Ref{Int16}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_i16(value::Ptr{polars_value_t}, out::Ptr{Int16})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_i32(value)
    out = Ref{Int32}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_i32(value::Ptr{polars_value_t}, out::Ptr{Int32})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_i64(value)
    out = Ref{Int64}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_i64(value::Ptr{polars_value_t}, out::Ptr{Int64})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_i8(value)
    out = Ref{Int8}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_i8(value::Ptr{polars_value_t}, out::Ptr{Int8})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_value_get_int128(value)

Returns the value of a 128-bit integer, or that of a Decimal without its decimal point.
"""
function polars_value_get_int128(value)
    out = Ref{polars_int128_t}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_int128(value::Ptr{polars_value_t}, out::Ptr{polars_int128_t})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_u16(value)
    out = Ref{UInt16}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_u16(value::Ptr{polars_value_t}, out::Ptr{UInt16})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_u32(value)
    out = Ref{UInt32}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_u32(value::Ptr{polars_value_t}, out::Ptr{UInt32})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_u64(value)
    out = Ref{UInt64}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_u64(value::Ptr{polars_value_t}, out::Ptr{UInt64})::Ptr{polars_error_t})
    return out[]
end

function polars_value_get_u8(value)
    out = Ref{UInt8}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_get_u8(value::Ptr{polars_value_t}, out::Ptr{UInt8})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_value_list_get(value)

Returns the value as a Series when the dtype of the value is a list, an array or a map, whose series has a struct for each entry.
"""
function polars_value_list_get(value)
    out = Ref{Ptr{polars_series_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_list_get(value::Ptr{polars_value_t}, out::Ptr{Ptr{polars_series_t}})::Ptr{polars_error_t})
    return out[]
end

function polars_value_string_get(value, user, callback)
    return @ccall gc_safe = true libpolars.polars_value_string_get(value::Ptr{polars_value_t}, user::Ptr{Cvoid}, callback::IOCallback)::Ptr{polars_error_t}
end

"""
    polars_value_struct_get(value, fieldidx)

Returns the value of struct field `fieldidx`. The result owns its data (see [`polars_value_t`](@ref)), so it may outlive `value` and be destroyed in any order relative to it.
"""
function polars_value_struct_get(value, fieldidx)
    out = Ref{Ptr{polars_value_t}}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_struct_get(value::Ptr{polars_value_t}, fieldidx::Csize_t, out::Ptr{Ptr{polars_value_t}})::Ptr{polars_error_t})
    return out[]
end

"""
    polars_value_time_get(value)

Get the underlying int64 for this time value. `DataType::Time` is always nanoseconds since midnight (unlike Datetime/Duration, it carries no `TimeUnit`), so there is no companion [`polars_value_time_unit`](@ref)-style call for it.
"""
function polars_value_time_get(value)
    out = Ref{Int64}()
    polars_error(@ccall gc_safe = true libpolars.polars_value_time_get(value::Ptr{polars_value_t}, out::Ptr{Int64})::Ptr{polars_error_t})
    return out[]
end

function polars_value_time_unit(value)
    return @ccall gc_safe = true libpolars.polars_value_time_unit(value::Ptr{polars_value_t})::polars_time_unit_t
end

"""
    polars_value_time_zone(value, out)

Borrowed pointer into this datetime value's timezone name, valid as long as `value` is alive. Returns 0 (and leaves `out` unwritten) for a naive datetime or any non-datetime value.
"""
function polars_value_time_zone(value, out)
    return @ccall gc_safe = true libpolars.polars_value_time_zone(value::Ptr{polars_value_t}, out::Ptr{Ptr{UInt8}})::Csize_t
end

function polars_value_type(value)
    return @ccall gc_safe = true libpolars.polars_value_type(value::Ptr{polars_value_t})::polars_value_type_t
end

function polars_version(out)
    return @ccall gc_safe = true libpolars.polars_version(out::Ptr{Ptr{UInt8}})::Csize_t
end

const ARROW_FLAG_DICTIONARY_ORDERED = 1

const ARROW_FLAG_NULLABLE = 2

const ARROW_FLAG_MAP_KEYS_SORTED = 4

# exports
const PREFIXES = ["polars_", "Polars"]
for name in names(@__MODULE__; all = true), prefix in PREFIXES
    if startswith(string(name), prefix)
        @eval export $name
    end
end
