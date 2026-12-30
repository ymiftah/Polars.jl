use std::num::NonZeroUsize;
use std::sync::Arc;

use polars::io::cloud::CloudOptions;
use polars::io::ipc::IpcScanOptions;
use polars::io::parquet::read::ParquetOptions;
use polars::prelude::*;
use polars_plan::dsl::sink::{PartitionStrategy, SinkDestination, UnifiedSinkArgs};
use polars_plan::dsl::{
    DslBuilder, ExtraColumnsPolicy, FileWriteFormat, MissingColumnsPolicy, ScanSources,
    UnifiedScanArgs,
};
use polars_utils::compression::{BrotliLevel, GzipLevel, ZstdLevel};
use polars_utils::pl_path::CloudScheme;
use polars_utils::slice_enum::Slice;

use crate::dataframe::{for_json, with_own_lock};
use crate::ffi_util::*;
use crate::sink_file::{file_provider, sink_target, SinkState};
use crate::types::*;
use crate::{guard_error, polars_error_t, Failed};

/// `CsvWriterOptions::batch_size`, a fixed internal chunking knob this wrapper doesn't expose as
/// a user-facing option. `1024` is a compile-time-checked non-zero constant, so this can never
/// actually panic -- a plain `const` avoids a `.unwrap()` that reads as fallible but isn't.
const CSV_WRITER_BATCH_SIZE: NonZeroUsize = NonZeroUsize::new(1024).unwrap();

/// Builds `ParquetWriteOptions` from the primitive knobs shared by `write_parquet` and
/// `sink_parquet`. `compression_level` (null = unset) is only meaningful for the leveled
/// algorithms (gzip/brotli/zstd) -- passing one for an algorithm that doesn't support levels is
/// an error, matching py-polars' own validation instead of silently ignoring it.
pub(crate) unsafe fn build_parquet_write_options(
    compression: polars_parquet_compression_t,
    compression_level: *const i32,
    statistics: bool,
    row_group_size: *const usize,
    data_page_size: *const usize,
) -> PolarsResult<ParquetWriteOptions> {
    use polars_parquet_compression_t::*;

    let level = compression_level.as_ref().copied();
    let no_level = |name: &str| -> PolarsResult<()> {
        if level.is_some() {
            return Err(PolarsError::InvalidOperation(
                format!("compression_level is not supported for {name} compression").into(),
            ));
        }
        Ok(())
    };

    let compression = match compression {
        PolarsParquetCompressionUncompressed => {
            no_level("uncompressed")?;
            ParquetCompression::Uncompressed
        }
        PolarsParquetCompressionSnappy => {
            no_level("snappy")?;
            ParquetCompression::Snappy
        }
        PolarsParquetCompressionLz4Raw => {
            no_level("lz4_raw")?;
            ParquetCompression::Lz4Raw
        }
        PolarsParquetCompressionGzip => {
            let level = level
                .map(|l| {
                    u8::try_from(l)
                        .map_err(|_| {
                            PolarsError::InvalidOperation(
                                format!("gzip compression_level must be between 0 and 9, got {l}")
                                    .into(),
                            )
                        })
                        .and_then(GzipLevel::try_new)
                })
                .transpose()?;
            ParquetCompression::Gzip(level)
        }
        PolarsParquetCompressionBrotli => {
            let level = level
                .map(|l| {
                    u32::try_from(l)
                        .map_err(|_| {
                            PolarsError::InvalidOperation(
                                format!(
                                    "brotli compression_level must be between 0 and 11, got {l}"
                                )
                                .into(),
                            )
                        })
                        .and_then(BrotliLevel::try_new)
                })
                .transpose()?;
            ParquetCompression::Brotli(level)
        }
        PolarsParquetCompressionZstd => {
            let level = level.map(ZstdLevel::try_new).transpose()?;
            ParquetCompression::Zstd(level)
        }
    };

    let statistics = if statistics {
        StatisticsOptions::default()
    } else {
        StatisticsOptions {
            min_value: false,
            max_value: false,
            distinct_count: false,
            null_count: false,
            binary_statistics_truncate_length: None,
        }
    };

    Ok(ParquetWriteOptions {
        compression,
        statistics,
        row_group_size: row_group_size.as_ref().copied(),
        data_page_size: data_page_size.as_ref().copied(),
        key_value_metadata: None,
        arrow_schema: None,
        compat_level: None,
    })
}

/// The bytes of a file that the caller holds in memory, as the only source of a scan. They are copied, as
/// the query can outlive them.
unsafe fn buffer_source(data: *const u8, len: usize) -> ScanSources {
    let bytes = if data.is_null() {
        Vec::new()
    } else {
        std::slice::from_raw_parts(data, len).to_vec()
    };
    ScanSources::Buffers(std::iter::once(bytes.into()).collect())
}

/// What to scan: the files at `n_paths` paths, or if `paths` is null, the `datalen` bytes at `data`. The
/// options are for the paths, which all have to be in the same cloud storage then.
unsafe fn read_sources(
    paths: *const *const u8,
    path_lens: *const usize,
    n_paths: usize,
    data: *const u8,
    datalen: usize,
    cloud_options: *const polars_cloud_options_t,
) -> Result<(ScanSources, Option<CloudOptions>), Failed> {
    if paths.is_null() {
        return Ok((buffer_source(data, datalen), None));
    }
    let paths = read_names(paths, path_lens, n_paths)?;
    let cloud_options = match paths.first() {
        Some(path) => resolve_cloud_options(path, cloud_options)?,
        None => None,
    };
    let paths = paths.iter().map(|path| PlRefPath::new(path.as_str()));
    Ok((ScanSources::Paths(paths.collect()), cloud_options))
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_scan_parquet(
    path: *const u8,
    pathlen: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    parallel: polars_parquet_parallel_strategy_t,
    low_memory: bool,
    rechunk: bool,
    cache: bool,
    glob: bool,
    use_statistics: bool,
    allow_missing_columns: bool,
    allow_extra_columns: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    hive_partitioning: *const bool,
    // By pointer, not by value: an 11-byte all-`bool` struct passed by value here corrupted the
    // ABI-adjacent `cloud_options`/`out` args when marshalled through Julia's `@ccall` -- see
    // `plans/cast_policy_abi_fix.md`.
    cast_policy: *const polars_cast_columns_policy_t,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let path = tri!(read_str(path, pathlen));
        let cloud_options = tri!(resolve_cloud_options(path, cloud_options));
        let sources = ScanSources::Paths(std::iter::once(PlRefPath::new(path)).collect());
        *out = make_lazy_frame(tri!(scan_parquet(
            sources,
            cloud_options,
            n_rows,
            tri!(read_opt_str(row_index_name, row_index_name_len)),
            row_index_offset,
            parallel,
            low_memory,
            rechunk,
            cache,
            glob,
            use_statistics,
            allow_missing_columns,
            allow_extra_columns,
            tri!(read_opt_str(include_file_paths, include_file_paths_len)),
            hive_partitioning,
            cast_policy,
        )));
        std::ptr::null()
    })
}

