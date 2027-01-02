# Reference

This section provides the API reference for all public types, functions, and expression namespaces in Polars.jl, organized to mirror the [Polars Python API reference](https://docs.pola.rs/api/python/stable/reference/index.html). For a guided introduction, see the [User Guide](@ref Getting-started).

## Core types

- [DataFrame](@ref) — eager columnar table and frame verbs (`select`, `filter`, `sort`, `group_by`, joins, reshaping), shared with `LazyFrame`.
- [LazyFrame](@ref) — lazy query plan (`lazy`, `collect`, `collect_schema`, `explain`, `cache`, `LazyGroupBy`).
- [Series](@ref) — single named column (`AbstractVector`).
- [Expressions](@ref) — `Expr` operations: aggregation, boolean logic, math, manipulation, naming, casting, and pipe composition.

## Functions & selection

- [Functions](@ref) — top-level expression constructors (`col`, `lit`, `when`, horizontal reductions, temporal constructors, ranges).
- [Selectors](@ref) — column selection by data type, name, position, or pattern (`Selectors`).
- [Julia functions in queries](@ref) — `map_batches` and `map_elements` for custom Julia UDFs.

## Expression namespaces

- [List](@ref expr-list) — the `Lists` namespace for `List` columns.
- [Array](@ref expr-array) — the `Arrays` namespace for `Array` columns.
- [Categorical](@ref expr-categorical) — the `Categoricals` namespace for `Categorical` columns.
- [String](@ref expr-string) — the `Strings` namespace for `String` columns.
- [Datetime](@ref expr-datetime) — the `Dt` namespace for `Date`, `Datetime`, `Time`, and `Duration` columns.
- [Struct](@ref expr-struct) — the `Structs` namespace for `Struct` columns.
- [Map](@ref expr-map) — the `Maps` namespace for `Map` columns, whose values are dictionaries.
- [Binary](@ref expr-binary) — the `Binaries` namespace for `Binary` columns.
- [Meta](@ref expr-meta) — the `Polars.Meta` namespace for inspecting expression trees.

## IO, data types & metadata

- [Input/output](@ref) — reading, writing, lazy scanning, and streaming sinks for Parquet, CSV, IPC, and JSON/NDJSON.
- [Data types](@ref) — Julia and Polars data type mapping and nullability rules.
- [Metadata](@ref) — `Polars.version()`, threads and random numbers.
- [Exceptions](@ref) — `PolarsError`.
