"""
    scan_lines(source; name::AbstractString="line", n_rows::Union{Nothing,Integer}=nothing,
               row_index_name::Union{Nothing,AbstractString}=nothing, row_index_offset::Integer=0, glob::Bool=true,
               include_file_paths::Union{Nothing,AbstractString}=nothing, storage_options=nothing)::LazyFrame

Construct a LazyFrame which scans lines into a string column from a file. `source` is a path, a list of paths, or the
contents of one file: a `Vector{UInt8}`, or an `IO`, which is read to its end right away.

- `name`: the name of the column.
- `n_rows`: only scan the first `n_rows` lines.
- `row_index_name`/`row_index_offset`: if `row_index_name` is given, adds a row-index column with
  that name, starting at `row_index_offset`.
- `glob`: expand `path` as a glob pattern.
- `include_file_paths`: if given, adds a column with this name containing each row's source path.
- `storage_options`: a `Dict` of cloud object-store configuration keys/values, as for [`scan_csv`](@ref).

# Examples
```julia
@chain scan_lines("server.log") begin
    filter(col("line") |> Strings.contains("ERROR"))
    collect
end
```
"""
function scan_lines(
        source; name::ColId = "line", n_rows::Union{Nothing, Integer} = nothing,
        row_index_name::Union{Nothing, AbstractString} = nothing, row_index_offset::Integer = 0, glob::Bool = true,
        include_file_paths::Union{Nothing, AbstractString} = nothing, storage_options::StorageOptions = nothing
    )
    _check_source(source, storage_options)
    out = _with_cloud_options(storage_options) do cloud_options
        API.polars_lazy_frame_scan_lines(
            _sources(source)..., _str(String(name))..., Nullable(n_rows), _str(row_index_name)..., row_index_offset, glob,
            _str(include_file_paths)..., cloud_options
        )
    end
    return LazyFrame(out)
end

"""
    read_lines(source; kwargs...)::DataFrame

Read lines into a string column from a file. `source` and the keywords are those of [`scan_lines`](@ref).
"""
read_lines(source; options...) = collect(scan_lines(source; options...))

export scan_lines, read_lines