/// [`polars_lazy_frame_scan_parquet`] of the files at `n_paths` paths. If `paths` is null, the file is the
/// `datalen` bytes in memory at `data`.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_scan_parquet_sources(
    paths: *const *const u8,
    path_lens: *const usize,
    n_paths: usize,
    data: *const u8,
    datalen: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    parallel: polars_parquet_parallel_strategy_t,
    low_memory: bool,
    rechunk: bool,
    cache: bool,
    glob: bool,
    use_statistics: bool,
    allow_missing_columns: bool,
    allow_extra_columns: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    hive_partitioning: *const bool,
    // By pointer, not by value: an 11-byte all-`bool` struct passed by value here corrupted the
    // ABI-adjacent `cloud_options`/`out` args when marshalled through Julia's `@ccall` -- see
    // `plans/cast_policy_abi_fix.md`.
    cast_policy: *const polars_cast_columns_policy_t,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let (sources, cloud_options) =
            match read_sources(paths, path_lens, n_paths, data, datalen, cloud_options) {
                Ok(read) => read,
                Err(err) => return err.0,
            };
        *out = make_lazy_frame(tri!(scan_parquet(
            sources,
            cloud_options,
            n_rows,
            tri!(read_opt_str(row_index_name, row_index_name_len)),
            row_index_offset,
            parallel,
            low_memory,
            rechunk,
            cache,
            glob,
            use_statistics,
            allow_missing_columns,
            allow_extra_columns,
            tri!(read_opt_str(include_file_paths, include_file_paths_len)),
            hive_partitioning,
            cast_policy,
        )));
        std::ptr::null()
    })
}

/// Sets the types of the partition columns of a hive partitioned dataset, for a scan of Parquet or IPC files.
/// `schema` is a frame with these columns, or null, and `try_parse_dates` whether to look for dates and
/// times in the columns that it doesn't have.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_scan_set_hive_types(
    lf: *mut polars_lazy_frame_t,
    schema: *const polars_dataframe_t,
    try_parse_dates: bool,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let mut lf = (*lf).inner.clone();
        let mut plan = &mut lf.logical_plan;
        // A row index comes after the scan.
        while let DslPlan::MapFunction { input, .. } = plan {
            plan = Arc::make_mut(input);
        }
        let DslPlan::Scan {
            unified_scan_args,
            cached_ir,
            ..
        } = plan
        else {
            return crate::make_error("not a scan of files");
        };
        let options = &mut unified_scan_args.hive_options;
        options.schema = schema.as_ref().map(|df| df.inner.schema().clone());
        options.try_parse_dates = try_parse_dates;
        *cached_ir = Default::default();
        *out = make_lazy_frame(lf);
        std::ptr::null()
    })
}

#[allow(clippy::too_many_arguments)]
unsafe fn scan_parquet(
    sources: ScanSources,
    cloud_options: Option<CloudOptions>,
    n_rows: *const usize,
    row_index_name: Option<PlSmallStr>,
    row_index_offset: u32,
    parallel: polars_parquet_parallel_strategy_t,
    low_memory: bool,
    rechunk: bool,
    cache: bool,
    glob: bool,
    use_statistics: bool,
    allow_missing_columns: bool,
    allow_extra_columns: bool,
    include_file_paths: Option<PlSmallStr>,
    hive_partitioning: *const bool,
    // By pointer, not by value: an 11-byte all-`bool` struct passed by value here corrupted the
    // ABI-adjacent `cloud_options`/`out` args when marshalled through Julia's `@ccall` -- see
    // `plans/cast_policy_abi_fix.md`.
    cast_policy: *const polars_cast_columns_policy_t,
) -> PolarsResult<LazyFrame> {
    // `LazyFrame::scan_parquet` only builds a lazy DSL scan node (confirmed empirically in
    // `tests.rs`'s `scanning_and_collecting_a_malformed_file_returns_an_error_not_a_crash`: it
    // returns `Ok` even for a garbage-content path) -- the actual file read/validation is
    // deferred to schema resolution inside `collect`/`collect_schema`, which already carry
    // `guard_error` from an earlier hardening pass. This function is still guarded as
    // defense-in-depth: unlike a plain `col()`/`select()`-style DSL constructor, it *does*
    // resolve `hive_partitioning`/path arguments eagerly, and upstream's scan-builder chain is
    // less audited for panic-freedom than the simple expression constructors.
    //
    // This bypasses `ScanArgsParquet`/`LazyFrame::scan_parquet` (which hardcodes
    // `cast_columns_policy: CastColumnsPolicy::ERROR_ON_MISMATCH`) and instead reimplements what
    // `LazyParquetReader::finish()` does internally (polars-lazy-0.54.4/src/scan/parquet.rs),
    // substituting our own `cast_columns_policy`. Every other field below is a direct
    // transcription of that upstream method, not a new default.
    {
        let parquet_options = ParquetOptions {
            schema: None,
            parallel: parallel.to_parallel_strategy(),
            low_memory,
            use_statistics,
        };

        let unified_scan_args = UnifiedScanArgs {
            schema: None,
            cloud_options,
            hive_options: HiveOptions {
                enabled: hive_partitioning.as_ref().copied(),
                ..Default::default()
            },
            rechunk,
            cache,
            glob,
            hidden_file_prefix: None,
            projection: None,
            column_mapping: None,
            default_values: None,
            // Row index is applied via `with_row_index()` below, matching upstream's own approach.
            row_index: None,
            pre_slice: n_rows
                .as_ref()
                .copied()
                .map(|len| Slice::Positive { offset: 0, len }),
            cast_columns_policy: cast_policy
                .as_ref()
                .copied()
                .unwrap_or_default()
                .to_cast_columns_policy(),
            missing_columns_policy: if allow_missing_columns {
                MissingColumnsPolicy::Insert
            } else {
                MissingColumnsPolicy::Raise
            },
            extra_columns_policy: if allow_extra_columns {
                ExtraColumnsPolicy::Ignore
            } else {
                ExtraColumnsPolicy::Raise
            },
            include_file_paths,
            deletion_files: None,
            table_statistics: None,
            row_count: None,
        };

        let mut lf: LazyFrame =
            DslBuilder::scan_parquet(sources, parquet_options, unified_scan_args)?
                .build()
                .into();

        if let Some(name) = row_index_name {
            lf = lf.with_row_index(name, Some(row_index_offset));
        }
        Ok(lf)
    }
}

