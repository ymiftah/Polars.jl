"""
    _csv_byte(c::CharLike, name::Symbol)::UInt8

The single byte polars' CSV reader and writers take for `separator`/`quote_char`. Only ASCII is
accepted: `UInt8(c)` would turn a character from U+0080 to U+00FF into its Latin-1 code (`'§'` into
`0xA7`), a byte that never appears on its own in UTF-8 text, so a scan would silently find no
separator and a write would produce invalid UTF-8.
"""
function _csv_byte(c::CharLike, name::Symbol)
    c = _only_char(c)
    isascii(c) || throw(
        ArgumentError("$name must be a single-byte ASCII character, got $(repr(c))")
    )
    return UInt8(c)
end
_csv_byte(::Nothing, ::Symbol) = nothing

const _NO_NAMES = (C_NULL, C_NULL, 0)

"""
    _null_values(null_values) -> (one string for all columns, strings..., columns...)

The C arguments of what stands for a null in a CSV file. The last two are three arguments each, as from `_names`.
"""
_null_values(value::Union{Nothing, AbstractString}) = (value, _NO_NAMES..., _NO_NAMES...)
function _null_values(values::Union{AbstractVector, Tuple})
    all(value -> value isa AbstractString, values) || _null_values_error(values)
    return (nothing, (isempty(values) ? _NO_NAMES : _names(collect(String, values)))..., _NO_NAMES...)
end
function _null_values(values::Union{AbstractDict, AbstractVector{<:Pair}})
    isempty(values) && return _null_values(nothing)
    all(((_, value),) -> value isa AbstractString, values) || _null_values_error(values)
    columns = [String(column) for (column, _) in values]
    return (nothing, _names([String(value) for (_, value) in values])..., _names(columns)...)
end
_null_values(values) = _null_values_error(values)
_null_values_error(values) = throw(
    ArgumentError(
        "expected `null_values` as a string, a vector of strings, or a `Dict` with a string for each column, got $(repr(values))"
    )
)

