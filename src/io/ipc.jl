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
        hive_schema::Union{Nothing, AbstractDict, AbstractVector{<:Pair}} = nothing, try_parse_hive_dates::Bool = true,
        allow_missing_columns::Bool = false,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    # No `allow_extra_columns` keyword: verified live that polars' IPC multi-scan source ignores
    # `extra_columns_policy` (it still raises with `ExtraColumnsPolicy::Ignore` set) in this
    # polars version, unlike `scan_parquet`'s identical plumbing, which works correctly -- an
    # upstream inconsistency between formats, not something fixable from `c-polars` without
    # patching vendored polars. The FFI parameter stays (always `false` here) so a future polars
    # upgrade that fixes this needs only a Julia-side change.
    options = (
        Nullable(n_rows), _str(row_index_name)..., row_index_offset, rechunk, cache, glob,
        _str(include_file_paths)..., Nullable(hive_partitioning), allow_missing_columns, false,
    )
    _check_source(source, storage_options)
    out = _with_cloud_options(storage_options) do cloud_options
        source isa AbstractString || return polars_lazy_frame_scan_ipc_sources(_sources(source)..., options..., cloud_options)
        polars_lazy_frame_scan_ipc(_str(_path(source))..., options..., cloud_options)
    end
    return _set_hive_types(LazyFrame(out), hive_schema, try_parse_hive_dates)
end

"""
    read_ipc(source; columns=nothing, kwargs...)::DataFrame

Reads a dataframe stored in an Arrow IPC (Feather) file. `source` is a path, a list of paths, a
`Vector{UInt8}` with the contents of a file, or an `IO` to read them from. `columns` are those to read, by name or,
counting from 0, by position. Accepts the same keyword options as [`scan_ipc`](@ref).
"""
read_ipc(source; columns = nothing, kwargs...) = collect(_only_columns(scan_ipc(source; kwargs...), columns))

"""
    write_ipc(io::IO, df::DataFrame;
              compression::Symbol=:uncompressed,
              compression_level::Union{Nothing,Integer}=nothing,
              record_batch_size::Union{Nothing,Integer}=nothing)
    write_ipc(path::String, df::DataFrame; kwargs...)

Writes a dataframe to an Arrow IPC (Feather) file, or to an `IO`. The frame can also come first, as in `write_ipc(df, path)`.

- `compression`: one of `:uncompressed` (default), `:lz4`, `:zstd`. `compression_level` tunes zstd
  (ignored/rejected for the others).
- `record_batch_size`: number of rows per record batch (default: polars' own default).

For the `path::String` method, a path containing `"://"` (e.g. `"s3://bucket/out.arrow"`) is
rejected with an error pointing at [`sink_ipc`](@ref) instead of silently writing a local file.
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
function write_ipc(
        p::String, df::DataFrame;
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        record_batch_size::Union{Nothing, Integer} = nothing
    )
    occursin("://", p) && error("write_ipc writes local files; use sink_ipc for cloud URIs")
    return _overwriting(p) do p
        # A pipe or a device. The sink would hang on a pipe.
        ispath(p) && return open(io -> write_ipc(io, df; compression, compression_level, record_batch_size), p, "w")
        # For the same SystemError as from the other writers, if there can't be a file. It is removed again
        # because the sink would write to another one first, to replace it.
        close(open(p, "w"))
        rm(p)
        # Unlike the writer, the sink makes record batches of a good size out of the chunks of `df`.
        sink_ipc(df, p; compression, compression_level, record_batch_size)
    end
end
write_ipc(df::DataFrame, target::Union{IO, AbstractString}; options...) = write_ipc(target, df; options...) # as in Python

"""
    sink_ipc(lf::LazyFrame, path::String; kwargs...)
    sink_ipc(df::DataFrame, path::String; kwargs...)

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

Note: a file that already exists at `path` is replaced only once the query has succeeded, so it can
also be one that the query reads.
"""
sink_ipc(df::DataFrame, path::String; kwargs...) = sink_ipc(lazy(df), path; kwargs...)
function sink_ipc(
        lf::LazyFrame, path::String;
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        record_batch_size::Union{Nothing, Integer} = nothing,
        mkdir::Bool = false,
        maintain_order::Bool = true,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    return _overwriting(path) do path
        out = _with_cloud_options(storage_options) do cloud_options
            polars_lazy_frame_sink_ipc(
                lf, _str(path)..., compression, Nullable(compression_level), Nullable(record_batch_size), mkdir,
                maintain_order, cloud_options
            )
        end
        collect(LazyFrame(out); engine = :streaming)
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
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    return _sink_partitions(target, storage_options) do partitions, cloud_options
        polars_lazy_frame_sink_ipc_partitioned(
            lf, partitions..., compression, Nullable(compression_level), Nullable(record_batch_size),
            maintain_order, cloud_options
        )
    end
end
