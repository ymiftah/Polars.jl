# IO

Polars provides both eager (`read_*` / `write_*`) and lazy/streaming (`scan_*` / `sink_*`) I/O across Parquet, CSV, IPC (Arrow/Feather), JSON, and NDJSON, as well as direct cloud storage support.

```@setup io-guide
using Polars, Chain
```

| Format | Eager read | Lazy scan | Eager write | Streaming sink |
|---|---|---|---|---|
| Parquet | `read_parquet` | `scan_parquet` | `write_parquet` | `sink_parquet` |
| CSV | `read_csv` | `scan_csv` | `write_csv` | `sink_csv` |
| IPC / Feather | `read_ipc` | `scan_ipc` | `write_ipc` | `sink_ipc` |
| NDJSON | `read_ndjson` | `scan_ndjson` | `write_ndjson` | `sink_ndjson` |
| JSON | `read_json` | — | `write_json` | — |

## Parquet

Parquet is the recommended storage format for Polars: it is columnar, compressed, preserves exact schemas, and supports both projection and predicate pushdown during lazy scans.

```@example io-guide
df = DataFrame((;
    id = [1, 2, 3, 4],
    store = ["Downtown", "Downtown", "Riverside", "Uptown"],
    amount = [10.0, 25.0, 15.0, 30.0],
))

path = tempname() * ".parquet"
write_parquet(path, df)
read_parquet(path)
```

### Lazy scanning

Prefer `scan_parquet` over `read_parquet(...) |> lazy` when working with files on disk. Polars pushes column selections and filters straight into the Parquet reader so unnecessary columns and row groups are never read:

```@example io-guide
@chain scan_parquet(path) begin
    filter(col("amount") > 12.0)
    select("store", "amount")
    collect
end
```

`scan_parquet` also accepts glob patterns and directories of Hive-partitioned Parquet files.

## CSV

Read and write CSV files with `read_csv`, `scan_csv`, `write_csv`, and `sink_csv`. When automatic type inference is not what you want (for example, string codes with leading zeros), pass `schema_overrides`:

```@example io-guide
csv_path = tempname() * ".csv"
write(csv_path, "code,price\n007,1.5\n010,2.5\n")

read_csv(csv_path; schema_overrides = Dict("code" => String))
```

`schema` gives the names and types of all columns instead, so that nothing is inferred. Other options are for files that aren't written as polars expects, such as this one with a line before the header, commas in the numbers, and two ways to say that a value isn't there:

```@example io-guide
write(csv_path, "Exported on Monday\nitem;price\nbolt;1,5\nnut;NA\nscrew;-\n")

read_csv(csv_path; skip_lines = 1, separator = ';', decimal_comma = true, null_values = ["NA", "-"])
```

Files are expected to be in UTF-8. `read_csv` also reads other encodings, such as those that spreadsheet programs often write:

```@example io-guide
write(csv_path, transcode(UInt16, "\ufeffname,price\nCafé,2.5\n"))

read_csv(csv_path; encoding = "utf-16")
```

## Streaming writes (`sink_*`)

Pair a lazy `scan_*` source with a `sink_*` function (`sink_parquet`, `sink_csv`, `sink_ipc`, `sink_ndjson`) to process and write datasets larger than RAM without materializing the full result in memory:

```@example io-guide
out_path = tempname() * ".parquet"

@chain scan_parquet(path) begin
    filter(col("amount") >= 15.0)
    with_columns((col("amount") * 1.1) |> alias("with_tax"))
    sink_parquet(out_path)
end

read_parquet(out_path)
```

### Hive-partitioned sinks

Pass a [`PartitionByKey`](@ref) to `sink_parquet`, `sink_csv`, `sink_ipc` or `sink_ndjson` to write a Hive-partitioned directory layout:

```julia
df = DataFrame((; year = [2023, 2023, 2024], month = [1, 2, 1], value = [10, 20, 30]))
sink_parquet(df, PartitionByKey("/tmp/out"; by = ["year", "month"]))
```

## Cloud storage

These functions accept `s3://`, `gs://` / `gcs://`, `az://` / `abfs://`, `hf://`, and `http(s)://` URIs directly:

- Reading: every `read_*` and `scan_*` function for Parquet, CSV, IPC and NDJSON.
- Writing: `sink_parquet`, `sink_csv`, `sink_ipc` and `sink_ndjson`, for a `DataFrame` as well as a `LazyFrame`, and `write_parquet`. The other `write_*` functions write local files only.

Credentials are picked up from ambient environment variables or passed explicitly via `storage_options`:

```julia
storage_options = Dict(
    "aws_endpoint_url" => "http://localhost:9000",
    "aws_access_key_id" => "minioadmin",
    "aws_secret_access_key" => "minioadmin",
    "aws_region" => "us-east-1",
    "aws_allow_http" => "true",
)

df = collect(scan_parquet("s3://my-bucket/data.parquet"; storage_options))
```

See [Input/output](@ref) in the API reference for the complete list of format options and cloud storage details.
