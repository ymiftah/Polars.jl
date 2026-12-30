# Coming from Python

Polars.jl wraps the same Rust library as Python Polars, so the concepts are the same: expressions, contexts, the lazy API. This page lists what is written differently, and the few places where the same call gives another result.

```@setup python
using Polars, Chain, Dates
```

```@example python
df = DataFrame((;
    store = ["north", "south", "north", "east"],
    qty = [3, 1, missing, 2],
    price = [1.5, 4.0, 2.5, 3.0],
    day = [Date(2024, 1, 15), Date(2024, 2, 1), Date(2024, 2, 20), Date(2025, 1, 1)],
))
```

## Functions, not methods

Everything that is a method in Python is a function here, and a chain of methods is a chain of `|>`. Nothing needs a prefix like `pl.`.

| Python | Julia |
|---|---|
| `pl.col("qty").sum().alias("total")` | `col("qty") \|> sum \|> alias("total")`, or `alias(sum(col("qty")), "total")` |
| `df.filter(pl.col("qty") > 1)` | `filter(df, col("qty") > 1)` |
| `df.group_by("store").agg(pl.len())` | `agg(group_by(df, "store"), len())` |
| `df.group_by("store").sum()` | `sum(group_by(df, "store"))` |
| `df.with_columns(total=pl.col("qty") * pl.col("price"))` | `with_columns(df; total = col("qty") * col("price"))` |
| `pl.when(a).then(x).otherwise(y)` | `when(a, x, y)` |
| `pl.when(a).then(x).when(b).then(y)` | `when(a => x, b => y)` |
| `lf.collect()` | `collect(lf)` |

```@example python
agg(
    group_by(df, "store"; maintain_order = true),
    len() |> alias("rows"),
    col("qty") |> sum |> alias("total");
    revenue = (col("qty") * col("price")) |> sum,
)
```

