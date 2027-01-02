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
             n_rows::Union{Nothing,Integer}=nothing,
             row_index_name::Union{Nothing,AbstractString}=nothing,
             row_index_offset::Integer=0,
             has_header::Bool=true,
             separator::Char=',',
             quote_char::Union{Nothing,Char}='"',
             comment_prefix::Union{Nothing,AbstractString}=nothing,
             skip_rows::Integer=0,
             skip_lines::Integer=0,
             skip_rows_after_header::Integer=0,
             null_values=nothing,
             null_value=nothing,
             missing_is_null::Bool=true,
             truncate_ragged_lines::Bool=false,
             decimal_comma::Bool=false,
             eol_char::Char='\n',
             try_parse_dates::Bool=false,
             infer_schema::Bool=true,
             infer_schema_length::Union{Nothing,Integer}=100,
             ignore_errors::Bool=false,
             low_memory::Bool=false,
             rechunk::Bool=false,
             cache::Bool=true,
             glob::Bool=true,
             include_file_paths::Union{Nothing,AbstractString}=nothing,
             schema::Union{Nothing,AbstractDict,AbstractVector{<:Pair}}=nothing,
             schema_overrides::Union{AbstractDict,AbstractVector{<:Pair}}=Dict{String,Type}(),
             allow_missing_columns::Bool=schema !== nothing && has_header,
             new_columns::Union{Nothing,AbstractVector}=nothing,
             encoding=:utf8,
             raise_if_empty::Bool=true,
             storage_options::Union{Nothing,AbstractDict{<:AbstractString,<:AbstractString}}=nothing)::LazyFrame

Lazily scans a CSV file, glob pattern, or directory of CSV files, without reading it into memory.
`source` is a path, a list of paths, or the contents of one file: a `Vector{UInt8}`, or an `IO`, which is
read to its end right away. The files of a list are read one after the other into the same frame.

- `n_rows`: only scan the first `n_rows` rows.
- `row_index_name`/`row_index_offset`: if `row_index_name` is given, adds a row-index column with
  that name, starting at `row_index_offset`.
- `has_header`: whether the file has a header row.
- `separator`/`quote_char`: field separator and quote character (`quote_char = nothing` disables
  quote parsing entirely).
- `comment_prefix`: lines starting with this prefix are ignored.
- `skip_rows`/`skip_rows_after_header`: skip this many rows before/after the header.
- `skip_lines`: start reading after this many lines. Unlike `skip_rows`, this doesn't look at quotes: a
  new line inside of a quoted field counts too. The header is parsed after them. Not together with
  `skip_rows`.
- `null_values`: what to interpret as null: a string (e.g. `"NA"`) or a vector of them for all columns, or
  one string for each of some columns, as in `Dict("price" => "-", "city" => "NA")`. `null_value` is
  another name for it.
- `missing_is_null`: treat missing (short-row) fields as null.
- `truncate_ragged_lines`: truncate lines longer than the schema instead of erroring.
- `decimal_comma`: parse floats using a comma as the decimal separator instead of a period. Then
  `separator` is another character, such as `';'`, or the numbers are in quotes.
- `eol_char`: the character at the end of a line. A file with `"\r\n"` can be read with the default.
- `try_parse_dates`: attempt to parse date/datetime/time columns automatically.
- `infer_schema`: if `false`, all columns are read as strings.
- `infer_schema_length`: rows to sample for schema inference (`nothing` does a full scan).
- `schema`: the names and types of all columns, in the order of the file, as in
  `["id" => Int64, "price" => Float64]`. Then nothing is inferred, and the names of the header are not used.
  That is why it can't be a `Dict`, which has no order.
  The last columns can be missing in the file, if it has a header: they are filled with nulls. Without a
  header, that needs `allow_missing_columns = true`, or `truncate_ragged_lines = true` if later lines have
  more fields than the first one.
- `schema_overrides`: the types of some columns, as in `Dict("id" => String, "price" => Float64)`,
  which overwrite the inferred ones. The other columns are still inferred. Without a header, the
  names are `"column_1"`, `"column_2"`, ... Without names, `[Int64, String]` is for the first columns. The type of a categorical column is the element type of a
  vector of CategoricalArrays.jl, `CategoricalValue{String, UInt32}`.
- `new_columns`: an explicit list of column names to use, for example for a file without a header. They
  replace the names of the header, if there is one. If the list is shorter than the width of the frame,
  the remaining columns keep their original names. `schema_overrides` refers to the new names.
- `encoding`: `:utf8` (default), or `:utf8_lossy`, where unknown bytes are replaced with `�`. [`read_csv`](@ref) reads
  other encodings too.
- `raise_if_empty`: whether a file without any data raises an error. If `false`, it gives a frame without
  columns.
