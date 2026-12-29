"""
    _csv_byte(c::Char, name::Symbol)::UInt8

The single byte polars' CSV reader and writers take for `separator`/`quote_char`. Only ASCII is
accepted: `UInt8(c)` would turn a character from U+0080 to U+00FF into its Latin-1 code (`'§'` into
`0xA7`), a byte that never appears on its own in UTF-8 text, so a scan would silently find no
separator and a write would produce invalid UTF-8.
"""
function _csv_byte(c::Char, name::Symbol)
    isascii(c) || throw(
        ArgumentError("$name must be a single-byte ASCII character, got $(repr(c))")
    )
    return UInt8(c)
end
_csv_byte(::Nothing, ::Symbol) = nothing

"""
    _schema_frame(schema, option)

An empty frame with the columns and types of `schema`, a mapping from names to Julia types. It is how
Rust learns the dtypes. `nothing` if there are none. `option` is what the caller calls `schema`.
"""
_schema_frame(::Nothing, option) = nothing
function _schema_frame(schema::Union{AbstractDict, AbstractVector{<:Pair}}, option)
    isempty(schema) && return nothing
    return DataFrame(
        Series[_schema_series(T, String(name); option = "$option[$(repr(name))]") for (name, T) in schema]
    )
end
# The CategoricalArrays extension adds a method, for a Categorical column.
_schema_series(T, name; option) = _empty_series(T, name; option)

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
             skip_rows_after_header::Integer=0,
             null_value::Union{Nothing,AbstractString}=nothing,
             missing_is_null::Bool=true,
             truncate_ragged_lines::Bool=false,
             try_parse_dates::Bool=false,
             infer_schema_length::Union{Nothing,Integer}=100,
             ignore_errors::Bool=false,
             low_memory::Bool=false,
             rechunk::Bool=false,
             cache::Bool=true,
             glob::Bool=true,
             include_file_paths::Union{Nothing,AbstractString}=nothing,
             allow_missing_columns::Bool=false,
             schema_overrides::AbstractDict=Dict{String,Type}(),
             new_columns::Union{Nothing,AbstractVector}=nothing,
             encoding::Symbol=:utf8,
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
- `null_value`: a single string value (e.g. `"NA"`) to interpret as null across every column.
- `missing_is_null`: treat missing (short-row) fields as null.
- `truncate_ragged_lines`: truncate lines longer than the schema instead of erroring.
- `try_parse_dates`: attempt to parse date/datetime/time columns automatically.
- `infer_schema_length`: rows to sample for schema inference (`nothing` does a full scan).
- `schema_overrides`: the types of some columns, as in `Dict("id" => String, "price" => Float64)`,
  which overwrite the inferred ones. The other columns are still inferred. Without a header, the
  names are `"column_1"`, `"column_2"`, ... The type of a categorical column is the element type of a
  vector of CategoricalArrays.jl, `CategoricalValue{String, UInt32}`.
- `new_columns`: an explicit list of column names to use, for example for a file without a header. They
  replace the names of the header, if there is one. If the list is shorter than the width of the frame,
  the remaining columns keep their original names. `schema_overrides` refers to the new names.
