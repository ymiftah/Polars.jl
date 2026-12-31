# c-polars

The C functions that Polars.jl calls: a thin layer in Rust over the `polars` crate, which is used as it is
released. [`CLAUDE.md`](../CLAUDE.md) has a map of the files and the rules for these functions, and the comments
at the top of [`src/lib.rs`](src/lib.rs) say who owns what.

## What you need

- **Rust, through [rustup](https://rustup.rs)**, which installs the nightly toolchain of `rust-toolchain` at the
  first build. That is the one this release of polars is made for: stable doesn't build it, and another nightly
  may not.
- To change a C function: **cbindgen** 0.29.0 (`cargo install cbindgen --version 0.29.0 --locked`), `clang-format`,
  Julia with [Runic](https://github.com/fredrikekre/Runic.jl), and Python 3 for the checks.

## Building

```bash
cd c-polars
cargo build -j 1   # the first time, or after a change of Cargo.toml: the dependencies need a lot of memory
cargo build -j 4   # afterwards
```

Julia uses `target/release` if it exists, then `target/debug`, then the released library. Restart Julia after
each build, as the old library stays loaded.

## Changing a C function

1. Edit `src/`. For a function that makes an expression, use `expr_fn!`, or `try_expr_fn!` if it can fail, and for
   an enum of polars `c_enum!`: see `src/lib.rs`. Don't change the arguments of a function that is in the released
   library: add a new one, and remove the old one after the next release.
2. Regenerate the header and the Julia bindings, which are never edited by hand:

   ```bash
   c-polars/regen_header.sh
   julia --project=gen gen/generate.jl && runic -i src/api/generated.jl
   ```
3. Run the checks, as CI does:

   ```bash
   python3 c-polars/check_header_drift.py             # the header against the sources
   python3 c-polars/check_header_drift.py --released  # and against the released library
   python3 c-polars/check_panic_guards.py             # what can fail has to catch panics
   cd c-polars && cargo fmt && cargo clippy --all-targets -- -D warnings && cargo test
   ```
4. Build the library, restart Julia and run the tests: `julia --project -e 'import Pkg; Pkg.test()'`.

## If it doesn't work

- **"activate 'X' feature", or "entered unreachable code"**: a function of polars needs a feature in
  `Cargo.toml`. `cargo tree -e features -i <crate>` says which ones are on.
- **"`#![feature]` may not be used on the stable release channel"**, or "use of unstable library feature": `cargo`
  isn't using the toolchain of `rust-toolchain`. `rustup show` says which one is active. A `cargo` that isn't from
  rustup ignores that file.
- **A function is missing in Julia, or the old one runs**: restart Julia.
