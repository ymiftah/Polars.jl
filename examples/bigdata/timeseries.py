from bench import bench, pl
quotes, trades = pl.scan_parquet("timeseries/quotes.parquet"), pl.scan_parquet("timeseries/trades.parquet")
price, size, symbol = pl.col("price"), pl.col("size"), "symbol"

middle = (pl.col("bid") + pl.col("ask")) / 2
quoted = trades.join_asof(quotes, on="time", by=symbol, check_sortedness=False, tolerance="5s")
bench("ts_asof", quoted.group_by(symbol).agg(pl.len().alias("n"), pl.col("bid").count().alias("matched"), (price - middle).mean().alias("slippage")).sort(symbol))

bars = trades.group_by_dynamic("time", every="1h", group_by=symbol).agg(
    price.first().alias("open"), price.max().alias("high"), price.min().alias("low"), price.last().alias("close"),
    size.sum().alias("volume"), ((price * size).sum() / size.sum()).alias("vwap"),
)
bench("ts_bars", bars.sort(symbol, "time"))

windows = trades.rolling("time", period="10m", group_by=symbol).agg(price.mean().alias("mean"), pl.len().alias("n"))
bench("ts_rolling", windows.group_by(symbol).agg(pl.col("mean").mean(), pl.col("n").max().alias("busiest")).sort(symbol))

changes = trades.with_columns(price.diff().over(symbol).alias("change"), size.cum_sum().over(symbol).alias("total"))
bench("ts_over", changes.group_by(symbol).agg(pl.col("change").std(), pl.col("total").max()).sort(symbol))
