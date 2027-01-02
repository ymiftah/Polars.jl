use super::*;

#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_write_csv(
    df: *mut polars_dataframe_t,
    user: *const c_void,
    callback: IOCallback,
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
) -> *const polars_error_t {
    guard_error(|| {
        let df = &mut (*df).inner.clone(); // writers rechunk in place, see lib.rs

        let null_value = read_opt_str(null_value, null_value_len)?;
        let line_terminator = read_opt_str(line_terminator, line_terminator_len)?;
        let date_format = read_opt_str(date_format, date_format_len)?;
        let time_format = read_opt_str(time_format, time_format_len)?;
        let datetime_format = read_opt_str(datetime_format, datetime_format_len)?;

        let w = UserIOCallback(callback, user);
        let mut writer = CsvWriter::new(w)
            .include_header(include_header)
            .include_bom(include_bom)
            .with_separator(separator)
            .with_quote_char(quote_char)
            .with_quote_style(quote_style.to_quote_style())
            .with_date_format(date_format)
            .with_time_format(time_format)
            .with_datetime_format(datetime_format)
            .with_float_precision(float_precision.as_ref().copied())
            .with_decimal_comma(decimal_comma);
        if let Some(null_value) = null_value {
            writer = writer.with_null_value(null_value);
        }
        if let Some(line_terminator) = line_terminator {
            writer = writer.with_line_terminator(line_terminator);
        }

        writer.finish(df)?;
        Ok(())
    })
}

/// `CsvWriterOptions::batch_size`, a fixed internal chunking knob this wrapper doesn't expose as
/// a user-facing option. `1024` is a compile-time-checked non-zero constant, so this can never
/// actually panic -- a plain `const` avoids a `.unwrap()` that reads as fallible but isn't.
const CSV_WRITER_BATCH_SIZE: NonZeroUsize = NonZeroUsize::new(1024).unwrap();

