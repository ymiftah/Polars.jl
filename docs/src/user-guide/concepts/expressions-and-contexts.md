# Expressions and contexts

Polars has its own Domain Specific Language (DSL) for transforming data. Expressions and contexts are the two core concepts that make queries readable while letting the Polars engine optimize and parallelize execution.

```@setup expr-contexts
using Polars, Chain, Dates
```

## [Expressions](@id ug-expressions)

In Polars, an expression (`Expr`) is a lazy representation of a data transformation. Expressions are modular building blocks that you can store in variables, compose with `|>`, and reuse across queries:

```@example expr-contexts
bmi_expr = col("weight") / (col("height") ^ 2)
```

Because expressions are lazy, constructing `bmi_expr` performs no computation. An expression only runs when evaluated inside a *context*.

### Composing expressions with `|>`

In Polars.jl, expressions are chained left-to-right with `|>`, matching the `.method()` syntax of Python and Rust Polars:

```julia
col("weight") |> fill_null(0.0) |> mean |> alias("avg_weight")
```

Unary functions (`mean`, `sum`, `abs`, `Dt.year`, `Strings.lowercase`, ...) work with `|>` automatically. Most multi-argument and keyword expression functions also provide a curried form (`alias("avg_weight")`, `fill_null(0.0)`, `is_in([1, 2])`, `over("group")`, ...) specifically for pipe composition.

## Contexts

A context determines *how* an expression is evaluated. Depending on the context, the same expression can produce a new column, filter rows, or reduce each group to a single value.

The four primary contexts are:

- `select`
- `with_columns`
- `filter`
- `group_by` + `agg`

We will use the following dataframe throughout this section:

```@example expr-contexts
df = DataFrame((;
    name = ["Alice Archer", "Ben Brown", "Chloe Cooper", "Daniel Donovan"],
    birthdate = [
        Date(1997, 1, 10),
        Date(1985, 2, 15),
        Date(1983, 3, 22),
        Date(1981, 4, 30),
    ],
    weight = [57.9, 72.5, 53.6, 83.1], # (kg)
    height = [1.56, 1.77, 1.65, 1.75], # (m)
))
```

### `select`

The `select` context evaluates expressions over columns and returns a new dataframe containing only the resulting columns. Expressions can produce full columns, aggregations, or literals:

```@example expr-contexts
select(
    df,
    bmi_expr |> alias("bmi"),
    bmi_expr |> mean |> alias("avg_bmi"),
    lit(25) |> alias("ideal_max_bmi"),
)
```

All expressions in a `select` must produce series of the same length, or scalars. Scalar results (such as `mean` or `lit(25)`) are broadcast to match the length of the other columns.

Broadcasting also works *within* an expression. Here, `bmi_expr |> mean` and `bmi_expr |> std` each evaluate to a single scalar that broadcasts against `bmi_expr`:

```@example expr-contexts
select(
    df,
    ((bmi_expr - (bmi_expr |> mean)) / (bmi_expr |> std)) |> alias("z_score"),
)
```

Polars evaluates independent expressions within a `select` in parallel.

### `with_columns`

`with_columns` evaluates expressions the same way as `select`, but keeps all existing columns of the dataframe and adds (or replaces) the computed columns:

```@example expr-contexts
with_columns(
    df,
    bmi_expr |> alias("bmi"),
    bmi_expr |> mean |> alias("avg_bmi"),
    lit(25) |> alias("ideal_max_bmi"),
)
```

Because existing columns are kept, every expression in `with_columns` must produce either a scalar or a series with the same length as the dataframe.

### `filter`

`filter` keeps only the rows where one or more boolean expressions evaluate to `true`. Rows where the predicate evaluates to `missing` are dropped:

```@example expr-contexts
filter(
    df,
    col("birthdate") |> is_between(Date(1982, 12, 31), Date(1996, 1, 1)),
    col("height") > 1.7,
)
```

### `group_by` and `agg`

`group_by` partitions rows by the unique values of one or more grouping expressions, and `agg` applies expressions to each group:

```@example expr-contexts
@chain df begin
    group_by(
        fld(col("birthdate") |> Dt.year, 10) * 10 |> alias("decade");
        maintain_order = true,
    )
    agg(col("name"))
end
```

When an expression inside `agg` does not reduce a group to a scalar (like bare `col("name")` above), Polars collects each group's values into a `List`.

You can group by multiple expressions and compute multiple aggregations at once:

```@example expr-contexts
@chain df begin
    group_by(
        fld(col("birthdate") |> Dt.year, 10) * 10 |> alias("decade"),
        (col("height") < 1.7) |> alias("short"),
        maintain_order = true,
    )
    agg(
        len() |> alias("n"),
        col("height") |> max |> alias("tallest"),
        col("weight", "height") |> mean |> prefix("avg_"),
    )
end
```

See also `group_by_dynamic` and `rolling` in [Time series](@ref) for time-based grouping contexts.

## Expression expansion

Notice that the example above had two grouping columns and three expressions inside `agg`, yet produced six output columns. That is *expression expansion*: a single expression that targets multiple columns expands into one independent expression per matched column, executed in parallel.

For example,

```julia
col("weight", "height") |> mean |> prefix("avg_")
```

expands to:

```julia
col("weight") |> mean |> alias("avg_weight")
col("height") |> mean |> alias("avg_height")
```

You can also expand by data type or name pattern using [`Selectors`](@ref). Call `Selectors.as_expr` to turn a selector into an expression for further computation:

```@example expr-contexts
expr = ((Selectors.by_dtype(Float64) |> Selectors.as_expr) * 1.1) |> suffix("*1.1")
select(df, expr)
```

When applied to a dataframe with different columns, the same expression automatically adapts to the schema. See [Selectors](@ref) in the reference for the full set of column selectors and set operations (`|`, `&`, `-`, `~`, `xor`).
