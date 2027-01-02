"""
    scan_parquet(source;
                 n_rows::Union{Nothing,Integer}=nothing,
                 row_index_name::Union{Nothing,AbstractString}=nothing,
                 row_index_offset::Integer=0,
                 parallel::Symbol=:auto,
                 low_memory::Bool=false,
                 rechunk::Bool=false,
                 cache::Bool=true,
                 glob::Bool=true,
                 use_statistics::Bool=true,
                 allow_missing_columns::Bool=false,
                 allow_extra_columns::Bool=false,
                 include_file_paths::Union{Nothing,AbstractString}=nothing,
                 hidden_file_prefix=nothing,
                 schema::Union{Nothing,AbstractDict,AbstractVector{<:Pair}}=nothing,
                 hive_partitioning::Union{Nothing,Bool}=nothing,
                 hive_schema::Union{Nothing,AbstractDict,AbstractVector{<:Pair}}=nothing,
                 try_parse_hive_dates::Bool=true,
                 cast_policy::Union{Nothing,CastPolicy,AbstractDict}=nothing,
                 storage_options::Union{Nothing,AbstractDict{<:AbstractString,<:AbstractString}}=nothing)::LazyFrame

Lazily scans a parquet file, glob pattern, or directory of (optionally Hive-partitioned) parquet
files, without reading it into memory. `source` is a path, a list of paths, or the
contents of one file: a `Vector{UInt8}`, or an `IO`, which is read to its end right away. The files of a
list are read one after the other into the same frame.

- `n_rows`: only scan the first `n_rows` rows.
- `row_index_name`/`row_index_offset`: if `row_index_name` is given, adds a row-index column with
  that name, starting at `row_index_offset`.
- `parallel`: how to parallelize reading — one of `:auto`, `:none`, `:columns`, `:row_groups`.
- `low_memory`: trade speed for lower peak memory use.
- `rechunk`: rechunk each file's columns into contiguous memory after reading.
- `cache`: cache the result of the scan (only relevant if reused within the same plan).
- `glob`: expand `path` as a glob pattern.
- `use_statistics`: use row-group statistics to skip reading unneeded row groups.
- `allow_missing_columns`: allow columns present in some files but not others (filled with nulls).
- `allow_extra_columns`: allow columns present in a scanned file but absent from the reference
  schema (the first file scanned) to be silently dropped, rather than raising. The converse of
  `allow_missing_columns`. Only available here — `scan_csv`/`scan_ipc` have no equivalent, see
  [Limitations](@ref).
- `include_file_paths`: if given, adds a column with this name containing each row's source path.
- `hidden_file_prefix`: a string or several of them. Files whose names start with one of them are left out when `source` is
  a directory or a pattern.
- `schema`: the names and types of the columns in the files, as `["id" => Int64]` or a `Dict`, which aren't read from the
  first file then. Another type in a file is an error, unless `cast_policy` allows it. With a `Dict`, which has no order,
  the columns can come in any.
- `hive_partitioning`: force Hive-style partition-column detection on (`true`) or off (`false`);
  `nothing` (default) auto-detects.
- `hive_schema`: the names and types of the partition columns, as `["year" => Int32]` or a `Dict`, with all of
  them. By default, the types are inferred, so that `"001"` becomes `1`.
- `try_parse_hive_dates`: whether to try parsing the values of the partition columns as dates and times.
- `cast_policy`: a [`CastPolicy`](@ref) (or `Dict{Symbol,Bool}` with the same field names) controlling
  how type mismatches during the scan are handled. `nothing` (default) uses polars' strict
  `ERROR_ON_MISMATCH` behavior — see [`CastPolicy`](@ref) for the available relaxations.
- `storage_options`: a `Dict` of cloud object-store configuration keys/values (e.g.
  `"aws_access_key_id"`, `"aws_endpoint_url"`, `"aws_region"`) for accessing cloud paths
  (`s3://`, `gs://`, `az://`, ...). Omitting it (`nothing`, the default) falls back to the
  provider's standard environment variables / config files (e.g. `~/.aws/credentials`).

# Examples
```julia
# Default: strict mode, errors on any type mismatch
df = read_parquet("data.parquet")

# Allow specific relaxations
df = read_parquet("data.parquet"; cast_policy = CastPolicy(integer_upcast = true, float_upcast = true))

# Read Spark-written parquet (nanosecond-precision datetimes)
df = read_parquet("spark_output.parquet"; cast_policy = CastPolicy(datetime_nanoseconds_downcast = true))
```
"""
function scan_parquet(
        source;
        n_rows::Union{Nothing, Integer} = nothing,
        row_index_name::Union{Nothing, AbstractString} = nothing,
        row_index_offset::Integer = 0,
        parallel::OptionName = :auto,
        low_memory::Bool = false,
        rechunk::Bool = false,
        cache::Bool = true,
        glob::Bool = true,
        use_statistics::Bool = true,
        allow_missing_columns::Bool = false,
        allow_extra_columns::Bool = false,
        include_file_paths::Union{Nothing, AbstractString} = nothing,
        hidden_file_prefix::Union{Nothing, AbstractString, AbstractVector{<:AbstractString}} = nothing,
        schema::SchemaOption = nothing,
        hive_partitioning::Union{Nothing, Bool} = nothing,
        hive_schema::SchemaOption = nothing, try_parse_hive_dates::Bool = true,
        cast_policy::Union{Nothing, CastPolicy, AbstractDict} = nothing,
        storage_options::StorageOptions = nothing
    )
    policy = cast_policy === nothing ? CastPolicy() :
        cast_policy isa CastPolicy ? cast_policy :
        _dict_to_cast_policy(cast_policy)
    options = (
        Nullable(n_rows), _str(row_index_name)..., row_index_offset, parallel, low_memory, rechunk, cache, glob,
        use_statistics, allow_missing_columns, allow_extra_columns, _str(include_file_paths)...,
        Nullable(hive_partitioning), Ref(_to_api_struct(policy)),
    )
    _check_source(source, storage_options)
    out = _with_cloud_options(storage_options) do cloud_options
        polars_lazy_frame_scan_parquet_sources(_sources(source)..., options..., cloud_options)
    end
    lf = _set_hidden_prefixes(LazyFrame(out), hidden_file_prefix)
    schema = _schema_frame(schema, "schema")
    schema === nothing || (lf = LazyFrame(API.polars_lazy_frame_scan_set_parquet_schema(lf, schema)))
    return _set_hive_types(lf, hive_schema, try_parse_hive_dates)
