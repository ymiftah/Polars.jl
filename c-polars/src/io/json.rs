use polars_plan::dsl::functions::as_struct;

use super::*;

/// Reads a JSON file, which is one array of objects at the top level, from `path`, or if that is null, from the
/// `datalen` bytes in memory at `data`. There is no scan of such a file in polars. `infer_schema_length` is how
/// many of the first objects give the schema, null for all of them. `schema` and `schema_overrides` are frames whose columns have the names and types to
/// read the file as, or null: the first for all of its columns, the second for some of them. Their
/// rows don't matter.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_read_json_with_options(
    path: *const u8,
    pathlen: usize,
    data: *const u8,
    datalen: usize,
    infer_schema_length: *const usize,
    schema: *const polars_dataframe_t,
    schema_overrides: *const polars_dataframe_t,
    out: *mut *mut polars_dataframe_t,
) -> *const polars_error_t {
    guard_error(|| {
        let infer_schema_len = read_rows_to_infer(infer_schema_length)?;
        let schema = read_schema(schema);
        let schema_overrides = read_schema(schema_overrides);
        let df = if path.is_null() {
            let bytes: &[u8] = if data.is_null() {
                &[]
            } else {
                std::slice::from_raw_parts(data, datalen)
            };
            read_json(
                std::io::Cursor::new(bytes),
                infer_schema_len,
                schema,
                &schema_overrides,
            )
        } else {
            let path = read_str(path, pathlen)?;
            let file = std::fs::File::open(path).map_err(|e| PolarsError::IO {
                error: Arc::new(e),
                msg: Some(format!("failed to open {path}").into()),
            })?;
            read_json(file, infer_schema_len, schema, &schema_overrides)
        };
        *out = make_dataframe(df?);
        Ok(())
    })
}

fn read_json<R: polars::io::mmap::MmapBytesReader>(
    reader: R,
    infer_schema_len: Option<NonZeroUsize>,
    schema: Option<SchemaRef>,
    schema_overrides: &Option<SchemaRef>,
) -> PolarsResult<DataFrame> {
    let mut reader = JsonReader::new(reader)
        .with_json_format(JsonFormat::Json)
        .infer_schema_len(infer_schema_len);
    if let Some(schema) = schema {
        reader = reader.with_schema(schema);
    }
    if let Some(schema) = schema_overrides {
        reader = reader.with_schema_overwrite(schema);
    }
    reader.finish()
}

/// `df`, laid out so that the JSON writer of polars 0.55 gets it right: in one chunk, as it stops at
/// the first one that is empty, and with lists that begin at the start of their buffers, as it mixes
/// up the nulls inside of others. Tested in `json_io.jl` and `sink_ndjson.jl`.
pub(crate) fn for_json(df: &DataFrame) -> DataFrame {
    let mut df = df.clone();
    df.rechunk_mut_par();
    let columns = df.apply_columns(|column| {
        let trimmed = column.trim_lists_to_normalized_offsets();
        trimmed.unwrap_or_else(|| column.clone())
    });
    // SAFETY: the columns have the lengths and the names they had in `df`.
    unsafe { DataFrame::new_unchecked(df.height(), columns) }
}

/// Writes `df` as a single top-level JSON array of objects (upstream's `JsonFormat::Json`), via
/// the same `IOCallback` shape as `polars_dataframe_write_csv`.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_write_json(
    df: *mut polars_dataframe_t,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    guard_error(|| {
        let df = &mut for_json(&(*df).inner);
        let w = UserIOCallback(callback, user);
        JsonWriter::new(w)
            .with_json_format(JsonFormat::Json)
            .finish(df)?;
        Ok(())
    })
}

/// Writes `df` as newline-delimited JSON (upstream's `JsonFormat::JsonLines`), via the same
/// `IOCallback` shape as `polars_dataframe_write_csv`.
#[no_mangle]
pub unsafe extern "C" fn polars_dataframe_write_ndjson(
    df: *mut polars_dataframe_t,
    user: *const c_void,
    callback: IOCallback,
) -> *const polars_error_t {
    guard_error(|| {
        let df = &mut for_json(&(*df).inner);
        let w = UserIOCallback(callback, user);
        JsonWriter::new(w)
            .with_json_format(JsonFormat::JsonLines)
            .finish(df)?;
        Ok(())
    })
}

/// Scans the NDJSON files at `n_paths` paths. If `paths` is null, the file is the `datalen` bytes in memory at
/// `data`. `schema` and `schema_overrides` are frames whose columns have the names and types to read the file as, or null: the first for all of its columns, the second for some of them.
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
        let row_index_name = read_opt_str(row_index_name, row_index_name_len)?;
        let include_file_paths = read_opt_str(include_file_paths, include_file_paths_len)?;
        let (sources, cloud_options) =
            read_sources(paths, path_lens, n_paths, data, datalen, cloud_options)?;
        let infer_schema_length = read_rows_to_infer(infer_schema_length)?;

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
            .with_schema(read_schema(schema))
            .with_schema_overwrite(read_schema(schema_overrides))
            .with_cloud_options(cloud_options);

        let lf = reader.finish()?;
        *out = make_lazy_frame(lf);
        Ok(())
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
        let path = read_str(path, pathlen)?;
        let cloud_options = resolve_cloud_options(path, cloud_options)?;
        let lf = with_own_lock(&(*lf).inner);
        let (lf, file_format) = json_format(lf, None)?;
        *out = sink_to_file(lf, path, file_format, mkdir, maintain_order, cloud_options)?;
        Ok(())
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
        let base_path = read_str(base_path, base_pathlen)?;
        let mut partitions = Partitions::read(
            keys,
            n_keys,
            include_keys,
            max_rows_per_file,
            approximate_bytes_per_file,
        )?;
        let lf = with_own_lock(&(*lf).inner);
        let (lf, file_format) = json_format(lf, Some(&mut partitions))?;
        let cloud_options = resolve_cloud_options(base_path, cloud_options)?;
        *out = sink_to_partitions(
            lf,
            base_path,
            partitions,
            file_format,
            "jsonl",
            maintain_order,
            cloud_options,
        )?;
        Ok(())
    })
}
