# Developer

This page documents implementation details relevant to people extending or contributing to
Polars.jl itself. None of it is needed to *use* the package — see [Reference](@ref) for that. For
the full architecture and contribution workflow, see
[`CLAUDE.md`](https://github.com/ymiftah/Polars.jl/blob/main/CLAUDE.md) in the repository.

## Architecture

Polars.jl is a hand-written C ABI bridge over the upstream Rust `polars` crate, not a
reimplementation: all query logic runs inside polars itself, and the Julia side only marshals
expressions and frames across the FFI boundary. Eager `DataFrame` operations are implemented
internally as `collect ∘ op ∘ lazy` — i.e. every eager verb builds a one-step lazy query and
immediately collects it, which is why eager and lazy forms of the same operation always produce
identical results.

## Error handling

Fallible operations cross the FFI boundary through an out-parameter + error-pointer convention:
every fallible C function returns a `*const polars_error_t` (null on success) alongside the real
result. The generated Julia bindings check it and throw a single exception type — `PolarsError`, whose
`message` field is polars' own (Rust-side) error text. Only the names of options and functions that it
recommends are replaced with those of Julia (`_in_julia` in `src/Polars.jl`).

## Distributing the native library

The native `libpolars` is **not** taken from the registered `libpolars_jll`. That JLL is built from
the original upstream repo and exports roughly half the C ABI surface this fork needs, which
surfaces as undefined-symbol failures at `ccall` time rather than at load time. Instead, binaries
are built by the `Release libpolars` workflow, published as GitHub Release assets on this repo, and
pinned by the root `Artifacts.toml`. Pkg fetches artifacts by URL with no registry lookup, so this
works for an unregistered package.

Resolution order lives in `gen/prologue.jl` (pasted verbatim into `src/api/generated.jl`): a local
`cargo build --release`, then `cargo build`, then the artifact, then a clear "build from source"
error on unsupported platforms.

**Any change under `c-polars/` is invisible to outside users until a new release is cut**, since
`Artifacts.toml` pins a fixed tag. Until then, `main` runs with the released library. So a function that
has been released keeps its arguments, and what is new gets a new function: calling a released function
with other arguments crashes Julia, while a missing one is an error that names it. CI checks this with
`python3 c-polars/check_header_drift.py --released`, and runs `test/smoke.jl` with the released library.

A function that another one replaces is still needed until the release that contains the new one. After it, call
only the new one, and delete the old one from `c-polars/`.

To publish a release:

1. Bump `version` in `c-polars/Cargo.toml` — the single source of truth for the artifact version,
   read by the workflow for the tag, tarball names, and download URLs. Merge that.
2. Run the **Release libpolars** workflow from `main`. It builds every target, verifies the exported
   symbol count matches the header, runs `test/smoke.jl` with the library, and publishes tag
   `libpolars-v<version>` with the tarballs. Without its option `publish`, it stops before that, which
   shows whether a branch builds and works on every platform.
3. Take the generated `Artifacts.toml` from the run summary (or the downloadable artifact of the
   same name), commit it, and merge. CI cannot commit it directly: `main` is protected and
   `github-actions[bot]` is not an admin, and a CI-opened PR would never run the required status
   checks because events raised with `GITHUB_TOKEN` do not trigger workflows.

To release a version of the package itself, once it is in the General registry:

1. Bump `version` in `Project.toml`, describe the version in `CHANGELOG.md`, and merge that together with the
   `Artifacts.toml` of the library that it needs.
2. Comment `@JuliaRegistrator register` on the commit, with `Release notes:` and what is in the changelog
   below it. The registry asks for these whenever a version has breaking changes.
3. The `TagBot` workflow adds the tag and the GitHub release when the registry has merged the version.

## Cargo features & build configuration

The library is built with a nightly Rust compiler, as Python Polars is. Polars has its SIMD code behind the
`nightly` feature, which makes a large difference for CSV files. `c-polars/rust-toolchain` names the
compiler, and rustup installs it at the first `cargo build`. It is the one that the used release of Polars
names in its own `rust-toolchain.toml`: when upgrading Polars, take over the new one with it.

Many polars capabilities are gated behind Cargo features. Those that this package uses are in the
`polars` dependency of `c-polars/Cargo.toml`, with comments on the less obvious ones.

## Memory management & concurrency

`DataFrame`, `LazyFrame`, `Series`, `Expr`, and `Value` are thin, unsynchronized wrappers around a
raw pointer, with a Julia finalizer registered to free the underlying Rust allocation. None of them
are safe to share across Julia tasks/threads without external synchronization — give each
task/thread its own handle (`clone()` a `LazyFrame` to fan a query out), or synchronize access
yourself.

The locks of this package's own guard its registries: `LIVE_BORROWED_ARRAYS` (`src/arrow/read.jl`), the
polars buffers that a zero-copy Julia `Vector` still points into, `LIVE_UDFS` (`src/expr/udf.jl`), the
functions that an expression may still call, and the state of each `collect_batches`. Going the other way,
Arrow.jl keeps the buffers it exports alive and has a registry and lock of its own. All protect that
bookkeeping only, not query data.

Finalizers take these locks too. That can't deadlock with a thread that allocates while it holds one: Julia
runs no finalizer on a thread that holds a `ReentrantLock` or a `SpinLock` (both call
`GC.disable_finalizers()`), and a thread that waits for a `SpinLock` stops for the garbage collection of
another. So don't guard such a registry with a lock of another kind.

polars drops an exported array on whichever thread happens to hold the last reference, which calls a
Julia release callback there. Arrow.jl's documentation warns that such a callback on a thread Julia
did not create can deadlock with the garbage collector on Julia 1.12 and 1.13. Queries that call a
Julia function run Julia code on such threads all the time (see below). No deadlock was seen in tens of
thousands of them, with constant garbage collection and on both engines. Keep it in mind if a process
ever hangs in a release callback.

Every call into Rust is made with `gc_safe = true` (`gen/generate.jl` adds it to all the generated
bindings), so Julia can collect garbage while one runs. Otherwise a long query would make every other
Julia thread wait at its next collection. The other side of this is that an object can be freed in the
middle of a call that uses it, unless something keeps it alive: `@ccall` does that for the objects it is
passed, but a raw pointer to one needs a `GC.@preserve` around the whole call.

While a function given to `map_batches` is alive, `collect` runs the query on another thread and waits
for it as a Julia task (`src/lazyframe.jl`, `c-polars/src/query.rs`). polars calls the function on its own
threads, and it hangs if it prints, sleeps or waits for a lock while Julia's main thread is inside a call
into Rust, since only that thread runs the event loop. So don't add another way to run a query that
skips this. A query that a function runs itself, on a thread of polars', is the exception: it makes the
plain call, because waiting as a task there hangs. So does a query in a finalizer, which can't wait as a
task at all.

The threads that run these queries are never ended, as Julia never frees the slot of a thread it has seen.
So there are as many as queries ran at once at the busiest moment. A limit could hang, if the functions of
the running queries wait for a query that has to wait for its turn.

`collect_batches` always runs its query on one of these threads, with functions or without (`src/batches.jl`,
`c-polars/src/batches.rs`). The query waits until its last batch is taken before it hands over the next one. If the
iterator is garbage collected before the end, `polars_batches_destroy` tells the query to stop, or its threads would wait
forever. At exit, all of them are told to, and also when Ctrl-C interrupts any query: polars starts no other one before
all interrupted ones have ended, and one that waits for its reader can't see that it should. polars has 512 threads for
such waiting, and to Julia an iterator is a few bytes, so `collect_batches` collects garbage if many queries wait.

polars also calls the function to find the schema, if there is no `return_type`. Upstream's
`collect_schema` holds a lock meanwhile that all clones of a frame share, so it could block the thread
that the function needs. Call it on `with_own_lock(...)` (`c-polars/src/lazyframe.rs`).

Julia never ends precompiling a package if a thread that it didn't start has run Julia code and lives on.
That is why `map_batches` passes no callback then, and its queries fail. `collect_batches` collects the whole result at
once then, because its own thread could be the last to hold a column of Julia's, and call Julia to free it.

When Julia ends, it runs the finalizers of all objects, also of those that other tasks go on using. So `ENDING` in
`src/handles.jl` makes the finalizers do nothing from then on. If it is a signal that ends Julia, such as Ctrl-C in a
script, its main thread stops wherever it is, and runs the exit hooks and finalizers there. It may have been in the middle
of `free`, or have a lock of ours, which is why `polars_batches_destroy` doesn't wait for a lock for long. Julia's own exit
hooks can still hang there, rarely, with or without polars.

polars' own parallelism (rayon) is independent of Julia's thread pool: it's hard-enabled on the
Rust side for the operations that support it, runs on rayon's own pool sized by
`POLARS_MAX_THREADS` (or the CPU count if unset), and is unaffected by `JULIA_NUM_THREADS`. Running
many polars queries concurrently from separate Julia tasks can oversubscribe the machine.

`read_series(...; zerocopy=true)` returns a `Vector` that directly aliases the polars `Series`'
own memory (no copy) only when the column is fixed-width numeric with no nulls; the caller is
responsible for treating the result as read-only, since mutating it would corrupt the source
`Series`. Outside that precondition, `zerocopy` is silently not honored and a normal copy is
returned instead.

The write direction has its own aliasing: `DataFrame(table)` goes through Arrow.jl
(`src/arrow/write.jl`), which hands polars the memory of a plain numeric `Vector{T}` directly instead
of copying it. Writing to an element of the source `Vector` after constructing the `DataFrame`
changes the `DataFrame` too, and so does an in-place shift such as `popfirst!` or `deleteat!`.
Resizing it (`push!`, `append!`, `resize!`, `empty!`) is memory-safe: the export keeps the `Vector`'s
backing `Memory` alive, so a resize that moves the `Vector` to new storage leaves polars reading the
old storage. It is not guaranteed to leave the `DataFrame` unchanged, though: a resize that stays
within the `Vector`'s current storage (shrinking and then growing again, say `empty!` followed by
`push!`) writes into the very memory polars reads. Treat the source `Vector` as read-only while the
`DataFrame` lives. Every other column is copied, including `Vector{Union{T,Missing}}`, and so is a
`Vector` over memory Julia does not own (from `unsafe_wrap`, or `Mmap`), because a finalizer on it
could free that memory while polars still reads it.

