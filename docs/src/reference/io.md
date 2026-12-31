# Input/output

Functions for reading, scanning, writing, and streaming Parquet, CSV, IPC (Arrow/Feather), JSON, and NDJSON data, as well as bulk `Series` export.

```@setup io
using Polars, Chain
```

## Parquet

Parquet is the recommended columnar format for Polars, supporting projection and predicate pushdown as well as Hive-partitioned directories.

```@docs
read_parquet
scan_parquet
write_parquet
sink_parquet
CastPolicy
```

```@example io
df = DataFrame((; x = [1, 2, 3, 4, 5], y = ["a", "b", "c", "d", "e"]))
path = tempname() * ".parquet"
write_parquet(path, df)
lf = scan_parquet(path)
```

`allow_extra_columns` (silently dropping columns absent from the first scanned file's schema) is supported for Parquet scans only.

## CSV

```@docs
read_csv
scan_csv
write_csv
sink_csv
```

Pass `schema_overrides` when inferred column types need to be overridden (for example, preserving leading zeros in string identifiers):

```@example io
csv_path = tempname() * ".csv"
write(csv_path, "code,price\n007,1\n010,2.5\n")
read_csv(csv_path; schema_overrides = Dict("code" => String))
```

`new_columns` names the columns of a file without a header, or replaces the names of the header:

```@example io
write(csv_path, "007,1\n010,2.5\n")
read_csv(csv_path; has_header = false, new_columns = ["code", "price"], schema_overrides = Dict("code" => String))
```

`scan_csv` has no `hive_partitioning`, and only `sink_csv`, not `write_csv`, can compress its output (`:gzip`, `:zstd`).

## Reading from memory

Every `read_*` and `scan_*` function also takes the contents of a file in the place of its path: a `Vector{UInt8}`, or an `IO`, which is read to its end. A `String` is always a path.

```@example io
read_csv(IOBuffer("code,price\n7,1\n10,2.5\n"))
```

```@example io
bytes = read(path)   # the Parquet file written above
scan_parquet(bytes) |> collect
```

## IPC (Arrow / Feather)

```@docs
read_ipc
scan_ipc
write_ipc
sink_ipc
```

## JSON / NDJSON

Plain JSON is eager-only (`read_json`, `write_json`). Newline-delimited JSON (NDJSON) supports lazy scanning (`scan_ndjson`) and streaming writes (`sink_ndjson`).

```@docs
read_json
write_json
read_ndjson
scan_ndjson
write_ndjson
sink_ndjson
```

## Streaming writes (`sink_*`)

`sink_parquet`, `sink_csv`, `sink_ipc`, and `sink_ndjson` execute a `LazyFrame` (or `DataFrame`) on the `:streaming` engine and write directly to disk without holding the full result in memory. All four accept `mkdir` (default `false`) and `maintain_order` (default `true`) in addition to each format's write options. See [Streaming engine limitations](@ref) for engine differences.

```@example io
out_path = tempname() * ".parquet"
@chain df begin
    lazy
    filter(col("x") > 2)
    sink_parquet(out_path)
end
read_parquet(out_path)
```

## Partitioned sinks

```@docs
PartitionByKey
```

Pass a [`PartitionByKey`](@ref) as the destination to `sink_parquet`, `sink_csv`, `sink_ipc` or `sink_ndjson` to write a Hive-partitioned directory tree. `by` accepts column names or arbitrary elementwise expressions (e.g. `col("date") |> Dt.year |> alias("year")`). Parent partition directories are created automatically.

```julia
df = DataFrame((; year = [2023, 2023, 2024], month = [1, 2, 1], value = [10, 20, 30]))
sink_parquet(df, PartitionByKey("/tmp/out"; by = ["year", "month"]))
# /tmp/out/year=2023/month=1/00000000.parquet
# /tmp/out/year=2023/month=2/00000000.parquet
# /tmp/out/year=2024/month=1/00000000.parquet
```

## Cloud object storage

These functions accept `s3://`, `gs://` / `gcs://`, `az://` / `azure://` / `abfs(s)://`, `hf://`, and `http(s)://` URIs directly:

- Reading: every `read_*` and `scan_*` function for Parquet, CSV, IPC and NDJSON.
- Writing: `sink_parquet`, `sink_csv`, `sink_ipc` and `sink_ndjson`, for a `DataFrame` as well as a `LazyFrame`, and `write_parquet`. The other `write_*` functions write local files only.

Credentials can come from ambient environment variables (`AWS_ACCESS_KEY_ID`, `GOOGLE_SERVICE_ACCOUNT`, `AZURE_STORAGE_ACCOUNT`, ...) or an explicit `storage_options::Dict{<:AbstractString,<:AbstractString}`:

```julia
storage_options = Dict(
    "aws_endpoint_url" => "http://localhost:9000",
    "aws_access_key_id" => "minioadmin",
    "aws_secret_access_key" => "minioadmin",
    "aws_region" => "us-east-1",
    "aws_allow_http" => "true",
)
df = collect(scan_parquet("s3://my-bucket/data.parquet"; storage_options))
sink_parquet(df, "s3://my-bucket/out.parquet"; storage_options)
```

See the [Polars cloud storage documentation](https://docs.pola.rs/user-guide/io/cloud-storage/) for the full list of supported `storage_options` keys. Remote files are cached locally according to `POLARS_FILE_CACHE_TTL` (seconds), and cloud I/O runs on Polars' internal async runtime.

## Bulk `Series` export

```@docs
read_series
```

Materializes a [`Series`](@ref) into a native Julia `Vector` in one pass. When `zerocopy = true` and the column is fixed-width numeric with no nulls, the returned vector aliases the Polars buffer directly; for all other columns a normal copy is returned.

!!! warning "`zerocopy` aliases memory"
    Treat any array returned with `zerocopy = true` as read-only. Mutating it corrupts the underlying `Series`.