/// Scans the CSV files at `n_paths` paths. If `n_paths` is 0, the contents of one file are at `data`.
/// `schema_overrides` is a frame whose columns have the types to use for the columns of these names.
/// `n_new_columns` names replace those of the first columns.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_scan_csv_with_options(
    paths: *const *const u8,
    path_lens: *const usize,
    n_paths: usize,
    data: *const u8,
    datalen: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    has_header: bool,
    separator: u8,
    quote_char: *const u8,
    comment_prefix: *const u8,
    comment_prefix_len: usize,
    skip_rows: usize,
    skip_rows_after_header: usize,
    null_value: *const u8,
    null_value_len: usize,
    missing_is_null: bool,
    truncate_ragged_lines: bool,
    try_parse_dates: bool,
    infer_schema_length: *const usize,
    ignore_errors: bool,
    low_memory: bool,
    rechunk: bool,
    cache: bool,
    glob: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    allow_missing_columns: bool,
    schema_overrides: *const polars_dataframe_t,
    new_columns: *const *const u8,
    new_column_lens: *const usize,
    n_new_columns: usize,
    encoding: polars_csv_encoding_t,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        polars_lazy_frame_scan_csv_with_format(
            paths,
            path_lens,
            n_paths,
            data,
            datalen,
            n_rows,
            row_index_name,
            row_index_name_len,
            row_index_offset,
            has_header,
            separator,
            quote_char,
            comment_prefix,
            comment_prefix_len,
            skip_rows,
            skip_rows_after_header,
            null_value,
            null_value_len,
            missing_is_null,
            truncate_ragged_lines,
            try_parse_dates,
            infer_schema_length,
            ignore_errors,
            low_memory,
            rechunk,
            cache,
            glob,
            include_file_paths,
            include_file_paths_len,
            allow_missing_columns,
            schema_overrides,
            new_columns,
            new_column_lens,
            n_new_columns,
            encoding,
            0,
            b'\n',
            false,
            true,
            std::ptr::null(),
            std::ptr::null(),
            0,
            std::ptr::null(),
            std::ptr::null(),
            0,
            std::ptr::null(),
            cloud_options,
            out,
        )
    })
}

