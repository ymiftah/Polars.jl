# Wrong use raises a Julia exception; none of these may end the process.
# From py-polars' meta/test_errors.py.

# py-polars: meta/test_errors.py::test_not_found_error, ::test_projection_update_schema_missing_column,
# ::test_not_found_on_rename, ::test_raise_column_not_found_in_join_arg, ::test_raise_invalid_agg,
# ::test_raise_not_found_in_simplify_14974, ::test_non_existent_expr_inputs_in_lazy,
# ::test_error_on_invalid_struct_field
@testset "errors: a column or field that doesn't exist" begin
    csv = joinpath(mktempdir(), "abc.csv")
    write(csv, "a,b,c\n2,1,1")
    @test_throws PolarsError select(read_csv(csv), "d")

    ab = lazy(DataFrame((; colA = ["a", "b", "c"], colB = [1, 2, 3])))
    q = agg(group_by(filter(ab, ~is_null(col("colC"))), "colA"), alias(Polars.sum(col("colB")), "result"))
    @test_throws PolarsError collect(q)

    exists = DataFrame((; exists = [1, 2, 3]))
    @test_throws PolarsError rename(exists, ["does_not_exist"], ["exists"])
    @test_throws PolarsError select(exists, alias(col("does_not_exist"), "new_name"))
    @test_throws PolarsError innerjoin(DataFrame((; x = [1, 2, 3])), DataFrame((; y = [1, 2, 3])), "y")

    q = group_by(with_row_index(lazy(DataFrame((; foo = [1]))), "index"), "index")
    q = agg(q, filter(col("foo"), col("i_do_not_exist")))
    @test_throws PolarsError collect(q)

    nothing_in_it = DataFrame(NamedTuple())
    @test_throws PolarsError select(nothing_in_it, 1 / (1 + col("a")))
    @test_throws PolarsError explain(filter(lazy(nothing_in_it), col("x") == 1))
    foo = lazy(DataFrame((; foo = [1, 1, -2, 3])))
    q = filter(select(foo, alias(cum_sum(col("foo")), "bar")), col("bar") == col("foo"))
    @test_throws PolarsError explain(q)

    st = DataFrame((; a = [1, 2], b = ["a", "b"]))
    @test_throws PolarsError select(st, Structs.field_by_name(as_struct(col("a"), col("b")), "z"))
end

# py-polars: meta/test_errors.py::test_string_numeric_comp_err, ::test_string_numeric_arithmetic_err,
# ::test_dtype_mismatch_names_column_and_dtypes, ::test_date_string_comparison, ::test_datetime_time_add_err,
# ::test_err_invalid_comparison, ::test_is_nan_on_non_boolean, ::test_epoch_time_type,
# ::test_invalid_product_type, ::test_err_mean_horizontal_lists, ::test_list_to_struct_invalid_type,
# ::test_filter_not_of_type_bool, ::test_error_on_invalid_by_in_asof_join, ::test_invalid_dtype
@testset "errors: an operation the dtype doesn't support" begin
    floats = DataFrame((; a = [1.1, 21, 31, 21, 51, 61, 71, 81]))
    @test_throws PolarsError select(floats, col("a") < "9")
    @test_throws PolarsError select(DataFrame((; s = ["x"])), col("s") + 1)
    mixed = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"]))
    @test_throws PolarsError select(mixed, col("a") + col("b"))

    dates = DataFrame((; date = [Date(2022, 11, 1), Date(2022, 11, 2), Date(2022, 11, 5)]))
    for expr in (col("date") > "2021-11-10", col("date") < "2021-11-10")
        @test_throws PolarsError select(dates, expr)
    end
    dt = DataFrame((; a = [DateTime(1970, 1, 1, 0, 0, 1)], b = [Time(0, 0, 2)]))
    @test_throws PolarsError select(dt, col("a") + col("b"))
    db = DataFrame((; a = [Date(2020, 1, 1)], b = [true]))
    @test_throws PolarsError select(db, col("a") == col("b"))

    @test_throws PolarsError select(DataFrame((; s = ["1", "2", "3"])), fill_nan(col("s"), "2"))
    @test_throws PolarsError select(DataFrame((; t = [Time(0, 0, 1)])), Dt.epoch(col("t"), :s))
    @test_throws PolarsError select(DataFrame((; a = [[1, 2, 3]])), Base.prod(col("a")))
    sensors = DataFrame((; sensor1 = [[1, 2, 3], [7, 8, 9]], sensor2 = [[4, 5, 6], [10, 11, 12]]))
    @test_throws PolarsError with_columns(sensors, alias(mean_horizontal("sensor1", "sensor2"), "avg"))
    @test_throws PolarsError select(DataFrame((; a = [1])), Lists.to_struct(col("a"), ["a", "b"]))
    json = DataFrame((; json_val = ["{\"a\":\"hello\"}", missing, "{\"a\":\"world\"}"]))
    @test_throws PolarsError filter(json, col("json_val"))

    left = DataFrame((; a = ["a", "b", "a"], b = [1, 2, 3], c = ["a", "b", "a"]))
    right = with_columns(left, cast_categorical(col("a")))
    @test_throws PolarsError join_asof(left, right, "b"; by = ["a", "c"])

    @test_throws ErrorException cast(col("a"), "mayonnaise")
    @test_throws ErrorException cast(col("a"), Dates.TimeZone)