/// Scans the CSV files at `n_paths` paths. If `n_paths` is 0, the contents of one file are at `data`.
/// `null_values` take the place of `null_value`: those of all columns, or with as many `null_value_columns`, one for
/// each of these. `schema` is an empty frame with the names and types of all columns, and `schema_overrides` one with those
/// to change, whose names don't matter with `overrides_by_position`. `n_new_columns` names replace those of the first columns.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn polars_lazy_frame_scan_csv_with_schema(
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
    skip_lines: usize,
    skip_rows_after_header: usize,
    eol_char: u8,
    decimal_comma: bool,
    null_value: *const u8,
    null_value_len: usize,
    null_values: *const *const u8,
    null_value_lens: *const usize,
    n_null_values: usize,
    null_value_columns: *const *const u8,
    null_value_column_lens: *const usize,
    n_null_value_columns: usize,
    empty_string_is_null: bool,
    truncate_ragged_lines: bool,
    try_parse_dates: bool,
    infer_schema_length: *const usize,
    infer_schema_files: usize,
    ignore_errors: bool,
    low_memory: bool,
    glob: bool,
    include_file_paths: *const u8,
    include_file_paths_len: usize,
    schema: *const polars_dataframe_t,
    schema_overrides: *const polars_dataframe_t,
    overrides_by_position: bool,
    new_columns: *const *const u8,
    new_column_lens: *const usize,
    n_new_columns: usize,
    encoding: polars_csv_encoding_t,
    raise_if_empty: bool,
    ignore_extra_columns: bool,
    insert_missing_columns: bool,
    cloud_options: *const polars_cloud_options_t,
    out: *mut *mut polars_lazy_frame_t,
) -> *const polars_error_t {
    guard_error(|| {
        let row_index_name = read_opt_str(row_index_name, row_index_name_len)?;
        let comment_prefix = read_opt_str(comment_prefix, comment_prefix_len)?;
        let null_value = read_opt_str(null_value, null_value_len)?;
        let null_values = read_names(null_values, null_value_lens, n_null_values)?;
        let null_value_columns = read_names(
            null_value_columns,
            null_value_column_lens,
            n_null_value_columns,
        )?;
        let null_values = if !null_value_columns.is_empty() {
            Some(NullValues::Named(
                null_value_columns.into_iter().zip(null_values).collect(),
            ))
        } else if !null_values.is_empty() {
            Some(NullValues::AllColumns(null_values))
        } else {
            null_value.map(NullValues::AllColumnsSingle)
        };
        let include_file_paths = read_opt_str(include_file_paths, include_file_paths_len)?;
        let Some(infer_schema_files) = NonZeroUsize::new(infer_schema_files) else {
            return Err("infer_schema_files must be positive".into());
        };
        let (sources, cloud_options) =
            read_sources(paths, path_lens, n_paths, data, datalen, cloud_options)?;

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
            .with_skip_rows_after_header(skip_rows_after_header)
            .with_eol_char(eol_char)
            .with_decimal_comma(decimal_comma)
            .with_null_values(null_values)
            .with_missing_is_null(empty_string_is_null)
            .with_truncate_ragged_lines(truncate_ragged_lines)
            .with_try_parse_dates(try_parse_dates)
            .with_infer_schema_length(infer_schema_length.as_ref().copied())
            .with_infer_schema_files(infer_schema_files)
            .with_ignore_errors(ignore_errors)
            .with_low_memory(low_memory)
            .with_glob(glob)
            .with_include_file_paths(include_file_paths)
            .with_schema(read_schema(schema))
            .with_encoding(encoding.to_csv_encoding())
            .with_raise_if_empty(raise_if_empty)
            .with_extra_columns_policy(if ignore_extra_columns {
                ExtraColumnsPolicy::Ignore
            } else {
                ExtraColumnsPolicy::Raise
            })
            .with_missing_columns_policy(Some(if insert_missing_columns {
                MissingColumnsPolicy::Insert
            } else {
                MissingColumnsPolicy::Raise
            }))
            .with_cloud_options(cloud_options);
        let overrides = read_schema(schema_overrides);
        reader = if overrides_by_position {
            reader.with_dtype_overwrite_by_position(
                overrides.map(|types| Arc::new(types.iter_values().cloned().collect())),
            )
        } else {
            reader.with_dtype_overwrite(overrides)
        };
        if n_new_columns > 0 {
            let names = read_names(new_columns, new_column_lens, n_new_columns)?;
            reader = reader.with_column_names_overwrite(names.into_iter().collect());
        }

        *out = make_lazy_frame(reader.finish()?);
        Ok(())
    })
}

/// The same without the options that came with 0.19, the function that libpolars 0.18 has. Remove it once 0.19 is released.
#[no_mangle]
#[allow(clippy::too_many_arguments, unused_variables)]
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
    polars_lazy_frame_scan_csv_with_schema(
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
        skip_lines,
        skip_rows_after_header,
        eol_char,
        decimal_comma,
        null_value,
        null_value_len,
        null_values,
        null_value_lens,
        n_null_values,
        null_value_columns,
        null_value_column_lens,
        n_null_value_columns,
        missing_is_null,
        truncate_ragged_lines,
        try_parse_dates,
        infer_schema_length,
        10,
        ignore_errors,
        low_memory,
        glob,
        include_file_paths,
        include_file_paths_len,
        schema,
        schema_overrides,
        false,
        new_columns,
        new_column_lens,
        n_new_columns,
        encoding,
        raise_if_empty,
        false,
        allow_missing_columns,
        cloud_options,
        out,
    )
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
        let path = read_str(path, pathlen)?;
        let options = build_csv_writer_options(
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
        )?;
        let cloud_options = resolve_cloud_options(path, cloud_options)?;
        let file_format = FileWriteFormat::Csv(options);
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
        let base_path = read_str(base_path, base_pathlen)?;
        let partitions = Partitions::read(
            keys,
            n_keys,
            include_keys,
            max_rows_per_file,
            approximate_bytes_per_file,
        )?;
        let options = build_csv_writer_options(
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
        )?;
        let cloud_options = resolve_cloud_options(base_path, cloud_options)?;
        *out = sink_to_partitions(
            with_own_lock(&(*lf).inner),
            base_path,
            partitions,
            FileWriteFormat::Csv(options),
            "csv",
            maintain_order,
            cloud_options,
        )?;
        Ok(())
    })
}
