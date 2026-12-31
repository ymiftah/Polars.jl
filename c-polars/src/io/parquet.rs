use polars::io::parquet::read::ParquetOptions;
use polars_plan::dsl::DslBuilder;
use polars_utils::compression::{BrotliLevel, GzipLevel, ZstdLevel};

use super::*;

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

/// Scans the Parquet files at `n_paths` paths. If `paths` is null, the file is the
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
            read_sources(paths, path_lens, n_paths, data, datalen, cloud_options)?;
        *out = make_lazy_frame(scan_parquet(
            sources,
            cloud_options,
            n_rows,
            read_opt_str(row_index_name, row_index_name_len)?,
            row_index_offset,
            parallel,
            low_memory,
            rechunk,
            cache,
            glob,
            use_statistics,
            allow_missing_columns,
            allow_extra_columns,
            read_opt_str(include_file_paths, include_file_paths_len)?,
            hive_partitioning,
            cast_policy,
        )?);
        Ok(())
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
    // `tests/mod.rs`'s `scanning_and_collecting_a_malformed_file_returns_an_error_not_a_crash`: it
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
        let path = read_str(path, pathlen)?;
        let options = build_parquet_write_options(
            compression,
            compression_level,
            statistics,
            row_group_size,
            data_page_size,
        )?;
        let cloud_options = resolve_cloud_options(path, cloud_options)?;
        let file_format = FileWriteFormat::Parquet(Arc::new(options));
        *out = sink_to_file(
            with_own_lock(&(*lf).inner),
            path,
            file_format,
            mkdir,
            maintain_order,
            cloud_options,
        )?;
        Ok(())
    })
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
        let base_path = read_str(base_path, base_pathlen)?;
        let partitions = Partitions::read(
            keys,
            n_keys,
            include_keys,
            max_rows_per_file,
            approximate_bytes_per_file,
        )?;
        let options = build_parquet_write_options(
            compression,
            compression_level,
            statistics,
            row_group_size,
            data_page_size,
        )?;
        let cloud_options = resolve_cloud_options(base_path, cloud_options)?;
        *out = sink_to_partitions(
            with_own_lock(&(*lf).inner),
            base_path,
            partitions,
            FileWriteFormat::Parquet(Arc::new(options)),
            "parquet",
            maintain_order,
            cloud_options,
        )?;
        Ok(())
    })
}
