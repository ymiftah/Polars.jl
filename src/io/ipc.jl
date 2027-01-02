"""
    scan_ipc(source;
             n_rows::Union{Nothing,Integer}=nothing,
             row_index_name::Union{Nothing,AbstractString}=nothing,
             row_index_offset::Integer=0,
             rechunk::Bool=false,
             cache::Bool=true,
             glob::Bool=true,
             include_file_paths::Union{Nothing,AbstractString}=nothing,
             hive_partitioning::Union{Nothing,Bool}=nothing,
             hive_schema::Union{Nothing,AbstractDict,AbstractVector{<:Pair}}=nothing,
             try_parse_hive_dates::Bool=true,
             allow_missing_columns::Bool=false,
             storage_options::Union{Nothing,AbstractDict{<:AbstractString,<:AbstractString}}=nothing)::LazyFrame

Lazily scans an Arrow IPC (Feather) file, glob pattern, or directory of (optionally
Hive-partitioned) IPC files, without reading it into memory.
`source` is a path, a list of paths, or the contents of one file: a `Vector{UInt8}`, or an `IO`, which is
read to its end right away. The files of a list are read one after the other into the same frame.

- `n_rows`: only scan the first `n_rows` rows.
- `row_index_name`/`row_index_offset`: if `row_index_name` is given, adds a row-index column with
  that name, starting at `row_index_offset`.
- `rechunk`: rechunk each file's columns into contiguous memory after reading.
- `cache`: cache the result of the scan (only relevant if reused within the same plan).
- `glob`: expand `path` as a glob pattern.
- `include_file_paths`: if given, adds a column with this name containing each row's source path.
- `hive_partitioning`: force Hive-style partition-column detection on (`true`) or off (`false`);
  `nothing` (default) auto-detects.
- `hive_schema`: the names and types of the partition columns, as `["year" => Int32]` or a `Dict`, with all of
  them. By default, the types are inferred, so that `"001"` becomes `1`.
- `try_parse_hive_dates`: whether to try parsing the values of the partition columns as dates and times.
- `allow_missing_columns`: allow columns present in some files but not others (filled with nulls).
- `storage_options`: a `Dict` of cloud object-store configuration keys/values (e.g.
  `"aws_access_key_id"`, `"aws_endpoint_url"`, `"aws_region"`) for accessing cloud paths
  (`s3://`, `gs://`, `az://`, ...). Omitting it (`nothing`, the default) falls back to the
  provider's standard environment variables / config files (e.g. `~/.aws/credentials`).
"""
function scan_ipc(
        source;
        n_rows::Union{Nothing, Integer} = nothing,
        row_index_name::Union{Nothing, AbstractString} = nothing,
        row_index_offset::Integer = 0,
        rechunk::Bool = false,
        cache::Bool = true,
        glob::Bool = true,
        include_file_paths::Union{Nothing, AbstractString} = nothing,
        hive_partitioning::Union{Nothing, Bool} = nothing,
        hive_schema::SchemaOption = nothing, try_parse_hive_dates::Bool = true,
        allow_missing_columns::Bool = false,
        storage_options::StorageOptions = nothing
    )
    # The last one is `allow_extra_columns`, which polars 0.55 ignores for IPC files.
    options = (
        Nullable(n_rows), _str(row_index_name)..., row_index_offset, rechunk, cache, glob,
        _str(include_file_paths)..., Nullable(hive_partitioning), allow_missing_columns, false,
    )
    _check_source(source, storage_options)
    out = _with_cloud_options(storage_options) do cloud_options
        polars_lazy_frame_scan_ipc_sources(_sources(source)..., options..., cloud_options)
    end
    return _set_hive_types(LazyFrame(out), hive_schema, try_parse_hive_dates)
end

"""
    read_ipc(source; columns=nothing, kwargs...)::DataFrame

Reads a dataframe stored in an Arrow IPC (Feather) file. `source` is a path, a list of paths, a
`Vector{UInt8}` with the contents of a file, or an `IO` to read them from. `columns` are those to read, by name or,
counting from 0, by position. That of `row_index_name` comes before them. Accepts the same keyword options as
[`scan_ipc`](@ref), but `rechunk` is `true` by default.
"""
function read_ipc(source; columns = nothing, row_index_name::Union{Nothing, AbstractString} = nothing, rechunk::Bool = true, kwargs...)
    lf = scan_ipc(source; row_index_name, rechunk, kwargs...)
    return collect(columns === nothing ? lf : _only_columns(lf, _after_index(columns, row_index_name)))