- `ignore_errors`: continue with the next batch when a parse error is encountered.
- `low_memory`: trade speed for lower peak memory use.
- `rechunk`: rechunk each file's columns into contiguous memory after reading.
- `cache`: cache the result of the scan (only relevant if reused within the same plan).
- `glob`: expand `path` as a glob pattern.
- `include_file_paths`: if given, adds a column with this name containing each row's source path.
- `allow_missing_columns`: allow columns that are in `schema` or in the first file, but not in another file.
  They are filled with nulls. The default is `true` only if there is a `schema` and a header.
- `storage_options`: a `Dict` of cloud object-store configuration keys/values (e.g.
  `"aws_access_key_id"`, `"aws_endpoint_url"`, `"aws_region"`) for accessing cloud paths
  (`s3://`, `gs://`, `az://`, ...). Omitting it (`nothing`, the default) falls back to the
  provider's standard environment variables / config files (e.g. `~/.aws/credentials`).

!!! note
    Unlike [`scan_parquet`](@ref)/[`scan_ipc`](@ref), CSV scanning has no `hive_partitioning`
    option.
"""
function scan_csv(
        source;
        n_rows::Union{Nothing, Integer} = nothing,
        row_index_name::Union{Nothing, AbstractString} = nothing,
        row_index_offset::Integer = 0,
        has_header::Bool = true,
        separator::CharLike = ',',
        quote_char::Union{Nothing, CharLike} = '"',
        comment_prefix::Union{Nothing, AbstractString} = nothing,
        skip_rows::Integer = 0,
        skip_lines::Integer = 0,
        skip_rows_after_header::Integer = 0,
        null_value = nothing,
        null_values = nothing,
        missing_is_null::Bool = true,
        truncate_ragged_lines::Bool = false,
        decimal_comma::Bool = false,
        eol_char::CharLike = '\n',
        try_parse_dates::Bool = false,
        infer_schema::Bool = true,
        infer_schema_length::Union{Nothing, Integer} = 100,
        ignore_errors::Bool = false,
        low_memory::Bool = false,
        rechunk::Bool = false,
        cache::Bool = true,
        glob::Bool = true,
        include_file_paths::Union{Nothing, AbstractString} = nothing,
        schema::SchemaOption = nothing,
        schema_overrides::Union{AbstractDict, AbstractVector{<:Union{Pair, Type}}} = Dict{String, Type}(),
        allow_missing_columns::Bool = schema !== nothing && has_header,
        new_columns::Union{Nothing, AbstractVector{<:ColId}} = nothing,
        encoding::Union{Symbol, AbstractString} = :utf8,
        raise_if_empty::Bool = true,
        storage_options::StorageOptions = nothing
    )
    _check_source(source, storage_options)
    data = source isa IO ? read(source) : source
    if schema_overrides isa AbstractVector{<:Type}
        header = scan_csv(
            data; has_header, separator, quote_char, comment_prefix, skip_rows, skip_lines, eol_char, glob, new_columns,
            encoding, truncate_ragged_lines, raise_if_empty, storage_options, infer_schema = false,
        )
        schema_overrides = _by_name(schema_overrides, _column_names(header))
    end
    overrides = something(_schema_frame(schema_overrides, "schema_overrides"), C_NULL)
    schema isa Dict && length(schema) > 1 && throw(
        ArgumentError(
            "`schema` needs the columns in the order of the file, but a `Dict` has no order: " *
                "write `[\"a\" => Int64, \"b\" => String]`. For the types of some columns by name, use `schema_overrides`"
        )
    )
    types = something(_schema_frame(schema, "schema"), C_NULL)
    new_names = new_columns === nothing || isempty(new_columns) ? _NO_NAMES : _names(new_columns)
    rows_to_infer = Nullable(_rows_to_infer(infer_schema ? infer_schema_length : 0))
    null_value === nothing || null_values === nothing ||
        throw(ArgumentError("`null_value` is another name for `null_values`: give only one of them"))
    null_for_all, nulls... = _null_values(something(null_value, Some(null_values)))
    utf8 = _encoding(encoding)
    utf8 isa Symbol || throw(ArgumentError("a scan can only read files in UTF-8: use `read_csv` for other encodings"))
    out = _with_cloud_options(storage_options) do cloud_options
        polars_lazy_frame_scan_csv_with_format(
            _sources(data)..., Nullable(n_rows), _str(row_index_name)..., row_index_offset, has_header,
            _csv_byte(separator, :separator), Nullable(_csv_byte(quote_char, :quote_char)),
            _str(comment_prefix)..., skip_rows, skip_rows_after_header, _str(null_for_all)..., missing_is_null,
            truncate_ragged_lines, try_parse_dates, rows_to_infer, ignore_errors, low_memory,
            rechunk, cache, glob, _str(include_file_paths)..., allow_missing_columns, overrides, new_names..., utf8,
            skip_lines, _csv_byte(eol_char, :eol_char), decimal_comma, raise_if_empty, nulls..., types, cloud_options,
        )
    end
    return LazyFrame(out)
end

"""The types of the columns called `names`, of which those at the end can be left out."""
function _by_name(types::AbstractVector{<:Type}, names)
    isempty(names) && return Pair{String, Type}[] # an empty file
    length(types) <= length(names) ||
        throw(ArgumentError("`schema_overrides` has $(length(types)) types for $(length(names)) columns"))
    return [name => T for (name, T) in zip(names, types)]
end

# polars 0.55 reserves memory for as many rows as this, and ends the process if it can't have it.
_rows_to_infer(n) = n !== nothing && n > 10_000_000 ? nothing : n

"""
    read_csv(source; columns=nothing, kwargs...)::DataFrame

