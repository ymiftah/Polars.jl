# What the functions for the different formats have in common.

"""The settings of a cloud provider, such as `"aws_region"`."""
const StorageOptions = Union{Nothing, AbstractDict{<:AbstractString, <:AbstractString}}
"""Julia types by the names of the columns."""
const SchemaOption = Union{Nothing, AbstractDict, AbstractVector{<:Pair}}

"""
`f` with a handle for `storage_options`, or a null pointer if there are none. It only lives for this call,
so it has no type of its own with a finalizer, unlike all other handles.
"""
function _with_cloud_options(f, storage_options::StorageOptions)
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
Runs the query that `sink(path, cloud_options)` makes, which writes to the file `path`. For a directory of
files, see `_sink_partitions`. `settings` are those of `_run_sink`.
"""
function _sink_file(sink::F, path::AbstractString, storage_options; settings...) where {F}
    return _overwriting(path -> _run_sink(cloud_options -> sink(path, cloud_options), storage_options; settings...), path)
end

"""Runs the query that `sink(cloud_options)` makes, with the settings that have their own function in Rust."""
function _run_sink(
        sink::F, storage_options; compression::OptionName = :uncompressed, compression_level = nothing,
        float_scientific::Union{Nothing, Bool} = nothing, metadata = nothing
    ) where {F}
    lf = LazyFrame(_with_cloud_options(sink, storage_options))
    Symbol(compression) === :uncompressed && compression_level === nothing ||
        polars_error(API.polars_lazy_frame_sink_set_compression(lf, compression, Nullable(compression_level)))
    float_scientific === nothing || polars_error(API.polars_lazy_frame_sink_set_float_scientific(lf, float_scientific))
    if metadata !== nothing
        metadata = metadata isa AbstractVector ? metadata : collect(pairs(metadata))
        names, name_lens, n = _names(String[String(name) for (name, _) in metadata])
        values, value_lens, _ = _names(String[value for (_, value) in metadata])
        polars_error(API.polars_lazy_frame_sink_set_metadata(lf, names, name_lens, values, value_lens, n))
    end
    return collect(lf; engine = :streaming)
end

"""Writes `df` to `io` with `sink`, by way of a temporary file, for what polars' writer doesn't have."""
function _sink_to_io(sink::F, io::IO, df::DataFrame; options...) where {F}
    return mktempdir() do dir
        path = joinpath(dir, "f")
        sink(df, path; options...)
        open(file -> write(io, file), path)
        return nothing
    end
end

"""
An error if the extension of `path` isn't that of `compression`, for the option `check_extension` of a sink. A file without one, as in
`"out"`, is fine.
"""
function _check_extension(path, compression)
    extension = splitext(path)[2]
    suffix = get((gzip = ".gz", zstd = ".zst"), Symbol(compression), nothing)
    if suffix !== nothing && !(extension in ("", suffix))
        throw(ArgumentError("the path $(repr(path)) doesn't end in $(repr(suffix)), as a file with this compression does. Use `check_extension = false` to write it all the same"))
    elseif suffix === nothing && extension in (".gz", ".zst", ".zstd")
        throw(ArgumentError("the path $(repr(path)) is that of a compressed file. Use the option `compression` to compress it, or `check_extension = false` to write it without"))
    end
    return nothing
end

"""`sink` for a file at `path`, as it is faster, and `write` for a pipe or another device, which a sink can't write to."""
function _write_file(write::F, sink::G, path::AbstractString, df::DataFrame; options...) where {F, G}
    target = _local_path(_path(path))
    is_device = target !== nothing && _exists(target) && !isfile(target) && !isdir(target)
    is_device || return (sink(df, path; options...); nothing)
    open(io -> write(io, df; Base.structdiff(values(options), (; check_extension = true))...), target, "w")
    return nothing
end

"""An error if `path` is in the cloud, where `writer` can't write. `instead` says what can."""
_check_local(path, writer, instead) =
    occursin("://", path) && error("$writer writes local files$instead")

"""Whether columns that a file lacks are filled with nulls: `missing_columns` of a scan."""
_inserts_missing(policy::OptionName) = _enum_lookup(Symbol(policy), "missing_columns", :raise => false, :insert => true)
"""Whether columns that only a later file has are left out: `extra_columns` of a scan."""
_ignores_extra(policy::OptionName) = _enum_lookup(Symbol(policy), "extra_columns", :raise => false, :ignore => true)

"""The columns to read, by name or, counting from 0, by position."""
_only_columns(lf::LazyFrame, ::Nothing) = lf
_only_columns(lf::LazyFrame, column) = _only_columns(lf, [column])
_only_columns(lf::LazyFrame, columns::AbstractVector) =
    select(lf, (column isa Integer ? nth(column) : _as_expr(column) for column in columns)...)

"""
`columns` of a file that is read with a row index called `index`. As in Python, the index comes first, also if it isn't
one of them, and the positions are those without it.
"""
_after_index(columns, ::Nothing) = columns
function _after_index(columns, index::AbstractString)
    columns = Any[column isa Integer && column >= 0 ? column + 1 : column for column in (columns isa AbstractVector ? columns : [columns])]
    return any(==(index), (String(column) for column in columns if column isa ColId)) ? columns : [index; columns]
end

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
_schema_series(T, name; option) = _dtype_series(T, name; option)

"""The scan `lf` with these types for its partition columns, see `scan_parquet`."""
function _set_hive_types(lf::LazyFrame, schema, try_parse_dates::Bool)
    schema === nothing && try_parse_dates && return lf
    schema = something(_schema_frame(schema, "hive_schema"), C_NULL)
    return LazyFrame(polars_lazy_frame_scan_set_hive_types(lf, schema, try_parse_dates))
end

"""The scan `lf` without the files whose names start with one of these prefixes, see `scan_parquet`."""
_set_hidden_prefixes(lf::LazyFrame, ::Nothing) = lf
_set_hidden_prefixes(lf::LazyFrame, prefix::AbstractString) = _set_hidden_prefixes(lf, [prefix])
_set_hidden_prefixes(lf::LazyFrame, prefixes) =
    LazyFrame(API.polars_lazy_frame_scan_set_hidden_prefixes(lf, _names(collect(String, prefixes))...))
