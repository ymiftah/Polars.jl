# [Getting started](@id Getting-started)

This chapter introduces the fundamentals of Polars.jl: installing the package, creating and inspecting a `DataFrame`, reading and writing files, transforming data with expressions and contexts, and combining frames.

```@setup getting-started
using Polars, Chain, Dates
```

## Installation

Polars.jl is not yet registered in the General registry. Install it directly from GitHub:

```julia-repl
pkg> add https://github.com/ymiftah/Polars.jl
```

For multi-step pipelines, installing [Chain.jl](https://github.com/jkrumbiegel/Chain.jl) is recommended so frame operations read top-to-bottom.

## Reading & writing

Polars supports reading and writing common file formats including Parquet, CSV, IPC (Arrow/Feather), JSON, and NDJSON, as well as cloud object storage (`s3://`, `gs://`, `az://`, `hf://`).

Below, we create a small `DataFrame` from a `NamedTuple` of vectors:

```@example getting-started
using Polars, Chain, Dates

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

In the example below, we write the dataframe to a CSV file and read it back with `read_csv`:

```@example getting-started
path = tempname() * ".csv"
write_csv(path, df)
df_csv = read_csv(path; try_parse_dates = true)
```

For Parquet, IPC, lazy scans (`scan_*`), and streaming writes (`sink_*`), see the [IO](@ref) section of the user guide.

## [Expressions and contexts](@id ug-gs-expressions-and-contexts)

Expressions are one of the core strengths of Polars. They provide a modular, composable way to describe data transformations.

Here is an example of a Polars expression:

```julia
col("weight") / (col("height") ^ 2)
```

This expression takes the `"weight"` column and divides its values by the square of `"height"`, computing each person's BMI. Note that an expression describes an abstract computation: it is only evaluated when placed inside a Polars *context*.

In Polars.jl, expressions are composed left-to-right using Julia's pipe operator `|>`:

```julia
col("birthdate") |> Dt.year |> alias("birth_year")
```

This mirrors the fluent `.method()` chaining style of Python and Rust Polars (`pl.col("birthdate").dt.year().alias("birth_year")`).

Below are examples of expressions inside the four main contexts:

- `select`
- `with_columns`
- `filter`
- `group_by`

For a deeper look at how expressions and contexts work together, see [Expressions and contexts](@ref).

### `select`

The `select` context selects and computes columns from a dataframe. Each expression produces a column in the resulting dataframe:

```@example getting-started
result = select(
    df,
    col("name"),
    col("birthdate") |> Dt.year |> alias("birth_year"),
    (col("weight") / (col("height") ^ 2)) |> alias("bmi"),
)
```

Polars also supports *expression expansion*, where a single expression applies to multiple columns at once. Here we scale both `"weight"` and `"height"` and append a suffix to each output name:

```@example getting-started
result = select(
    df,
    col("name"),
    (col("weight", "height") * 0.95) |> suffix("-5%"),
)
```

### `with_columns`

`with_columns` is similar to `select`, except it keeps all existing columns of the dataframe and appends (or overwrites) the columns produced by its expressions:

```@example getting-started
result = with_columns(
    df,
    col("birthdate") |> Dt.year |> alias("birth_year"),
    (col("weight") / (col("height") ^ 2)) |> alias("bmi"),
)
```

### `filter`

`filter` creates a new dataframe containing only the rows where one or more boolean expressions evaluate to `true`:

```@example getting-started
result = filter(df, (col("birthdate") |> Dt.year) < 1990)
```

You can pass multiple predicate expressions as separate arguments, which combines them with logical AND:

```@example getting-started
result = filter(
    df,
    col("birthdate") |> is_between(Date(1982, 12, 31), Date(1996, 1, 1)),
    col("height") > 1.7,
)
```

### `group_by`

`group_by` groups rows that share the same values across one or more grouping expressions, and `agg` applies aggregations to each group. The example below counts how many people were born in each decade and summarizes their weight and height:

```@example getting-started
result = @chain df begin
    group_by(
        ((col("birthdate") |> Dt.year) ÷ 10 * 10) |> alias("decade");
        maintain_order = true,
    )
    agg(
        len() |> alias("sample_size"),
        col("weight") |> mean |> alias("avg_weight"),
        col("height") |> max |> alias("tallest"),
    )
end
```

The keyword argument `maintain_order = true` keeps groups in the order they first appear in the dataframe. This adds overhead and is mainly used when deterministic group ordering is needed.

### Combining contexts in a query

Contexts chain naturally with `@chain` from Chain.jl, while individual expressions chain with `|>`. For multi-step queries, start with `lazy` and finish with `collect` so Polars can optimize the whole query plan:

```@example getting-started
result = @chain df begin
    lazy
    with_columns(
        ((col("birthdate") |> Dt.year) ÷ 10 * 10) |> alias("decade"),
        col("name") |> Strings.split(" ") |> Lists.first,
    )
    select(exclude("birthdate"))
    group_by("decade"; maintain_order = true)
    agg(
        col("name"),
        col("weight", "height") |> mean |> prefix("avg_"),
    )
    collect
end
```

## Combining dataframes

Polars provides both joins and concatenation to combine multiple dataframes.

### Joining dataframes

Use `leftjoin`, `innerjoin`, and the rest of the join family to combine dataframes on matching key columns:

```@example getting-started
df2 = DataFrame((;
    name = ["Ben Brown", "Daniel Donovan", "Alice Archer", "Chloe Cooper"],
    parent = [true, false, false, false],
    siblings = [1, 2, 3, 4],
))

leftjoin(df, df2, "name")
```

### Concatenating dataframes

Use `concat` to stack dataframes vertically when they share a schema:

```@example getting-started
df3 = DataFrame((;
    name = ["Ethan Edwards", "Fiona Foster", "Grace Gibson", "Henry Harris"],
    birthdate = [
        Date(1977, 5, 10),
        Date(1975, 6, 23),
        Date(1973, 7, 22),
        Date(1971, 8, 3),
    ],
    weight = [67.9, 72.5, 57.6, 93.1],
    height = [1.76, 1.60, 1.66, 1.80],
))

concat([df, df3])
```

See [Joins and concatenation](@ref) for the full set of join algorithms and horizontal/vertical stacking operations.

!!! tip "Style conventions in this documentation"
    Throughout this documentation, **expressions use the piped API (`|>`)** (e.g. `col("x") |> mean |> alias("avg_x")`), which reads left-to-right just like Python and Rust Polars. Multi-step **frame pipelines use `@chain`** from Chain.jl. A few functions whose name is Julia's, such as `round(expr, 2)` and `quantile(expr, 0.5)`, only take the expression as an argument.
