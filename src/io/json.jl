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
        schema::SchemaOption = nothing,
        schema_overrides::SchemaOption = nothing
    )
    schema = _schema_frame(schema, "schema")
    overrides = _schema_frame(schema_overrides, "schema_overrides")
    _check_source(source, nothing; several = false)
    source isa AbstractString && isdir(_path(source)) &&
        throw(ArgumentError("read_json reads a single file, and `$source` is a directory"))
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
        include_file_paths::Union{Nothing, AbstractString} = nothing,
        schema::SchemaOption = nothing,
        schema_overrides::SchemaOption = nothing,
        storage_options::StorageOptions = nothing
    )
    schema = _schema_frame(schema, "schema")
    overrides = _schema_frame(schema_overrides, "schema_overrides")
    _check_source(source, storage_options)
    out = _with_cloud_options(storage_options) do cloud_options
        polars_lazy_frame_scan_ndjson_with_options(
            _sources(source)..., Nullable(n_rows), _str(row_index_name)..., row_index_offset, Nullable(infer_schema_length),
            ignore_errors, low_memory, false, _str(include_file_paths)..., something(schema, C_NULL),
            something(overrides, C_NULL), cloud_options
        )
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
    write_json(path::AbstractString, df::DataFrame)

Writes `df` as a single top-level JSON array of objects. The frame can also come first, as in `write_json(df, path)`.

For the `path::AbstractString` method, a path containing `"://"` (e.g. `"s3://bucket/out.json"`) is
rejected with an error -- there is no cloud-sink counterpart for plain JSON (matching upstream:
only NDJSON has a streaming sink, see [`sink_ndjson`](@ref)).
"""
function write_json(io::IO, df::DataFrame)
    return _write_through((user, callback) -> polars_dataframe_write_json(df, user, callback), io)
end
function write_json(p::AbstractString, df::DataFrame)
    _check_local(p, "write_json", " only; there is no cloud sink for plain JSON")
    return _overwriting(p -> open(io -> write_json(io, df), p, "w"), p)
end
write_json(df::DataFrame, target::Union{IO, AbstractString}) = write_json(target, df) # as in Python

"""
    write_ndjson(io::IO, df::DataFrame; compression::Symbol=:uncompressed, compression_level::Union{Nothing,Integer}=nothing)
    write_ndjson(path::AbstractString, df::DataFrame)

Writes `df` as newline-delimited JSON (NDJSON/JSON Lines). The frame can also come first, as in `write_ndjson(df, path)`.

- `compression`: one of `:uncompressed` (default), `:gzip`, `:zstd`. `compression_level` tunes the
  chosen algorithm (gzip/zstd only).

The `path::AbstractString` method is the same as [`sink_ndjson`](@ref), and has all of its keywords. The path can also be
one in cloud storage, like `"s3://bucket/out.jsonl"`.
"""
function write_ndjson(
        io::IO, df::DataFrame; compression::OptionName = :uncompressed, compression_level::Union{Nothing, Integer} = nothing
    )
    Symbol(compression) === :uncompressed && compression_level === nothing ||
        return _sink_to_io(sink_ndjson, io, df; compression, compression_level)
    return _write_through((user, callback) -> polars_dataframe_write_ndjson(df, user, callback), io)
end
write_ndjson(path::AbstractString, df::DataFrame; kwargs...) = _write_file(write_ndjson, sink_ndjson, path, df; kwargs...)
# As in Python
write_ndjson(df::DataFrame, target::Union{IO, AbstractString}; options...) = write_ndjson(target, df; options...)

"""
    sink_ndjson(lf::LazyFrame, path::AbstractString; kwargs...)
    sink_ndjson(df::DataFrame, path::AbstractString; kwargs...)

Executes the query and writes the result directly to a newline-delimited JSON (NDJSON) file via
the streaming engine, without materializing the full result in memory.

- `compression`/`compression_level`: those of [`write_ndjson`](@ref).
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
sink_ndjson(df::DataFrame, path::AbstractString; kwargs...) = sink_ndjson(lazy(df), path; kwargs...)
function sink_ndjson(
        lf::LazyFrame, path::AbstractString;
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        check_extension::Bool = true,
        mkdir::Bool = false,
        maintain_order::Bool = true,
        storage_options::StorageOptions = nothing,
        optimizations::Union{Nothing, QueryOptFlags} = nothing
    )
    check_extension && _check_extension(path, compression)
    return _sink_file(path, storage_options; compression, compression_level) do path, cloud_options
        polars_lazy_frame_sink_ndjson(_optimized(lf, optimizations), _str(path)..., mkdir, maintain_order, cloud_options)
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
        compression::OptionName = :uncompressed,
        compression_level::Union{Nothing, Integer} = nothing,
        maintain_order::Bool = true,
        storage_options::StorageOptions = nothing,
        optimizations::Union{Nothing, QueryOptFlags} = nothing
    )
    return _sink_partitions(target, storage_options; compression, compression_level) do partitions, cloud_options
        polars_lazy_frame_sink_ndjson_partitioned(_optimized(lf, optimizations), partitions..., maintain_order, cloud_options)
    end
