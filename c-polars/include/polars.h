#pragma once

/* GENERATED FILE -- do not edit. Regenerate with c-polars/regen_header.sh */

#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include "arrow.h"

typedef enum polars_asof_strategy_t {
  PolarsAsofStrategyBackward,
  PolarsAsofStrategyForward,
  PolarsAsofStrategyNearest,
} polars_asof_strategy_t;

/**
 * What the ends of the bins of [`polars_expr_bin`] are: values, quantiles, or positions in sorted
 * order.
 */
typedef enum polars_bin_method_t {
  PolarsBinMethodIntervals,
  PolarsBinMethodQuantiles,
  PolarsBinMethodRanks,
} polars_bin_method_t;

typedef enum polars_closed_interval_t {
  PolarsClosedIntervalBoth,
  PolarsClosedIntervalLeft,
  PolarsClosedIntervalRight,
  PolarsClosedIntervalNone,
} polars_closed_interval_t;

typedef enum polars_closed_window_t {
  PolarsClosedWindowLeft,
  PolarsClosedWindowRight,
  PolarsClosedWindowBoth,
  PolarsClosedWindowNone,
} polars_closed_window_t;

typedef enum polars_concat_how_t {
  PolarsConcatHowVertical,
  PolarsConcatHowVerticalRelaxed,
  PolarsConcatHowDiagonal,
  PolarsConcatHowDiagonalRelaxed,
  PolarsConcatHowHorizontal,
} polars_concat_how_t;

typedef enum polars_csv_compression_t {
  PolarsCsvCompressionUncompressed,
  PolarsCsvCompressionGzip,
  PolarsCsvCompressionZstd,
} polars_csv_compression_t;

typedef enum polars_csv_encoding_t {
  PolarsCsvEncodingUtf8,
  PolarsCsvEncodingUtf8Lossy,
} polars_csv_encoding_t;

typedef enum polars_date_diff_unit_t {
  PolarsDateDiffUnitYear,
  PolarsDateDiffUnitQuarter,
  PolarsDateDiffUnitMonth,
  PolarsDateDiffUnitWeek,
  PolarsDateDiffUnitDay,
  PolarsDateDiffUnitHour,
  PolarsDateDiffUnitMinute,
  PolarsDateDiffUnitSecond,
  PolarsDateDiffUnitMillisecond,
  PolarsDateDiffUnitMicrosecond,
  PolarsDateDiffUnitNanosecond,
} polars_date_diff_unit_t;

/**
 * Zero-argument `DataTypeSelector` leaves. `Datetime`/`Duration`/`List`/`Array` match any
 * unit/timezone rather than a specific one; List/Array do not support inner-selector composition.
 */
typedef enum polars_dtype_selector_kind_t {
  PolarsDtypeSelectorKindNumeric,
  PolarsDtypeSelectorKindInteger,
  PolarsDtypeSelectorKindUnsignedInteger,
  PolarsDtypeSelectorKindSignedInteger,
  PolarsDtypeSelectorKindFloat,
  PolarsDtypeSelectorKindEnum,
  PolarsDtypeSelectorKindCategorical,
  PolarsDtypeSelectorKindNested,
  PolarsDtypeSelectorKindStruct,
  PolarsDtypeSelectorKindDecimal,
  PolarsDtypeSelectorKindTemporal,
  PolarsDtypeSelectorKindObject,
  PolarsDtypeSelectorKindDatetime,
  PolarsDtypeSelectorKindDuration,
  PolarsDtypeSelectorKindList,
  PolarsDtypeSelectorKindArray,
} polars_dtype_selector_kind_t;

typedef enum polars_engine_t {
  PolarsEngineAuto,
  PolarsEngineStreaming,
  PolarsEngineInMemory,
} polars_engine_t;

/**
 * What [`polars_expr_meta_shape`] can tell about an expression.
 */
typedef enum polars_expr_shape_t {
  PolarsExprShapeScalar,
  PolarsExprShapeLengthPreserving,
  PolarsExprShapeKnownLength,
  PolarsExprShapeRowSeparable,
} polars_expr_shape_t;

typedef enum polars_fill_null_strategy_t {
  PolarsFillNullStrategyBackward,
  PolarsFillNullStrategyForward,
  PolarsFillNullStrategyMean,
  PolarsFillNullStrategyMin,
  PolarsFillNullStrategyMax,
  PolarsFillNullStrategyZero,
  PolarsFillNullStrategyOne,
} polars_fill_null_strategy_t;

typedef enum polars_interpolation_method_t {
  PolarsInterpolationMethodLinear,
  PolarsInterpolationMethodNearest,
} polars_interpolation_method_t;

typedef enum polars_ipc_compression_t {
  PolarsIpcCompressionUncompressed,
  PolarsIpcCompressionLz4,
  PolarsIpcCompressionZstd,
} polars_ipc_compression_t;

typedef enum polars_join_coalesce_t {
  PolarsJoinCoalesceJoinSpecific,
  PolarsJoinCoalesceCoalesceColumns,
  PolarsJoinCoalesceKeepColumns,
} polars_join_coalesce_t;

typedef enum polars_join_type_t {
  PolarsJoinTypeInner,
  PolarsJoinTypeLeft,
  PolarsJoinTypeRight,
  PolarsJoinTypeFull,
  PolarsJoinTypeSemi,
  PolarsJoinTypeAnti,
  PolarsJoinTypeCross,
} polars_join_type_t;

typedef enum polars_join_validation_t {
  PolarsJoinValidationManyToMany,
  PolarsJoinValidationManyToOne,
  PolarsJoinValidationOneToMany,
  PolarsJoinValidationOneToOne,
} polars_join_validation_t;

typedef enum polars_label_t {
  PolarsLabelLeft,
  PolarsLabelRight,
  PolarsLabelDataPoint,
} polars_label_t;

typedef enum polars_maintain_order_join_t {
  PolarsMaintainOrderJoinNone,
  PolarsMaintainOrderJoinLeft,
  PolarsMaintainOrderJoinRight,
  PolarsMaintainOrderJoinLeftRight,
  PolarsMaintainOrderJoinRightLeft,
} polars_maintain_order_join_t;

typedef enum polars_non_existent_t {
  PolarsNonExistentRaise,
  PolarsNonExistentNull,
} polars_non_existent_t;

typedef enum polars_null_behavior_t {
  PolarsNullBehaviorDrop,
  PolarsNullBehaviorIgnore,
} polars_null_behavior_t;

typedef enum polars_parquet_compression_t {
  PolarsParquetCompressionUncompressed,
  PolarsParquetCompressionSnappy,
  PolarsParquetCompressionGzip,
  PolarsParquetCompressionBrotli,
  PolarsParquetCompressionZstd,
  PolarsParquetCompressionLz4Raw,
} polars_parquet_compression_t;

typedef enum polars_parquet_parallel_strategy_t {
  PolarsParquetParallelAuto,
  PolarsParquetParallelNone,
  PolarsParquetParallelColumns,
  PolarsParquetParallelRowGroups,
} polars_parquet_parallel_strategy_t;

typedef enum polars_pivot_column_naming_t {
  PolarsPivotColumnNamingCombine,
  PolarsPivotColumnNamingAuto,
} polars_pivot_column_naming_t;

typedef enum polars_quantile_method_t {
  PolarsQuantileMethodNearest,
  PolarsQuantileMethodLower,
  PolarsQuantileMethodHigher,
  PolarsQuantileMethodMidpoint,
  PolarsQuantileMethodLinear,
  PolarsQuantileMethodEquiprobable,
} polars_quantile_method_t;

typedef enum polars_quote_style_t {
  PolarsQuoteStyleNecessary,
  PolarsQuoteStyleAlways,
  PolarsQuoteStyleNonNumeric,
  PolarsQuoteStyleNever,
} polars_quote_style_t;

typedef enum polars_rank_method_t {
  PolarsRankMethodAverage,
  PolarsRankMethodMin,
  PolarsRankMethodMax,
  PolarsRankMethodDense,
  PolarsRankMethodOrdinal,
} polars_rank_method_t;

typedef enum polars_roll_t {
  PolarsRollForward,
  PolarsRollBackward,
  PolarsRollRaise,
} polars_roll_t;

/**
 * The functions that take weights.
 */
typedef enum polars_rolling_function_t {
  PolarsRollingFunctionMean,
  PolarsRollingFunctionSum,
  PolarsRollingFunctionMin,
  PolarsRollingFunctionMax,
  PolarsRollingFunctionMedian,
  PolarsRollingFunctionQuantile,
  PolarsRollingFunctionStd,
  PolarsRollingFunctionVar,
} polars_rolling_function_t;

typedef enum polars_rolling_rank_method_t {
  PolarsRollingRankMethodAverage,
  PolarsRollingRankMethodMin,
  PolarsRollingRankMethodMax,
  PolarsRollingRankMethodDense,
  PolarsRollingRankMethodRandom,
} polars_rolling_rank_method_t;

typedef enum polars_round_mode_t {
  PolarsRoundModeHalfToEven,
  PolarsRoundModeHalfAwayFromZero,
  PolarsRoundModeToZero,
} polars_round_mode_t;

typedef enum polars_search_sorted_side_t {
  PolarsSearchSortedSideAny,
  PolarsSearchSortedSideLeft,
  PolarsSearchSortedSideRight,
} polars_search_sorted_side_t;

typedef enum polars_selector_match_kind_t {
  PolarsSelectorMatchKindRegex,
  PolarsSelectorMatchKindStartsWith,
  PolarsSelectorMatchKindEndsWith,
  PolarsSelectorMatchKindContains,
} polars_selector_match_kind_t;

typedef enum polars_start_by_t {
  PolarsStartByWindowBound,
  PolarsStartByDataPoint,
  PolarsStartByMonday,
  PolarsStartByTuesday,
  PolarsStartByWednesday,
  PolarsStartByThursday,
  PolarsStartByFriday,
  PolarsStartBySaturday,
  PolarsStartBySunday,
} polars_start_by_t;

typedef enum polars_time_unit_t {
  PolarsTimeUnitNanosecond,
  PolarsTimeUnitMicrosecond,
  PolarsTimeUnitMillisecond,
  PolarsTimeUnitInvalid,
} polars_time_unit_t;

typedef enum polars_transfer_encoding_t {
  PolarsTransferEncodingHex,
  PolarsTransferEncodingBase64,
} polars_transfer_encoding_t;

typedef enum polars_unicode_form_t {
  PolarsUnicodeFormNfc,
  PolarsUnicodeFormNfkc,
  PolarsUnicodeFormNfd,
  PolarsUnicodeFormNfkd,
} polars_unicode_form_t;

typedef enum polars_unique_keep_t {
  PolarsUniqueKeepFirst,
  PolarsUniqueKeepLast,
  PolarsUniqueKeepNone,
  PolarsUniqueKeepAny,
} polars_unique_keep_t;

typedef enum polars_value_type_t {
  PolarsValueTypeNull,
  PolarsValueTypeBoolean,
  PolarsValueTypeUInt8,
  PolarsValueTypeUInt16,
  PolarsValueTypeUInt32,
  PolarsValueTypeUInt64,
  PolarsValueTypeInt8,
  PolarsValueTypeInt16,
  PolarsValueTypeInt32,
  PolarsValueTypeInt64,
  PolarsValueTypeFloat32,
  PolarsValueTypeFloat64,
  PolarsValueTypeList,
  PolarsValueTypeString,
  PolarsValueTypeStruct,
  PolarsValueTypeBinary,
  PolarsValueTypeDatetime,
  PolarsValueTypeDate,
  PolarsValueTypeDuration,
  PolarsValueTypeTime,
  PolarsValueTypeUnknown,
} polars_value_type_t;

typedef enum polars_window_mapping_t {
  PolarsWindowMappingGroupsToRows,
  PolarsWindowMappingExplode,
  PolarsWindowMappingJoin,
} polars_window_mapping_t;

/**
 * The reader's end of a query that [`polars_lazy_frame_collect_batches`] started.
 */
typedef struct polars_batches_t polars_batches_t;

/**
 * Holds unparsed cloud storage key/value option pairs (e.g. `aws_access_key_id`); resolved into
 * real cloud options once the destination path (and so its cloud scheme) is known.
 */
typedef struct polars_cloud_options_t polars_cloud_options_t;

typedef struct polars_dataframe_t polars_dataframe_t;

typedef struct polars_error_t polars_error_t;

typedef struct polars_expr_t polars_expr_t;

typedef struct polars_lazy_frame_t polars_lazy_frame_t;

typedef struct polars_lazy_group_by_t polars_lazy_group_by_t;

typedef struct polars_series_t polars_series_t;

/**
 * Owns its data: `make_value` calls `AnyValue::into_static` on the way in, so a value never
 * borrows from the `Series` (or parent `polars_value_t`) it came from. It can therefore outlive
 * its source and be destroyed in any order relative to it.
 *
 * A borrowed `AnyValue<'a>` would be the cheaper representation, but the lifetime cannot survive
 * the C boundary: `polars_series_get`'s `'a` would be chosen by the caller and inferred as
 * `'static`, so the compiler would check nothing and the "keep the parent alive" rule would rest
 * entirely on the Julia side rooting correctly -- with silent memory corruption as the failure
 * mode. Owning the data deletes the rule instead of documenting it.
 *
 * Note `into_static` also *normalizes the variant*: `Struct` becomes `StructOwned`, `Datetime`
 * becomes `DatetimeOwned`, `String`/`Binary` become their `*Owned` forms. Accessors in `value.rs`
 * match the owned variants accordingly.
 */
typedef struct polars_value_t polars_value_t;

/**
 * Wakes whoever waits for a batch, see [`CollectNotify`].
 */
typedef int32_t (*BatchNotify)(void *handle);

/**
 * The callback provided for display functions, returns -1 on error.
 */
typedef intptr_t (*IOCallback)(const void *user, const uint8_t *data, uintptr_t len);

/**
 * Calls the user's function on `n` series. Takes ownership of every handle in `inputs`, on failure
 * too. On success it writes an owned handle to `out` and returns null, otherwise it returns an
 * owned error.
 */
typedef const struct polars_error_t *(*UdfCallback)(const void *user,
                                                    struct polars_series_t *const *inputs,
                                                    uintptr_t n,
                                                    struct polars_series_t **out);

/**
 * Tells the owner of `user` that polars holds no reference to it any more. Runs on any thread,
 * possibly inside a Julia finalizer, so it must not wait for a lock.
 */
typedef void (*UdfRelease)(const void *user);

/**
 * Wakes whoever waits for a query. Has the signature of libuv's `uv_async_send`.
 */
typedef int32_t (*CollectNotify)(void *handle);

/**
 * Calls the user's function on a frame, which it takes ownership of, on failure too. The rest is as
 * for
 * [`UdfCallback`].
 */
typedef const struct polars_error_t *(*FrameUdfCallback)(const void *user,
                                                         struct polars_dataframe_t *input,
                                                         struct polars_dataframe_t **out);

/**
 * C-compatible mirror of polars_plan::dsl::CastColumnsPolicy
 * Controls how type mismatches are handled when reading parquet files with schema overrides.
 */
typedef struct polars_cast_columns_policy_t {
  bool integer_upcast;
  bool integer_to_float_cast;
  bool float_upcast;
  bool float_downcast;
  bool datetime_nanoseconds_downcast;
  bool datetime_microseconds_downcast;
  bool datetime_milliseconds_upcast;
  bool datetime_microseconds_upcast;
  bool datetime_convert_timezone;
  bool null_upcast;
  bool categorical_to_string;
  bool missing_struct_fields_raise;
  bool extra_struct_fields_raise;
} polars_cast_columns_policy_t;

/**
 * The two halves of a 128-bit integer, for which C has no type.
 */
typedef struct polars_int128_t {
  uint64_t low;
  uint64_t high;
} polars_int128_t;

/**
 * Tells the query to end, if it hasn't, and doesn't wait for that. Never waits for long, so a
 * finalizer can call this.
 */
void polars_batches_destroy(struct polars_batches_t *batches);

/**
 * Writes the next batch to `out`, or true to `over` if there are no more. An error of the query is
 * returned once, in place of the batch that it kept from being made. That the query was interrupted
 * or stopped is an error each time.
 *
 * If there is no batch within a millisecond, and `notify` isn't null, this writes null and false,
 * and calls `notify(handle)` once when it is worth asking again. `handle` has to stay valid until
 * this function returned something else, or an error, or until [`polars_batches_stop`]. Without
 * `notify`, this waits.
 */
const struct polars_error_t *polars_batches_next(struct polars_batches_t *batches,
                                                 BatchNotify notify,
                                                 void *handle,
                                                 struct polars_dataframe_t **out,
                                                 bool *over);

/**
 * How many queries that are read in batches haven't ended: those that were told to, or the others.
 * Each of them has a thread that may be waiting, of which polars doesn't start more than 512.
 */
uintptr_t polars_batches_running(bool stopped);

/**
 * Tells the query to end when it has its next batch, and forgets whom to notify.
 * [`polars_batches_next`] says when it has ended.
 */
void polars_batches_stop(struct polars_batches_t *batches);

/**
 * Tells all queries whose batches are being read to end, and returns how many haven't yet.
 */
uintptr_t polars_batches_stop_all(void);

void polars_cloud_options_destroy(struct polars_cloud_options_t *ptr);

/**
 * Builds a `polars_cloud_options_t` from parallel `(ptr-array, len-array, n)` key/value pairs --
 * e.g. `("aws_access_key_id", "...")`. The pairs are stored unparsed (see the type's own doc
 * comment in `types.rs`); actual `CloudOptions` construction is deferred to each scan/sink call
 * site, once the destination path (and so the cloud scheme) is known.
 */
const struct polars_error_t *polars_cloud_options_new(const uint8_t *const *keys,
                                                      const uintptr_t *key_lens,
                                                      const uint8_t *const *values,
                                                      const uintptr_t *value_lens,
                                                      uintptr_t n,
                                                      struct polars_cloud_options_t **out);

/**
 * Frees an array of [`polars_dataframe_partition_by`], but not the frames in it.
 */
void polars_dataframe_array_free(struct polars_dataframe_t **frames, uintptr_t n);

/**
 * Another handle to the same columns.
 */
struct polars_dataframe_t *polars_dataframe_clone(struct polars_dataframe_t *df);

void polars_dataframe_destroy(struct polars_dataframe_t *df);

/**
 * Whether two frames have the same names and values, where a null is equal to a null and NaN to
 * NaN. An integer can be equal to one of another type, or to a float.
 */
const struct polars_error_t *polars_dataframe_equals(const struct polars_dataframe_t *a,
                                                     const struct polars_dataframe_t *b,
                                                     bool *out);

/**
 * An estimation of the total (heap) allocated size of the frame, in bytes.
 */
const struct polars_error_t *polars_dataframe_estimated_size(struct polars_dataframe_t *df,
                                                             uintptr_t *out);

const struct polars_error_t *polars_dataframe_get(struct polars_dataframe_t *df,
                                                  const uint8_t *name,
                                                  uintptr_t len,
                                                  struct polars_series_t **out);

/**
 * The same with `k0` as the seed, the function that libpolars 0.18 has. Remove it once 0.19 is
 * released.
 */
const struct polars_error_t *polars_dataframe_hash_rows(struct polars_dataframe_t *df,
                                                        uint64_t k0,
                                                        uint64_t k1,
                                                        uint64_t k2,
                                                        uint64_t k3,
                                                        struct polars_series_t **out);

/**
 * A hash of each row, as a series of `UInt64`.
 */
const struct polars_error_t *polars_dataframe_hash_rows_with_seed(struct polars_dataframe_t *df,
                                                                  uint64_t seed,
                                                                  struct polars_series_t **out);

