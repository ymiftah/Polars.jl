# Changelog

## 0.19.0

Polars.jl now has the code of Python Polars 2.2, and gives the results that it gives. Python's [guide to version 2](https://docs.pola.rs/releases/upgrade/2/) has the reasons for most of these changes.

### Breaking

**Queries**

- **The queries of a `LazyFrame` run on the streaming engine, which keeps the order of the rows only where the query asks for it.** `unpivot`, `unique`, `group_by` and the joins can return them in another order. Ask for an order with `maintain_order = true` or `sort`, or choose the old engine: `collect(lf; engine = :in_memory)` for a query, `set_engine_affinity(:in_memory)` for all of them. The functions of a `DataFrame` still run on the old one.
- **`profile` is gone,** as it is in Python.

**Frames**

- **`concat(frames; how = :horizontal)` needs frames with the same number of rows.** Write `how = :horizontal_extend` to fill the shorter ones with nulls, as before.
- **`explode` leaves out empty lists,** and so do `flatten`, `Lists.explode` and `Arrays.explode`. Write `empty_as_null = true` for a null instead.
- **A frame without columns can have rows:** `drop(df, "a")` of a frame with only this column has as many as before, and so `size(df, 1)` isn't 0. `transpose` of a frame without rows gives one with a row for each column instead of an error.
- **`mean`, `median` and `quantile` of text are an error in `group_by` too,** also in `mean(group_by(df, "g"))`. They gave nulls. Write `agg(group_by(df, "g"), Selectors.numeric() |> mean)`.

**Types and values**

- **Dictionaries whose keys aren't names become a column of maps,** and are read as a `Dict`: `DataFrame(; x = [Dict(1 => "a")])`. They were lists of pairs, which `col("x") |> Maps.entries` gives. Dictionaries with names, such as `Dict("a" => 1)`, are still structs, unless the type of the column is given: `DataFrame(...; schema_overrides = (x = Dict{String, Int},))`.
- **`is_in` needs values of the type of the column.** `col("int") |> is_in([1.0, 2.5])` is an error: write `col("int") |> cast(Float64) |> is_in([1.0, 2.5])`. The same is true for times with and without a time zone. In turn, times of another unit are now found, and a text that an Enum doesn't have is just not in it.
- **`cast` no longer does these conversions:**

  | Instead of | write |
  |---|---|
  | text to times: `cast(Date)`, `cast(DateTime)`, `cast(Time)` | `Strings.to_date`, `Strings.to_datetime`, `Strings.to_time` |
  | numbers to categories: `cast_enum(["a", "b"])` | `cast(UInt8) \|> Categoricals.to(["a", "b"])` |
  | categories to numbers: `cast(Int)` | `Categoricals.physical \|> cast(Int)` |
  | a value to a list: `cast(Vector{Int})` | `concat_list(col("x"))` |
  | a struct to one with other fields | `cast(T; strict = false)` |

- **`&`, `\|` and `xor` of a `Bool` and a number are an error.** Cast the `Bool`s: `(col("flag") |> cast(Int)) & col("n")`.
- **`log`, `exp` and the like of anything but numbers are an error,** and so are `std` and `var` of lengths of time. Write `col("x") |> Dt.total_microseconds |> std |> cast(Microsecond)`.
- **A `DateTime` next to a column in nanoseconds makes the comparison in microseconds,** so that `00:00:00.000000005` equals `00:00:00`. Compare with `cast(lit(time), DateTime; time_unit = :ns)` to keep all digits.
- `Lists.to_struct` and `Arrays.to_struct` of a null are null, and not a struct of nulls.

**Expressions**

- **`Strings.find`, `Strings.find_many` and `Strings.zfill` count characters, not bytes.** For bytes, use `cast(Vector{UInt8}) |> Binaries.find(b"a")`.
- **`datetime("year", "month", "day")` is called `year`,** after its first argument, and `Polars.repeat(col("x") |> first, 3)` is called `x`. Write `|> alias("datetime")`.
- **Where a single value is expected, a column is an error:** in `get(expr, i)`, for which there is `gather(expr, i)`, and in `pct_change`. So is `missing` in `shift`.
- **`Lists.gather` takes a list of positions for each list.** For one position, write `Lists.get(col("l"), col("i"))`.
- **`Structs.rename_fields` needs a name for each field.**
- **`hash_values` has one `seed`, and gives other values.**
- A selector next to `col`, as in `Selectors.integer() & col("a")`, calculates with the values of the columns. It was an error. Write `Selectors.by_name("a")` to combine the selections.
- `Dt.datetime` is gone: write `Dt.replace_time_zone(nothing)`. So is `Dt.with_time_unit`: write `to_physical |> cast_datetime(; time_unit = :ms)`. For `Categoricals.get_categories`, there is `Categoricals.categories(series)` for an Enum, and `unique` for a Categorical.