end

# py-polars: meta/test_errors.py::test_invalid_is_in_dtypes
@testset "errors: is_in between unrelated dtypes" begin
    df = DataFrame(
        (;
            a = [1, 2, 3], b = [-2.5, 0.0, 2.5], c = [true, missing, false],
            d = [DateTime(2001, 10, 30), missing, DateTime(2009, 7, 5)],
            e = [Date(2029, 12, 31), Date(1999, 12, 31), missing],
            f = Vector{UInt8}.(["xx", "yy", "zz"]),
        )
    )
    @test collect(select(df, is_in(col("a"), [2]))[:a]) == [false, true, false]
    for (name, values) in [
            ("a", [true, false]), ("a", ["2", "3", "4"]), ("b", implode(cast_decimal(lit(3.14), 38, 2))),
            ("c", [-2, -1, 0, 1, 2]),
            ("d", implode(cast_datetime(lit(DateTime(2024, 1, 1)); time_unit = :ns))), ("d", [Time(10, 30)]),
            ("e", [DateTime(1999, 12, 31, 10, 30)]), ("f", ["xx", "zz"]),
        ]
        @test_throws PolarsError select(df, is_in(col(name), values))
    end
end

# py-polars: meta/test_errors.py::test_sort_by_different_lengths, ::test_sort_by_error, ::test_sort_by_err_9259,
# ::test_invalid_sort_by, ::test_compare_different_len, ::test_raies_on_mismatch_column_length_24500,
# ::test_raies_on_mismatch_column_length_binary_expr, ::test_window_expression_different_group_length
@testset "errors: lengths that don't match" begin
    w = lazy(DataFrame((; group = ["a", "a", "a", "b", "b", "b"], col1 = [1, 2, 3, 300, 200, 100], col2 = [1, 2, 3, 300, 1, 1])))
    for by in (unique(col("col2")), arg_unique(col("col2")), first(col("col2")))
        @test_throws PolarsError collect(agg(group_by(w, "group"), sort_by(col("col1"), by)))
    end
    s = DataFrame(
        (;
            id = [1, 1, 1, 2, 2, 3, 3, 3], number = [1, 3, 2, 1, 2, 2, 1, 3],
            type = ["A", "B", "A", "B", "B", "A", "B", "C"], cost = [10, 25, 20, 25, 30, 30, 50, 100],
        )
    )
    q = group_by(lazy(s), "id"; maintain_order = true)
    @test_throws PolarsError collect(agg(q, sort_by(filter(col("cost"), col("type") == "A"), "number")))
    f = lazy(DataFrame((; a = Float32[1, 1, 1], b = Float32[3, 2, 1], c = Float32[1, 1, 2])))
    by = filter(col("b"), col("b") > 100)
    @test_throws PolarsError collect(agg(group_by(f, "c"), Polars.sum(sort_by(col("a"), by))))

    people = DataFrame((; a = ["bill", "bob", "jen", "allie", "george"], b = ["M", "M", "F", "F", "M"], c = [32, 40, 20, 19, 39]))
    @test_throws PolarsError select(people, sort_by(filter(col("a"), col("b") == "M"), "c"; rev = true))
    @test_throws PolarsError filter(DataFrame((; idx = 0:4)), col("idx") == lit([2, 5, 8]))

    # py-polars' `head` takes an expression as the length, which is `slice(_, 0, n)` here
    head_first(name) = Polars.slice(col(name), 0, first(col(name)))
    for (b, c, combine) in [
            ([2, 2, 99, 3, 3, 3], [3, 3, 3, 2, 2, 99], as_struct),
            ([2, 0, 99, 0, 0, 0], [3, 0, 0, 2, 0, 99], +),
        ]
        h = lazy(DataFrame((; a = [10, 10, 10, 20, 20, 20], b, c)))
        @test_throws PolarsError collect(agg(group_by(h, "a"), combine(head_first("b"), head_first("c"))))
    end

    g = DataFrame((; groups = ["a", "a", "b", "a", "b"]))
    two = map_batches(s -> [1, 2], col("groups"); return_type = Int64)
    @test_throws PolarsError select(g, over(two, "groups"))