/// [`polars_lazy_frame_scan_csv_with_options`] with the rest of the options of `pl.scan_csv`. `null_values`
/// take the place of `null_value`: those of all columns, or with as many `null_value_columns`, one for
/// each of these. `schema` is an empty frame with the names and types of all columns.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_scan_csv_with_format(
    paths: *const *const u8,
    path_lens: *const usize,
    n_paths: usize,
    data: *const u8,
    datalen: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    has_header: bool,
    separator: u8,
    quote_char: *const u8,
    comment_prefix: *const u8,
    comment_prefix_len: usize,
    skip_rows: usize,
    skip_rows_after_header: usize,
    null_value: *const u8,
    null_value_len: usize,
    missing_is_null: bool,
    truncate_ragged_lines: bool,
    try_parse_dates: bool,
    infer_schema_length: *const usize,
    ignore_errors: bool,
    low_memory: bool,
    rechunk: bool,
    cache: bool,
    glob: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    allow_missing_columns: bool,
    schema_overrides: *const polars_dataframe_t,
    new_columns: *const *const u8,
    new_column_lens: *const usize,
    n_new_columns: usize,
    encoding: polars_csv_encoding_t,
    skip_lines: usize,
    eol_char: u8,
    decimal_comma: bool,
    raise_if_empty: bool,
    null_values: *const *const u8,
    null_value_lens: *const usize,
    n_null_values: usize,
    null_value_columns: *const *const u8,
    null_value_column_lens: *const usize,
    n_null_value_columns: usize,
    schema: *const polars_dataframe_t,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    // See the matching comment on `polars_lazy_frame_scan_parquet` above: `reader.finish()` is
    // also purely lazy DSL node construction (no file content is read yet), but is guarded as
    // defense-in-depth the same way.
    guard_error(|| {
        let row_index_name = tri!(read_opt_str(row_index_name, row_index_name_len));
        let comment_prefix = tri!(read_opt_str(comment_prefix, comment_prefix_len));
        let null_value = tri!(read_opt_str(null_value, null_value_len));
        let null_values = tri!(read_names(null_values, null_value_lens, n_null_values));
        let null_value_columns = tri!(read_names(
            null_value_columns,
            null_value_column_lens,
            n_null_value_columns
        ));
        let null_values = if !null_value_columns.is_empty() {
            Some(NullValues::Named(
                null_value_columns.into_iter().zip(null_values).collect(),
            ))
        } else if !null_values.is_empty() {
            Some(NullValues::AllColumns(null_values))
        } else {
            null_value.map(NullValues::AllColumnsSingle)
        };
        let include_file_paths = tri!(read_opt_str(include_file_paths, include_file_paths_len));
        let (sources, cloud_options) =
            match read_sources(paths, path_lens, n_paths, data, datalen, cloud_options) {
                Ok(read) => read,
                Err(err) => return err.0,
            };

        let mut reader = LazyCsvReader::new_with_sources(sources)
            .with_n_rows(n_rows.as_ref().copied())
            .with_row_index(row_index_name.map(|name| RowIndex {
                name,
                offset: row_index_offset,
            }))
            .with_has_header(has_header)
            .with_separator(separator)
            .with_quote_char(quote_char.as_ref().copied())
            .with_comment_prefix(comment_prefix)
            .with_skip_rows(skip_rows)
            .with_skip_lines(skip_lines)
            .with_eol_char(eol_char)
            .with_decimal_comma(decimal_comma)
            .with_raise_if_empty(raise_if_empty)
            .with_schema(schema.as_ref().map(|df| df.inner.schema().clone()))
            .with_skip_rows_after_header(skip_rows_after_header)
            .with_null_values(null_values)
            .with_missing_is_null(missing_is_null)
            .with_truncate_ragged_lines(truncate_ragged_lines)
            .with_try_parse_dates(try_parse_dates)
            .with_infer_schema_length(infer_schema_length.as_ref().copied())
            .with_ignore_errors(ignore_errors)
            .with_low_memory(low_memory)
            .with_rechunk(rechunk)
            .with_cache(cache)
            .with_glob(glob)
            .with_include_file_paths(include_file_paths)
            .with_missing_columns_policy(Some(if allow_missing_columns {
                MissingColumnsPolicy::Insert
            } else {
                MissingColumnsPolicy::Raise
            }))
            .with_dtype_overwrite(
                schema_overrides
                    .as_ref()
                    .map(|df| df.inner.schema().clone()),
            )
            .with_encoding(encoding.to_csv_encoding())
            .with_cloud_options(cloud_options);
        if !new_columns.is_null() {
            let names = tri!(read_names(new_columns, new_column_lens, n_new_columns));
            reader = reader.with_column_names_overwrite(names.into_iter().collect());
        }

        let lf = tri!(reader.finish());
        *out = make_lazy_frame(lf);
        std::ptr::null()
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_scan_ipc(
    path: *const u8,
    pathlen: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    rechunk: bool,
    cache: bool,
    glob: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    hive_partitioning: *const bool,
    allow_missing_columns: bool,
    allow_extra_columns: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    // See the matching comment on `scan_parquet` above: `scan_ipc` is also purely lazy DSL node
    // construction, but is guarded as defense-in-depth the same way.
    guard_error(|| {
        let path = tri!(read_str(path, pathlen));
        let cloud_options = tri!(resolve_cloud_options(path, cloud_options));
        let sources = ScanSources::Paths(std::iter::once(PlRefPath::new(path)).collect());
        *out = make_lazy_frame(tri!(scan_ipc(
            sources,
            cloud_options,
            n_rows,
            tri!(read_opt_str(row_index_name, row_index_name_len)),
            row_index_offset,
            rechunk,
            cache,
            glob,
            tri!(read_opt_str(include_file_paths, include_file_paths_len)),
            hive_partitioning,
            allow_missing_columns,
            allow_extra_columns,
        )));
        std::ptr::null()
    })
}

/// [`polars_lazy_frame_scan_ipc`] of the files at `n_paths` paths. If `paths` is null, the file is the
/// `datalen` bytes in memory at `data`.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_scan_ipc_sources(
    paths: *const *const u8,
    path_lens: *const usize,
    n_paths: usize,
    data: *const u8,
    datalen: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    rechunk: bool,
    cache: bool,
    glob: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    hive_partitioning: *const bool,
    allow_missing_columns: bool,
    allow_extra_columns: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let (sources, cloud_options) =
            match read_sources(paths, path_lens, n_paths, data, datalen, cloud_options) {
                Ok(read) => read,
                Err(err) => return err.0,
            };
        *out = make_lazy_frame(tri!(scan_ipc(
            sources,
            cloud_options,
            n_rows,
            tri!(read_opt_str(row_index_name, row_index_name_len)),
            row_index_offset,
            rechunk,
            cache,
            glob,
            tri!(read_opt_str(include_file_paths, include_file_paths_len)),
            hive_partitioning,
            allow_missing_columns,
            allow_extra_columns,
        )));
        std::ptr::null()
    })
}

#[allow(clippy::too_many_arguments)]
unsafe fn scan_ipc(
    sources: ScanSources,
    cloud_options: Option<CloudOptions>,
    n_rows: *const usize,
    row_index_name: Option<PlSmallStr>,
    row_index_offset: u32,
    rechunk: bool,
    cache: bool,
    glob: bool,
    include_file_paths: Option<PlSmallStr>,
    hive_partitioning: *const bool,
    allow_missing_columns: bool,
    allow_extra_columns: bool,
) -> PolarsResult<LazyFrame> {
    let unified_scan_args = UnifiedScanArgs {
        hive_options: HiveOptions {
            enabled: hive_partitioning.as_ref().copied(),
            ..Default::default()
        },
        rechunk,
        cache,
        glob,
        row_index: row_index_name.map(|name| RowIndex {
            name,
            offset: row_index_offset,
        }),
        pre_slice: n_rows
            .as_ref()
            .map(|&len| Slice::Positive { offset: 0, len }),
        missing_columns_policy: if allow_missing_columns {
            MissingColumnsPolicy::Insert
        } else {
            MissingColumnsPolicy::Raise
        },
        extra_columns_policy: if allow_extra_columns {
            ExtraColumnsPolicy::Ignore
        } else {
            ExtraColumnsPolicy::Raise
        },
        include_file_paths,
        cloud_options,
        ..Default::default()
    };

    LazyFrame::scan_ipc_sources(sources, IpcScanOptions::default(), unified_scan_args)
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_scan_ndjson(
    path: *const u8,
    pathlen: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    infer_schema_length: *const usize,
    ignore_errors: bool,
    low_memory: bool,
    rechunk: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        polars_lazy_frame_scan_ndjson_with_options(
            &path,
            &pathlen,
            1,
            std::ptr::null(),
            0,
            n_rows,
            row_index_name,
            row_index_name_len,
            row_index_offset,
            infer_schema_length,
            ignore_errors,
            low_memory,
            rechunk,
            include_file_paths,
            include_file_paths_len,
            std::ptr::null(),
            std::ptr::null(),
            cloud_options,
            out,
        )
    })
}

