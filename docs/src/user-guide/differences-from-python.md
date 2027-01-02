# Differences from Python

Polars.jl wraps the same Rust library as Python Polars 2.2, so the concepts are the same: expressions, contexts, the lazy API. This page lists what is written differently, and the few places where the same call gives another result. [Coming from Python](@ref) shows whole queries in both languages.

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
| `pl.col("qty").sum().alias("total")` | `col("qty") \|> sum \|> alias("total")` |
| `df.filter(pl.col("qty") > 1)`, `df.remove(pl.col("qty") > 1)` | `filter(df, col("qty") > 1)`, `remove(df, col("qty") > 1)` |
| `df.filter(store="north")` | `filter(df, col("store") == "north")` |
| `df.group_by("store").agg(pl.len())` | `agg(group_by(df, "store"), len())` |
| `df.group_by("store").sum()` | `sum(group_by(df, "store"))` |
| `df.group_by("store").having(pl.len() > 1).agg(...)` | `agg(having(group_by(df, "store"), len() > 1), ...)` |
| `df.with_columns(total=pl.col("qty") * pl.col("price"))` | `with_columns(df; total = col("qty") * col("price"))` |
| `pl.when(a).then(x).otherwise(y)` | `when(a, x, y)` |
| `pl.when(a).then(x).when(b).then(y)` | `when(a => x, b => y)` |
| `lf.collect()` | `collect(lf)` |
| `for df in lf.collect_batches(chunk_size=1000):` | `for df in collect_batches(lf; chunk_size = 1000)` |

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
    with_columns(; label = when(col("qty") > 1, lit("many"), lit("few")))
    sort("price"; rev = true)