end

# py-polars: meta/test_errors.py::test_ambiguous_filter_err, ::test_err_filter_no_expansion,
# ::test_with_column_duplicates, ::test_empty_inputs_error, ::test_arr_eval_named_cols,
# ::test_alias_in_join_keys
@testset "errors: expansion, names and expressions that aren't allowed there" begin
    ab = DataFrame((; a = [missing, "2", "3"], b = [missing, missing, "z"]))
    @test_throws PolarsError filter(ab, is_null(col("a", "b")))
    floats = DataFrame((; a = [0.1, 0.2]))
    @test_throws PolarsError filter(floats, min(Selectors.as_expr(Selectors.by_dtype(Int16))) < 0.1)
    wc = DataFrame((; a = [0, missing, 2, 3, missing], b = [missing, 1, 2, 3, missing]))
    @test_throws PolarsError with_columns(wc, alias(Selectors.as_expr(Selectors.all()), "same"))
    one = DataFrame((; col1 = [1]))
    none = Selectors.as_expr(exclude("col1"))
    @test_throws PolarsError select(one, sum_horizontal(none))

    q = DataFrame((; A = ["a", "b"], B = [["a", "b"], ["c", "d"]]))
    # upstream uses `append`, here concat_list
    @test_throws PolarsError select(q, Lists.apply(col("B"), concat_list(element(), col("A"))))
    @test_throws PolarsError innerjoin(q, q, alias(col("A"), "foo"))
end

# py-polars: meta/test_errors.py::test_cast_err_column_value_highlighting
@testset "errors: a strict cast of a value that doesn't convert" begin
    df = DataFrame((; A = [1, 2, 3], B = ["1", "2", "help"]))
    every = Selectors.as_expr(Selectors.all())
    @test_throws PolarsError with_columns(df, cast(every, UInt32; strict = true))
end

# py-polars: meta/test_errors.py::test_fill_null_invalid_supertype
@testset "errors: fill_null of a Date column with a float" begin
    df = DataFrame((; date = [Date(2022, 1, 1), missing]))
    @test_throws PolarsError select(df, fill_null(col("date"), 1.0))