end

"""
    read_ipc_schema(source)::Tables.Schema

The names and types of the columns of an Arrow IPC (Feather) file, without reading its data. `source` is that of
[`scan_ipc`](@ref).
"""
read_ipc_schema(source) = collect_schema(scan_ipc(source))

"""
    write_ipc(io::IO, df::DataFrame;
              compression::Symbol=:uncompressed,
              compression_level::Union{Nothing,Integer}=nothing,
              record_batch_size::Union{Nothing,Integer}=nothing)
    write_ipc(path::AbstractString, df::DataFrame; kwargs...)

Writes a dataframe to an Arrow IPC (Feather) file, or to an `IO`. The frame can also come first, as in `write_ipc(df, path)`.

- `compression`: one of `:uncompressed` (default), `:lz4`, `:zstd`. `compression_level` tunes zstd
  (ignored/rejected for the others).
- `record_batch_size`: number of rows per record batch (default: polars' own default).

The `path::AbstractString` method is the same as [`sink_ipc`](@ref), and has all of its keywords. The path can also be one
in cloud storage, like `"s3://bucket/out.arrow"`.
"""
function write_ipc(
        io::IO, df::DataFrame;
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        record_batch_size::Union{Nothing, Integer} = nothing
    )
    # polars 0.55: only its sink splits a frame into record batches.
    record_batch_size === nothing || return mktempdir() do dir
        path = joinpath(dir, "f")
        sink_ipc(df, path; compression, compression_level, record_batch_size)
        open(file -> write(io, file), path)
        return nothing
    end
    return _write_through(io) do user, callback
        polars_dataframe_write_ipc(df, user, callback, compression, Nullable(compression_level), C_NULL)
    end
end
# Unlike the writer, the sink makes record batches of a good size out of the chunks of `df`.
write_ipc(path::AbstractString, df::DataFrame; kwargs...) = _write_file(write_ipc, sink_ipc, path, df; kwargs...)
write_ipc(df::DataFrame, target::Union{IO, AbstractString}; options...) = write_ipc(target, df; options...) # as in Python

"""
    sink_ipc(lf::LazyFrame, path::AbstractString; kwargs...)
    sink_ipc(df::DataFrame, path::AbstractString; kwargs...)

Executes the query and writes the result directly to an Arrow IPC (Feather) file via the streaming
engine, without materializing the full result in memory.

Accepts the same `compression`/`compression_level`/`record_batch_size` keywords as
[`write_ipc`](@ref), plus:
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
sink_ipc(df::DataFrame, path::AbstractString; kwargs...) = sink_ipc(lazy(df), path; kwargs...)
function sink_ipc(
        lf::LazyFrame, path::AbstractString;
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        record_batch_size::Union{Nothing, Integer} = nothing,
        mkdir::Bool = false,
        maintain_order::Bool = true,
        storage_options::StorageOptions = nothing,
        optimizations::Union{Nothing, QueryOptFlags} = nothing
    )
    return _sink_file(path, storage_options) do path, cloud_options
        polars_lazy_frame_sink_ipc(
            _optimized(lf, optimizations), _str(path)..., compression, Nullable(compression_level), Nullable(record_batch_size), mkdir,
            maintain_order, cloud_options
        )
    end
end

"""
    sink_ipc(lf::LazyFrame, target::PartitionByKey; kwargs...)
    sink_ipc(df::DataFrame, target::PartitionByKey; kwargs...)

Executes the query and writes the result as a Hive-partitioned directory of Arrow IPC files (see
[`PartitionByKey`](@ref)), via the streaming engine.