- `encoding`: `:utf8` (default), or `:utf8_lossy`, where unknown bytes are replaced with `�`.
- `ignore_errors`: continue with the next batch when a parse error is encountered.
- `low_memory`: trade speed for lower peak memory use.
- `rechunk`: rechunk each file's columns into contiguous memory after reading.
- `cache`: cache the result of the scan (only relevant if reused within the same plan).
- `glob`: expand `path` as a glob pattern.
- `include_file_paths`: if given, adds a column with this name containing each row's source path.
- `allow_missing_columns`: allow columns present in some files but not others (filled with nulls).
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
        separator::Char = ',',
        quote_char::Union{Nothing, Char} = '"',
        comment_prefix::Union{Nothing, AbstractString} = nothing,
        skip_rows::Integer = 0,
        skip_rows_after_header::Integer = 0,
        null_value::Union{Nothing, AbstractString} = nothing,
        missing_is_null::Bool = true,
        truncate_ragged_lines::Bool = false,
        try_parse_dates::Bool = false,
        infer_schema_length::Union{Nothing, Integer} = 100,
        ignore_errors::Bool = false,
        low_memory::Bool = false,
        rechunk::Bool = false,
        cache::Bool = true,
        glob::Bool = true,
        include_file_paths::Union{Nothing, AbstractString} = nothing,
        allow_missing_columns::Bool = false,
        schema_overrides::AbstractDict = Dict{String, Type}(),
        new_columns::Union{Nothing, AbstractVector{<:ColId}} = nothing,
        encoding::Symbol = :utf8,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    overrides = _schema_frame(schema_overrides, "schema_overrides")
    new_columns = something(new_columns, String[])
    _check_source(source, storage_options)
    out = _with_cloud_options(storage_options) do cloud_options
        options = (
            Nullable(n_rows), _str(row_index_name)..., row_index_offset, has_header,
            _csv_byte(separator, :separator), Nullable(_csv_byte(quote_char, :quote_char)),
            _str(comment_prefix)..., skip_rows, skip_rows_after_header, _str(null_value)..., missing_is_null,
            truncate_ragged_lines, try_parse_dates, Nullable(infer_schema_length), ignore_errors, low_memory,
            rechunk, cache, glob, _str(include_file_paths)..., allow_missing_columns,
        )
        # The functions of older libraries serve what they can.
        if !(source isa AbstractString) || !isempty(new_columns) || encoding !== :utf8
            names = isempty(new_columns) ? (C_NULL, C_NULL, 0) : _names(new_columns)
            polars_lazy_frame_scan_csv_with_options(
                _sources(source)..., options..., something(overrides, C_NULL), names..., encoding, cloud_options
            )
        elseif overrides === nothing
            polars_lazy_frame_scan_csv(_str(_path(source))..., options..., cloud_options)
        else
            polars_lazy_frame_scan_csv_with_schema(_str(_path(source))..., options..., overrides, cloud_options)
        end
    end
    return LazyFrame(out)
end

"""
    read_csv(source; kwargs...)::DataFrame

Reads a dataframe stored in a CSV file. `source` is a path, a list of paths, a `Vector{UInt8}` with the contents of a
file, or an `IO` to read them from. Accepts the same keyword options as [`scan_csv`](@ref).
"""
read_csv(source; kwargs...) = collect(scan_csv(source; kwargs...))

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
              decimal_comma::Bool=false)
    write_csv(path::String, df::DataFrame; kwargs...)

Writes a dataframe to a CSV file provided as an `IO`.

- `include_header`/`include_bom`: whether to write a header row / UTF-8 byte-order mark.
- `separator`/`quote_char`: field separator and quote character.
- `null_value`: string written for null values (default empty string).
- `line_terminator`: string appended after every row (default `"\\n"`).
- `quote_style`: when to quote fields — one of `:necessary` (default), `:always`, `:non_numeric`,
  `:never`.