/// [`polars_lazy_frame_scan_ndjson`] with more options, and for the files at `n_paths` paths. If `paths` is
/// null, the file is the `datalen` bytes in memory at `data`. `schema` and `schema_overrides` are frames whose columns have the names and
/// types to read the file as, or null: the first for all of its columns, the second for some of them.
/// Their rows don't matter.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_scan_ndjson_with_options(
    paths: *const *const u8,
    path_lens: *const usize,
    n_paths: usize,
    data: *const u8,
    datalen: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    infer_schema_length: *const usize,
    ignore_errors: bool,
    low_memory: bool,
    rechunk: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    schema: *const polars_dataframe_t,
    schema_overrides: *const polars_dataframe_t,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    // See the matching comment on `scan_parquet` above: `reader.finish()` is also purely lazy DSL
    // node construction, but is guarded as defense-in-depth the same way.
    guard_error(|| {
        let row_index_name = tri!(read_opt_str(row_index_name, row_index_name_len));
        let include_file_paths = tri!(read_opt_str(include_file_paths, include_file_paths_len));
        let (sources, cloud_options) =
            match read_sources(paths, path_lens, n_paths, data, datalen, cloud_options) {
                Ok(read) => read,
                Err(err) => return err.0,
            };
        let infer_schema_length = match infer_schema_length.as_ref().copied() {
            Some(n) => Some(tri!(NonZeroUsize::new(n).ok_or_else(|| {
                PolarsError::InvalidOperation("infer_schema_length must be positive".into())
            }))),
            None => None,
        };

        let reader = LazyJsonLineReader::new_with_sources(sources)
            .with_n_rows(n_rows.as_ref().copied())
            .with_row_index(row_index_name.map(|name| RowIndex {
                name,
                offset: row_index_offset,
            }))
            .with_infer_schema_length(infer_schema_length)
            .with_ignore_errors(ignore_errors)
            .low_memory(low_memory)
            .with_rechunk(rechunk)
            .with_include_file_paths(include_file_paths)
            .with_schema(schema.as_ref().map(|df| df.inner.schema().clone()))
            .with_schema_overwrite(
                schema_overrides
                    .as_ref()
                    .map(|df| df.inner.schema().clone()),
            )
            .with_cloud_options(cloud_options);

        let lf = tri!(reader.finish());
        *out = make_lazy_frame(lf);
        std::ptr::null()
    })
}

/// A query that writes the rows of `lf` to the file at `path`. The file is created right away.
fn sink_to_file(
    mut lf: LazyFrame,
    path: &str,
    file_format: FileWriteFormat,
    mkdir: bool,
    maintain_order: bool,
    cloud_options: Option<CloudOptions>,
) -> PolarsResult<*mut polars_lazy_frame_t> {
    lf.collect_schema()?; // no file for a query that is wrong anyway
    let state = SinkState::default();
    let sink_type = SinkDestination::File {
        target: sink_target(path, mkdir, &state)?,
    };
    let sink_args = UnifiedSinkArgs {
        mkdir,
        maintain_order,
        cloud_options: cloud_options.map(Arc::new),
        ..Default::default()
    };
    Ok(make_sink(
        lf.sink(sink_type, file_format, sink_args)?,
        state,
    ))
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_sink_parquet(
    lf: *mut polars_lazy_frame_t,
    path: *const u8,
    pathlen: usize,
    compression: polars_parquet_compression_t,
    compression_level: *const i32,
    statistics: bool,
    row_group_size: *const usize,
    data_page_size: *const usize,
    mkdir: bool,
    maintain_order: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let path = tri!(read_str(path, pathlen));
        let options = tri!(build_parquet_write_options(
            compression,
            compression_level,
            statistics,
            row_group_size,
            data_page_size,
        ));
        let cloud_options = tri!(resolve_cloud_options(path, cloud_options));
        let file_format = FileWriteFormat::Parquet(Arc::new(options));
        *out = tri!(sink_to_file(
            with_own_lock(&(*lf).inner),
            path,
            file_format,
            mkdir,
            maintain_order,
            cloud_options
        ));
        std::ptr::null()
    })
}

/// How a partitioned sink cuts up a query, the arguments that these functions have in common.
struct Partitions {
    keys: Vec<Expr>,
    include_keys: bool,
    max_rows_per_file: IdxSize,
    approximate_bytes_per_file: u64,
}

impl Partitions {
    unsafe fn read(
        keys: *const *const polars_expr_t,
        n_keys: usize,
        include_keys: bool,
        max_rows_per_file: *const u64,
        approximate_bytes_per_file: *const u64,
    ) -> PolarsResult<Self> {
        let keys = read_exprs(keys, n_keys);
        polars_ensure!(!keys.is_empty(), InvalidOperation: "partitioning by keys requires at least one key");
        let max_rows_per_file = match max_rows_per_file.as_ref() {
            Some(&n) => IdxSize::try_from(n).map_err(|_| {
                PolarsError::InvalidOperation(
                    format!("max_rows_per_file {n} exceeds the maximum representable row count")
                        .into(),
                )
            })?,
            None => 0,
        };
        Ok(Self {
            keys,
            include_keys,
            max_rows_per_file,
            approximate_bytes_per_file: approximate_bytes_per_file.as_ref().copied().unwrap_or(0),
        })
    }

