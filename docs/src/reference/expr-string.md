# [String](@id expr-string)

The `Strings` namespace (matching Python Polars' `Expr.str`) provides text, substring, regex, and date-parsing operations on `String` columns.

```@setup strings
using Polars
```

## Case and length

```@docs
Polars.Strings.uppercase
Polars.Strings.lowercase
Polars.Strings.titlecase
Polars.Strings.len_chars
Polars.Strings.len_bytes
Polars.Strings.reverse
```

```@example strings
df_case = DataFrame((; s = ["Hello World", "foo BAR"]))
select(
    df_case,
    col("s") |> Strings.uppercase |> alias("upper"),
    col("s") |> Strings.lowercase |> alias("lower"),
    col("s") |> Strings.titlecase |> alias("title"),
    col("s") |> Strings.len_chars |> alias("chars"),
    col("s") |> Strings.len_bytes |> alias("bytes"),
)
```

## Substring operations

```@docs
Polars.Strings.slice
Polars.Strings.head
Polars.Strings.tail
```

```@example strings
df_sub = DataFrame((; s = ["Hello World"]))
select(
    df_sub,
    col("s") |> Strings.head(5) |> alias("head"),
    col("s") |> Strings.tail(5) |> alias("tail"),
    col("s") |> Strings.slice(0, 5) |> alias("slice"),
)
```

## Searching and matching

```@docs
Polars.Strings.contains
Polars.Strings.contains_literal
Polars.Strings.contains_any
Polars.Strings.extract_many
Polars.Strings.find_many
Polars.Strings.find
Polars.Strings.starts_with
Polars.Strings.ends_with
Polars.Strings.extract
Polars.Strings.extract_all
Polars.Strings.extract_groups
Polars.Strings.count_matches
Polars.Strings.escape_regex
```

```@example strings
df_match = DataFrame((; s = ["Hello World", "foo BAR"]))
select(
    df_match,
    col("s") |> Strings.starts_with("Hello") |> alias("starts"),
    col("s") |> Strings.ends_with("World") |> alias("ends"),
    col("s") |> Strings.contains_literal("oo") |> alias("has_oo"),
)
```

Extracting capture groups and repeated matches:

```@example strings
df_email = DataFrame((; email = ["alice@example.com", "bob@test.org"]))
select(df_email, col("email") |> Strings.extract(raw"@(.+)", 1) |> alias("domain"))
```

```@example strings
select(
    DataFrame((; s = ["cat hat bat"])),
    col("s") |> Strings.extract_all(raw"\w+at") |> alias("matches"),
)
```

## Replacement, splitting, and stripping

```@docs
Polars.Strings.replace
Polars.Strings.replace_all
Polars.Strings.replace_n
Polars.Strings.replace_many
Polars.Strings.split
Polars.Strings.split_exact
Polars.Strings.splitn
Polars.Strings.strip_chars
Polars.Strings.strip_chars_start
Polars.Strings.strip_chars_end
Polars.Strings.strip_prefix
Polars.Strings.strip_suffix
Polars.Strings.pad_start
Polars.Strings.pad_end
Polars.Strings.zfill
```

```@example strings
select(
    DataFrame((; s = ["  padded  "])),
    col("s") |> Strings.strip_chars(" ") |> alias("stripped"),
)
```

```@example strings
select(
    DataFrame((; s = ["prefix_val_suffix"])),
    col("s") |> Strings.strip_prefix("prefix_") |> Strings.strip_suffix("_suffix") |> alias("clean"),
)
```

```@example strings
select(
    DataFrame((; s = ["a,b,c"])),
    col("s") |> Strings.split(",") |> alias("parts"),
)
```

```@example strings
select(
    DataFrame((; s = ["hello world", "foo bar"])),
    col("s") |> Strings.replace_all("o", "0") |> alias("replaced"),
    col("s") |> Strings.replace_many("hello" => "bye", "foo" => "baz") |> alias("replaced_many"),
)
```

```@example strings
select(
    DataFrame((; n = [7, 42])),
    col("n") |> cast(String) |> Strings.zfill(4) |> alias("padded"),
)
```

## Parsing

```@docs
Polars.Strings.to_date
Polars.Strings.to_datetime
Polars.Strings.to_time
Polars.Strings.to_integer
Polars.Strings.to_decimal
Polars.Strings.json_decode
Polars.Strings.json_path_match
```

```@example strings
df_dates = DataFrame((; s = ["2024-03-15", "2024-06-01"]))
select(
    df_dates,
    col("s") |> Strings.to_date(; format = "%Y-%m-%d") |> alias("d"),
    col("s") |> Strings.to_datetime(; format = "%Y-%m-%d") |> alias("dt"),
)
```

Text of numbers in another base than 10 becomes integers with `Strings.to_integer`:

```@example strings
select(DataFrame((; s = ["ff", "1a"])), col("s") |> Strings.to_integer(; base = 16) |> alias("n"))
```

JSON held in a text column is read into a column of the type given, or one value of it as text:

```@example strings
df_json = DataFrame((; j = ["{\"id\": 1, \"tags\": [\"a\", \"b\"]}", "{\"id\": 2, \"tags\": []}"]))
select(
    df_json,
    col("j") |> Strings.json_decode(@NamedTuple{id::Int64, tags::Vector{String}}) |> alias("decoded"),
    col("j") |> Strings.json_path_match("\$.tags[0]") |> alias("first_tag"),
)
```

## Encoding and Unicode

```@docs
Polars.Strings.encode
Polars.Strings.decode
Polars.Strings.normalize
```

```@example strings
select(
    DataFrame((; s = ["polars", "ﬁne"])),
    col("s") |> Strings.encode(:base64) |> alias("encoded"),
    col("s") |> Strings.encode(:hex) |> Strings.decode(:hex) |> cast(String) |> alias("decoded"),
    col("s") |> Strings.normalize(:NFKC) |> alias("normalized"),
)
```

## Joining

```@docs
Polars.Strings.join
```

```@example strings
select(
    DataFrame((; s = ["a", "b", "c"])),
    Strings.join(col("s"), "-") |> alias("joined"),
)
```

## Curried forms

All multi-argument and keyword `Strings` functions except `Strings.join` and `Strings.extract_groups` provide curried forms for `|>` pipelines (see [Curried forms for pipe-based composition](@ref)). Unary operations (`uppercase`, `lowercase`, `titlecase`, `len_chars`, `len_bytes`, `reverse`, `escape_regex`) work with `|>` directly.
