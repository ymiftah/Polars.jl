from bench import bench, pl
t = pl.col("column_2")
stations = pl.scan_csv("billion/*.txt", separator=";", has_header=False).group_by(pl.col("column_1").alias("station"))
bench("billion", stations.agg(t.min().alias("min"), t.mean().alias("mean"), t.max().alias("max"), pl.len().alias("n")).sort("station"))
