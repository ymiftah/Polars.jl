# A year of weather from a public bucket: Parquet files in a folder for each element, read without an account
include("bench.jl")
options = Dict("aws_skip_signature" => "true", "aws_region" => "us-east-1")
year = scan_parquet("s3://noaa-ghcn-pds/parquet/by_year/YEAR=2020/**/*.parquet"; hive_partitioning = true, storage_options = options)
days = group_by(filter(year, is_in(col("ELEMENT"), ["TMAX", "TMIN"])), "ELEMENT")
bench("s3_weather", sort(agg(days, len() |> alias("n"), mean(col("DATA_VALUE")) / 10 |> alias("celsius"), n_unique(col("ID")) |> alias("stations")), "ELEMENT"))
