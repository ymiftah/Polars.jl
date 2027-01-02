# Polars.jl — notes for Claude

A Julia wrapper over the Rust `polars` crate, which is never patched, through a hand-written C ABI. It is built from the commit
of Python Polars 2.2.0, as Python's releases don't come from crates.io.
**The goal: whoever knows Polars from Python can use it with the same confidence.** Where names, defaults or
results differ from Python, it is a decision, and the docstring says so.

A call goes `src/**/*.jl` → `src/api/generated.jl` (`@ccall`s, generated) → `c-polars/src/*.rs`
(`extern "C"`, opaque pointers) → `polars`. Eager functions are `collect ∘ op ∘ lazy`, so add to the lazy
path and get the eager one free. The Rust side does the minimum: unwrap, call polars, box the result.

## Map

### `src/` — one file per concern, as in py-polars

| Path | What is in it |
|---|---|
| `Polars.jl` | includes, exports, `PolarsError` |
| `api/generated.jl` | the bindings. **Generated: never edit** |
| `handles.jl`, `arguments.jl` | ownership of Rust objects; how Julia values become C arguments (table at the top) |
| `macros.jl` | `@wrap_simple_ops`, `@wrap_expr_method`, `@curry`: the header says which one to use |
| `dataframe.jl`, `lazyframe.jl`, `series.jl`, `value.jl` | the types, display, reading values. `lazyframe.jl` also runs queries: `collect`, `explain` |
| `batches.jl` | `collect_batches`, `sink_batches`: a result in parts, while the query runs |
| `select.jl`, `sort.jl`, `group_by.jl`, `join.jl`, `reshape.jl`, `verbs.jl`, `describe.jl` | functions on frames. `verbs.jl` is for what fits nowhere else |
| `query_options.jl`, `frame_functions.jl`, `series_functions.jl` | `QueryOptFlags`, `set_engine_affinity`; less common functions of frames; the functions of expressions for a `Series`, made for all of them at once |
| `indexing.jl`, `hints.jl` | `df[rows, columns]`; "write this instead" for code as in Python or DataFrames.jl |
| `expr/{expr,operators,cast,functions}.jl` | the type and most functions; `==`, `+`; `cast`; `when`, `fold`, `*_horizontal` |
| `expr/{statistics,rolling,ranges,udf}.jl` | `mean`, `rank`, `ewm_*`; `rolling_*`; `datetime`, `date_range`; `map_batches`, `map_elements` |
| `expr/{string,datetime,list,array,struct,categorical,binary,map,selectors,meta}.jl` | `Strings`, `Dt`, `Lists`, `Arrays`, `Structs`, `Categoricals`, `Binaries`, `Maps`, `Selectors`, `Polars.Meta` |
| `io/*.jl` | one file per format; `common.jl` has what they share, `overwrite.jl` puts files in place, `partition.jl` is `PartitionByKey`, `encoding.jl` is for CSV files not in UTF-8 |
| `arrow/{write,read,schema}.jl` | Julia → polars (Arrow.jl), polars → Julia (our own reader), types |
| `workload.jl` | what is precompiled |

### The rest

| Path | What is in it |
|---|---|
| `c-polars/src/` | `expr/` and `io/` are divided as in `src/`. `lazyframe.rs`, `dataframe.rs`, `group_by.rs`, `join.rs`, `series.rs`, `value.rs`, `types.rs` (enums, handles), `lib.rs` (errors, `guard_error`, `expr_fn!`), `ffi_util.rs` (reading arguments), `tests/` (memory safety) |
| `c-polars/src/{query,udf,batches,memory}.rs` | running a query on another thread, Julia functions, a result in parts, memory in use. `io/sink_file.rs` has the files of a sink |
| `c-polars/include/polars.h` | **generated** by `c-polars/regen_header.sh` |
| `c-polars/check_*.py`, `stage_licenses.py` | header against Rust, the released library and the bindings; missing `guard_error`s; the licenses that go into a release |
| `gen/` | `generate.jl` makes `src/api/generated.jl`; `prologue.jl` finds the library |
| `ext/` | CategoricalArrays, StatsBase, TimeZones |
| `test/` | mirrors `src/`. A new file goes into `runtests.jl`. `fixtures.jl` has helpers (`values_of`, `columns_of`, `same_frame`): look there first; `smoke.jl` runs with the released library too. No data files: write them into a `mktempdir()` |
| `docs/src/` | user guide, reference (list a new function there), `limitations.md`, `developer.md` (releases, concurrency) |
| `examples/` | two books and benchmarks, ported and compared with Python |
| `.github/workflows/` | `Tests.yml`, `Release-libpolars.yml` (with `publish` off, it only builds and tests a branch) |
| `Artifacts.toml` | the released library that users get |
| `plans/` | local notes, ignored by git; a plan has a `## Status` line |