**Files**

- **The columns of a CSV file without a header are called `column_0`, `column_1` and so on.** They began with `column_1`.
- **`read_csv(path; columns = ["b", "a"])` returns the columns in this order.** It was the one of the file.
- **`schema` of `read_csv` and `scan_csv` finds the columns by their names** if the file has a header. For other names, leave the header out with `has_header = false, skip_rows = 1`, or use `new_columns`, which now needs a name for each column. Write `rename(df, "a" => "x")` for some of them.
- **These options have the names of Python:**

  | Before | Now |
  |---|---|
  | `allow_missing_columns = true` | `missing_columns = :insert` |
  | `allow_extra_columns = true` | `extra_columns = :ignore`, which `scan_csv` has too |
  | `missing_is_null = false` | `empty_string_is_null = false` |
  | `rechunk`, `cache` | nothing: they made no difference to the result |

- **The types of several CSV files are found from the first 10 of them,** not only from the first. Choose another number with `infer_schema_files`.
- **`write_csv` and `write_ndjson` with a `compression` need a path that says so,** such as `data.csv.gz`. Write `check_extension = false` for another one.
- An Enum column of a Parquet file that isn't from Polars is read as text.

### Added

- **Maps:** columns with a dictionary in each row, from `Dict`s, Parquet files and Arrow tables, and `Lists.to_map`. The module `Maps` has `get`, `contains_key`, `keys`, `values`, `entries` and `lengths`.
- **`bin_intervals`, `bin_quantiles` and `bin_ranks`** for sorting values into bins. Python recommends them instead of `cut` and `qcut`, which still work.
- `date_diff`, `approx_quantile`, `x_log_y`, `Polars.erf`, `Polars.erfc`, `Arrays.dot`, `Binaries.find`, `Binaries.find_many`, `Strings.from_code_point`, `Structs.apply`, `Structs.drop`, `strip_name_prefix`, `strip_name_suffix`, `Categoricals.to` and `Categoricals.categories`.
- `shift` and `interpolate` of a frame, and `DataFrame(; height = 3)`, which has 3 rows and no columns.
- `join_where(a, b, conditions...; how = :left)`, also `:right` and `:full`.
- `set_engine_affinity`, and in `QueryOptFlags`, `join_order` and `row_estimate`.
- In `Polars.Meta`: `is_scalar`, `is_length_preserving`, `is_known_length` and `is_row_separable`.

### Fixed

