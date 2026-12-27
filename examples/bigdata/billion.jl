# The one billion row challenge: the lowest, mean and highest temperature of each station
include("bench.jl")
t = col("column_2")
rows = scan_csv("billion/*.txt"; separator = ';', has_header = false)
stations = group_by(rows, col("column_1") |> alias("station"))
bench("billion", sort(agg(stations, min(t) |> alias("min"), mean(t) |> alias("mean"), max(t) |> alias("max"), len() |> alias("n")), "station"))