## Commands

```bash
cd c-polars && cargo build -j 4            # -j 1 if dependencies are rebuilt: they need a lot of memory
c-polars/regen_header.sh                   # after a change of an `extern "C"` function, then:
julia --project=gen gen/generate.jl && runic -i src/api/generated.jl
python3 c-polars/check_header_drift.py     # also with --released, --arrow, --lib PATH
python3 c-polars/check_panic_guards.py
julia --project -e 'import Pkg; Pkg.test()'
```

Julia uses `c-polars/target/release`, then `debug`, then the artifact. Restart Julia after each `cargo build`,
as the old library stays loaded (with Kaimon: `manage_repl`, `command="restart"`).

## Adding a function

1. See what Python does: signature, defaults, tests (skill `pypolars-test-parity`).
2. Rust: `expr_fn!`, or `try_expr_fn!` if it can fail. Enable its Cargo feature. Regenerate.
3. Julia: a macro of `macros.jl` in the file of its category, and export it unless `Base` or `Polars` has the
   name. By hand, take `expr::ExprLike`, which accepts a `Selector` too. Add the piped form (`@curry`). The
   method for a `Series` is made by itself: see the top of `series_functions.jl`.
4. Try it live with nulls, NaN, empty frames, wrong types and every option, against Python. Then write tests.
5. Reference page, `differences-from-python.md` if it differs, `CHANGELOG.md`.

**Docstrings** follow the wording of the Rust documentation of the method
(`~/.cargo/git/checkouts/polars-*/*/crates/`), not Python's. What differs here is a `Note:` paragraph. They are
for callers: no FFI, ownership or "why it is implemented so", which belongs in a comment.

**Examples in docs and docstrings use `|>` for expressions**: `col("x") |> sum |> over("g")`, not
`over(sum(col("x")), "g")`. Only what has no piped form (`round(expr, 2)`, `quantile(expr, 0.5)`) is a call. Frames use `@chain`.

## Gotchas: the C ABI

- **`main` runs with the released library until the next release.** Never change the arguments of a released C
  function, or a struct or enum it uses: the call would crash instead of failing. Add a new function, and call
  it only where it is needed. A user gets "could not load symbol" until libpolars is released. Once it is, delete
  the old function if nothing calls it anymore.
- **A panic across `extern "C"` kills Julia.** Whatever can fail returns `*const polars_error_t`, gives its
  result through `out`, and has `guard_error` in its own body. No `unwrap` or `expect`. A function that returns
  a handle or a number has no way to report an error, so it must not be able to panic.
- **Without its Cargo feature, a polars function panics** (`activate 'X' feature`, or `unreachable!()`). A
  feature of `polars` isn't always one of its sub-crates: `cargo tree -e features -i <crate>`. That it builds
  proves nothing: run every option.
- **Constructors return a new handle; mutators change theirs in place**, so Julia clones first. A finalizer
  frees each handle.
- **Pass Julia values to a binding as they are.** Strings go through `_str(s)...` (pointer and length in bytes:
  `ncodeunits`, not `length`), several names through `_names(x)...`, optional numbers through `Nullable(x)`,
  lengths of time through `_str(_duration_string(x))...`. The table is in `arguments.jl`.
- **Bindings throw a `PolarsError` by themselves.** Only those with a callback, without an `out` or with a
  second result return the error, for `polars_error(err)`: see `check_errors` in `gen/generate.jl`.