end

"""
    read_parquet(source; columns=nothing, kwargs...)::DataFrame

Reads a dataframe stored in a parquet file, or a directory/glob of parquet files. `source` is a path, a
list of paths, a `Vector{UInt8}` with the contents of a file, or an `IO` to read them from. `columns` are those to
read, by name or, counting from 0, by position. Accepts the same keyword options as [`scan_parquet`](@ref)
(`n_rows`, `row_index_name`, `hive_partitioning`, etc).
"""
read_parquet(source; columns = nothing, kwargs...) = collect(_only_columns(scan_parquet(source; kwargs...), columns))

"""
    read_parquet_schema(source)::Tables.Schema

The names and types of the columns of a Parquet file, without reading its data. `source` is that of
[`scan_parquet`](@ref).
"""
read_parquet_schema(source) = collect_schema(scan_parquet(source))

"""
    read_parquet_metadata(source)::Dict{String,String}

The file-level custom metadata of a Parquet file, such as what the option `metadata` of [`write_parquet`](@ref) has added.
`source` is the path of a file, or its contents: a `Vector{UInt8}`, or an `IO`, which is read to its end.

Note: this has no `storage_options`, as it can't read a file in the cloud.
"""
function read_parquet_metadata(source)
    _check_source(source, nothing; several = false)
    source isa AbstractString && _check_local(_path(source), "read_parquet_metadata", " only")
    df = DataFrame(API.polars_read_parquet_metadata(_source(source)...))
    return Dict{String, String}(zip(df[1], df[2]))
