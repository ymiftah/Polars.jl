from bench import bench, pl
options = {"aws_skip_signature": "true", "aws_region": "us-east-1"}
year = pl.scan_parquet("s3://noaa-ghcn-pds/parquet/by_year/YEAR=2020/**/*.parquet", hive_partitioning=True, storage_options=options)
days = year.filter(pl.col("ELEMENT").is_in(["TMAX", "TMIN"])).group_by("ELEMENT")
bench("s3_weather", days.agg(pl.len().alias("n"), (pl.col("DATA_VALUE").mean() / 10).alias("celsius"), pl.col("ID").n_unique().alias("stations")).sort("ELEMENT"))