- Most of the errors and wrong results of the streaming engine are gone, such as those of `join_asof` with `by`, of comparisons with `shift`, and of repeated keys after `rolling`. The [limitations](https://ymiftah.github.io/Polars.jl/dev/limitations) have the few that are left.
- Nested `over`, `arg_sort_by` with several columns in groups, `rolling_rank_by` with equal times, and `cumulative_eval` with `min_samples = 0` give the right results.
- `sort_by` with several keys that are lists or structs, and `select` after `crossjoin` and `filter`, no longer fail.

## 0.18.0

This version adds the functions of Python that were still missing for data frames, queries, columns and files.

### Added

**Columns (`Series`)**

- **A `Series` has the functions of expressions,** also those of `Strings`, `Dt`, `Lists`, `Arrays`, `Structs`, `Categoricals` and `Binaries`: `s |> cum_sum`, `is_in(s, [1, 2])`, `s |> Dt.year`. What Julia has for every vector, such as `sort` and `unique`, stays as it is, and what it only has for numbers, such as `abs`, `round` and `log`, works on each value. Until now, most of these calls were errors.
- `append`, `scatter`, `Polars.set`, `zip_with`, `new_from_index`, `shrink_dtype`, `to_frame`, `equals`, `is_empty`, `chunk_lengths`, `n_chunks` and `rechunk`. They return a new `Series`, and don't change the one they are given.

**Expressions**

- **Functions for binary columns,** in the new module `Binaries`: `size`, `contains`, `starts_with`, `ends_with`, `encode`, `decode`, `reinterpret`, `get`, `slice`, `head` and `tail`.
- `Polars.repeat`, `Polars.ones`, `Polars.zeros` and `row_index`.
- `Polars.reduce`, `cum_fold`, `cum_reduce` and `rolling_map`, which call a function of Julia, and `rolling_rank_by`.
- `map_name`, `replace_name` and `map_fields` for the names of columns and fields.
- `Structs.field`, also for several fields or a pattern, `Structs.unnest`, and `field("a")` for a field inside of `Structs.with_fields`.
- `Lists.explode`, `Lists.concat`, `Arrays.explode` and `escape_regex`.
- `weights` for `rolling_mean`, `rolling_sum` and the other functions of a window of rows.
- `include_breaks` for `cut`, `qcut` and `qcut_uniform`, `nulls_equal` for `is_in`, `wrap_numerical` for `cast`, `maintain_order` for `implode`, `strict` and `literal` for `Strings.find` and `Strings.split`, and `inclusive` for `Strings.split_exact`.
- `Selectors.is_selector`, `Selectors.expand_selector`, and in `Polars.Meta`: `eq`, `ne`, `pop`, `is_regex_projection`, `is_column_selection`, `as_selector` and `as_expression`.

**Frames and queries**

- `align_frames`, `match_to_schema`, `to_dicts`, `rows_by_key`, `to_struct`, `hash_rows`, `insert_column`, `replace_column`, `clear`, `equals`, `is_empty` and `fold(f, df)`.
- `partition_by(df, "g"; as_dict = true)`.
- **`map_batches(f, lf)` and `map_groups(f, group_by(lf, "g"))`:** a function of Julia for the frames of a query.
- **`profile(lf)`** for the time that each step of a query takes, `inspect`, `explain_all`, and `explain(lf; format = :tree)`.
- **`QueryOptFlags`** turns off some of the optimizations: `collect(lf; optimizations = QueryOptFlags(; predicate_pushdown = false))`.
- `set_random_seed` and `thread_pool_size`.

**Files**

- **`scan_lines` and `read_lines`** for lines of text, **`read_ipc_stream` and `write_ipc_stream`** for the stream format of Arrow, and **`json_normalize`** for nested dictionaries.
- `read_parquet_schema`, `read_parquet_metadata` and `read_ipc_schema`.
- `metadata` for writing Parquet, and `schema` and `hidden_file_prefix` for reading it.
- `compression` for `write_ndjson` and `sink_ndjson`, and for `write_csv` to an `IO`. `float_scientific` for CSV.

### Changed

- The message for a method of Python, such as `df.glimpse()`, knows the new functions.

## 0.17.0

About 65,000 pairs of queries were run with Python and with Polars.jl, and their results, types, names and times compared. This version fixes what differed.

### Breaking

Where a call gave another result than the same one in Python, it now gives that of Python:

- **`df1 == df2` compares as `equals` of Python does.** Frames whose times differ by less than a millisecond, whose times are in other time zones, or that are empty and have columns of other types are no longer equal.
- **`rolling_sum_by` is 0 for a window without a value,** as `sum` is, and no longer `missing`. Write `min_samples = 1` for the old result.
- **`Lists.union(col("a"), "b")` takes `"b"` for the column,** and so do `Lists.set_difference`, `Lists.set_intersection` and `Lists.set_symmetric_difference`. Write `["b"]` for the text.
- **Set operations of a list with a vector, such as `Lists.union([1])`, keep the type of the list.** `UInt64` became `Float64` and lost digits, `Int8` became `Int64`, and an `Enum` became text.
- **`lit(b"ab")` is one binary value,** not a column of two numbers. Write `lit(collect(b"ab"))` for these.
- **`unpivot(df, ["a", "a"])` has the rows of `a` twice,** as the columns say.
- **`DataFrame(a = [1, 2], strict = false)` takes `strict` for the option,** if it is a single `Bool`, and not for a column. Write `strict = [false, false]` for a column.
- **A column of named tuples whose fields don't have the same type, such as `[(a = 1,), (a = "x",)]`, is an error.** The numbers silently became text. Write `strict = false` for that. As rows, they are read as before.
- **`read_csv` and `read_ipc` with `columns` and `row_index_name`** count the columns without the one of the index, which they always include. In `read_csv`, `new_columns` are the names of the columns of the result, where the index comes first, and not those of the first columns in the file.
- **`slice(df, -5, -2)` leaves out the last 2 of these 5 rows,** as `slice(df, 5, -2)` does. It gave all 5, as Python does.
- **An empty `labels` of `cut`, `qcut` and `qcut_uniform` is an error.** Leave it out for the intervals as labels.
- **`remove(df)` without a condition gives no rows,** and `filter(df)` all of them. They were an error and a function.
- `quantile(series, 0.9; method = :linear)` of decimals is a `Float64`, and no longer rounded to the digits of the column.

### Added

- **`Polars.Datetime(:ms, "UTC")`, the type of a column with another unit or a time zone,** for `schema`, `schema_overrides`, `cast`, `return_type` and `Selectors.by_dtype`.
- **Named tuples and bytes are values:** `col("st") == (a = 1, b = "x")`, `fill_null(col("bin"), b"none")`. In `replace_strict` and `Polars.replace`, lists are as well.
- `÷` and `%` work for columns of lists, arrays and structs, as `fld` and `mod` do.
- `shift`, `pct_change`, `top_k` and `bottom_k` of a `Series`. They gave a function.
- More options have their names of Python: `group_by(df; name = expr)`, `over(x; partition_by = "g")`, `pivot(df; on = "g")`, `partition_by(df; by = "g")`, `fill_null(df; value = 0)`, `estimated_size(df; unit = :mb)`, `update(a, b; on = "t")`, `merge_sorted(a, b; key = "t")`, `transpose(df; include_header, header_name, column_names)`, `nth(5; strict = false)`, and `require_all = false` of `Selectors.by_name` and `Selectors.by_index`.
- `join_asof` has the option `coalesce`, and `coalesce = nothing` is the default of each join.
- `top_k_by("o")` and `bottom_k_by("o")` without `k` give 5 rows.
- `write_csv`, `write_ndjson` and `write_ipc` to a path have all options of `sink_csv`, `sink_ndjson` and `sink_ipc`, such as `compression` and `mkdir`, and can write to cloud storage.
- `schema_overrides = [String, Int8]` of `read_csv` gives the types by position.
- `Polars.datetime(...; ambiguous = expr)`, `when(true, x)`, `repeat_by(missing)`, and `Int128` and `UInt128` in `Strings.to_integer` and `int_range`.
- `map_elements` and `map_batches` take functions whose vectors or named tuples have a `missing` inside, and with `returns_scalar`, functions that return bytes.

### Changed

- **The library uses another memory allocator, as Python's does.** This makes queries with large results faster, such as `unpivot` and `int_ranges` by about a quarter.
- **A `Series` is read about as fast as a vector.** `series .* 2` for a million values takes 2 ms instead of 90, and so do loops, `map`, `vcat`, `cumsum` and the like. `series[1]` and `df[1]` are 10 times as fast.
- `col("x") % 10` and `col("x") ÷ 10` are about 4 times as fast, `write_csv` and `write_ndjson` to a path 1.5 and 2 times, and `df1 == df2` about 10 times.
- Small lists and structs are read up to 13 times as fast, such as those that a function gets in `agg`.
- The first `unpivot`, `pivot` and `df[rows, :]` of a session are faster, and so is the first `DataFrame` if TimeZones.jl, CategoricalArrays.jl or JSON.jl is loaded: 0.3 seconds instead of 2.

### Fixed

- **`col("day") + (Hour(12) + Minute(720))` gave the wrong day for a `Date` column:** each length of time was rounded to days by itself.
- **`cor(a, b)` and `cov(a, b)` of two `Series` were `missing` if one has a null.** They leave out such pairs, as in Python.
- `%` of a negative `Float32` or `Float64` and a much larger divisor lost digits.
- `DataFrame(Pair{String, Any}["a" => [1, 2], "b" => ["x", "y"]])` failed, or gave the columns `first` and `second`.
- A column `Union{}[]` was one of dates with a time zone. It has the type `Null`.
- **`sink_*` and `write_parquet` to a `file:///` URI replaced a link, a pipe or a device with a new file.** They write to it, as with a path.
- A frame of an unnamed `Series` and one called `column_0` was an error.
- A column whose name has a NUL can be read as a row, as in `df[1, :]`, and through Tables.jl.
- `df[Int32(1)]` is the first column, and `df[["a", :b]]` these two. Both were a `MethodError`.
- `describe` shows the minimum and maximum of a `Binary` column.
- `Selectors.exclude("*")` and `Selectors.exclude("^a$")` leave out the column with that name.
- A join with both `on` and `left_on` is an error. It ignored `on`.
- Errors say what to write for the methods of Python that have another name here or don't exist, such as `df.pipe` and `df.map_rows`, for an expression after a pipe, as in `|> over(col("g"))`, and for `maximum(df)`.

## 0.16.0

### Breaking

- **`tail` is a function of Polars, as `head` is,** and no longer that of `Base`, which isn't exported. `tail(df, 3)` works as before. Only `Base.tail(df, 3)` has to become `tail(df, 3)`.
- **`rank` is a function of Polars,** and no longer that of LinearAlgebra. If you load both packages with `using`, Julia asks which one you mean: write `Polars.rank`, or `using Polars: rank` once.
- **`time` without any expression is `Polars.time`,** as `time` belongs to Julia: write `Polars.time(9, 30)` in place of `time(9, 30)`, and `Polars.time("h", "m")` in place of `time("h", "m")`. With an expression, as in `time(col("h"), 30)`, nothing changes.
- **`n_unique(df; subset = "*")` counts rows,** as it does with any other expression that stands for several columns, such as `col("a", "b")`, and as Python does since polars 2.0. It was the number of different values in the first of them: name only that one to get it. Without any columns, as in `subset = String[]`, it is 1 instead of an error.

### Added

- `cast(df, T)` for a whole frame takes all the types that `cast(expr, T)` takes, such as `Int128`, `Decimal{10, 2}` and `DateTime`, and its options, such as `time_unit = :ms`.
- `n_unique(df, "a")` and `n_unique(df, ["a", "b"])` take the columns by position, as in Python.
- More functions have a piped form: `add`, `sub`, `mul`, `pow`, `eq`, `gt`, `and`, `or` and `arctan2`, as in `col("x") |> pow(2)`, `tail(n)`, `dot(expr)`, `Dt.second(; fractional = true)` and `Structs.with_fields(; name = expr)`.
- In the piped form too, these options can be given by position, as in Python: `interpolate("nearest")`, `gather_every(2, 1)`, `Lists.gather_every(2, 1)`, `is_between(1, 2, "left")` and `Polars.sample(3)`.
- `filter(expr, a, b)` and `filter(expr, [a, b])` take several conditions, as in Python and as `filter` of a frame does. The conditions can also be a tuple, for both.
- `rank("dense")` as a piped form, as in `col("x") |> rank("dense")`.

### Changed

- Rows that are dictionaries, as in `DataFrame([Dict("a" => 1), Dict("a" => 2)])`, are read about 7 times as fast, and a column of dictionaries 70 times as fast.

### Fixed

- **128-bit integers in the fields of a Julia struct, or in a dictionary, were stored as their bytes.** They are an error now, as they were in lists and named tuples: polars only has them as columns of their own.
- Rows that are dictionaries whose keys aren't names, as in `DataFrame([Dict(1 => 2)])`, are an error. They gave a frame of what a `Dict` consists of inside.
- `finalize(batches)` of `collect_batches`, while another task was reading them, could crash Julia.
- `exit()`, while a task was collecting a query, waited ten seconds for it if Julia knew of a function for polars.
- A program that read hundreds of results of `collect_batches` at once, and left many of them before their end, could hang.
- The file of a sink stayed open if the query wasn't started, because another one that Ctrl-C had interrupted wasn't over yet. Windows can't remove such a file.
- `describe` cut `.000000` off the end of text.
- `Strings.to_datetime(expr; ambiguous = col("x"))` without a `time_zone` failed.
- `argmax` and `argmin` of a `Series` of lists without a value are `missing`, as for any other type, instead of an error.
- Frames with `0` and `-0.0` are equal, as those with `0.0` and `-0.0` are.
- `cut` of CategoricalArrays, and `kurtosis`, `skewness`, `mode` and `sample` of StatsBase, take a selector too.
- Replacing a file on Windows by its URI, `file:///C:/data.csv`, is as safe as by its path: if writing fails, the old one stays. And where a file has no permissions that could be copied to the new one, writing no longer fails for that.
- The errors for `col("x").arr` and `col("x").cat` name the modules `Arrays` and `Categoricals`.
- `col("x") |> Strings.extract(col("pattern"), 1)`, with a pattern from a column, was an "ambiguous" `MethodError`.
- The errors for `col("x") |> round(2)`, `col("x") |> get(0)`, `col("x") |> std(; ddof = 0)` and the like, which are functions of Julia without a piped form, say what to write instead. So does the one for joining a `DataFrame` with a `LazyFrame`.
- The path to write to can be any string, such as a part of another one: `write_csv(df, split(line, ',')[1])` was a `MethodError`, as was every other `write_*` and `sink_*`.
- `Matrix(DataFrame())` failed.

## 0.15.0

### Breaking

Where a call gave another result than the same one in Python, it now gives that of Python:

- **`sort`, `top_k` and `bottom_k` of a frame no longer keep the order of rows that are equal in the columns to sort by.** That is as in Python, and needs less time and memory, above all if you only take the first rows of a sorted file. Write `sort(df, "a"; stable = true)` for the order that you had before.
- **A comparison with the value on the left has the name of the column:** `2 < col("x")` is called `x` instead of `literal`. In `with_columns` it replaces the column `x`, so give it a name for a column of its own: `(2 < col("x")) |> alias("large")`.
- **`value_counts(expr; normalize = true)` calls the values `proportion`** instead of `count`. Write `name = "count"` for the old name.
- **`read_csv(path; columns = ["c", "a"])` gives the columns in the order of the file,** `a` and then `c`. For the order in which you name them, add a `select`. `read_parquet` and `read_ipc` still use that order, as in Python.
- **A `ZonedDateTime` column is in the time zone of its first value,** instead of being an error if the values have several zones, and it is `UTC` without a value. `ZonedDateTime`s in lists and structs are in microseconds, like those of a plain column, instead of milliseconds. Combining the two was an error.

### Added

- **All options can be strings, as in Python:** `fill_null(df; strategy = "forward")`, `concat(frames; how = "vertical")`, `collect(lf; engine = "streaming")`, `read_csv(path; separator = ";")`. The values that only Python has work as well, such as `validate = "m:1"`, `engine = "in-memory"` and `label = "datapoint"`.
- **`Int128` and `UInt128` columns** can be made from Julia vectors, and are types for `cast`, `lit`, `schema` and `schema_overrides`.
- More calls can be written as in Python: `datetime(2024, 1, 31, 12, 30)`, `map_batches(expr, f)`, `map_elements(expr, f)`, `map_groups(groups, f)`, `Strings.replace(expr, "a", "b"; n = 2)`, `Lists.unique(expr; maintain_order = true)`, `Strings.to_integer(expr; base = "column")`, `Lists.to_struct(expr; fields, upper_bound)` and `Structs.with_fields(expr, a, b; c = d)`.
- Nearly every function has a piped form now. New ones are `head(n)`, `slice(offset, length)`, `gather(idx)`, `gather_every(n)`, `top_k_by(k, by)`, `extend_constant(value, n)`, `shift_and_fill(n, value)`, `flatten(; ...)`, `Strings.join(delimiter)`, `Strings.extract_groups(pattern)`, `Dt.epoch(unit)`, and in `Lists`: `apply`, `agg`, `gather`, `gather_every`, `sample_n`, `sample_fraction`, `to_array`, `to_struct`, `std`, `var` and `diff`. `head(n)` and `slice(offset, length)` work for frames too: `df |> head(3)`.
- `DataFrame(data; strict = false)` also makes one column of lists whose values have no common type.

### Fixed

- **`rank` of a `Series` was always 1,** as it was the rank of a matrix. It now ranks the values.
- **`DataFrame(["a" => [1, 2], "b" => ["x", "y"]])` with columns of different types was a frame with the columns `first` and `second`,** if Julia had not worked out the type of the pairs, as in `[name => collect(df[name]) for name in names(df)]`.
- **Files with an Arrow extension type,** such as the periods and intervals of pandas, UUIDs, or the symbols that Arrow.jl writes, made reading fail, also if you left out the column. They are read as the type that they are stored as.
- **Crashes of Julia:** when a script ended while other tasks were running queries, when a vector was given to a function for an expression or a `Series`, such as `Structs.rename_fields([col("a")], ["x"])`, and with a very large `infer_schema_length` or window of `rolling_rank`.
- `max_by(expr, when(condition, 1, 0))` and `min_by` with such numbers failed.
- `describe` failed for a column of dates that are all missing.
- A sink to an existing file that Ctrl-C stopped left the unfinished file next to it.
- Frames with `0.0` and `-0.0` are equal, as the values are.
- Errors say what to use instead for `year(expr)`, `cumsum(expr)`, `lpad(expr, 5)` and the like, for `df["a"].mean()`, a `Regex` as a pattern, a column of values such as `UUID`s, and the path of a directory in `read_json`.

## 0.14.0

### Breaking

- **`sum`, `mean`, `median`, `std`, `var`, `quantile`, `maximum`, `minimum`, `extrema`, `argmax`, `argmin`, `findmax`, `findmin`, `prod`, `any` and `all` of a `Series` leave out missing values, as in Python.** One missing value made the result `missing` before. They now give what the expressions of the same name do, so `maximum` leaves out `NaN` too, and the maximum of a column without values is `missing` instead of an error. For what Julia gives, make a `Vector` of the column: `sum(collect(df["a"]))`. With a function as the first argument, as in `count(ismissing, df["a"])`, nothing changes.
- **`quantile(series, q)` gives the nearest value,** as in Python, instead of interpolating. Write `quantile(series, q; method = :linear)` for what it did before.
- **`DataFrame(; schema = ["a", "b"])` is a frame without rows, with the columns `a` and `b`,** as in Python, instead of one with a column called `schema`. For that, write `DataFrame((; schema = ["a", "b"]))`. It is still a column next to others, as in `DataFrame(; schema = ["a", "b"], n = [1, 2])`, unless it has types.

### Added

- **`collect_batches(lf)` reads the result of a query in parts,** while the query is running, so that it doesn't have to fit into memory: `for df in collect_batches(lf; chunk_size = 100_000)`. `sink_batches(f, lf)` calls a function with each part, and `iter_slices(df, n)` goes through a frame in parts.
- **Notebooks show a `DataFrame` as an HTML table.**
- **`DataFrame(data; schema, schema_overrides, strict)`** give the columns names and types. `DataFrame(; schema = ["a" => Int64])` is a frame without rows. With `strict = false`, a column can have values without a common type, such as `[1, "x"]`.
- `read_csv` reads files in other encodings than UTF-8: `encoding` can be `"ascii"`, `"latin1"`, `"windows-1252"`, `"iso-8859-15"`, `"utf-16"`, `"utf-16-le"` or `"utf-16-be"`.
- `max_by` and `min_by`, the value in the row where another column has its largest or smallest value, and `arg_sort_by`, the order of the rows by several columns.
- `remove(df, predicate)`, the opposite of `filter`, and `having`, which filters the groups of a `group_by`.
- `rolling_corr`, `rolling_cov`, `rolling_rank`, `rolling_skew` and `rolling_kurtosis`.
- `interpolate_by`, `ewm_mean_by` and `ewm_sum_by`, for values that aren't evenly spaced in time, and `ewm_sum`.
- `linear_space` and `linear_spaces`, for evenly spaced values, and `date_ranges`, `datetime_ranges` and `time_ranges`, for a range in each row. `date_range` and the like take the interval as a third argument too, and `time_range()` is the whole day.
- `cum_sum_horizontal`, `cumulative_eval`, `reinterpret`, and the `bitwise_...` functions, such as `bitwise_count_ones` and `bitwise_and`. `count_ones` and the like of `Base` work for expressions as well.
- `Strings.to_decimal`, `Lists.filter` and `Lists.item`.
- `Selectors.first`, `last`, `enum`, `alpha`, `alphanumeric` and `digit`.

### Fixed

- `datetime_range` with columns has the time unit of the columns, as in Python, instead of always `:us`, which cut nanoseconds off.
- `time_range` with an interval of days or more is an error, as in Python, instead of a single time.
- A script that Ctrl-C ends could hang while its frames were freed.
- Ctrl-C had no effect if it came while the memory of earlier results was being freed.
- `sum`, `mean` and the like of a `Series` read one value at a time, and are 20 to 30 times faster for a million values.

## 0.13.0

### Breaking

Where a call gave another result than the same one in Python, it now gives that of Python:

- **A number has no type of its own.** An `Int8` column plus `1` is `Int8`, a `Float32` column times `2.5` is `Float32`, and `lit(1)` alone is an `Int32`. The results were `Int64` and `Float64` before. This is about `Int64` and `Float64` values, the types of numbers that you just write. For a value with a type, write `lit(1; dtype = Int64)` or `Int16(1)`.
- **A string is the name of a column next to `-`, `*`, `/`, `^`, `&` and `|`, in `is_between`, and in `when`.** It was a value before. Write `lit("text")` for a value. Next to `+` and in comparisons, it still is one.
- **`shift(expr)`, `pct_change(expr)`, `head(expr)` and others with an expression alone use their defaults,** such as 1 row, instead of taking the expression for the number. So with `|>`, the argument can't be an expression: write `shift(col("a"), col("n"))` instead of `col("a") |> shift(col("n"))`.
- **A `Dates` period is a length of time in microseconds,** as a `timedelta` is, except for a `Nanosecond`. Next to a column in nanoseconds, use a `Nanosecond` if you need all digits.
- **A dictionary with names as keys is a struct,** instead of a list of its pairs. Rows with other fields than the first one are combined, with `missing` for the fields that aren't there. The names of a `Dict` are sorted, as it has no order.
- **A column without values, such as `[]`, or only `missing` has the type `Missing`** instead of being an error.
- **The values of an `@enum` are those of an `Enum` column,** in the order of the enum, instead of an error.
- **`unpivot(df, on; index)` takes the columns to unpivot first.** Without `on`, these are all the others, and with an empty one, none.
- **`Strings.to_datetime` takes the time unit from the format:** milliseconds for `%.3f` and nanoseconds for `%.9f`. Write `time_unit = :us` for what it did before.
- **`describe` gives numbers as numbers** instead of text, for more kinds of columns, and with the values that Python gives.
- **`sample_n` and `sample_frac` don't sort the sample by default.** With a `seed`, they give the values of Python. Write `shuffle = false` for the order of the column.
- **`head(df, -2)` and `tail(df, -2)` leave out 2 rows,** instead of being an error. For a `LazyFrame`, they still are.
- **`drop_nulls(df, String[])` drops nothing.** It looked at all columns before, as `drop_nulls(df)` does.

### New

- **The names of Python's options are accepted next to those of Julia:** `descending`, `maintain_order`, `subset`, `by`, `on`, `left_on`, `right_on`, `group_by`, `window_size`, `decimals`, `base`, `time_unit`, `literal`, `allow_exact_matches` and others. `write_parquet(df, path)` and the other functions that write take the frame first too.
- **Options:** `nulls_last` for each of the columns to sort by, `top_k(...; reverse)`, `Strings.to_datetime(...; time_zone, ambiguous)`, `Strings.split(...; inclusive)`, `Dt.second(...; fractional)`, `hive_schema` and `try_parse_hive_dates`, `columns` for `read_csv`, `read_parquet` and `read_ipc`, `coalesce` for all joins, `on_columns` and the name of an aggregation for `pivot`, `seed` for a random `rank`, `cast(df, "a" => Float64)`, and the unit, time zone, width or elements for `Selectors.datetime`, `duration`, `array` and `list`.
- **Selectors for the names of columns:** `drop`, `unique`, `drop_nulls`, `unpivot`, `pivot`, `explode` and others accept a `Selector`.
- `value_counts` and `n_unique` of a `Series`, `describe` of a `Series` and a `LazyFrame`, `slice` with a negative length, `clamp`, `asin`, `acos`, `atan`, `asinh`, `acosh` and `atanh` of an expression, `Matrix(df)` and `copy(df)`.
- **`Enum` columns:** `cast_enum` casts to strings that can only be one of the categories given, and that are sorted in the order of these. The categories can also come from a Julia `@enum`.
- **Reading CSV files:** `read_csv` and `scan_csv` take `null_values` (several values, or one for each column), `schema`, `infer_schema`, `decimal_comma`, `eol_char`, `skip_lines` and `raise_if_empty`.
- **Partitioned files:** `sink_csv`, `sink_ipc` and `sink_ndjson` take a `PartitionByKey`, as `sink_parquet` does.
- **Business days:** `business_day_count`, `Dt.add_business_days` and `Dt.is_business_day`, and `Dt.days_in_month`.
- **Text:** `Strings.replace_many`, `extract_many`, `find_many`, `encode`, `decode` and `normalize`.
- **Expressions:** `is_close` and `≈`, `is_sorted`, `round_sig_figs` and `trunc`.
- **Frames:** `drop_nans`, `isempty(df)` and `cor(df)`.

### Fixed

- `fill_null(expr, -1)` and `when(condition, expr, -1)` turned a `UInt64` column into `Float64`, without all of its digits.
- `Strings.json_decode` with a `Period`, such as `Second`, took the number for milliseconds. `datetime("year", "month", "day")` gave `missing`.
- `mean`, `std` and `quantile` of a `Series` of decimals were rounded to the digits of the values.
- Calls that work in Python and were an error: `min_horizontal(col("a"), 0)`, `concat_list` with numbers, `Strings.slice(expr, -4)` and `Lists.slice` without a length, `qcut(expr, 4)`, `len(expr)`, `Dt.combine` with a `Time`, `cast(expr, Vector{String})`, `col("a") & 1` for a `UInt64`, `DataFrame()`, `DataFrame(series)`, and a value of a CategoricalArray next to a column.
- Reading the result of `is_in` for a column of structs or lists with nulls was an error.
- Reading a whole `Categorical` or `Enum` column takes a tenth of the time or less.
- Calling an expression by mistake, as in `col("a")(1)`, has an error that says so. On Julia 1.12, showing the error could take forever.
- Names of columns can have a NUL character, as those of a CSV file in UTF-16 do.
- An error of polars names the options as they are called in Julia, and a type that polars doesn't have, such as a `Month` or a `Set`, gives an error that says what to use.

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
