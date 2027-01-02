use polars_plan::dsl::DslBuilder;

use super::*;

/// Scans the text files at `n_paths` paths, with a row for each line in the column `name`. If `paths` is null, the file is the
/// `datalen` bytes in memory at `data`.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_scan_lines(
    paths: *const *const u8,
    path_lens: *const usize,
    n_paths: usize,
    data: *const u8,
    datalen: usize,
    name: *const u8,
    name_len: usize,
    n_rows: *const usize,
    row_index_name: *const u8,
    row_index_name_len: usize,
    row_index_offset: u32,
    glob: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let (sources, cloud_options) =
            read_sources(paths, path_lens, n_paths, data, datalen, cloud_options)?;
        let unified_scan_args = UnifiedScanArgs {
            cloud_options,
            glob,
            row_index: read_opt_str(row_index_name, row_index_name_len)?.map(|name| RowIndex {
                name,
                offset: row_index_offset,
            }),
            pre_slice: n_rows
                .as_ref()
                .map(|&len| Slice::Positive { offset: 0, len }),
            hive_options: HiveOptions::new_disabled(),
            include_file_paths: read_opt_str(include_file_paths, include_file_paths_len)?,
            ..Default::default()
        };
        let name = read_str(name, name_len)?.into();
        let plan = DslBuilder::scan_lines(sources, unified_scan_args, name)?;
        *out = make_lazy_frame(plan.build().into());
        Ok(())
    })
}