## Start-up time

Most of the time of a first query is Julia compiling this package. `src/workload.jl` has what most
sessions begin with, and runs when the package is precompiled, so that its code is compiled only once. Add
a call there if it is slow the first time, common, and in the released library: until the next release the
package is precompiled with that one.

Code that has the columns of a table in a type can't be compiled in advance, because every table has
others. That is why the names and types of columns are vectors internally (`_names_and_types`), and only
`Tables.schema` and `collect_schema` return a `Tables.Schema`, which has them as type parameters.
To see what a script still compiles, run it with `julia --trace-compile=stderr --trace-compile-timing`.

## I/O internals

A `write_*`/`sink_*` call onto an existing file writes a new file next to it and moves that over the
old one once the query has succeeded (`src/io/overwrite.jl`). polars itself truncates the file at the
start, which loses it if the query then fails. Worse, polars maps its input files into memory, so a
sink onto a file that the same query scans gave an empty file, or killed the process with a `SIGBUS`.
The partitioned sinks do the same for the directory they write to.

CSV scanning has no `hive_partitioning` option, unlike parquet/IPC — not a scope choice but a real
upstream gap: the builder `scan_csv` uses (`polars_lazy::frame::LazyCsvReader`) hardcodes
hive-partitioning off internally with no way to override it.

