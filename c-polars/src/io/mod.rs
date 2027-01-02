pub(crate) mod csv;
pub(crate) mod ipc;
pub(crate) mod json;
pub(crate) mod lines;
pub(crate) mod parquet;
pub(crate) mod sink_file;

use std::ffi::c_void;
use std::num::NonZeroUsize;
use std::sync::Arc;

use polars::io::cloud::CloudOptions;
use polars::prelude::*;
use polars_plan::dsl::sink::{PartitionStrategy, SinkDestination, UnifiedSinkArgs};
use polars_plan::dsl::{
    ExtraColumnsPolicy, FileScanDsl, FileWriteFormat, MissingColumnsPolicy, ScanSources,
    UnifiedScanArgs,
};
use polars_utils::pl_path::CloudScheme;
use polars_utils::slice_enum::Slice;

use crate::ffi_util::*;
use crate::lazyframe::with_own_lock;
use crate::types::*;
use crate::{guard_error, polars_error_t, Failed};
use sink_file::{file_provider, sink_target, SinkState};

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
        *out = with_scan(&(*lf).inner, |options, _| {
            options.hive_options.schema = read_schema(schema);
            options.hive_options.try_parse_dates = try_parse_dates;
            Ok(())
        })?;
        Ok(())
    })
}

/// Leaves out the files and folders whose names start with one of the `n` `prefixes` when a scan looks for files itself, in a
/// folder or by a pattern.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_scan_set_hidden_prefixes(
    lf: *mut polars_lazy_frame_t,
    prefixes: *const *const u8,
    lens: *const usize,
    n: usize,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let prefixes = read_names(prefixes, lens, n)?;
        *out = with_scan(&(*lf).inner, |options, _| {
            options.hidden_file_prefix = Some(prefixes.into());
            Ok(())
        })?;
        Ok(())
    })
}

/// `lf`, the scan of files, with other options.
fn with_scan(
    lf: &LazyFrame,
    change: impl FnOnce(&mut UnifiedScanArgs, &mut FileScanDsl) -> Result<(), Failed>,
) -> Result<*mut polars_lazy_frame_t, Failed> {
    let mut lf = lf.clone();
    let mut plan = &mut lf.logical_plan;
    // A row index comes after the scan.
    while let DslPlan::MapFunction { input, .. } = plan {
        plan = Arc::make_mut(input);
    }
    let DslPlan::Scan {
        unified_scan_args,
        scan_type,
        cached_ir,
        ..
    } = plan
    else {
        return Err("not a scan of files".into());
    };
    change(unified_scan_args, scan_type)?;
    *cached_ir = Default::default();
    Ok(make_lazy_frame(lf))
}

/// Changes how `lf`, which writes to files, writes them.
fn with_sink(
    lf: &mut polars_lazy_frame_t,
    change: impl FnOnce(&mut FileWriteFormat) -> Result<(), Failed>,
) -> Result<(), Failed> {
    use polars_plan::dsl::SinkType;
    match &mut lf.inner.logical_plan {
        DslPlan::Sink {
            payload: SinkType::File(options),
            ..
        } => change(&mut options.file_format),
        DslPlan::Sink {
            payload: SinkType::Partitioned(options),
            ..
        } => change(&mut options.file_format),
        _ => Err("not a query that writes to files".into()),
    }
}

/// Makes `lf`, a query that writes CSV or NDJSON files, compress them.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_sink_set_compression(
    lf: *mut polars_lazy_frame_t,
    compression: polars_csv_compression_t,
    compression_level: *const u32,
) -> *const polars_error_t {
    guard_error(|| {
        let level = compression_level.as_ref().copied();
        let compression = compression.to_external_compression(level);
        with_sink(&mut *lf, |format| {
            match format {
                FileWriteFormat::Csv(options) => options.compression = compression,
                FileWriteFormat::NDJson(options) => options.compression = compression,
                _ => return Err("only CSV and NDJSON files are compressed as a whole".into()),
            }
            Ok(())
        })
    })
}

/// Makes `lf`, a query that writes CSV files, write all floats in scientific notation, or none.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_sink_set_float_scientific(
    lf: *mut polars_lazy_frame_t,
    scientific: bool,
) -> *const polars_error_t {
    guard_error(|| {
        with_sink(&mut *lf, |format| {
            let FileWriteFormat::Csv(options) = format else {
                return Err("only CSV files have a format for floats".into());
            };
            Arc::make_mut(&mut options.serialize_options).float_scientific = Some(scientific);
            Ok(())
        })
    })
}

/// Makes `lf`, a query that writes Parquet files, add `n` pairs to the metadata of the files.
#[no_mangle]
pub unsafe extern "C" fn polars_lazy_frame_sink_set_metadata(
    lf: *mut polars_lazy_frame_t,
    keys: *const *const u8,
    key_lens: *const usize,
    values: *const *const u8,
    value_lens: *const usize,
    n: usize,
) -> *const polars_error_t {
    guard_error(|| {
        let keys = read_names(keys, key_lens, n)?;
        let values = read_names(values, value_lens, n)?;
        let pairs = keys
            .iter()
            .zip(&values)
            .map(|(key, value)| (key.to_string(), value.to_string()));
        let metadata = KeyValueMetadata::from_static(pairs.collect());
        with_sink(&mut *lf, |format| {
            let FileWriteFormat::Parquet(options) = format else {
                return Err("only Parquet files have metadata".into());
            };
            Arc::make_mut(options).key_value_metadata = Some(metadata);
            Ok(())
        })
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
        let keys = read_names(keys, key_lens, n)?;
        let values = read_names(values, value_lens, n)?;
        let pairs = keys.into_iter().zip(values).collect();
        *out = polars_cloud_options_t { pairs }.into_handle();
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn polars_cloud_options_destroy(ptr: *mut polars_cloud_options_t) {
    Opaque::destroy(ptr);
}
