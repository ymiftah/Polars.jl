# [Binary](@id expr-binary)

The `Binaries` namespace (matching Python Polars' `Expr.bin`) provides operations on `Binary` columns, whose values are bytes.

```@setup binaries
using Polars
```

```@docs
Polars.Binaries.size
Polars.Binaries.contains
Polars.Binaries.starts_with
Polars.Binaries.ends_with
Polars.Binaries.find
Polars.Binaries.find_many
Polars.Binaries.encode
Polars.Binaries.decode
Polars.Binaries.reinterpret
Polars.Binaries.get
Polars.Binaries.slice
Polars.Binaries.head
Polars.Binaries.tail
```

```@example binaries
df = DataFrame((; id = [b"\x01\x02", b"\xff\x00\x10"]))
select(
    df,
    col("id") |> Binaries.encode(:hex) |> alias("hex"),
    col("id") |> Binaries.size |> alias("bytes"),
    col("id") |> Binaries.starts_with(b"\xff") |> alias("starts with ff"),
    col("id") |> Binaries.get(0) |> alias("first"),
)
```
