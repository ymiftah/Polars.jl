"""data.py <case> <small|full>: makes the data of billion, timeseries or events."""
import json, multiprocessing, os, random, sys
import numpy as np, polars as pl

def billion(part, small):
    """Station and temperature, as https://github.com/gunnarmorling/1brc has them. stations.csv is from there."""
    r = np.random.default_rng(1); lines = [l.split(";")[0] for l in open("../stations.csv", encoding="utf8") if l[0] != "#"]
    names = pl.Series(r.choice(sorted(set(lines)), 413, replace=False)); means = r.uniform(-10, 30, 413)
    r = np.random.default_rng(100 + part); step = 500_000 if small else 5_000_000
    with open(f"billion/{part}.txt", "wb") as f:
        for _ in range(5 if small else 50):
            i = r.integers(0, 413, step); t = np.round(r.normal(means[i], 10), 1).clip(-99.9, 99.9)
            pl.DataFrame({"station": names.gather(i), "t": t}).write_csv(f, include_header=False, separator=";", float_precision=1)

def timeseries(part, small):
    """Quotes (part 0) and trades (part 1) of 500 symbols in five days."""
    if part > 1: return
    n = [50_000_000, 10_000_000][part] // (100 if small else 1); r = np.random.default_rng(part + 1)
    time = np.datetime64("2024-01-02T09:30:00", "us") + np.sort(r.integers(0, 5 * 86_400_000_000, n)).astype("timedelta64[us]")
    d = pl.DataFrame({"time": time, "symbol": pl.Series([f"S{i:03}" for i in range(500)]).gather(r.integers(0, 500, n))})
    if part == 0:
        bid = 100 + np.cumsum(r.normal(0, 0.001, n))
        d.with_columns(pl.Series("bid", np.round(bid, 3)), pl.Series("ask", np.round(bid + r.uniform(0.01, 0.05, n), 3))).write_parquet("timeseries/quotes.parquet")
    else:
        d.with_columns(pl.Series("price", np.round(r.normal(100, 2, n), 3)), pl.Series("size", r.integers(1, 1000, n))).write_parquet("timeseries/trades.parquet")

def events(part, small):
    """Nested logs like those of GitHub: a struct in each row, a list of structs in some, and missing parts."""
    r = random.Random(part)
    with open(f"events/{part}.ndjson", "w", encoding="utf8") as f:
        for i in range(5_000 if small else 500_000):
            kind = r.choice(["PushEvent", "WatchEvent", "IssuesEvent", "PullRequestEvent"])
            commits = [{"sha": f"{r.getrandbits(64):x}", "message": f"fix {j}", "size": r.randint(1, 500)} for j in range(r.randint(0, 5))]
            event = {
                "id": str(part * 10**7 + i), "type": kind,
                "actor": {"id": r.randint(1, 100_000), "login": f"üser{r.randint(1, 100_000)}"},
                "repo": {"id": r.randint(1, 50_000), "name": f"o/r{r.randint(1, 50_000)}"},
                "created_at": f"2024-01-{r.randint(1, 28):02}T{r.randint(0, 23):02}:{r.randint(0, 59):02}:{r.randint(0, 59):02}Z",
                "payload": {"commits": commits} if kind == "PushEvent" else {"action": r.choice(["opened", "closed", None])},
            }
            f.write(json.dumps(event, ensure_ascii=False) + "\n")

if __name__ == "__main__":
    case, small = sys.argv[1], sys.argv[2] == "small"; os.makedirs(case, exist_ok=True)
    with multiprocessing.get_context("spawn").Pool(4) as pool: pool.starmap(globals()[case], [(part, small) for part in range(4)])
