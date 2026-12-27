# The tables of https://github.com/duckdblabs/db-benchmark, as its groupby-datagen.R and join-datagen.R make them.
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""data_dbbench.py <small|full>"""
import os, sys
import numpy as np, polars as pl

rows, keys, join_rows = (1_000_000, 100, 1_000_000) if sys.argv[1] == "small" else (100_000_000, 100, 10_000_000)
r = np.random.default_rng(108); share = 0.05  # of the keys and values are null

def text(column, digits): return pl.format("id{}", pl.col(column).cast(pl.String).str.zfill(digits)).alias(column)

os.makedirs("groupby", exist_ok=True)
highest = {"id1": keys, "id2": keys, "id3": rows // keys, "id4": keys, "id5": keys, "id6": rows // keys, "v1": 5, "v2": 15}
lost = {c: (r.choice(highest[c], int(highest[c] * share), replace=False) + 1).tolist() for c in highest if c[0] == "i"}
step = min(rows, 5_000_000)
for part in range(rows // step):
    d = pl.DataFrame({c: r.integers(1, high + 1, step, dtype=np.int32) for c, high in highest.items()} | {"v3": np.round(r.uniform(0, 100, step), 6)})
    d = d.with_columns([pl.when(~pl.col(c).is_in(k)).then(c).alias(c) for c, k in lost.items()])
    d = d.with_columns([pl.when(pl.Series(r.uniform(size=step) >= share)).then(c).alias(c) for c in ("v1", "v2", "v3")])
    d.with_columns(text("id1", 3), text("id2", 3), text("id3", 10)).write_csv(f"groupby/{part:02}.csv")

os.makedirs("join", exist_ok=True)
def split(n):  # keys that both sides have (90 %), that only x has, and that only the other table has
    k = r.permutation(int(n * 1.1)) + 1; return k[: int(n * 0.9)], k[int(n * 0.9) : n], k[n:]
def fill(k, n): return r.permutation(np.concatenate([k, r.choice(k, n - len(k))]))
def write(name, ids, value):
    n = len(next(iter(ids.values()))); d = pl.DataFrame({c: k.astype(np.int32) for c, k in ids.items()})
    d = d.with_columns(pl.Series(value, np.round(r.uniform(0, 100, n), 6).astype(np.float32)))
    d.with_columns([pl.format("id{}", c).alias(f"id{int(c[2]) + 3}") for c in ids]).write_parquet(f"join/{name}.parquet")
sizes = [max(join_rows // 10**6, 10), join_rows // 10**3, join_rows]
x, y = zip(*[(np.concatenate([both, left]), np.concatenate([both, right])) for both, left, right in map(split, sizes)])
write("x", {"id1": fill(x[0], join_rows), "id2": fill(x[1], join_rows), "id3": x[2]}, "v1")
write("small", {"id1": y[0]}, "v2")
write("medium", {"id1": fill(y[0], len(y[1])), "id2": y[1]}, "v2")
write("big", {"id1": fill(y[0], join_rows), "id2": fill(y[1], join_rows), "id3": y[2]}, "v2")