"""
    scan_csv(source;
             has_header::Bool=true,
             separator::Char=',',
             comment_prefix::Union{Nothing,AbstractString}=nothing,
             quote_char::Union{Nothing,Char}='"',
             skip_rows::Integer=0,
             skip_lines::Integer=0,
             schema=nothing,
             schema_overrides=nothing,
             null_values=nothing,
             null_value=nothing,
             empty_string_is_null::Bool=true,
             ignore_errors::Bool=false,
             with_column_names=nothing,
             infer_schema::Bool=true,
             infer_schema_length::Union{Nothing,Integer}=100,
             infer_schema_files::Union{Nothing,Integer}=10,
             n_rows::Union{Nothing,Integer}=nothing,
             encoding=:utf8,
             low_memory::Bool=false,
             skip_rows_after_header::Integer=0,
             row_index_name::Union{Nothing,AbstractString}=nothing,
             row_index_offset::Integer=0,
             try_parse_dates::Bool=false,
             eol_char::Char='\n',
             new_columns::Union{Nothing,AbstractVector}=nothing,
             raise_if_empty::Bool=schema === nothing || has_header,
             truncate_ragged_lines::Bool=extra_columns == :ignore,
             decimal_comma::Bool=false,
             glob::Bool=true,
             storage_options::Union{Nothing,AbstractDict{<:AbstractString,<:AbstractString}}=nothing,
             include_file_paths::Union{Nothing,AbstractString}=nothing,
             extra_columns=:raise,
             missing_columns=:raise)::LazyFrame

Lazily scans a CSV file, glob pattern, or directory of CSV files, without reading it into memory.
`source` is a path, a list of paths, or the contents of one file: a `Vector{UInt8}`, or an `IO`, which is
read to its end right away. The files of a list are read one after the other into the same frame.

- `has_header`: whether the file has a header row. Without one, the columns are called `"column_0"`, `"column_1"`, ...
- `separator`/`quote_char`: field separator and quote character (`quote_char = nothing` disables
  quote parsing entirely).
- `comment_prefix`: lines starting with this prefix are ignored.
- `skip_rows`/`skip_rows_after_header`: skip this many rows before/after the header.
- `skip_lines`: start reading after this many lines. Unlike `skip_rows`, this doesn't look at quotes: a
  new line inside of a quoted field counts too. The header is parsed after them. Not together with
  `skip_rows`.
- `schema`: the names and types of all columns, as in `["id" => Int64, "price" => Float64]`. Then nothing is
  inferred. The columns are found by their names in the header, and by their position in a file without one. The frame has
  them in the order of `schema`. That is why it can't be a `Dict`, which has no order.
- `schema_overrides`: the types of some columns, as in `Dict("id" => String, "price" => Float64)`,
  which overwrite the inferred ones. The other columns are still inferred. Without names, as in `[Int64, String]`, it
  needs a type for every column of the file. The type of a categorical column is the element type of a
  vector of CategoricalArrays.jl, `CategoricalValue{String, UInt32}`.
- `null_values`: what to interpret as null: a string (e.g. `"NA"`) or a vector of them for all columns, or
  one string for each of some columns, as in `Dict("price" => "-", "city" => "NA")`. `null_value` is
  another name for it.
- `empty_string_is_null`: whether a missing string is null (default), or an empty string.
- `ignore_errors`: a value that doesn't fit the type of its column becomes null instead of raising an error.
- `with_column_names`: a function that gets the names of the columns, and returns those to use, as in
  `names -> lowercase.(names)`. The names are read from the file for it right away.
- `infer_schema`: if `false`, all columns are read as strings.
- `infer_schema_length`: rows of each file to sample for schema inference (`nothing` does a full scan).
- `infer_schema_files`: how many files to use when inferring the schema (`nothing` for all of them).
- `n_rows`: only scan the first `n_rows` rows.
- `encoding`: `:utf8` (default), or `:utf8_lossy`, where unknown bytes are replaced with `�`. [`read_csv`](@ref) reads
  other encodings too.
- `low_memory`: trade speed for lower peak memory use.
- `row_index_name`/`row_index_offset`: if `row_index_name` is given, adds a row-index column with
  that name, starting at `row_index_offset`.
- `try_parse_dates`: attempt to parse date/datetime/time columns automatically.
- `eol_char`: the character at the end of a line. A file with `"\r\n"` can be read with the default.
- `new_columns`: an explicit list of column names to use, for example for a file without a header. They
  replace the names of the header, if there is one. It has a name for each column of the file, or for the first ones with
  `extra_columns = :ignore`, which leaves the others out. `schema_overrides` refers to the new names.
- `raise_if_empty`: whether a file without any data raises an error. Otherwise it gives a frame without rows.
  The default is `false` only for a file without a header and with a `schema`.
- `truncate_ragged_lines`: truncate lines longer than the schema instead of erroring.
- `decimal_comma`: parse floats using a comma as the decimal separator instead of a period. Then
  `separator` is another character, such as `';'`, or the numbers are in quotes.
- `glob`: expand `path` as a glob pattern.
- `storage_options`: a `Dict` of cloud object-store configuration keys/values (e.g.
  `"aws_access_key_id"`, `"aws_endpoint_url"`, `"aws_region"`) for accessing cloud paths
  (`s3://`, `gs://`, `az://`, ...). Omitting it (`nothing`, the default) falls back to the
  provider's standard environment variables / config files (e.g. `~/.aws/credentials`).
- `include_file_paths`: if given, adds a column with this name containing each row's source path.
- `extra_columns`: what to do with columns that are in a file, but not in `schema` or in the first file: `:raise` an error
  (default), or `:ignore` them.
- `missing_columns`: what to do with columns that are in `schema` or in the first file, but not in another file: `:raise` an
  error (default), or `:insert` them with nulls.

!!! note
    Unlike [`scan_parquet`](@ref)/[`scan_ipc`](@ref), CSV scanning has no `hive_partitioning`
    option.
"""
function scan_csv(
        source;
        has_header::Bool = true,
        separator::CharLike = ',',
        comment_prefix::Union{Nothing, AbstractString} = nothing,
        quote_char::Union{Nothing, CharLike} = '"',
        skip_rows::Integer = 0,
        skip_lines::Integer = 0,
        schema::SchemaOption = nothing,
        schema_overrides::Union{Nothing, AbstractDict, AbstractVector{<:Union{Pair, Type}}} = nothing,
        null_values = nothing,
        null_value = nothing,
        empty_string_is_null::Bool = true,
        ignore_errors::Bool = false,
        with_column_names = nothing,
        infer_schema::Bool = true,
        infer_schema_length::Union{Nothing, Integer} = 100,
        infer_schema_files::Union{Nothing, Integer} = 10,
        n_rows::Union{Nothing, Integer} = nothing,
        encoding::Union{Symbol, AbstractString} = :utf8,
        low_memory::Bool = false,
        skip_rows_after_header::Integer = 0,
        row_index_name::Union{Nothing, AbstractString} = nothing,
        row_index_offset::Integer = 0,
        try_parse_dates::Bool = false,
        eol_char::CharLike = '\n',
        new_columns::Union{Nothing, AbstractVector{<:ColId}} = nothing,
        raise_if_empty::Union{Nothing, Bool} = nothing,
        truncate_ragged_lines::Union{Nothing, Bool} = nothing,
        decimal_comma::Bool = false,
        glob::Bool = true,
        storage_options::StorageOptions = nothing,
        include_file_paths::Union{Nothing, AbstractString} = nothing,
        extra_columns::OptionName = :raise,
        missing_columns::OptionName = :raise
    )
    _check_source(source, storage_options)
    data = source isa IO ? read(source) : source
    schema isa Dict && length(schema) > 1 && throw(
        ArgumentError(
            "`schema` has the columns in the order of the frame, but a `Dict` has no order: " *
                "write `[\"a\" => Int64, \"b\" => String]`. For the types of some columns, use `schema_overrides`"
        )
    )
    raise_if_empty = something(raise_if_empty, schema === nothing || has_header)
    ignore_extra = _ignores_extra(extra_columns)
    ignore_extra && truncate_ragged_lines === false &&
        throw(ArgumentError("`extra_columns = :ignore` also cuts off long lines: leave `truncate_ragged_lines = false` out"))
    truncate_ragged_lines = something(truncate_ragged_lines, ignore_extra)
    if with_column_names !== nothing
        new_columns === nothing || throw(ArgumentError("give only one of `with_column_names` and `new_columns`"))
        header = scan_csv(
            data; has_header, separator, comment_prefix, quote_char, skip_rows, skip_lines, schema, infer_schema = false, encoding,
            infer_schema_files, eol_char, raise_if_empty, truncate_ragged_lines, glob, storage_options, extra_columns, missing_columns,
        )
        new_columns = with_column_names(_column_names(header))
        new_columns isa AbstractVector{<:ColId} ||
            throw(ArgumentError("`with_column_names` has to return a vector of names, not $(repr(new_columns))"))
    end
    by_position = schema_overrides isa AbstractVector{<:Type}
    by_position && (schema_overrides = ["$i" => T for (i, T) in enumerate(schema_overrides)])
    overrides = something(_schema_frame(schema_overrides, "schema_overrides"), C_NULL)
    types = something(_schema_frame(schema, "schema"), C_NULL)
    new_names = new_columns === nothing || isempty(new_columns) ? _NO_NAMES : _names(new_columns)
    rows_to_infer = Nullable(_rows_to_infer(infer_schema ? infer_schema_length : 0))
    null_value === nothing || null_values === nothing ||
        throw(ArgumentError("`null_value` is another name for `null_values`: give only one of them"))
    null_for_all, nulls... = _null_values(something(null_value, Some(null_values)))
    utf8 = _encoding(encoding)
    utf8 isa Symbol || throw(ArgumentError("a scan can only read files in UTF-8: use `read_csv` for other encodings"))
    scan_as_before(cloud_options) = polars_lazy_frame_scan_csv_with_format(
        _sources(data)..., Nullable(n_rows), _str(row_index_name)..., row_index_offset, has_header,
        _csv_byte(separator, :separator), Nullable(_csv_byte(quote_char, :quote_char)),
        _str(comment_prefix)..., skip_rows, skip_rows_after_header, _str(null_for_all)..., empty_string_is_null,
        truncate_ragged_lines, try_parse_dates, rows_to_infer, ignore_errors, low_memory,
        false, true, glob, _str(include_file_paths)..., _inserts_missing(missing_columns), overrides, new_names..., utf8,
        skip_lines, _csv_byte(eol_char, :eol_char), decimal_comma, raise_if_empty, nulls..., types, cloud_options,
    )
    out = _with_cloud_options(storage_options) do cloud_options
        # libpolars 0.18 has this function only. Remove it once 0.19 is released.
        infer_schema_files == 10 && !by_position && !ignore_extra && return scan_as_before(cloud_options)
        polars_lazy_frame_scan_csv_with_schema(
            _sources(data)..., Nullable(n_rows), _str(row_index_name)..., row_index_offset, has_header,
            _csv_byte(separator, :separator), Nullable(_csv_byte(quote_char, :quote_char)),
            _str(comment_prefix)..., skip_rows, skip_lines, skip_rows_after_header, _csv_byte(eol_char, :eol_char), decimal_comma,
            _str(null_for_all)..., nulls..., empty_string_is_null, truncate_ragged_lines, try_parse_dates, rows_to_infer,
            something(infer_schema_files, typemax(Int)), ignore_errors, low_memory, glob, _str(include_file_paths)...,
            types, overrides, by_position, new_names..., utf8, raise_if_empty, ignore_extra, _inserts_missing(missing_columns), cloud_options,
        )
    end
    return LazyFrame(out)
