# Polars.jl

Polars.jl is a Julia wrapper around [Polars](https://pola.rs), the multithreaded DataFrame library written in Rust. Queries are built with an expressive, composable Julia API and executed inside the Polars query engine.

!!! note "Fork notice"
    This is a fork of [pangoraw/Polars.jl](https://github.com/pangoraw/Polars.jl) by Paul Berg, who designed the C ABI bridge and wrapper architecture this package follows. Much of the code and documentation in this fork was written with AI assistance and is **still under review**.

!!! warning "Experimental"
    - Polars.jl is **experimental**. Expect rough edges (see [Limitations](@ref)) and breaking changes.
    - For in-memory workloads with heavy Julia ecosystem interoperability, prefer a native library such as [DataFrames.jl](https://github.com/JuliaData/DataFrames.jl). Polars.jl focuses on bringing Polars' **larger-than-RAM** capabilities (lazy scans, query optimization, streaming execution, and `sink_*` writes) to Julia.
    - This is an independent community wrapper and is not affiliated with or endorsed by the Polars team.

## Quick example

Expressions are composed left-to-right with `|>`, and multi-step frame queries chain cleanly with `@chain` from [Chain.jl](https://github.com/jkrumbiegel/Chain.jl):

```julia
using Polars, Chain

df = DataFrame((;
    store = ["a", "a", "b"],
    revenue = [10.0, 25.0, 5.0],
))

@chain df begin
    lazy
    group_by("store")
    agg(col("revenue") |> sum |> alias("total"))
    sort("total"; rev = true)
    collect
end
```

```
2×2 DataFrame
 store   total
 String  Float64
─────────────────
      a     35.0
      b      5.0
```

## Installation

Polars.jl is not yet registered in the General registry. Install it directly from GitHub:

```julia-repl
pkg> add https://github.com/ymiftah/Polars.jl
```

Prebuilt `libpolars` binaries are shipped as artifacts for `x86_64` Linux (glibc ≥ 2.34), `aarch64` macOS (macOS ≥ 11) and `x86_64` Windows, so no Rust toolchain is required.

## Documentation overview

- **[User Guide](@ref Getting-started)** — learn Polars concepts, expressions, contexts, the lazy API, transformations, and I/O with runnable examples.
- **[Coming from Python](@ref)** and **[Coming from DataFrames.jl](@ref)** — the same queries side by side.
- **[Reference](@ref)** — API reference covering `DataFrame`, `LazyFrame`, `Series`, `Expr`, `Selectors`, expression namespaces, and I/O functions.
- **[Limitations](@ref)** — known gaps, streaming differences, and sharp edges.
- **[Developer](@ref)** — C ABI architecture, native library releases, and contributor notes.