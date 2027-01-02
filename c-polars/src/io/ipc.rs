use polars::io::ipc::IpcScanOptions;

use super::*;

#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_write_ipc(
    df: *mut polars_dataframe_t,
    user: *const c_void,
    callback: IOCallback,
    compression: polars_ipc_compression_t,
    compression_level: *const i32,
    record_batch_size: *const usize,
) -> *const polars_error_t {
    guard_error(|| {
        let df = &mut (*df).inner.clone(); // writers rechunk in place, see lib.rs

        let options = build_ipc_writer_options(compression, compression_level, record_batch_size)?;

        // An IPC file has one dictionary for a column, while polars writes one for every chunk.
        if df
            .dtypes()
            .iter()
            .any(|dtype| dtype.contains_categoricals())
        {
            df.rechunk_mut_par();
        }

        let w = UserIOCallback(callback, user);
        options.to_writer(w).finish(df)?;
        Ok(())
    })
}

/// Scans the IPC files at `n_paths` paths. If `paths` is null, the file is the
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
            read_sources(paths, path_lens, n_paths, data, datalen, cloud_options)?;
        *out = make_lazy_frame(scan_ipc(
            sources,
            cloud_options,
            n_rows,
            read_opt_str(row_index_name, row_index_name_len)?,
            row_index_offset,
            rechunk,
            cache,
            glob,
            read_opt_str(include_file_paths, include_file_paths_len)?,
            hive_partitioning,
            allow_missing_columns,
            allow_extra_columns,
        )?);
        Ok(())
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
        let path = read_str(path, pathlen)?;
        let options = build_ipc_writer_options(compression, compression_level, record_batch_size)?;
        let cloud_options = resolve_cloud_options(path, cloud_options)?;
        let file_format = FileWriteFormat::Ipc(options);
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
        let base_path = read_str(base_path, base_pathlen)?;
        let partitions = Partitions::read(
            keys,
            n_keys,
            include_keys,
            max_rows_per_file,
            approximate_bytes_per_file,
        )?;
        let options = build_ipc_writer_options(compression, compression_level, record_batch_size)?;
        let cloud_options = resolve_cloud_options(base_path, cloud_options)?;
        *out = sink_to_partitions(
            with_own_lock(&(*lf).inner),
            base_path,
            partitions,
            FileWriteFormat::Ipc(options),
            "ipc",
            maintain_order,
            cloud_options,
        )?;
        Ok(())
    })
}

/// Reads the `datalen` bytes at `data`, a stream of Arrow record batches. Without `columns` (`n_columns` 0), all of them.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_dataframe_read_ipc_stream(
    data: *const u8,
    datalen: usize,
    columns: *const *const u8,
    column_lens: *const usize,
    n_columns: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    rechunk: bool,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let bytes = if data.is_null() {
            &[]
        } else {
            std::slice::from_raw_parts(data, datalen)
        };
        let columns = read_names(columns, column_lens, n_columns)?;
        let columns =
            (!columns.is_empty()).then(|| columns.iter().map(|c| c.to_string()).collect());
        let row_index = read_opt_str(row_index_name, row_index_name_len)?.map(|name| RowIndex {
            name,
            offset: row_index_offset,
        });
        let df = IpcStreamReader::new(std::io::Cursor::new(bytes))
            .set_rechunk(rechunk)
            .with_n_rows(n_rows.as_ref().copied())
            .with_columns(columns)
            .with_row_index(row_index)
            .finish()?;
        *out = make_dataframe(df);
        Ok(())
    })
}

/// Writes `df` as a stream of Arrow record batches.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_write_ipc_stream(
    df: *mut polars_dataframe_t,
    user: *const c_void,
    callback: IOCallback,
    compression: polars_ipc_compression_t,
    compression_level: *const i32,
) -> *const polars_error_t {
    guard_error(|| {
        let df = &mut (*df).inner.clone(); // writers rechunk in place, see lib.rs
        let level = compression_level.as_ref().copied();
        IpcStreamWriter::new(UserIOCallback(callback, user))
            .with_compression(compression.to_ipc_compression(level)?)
            .with_compat_level(CompatLevel::newest())
            .finish(df)?;
        Ok(())
    })
}