    fn destination(
        &self,
        base_path: &str,
        extension: &'static str,
        state: &SinkState,
    ) -> SinkDestination {
        SinkDestination::Partitioned {
            base_path: PlRefPath::new(base_path),
            file_path_provider: file_provider(base_path, extension, state),
            partition_strategy: PartitionStrategy::Keyed {
                keys: self.keys.clone(),
                include_keys: self.include_keys,
                keys_pre_grouped: false,
            },
            max_rows_per_file: self.max_rows_per_file,
            approximate_bytes_per_file: self.approximate_bytes_per_file,
        }
    }
}

/// A query that writes the rows of `lf` to one file for each partition, in directories below `base_path`.
/// The names of the files end in `extension`.
fn sink_to_partitions(
    mut lf: LazyFrame,
    base_path: &str,
    partitions: Partitions,
    file_format: FileWriteFormat,
    extension: &'static str,
    maintain_order: bool,
    cloud_options: Option<CloudOptions>,
) -> PolarsResult<*mut polars_lazy_frame_t> {
    lf.collect_schema()?; // see `sink_to_file`
    let state = SinkState::default();
    let sink_type = partitions.destination(base_path, extension, &state);
    let sink_args = UnifiedSinkArgs {
        // `mkdir` has no effect on partitioned sinks -- the partitioned file provider always
        // recursively creates each partition's parent directory regardless of this flag
        // (confirmed in polars-stream's `FileProvider::open_file`), so there is nothing
        // meaningful to thread through here.
        mkdir: false,
        maintain_order,
        cloud_options: cloud_options.map(Arc::new),
        ..Default::default()
    };
    Ok(make_sink(
        lf.sink(sink_type, file_format, sink_args)?,
        state,
    ))
}

#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_sink_parquet_partitioned(
    lf: *mut polars_lazy_frame_t,
    base_path: *const u8,
    base_pathlen: usize,
    keys: *const *const polars_expr_t,
    n_keys: usize,
    include_keys: bool,
    max_rows_per_file: *const u64,
    approximate_bytes_per_file: *const u64,
    compression: polars_parquet_compression_t,
    compression_level: *const i32,
    statistics: bool,
    row_group_size: *const usize,
    data_page_size: *const usize,
    maintain_order: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let base_path = tri!(read_str(base_path, base_pathlen));
        let partitions = tri!(Partitions::read(
            keys,
            n_keys,
            include_keys,
            max_rows_per_file,
            approximate_bytes_per_file
        ));
        let options = tri!(build_parquet_write_options(
            compression,
            compression_level,
            statistics,
            row_group_size,
            data_page_size,
        ));
        let cloud_options = tri!(resolve_cloud_options(base_path, cloud_options));
        *out = tri!(sink_to_partitions(
            with_own_lock(&(*lf).inner),
            base_path,
            partitions,
            FileWriteFormat::Parquet(Arc::new(options)),
            "parquet",
            maintain_order,
            cloud_options
        ));
        std::ptr::null()
    })
}

/// Builds `CsvWriterOptions` from the primitive knobs shared by `sink_csv` (write_csv builds a
/// `CsvWriter` directly instead -- see its own doc comment for why: `CsvWriter` has no
/// `.with_compression()`, only the sink pipeline's `CsvWriterOptions.compression` supports it).
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn build_csv_writer_options(
    include_header: bool,
    include_bom: bool,
    separator: u8,
    quote_char: u8,
    null_value: *const u8,
    null_value_len: usize,
    line_terminator: *const u8,
    line_terminator_len: usize,
    quote_style: polars_quote_style_t,
    date_format: *const u8,
    date_format_len: usize,
    time_format: *const u8,
    time_format_len: usize,
    datetime_format: *const u8,
    datetime_format_len: usize,
    float_precision: *const usize,
    decimal_comma: bool,
    compression: polars_csv_compression_t,
    compression_level: *const u32,
) -> PolarsResult<CsvWriterOptions> {
    let utf8_err = |e: std::str::Utf8Error| PolarsError::InvalidOperation(e.to_string().into());
    let null_value = read_opt_str(null_value, null_value_len).map_err(utf8_err)?;
    let line_terminator = read_opt_str(line_terminator, line_terminator_len).map_err(utf8_err)?;
    let date_format = read_opt_str(date_format, date_format_len).map_err(utf8_err)?;
    let time_format = read_opt_str(time_format, time_format_len).map_err(utf8_err)?;
    let datetime_format = read_opt_str(datetime_format, datetime_format_len).map_err(utf8_err)?;

    let serialize_options = SerializeOptions {
        date_format,
        time_format,
        datetime_format,
        float_scientific: None,
        float_precision: float_precision.as_ref().copied(),
        decimal_comma,
        separator,
        quote_char,
        null: null_value.unwrap_or_default(),
        line_terminator: line_terminator.unwrap_or_else(|| PlSmallStr::from_static("\n")),
        quote_style: quote_style.to_quote_style(),
    };

    Ok(CsvWriterOptions {
        include_bom,
        compression: compression.to_external_compression(compression_level.as_ref().copied()),
        check_extension: false,
        include_header,
        batch_size: CSV_WRITER_BATCH_SIZE,
        serialize_options: Arc::new(serialize_options),
    })
}

/// Builds `IpcWriterOptions` from the primitive knobs shared by `write_ipc` (via
/// `IpcWriterOptions::to_writer`) and `sink_ipc`.
pub(crate) unsafe fn build_ipc_writer_options(
    compression: polars_ipc_compression_t,
    compression_level: *const i32,
    record_batch_size: *const usize,
) -> PolarsResult<IpcWriterOptions> {
    Ok(IpcWriterOptions {
        compression: compression.to_ipc_compression(compression_level.as_ref().copied())?,
        compat_level: CompatLevel::newest(),
        record_batch_size: record_batch_size.as_ref().copied(),
        record_batch_statistics: false,
    })
}

