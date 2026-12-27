@testset "filter" begin
    df = DataFrame((; x = [1, 2, 3, 3.1, missing]))

    @test filter(df, col("x") >= 2) |> size == (3, 1)
    @test filter(df, col("x") > 2) |> size == (2, 1)
    @test filter(df, col("x") == 2) |> size == (1, 1)

    @test filter(df, col("x") |> is_null) |> size == (1, 1)
    @test filter(df, col("x") |> is_null |> Polars.not) |> size == (4, 1)

    # LazyFrame form agrees
    @test filter(lazy(df), col("x") >= 2) |> collect |> size == (3, 1)
end

@testset "filter with combined predicates" begin
    df = DataFrame(
        (;
            x = [1, 2, 3, 4, 5],
            y = [10, 20, 30, 40, 50],
            flag = [true, false, true, false, true],
        )
    )

    # AND predicate: x > 2 AND flag == true
    r_and = filter(df, (col("x") > 2) & (col("flag") == true))
    @test size(r_and) == (2, 3)
    @test r_and[:x] == [3, 5]

    # OR predicate: x < 2 OR x > 4
    r_or = filter(df, (col("x") < 2) | (col("x") > 4))
    @test size(r_or) == (2, 3)
    @test r_or[:x] == [1, 5]

    # Complex: (x > 2 AND flag) OR y > 35
    r_complex = filter(df, ((col("x") > 2) & (col("flag") == true)) | (col("y") > 35))
    @test size(r_complex) == (3, 3)
    @test r_complex[:x] == [3, 4, 5]
end

@testset "filter emptying the DataFrame" begin
    df = DataFrame(
        (;
            x = [1, 2, 3],
            y = ["a", "b", "c"],
        )
    )

    # Filter with impossible condition
    r_empty = filter(df, col("x") > 100)
    @test size(r_empty) == (0, 2)
    @test Tables.columnnames(r_empty) == (:x, :y)
end

@testset "filter with null-producing predicates" begin
    df = DataFrame(
        (;
            a = [1, 2, 3, missing],
            b = [10, 20, missing, 40],
        )
    )

    # Predicate that produces nulls: a == b (comparing a and b)
    # Rows with null in either a or b will produce null result, which excludes the row
    r_nullpred = filter(df, col("a") == col("b"))
    @test size(r_nullpred) == (0, 2)  # No row matches (1≠10, 2≠20, etc.)

    # Filter with is_null produces nulls for non-null values, which excludes those rows
    r_has_null = filter(df, (col("a") |> is_null) | (col("b") |> is_null))
    @test size(r_has_null) == (2, 2)  # rows 3 and 4 have nulls
end

# py-polars: operations/test_filter.py::test_filter_on_empty, datatypes/test_null.py::test_null_lit_filter_16664
@testset "filter on empty frames" begin
    @test size(filter(DataFrame((; x = Missing[])), lit(true))) == (0, 1)
    # an is_null() predicate against a zero-row column of various dtypes stays empty rather than
    # erroring -- there's nothing to iterate, but the predicate must still resolve cleanly
    for col_ in (Int32[], Bool[], String[], Vector{UInt8}[], Vector{Int}[])
        df = DataFrame((; a = col_))
        r = filter(df, col("a") |> is_null)
        @test size(r) == (0, 1)
    end
end

# py-polars: operations/test_filter.py::test_filter_19771
@testset "filter(lit(true)) preserves an all-null column" begin
    # a predicate that's true for every row is a genuine no-op -- it must not coerce the column's
    # existing `missing`s into anything else
    df = DataFrame((; a = Union{Missing, Int}[missing, missing]))
    r = filter(df, lit(true))
    @test size(r) == (2, 1)
    @test isequal(collect(r[:a]), [missing, missing])
end

