"""
Builds a temporary `polars_cloud_options_t` handle from `storage_options` (`nothing` becomes a
null pointer), invokes `f` with the raw handle, and always destroys the handle afterward -- unlike
every other opaque handle in this package (`DataFrame`/`LazyFrame`/`Series`/`Expr`/`Value`), this
one is never exposed to the caller, so its whole lifetime is scoped to one ccall and no persistent
Julia wrapper struct with a finalizer is needed.
"""
function _with_cloud_options(f, storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}})
    storage_options === nothing && return f(C_NULL)
    names, name_lens, n = _names(collect(keys(storage_options)))
    settings, setting_lens, _ = _names(collect(values(storage_options)))
    handle = polars_cloud_options_new(names, name_lens, settings, setting_lens, n)
    try
        return f(handle)
    finally
        polars_cloud_options_destroy(handle)
    end
end

"""
    scan_parquet(path::String;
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
                 hive_partitioning::Union{Nothing,Bool}=nothing,
                 cast_policy::Union{Nothing,CastPolicy,AbstractDict}=nothing,
                 storage_options::Union{Nothing,AbstractDict{<:AbstractString,<:AbstractString}}=nothing)::LazyFrame

Lazily scans a parquet file, glob pattern, or directory of (optionally Hive-partitioned) parquet
files, without reading it into memory.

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
- `hive_partitioning`: force Hive-style partition-column detection on (`true`) or off (`false`);
  `nothing` (default) auto-detects.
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
        path;
        n_rows::Union{Nothing, Integer} = nothing,
        row_index_name::Union{Nothing, AbstractString} = nothing,
        row_index_offset::Integer = 0,
        parallel::Symbol = :auto,
        low_memory::Bool = false,
        rechunk::Bool = false,
        cache::Bool = true,
        glob::Bool = true,
        use_statistics::Bool = true,
        allow_missing_columns::Bool = false,
        allow_extra_columns::Bool = false,
        include_file_paths::Union{Nothing, AbstractString} = nothing,
        hive_partitioning::Union{Nothing, Bool} = nothing,
        cast_policy::Union{Nothing, CastPolicy, AbstractDict} = nothing,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    policy = cast_policy === nothing ? CastPolicy() :
        cast_policy isa CastPolicy ? cast_policy :
        _dict_to_cast_policy(cast_policy)
    out = _with_cloud_options(storage_options) do cloud_options
        polars_lazy_frame_scan_parquet(
            _str(path)..., Nullable(n_rows), _str(row_index_name)..., row_index_offset, parallel, low_memory,
            rechunk, cache, glob, use_statistics, allow_missing_columns, allow_extra_columns,
            _str(include_file_paths)..., Nullable(hive_partitioning), Ref(_to_api_struct(policy)), cloud_options
        )
    end
    return LazyFrame(out)
end

"""
    read_parquet(path::String; kwargs...)::DataFrame

Reads a dataframe stored in a parquet file, or a directory/glob of parquet files. Accepts the same
keyword options as [`scan_parquet`](@ref) (`n_rows`, `row_index_name`, `hive_partitioning`, etc).
"""
read_parquet(path; kwargs...) = collect(scan_parquet(path; kwargs...))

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

"""The most rows of `df` that `write_parquet` can put into one row group."""
function _longest_row_group(df, row_group_size)
    # The released libpolars 0.9.0 doesn't have the function, and `main` is used with it until the next
    # release. Remove this then. A row group has less than twice the rows asked for, unless the frame starts
    # with several short chunks: polars merges those, and writes any longer one as it is. The chunks can't
    # be seen from here, so expect one of up to 10 million rows.
    library = Libc.Libdl.dlopen(API.libpolars)
    Libc.Libdl.dlsym(library, :polars_dataframe_longest_row_group; throw_error = false) === nothing &&
        return min(size(df, 1), max(2 * row_group_size, 10_000_000))
    return Int(polars_dataframe_longest_row_group(df, row_group_size))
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
                  data_page_size::Union{Nothing,Integer}=nothing)
    write_parquet(path::String, df::DataFrame; kwargs...)

Writes a dataframe to a parquet file provided as an `IO`.

- `compression`: one of `:zstd` (default), `:snappy`, `:gzip`, `:brotli`, `:lz4_raw`,
  `:uncompressed`.
- `compression_level`: tunes the chosen algorithm's compression level. Only valid for
  `:gzip`/`:brotli`/`:zstd` — an error for the others.
- `statistics`: whether to compute and write column statistics (default `true`).
- `row_group_size`: the number of rows per row group (default: about 262,144, and about 122,880 for
  [`sink_parquet`](@ref)).
- `data_page_size`: maximum bytes per data page (default: 1 MiB, or more for large row groups).

Note: no statistics are written if `data_page_size` is too small, because polars would write wrong ones. It
takes 5 bytes per row of the longest row group. With `write_parquet`, that can have twice the
`row_group_size`, or more if the frame is a `concat` of several short ones and a long one.

For the `path::String` method, a path containing `"://"` (e.g. `"s3://bucket/out.parquet"`) is
routed to [`sink_parquet`](@ref) instead of local file IO, accepting `sink_parquet`'s full keyword
set (including `storage_options`, `mkdir`, `maintain_order`) for such paths.
"""
function write_parquet(
        io::IO, df::DataFrame;
        compression::Symbol = :zstd,
        compression_level::Union{Nothing, Integer} = nothing,
        statistics::Bool = true,
        row_group_size::Union{Nothing, Integer} = nothing,
        data_page_size::Union{Nothing, Integer} = nothing
    )
    rows = _longest_row_group(df, something(row_group_size, 512^2))
    data_page_size, statistics = _page_options(rows, data_page_size, statistics)
    return _write_through(io) do user, callback
        polars_dataframe_write_parquet(
            df, user, callback, compression, Nullable(compression_level), statistics, Nullable(row_group_size),
            Nullable(data_page_size)
        )
    end
