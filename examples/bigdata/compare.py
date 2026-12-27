"""python compare.py: compares the results in out/jl with those in out/py."""
import glob, os, sys
import polars as pl
from polars.testing import assert_frame_equal

# These round sums of money to a cent. One that ends in half a cent goes either way, from run to run in Python alone too.
CENTS = {f"pdsh_q{i}.parquet" for i in (9, 10, 11, 15, 19, 22)}

def differs(a, b, abs_tol=1e-6, **options):
    try: assert_frame_equal(a, b, rel_tol=1e-9, abs_tol=abs_tol, **options)
    except AssertionError as e: return " ".join(str(e).split())[:300]

bad = 0
for path in sorted(glob.glob("out/jl/*.parquet")):
    name = os.path.basename(path)
    if not os.path.exists(f"out/py/{name}"): print(f"{name[:-8]:12} no Python result"); bad += 1; continue
    a, b = pl.read_parquet(path), pl.read_parquet(f"out/py/{name}")
    if not differs(a, b): result = "same"
    elif not differs(a, b, check_row_order=False): result = "same rows, in another order (none defined, or a tie)"
    elif name in CENTS and not differs(a, b, abs_tol=0.0101): result = "same but for a cent, from rounding half a cent"
    else: result = "DIFFERENT: " + differs(a, b); bad += 1
    print(f"{name[:-8]:12} {result}")
sys.exit(bad > 0)