end

# polars 0.55 reserves memory for as many rows as this, and ends the process if it can't have it.
_rows_to_infer(n) = n !== nothing && n > 10_000_000 ? nothing : n

"""
    read_csv(source; columns=nothing, kwargs...)::DataFrame

Reads a dataframe stored in a CSV file. `source` is a path, a list of paths, a `Vector{UInt8}` with the contents of a
file, or an `IO` to read them from. `columns` are those to read, by name or, counting from 0, by position. They come in
the order of `columns`, after that of `row_index_name`. Accepts the same keyword options as [`scan_csv`](@ref).

`encoding` can also be `"ascii"`, `"latin1"` (`"iso-8859-1"`), `"windows-1252"` (`"cp1252"`), `"iso-8859-15"`, `"utf-16"`,
`"utf-16-le"` or `"utf-16-be"`. A single file is then converted to UTF-8 in memory before it is read. For any other
encoding, use StringEncodings.jl: `read_csv(StringDecoder(open(path), "SHIFT_JIS"))`.
"""
function read_csv(
        source; columns = nothing, row_index_name::Union{Nothing, AbstractString} = nothing,
        encoding::Union{Symbol, AbstractString} = :utf8, options...
    )
    if !(_encoding(encoding) isa Symbol)
        source, encoding = _decoded(source, encoding), :utf8
    end
    columns isa Union{AbstractVector, Tuple} && isempty(columns) && (columns = nothing) # all of them, as in Python
    lf = scan_csv(source; row_index_name, encoding, options...)
    return collect(columns === nothing ? lf : _only_columns(lf, _after_index(columns, row_index_name)))