end
function write_parquet(p::String, df::DataFrame; kwargs...)
    occursin("://", p) && return sink_parquet(df, p; kwargs...)
    return _overwriting(p -> open(io -> write_parquet(io, df; kwargs...), p, "w"), p)
end
"""
    sink_parquet(lf::LazyFrame, path::String;
                 compression::Symbol=:zstd,
                 compression_level::Union{Nothing,Integer}=nothing,
                 statistics::Bool=true,
                 row_group_size::Union{Nothing,Integer}=nothing,
                 data_page_size::Union{Nothing,Integer}=nothing,
                 mkdir::Bool=false,
                 maintain_order::Bool=true)
    sink_parquet(df::DataFrame, path::String; kwargs...)

Executes the query and writes the result directly to a parquet file via the streaming engine,
without materializing the full result in memory — suitable for out-of-core processing of
datasets larger than RAM.

Accepts the same `compression`/`compression_level`/`statistics`/`row_group_size`/`data_page_size`
keywords as [`write_parquet`](@ref), plus:
- `mkdir`: create missing parent directories (default `false`).
- `maintain_order`: preserve row order through the streaming pipeline (default `true`).
- `storage_options`: a `Dict` of cloud object-store configuration keys/values (e.g.
  `"aws_access_key_id"`, `"aws_endpoint_url"`, `"aws_region"`) for accessing cloud paths
  (`s3://`, `gs://`, `az://`, ...). Omitting it (`nothing`, the default) falls back to the
  provider's standard environment variables / config files (e.g. `~/.aws/credentials`).

Note: a file that already exists at `path` is replaced only once the query has succeeded, so it can
also be one that the query reads.
"""
sink_parquet(df::DataFrame, path::String; kwargs...) = sink_parquet(lazy(df), path; kwargs...)
function sink_parquet(
        lf::LazyFrame, path::String;
        compression::Symbol = :zstd,
        compression_level::Union{Nothing, Integer} = nothing,
        statistics::Bool = true,
        row_group_size::Union{Nothing, Integer} = nothing,
        data_page_size::Union{Nothing, Integer} = nothing,
        mkdir::Bool = false,
        maintain_order::Bool = true,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    data_page_size, statistics = _sink_page_options(row_group_size, data_page_size, statistics)
    return _overwriting(path) do path
        out = _with_cloud_options(storage_options) do cloud_options
            polars_lazy_frame_sink_parquet(
                lf, _str(path)..., compression, Nullable(compression_level), statistics,
                Nullable(row_group_size), Nullable(data_page_size), mkdir, maintain_order, cloud_options
            )
        end
        collect(LazyFrame(out); engine = :streaming)
    end
end

"""
    sink_parquet(lf::LazyFrame, target::PartitionByKey;
                 compression::Symbol=:zstd,
                 compression_level::Union{Nothing,Integer}=nothing,
                 statistics::Bool=true,
                 row_group_size::Union{Nothing,Integer}=nothing,
                 data_page_size::Union{Nothing,Integer}=nothing,
                 maintain_order::Bool=true)
    sink_parquet(df::DataFrame, target::PartitionByKey; kwargs...)

Executes the query and writes the result as a Hive-partitioned directory of parquet files (see
[`PartitionByKey`](@ref)), via the streaming engine.

Accepts the same `compression`/`compression_level`/`statistics`/`row_group_size`/`data_page_size`/
`storage_options` keywords as the single-file [`sink_parquet`](@ref) method, plus `maintain_order`
(default `true`).

!!! note
    There is no `mkdir` keyword here: each partition's parent directory is always created
    automatically.
"""
sink_parquet(df::DataFrame, target::PartitionByKey; kwargs...) = sink_parquet(lazy(df), target; kwargs...)
function sink_parquet(
        lf::LazyFrame, target::PartitionByKey;
        compression::Symbol = :zstd,
        compression_level::Union{Nothing, Integer} = nothing,
        statistics::Bool = true,
        row_group_size::Union{Nothing, Integer} = nothing,
        data_page_size::Union{Nothing, Integer} = nothing,
        maintain_order::Bool = true,
        storage_options::Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}} = nothing
    )
    data_page_size, statistics = _sink_page_options(row_group_size, data_page_size, statistics)
    return _overwriting_directory(target.base_path) do base_path
        out = _with_cloud_options(storage_options) do cloud_options
            polars_lazy_frame_sink_parquet_partitioned(
                lf, _str(base_path)..., target.by, length(target.by), target.include_key,
                Nullable(target.max_rows_per_file), Nullable(target.approximate_bytes_per_file), compression,
                Nullable(compression_level), statistics, Nullable(row_group_size), Nullable(data_page_size),
                maintain_order, cloud_options
            )
        end
        collect(LazyFrame(out); engine = :streaming)
    end
end
