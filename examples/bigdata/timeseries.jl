# Trades and quotes of 500 symbols
include("bench.jl")
quotes, trades = scan_parquet("timeseries/quotes.parquet"), scan_parquet("timeseries/trades.parquet")
price, size_, symbol = col("price"), col("size"), "symbol"

# The last quote before each trade, if it isn't older than 5 seconds
middle = (col("bid") + col("ask")) / 2
quoted = join_asof(trades, quotes, "time"; by = [symbol], check_sortedness = false, tolerance = "5s")
bench("ts_asof", sort(agg(group_by(quoted, symbol), len() |> alias("n"), count(col("bid")) |> alias("matched"), mean(price - middle) |> alias("slippage")), symbol))

bars = agg(
    group_by_dynamic(trades, "time", [symbol]; every = "1h"),
    first(price) |> alias("open"), max(price) |> alias("high"), min(price) |> alias("low"), last(price) |> alias("close"),
    sum(size_) |> alias("volume"), sum(price * size_) / sum(size_) |> alias("vwap"),
)
bench("ts_bars", sort(bars, symbol, "time"))

windows = agg(rolling(trades, "time", [symbol]; period = "10m"), mean(price) |> alias("mean"), len() |> alias("n"))
bench("ts_rolling", sort(agg(group_by(windows, symbol), mean(col("mean")), max(col("n")) |> alias("busiest")), symbol))

changes = with_columns(trades, over(diff(price), symbol) |> alias("change"), over(cum_sum(size_), symbol) |> alias("total"))
bench("ts_over", sort(agg(group_by(changes, symbol), std(col("change")), max(col("total"))), symbol))