end

"""
    write_csv(io::IO, df::DataFrame;
              include_header::Bool=true,
              include_bom::Bool=false,
              separator::Char=',',
              quote_char::Char='"',
              null_value::Union{Nothing,AbstractString}=nothing,
              line_terminator::Union{Nothing,AbstractString}=nothing,
              quote_style::Symbol=:necessary,
              date_format::Union{Nothing,AbstractString}=nothing,
              time_format::Union{Nothing,AbstractString}=nothing,
              datetime_format::Union{Nothing,AbstractString}=nothing,
              float_precision::Union{Nothing,Integer}=nothing,
              float_scientific::Union{Nothing,Bool}=nothing,
              decimal_comma::Bool=false,
              compression::Symbol=:uncompressed,
              compression_level::Union{Nothing,Integer}=nothing)
    write_csv(path::AbstractString, df::DataFrame; kwargs...)

Writes a dataframe to a CSV file, or to an `IO`. The frame can also come first, as in `write_csv(df, path)`.

- `include_header`/`include_bom`: whether to write a header row / UTF-8 byte-order mark.
- `separator`/`quote_char`: field separator and quote character.
- `null_value`: string written for null values (default empty string).
- `line_terminator`: string appended after every row (default `"\\n"`).
- `quote_style`: when to quote fields — one of `:necessary` (default), `:always`, `:non_numeric`,
  `:never`.
- `date_format`/`time_format`/`datetime_format`: `chrono`-style format strings for those dtypes
  (default: `chrono`'s own default formatting).
- `float_precision`: number of digits after the decimal point for floats.
- `float_scientific`: whether to always (`true`) or never (`false`) write floats in scientific notation, as in `1.5e0`.
  Without it, only very large and very small ones are.
- `decimal_comma`: use a comma as the decimal separator instead of a period.
- `compression`: one of `:uncompressed` (default), `:gzip`, `:zstd`. `compression_level` tunes the
  chosen algorithm (gzip/zstd only).

The `path::AbstractString` method is the same as [`sink_csv`](@ref), and has all of its keywords (including
`storage_options` and `mkdir`). The path can also be one in cloud storage, like `"s3://bucket/out.csv"`.
"""
function write_csv(
        io::IO, df::DataFrame;
        include_header::Bool = true,
        include_bom::Bool = false,
        separator::CharLike = ',',
        quote_char::CharLike = '"',
        null_value::Union{Nothing, AbstractString} = nothing,
        line_terminator::Union{Nothing, AbstractString} = nothing,
        quote_style::OptionName = :necessary,
        date_format::Union{Nothing, AbstractString} = nothing,
        time_format::Union{Nothing, AbstractString} = nothing,
        datetime_format::Union{Nothing, AbstractString} = nothing,
        float_precision::Union{Nothing, Integer} = nothing,
        float_scientific::Union{Nothing, Bool} = nothing,
        decimal_comma::Bool = false,
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing
    )
    if float_scientific !== nothing || Symbol(compression) !== :uncompressed || compression_level !== nothing
        return _sink_to_io(
            sink_csv, io, df; include_header, include_bom, separator, quote_char, null_value, line_terminator, quote_style,
            date_format, time_format, datetime_format, float_precision, float_scientific, decimal_comma, compression,
            compression_level
        )
    end
    return _write_through(io) do user, callback
        polars_dataframe_write_csv(
            df, user, callback, include_header, include_bom, _csv_byte(separator, :separator),
            _csv_byte(quote_char, :quote_char), _str(null_value)..., _str(line_terminator)..., quote_style,
            _str(date_format)..., _str(time_format)..., _str(datetime_format)..., Nullable(float_precision),
            decimal_comma
        )
    end
