# The group-by and join questions of https://github.com/duckdblabs/db-benchmark, written again in Julia.
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
include("bench.jl")
v1, v2, v3 = col("v1"), col("v2"), col("v3")

step("CSV to an Arrow file") do
    integers = [cast(col(n), Int32) for n in ("id4", "id5", "id6", "v1", "v2")]
    sink_ipc(with_columns(scan_csv("groupby/*.csv"), integers...), "groupby.arrow")
end
x = scan_ipc("groupby.arrow")
bench("group_1", agg(group_by(x, "id1"), sum(v1)))
bench("group_2", agg(group_by(x, "id1", "id2"), sum(v1)))
bench("group_3", agg(group_by(x, "id3"), sum(v1), mean(v3)))
bench("group_4", agg(group_by(x, "id4"), mean(v1), mean(v2), mean(v3)))
bench("group_5", agg(group_by(x, "id6"), sum(v1), sum(v2), sum(v3)))
bench("group_6", agg(group_by(x, "id4", "id5"), median(v3) |> alias("median"), std(v3) |> alias("std")))
bench("group_7", agg(group_by(x, "id3"), max(v1) - min(v2) |> alias("range")))
bench("group_8", explode(agg(group_by(drop_nulls(x, ["v3"]), "id6"), top_k(v3, 2)), ["v3"]))
bench("group_9", agg(group_by(x, "id2", "id4"), cor(v1, v2)^2 |> alias("r2")))
# Nearly every row is a group of its own: 100 million don't fit into 15 GB, in Python neither.
bench("group_10", agg(group_by(head(x, 25_000_000), "id1", "id2", "id3", "id4", "id5", "id6"), sum(v3), len() |> alias("n")))

x, small, medium, big = [scan_parquet("join/$t.parquet") for t in ("x", "small", "medium", "big")]
bench("join_1", innerjoin(x, small, "id1"))
bench("join_2", innerjoin(x, medium, "id2"))
bench("join_3", leftjoin(x, medium, "id2"))
bench("join_4", innerjoin(x, medium, "id5"))
bench("join_5", innerjoin(x, big, "id3"))