end
```

The piped form `expr |> f(arguments...)` exists where the arguments can't be mistaken for a call of Julia's own function: `col("qty") |> fill_null(0)`, `col("store") |> Strings.contains("o")`, `col("qty") |> cast(Float64)`. Where they can, as in `round(1)` or `quantile(0.5)`, there is only the call with the expression as an argument: `round(col("price"), 1)`, or `col("price") |> x -> round(x, 1)`.

A few functions, such as `shift`, can't be given an expression after a `|>`, since `shift(col("n"))` is the column `n`, shifted by 1. Write that call in full: `shift(col("qty"), col("n") |> first)`.

Options can be written with their name in Python, also where Julia has another one: `sort(df, "qty"; descending = true)` is `sort(df, "qty"; rev = true)`, and `innerjoin(df, other; on = "store")` is `innerjoin(df, other, "store")`. The value of an option can be a string, as in Python, or a `Symbol`: `fill_null(; strategy = "forward")` is `fill_null(; strategy = :forward)`. An error for a method, such as `col("qty").sum()`, says how it is written here.

## Names that differ

The namespaces of expressions are modules, and `polars.selectors` is `Selectors`. In these tables, `|> f(x)` comes after an expression, as `.f(x)` does in Python:

| Python | Julia |
|---|---|
| `.str.contains(...)`, `.str.len_chars()` | `\|> Strings.contains(...)`, `\|> Strings.len_chars` |
| `.str.to_uppercase()`, `.str.to_lowercase()` | `\|> Strings.uppercase`, `\|> Strings.lowercase` |
| `.dt.year()`, `.dt.truncate("1mo")` | `\|> Dt.year`, `\|> Dt.truncate("1mo")` |
| `.list.len()`, `.list.get(0)` | `\|> Lists.lengths`, `\|> Lists.get(0)` |
| `.arr.len()`, `.arr.get(0)`, `.arr.to_list()` | `\|> Arrays.lengths`, `\|> Arrays.get(0)`, `\|> Arrays.to_list` |
| `.cat.len_chars()`, `series.dtype.categories` | `\|> Categoricals.len_chars`, `Categoricals.categories(series)` |
| `.list.eval(...)`, `.arr.eval(...)` | `\|> Lists.apply(...)`, `\|> Arrays.apply(...)` |
| `.map.get("a")`, `.map.keys()` | `\|> Maps.get("a")`, `\|> Maps.keys` |
| `.bin.size()`, `.bin.encode("hex")` | `\|> Binaries.size`, `\|> Binaries.encode("hex")` |
| `.struct.field("x")` | `\|> Structs.field("x")` |
| `.name.suffix("_x")`, `.name.keep()`, `.name.to_uppercase()` | `\|> suffix("_x")`, `\|> keep_name`, `\|> to_uppercase` |
| `.name.map(f)`, `.name.replace("a", "b")`, `.name.map_fields(f)` | `\|> map_name(f)`, `\|> replace_name("a", "b")`, `\|> map_fields(f)` |
| `cs.numeric()`, `cs.by_name("a")`, `cs.first()` | `Selectors.numeric()`, `Selectors.by_name("a")`, `Selectors.first()` |

A `Series` has these functions too: `s.cum_sum()` is `s |> cum_sum` and `s.dt.year()` is `s |> Dt.year`. The exceptions are functions that Julia has for every vector, such as `unique`, `sort` and `replace`: they do what they do for any vector.

!!! warning "`to_uppercase` changes the name of the column"
    `expr |> to_uppercase` and `expr |> to_lowercase` are Python's `.name.to_uppercase()` and `.name.to_lowercase()`. For the values, use `Strings.uppercase` and `Strings.lowercase`.

Functions that Julia already has keep Julia's name and its meaning:

| Python | Julia |
|---|---|
| `.product()` | `\|> prod` |
| `df.height`, `df.shape`, `df.columns`, `df.is_empty()` | `size(df, 1)`, `size(df)`, `names(df)`, `isempty(df)` |
| `df.schema`, `lf.collect_schema()` | `Polars.schema(df)`, `collect_schema(lf)` |
| `a // b`, `a % b` | `fld(a, b)`, `mod(a, b)` |
| `a ** b` | `a ^ b` |
| `~a`, `a & b`, `a \| b` | `!a` or `~a`, `a & b`, `a \| b` |
| `.truncate(2)`, `.log(10)` | `trunc(expr, 2)`, `log(10, expr)` |
| `.is_nan()`, `.is_null()` | `\|> is_nan`, `\|> is_null` |
| `.cast(pl.Int64)`, `pl.String`, `pl.Date`, `pl.Datetime` | `\|> cast(Int64)`, `String`, `Date`, `DateTime` |
| `pl.Datetime("ms", "UTC")` | `Polars.Datetime(:ms, "UTC")` |
| `df1.equals(df2)` | `df1 == df2`, or `equals(df1, df2)` |
| `df.join(other, on="k", how="left")` | `leftjoin(df, other, "k")`, and `innerjoin`, `rightjoin`, `outerjoin`, `semijoin`, `antijoin`, `crossjoin` |
| `df.update(other, on="k")`, `df.merge_sorted(other, key="k")` | `update(df, other, "k")`, `merge_sorted(df, other, "k")` |
| `pl.fold(acc, f, exprs)`, `pl.reduce(f, exprs)` | `fold(f, acc, exprs)`, `Polars.reduce(f, exprs)` |
| `pl.repeat(0, 3)`, `pl.ones(3)`, `pl.zeros(3)` | `Polars.repeat(0, 3)`, `Polars.ones(3)`, `Polars.zeros(3)` |
| `s.rolling_map(f, 3)`, `gb.map_groups(f)`, `lf.map_batches(f)` | `rolling_map(f, s, 3)`, `map_groups(f, gb)`, `map_batches(f, lf)` |
| `s.set(mask, 0)`, `s.scatter([0, 1], 5)` | `Polars.set(s, mask, 0)`, `scatter(s, [0, 1], 5)` |
| `df.sort("a", descending=True)` | `sort(df, "a"; rev = true)`, or `descending = true` |
| `df.unpivot(["a", "b"], index="id")` | `unpivot(df, ["a", "b"]; index = "id")` |
| `df.pivot("k", index="id", values="v")` | `pivot(df, "k"; index = "id", values = "v")` |
| `df.write_csv(path)` | `write_csv(df, path)`, or `write_csv(path, df)` |
| `df.fill_null(strategy="forward")` | `fill_null(df; strategy = "forward")` |
| `df.explode("a")`, `pl.col("a").explode()` | `explode(df, "a")`, `col("a") \|> explode` |
| `df.unique(subset=["a"])` | `unique(df, "a")`, or `unique(df; subset = ["a"])` |
| `df.rename({"a": "x"})` | `rename(df, "a" => "x")` |
| `pl.Config.set_engine_affinity("in-memory")` | `set_engine_affinity(:in_memory)` |
| `pl.all()`, `pl.exclude("a")` | `col("*")` or `Selectors.all()`, `exclude("a")` |
| `df.item()` | `Polars.item(df)` |
| `pl.DataFrame(data, schema={"a": pl.Int8, "b": pl.List(pl.String)})` | `DataFrame(data; schema = (a = Int8, b = Vector{String}))`, or `["a" => Int8, ...]` |
| `pl.DataFrame({"a": [1, "x"]}, strict=False)` | `DataFrame((; a = [1, "x"]); strict = false)` |
| `pl.read_csv(path, encoding="cp1252")` | `read_csv(path; encoding = "cp1252")`. For encodings that it doesn't know: `read_csv(StringDecoder(open(path), "SHIFT_JIS"))`, with StringEncodings.jl |
| `df.rows(named=True)`, `df.to_dicts()` | `Tables.rowtable(df)`, which has named tuples, and `to_dicts(df)` |
| `df.rows_by_key("k")`, `df.hash_rows()` | `rows_by_key(df, "k")`, `hash_rows(df)` |

