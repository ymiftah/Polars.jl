# Selectors

The `Selectors` module (corresponding to Python Polars' `polars.selectors` / `cs`) selects columns by data type, name, position, or pattern.

Every function except `Selectors.as_expr` returns a `Selector`, which can be passed directly to frame verbs (`select`, `with_columns`, `sort`, ...) and combined using set operations (`|`, `&`, `-`, `xor`, `~`). In any other operation or expression function, a selector stands for the columns it selects (see [Computing with selected columns](@ref)).

```@setup selectors
using Polars
```

```@docs
Polars.Selector
Selectors
Selectors.as_expr
Selectors.is_selector
Selectors.expand_selector
```

```@example selectors
df = DataFrame((;
    a = [1, 2, 3],
    b = [1.0, 2.0, 3.0],
    s = ["x", "y", "z"],
    flag = [true, false, true],
))

select(df, Selectors.numeric())
```

## Data type selectors

```@docs
Selectors.all
Selectors.exclude
Selectors.numeric
Selectors.integer
Selectors.unsigned_integer
Selectors.signed_integer
Selectors.float
Selectors.string
Selectors.boolean
Selectors.binary
Selectors.date
Selectors.time
Selectors.datetime
Selectors.duration
Selectors.temporal
Selectors.categorical
Selectors.enum
Selectors.decimal
Selectors.struct_
Selectors.list
Selectors.array
Selectors.nested
Selectors.by_dtype
```

```@example selectors
select(df, Selectors.by_dtype(Int64, Float64))
```

A type without its parameters stands for all of them: `Selectors.by_dtype(DateTime, Decimal, Vector)` selects these columns whatever their time zone, number of digits or type of the items. `Selectors.datetime(:us; time_zone = "UTC")` and `Selectors.duration(:ns)` select by unit and zone, which a Julia type can't say.

## Name and position selectors

```@docs
Selectors.by_name
Selectors.by_index
Selectors.matches
Selectors.starts_with
Selectors.ends_with
Selectors.contains
Selectors.first
Selectors.last
Selectors.alpha
Selectors.alphanumeric
Selectors.digit
exclude
```

```@example selectors
select(df, Selectors.starts_with("f"))
```

!!! note "Positions count from 0"
    `Selectors.by_index(0)` is the first column and `Selectors.by_index(-1)` the last one, as in Python and as for [`nth`](@ref). Only brackets count from 1: `df[:, 1]` is the first column. See [Positions: from 1 and from 0](@ref).

## Set operations

Combine selectors with `|` (union), `&` (intersection), `-` (difference), `xor` / `⊻` (symmetric difference), and `~` (complement):

```@docs
Base.:|(::Polars.Selector, ::Polars.Selector)
Base.:&(::Polars.Selector, ::Polars.Selector)
Base.:-(::Polars.Selector, ::Polars.Selector)
Base.:~(::Polars.Selector)
```

```@example selectors
select(df, Selectors.numeric() | Selectors.boolean())
```

```@example selectors
select(df, ~Selectors.numeric())
```

`Selectors.empty()` selects no columns (the identity for `|` and annihilator for `&`).

!!! note "Julia's `xor` vs Python's `^`"
    Use `xor(a, b)` or `a ⊻ b` for symmetric difference; `^` is reserved for exponentiation in Julia.

!!! warning "Combining `Selector` and `Expr`"
    `|`, `&`, and `xor` of a `Selector` and a plain column raise an `ArgumentError`, because `Selectors.numeric() | col("x")` could mean a set of columns or a logical "or" of their values. With any other expression, as in `Selectors.boolean() | (col("x") > 1)`, it can only be the second. Write `Selectors.numeric() | Selectors.by_name("x")` for the first, and `(Selectors.boolean() |> Selectors.as_expr) | col("x")` for the second.

## Computing with selected columns

Pass a selector anywhere an expression is accepted. The computation is applied to each selected column:

```@example selectors
select(df, Selectors.numeric() * 2)
```

```@example selectors
select(df, (Selectors.numeric() - (Selectors.numeric() |> mean)) / (Selectors.numeric() |> std))
```

`|`, `&`, `-`, `xor`, and `~` between selectors always return another selector. Call `Selectors.as_expr` to apply them to the values instead:

```@example selectors
select(df, ~(Selectors.boolean() |> Selectors.as_expr))
```