#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_sink_csv(
    lf: *mut polars_lazy_frame_t,
    path: *const u8,
    pathlen: usize,
    include_header: bool,
    include_bom: bool,
    separator: u8,
    quote_char: u8,
    null_value: *const u8,
    null_value_len: usize,
    line_terminator: *const u8,
    line_terminator_len: usize,
    quote_style: polars_quote_style_t,
    date_format: *const u8,
    date_format_len: usize,
    time_format: *const u8,
    time_format_len: usize,
    datetime_format: *const u8,
    datetime_format_len: usize,
    float_precision: *const usize,
    decimal_comma: bool,
    compression: polars_csv_compression_t,
    compression_level: *const u32,
    mkdir: bool,
    maintain_order: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let path = tri!(read_str(path, pathlen));
        let options = tri!(build_csv_writer_options(
            include_header,
            include_bom,
            separator,
            quote_char,
            null_value,
            null_value_len,
            line_terminator,
            line_terminator_len,
            quote_style,
            date_format,
            date_format_len,
            time_format,
            time_format_len,
            datetime_format,
            datetime_format_len,
            float_precision,
            decimal_comma,
            compression,
            compression_level,
        ));
        let cloud_options = tri!(resolve_cloud_options(path, cloud_options));
        let file_format = FileWriteFormat::Csv(options);
        *out = tri!(sink_to_file(
            with_own_lock(&(*lf).inner),
            path,
            file_format,
            mkdir,
            maintain_order,
            cloud_options
        ));
        std::ptr::null()
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_sink_ipc(
    lf: *mut polars_lazy_frame_t,
    path: *const u8,
    pathlen: usize,
    compression: polars_ipc_compression_t,
    compression_level: *const i32,
    record_batch_size: *const usize,
    mkdir: bool,
    maintain_order: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let path = tri!(read_str(path, pathlen));
        let options = tri!(build_ipc_writer_options(
            compression,
            compression_level,
            record_batch_size
        ));
        let cloud_options = tri!(resolve_cloud_options(path, cloud_options));
        let file_format = FileWriteFormat::Ipc(options);
        *out = tri!(sink_to_file(
            with_own_lock(&(*lf).inner),
            path,
            file_format,
            mkdir,
            maintain_order,
            cloud_options
        ));
        std::ptr::null()
    })
}

/// `sink_csv` into one file for each partition, as `sink_parquet_partitioned`.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_sink_csv_partitioned(
    lf: *mut polars_lazy_frame_t,
    base_path: *const u8,
    base_pathlen: usize,
    keys: *const *const polars_expr_t,
    n_keys: usize,
    include_keys: bool,
    max_rows_per_file: *const u64,
    approximate_bytes_per_file: *const u64,
    include_header: bool,
    include_bom: bool,
    separator: u8,
    quote_char: u8,
    null_value: *const u8,
    null_value_len: usize,
    line_terminator: *const u8,
    line_terminator_len: usize,
    quote_style: polars_quote_style_t,
    date_format: *const u8,
    date_format_len: usize,
    time_format: *const u8,
    time_format_len: usize,
    datetime_format: *const u8,
    datetime_format_len: usize,
    float_precision: *const usize,
    decimal_comma: bool,
    compression: polars_csv_compression_t,
    compression_level: *const u32,
    maintain_order: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let base_path = tri!(read_str(base_path, base_pathlen));
        let partitions = tri!(Partitions::read(
            keys,
            n_keys,
            include_keys,
            max_rows_per_file,
            approximate_bytes_per_file
        ));
        let options = tri!(build_csv_writer_options(
            include_header,
            include_bom,
            separator,
            quote_char,
            null_value,
            null_value_len,
            line_terminator,
            line_terminator_len,
            quote_style,
            date_format,
            date_format_len,
            time_format,
            time_format_len,
            datetime_format,
            datetime_format_len,
            float_precision,
            decimal_comma,
            compression,
            compression_level,
        ));
        let cloud_options = tri!(resolve_cloud_options(base_path, cloud_options));
        *out = tri!(sink_to_partitions(
            with_own_lock(&(*lf).inner),
            base_path,
            partitions,
            FileWriteFormat::Csv(options),
            "csv",
            maintain_order,
            cloud_options
        ));
        std::ptr::null()
    })
}

/// `sink_ipc` into one file for each partition, as `sink_parquet_partitioned`.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_sink_ipc_partitioned(
    lf: *mut polars_lazy_frame_t,
    base_path: *const u8,
    base_pathlen: usize,
    keys: *const *const polars_expr_t,
    n_keys: usize,
    include_keys: bool,
    max_rows_per_file: *const u64,
    approximate_bytes_per_file: *const u64,
    compression: polars_ipc_compression_t,
    compression_level: *const i32,
    record_batch_size: *const usize,
    maintain_order: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let base_path = tri!(read_str(base_path, base_pathlen));
        let partitions = tri!(Partitions::read(
            keys,
            n_keys,
            include_keys,
            max_rows_per_file,
            approximate_bytes_per_file
        ));
        let options = tri!(build_ipc_writer_options(
            compression,
            compression_level,
            record_batch_size
        ));
        let cloud_options = tri!(resolve_cloud_options(base_path, cloud_options));
        *out = tri!(sink_to_partitions(
            with_own_lock(&(*lf).inner),
            base_path,
            partitions,
            FileWriteFormat::Ipc(options),
            "ipc",
            maintain_order,
            cloud_options
        ));
        std::ptr::null()
    })
}

/// Whether the JSON writer may mix up the nulls of a column of type `dtype`, see `for_json`.
fn needs_for_json(dtype: &DataType) -> bool {
    match dtype {
        DataType::List(inner) => match &**inner {
            DataType::List(_) => needs_for_json(inner),
            inner => inner.is_nested() || inner.contains_categoricals() || inner.contains_enums(),
        },
        DataType::Array(inner, _) => needs_for_json(inner),
        DataType::Struct(fields) => fields.iter().any(|field| needs_for_json(field.dtype())),
        _ => false,
    }
}

/// The lines of an NDJSON file for `rows`, a column of structs.
fn json_lines(rows: Column) -> PolarsResult<Column> {
    let mut lines = Vec::new();
    JsonWriter::new(&mut lines)
        .with_json_format(JsonFormat::JsonLines)
        .finish(&mut for_json(&rows.struct_()?.clone().unnest()))?;
    let lines = std::str::from_utf8(&lines).map_err(polars::error::to_compute_err)?;
    Ok(StringChunked::from_iter_values(rows.name().clone(), lines.lines()).into_column())
}