Accepts the same keywords as the single-file [`sink_ipc`](@ref) method, except `mkdir`: the directories are
always created.
"""
sink_ipc(df::DataFrame, target::PartitionByKey; kwargs...) = sink_ipc(lazy(df), target; kwargs...)
function sink_ipc(
        lf::LazyFrame, target::PartitionByKey;
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        record_batch_size::Union{Nothing, Integer} = nothing,
        maintain_order::Bool = true,
        storage_options::StorageOptions = nothing,
        optimizations::Union{Nothing, QueryOptFlags} = nothing
    )
    return _sink_partitions(target, storage_options) do partitions, cloud_options
        polars_lazy_frame_sink_ipc_partitioned(
            _optimized(lf, optimizations), partitions..., compression, Nullable(compression_level), Nullable(record_batch_size),
            maintain_order, cloud_options
        )
    end
end

"""
    read_ipc_stream(source; columns=nothing, n_rows::Union{Nothing,Integer}=nothing,
                    row_index_name::Union{Nothing,AbstractString}=nothing, row_index_offset::Integer=0,
                    rechunk::Bool=true)::DataFrame

Read into a DataFrame from Arrow IPC record batch stream. See "Streaming format" on https://arrow.apache.org/docs/python/ipc.html.
`source` is the path of a file, or its contents: a `Vector{UInt8}`, or an `IO`, which is read to its end.

- `columns`: those to read, by name or, counting from 0, by position.
- `n_rows`: stop reading after this number of rows.
- `row_index_name`/`row_index_offset`: if `row_index_name` is given, a column with that name and the number of each row comes
  first, starting at `row_index_offset`.
- `rechunk`: whether to make all data contiguous.

See also [`read_ipc`](@ref) for the format of files, and [`write_ipc_stream`](@ref).
"""
function read_ipc_stream(
        source; columns = nothing, n_rows::Union{Nothing, Integer} = nothing,
        row_index_name::Union{Nothing, AbstractString} = nothing, row_index_offset::Integer = 0, rechunk::Bool = true
    )
    _check_source(source, nothing; several = false)
    source isa AbstractString && _check_local(_path(source), "read_ipc_stream", " only")
    data = source isa InMemory ? _bytes(source) : read(_path(source))
    columns = columns isa Union{ColId, Integer} ? [columns] : columns
    # Rust takes names only, and it can leave out the other columns while it reads.
    names = columns !== nothing && !isempty(columns) && all(column -> column isa ColId, columns) ? String.(columns) : nothing
    df = DataFrame(
        API.polars_dataframe_read_ipc_stream(
            data, length(data), (names === nothing ? (C_NULL, C_NULL, 0) : _names(names))..., Nullable(n_rows),
            _str(row_index_name)..., row_index_offset, rechunk
        )
    )
    names === nothing && columns !== nothing || return df
    return collect(_only_columns(lazy(df), _after_index(columns, row_index_name)))
end

"""
    write_ipc_stream(io::IO, df::DataFrame; compression::Symbol=:uncompressed, compression_level::Union{Nothing,Integer}=nothing)
    write_ipc_stream(path::AbstractString, df::DataFrame; kwargs...)

Write to Arrow IPC record batch stream, in a file or an `IO`. See "Streaming format" on
https://arrow.apache.org/docs/python/ipc.html. The frame can also come first, as in `write_ipc_stream(df, path)`.

- `compression`: one of `:uncompressed` (default), `:lz4`, `:zstd`. `compression_level` tunes zstd
  (ignored/rejected for the others).

See also [`write_ipc`](@ref) for the format of files, and [`read_ipc_stream`](@ref).
"""
function write_ipc_stream(
        io::IO, df::DataFrame; compression::OptionName = :uncompressed, compression_level::Union{Nothing, Integer} = nothing
    )
    return _write_through(io) do user, callback
        API.polars_dataframe_write_ipc_stream(df, user, callback, compression, Nullable(compression_level))
    end
end
function write_ipc_stream(path::AbstractString, df::DataFrame; options...)
    _check_local(path, "write_ipc_stream", " only")
    return _overwriting(path -> open(io -> write_ipc_stream(io, df; options...), path, "w"), path)
end
write_ipc_stream(df::DataFrame, target::Union{IO, AbstractString}; options...) = write_ipc_stream(target, df; options...) # as in Python

export read_ipc_schema, read_ipc_stream, write_ipc_stream