/**
 * Attaches loose `Series` as new columns. A length mismatch between `series` and `df`'s existing
 * height, or a name collision with an existing column (or between two of the given `series`
 * themselves), raises a `PolarsError`.
 */
const struct polars_error_t *polars_dataframe_hstack(struct polars_dataframe_t *df,
                                                     struct polars_series_t *const *series,
                                                     uintptr_t n,
                                                     struct polars_dataframe_t **out);

/**
 * A mask of the rows that are equal to another one, or of those that are not if `unique`.
 */
const struct polars_error_t *polars_dataframe_is_duplicated(struct polars_dataframe_t *df,
                                                            bool unique,
                                                            struct polars_series_t **out);

struct polars_lazy_frame_t *polars_dataframe_lazy(struct polars_dataframe_t *df);

/**
 * Creates a DataFrame from an ArrowArray + ArrowSchema pair per the Arrow C Data Interface.
 *
 * # Safety
 * `cfield` must be a valid `ArrowSchema` per the C Data Interface. `carray` must be a valid
 * `ArrowArray` per the C Data Interface, and **ownership of it transfers to this call**: the
 * caller must not release it. It is released either via the resulting DataFrame's destructor
 * (`polars_dataframe_destroy`) on success, or before returning on failure -- `carray` is an
 * owned by-value local and polars-arrow's `impl Drop for ArrowArray` invokes its `release`
 * callback, so every early return below releases rather than leaks it. On the success path it is
 * moved into `import_array_from_c`, which likewise takes it by value.
 */
const struct polars_error_t *polars_dataframe_new_from_carrow(const ArrowSchema *cfield,
                                                              ArrowArray carray,
                                                              struct polars_dataframe_t **out);

const struct polars_error_t *polars_dataframe_new_from_series(struct polars_series_t *const *series,
                                                              uintptr_t nseries,
                                                              struct polars_dataframe_t **out);

/**
 * Splits `df` into one frame per distinct value of the `names` columns. `out` receives an array of
 * `out_len` frames. Each is the caller's, and the array itself is freed by
 * [`polars_dataframe_array_free`].
 */
const struct polars_error_t *polars_dataframe_partition_by(struct polars_dataframe_t *df,
                                                           const uint8_t *const *names,
                                                           const uintptr_t *lens,
                                                           uintptr_t n,
                                                           bool maintain_order,
                                                           bool include_key,
                                                           struct polars_dataframe_t ***out,
                                                           uintptr_t *out_len);

/**
 * Reads the `datalen` bytes at `data`, a stream of Arrow record batches. Without `columns`
 * (`n_columns` 0), all of them.
 */
const struct polars_error_t *polars_dataframe_read_ipc_stream(const uint8_t *data,
                                                              uintptr_t datalen,
                                                              const uint8_t *const *columns,
                                                              const uintptr_t *column_lens,
                                                              uintptr_t n_columns,
                                                              const uintptr_t *n_rows,
                                                              const uint8_t *row_index_name,
                                                              uintptr_t row_index_name_len,
                                                              uint32_t row_index_offset,
                                                              bool rechunk,
                                                              struct polars_dataframe_t **out);

/**
 * Reads a JSON file, which is one array of objects at the top level, from `path`, or if that is
 * null, from the `datalen` bytes in memory at `data`. There is no scan of such a file in polars.
 * `infer_schema_length` is how many of the first objects give the schema, null for all of them.
 * `schema` and `schema_overrides` are frames whose columns have the names and types to read the
 * file as, or null: the first for all of its columns, the second for some of them. Their rows don't
 * matter.
 */
const struct polars_error_t *polars_dataframe_read_json_with_options(
    const uint8_t *path,
    uintptr_t pathlen,
    const uint8_t *data,
    uintptr_t datalen,
    const uintptr_t *infer_schema_length,
    const struct polars_dataframe_t *schema,
    const struct polars_dataframe_t *schema_overrides,
    struct polars_dataframe_t **out);

/**
 * A frame with each column in a single chunk.
 */
const struct polars_error_t *polars_dataframe_rechunk(struct polars_dataframe_t *df,
                                                      struct polars_dataframe_t **out);

/**
 * Samples `n` rows. Without a `seed`, they are others every time. Without `shuffle`, their order is
 * whatever is fastest.
 */
const struct polars_error_t *polars_dataframe_sample_n(struct polars_dataframe_t *df,
                                                       uintptr_t n,
                                                       bool with_replacement,
                                                       const bool *shuffle,
                                                       const uint64_t *seed,
                                                       struct polars_dataframe_t **out);

/**
 * Returns a ArrowSchema describing the dataframe's schema according to Arrow C Data interface.
 */
const struct polars_error_t *polars_dataframe_schema(struct polars_dataframe_t *df,
                                                     ArrowSchema *out);

const struct polars_error_t *polars_dataframe_show(struct polars_dataframe_t *df,
                                                   const void *user,
                                                   IOCallback callback);

void polars_dataframe_size(struct polars_dataframe_t *df, uintptr_t *rows, uintptr_t *cols);

/**
 * Converts the `names` columns, or all of them if `all_columns`, to one column of 0 and 1 for each
 * of their values.
 */
const struct polars_error_t *polars_dataframe_to_dummies(struct polars_dataframe_t *df,
                                                         const uint8_t *const *names,
                                                         const uintptr_t *lens,
                                                         uintptr_t n,
                                                         bool all_columns,
                                                         const uint8_t *separator,
                                                         uintptr_t separator_len,
                                                         bool drop_first,
                                                         bool drop_nulls,
                                                         struct polars_dataframe_t **out);

/**
 * The columns as one of structs, called `name`.
 */
const struct polars_error_t *polars_dataframe_to_struct(struct polars_dataframe_t *df,
                                                        const uint8_t *name,
                                                        uintptr_t len,
                                                        struct polars_series_t **out);

/**
 * Transposes rows and columns. `keep_names_as`, if given, names a new first column holding the
 * original column names. `new_col_names`, if given (a zero-length array counts as omitted), sets
 * the transposed frame's column names explicitly; otherwise they are auto-generated
 * (`"column_N"`). Setting an existing column's *values* as the new names is not supported. A
 * `new_col_names` of the wrong length (relative to `df`'s original column count) raises a
 * `ShapeMismatch` `PolarsError`.
 */
const struct polars_error_t *polars_dataframe_transpose(struct polars_dataframe_t *df,
                                                        const uint8_t *keep_names_as,
                                                        uintptr_t keep_names_as_len,
                                                        const uint8_t *const *new_col_names,
                                                        const uintptr_t *new_col_names_lens,
                                                        uintptr_t n_new_col_names,
                                                        struct polars_dataframe_t **out);

const struct polars_error_t *polars_dataframe_upsample(struct polars_dataframe_t *df,
                                                       const uint8_t *const *by_names,
                                                       const uintptr_t *by_lens,
                                                       uintptr_t n_by,
                                                       const uint8_t *time_column,
                                                       uintptr_t time_column_len,
                                                       const uint8_t *every,
                                                       uintptr_t every_len,
                                                       bool stable,
                                                       struct polars_dataframe_t **out);

/**
 * Stacks `other`'s rows beneath `df`'s. Does no supertype casting: a column-count/dtype mismatch
 * between `df` and `other` raises a `PolarsError`.
 */
const struct polars_error_t *polars_dataframe_vstack(struct polars_dataframe_t *df,
                                                     struct polars_dataframe_t *other,
                                                     struct polars_dataframe_t **out);

const struct polars_error_t *polars_dataframe_write_csv(struct polars_dataframe_t *df,
                                                        const void *user,
                                                        IOCallback callback,
                                                        bool include_header,
                                                        bool include_bom,
                                                        uint8_t separator,
                                                        uint8_t quote_char,
                                                        const uint8_t *null_value,
                                                        uintptr_t null_value_len,
                                                        const uint8_t *line_terminator,
                                                        uintptr_t line_terminator_len,
                                                        enum polars_quote_style_t quote_style,
                                                        const uint8_t *date_format,
                                                        uintptr_t date_format_len,
                                                        const uint8_t *time_format,
                                                        uintptr_t time_format_len,
                                                        const uint8_t *datetime_format,
                                                        uintptr_t datetime_format_len,
                                                        const uintptr_t *float_precision,
                                                        bool decimal_comma);

const struct polars_error_t *polars_dataframe_write_ipc(struct polars_dataframe_t *df,
                                                        const void *user,
                                                        IOCallback callback,
                                                        enum polars_ipc_compression_t compression,
                                                        const int32_t *compression_level,
                                                        const uintptr_t *record_batch_size);

/**
 * Writes `df` as a stream of Arrow record batches.
 */
const struct polars_error_t *polars_dataframe_write_ipc_stream(
    struct polars_dataframe_t *df,
    const void *user,
    IOCallback callback,
    enum polars_ipc_compression_t compression,
    const int32_t *compression_level);

/**
 * Writes `df` as a single top-level JSON array of objects (upstream's `JsonFormat::Json`), via
 * the same `IOCallback` shape as `polars_dataframe_write_csv`.
 */
const struct polars_error_t *polars_dataframe_write_json(struct polars_dataframe_t *df,
                                                         const void *user,
                                                         IOCallback callback);

/**
 * Writes `df` as newline-delimited JSON (upstream's `JsonFormat::JsonLines`), via the same
 * `IOCallback` shape as `polars_dataframe_write_csv`.
 */
const struct polars_error_t *polars_dataframe_write_ndjson(struct polars_dataframe_t *df,
                                                           const void *user,
                                                           IOCallback callback);

void polars_error_destroy(const struct polars_error_t *err);

/**
 * Borrowed pointer into the error's message, valid only as long as `err` is alive.
 */
uintptr_t polars_error_message(const struct polars_error_t *err, const uint8_t **data);

/**
 * An error to return from a `UdfCallback`. Invalid UTF-8 in `msg` is replaced.
 */
const struct polars_error_t *polars_error_new(const uint8_t *msg, uintptr_t len);