end

# py-polars: meta/test_errors.py::test_skip_nulls_err
@testset "errors: map_elements on a column of only nulls" begin
    # py-polars raises; here the dtype is found by calling the function on made-up data (docstring)
    r = with_columns(DataFrame((; foo = [missing, missing])), map_elements(identity, col("foo")))
    @test isequal(collect(r[:foo]), [missing, missing])
end

# py-polars: meta/test_errors.py::test_error_on_reducing_map, ::test_raise_on_different_results_20104
@testset "errors: a single value from map_batches without returns_scalar" begin
    # py-polars raises; here a single value is allowed and gives a list per group (docstring)
    df = lazy(DataFrame((; id = [0, 0, 0, 1, 1, 1], t = [2, 4, 5, 10, 11, 14], y = [0, 1, 1, 2, 3, 4])))
    mean_t(t, y) = sum(collect(t)) / length(t)
    q = agg(group_by(df, "id"; maintain_order = true), map_batches(mean_t, ["t", "y"]; return_type = Float64))
    r = collect(q)
    @test collect(r[:t]) == [[11 / 3], [35 / 3]]

    x = lazy(DataFrame((; x = [1, 2])))
    every_other = gather_every(col("x"), 2; offset = 1)
    total = map_batches(s -> sum(collect(s)), every_other; return_type = Int64)
    r = collect(agg(rolling(x, "x"; period = "3i"), alias(total, "result")))
    @test collect(r[:result]) == [[0], [2]]
end

# py-polars: meta/test_errors.py::test_shift_with_null_deprecated_24105
@testset "errors: shift by a null count gives nulls" begin
    df = DataFrame((; x = [1, 2, 3]))
    n = first(filter(col("x"), col("x") > 3))
    for expr in (shift(col("x"), n), shift_and_fill(col("x"), n, missing), shift_and_fill(col("x"), n, -1))
        @test isequal(collect(select(df, expr)[:x]), [missing, missing, missing])
    end
end

"""The message of the error that `f` throws, with the hints that the REPL shows."""
function error_text(f)
    try
        f()
    catch e
        return sprint(showerror, e)
    end
    return "no error"
end