Reads a dataframe stored in a CSV file. `source` is a path, a list of paths, a `Vector{UInt8}` with the contents of a
file, or an `IO` to read them from. `columns` are those to read, by name or, counting from 0, by position. They come in
the order of the file, after that of `row_index_name`. Accepts the same keyword options as [`scan_csv`](@ref).

`columns` has the names in the file, and `new_columns` are those for the columns of the result, with that of
`row_index_name`. `schema_overrides` can have either, and without names it is for the `columns` as they are given.

`encoding` can also be `"ascii"`, `"latin1"` (`"iso-8859-1"`), `"windows-1252"` (`"cp1252"`), `"iso-8859-15"`, `"utf-16"`,
`"utf-16-le"` or `"utf-16-be"`. A single file is then converted to UTF-8 in memory before it is read. For any other
encoding, use StringEncodings.jl: `read_csv(StringDecoder(open(path), "SHIFT_JIS"))`.
"""
function read_csv(
        source; columns = nothing, row_index_name::Union{Nothing, AbstractString} = nothing,
        new_columns::Union{Nothing, AbstractVector{<:ColId}} = nothing, schema_overrides = nothing,
        encoding::Union{Symbol, AbstractString} = :utf8, kwargs...
    )
    if !(_encoding(encoding) isa Symbol)
        source, encoding = _decoded(source, encoding), :utf8
    end
    source isa IO && (source = read(source))
    columns === nothing || columns isa AbstractVector || (columns = [columns])
    columns !== nothing && isempty(columns) && (columns = nothing) # all of them, as in Python
    options = (; row_index_name, encoding, kwargs...)
    if schema_overrides !== nothing && !isempty(schema_overrides) && (new_columns !== nothing || schema_overrides isa AbstractVector{<:Type})
        header = scan_csv(source; options..., infer_schema = false)
        schema_overrides = _overrides_in_file(schema_overrides, header, columns, row_index_name, new_columns)
    end
    schema_overrides === nothing || (options = (; options..., schema_overrides))
    lf = scan_csv(source; options...)
    df = collect(columns === nothing ? lf : _in_order_of_file(lf, _after_index(columns, row_index_name)))
    return new_columns === nothing ? df : rename(df, _column_names(df), _renamed(_column_names(df), new_columns))
end

"""`names`, of which the first ones are `new_names` instead."""
function _renamed(names, new_names)
    length(new_names) <= length(names) ||
        throw(ArgumentError("`new_columns` has $(length(new_names)) names for $(length(names)) columns"))
    return [String.(new_names); names[(length(new_names) + 1):end]]
end

"""`overrides` by the names of the columns in the file, which `header` is a scan of, for the other options of `read_csv`."""
function _overrides_in_file(overrides, header::LazyFrame, columns, index, new_names)
    names = _column_names(header)
    in_file = index === nothing ? names : names[2:end]
    if overrides isa AbstractVector{<:Type}
        given = columns === nothing ? in_file : all(column -> column isa Integer, columns) ?
            [in_file[column < 0 ? end + 1 + column : column + 1] for column in columns] : _selected_names(header, columns)
        overrides = _by_name(overrides, given)
    end
    new_names === nothing && return overrides
    read = columns === nothing ? names : _column_names(_in_order_of_file(header, _after_index(columns, index)))
    old_names = Dict(zip(String.(new_names), read))
    return [get(old_names, String(name), String(name)) => T for (name, T) in overrides]
end

"""The columns to read, in the order of the file: that of `columns` doesn't matter, as in Python."""
function _in_order_of_file(lf::LazyFrame, columns)
    all(column -> column isa Union{Integer, ColId}, columns) && !isempty(columns) || return _only_columns(lf, columns)
    selectors = [column isa Integer ? Selectors.by_index(column) : Selectors._selector(column) for column in columns]
    return select(lf, Base.reduce(|, selectors))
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
    sink_csv(lf::LazyFrame, path::AbstractString; kwargs..., mkdir::Bool=false, maintain_order::Bool=true,
             storage_options=nothing, optimizations=nothing)
    sink_csv(df::DataFrame, path::AbstractString; kwargs...)

Executes the query and writes the result directly to a CSV file via the streaming engine, without
materializing the full result in memory.

Accepts the same keywords as [`write_csv`](@ref) to an `IO`, plus:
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
        mkdir::Bool = false,
        maintain_order::Bool = true,
        storage_options::StorageOptions = nothing,
        optimizations::Union{Nothing, QueryOptFlags} = nothing
    )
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