@testset "filter with several expressions" begin
    df = DataFrame((; x = [1, 2, 3, 4, missing], y = ["a", "b", "a", "b", "a"], ok = [true, true, false, true, true]))
    for frame in (df, lazy(df)), engine in (:in_memory, :streaming)
        rows(args...) = collect(collect(lazy(filter(frame, args...)); engine)[:x])
        @test isequal(rows(col("y") == "a"), [1, 3, missing])
        @test rows(col("x") > 1, col("y") == "b") == [2, 4]
        @test rows(col("x") > 1, "ok", :ok) == [2, 4]
        @test rows(col("x") > 1, col("x") < 4, col("y") == "b") == [2]
        @test rows([col("x") > 1, col("x") < 4]) == rows(col("x") > 1, col("x") < 4) == [2, 3]
        @test rows([col("x") > 3]) == [4]
        @test isequal(rows("ok", :ok), [1, 2, 4, missing])
        @test isequal(rows(["ok", :ok]), [1, 2, 4, missing])
        @test_throws ArgumentError filter(frame, [])
    end
end

@testset "filter with a mask" begin
    df = DataFrame((; x = [1, 2, 3]))
    mask = [true, false, true]
    for frame in (df, lazy(df))
        rows(args...) = collect(collect(lazy(filter(frame, args...)))["x"])
        for bad in (true, missing, mask, [true, missing, true], df["x"] .> 1, DataFrame((; m = mask))["m"], mask .| false)
            @test_throws "lit(mask)" filter(frame, bad)
            @test_throws "lit(mask)" filter(frame, col("x") > 1, bad)
            @test_throws "lit(mask)" filter(frame, bad, col("x") > 1)
            @test_throws "lit(mask)" filter(frame, [col("x") > 1, bad])
        end
        # what the message says works
        @test rows(lit(mask)) == [1, 3]
        @test rows(col("x") > 1, lit(mask)) == [3]
        @test rows(col("x") > 1, lit(true)) == [2, 3]
    end
end

@testset "is_in doesn't keep a filter from the scan of a file" begin
    mktempdir() do dir
        path = joinpath(dir, "t.parquet")
        write_parquet(path, DataFrame((; day = Int32.(0:9), x = 0:9, s = string.('a':'j'))))
        # The condition on the column that isn't in the file as it is has to stay behind.
        lf = with_columns(scan_parquet(path), cast(col("day"), Date))
        recent = col("day") >= Date(1970, 1, 3)
        for member in (is_in(col("x"), [1, 4, 7]), is_in(col("x"), Int8[1, 4, 7]), is_in(col("s"), ["b", "e", "h"]), col("x") |> is_in([1, 4, 7]))
            query = filter(lf, recent & member)
            @test occursin(r"SELECTION: .*is_in", explain(query))
            @test collect(collect(query)[:x]) == collect(collect(query; engine = :streaming)[:x]) == [4, 7]
        end
    end
end

@testset "is_in with a vector" begin
    df = DataFrame((; x = [1, 2, missing], s = ["a", "é", missing], g = [1, 1, 2]))
    found(expr) = collect(select(df, expr |> alias("found"))[:found])
    @test isequal(found(is_in(col("x"), Int[])), [false, false, missing])
    @test isequal(found(is_in(col("x"), [1, missing])), [true, false, missing])
    @test isequal(found(is_in(col("x"), [2.0, 2.5])), [false, true, missing])
    @test isequal(found(is_in(col("s"), ["é"])), [false, true, missing])
    @test isequal(found(over(is_in(col("x"), [2]), "g")), [false, true, missing])
    @test collect(sort(agg(group_by(lazy(df), "g"), sum(is_in(col("x"), [1, 2])) |> alias("n")), "g"))[:n] == [2, 0]
    @test_throws PolarsError found(is_in(col("s"), [1]))
end

_filtered(df) = [collect(df[name]) for name in Tables.columnnames(df)]