- `date_format`/`time_format`/`datetime_format`: `chrono`-style format strings for those dtypes
  (default: `chrono`'s own default formatting).
- `float_precision`: number of digits after the decimal point for floats.
- `decimal_comma`: use a comma as the decimal separator instead of a period.

For the `path::String` method, a path containing `"://"` (e.g. `"s3://bucket/out.csv"`) is
rejected with an error pointing at [`sink_csv`](@ref) instead of silently writing a local file.

!!! note
    Unlike [`write_parquet`](@ref), `write_csv` has no `compression` option -- only
    [`sink_csv`](@ref) supports writing compressed CSV.
"""
function write_csv(
        io::IO, df::DataFrame;
        include_header::Bool = true,
        include_bom::Bool = false,
        separator::Char = ',',
        quote_char::Char = '"',
        null_value::Union{Nothing, AbstractString} = nothing,
        line_terminator::Union{Nothing, AbstractString} = nothing,
        quote_style::Symbol = :necessary,
        date_format::Union{Nothing, AbstractString} = nothing,
        time_format::Union{Nothing, AbstractString} = nothing,
        datetime_format::Union{Nothing, AbstractString} = nothing,
        float_precision::Union{Nothing, Integer} = nothing,
        decimal_comma::Bool = false
    )
    return _write_through(io) do user, callback
        polars_dataframe_write_csv(
            df, user, callback, include_header, include_bom, _csv_byte(separator, :separator),
            _csv_byte(quote_char, :quote_char), _str(null_value)..., _str(line_terminator)..., quote_style,
            _str(date_format)..., _str(time_format)..., _str(datetime_format)..., Nullable(float_precision),
            decimal_comma
        )
    end
end
function write_csv(p::String, df::DataFrame; kwargs...)
    occursin("://", p) && error("write_csv writes local files; use sink_csv for cloud URIs")
    return _overwriting(p -> open(io -> write_csv(io, df; kwargs...), p, "w"), p)
end

"""
    sink_csv(lf::LazyFrame, path::String; kwargs..., compression::Symbol=:uncompressed,
             compression_level::Union{Nothing,Integer}=nothing, mkdir::Bool=false,
             maintain_order::Bool=true)
    sink_csv(df::DataFrame, path::String; kwargs...)

Executes the query and writes the result directly to a CSV file via the streaming engine, without
materializing the full result in memory.

Accepts the same formatting keywords as [`write_csv`](@ref), plus:
- `compression`: one of `:uncompressed` (default), `:gzip`, `:zstd`. `compression_level` tunes the
  chosen algorithm (gzip/zstd only).
- `mkdir`: create missing parent directories (default `false`).
- `maintain_order`: preserve row order through the streaming pipeline (default `true`).
- `storage_options`: a `Dict` of cloud object-store configuration keys/values (e.g.
  `"aws_access_key_id"`, `"aws_endpoint_url"`, `"aws_region"`) for accessing cloud paths
  (`s3://`, `gs://`, `az://`, ...). Omitting it (`nothing`, the default) falls back to the
  provider's standard environment variables / config files (e.g. `~/.aws/credentials`).

Note: a file that already exists at `path` is replaced only once the query has succeeded, so it can
also be one that the query reads.
"""
sink_csv(df::DataFrame, path::String; kwargs...) = sink_csv(lazy(df), path; kwargs...)
function sink_csv(
        lf::LazyFrame, path::String;
        include_header::Bool = true,
        include_bom::Bool = false,
        separator::Char = ',',
        quote_char::Char = '"',
        null_value::Union{Nothing, AbstractString} = nothing,
        line_terminator::Union{Nothing, AbstractString} = nothing,
        quote_style::Symbol = :necessary,
        date_format::Union{Nothing, AbstractString} = nothing,
        time_format::Union{Nothing, AbstractString} = nothing,
        datetime_format::Union{Nothing, AbstractString} = nothing,
        float_precision::Union{Nothing, Integer} = nothing,
        decimal_comma::Bool = false,
        compression::Symbol = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        mkdir::Bool = false,
        maintain_order::Bool = true,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    return _overwriting(path) do path
        out = _with_cloud_options(storage_options) do cloud_options
            polars_lazy_frame_sink_csv(
                lf, _str(path)..., include_header, include_bom, _csv_byte(separator, :separator),
                _csv_byte(quote_char, :quote_char), _str(null_value)..., _str(line_terminator)..., quote_style,
                _str(date_format)..., _str(time_format)..., _str(datetime_format)..., Nullable(float_precision),
                decimal_comma, compression, Nullable(compression_level), mkdir, maintain_order, cloud_options
            )
        end
        collect(LazyFrame(out); engine = :streaming)
    end
end