end

export read_parquet_schema, read_parquet_metadata

"""
    _page_options(rows, data_page_size, statistics)

The page size and the `statistics` to write row groups of up to `rows` rows with.

polars 0.55 gives each page of a dictionary encoded column the null count of the whole column, and then
adds them up. If a column with half of its values missing has two pages, all of them seem to be, and a
`filter` of a scan of the file skips the rows. So such a column, which takes up to 5 bytes a row, has to
fit into one page, or to go without statistics.
"""
function _page_options(rows, data_page_size, statistics)
    needed = 5 * Int(min(rows, typemax(UInt32)))
    data_page_size === nothing || return data_page_size, statistics && data_page_size >= needed
    return needed > 1024^2 ? needed : nothing, statistics # 1024^2 is the default of polars
end
# Without a `row_group_size`, a sink writes 122_880 rows at a time, or up to a third more.
_sink_page_options(row_group_size, data_page_size, statistics) =
    _page_options(something(row_group_size, 163_840), data_page_size, statistics)

"""
    write_parquet(io::IO, df::DataFrame;
                  compression::Symbol=:zstd,
                  compression_level::Union{Nothing,Integer}=nothing,
                  statistics::Bool=true,
                  row_group_size::Union{Nothing,Integer}=nothing,
                  data_page_size::Union{Nothing,Integer}=nothing,
                  metadata=nothing)
    write_parquet(path::AbstractString, df::DataFrame; kwargs...)

Writes a dataframe to a parquet file, or to an `IO`. The frame can also come first, as in `write_parquet(df, path)`.

- `compression`: one of `:zstd` (default), `:snappy`, `:gzip`, `:brotli`, `:lz4`,
  `:uncompressed`.
- `compression_level`: tunes the chosen algorithm's compression level. Only valid for
  `:gzip`/`:brotli`/`:zstd` — an error for the others.
- `statistics`: whether to compute and write column statistics (default `true`).
- `row_group_size`: the number of rows per row group (default: about 122,880).
- `data_page_size`: maximum bytes per data page (default: 1 MiB, or more for large row groups).
- `metadata`: names and texts to add to the file-level metadata, as in `Dict("source" => "sensor 1")`. See
  [`read_parquet_metadata`](@ref).

Note: no statistics are written if `data_page_size` is too small, because polars would write wrong ones. It
takes 5 bytes per row of a row group.

The `path::AbstractString` method is the same as [`sink_parquet`](@ref), and has all of its keywords (including
`storage_options`, `mkdir`, `maintain_order`). The path can also be one in cloud storage, like
`"s3://bucket/out.parquet"`.
"""
function write_parquet(
        io::IO, df::DataFrame;
        compression::OptionName = :zstd,
        compression_level::Union{Nothing, Integer} = nothing,
        statistics::Bool = true,
        row_group_size::Union{Nothing, Integer} = nothing,
        data_page_size::Union{Nothing, Integer} = nothing,
        metadata::Union{Nothing, AbstractDict, NamedTuple, AbstractVector{<:Pair}} = nothing
    )
    # The function of polars that writes to memory itself makes files whose lists of strings pandas can't read.
    return _sink_to_io(sink_parquet, io, df; compression, compression_level, statistics, row_group_size, data_page_size, metadata)
end
write_parquet(path::AbstractString, df::DataFrame; kwargs...) = (sink_parquet(df, path; kwargs...); nothing)
write_parquet(df::DataFrame, target::Union{IO, AbstractString}; options...) = write_parquet(target, df; options...) # as in Python