const struct polars_expr_t *polars_expr_abs(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_add(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

const struct polars_error_t *polars_expr_alias(const struct polars_expr_t *expr,
                                               const uint8_t *name,
                                               uintptr_t len,
                                               const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_all(const struct polars_expr_t *expr, bool ignore_nulls);

const struct polars_error_t *polars_expr_all_horizontal(const struct polars_expr_t *const *exprs,
                                                        uintptr_t n,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_and(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_any(const struct polars_expr_t *expr, bool ignore_nulls);

const struct polars_error_t *polars_expr_any_horizontal(const struct polars_expr_t *const *exprs,
                                                        uintptr_t n,
                                                        const struct polars_expr_t **out);

/**
 * The values of `a` and then those of `b`. With `upcast`, both get a type that holds all of them.
 */
const struct polars_expr_t *polars_expr_append(const struct polars_expr_t *a,
                                               const struct polars_expr_t *b,
                                               bool upcast);

const struct polars_expr_t *polars_expr_approx_n_unique(const struct polars_expr_t *expr);

/**
 * `method` is the name of one in Python, such as `"auto"` or `"req_lo"`.
 */
const struct polars_error_t *polars_expr_approx_quantile(const struct polars_expr_t *expr,
                                                         const struct polars_expr_t *quantile,
                                                         const uint8_t *method,
                                                         uintptr_t method_len,
                                                         double error,
                                                         bool use_formal_bound,
                                                         const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_arccos(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arccosh(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arcsin(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arcsinh(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arctan(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arctan2(const struct polars_expr_t *a,
                                                const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_arctanh(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arg_max(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arg_min(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arg_sort(const struct polars_expr_t *expr,
                                                 bool descending,
                                                 bool nulls_last);

/**
 * The positions that sort by several expressions, counting from 0.
 */
const struct polars_error_t *polars_expr_arg_sort_by(const struct polars_expr_t *const *by,
                                                     uintptr_t n,
                                                     const bool *descending,
                                                     const bool *nulls_last,
                                                     bool maintain_order,
                                                     bool multithreaded,
                                                     const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_arg_unique(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arg_where(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_arr_agg(const struct polars_expr_t *a,
                                                const struct polars_expr_t *evaluation);

const struct polars_expr_t *polars_expr_arr_all(const struct polars_expr_t *a, bool ignore_nulls);

const struct polars_expr_t *polars_expr_arr_any(const struct polars_expr_t *a, bool ignore_nulls);

const struct polars_expr_t *polars_expr_arr_arg_max(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_arg_min(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_contains(const struct polars_expr_t *a,
                                                     const struct polars_expr_t *other,
                                                     bool nulls_equal);

const struct polars_expr_t *polars_expr_arr_count_matches(const struct polars_expr_t *a,
                                                          const struct polars_expr_t *element);

const struct polars_expr_t *polars_expr_arr_dot(const struct polars_expr_t *a,
                                                const struct polars_expr_t *other);

/**
 * The result has the same number of values for each row, or, `as_list`, a list of them.
 */
const struct polars_expr_t *polars_expr_arr_eval(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *evaluation,
                                                 bool as_list);

const struct polars_expr_t *polars_expr_arr_first(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_get(const struct polars_expr_t *a,
                                                const struct polars_expr_t *index,
                                                bool null_on_oob);

const struct polars_expr_t *polars_expr_arr_join(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *separator,
                                                 bool ignore_nulls);

const struct polars_expr_t *polars_expr_arr_last(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_len(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_max(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_mean(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_median(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_min(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_n_unique(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_reverse(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_shift(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *n);

/**
 * With `as_array`, `offset` and `length` have to be literals.
 */
const struct polars_error_t *polars_expr_arr_slice(const struct polars_expr_t *a,
                                                   const struct polars_expr_t *offset,
                                                   const struct polars_expr_t *length,
                                                   bool as_array,
                                                   const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_arr_sort(const struct polars_expr_t *a,
                                                 bool descending,
                                                 bool nulls_last);

const struct polars_expr_t *polars_expr_arr_std(const struct polars_expr_t *a, uint8_t ddof);

const struct polars_expr_t *polars_expr_arr_sum(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_to_list(const struct polars_expr_t *a);

/**
 * Without names (`num_names` 0), the fields are `field_0`, `field_1`, ...
 */
const struct polars_error_t *polars_expr_arr_to_struct(const struct polars_expr_t *a,
                                                       const uint8_t *const *names,
                                                       const uintptr_t *lens,
                                                       uintptr_t num_names,
                                                       const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_arr_unique(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_unique_stable(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_arr_var(const struct polars_expr_t *a, uint8_t ddof);

/**
 * The selector that `a`, a column or a selector, stands for.
 */
const struct polars_error_t *polars_expr_as_selector(const struct polars_expr_t *a,
                                                     const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_as_struct(const struct polars_expr_t *const *exprs,
                                                   uintptr_t n,
                                                   const struct polars_expr_t **out);

/**
 * `bin_intervals`, `bin_quantiles` and `bin_ranks`. The bins end at `ends`, or there are `n_bins`
 * of them if it is null. Without `labels`, the result has the numbers of the bins.
 */
const struct polars_error_t *polars_expr_bin(const struct polars_expr_t *expr,
                                             enum polars_bin_method_t method,
                                             const struct polars_series_t *ends,
                                             uintptr_t n_bins,
                                             bool has_labels,
                                             const uint8_t *const *labels,
                                             const uintptr_t *label_lens,
                                             uintptr_t n_labels,
                                             bool include_intervals,
                                             bool right_closed,
                                             const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_bin_base64_decode(const struct polars_expr_t *a,
                                                          bool strict);

const struct polars_expr_t *polars_expr_bin_base64_encode(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_bin_contains(const struct polars_expr_t *a,
                                                     const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_bin_ends_with(const struct polars_expr_t *a,
                                                      const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_bin_find(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *pattern);

const struct polars_expr_t *polars_expr_bin_find_many(const struct polars_expr_t *a,
                                                      const struct polars_expr_t *patterns,
                                                      bool ascii_case_insensitive,
                                                      bool overlapping,
                                                      bool leftmost);

const struct polars_expr_t *polars_expr_bin_get(const struct polars_expr_t *a,
                                                const struct polars_expr_t *index,
                                                bool null_on_oob);

const struct polars_expr_t *polars_expr_bin_head(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *n);

const struct polars_expr_t *polars_expr_bin_hex_decode(const struct polars_expr_t *a, bool strict);

const struct polars_expr_t *polars_expr_bin_hex_encode(const struct polars_expr_t *a);

/**
 * The bytes of each row as a value of the type of `dtype`, a series of which only the type matters.
 */
const struct polars_error_t *polars_expr_bin_reinterpret(const struct polars_expr_t *a,
                                                         const struct polars_series_t *dtype,
                                                         bool little_endian,
                                                         const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_bin_size(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_bin_slice(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *offset,
                                                  const struct polars_expr_t *length);

const struct polars_expr_t *polars_expr_bin_starts_with(const struct polars_expr_t *a,
                                                        const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_bin_tail(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *n);

const struct polars_expr_t *polars_expr_bitwise_and(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_bitwise_count_ones(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_bitwise_count_zeros(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_bitwise_leading_ones(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_bitwise_leading_zeros(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_bitwise_or(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_bitwise_trailing_ones(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_bitwise_trailing_zeros(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_bitwise_xor(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_bottom_k(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_bottom_k_by(const struct polars_expr_t *expr,
                                                    const struct polars_expr_t *k,
                                                    const struct polars_expr_t *const *by,
                                                    uintptr_t n_by,
                                                    const bool *descending);

/**
 * `week_mask` has 7 values. `holidays` is a list of dates. `pl.business_day_count`.
 */
const struct polars_error_t *polars_expr_business_day_count(const struct polars_expr_t *start,
                                                            const struct polars_expr_t *end,
                                                            const bool *week_mask,
                                                            const struct polars_expr_t *holidays,
                                                            const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_cast(const struct polars_expr_t *expr,
                                              enum polars_value_type_t dtype,
                                              const struct polars_expr_t **out);

/**
 * Cast to `Int128`, or to `UInt128` if it isn't `signed`, which `polars_value_type_t` doesn't have.
 */
const struct polars_expr_t *polars_expr_cast_128_bits(const struct polars_expr_t *expr,
                                                      bool signed_,
                                                      bool strict);

/**
 * Casts to `Categorical`, using the global category registry shared by every Categorical column
 * in the session.
 */
const struct polars_expr_t *polars_expr_cast_categorical(const struct polars_expr_t *expr);

/**
 * Casts to `Datetime(unit, tz)`. A null `tz` casts to a naive (timezone-less) Datetime.
 */
const struct polars_error_t *polars_expr_cast_datetime(const struct polars_expr_t *expr,
                                                       enum polars_time_unit_t unit,
                                                       const uint8_t *tz,
                                                       uintptr_t tz_len,
                                                       const struct polars_expr_t **out);

/**
 * Targeted cast to `Decimal(precision, scale)` (`dtype-decimal` is already enabled). polars'
 * own invariant is `1 <= precision <= 38`; violating it surfaces as a normal cast error rather
 * than a panic (`DataType::Decimal` itself does not validate -- `cast` does, at execution time).
 */
const struct polars_expr_t *polars_expr_cast_decimal(const struct polars_expr_t *expr,
                                                     uintptr_t precision,
                                                     uintptr_t scale);

/**
 * Casts to `Duration(unit)`.
 */
const struct polars_error_t *polars_expr_cast_duration(const struct polars_expr_t *expr,
                                                       enum polars_time_unit_t unit,
                                                       const struct polars_expr_t **out);

/**
 * Casts to an `Enum` with `n` categories, which have to be different ones.
 */
const struct polars_error_t *polars_expr_cast_enum(const struct polars_expr_t *expr,
                                                   const uint8_t *const *categories,
                                                   const uintptr_t *lens,
                                                   uintptr_t n,
                                                   bool strict,
                                                   const struct polars_expr_t **out);

/**
 * Casts to the dtype of `dtype`, whose values aren't read.
 */
const struct polars_error_t *polars_expr_cast_to_dtype_of(const struct polars_expr_t *expr,
                                                          const struct polars_series_t *dtype,
                                                          bool strict,
                                                          const struct polars_expr_t **out);

/**
 * A cast between numbers that wraps around, as `%` does in Julia, where `polars_expr_cast` gives a
 * null.
 */
const struct polars_error_t *polars_expr_cast_wrapping(const struct polars_expr_t *expr,
                                                       enum polars_value_type_t dtype,
                                                       const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_cat_ends_with(const struct polars_expr_t *a,
                                                       const uint8_t *suffix,
                                                       uintptr_t len,
                                                       const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_cat_len_bytes(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_cat_len_chars(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_cat_physical(const struct polars_expr_t *a);

/**
 * A null `length` stands for the rest of the string.
 */
const struct polars_expr_t *polars_expr_cat_slice(const struct polars_expr_t *a,
                                                  int64_t offset,
                                                  const uintptr_t *length);

const struct polars_error_t *polars_expr_cat_starts_with(const struct polars_expr_t *a,
                                                         const uint8_t *prefix,
                                                         uintptr_t len,
                                                         const struct polars_expr_t **out);

/**
 * The values of the type of `dtype`, a series of which only the type matters, whose numbers are in
 * `a`.
 */
const struct polars_error_t *polars_expr_cat_to(const struct polars_expr_t *a,
                                                const struct polars_series_t *dtype,
                                                bool strict,
                                                const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_cbrt(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_ceil(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_clip(const struct polars_expr_t *expr,
                                             const struct polars_expr_t *min,
                                             const struct polars_expr_t *max);

const struct polars_expr_t *polars_expr_clip_max(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_clip_min(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *b);

const struct polars_error_t *polars_expr_coalesce(const struct polars_expr_t *const *exprs,
                                                  uintptr_t n,
                                                  const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_col(const uint8_t *name,
                                             uintptr_t len,
                                             const struct polars_expr_t **out);

/**
 * Several columns at once. As in `polars_expr_col`, a name that starts with `^` is a regex.
 */
const struct polars_error_t *polars_expr_cols(const uint8_t *const *names,
                                              const uintptr_t *lens,
                                              uintptr_t n,
                                              const struct polars_expr_t **out);

/**
 * `pl.concat_arr`: horizontally concatenates `exprs` into a single fixed-size `Array` column.
 */
const struct polars_error_t *polars_expr_concat_arr(const struct polars_expr_t *const *exprs,
                                                    uintptr_t n,
                                                    const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_concat_list(const struct polars_expr_t *const *exprs,
                                                     uintptr_t n,
                                                     const struct polars_expr_t **out);

/**
 * `pl.concat_str`: row-wise (horizontal) string concatenation across `exprs`, joined by
 * `separator`.
 */
const struct polars_error_t *polars_expr_concat_str(const struct polars_expr_t *const *exprs,
                                                    uintptr_t n,
                                                    const uint8_t *separator,
                                                    uintptr_t separator_len,
                                                    bool ignore_nulls,
                                                    const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_cos(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_cosh(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_cot(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_count(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_cov(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b,
                                            uint8_t ddof);

const struct polars_expr_t *polars_expr_cum_count(const struct polars_expr_t *expr, bool reverse);

const struct polars_expr_t *polars_expr_cum_max(const struct polars_expr_t *expr, bool reverse);

const struct polars_expr_t *polars_expr_cum_min(const struct polars_expr_t *expr, bool reverse);

const struct polars_expr_t *polars_expr_cum_prod(const struct polars_expr_t *expr, bool reverse);

const struct polars_expr_t *polars_expr_cum_sum(const struct polars_expr_t *expr, bool reverse);

/**
 * The sums of the first, the first two, ... of `exprs` in each row, as the fields of a struct.
 */
const struct polars_error_t *polars_expr_cum_sum_horizontal(
    const struct polars_expr_t *const *exprs, uintptr_t n, const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_cumulative_eval(const struct polars_expr_t *expr,
                                                        const struct polars_expr_t *evaluation,
                                                        uintptr_t min_samples);

/**
 * Bins continuous values into discrete categories given explicit breakpoints. `breaks` is a
 * plain array of cut points (not including the implicit `-inf`/`inf` ends); the result is a
 * labelled Enum column with one more category than there are breaks. `labels`, if given
 * (`n_labels > 0`), must have `breaks.len() + 1` entries; otherwise labels are generated as
 * interval strings, `"(-inf, b] "`/`"(b1, b2]"`/`"(bn, inf]"` (or `[...)"`-style if
 * `left_closed`). Raises if `breaks` contains `NaN`/duplicates/`inf`, or if `labels`' length
 * doesn't match.
 */
const struct polars_error_t *polars_expr_cut(const struct polars_expr_t *expr,
                                             const double *breaks,
                                             uintptr_t n_breaks,
                                             const uint8_t *const *labels,
                                             const uintptr_t *label_lens,
                                             uintptr_t n_labels,
                                             bool left_closed,
                                             const struct polars_expr_t **out);

/**
 * `polars_expr_cut` as a struct: the category and, before it, the right end of its interval.
 */
const struct polars_error_t *polars_expr_cut_with_breaks(const struct polars_expr_t *expr,
                                                         const double *breaks,
                                                         uintptr_t n_breaks,
                                                         const uint8_t *const *labels,
                                                         const uintptr_t *label_lens,
                                                         uintptr_t n_labels,
                                                         bool left_closed,
                                                         const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_date_diff(const struct polars_expr_t *start,
                                                  const struct polars_expr_t *end,
                                                  enum polars_date_diff_unit_t unit);

/**
 * Generates a `Date` column from `start` to `end`, spaced `interval` apart (a duration-literal
 * string, e.g. `"1d"`). `closed_window` controls which end(s) of the range are inclusive.
 * `pl.date_range`, scoped to the `start`/`end`/`interval` argument combination (no
 * `num_samples`).
 */
const struct polars_error_t *polars_expr_date_range(const struct polars_expr_t *start,
                                                    const struct polars_expr_t *end,
                                                    const uint8_t *interval,
                                                    uintptr_t interval_len,
                                                    enum polars_closed_window_t closed_window,
                                                    const struct polars_expr_t **out);

/**
 * As `polars_expr_date_range`, with a list of dates for each row.
 */
const struct polars_error_t *polars_expr_date_ranges(const struct polars_expr_t *start,
                                                     const struct polars_expr_t *end,
                                                     const uint8_t *interval,
                                                     uintptr_t interval_len,
                                                     enum polars_closed_window_t closed,
                                                     const struct polars_expr_t **out);

/**
 * Component-wise `Datetime` constructor (`pl.datetime`). `ambiguous` controls how a DST
 * fall-back local time resolves; passed through as a string-literal expression, matching
 * upstream's own `DatetimeArgs::ambiguous: Expr` field.
 */
const struct polars_error_t *polars_expr_datetime(const struct polars_expr_t *year,
                                                  const struct polars_expr_t *month,
                                                  const struct polars_expr_t *day,
                                                  const struct polars_expr_t *hour,
                                                  const struct polars_expr_t *minute,
                                                  const struct polars_expr_t *second,
                                                  const struct polars_expr_t *microsecond,
                                                  enum polars_time_unit_t time_unit,
                                                  const uint8_t *tz,
                                                  uintptr_t tz_len,
                                                  const uint8_t *ambiguous,
                                                  uintptr_t ambiguous_len,
                                                  const struct polars_expr_t **out);

/**
 * Generates a `Datetime` column from `start` to `end`, spaced `interval` apart, at resolution
 * `time_unit` and (optionally) time zone `tz`/`tz_len` (empty = naive). `pl.datetime_range`,
 * scoped the same way as [`polars_expr_date_range`].
 */
const struct polars_error_t *polars_expr_datetime_range(const struct polars_expr_t *start,
                                                        const struct polars_expr_t *end,
                                                        const uint8_t *interval,
                                                        uintptr_t interval_len,
                                                        enum polars_closed_window_t closed_window,
                                                        enum polars_time_unit_t time_unit,
                                                        const uint8_t *tz,
                                                        uintptr_t tz_len,
                                                        const struct polars_expr_t **out);

/**
 * As `polars_expr_datetime_range`, but with `PolarsTimeUnitInvalid`, the unit is that of `start`
 * and `end`.
 */
const struct polars_error_t *polars_expr_datetime_range_in_unit(const struct polars_expr_t *start,
                                                                const struct polars_expr_t *end,
                                                                const uint8_t *interval,
                                                                uintptr_t interval_len,
                                                                enum polars_closed_window_t closed,
                                                                enum polars_time_unit_t time_unit,
                                                                const uint8_t *tz,
                                                                uintptr_t tz_len,
                                                                const struct polars_expr_t **out);

/**
 * As `polars_expr_datetime_range_in_unit`, with a list of datetimes for each row.
 */
const struct polars_error_t *polars_expr_datetime_ranges(const struct polars_expr_t *start,
                                                         const struct polars_expr_t *end,
                                                         const uint8_t *interval,
                                                         uintptr_t interval_len,
                                                         enum polars_closed_window_t closed,
                                                         enum polars_time_unit_t time_unit,
                                                         const uint8_t *tz,
                                                         uintptr_t tz_len,
                                                         const struct polars_expr_t **out);

/**
 * As `polars_expr_datetime`, with an expression for `ambiguous`.
 */
const struct polars_error_t *polars_expr_datetime_with_ambiguous(
    const struct polars_expr_t *year,
    const struct polars_expr_t *month,
    const struct polars_expr_t *day,
    const struct polars_expr_t *hour,
    const struct polars_expr_t *minute,
    const struct polars_expr_t *second,
    const struct polars_expr_t *microsecond,
    enum polars_time_unit_t time_unit,
    const uint8_t *tz,
    uintptr_t tz_len,
    const struct polars_expr_t *ambiguous,
    const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_degrees(const struct polars_expr_t *expr);

void polars_expr_destroy(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_diff(const struct polars_expr_t *expr,
                                             const struct polars_expr_t *n,
                                             enum polars_null_behavior_t null_behavior);

const struct polars_expr_t *polars_expr_div(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_dot(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_drop_nans(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_drop_nulls(const struct polars_expr_t *expr);

const struct polars_error_t *polars_expr_dt_add_business_days(const struct polars_expr_t *expr,
                                                              const struct polars_expr_t *n,
                                                              const bool *week_mask,
                                                              const struct polars_expr_t *holidays,
                                                              enum polars_roll_t roll,
                                                              const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_dt_base_utc_offset(const struct polars_expr_t *a);

/**
 * Changes the underlying `TimeUnit` and rescales the data accordingly (e.g. `:ms` -> `:ns`
 * multiplies by 1e6). Compare [`polars_expr_dt_with_time_unit`], which relabels without rescaling.
 * Fallible for the same reason as [`polars_expr_dt_timestamp`] above.
 */
const struct polars_error_t *polars_expr_dt_cast_time_unit(const struct polars_expr_t *expr,
                                                           enum polars_time_unit_t unit,
                                                           const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_dt_century(const struct polars_expr_t *a);

/**
 * Combines a Date/Datetime `expr` with a Time `time`, producing a new Datetime at the given
 * `TimeUnit`. Fallible for the same reason as [`polars_expr_dt_timestamp`] above.
 */
const struct polars_error_t *polars_expr_dt_combine(const struct polars_expr_t *expr,
                                                    const struct polars_expr_t *time,
                                                    enum polars_time_unit_t unit,
                                                    const struct polars_expr_t **out);

/**
 * `convert_time_zone`: re-labels the same instant into a different (mandatory) time zone,
 * e.g. UTC -> "America/New_York". Fails if `tz` is not a valid IANA time zone name.
 */
const struct polars_error_t *polars_expr_dt_convert_time_zone(const struct polars_expr_t *expr,
                                                              const uint8_t *tz,
                                                              uintptr_t tz_len,
                                                              const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_dt_date(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_day(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_days_in_month(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_dst_offset(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_hour(const struct polars_expr_t *a);

const struct polars_error_t *polars_expr_dt_is_business_day(const struct polars_expr_t *expr,
                                                            const bool *week_mask,
                                                            const struct polars_expr_t *holidays,
                                                            const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_dt_is_leap_year(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_iso_year(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_microsecond(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_millennium(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_millisecond(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_minute(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_month(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_month_end(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_month_start(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_nanosecond(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_offset_by(const struct polars_expr_t *a,
                                                     const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_dt_ordinal_day(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_quarter(const struct polars_expr_t *a);

/**
 * Replaces the named date/time components of a Date/Datetime `expr` with the values from the
 * given expressions (each may be a full column expression, not just a scalar). `ambiguous`
 * controls how a resulting local time that occurs twice (e.g. a DST fall-back) is resolved --
 * same string values as `polars_expr_dt_replace_time_zone`'s `ambiguous` parameter. Infallible:
 * unlike `combine`/`cast_time_unit`/`with_time_unit` above, every argument here is already an
 * `Expr`, with no C-enum conversion that could reject an out-of-range value.
 */
const struct polars_expr_t *polars_expr_dt_replace(const struct polars_expr_t *expr,
                                                   const struct polars_expr_t *year,
                                                   const struct polars_expr_t *month,
                                                   const struct polars_expr_t *day,
                                                   const struct polars_expr_t *hour,
                                                   const struct polars_expr_t *minute,
                                                   const struct polars_expr_t *second,
                                                   const struct polars_expr_t *microsecond,
                                                   const struct polars_expr_t *ambiguous);

/**
 * `replace_time_zone`: attaches/strips/re-attaches a time zone label to the *same* local
 * wall-clock values (unlike `convert_time_zone`, which preserves the instant).
 * A null `tz` means "strip the time zone back to naive" (`time_zone = None`).
 */
const struct polars_error_t *polars_expr_dt_replace_time_zone(
    const struct polars_expr_t *expr,
    const uint8_t *tz,
    uintptr_t tz_len,
    const struct polars_expr_t *ambiguous,
    enum polars_non_existent_t non_existent,
    const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_dt_round(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_dt_second(const struct polars_expr_t *a);

const struct polars_error_t *polars_expr_dt_strftime(const struct polars_expr_t *expr,
                                                     const uint8_t *format,
                                                     uintptr_t len,
                                                     const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_dt_time(const struct polars_expr_t *a);

/**
 * Fallible since `polars_time_unit_t` mirrors a Julia-side `@cenum` and must reject an
 * out-of-range value rather than let `to_time_unit` panic across the FFI boundary.
 */
const struct polars_error_t *polars_expr_dt_timestamp(const struct polars_expr_t *expr,
                                                      enum polars_time_unit_t unit,
                                                      const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_dt_total_days(const struct polars_expr_t *a,
                                                      bool fractional);

const struct polars_expr_t *polars_expr_dt_total_hours(const struct polars_expr_t *a,
                                                       bool fractional);

const struct polars_expr_t *polars_expr_dt_total_microseconds(const struct polars_expr_t *a,
                                                              bool fractional);

const struct polars_expr_t *polars_expr_dt_total_milliseconds(const struct polars_expr_t *a,
                                                              bool fractional);

const struct polars_expr_t *polars_expr_dt_total_minutes(const struct polars_expr_t *a,
                                                         bool fractional);

const struct polars_expr_t *polars_expr_dt_total_nanoseconds(const struct polars_expr_t *a,
                                                             bool fractional);

const struct polars_expr_t *polars_expr_dt_total_seconds(const struct polars_expr_t *a,
                                                         bool fractional);

const struct polars_expr_t *polars_expr_dt_truncate(const struct polars_expr_t *a,
                                                    const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_dt_week(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_weekday(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_dt_year(const struct polars_expr_t *a);

/**
 * Component-wise `Duration` constructor (`pl.duration`).
 */
const struct polars_error_t *polars_expr_duration(const struct polars_expr_t *weeks,
                                                  const struct polars_expr_t *days,
                                                  const struct polars_expr_t *hours,
                                                  const struct polars_expr_t *minutes,
                                                  const struct polars_expr_t *seconds,
                                                  const struct polars_expr_t *milliseconds,
                                                  const struct polars_expr_t *microseconds,
                                                  const struct polars_expr_t *nanoseconds,
                                                  enum polars_time_unit_t time_unit,
                                                  const struct polars_expr_t **out);

/**
 * A placeholder for "the values in this group", used to build the `agg` expression passed to
 * `pivot` (e.g. `element().sum()`) -- substituted in-place with the actual value column filtered
 * to the current group at plan-build time.
 */
const struct polars_expr_t *polars_expr_element(void);

/**
 * Infallible -- `Expr::entropy` only builds a plan node.
 */
const struct polars_expr_t *polars_expr_entropy(const struct polars_expr_t *expr,
                                                double base,
                                                bool normalize);

const struct polars_expr_t *polars_expr_eq(const struct polars_expr_t *a,
                                           const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_eq_missing(const struct polars_expr_t *a,
                                                   const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_erf(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_erfc(const struct polars_expr_t *expr);

/**
 * Exponentially-weighted moving average. `alpha` must already be resolved to a concrete decay
 * factor in `(0, 1]` by the caller (the `com`/`span`/`half_life`/`alpha` parameterizations all
 * reduce to this single value client-side).
 */
const struct polars_expr_t *polars_expr_ewm_mean(const struct polars_expr_t *expr,
                                                 double alpha,
                                                 bool adjust,
                                                 uintptr_t min_samples,
                                                 bool ignore_nulls);

const struct polars_error_t *polars_expr_ewm_mean_by(const struct polars_expr_t *expr,
                                                     const struct polars_expr_t *by,
                                                     const uint8_t *half_life,
                                                     uintptr_t half_life_len,
                                                     const struct polars_expr_t **out);

/**
 * Exponentially-weighted moving standard deviation. See `polars_expr_ewm_mean` for `alpha`.
 */
const struct polars_expr_t *polars_expr_ewm_std(const struct polars_expr_t *expr,
                                                double alpha,
                                                bool adjust,
                                                bool bias,
                                                uintptr_t min_samples,
                                                bool ignore_nulls);

/**
 * Exponentially-weighted moving sum. See `polars_expr_ewm_mean` for `alpha`.
 */
const struct polars_expr_t *polars_expr_ewm_sum(const struct polars_expr_t *expr,
                                                double alpha,
                                                uintptr_t min_samples,
                                                bool ignore_nulls);

const struct polars_error_t *polars_expr_ewm_sum_by(const struct polars_expr_t *expr,
                                                    const struct polars_expr_t *by,
                                                    const uint8_t *half_life,
                                                    uintptr_t half_life_len,
                                                    const struct polars_expr_t **out);

/**
 * Exponentially-weighted moving variance. See `polars_expr_ewm_mean` for `alpha`.
 */
const struct polars_expr_t *polars_expr_ewm_var(const struct polars_expr_t *expr,
                                                double alpha,
                                                bool adjust,
                                                bool bias,
                                                uintptr_t min_samples,
                                                bool ignore_nulls);

const struct polars_expr_t *polars_expr_exp(const struct polars_expr_t *expr);

/**
 * Infallible -- `Expr::extend_constant` only builds a plan node.
 */
const struct polars_expr_t *polars_expr_extend_constant(const struct polars_expr_t *expr,
                                                        const struct polars_expr_t *value,
                                                        const struct polars_expr_t *n);

/**
 * The fields with these names of the struct whose fields `polars_expr_struct_with_fields` changes.
 */
const struct polars_error_t *polars_expr_field(const uint8_t *const *names,
                                               const uintptr_t *lens,
                                               uintptr_t n,
                                               const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_fill_nan(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_fill_null(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *b);

/**
 * `limit` applies only to the `Backward`/`Forward` strategies and is ignored otherwise; a null
 * `limit` means unlimited.
 */
const struct polars_expr_t *polars_expr_fill_null_with_strategy(
    const struct polars_expr_t *expr,
    enum polars_fill_null_strategy_t strategy,
    const uint32_t *limit);

/**
 * `Expr::filter` -- filters `expr`'s own values by `predicate`, both evaluated in the same
 * context (typically inside `agg`, e.g. `col("x").filter(col("x") > 0).sum()`). Distinct from
 * `polars_lazy_frame_filter`, which filters a whole frame's rows.
 */
const struct polars_expr_t *polars_expr_filter(const struct polars_expr_t *expr,
                                               const struct polars_expr_t *predicate);

const struct polars_expr_t *polars_expr_first(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_flatten(const struct polars_expr_t *expr,
                                                bool empty_as_null,
                                                bool keep_nulls);

const struct polars_expr_t *polars_expr_floor(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_floor_div(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *b);

/**
 * `pl.format`: fills a `{}`-templated format string with `exprs`, one per placeholder, in order.
 * Another number of placeholders than of expressions is an error.
 */
const struct polars_error_t *polars_expr_format(const uint8_t *fmt,
                                                uintptr_t fmt_len,
                                                const struct polars_expr_t *const *exprs,
                                                uintptr_t n,
                                                const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_gather(const struct polars_expr_t *expr,
                                               const struct polars_expr_t *idx,
                                               bool null_on_oob);

const struct polars_expr_t *polars_expr_gather_every(const struct polars_expr_t *expr,
                                                     uintptr_t n,
                                                     uintptr_t offset);

/**
 * `Expr::get` -- a scalar counterpart to `polars_expr_gather` (which takes a vector of indices);
 * `index` is itself an expression (typically a `lit`), 0-based, and may be negative.
 */
const struct polars_expr_t *polars_expr_get(const struct polars_expr_t *expr,
                                            const struct polars_expr_t *index,
                                            bool null_on_oob);

const struct polars_expr_t *polars_expr_gt(const struct polars_expr_t *a,
                                           const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_hash_with_seed(const struct polars_expr_t *expr,
                                                       uint64_t seed);

/**
 * `Expr::head` -- the first `length` elements of `expr`'s result (`length: null` = upstream's
 * own default of 10).
 */
const struct polars_expr_t *polars_expr_head(const struct polars_expr_t *expr,
                                             const uintptr_t *length);

/**
 * `bins` and `bin_count` may be null.
 */
const struct polars_error_t *polars_expr_hist(const struct polars_expr_t *expr,
                                              const struct polars_expr_t *bins,
                                              const uintptr_t *bin_count,
                                              bool include_category,
                                              bool include_breakpoint,
                                              const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_implode(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_implode_in_any_order(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_index_of(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *b);

/**
 * The values of `expr`, which a Julia function gets to see: it gets each column, or group of it, as
 * a series. What it returns doesn't matter. `release` is as in [`polars_expr_map_columns`].
 */
const struct polars_error_t *polars_expr_inspect(const struct polars_expr_t *expr,
                                                 UdfCallback call,
                                                 UdfRelease release,
                                                 const void *user,
                                                 const struct polars_expr_t **out);

/**
 * Generates a sequence of integers from `start` to `end` (exclusive), spaced `step` apart, typed
 * `dtype`. `pl.int_range`.
 */
const struct polars_error_t *polars_expr_int_range(const struct polars_expr_t *start,
                                                   const struct polars_expr_t *end,
                                                   int64_t step,
                                                   enum polars_value_type_t dtype,
                                                   const struct polars_expr_t **out);

/**
 * A list of the integers from `start` to `end` (exclusive) for each row. `pl.int_ranges`.
 */
const struct polars_error_t *polars_expr_int_ranges(const struct polars_expr_t *start,
                                                    const struct polars_expr_t *end,
                                                    const struct polars_expr_t *step,
                                                    enum polars_value_type_t dtype,
                                                    const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_interpolate(const struct polars_expr_t *expr,
                                                    enum polars_interpolation_method_t method);

const struct polars_expr_t *polars_expr_interpolate_by(const struct polars_expr_t *a,
                                                       const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_is_between(const struct polars_expr_t *expr,
                                                   const struct polars_expr_t *lower,
                                                   const struct polars_expr_t *upper,
                                                   enum polars_closed_interval_t closed);

const struct polars_error_t *polars_expr_is_close(const struct polars_expr_t *expr,
                                                  const struct polars_expr_t *other,
                                                  double abs_tol,
                                                  double rel_tol,
                                                  bool nans_equal,
                                                  const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_is_duplicated(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_is_empty(const struct polars_expr_t *expr,
                                                 bool ignore_nulls);

const struct polars_expr_t *polars_expr_is_finite(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_is_first_distinct(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_is_in(const struct polars_expr_t *a,
                                              const struct polars_expr_t *b);

/**
 * `polars_expr_is_in`, but a null is in a list that has one.
 */
const struct polars_expr_t *polars_expr_is_in_nulls_equal(const struct polars_expr_t *a,
                                                          const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_is_infinite(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_is_last_distinct(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_is_nan(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_is_not_null(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_is_null(const struct polars_expr_t *expr);

/**
 * `descending` or `nulls_last` is null if either order is fine.
 */
const struct polars_error_t *polars_expr_is_sorted(const struct polars_expr_t *expr,
                                                   const bool *descending,
                                                   const bool *nulls_last,
                                                   const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_is_unique(const struct polars_expr_t *expr);

/**
 * The aggregation form of `item()`: errors if the expression evaluates to `!= 1` values, unless
 * `allow_empty` is set, in which case zero values also succeeds (producing `null`). Distinct from
 * `DataFrame`/`Series` `item()`, which is a `(1,1)`-shape accessor, not an aggregation -- the two
 * share a name upstream but are different functions.
 */
const struct polars_expr_t *polars_expr_item(const struct polars_expr_t *expr, bool allow_empty);

const struct polars_expr_t *polars_expr_keep_name(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_kurtosis(const struct polars_expr_t *expr,
                                                 bool fisher,
                                                 bool bias);

const struct polars_expr_t *polars_expr_last(const struct polars_expr_t *expr);

/**
 * `pl.len()`: the number of rows in the current context (a whole frame, or the current group
 * inside `agg`).
 */
const struct polars_expr_t *polars_expr_len(void);

const struct polars_expr_t *polars_expr_linear_space(const struct polars_expr_t *start,
                                                     const struct polars_expr_t *end,
                                                     const struct polars_expr_t *num_samples,
                                                     enum polars_closed_interval_t closed);

const struct polars_error_t *polars_expr_linear_spaces(const struct polars_expr_t *start,
                                                       const struct polars_expr_t *end,
                                                       const struct polars_expr_t *num_samples,
                                                       enum polars_closed_interval_t closed,
                                                       bool as_array,
                                                       const struct polars_expr_t **out);

/**
 * `Lists.agg`: like `eval`, but the per-row expression is expected to reduce to a single scalar
 * (`EvalVariant::ListAgg` instead of `::List`) -- needed for e.g. `n_unique` per row, which
 * `eval` alone cannot express (it stays list-shaped).
 */
const struct polars_expr_t *polars_expr_list_agg(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *evaluation);

const struct polars_expr_t *polars_expr_list_all(const struct polars_expr_t *a, bool ignore_nulls);

const struct polars_expr_t *polars_expr_list_any(const struct polars_expr_t *a, bool ignore_nulls);

const struct polars_expr_t *polars_expr_list_arg_max(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_arg_min(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_contains(const struct polars_expr_t *a,
                                                      const struct polars_expr_t *other,
                                                      bool nulls_equal);

const struct polars_expr_t *polars_expr_list_count_matches(const struct polars_expr_t *a,
                                                           const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_list_diff(const struct polars_expr_t *a,
                                                  int64_t n,
                                                  enum polars_null_behavior_t null_behavior);

const struct polars_expr_t *polars_expr_list_drop_nulls(const struct polars_expr_t *a);

/**
 * `Lists.eval`: runs `evaluation` once per row, with `element()` bound to that row's list values
 * -- the same that `reverse` and `unique` above are made from.
 */
const struct polars_expr_t *polars_expr_list_eval(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *evaluation);

const struct polars_expr_t *polars_expr_list_first(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_gather(const struct polars_expr_t *a,
                                                    const struct polars_expr_t *index,
                                                    bool null_on_oob);

const struct polars_expr_t *polars_expr_list_gather_every(const struct polars_expr_t *a,
                                                          const struct polars_expr_t *n,
                                                          const struct polars_expr_t *offset);

const struct polars_expr_t *polars_expr_list_get(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *index,
                                                 bool null_on_oob);

const struct polars_expr_t *polars_expr_list_head(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_list_join(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *separator,
                                                  bool ignore_nulls);

const struct polars_expr_t *polars_expr_list_last(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_lengths(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_max(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_mean(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_median(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_min(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_n_unique(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_reverse(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_sample_fraction(const struct polars_expr_t *a,
                                                             const struct polars_expr_t *fraction,
                                                             bool with_replacement,
                                                             bool shuffle,
                                                             const uint64_t *seed);

const struct polars_expr_t *polars_expr_list_sample_n(const struct polars_expr_t *a,
                                                      const struct polars_expr_t *n,
                                                      bool with_replacement,
                                                      bool shuffle,
                                                      const uint64_t *seed);

const struct polars_expr_t *polars_expr_list_set_difference(const struct polars_expr_t *a,
                                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_list_set_intersection(const struct polars_expr_t *a,
                                                              const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_list_set_symmetric_difference(
    const struct polars_expr_t *a, const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_list_shift(const struct polars_expr_t *a,
                                                   const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_list_slice(const struct polars_expr_t *a,
                                                   const struct polars_expr_t *offset,
                                                   const struct polars_expr_t *length);

const struct polars_expr_t *polars_expr_list_sort(const struct polars_expr_t *a,
                                                  bool descending,
                                                  bool nulls_last);

const struct polars_expr_t *polars_expr_list_std(const struct polars_expr_t *a, uint8_t ddof);

const struct polars_expr_t *polars_expr_list_sum(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_tail(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_list_to_array(const struct polars_expr_t *a,
                                                      uintptr_t width);

/**
 * A map from a list of structs with the fields `key` and `value`.
 */
const struct polars_expr_t *polars_expr_list_to_map(const struct polars_expr_t *a);

/**
 * Converts a `List` column to a `Struct` column, one field per list position, named `names[i]`.
 * `names.len()` fixes the field count (and so the schema) -- a row whose list is shorter gets
 * `null` for the missing trailing fields; longer is a runtime error (upstream's own behavior).
 */
const struct polars_error_t *polars_expr_list_to_struct(const struct polars_expr_t *a,
                                                        const uint8_t *const *names,
                                                        const uintptr_t *lens,
                                                        uintptr_t num_names,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_list_union(const struct polars_expr_t *a,
                                                   const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_list_unique(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_unique_stable(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_list_var(const struct polars_expr_t *a, uint8_t ddof);

const struct polars_expr_t *polars_expr_lit_series(const struct polars_series_t *series);

/**
 * An `Int128`, or a `UInt128` if it isn't `signed`, from its upper and lower half.
 */
const struct polars_expr_t *polars_expr_literal_128_bits(uint64_t high, uint64_t low, bool signed_);

const struct polars_expr_t *polars_expr_literal_bool(bool value);

const struct polars_expr_t *polars_expr_literal_f32(float value);

const struct polars_expr_t *polars_expr_literal_i32(int32_t value);

const struct polars_expr_t *polars_expr_literal_i64(int64_t value);

const struct polars_expr_t *polars_expr_literal_null(void);

/**
 * The first value of `series` as a single value with its type.
 */
const struct polars_error_t *polars_expr_literal_scalar(const struct polars_series_t *series,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_literal_u32(uint32_t value);

const struct polars_expr_t *polars_expr_literal_u64(uint64_t value);

/**
 * A float without a type of its own, as `polars_expr_literal_untyped_int` is for an integer.
 */
const struct polars_expr_t *polars_expr_literal_untyped_float(double value);

/**
 * An integer without a type of its own, which is what `lit(1)` is in Rust: it takes the type of the
 * integer or float column it is combined with, or a wider one if it doesn't fit in there.
 */
const struct polars_expr_t *polars_expr_literal_untyped_int(int64_t value);

const struct polars_error_t *polars_expr_literal_utf8(const uint8_t *s,
                                                      uintptr_t len,
                                                      const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_log(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_log1p(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_lower_bound(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_lt(const struct polars_expr_t *a,
                                           const struct polars_expr_t *b);

/**
 * An expression that calls a Julia function on whole columns, batches or groups of them.
 *
 * `return_type` is a borrowed series whose dtype is the one the function returns. If it is null,
 * polars calls the function on dummy data to find out. `elementwise` promises that rows are
 * independent, `returns_scalar` that the function returns one value per group.
 *
 * With `expand`, an expression that stands for several columns gives an input for each of them.
 * Without it, there is one result for each of these columns.
 *
 * `release(user)` is called exactly once, whether this succeeds or not.
 *
 * If `call` is null, a query fails instead of calling the function. Julia needs that while it
 * precompiles a package, which never ends once a thread of polars' has run Julia code. `release`
 * can be null too, for the same reason.
 */
const struct polars_error_t *polars_expr_map_columns(const struct polars_expr_t *const *exprs,
                                                     uintptr_t n,
                                                     UdfCallback call,
                                                     UdfRelease release,
                                                     const void *user,
                                                     const struct polars_series_t *return_type,
                                                     bool elementwise,
                                                     bool returns_scalar,
                                                     bool expand,
                                                     const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_map_contains_key(const struct polars_expr_t *a,
                                                         const struct polars_expr_t *key);

const struct polars_expr_t *polars_expr_map_entries(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_map_get(const struct polars_expr_t *a,
                                                const struct polars_expr_t *key);

const struct polars_expr_t *polars_expr_map_keys(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_map_lengths(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_map_values(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_max(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_max_by(const struct polars_expr_t *expr,
                                               const struct polars_expr_t *by);

const struct polars_error_t *polars_expr_max_horizontal(const struct polars_expr_t *const *exprs,
                                                        uintptr_t n,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_mean(const struct polars_expr_t *expr);

const struct polars_error_t *polars_expr_mean_horizontal(const struct polars_expr_t *const *exprs,
                                                         uintptr_t n,
                                                         bool ignore_nulls,
                                                         const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_median(const struct polars_expr_t *expr);

/**
 * Whether both are the same expression, without computing anything.
 */
bool polars_expr_meta_equal(const struct polars_expr_t *a, const struct polars_expr_t *b);

bool polars_expr_meta_has_multiple_outputs(const struct polars_expr_t *expr);

/**
 * The `index`-th expression that `expr` is directly made of, counting from 0.
 */
const struct polars_error_t *polars_expr_meta_inputs_get(const struct polars_expr_t *expr,
                                                         uintptr_t index,
                                                         const struct polars_expr_t **out);

/**
 * The number of expressions that `expr` is directly made of.
 */
uintptr_t polars_expr_meta_inputs_len(const struct polars_expr_t *expr);

bool polars_expr_meta_is_column(const struct polars_expr_t *expr);

bool polars_expr_meta_is_column_selection(const struct polars_expr_t *expr, bool allow_aliasing);

bool polars_expr_meta_is_literal(const struct polars_expr_t *expr, bool allow_aliasing);

bool polars_expr_meta_is_regex_projection(const struct polars_expr_t *expr);

/**
 * Fails if the expression has no single well-defined output name (e.g. a wildcard or a
 * selector-expanded expression).
 */
const struct polars_error_t *polars_expr_meta_output_name(const struct polars_expr_t *expr,
                                                          const void *user,
                                                          IOCallback callback);

const struct polars_error_t *polars_expr_meta_root_names_get(const struct polars_expr_t *expr,
                                                             uintptr_t index,
                                                             const void *user,
                                                             IOCallback callback);

uintptr_t polars_expr_meta_root_names_len(const struct polars_expr_t *expr);

/**
 * Whether the result of `expr` has the given shape. `schema` is a frame with the columns that it is
 * for, or null.
 */
const struct polars_error_t *polars_expr_meta_shape(const struct polars_expr_t *expr,
                                                    enum polars_expr_shape_t shape,
                                                    const struct polars_dataframe_t *schema,
                                                    bool *out);

/**
 * Backs both `tree_format` (`display_as_dot = false`) and `show_graph` (`true`). No schema is
 * threaded through, so unresolved column types show as untyped.
 */
const struct polars_error_t *polars_expr_meta_tree_format(const struct polars_expr_t *expr,
                                                          bool display_as_dot,
                                                          const void *user,
                                                          IOCallback callback);

const struct polars_expr_t *polars_expr_meta_undo_aliases(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_min(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_min_by(const struct polars_expr_t *expr,
                                               const struct polars_expr_t *by);

const struct polars_error_t *polars_expr_min_horizontal(const struct polars_expr_t *const *exprs,
                                                        uintptr_t n,
                                                        const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_mode(const struct polars_expr_t *expr,
                                              bool maintain_order,
                                              const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_mul(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_n_unique(const struct polars_expr_t *expr);

/**
 * Gives the column of `expr` the name that a Julia function makes of it, or with `fields`, each
 * field of its structs. The function gets a series with the name, and returns one with the new
 * name. `release` is as in
 * [`polars_expr_map_columns`].
 */
const struct polars_error_t *polars_expr_name_map(const struct polars_expr_t *expr,
                                                  bool fields,
                                                  UdfCallback call,
                                                  UdfRelease release,
                                                  const void *user,
                                                  const struct polars_expr_t **out);

/**
 * Replaces what matches `pattern` in the name of the column by `value`. `pattern` is a regex, or
 * the text itself if `literal`.
 */
const struct polars_error_t *polars_expr_name_replace(const struct polars_expr_t *expr,
                                                      const uint8_t *pattern,
                                                      uintptr_t pattern_len,
                                                      const uint8_t *value,
                                                      uintptr_t value_len,
                                                      bool literal,
                                                      const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_name_strip_prefix(const struct polars_expr_t *a,
                                                           const uint8_t *prefix,
                                                           uintptr_t len,
                                                           const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_name_strip_suffix(const struct polars_expr_t *a,
                                                           const uint8_t *suffix,
                                                           uintptr_t len,
                                                           const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_nan_max(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_nan_min(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_neg(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_neq_missing(const struct polars_expr_t *a,
                                                    const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_not(const struct polars_expr_t *expr);

const struct polars_error_t *polars_expr_nth(int64_t n, const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_null_count(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_or(const struct polars_expr_t *a,
                                           const struct polars_expr_t *b);

/**
 * `order_by` is a single optional expr (null = none). An empty `partition_by` with a null
 * `order_by` is valid -- the whole frame is treated as one group (see the whole-frame-sentinel
 * substitution below).
 */
const struct polars_error_t *polars_expr_over(const struct polars_expr_t *expr,
                                              const struct polars_expr_t *const *partition_by,
                                              uintptr_t n_partition_by,
                                              const struct polars_expr_t *order_by,
                                              bool descending,
                                              bool nulls_last,
                                              enum polars_window_mapping_t mapping,
                                              const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_pct_change(const struct polars_expr_t *a,
                                                   const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_peak_max(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_peak_min(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_pearson_corr(const struct polars_expr_t *a,
                                                     const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_pow(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

const struct polars_error_t *polars_expr_prefix(const struct polars_expr_t *expr,
                                                const uint8_t *name,
                                                uintptr_t len,
                                                const struct polars_expr_t **out);

/**
 * Prefixes every *field name* of a Struct-typed `expr` (not the expression's own output name --
 * contrast [`polars_expr_prefix`], which does that). Gated `#[cfg(feature = "dtype-struct")]` in
 * polars-plan, already active here (same feature the rest of the `Structs` namespace needs).
 */
const struct polars_error_t *polars_expr_prefix_fields(const struct polars_expr_t *expr,
                                                       const uint8_t *name,
                                                       uintptr_t len,
                                                       const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_product(const struct polars_expr_t *expr);

/**
 * Bins continuous values into discrete categories based on their quantiles. `probs` are the
 * quantile cut points in `[0, 1]`; the result is a `Categorical` column. `allow_duplicates`
 * controls whether repeated quantile breakpoints (common with few distinct values) are silently
 * collapsed instead of raising. See `polars_expr_cut` for `labels`/error conditions.
 */
const struct polars_error_t *polars_expr_qcut(const struct polars_expr_t *expr,
                                              const double *probs,
                                              uintptr_t n_probs,
                                              const uint8_t *const *labels,
                                              const uintptr_t *label_lens,
                                              uintptr_t n_labels,
                                              bool left_closed,
                                              bool allow_duplicates,
                                              const struct polars_expr_t **out);

/**
 * Like `polars_expr_qcut`, but with `n_bins` uniformly-spaced quantile probabilities instead of
 * an explicit `probs` array.
 */
const struct polars_error_t *polars_expr_qcut_uniform(const struct polars_expr_t *expr,
                                                      uintptr_t n_bins,
                                                      const uint8_t *const *labels,
                                                      const uintptr_t *label_lens,
                                                      uintptr_t n_labels,
                                                      bool left_closed,
                                                      bool allow_duplicates,
                                                      const struct polars_expr_t **out);

/**
 * `polars_expr_qcut` as a struct, as `polars_expr_cut_with_breaks`. Without `probs`, the quantiles
 * are those of `n_probs` bins with the same number of values.
 */
const struct polars_error_t *polars_expr_qcut_with_breaks(const struct polars_expr_t *expr,
                                                          const double *probs,
                                                          uintptr_t n_probs,
                                                          const uint8_t *const *labels,
                                                          const uintptr_t *label_lens,
                                                          uintptr_t n_labels,
                                                          bool left_closed,
                                                          bool allow_duplicates,
                                                          const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_quantile(const struct polars_expr_t *expr,
                                                 const struct polars_expr_t *quantile,
                                                 enum polars_quantile_method_t method);

const struct polars_expr_t *polars_expr_radians(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_rank(const struct polars_expr_t *expr,
                                             enum polars_rank_method_t method,
                                             bool descending);

const struct polars_expr_t *polars_expr_rank_random(const struct polars_expr_t *expr,
                                                    bool descending,
                                                    const uint64_t *seed);

/**
 * The same bits as another type: that of `dtype`, or the signed or unsigned integer of the same
 * size if it is null.
 */
const struct polars_expr_t *polars_expr_reinterpret(const struct polars_expr_t *expr,
                                                    bool signed_,
                                                    const struct polars_series_t *dtype);

const struct polars_expr_t *polars_expr_rem(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_repeat(const struct polars_expr_t *value,
                                               const struct polars_expr_t *n);

const struct polars_expr_t *polars_expr_repeat_by(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_replace(const struct polars_expr_t *expr,
                                                const struct polars_expr_t *old,
                                                const struct polars_expr_t *new_);

const struct polars_expr_t *polars_expr_replace_strict(const struct polars_expr_t *expr,
                                                       const struct polars_expr_t *old,
                                                       const struct polars_expr_t *new_,
                                                       const struct polars_expr_t *default_);

/**
 * Infallible -- `Expr::reshape` only builds a plan node.
 */
const struct polars_expr_t *polars_expr_reshape(const struct polars_expr_t *expr,
                                                const int64_t *dims,
                                                uintptr_t n_dims);

const struct polars_expr_t *polars_expr_reverse(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_rle(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_rle_id(const struct polars_expr_t *expr);

/**
 * `Expr::rolling`: `expr` over the windows `(t + offset, t + offset + period]` of `index_column`.
 */
const struct polars_error_t *polars_expr_rolling(const struct polars_expr_t *expr,
                                                 const struct polars_expr_t *index_column,
                                                 const uint8_t *period,
                                                 uintptr_t period_len,
                                                 const uint8_t *offset,
                                                 uintptr_t offset_len,
                                                 enum polars_closed_window_t closed,
                                                 const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_rolling_corr(const struct polars_expr_t *a,
                                                     const struct polars_expr_t *b,
                                                     uintptr_t window_size,
                                                     uintptr_t min_periods,
                                                     uint8_t ddof);

const struct polars_expr_t *polars_expr_rolling_cov(const struct polars_expr_t *a,
                                                    const struct polars_expr_t *b,
                                                    uintptr_t window_size,
                                                    uintptr_t min_periods,
                                                    uint8_t ddof);

const struct polars_expr_t *polars_expr_rolling_kurtosis(const struct polars_expr_t *expr,
                                                         uintptr_t window_size,
                                                         uintptr_t min_periods,
                                                         bool center,
                                                         bool fisher,
                                                         bool bias);

const struct polars_expr_t *polars_expr_rolling_max(const struct polars_expr_t *expr,
                                                    uintptr_t window_size,
                                                    uintptr_t min_periods,
                                                    bool center);

const struct polars_error_t *polars_expr_rolling_max_by(const struct polars_expr_t *expr,
                                                        const struct polars_expr_t *by,
                                                        const uint8_t *window_size,
                                                        uintptr_t window_size_len,
                                                        uintptr_t min_periods,
                                                        enum polars_closed_window_t closed,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_rolling_mean(const struct polars_expr_t *expr,
                                                     uintptr_t window_size,
                                                     uintptr_t min_periods,
                                                     bool center);

const struct polars_error_t *polars_expr_rolling_mean_by(const struct polars_expr_t *expr,
                                                         const struct polars_expr_t *by,
                                                         const uint8_t *window_size,
                                                         uintptr_t window_size_len,
                                                         uintptr_t min_periods,
                                                         enum polars_closed_window_t closed,
                                                         const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_rolling_median(const struct polars_expr_t *expr,
                                                       uintptr_t window_size,
                                                       uintptr_t min_periods,
                                                       bool center);

const struct polars_error_t *polars_expr_rolling_median_by(const struct polars_expr_t *expr,
                                                           const struct polars_expr_t *by,
                                                           const uint8_t *window_size,
                                                           uintptr_t window_size_len,
                                                           uintptr_t min_periods,
                                                           enum polars_closed_window_t closed,
                                                           const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_rolling_min(const struct polars_expr_t *expr,
                                                    uintptr_t window_size,
                                                    uintptr_t min_periods,
                                                    bool center);

const struct polars_error_t *polars_expr_rolling_min_by(const struct polars_expr_t *expr,
                                                        const struct polars_expr_t *by,
                                                        const uint8_t *window_size,
                                                        uintptr_t window_size_len,
                                                        uintptr_t min_periods,
                                                        enum polars_closed_window_t closed,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_rolling_quantile(const struct polars_expr_t *expr,
                                                         uintptr_t window_size,
                                                         uintptr_t min_periods,
                                                         bool center,
                                                         double quantile,
                                                         enum polars_quantile_method_t method);

const struct polars_error_t *polars_expr_rolling_quantile_by(const struct polars_expr_t *expr,
                                                             const struct polars_expr_t *by,
                                                             const uint8_t *window_size,
                                                             uintptr_t window_size_len,
                                                             uintptr_t min_periods,
                                                             enum polars_closed_window_t closed,
                                                             double quantile,
                                                             enum polars_quantile_method_t method,
                                                             const struct polars_expr_t **out);

/**
 * `seed` is only used by the method `random`, and may be null.
 */
const struct polars_expr_t *polars_expr_rolling_rank(const struct polars_expr_t *expr,
                                                     uintptr_t window_size,
                                                     uintptr_t min_periods,
                                                     bool center,
                                                     enum polars_rolling_rank_method_t method,
                                                     const uint64_t *seed);

/**
 * `seed` is only used by the method `random`, and may be null.
 */
const struct polars_error_t *polars_expr_rolling_rank_by(const struct polars_expr_t *expr,
                                                         const struct polars_expr_t *by,
                                                         const uint8_t *window_size,
                                                         uintptr_t window_size_len,
                                                         uintptr_t min_periods,
                                                         enum polars_closed_window_t closed,
                                                         enum polars_rolling_rank_method_t method,
                                                         const uint64_t *seed,
                                                         const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_rolling_skew(const struct polars_expr_t *expr,
                                                     uintptr_t window_size,
                                                     uintptr_t min_periods,
                                                     bool center,
                                                     bool bias);

const struct polars_expr_t *polars_expr_rolling_std(const struct polars_expr_t *expr,
                                                    uintptr_t window_size,
                                                    uintptr_t min_periods,
                                                    bool center,
                                                    uint8_t ddof);

const struct polars_error_t *polars_expr_rolling_std_by(const struct polars_expr_t *expr,
                                                        const struct polars_expr_t *by,
                                                        const uint8_t *window_size,
                                                        uintptr_t window_size_len,
                                                        uintptr_t min_periods,
                                                        enum polars_closed_window_t closed,
                                                        uint8_t ddof,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_rolling_sum(const struct polars_expr_t *expr,
                                                    uintptr_t window_size,
                                                    uintptr_t min_periods,
                                                    bool center);

const struct polars_error_t *polars_expr_rolling_sum_by(const struct polars_expr_t *expr,
                                                        const struct polars_expr_t *by,
                                                        const uint8_t *window_size,
                                                        uintptr_t window_size_len,
                                                        uintptr_t min_periods,
                                                        enum polars_closed_window_t closed,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_rolling_var(const struct polars_expr_t *expr,
                                                    uintptr_t window_size,
                                                    uintptr_t min_periods,
                                                    bool center,
                                                    uint8_t ddof);

const struct polars_error_t *polars_expr_rolling_var_by(const struct polars_expr_t *expr,
                                                        const struct polars_expr_t *by,
                                                        const uint8_t *window_size,
                                                        uintptr_t window_size_len,
                                                        uintptr_t min_periods,
                                                        enum polars_closed_window_t closed,
                                                        uint8_t ddof,
                                                        const struct polars_expr_t **out);

/**
 * `polars_expr_rolling_mean` and the like, where the values of a window are multiplied by its
 * `window_size` weights. `ddof` is for the standard deviation and the variance, `quantile` and
 * `method` are for the quantile.
 */
const struct polars_expr_t *polars_expr_rolling_weighted(const struct polars_expr_t *expr,
                                                         enum polars_rolling_function_t function,
                                                         uintptr_t window_size,
                                                         const double *weights,
                                                         uintptr_t min_periods,
                                                         bool center,
                                                         uint8_t ddof,
                                                         double quantile,
                                                         enum polars_quantile_method_t method);

const struct polars_expr_t *polars_expr_round(const struct polars_expr_t *expr,
                                              uint32_t decimals,
                                              enum polars_round_mode_t mode);

const struct polars_error_t *polars_expr_round_sig_figs(const struct polars_expr_t *expr,
                                                        int32_t digits,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_sample_any_order(const struct polars_expr_t *expr,
                                                         const struct polars_expr_t *amount,
                                                         bool is_fraction,
                                                         bool with_replacement,
                                                         const uint64_t *seed);

const struct polars_expr_t *polars_expr_sample_frac(const struct polars_expr_t *expr,
                                                    const struct polars_expr_t *frac,
                                                    bool with_replacement,
                                                    bool shuffle,
                                                    const uint64_t *seed);

const struct polars_expr_t *polars_expr_sample_n(const struct polars_expr_t *expr,
                                                 const struct polars_expr_t *n,
                                                 bool with_replacement,
                                                 bool shuffle,
                                                 const uint64_t *seed);

const struct polars_error_t *polars_expr_search_sorted(const struct polars_expr_t *expr,
                                                       const struct polars_expr_t *element,
                                                       enum polars_search_sorted_side_t side,
                                                       bool descending,
                                                       const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_selector_all(void);

/**
 * Selects columns by 0-based index; negative indices count back from the end.
 */
const struct polars_expr_t *polars_expr_selector_by_index(const int64_t *indices,
                                                          uintptr_t n,
                                                          bool strict);

const struct polars_error_t *polars_expr_selector_by_name(const uint8_t *const *names,
                                                          const uintptr_t *lens,
                                                          uintptr_t n,
                                                          bool strict,
                                                          const struct polars_expr_t **out);

/**
 * Datetime columns with one of the units, and with one of the time zones, where `"*"` is any of
 * them. Those without a time zone are selected if `naive`.
 */
const struct polars_error_t *polars_expr_selector_datetime(bool ns,
                                                           bool us,
                                                           bool ms,
                                                           const uint8_t *const *zones,
                                                           const uintptr_t *zone_lens,
                                                           uintptr_t n_zones,
                                                           bool naive,
                                                           const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_selector_difference(const struct polars_expr_t *a,
                                                             const struct polars_expr_t *b,
                                                             const struct polars_expr_t **out);

/**
 * `ByDType(AnyOf([...]))` -- backs `string`/`boolean`/`binary`/`date`/`time` (dtypes with no
 * dedicated `DataTypeSelector` variant, so they must route through `AnyOf` rather than
 * `dtype_simple` above) and the explicit `by_dtype([...])`. Fallible per-element: `to_dtype`
 * rejects type codes that need parameters it can't carry (Datetime/Duration/Decimal/List/Struct)
 * -- see `polars_value_type_t::to_dtype`'s own doc. That is intentional here too: those
 * parametrized dtypes are reached via `dtype_simple` instead, so hitting this error path from
 * e.g. `by_dtype([Datetime])` is a real, expected error, not a bug.
 */
const struct polars_error_t *polars_expr_selector_dtype_any_of(
    const enum polars_value_type_t *value_types, uintptr_t n, const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_selector_dtype_simple(
    enum polars_dtype_selector_kind_t kind);

/**
 * The columns with the dtype of any of these series, whose values aren't read.
 */
const struct polars_error_t *polars_expr_selector_dtypes_of(struct polars_series_t *const *series,
                                                            uintptr_t n,
                                                            const struct polars_expr_t **out);

/**
 * Duration columns with one of the units.
 */
const struct polars_expr_t *polars_expr_selector_duration(bool ns, bool us, bool ms);

/**
 * The identity element for selector combinators (`empty() | s == s`, `empty() & s == empty()`).
 */
const struct polars_expr_t *polars_expr_selector_empty(void);

const struct polars_error_t *polars_expr_selector_exclusive_or(const struct polars_expr_t *a,
                                                               const struct polars_expr_t *b,
                                                               const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_selector_intersect(const struct polars_expr_t *a,
                                                            const struct polars_expr_t *b,
                                                            const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_selector_map(void);

/**
 * Backs `matches` (verbatim regex) and the regex-sugar `starts_with`/`ends_with`/`contains`
 * (anchored/escaped literal substrings) -- all four build a `Selector::Matches(pattern)`, differing
 * only in how `pattern` is derived from the caller's raw string. Anchoring and escaping happen
 * here, not on the Julia side: Julia has no built-in regex-metacharacter escaper (`escape_string`
 * escapes string *literals*, not regex syntax), so hand-rolling that table would otherwise have
 * to happen twice.
 */
const struct polars_error_t *polars_expr_selector_matches(enum polars_selector_match_kind_t kind,
                                                          const uint8_t *pattern,
                                                          uintptr_t len,
                                                          const struct polars_expr_t **out);

/**
 * List columns, or Array columns if `is_array`, whose elements have a dtype that `inner` selects,
 * and with that `width`. Null pointers stand for any.
 */
const struct polars_error_t *polars_expr_selector_nested_of(const struct polars_expr_t *inner,
                                                            bool is_array,
                                                            const uintptr_t *width,
                                                            const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_selector_union(const struct polars_expr_t *a,
                                                        const struct polars_expr_t *b,
                                                        const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_shift(const struct polars_expr_t *a,
                                              const struct polars_expr_t *b);

/**
 * `shift(n, fill_value)` -- unlike the existing binary `shift(n)` (no fill), out-of-range rows
 * get `fill_value` instead of `null`.
 */
const struct polars_expr_t *polars_expr_shift_and_fill(const struct polars_expr_t *expr,
                                                       const struct polars_expr_t *n,
                                                       const struct polars_expr_t *fill_value);

/**
 * The expression as polars writes it in its error messages and query plans.
 */
const struct polars_error_t *polars_expr_show(const struct polars_expr_t *expr,
                                              const void *user,
                                              IOCallback callback);

/**
 * Infallible -- `Expr::shuffle` only builds a plan node. `seed` null means "draw one from the OS".
 */
const struct polars_expr_t *polars_expr_shuffle(const struct polars_expr_t *expr,
                                                const uint64_t *seed);

const struct polars_expr_t *polars_expr_sign(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_sin(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_sinh(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_skew(const struct polars_expr_t *expr, bool bias);

/**
 * `Expr::slice` -- both `offset` and `length` are themselves expressions (typically `lit`s);
 * `offset` may be negative (counts from the end).
 */
const struct polars_expr_t *polars_expr_slice(const struct polars_expr_t *expr,
                                              const struct polars_expr_t *offset,
                                              const struct polars_expr_t *length);

/**
 * `Expr::sort` -- sorts `expr`'s own values (as opposed to `polars_expr_sort_by_nulls_last`, which
 * sorts by a different key).
 */
const struct polars_expr_t *polars_expr_sort(const struct polars_expr_t *expr,
                                             bool descending,
                                             bool nulls_last,
                                             bool multithreaded,
                                             bool maintain_order);

/**
 * `descending` and `nulls_last` have a value for each of the `by`.
 */
const struct polars_expr_t *polars_expr_sort_by_nulls_last(const struct polars_expr_t *expr,
                                                           const struct polars_expr_t *const *by,
                                                           uintptr_t n_by,
                                                           const bool *descending,
                                                           const bool *nulls_last,
                                                           bool maintain_order);

const struct polars_expr_t *polars_expr_spearman_rank_corr(const struct polars_expr_t *a,
                                                           const struct polars_expr_t *b,
                                                           bool propagate_nans);

const struct polars_expr_t *polars_expr_sqrt(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_std(const struct polars_expr_t *expr, uint8_t ddof);

const struct polars_expr_t *polars_expr_str_contains(const struct polars_expr_t *a,
                                                     const struct polars_expr_t *pat,
                                                     bool strict);

const struct polars_error_t *polars_expr_str_contains_any(const struct polars_expr_t *expr,
                                                          const struct polars_expr_t *patterns,
                                                          bool ascii_case_insensitive,
                                                          const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_str_contains_literal(const struct polars_expr_t *a,
                                                             const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_count_matches(const struct polars_expr_t *a,
                                                          const struct polars_expr_t *pat,
                                                          bool literal);

/**
 * The result is a Binary column.
 */
const struct polars_error_t *polars_expr_str_decode(const struct polars_expr_t *expr,
                                                    enum polars_transfer_encoding_t encoding,
                                                    bool strict,
                                                    const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_str_encode(const struct polars_expr_t *expr,
                                                    enum polars_transfer_encoding_t encoding,
                                                    const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_str_ends_with(const struct polars_expr_t *a,
                                                      const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_escape_regex(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_str_extract(const struct polars_expr_t *a,
                                                    const struct polars_expr_t *pat,
                                                    uintptr_t group_index);

const struct polars_expr_t *polars_expr_str_extract_all(const struct polars_expr_t *a,
                                                        const struct polars_expr_t *b);

/**
 * Named-capture-group regex extraction into a `Struct` column (one field per named group).
 * `pat` is a plain string, not an `Expr` -- upstream compiles the regex at plan time to
 * determine the output `Struct`'s schema (field names/count), so it cannot vary per row.
 */
const struct polars_error_t *polars_expr_str_extract_groups(const struct polars_expr_t *a,
                                                            const uint8_t *pat,
                                                            uintptr_t pat_len,
                                                            const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_str_extract_many(const struct polars_expr_t *expr,
                                                          const struct polars_expr_t *patterns,
                                                          bool ascii_case_insensitive,
                                                          bool overlapping,
                                                          bool leftmost,
                                                          const struct polars_expr_t **out);

/**
 * Position (not just presence, unlike `contains`) of the first regex match.
 */
const struct polars_expr_t *polars_expr_str_find(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *pat,
                                                 bool strict);

const struct polars_expr_t *polars_expr_str_find_literal(const struct polars_expr_t *a,
                                                         const struct polars_expr_t *pat);

const struct polars_error_t *polars_expr_str_find_many(const struct polars_expr_t *expr,
                                                       const struct polars_expr_t *patterns,
                                                       bool ascii_case_insensitive,
                                                       bool overlapping,
                                                       bool leftmost,
                                                       const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_str_from_code_point(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_str_head(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *b);

/**
 * Aggregating join-with-separator across *all* rows into a single value (upstream `str.join`,
 * the replacement for the deprecated `str.concat`) -- distinct from `Lists.join` above, which
 * joins each row's own list independently. `delimiter` is a plain string (not an `Expr`) because
 * the aggregation itself has no per-row context to evaluate a column expression against.
 */
const struct polars_error_t *polars_expr_str_join(const struct polars_expr_t *a,
                                                  const uint8_t *delimiter,
                                                  uintptr_t delimiter_len,
                                                  bool ignore_nulls,
                                                  const struct polars_expr_t **out);

/**
 * The dtype is that of `dtype`, whose values aren't read.
 */
const struct polars_error_t *polars_expr_str_json_decode(const struct polars_expr_t *expr,
                                                         const struct polars_series_t *dtype,
                                                         const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_str_json_path_match(const struct polars_expr_t *a,
                                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_len_bytes(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_str_len_chars(const struct polars_expr_t *a);

const struct polars_error_t *polars_expr_str_normalize(const struct polars_expr_t *expr,
                                                       enum polars_unicode_form_t form,
                                                       const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_str_pad_end(const struct polars_expr_t *a,
                                                     const struct polars_expr_t *length,
                                                     uint32_t fill_char,
                                                     const struct polars_expr_t **out);

/**
 * `fill_char` crosses the FFI boundary as a `u32` codepoint (there is no C `char32_t` binding on
 * the Julia side) and is fallible since not every `u32` is a valid Unicode scalar value.
 */
const struct polars_error_t *polars_expr_str_pad_start(const struct polars_expr_t *a,
                                                       const struct polars_expr_t *length,
                                                       uint32_t fill_char,
                                                       const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_str_replace(const struct polars_expr_t *a,
                                                    const struct polars_expr_t *pat,
                                                    const struct polars_expr_t *value,
                                                    bool literal);

const struct polars_expr_t *polars_expr_str_replace_all(const struct polars_expr_t *a,
                                                        const struct polars_expr_t *pat,
                                                        const struct polars_expr_t *value,
                                                        bool literal);

const struct polars_error_t *polars_expr_str_replace_many(const struct polars_expr_t *expr,
                                                          const struct polars_expr_t *patterns,
                                                          const struct polars_expr_t *replace_with,
                                                          bool ascii_case_insensitive,
                                                          bool leftmost,
                                                          const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_str_replace_n(const struct polars_expr_t *a,
                                                      const struct polars_expr_t *pat,
                                                      const struct polars_expr_t *value,
                                                      bool literal,
                                                      int64_t n);

const struct polars_expr_t *polars_expr_str_reverse(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_str_slice(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *offset,
                                                  const struct polars_expr_t *length);

const struct polars_expr_t *polars_expr_str_split(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_split_exact(const struct polars_expr_t *a,
                                                        const struct polars_expr_t *by,
                                                        uintptr_t n);

const struct polars_expr_t *polars_expr_str_split_exact_inclusive(const struct polars_expr_t *a,
                                                                  const struct polars_expr_t *by,
                                                                  uintptr_t n);

const struct polars_expr_t *polars_expr_str_split_inclusive(const struct polars_expr_t *a,
                                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_split_regex(const struct polars_expr_t *a,
                                                        const struct polars_expr_t *pat,
                                                        bool strict,
                                                        bool inclusive);

/**
 * Struct-typed split: exactly `n` fields, the remainder (if any) folded into the last one.
 * Distinct from `polars_expr_str_split` above, which produces a variable-length `List<String>`.
 */
const struct polars_expr_t *polars_expr_str_splitn(const struct polars_expr_t *a,
                                                   const struct polars_expr_t *by,
                                                   uintptr_t n);

const struct polars_expr_t *polars_expr_str_starts_with(const struct polars_expr_t *a,
                                                        const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_strip_chars(const struct polars_expr_t *a,
                                                        const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_strip_chars_end(const struct polars_expr_t *a,
                                                            const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_strip_chars_start(const struct polars_expr_t *a,
                                                              const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_strip_prefix(const struct polars_expr_t *a,
                                                         const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_strip_suffix(const struct polars_expr_t *a,
                                                         const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_str_tail(const struct polars_expr_t *a,
                                                 const struct polars_expr_t *b);

const struct polars_error_t *polars_expr_str_to_date(const struct polars_expr_t *expr,
                                                     const uint8_t *format,
                                                     uintptr_t format_len,
                                                     bool strict,
                                                     bool exact,
                                                     const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_str_to_datetime(const struct polars_expr_t *expr,
                                                         const uint8_t *format,
                                                         uintptr_t format_len,
                                                         enum polars_time_unit_t time_unit,
                                                         bool strict,
                                                         bool exact,
                                                         const struct polars_expr_t **out);

/**
 * As `polars_expr_str_to_datetime`, but into a time zone. `ambiguous` is what to do with a time
 * that the zone has twice.
 */
const struct polars_error_t *polars_expr_str_to_datetime_in_zone(
    const struct polars_expr_t *expr,
    const uint8_t *format,
    uintptr_t format_len,
    enum polars_time_unit_t time_unit,
    const uint8_t *tz,
    uintptr_t tz_len,
    bool strict,
    bool exact,
    const struct polars_expr_t *ambiguous,
    const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_str_to_decimal(const struct polars_expr_t *expr,
                                                       uintptr_t scale);

const struct polars_error_t *polars_expr_str_to_integer(const struct polars_expr_t *a,
                                                        const struct polars_expr_t *base,
                                                        enum polars_value_type_t dtype,
                                                        bool strict,
                                                        const struct polars_expr_t **out);

/**
 * As `polars_expr_str_to_integer`, into the dtype of `dtype`, whose values aren't read:
 * `polars_value_type_t` has no integers of 128 bits.
 */
const struct polars_error_t *polars_expr_str_to_integer_of(const struct polars_expr_t *a,
                                                           const struct polars_expr_t *base,
                                                           const struct polars_series_t *dtype,
                                                           bool strict,
                                                           const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_str_to_lowercase(const struct polars_expr_t *a);

const struct polars_error_t *polars_expr_str_to_time(const struct polars_expr_t *expr,
                                                     const uint8_t *format,
                                                     uintptr_t format_len,
                                                     bool strict,
                                                     const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_str_to_titlecase(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_str_to_uppercase(const struct polars_expr_t *a);

const struct polars_expr_t *polars_expr_str_zfill(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *b);

/**
 * Strict cast: raises on overflow/loss instead of `polars_expr_cast`'s non-strict "overflow
 * becomes null" behavior. The two modes are separate functions rather than one function with a
 * mode flag, mirroring upstream's own `Expr::strict_cast`/`Expr::cast` split (note upstream's
 * *Python* `Expr.cast(dtype, strict=True)` defaults to the strict branch, so `cast` here is the
 * non-default one).
 */
const struct polars_error_t *polars_expr_strict_cast(const struct polars_expr_t *expr,
                                                     enum polars_value_type_t dtype,
                                                     const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_strict_cast_categorical(const struct polars_expr_t *expr,
                                                                 const struct polars_expr_t **out);

/**
 * `polars_expr_cast_datetime`, which raises where that one makes a null, see
 * [`polars_expr_strict_cast`].
 */
const struct polars_error_t *polars_expr_strict_cast_datetime(const struct polars_expr_t *expr,
                                                              enum polars_time_unit_t unit,
                                                              const uint8_t *tz,
                                                              uintptr_t tz_len,
                                                              const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_strict_cast_decimal(const struct polars_expr_t *expr,
                                                             uintptr_t precision,
                                                             uintptr_t scale,
                                                             const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_strict_cast_duration(const struct polars_expr_t *expr,
                                                              enum polars_time_unit_t unit,
                                                              const struct polars_expr_t **out);

const struct polars_error_t *polars_expr_struct_drop(const struct polars_expr_t *a,
                                                     const uint8_t *const *names,
                                                     const uintptr_t *lens,
                                                     uintptr_t n,
                                                     bool strict,
                                                     const struct polars_expr_t **out);

/**
 * `polars_expr_struct_with_fields`, but the result only has the fields that `fields` makes.
 */
const struct polars_expr_t *polars_expr_struct_eval(const struct polars_expr_t *a,
                                                    const struct polars_expr_t *const *fields,
                                                    uintptr_t n_fields);

const struct polars_expr_t *polars_expr_struct_field_by_index(const struct polars_expr_t *a,
                                                              int64_t fieldidx);

const struct polars_error_t *polars_expr_struct_field_by_name(const struct polars_expr_t *a,
                                                              const uint8_t *name,
                                                              uintptr_t len,
                                                              const struct polars_expr_t **out);

/**
 * Stands for several columns, one for each of the fields. A name can be a regex, or `*` for all of
 * them.
 */
const struct polars_error_t *polars_expr_struct_field_by_names(const struct polars_expr_t *a,
                                                               const uint8_t *const *names,
                                                               const uintptr_t *lens,
                                                               uintptr_t n,
                                                               const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_struct_json_encode(const struct polars_expr_t *expr);

const struct polars_error_t *polars_expr_struct_rename_fields(const struct polars_expr_t *a,
                                                              const uint8_t *const *names,
                                                              const uintptr_t *lens,
                                                              uintptr_t num_names,
                                                              const struct polars_expr_t **out);

/**
 * Applies each of `fields` to the struct's selected field(s) in place (via `pl.field("x")...`
 * inside each expression), leaving other fields untouched -- upstream `struct.with_fields`.
 */
const struct polars_expr_t *polars_expr_struct_with_fields(
    const struct polars_expr_t *a, const struct polars_expr_t *const *fields, uintptr_t n_fields);

const struct polars_expr_t *polars_expr_sub(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

const struct polars_error_t *polars_expr_suffix(const struct polars_expr_t *expr,
                                                const uint8_t *name,
                                                uintptr_t len,
                                                const struct polars_expr_t **out);

/**
 * Suffixes every *field name* of a Struct-typed `expr` (not the expression's own output name --
 * contrast [`polars_expr_suffix`], which does that). Same feature gate as
 * [`polars_expr_prefix_fields`] above.
 */
const struct polars_error_t *polars_expr_suffix_fields(const struct polars_expr_t *expr,
                                                       const uint8_t *name,
                                                       uintptr_t len,
                                                       const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_sum(const struct polars_expr_t *expr);

const struct polars_error_t *polars_expr_sum_horizontal(const struct polars_expr_t *const *exprs,
                                                        uintptr_t n,
                                                        bool ignore_nulls,
                                                        const struct polars_expr_t **out);

/**
 * `Expr::tail` -- the last `length` elements of `expr`'s result (`length: null` = upstream's own
 * default of 10).
 */
const struct polars_expr_t *polars_expr_tail(const struct polars_expr_t *expr,
                                             const uintptr_t *length);

const struct polars_expr_t *polars_expr_tan(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_tanh(const struct polars_expr_t *expr);

/**
 * Generates a `Time` column from `start` to `end`, spaced `interval` apart. `pl.time_range`.
 * Unlike `date_range`/`datetime_range`, upstream's `time_range` takes `start`/`end` directly
 * (not `Option`) and is infallible once `interval` itself parses.
 */
const struct polars_error_t *polars_expr_time_range(const struct polars_expr_t *start,
                                                    const struct polars_expr_t *end,
                                                    const uint8_t *interval,
                                                    uintptr_t interval_len,
                                                    enum polars_closed_window_t closed_window,
                                                    const struct polars_expr_t **out);

/**
 * A list of times for each row, from `start` to `end`.
 */
const struct polars_error_t *polars_expr_time_ranges(const struct polars_expr_t *start,
                                                     const struct polars_expr_t *end,
                                                     const uint8_t *interval,
                                                     uintptr_t interval_len,
                                                     enum polars_closed_window_t closed,
                                                     const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_to_lowercase(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_to_physical(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_to_uppercase(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_top_k(const struct polars_expr_t *a,
                                              const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_top_k_by(const struct polars_expr_t *expr,
                                                 const struct polars_expr_t *k,
                                                 const struct polars_expr_t *const *by,
                                                 uintptr_t n_by,
                                                 const bool *descending);

const struct polars_expr_t *polars_expr_trunc_div(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *b);

const struct polars_expr_t *polars_expr_trunc_rem(const struct polars_expr_t *a,
                                                  const struct polars_expr_t *b);

const struct polars_error_t *polars_expr_truncate(const struct polars_expr_t *expr,
                                                  uint32_t decimals,
                                                  const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_unique(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_unique_counts(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_unique_stable(const struct polars_expr_t *expr);

const struct polars_expr_t *polars_expr_upper_bound(const struct polars_expr_t *expr);

const struct polars_error_t *polars_expr_value_counts(const struct polars_expr_t *expr,
                                                      bool sort,
                                                      bool parallel,
                                                      const uint8_t *name,
                                                      uintptr_t name_len,
                                                      bool normalize,
                                                      const struct polars_expr_t **out);

const struct polars_expr_t *polars_expr_var(const struct polars_expr_t *expr, uint8_t ddof);

/**
 * Chained `when(c1).then(v1).when(c2).then(v2)....otherwise(otherwise)`, given as two parallel
 * expr-slices (`conds`/`vals`) plus a final `otherwise`. `n == 0` returns `otherwise` unchanged.
 */
const struct polars_expr_t *polars_expr_when_then(const struct polars_expr_t *const *conds,
                                                  const struct polars_expr_t *const *vals,
                                                  uintptr_t n,
                                                  const struct polars_expr_t *otherwise);

const struct polars_expr_t *polars_expr_when_then_otherwise(const struct polars_expr_t *cond,
                                                            const struct polars_expr_t *then,
                                                            const struct polars_expr_t *otherwise);

const struct polars_expr_t *polars_expr_x_log_y(const struct polars_expr_t *x,
                                                const struct polars_expr_t *y,
                                                double base);

const struct polars_expr_t *polars_expr_xor(const struct polars_expr_t *a,
                                            const struct polars_expr_t *b);

/**
 * Stops the queries that run on threads of their own, soon but not at once: polars looks now and
 * then whether it should. They end with an error, and so do those that are started before all of
 * them are over.
 *
 * For Ctrl-C. In Python, polars has a signal handler for it, which Julia's own would never let run.
 * The only other way to make polars stop is what it does itself when there is no space left on the
 * disk.
 */
void polars_interrupt_queries(void);

/**
 * The `k` rows with the smallest values of `exprs`, see [`polars_lazy_frame_top_k`].
 */
void polars_lazy_frame_bottom_k(struct polars_lazy_frame_t *df,
                                uintptr_t k,
                                const struct polars_expr_t *const *exprs,
                                uintptr_t nexprs,
                                const bool *descending,
                                bool maintain_order);

void polars_lazy_frame_cache(struct polars_lazy_frame_t *df);

struct polars_lazy_frame_t *polars_lazy_frame_clone(struct polars_lazy_frame_t *df);

const struct polars_error_t *polars_lazy_frame_collect(struct polars_lazy_frame_t *df,
                                                       enum polars_engine_t engine,
                                                       struct polars_dataframe_t **out);

/**
 * Collects the `n` `frames` at once, so that what they have in common is computed once. `out`
 * receives an array of `n` frames. Each is the caller's, and the array itself is freed by
 * [`polars_dataframe_array_free`].
 */
const struct polars_error_t *polars_lazy_frame_collect_all(
    struct polars_lazy_frame_t *const *frames,
    uintptr_t n,
    enum polars_engine_t engine,
    struct polars_dataframe_t ***out);

/**
 * [`polars_lazy_frame_collect_all`](crate::dataframe::polars_lazy_frame_collect_all) on another
 * thread, as [`polars_lazy_frame_collect_async`] is for a single query. `out` receives the array of
 * `n` frames.
 */
const struct polars_error_t *polars_lazy_frame_collect_all_async(
    struct polars_lazy_frame_t *const *frames,
    uintptr_t n,
    enum polars_engine_t engine,
    CollectNotify notify,
    void *handle,
    struct polars_dataframe_t ***out,
    const struct polars_error_t **out_err);

/**
 * Starts `df` on another thread and returns at once. When the query is done, writes its result to
 * `out` and null to `out_err`, or its error to `out_err`, then calls `notify(handle)`.
 *
 * If this returns an error, the query was not started and `notify` is never called. Otherwise
 * `out`, `out_err` and `handle` must stay valid until `notify` is called.
 */
const struct polars_error_t *polars_lazy_frame_collect_async(struct polars_lazy_frame_t *df,
                                                             enum polars_engine_t engine,
                                                             CollectNotify notify,
                                                             void *handle,
                                                             struct polars_dataframe_t **out,
                                                             const struct polars_error_t **out_err);

/**
 * Starts `df` on another thread, and returns at once with the handle to read its result from, with
 * [`polars_batches_next`]. All batches but the last have `chunk_size` rows, or as many as polars
 * likes if that is null.
 */
const struct polars_error_t *polars_lazy_frame_collect_batches(struct polars_lazy_frame_t *df,
                                                               enum polars_engine_t engine,
                                                               bool maintain_order,
                                                               const uintptr_t *chunk_size,
                                                               struct polars_batches_t **out);

/**
 * Resolves the lazy frame's schema (without collecting it) and returns it as an ArrowSchema
 * according to the Arrow C Data interface, wrapping the columns in a struct field the same way
 * `polars_dataframe_schema` does. Unlike that function, this one is fallible (schema resolution
 * can fail on an unresolved lazy plan) and so returns via out-param + `polars_error_t` rather
 * than by value.
 */
const struct polars_error_t *polars_lazy_frame_collect_schema(struct polars_lazy_frame_t *df,
                                                              ArrowSchema *out);

/**
 * `how` selects the concat mode.
 */
const struct polars_error_t *polars_lazy_frame_concat(struct polars_lazy_frame_t *const *lfs,
                                                      uintptr_t n,
                                                      enum polars_concat_how_t how,
                                                      struct polars_lazy_frame_t **out);

/**
 * The columns of all frames side by side. With `strict`, they need the same number of rows,
 * otherwise the shorter ones are filled up with nulls.
 */
const struct polars_error_t *polars_lazy_frame_concat_horizontal(
    struct polars_lazy_frame_t *const *lfs,
    uintptr_t n,
    bool strict,
    struct polars_lazy_frame_t **out);

void polars_lazy_frame_count(struct polars_lazy_frame_t *df);

void polars_lazy_frame_destroy(struct polars_lazy_frame_t *df);

const struct polars_error_t *polars_lazy_frame_drop(struct polars_lazy_frame_t *lf,
                                                    const uint8_t *const *names,
                                                    const uintptr_t *lens,
                                                    uintptr_t n,
                                                    bool strict,
                                                    struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_drop_nans(struct polars_lazy_frame_t *lf,
                                                         const uint8_t *const *names,
                                                         const uintptr_t *lens,
                                                         uintptr_t n,
                                                         struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_drop_nulls(struct polars_lazy_frame_t *lf,
                                                          const uint8_t *const *names,
                                                          const uintptr_t *lens,
                                                          uintptr_t n,
                                                          struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_explain(struct polars_lazy_frame_t *df,
                                                       bool optimized,
                                                       const void *user,
                                                       IOCallback callback);

/**
 * The optimized plan that [`polars_lazy_frame_collect_all`] runs for the `n` `frames`.
 */
const struct polars_error_t *polars_lazy_frame_explain_all(
    struct polars_lazy_frame_t *const *frames, uintptr_t n, const void *user, IOCallback callback);

/**
 * The plan as a tree, in the text that [`polars_lazy_frame_explain`] writes.
 */
const struct polars_error_t *polars_lazy_frame_explain_tree(struct polars_lazy_frame_t *df,
                                                            bool optimized,
                                                            const void *user,
                                                            IOCallback callback);

const struct polars_error_t *polars_lazy_frame_explode(struct polars_lazy_frame_t *lf,
                                                       const uint8_t *const *names,
                                                       const uintptr_t *lens,
                                                       uintptr_t n,
                                                       bool empty_as_null,
                                                       bool keep_nulls,
                                                       struct polars_lazy_frame_t **out);

void polars_lazy_frame_fill_nan(struct polars_lazy_frame_t *df, const struct polars_expr_t *value);

/**
 * Fills every `null` value across all columns of `df` with `fill_value` (an expression, typically
 * a `lit`). Distinct from `polars_expr_fill_null` (per-expression, inside `select`/`with_columns`).
 */
void polars_lazy_frame_fill_null(struct polars_lazy_frame_t *df,
                                 const struct polars_expr_t *fill_value);

void polars_lazy_frame_filter(struct polars_lazy_frame_t *df, const struct polars_expr_t *expr);

struct polars_lazy_group_by_t *polars_lazy_frame_group_by(struct polars_lazy_frame_t *df,
                                                          const struct polars_expr_t *const *exprs,
                                                          uintptr_t nexprs,
                                                          bool maintain_order);

const struct polars_error_t *polars_lazy_frame_group_by_dynamic(
    struct polars_lazy_frame_t *df,
    const struct polars_expr_t *index_expr,
    const struct polars_expr_t *const *group_by_exprs,
    uintptr_t n_group_by,
    const uint8_t *every,
    uintptr_t every_len,
    const uint8_t *period,
    uintptr_t period_len,
    const uint8_t *offset,
    uintptr_t offset_len,
    enum polars_label_t label,
    bool include_boundaries,
    enum polars_closed_window_t closed_window,
    enum polars_start_by_t start_by,
    struct polars_lazy_group_by_t **out);

void polars_lazy_frame_head(struct polars_lazy_frame_t *df, uintptr_t n);

const struct polars_error_t *polars_lazy_frame_join(
    struct polars_lazy_frame_t *a,
    struct polars_lazy_frame_t *b,
    const struct polars_expr_t *const *exprs_a,
    uintptr_t exprs_a_len,
    const struct polars_expr_t *const *exprs_b,
    uintptr_t exprs_b_len,
    enum polars_join_type_t how,
    const uint8_t *suffix,
    uintptr_t suffix_len,
    enum polars_join_coalesce_t coalesce,
    enum polars_join_validation_t validate,
    bool nulls_equal,
    enum polars_maintain_order_join_t maintain_order,
    const int64_t *slice_offset,
    const uintptr_t *slice_len,
    struct polars_lazy_frame_t **out);

/**
 * At most one of `tolerance` (a duration string, for temporal keys), `tolerance_int` and
 * `tolerance_float` (in the unit of the keys) may be given; the others are null.
 */
const struct polars_error_t *polars_lazy_frame_join_asof_with_coalesce(
    struct polars_lazy_frame_t *a,
    struct polars_lazy_frame_t *b,
    const struct polars_expr_t *on_a,
    const struct polars_expr_t *on_b,
    const uint8_t *const *by_a,
    const uintptr_t *by_a_lens,
    uintptr_t by_a_len,
    const uint8_t *const *by_b,
    const uintptr_t *by_b_lens,
    uintptr_t by_b_len,
    enum polars_asof_strategy_t strategy,
    const uint8_t *tolerance,
    uintptr_t tolerance_len,
    const int64_t *tolerance_int,
    const double *tolerance_float,
    bool allow_eq,
    bool check_sortedness,
    const uint8_t *suffix,
    uintptr_t suffix_len,
    bool nulls_equal,
    enum polars_join_coalesce_t coalesce,
    enum polars_maintain_order_join_t maintain_order,
    struct polars_lazy_frame_t **out);

/**
 * The same with `how: Inner`, the function that libpolars 0.18 has. Remove it once 0.19 is
 * released.
 */
const struct polars_error_t *polars_lazy_frame_join_where(
    struct polars_lazy_frame_t *a,
    struct polars_lazy_frame_t *b,
    const struct polars_expr_t *const *predicates,
    uintptr_t n_predicates,
    const uint8_t *suffix,
    uintptr_t suffix_len,
    struct polars_lazy_frame_t **out);

/**
 * Joins `a` and `b` on the rows for which all of the `predicates` hold, which are evaluated on the
 * columns of both: those of `b` that `a` has too under their name with the suffix. `how` is for the
 * rows without a match.
 */
const struct polars_error_t *polars_lazy_frame_join_where_with_type(
    struct polars_lazy_frame_t *a,
    struct polars_lazy_frame_t *b,
    const struct polars_expr_t *const *predicates,
    uintptr_t n_predicates,
    enum polars_join_type_t how,
    const uint8_t *suffix,
    uintptr_t suffix_len,
    struct polars_lazy_frame_t **out);

/**
 * A frame that a Julia function makes of `lf`, all of it at once. `schema` is a frame with the
 * names and types of its columns, of which the rows don't matter, or null if they are those of
 * `lf`. A result with other columns is an error if `validate`.
 *
 * With `predicate_pushdown`, `projection_pushdown` and `slice_pushdown`, polars may filter the
 * rows, select columns or take the first rows before it calls the function. `release` is as in
 * [`polars_expr_map_columns`].
 */
const struct polars_error_t *polars_lazy_frame_map_batches(struct polars_lazy_frame_t *lf,
                                                           FrameUdfCallback call,
                                                           UdfRelease release,
                                                           const void *user,
                                                           const struct polars_dataframe_t *schema,
                                                           bool validate,
                                                           bool predicate_pushdown,
                                                           bool projection_pushdown,
                                                           bool slice_pushdown,
                                                           struct polars_lazy_frame_t **out);

/**
 * Makes the columns of `df` those of `schema`, a frame whose rows don't matter. `options` and
 * `defaults` have a value for each of its columns: whether to insert nulls if it is missing (1),
 * for missing fields of structs (2), whether to ignore extra fields (4), and whether integers (8)
 * and floats (16) may become larger ones. A column with a `default` that isn't null gets this
 * expression if it is missing.
 */
const struct polars_error_t *polars_lazy_frame_match_to_schema(
    struct polars_lazy_frame_t *df,
    const struct polars_dataframe_t *schema,
    const uint8_t *options,
    const struct polars_expr_t *const *defaults,
    bool ignore_extra_columns,
    struct polars_lazy_frame_t **out);

void polars_lazy_frame_max(struct polars_lazy_frame_t *df);

void polars_lazy_frame_mean(struct polars_lazy_frame_t *df);

void polars_lazy_frame_median(struct polars_lazy_frame_t *df);

/**
 * Merges two frames that are sorted by the columns `keys`. The result is sorted by them too.
 */
const struct polars_error_t *polars_lazy_frame_merge_sorted(struct polars_lazy_frame_t *a,
                                                            struct polars_lazy_frame_t *b,
                                                            const uint8_t *const *keys,
                                                            const uintptr_t *lens,
                                                            uintptr_t n_keys,
                                                            bool maintain_order,
                                                            struct polars_lazy_frame_t **out);

void polars_lazy_frame_min(struct polars_lazy_frame_t *df);

void polars_lazy_frame_null_count(struct polars_lazy_frame_t *df);

/**
 * The optimizations of `df`, as a bit for each one: see [`polars_lazy_frame_set_optimizations`].
 */
uint32_t polars_lazy_frame_optimizations(struct polars_lazy_frame_t *df);

const struct polars_error_t *polars_lazy_frame_pivot(
    struct polars_lazy_frame_t *lf,
    const uint8_t *const *on_names,
    const uintptr_t *on_lens,
    uintptr_t n_on,
    struct polars_dataframe_t *on_columns,
    const uint8_t *const *index_names,
    const uintptr_t *index_lens,
    uintptr_t n_index,
    const uint8_t *const *values_names,
    const uintptr_t *values_lens,
    uintptr_t n_values,
    const struct polars_expr_t *agg,
    bool maintain_order,
    const uint8_t *separator,
    uintptr_t separator_len,
    enum polars_pivot_column_naming_t column_naming,
    struct polars_lazy_frame_t **out);

void polars_lazy_frame_quantile(struct polars_lazy_frame_t *df,
                                const struct polars_expr_t *quantile,
                                enum polars_quantile_method_t method);

const struct polars_error_t *polars_lazy_frame_rename(struct polars_lazy_frame_t *lf,
                                                      const uint8_t *const *existing,
                                                      const uintptr_t *existing_lens,
                                                      const uint8_t *const *new_,
                                                      const uintptr_t *new_lens,
                                                      uintptr_t n,
                                                      bool strict,
                                                      struct polars_lazy_frame_t **out);

void polars_lazy_frame_reverse(struct polars_lazy_frame_t *df);

const struct polars_error_t *polars_lazy_frame_rolling(
    struct polars_lazy_frame_t *df,
    const struct polars_expr_t *index_expr,
    const struct polars_expr_t *const *group_by_exprs,
    uintptr_t n_group_by,
    const uint8_t *period,
    uintptr_t period_len,
    const uint8_t *offset,
    uintptr_t offset_len,
    enum polars_closed_window_t closed_window,
    struct polars_lazy_group_by_t **out);

/**
 * The same without the options that came with 0.19, the function that libpolars 0.18 has. Remove it
 * once 0.19 is released.
 */
const struct polars_error_t *polars_lazy_frame_scan_csv_with_format(
    const uint8_t *const *paths,
    const uintptr_t *path_lens,
    uintptr_t n_paths,
    const uint8_t *data,
    uintptr_t datalen,
    const uintptr_t *n_rows,
    const uint8_t *row_index_name,
    uintptr_t row_index_name_len,
    uint32_t row_index_offset,
    bool has_header,
    uint8_t separator,
    const uint8_t *quote_char,
    const uint8_t *comment_prefix,
    uintptr_t comment_prefix_len,
    uintptr_t skip_rows,
    uintptr_t skip_rows_after_header,
    const uint8_t *null_value,
    uintptr_t null_value_len,
    bool missing_is_null,
    bool truncate_ragged_lines,
    bool try_parse_dates,
    const uintptr_t *infer_schema_length,
    bool ignore_errors,
    bool low_memory,
    bool rechunk,
    bool cache,
    bool glob,
    const uint8_t *include_file_paths,
    uintptr_t include_file_paths_len,
    bool allow_missing_columns,
    const struct polars_dataframe_t *schema_overrides,
    const uint8_t *const *new_columns,
    const uintptr_t *new_column_lens,
    uintptr_t n_new_columns,
    enum polars_csv_encoding_t encoding,
    uintptr_t skip_lines,
    uint8_t eol_char,
    bool decimal_comma,
    bool raise_if_empty,
    const uint8_t *const *null_values,
    const uintptr_t *null_value_lens,
    uintptr_t n_null_values,
    const uint8_t *const *null_value_columns,
    const uintptr_t *null_value_column_lens,
    uintptr_t n_null_value_columns,
    const struct polars_dataframe_t *schema,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * Scans the CSV files at `n_paths` paths. If `n_paths` is 0, the contents of one file are at
 * `data`. `null_values` take the place of `null_value`: those of all columns, or with as many
 * `null_value_columns`, one for each of these. `schema` is an empty frame with the names and types
 * of all columns, and `schema_overrides` one with those to change, whose names don't matter with
 * `overrides_by_position`. `n_new_columns` names replace those of the first columns.
 */
const struct polars_error_t *polars_lazy_frame_scan_csv_with_schema(
    const uint8_t *const *paths,
    const uintptr_t *path_lens,
    uintptr_t n_paths,
    const uint8_t *data,
    uintptr_t datalen,
    const uintptr_t *n_rows,
    const uint8_t *row_index_name,
    uintptr_t row_index_name_len,
    uint32_t row_index_offset,
    bool has_header,
    uint8_t separator,
    const uint8_t *quote_char,
    const uint8_t *comment_prefix,
    uintptr_t comment_prefix_len,
    uintptr_t skip_rows,
    uintptr_t skip_lines,
    uintptr_t skip_rows_after_header,
    uint8_t eol_char,
    bool decimal_comma,
    const uint8_t *null_value,
    uintptr_t null_value_len,
    const uint8_t *const *null_values,
    const uintptr_t *null_value_lens,
    uintptr_t n_null_values,
    const uint8_t *const *null_value_columns,
    const uintptr_t *null_value_column_lens,
    uintptr_t n_null_value_columns,
    bool empty_string_is_null,
    bool truncate_ragged_lines,
    bool try_parse_dates,
    const uintptr_t *infer_schema_length,
    uintptr_t infer_schema_files,
    bool ignore_errors,
    bool low_memory,
    bool glob,
    const uint8_t *include_file_paths,
    uintptr_t include_file_paths_len,
    const struct polars_dataframe_t *schema,
    const struct polars_dataframe_t *schema_overrides,
    bool overrides_by_position,
    const uint8_t *const *new_columns,
    const uintptr_t *new_column_lens,
    uintptr_t n_new_columns,
    enum polars_csv_encoding_t encoding,
    bool raise_if_empty,
    bool ignore_extra_columns,
    bool insert_missing_columns,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * Scans the IPC files at `n_paths` paths. If `paths` is null, the file is the
 * `datalen` bytes in memory at `data`.
 */
const struct polars_error_t *polars_lazy_frame_scan_ipc_sources(
    const uint8_t *const *paths,
    const uintptr_t *path_lens,
    uintptr_t n_paths,
    const uint8_t *data,
    uintptr_t datalen,
    const uintptr_t *n_rows,
    const uint8_t *row_index_name,
    uintptr_t row_index_name_len,
    uint32_t row_index_offset,
    bool rechunk,
    bool cache,
    bool glob,
    const uint8_t *include_file_paths,
    uintptr_t include_file_paths_len,
    const bool *hive_partitioning,
    bool allow_missing_columns,
    bool allow_extra_columns,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * Scans the text files at `n_paths` paths, with a row for each line in the column `name`. If
 * `paths` is null, the file is the `datalen` bytes in memory at `data`.
 */
const struct polars_error_t *polars_lazy_frame_scan_lines(
    const uint8_t *const *paths,
    const uintptr_t *path_lens,
    uintptr_t n_paths,
    const uint8_t *data,
    uintptr_t datalen,
    const uint8_t *name,
    uintptr_t name_len,
    const uintptr_t *n_rows,
    const uint8_t *row_index_name,
    uintptr_t row_index_name_len,
    uint32_t row_index_offset,
    bool glob,
    const uint8_t *include_file_paths,
    uintptr_t include_file_paths_len,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * Scans the NDJSON files at `n_paths` paths. If `paths` is null, the file is the `datalen` bytes in
 * memory at `data`. `schema` and `schema_overrides` are frames whose columns have the names and
 * types to read the file as, or null: the first for all of its columns, the second for some of
 * them. Their rows don't matter.
 */
const struct polars_error_t *polars_lazy_frame_scan_ndjson_with_options(
    const uint8_t *const *paths,
    const uintptr_t *path_lens,
    uintptr_t n_paths,
    const uint8_t *data,
    uintptr_t datalen,
    const uintptr_t *n_rows,
    const uint8_t *row_index_name,
    uintptr_t row_index_name_len,
    uint32_t row_index_offset,
    const uintptr_t *infer_schema_length,
    bool ignore_errors,
    bool low_memory,
    bool rechunk,
    const uint8_t *include_file_paths,
    uintptr_t include_file_paths_len,
    const struct polars_dataframe_t *schema,
    const struct polars_dataframe_t *schema_overrides,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * Scans the Parquet files at `n_paths` paths. If `paths` is null, the file is the
 * `datalen` bytes in memory at `data`.
 */
const struct polars_error_t *polars_lazy_frame_scan_parquet_sources(
    const uint8_t *const *paths,
    const uintptr_t *path_lens,
    uintptr_t n_paths,
    const uint8_t *data,
    uintptr_t datalen,
    const uintptr_t *n_rows,
    const uint8_t *row_index_name,
    uintptr_t row_index_name_len,
    uint32_t row_index_offset,
    enum polars_parquet_parallel_strategy_t parallel,
    bool low_memory,
    bool rechunk,
    bool cache,
    bool glob,
    bool use_statistics,
    bool allow_missing_columns,
    bool allow_extra_columns,
    const uint8_t *include_file_paths,
    uintptr_t include_file_paths_len,
    const bool *hive_partitioning,
    const struct polars_cast_columns_policy_t *cast_policy,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * Leaves out the files and folders whose names start with one of the `n` `prefixes` when a scan
 * looks for files itself, in a folder or by a pattern.
 */
const struct polars_error_t *polars_lazy_frame_scan_set_hidden_prefixes(
    struct polars_lazy_frame_t *lf,
    const uint8_t *const *prefixes,
    const uintptr_t *lens,
    uintptr_t n,
    struct polars_lazy_frame_t **out);

/**
 * Sets the types of the partition columns of a hive partitioned dataset, for a scan of Parquet or
 * IPC files. `schema` is a frame with these columns, or null, and `try_parse_dates` whether to look
 * for dates and times in the columns that it doesn't have.
 */
const struct polars_error_t *polars_lazy_frame_scan_set_hive_types(
    struct polars_lazy_frame_t *lf,
    const struct polars_dataframe_t *schema,
    bool try_parse_dates,
    struct polars_lazy_frame_t **out);

/**
 * Sets the columns that the files of `lf`, a scan of Parquet files, have. `schema` is a frame of
 * which the rows don't matter.
 */
const struct polars_error_t *polars_lazy_frame_scan_set_parquet_schema(
    struct polars_lazy_frame_t *lf,
    const struct polars_dataframe_t *schema,
    struct polars_lazy_frame_t **out);

void polars_lazy_frame_select(struct polars_lazy_frame_t *df,
                              const struct polars_expr_t *const *exprs,
                              uintptr_t nexprs);

/**
 * Turns each of these optimizations on or off, by its bit from the lowest: predicate pushdown,
 * projection pushdown, simplify expression, slice pushdown, common subplan elimination, common
 * subexpression elimination, cluster with columns, check order observe, fast projection, sort
 * collapse, pre-partition hive, join order, row estimate.
 */
void polars_lazy_frame_set_optimizations(struct polars_lazy_frame_t *df, uint32_t on);

/**
 * Tells polars that the frame is sorted by each of the `names` columns, without checking it.
 */
const struct polars_error_t *polars_lazy_frame_set_sorted(struct polars_lazy_frame_t *df,
                                                          const uint8_t *const *names,
                                                          const uintptr_t *lens,
                                                          uintptr_t n,
                                                          bool descending,
                                                          bool nulls_last,
                                                          struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_sink_csv(
    struct polars_lazy_frame_t *lf,
    const uint8_t *path,
    uintptr_t pathlen,
    bool include_header,
    bool include_bom,
    uint8_t separator,
    uint8_t quote_char,
    const uint8_t *null_value,
    uintptr_t null_value_len,
    const uint8_t *line_terminator,
    uintptr_t line_terminator_len,
    enum polars_quote_style_t quote_style,
    const uint8_t *date_format,
    uintptr_t date_format_len,
    const uint8_t *time_format,
    uintptr_t time_format_len,
    const uint8_t *datetime_format,
    uintptr_t datetime_format_len,
    const uintptr_t *float_precision,
    bool decimal_comma,
    enum polars_csv_compression_t compression,
    const uint32_t *compression_level,
    bool mkdir,
    bool maintain_order,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * `sink_csv` into one file for each partition, as `sink_parquet_partitioned`.
 */
const struct polars_error_t *polars_lazy_frame_sink_csv_partitioned(
    struct polars_lazy_frame_t *lf,
    const uint8_t *base_path,
    uintptr_t base_pathlen,
    const struct polars_expr_t *const *keys,
    uintptr_t n_keys,
    bool include_keys,
    const uint64_t *max_rows_per_file,
    const uint64_t *approximate_bytes_per_file,
    bool include_header,
    bool include_bom,
    uint8_t separator,
    uint8_t quote_char,
    const uint8_t *null_value,
    uintptr_t null_value_len,
    const uint8_t *line_terminator,
    uintptr_t line_terminator_len,
    enum polars_quote_style_t quote_style,
    const uint8_t *date_format,
    uintptr_t date_format_len,
    const uint8_t *time_format,
    uintptr_t time_format_len,
    const uint8_t *datetime_format,
    uintptr_t datetime_format_len,
    const uintptr_t *float_precision,
    bool decimal_comma,
    enum polars_csv_compression_t compression,
    const uint32_t *compression_level,
    bool maintain_order,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_sink_ipc(
    struct polars_lazy_frame_t *lf,
    const uint8_t *path,
    uintptr_t pathlen,
    enum polars_ipc_compression_t compression,
    const int32_t *compression_level,
    const uintptr_t *record_batch_size,
    bool mkdir,
    bool maintain_order,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * `sink_ipc` into one file for each partition, as `sink_parquet_partitioned`.
 */
const struct polars_error_t *polars_lazy_frame_sink_ipc_partitioned(
    struct polars_lazy_frame_t *lf,
    const uint8_t *base_path,
    uintptr_t base_pathlen,
    const struct polars_expr_t *const *keys,
    uintptr_t n_keys,
    bool include_keys,
    const uint64_t *max_rows_per_file,
    const uint64_t *approximate_bytes_per_file,
    enum polars_ipc_compression_t compression,
    const int32_t *compression_level,
    const uintptr_t *record_batch_size,
    bool maintain_order,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_sink_ndjson(
    struct polars_lazy_frame_t *lf,
    const uint8_t *path,
    uintptr_t pathlen,
    bool mkdir,
    bool maintain_order,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * `sink_ndjson` into one file for each partition, as `sink_parquet_partitioned`.
 */
const struct polars_error_t *polars_lazy_frame_sink_ndjson_partitioned(
    struct polars_lazy_frame_t *lf,
    const uint8_t *base_path,
    uintptr_t base_pathlen,
    const struct polars_expr_t *const *keys,
    uintptr_t n_keys,
    bool include_keys,
    const uint64_t *max_rows_per_file,
    const uint64_t *approximate_bytes_per_file,
    bool maintain_order,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_sink_parquet(
    struct polars_lazy_frame_t *lf,
    const uint8_t *path,
    uintptr_t pathlen,
    enum polars_parquet_compression_t compression,
    const int32_t *compression_level,
    bool statistics,
    const uintptr_t *row_group_size,
    const uintptr_t *data_page_size,
    bool mkdir,
    bool maintain_order,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_sink_parquet_partitioned(
    struct polars_lazy_frame_t *lf,
    const uint8_t *base_path,
    uintptr_t base_pathlen,
    const struct polars_expr_t *const *keys,
    uintptr_t n_keys,
    bool include_keys,
    const uint64_t *max_rows_per_file,
    const uint64_t *approximate_bytes_per_file,
    enum polars_parquet_compression_t compression,
    const int32_t *compression_level,
    bool statistics,
    const uintptr_t *row_group_size,
    const uintptr_t *data_page_size,
    bool maintain_order,
    const struct polars_cloud_options_t *cloud_options,
    struct polars_lazy_frame_t **out);

/**
 * Makes `lf`, a query that writes CSV or NDJSON files, compress them.
 */
const struct polars_error_t *polars_lazy_frame_sink_set_compression(
    struct polars_lazy_frame_t *lf,
    enum polars_csv_compression_t compression,
    const uint32_t *compression_level);

/**
 * Makes `lf`, a query that writes CSV files, write all floats in scientific notation, or none.
 */
const struct polars_error_t *polars_lazy_frame_sink_set_float_scientific(
    struct polars_lazy_frame_t *lf, bool scientific);

/**
 * Makes `lf`, a query that writes Parquet files, add `n` pairs to the metadata of the files.
 */
const struct polars_error_t *polars_lazy_frame_sink_set_metadata(struct polars_lazy_frame_t *lf,
                                                                 const uint8_t *const *keys,
                                                                 const uintptr_t *key_lens,
                                                                 const uint8_t *const *values,
                                                                 const uintptr_t *value_lens,
                                                                 uintptr_t n);

void polars_lazy_frame_slice(struct polars_lazy_frame_t *df, int64_t offset, uintptr_t len);

/**
 * `descending` and `nulls_last` have a value for each of the `exprs`.
 */
void polars_lazy_frame_sort_nulls_last(struct polars_lazy_frame_t *df,
                                       const struct polars_expr_t *const *exprs,
                                       uintptr_t nexprs,
                                       const bool *descending,
                                       const bool *nulls_last,
                                       bool maintain_order);

void polars_lazy_frame_std(struct polars_lazy_frame_t *df, uint8_t ddof);

/**
 * Reductions of a whole frame, and the like.
 */
void polars_lazy_frame_sum(struct polars_lazy_frame_t *df);

void polars_lazy_frame_tail(struct polars_lazy_frame_t *df, uintptr_t n);

/**
 * The `k` rows with the largest values of `exprs`. polars puts nulls last here, whatever the
 * options say.
 */
void polars_lazy_frame_top_k(struct polars_lazy_frame_t *df,
                             uintptr_t k,
                             const struct polars_expr_t *const *exprs,
                             uintptr_t nexprs,
                             const bool *descending,
                             bool maintain_order);

const struct polars_error_t *polars_lazy_frame_unique(struct polars_lazy_frame_t *lf,
                                                      const uint8_t *const *names,
                                                      const uintptr_t *lens,
                                                      uintptr_t n,
                                                      enum polars_unique_keep_t keep,
                                                      bool maintain_order,
                                                      struct polars_lazy_frame_t **out);

/**
 * As `polars_lazy_frame_unique`, but for expressions, which can be selectors.
 */
const struct polars_error_t *polars_lazy_frame_unique_by_exprs(
    struct polars_lazy_frame_t *lf,
    const struct polars_expr_t *const *exprs,
    uintptr_t n,
    enum polars_unique_keep_t keep,
    bool maintain_order,
    struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_unnest(struct polars_lazy_frame_t *lf,
                                                      const uint8_t *const *names,
                                                      const uintptr_t *lens,
                                                      uintptr_t n,
                                                      const uint8_t *separator,
                                                      uintptr_t separator_len,
                                                      struct polars_lazy_frame_t **out);

const struct polars_error_t *polars_lazy_frame_unpivot(struct polars_lazy_frame_t *lf,
                                                       const uint8_t *const *index_names,
                                                       const uintptr_t *index_lens,
                                                       uintptr_t n_index,
                                                       const uint8_t *const *on_names,
                                                       const uintptr_t *on_lens,
                                                       uintptr_t n_on,
                                                       const uint8_t *variable_name,
                                                       uintptr_t variable_name_len,
                                                       const uint8_t *value_name,
                                                       uintptr_t value_name_len,
                                                       struct polars_lazy_frame_t **out);

void polars_lazy_frame_var(struct polars_lazy_frame_t *df, uint8_t ddof);

void polars_lazy_frame_with_columns(struct polars_lazy_frame_t *df,
                                    const struct polars_expr_t *const *exprs,
                                    uintptr_t nexprs);

const struct polars_error_t *polars_lazy_frame_with_row_index(struct polars_lazy_frame_t *lf,
                                                              const uint8_t *name,
                                                              uintptr_t name_len,
                                                              int64_t offset,
                                                              bool has_offset,
                                                              struct polars_lazy_frame_t **out);

struct polars_lazy_frame_t *polars_lazy_group_by_agg(struct polars_lazy_group_by_t *gb,
                                                     const struct polars_expr_t *const *exprs,
                                                     uintptr_t nexprs);

void polars_lazy_group_by_destroy(const struct polars_lazy_group_by_t *gb);

/**
 * Keeps the groups for which `predicate` is true, also after earlier ones.
 */
struct polars_lazy_group_by_t *polars_lazy_group_by_having(struct polars_lazy_group_by_t *gb,
                                                           const struct polars_expr_t *predicate);

/**
 * Returns the first `n` rows of each group.
 */
const struct polars_error_t *polars_lazy_group_by_head(struct polars_lazy_group_by_t *gb,
                                                       uintptr_t n,
                                                       struct polars_lazy_frame_t **out);

/**
 * The rows that a Julia function makes of each group, one after the other. `schema` is a frame with
 * the names and types of their columns, of which the rows don't matter, or null if they are those
 * of the rows that are grouped. `release` is as in [`polars_expr_map_columns`].
 */
const struct polars_error_t *polars_lazy_group_by_map_groups(
    struct polars_lazy_group_by_t *gb,
    FrameUdfCallback call,
    UdfRelease release,
    const void *user,
    const struct polars_dataframe_t *schema,
    struct polars_lazy_frame_t **out);

/**
 * Returns the last `n` rows of each group.
 */
const struct polars_error_t *polars_lazy_group_by_tail(struct polars_lazy_group_by_t *gb,
                                                       uintptr_t n,
                                                       struct polars_lazy_frame_t **out);

/**
 * The memory polars holds at the moment, in bytes.
 */
uintptr_t polars_memory_in_use(void);

/**
 * The pairs in the metadata of a Parquet file, as a frame with the columns `key` and `value`. The
 * file is at `path`, or if that is null, it is the `datalen` bytes at `data`.
 */
const struct polars_error_t *polars_read_parquet_metadata(const uint8_t *path,
                                                          uintptr_t path_len,
                                                          const uint8_t *data,
                                                          uintptr_t datalen,
                                                          struct polars_dataframe_t **out);

/**
 * The number of chunks of `series`. Writes the lengths of the first `n` to `lengths`.
 */
uintptr_t polars_series_chunk_lengths(struct polars_series_t *series,
                                      uintptr_t *lengths,
                                      uintptr_t n);

void polars_series_destroy(struct polars_series_t *series);

/**
 * The categories of an Enum, in order.
 */
const struct polars_error_t *polars_series_enum_categories(struct polars_series_t *series,
                                                           struct polars_series_t **out);

/**
 * Whether two series have the same values and, if asked for, the same type and name.
 */
const struct polars_error_t *polars_series_equals(struct polars_series_t *a,
                                                  struct polars_series_t *b,
                                                  bool check_dtypes,
                                                  bool check_names,
                                                  bool null_equal,
                                                  bool *out);

/**
 * Exports the series' data as a single Arrow C Data Interface `ArrowArray`, collapsing the
 * series to one chunk first if necessary. The returned `ArrowArray` is self-contained (owns its
 * buffers via the release callback) and can outlive `series` -- the caller takes ownership and
 * must eventually invoke `.release` exactly once.
 */
const struct polars_error_t *polars_series_export_carray(struct polars_series_t *series,
                                                         ArrowArray *out);

const struct polars_error_t *polars_series_get(struct polars_series_t *series,
                                               uintptr_t index,
                                               struct polars_value_t **out);

const struct polars_error_t *polars_series_get_bool(struct polars_series_t *series,
                                                    uintptr_t index,
                                                    bool *out);

const struct polars_error_t *polars_series_get_f32(struct polars_series_t *series,
                                                   uintptr_t index,
                                                   float *out);

const struct polars_error_t *polars_series_get_f64(struct polars_series_t *series,
                                                   uintptr_t index,
                                                   double *out);

const struct polars_error_t *polars_series_get_i16(struct polars_series_t *series,
                                                   uintptr_t index,
                                                   int16_t *out);

const struct polars_error_t *polars_series_get_i32(struct polars_series_t *series,
                                                   uintptr_t index,
                                                   int32_t *out);

const struct polars_error_t *polars_series_get_i64(struct polars_series_t *series,
                                                   uintptr_t index,
                                                   int64_t *out);

const struct polars_error_t *polars_series_get_i8(struct polars_series_t *series,
                                                  uintptr_t index,
                                                  int8_t *out);

const struct polars_error_t *polars_series_get_u16(struct polars_series_t *series,
                                                   uintptr_t index,
                                                   uint16_t *out);

const struct polars_error_t *polars_series_get_u32(struct polars_series_t *series,
                                                   uintptr_t index,
                                                   uint32_t *out);

const struct polars_error_t *polars_series_get_u64(struct polars_series_t *series,
                                                   uintptr_t index,
                                                   uint64_t *out);

const struct polars_error_t *polars_series_get_u8(struct polars_series_t *series,
                                                  uintptr_t index,
                                                  uint8_t *out);

/**
 * Returns whether or not the value at index `index` is null, return false if the index is out of
 * bounds.
 */
bool polars_series_is_null(struct polars_series_t *series, uintptr_t index);

uintptr_t polars_series_length(struct polars_series_t *series);

/**
 * Borrowed pointer into the series' name, valid only as long as `series` is alive.
 */
uintptr_t polars_series_name(struct polars_series_t *series, const uint8_t **out);

/**
 * A numeric or Boolean series copied from the caller's memory. `valid` has one byte per value, zero
 * for a null; it is itself null if there are no nulls.
 *
 * It has to be a copy, because a function may reuse its output buffer for the next call.
 *
 * This exists because an aggregation calls the function once per group, and a round trip through
 * Arrow costs far more than copying a few values.
 */
const struct polars_error_t *polars_series_new_primitive(enum polars_value_type_t value_type,
                                                         const void *values,
                                                         const bool *valid,
                                                         uintptr_t len,
                                                         struct polars_series_t **out);

uintptr_t polars_series_null_count(struct polars_series_t *series);

const struct polars_error_t *polars_series_schema(struct polars_series_t *series, ArrowSchema *out);

/**
 * Returns a new owned series holding a zero-copy (Arc-refcount clone) slice of `length` elements
 * starting at `offset`.
 */
struct polars_series_t *polars_series_slice(struct polars_series_t *series,
                                            int64_t offset,
                                            uintptr_t length);

enum polars_value_type_t polars_series_type(struct polars_series_t *series);

/**
 * Sets the seed for everything random that has no seed of its own.
 */
const struct polars_error_t *polars_set_random_seed(uint64_t seed);

/**
 * The number of threads that run queries.
 */
const struct polars_error_t *polars_thread_pool_size(uintptr_t *out);

const struct polars_error_t *polars_value_binary_get(struct polars_value_t *value,
                                                     const void *user,
                                                     IOCallback callback);

/**
 * Get the underlying int32 (days since UNIX epoch) for this date value.
 */
const struct polars_error_t *polars_value_date_get(struct polars_value_t *value, int32_t *out);

/**
 * Get the underlying int64 for this datetime value.
 */
const struct polars_error_t *polars_value_datetime_get(struct polars_value_t *value, int64_t *out);

void polars_value_destroy(struct polars_value_t *value);

/**
 * Get the underlying int64 for this duration value.
 */
const struct polars_error_t *polars_value_duration_get(struct polars_value_t *value, int64_t *out);

const struct polars_error_t *polars_value_get_bool(struct polars_value_t *value, bool *out);

/**
 * Returns the value of a Float32, or of a Float16, for which C has no type.
 */
const struct polars_error_t *polars_value_get_f32(struct polars_value_t *value, float *out);

const struct polars_error_t *polars_value_get_f64(struct polars_value_t *value, double *out);

const struct polars_error_t *polars_value_get_i16(struct polars_value_t *value, int16_t *out);

const struct polars_error_t *polars_value_get_i32(struct polars_value_t *value, int32_t *out);

const struct polars_error_t *polars_value_get_i64(struct polars_value_t *value, int64_t *out);

const struct polars_error_t *polars_value_get_i8(struct polars_value_t *value, int8_t *out);

/**
 * Returns the value of a 128-bit integer, or that of a Decimal without its decimal point.
 */
const struct polars_error_t *polars_value_get_int128(struct polars_value_t *value,
                                                     struct polars_int128_t *out);

const struct polars_error_t *polars_value_get_u16(struct polars_value_t *value, uint16_t *out);

const struct polars_error_t *polars_value_get_u32(struct polars_value_t *value, uint32_t *out);

const struct polars_error_t *polars_value_get_u64(struct polars_value_t *value, uint64_t *out);

const struct polars_error_t *polars_value_get_u8(struct polars_value_t *value, uint8_t *out);

/**
 * Returns the value as a Series when the dtype of the value is a list, an array or a map, whose
 * series has a struct for each entry.
 */
const struct polars_error_t *polars_value_list_get(struct polars_value_t *value,
                                                   struct polars_series_t **out);

const struct polars_error_t *polars_value_string_get(struct polars_value_t *value,
                                                     const void *user,
                                                     IOCallback callback);

/**
 * Returns the value of struct field `fieldidx`. The result owns its data (see `polars_value_t`),
 * so it may outlive `value` and be destroyed in any order relative to it.
 */
const struct polars_error_t *polars_value_struct_get(struct polars_value_t *value,
                                                     uintptr_t fieldidx,
                                                     struct polars_value_t **out);

/**
 * Get the underlying int64 for this time value. `DataType::Time` is always nanoseconds since
 * midnight (unlike Datetime/Duration, it carries no `TimeUnit`), so there is no companion
 * `polars_value_time_unit`-style call for it.
 */
const struct polars_error_t *polars_value_time_get(struct polars_value_t *value, int64_t *out);

enum polars_time_unit_t polars_value_time_unit(struct polars_value_t *value);

/**
 * Borrowed pointer into this datetime value's timezone name, valid as long as `value` is alive.
 * Returns 0 (and leaves `out` unwritten) for a naive datetime or any non-datetime value.
 */
uintptr_t polars_value_time_zone(struct polars_value_t *value, const uint8_t **out);

enum polars_value_type_t polars_value_type(struct polars_value_t *value);

uintptr_t polars_version(const uint8_t **out);