A pipeline of frames is written with `@chain` of [Chain.jl](https://github.com/jkrumbiegel/Chain.jl), which puts the frame in the first argument of each step:

```@example python
@chain df begin
    filter(col("price") > 2)
    with_columns(; label = when(col("qty") > 1, "many", "few"))
    sort("price"; rev = true)
end
```

The piped form `expr |> f(arguments...)` exists where the arguments can't be mistaken for a call of Julia's own function: `col("qty") |> fill_null(0)`, `col("store") |> Strings.contains("o")`, `col("qty") |> cast(Float64)`. Where they can, as in `round(1)` or `quantile(0.5)`, write `round(col("price"), 1)` or `col("price") |> x -> round(x, 1)`.

A function with a piped form and one argument returns a function, so Python's `.str.strip_chars()` without arguments is `Strings.strip_chars(col("store"), lit(missing))`, and `Strings.strip_chars(col("store"))` is not an expression.

An error for a call written the Python way, such as `col("qty").sum()` or `sort(df, "qty"; descending = true)`, says how it is written here.

## Names that differ

The namespaces of expressions are modules, and `polars.selectors` is `Selectors`:

| Python | Julia |
|---|---|
| `.str.contains(...)`, `.str.len_chars()` | `Strings.contains(expr, ...)`, `Strings.len_chars(expr)` |
| `.str.to_uppercase()`, `.str.to_lowercase()` | `Strings.uppercase(expr)`, `Strings.lowercase(expr)` |
| `.dt.year()`, `.dt.truncate("1mo")` | `Dt.year(expr)`, `Dt.truncate(expr, "1mo")` |
| `.list.len()`, `.list.get(0)` | `Lists.lengths(expr)`, `Lists.get(expr, 0)` |
| `.arr.len()`, `.arr.get(0)`, `.arr.to_list()` | `Arrays.lengths(expr)`, `Arrays.get(expr, 0)`, `Arrays.to_list(expr)` |
| `.cat.get_categories()`, `.cat.len_chars()` | `Categoricals.get_categories(expr)`, `Categoricals.len_chars(expr)` |
| `.list.eval(...)`, `.arr.eval(...)` | `Lists.apply(expr, ...)`, `Arrays.apply(expr, ...)` |
| `.struct.field("x")` | `Structs.field_by_name(expr, "x")` |
| `.name.suffix("_x")`, `.name.keep()`, `.name.to_uppercase()` | `suffix(expr, "_x")`, `keep_name(expr)`, `to_uppercase(expr)` |
| `cs.numeric()`, `cs.by_name("a")` | `Selectors.numeric()`, `Selectors.by_name("a")` |

!!! warning "`to_uppercase` changes the name of the column"
    `to_uppercase(expr)` and `to_lowercase(expr)` are Python's `.name.to_uppercase()` and `.name.to_lowercase()`. For the values, use `Strings.uppercase` and `Strings.lowercase`.

Functions that Julia already has keep Julia's name and its meaning:

| Python | Julia |
|---|---|
| `.product()` | `prod(expr)` |
| `df.height`, `df.shape`, `df.columns`, `df.is_empty()` | `size(df, 1)`, `size(df)`, `names(df)`, `isempty(df)` |
| `df.schema`, `lf.collect_schema()` | `Polars.schema(df)`, `collect_schema(lf)` |
| `a // b`, `a % b` | `fld(a, b)`, `mod(a, b)` |
| `a ** b` | `a ^ b` |
| `~a`, `a & b`, `a \| b` | `!a` or `~a`, `a & b`, `a \| b` |
| `.truncate(2)`, `.is_sorted(descending=True)` | `trunc(expr, 2)`, `is_sorted(expr; rev = true)` |
| `.is_nan()`, `.is_null()` | `is_nan(expr)`, `is_null(expr)` |
| `.cast(pl.Int64)`, `pl.String`, `pl.Date`, `pl.Datetime` | `cast(expr, Int64)`, `String`, `Date`, `DateTime` |
| `df.join(other, on="k", how="left")` | `leftjoin(df, other, "k")`, and `innerjoin`, `rightjoin`, `outerjoin`, `semijoin`, `antijoin`, `crossjoin` |
| `df.update(other, on="k")`, `df.merge_sorted(other, key="k")` | `update(df, other, "k")`, `merge_sorted(df, other, "k")` |
| `pl.fold(acc, f, exprs)` | `fold(f, acc, exprs)` |
| `df.sort("a", descending=True)` | `sort(df, "a"; rev = true)` |
| `df.explode("a")`, `pl.col("a").explode()` | `explode(df, "a")`, `flatten(col("a"))` |
| `df.unique(subset=["a"])` | `unique(df, "a")` |
| `df.rename({"a": "x"})` | `rename(df, "a" => "x")` |
| `pl.all()`, `pl.exclude("a")` | `col("*")` or `Selectors.all()`, `exclude("a")` |
| `df.item()` | `Polars.item(df)` |
| `df.rows(named=True)`, `df.to_dicts()` | `Tables.rowtable(df)` |

Julia's `÷` and `%` round towards zero, as they do for numbers: `-7 ÷ 2` is `-3` and `-7 % 2` is `-1`, where Python's `//` and `%` give `-4` and `1`.

```@example python
select(
    DataFrame((; a = [-7, 7])),
    fld(col("a"), 2) |> alias("fld"), mod(col("a"), 2) |> alias("mod"),
    (col("a") ÷ 2) |> alias("÷"), (col("a") % 2) |> alias("%"),
)
```

```@example python
select(
    df,
    col("store") |> Strings.uppercase,
    col("day") |> Dt.year |> alias("year"),
    col("qty") |> prod |> alias("product"),
)
```

## A string is the name of a column, or a value

As in Python, a string is a column where a column is expected (`select`, `group_by`, `sort`, `over`, the arguments of `coalesce` and of `concat_str`, and in place of a number, as in `Lists.get(expr, "index")`), and a value next to an operator or where a value is expected (`col("store") == "north"`, `fill_null`). Four cases differ:

| | Python | Julia |
|---|---|---|
| `then` and `otherwise` of `when` | a column: `.then("store")` | a value: `when(cond, "many", "few")`. Write `col("store")` for the column |
| a function with the name of a column | `pl.sum("qty")`, `pl.max("qty")` | `sum(col("qty"))`. `sum("qty")` is Julia's own function of the text `"qty"` |
| the patterns of `Strings.contains_any`, `replace_many`, `extract_many` and `find_many` | a column: `.str.extract_many("words")` | an error. Write `col("words")` for the column, and `["a"]` for one pattern |
| a list or vector as a value | `pl.lit([1, 2])` is one list | `lit([1, 2])` is a column with the values 1 and 2 |

!!! warning "`min(\"a\", \"b\")` and `first(\"a\")` are calls of Julia's functions"
    Functions such as `sum`, `min`, `max`, `first`, `count` and `mean` are those of Julia, with methods for expressions. Given a string, they do what Julia does with text: `min("a", "b")` is `"a"`, so `select(df, min("a", "b"))` selects the column `a`. Always give them a `col`.

```@example python
select(df, when(col("qty") > 1, "many", col("store")) |> alias("label"), sum(col("qty")) |> alias("total"))
```

## `missing`, not `None`

A null is `missing`, and a column with nulls is read as a `Vector{Union{Missing, T}}`. `nothing` is not accepted as a value. `NaN` is a floating-point value and not a null, as in Python.

| Python | Julia |
|---|---|
| `None` | `missing` |
| `pl.col("a").is_null()` | `col("a") \|> is_null`. `ismissing(col("a"))` is `false`, as an expression is not `missing` |
| `pl.col("a") == None` (always null) | `col("a") == missing` (always null) |
| `pl.col("a").eq_missing(pl.col("b"))` | `eq_missing(col("a"), col("b"))`, where two nulls are equal |
| `pl.col("a").is_in([1, 2])` | `col("a") \|> is_in([1, 2])`. `col("a") in [1, 2]` is an error |

```@example python
select(df, col("qty") |> is_null |> alias("null"), col("qty") |> fill_null(0) |> alias("filled"))
```

Conditions are combined with `&` and `|`, which bind more tightly than comparisons in Julia too, so each comparison needs its parentheses: `(col("qty") > 1) & (col("price") < 4)`. Without them Julia reports `non-boolean (Polars.Expr) used in boolean context`. `&&`, `||` and `and` don't work on expressions.

## Positions: from 1 and from 0

**Square brackets count from 1, as everywhere in Julia. Functions count from 0, as in Python, and -1 is the last.** The positions that polars returns count from 0 as well.

| | Python | Julia |
|---|---|---|
| a value of a frame | `df[0, "qty"]` | `df[1, "qty"]` |
| rows and columns of a frame | `df[1:3]`, `df[:, 0]` | `df[2:3, :]`, `df[:, 1]` |
| an element of a `Series` | `s[0]` | `s[1]` |
| the first column in a query | `pl.nth(0)`, `cs.by_index(0)` | `nth(0)`, `Selectors.by_index(0)` |
| the last column | `pl.nth(-1)` | `nth(-1)` |
| part of a frame | `df.slice(1, 2)` | `slice(df, 1, 2)`: from 0 |
| the row index | `df.with_row_index()` starts at 0 | `with_row_index(df, "index")` starts at 0 |
| an element of a column | `.get(0)`, `.gather([0, 1])` | `get(expr, 0)`, `gather(expr, [0, 1])`: from 0 |
| an element of a list | `.list.get(0)`, `.list.slice(1, 2)` | `Lists.get(expr, 0)`, `Lists.slice(expr, 1, 2)`: from 0 |
| part of a string | `.str.slice(1, 2)` | `Strings.slice(expr, 1, 2)`: from 0 |
| a field of a struct | `.struct[0]` | `Structs.field_by_index(expr, 0)`: from 0 |
| a range of integers | `pl.int_range(0, 3)` is 0, 1, 2 | `int_range(0, 3)` is 0, 1, 2 |
| positions as results | `arg_sort`, `arg_min`, `arg_max`, `.str.find`, `rle_id` | the same numbers, from 0 |
| the day of the week, the month | 1 is Monday, 1 is January | the same |
| columns of a CSV file without a header | `column_1`, `column_2` | the same |

```@example python
df[1, "store"], collect(select(df, nth(0))[1])
```

```@example python
select(
    df,
    col("store") |> Strings.slice(0, 2) |> alias("from 0"),
    col("price") |> arg_sort |> alias("arg_sort"),
)
```

So the result of `arg_sort` can be passed to `gather`, but in brackets it needs a 1 added. Polars returns positions as unsigned integers, and these are an error in brackets, so that they aren't taken for ones that count from 1:

```@example python
i = select(df, arg_max(col("price")))[1, 1]
i, df[Int(i) + 1, :]
```

An expression has no brackets, as in Python: write `get(expr, 0)` or `gather(expr, [0, 2])`.

## Defaults that differ

| | Python | Julia |
|---|---|---|
| a whole number as a value | takes the type of the column: an `Int8` column plus `1` is `Int8`. `pl.lit(1)` is `Int32` | is an `Int64`: an `Int8` column plus `1` is `Int64`. Write `Int8(1)` to keep `Int8` |
| a `Float32` column times `2` | `Float32` | `Float64`. Write `2.0f0` to keep `Float32` |
| `describe` | numbers | text |
| `df.corr()` | `NaN` for a column with a null | `cor(df)` leaves out the rows with a `missing` |

```@example python
select(
    DataFrame((; n = Int8[1, 2])),
    (col("n") + 1) |> alias("Int64"),
    (col("n") + Int8(1)) |> alias("Int8"),
)
```

## What other packages do

Polars.jl reads and writes Parquet, CSV, IPC (Arrow, Feather), JSON and NDJSON, from a path, from cloud storage, or from memory (a `Vector{UInt8}` or an `IO`). A `DataFrame` is a [Tables.jl](https://github.com/JuliaData/Tables.jl) table, and `DataFrame(table)` makes one from any other table. That is the way to everything else:

| Python | Julia |
|---|---|
| `pl.read_excel`, `df.write_excel` | [XLSX.jl](https://github.com/felipenoris/XLSX.jl): `DataFrame(XLSX.readtable(path, sheet))` |
| `pl.read_database`, `df.write_database` | a database package, such as [SQLite.jl](https://github.com/JuliaDatabases/SQLite.jl): `DataFrame(DBInterface.execute(db, sql))` |
| `pl.sql`, `pl.SQLContext` | [DuckDB.jl](https://github.com/duckdb/duckdb/tree/main/tools/juliapkg), which queries Parquet and CSV files itself |
| `pl.read_avro` | [Avro.jl](https://github.com/JuliaData/Avro.jl) |
| `df.to_pandas()`, `df.to_numpy()` | `DataFrames.DataFrame(df)`, `Tables.matrix(df)`, or `collect(df["qty"])` for the vector of one column |
| `df.plot` | any plotting package, with the columns as vectors: `collect(df["price"])` |

There is no counterpart yet for Delta Lake and Iceberg tables, or for `pl.Config`. [Limitations](@ref) lists what else behaves differently.
