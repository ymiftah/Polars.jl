from bench import bench, pl
t = pl.col("t")
stations = pl.scan_csv("billion/*.txt", separator=";", has_header=False, new_columns=["station", "t"]).group_by("station")
bench("billion", stations.agg(t.min().alias("min"), t.mean().alias("mean"), t.max().alias("max"), pl.len().alias("n")).sort("station"))