end
write_csv(path::AbstractString, df::DataFrame; kwargs...) = _write_file(write_csv, sink_csv, path, df; kwargs...)
write_csv(df::DataFrame, target::Union{IO, AbstractString}; options...) = write_csv(target, df; options...) # as in Python

"""
    sink_csv(lf::LazyFrame, path::AbstractString; kwargs..., check_extension::Bool=true, mkdir::Bool=false,
             maintain_order::Bool=true, storage_options=nothing, optimizations=nothing)
    sink_csv(df::DataFrame, path::AbstractString; kwargs...)

Executes the query and writes the result directly to a CSV file via the streaming engine, without
materializing the full result in memory.

Accepts the same keywords as [`write_csv`](@ref) to an `IO`, plus:
- `check_extension`: whether it is an error if the extension of `path` isn't the one of its compression, which is `.gz` or `.zst`
  (default `true`).
- `mkdir`: create missing parent directories (default `false`).
- `maintain_order`: preserve row order through the streaming pipeline (default `true`).
- `storage_options`: a `Dict` of cloud object-store configuration keys/values (e.g.
  `"aws_access_key_id"`, `"aws_endpoint_url"`, `"aws_region"`) for accessing cloud paths
  (`s3://`, `gs://`, `az://`, ...). Omitting it (`nothing`, the default) falls back to the
  provider's standard environment variables / config files (e.g. `~/.aws/credentials`).
- `optimizations`: a [`QueryOptFlags`](@ref) with the optimizations of the query.

Note: a file that already exists at `path` is replaced only once the query has succeeded, so it can
also be one that the query reads.
"""
sink_csv(df::DataFrame, path::AbstractString; kwargs...) = sink_csv(lazy(df), path; kwargs...)
function sink_csv(
        lf::LazyFrame, path::AbstractString;
        include_header::Bool = true,
        include_bom::Bool = false,
        separator::CharLike = ',',
        quote_char::CharLike = '"',
        null_value::Union{Nothing, AbstractString} = nothing,
        line_terminator::Union{Nothing, AbstractString} = nothing,
        quote_style::OptionName = :necessary,
        date_format::Union{Nothing, AbstractString} = nothing,
        time_format::Union{Nothing, AbstractString} = nothing,
        datetime_format::Union{Nothing, AbstractString} = nothing,
        float_precision::Union{Nothing, Integer} = nothing,
        float_scientific::Union{Nothing, Bool} = nothing,
        decimal_comma::Bool = false,
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        check_extension::Bool = true,
        mkdir::Bool = false,
        maintain_order::Bool = true,
        storage_options::StorageOptions = nothing,
        optimizations::Union{Nothing, QueryOptFlags} = nothing
    )
    check_extension && _check_extension(path, compression)
    return _sink_file(path, storage_options; float_scientific) do path, cloud_options
        polars_lazy_frame_sink_csv(
            _optimized(lf, optimizations), _str(path)..., include_header, include_bom, _csv_byte(separator, :separator),
            _csv_byte(quote_char, :quote_char), _str(null_value)..., _str(line_terminator)..., quote_style,
            _str(date_format)..., _str(time_format)..., _str(datetime_format)..., Nullable(float_precision),
            decimal_comma, compression, Nullable(compression_level), mkdir, maintain_order, cloud_options
        )
    end