`allow_missing_columns` (parquet/CSV/IPC scan options) only covers files *missing* a column present
in the reference schema, not files with an *extra* column beyond it — the converse is a separate
`ExtraColumnsPolicy`. The reference schema is whichever file/fragment gets scanned first, so
ordering matters when relying on either option.

`scan_parquet` exposes the converse as `allow_extra_columns`, threading `ExtraColumnsPolicy`
through `UnifiedScanArgs` exactly like the existing `MissingColumnsPolicy` support. `scan_csv` has
no equivalent for the same structural reason as its missing `hive_partitioning`: `LazyCsvReader::
finish()` hardcodes `ExtraColumnsPolicy::Raise` internally with no builder method to override it.
`scan_ipc` has none either, as polars 0.55 ignores the policy for IPC files and raises an error in any
case. The C function has the parameter, so that Julia can use it once polars does.

## API design rationale

`Base.lt` is bound under that qualified name because the bare `lt` collides with an *unexported*
internal `Base` binding. The product aggregation faces the same collision under the name
`product`, so it is instead exposed as `prod` — an exported `Base` name — and resolves unqualified
like `sum`/`mean`.

Functions with more than one argument have a curried form for pipe-based composition, but some —
`log`, `rem`, `replace`, `diff`, `round`, `quantile`, `std`, `var`, `sort`, `unique`, `shuffle` — deliberately
don't. These are names of `Base` or a standard library,
and a curry useful for plain numeric literals would need an untyped argument (e.g. a hypothetical
`log(2)` curry accepting a bare `Int`). Julia always prefers `Base`'s own concrete-type methods
over a package addition, so this wouldn't raise a dispatch *ambiguity* error — but it would still
be real type piracy, claiming argument combinations `Base` currently leaves undefined and silently
changing global `Base` behavior outside this package's own types. A curry typed narrowly to `Expr`
would avoid the piracy but would then only accept already-constructed `Expr`s, defeating the
ergonomic point of currying — so these stay in their full, non-curried form. `dot` is the exception, as what
comes second is a column anyway: `col("x") |> dot(col("y"))`. The error for `expr |> round(2)` says what to
write instead (`_method_hint` in `src/hints.jl`).

