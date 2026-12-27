"""What the cases share, as bench.jl."""
import atexit, os, resource, time
import polars as pl

def bench(name, query, engine="streaming"):
    start = time.time(); df = query.collect(engine=engine)
    print(f"{name:12}{time.time() - start:8.2f} s {df.height:10} rows", flush=True)
    if df.height > 200_000:
        numbers = [n for n in df.columns if df[n].dtype.is_numeric()]
        df = df.select(pl.len().alias("rows"), pl.col(numbers).cast(pl.Float64).sum(), pl.all().null_count().name.prefix("nulls_"))
    os.makedirs("out/py", exist_ok=True); df.write_parquet(f"out/py/{name}.parquet")

atexit.register(lambda: print("peak memory", round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 2**20, 2), "GB"))