end

"""
    json_normalize(data; separator=".", max_level=nothing, schema=nothing, schema_overrides=nothing, strict::Bool=true,
                   encoder=nothing)::DataFrame

Normalize semi-structured deserialized JSON data into a flat table.

`data` is a vector of dictionaries, one for each row, or a single one, such as what JSON.jl returns. The values of a dictionary in a
dictionary become columns of their own, with the names of both, as in `"foo.bar"` for `Dict("foo" => Dict("bar" => 0))`.
`nothing` is a `missing`.

- `separator`: what comes between the names.
- `max_level`: how many levels to normalize, or all of them (`nothing`). Deeper dictionaries are encoded as JSON text, by
  `encoder` if it is a function.
- `schema`, `schema_overrides`, `strict`: those of [`DataFrame`](@ref).

# Examples
```julia
json_normalize([Dict("id" => 1, "name" => Dict("first" => "Ada", "last" => "Lovelace"))])
```
"""
function json_normalize(
        data::AbstractVector; separator::Union{AbstractString, AbstractChar} = ".", max_level::Union{Nothing, Integer} = nothing,
        schema = nothing, schema_overrides = nothing, strict::Bool = true, encoder = nothing
    )
    names, columns = String[], Dict{String, Vector{Any}}()
    options = (; separator, encoder = something(encoder, x -> sprint(_write_json_value, x)))
    for (i, row) in enumerate(data)
        row isa _JSONObject || throw(ArgumentError("json_normalize: each row is a dictionary, not a value of type `$(typeof(row))`"))
        fields = collect(Pair{String, Any}, _json_fields(row))
        for deep in (false, true), (name, value) in fields # those that aren't nested come first
            (value isa _JSONObject) === deep || continue
            _flatten_json(name, value, something(max_level, typemax(Int)); options...) do name, value
                column = get!(() -> (push!(names, name); Vector{Any}(missing, length(data))), columns, name)
                column[i] = _json_to_column(value)
            end
        end
    end
    if schema !== nothing
        wanted = String.(first.(_schema_pairs(schema)))
        names = schema isa Dict ? [filter(in(wanted), names); sort!(setdiff(wanted, names))] : wanted
    end
    columns = [name => identity.(get(() -> Vector{Missing}(missing, length(data)), columns, name)) for name in names]
    isempty(columns) && return schema === nothing ? DataFrame() : DataFrame(; schema, schema_overrides)
    return DataFrame(columns; schema, schema_overrides, strict)
end
json_normalize(data::Union{AbstractDict, NamedTuple}; options...) = json_normalize([data]; options...)

const _JSONObject = Union{AbstractDict, NamedTuple}

"""The fields of an object with their names, sorted if it has no order."""
_json_fields(object) = (string(name) => value for (name, value) in pairs(object))
_json_fields(object::Dict) = sort!([string(name) => value for (name, value) in object]; by = first)

"""Calls `add(name, value)` for `value`, or if it is an object, for what is in it, down to `levels` levels."""
function _flatten_json(add::F, name, value, levels; separator, encoder) where {F}
    value isa _JSONObject || return add(name, value)
    levels > 0 || return add(name, encoder(value))
    for (field, x) in _json_fields(value)
        _flatten_json(add, string(name, separator, field), x, levels - 1; separator, encoder)
    end
    return nothing
end

_json_to_column(x) = x
_json_to_column(::Nothing) = missing
_json_to_column(x::AbstractVector) = map(_json_to_column, x)
_json_to_column(x::AbstractDict) = Dict{String, Any}(string(name) => _json_to_column(value) for (name, value) in x)

"""Writes `x` as JSON, with the spaces that Python writes."""
_write_json_value(io::IO, ::Union{Nothing, Missing}) = print(io, "null")
_write_json_value(io::IO, x::Union{Bool, Integer, AbstractFloat}) = print(io, x)
_write_json_value(io::IO, x::Union{AbstractVector, Tuple}) = _write_json_items(_write_json_value, io, x, '[', ']')
_write_json_value(io::IO, x::_JSONObject) = _write_json_items(io, _json_fields(x), '{', '}') do io, (name, value)
    _write_json_value(io, name)
    print(io, ": ")
    _write_json_value(io, value)
end
function _write_json_value(io::IO, x)
    print(io, '"')
    for c in string(x)
        c in ('"', '\\') ? print(io, '\\', c) : c == '\n' ? print(io, "\\n") : c == '\t' ? print(io, "\\t") :
            c < ' ' ? print(io, "\\u", string(UInt16(c); base = 16, pad = 4)) : print(io, c)
    end
    return print(io, '"')
end
function _write_json_items(write_item::F, io, items, left, right) where {F}
    print(io, left)
    for (i, item) in enumerate(items)
        i == 1 || print(io, ", ")
        write_item(io, item)
    end
    return print(io, right)
end

export json_normalize