"""
    sink_parquet(lf::LazyFrame, path::AbstractString;
                 compression::Symbol=:zstd,
                 compression_level::Union{Nothing,Integer}=nothing,
                 statistics::Bool=true,
                 row_group_size::Union{Nothing,Integer}=nothing,
                 data_page_size::Union{Nothing,Integer}=nothing,
                 metadata=nothing,
                 mkdir::Bool=false,
                 maintain_order::Bool=true,
                 storage_options=nothing,
                 optimizations=nothing)
    sink_parquet(df::DataFrame, path::AbstractString; kwargs...)

Executes the query and writes the result directly to a parquet file via the streaming engine,
without materializing the full result in memory — suitable for out-of-core processing of
datasets larger than RAM.

Accepts the same `compression`/`compression_level`/`statistics`/`row_group_size`/`data_page_size`/`metadata`
keywords as [`write_parquet`](@ref), plus:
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
sink_parquet(df::DataFrame, path::AbstractString; kwargs...) = sink_parquet(lazy(df), path; kwargs...)
function sink_parquet(
        lf::LazyFrame, path::AbstractString;
        compression::OptionName = :zstd,
        compression_level::Union{Nothing, Integer} = nothing,
        statistics::Bool = true,
        row_group_size::Union{Nothing, Integer} = nothing,
        data_page_size::Union{Nothing, Integer} = nothing,
        metadata::Union{Nothing, AbstractDict, NamedTuple, AbstractVector{<:Pair}} = nothing,
        mkdir::Bool = false,
        maintain_order::Bool = true,
        storage_options::StorageOptions = nothing,
        optimizations::Union{Nothing, QueryOptFlags} = nothing
    )
    data_page_size, statistics = _sink_page_options(row_group_size, data_page_size, statistics)
    return _sink_file(path, storage_options; metadata) do path, cloud_options
        polars_lazy_frame_sink_parquet(
            _optimized(lf, optimizations), _str(path)..., compression, Nullable(compression_level), statistics,
            Nullable(row_group_size), Nullable(data_page_size), mkdir, maintain_order, cloud_options
        )
    end
end

"""
    sink_parquet(lf::LazyFrame, target::PartitionByKey;
                 compression::Symbol=:zstd,
                 compression_level::Union{Nothing,Integer}=nothing,
                 statistics::Bool=true,
                 row_group_size::Union{Nothing,Integer}=nothing,
                 data_page_size::Union{Nothing,Integer}=nothing,
                 metadata=nothing,
                 maintain_order::Bool=true,
                 storage_options=nothing,
                 optimizations=nothing)
    sink_parquet(df::DataFrame, target::PartitionByKey; kwargs...)

Executes the query and writes the result as a Hive-partitioned directory of parquet files (see
[`PartitionByKey`](@ref)), via the streaming engine.

Accepts the same `compression`/`compression_level`/`statistics`/`row_group_size`/`data_page_size`/
`metadata`/`storage_options`/`optimizations` keywords as the single-file [`sink_parquet`](@ref) method, plus
`maintain_order` (default `true`).

!!! note
    There is no `mkdir` keyword here: each partition's parent directory is always created
    automatically.
"""
sink_parquet(df::DataFrame, target::PartitionByKey; kwargs...) = sink_parquet(lazy(df), target; kwargs...)
function sink_parquet(
        lf::LazyFrame, target::PartitionByKey;
        compression::OptionName = :zstd,
        compression_level::Union{Nothing, Integer} = nothing,
        statistics::Bool = true,
        row_group_size::Union{Nothing, Integer} = nothing,
        data_page_size::Union{Nothing, Integer} = nothing,
        metadata::Union{Nothing, AbstractDict, NamedTuple, AbstractVector{<:Pair}} = nothing,
        maintain_order::Bool = true,
        storage_options::StorageOptions = nothing,
        optimizations::Union{Nothing, QueryOptFlags} = nothing
    )
    data_page_size, statistics = _sink_page_options(row_group_size, data_page_size, statistics)
    return _sink_partitions(target, storage_options; metadata) do partitions, cloud_options
        polars_lazy_frame_sink_parquet_partitioned(
            _optimized(lf, optimizations), partitions..., compression, Nullable(compression_level), statistics, Nullable(row_group_size),
            Nullable(data_page_size), maintain_order, cloud_options
        )
    end
end
