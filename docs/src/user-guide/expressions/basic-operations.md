# Basic operations

This section covers everyday expression operations on dataframe columns: arithmetic, comparisons, boolean logic, conditionals, casting, membership checks, and missing-value handling.

```@setup basic-ops
using Polars, Chain, Dates
```

We will use the following dataframe for the examples below:

```@example basic-ops
df = DataFrame((;
    nrs = [1, 2, 3, missing, 5],
    names = ["foo", "ham", "spam", "egg", "spam"],
    random = [0.37, 0.95, 0.73, 0.60, 0.16],
    groups = ["A", "A", "B", "A", "B"],
))
```

## Basic arithmetic

Polars supports standard Julia arithmetic operators on expressions (`+`, `-`, `*`, `/`, `^`, `÷`, `%`, `fld`, `mod`). Like Julia, `/` performs floating-point division (`true_div`), while `fld` floors toward negative infinity and `÷` truncates toward zero:

```@example basic-ops
select(
    df,
    (col("nrs") + 5) |> alias("nrs + 5"),
    (col("nrs") - 5) |> alias("nrs - 5"),
    (col("nrs") * col("random")) |> alias("nrs * random"),
    (col("nrs") / col("random")) |> alias("nrs / random"),
    (col("nrs") ^ 2) |> alias("nrs ^ 2"),
    (col("nrs") % 3) |> alias("nrs % 3"),
)
```

## Comparisons and boolean operations

Comparison operators (`==`, `!=`, `<`, `<=`, `>`, `>=`) and logical operators (`&`, `|`, `!`, `xor`) operate elementwise on expressions:

```@example basic-ops
select(
    df,
    (col("nrs") > 1) |> alias("nrs > 1"),
    (col("nrs") >= 3) |> alias("nrs >= 3"),
    (col("random") < 0.5) |> alias("random < 0.5"),
    (col("names") != "spam") |> alias("not spam"),
    ((col("nrs") > 1) & (col("random") < 0.8)) |> alias("and"),
    ((col("nrs") == 1) | (col("groups") == "B")) |> alias("or"),
)
```

Remember that Polars uses three-valued logic for `missing`: comparisons against `missing` yield `missing` rather than `true` or `false`. Use `is_null` and `is_not_null` to test for missing values.

## Counting unique values

Use `n_unique` for the number of distinct values (including `missing`), `value_counts` for a frequency table as a `Struct` column, and `is_duplicated` / `is_unique` for row-wise flags:

```@example basic-ops
select(
    df,
    col("names") |> n_unique |> alias("unique_names"),
    col("nrs") |> count |> alias("non_null_nrs"),
    col("nrs") |> null_count |> alias("null_nrs"),
)
```

```@example basic-ops
select(
    df,
    col("names"),
    col("names") |> is_unique |> alias("is_unique"),
    col("names") |> is_duplicated |> alias("is_duplicated"),
)
```

## Conditionals

Use `when` to build conditional expressions. The 3-argument form `when(cond, then, otherwise)` handles a single branch. A string is the name of a column, so a text goes in `lit`:

```@example basic-ops
with_columns(
    df,
    when(col("nrs") >= 3, lit("large"), lit("small")) |> alias("size"),
)
```

For multiple branches, pass `condition => value` pairs with an `otherwise` keyword argument:

```@example basic-ops
with_columns(
    df,
    when(
        col("nrs") == 1 => lit("one"),
        col("nrs") >= 3 => lit("three or more");
        otherwise = lit("other"),
    ) |> alias("label"),
)
```

## Casting

Use `cast` to convert an expression to another data type. By default, a value that cannot be represented in the target type raises a `PolarsError`; pass `strict = false` to make it `missing` instead:

```@example basic-ops
select(
    df,
    col("nrs") |> cast(Float64) |> alias("nrs_f64"),
    col("nrs") |> cast(String) |> alias("nrs_str"),
)
```

For parameterized types (`Datetime`, `Duration`, `Decimal`, `Categorical`), see [Casting](@ref casting) in the API reference.

## Membership checks

Use `is_in` to test whether each value appears in a collection of values:

```@example basic-ops
filter(df, col("names") |> is_in(["foo", "spam"]))
```

## Handling missing and `NaN` values

Use `fill_null` (with a constant value or a fill `strategy`), `forward_fill`, `backward_fill`, and `interpolate` to handle `missing` values:

```@example basic-ops
select(
    df,
    col("nrs"),
    col("nrs") |> fill_null(0) |> alias("fill_zero"),
    col("nrs") |> forward_fill |> alias("ffill"),
    col("nrs") |> interpolate |> alias("interp"),
)
```

For floating-point `NaN` values, use `fill_nan` or `drop_nans`:

```@example basic-ops
df_nan = DataFrame((; x = [1.0, NaN, 3.0]))
select(
    df_nan,
    col("x"),
    col("x") |> fill_nan(0.0) |> alias("x_filled"),
)
```

You can also combine fallback columns row-wise with `coalesce`:

```@example basic-ops
df_fallback = DataFrame((;
    primary = [missing, 2, missing],
    backup = [10, missing, 30],
))
select(
    df_fallback,
    coalesce(col("primary"), col("backup")) |> alias("resolved"),
)
```
