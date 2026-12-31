# Polars.jl

[![](https://img.shields.io/badge/docs-dev-blue.svg)](https://ymiftah.github.io/Polars.jl/dev/)
[![codecov](https://codecov.io/gh/ymiftah/Polars.jl/graph/badge.svg)](https://codecov.io/gh/ymiftah/Polars.jl)
[![Aqua QA](https://juliatesting.github.io/Aqua.jl/dev/assets/badge.svg)](https://github.com/JuliaTesting/Aqua.jl)
[![tested with JET.jl](https://img.shields.io/badge/%F0%9F%9B%A9%EF%B8%8F_tested_with-JET.jl-233f9a)](https://github.com/aviatesk/JET.jl)

Polars.jl is a Julia wrapper around [Polars](https://github.com/pola-rs/polars), the multithreaded DataFrame library written in Rust.

> **Fork notice:** this is a fork of [pangoraw/Polars.jl](https://github.com/pangoraw/Polars.jl) by
> Paul Berg, who designed the original C ABI bridge and wrapper architecture this package follows.
> Much of the code and documentation in this fork was written with AI assistance and is **still under review**.

## Installation

Polars.jl is not yet registered in the General registry. Install it directly from GitHub:

```julia-repl
pkg> add https://github.com/ymiftah/Polars.jl
```

The native `libpolars` library ships as a prebuilt binary artifact, so no Rust toolchain is needed on supported platforms:

| Platform | Notes |
|---|---|
| `x86_64` Linux (glibc) | requires glibc ≥ 2.34 |
| `aarch64` macOS (Apple Silicon) | macOS ≥ 11 |
| `x86_64` Windows | |

On other platforms, installation succeeds but loading raises an error with instructions to build from source (see [Building the C API](#building-the-c-api) below). A local `cargo build` always takes precedence over the downloaded artifact.

> Polars.jl does **not** use the registered `libpolars_jll`, which is built from the original upstream repo and exposes far fewer C ABI symbols than this fork requires.

## When to use Polars.jl

Julia already has an excellent native DataFrame ecosystem in [DataFrames.jl](https://github.com/JuliaData/DataFrames.jl), which supports arbitrary Julia collection and element types. Polars operates on Apache Arrow columnar memory and focuses on **lazy query optimization**, **streaming execution**, and **larger-than-RAM** workflows (`scan_*` / `sink_*`). Prefer DataFrames.jl for in-memory workloads that rely heavily on arbitrary Julia types and ecosystem interoperability.

## Example

Expressions compose left-to-right with `|>`, and multi-step frame queries chain with `@chain` from [Chain.jl](https://github.com/jkrumbiegel/Chain.jl). (The Parquet files below are illustrative—substitute your own data to run locally.)

```julia
using Polars, Chain

customers = scan_parquet("customer.parquet")
nations = scan_parquet("nation.parquet")

result = @chain customers begin
    innerjoin(nations, "nation_key")
    group_by("nation_key")
    agg(
        col("name") |> alias("customer_names"),
        col("name_right") |> first |> Strings.lowercase |> alias("nation_name"),
        col("acctbal") |> mean,
    )
    sort("nation_name")
    select("nation_name", "customer_names", "acctbal")
    collect
end
```

```
25×3 DataFrame
 nation_name  customer_names                    acctbal
 String       Series{Union{Missing, String}}    Float64
────────────────────────────────────────────────────────
     algeria  ["Customer#000000029", "Custome…   4442.7
   argentina  ["Customer#000000003", "Custome…   4485.0
      brazil  ["Customer#000000017", "Custome…  4471.02
      canada  ["Customer#000000005", "Custome…  4489.26
       china  ["Customer#000000007", "Custome…  4438.95
       egypt  ["Customer#000000004", "Custome…  4520.49
    ethiopia  ["Customer#000000010", "Custome…  4467.37
      france  ["Customer#000000018", "Custome…  4436.01
      ⋮                      ⋮                     ⋮
                                         17 rows omitted
```

## Building the C API

To build `libpolars` locally (for development or unsupported platforms):

```bash
cd c-polars
cargo build # --release
```

A C header is also generated at [c-polars/include/polars.h](c-polars/include/polars.h).

## License

Polars.jl is licensed under the [MIT license](LICENSE). Many docstrings are adapted from Polars' own documentation, also under the MIT license (see [LICENSE-POLARS](LICENSE-POLARS)). The prebuilt native library archives include licenses for compiled dependencies in `share/licenses`, and some [examples](examples) carry their own notices.