/// How to write the rows of `lf` as NDJSON: the query and the format to do it with. The JSON sink cuts up
/// the columns before it writes them, see `for_json`, so some are made into lines here. If the rows are
/// partitioned, those of `lf` then have the keys next to the line, and the file is to leave them out.
fn json_format(
    mut lf: LazyFrame,
    partitions: Option<&mut Partitions>,
) -> PolarsResult<(LazyFrame, FileWriteFormat)> {
    if !lf.collect_schema()?.iter_values().any(needs_for_json) {
        return Ok((lf, FileWriteFormat::NDJson(NDJsonWriterOptions::default())));
    }
    let line = |columns: Selector| {
        as_struct(vec![columns.as_expr()]).map(json_lines, |_, row| {
            Ok(Field::new(row.name().clone(), DataType::String))
        })
    };
    lf = match partitions {
        None => lf.select([line(all())]),
        Some(partitions) => {
            // The keys become columns below, so let polars check them as keys first.
            lf.clone()
                .sink(
                    partitions.destination("", "jsonl", &SinkState::default()),
                    FileWriteFormat::NDJson(NDJsonWriterOptions::default()),
                    UnifiedSinkArgs::default(),
                )?
                .collect_schema()?;
            let keys = std::mem::take(&mut partitions.keys);
            let names: Vec<PlSmallStr> = (lf.clone().select(keys.clone()).collect_schema()?)
                .iter_names_cloned()
                .collect();
            let columns = if partitions.include_keys {
                all()
            } else {
                all().exclude_cols(names.clone())
            };
            let mut line_name = PlSmallStr::from_static("line");
            while names.contains(&line_name) {
                line_name = format!("{line_name}_").into();
            }
            partitions.keys = names.iter().map(|name| col(name.clone())).collect();
            partitions.include_keys = false;
            let mut row = vec![line(columns).alias(line_name)];
            row.extend(partitions.keys.iter().cloned());
            lf.with_columns(keys).select(row)
        }
    };
    let options = CsvWriterOptions {
        include_header: false,
        serialize_options: Arc::new(SerializeOptions {
            quote_style: QuoteStyle::Never,
            ..Default::default()
        }),
        ..Default::default()
    };
    Ok((lf, FileWriteFormat::Csv(options)))
}

#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_sink_ndjson(
    lf: *mut polars_lazy_frame_t,
    path: *const u8,
    pathlen: usize,
    mkdir: bool,
    maintain_order: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let path = tri!(read_str(path, pathlen));
        let cloud_options = tri!(resolve_cloud_options(path, cloud_options));
        let lf = with_own_lock(&(*lf).inner);
        let (lf, file_format) = tri!(json_format(lf, None));
        *out = tri!(sink_to_file(
            lf,
            path,
            file_format,
            mkdir,
            maintain_order,
            cloud_options
        ));
        std::ptr::null()
    })
}

/// `sink_ndjson` into one file for each partition, as `sink_parquet_partitioned`.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_sink_ndjson_partitioned(
    lf: *mut polars_lazy_frame_t,
    base_path: *const u8,
    base_pathlen: usize,
    keys: *const *const polars_expr_t,
    n_keys: usize,
    include_keys: bool,
    max_rows_per_file: *const u64,
    approximate_bytes_per_file: *const u64,
    maintain_order: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let base_path = tri!(read_str(base_path, base_pathlen));
        let mut partitions = tri!(Partitions::read(
            keys,
            n_keys,
            include_keys,
            max_rows_per_file,
            approximate_bytes_per_file
        ));
        let lf = with_own_lock(&(*lf).inner);
        let (lf, file_format) = tri!(json_format(lf, Some(&mut partitions)));
        let cloud_options = tri!(resolve_cloud_options(base_path, cloud_options));
        *out = tri!(sink_to_partitions(
            lf,
            base_path,
            partitions,
            file_format,
            "jsonl",
            maintain_order,
            cloud_options
        ));
        std::ptr::null()
    })
}

/// Resolves a (possibly null) `polars_cloud_options_t` handle into a real `CloudOptions`, given
/// the destination `path`. `CloudOptions` cannot be constructed without knowing the target cloud
/// scheme, which is why the handle only stores unparsed key/value pairs (see its own doc comment
/// in `types.rs`) -- resolution happens here, per call, once `path` is available. A null handle
/// (the common case: no `storage_options` given) yields `None`, which is what every scan/sink
/// function expects when no cloud configuration applies.
unsafe fn resolve_cloud_options(
    path: &str,
    cloud_options: *const polars_cloud_options_t,
) -> PolarsResult<Option<CloudOptions>> {
    if cloud_options.is_null() {
        Ok(None)
    } else {
        Ok(Some(CloudOptions::from_untyped_config(
            CloudScheme::from_path(path),
            (*cloud_options).pairs.iter().cloned(),
        )?))
    }
}

/// Builds a `polars_cloud_options_t` from parallel `(ptr-array, len-array, n)` key/value pairs --
/// e.g. `("aws_access_key_id", "...")`. The pairs are stored unparsed (see the type's own doc
/// comment in `types.rs`); actual `CloudOptions` construction is deferred to each scan/sink call
/// site, once the destination path (and so the cloud scheme) is known.
#[no_mangle]
pub unsafe extern "C" fn polars_cloud_options_new(
    keys: *const *const u8,
    key_lens: *const usize,
    values: *const *const u8,
    value_lens: *const usize,
    n: usize,
    out: *mut *mut polars_cloud_options_t,
) -> *const polars_error_t {
    guard_error(|| {
        let keys = tri!(read_names(keys, key_lens, n));
        let values = tri!(read_names(values, value_lens, n));
        let pairs = keys.into_iter().zip(values).collect();
        *out = polars_cloud_options_t { pairs }.into_handle();
        std::ptr::null()
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_cloud_options_destroy(ptr: *mut polars_cloud_options_t) {
    Opaque::destroy(ptr);
}
