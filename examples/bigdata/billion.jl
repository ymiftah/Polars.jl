# The one billion row challenge: the lowest, mean and highest temperature of each station
include("bench.jl")
t = col("t")
stations = group_by(scan_csv("billion/*.txt"; separator = ';', has_header = false, new_columns = ["station", "t"]), "station")
bench("billion", sort(agg(stations, min(t) |> alias("min"), mean(t) |> alias("mean"), max(t) |> alias("max"), len() |> alias("n")), "station"))