- **Julia collects garbage during a call** (`gc_safe`): a pointer made by hand needs `GC.@preserve` until the
  call returns, and a hand-made `ccall` needs `gc_safe = true`, or it can hang.
- **The macros check the number of arguments, not their order.** `log(base, x)` was reversed for a while. Test
  with arguments that can't be swapped.
- An enum is a `c_enum!` in Rust and a `cconvert` method with its `Symbol`s in `arguments.jl`.
- The compiler is a pinned nightly (`c-polars/rust-toolchain`), the one of the polars release. Change both
  together, and expect a full rebuild.

## Gotchas: behaviour

- **A string is a column or a value, as in Python**: a value next to `+` and in comparisons, in `fill_null` and
  as the start of `fold`, a column next to other operators, in `select`, `over`, `when` and in place of a
  number (`Lists.get(x, "index")`: annotate it `::ColumnOrValue` for the macros). As a literal there, polars
  silently takes it for a null.
- **An `Int64` or `Float64` is a literal without a type**, as in Python. Where our own code relies on the type,
  use `_int64_literal`.
- **Brackets count from 1, functions from 0**, with -1 for the last. Pass positions to polars as they are and
  write "counting from 0" in the docstring.
- **Casts are strict**, as in Python. Those we make ourselves for literals are not: pass `strict = false`.
- **Division is Julia's**: `/` is true division, `÷` and `%` round toward zero, `fld` and `mod` down.
- **`DateTime` is `:us` everywhere**, as in Python, though Arrow.jl would take `:ms`. Decimals go to polars
  with 38 digits. With other choices, polars silently gives nulls.
- **Reading doesn't use Arrow.jl**, which fails on the Categorical and all-null columns of polars.
- **Bugs of polars 0.55 have workarounds**: `rle`, `cumulative_eval`, `merge_sorted`, all sinks and others.
  `grep -rn "polars 0.55" c-polars/src src test` finds them. See which can go when upgrading polars.
- **A `LazyFrame` runs on the streaming engine, a `DataFrame` on the in-memory one** (`_collect_eager`), as in Python. The
  first keeps the order of the rows only where the query asks for it, and the last digit of a sum of floats can change from
  run to run: sort, or compare with `≈`, in tests of lazy queries.
- **Sinks**: a write that fails leaves nothing behind and doesn't touch the old file. polars' tasks can outlive
  the query, so `io/sink_file.rs` opens the files and closes them when the query is over.
- **Queries with Julia functions run on polars' threads.** Don't add another way to run a query without reading
  the headers of `query.rs` and `udf.rs`, and "Memory management & concurrency" in `developer.md`: the usual result is a hang.
- **Handles aren't thread-safe.**
- **An extension can only add methods**, never replace one: its hook in `src/` has a method for any argument, and the
  extension adds a narrower one (`_zoned_type` in `arrow/schema.jl`).
- CSV scans have no `hive_partitioning`, and IPC scans can't ignore extra columns: limits of polars.

## Gotchas: Windows

- An open file can't be replaced, and stays until it is closed. Close it before removing or renaming it.
- `ispath` doesn't follow links there: use `ispath(stat(path))`.
- polars returns paths with `/`: compare with `polars_path(path)` in tests, and make URIs with `file_uri(path)`.
- No `*`, `?`, `:` or a final `.` in file names. `a` and `A` are the same file, also on macOS.

## CI and releases

- Each test job builds its own library, so a green one doesn't show that `main` works for users. The `artifact`
  job does, with `smoke.jl` and the released library.
- Lint runs `pre-commit` (runic, rustfmt) and checks that the generated files are up to date.
- JET has its own job and environment, `test/jet/`, with a fixed version of Julia and of JET.
- Never skip a test to get a green run. `@test_broken` is for a bug of polars, with a comment that names it.
- A new library has two steps, and users of `main` lack its functions in between, so keep that short: merge the
  new version in `c-polars/Cargo.toml` and run **Release libpolars** from `main`; then merge its
  `Artifacts.toml` with the version in `Project.toml` and the changelog. Details are in `developer.md`.
- Breaking changes are fine if `CHANGELOG.md` says how to get the old behaviour back.
