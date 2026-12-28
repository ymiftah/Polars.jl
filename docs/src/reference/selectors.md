# Selectors

The `Selectors` namespace (py-polars' `polars.selectors`, conventionally imported there as `cs`) selects columns by dtype, name, position, or name pattern, instead of writing out `col(...)` calls by hand. Every function except `as_expr` returns a `Selector`, which can be passed to any function on frames that takes expressions (`select`, `with_columns`, `sort`, ...) and combined with set algebra (`|`, `&`, `-`, `xor`, `~`). For a function that takes column names (`drop`, `unique`, ...), pass `names(select(df, selector))`. To compute with the selected columns, turn it into an expression with `Selectors.as_expr`.

```@setup selectors
using Polars
```

```@docs
Polars.Selector
Selectors
Selectors.as_expr
```

## Basic usage

```@example selectors
df = DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0], s = ["x", "y", "z"], flag = [true, false, true]))
select(df, Selectors.numeric())
```

## Dtype-family selectors

```@docs
Selectors.all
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
Selectors.decimal
Selectors.struct_
Selectors.list
Selectors.array
Selectors.nested
Selectors.by_dtype
```

This page always uses the qualified `Selectors.foo(...)` form, which works for every selector regardless of whether `using Polars.Selectors` would also bring its bare name into scope. See [Limitations](@ref) for which selector names require qualification.

```@example selectors
select(df, Selectors.string())
```

```@example selectors
select(df, Selectors.by_dtype(Int64, Float64))
```

`Datetime`/duration `Period` subtypes/`Decimal`/`List`/`Struct` need parameters a plain dtype code can't carry, so passing one of those to `by_dtype` (e.g. `by_dtype(DateTime)`) raises a `PolarsError` — use `datetime()`/`duration()`/`decimal()`/`list()`/`struct_()` instead.

## Name/position selectors

```@docs
Selectors.by_name
Selectors.by_index
Selectors.matches
Selectors.starts_with
Selectors.ends_with
Selectors.contains
exclude
```

```@example selectors
select(df, Selectors.starts_with("f"))
```

`strict` (default `true`) controls what happens when a name/index doesn't exist: `by_name`/`by_index` raise a `PolarsError`; passing `strict=false` silently skips it instead. The top-level `exclude` is the name-based inverse of `by_name` (always behaving as if `strict=false` — a name absent from the frame is silently ignored rather than raising) and, via a separate method, the dtype-based inverse of [`Selectors.by_dtype`](@ref) — `exclude(Int64)` excludes every `Int64` column. The two forms don't mix in one call (`exclude("a", Int64)` is a `MethodError`); combine two `exclude` calls with `&` instead.

!!! note "`by_index` is 1-based, unlike py-polars' 0-based `cs.by_index`"
    Matches this package's own `nth` (see [Functions](@ref)) — 1-based indexing is the convention everywhere else in this Julia package. Negative indices count back from the end (`by_index(-1)` is the last column, same as `nth(-1)`).

## Combining selectors

Selectors combine with `|` (union), `&` (intersection), `-` (difference), and `xor` (exclusive or), and `~` gives the complement — each returns another `Selector`:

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

!!! note "Julia's `xor`, not `^`"
    Python's `cs.numeric() ^ cs.string()` maps to Julia's `xor(a, b)`/`a ⊻ b` — see its docs on the
    [Expressions](@ref) page, in [Boolean](@ref) — **not** `^`, which always means exponentiation
    in Julia.

`Selectors.empty()` selects no columns at all — the identity element for `|` and the annihilator
for `&`. It has no dedicated name in py-polars' own `selectors` module (there, `cs.by_name()` with
no names is the equivalent), but rounds out the algebra here since the underlying Rust primitive
already backs every other combinator. Like `Selectors.all`, it collides with a `Base` export
(`Base.empty`), so it's reachable only as `Selectors.empty()`, never via `using Polars.Selectors`.

## Computing with the selected columns

Anywhere else, a selector is the expression for the columns it selects, and what is computed from it is
computed for each of them:

```@example selectors
select(df, Selectors.numeric() * 2)
```

```@example selectors
select(df, (Selectors.numeric() - mean(Selectors.numeric())) / std(Selectors.numeric()))
```

`|`, `&`, `-`, `⊻` and `~` of two selectors make another selector. To apply them to the values instead,
turn one into an expression with `Selectors.as_expr`:

```@example selectors
select(df, ~Selectors.as_expr(Selectors.boolean()))
```

!!! note "`|`, `&` and `⊻` of a selector and a plain column are an `ArgumentError`"
    `Selectors.numeric() | col("x")` could mean the numeric columns and `x`, or the logical "or" of
    their values. Write `Selectors.numeric() | Selectors.by_name("x")` for the first, and
    `Selectors.as_expr(Selectors.boolean()) | col("x")` for the second.

## Scope

- `datetime()`/`duration()` match *any* time unit/time zone — there is no equivalent of py-polars' `cs.datetime(time_unit="ms")` matching one specific unit.
- `list()`/`array()` match *any* inner dtype — there is no recursive `cs.list(cs.numeric())`-style inner-selector composition.