Julia's `÷` and `%` round towards zero, as they do for numbers: `-7 ÷ 2` is `-3` and `-7 % 2` is `-1`, where Python's `//` and `%` give `-4` and `1`. For positive numbers, both are the same.

```@example python
select(
    DataFrame((; a = [-7, 7])),
    fld(col("a"), 2) |> alias("fld"), mod(col("a"), 2) |> alias("mod"),
    (col("a") ÷ 2) |> alias("÷"), (col("a") % 2) |> alias("%"),
)
```

Nothing changes the frame or the series it is given. `insert_column(df, 1, s)`, `replace_column(df, 1, s)`, `append(s, other)`, `scatter(s, [0, 1], 5)` and the like return a new one, where the methods of Python change theirs. So write `df = insert_column(df, 1, s)`.

```@example python
select(
    df,
    col("store") |> Strings.uppercase,
    col("day") |> Dt.year |> alias("year"),
    col("qty") |> prod |> alias("product"),
)
```

## A string is the name of a column, or a value

A string is a column in the same places as in Python: in `select`, `group_by`, `sort` and `over`, in place of a number (`Lists.get("index")`, `clip("low", "high")`, `is_between`, `datetime("year", "month", "day")`), as the values of `when`, and next to `-`, `*`, `/`, `^`, `&` and `|`. It is a value next to `+` and in a comparison, and where text makes sense: `col("store") == "north"`, `fill_null("none")`, `Strings.starts_with("n")`. For the text where a column is expected, write `lit("text")`. Two cases differ:

| | Python | Julia |
|---|---|---|
| a function with the name of a column | `pl.sum("qty")`, `pl.max("qty")`, `pl.coalesce("a", "b")` | `col("qty") \|> sum`, `col("qty") \|> max`, `coalesce(col("a"), "b")` |
| a list or vector as a value | `pl.lit([1, 2])` is one list | `lit([1, 2])` is a column with the values 1 and 2. Bytes such as `b"ab"` are one value |

!!! warning "`min(\"a\", \"b\")`, `first(\"a\")` and `coalesce(\"a\", \"b\")` are calls of Julia's functions"
    Functions such as `sum`, `min`, `max`, `first`, `coalesce`, `count` and `mean` are those of Julia, with methods for expressions. Given only strings, they do what Julia does with text: `min("a", "b")` and `coalesce("a", "b")` are `"a"`, so `select(df, coalesce("a", "b"))` selects the column `a`. Always give them a `col`.

