"""
    read_json(source;
              infer_schema_length::Union{Nothing,Integer}=100,
              schema=nothing,
              schema_overrides=nothing)::DataFrame

Reads a JSON file containing a single top-level array of objects into a `DataFrame`. `source` is a path,
a `Vector{UInt8}` with the contents of a file, or an `IO` to read them from. Unlike
[`read_parquet`](@ref)/[`read_csv`](@ref)/[`read_ipc`](@ref), this has no lazy `scan_json`
counterpart -- plain JSON has no polars streaming reader upstream either, since the whole array
must be parsed before its shape is known. For a streamable, one-object-per-line format, see
[`read_ndjson`](@ref)/[`scan_ndjson`](@ref).

- `infer_schema_length`: the number of objects at the start of the array that the schema is inferred
  from (`nothing` takes all of them, which is slow).
- `schema`: the names and types of all columns, in their order, as in
  `["id" => Int64, "name" => String]`. Nothing is inferred then, and a field that isn't among them is
  left out.
- `schema_overrides`: the types of some columns, as in `Dict("id" => String)`, which overwrite the
  inferred ones.
"""
function read_json(
        source;
        infer_schema_length::Union{Nothing, Integer} = 100,
        schema::Union{Nothing, AbstractDict, AbstractVector{<:Pair}} = nothing,
        schema_overrides::Union{Nothing, AbstractDict, AbstractVector{<:Pair}} = nothing
    )
    schema = _schema_frame(schema, "schema")
    overrides = _schema_frame(schema_overrides, "schema_overrides")
    _check_source(source, nothing; several = false)
    source isa AbstractString && isdir(_path(source)) &&
        throw(ArgumentError("read_json reads a single file, and `$source` is a directory"))
    # The function of older libraries serves what it can.
    source isa InMemory || infer_schema_length != 100 || schema !== nothing || overrides !== nothing ||
        return DataFrame(polars_dataframe_read_json(_str(_path(source))...))
    out = polars_dataframe_read_json_with_options(
        _source(source)..., Nullable(infer_schema_length), something(schema, C_NULL), something(overrides, C_NULL)
    )
    return DataFrame(out)
end

