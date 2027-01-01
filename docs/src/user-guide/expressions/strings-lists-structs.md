# Strings, lists, and structs

Polars organizes type-specific expression operations into dedicated namespaces: `Strings` (matching Python's `.str`), `Lists` (`.list`), `Structs` (`.struct`), and `Dt` (`.dt`, covered in [Time series](@ref)).

```@setup str-list-struct
using Polars, Chain
```

## Strings

The `Strings` namespace provides case conversion, length, substring, regex, splitting, stripping, and parsing operations on `String` columns.

```@example str-list-struct
products = DataFrame((;
    name = ["  Espresso ", "Iced Latte", "Chai Latte", "Croissant"],
    sku = ["COF-001", "COF-002", "TEA-010", "BAK-004"],
))

select(
    products,
    col("name") |> Strings.strip_chars(" ") |> Strings.uppercase |> alias("clean_name"),
    col("name") |> Strings.contains_literal("Latte") |> alias("is_latte"),
    col("name") |> Strings.len_chars |> alias("n_chars"),
    col("sku") |> Strings.extract(raw"^([A-Z]+)-", 1) |> alias("dept"),
)
```

Note that `Strings.contains` treats its pattern as a regular expression by default, whereas `Strings.contains_literal` performs a plain substring match. `Strings.replace` and `Strings.replace_all` also accept `literal = true` for non-regex replacement:

```@example str-list-struct
select(
    products,
    col("sku") |> Strings.replace_all("-", "_"; literal = true) |> alias("sku_underscore"),
    col("sku") |> Strings.split("-") |> alias("sku_parts"),
)
```

See [String](@ref expr-string) in the API reference for all `Strings` functions.

## Lists

List columns arise naturally from `Strings.split`, from `implode` inside `group_by` + `agg`, or directly from Julia `Vector{Vector{T}}` columns. The `Lists` namespace operates on each row's list independently.

```@example str-list-struct
orders = DataFrame((;
    store = ["Downtown", "Downtown", "Downtown", "Riverside", "Riverside"],
    item = ["Espresso", "Latte", "Espresso", "Muffin", "Latte"],
    qty = [2, 1, 3, 4, 2],
))

per_store = @chain orders begin
    group_by("store"; maintain_order = true)
    agg(
        col("item") |> alias("items"),
        col("qty") |> alias("qtys"),
    )
end
```

Now apply `Lists` operations across each store's lists:

```@example str-list-struct
select(
    per_store,
    col("store"),
    col("items") |> Lists.lengths |> alias("n_orders"),
    col("items") |> Lists.unique_stable |> alias("distinct_items"),
    col("items") |> Lists.contains("Espresso") |> alias("sold_espresso"),
    col("qtys") |> Lists.sum |> alias("total_qty"),
    col("items") |> Lists.join(", ") |> alias("summary"),
)
```

To turn a `List` column back into one row per element, use `explode`:

```@example str-list-struct
explode(select(per_store, "store", "items"), "items")
```

See [List](@ref expr-list) in the API reference for set operations, slicing, sorting, and `Lists.apply` / `Lists.agg`.

### Arrays

If all lists have the same number of items, such as the coordinates of a point, the column can be an `Array`, which takes less memory and is faster. `Lists.to_array` or `concat_arr` make one, and the `Arrays` namespace (matching Python's `.arr`) has nearly the same functions as `Lists`:

```@example str-list-struct
points = DataFrame((; xyz = [[3, 1, 4], [1, 5, 9]]))
select(
    points,
    col("xyz") |> Lists.to_array(3) |> Arrays.sum |> alias("sum"),
    col("xyz") |> Lists.to_array(3) |> Arrays.get(0) |> alias("x"),
)
```

See [Array](@ref expr-array) in the API reference.

## Categories

A column of text that has few different values, each of them many times, is smaller and faster as a `Categorical` or an `Enum`. For an `Enum`, the values are known in advance, any other one is an error, and it is sorted in their order. [`cast_categorical`](@ref) and [`cast_enum`](@ref) convert a column, and a vector of the values of an `@enum` of Julia makes an `Enum` as well:

```@example str-list-struct
shirts = DataFrame((; id = 1:4, size = ["M", "S", "L", "S"]))
@chain shirts begin
    with_columns(col("size") |> cast_enum(["S", "M", "L"]))
    sort("size", "id")
end
```

The `Categoricals` namespace (matching Python's `.cat`) has some functions of `Strings` for them, which compute the result only once for each category. See [Categorical](@ref expr-categorical) in the API reference.

## Structs

A `Struct` column groups multiple named fields into a single column (represented in Julia as a `Vector{<:NamedTuple}`). Struct columns can be constructed directly from `NamedTuple`s, built from existing columns with `as_struct`, or produced by expressions like `value_counts` and `rle`.

```@example str-list-struct
people = DataFrame((;
    id = [1, 2],
    profile = [
        (name = "Alice", city = "Melbourne"),
        (name = "Ben", city = "Sydney"),
    ],
))
```

Extract individual fields with `Structs.field_by_name` or `Structs.field_by_index`:

```@example str-list-struct
select(
    people,
    col("id"),
    col("profile") |> Structs.field_by_name("name") |> alias("name"),
    col("profile") |> Structs.field_by_name("city") |> alias("city"),
)
```

Or unpack every field of a struct column into top-level dataframe columns at once with `unnest`:

```@example str-list-struct
unnest(people, "profile")
```

To pack multiple columns into a struct column, use `as_struct`:

```@example str-list-struct
coords = DataFrame((; x = [1.0, 2.0], y = [3.0, 4.0]))
packed = select(coords, as_struct(col("x"), col("y")) |> alias("point"))
unnest(packed, "point")
```

See [Struct](@ref expr-struct) in the API reference for renaming, adding/updating fields (`Structs.with_fields`), and JSON encoding.