# py-polars: operations/test_filter.py::test_simplify_expression_lit_true_4376, ::test_filter_contains_nth_11205, ::test_binary_simplification_5971, ::test_filter_horizontal_selector_15428
@testset "predicates with literals, nth and selectors" begin
    df = DataFrame((; column_0 = [1, 4, 7], column_1 = [2, 5, 8], column_2 = [3, 6, 9]))
    for predicate in (lit(true) | (col("column_0") == 1), (col("column_0") == 1) | lit(true))
        @test _filtered(collect(filter(lazy(df), predicate))) == [[1, 4, 7], [2, 5, 8], [3, 6, 9]]
    end
    @test size(filter(DataFrame((; x = [false])), Polars.nth(1))) == (0, 1)
    ints = DataFrame((; a = [1, 2, 3, 4]))
    @test collect(select(ints, (col("a") > 2) | lit(false))[:a]) == [false, false, true, true]
    selected = Selectors.matches("^.*\$") & Selectors.integer()
    out = filter(DataFrame((; a = [1, 2, 3])), all_horizontal(Selectors.as_expr(selected) <= 2))
    @test _filtered(out) == [[1, 2]]
end

# py-polars: operations/test_filter.py::test_unpivot_values_predicate_pushdown, ::test_predicate_order_explode_5950, ::test_clear_window_cache_after_filter_10499, ::test_filter_expand_20014
@testset "filter after unpivot, explode and other filters" begin
    lf = lazy(DataFrame((; id = [1], asset_key_1 = ["123"], asset_key_2 = ["456"], asset_key_3 = ["abc"])))
    unpivoted = unpivot(lf, "id"; on = ["asset_key_1", "asset_key_2", "asset_key_3"])
    @test _filtered(collect(filter(unpivoted, col("value") == lit("123")))) == [[1], ["asset_key_1"], ["123"]]

    exploded = explode(lazy(DataFrame((; i = [[0, 1], [1, 2]], n = [0, missing]))), "i"; empty_as_null = true)
    out = collect(filter(filter(exploded, over(len(), "i") == 2), is_not_null(col("n"))))
    @test _filtered(out) == [[1], [0]]

    df = DataFrame((; a = [missing, missing, 3, missing, 5, 0, 0, 0, 9, 10], b = [1, 1, 2, 2, 3, 3, 4, 4, 5, 5]))
    q = filter(lazy(df), over(null_count(col("a")) < len(), "b"))
    out = collect(filter(q, over(sum(col("a") == 0) < len(), "b")))
    @test isequal(_filtered(out), [[3, missing, 5, 0, 9, 10], [2, 2, 3, 3, 5, 5]])

    df = with_columns(DataFrame((; date = [DateTime(2000, 1, 1)], col1 = [1])), alias(Dt.month(col("date")), "month"))
    q = filter(
        lazy(df), col("month") <= 6,
        col("date") >= DateTime(2000, 1, 1), col("date") <= DateTime(2020, 1, 1),
    )
    @test count("FILTER", explain(q; optimized = false)) == 3
    @test size(collect(q)) == (1, 3)
end

# py-polars: operations/test_filter.py::test_group_by_filter_all_true, ::test_filter_is_in_4572, ::test_filter_aggregation_any, ::test_filter_group_by_23681, ::test_invalid_filter_18295
@testset "filter of an expression inside agg" begin
    df = DataFrame((; name = ["a", "a", "b", "b"], type = [missing, 1, 1, missing], order = [1, 2, 3, 4]))
    kept = filter(col("order"), (col("order") > 0) & (col("type") == 1))
    out = collect(sort(agg(group_by(lazy(df), "name"), alias(n_unique(kept), "n_unique")), "name"))
    @test collect(out[:n_unique]) == [1, 1]

    df = DataFrame((; id = [1, 2, 1, 2], k = ["a", "a", "b", "b"]))
    for predicate in (col("k") == "a", is_in(col("k"), ["a"]))
        out = collect(sort(agg(group_by(lazy(df), "id"), filter(col("k"), predicate)), "id"))
        @test _filtered(out) == [[1, 2], [["a"], ["a"]]]
        for maintain_order in (false, true)
            out = collect(agg(group_by(sort(lazy(df), "id"), "id"; maintain_order), filter(col("k"), predicate)))
            maintain_order || (out = sort(out, "id"))
            @test _filtered(out) == [[1, 2], [["a"], ["a"]]]
        end
    end

    df = DataFrame(
        (;
            id = [1, 2, 3, 4], group = [1, 2, 1, 1],
            pred_a = [false, true, false, false], pred_b = [false, false, true, true],
        )
    )
    either = any_horizontal("pred_a", "pred_b")
    out = collect(sort(agg(group_by(lazy(df), "group"), alias(either, "any"), alias(filter(col("id"), either), "filtered")), "group"))
    @test _filtered(out) == [[1, 2], [[false, true, true], [true]], [[3, 4], [2]]]

    df = DataFrame((; a = [1, 2, 3, 300], b = [1, 1, 2, 2]))
    for maintain_order in (false, true)
        out = collect(agg(group_by(lazy(df), "b"; maintain_order), filter(col("a"), lit([true, false]))))
        maintain_order || (out = sort(out, "b"))
        @test _filtered(out) == [[1, 2], [[1], [3]]]
    end

    df = DataFrame((; code = [fill("a", 5); fill("b", 5)], value = [collect(-2:2); collect(2:-1:-2)]))
    smoothed = tail(ewm_mean(col("value"); span = 2, ignore_nulls = true), 3)
    q = sort(agg(group_by(lazy(df), "code"), filter(smoothed, col("value") > 0)), "code")
    @test_throws PolarsError collect(q)
