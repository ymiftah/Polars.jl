# The group-by and join questions of https://github.com/duckdblabs/db-benchmark, as dbbench.jl.
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
from bench import bench, pl
v1, v2, v3 = pl.col("v1"), pl.col("v2"), pl.col("v3")

x = pl.scan_ipc("groupby.arrow")
bench("group_1", x.group_by("id1").agg(v1.sum()))
bench("group_2", x.group_by("id1", "id2").agg(v1.sum()))
bench("group_3", x.group_by("id3").agg(v1.sum(), v3.mean()))
bench("group_4", x.group_by("id4").agg(v1.mean(), v2.mean(), v3.mean()))
bench("group_5", x.group_by("id6").agg(v1.sum(), v2.sum(), v3.sum()))
bench("group_6", x.group_by("id4", "id5").agg(v3.median().alias("median"), v3.std().alias("std")))
bench("group_7", x.group_by("id3").agg((v1.max() - v2.min()).alias("range")))
bench("group_8", x.drop_nulls("v3").group_by("id6").agg(v3.top_k(2)).explode("v3", empty_as_null=True))
bench("group_9", x.group_by("id2", "id4").agg((pl.corr("v1", "v2") ** 2).alias("r2")))
bench("group_10", x.head(25_000_000).group_by("id1", "id2", "id3", "id4", "id5", "id6").agg(v3.sum(), pl.len().alias("n")))

x, small, medium, big = [pl.scan_parquet(f"join/{t}.parquet") for t in ("x", "small", "medium", "big")]
bench("join_1", x.join(small, on="id1"))
bench("join_2", x.join(medium, on="id2"))
bench("join_3", x.join(medium, on="id2", how="left"))
bench("join_4", x.join(medium, on="id5"))
bench("join_5", x.join(big, on="id3"))
