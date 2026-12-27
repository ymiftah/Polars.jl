"""pdsh.py <scale> <clone of polars-benchmark> [engine]: its queries on the same files."""
import importlib, os, sys
scale, clone, *engine = sys.argv[1:]; os.environ["SCALE_FACTOR"] = scale; sys.path.insert(0, clone)
from bench import bench, pl
tables = {n: pl.scan_parquet(f"tpch/{n}.parquet") for n in "customer lineitem nation orders part partsupp region supplier".split()}
for i in range(1, 23): bench(f"pdsh_q{i}", importlib.import_module(f"queries.polars.q{i}").q(**tables), *engine)