end

# py-polars: operations/test_filter.py::test_categorical_string_comparison_6283, ::test_agg_function_of_filter_10565, ::test_filter_logical_type_13194, ::test_filter_group_aware_17030
@testset "filter with categoricals, window functions and nested columns" begin
    scores = DataFrame(
        (;
            zone = ["North", "North", "North", "South", "South", "East", "East", "East", "East"],
            funding = ["yes", "yes", "no", "yes", "no", "no", "no", "yes", "yes"],
            score = [78, 39, 76, 56, 67, 89, 100, 55, 80],
        )
    )
    scores = with_columns(scores, cast_categorical(col("zone")), cast_categorical(col("funding")))
    @test _filtered(filter(scores, col("zone") == "North")) == [fill("North", 3), ["yes", "yes", "no"], [78, 39, 76]]

    for T in (Int16, String)
        df = DataFrame((; a = T[]))
        predicate = over(n_unique(col("a")), "a") == 1
        @test isempty(collect(filter(df, predicate)[:a]))
        @test isempty(collect(collect(filter(lazy(df), predicate))[:a]))
    end

    new_year = [DateTime(2021, 1, 1)]
    df = DataFrame(
        (;
            id = [1, 1, 2], date = [new_year, new_year, [DateTime(2025, 1, 30)]],
            cat = [["a", "b", "c"], ["a", "b", "c"], ["d", "e", "f"]],
        )
    )
    df = with_columns(df, Lists.apply(col("cat"), cast_categorical(element())))
    out = filter(df, col("id") == shift(col("id"), 1))
    @test _filtered(out) == [[1], [new_year], [["a", "b", "c"]]]

    df = DataFrame((; foo = ["1", "2", "1", "2", "1", "2"]))
    group_count = over(Polars.count(col("foo")), "foo")
    nth_of_group = over(cum_count(col("foo")), "foo")
    out = filter(df, (group_count > 2) & (nth_of_group > 1) & (nth_of_group < group_count))
    @test collect(out[:foo]) == ["1", "2"]
end

# py-polars: operations/test_filter.py::test_filter
@testset "filter by a mask of many sizes and selectivities" begin
    for T in (Bool, Int8, Int16, Int32, Int64, String)
        value(x) = T === Bool ? x != 0 : T === String ? string(x) : floor(T, x)
        wrong = []
        for n in (0, 1, 63, 64, 100, 1000), percent in (0, 1, 50, 99, 100)
            payload = T[value((i * 37 % 101) * (99 / 101)) for i in 0:(n - 1)]
            mask = Bool[i * 53 % 100 < percent for i in 0:(n - 1)]
            df = DataFrame((; a = payload))
            got = collect(select(df, filter(col("a"), lit(mask)))[:a])
            got == payload[mask] == collect(filter(df, lit(mask))[:a]) || push!(wrong, (n, percent))
        end
        @test isempty(wrong)
    end
end
