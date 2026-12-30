# Changelog

## 0.13.0

### Breaking

- **`drop_nulls(df, String[])` drops nothing, as in Python.** It looked at all columns before, as `drop_nulls(df)` does.

### New

- **`Enum` columns:** `cast_enum` casts to strings that can only be one of the categories given, and that are sorted in the order of these. The categories can also come from a Julia `@enum`.
- **Reading CSV files:** `read_csv` and `scan_csv` take `null_values` (several values, or one for each column), `schema`, `infer_schema`, `decimal_comma`, `eol_char`, `skip_lines` and `raise_if_empty`.
- **Partitioned files:** `sink_csv`, `sink_ipc` and `sink_ndjson` take a `PartitionByKey`, as `sink_parquet` does.
- **Business days:** `business_day_count`, `Dt.add_business_days` and `Dt.is_business_day`, and `Dt.days_in_month`.
- **Text:** `Strings.replace_many`, `extract_many`, `find_many`, `encode`, `decode` and `normalize`.
- **Expressions:** `is_close` and `≈`, `is_sorted`, `round_sig_figs` and `trunc`.
- **Frames:** `drop_nans`, `isempty(df)` and `cor(df)`.

## 0.12.0

### Breaking

- **`cast`, the other `cast_*` functions and `from_epoch` raise a `PolarsError` for a value that can't be cast, as in Python, instead of making it `missing`.** Write `cast(expr, Int64; strict = false)` for what they did before, and a cast such as `cast(expr, Date; strict = false)` instead of `from_epoch`.
- **`rank` gives values that are equal the average of their ranks, as a `Float64`, as in Python.** Write `rank(expr; method = :dense)` for what it did before.
- **`ewm_mean`, `ewm_std` and `ewm_var` count the rows with `missing` for the weights, as in Python.** Write `ignore_nulls = true` for what they did before. Columns without `missing` give the same as before.

### New

- **Categorical columns:** the functions of `Categoricals`, such as `Categoricals.starts_with` and `Categoricals.get_categories`.
- **Array columns:** the functions of `Arrays`, such as `Arrays.sum`, `Arrays.get`, `Arrays.contains` and `Arrays.to_struct`.
- **Expressions:** `eq_missing`, `ne_missing`, `fold`, `Dt.month_start`, `Dt.month_end`, `Strings.to_integer` and `Strings.reverse`.
- **Frames:** `update` and `merge_sorted`.
- **Windows:** the library is there for 64-bit Windows too.

### Fixed

- **A string in place of an index, a length or another number is the name of a column, as in Python.** `Lists.get(expr, "index")`, `Lists.shift`, `Lists.head`, `shift`, `pct_change` and `arctan2` gave wrong values without an error, and `Strings.head`, `clip` and others raised one.
- A write through a symbolic link to a file that isn't there leaves no part of that file behind if it fails.

## 0.11.0

### Breaking

- **`nth` and `Selectors.by_index` count from 0, as in Python and as all other functions here do. `nth(1)` is now the second column, without an error: subtract 1 from the positive positions in your code.** Negative ones stay as they are. Brackets still count from 1.
- An unsigned integer as the number of a row, in `df[i, :]` or `series[i]`, is an error. These come from functions such as `arg_max` and `arg_sort`, which count from 0, so they gave the row before the right one. Write `Int(i) + 1` for a position, and `Int(i)` for a number that counts from 1, such as a length.
- `print(df)` and `string(df)` give the table instead of one line with the size.
- `write_parquet` into a folder that doesn't exist raises a `PolarsError` instead of a `SystemError`.
- A `nothing` in the values of a column raises an `ArgumentError`, which says to use `missing`, instead of a `PolarsError`.

### New

- **Expressions:** `rolling_*_by`, `rolling` of an expression, `Polars.mode`, `approx_n_unique`, `unique_counts`, `hist`, `Polars.sample`, `search_sorted`, `index_of`, `arg_true`, `peak_min`, `peak_max`, `repeat_by`, `hash_values`, `int_ranges`, `Strings.json_decode`, `Strings.json_path_match`, `Strings.contains_any` and `Strings.to_time`. `mode` and `sample` are not exported, as StatsBase.jl has functions of these names, which accept an expression too.
- **Frames:** `join_where`, `to_dummies`, `unstack`, `collect_all`, `map_groups`, `glimpse`, `estimated_size`, `set_sorted`, `hstack` of two frames, `rename` with a function, `concat` with `how = :align`, and shortcuts such as `sum` and `len` on the result of `group_by`.
- **Reading:** lists of paths, paths that start with `~/`, files that are in memory, `new_columns` and `encoding` for CSV, and a `schema` for JSON.
- **Writing it shorter:** new columns as keywords in `select`, `with_columns` and `agg`, `when` without an `otherwise`, `replace` with pairs or a dictionary, `[df1; df2]`, `[df1 df2]`, `DataFrame("a" => [1, 2])`, and `over` with several `order_by` columns.
- Ctrl-C stops a running query.
- Errors say what to write instead of the Python form, and the user guide has a page for those who come from Python.

### Changed

- The joins and `describe` are the same functions as those of DataFrames.jl, `shuffle` is that of Random, and `dot` and `rank` are those of LinearAlgebra. They work for the types of both packages when both are loaded with `using`, where Julia reported them as not defined before.
- An expression is shown as polars writes it.

### Fixed

- Files of `write_parquet` with lists of strings can be read by pandas.

## 0.10.1

### Breaking

- `lit(::DateTime)` makes a value in microseconds instead of nanoseconds, as in Python. Compared with a column in nanoseconds, it equals all times within its microsecond.

### Fixed

- `col("x") |> filter(condition)` returned the values of the condition, filtered by `x`.
- Comparing a `Date` before 1678 or after 2262 with a `DateTime` gave `missing`.

## 0.10.0

### Breaking

- `Decimal` columns have the element type `Decimal{P, S, Int128}` of DataDecimals.jl instead of `Any`.

### New

- Selectors can be used wherever an expression can.
- `Dates` periods are accepted wherever polars takes a length of time, and a `ZonedDateTime` can be a value.
- `df[1:2, :]`, `df[mask, :]` and the like return a `DataFrame`.
- `Array` columns can be read, and Julia's decimals can be values and columns.
- The first query of a session takes about half the time or less.

### Fixed

- A `Decimal` or `Array` field of a struct could be read as `missing`.