```@example python
select(df, when(col("qty") > 1, lit("many"), "store") |> alias("label"), col("qty") |> sum |> alias("total"))
```

## `missing`, not `None`

A null is `missing`, and a column with nulls is read as a `Vector{Union{Missing, T}}`. `nothing` is not accepted as a value. `NaN` is a floating-point value and not a null, as in Python.

!!! warning "`sum` of a `Series` ignores nulls, `sum` of a `Vector` doesn't"
    `sum`, `mean`, `maximum`, `std`, `quantile` and the like ignore nulls as in Python, for an expression and for a `Series`: both `select(df, col("qty") |> sum)` and `sum(df["qty"])` are 6. A `Vector` follows the rule of Julia: `sum(collect(df["qty"]))` is `missing`, and `sum(skipmissing(collect(df["qty"])))` is 6. That rule also holds for a `Series` where you give a function first, as in `sum(abs, df["qty"])`, so that `count(ismissing, df["qty"])` works.

| Python | Julia |
|---|---|
| `None` | `missing` |
| `pl.col("a").is_null()` | `col("a") \|> is_null`. `col("a") \|> ismissing` is `false`, as an expression is not `missing` |
| `pl.col("a") == None` (always null) | `col("a") == missing` (always null) |
| `pl.col("a").eq_missing(pl.col("b"))` | `col("a") \|> eq_missing(col("b"))`, where two nulls are equal |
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
| an element of a column | `.get(0)`, `.gather([0, 1])` | `get(expr, 0)`, `\|> gather([0, 1])`: from 0 |
| an element of a list | `.list.get(0)`, `.list.slice(1, 2)` | `\|> Lists.get(0)`, `\|> Lists.slice(1, 2)`: from 0 |
| part of a string | `.str.slice(1, 2)` | `\|> Strings.slice(1, 2)`: from 0 |
| a field of a struct | `.struct[0]` | `\|> Structs.field_by_index(0)`: from 0 |
| a range of integers | `pl.int_range(0, 3)` is 0, 1, 2 | `int_range(0, 3)` is 0, 1, 2 |
| positions as results | `arg_sort`, `arg_min`, `arg_max`, `.str.find`, `rle_id` | the same numbers, from 0 |
| the day of the week, the month | 1 is Monday, 1 is January | the same |
| columns of a CSV file without a header | `column_0`, `column_1` | the same |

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
i = select(df, col("price") |> arg_max)[1, 1]
i, df[Int(i) + 1, :]
```

An expression has no brackets, as in Python: write `get(expr, 0)` or `expr |> gather([0, 2])`.

## Defaults that differ

| | Python | Julia |
|---|---|---|
| `df.describe()` | a length of time as `1 day, 12:00:00` | `1d 12h` |
| `df.corr()` | `NaN` for a column with a null | `cor(df)` leaves out the rows with a `missing` |
| `s.sum()` of an `Int32` column | overflows, as the expression does | `sum(series)` is an `Int64`, as in Julia, so it doesn't. The expression does |
| an Arrow file with a type that Polars doesn't know | an extension type | the type that its values are stored as, such as `String` for a `Symbol` of Julia |
| `df.slice(-5, -2)` | the last 5 rows | `slice(df, -5, -2)` leaves out the last 2 of these |

A number that you write in an expression takes the type of the column, as in Python: an `Int8` column plus `1` is `Int8`, and a `Float32` column times `2` is `Float32`. This is the case for every `Int64` and `Float64`, as these are the types that such numbers have in Julia. Values of all other types keep theirs, as `pl.lit(1, dtype=pl.Int16)` does:

```@example python
select(
    DataFrame((; n = Int8[1, 2])),
    (col("n") + 1) |> alias("Int8"),
    (col("n") + Int16(1)) |> alias("Int16"),
    (col("n") + lit(1; dtype = Int64)) |> alias("Int64"),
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

There is no counterpart for Delta Lake and Iceberg tables, the other settings of `pl.Config`, and queries on a GPU or in Polars Cloud. [Limitations](@ref) lists what else behaves differently.