`Polars.Meta` is never exported from `Polars`, unlike `Lists`, `Arrays`, `Strings`, `Dt`,
`Structs`, `Categoricals` and `Selectors` — always reached fully qualified as `Polars.Meta.output_name(...)` etc. `Base.Meta` is itself an
*exported* Base submodule, so exporting `Meta` from `Polars` would make plain `using Polars`
immediately ambiguous-error on the bare name `Meta` in the importing module.

## Tests

Each function is tested with the inputs of its tests in py-polars, and with nulls, NaN, empty frames and
columns of the wrong type, as these are where a call goes wrong. That it compiles and gives the right result
once says little: run a new function in a Julia session with all of these first.

`test/smoke.jl` runs with the released library too, since users of `main` have that one until the next
release. `cargo test` in `c-polars` checks the memory safety of the C functions.

`test/aqua.jl` checks with Aqua.jl that no call is ambiguous and that no method takes only types of others, without
exceptions.

[JET.jl](https://github.com/aviatesk/JET.jl) looks for errors that the types already show, such as a call without a
method. Its results change with the version of Julia and of JET, so it isn't part of `Pkg.test()`. The `jet` job of
`Tests.yml` runs it with a fixed one of both, and fails on any report in our code. To run it:

```bash
julia +1.13 --project=test/jet -e 'import Pkg; Pkg.instantiate()'
julia +1.13 --project=test/jet test/jet/jet.jl
```

For another version, change it in `Tests.yml` and in `test/jet/Project.toml`.

A report usually means that Julia can't tell the type of a value. The common causes are a variable that is assigned
twice and used in a closure, and an indexed or stored value of type `Any`: use a second name, or say the type, as in
`agg(gb)::DataFrame`.

A comment with "polars 0.55" marks a workaround for a bug of that version, in the code and in its test. When
upgrading polars, remove each and see whether its test still passes.