"""
    scan_ndjson(source;
                n_rows::Union{Nothing,Integer}=nothing,
                row_index_name::Union{Nothing,AbstractString}=nothing,
                row_index_offset::Integer=0,
                infer_schema_length::Union{Nothing,Integer}=100,
                ignore_errors::Bool=false,
                low_memory::Bool=false,
                rechunk::Bool=false,
                include_file_paths::Union{Nothing,AbstractString}=nothing,
                schema=nothing,
                schema_overrides=nothing,
                storage_options::Union{Nothing,AbstractDict{<:AbstractString,<:AbstractString}}=nothing)::LazyFrame

Lazily scans a newline-delimited JSON (NDJSON/JSON Lines) file, glob pattern, or directory, without
reading it into memory. `source` is a path, a list of paths, or the contents of one file: a
`Vector{UInt8}`, or an `IO`, which is read to its end right away. The files of a list are read one after the
other into the same frame.

- `n_rows`: only scan the first `n_rows` rows.
- `row_index_name`/`row_index_offset`: if `row_index_name` is given, adds a row-index column with
  that name, starting at `row_index_offset`.
- `infer_schema_length`: number of leading rows scanned to infer the schema (`nothing` scans the
  whole file, which is slow).
- `ignore_errors`: turn a per-row schema mismatch into `null` instead of raising.
- `low_memory`: reduce memory usage at the expense of performance.
- `rechunk`: rechunk each file's columns into contiguous memory after reading.
- `include_file_paths`: if given, adds a column with this name containing each row's source path.
- `schema`: the names and types of all columns, in their order, as in
  `["id" => Int64, "name" => String]`. Nothing is inferred then, and a field that isn't among them is
  left out.
- `schema_overrides`: the types of some columns, as in `Dict("id" => String)`, which overwrite the
  inferred ones.
- `storage_options`: a `Dict` of cloud object-store configuration keys/values (e.g.
  `"aws_access_key_id"`, `"aws_endpoint_url"`, `"aws_region"`) for accessing cloud paths
  (`s3://`, `gs://`, `az://`, ...). Omitting it (`nothing`, the default) falls back to the
  provider's standard environment variables / config files (e.g. `~/.aws/credentials`).
"""
function scan_ndjson(
        source;
        n_rows::Union{Nothing, Integer} = nothing,
        row_index_name::Union{Nothing, AbstractString} = nothing,
        row_index_offset::Integer = 0,
        infer_schema_length::Union{Nothing, Integer} = 100,
        ignore_errors::Bool = false,
        low_memory::Bool = false,
        rechunk::Bool = false,
        include_file_paths::Union{Nothing, AbstractString} = nothing,
        schema::Union{Nothing, AbstractDict, AbstractVector{<:Pair}} = nothing,
        schema_overrides::Union{Nothing, AbstractDict, AbstractVector{<:Pair}} = nothing,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    schema = _schema_frame(schema, "schema")
    overrides = _schema_frame(schema_overrides, "schema_overrides")
    _check_source(source, storage_options)
    out = _with_cloud_options(storage_options) do cloud_options
        options = (
            Nullable(n_rows), _str(row_index_name)..., row_index_offset, Nullable(infer_schema_length),
            ignore_errors, low_memory, rechunk, _str(include_file_paths)...,
        )
        # The function of older libraries serves what it can.
        if !(source isa AbstractString) || schema !== nothing || overrides !== nothing
            polars_lazy_frame_scan_ndjson_with_options(
                _sources(source)..., options..., something(schema, C_NULL), something(overrides, C_NULL),
                cloud_options
            )
        else
            polars_lazy_frame_scan_ndjson(_str(_path(source))..., options..., cloud_options)
        end
    end
    return LazyFrame(out)
end

"""
    read_ndjson(source; kwargs...)::DataFrame

Reads a newline-delimited JSON (NDJSON/JSON Lines) file into a `DataFrame`. `source` is a path, a
list of paths, a `Vector{UInt8}` with the contents of a file, or an `IO` to read them from. Accepts the same
keyword options as [`scan_ndjson`](@ref).
"""
read_ndjson(source; kwargs...) = collect(scan_ndjson(source; kwargs...))

"""
    write_json(io::IO, df::DataFrame)
    write_json(path::String, df::DataFrame)

Writes `df` as a single top-level JSON array of objects. The frame can also come first, as in `write_json(df, path)`.

For the `path::String` method, a path containing `"://"` (e.g. `"s3://bucket/out.json"`) is
rejected with an error -- there is no cloud-sink counterpart for plain JSON (matching upstream:
only NDJSON has a streaming sink, see [`sink_ndjson`](@ref)).
"""
function write_json(io::IO, df::DataFrame)
    return _write_through((user, callback) -> polars_dataframe_write_json(df, user, callback), io)
end
function write_json(p::String, df::DataFrame)
    occursin("://", p) && error("write_json writes local files only; there is no cloud sink for plain JSON")
    return _overwriting(p -> open(io -> write_json(io, df), p, "w"), p)
end
write_json(df::DataFrame, target::Union{IO, AbstractString}; options...) = write_json(target, df; options...) # as in Python

"""
    write_ndjson(io::IO, df::DataFrame)
    write_ndjson(path::String, df::DataFrame)

Writes `df` as newline-delimited JSON (NDJSON/JSON Lines). The frame can also come first, as in `write_ndjson(df, path)`.

For the `path::String` method, a path containing `"://"` (e.g. `"s3://bucket/out.jsonl"`) is
rejected with an error pointing at [`sink_ndjson`](@ref) instead of silently writing a local file.
"""
function write_ndjson(io::IO, df::DataFrame)
    return _write_through((user, callback) -> polars_dataframe_write_ndjson(df, user, callback), io)
end
function write_ndjson(p::String, df::DataFrame)
    occursin("://", p) && error("write_ndjson writes local files; use sink_ndjson for cloud URIs")
    return _overwriting(p -> open(io -> write_ndjson(io, df), p, "w"), p)
end
write_ndjson(df::DataFrame, target::Union{IO, AbstractString}; options...) = write_ndjson(target, df; options...) # as in Python

"""
    sink_ndjson(lf::LazyFrame, path::String; kwargs...)
    sink_ndjson(df::DataFrame, path::String; kwargs...)

Executes the query and writes the result directly to a newline-delimited JSON (NDJSON) file via
the streaming engine, without materializing the full result in memory.

- `mkdir`: create missing parent directories (default `false`).
- `maintain_order`: preserve row order through the streaming pipeline (default `true`).
- `storage_options`: a `Dict` of cloud object-store configuration keys/values (e.g.
  `"aws_access_key_id"`, `"aws_endpoint_url"`, `"aws_region"`) for accessing cloud paths
  (`s3://`, `gs://`, `az://`, ...). Omitting it (`nothing`, the default) falls back to the
  provider's standard environment variables / config files (e.g. `~/.aws/credentials`).

Note: a file that already exists at `path` is replaced only once the query has succeeded, so it can
also be one that the query reads.
"""
sink_ndjson(df::DataFrame, path::String; kwargs...) = sink_ndjson(lazy(df), path; kwargs...)
function sink_ndjson(
        lf::LazyFrame, path::String;
        mkdir::Bool = false,
        maintain_order::Bool = true,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    return _overwriting(path) do path
        out = _with_cloud_options(storage_options) do cloud_options
            polars_lazy_frame_sink_ndjson(lf, _str(path)..., mkdir, maintain_order, cloud_options)
        end
        collect(LazyFrame(out); engine = :streaming)
    end
end

"""
    sink_ndjson(lf::LazyFrame, target::PartitionByKey; kwargs...)
    sink_ndjson(df::DataFrame, target::PartitionByKey; kwargs...)

Executes the query and writes the result as a Hive-partitioned directory of NDJSON files (see
[`PartitionByKey`](@ref)), via the streaming engine.

Accepts the same keywords as the single-file [`sink_ndjson`](@ref) method, except `mkdir`: the directories
are always created.
"""
sink_ndjson(df::DataFrame, target::PartitionByKey; kwargs...) = sink_ndjson(lazy(df), target; kwargs...)
function sink_ndjson(
        lf::LazyFrame, target::PartitionByKey;
        maintain_order::Bool = true,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    return _sink_partitions(target, storage_options) do partitions, cloud_options
        polars_lazy_frame_sink_ndjson_partitioned(lf, partitions..., maintain_order, cloud_options)
    end
end
