# [Array](@id expr-array)

The `Arrays` namespace (matching Python Polars' `Expr.arr`) provides operations on `Array`-typed columns, whose values all have the same number of items. A column of lists becomes one with [`Lists.to_array`](@ref Polars.Lists.to_array), and [`concat_arr`](@ref) makes one from several columns.

```@setup arrays
using Polars
```

```@docs
Polars.Arrays.lengths
Polars.Arrays.max
Polars.Arrays.min
Polars.Arrays.sum
Polars.Arrays.mean
Polars.Arrays.median
Polars.Arrays.std
Polars.Arrays.var
Polars.Arrays.arg_max
Polars.Arrays.arg_min
Polars.Arrays.any
Polars.Arrays.all
Polars.Arrays.n_unique
Polars.Arrays.first
Polars.Arrays.last
Polars.Arrays.get
Polars.Arrays.head
Polars.Arrays.tail
Polars.Arrays.slice
Polars.Arrays.contains
Polars.Arrays.count_matches
Polars.Arrays.dot
Polars.Arrays.join
Polars.Arrays.sort
Polars.Arrays.reverse
Polars.Arrays.shift
Polars.Arrays.unique
Polars.Arrays.unique_stable
Polars.Arrays.apply
Polars.Arrays.agg
Polars.Arrays.to_list
Polars.Arrays.to_struct
Polars.Arrays.explode
```

```@example arrays
points = select(
    DataFrame((; xyz = [[3, 1, 4], [1, 5, 9]])),
    col("xyz") |> Lists.to_array(3),
)
select(
    points,
    col("xyz") |> Arrays.sum |> alias("sum"),
    col("xyz") |> Arrays.get(0) |> alias("x"),
    col("xyz") |> Arrays.sort |> alias("sorted"),
    col("xyz") |> Arrays.tail(2; as_array = true) |> alias("yz"),
)
```

`Arrays.apply` runs any expression on the items of each row, and `Arrays.agg` one that gives a single result:

```@example arrays
select(
    points,
    col("xyz") |> Arrays.apply(element() * 10) |> alias("times 10"),
    col("xyz") |> Arrays.agg((element() |> max) - (element() |> min)) |> alias("range"),
)
```

Those with arguments have a piped form, as in `col("xyz") |> Arrays.get(0)`, the same as in [`Lists`](@ref expr-list).

For everything that only `Lists` has, convert the column with `Arrays.to_list`. To get a row for each item, use [`explode`](@ref).