# Code written as in py-polars: the error has to say what to write instead.
@testset "errors: what to write instead of the Python form" begin
    df = DataFrame((; a = [1, 2, missing], b = ["x", "y", "x"]))
    a = col("a")
    @testset "methods and properties" begin
        @test contains(error_text(() -> a.sum()), "`sum(expr, ...)` or `expr |> sum`")
        @test contains(error_text(() -> a.str.len_chars()), "Strings.f(expr, ...)")
        @test contains(error_text(() -> a.dt), "Dt.f(expr, ...)")
        @test contains(error_text(() -> a.arr), "Arrays.f(expr, ...)") && contains(error_text(() -> a.cat), "Categoricals.f(expr, ...)")
        @test contains(error_text(() -> a.name), "`prefix`, `suffix`")
        @test contains(error_text(() -> Selectors.numeric().sum()), "expr |> sum")
        @test contains(error_text(() -> df.filter(a > 1)), "`filter(df, ...)`")
        @test contains(error_text(() -> df.shape), "`size(df)`")
        @test contains(error_text(() -> df.columns), "`names(df)`")
        @test contains(error_text(() -> df.a), "`df[\"a\"]`")
        @test contains(error_text(() -> lazy(df).schema), "`collect_schema(lf)`")
        @test contains(error_text(() -> lazy(df).collect()), "`collect(df, ...)`")
        @test contains(error_text(() -> group_by(df, "b").agg(sum(a))), "agg(group_by(df, ...), ...)")
        @test contains(error_text(() -> group_by(lazy(df), "b").agg(sum(a))), "agg(group_by(df, ...), ...)")
        # the fields are still there
        @test df.ptr != C_NULL && a.ptr != C_NULL && propertynames(df) == (:ptr, :column_names)
    end
    @testset "functions of Base on the name of a column, or on an expression" begin
        @test contains(error_text(() -> select(df, sum("a"))), "sum(col(\"a\"))")
        @test contains(error_text(() -> agg(group_by(df, "b"), first("a"))), "sum(col(\"a\"))")
        @test contains(error_text(() -> filter(df, "b" == "x")), "`col(\"a\") == \"x\"`")
        @test contains(error_text(() -> filter(df, ismissing(a))), "`is_null(col(\"a\"))`")
        @test contains(error_text(() -> select(df, ismissing(a))), "is_null(col(\"a\"))")
        @test contains(error_text(() -> filter(df, a in [1, 2])), "is_in(expr, values)")
        @test contains(error_text(() -> filter(df, a ∈ (1, 2))), "is_in(expr, values)")
        @test contains(error_text(() -> Selectors.numeric() in Set([1])), "is_in(expr, values)")
        @test contains(error_text(() -> is_in(a, (1, 2))), "`[1, 2]`")
        @test contains(error_text(() -> isnan(a)), "`is_nan(expr)`")
        @test contains(error_text(() -> length(a)), "`len()`")
        @test contains(error_text(() -> uppercase(col("b"))), "`Strings.uppercase(expr)`")
        @test contains(error_text(() -> startswith(col("b"), "x")), "Strings.starts_with")
        @test contains(error_text(() -> occursin("x", col("b"))), "Strings.contains")
        @test contains(error_text(() -> a // 2), "`fld(a, b)`")
        @test contains(error_text(() -> col(1)), "`nth(0)`")
        @test contains(error_text(() -> a[1]), "`get(expr, 0)`")
        @test contains(error_text(() -> cast(a, :Float64)), "cast(expr, Float64)")
    end
    @testset "arguments" begin
        @test contains(error_text(() -> innerjoin(df, df)), "`innerjoin(a, b, \"key\")`")
        for f in (() -> innerjoin(df, lazy(df), "a"), () -> leftjoin(lazy(df), df; on = "a"), () -> join_asof(df, lazy(df); on = "a"), () -> update(df, lazy(df), "a"))
            @test contains(error_text(f), "`lazy(df)` makes a `LazyFrame`")
        end
        @test contains(error_text(() -> join(df, df; on = "a", how = "left")), "`leftjoin`")
        @test contains(error_text(() -> rolling_mean(a, 2; min_periods = 1)), "`min_samples`")
        @test contains(error_text(() -> std(a; corrected = false)), "`ddof`")
        @test contains(error_text(() -> pivot(df, "b"; values = "a", aggregate_function = "sum")), "`agg = :sum`")
        @test contains(error_text(() -> map_elements(x -> x, a; return_dtype = Int64)), "`return_type`")
        @test contains(error_text(() -> quantile(a, 0.5; interpolation = :linear)), "`method`")
        # an option that the function has is not what is wrong
        @test !contains(error_text(() -> unpivot(df; index = "b", nope = 2)), "has no `index`")
        @test contains(error_text(() -> log(a, 10)), "`log(10, expr)`")
        @test contains(error_text(() -> max(a, 0)), "`max_horizontal(a, b)`")
        @test contains(error_text(() -> rename(df, uppercase)), "rename(uppercase, df)")
        @test contains(error_text(() -> filter(df; a = 1)), "filter(df, col(\"a\") == 1)")
        @test contains(error_text(() -> filter(row -> row.a == 1, df)), "comes after the frame")
        for change in (() -> df["c"] = [1, 2, 3], () -> push!(df, (1, "z")), () -> append!(df, df))
            @test contains(error_text(change), "with_columns(df; c = ")
        end
        # On Julia 1.12, showing the error of a call of an expression didn't end.
        @test contains(error_text(() -> a(a + 1)), "can't be called")
        @test contains(error_text(() -> Selectors.numeric()(1; b = 2)), "can't be called")
        @test contains(error_text(() -> df(1)), "not callable") && contains(error_text(() -> df["a"](1)), "not callable")
        @test contains(error_text(() -> replace(a, 1 => col("b"))), "not expressions")
        @test contains(error_text(() -> cast_decimal(a, 2, 5)), "1 to 38 digits")
        @test contains(error_text(() -> with_columns(df, "z" => a * 2)), "with_columns(df; double")
        # An expression first is the column, not the argument of the piped form.
        @test select(df, Strings.strip_chars(col("b")))["b"] == df["b"]
        @test contains(error_text(() -> df |> select("a")), "@chain")
        @test contains(error_text(() -> group_by(df, "b") |> agg(sum(a))), "agg(x, ...)")
        @test contains(error_text(() -> length(df)), "size(df, 1)")
        @test contains(error_text(() -> first(df, 2)), "head(df, n)")
        @test contains(error_text(() -> [row for row in df]), "Tables.rows(df)")
        @test contains(error_text(() -> read_csv("a,b\n1,2\n")), "IOBuffer(text)")
        using_dates = [year => "Dt.year", month => "Dt.month", week => "Dt.week", day => "Dt.day", dayofweek => "Dt.weekday"]
        for (f, instead) in [using_dates; cumsum => "cum_sum"; (x -> lpad(x, 3)) => "Strings.pad_start"; (x -> rpad(x, 3, "-")) => "Strings.pad_end"]
            @test contains(error_text(() -> f(a)), "`$instead(expr")
        end
        @test contains(error_text(() -> df["a"].mean()), "`mean(series, ...)`")
        @test contains(error_text(() -> Lists.eval(a, element())), "Lists.apply(")
        @test contains(error_text(() -> Strings.contains(a, r"x")), "a pattern is a string")
        @test contains(error_text(() -> business_day_count(a, a; week_mask = "1111100")), "vector of 7 `Bool`s")
        for x in (df, lazy(df)) # a vector that is none of `Array`, `BitArray` and `SubArray`
            @test contains(error_text(() -> filter(x, reinterpret(Bool, UInt8[1, 0]))), "`filter(df, lit(mask))`")
        end
        # what has no piped form
        for f in (() -> a |> round(2), () -> a |> trunc(2), () -> col("b") |> coalesce("x"))
            @test contains(error_text(f), "write `round(expr, 2)`")
        end
        @test contains(error_text(() -> a |> coalesce("x")), "this is the value `\"x\"`")
        for (f, instead) in (
                (() -> a |> get(0)) => "get(expr, 0)", (() -> a |> quantile(0.5; method = :linear)) => "quantile(expr, 0.5; method = ...)",
                (() -> a |> std(; ddof = 0)) => "std(expr; ddof = ...)", (() -> a |> replace("a", "b")) => "replace(expr, \"a\", \"b\")",
                (() -> a |> dot("b")) => "dot(expr, \"b\")", (() -> a |> spearman_rank_corr("b")) => "spearman_rank_corr(expr, \"b\")",
                (() -> a |> get(collect(0:0.01:1))) => "get(expr, ...)", (() -> a |> sum()) => "expr |> sum", (() -> a |> is_null()) => "expr |> is_null",
            )
            @test contains(error_text(f), "For an expression, write `$instead`")
        end
        # no hint for what has nothing to do with polars
        @test !contains(error_text(() -> sort(1)), "expression") && !contains(error_text(() -> 2(3)), "expr") && !contains(error_text(() -> std(; nope = 1)), "expr")
        @test !contains(error_text(() -> length(nothing)), "polars") && !contains(error_text(() -> sort([1]; by2 = 1)), "Polars")
    end
    # what is accepted now
    @test names(select(df, ("a", "b"))) == ["a", "b"]
    @test names(select(df, a |> alias(:z), alias(a, :y))) == ["z", "y"]
end