end

"""
    sink_csv(lf::LazyFrame, target::PartitionByKey; kwargs...)
    sink_csv(df::DataFrame, target::PartitionByKey; kwargs...)

Executes the query and writes the result as a Hive-partitioned directory of CSV files (see
[`PartitionByKey`](@ref)), via the streaming engine.

Accepts the same keywords as the single-file [`sink_csv`](@ref) method, except `mkdir`: the directories are
always created.

Note: [`scan_csv`](@ref) has no `hive_partitioning`, so it reads the keys from the files, where they are with
the default `include_key = true`.
"""
sink_csv(df::DataFrame, target::PartitionByKey; kwargs...) = sink_csv(lazy(df), target; kwargs...)
function sink_csv(
        lf::LazyFrame, target::PartitionByKey;
        include_header::Bool = true,
        include_bom::Bool = false,
        separator::CharLike = ',',
        quote_char::CharLike = '"',
        null_value::Union{Nothing, AbstractString} = nothing,
        line_terminator::Union{Nothing, AbstractString} = nothing,
        quote_style::OptionName = :necessary,
        date_format::Union{Nothing, AbstractString} = nothing,
        time_format::Union{Nothing, AbstractString} = nothing,
        datetime_format::Union{Nothing, AbstractString} = nothing,
        float_precision::Union{Nothing, Integer} = nothing,
        float_scientific::Union{Nothing, Bool} = nothing,
        decimal_comma::Bool = false,
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        maintain_order::Bool = true,
        storage_options::StorageOptions = nothing,
        optimizations::Union{Nothing, QueryOptFlags} = nothing
    )
    return _sink_partitions(target, storage_options; float_scientific) do partitions, cloud_options
        polars_lazy_frame_sink_csv_partitioned(
            _optimized(lf, optimizations), partitions..., include_header, include_bom, _csv_byte(separator, :separator),
            _csv_byte(quote_char, :quote_char), _str(null_value)..., _str(line_terminator)..., quote_style,
            _str(date_format)..., _str(time_format)..., _str(datetime_format)..., Nullable(float_precision),
            decimal_comma, compression, Nullable(compression_level), maintain_order, cloud_options
        )
    end
end
