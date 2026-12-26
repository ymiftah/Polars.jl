# Polars cookbook, chapter 11: cloud sources. No accounts or network: options are checked in the source and docs only.

ran("c11-01", Polars.version())
skip("c11-02", "service", "read_csv(\"s3://...\"): supported (read_csv goes through scan_csv, which takes s3 paths and storage_options)")
skip("c11-03", "service", "s3fs file handle; Polars.jl: write_parquet(\"s3://...\", df) or sink_parquet(df, path; storage_options); write_parquet(io, df) takes any IO")
skip("c11-04", "service", "scan_parquet(path; storage_options = Dict(\"aws_access_key_id\" => ..)) is the same")
skip("c11-05", "service", "s3fs with key/secret; Polars.jl: sink_parquet(df, path; storage_options)")
# pyarrow dataset + filter: Polars.jl scans the object itself. The query is checked on the local file.
titanic = "../data/titanic_dataset.csv"
ran("c11-06", collect(filter(scan_csv(titanic), col("Age") <= 30)); note = "local file instead of S3")
ran("c11-07")
skip("c11-08", "service", "read_csv(\"az://...\"; storage_options)")
skip("c11-09", "service", "adlfs; sink_parquet to az:// with storage_options")
skip("c11-10", "service", "scan_parquet az://")
skip("c11-11", "service", "pyarrow dataset; scan_parquet az:// + filter")
skip("c11-12", "service", "environment variables are read by the Rust object store")
skip("c11-13", "service", "read_csv az:// with storage_options")
ran("c11-14")
skip("c11-15", "service", "read_csv gs://")
skip("c11-16", "service", "storage_options 'token' is an fsspec key; the Rust keys are google_service_account etc.")
skip("c11-17", "service", "service account dictionary as storage_options is fsspec-specific; reading a JSON file into a Dict is not Polars")
skip("c11-18", "service", "gcsfs; sink_parquet to gs://")
skip("c11-19", "service", "gcsfs with token")
skip("c11-20", "service", "scan_parquet gs:// + filter")
ran("c11-21")
gap("c11-22", "read_database_uri (connectorx/ADBC): Polars.jl has no database reader"; workaround = "a Julia DB package giving a Tables.jl table, then DataFrame(table); not tested")
skip("c11-23", "service", "BigQuery client; from_arrow corresponds to DataFrame(Arrow.Table) / DataFrame(tables_source)")
t = read_csv(titanic)
io = IOBuffer()
write_csv(io, t)
skip("c11-24", "service", "BigQuery upload; write_csv(io::IO, df) into a buffer works ($(position(io)) bytes)")
ran("c11-25")
gap("c11-26", "read_database_uri(engine = \"adbc\")"; workaround = "a Julia DB package + DataFrame(table); not tested")
skip("c11-27", "service", "Snowflake connector")
gap("c11-28", "read_database(query, connection)"; workaround = "DataFrame(DBInterface.execute(conn, query)); not tested")

# reading from memory (what a user would do with bytes downloaded by another package, e.g. AWSS3.jl)
for (name, f) in (("read_csv", read_csv), ("read_parquet", read_parquet), ("read_ipc", read_ipc), ("read_json", read_json), ("read_ndjson", read_ndjson))
    try
        f(IOBuffer("a\n1\n")); println(name, "(::IOBuffer) ok")
    catch e
        println(name, "(::IOBuffer): ", first(sprint(showerror, e), 90))
    end
end
